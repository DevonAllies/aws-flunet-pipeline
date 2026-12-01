CREATE OR REPLACE VIEW flunet.vw_weekly AS
WITH latest AS (
  SELECT MAX(ingest_date) AS d
  FROM flunet.raw_flunet
)
SELECT
  r.ingest_date,
  DATE(SUBSTR(r.iso_weekstartdate, 1, 10))
    AS week_start,
  TRY_CAST(r.iso_year AS integer) AS iso_year,
  TRY_CAST(r.iso_week AS integer) AS iso_week,
  r.origin_source,
  TRY_CAST(r.spec_processed_nb AS double)
    AS specimens,
  TRY_CAST(r.inf_a AS double) AS flu_a,
  TRY_CAST(r.inf_b AS double) AS flu_b,
  TRY_CAST(r.inf_all AS double) AS flu_all,
  TRY_CAST(r.inf_all AS double)
    / NULLIF(
        TRY_CAST(r.spec_processed_nb AS double),
        0
      ) AS positivity
FROM flunet.raw_flunet AS r
JOIN latest AS l
  ON r.ingest_date = l.d
WHERE r.iso_weekstartdate <> '';
