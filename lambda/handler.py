import os
import logging
from datetime import datetime, timezone, timedelta

import boto3
from botocore.exceptions import ClientError

logger = logging.getLogger()
logger.setLevel(logging.INFO)

RETENTION_DAYS = int(os.getenv("RETENTION_DAYS", "365"))
DRY_RUN = os.getenv("DRY_RUN", "true").lower() == "true"
REGION = os.getenv("REGION")
SKIP_TAG_KEY = os.getenv("SKIP_TAG_KEY", "DoNotDelete")


def _has_skip_tag(snapshot: dict) -> bool:
    for t in snapshot.get("Tags", []) or []:
        if t.get("Key") == SKIP_TAG_KEY:
            return True
    return False


def lambda_handler(event, context):
    cutoff = datetime.now(timezone.utc) - timedelta(days=RETENTION_DAYS)
    logger.info(
        "Start snapshot delete. retention_days=%s cutoff_utc=%s dry_run=%s",
        RETENTION_DAYS, cutoff.isoformat(), DRY_RUN
    )

    ec2 = boto3.client("ec2", region_name=REGION) if REGION else boto3.client("ec2")
    paginator = ec2.get_paginator("describe_snapshots")

    candidates = deleted = skipped = failed = 0

    try:
        pages = paginator.paginate(OwnerIds=["self"])
    except ClientError as e:
        logger.exception("DescribeSnapshots failed: %s", e)
        raise

    for page in pages:
        for snap in page.get("Snapshots", []):
            snapshot_id = snap.get("SnapshotId")
            start_time = snap.get("StartTime")

            if not snapshot_id or not start_time:
                continue

            if _has_skip_tag(snap):
                skipped += 1
                continue

            if start_time < cutoff:
                candidates += 1
                logger.info("Deleting snapshot: %s start_time=%s",
                            snapshot_id, start_time.isoformat())

                if DRY_RUN:
                    logger.info("[DRY_RUN] Would delete snapshot: %s", snapshot_id)
                    continue

                try:
                    ec2.delete_snapshot(SnapshotId=snapshot_id)
                    deleted += 1
                    logger.info("Deleted snapshot: %s", snapshot_id)
                except ClientError as e:
                    failed += 1
                    logger.error("Failed deleting %s: %s", snapshot_id, e)

    logger.info("Done. candidates=%d deleted=%d skipped=%d failed=%d",
                candidates, deleted, skipped, failed)

    return {
        "retention_days": RETENTION_DAYS,
        "cutoff_utc": cutoff.isoformat(),
        "dry_run": DRY_RUN,
        "candidates": candidates,
        "deleted": deleted,
        "skipped": skipped,
        "failed": failed,
    }
