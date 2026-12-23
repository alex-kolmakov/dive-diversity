# Development

How to run, change and deploy Dive Diversity. For what the project is, see the [README](../README.md).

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

For GCP setup from scratch (service account, APIs, Terraform), see [`SETUP.md`](SETUP.md).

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

## Everyday commands

```bash
set -a && source .env && set +a
export GOOGLE_APPLICATION_CREDENTIALS=secret.json

uv run python -m ingest --source iucn            # ingest one source
cd dbt && uv run dbt run && cd ..                 # build the dbt models
uv run python -m enrich --dry-run --limit 50      # look up 50 species, write nothing
uv run python -m enrich                           # enrich new and due-for-retry species
uv run python -m enrich --no-occurrence-photos    # full backfill: skip the throttled GBIF photo search...
uv run python -m enrich.gbif_download             # ...and fill the missing photos from one GBIF download
uv run python -m app.backend.main                 # app on http://localhost:8080
uv run pytest                                     # tests
```

See [`LOCAL_DATA_WORKFLOW.md`](LOCAL_DATA_WORKFLOW.md) for the local workflow, [`TESTING.md`](TESTING.md) for testing each part and [`ARCHITECTURE.md`](ARCHITECTURE.md) for the data model.

## Data versions and the server

Each data release is exported once and never changed afterwards. `make export-version` writes the app tables to GCS with a `SHA256SUMS` file, takes BigQuery snapshots of the source tables and records it all in a `manifest.json`. On the server every release sits in its own folder under `releases/`, and `current` points at the one being served. `make server-switch` moves `current` and restarts the app. If the app doesn't become healthy within two minutes, the switch reverses itself. `make server-rollback` goes back to the previous release.

`server-deploy` and `server-switch` act on *data* releases. If only the code changed, pull and rebuild on the server: `git pull --ff-only && docker compose -f deploy/docker-compose.yml up -d --build`.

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
