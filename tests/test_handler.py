import os
import importlib
import sys

import boto3
from moto import mock_aws


@mock_aws
def test_lambda_runs_and_counts_candidates():
    os.environ["REGION"] = "us-west-2"
    os.environ["RETENTION_DAYS"] = "0"
    os.environ["DRY_RUN"] = "true"
    os.environ["SKIP_TAG_KEY"] = "DoNotDelete"

    sys.path.append("lambda")
    import handler
    importlib.reload(handler)

    ec2 = boto3.client("ec2", region_name="us-west-2")
    vol_id = ec2.create_volume(Size=1, AvailabilityZone="us-west-2a")["VolumeId"]

    snap1 = ec2.create_snapshot(VolumeId=vol_id, Description="snap1")["SnapshotId"]
    _snap2 = ec2.create_snapshot(VolumeId=vol_id, Description="snap2")["SnapshotId"]

    ec2.create_tags(Resources=[snap1], Tags=[{"Key": "DoNotDelete", "Value": "true"}])

    result = handler.lambda_handler({}, {})

    assert result["skipped"] >= 1
    assert result["candidates"] >= 1
