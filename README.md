# aws-flunet-pipeline

A small serverless pipeline on AWS that collects South Africa's
weekly influenza surveillance data from the World Health
Organization (WHO) FluNet database every Monday, keeps each
download as a dated snapshot in S3, and makes it queryable with SQL
in Athena.

Write-up: [Serverless AWS Pipeline for WHO FluNet
Data](https://devonallies.co.za/projects/aws-flunet-pipeline/)

## Architecture

```mermaid
flowchart LR
    W["WHO FluMart API<br/>South Africa (ZAF)"]
    E["EventBridge rule<br/>flunet-weekly<br/>Mondays 08:00 SAST"]
    L["Lambda<br/>flunet-ingest<br/>Python, arm64<br/>256 MB, 1 min"]
    S["S3 bucket<br/>raw/ingest_date=YYYY-MM-DD/<br/>flunet_zaf.csv"]
    A["Athena database flunet<br/>raw_flunet (all strings)"]
    V1["vw_weekly<br/>typed, latest snapshot"]
    V2["vw_season_summary<br/>one row per year"]
    E -->|triggers| L
    W -->|CSV| L
    L -->|PutObject| S
    S --> A --> V1 --> V2
```

| Part | Setting |
|---|---|
| Region | eu-north-1 (Stockholm) |
| Schedule | EventBridge rule `flunet-weekly`, `cron(0 6 ? * MON *)`: 06:00 UTC, which is 08:00 SAST, every Monday |
| Function | Lambda `flunet-ingest`, Python, arm64, 256 MB, 1-minute timeout, environment variable `BUCKET` |
| Storage | S3 bucket `devon-flunet-datalake-7342`, one file per run at `raw/ingest_date=YYYY-MM-DD/flunet_zaf.csv` |
| Query | Athena database `flunet`: the table `raw_flunet` and two views |

## Repository contents

| File | What it is |
|---|---|
| `lambda/lambda_function.py` | The Lambda handler: downloads the CSV and writes it to S3 |
| `iam/flunet-write-raw.json` | The inline policy on the function's execution role |
| `sql/01_raw_flunet.sql` | The raw (bronze) table: 53 string columns, partitioned by `ingest_date` |
| `sql/02_vw_weekly.sql` | Typed weekly view of the latest snapshot, with positivity |
| `sql/03_vw_season_summary.sql` | One row per ISO year: onset, peak, totals |

## Security

The function's execution role follows least privilege. It has only:

- **AWSLambdaBasicExecutionRole** (AWS managed), so the function
  can write its logs to CloudWatch;
- **flunet-write-raw** (inline, in `iam/`): `s3:PutObject` on
  `raw/*` in this one bucket. The function can add files to the
  raw folder, and nothing else: it can't read, list or delete
  objects, or touch any other bucket.

When I first created the role, it also had the broad
**PowerUserAccess** policy attached. I removed it, so a bug or a
compromised function can't reach anything beyond the raw folder.

## Cost

- **Lambda:** the first run took about 0.1 seconds and used 100 MB
  of its 256 MB. Four or five runs a month are far inside Lambda's
  free tier of one million requests and 400,000 GB-seconds a month.
- **S3:** each snapshot is about 0.25 MB. S3 has no always-free
  allowance (new accounts get Free Tier credits instead), but at
  this size storage costs a fraction of a cent a month.
- **Athena:** queries scan about 0.2–0.5 MB. Athena bills $5 per TB
  scanned with a 10 MB minimum per query, so each query costs
  about $0.00005.
- **Guard rails:** a zero-spend budget alert, and a 100 MB
  per-query data scan limit on the Athena workgroup.

## Design choices

- **An all-string raw table, then typed views.** The raw (bronze)
  table stores every column as text, exactly as WHO sends it, so
  an unexpected value can never make a load fail. The views cast
  types with `TRY_CAST`, which turns a bad value into NULL instead
  of an error.
- **Partition projection.** Athena works out the `ingest_date`
  partitions from the table properties, so each new weekly folder
  is queryable as soon as it lands, with no `MSCK REPAIR` or
  crawler.
- **Snapshots, but only the latest is read.** Every run keeps a
  full copy of the series, so changes WHO makes to past weeks are
  preserved. `vw_weekly` reads only the newest snapshot, so the
  same week is never counted twice.
- **OpenCSVSerde** for the raw table, because some text fields
  are quoted and contain commas.

## Data quality (first snapshot, 2026-12-01)

Profiling the first snapshot (1,397 rows in `raw_flunet`) found:

- **One continuous series, with a method change in 2022.**
  `origin_source` is `NOTDEFINED` from 1997-01-20 to 2021-12-27
  (1,098 weeks) and `SENTINEL` from 2022-01-03 to 2026-11-16
  (255 weeks), with one row per week and no overlap. From 2022 the
  data comes from sentinel sites only.
- **44 rows with no date or counts.** WHO's file has 1,353 weekly
  records, but 12 of their weekly report comments (`wcr_comment`)
  contain line breaks. OpenCSVSerde reads each line as a new row,
  so the rest of each comment becomes a row of its own: 44 in all.
  `vw_weekly` filters them out. The 12 affected weeks keep their
  dates and counts, because `wcr_comment` is column 47 of 53, after
  the counts; only the comment and the 6 columns after it are cut.
  For the same reason, the function's log line reports 1,397 rows,
  not 1,353: it counts lines, not records.
- **Blank totals in weeks with no positives.** `inf_all` is blank
  in 375 of the 1,353 weeks. In every one of them there were no
  positives, so the season totals are correct, but `vw_weekly`
  shows positivity as NULL rather than 0 for those weeks.
- **Unreliable early years.** 1997 reports 130 positives from 123
  specimens, which is impossible; 1998 has no specimen counts;
  before about 2005 most years report only 17–38 weeks; and testing
  volume rises sharply in 2009. Analyses should start in 2009 or
  2010.

## What the seasons show

From `vw_season_summary`:

- **Timing:** onset is typically late April to May, and the peak
  falls between late May and August.
- **Earlier peaks recently:** 2023, 2024 and 2025 peaked in late
  May or early June. From 2010 to 2017, peaks ranged from early
  June to late August.
- **2020 and 2021:** 2020 peaked in February, then positives almost
  stopped during the COVID-19 pandemic (157 for the whole year).
  2021 had a late season, from September to November.
- **2009**, the year of the H1N1 pandemic, had the most positives:
  2,432.

The 10% positivity onset threshold is a simple rule of thumb, not
the method South Africa's National Institute for Communicable
Diseases (NICD) uses: NICD sets its epidemic thresholds with the
Moving Epidemic Method (MEM). The simple rule can be fooled by a
single early week; in 2011 it dates the onset to 3 January.

Sources: NICD, [*Influenza Surveillance in South Africa:
2025*](https://www.spotlightnsp.co.za/wp-content/uploads/2026/03/influenza-surveillance-in-sa_2025.pdf)
(the MEM is described in its methods); Vega et al. (2013),
[Influenza surveillance in Europe: establishing epidemic thresholds
by the Moving Epidemic Method](https://doi.org/10.1111/j.1750-2659.2012.00422.x),
*Influenza and Other Respiratory Viruses* 7(4): 546–558.

## How to reproduce

All in region eu-north-1:

1. **S3:** create a bucket (bucket names are global, so choose your
   own name and change it in `iam/flunet-write-raw.json` and
   `sql/01_raw_flunet.sql`).
2. **IAM:** create an execution role for Lambda with the
   `AWSLambdaBasicExecutionRole` managed policy and the inline
   policy in `iam/flunet-write-raw.json`.
3. **Lambda:** create a Python function on arm64 with 256 MB and a
   1-minute timeout, using that role. Paste in
   `lambda/lambda_function.py` and set the environment variable
   `BUCKET` to your bucket name. Run it once with a test event to
   create the first snapshot.
4. **EventBridge:** create a schedule rule with
   `cron(0 6 ? * MON *)` that targets the function.
5. **Athena:** set a query result location, create the database
   (`CREATE DATABASE flunet;`), then run the files in `sql/` in
   order: `01`, `02`, `03`.

## Status

The pipeline went live on 2026-12-01, and the one snapshot so far
comes from a manual test run. The first scheduled run is Monday
2026-12-07, so there is no history of weekly snapshots yet.

## Data and acknowledgement

Data: World Health Organization, *FluNet: Global Influenza
Surveillance and Response System (GISRS) virological data*, 2026,
accessed 1 December 2026, through WHO's FluMart API. The South
African data is reported to FluNet by South Africa. Used under
[WHO's terms for its
datasets](https://www.who.int/about/policies/publishing/data-policy/terms-and-conditions).
The data itself isn't stored in this repository.
