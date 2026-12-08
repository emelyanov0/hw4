import os
import json
import time
import socket
import boto3

from datetime import datetime, timezone
from botocore.exceptions import ClientError

queue_url = os.environ["QUEUE_URL"]
bucket = os.environ["BUCKET_NAME"]
worker_id = socket.gethostname()

sqs = boto3.client(
    "sqs",
    endpoint_url="https://message-queue.api.cloud.yandex.net",
    region_name="ru-central1"
)

s3 = boto3.client(
    "s3",
    endpoint_url="https://storage.yandexcloud.net",
    region_name="ru-central1"
)

print("Worker started:", worker_id, flush=True)

while True:
    try:
        response = sqs.receive_message(
            QueueUrl=queue_url,
            MaxNumberOfMessages=1,
            WaitTimeSeconds=20,
            VisibilityTimeout=120,
            AttributeNames=["ApproximateReceiveCount"]
        )

        for message in response.get("Messages", []):
            task = json.loads(message["Body"])
            task_id = task["task_id"]
            duration = task["duration"]
            attempts = int(message["Attributes"]["ApproximateReceiveCount"])

            print("Started:", task_id, worker_id, attempts, flush=True)

            time.sleep(duration)

            result = {
                "task_id": task_id,
                "worker_id": worker_id,
                "duration": duration,
                "status": "completed",
                "attempts": attempts,
                "completed_at": datetime.now(timezone.utc).isoformat()
            }

            try:
                s3.put_object(
                    Bucket=bucket,
                    Key=task_id + ".json",
                    Body=json.dumps(result).encode(),
                    ContentType="application/json",
                    IfNoneMatch="*"
                )
            except ClientError as error:
                if error.response["ResponseMetadata"]["HTTPStatusCode"] != 412:
                    raise

                print("Result already exists:", task_id, flush=True)

            sqs.delete_message(
                QueueUrl=queue_url,
                ReceiptHandle=message["ReceiptHandle"]
            )

            print("Completed:", task_id, flush=True)

    except Exception as error:
        print("Error:", error, flush=True)
        time.sleep(5)

