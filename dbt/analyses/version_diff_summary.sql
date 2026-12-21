-- What changed between a data version's BigQuery snapshots and the tables as they are now.
-- Run it after a rebuild and before `make export-version`; nothing goes live with an unexplained drop.
--
--     dbt compile --select version_diff_summary --vars '{old_version: v20261010}'
--     bq --project_id=gbif-412615 query --use_legacy_sql=false < target/compiled/marine_species_data/analyses/version_diff_summary.sql
--
-- Reads only the app tables, species and their snapshots (COUNT(*) on the big tables is free): well under 1 GiB.
-- The species behind each number: version_diff_species.

{% set old = var('old_version') %}
{% set snap = target.project ~ '.' ~ target.schema ~ '_versions' %}


WITH
old_species AS (SELECT * FROM `{{ snap }}.species_summary__{{ old }}`),
new_species AS (SELECT * FROM {{ ref('species_summary') }}),
old_sites AS (SELECT * FROM `{{ snap }}.divesite_summary__{{ old }}`),
new_sites AS (SELECT * FROM {{ ref('divesite_summary') }}),
old_pairs AS (SELECT site_id, species FROM `{{ snap }}.divesite_species__{{ old }}`),
new_pairs AS (SELECT site_id, species FROM {{ ref('divesite_species') }}),
site_change AS (
    SELECT o.site_id, o.total_species AS old_total, COALESCE(n.total_species, 0) AS new_total
    FROM old_sites AS o LEFT JOIN new_sites AS n USING (site_id)
)

SELECT 1 AS ord, 'rows' AS section, 'occurrences' AS item, (SELECT COUNT(*) FROM `{{ snap }}.occurrences__{{ old }}`) AS old_value, (SELECT COUNT(*) FROM {{ ref('occurrences') }}) AS new_value
UNION ALL SELECT 2, 'rows', 'species (all with occurrences)', (SELECT COUNT(*) FROM `{{ snap }}.species__{{ old }}`) AS old_value, (SELECT COUNT(*) FROM {{ ref('species') }}) AS new_value
UNION ALL SELECT 3, 'rows', 'species_summary (species at dive sites)', (SELECT COUNT(*) FROM `{{ snap }}.species_summary__{{ old }}`) AS old_value, (SELECT COUNT(*) FROM {{ ref('species_summary') }}) AS new_value
UNION ALL SELECT 4, 'rows', 'divesite_summary (sites)', (SELECT COUNT(*) FROM `{{ snap }}.divesite_summary__{{ old }}`) AS old_value, (SELECT COUNT(*) FROM {{ ref('divesite_summary') }}) AS new_value
UNION ALL SELECT 5, 'rows', 'divesite_species (site, species pairs)', (SELECT COUNT(*) FROM `{{ snap }}.divesite_species__{{ old }}`) AS old_value, (SELECT COUNT(*) FROM {{ ref('divesite_species') }}) AS new_value

UNION ALL SELECT 10, 'species at sites', 'dropped (see version_diff_species)',
    (SELECT COUNT(*) FROM old_species WHERE species NOT IN (SELECT species FROM new_species)), NULL
UNION ALL SELECT 11, 'species at sites', 'added',
    NULL, (SELECT COUNT(*) FROM new_species WHERE species NOT IN (SELECT species FROM old_species))

UNION ALL SELECT 20, 'sites', 'dropped', (SELECT COUNT(*) FROM old_sites WHERE site_id NOT IN (SELECT site_id FROM new_sites)), NULL
UNION ALL SELECT 21, 'sites', 'added', NULL, (SELECT COUNT(*) FROM new_sites WHERE site_id NOT IN (SELECT site_id FROM old_sites))
UNION ALL SELECT 22, 'sites', 'with fewer species than before', NULL, (SELECT COUNTIF(new_total < old_total) FROM site_change)
UNION ALL SELECT 23, 'sites', 'that lost more than 10% of their species', NULL,
    (SELECT COUNTIF(old_total > 0 AND new_total < 0.9 * old_total) FROM site_change)

UNION ALL SELECT 30, 'pairs', 'dropped (species no longer listed at a site)',
    (SELECT COUNT(*) FROM old_pairs AS o LEFT JOIN new_pairs AS n USING (site_id, species) WHERE n.species IS NULL), NULL
UNION ALL SELECT 31, 'pairs', 'added', NULL,
    (SELECT COUNT(*) FROM new_pairs AS n LEFT JOIN old_pairs AS o USING (site_id, species) WHERE o.species IS NULL)

UNION ALL SELECT 40, 'enrichment', 'species with an image',
    (SELECT COUNTIF(image_url IS NOT NULL) FROM old_species), (SELECT COUNTIF(image_url IS NOT NULL) FROM new_species)
UNION ALL SELECT 41, 'enrichment', 'images with a licence (shown)',
    (SELECT COUNTIF(image_license IS NOT NULL) FROM old_species), (SELECT COUNTIF(image_license IS NOT NULL) FROM new_species)
UNION ALL SELECT 42, 'enrichment', 'species with a description',
    (SELECT COUNTIF(description IS NOT NULL) FROM old_species), (SELECT COUNTIF(description IS NOT NULL) FROM new_species)
UNION ALL SELECT 43, 'labels', 'endangered species at sites',
    (SELECT COUNTIF(is_endangered) FROM old_species), (SELECT COUNTIF(is_endangered) FROM new_species)
UNION ALL SELECT 44, 'labels', 'invasive species at sites',
    (SELECT COUNTIF(is_invasive) FROM old_species), (SELECT COUNTIF(is_invasive) FROM new_species)

ORDER BY ord
