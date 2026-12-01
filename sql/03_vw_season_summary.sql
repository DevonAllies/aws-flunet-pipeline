CREATE OR REPLACE VIEW
  flunet.vw_season_summary AS
WITH ranked AS (
  SELECT
    iso_year,
    week_start,
    specimens,
    flu_all,
    positivity,
    ROW_NUMBER() OVER (
      PARTITION BY iso_year
      ORDER BY
        CASE WHEN specimens >= 20
             THEN positivity END
        DESC NULLS LAST
    ) AS rn
  FROM flunet.vw_weekly
)
SELECT
  iso_year,
  MIN(CASE WHEN positivity >= 0.10
            AND specimens >= 20
           THEN week_start END)
    AS onset_week,
  MAX(CASE WHEN rn = 1
           THEN week_start END)
    AS peak_week,
  ROUND(MAX(CASE WHEN rn = 1
                 THEN positivity END), 3)
    AS peak_positivity,
  SUM(flu_all) AS flu_positive,
  SUM(specimens) AS specimens,
  COUNT(*) AS weeks_reported
FROM ranked
GROUP BY iso_year;
