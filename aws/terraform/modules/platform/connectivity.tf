# Diagram: AWS Connectivity. Everything here is off until its variable is set.
# A connection alone isn't enough: the other side needs routes back, and security groups must allow
# the traffic. IP ranges must not overlap.

# ---------------------------------------------------------------- VPC peering, one to one

resource "aws_vpc_peering_connection" "peer" {
  for_each      = var.vpc_peers
  vpc_id        = aws_vpc.vpc.id
  peer_vpc_id   = each.value.vpc_id
  peer_owner_id = each.value.account_id # the other account has to accept it

  tags = { Name = "${var.env}-${each.key}" }
}

resource "aws_route" "peer" {
  for_each = { for pair in setproduct(keys(var.vpc_peers), range(3)) : "${pair[0]}-${pair[1]}" => {
    peer = pair[0]
    zone = pair[1]
  } }
  route_table_id            = aws_route_table.private[each.value.zone].id
  destination_cidr_block    = var.vpc_peers[each.value.peer].cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.peer[each.value.peer].id
}

# ---------------------------------------------------------------- Transit Gateway, many networks through one hub

# The gateway belongs to the network account, which shares it through RAM.
resource "aws_ec2_transit_gateway_vpc_attachment" "hub" {
  count              = var.transit_gateway == null ? 0 : 1
  vpc_id             = aws_vpc.vpc.id
  transit_gateway_id = var.transit_gateway.id
  subnet_ids         = local.private_subnets

  tags = { Name = "${var.env}-hub" }
}

resource "aws_route" "hub" {
  for_each = var.transit_gateway == null ? {} : {
    for pair in setproduct(var.transit_gateway.cidrs, range(3)) : "${pair[0]}-${pair[1]}" => {
      cidr = pair[0]
      zone = pair[1]
    }
  }
  route_table_id         = aws_route_table.private[each.value.zone].id
  destination_cidr_block = each.value.cidr
  transit_gateway_id     = var.transit_gateway.id

  depends_on = [aws_ec2_transit_gateway_vpc_attachment.hub]
}

# ---------------------------------------------------------------- Site-to-Site VPN, a data center to this VPC

resource "aws_vpn_gateway" "office" {
  count  = var.office_vpn == null ? 0 : 1
  vpc_id = aws_vpc.vpc.id

  tags = { Name = "${var.env}-office" }
}

resource "aws_customer_gateway" "office" {
  count      = var.office_vpn == null ? 0 : 1
  type       = "ipsec.1"
  ip_address = var.office_vpn.router_ip
  bgp_asn    = 65000 # required, unused with static routes

  tags = { Name = "${var.env}-office" }
}

# Always 2 tunnels: set up both on the router.
resource "aws_vpn_connection" "office" {
  count                 = var.office_vpn == null ? 0 : 1
  type                  = "ipsec.1"
  vpn_gateway_id        = aws_vpn_gateway.office[0].id
  customer_gateway_id   = aws_customer_gateway.office[0].id
  static_routes_only    = true
  preshared_key_storage = "SecretsManager" # keeps the keys out of the state

  tags = { Name = "${var.env}-office" }
}

resource "aws_vpn_connection_route" "office" {
  for_each               = var.office_vpn == null ? toset([]) : toset(var.office_vpn.cidrs)
  vpn_connection_id      = aws_vpn_connection.office[0].id
  destination_cidr_block = each.value
}

# Copies the routes above into the private route tables.
resource "aws_vpn_gateway_route_propagation" "office" {
  count          = var.office_vpn == null ? 0 : 3
  vpn_gateway_id = aws_vpn_gateway.office[0].id
  route_table_id = aws_route_table.private[count.index].id
}

# ---------------------------------------------------------------- PrivateLink, AWS services on a private IP

resource "aws_security_group" "endpoints" {
  count       = length(var.interface_endpoints) == 0 ? 0 : 1
  name_prefix = "${var.env}-endpoints-"
  description = "Interface endpoints, HTTPS from the VPC"
  vpc_id      = aws_vpc.vpc.id

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "endpoints" {
  count             = length(var.interface_endpoints) == 0 ? 0 : 1
  security_group_id = aws_security_group.endpoints[0].id
  cidr_ipv4         = var.env_cidr
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_endpoint" "interface" {
  for_each            = var.interface_endpoints
  vpc_id              = aws_vpc.vpc.id
  service_name        = "com.amazonaws.${var.region}.${each.key}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = slice(local.private_subnets, 0, local.node_zones)
  security_group_ids  = [aws_security_group.endpoints[0].id]
  private_dns_enabled = true # the normal service name now gives the private IP

  tags = { Name = "${var.env}-${each.key}" }
}
