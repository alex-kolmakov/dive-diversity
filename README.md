<div align="center">

# [Dive Diversity](https://divediversity.app/) 🐠

**See what marine life lives at 13,500+ dive sites, and where to dive to find a species.**

[![CI](https://github.com/alex-kolmakov/divesite-species-analytics/actions/workflows/ci.yml/badge.svg)](https://github.com/alex-kolmakov/divesite-species-analytics/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Open data API](https://img.shields.io/badge/open%20data-API-06d6a0)](https://divediversity.app/llms.txt)

[**Open the app**](https://divediversity.app/) · [The data](#the-data) · [How it works](#how-it-works) · [Use the data](#use-the-data) · [Development](docs/DEVELOPMENT.md)

</div>

![Dive Diversity: the whale shark page, with the 835 dive sites where it has been recorded](docs/images/screenshot.jpg)

Scientists, citizen scientists and divers have logged hundreds of millions of sightings of marine life in open databases, but almost none of it is easy for a diver to use. **Dive Diversity turns those records into answers to two questions:**

- **Where can I see this species?** Search for a whale shark, a manta or a nudibranch and get the dive sites where it has been recorded, the best places first, with how recently it was seen.
- **What lives at this dive site?** Pick any of 13,575 sites on the map and see which species have been recorded there, with endangered and invasive species flagged.

Every species has a description and a photo, credited to its photographer with its licence. The app shows what a diver can meet: seabirds, insects and shore plants that the marine taxonomy counts as marine stay searchable, but they're left out of site lists.

## The data

Everything comes from open sources, refreshed a few times a year. Figures are from the current release, `2026-12-21`.

| Source | What it adds |
|--------|--------------|
| [OBIS](https://obis.org) and [GBIF](https://gbif.org) | **790M occurrence records**: who saw what, where and when (200M from OBIS, 591M marine records from GBIF) |
| [WoRMS](https://marinespecies.org) | The marine taxonomy: which of ~600K names are marine, and their accepted names |
| [IUCN Red List](https://iucnredlist.org) | Threat status of each species |
| [WRiMS](https://www.marinespecies.org/introduced) | Introduced and invasive species, per sea area |
| [SSI](https://www.divessi.com/en/locator/divesites) and [PADI](https://padi.com) | Dive site locations, merged and deduplicated to 13,575 sites |
| Wikipedia, Wikidata, GBIF | Common names, descriptions and credited photos for ~160K species |

After cleaning and deduplication, 493M occurrences remain. Matched to dive sites, they give **65,800 species** and 4.1M species–site pairs.

## How it works

<p align="center">
  <img src="docs/images/architecture.svg" alt="Seven open sources are ingested into Cloud Storage, modelled in BigQuery with dbt, enriched with names, descriptions and images, and exported as a versioned release, which a small server behind Cloudflare and nginx serves from DuckDB in memory." width="100%">
</p>

- **Collect:** each source has its own ingest job, and the jobs run in parallel on Cloud Run. OBIS arrives as 7 GB of Parquet, GBIF is read straight from its public BigQuery dataset, and the rest come from downloads and APIs.
- **Build:** dbt models clean, deduplicate and match the records to dive sites in BigQuery, in three layers named after a reef: substrate → skeleton → coral. An enrichment step adds names, descriptions and credited photos. The result is exported as a **versioned release** that is never changed afterwards.
- **Serve:** one small container. DuckDB holds the release compressed in memory (74 MB), FastAPI serves the JSON API and the React app, and nginx caches popular answers and rate-limits runaway clients. Switching to a new release, or back to the previous one, takes seconds.

## Use the data

The data is open, and the app runs on a public JSON API, so you don't need to crawl the pages:

- [`/api/divesites`](https://divediversity.app/api/divesites): every dive site with coordinates and species counts
- [`/api/species/search?q=hammerhead`](https://divediversity.app/api/species/search?q=hammerhead&limit=20): search species by scientific or common name
- [`/api/species/Rhincodon%20typus/sites`](https://divediversity.app/api/species/Rhincodon%20typus/sites): where to see a species, best places first
- …plus single sites, the species at a site and species details. [**`llms.txt`**](https://divediversity.app/llms.txt) lists every endpoint.

Please cache what you fetch (the data changes only with a new release) and keep to about one request a second. [`robots.txt`](https://divediversity.app/robots.txt) turns away crawlers that collect AI training data. Search engines, and assistants fetching a page for a person, are welcome.

## Highlights

- **Fast on a small server.** The heaviest page used to take almost a second. One missing database step (DuckDB compresses its tables only on a `CHECKPOINT`) left them 4× larger than needed. Adding it took memory from 284 to 74 MB and that page to 85 ms.
- **Steady under scraping.** On a bench with production limits, a 20-connection scraper used to cause errors for everyone. Now heavy queries run one at a time, popular answers are cached and runaway clients are rate-limited. Under the same scraper, a visitor's page loads in 86 ms, as fast as on an idle site.
- **Nothing is ever overwritten.** Every data refresh is a new release with checksums and BigQuery snapshots, so any release can be compared with, served or restored.
- **Every photo credited.** Images come from Wikipedia, Wikidata and GBIF, and each keeps its photographer, licence and source.

## Development

Running the pipeline, the app and the deploys is covered in [**docs/DEVELOPMENT.md**](docs/DEVELOPMENT.md). Setup from scratch is in [docs/SETUP.md](docs/SETUP.md), and the data model in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Credits

- **Data:** [OBIS](https://obis.org), [GBIF](https://www.gbif.org), [WoRMS](https://www.marinespecies.org) and [WRiMS](https://www.marinespecies.org/introduced), [IUCN Red List](https://www.iucnredlist.org), dive sites from [SSI](https://www.divessi.com) and [PADI](https://www.padi.com).
- **Descriptions and images:** Wikipedia, Wikidata and GBIF contributors. Each image is shown with its photographer and licence.
- **Map:** [Leaflet](https://leafletjs.com), tiles © Esri, HERE, Garmin, © OpenStreetMap contributors.
- **[DataTalks.Club](https://datatalks.club):** the project started in their Data Engineering Zoomcamp (Spring 2024 cohort). Thanks for the mentoring.

Questions or ideas: open an issue, or reach out on [GitHub](https://github.com/alex-kolmakov) or [LinkedIn](https://linkedin.com/in/aleksandr-kolmakov). Code is [MIT](LICENSE) licensed. Data and images keep their own licences.
