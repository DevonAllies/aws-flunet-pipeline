import datetime
import os
import urllib.request

import boto3

s3 = boto3.client("s3")
BUCKET = os.environ["BUCKET"]

URL = (
    "https://xmart-api-public.who.int"
    "/FLUMART/VIW_FNT"
    "?$format=csv"
    "&$filter=COUNTRY_CODE%20eq%20%27ZAF%27"
)


def lambda_handler(event, context):
    with urllib.request.urlopen(
        URL, timeout=50
    ) as response:
        body = response.read()

    today = datetime.date.today().isoformat()
    key = (
        f"raw/ingest_date={today}/"
        "flunet_zaf.csv"
    )

    s3.put_object(
        Bucket=BUCKET,
        Key=key,
        Body=body,
        ContentType="text/csv",
    )

    rows = body.count(b"\n") - 1
    print(f"Saved {rows} rows to "
          f"s3://{BUCKET}/{key}")
    return {"key": key, "rows": rows}
