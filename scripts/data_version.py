"""Immutable data versions for the app.

A version is a dated folder in the bucket that is written once and never changed:

    gs://<bucket>/versions/<version>/app/<table>/part-*.parquet   what the app reads
    gs://<bucket>/versions/<version>/manifest.json                where it came from
    gs://<bucket>/versions/<version>/sources/<name>.parquet       the ingest files it was built from
    gs://<bucket>/versions/LIVE                                    the version the server serves

and a BigQuery snapshot of each table it was built from, in <dataset>_versions.<table>__v<yyyymmdd>.

    python scripts/data_version.py check-new 2026-12-22       fail if the version already exists
    python scripts/data_version.py snapshot 2026-12-22        snapshot the BigQuery tables
    python scripts/data_version.py manifest 2026-12-22        write manifest.json (after the export)
    python scripts/data_version.py copy-sources 2026-12-22    copy the manifest's source files in
    python scripts/data_version.py verify 2026-12-22 DIR      compare downloaded files to the manifest
    python scripts/data_version.py set-live 2026-12-22        record which version the server serves
"""

import argparse
import base64
import hashlib
import json
import re
import subprocess
import sys
from datetime import UTC, datetime
from pathlib import Path

from google.api_core.exceptions import Conflict, NotFound
from google.cloud import bigquery, storage

APP_TABLES = ("divesite_summary", "species_summary", "divesite_species")

# Everything a version was built from: staging is the expensive part to rebuild (a full GBIF scan),
# the rest is what the app and the enrichment read
SNAPSHOT_TABLES = (
    "gbif_occurrences",
    "obis_occurrences",
    "occurrences",
    "species",
    "species_enrichment",
    "species_summary",
    "divesite_species",
    "divesite_summary",
    "divesite_species_frequency",
    "divesite_invasive_species",
    "divesites",
)

# Ingest outputs in the bucket root; the manifest records which generation of each was used
SOURCE_OBJECTS = (
    "worms.parquet",
    "obis.parquet",
    "redlist.parquet",
    "wrims.parquet",
    "wrims_regions.parquet",
    "ssi_divesites.parquet",
    "divesites.parquet",
    "invasive.parquet",
)

VERSION_RE = re.compile(r"^\d{4}-\d{2}-\d{2}[a-z]?$")


def version_arg(value: str) -> str:
    if not VERSION_RE.match(value):
        raise argparse.ArgumentTypeError(f"version must look like 2026-12-22 or 2026-12-22b, not {value!r}")
    return value


def snapshot_suffix(version: str) -> str:
    return "v" + version.replace("-", "")


def prefix(version: str) -> str:
    return f"versions/{version}/"


def check_new(args: argparse.Namespace, bucket: storage.Bucket) -> None:
    existing = next(iter(bucket.list_blobs(prefix=prefix(args.version), max_results=1)), None)
    if existing is not None:
        sys.exit(
            f"Version {args.version} already exists (gs://{bucket.name}/{existing.name}). "
            f"Versions are never overwritten: pick another, e.g. VERSION={args.version}b"
        )


def snapshot(args: argparse.Namespace, bq: bigquery.Client) -> None:
    target_dataset = f"{args.project}.{args.dataset}_versions"
    suffix = snapshot_suffix(args.version)
    for table in SNAPSHOT_TABLES:
        source = f"{args.project}.{args.dataset}.{table}"
        target = f"{target_dataset}.{table}__{suffix}"
        try:
            bq.get_table(source)
        except NotFound:
            print(f"  skip {table}: not in {args.dataset}")
            continue
        config = bigquery.CopyJobConfig(operation_type="SNAPSHOT", write_disposition="WRITE_EMPTY")
        job = bq.copy_table(source, target, job_config=config)
        try:
            job.result()
            print(f"  {target}")
        except Conflict:
            sys.exit(f"Snapshot {target} already exists: versions are never overwritten")


def _iso(moment: datetime | None) -> str | None:
    return moment.isoformat() if moment else None


def _git(*cmd: str) -> str:
    return subprocess.run(["git", *cmd], capture_output=True, text=True, check=False).stdout.strip()


def manifest(args: argparse.Namespace, bq: bigquery.Client, bucket: storage.Bucket) -> None:
    blob = bucket.blob(prefix(args.version) + "manifest.json")
    if blob.exists():
        sys.exit(f"gs://{bucket.name}/{blob.name} already exists")

    files = {}
    for b in bucket.list_blobs(prefix=prefix(args.version) + "app/"):
        files[b.name.removeprefix(prefix(args.version) + "app/")] = {"md5": b.md5_hash, "bytes": b.size}
    missing = [t for t in APP_TABLES if not any(f.startswith(t + "/") for f in files)]
    if missing:
        sys.exit(f"No exported files for {missing} under {prefix(args.version)}app/: run the export first")

    tables = {}
    for table in SNAPSHOT_TABLES:
        try:
            t = bq.get_table(f"{args.project}.{args.dataset}.{table}")
        except NotFound:
            continue
        tables[table] = {
            "rows": t.num_rows,
            "modified": _iso(t.modified),
            "snapshot": f"{args.dataset}_versions.{table}__{snapshot_suffix(args.version)}",
        }

    sources = {}
    for name in SOURCE_OBJECTS:
        b = bucket.get_blob(name)
        if b is not None:
            sources[name] = {"generation": b.generation, "updated": _iso(b.updated), "bytes": b.size}

    gbif = bq.get_table("bigquery-public-data.gbif.occurrences")
    doc = {
        "version": args.version,
        "created": datetime.now(UTC).isoformat(timespec="seconds"),
        "git_commit": _git("rev-parse", "--short", "HEAD"),
        "git_dirty": bool(_git("status", "--porcelain")),
        "upstream": {"gbif_public_table_modified": _iso(gbif.modified)},
        "sources": sources,
        "tables": tables,
        "app_files": files,
    }
    blob.upload_from_string(json.dumps(doc, indent=2) + "\n", content_type="application/json", if_generation_match=0)
    print(f"  gs://{bucket.name}/{blob.name}: {len(files)} app files, {len(tables)} tables, {len(sources)} sources")


def copy_sources(args: argparse.Namespace, bucket: storage.Bucket) -> None:
    """Copy the source generations the manifest records into versions/<v>/sources/.

    Bucket versioning keeps only 3 older generations of each root object, so a version that only
    pointed at generations would lose its inputs after a few refreshes. Copies are server-side.
    """
    doc = json.loads(bucket.blob(prefix(args.version) + "manifest.json").download_as_text())
    for name, meta in doc["sources"].items():
        target = bucket.blob(prefix(args.version) + "sources/" + name)
        if target.exists():
            target.reload()
            if target.size != meta["bytes"]:
                sys.exit(f"gs://{bucket.name}/{target.name} exists with a different size")
            print(f"  {name}: already copied")
            continue
        source = bucket.blob(name, generation=meta["generation"])
        bucket.copy_blob(source, bucket, target.name, source_generation=meta["generation"], if_generation_match=0)
        print(f"  {name}: generation {meta['generation']} → {target.name}")


def verify(args: argparse.Namespace, bucket: storage.Bucket) -> None:
    doc = json.loads(bucket.blob(prefix(args.version) + "manifest.json").download_as_text())
    if "app_files" not in doc:  # 2026-10-10 was recorded by hand, with md5s only
        doc["app_files"] = {name: {"md5": md5} for name, md5 in doc["app_files_md5"].items()}
    root = Path(args.dir)
    local = {str(p.relative_to(root)) for p in root.rglob("*.parquet")}
    expected = set(doc["app_files"])
    bad = sorted(expected ^ local)
    for name in sorted(expected & local):
        digest = base64.b64encode(hashlib.md5((root / name).read_bytes()).digest()).decode()
        if digest != doc["app_files"][name]["md5"]:
            bad.append(name)
    if bad:
        sys.exit(f"{len(bad)} files differ from the manifest of {args.version}: {bad[:5]}")
    print(f"  {len(local)} files match the manifest of {args.version}")


def set_live(args: argparse.Namespace, bucket: storage.Bucket) -> None:
    if not bucket.blob(prefix(args.version) + "manifest.json").exists():
        sys.exit(f"Version {args.version} has no manifest: not marking it live")
    bucket.blob("versions/LIVE").upload_from_string(args.version + "\n", content_type="text/plain")
    print(f"  gs://{bucket.name}/versions/LIVE = {args.version}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--project", default="gbif-412615")
    parser.add_argument("--bucket", default="marine_data_412615")
    parser.add_argument("--dataset", default="marine_data")
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("check-new", "snapshot", "manifest", "copy-sources", "set-live"):
        sub.add_parser(name).add_argument("version", type=version_arg)
    v = sub.add_parser("verify")
    v.add_argument("version", type=version_arg)
    v.add_argument("dir")
    args = parser.parse_args()

    bucket = storage.Client(project=args.project).bucket(args.bucket)
    bq = bigquery.Client(project=args.project)
    match args.command:
        case "check-new":
            check_new(args, bucket)
        case "snapshot":
            snapshot(args, bq)
        case "manifest":
            manifest(args, bq, bucket)
        case "copy-sources":
            copy_sources(args, bucket)
        case "verify":
            verify(args, bucket)
        case "set-live":
            set_live(args, bucket)


if __name__ == "__main__":
    main()
