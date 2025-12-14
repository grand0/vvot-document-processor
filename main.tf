# Variables
variable "cloud_id" {
  type        = string
  description = "Yandex Cloud ID"
}

variable "folder_id" {
  type        = string
  description = "Yandex Cloud Folder ID"
}

variable "zone" {
  description = "Availability zone"
  type        = string
  default     = "ru-central1-d"
}

# Terraform Setup
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    yandex = {
      source = "yandex-cloud/yandex"
    }
  }
}

provider "yandex" {
  cloud_id  = var.cloud_id
  folder_id = var.folder_id
  zone      = var.zone
}

# Service Account
resource "yandex_iam_service_account" "sa_worker" {
  name = "vvot03-sa-docsprocessing-worker"
}

resource "yandex_resourcemanager_folder_iam_binding" "iam_functions_role" {
  folder_id = var.folder_id
  role      = "functions.admin"
  members   = ["serviceAccount:${yandex_iam_service_account.sa_worker.id}"]
}

resource "yandex_resourcemanager_folder_iam_binding" "iam_storage_role" {
  folder_id = var.folder_id
  role      = "storage.admin"
  members   = ["serviceAccount:${yandex_iam_service_account.sa_worker.id}"]
}

resource "yandex_resourcemanager_folder_iam_binding" "iam_ymq_role" {
  folder_id = var.folder_id
  role      = "ymq.admin"
  members   = ["serviceAccount:${yandex_iam_service_account.sa_worker.id}"]
}

resource "yandex_resourcemanager_folder_iam_binding" "iam_ydb_role" {
  folder_id = var.folder_id
  role      = "ydb.admin"
  members   = ["serviceAccount:${yandex_iam_service_account.sa_worker.id}"]
}

resource "yandex_resourcemanager_folder_iam_binding" "iam_api_role" {
  folder_id = var.folder_id
  role      = "api-gateway.admin"
  members   = ["serviceAccount:${yandex_iam_service_account.sa_worker.id}"]
}

resource "yandex_iam_service_account_static_access_key" "sa_static_key" {
  service_account_id = yandex_iam_service_account.sa_worker.id
  description        = "s3, ydb capabilities"
}

# Storage Bucket
resource "yandex_storage_bucket" "docs_bucket" {
  bucket   = "docsprocessing-bucket"
  max_size = 268435456
  force_destroy = true
  folder_id = var.folder_id
}

# DB
resource "yandex_ydb_database_serverless" "db" {
  name = "docsprocessing-db"
  serverless_database {
    storage_size_limit = 2
  }
}

provider "aws" {
  region = var.zone
  endpoints {
    dynamodb = yandex_ydb_database_serverless.db.document_api_endpoint
  }
  
  access_key = yandex_iam_service_account_static_access_key.sa_static_key.access_key
  secret_key = yandex_iam_service_account_static_access_key.sa_static_key.secret_key

  skip_credentials_validation = true
  skip_metadata_api_check = true
  skip_region_validation = true
  skip_requesting_account_id = true
}

resource "aws_dynamodb_table" "docs_table" {
  depends_on = [ 
    yandex_resourcemanager_folder_iam_binding.iam_ydb_role
  ]
  
  name = "docs"
  billing_mode = "PAY_PER_REQUEST"
  hash_key = "id"
  
  attribute {
    name = "id"
    type = "S"
  }
}

# Message Queue
resource "yandex_message_queue" "queue" {
  depends_on = [ 
    yandex_resourcemanager_folder_iam_binding.iam_ymq_role
  ]
  
  name       = "docsprocessing-queue"
  access_key = yandex_iam_service_account_static_access_key.sa_static_key.access_key
  secret_key = yandex_iam_service_account_static_access_key.sa_static_key.secret_key
}

# Cloud Function
locals {
  code_archive_name = "function.zip"
}

resource "null_resource" "code_archive" {
  provisioner "local-exec" {
    command = "zip -jr ${local.code_archive_name} function"
  }
}

resource "yandex_function" "function" {
  depends_on = [
    null_resource.code_archive,
    yandex_resourcemanager_folder_iam_binding.iam_functions_role
  ]

  name               = "docs-processing"
  entrypoint         = "main.handler"
  memory             = "128"
  runtime            = "python312"
  execution_timeout  = "90"
  user_hash          = timestamp()
  service_account_id = yandex_iam_service_account.sa_worker.id
  environment = {
    SERVICE_ACCOUNT_ACCESS = yandex_iam_service_account_static_access_key.sa_static_key.access_key
    SERVICE_ACCOUNT_SECRET = yandex_iam_service_account_static_access_key.sa_static_key.secret_key
    ZONE                   = var.zone
    DB_URL                 = yandex_ydb_database_serverless.db.document_api_endpoint
    TABLE_NAME             = aws_dynamodb_table.docs_table.name
    S3_BUCKET              = yandex_storage_bucket.docs_bucket.bucket
  }
  content {
    zip_filename = local.code_archive_name
  }
}

resource "yandex_function_trigger" "msg_trigger" {
  depends_on = [ 
    yandex_resourcemanager_folder_iam_binding.iam_functions_role,
    yandex_resourcemanager_folder_iam_binding.iam_ymq_role
  ]
  
  name = "docsprocessing-upload-msg-trigger"
  function {
    id                 = yandex_function.function.id
    service_account_id = yandex_iam_service_account.sa_worker.id
  }
  message_queue {
    batch_cutoff       = 0
    queue_id           = yandex_message_queue.queue.arn
    service_account_id = yandex_iam_service_account.sa_worker.id
    batch_size         = 3
  }
}

# API Gateway
resource "yandex_api_gateway" "api_gateway" {
  depends_on = [ 
    yandex_resourcemanager_folder_iam_binding.iam_functions_role,
    yandex_resourcemanager_folder_iam_binding.iam_ymq_role,
    yandex_resourcemanager_folder_iam_binding.iam_storage_role,
    yandex_resourcemanager_folder_iam_binding.iam_ydb_role,
    yandex_resourcemanager_folder_iam_binding.iam_api_role
  ]
  
  name = "docsprocessing-api"
  variables = {
    folder_id = var.folder_id
    service_account_id = yandex_iam_service_account.sa_worker.id
    queue_url = yandex_message_queue.queue.id
    database_url = yandex_ydb_database_serverless.db.database_path
    table_name = aws_dynamodb_table.docs_table.name
    bucket = yandex_storage_bucket.docs_bucket.bucket
  }
  spec = file("${path.module}/api.yaml")
}
