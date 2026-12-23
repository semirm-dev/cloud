# AWS notes

Region -> VPC -> Subnet -> Route table -> Security Group -> EC2

- VPC CIDRs can overlap, but then those VPCs can not be connected (peering, Transit Gateway)
- Subnet IP range is a part of the VPC CIDR
- Same subnet can not be shared across AZs

Created on VPC:

- subnets
- route tables
- internet gateways
- nat gateways (created in a public subnet, only the newer regional type is created on the VPC itself)

## Subnet

- associated with: route table and nacl
- private subnet needs route table with nat gateway target for internet access

## Route table

- determine where traffic from subnet will go (destination)
- destination + target, use target to reach destination
- one route table can be used in many subnets
- one subnet can be in only one route table
- local route is for VPC destination, this is what connects subnets to each other

## Internet Gateway

- internet access for instances with public IP (subnets, ec2)
- one per VPC
- egress-only internet gateway -> same for IPv6, but outbound only

## NAT Gateway

- internet access for instances with private IP (subnets, ec2)
- sits on public subnet (regional type does not need one)
- outbound only: connections start from inside, replies come back, internet can not start a connection

## Security Group

- firewall on Network Interface which is attached to EC2
- multiple Network Interfaces can be attached to EC2
- stateful
- response automatically allowed in both directions, no matter who started the connection
- by default a new one blocks all inbound and allows all outbound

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
- target group sends traffic only to healthy targets
- internet-facing -> public subnets, internal -> private subnets
- ALB needs subnets in at least 2 AZs
- EC2 stays in a private subnet, its SG allows only the SG of the load balancer
- timeout -> check route table, NACL, SG
- 502, 503, 504 -> load balancer was reached, check target health and SG of the app

Types:

- ALB -> HTTP/HTTPS, routes by host or path, default for web apps and APIs, can use WAF
- NLB -> TCP/UDP/TLS, one fixed IP per AZ, very fast, used behind Private Link
- GWLB -> all IP traffic, sends it through firewall appliances, rarely needed

## VPC peering

- connection between VPCs
- one to one connection
- can be harder to manage with many VPCs
- manually connect all VPCs, traffic does not pass through one VPC to reach a third

## Transit Gateway

- connection between VPCs
- many VPCs connect to one gateway/router/hub/bus
- can be easier to manage
- acts like router between VPCs

## Site-to-Site VPN

- connects corp data center to VPC over the internet, encrypted
- quick to set up, cheap, speed depends on the internet
- VGW -> AWS side, attached to the VPC (or use a Transit Gateway)
- CGW -> customer side, the router in the data center

## Direct Connect

- connects corp data center to VPC over a private line, not the internet
- steady speed, but expensive and takes weeks to set up
- not encrypted by default, run a VPN over it if you need that
- connection goes to VGW on VPC, or to a Transit Gateway (through a Direct Connect gateway)
- often the main link, with Site-to-Site VPN as backup

## Private Link

- private connection to one service: AWS service, your own in another VPC, or another company's
- one direction, only to that service, not to the whole VPC
- connection goes to VPC Endpoint (Interface)

## VPC Endpoint

- privately connect to AWS public services
- Gateway -> associated with route table (only S3 and DynamoDB), free
- Interface -> sits in subnet, associated with SG (cloudformation, cloudwatch...), paid, uses Private Link
