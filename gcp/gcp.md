# GCP notes

VPC (global) -> Subnet (regional) -> VM (in one zone)

- VPC is global and has no IP range of its own, only its subnets do
- one subnet spans all zones in the region (AWS: one subnet, one AZ)
- GCP reserves 4 IPs in the main range of every subnet

## Routes

- belong to the VPC, there is no route table per subnet
- subnet routes are automatic and connect all subnets, also across regions
- route can be limited to some VMs with a network tag
- most specific route wins

## Internet access

- no internet gateway to create, the default route 0.0.0.0/0 is there from the start
- VM with external IP -> direct access, inbound only if a firewall rule allows it
- VM without external IP -> Cloud NAT

## Cloud NAT

- outbound only, set on a Cloud Router in one region
- not in a subnet, not a route target, covers all zones in the region

## Firewall rule

- the firewall, each rule belongs to the VPC, not to a subnet
- checked at each VM, so also between VMs in the same subnet
- targets VMs by network tag or service account, no target -> every VM in the VPC
- stateful, response automatically allowed
- rules allow or deny, priority 0-65535, lowest number wins, default is 1000
- by default blocks all inbound and allows all outbound
- the `default` VPC also comes with rules that allow SSH, RDP and ICMP from anywhere, do not use it for prod
- same priority -> deny wins over allow
- to limit outbound add a deny all egress rule with a higher number than the allow rules
- blocked traffic is not logged by default, add a deny all rule with logging (e.g. priority 65534)

## Network tag

- only a text label on a VM, has no rules and blocks nothing by itself
- used in firewall rules as target, or as source (inbound rules only)
- outbound rules can not use a tag as destination, only IP ranges
- new VM with the tag -> existing rules already cover it
- one VM can have many tags
- anyone who can edit the VM can change its tags, use a service account as target when that matters
- one rule can not mix tags and service accounts
- not the same as a label (env = prod), firewall rules can not use those

## Firewall rule vs network tag

Firewall rule is the guard with the list, network tag is the badge the rules refer to.

| | Firewall rule | Network tag |
|---|---|---|
| has rules | yes | no |
| blocks traffic | yes | no |
| attached to | VPC | VM |
| works alone | yes, applies to every VM | no, needs a firewall rule |

- rule alone -> same for every VM: `allow 22 from 35.235.240.0/20` (IAP)
- rule + tag -> only some VMs: `allow 6379 from tag app to tag cache`
- both can be mixed in one rule: `allow 8080 from 130.211.0.0/22, 35.191.0.0/16 to tag app` (load balancer)
- global load balancer is outside the VPC, firewall rules do not protect it, use Cloud Armor
- Cloud SQL is in Google's own VPC, inbound rules do not apply, use egress rules on the app VMs
- no NACL in GCP
- AWS security group is both in one: the rules and the name other rules refer to
- Azure has the same split: NSG holds the rules, ASG is the name

## Load Balancer

- forwarding rule -> URL map (host, path) -> backend service (AWS: target group) -> group of VMs
- Application Load Balancer -> HTTP/HTTPS, global or regional, can use Cloud Armor (AWS: ALB)
- Network Load Balancer -> TCP/UDP (AWS: NLB)
- health checks come from 130.211.0.0/22 and 35.191.0.0/16 for most types, a firewall rule must allow them

## Load Balancer on GKE

- GKE's own controller is built in and run by Google, nothing to install (AWS: you install it)
- Ingress -> Application Load Balancer, class is the annotation `kubernetes.io/ingress.class`: `gce` (external) or `gce-internal`, `ingressClassName` does not work for it
- Gateway API -> same, `GatewayClass` picks the load balancer type
- Service type LoadBalancer -> passthrough Network Load Balancer, TCP/UDP, external by default, annotation makes it internal

Two modes for the Application Load Balancer:

| | Instance group | NEG (container-native) |
|---|---|---|
| path | node:NodePort -> pod | pod directly |
| service type | NodePort | ClusterIP is enough |
| who picks pod | node (kube-proxy or Dataplane V2) | load balancer |
| health check | node | pod |
| AWS | instance mode | ip mode |

- NEG (network endpoint group) -> list of pod IPs and ports, use it, needs a VPC-native cluster
- set on the Service, not the Ingress: `cloud.google.com/neg: '{"ingress": true}'`
- added automatically on VPC-native clusters, but not with Shared VPC or GKE Network Policy, add it yourself there
- firewall must allow the health check ranges to the pod port, GKE creates the rule, with Shared VPC it may lack permission in the host project
- passthrough Network Load Balancer sends to nodes, `externalTrafficPolicy: Local` keeps the client IP, `Cluster` (default) hides it
- 502 during rollout -> preStop sleep, so old pods finish their requests

Setups:

- A: Application Load Balancer -> pods, no proxy to run, can use Cloud Armor, default for GKE only
- B: Network Load Balancer -> Traefik -> pods, same on every cloud and bare metal, one load balancer for all apps, you run the proxy
- C: Application Load Balancer -> Traefik -> pods, only if you need Cloud Armor together with Traefik, two L7 proxies to pay for and debug

## Secrets on GKE

- Secret Manager -> External Secrets Operator (ESO) -> Kubernetes Secret -> pod, see GCP Secrets.svg

How the value gets in:

| Kind of secret | How |
|---|---|
| from someone else (Stripe key, SMTP password) | by hand, console or CLI |
| database password | best is none, Cloud SQL can log in with IAM, Secret Manager can also rotate it (preview, only regional secrets) |
| random value (signing key) | Terraform generates it, nobody sees it |

By hand:

```bash
gcloud secrets create prod-shop-db --data-file=secret.txt
# new value later, adds a version
gcloud secrets versions add prod-shop-db --data-file=secret.txt
```

- a newline at the end of the file becomes part of the value, this one asks for the value and adds none: `read -rs V; printf %s "$V" > secret.txt; unset V`
- never put the value in the command itself, it stays in the shell history, delete the file afterwards
- with OpenBao instead: `bao kv put secret/prod/shop/db @secret.json`

With Terraform:

- a normal argument saves the value as plain text in the state file
- use `secret_data_wo` with an `ephemeral` password (Terraform 1.11 or newer) (AWS: `secret_string_wo`), see [terraform](terraform/)
- usual split -> Terraform creates the empty secret and the permissions, a person or script fills in the value once

Access:

- limit who can read with `roles/secretmanager.secretAccessor`, on the secret, not on the project
- reads are not logged by default, turn on Data Access audit logs for Secret Manager

## Databases

- Cloud SQL, or CloudNativePG if you run it in the cluster yourself, see GCP Databases.svg
- the app only writes to the primary, the database copies the data itself
- first full copy is made for you, after that only changes are sent

Managed databases:

| Kind | Name |
|---|---|
| PostgreSQL, MySQL, SQL Server | Cloud SQL |
| same SQL, faster and bigger | AlloyDB (only PostgreSQL) |
| SQL spread over many servers | Spanner |
| key-value, documents | Firestore |
| MongoDB compatible | Firestore with MongoDB compatibility |
| wide column, huge tables | Bigtable |
| cache, Redis / Valkey | Memorystore |
| data warehouse, reports | BigQuery |

Does the primary wait for the copy:

| Copy | Waits? | If the primary dies |
|---|---|---|
| standby, another zone | yes, both have the write before it is confirmed | nothing confirmed is lost, back in about a minute |
| read replica, same region | no | last writes can be lost |
| replica, another region | no, too far, every write would get slower | last seconds or minutes can be lost, promote it by hand and point the app at it |
| CloudNativePG replica | not by default, you can turn it on | last writes can be lost, a replica takes over by itself |

- standby (high availability) takes no reads, a read replica does (AWS: Multi-AZ and read replica)
- a copy is not a backup, a deleted table is deleted on every copy too
- restore from a backup goes to a new database, then point the app at it
- deletion protection has two switches, one in Terraform and one in Cloud SQL, turn on both

Turn it on, Terraform:

```hcl
# standby, in settings of the primary
availability_type = "REGIONAL"
backup_configuration {
  enabled                        = true
  point_in_time_recovery_enabled = true
}

# replica, a second google_sql_database_instance
master_instance_name = google_sql_database_instance.main.name
region               = "europe-west1" # same region or another one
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

- one to one connection between VPCs, subnet ranges must not overlap
- traffic does not pass through one VPC to reach a third
- must be created on both sides, subnet routes are added automatically

## Shared VPC

- one VPC in a host project, other projects put their VMs in its subnets
- same VPC, so no peering is needed

## Network Connectivity Center

- one hub, many VPCs, VPNs and Interconnects connect to it (AWS: Transit Gateway)

## Cloud VPN

- connects corp data center to VPC over the internet, encrypted
- HA VPN -> 2 tunnels, routes are learned over BGP by Cloud Router

## Cloud Interconnect

- connects corp data center to VPC over a private line, not the internet (AWS: Direct Connect)
- Dedicated -> your own line, Partner -> through a provider
- not encrypted by default, run HA VPN over it if you need that

## Private Service Connect

- private connection to one service: Google APIs, your own in another VPC, or another company's
- connection goes to an endpoint with a private IP in your VPC (AWS: Private Link)

## Private Google Access

- lets VMs without external IP reach Google APIs (Cloud Storage, BigQuery...)
- a switch on the subnet, free, no endpoint (closest to AWS Gateway endpoint)
