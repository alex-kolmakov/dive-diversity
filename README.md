<div align="center">

# [Dive Diversity](https://divediversity.app/) 🐠

**See what marine life lives at 13,500+ dive sites, and where to dive to find a species.**

[![CI](https://github.com/alex-kolmakov/divesite-species-analytics/actions/workflows/ci.yml/badge.svg)](https://github.com/alex-kolmakov/divesite-species-analytics/actions/workflows/ci.yml)
[![Python 3.11](https://img.shields.io/badge/python-3.11-3776AB?logo=python&logoColor=white)](https://python.org)
[![Terraform](https://img.shields.io/badge/terraform-GCP-844FBA?logo=terraform&logoColor=white)](terraform/)
[![dbt](https://img.shields.io/badge/dbt-BigQuery-FF694B?logo=dbt&logoColor=white)](dbt/)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Ruff](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/astral-sh/ruff/main/assets/badge/v2.json)](https://github.com/astral-sh/ruff)
[![Pyrefly](https://img.shields.io/badge/types-pyrefly-F7DC6F?logo=python&logoColor=white)](https://github.com/facebook/pyrefly)

`790M occurrence records` · `65,800 species near dive sites` · `13,575 dive sites` · `open API`

[**Open the app**](https://divediversity.app/) · [Use the API](#use-the-data) · [How it works](#how-it-works) · [Run it yourself](#quick-start)

</div>

![Dive Diversity: the whale shark page, with the 835 dive sites where it has been recorded](docs/images/screenshot.jpg)

Dive Diversity combines open scientific datasets to answer two questions:

- **"Where can I see species X?"** Search any marine species and see the dive sites where it has been recorded, best place first.
- **"What lives at dive site Y?"** Pick a site on the map and see which species have been recorded there, with endangered and invasive species flagged.

Every species comes with a description and a photo with its photographer and licence. Seabirds, insects and shore plants that WoRMS counts as marine stay searchable but are left out of site lists: the app shows what a diver can meet.

## Use the data

The data is open. The site is a single-page app built on a public JSON API, so the API is the quickest way in, and you don't need to crawl the pages:

| Endpoint | Returns |
|---|---|
| [`/api/divesites`](https://divediversity.app/api/divesites) | Every dive site with coordinates, country and species counts |
| `/api/divesites/{site_id}` | One site, e.g. `ssi:123` or `padi:456` |
| `/api/divesites/{site_id}/species?type=all&sort=recent` | Species at a site; `type` = all, endangered, invasive, normal |
| [`/api/species/search?q=hammerhead`](https://divediversity.app/api/species/search?q=hammerhead&limit=20) | Search by scientific or common name |
| `/api/species/{scientific_name}` | Description, image with credit and licence, IUCN category |
| [`/api/species/{scientific_name}/sites`](https://divediversity.app/api/species/Rhincodon%20typus/sites) | Dive sites where a species was recorded |

[`llms.txt`](https://divediversity.app/llms.txt) describes the same API for machines. Please cache what you fetch (answers change only when the data is refreshed, a few times a year) and keep to about one request a second. Faster clients get a polite `429` with a `Retry-After`. [`robots.txt`](https://divediversity.app/robots.txt) turns away crawlers that collect AI training data, but search engines and assistants fetching a page for a user are welcome.

## Data at a glance

Figures from data version `2026-12-21`.

| Source | What it adds | Size | Ingestion |
|--------|--------------|------|-----------|
| [OBIS](https://obis.org) | Ocean occurrence records | ~200M records, 7.1 GB | boto3 parallel download (16 workers) from S3 |
| [GBIF](https://gbif.org) | Biodiversity occurrence records | ~591M marine records kept, of ~3B | BigQuery public dataset |
| [WoRMS](https://marinespecies.org) | Marine taxonomy: which names are marine, and their accepted names | ~600K names | Monthly DwCA export |
| [IUCN Red List](https://iucnredlist.org) | Threat category per species | ~311K assessments | DwCA zip |
| [SSI](https://www.divessi.com/en/locator/divesites) and [PADI](https://padi.com) | Dive site locations | 13,575 sites after dedup | Locator APIs |
| [WRiMS](https://www.marinespecies.org/introduced) | Introduced and invasive species, per sea area | ~3.2K species | GBIF + WoRMS REST + Marine Regions |
| GBIF, Wikipedia, Wikidata | Common names, descriptions, credited images | ~160K species | Concurrent API lookups |

After cleaning and deduplication, **493M occurrences** remain. Matching them to dive sites gives 4.1M site–species pairs for the app.

## How it works

```
 OBIS · GBIF · WoRMS · IUCN · WRiMS · SSI · PADI
                    │  ingest/  (Cloud Run jobs, run in parallel)
                    ▼
        GCS (Parquet) ──▶ BigQuery ──▶ dbt: substrate → skeleton → coral
                                            │  enrich/  (names, descriptions, images)
                                            ▼
                       export-version: versioned Parquet + BigQuery snapshots
                                            │  server-deploy VERSION=…
                                            ▼
   Cloudflare ──▶ nginx (cache, rate limits) ──▶ FastAPI + DuckDB (in memory) + React
```

- **Pipeline:** Python CLIs in containers. Each source is a separate Cloud Run job execution from the same image, so they run in parallel. dbt builds the models in BigQuery. See [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).
- **Data versions:** every data release is exported once, as Parquet files with a checksum list, BigQuery snapshots and a manifest. It is never changed afterwards. The server keeps each release in its own folder, and switching between them takes seconds. If the app doesn't come up healthy, the switch reverses itself.
- **App:** one container. DuckDB loads three tables into a compressed in-memory database (about 75 MB). FastAPI serves the API and the React build, with no database server. It runs on a small server with Docker, or on Cloud Run.

## Engineering highlights

**Versioned, reversible data releases.** A refresh never overwrites anything. GCS keeps every version, BigQuery keeps snapshots, the server keeps releases side by side, and `make server-rollback` goes back one release.

**4× less memory, 10× faster species pages, from one line.** DuckDB's compressed in-memory database only compresses on a `CHECKPOINT`. Without one, the tables used 284 of the 300 MB limit and spilled to disk. One `CHECKPOINT` after loading took them to 74 MB, and the heaviest query went from 790 to 85 ms.

**Steady under scraping.** On a test bench with the production CPU and memory limits, a 20-connection scraper used to cause out-of-memory errors and pushed a visitor's wait to 1.4 s. Now heavy queries run one at a time, the edge caches popular API answers, and rate limits refuse runaway clients. Under the same scraper, a visitor waits 86 ms, the same as on an idle site.

**40% faster OBIS ingestion.** Parallel boto3 downloads plus DuckDB batch processing replaced single-threaded httpfs: 78 → 47 min for 162M rows.

**Credited enrichment.** Common names, Wikipedia descriptions and images for every species near a dive site, with GBIF occurrence photos as a fallback. Every image keeps its photographer and licence. Progress is merged into BigQuery every 2,000 species, and a full backfill takes its photos from one GBIF bulk download instead of tens of thousands of throttled searches.

**Resilient API calls.** GBIF and Wikipedia are queried concurrently, with Wikidata as the fallback for missing images. Every call has rate limiting, exponential backoff and jitter.

## Quick start

**Prerequisites:** Python 3.11+, [uv](https://docs.astral.sh/uv/), Docker, [gcloud CLI](https://cloud.google.com/sdk/docs/install), [Terraform](https://developer.hashicorp.com/terraform/install), and a GCP project with billing enabled.

```bash
git clone https://github.com/alex-kolmakov/divesite-species-analytics.git
cd divesite-species-analytics
uv sync --all-extras
cp env.example .env              # your GCP project ID, bucket, URLs
make setup && make deploy        # infrastructure, images, full pipeline
make update-data VERSION=2026-12-21
make app                         # http://localhost:8080
```

For GCP setup from scratch (service account, APIs, Terraform), see [`docs/SETUP.md`](docs/SETUP.md).

## Makefile reference

| Target | What it does |
|--------|--------------|
| `make setup` | One-time: authenticate, enable GCP APIs, build images, deploy infrastructure |
| `make deploy` | Build and push images, run the full pipeline |
| `make refresh` | Re-run the pipeline without rebuilding images |
| `make update-data VERSION=…` | Enrich, rebuild dbt, export a new data version and download it |
| `make export-version VERSION=…` | Export the app tables as a new version: files, BigQuery snapshots, manifest |
| `make download-version VERSION=…` | Download a version and point the local app at it |
| `make app` | Run the app locally in Docker on the current version |
| `make server-deploy SERVER=user@host VERSION=…` | Upload a data version to your server as a new release and switch to it |
| `make server-switch` / `make server-rollback` | Switch the server to a given release / back to the previous one |
| `make app-deploy` | Build and deploy the app to Cloud Run instead |
| `make infra` | Apply Terraform changes |
| `make help` | Show all targets |

Add `DEV=1` to any target for sampled data and smaller batches.

## Development

```bash
set -a && source .env && set +a
export GOOGLE_APPLICATION_CREDENTIALS=secret.json

uv run python -m ingest --source iucn            # ingest one source
cd dbt && uv run dbt run && cd ..                 # build the dbt models
uv run python -m enrich --dry-run --limit 50      # look up 50 species, write nothing
uv run python -m enrich                           # enrich new and due-for-retry species
uv run python -m app.backend.main                 # app on http://localhost:8080
uv run pytest                                     # tests
```

See [`docs/LOCAL_DATA_WORKFLOW.md`](docs/LOCAL_DATA_WORKFLOW.md) for the local workflow and [`docs/TESTING.md`](docs/TESTING.md) for testing each part.

## Project structure

```
ingest/              Download, transform and upload each source to GCS
enrich/              Species enrichment (GBIF + Wikipedia + Wikidata → BigQuery)
dbt/                 dbt models: substrate (raw) → skeleton (cleaned) → coral (analytics)
app/                 FastAPI backend + React frontend
scripts/             Data versioning (export, download, snapshot, diff)
deploy/              Server compose file and the release switch script
terraform/           GCP infrastructure as code
docs/                Setup, architecture, testing and workflow guides
```

## CI

Every push and every pull request to `main` runs:

| Job | What it checks |
|-----|----------------|
| **Lint** | Ruff lint and format on `ingest/`, `enrich/`, `app/backend/` |
| **Type Check** | Pyrefly |
| **Backend Tests** | Pytest |
| **Docker Build** | The `ingest`, `enrich` and `dbt` images |
| **Terraform Validate** | Format, init and validate |

## Credits

- **Data:** [OBIS](https://obis.org), [GBIF](https://www.gbif.org), [WoRMS](https://www.marinespecies.org) and [WRiMS](https://www.marinespecies.org/introduced), [IUCN Red List](https://www.iucnredlist.org), dive sites from [SSI](https://www.divessi.com) and [PADI](https://www.padi.com).
- **Descriptions and images:** Wikipedia, Wikidata and GBIF contributors. Each image is shown with its photographer and licence.
- **Map:** [Leaflet](https://leafletjs.com), tiles © Esri, HERE, Garmin, © OpenStreetMap contributors.
- **[DataTalks.Club](https://datatalks.club):** the project started in their Data Engineering Zoomcamp (Spring 2024 cohort). Thanks for the mentoring.

Questions, issues or ideas: open an issue, or reach out on [GitHub](https://github.com/alex-kolmakov) or [LinkedIn](https://linkedin.com/in/aleksandr-kolmakov).

Code is [MIT](LICENSE) licensed. Data and images keep their own licences.
