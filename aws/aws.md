# AWS notes

Region -> VPC -> Subnet (in one AZ) -> EC2

Inbound path: Internet Gateway -> route table -> NACL -> Security Group -> EC2

- VPC CIDRs can overlap, but then those VPCs can not route to each other (peering, Transit Gateway), Private Link still works
- Subnet IP range is a part of the VPC CIDR
- Same subnet can not be shared across AZs, for high availability create one per AZ
- AWS reserves 5 IPs in every subnet

Created on VPC:

- subnets
- route tables
- security groups and nacls
- internet gateways (created separately, then attached to the VPC)
- nat gateways (zonal type is created in a public subnet, only the newer regional type is created on the VPC itself)

## Subnet

- associated with: route table and nacl
- public subnet -> its route table has 0.0.0.0/0 to the internet gateway
- private subnet -> no route to the internet gateway, needs 0.0.0.0/0 to a nat gateway for internet access

## Route table

- determine where traffic from subnet will go (destination)
- destination + target, use target to reach destination
- one route table can be used in many subnets
- one subnet can be in only one route table, without one it uses the main route table of the VPC
- most specific route wins: 10.20.0.0/16 before 0.0.0.0/0
- local route is for VPC destination, this is what connects subnets to each other

## Internet Gateway

- internet access for instances with public IP (subnets, ec2)
- one per VPC
- egress-only internet gateway -> same for IPv6, but outbound only

## NAT Gateway

- internet access for instances with private IP (subnets, ec2)
- zonal type sits on public subnet, create one per AZ, otherwise one AZ failure cuts internet access for all
- regional type does not need a public subnet and covers all AZs by itself
- outbound only: connections start from inside, replies come back, internet can not start a connection

## Security Group

- firewall on Network Interface: EC2, but also load balancer, RDS, interface endpoint
- multiple Network Interfaces can be attached to EC2, multiple SGs to one Network Interface
- stateful
- response automatically allowed in both directions, no matter who started the connection
- by default a new one blocks all inbound and allows all outbound
- the default one of the VPC also allows inbound from itself

## NACL

- firewall on subnet
- can be associated with multiple subnets
- stateless
- response not automatically allowed, needs its own rule
- by default a new one blocks everything, the default one of the VPC allows everything

## Security Group vs NACL

|                     | Security Group         | NACL                                  |
| ------------------- | ---------------------- | ------------------------------------- |
| protects            | network interface      | whole subnet                          |
| rules               | allow only             | allow and deny                        |
| response            | automatic              | needs its own rule (ports 1024-65535) |
| order               | all rules count        | lowest number wins                    |
| source              | IP range or another SG | IP range only                         |
| same subnet traffic | checked                | not checked                           |

- use security groups as the main firewall, reference SG from SG: alb -> app -> db
- keep the default NACL, add rules only to block something (e.g. an IP range)
- Terraform removes the default allow all outbound from a new SG, add egress rules

## Load Balancer (ELB)

- listener (port, certificate) -> rule (host, path) -> target group (port, health check) -> EC2, IP, Lambda
- only healthy targets get traffic, but if all are unhealthy then all of them get it (fail open)
- internet-facing -> public subnets, internal -> private subnets
- ALB needs subnets in at least 2 AZs
- EC2 stays in a private subnet, its SG allows only the SG of the load balancer
- timeout -> check route table, NACL, SG
- 502, 503, 504 -> load balancer was reached, check target health and SG of the app

Types:

- ALB -> HTTP/HTTPS, routes by host or path, default for web apps and APIs, can use WAF
- NLB -> TCP/UDP/TLS, one fixed IP per AZ, very fast, used behind Private Link
  - attach an SG when creating it, can not be added later if created without one
- GWLB -> all IP traffic, sends it through firewall appliances, rarely needed

## Load Balancer on EKS

- AWS Load Balancer Controller runs as pods in the cluster, you install it, it needs an IAM role
- it only configures AWS, user traffic does not pass through it
- Ingress with class alb -> ALB, one target group per service, share one ALB with the group.name annotation
- Service type LoadBalancer with class service.k8s.aws/nlb -> NLB, internal by default

Target type, same two modes for ALB and NLB:

|                | instance (default)            | ip                        |
| -------------- | ----------------------------- | ------------------------- |
| path           | node:NodePort -> pod          | pod directly              |
| service type   | NodePort or LoadBalancer      | ClusterIP is enough (ALB) |
| who picks pod  | kube-proxy                    | load balancer             |
| health check   | node                          | pod                       |
| SG must allow  | NodePort (30000-32767)        | pod port                  |
| targets change | when nodes change             | when pods change          |

- use ip with the VPC CNI, pods have real VPC IPs there, Fargate works only with ip
- ip and 502 during rollout -> pod readiness gate (label on the namespace) for new pods, preStop sleep for old ones
- NLB hides the client IP in ip mode (TCP, TLS), turn on client IP preservation or proxy protocol v2 (on both sides)
- NLB cross-zone is off by default, run targets in every AZ

Ingress is only a rule, ingressClassName picks who reads it: alb -> controller sets up an ALB, traefik -> Traefik updates its own routes.

Setups:

- A: ALB -> pods, no proxy to run, WAF and ACM included, default for EKS only
- B: NLB -> Traefik -> pods, same on every cloud and bare metal, one NLB for all apps, you run the proxy
- C: ALB -> Traefik -> pods, only if you need WAF or ACM together with Traefik, two L7 proxies to pay for and debug

Traefik is an L7 load balancer too, but it runs as pods, so it needs an NLB in front for a stable public address.

## Secrets on EKS

- Secrets Manager -> External Secrets Operator (ESO) -> Kubernetes Secret -> pod, see AWS Secrets.svg

How the value gets in:

| Kind of secret | How |
|---|---|
| from someone else (Stripe key, SMTP password) | by hand, console or CLI |
| database password | RDS creates it, stores it in Secrets Manager and rotates it |
| random value (signing key) | Terraform generates it, nobody sees it |

By hand:

```bash
aws secretsmanager create-secret --name prod/shop/db --secret-string file://secret.json
# new value later
aws secretsmanager put-secret-value --secret-id prod/shop/db --secret-string file://secret.json
```

- secret.json can hold more values, like user and password, ESO picks one with `property`
- never put the value in the command itself, it stays in the shell history, delete the file afterwards
- with OpenBao instead: `bao kv put secret/prod/shop/db @secret.json`

With Terraform:

- a normal argument saves the value as plain text in the state file
- use `secret_string_wo` with an `ephemeral` password (Terraform 1.11 or newer), and `manage_master_user_password = true` for RDS, both are in [terraform](terraform/)
- usual split -> Terraform creates the empty secret and the permissions, a person or script fills in the value once

Access:

- limit who can read secrets with IAM, per secret name
- CloudTrail logs who read or changed a secret

## Databases

- RDS, or CloudNativePG if you run it in the cluster yourself, see AWS Databases.svg
- the app only writes to the primary, the database copies the data itself
- first full copy is made for you, after that only changes are sent

Managed databases:

| Kind | Name |
|---|---|
| PostgreSQL, MySQL, SQL Server | RDS |
| same SQL, faster and bigger | Aurora (PostgreSQL and MySQL) |
| SQL spread over many servers | Aurora DSQL |
| key-value, documents | DynamoDB |
| MongoDB compatible | DocumentDB |
| wide column, huge tables | Keyspaces (Cassandra) |
| cache, Redis / Valkey | ElastiCache, MemoryDB if it must not lose data |
| data warehouse, reports | Redshift |

Does the primary wait for the copy:

| Copy | Waits? | If the primary dies |
|---|---|---|
| standby, another zone | yes, both have the write before it is confirmed | nothing confirmed is lost, back in 1 to 2 minutes |
| read replica, same region | no | last writes can be lost |
| replica, another region | no, too far, every write would get slower | last seconds or minutes can be lost, promote it by hand and point the app at it |
| CloudNativePG replica | not by default, you can turn it on | last writes can be lost, a replica takes over by itself |

- standby (Multi-AZ) takes no reads, a read replica does
- a copy is not a backup, a deleted table is deleted on every copy too
- restore from a backup goes to a new database, then point the app at it
- turn on deletion protection and keep a final snapshot, automatic backups go away with the database unless you choose to keep them

Turn it on, Terraform:

```hcl
# standby, on the primary
multi_az                = true
backup_retention_period = 30 # replicas need backups on

# read replica, a second aws_db_instance
replicate_source_db = aws_db_instance.main.identifier

# replica in another region, also a second aws_db_instance
region              = "eu-west-1"
replicate_source_db = aws_db_instance.main.arn # the ARN here, not the name
kms_key_id          = var.kms_key_arn_region2  # a key in that region, if the primary is encrypted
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

## VPC peering

- connection between VPCs
- one to one connection
- can be harder to manage with many VPCs
- manually connect all VPCs, traffic does not pass through one VPC to reach a third
- needs routes in the route tables on both sides, and SGs that allow the traffic
- works across regions and accounts

## Transit Gateway

- connection between VPCs
- many VPCs connect to one gateway/router/hub/bus
- can be easier to manage
- acts like router between VPCs, also connects Site-to-Site VPN and Direct Connect
- each VPC still needs a route to it in its route tables
- regional, peer two of them to connect regions
- paid per attachment and per GB, peering has no hourly cost

## Site-to-Site VPN

- connects corp data center to VPC over the internet, encrypted
- quick to set up, cheap, speed depends on the internet
- VGW -> AWS side, attached to the VPC (or use a Transit Gateway)
- CGW -> customer side, the AWS object that describes the router in the data center
- one connection has 2 tunnels, configure both for failover

## Direct Connect

- connects corp data center to VPC over a private line, not the internet
- steady speed, but expensive and takes weeks to set up
- not encrypted by default, run a VPN over it if you need that (or MACsec, where supported)
- connection goes to VGW on VPC, or to a Transit Gateway (through a Direct Connect gateway)
- often the main link, with Site-to-Site VPN as backup

## Private Link

- private connection to one service: AWS service, your own in another VPC, or another company's
- one direction, only to that service, not to the whole VPC
- connection goes to VPC Endpoint (Interface)

## VPC Endpoint

- privately connect to AWS public services
- Gateway -> associated with route table (only S3 and DynamoDB), free
- Interface -> sits in subnet, associated with SG (cloudformation, cloudwatch, also S3 and DynamoDB...), paid, uses Private Link
- Gateway works only from inside the VPC, from the data center or a peered VPC use Interface
- private DNS on Interface -> the normal service name resolves to the private IP, no app change
