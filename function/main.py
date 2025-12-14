import json
import logging
import uuid
import os

import boto3
import requests

logger = logging.getLogger()
logger.setLevel(logging.INFO)

boto_session = None
docs_table = None
storage_client = None

service_account_access = os.environ['SERVICE_ACCOUNT_ACCESS']
service_account_secret = os.environ['SERVICE_ACCOUNT_SECRET']
zone = os.environ['ZONE']
db_url = os.environ['DB_URL']
table_name = os.environ['TABLE_NAME']
bucket = os.environ['S3_BUCKET']


def generate_unique_key() -> str:
    return str(uuid.uuid4())


def download_file(url):
    try:
        logger.info(f"Downloading file from URL: {url}")
        response = requests.get(url, timeout=30, verify=False)
        response.raise_for_status()
        return response.content
    except requests.RequestException:
        logger.exception("Failed to download file")
        return None


def get_boto_session():
    global boto_session
    if boto_session is not None:
        return boto_session

    boto_session = boto3.Session(
        aws_access_key_id=service_account_access, aws_secret_access_key=service_account_secret
    )
    return boto_session


def get_storage_client():
    global storage_client
    if storage_client is not None:
        return storage_client

    storage_client = get_boto_session().client(
        service_name="s3",
        endpoint_url="https://storage.yandexcloud.net",
        region_name=zone,
    )
    return storage_client


def get_docs_table():
    global docs_table
    if docs_table is not None:
        return docs_table

    docs_table = boto3.resource(
        "dynamodb",
        endpoint_url=db_url,
        region_name=zone,
        aws_access_key_id=service_account_access,
        aws_secret_access_key=service_account_secret
    ).Table(table_name)
    return docs_table


def handler(event, context):
    for msg in event["messages"]:
        body = json.loads(msg["details"]["message"]["body"])
        doc_name = body["name"]
        doc_url = body["url"]
        
        doc_sections = doc_name.split('.')
        if len(doc_sections) == 1:
            doc_ext = ""
        else:
            doc_ext = f".{doc_sections[-1]}"
        
        doc_id = generate_unique_key() + doc_ext
        doc_data = download_file(doc_url)
        if not doc_data:
            return {
                "statusCode": 500,
                "body": json.dumps({"error": "Failed to download file"}),
            }

        logger.info(f"Uploading object '{doc_name}' with id {doc_id}")
        try:
            get_storage_client().put_object(Bucket=bucket, Key=doc_id, Body=doc_data)
        except Exception:
            logger.exception(f"Failed to upload file {doc_id}")
            return {
                "statusCode": 500,
                "body": json.dumps({"error": "Failed to upload file"}),
            }

        logger.info(f"Saving metadata for document '{doc_name}' with id {doc_id}")
        try:
            get_docs_table().put_item(
                Item={"id": doc_id, "name": doc_name, "url": doc_url}
            )
        except Exception:
            logger.exception(f"Failed to save metadata for file {doc_id}")
            return {
                "statusCode": 500,
                "body": json.dumps({"error": "Failed to save metadata for file"}),
            }

        logger.info(f"Successfully processed document '{doc_name}' ({doc_id})")
        return {
            "statusCode": 200,
            "body": json.dumps(
                {
                    "id": doc_id,
                }
            ),
        }
