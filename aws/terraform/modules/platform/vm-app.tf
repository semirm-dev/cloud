module "vm_app" {
  count  = var.vm_app ? 1 : 0
  source = "../vm-app"

  name            = "${var.env}-vm-app"
  vpc_id          = aws_vpc.vpc.id
  public_subnets  = aws_subnet.public[*].id
  private_subnets = slice(local.private_subnets, 0, local.node_zones)
  certificate_arn = aws_acm_certificate.env[0].arn
  web_acl_arn     = aws_wafv2_web_acl.env[0].arn
  database_sg_id  = aws_security_group.pg.id
  bucket_arn      = aws_s3_bucket.uploads.arn
  zone_id         = aws_route53_zone.env[0].zone_id
  hostname        = "vm.${var.domain}"
}
