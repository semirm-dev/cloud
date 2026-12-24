# Diagram: AWS Databases (B). What CloudNativePG needs from AWS: a bucket for its backups, and a role
# (in pod-identity.tf) for the pods of Cluster "pg" in namespace "db". The database itself is YAML.
# Base backups + WAL archive, written by the Barman Cloud plugin. Retention is set in the
# ObjectStore . The backup role can delete objects (barman prunes old
# backups), so a compromised Postgres pod could too: deleted objects stay restorable for 30 days.
resource "aws_s3_bucket" "pg_backups" {
  count  = var.cnpg_backups ? 1 : 0
  bucket = "${var.account}-pg-backups"
}

resource "aws_s3_bucket_public_access_block" "pg_backups" {
  count                   = var.cnpg_backups ? 1 : 0
  bucket                  = aws_s3_bucket.pg_backups[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "pg_backups" {
  count  = var.cnpg_backups ? 1 : 0
  bucket = aws_s3_bucket.pg_backups[0].id

  versioning_configuration {
    status = "Enabled" # an overwrite or delete keeps the old object
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "pg_backups" {
  count  = var.cnpg_backups ? 1 : 0
  bucket = aws_s3_bucket.pg_backups[0].id

  rule {
    id     = "expire"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 30
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.pg_backups]
}

data "aws_iam_policy_document" "pg_backup" {
  count = var.cnpg_backups ? 1 : 0
  statement {
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.pg_backups[0].arn]
  }
  statement {
    actions   = ["s3:GetObject", "s3:PutObject", "s3:AbortMultipartUpload", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.pg_backups[0].arn}/*"]
  }
}

resource "aws_iam_role_policy" "pg_backup" {
  count  = var.cnpg_backups ? 1 : 0
  name   = "backups"
  role   = aws_iam_role.pod["pg-backup"].name
  policy = data.aws_iam_policy_document.pg_backup[0].json
}
