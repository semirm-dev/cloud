# Azure notes

Region -> VNet -> Subnet -> NIC -> VM

- VNet ranges can overlap, but then those VNets can not be peered
- one subnet spans all AZs in the region (AWS: one subnet, one AZ)
- Azure reserves 5 IPs in every subnet

## Subnet

- associated with: route table, NSG and NAT gateway, all optional
- some services need their own subnet: Application Gateway, VPN/ExpressRoute gateway (`GatewaySubnet`), Postgres Flexible Server (delegated)

## Route table

- optional, built-in routes already connect subnets to each other and to the internet
- add one only to change a path, e.g. 0.0.0.0/0 to a firewall
- one route table can be used in many subnets, one subnet can have only one
- most specific route wins

## Internet access

- no internet gateway to create
- inbound -> public IP on the VM or load balancer, Standard public IP is closed until an NSG allows traffic
- outbound -> NAT gateway, older VNets also gave VMs a default outbound IP
- new VNets (API versions after 31 March 2026) have private subnets by default, so outbound must be set up

## NAT Gateway

- outbound only, set on the subnet, no route needed
- does not sit in a subnet, has its own public IP
- Standard -> one AZ, StandardV2 -> all AZs (not in every region)

## NSG (Network Security Group)

- the firewall, holds the rules and checks traffic
- associated with a subnet, a network interface (NIC), or both
- both -> traffic must pass both, inbound: subnet then NIC, outbound: NIC then subnet
- stateful, response automatically allowed
- rules allow or deny, priority 100-4096, lowest number wins
- also checks traffic between VMs in the same subnet
- by default allows everything inside the VNet and all outbound to internet, blocks inbound from internet
- to limit traffic inside the VNet add a deny rule (e.g. priority 4096)
- deny from any source also blocks load balancer health probes, allow the `AzureLoadBalancer` tag before it
- `VirtualNetwork` tag also covers peered VNets and the connected data center, not only your VNet

## ASG (Application Security Group)

- only a name for a group of NICs, has no rules and blocks nothing by itself
- used in NSG rules as source or destination, instead of IP ranges
- new VM joins the ASG -> existing rules already cover it
- one NIC can be in many ASGs
- all NICs in one ASG must be in the same VNet
- not the same as a normal Azure tag (env = prod), NSG rules can not use those

## NSG vs ASG

NSG is the guard with the list of rules, ASG is the badge the rules refer to.

| | NSG | ASG |
|---|---|---|
| has rules | yes | no |
| blocks traffic | yes | no |
| attached to | subnet or NIC | NIC |
| works alone | yes, with IP ranges | no, needs an NSG rule |

- NSG alone -> everything in the subnet does the same job: `allow 5432 from 10.10.2.0/24`
- NSG + ASG -> different VMs share a subnet: `allow 6379 from ASG app to ASG cache`
- both can be mixed in one rule: `allow 8080 from 10.10.0.0/24 to ASG app`
- Application Gateway can not be in an ASG, use its subnet range as source
- NSG on the Postgres Flexible Server subnet can not use ASGs, only IP ranges
- usual setup: one NSG per subnet, ASGs where needed
- AWS security group is both in one: the rules and the name other rules refer to

## Load Balancer

- listener -> rule -> backend pool (AWS: target group), health probe skips failing VMs
- Application Gateway -> HTTP/HTTPS, routes by host or path, can use WAF (AWS: ALB)
- Azure Load Balancer -> TCP/UDP (AWS: NLB)
- Front Door -> global HTTP/HTTPS at Microsoft's edge, can use WAF
- NSG on the Application Gateway subnet must allow 65200-65535 from `GatewayManager`

## Load Balancer on AKS

- Application Gateway for Containers (AGC) -> HTTP/HTTPS, straight to pod IPs, made for AKS (AWS: ALB in ip mode)
- its ALB Controller runs as pods in the cluster, you install it, reads Ingress and Gateway API, not the same as AWS ALB
- AGC works with CNI and CNI Overlay, not kubenet, with Overlay its subnet must be a /24
- AGIC -> older controller, sets up a normal Application Gateway from Ingress, also straight to pod IPs
- Service type LoadBalancer -> Azure Load Balancer, TCP/UDP, public by default, annotation makes it internal

No instance or ip switch like on AWS, the load balancer you pick decides:

| | Azure Load Balancer | AGC, AGIC |
|---|---|---|
| layer | 4 | 7 |
| path | node -> pod | pod directly |
| who picks pod | node (kube-proxy or Cilium) | load balancer |
| AWS | close to instance mode | ip mode |

- Azure Load Balancer hides the client IP by default, `externalTrafficPolicy: Local` keeps it
- 502 during rollout -> preStop sleep, so old pods finish their requests

Setups:

- A: AGC -> pods, no proxy to run, can use WAF, default for AKS only
- B: Azure Load Balancer -> Traefik -> pods, same on every cloud and bare metal, one load balancer for all apps, you run the proxy
- C: Application Gateway -> Traefik -> pods, only if you need WAF together with Traefik, two L7 proxies to pay for and debug

## Secrets on AKS

- Key Vault -> External Secrets Operator (ESO) -> Kubernetes Secret -> pod, see Azure Secrets.svg

How the value gets in:

| Kind of secret | How |
|---|---|
| from someone else (Stripe key, SMTP password) | by hand, console or CLI |
| database password | best is none, Postgres Flexible Server can log in with Entra ID, otherwise generate it like a random value |
| random value (signing key) | Terraform generates it, nobody sees it |

By hand:

```bash
# creates it, or adds a new version if it exists
az keyvault secret set --vault-name my-vault --name prod-shop-db --file secret.txt
```

- a newline at the end of the file becomes part of the value, this one asks for the value and adds none: `read -rs V; printf %s "$V" > secret.txt; unset V`
- never put the value in the command itself, it stays in the shell history, delete the file afterwards
- with OpenBao instead: `bao kv put secret/prod/shop/db @secret.json`

With Terraform:

- a normal argument saves the value as plain text in the state file
- use `value_wo` with an `ephemeral` password (Terraform 1.11 or newer) (AWS: `secret_string_wo`), see [terraform](terraform/)
- usual split -> Terraform creates the empty secret and the permissions, a person or script fills in the value once

Access:

- limit who can read with the `Key Vault Secrets User` role, `Key Vault Secrets Officer` can also change them
- reads are not logged by default, add a diagnostic setting on the Key Vault

## Databases

- PostgreSQL Flexible Server, or CloudNativePG if you run it in the cluster yourself, see Azure Databases.svg
- the app only writes to the primary, the database copies the data itself
- first full copy is made for you, after that only changes are sent

Managed databases:

| Kind | Name |
|---|---|
| PostgreSQL, MySQL, SQL Server | Azure Database for PostgreSQL / MySQL (Flexible Server), Azure SQL Database for SQL Server |
| same SQL, faster and bigger | Azure SQL Database Hyperscale (only SQL Server) |
| SQL spread over many servers | elastic clusters in PostgreSQL Flexible Server |
| key-value, documents | Cosmos DB |
| MongoDB compatible | Azure DocumentDB (was Cosmos DB for MongoDB vCore) |
| wide column, huge tables | Cosmos DB for Apache Cassandra |
| cache, Redis / Valkey | Azure Managed Redis (replaces Azure Cache for Redis) |
| data warehouse, reports | Microsoft Fabric, Synapse is the older one |

Does the primary wait for the copy:

| Copy | Waits? | If the primary dies |
|---|---|---|
| standby, another zone | yes, both have the write before it is confirmed | nothing confirmed is lost, back in 1 to 2 minutes |
| read replica, same region | no | last writes can be lost |
| replica, another region | no, too far, every write would get slower | last seconds or minutes can be lost, promote it by hand |
| CloudNativePG replica | not by default, you can turn it on | last writes can be lost, a replica takes over by itself |

- standby (zone-redundant high availability) takes no reads, a read replica does (AWS: Multi-AZ and read replica)
- a copy is not a backup, a deleted table is deleted on every copy too
- restore from a backup goes to a new database, then point the app at it
- virtual endpoint -> a name that follows the promoted replica, so the app keeps its settings
- put a CanNotDelete lock on the server, backups go away with it

Turn it on, Terraform:

```hcl
# standby, on the primary
zone = "1"
high_availability {
  mode                      = "ZoneRedundant"
  standby_availability_zone = "2"
}

# replica, a second azurerm_postgresql_flexible_server
create_mode      = "Replica"
source_server_id = azurerm_postgresql_flexible_server.main.id
location         = "northeurope" # same region or another one

# one name for both, azurerm_postgresql_flexible_server_virtual_endpoint
type              = "ReadWrite"
source_server_id  = azurerm_postgresql_flexible_server.main.id
replica_server_id = azurerm_postgresql_flexible_server.replica.id
```

In the cluster, CloudNativePG:

```yaml
spec:
  instances: 3 # one primary, two replicas
  postgresql:
    synchronous: # optional, a write waits for one replica too
      method: any
      number: 1
```

- with `synchronous`, writes stop when no replica is up, `dataDurability: preferred` keeps them going but can lose data

## VNet peering

- one to one connection between VNets, works across regions
- traffic does not pass through one VNet to reach a third
- must be created on both sides, routes are added automatically

## Virtual WAN

- managed hub, many VNets, VPNs and ExpressRoute connect to it (AWS: Transit Gateway)
- the alternative is your own hub VNet with a firewall, peered to every other VNet

## Site-to-Site VPN

- connects corp data center to VNet over the internet, encrypted
- VPN gateway -> Azure side, sits in `GatewaySubnet` (AWS: VGW)
- local network gateway -> the Azure object that describes the data center router (AWS: CGW)

## ExpressRoute

- connects corp data center to VNet over a private line, not the internet (AWS: Direct Connect)
- not encrypted by default, run a VPN over it if you need that
- needs an ExpressRoute gateway in `GatewaySubnet`

## Private Link

- private connection to one service: Azure service, your own, or another company's
- connection goes to a Private Endpoint, a private IP in your subnet, paid (AWS: Interface endpoint)
- needs a private DNS zone, so the normal service name resolves to the private IP
- NSG does not apply to a Private Endpoint until network policies are enabled on the subnet

## Service Endpoint

- set on the subnet, free, service keeps its public IP (closest to AWS Gateway endpoint)
- only for some services (Storage, SQL, Key Vault...), does not work from the data center
