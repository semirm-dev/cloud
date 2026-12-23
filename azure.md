# Azure notes

## NSG (Network Security Group)

- the firewall, holds the rules and checks traffic
- associated with a subnet, a network interface (NIC), or both
- both -> traffic must pass both, inbound: subnet then NIC, outbound: NIC then subnet
- stateful, response automatically allowed
- rules allow or deny, priority 100-4096, lowest number wins
- also checks traffic between VMs in the same subnet
- by default allows everything inside the VNet and all outbound to internet, blocks inbound from internet
- to limit traffic inside the VNet add a deny rule (e.g. priority 4096)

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
