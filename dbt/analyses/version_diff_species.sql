-- Every species that was at a dive site in the old data version and is not now, with the reason.
-- Same run as version_diff_summary:
--
--     dbt compile --select version_diff_species --vars '{old_version: v20261010}'
--     bq --project_id=gbif-412615 query --use_legacy_sql=false --max_rows=100000 --format=csv \
--         < target/compiled/marine_species_data/analyses/version_diff_species.sql > diff_species.csv
--
-- Reasons, first match wins:
--   not in WoRMS          the name is gone from the current WoRMS export (renamed or merged), so staging drops it
--   no valid occurrences  still in WoRMS, but no occurrence passes the filters any more (upstream removed or
--                         changed the records, or a filter rule changed)
--   hidden                now is_above_water (birds, insects, land plants), which site lists leave out
--   not near a dive site  it still has occurrences, just none within range of a site
-- Reads the WoRMS external table (~100 MB parquet) and small tables only.

{% set old = var('old_version') %}
{% set snap = target.project ~ '.' ~ target.schema ~ '_versions' %}

WITH
dropped AS (
    SELECT o.species, o.taxon_class, o.total_sites AS old_sites, o.is_endangered, o.is_invasive, o.common_name
    FROM `{{ snap }}.species_summary__{{ old }}` AS o
    LEFT JOIN {{ ref('species_summary') }} AS n USING (species)
    WHERE n.species IS NULL
),
worms AS (SELECT DISTINCT scientificName AS species FROM {{ source('marine_data', 'worms_table') }}),
now_species AS (SELECT sp.species, sp.is_above_water FROM {{ ref('species') }} AS sp),
now_pairs AS (SELECT DISTINCT species FROM {{ ref('divesite_species') }})

SELECT
    d.species,
    d.common_name,
    d.taxon_class,
    d.old_sites,
    d.is_endangered,
    d.is_invasive,
    CASE
        WHEN w.species IS NULL THEN 'not in WoRMS'
        WHEN s.species IS NULL THEN 'no valid occurrences'
        WHEN s.is_above_water THEN 'hidden'
        WHEN p.species IS NULL THEN 'not near a dive site'
        ELSE 'other'
    END AS reason
FROM dropped AS d
LEFT JOIN worms AS w USING (species)
LEFT JOIN now_species AS s USING (species)
LEFT JOIN now_pairs AS p USING (species)
ORDER BY d.is_endangered DESC, d.old_sites DESC, d.species
