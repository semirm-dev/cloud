resource "aws_db_subnet_group" "main" {
  name       = "${local.name_prefix}-postgres"
  subnet_ids = [for subnet in aws_subnet.database : subnet.id]
}

resource "aws_security_group" "db" {
  name        = "${local.name_prefix}-postgres"
  description = "Postgres, reachable from the cluster only"
  vpc_id      = aws_vpc.vpc.id
}

resource "aws_vpc_security_group_ingress_rule" "db" {
  security_group_id            = aws_security_group.db.id
  referenced_security_group_id = module.eks_cluster.security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_db_parameter_group" "main" {
  name_prefix = "${local.name_prefix}-postgres-"
  family      = "postgres16"

  parameter {
    name  = "rds.force_ssl" # TLS only
    value = "1"
  }

  lifecycle {
    create_before_destroy = true # The database uses it, so a new one must exist before the old one can go
  }
}

# A new suffix each time the env is rebuilt: AWS rejects a final snapshot name that already exists
resource "random_id" "final_snapshot" {
  byte_length = 4
}

resource "aws_db_instance" "main" {
  identifier     = "${local.name_prefix}-postgres"
  engine         = "postgres"
  engine_version = "16" # minor versions follow automatically
  instance_class = local.is_prod ? "db.m7g.large" : "db.t4g.medium"
  multi_az       = local.is_prod # a standby in another zone
  db_name        = "orders"

  storage_type          = "gp3"
  allocated_storage     = 50
  max_allocated_storage = 500 # grows by itself up to here
  storage_encrypted     = true

  username                            = "postgres"
  manage_master_user_password         = true # generated and rotated in Secrets Manager, never in state
  iam_database_authentication_enabled = true # services log in with their IAM role, see 08_services.tf

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.db.id]
  parameter_group_name   = aws_db_parameter_group.main.name
  publicly_accessible    = false

  backup_retention_period = local.is_prod ? 30 : 7 # days, with point-in-time recovery
  backup_window           = "02:00-02:30"
  maintenance_window      = "sun:03:00-sun:04:00"
  copy_tags_to_snapshot   = true

  performance_insights_enabled = true # slow-query and load breakdown, 7 days are free

  deletion_protection       = local.is_prod # API-level: also blocks deletes from the console and CLI
  skip_final_snapshot       = false
  final_snapshot_identifier = "${local.name_prefix}-postgres-final-${random_id.final_snapshot.hex}"

  lifecycle {
    prevent_destroy = true # Must be a literal, so it applies to dev too
  }
}

# Created by the kms/ folder. Keys are regional, so the copies need one of their own.
data "aws_kms_alias" "db_backups" {
  count    = local.is_prod ? 1 : 0
  provider = aws.dr

  name = "alias/${local.name_prefix}-db-backups"
}

# Lands in eu-west-1 because of the aliased provider: prod can be restored there if the main region is down
resource "aws_db_instance_automated_backups_replication" "dr" {
  count    = local.is_prod ? 1 : 0
  provider = aws.dr

  source_db_instance_arn = aws_db_instance.main.arn
  kms_key_id             = data.aws_kms_alias.db_backups[0].target_key_arn
  retention_period       = 14
}
