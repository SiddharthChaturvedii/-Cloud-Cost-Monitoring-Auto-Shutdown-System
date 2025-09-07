
import os
import boto3
import datetime
import json

REGION       = os.getenv("REGION", "ap-south-1")
DRY_RUN      = os.getenv("DRY_RUN", "true").lower() == "true"
TAG_KEY      = os.getenv("TAG_KEY", "AutoStop")
TAG_VALUE    = os.getenv("TAG_VALUE", "true")
SNS_ARN      = os.getenv("SNS_TOPIC_ARN")
OPTIONAL_EBS = os.getenv("OPTIONAL_EBS", "false").lower() == "true"
OPTIONAL_EIP = os.getenv("OPTIONAL_EIP", "false").lower() == "true"

ec2 = boto3.client("ec2", region_name=REGION)
rds = boto3.client("rds", region_name=REGION)
sns = boto3.client("sns", region_name=REGION)

def publish(msg, subject="Auto-Shutdown Report"):
    print(subject + ": " + msg)
    if SNS_ARN:
        sns.publish(TopicArn=SNS_ARN, Subject=subject[:100], Message=msg)

def find_tag(tags, key):
    for t in tags or []:
        if t.get('Key','').lower() == key.lower():
            return t.get('Value','')
    return ""

def stop_ec2():
    to_stop = []
    paginator = ec2.get_paginator('describe_instances')
    for page in paginator.paginate(
        Filters=[{'Name':'instance-state-name','Values':['running']}]
    ):
        for r in page['Reservations']:
            for i in r['Instances']:
                tags = i.get('Tags', [])
                if find_tag(tags, TAG_KEY).lower() == TAG_VALUE.lower() and                    find_tag(tags, 'ExcludeFromAutoStop').lower() != 'true':
                    to_stop.append(i['InstanceId'])
    if to_stop:
        if DRY_RUN:
            publish(f"[EC2] Would stop: {to_stop}")
        else:
            ec2.stop_instances(InstanceIds=to_stop)
            publish(f"[EC2] Stopped: {to_stop}")
    else:
        publish("[EC2] Nothing to stop")

def stop_rds():
    to_stop = []
    for db in rds.describe_db_instances()['DBInstances']:
        arn = db['DBInstanceArn']
        # Skip if not available for stop (e.g., Aurora, Multi-AZ)
        if db.get('MultiAZ', False): 
            continue
        if db['DBInstanceStatus'] == 'available':
            # Pull tags
            tags = rds.list_tags_for_resource(ResourceName=arn)['TagList']
            if find_tag(tags, TAG_KEY).lower() == TAG_VALUE.lower() and                find_tag(tags, 'ExcludeFromAutoStop').lower() != 'true':
                to_stop.append(db['DBInstanceIdentifier'])
    for dbid in to_stop:
        if DRY_RUN:
            publish(f"[RDS] Would stop: {dbid}")
        else:
            rds.stop_db_instance(DBInstanceIdentifier=dbid)
            publish(f"[RDS] Stopped: {dbid}")
    if not to_stop:
        publish("[RDS] Nothing to stop")

def cleanup_unattached():
    if OPTIONAL_EBS:
        vols = ec2.describe_volumes(Filters=[{'Name':'status','Values':['available']}])['Volumes']
        old = []
        cutoff = datetime.datetime.utcnow() - datetime.timedelta(days=7)
        for v in vols:
            if v['CreateTime'].replace(tzinfo=None) < cutoff:
                old.append(v['VolumeId'])
        if old:
            if DRY_RUN:
                publish(f"[EBS] Would delete: {old}")
            else:
                for vid in old:
                    try:
                        snap = ec2.create_snapshot(VolumeId=vid, Description='Pre-delete snapshot by auto-shutdown')
                        ec2.delete_volume(VolumeId=vid)
                        publish(f"[EBS] Snapshotted and deleted {vid}")
                    except Exception as e:
                        publish(f"[EBS] Failed {vid}: {e}")
        else:
            publish("[EBS] No old unattached volumes")

    if OPTIONAL_EIP:
        addrs = ec2.describe_addresses()['Addresses']
        free = [a['AllocationId'] for a in addrs if 'InstanceId' not in a and 'NetworkInterfaceId' not in a]
        if free:
            if DRY_RUN:
                publish(f"[EIP] Would release: {free}")
            else:
                for aid in free:
                    try:
                        ec2.release_address(AllocationId=aid)
                        publish(f"[EIP] Released {aid}")
                    except Exception as e:
                        publish(f"[EIP] Failed {aid}: {e}")
        else:
            publish("[EIP] None to release")

def lambda_handler(event, context):
    publish("Starting run (DRY_RUN=%s, Region=%s)" % (DRY_RUN, REGION), "Auto-Shutdown Start")
    stop_ec2()
    stop_rds()
    cleanup_unattached()
    publish("Run complete", "Auto-Shutdown Complete")
    return {"status":"ok"}
