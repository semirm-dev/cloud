# Diagram: AWS Databases (C). A copy in a second region, a bit behind the primary. If the region
# fails, promote it by hand and point the app at it. It copies mistakes too, so it's no backup.

data "aws_availability_zones" "replica" {
  count  = var.replica == null ? 0 : 1
  region = var.replica.region
  state  = "available"

  filter {
    name   = "zone-type"
    values = ["availability-zone"]
  }
}

# Only routed inside itself. Bring up the app's network here when you need it.
resource "aws_vpc" "replica" {
  count                = var.replica == null ? 0 : 1
  region               = var.replica.region
  cidr_block           = var.replica.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "${var.env}-replica" }
}

resource "aws_default_security_group" "replica" {
  count  = var.replica == null ? 0 : 1
  region = var.replica.region
  vpc_id = aws_vpc.replica[0].id
}

resource "aws_subnet" "replica" {
  count             = var.replica == null ? 0 : 2
  region            = var.replica.region
  vpc_id            = aws_vpc.replica[0].id
  availability_zone = sort(data.aws_availability_zones.replica[0].names)[count.index]
  cidr_block        = cidrsubnet(var.replica.cidr, 2, count.index)

  tags = { Name = "${var.env}-replica-${count.index}" }
}

resource "aws_db_subnet_group" "replica" {
  count      = var.replica == null ? 0 : 1
  region     = var.replica.region
  name       = "${var.env}-pg-replica"
  subnet_ids = aws_subnet.replica[*].id
}

resource "aws_security_group" "replica" {
  count       = var.replica == null ? 0 : 1
  region      = var.replica.region
  name_prefix = "${var.env}-pg-replica-"
  description = "Postgres replica, closed until an app runs in this region"
  vpc_id      = aws_vpc.replica[0].id

  lifecycle {
    create_before_destroy = true
  }
}

# Keys are regional, so the copy needs its own.
resource "aws_kms_key" "replica" {
  count               = var.replica == null ? 0 : 1
  region              = var.replica.region
  description         = "Postgres replica of ${var.env}"
  enable_key_rotation = true
}

resource "aws_db_instance" "replica" {
  count               = var.replica == null ? 0 : 1
  region              = var.replica.region
  identifier          = "${var.env}-pg-replica"
  replicate_source_db = aws_db_instance.pg.arn # the ARN, because it's another region
  instance_class      = aws_db_instance.pg.instance_class

  storage_encrypted     = true
  kms_key_id            = aws_kms_key.replica[0].arn
  max_allocated_storage = 500

  db_subnet_group_name                = aws_db_subnet_group.replica[0].name
  vpc_security_group_ids              = [aws_security_group.replica[0].id]
  publicly_accessible                 = false
  iam_database_authentication_enabled = true

  backup_retention_period = 7 # so it has backups from the moment it's promoted
  deletion_protection     = true
  skip_final_snapshot     = true # it's a copy
}
