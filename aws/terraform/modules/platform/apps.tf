# Diagrams: AWS IAM, AWS Secrets, AWS Databases (how the app logs in)
# Each app gets a role through its service account apps/<name>, and only what var.apps asks for.

resource "aws_iam_role" "app" {
  for_each           = var.apps
  name               = "${var.env}-app-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.pod_assume.json
}

resource "aws_eks_pod_identity_association" "app" {
  for_each        = var.apps
  cluster_name    = aws_eks_cluster.eks.name
  namespace       = "apps"
  service_account = each.key
  role_arn        = aws_iam_role.app[each.key].arn
}

# Logs in to Postgres as a user with the app's name, without a password.
resource "aws_iam_role_policy" "app_database" {
  for_each = { for name, app in var.apps : name => app if app.database }
  name     = "database"
  role     = aws_iam_role.app[each.key].name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "rds-db:connect"
      Resource = "arn:aws:rds-db:${var.region}:${aws_vpc.vpc.owner_id}:dbuser:${aws_db_instance.pg.resource_id}/${each.key}"
    }]
  })
}

resource "aws_iam_role_policy" "app_uploads" {
  for_each = { for name, app in var.apps : name => app if app.uploads }
  name     = "uploads"
  role     = aws_iam_role.app[each.key].name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:GetObject", "s3:PutObject"]
      Resource = "${aws_s3_bucket.uploads.arn}/*"
    }]
  })
}

# ---------------------------------------------------------------- Secrets
# External Secrets Operator copies everything named <env>/... into the cluster, see pod-identity.tf.

# Generated here, seen by nobody, not in the state. Rotate it by raising signing_key_version.
ephemeral "random_password" "signing_key" {
  length  = 64
  special = false
}

resource "aws_secretsmanager_secret" "signing_key" {
  name = "${var.env}/signing-key"
}

resource "aws_secretsmanager_secret_version" "signing_key" {
  secret_id                = aws_secretsmanager_secret.signing_key.id
  secret_string_wo         = ephemeral.random_password.signing_key.result
  secret_string_wo_version = var.signing_key_version
}

# From someone else, like an SMTP password. Empty here, a person puts the value in once.
resource "aws_secretsmanager_secret" "manual" {
  for_each = var.manual_secrets
  name     = "${var.env}/${each.key}"
}

# ---------------------------------------------------------------- Uploads

resource "aws_s3_bucket" "uploads" {
  bucket = "${var.account}-uploads"
}

resource "aws_s3_bucket_public_access_block" "uploads" {
  bucket                  = aws_s3_bucket.uploads.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  versioning_configuration {
    status = "Enabled" # an overwrite or delete keeps the old object
  }
}

# A role in another account that may write uploads. Both sides must agree: it is trusted here, and
# its own account allows it sts:AssumeRole on this role.
resource "aws_iam_role" "uploads_writer" {
  count = var.uploads_writer_role_arn == null ? 0 : 1
  name  = "${var.env}-uploads-writer"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { AWS = var.uploads_writer_role_arn }
    }]
  })
}

resource "aws_iam_role_policy" "uploads_writer" {
  count = var.uploads_writer_role_arn == null ? 0 : 1
  name  = "uploads"
  role  = aws_iam_role.uploads_writer[0].name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "s3:PutObject"
      Resource = "${aws_s3_bucket.uploads.arn}/*"
    }]
  })
}
