# Infrastructure & Kubernetes Networking Checklist

## 1. Master (used daily, asked in interviews)

### Networking
- **CIDR:** size ranges, and keep them from overlapping. Look for: usable IPs per subnet, clashes with peered VPCs or VPN
- **Routing:** most specific route wins. Look for: a missing route, or no route back
- **NAT:** SNAT rewrites the source, DNAT the destination. Look for: which IP the other side sees
- **TCP/UDP:** handshake, refused vs timeout. Look for: refused = nothing listening, timeout = dropped or no route
- **Connection states:** `TIME_WAIT` is normal, a `CLOSE_WAIT` pile-up is an app bug. Look for: counts that keep growing
- **Idle timeouts:** backend keepalive longer than the LB's, or you get 502s. Look for: random 502s on idle connections
- **DNS:** resolution flow, record types, TTL. Look for: `NXDOMAIN` vs timeout, old cached answers
- **TLS:** cert chain, SAN (names covered), SNI (picks the cert). Look for: expiry, wrong name, missing intermediate

### Kubernetes
- **Services:** stable address in front of changing pods. Look for: selector and `targetPort` matching the pod
- **EndpointSlices:** the pods behind a Service. Look for: empty = wrong selector or pods not ready
- **kube-proxy:** sends Service traffic to pods. Look for: pod IP works but Service IP doesn't
- **CoreDNS and `ndots`:** cluster names, and extra lookups for external ones. Look for: many `NXDOMAIN`s before the real answer
- **Ingress and Gateway API:** HTTP routing into the cluster; Gateway API is the newer one. Look for: 404 = no matching route, 503 = often no healthy backend
- **NetworkPolicy:** which pods may talk to each other. Look for: timeouts, blocked DNS, a CNI that doesn't enforce it
- **`externalTrafficPolicy`:** `Local` keeps the client IP, `Cluster` may hide it. Look for: with `Local`, nodes without a pod drop traffic
- **cert-manager:** issues and renews certs; HTTP-01 vs DNS-01. Look for: stuck `Challenge` objects; wildcards need DNS-01

### AWS
- **Subnets:** public ones route to the internet gateway. Look for: the route table, not the subnet's name
- **NAT gateway:** outbound internet for private subnets. Look for: image pull timeouts, one per AZ, data cost
- **Security groups vs NACLs:** stateful vs stateless. Look for: NACLs missing the return ports (1024-65535)
- **ALB vs NLB:** HTTP vs TCP/UDP. Look for: do you need host/path rules, or static IPs?
- **Target types:** `instance` goes through the node, `ip` straight to the pod. Look for: unhealthy targets, security group blocking the health check
- **VPC endpoints:** reach AWS services without NAT. Look for: ECR also needs the S3 endpoint; private DNS turned on
- **VPC CNI:** pods use real VPC IPs, so subnets can run out. Look for: pods stuck in `ContainerCreating`, free IPs in the subnet

## 2. Understand (recognise the failure)
- **Network namespaces, `veth`, bridges:** how a pod connects to its node. Look for: which host interface belongs to which pod
- **iptables/nftables:** kernel rules for filtering and NAT. Look for: rule order, and packet counters going up
- **`conntrack`:** connection table; when full, new connections drop. Look for: `table full` in `dmesg`, count close to max
- **MTU:** max packet size; when wrong, large transfers hang. Look for: small requests work, big ones stall
- **Overlay vs native routing:** wrapped packets vs directly routed pod IPs. Look for: lower MTU with overlay, pod routes with native
- **eBPF and Cilium:** kernel programs that can replace kube-proxy. Look for: iptables won't show the rules, use `cilium` and `hubble`
- **Asymmetric routing:** reply takes another path, firewall drops it. Look for: SYN arrives, but the client never gets the SYN-ACK
- **Peering vs Transit Gateway:** one-to-one vs central hub. Look for: peering isn't transitive, both sides need routes
- **PrivateLink:** private access to one service, not a whole network. Look for: works even when CIDRs overlap

## 3. Know what it's for
- **BGP:** networks exchanging routes. Look for: used by Direct Connect, Calico and Cilium
- **Service mesh:** mTLS, retries and traffic control between services. Look for: whether you need it at all
- **IPv6/dual-stack:** a way out of IP shortage. Look for: EKS chooses IPv4 or IPv6 at cluster creation

## Tools
- `ip`: interfaces and routes. Try `ip route get <ip>`
- `ss`: open ports and connections. Try `ss -tlnp`; `127.0.0.1` means local only
- `dig`: DNS. Look at the status, TTL and which server answered
- `nc`: is the port reachable? Try `nc -zv <host> <port>`
- `curl -v`: HTTP and TLS. Look at where it stops: DNS, connect, TLS or response
- `openssl s_client`: certificates. Add `-servername` and `-showcerts`
- `tcpdump`: do packets arrive? Run it on both ends
- `mtr`: where packets get lost. Only loss that continues to the last hop matters
- `conntrack`: tracked connections and drops. Try `conntrack -S`
- `kubectl debug` + `netshoot`: network tools inside a pod, for images without a shell
- `hubble`: traffic Cilium allowed or dropped. Try `hubble observe --verdict DROPPED`
- **Flow Logs, Reachability Analyzer:** what AWS blocked, and where. Look for `REJECT`

## Practice
- [ ] Plan CIDRs for a VPC and EKS: leave room for pods and future peering
- [ ] Trace a request from client to pod and back: note source and destination IP at each hop
- [ ] Fix a Service with no endpoints (wrong selector): compare the selector with the pod labels
- [ ] Default-deny, then allow DNS, then app traffic: watch the error change from DNS failure to timeout to success
- [ ] Compare `externalTrafficPolicy` modes with `tcpdump`: check the source IP the pod sees
- [ ] Count DNS queries with `ndots:5` and `ndots:2`: use `tcpdump` on port 53
- [ ] Fix a missing intermediate certificate: may work in the browser, fails in `curl`
- [ ] Break a route, a NACL and a security group; find each: all three look like timeouts
- [ ] Fill the `conntrack` table on a lab VM: lower `nf_conntrack_max` first
- [ ] Create an MTU black hole (small MTU mid-path, ICMP blocked): find the limit with `ping -M do -s`
