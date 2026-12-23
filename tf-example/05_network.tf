resource "aws_vpc" "vpc" {
  cidr_block           = var.env_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true # EKS needs both

  tags = { Name = "${local.name_prefix}-vpc" }
}

# Nodes and pods. No public IPs, they go out through NAT.
resource "aws_subnet" "private" {
  for_each = local.cidr.private

  vpc_id            = aws_vpc.vpc.id
  availability_zone = each.key
  cidr_block        = each.value

  tags = {
    Name                              = "${local.name_prefix}-private-${each.key}"
    "kubernetes.io/role/internal-elb" = "1" # where Kubernetes puts internal load balancers
  }
}

# Load balancers and NAT gateways only
resource "aws_subnet" "public" {
  for_each = local.cidr.public

  vpc_id            = aws_vpc.vpc.id
  availability_zone = each.key
  cidr_block        = each.value

  tags = {
    Name                     = "${local.name_prefix}-public-${each.key}"
    "kubernetes.io/role/elb" = "1" # where Kubernetes puts public load balancers
  }
}

# Where the EKS control plane reaches into the VPC. Own subnets, so pods can't use up the IPs an upgrade needs.
# No route table of their own: the VPC's main one only routes locally.
resource "aws_subnet" "control_plane" {
  for_each = local.cidr.control_plane

  vpc_id            = aws_vpc.vpc.id
  availability_zone = each.key
  cidr_block        = each.value

  tags = { Name = "${local.name_prefix}-control-plane-${each.key}" }
}

# RDS. Only routed inside the VPC, like the control plane subnets.
resource "aws_subnet" "database" {
  for_each = local.cidr.database

  vpc_id            = aws_vpc.vpc.id
  availability_zone = each.key
  cidr_block        = each.value

  tags = { Name = "${local.name_prefix}-database-${each.key}" }
}

# No rules, so nothing that lands in the default group by accident can talk to anything
resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.vpc.id
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.vpc.id

  tags = { Name = "${local.name_prefix}-igw" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.vpc.id

  tags = { Name = "${local.name_prefix}-public" }
}

resource "aws_route" "public" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.igw.id
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

# Static so partners can allowlist them.
# No prevent_destroy, so enable_nat = false can still drop them. Add it once partners allowlist these.
resource "aws_eip" "nat" {
  for_each = toset(local.nat_zones)

  domain = "vpc"

  tags = { Name = "${local.name_prefix}-nat-${each.key}" }
}

# One per zone in prod, so losing a zone doesn't cut off the others
resource "aws_nat_gateway" "nat" {
  for_each = toset(local.nat_zones)

  allocation_id = aws_eip.nat[each.key].id
  subnet_id     = aws_subnet.public[each.key].id

  tags = { Name = "${local.name_prefix}-nat-${each.key}" }

  # Nothing here references the internet gateway, so the order has to be explicit
  depends_on = [aws_internet_gateway.igw]
}

resource "aws_route_table" "private" {
  for_each = local.cidr.private

  vpc_id = aws_vpc.vpc.id

  tags = { Name = "${local.name_prefix}-private-${each.key}" }
}

resource "aws_route" "private" {
  for_each = var.enable_nat ? toset(local.zones) : toset([])

  route_table_id         = aws_route_table.private[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.nat[contains(local.nat_zones, each.key) ? each.key : local.nat_zones[0]].id
}

resource "aws_route_table_association" "private" {
  for_each = aws_subnet.private

  subnet_id      = each.value.id
  route_table_id = aws_route_table.private[each.key].id

  depends_on = [aws_route.private] # 06_eks.tf relies on this: an associated subnet already has its way out
}

# Free, and keeps S3 traffic (image layers) off the NAT gateways, which bill per GB
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.vpc.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [for table in aws_route_table.private : table.id]

  tags = { Name = "${local.name_prefix}-s3" }
}

# Flow logs: who talked to whom, for when something looks wrong. S3 is much cheaper than CloudWatch for this.
resource "aws_s3_bucket" "flow_logs" {
  bucket = local.flow_logs_bucket
}

resource "aws_s3_bucket_public_access_block" "flow_logs" {
  bucket                  = aws_s3_bucket.flow_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  rule {
    id     = "expire"
    status = "Enabled"

    filter {}

    expiration {
      days = local.is_prod ? 90 : 30
    }
  }
}

data "aws_iam_policy_document" "flow_logs" {
  statement {
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.flow_logs.arn}/*"]

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.account_id]
    }
  }

  statement {
    actions   = ["s3:GetBucketAcl", "s3:ListBucket"]
    resources = [aws_s3_bucket.flow_logs.arn]

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.account_id]
    }
  }
}

resource "aws_s3_bucket_policy" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id
  policy = data.aws_iam_policy_document.flow_logs.json

  depends_on = [aws_s3_bucket_public_access_block.flow_logs]
}

resource "aws_flow_log" "vpc" {
  vpc_id               = aws_vpc.vpc.id
  traffic_type         = "ALL"
  log_destination_type = "s3"
  log_destination      = aws_s3_bucket.flow_logs.arn

  tags = { Name = "${local.name_prefix}-vpc" }

  depends_on = [aws_s3_bucket_policy.flow_logs]
}
