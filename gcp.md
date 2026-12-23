# GCP notes

## Firewall rule

- the firewall, each rule belongs to the VPC, not to a subnet
- checked at each VM, so also between VMs in the same subnet
- targets VMs by network tag or service account, no target -> every VM in the VPC
- stateful, response automatically allowed
- rules allow or deny, priority 0-65535, lowest number wins, default is 1000
- by default blocks all inbound and allows all outbound
- to limit outbound add a deny all egress rule with a higher number than the allow rules
- blocked traffic is not logged by default, add a deny all rule with logging (e.g. priority 65534)

## Network tag

- only a text label on a VM, has no rules and blocks nothing by itself
- used in firewall rules as target, or as source (inbound rules only)
- outbound rules can not use a tag as destination, only IP ranges
- new VM with the tag -> existing rules already cover it
- one VM can have many tags
- anyone who can edit the VM can change its tags, use a service account as target when that matters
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
