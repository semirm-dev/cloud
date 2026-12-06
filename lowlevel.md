# Linux & Networking

What "Linux & Networking: understand the foundations" means in practice. It is the layer under containers,
Kubernetes and the cloud that stays out of sight until something breaks.

Every topic has three parts:

- **What it is**: the mechanism.
- **Why you care**: the failure it explains.
- **Try it**: commands to run.

The goal is not to administer machines. It is to stop guessing when a pod, a node or a VPC misbehaves.

---

## 0. Lab setup (macOS)

macOS is not Linux: `ss`, `strace`, `ip`, `/proc` and cgroups don't exist there. Run everything inside Linux:

```bash
# A throwaway Linux box with every network tool installed
docker run --rm -it --privileged --pid=host nicolaka/netshoot bash

# Inside a kind cluster: a debug pod...
kubectl run tmp --rm -it --image=nicolaka/netshoot -- bash

# ...or a shell on the kind "node" itself (it is a container)
docker exec -it kind-control-plane bash

# Attach a debug container to a running pod (shares its namespaces)
kubectl debug -it <pod> --image=nicolaka/netshoot --target=<container>
```

---

# Part 1: Linux

## 1.1 Containers are just Linux: namespaces

**What it is.** A container is not a VM. It is an ordinary process that the kernel shows a restricted view of the
system. Each *namespace* isolates one thing:

| Namespace | Isolates | Effect inside the container |
|-----------|----------|-----------------------------|
| `pid` | process IDs | your app sees itself as PID 1 and can't see host processes |
| `net` | interfaces, IPs, routes, ports | its own `eth0`, its own `localhost`, its own port 8080 |
| `mnt` | mount table | its own root filesystem |
| `uts` | hostname | its own hostname |
| `ipc` | shared memory, semaphores | separate IPC |
| `user` | UID/GID mapping | root inside can be an unprivileged user outside |
| `cgroup` | cgroup view | sees its own cgroup as the root |

**Why you care.**
- **A Kubernetes pod is a set of containers that share one `net` namespace** (held open by the `pause` container).
  That is why a sidecar reaches your app on `localhost`, and why two containers in one pod can't both bind port 8080.
- `kubectl debug --target` works by joining the target container's namespaces.
- From the host, a container process is just a PID in `ps`. Nothing magical is running.

**Try it.**
```bash
# Every namespace of the current process
ls -l /proc/self/ns

# List the namespaces on the system
lsns

# Make a new PID + mount namespace by hand: you are PID 1 in it
unshare --pid --fork --mount-proc bash
ps aux        # only bash and ps
exit

# On a node: enter a container's network namespace using its host PID
PID=$(pgrep -f <your-app> | head -1)
nsenter -t "$PID" -n ip addr     # the container's interfaces, using the host's tools
```

## 1.2 Containers are just Linux: cgroups

**What it is.** Namespaces control what a process can *see*; cgroups control how much it can *use*. Most systems
now run cgroup v2, with files under `/sys/fs/cgroup/...`:

| Kubernetes field | cgroup v2 file | Behaviour |
|------------------|----------------|-----------|
| `resources.limits.memory` | `memory.max` | going over → the kernel OOM-kills a process in that cgroup |
| `resources.limits.cpu` | `cpu.max` (quota/period) | going over → **throttled**, not killed |
| `resources.requests.cpu` | `cpu.weight` | relative share when the CPU is contended |
| `resources.requests.memory` | (scheduler only) | used for placement and eviction ranking, not enforced |

**Why you care.**
- **`OOMKilled`, exit code 137**: the container's cgroup reached `memory.max` and the kernel killed it
  (137 = 128 + signal 9, SIGKILL). The pod didn't "crash"; it was killed from outside.
- **Memory is killed, CPU is throttled.** An app at its CPU limit gets slow, with latency spikes every 100ms period,
  but it never dies. That is why many teams set CPU *requests* without CPU *limits*.
- **The page cache counts toward the cgroup.** Files the app reads get cached and charged to it. The kernel reclaims
  that cache first, so "memory usage" looks high without being a problem. Kubernetes evicts and alerts on
  `working_set` (roughly usage minus inactive file cache), not on raw usage.
- **The JVM, Node and Go runtime must know about the cgroup limit.** Old runtimes read the host's RAM and size their
  heap for 64GB inside a 512Mi container. Modern ones detect the limit. In Go, set `GOMEMLIMIT` to just below it.

**Try it.**
```bash
# Inside a container: its own limits
cat /sys/fs/cgroup/memory.max
cat /sys/fs/cgroup/memory.current
cat /sys/fs/cgroup/cpu.max            # "50000 100000" = half a CPU
cat /sys/fs/cgroup/cpu.stat           # nr_throttled / throttled_usec = CPU throttling

# Watch an OOM kill happen
docker run --rm -m 50m python:3-slim python -c "x = bytearray(200*1024*1024)"
echo $?                                # 137

# In Kubernetes
kubectl describe pod <pod>   # Last State: Terminated, Reason: OOMKilled, Exit Code: 137
```

## 1.3 PID 1 is special

**What it is.** In every PID namespace, the process with PID 1 gets two special treatments from the kernel:

1. **No default signal actions.** A normal process that receives SIGTERM and has no handler dies, because that is the
   default action. PID 1 *does not*: signals it has no handler for are ignored. (SIGKILL sent from outside the
   namespace still works.)
2. **It must reap zombies.** Orphaned children get reparented to PID 1, which has to `wait()` on them. If it doesn't,
   they pile up as `<defunct>` entries.

**Why you care.**
- A container that takes exactly 30 seconds to stop every time, ending with exit code 137 instead of 0 or 143, is
  almost always this: SIGTERM was ignored, the grace period ran out, and SIGKILL followed.
- Apps that spawn subprocesses (shell scripts, some Node/Python setups) leak zombies.

**The fix.** Handle SIGTERM in your app (Go: `signal.NotifyContext(ctx, syscall.SIGTERM)`), or run a tiny init as
PID 1: `docker run --init`, or `tini` as the `ENTRYPOINT`.

**Try it.**
```bash
# sleep has no SIGTERM handler. As PID 1 it ignores SIGTERM:
docker run -d --name p1 alpine sleep 1000
time docker stop p1            # takes ~10s: SIGTERM ignored, then SIGKILL
docker rm p1

docker run -d --name p1 --init alpine sleep 1000
time docker stop p1            # instant: tini forwards SIGTERM and sleep dies of it
docker rm p1
```

## 1.4 Signals and graceful shutdown

**What it is.** How Kubernetes stops a pod:

1. The pod is marked Terminating. **At the same time** it starts being removed from Service endpoints, and
   the `preStop` hook runs (if any).
2. After `preStop` finishes, **SIGTERM** goes to PID 1 of each container.
3. Kubernetes waits up to `terminationGracePeriodSeconds` (default **30s**, counted from step 1).
4. Anything still running gets **SIGKILL**.

Common exit codes: `0` clean, `1` app error, `137` SIGKILL (OOM or grace period expired), `143` SIGTERM
(died of SIGTERM without handling it), `139` segfault.

**Exec form vs shell form in a Dockerfile:**

```dockerfile
CMD ["./app", "--port=8080"]    # exec form: ./app IS PID 1 and receives SIGTERM directly
CMD ./app --port=8080           # shell form: becomes /bin/sh -c "./app --port=8080"
```

With the shell form, `/bin/sh` may end up as PID 1. Depending on the shell, it either `exec`s your app (fine) or
stays as the parent, and a shell parent does **not forward SIGTERM** to its child. Your app never hears about the
shutdown. The same trap applies to entrypoint scripts: finish them with `exec "$@"` or `exec ./app` so the app
replaces the shell.

**Why you care.**
- **Dropped requests during deploys.** Endpoint removal and SIGTERM happen in parallel. If your app exits immediately
  on SIGTERM, load balancers and kube-proxy may still send it traffic for a moment. The usual fix is a short
  `preStop: sleep 5` (or a few seconds of draining in the app), then shut down the HTTP server gracefully.
- Rolling updates that are slow by exactly 30s per pod mean signals are not reaching the app.

**Try it.**
```bash
# Inside a container: what is PID 1?
cat /proc/1/cmdline | tr '\0' ' '; echo

# Send signals by hand
kill -TERM <pid>; kill -l    # list all signals
```

## 1.5 Filesystems: overlay layers, mounts, volumes, disk

**What it is.**
- An image is a stack of **read-only layers**. A running container gets **one writable layer** on top, combined
  by **overlayfs**: `lowerdir` (image layers) + `upperdir` (container writes) = `merged` (what the app sees).
- Writing to a file from a lower layer **copies it up** into the writable layer first.
- Deleting a file in a later layer only creates a "whiteout" that hides it, and **does not shrink the image**.
  `RUN rm big.tar` in a separate step from the one that added it saves nothing. Do both in the same `RUN`, or use
  multi-stage builds.
- The writable layer is **deleted with the container**. Anything that must survive a restart goes on a volume:
  `emptyDir` (lives as long as the pod, and survives container restarts), `PersistentVolume` (outlives the pod),
  `configMap`/`secret` (read-only projections).

**Why you care.**
- "My uploaded files vanished after a restart": they were written to the container layer.
- **Node disk pressure**: container logs, the writable layers and pulled images all live on the node's disk. When it
  fills up, the kubelet garbage-collects images and then **evicts pods** (`Evicted`, reason `DiskPressure`).
- **Running out of inodes**: `df -h` shows free space, but `df -i` shows 100%. Millions of tiny files (caches,
  `node_modules`) use up inodes. Writes fail with "No space left on device" while space is free.
- **Deleted but still open**: a process that holds a deleted log file keeps its space allocated. `df` says full while
  `du` can't find the space.
- `readOnlyRootFilesystem: true` is a good security default. Apps that write to `/tmp` then need an `emptyDir`
  mounted there.

**Try it.**
```bash
df -h; df -i                       # space vs inodes
du -xh / 2>/dev/null | sort -h | tail -20
lsof +L1                           # open files that have been deleted (link count < 1)
mount | grep overlay               # the overlay mounts on a node
docker image history <image>       # layer sizes: find the fat one
docker diff <container>            # what the container changed in its writable layer
```

## 1.6 Resource debugging: CPU, load and memory

**Load average** (`uptime`, `top`): the average number of tasks that are **running, waiting for a CPU, or stuck in
uninterruptible sleep** (state `D`, usually waiting on disk or network storage) over 1, 5 and 15 minutes.
- Compare it to the core count (`nproc`). A load of 8 on 8 cores is busy but fine; on 2 cores it is overloaded.
- **High load with low CPU usage** means processes are stuck in `D` state: a slow disk, an NFS/EBS stall,
  or an IO bottleneck. More CPU won't help.

**CPU breakdown in `top`:** `us` user code, `sy` kernel, `wa` waiting on IO, `st` **steal** (on cloud VMs: the
hypervisor gave your CPU time to someone else, typical of burstable instances such as AWS `t3` once they
run out of credits).

**Memory** (`free -h`):
- `free` is memory nothing uses, and it is *supposed* to be low. Linux uses idle RAM as page cache.
- `available` is the number that matters: free memory plus cache that can be reclaimed.
- `buff/cache` is reclaimable, mostly.
- When memory truly runs out, the **OOM killer** picks a victim, scored by `/proc/<pid>/oom_score`
  (Kubernetes adjusts this through `oom_score_adj` based on QoS class).

**Kubernetes QoS classes** decide who dies first under node memory pressure:
`BestEffort` (no requests/limits) → `Burstable` → `Guaranteed` (requests == limits).

**Why you care.** "The node is slow" has a few distinct causes, each with its own fix: CPU saturated, CPU throttled
by a limit, IO-bound (`D` state, `wa`), stolen by the hypervisor (`st`), or swapping or memory pressure.

**Try it.**
```bash
uptime; nproc
top            # press 1 for per-core view; look at us/sy/wa/st
vmstat 1       # r = runnable, b = blocked (D state), si/so = swap, wa = IO wait
iostat -x 1    # disk %util and await (from sysstat)
free -h
ps -eo pid,stat,comm | awk '$2 ~ /D/'   # processes in uninterruptible sleep
dmesg -T | grep -iE 'killed process|out of memory'   # OOM kills, with timestamps
kubectl top pod; kubectl top node
kubectl describe node <node> | grep -A5 Conditions   # MemoryPressure / DiskPressure
```

## 1.7 When something hangs: `/proc`, `strace`, `lsof`

**What it is.** `/proc/<pid>/` is the kernel's live view of a process. `strace` shows every system call a process
makes: each file open, socket connect and read. `lsof` lists every file and socket it has open.

**Why you care.** When an app "just hangs" and its logs show nothing, the system calls tell you what it is waiting
for: a `connect()` to an IP that never answers, a `read()` on a socket that never gets data, a `futex()` lock, an
`open()` of a file that doesn't exist.

**Try it.**
```bash
cat /proc/<pid>/status         # state, threads, memory (VmRSS)
cat /proc/<pid>/limits         # the ulimits it actually has
ls -l /proc/<pid>/fd           # its open files and sockets
cat /proc/<pid>/environ | tr '\0' '\n'   # the env it was started with

strace -f -p <pid>                      # attach and watch live
strace -f -e trace=network -p <pid>     # only connect/accept/send/recv
strace -f -e trace=openat ./app 2>&1 | grep -v ENOENT   # which files it opens
strace -c -p <pid>                      # summary: where time goes, by syscall

lsof -p <pid>                  # everything it has open
lsof -i :8080                  # who is using port 8080
```

## 1.8 File descriptors and ulimits

**What it is.** Every open file, **socket**, pipe and epoll handle is a file descriptor, a small integer in a
per-process table. Each process has a limit (`ulimit -n`), with a *soft* value (current) and a *hard* value
(ceiling). There is also a system-wide maximum (`/proc/sys/fs/file-max`).

**Why you care.**
- **"too many open files" (`EMFILE`)**: on a server this almost always means **sockets**, not files. Every client
  connection and every outbound HTTP or database connection uses one fd. 1024 (a common default soft limit) runs out
  fast on a busy service.
- **An fd leak** is a bug where connections or files are never closed, and the count climbs until the limit.
  In Go, a forgotten `resp.Body.Close()` is the classic cause.
- Limits come from where the process was started: systemd units use `LimitNOFILE=`, containers inherit from the
  container runtime. Running `ulimit` in your shell changes nothing for a running service.

**Try it.**
```bash
ulimit -n; ulimit -Hn                  # soft and hard limit for this shell
grep 'open files' /proc/<pid>/limits   # the limit a running process really has
ls /proc/<pid>/fd | wc -l              # how many it is using now: watch it over time
cat /proc/sys/fs/file-nr               # system-wide: allocated / free / max
```

---

# Part 2: Networking

## 2.1 DNS, deeply

**What it is.** How a program turns a name into an IP on Linux:

1. `/etc/nsswitch.conf` sets the order, usually `hosts: files dns`.
2. `files` = `/etc/hosts`.
3. `dns` = the servers in `/etc/resolv.conf`.

`/etc/resolv.conf` in a Kubernetes pod looks like this:

```
nameserver 10.96.0.10                      # CoreDNS's ClusterIP
search default.svc.cluster.local svc.cluster.local cluster.local
options ndots:5
```

- **`search`**: suffixes tried when a name is "short". That is how plain `api` finds `api.default.svc.cluster.local`.
- **`ndots:5`**: a name with **fewer than 5 dots** is first tried with **every search suffix**, and only then as is.

**The classic slow-DNS cause.** Your pod calls `api.github.com` (2 dots < 5), and the resolver tries:

```
api.github.com.default.svc.cluster.local   → NXDOMAIN
api.github.com.svc.cluster.local           → NXDOMAIN
api.github.com.cluster.local               → NXDOMAIN
(+ cloud suffixes: c.<project>.internal on GCP, <region>.compute.internal on AWS)
api.github.com                             → answer
```

Each step is done for both A (IPv4) and AAAA (IPv6), so one lookup becomes 8–12 queries. Under load, CoreDNS
gets hammered and latency grows. The fixes:
- Use FQDNs with a **trailing dot**: `api.github.com.` skips the search list.
- Lower `ndots` per pod: `spec.dnsConfig.options: [{name: ndots, value: "2"}]`.
- Run **NodeLocal DNSCache** (a DNS cache on each node).

**Kubernetes service names:**
- `<svc>.<ns>.svc.cluster.local` → the Service's ClusterIP.
- A **headless** Service (`clusterIP: None`) → the individual pod IPs (used by StatefulSets and databases).
- From another namespace, `<svc>` alone fails; use `<svc>.<ns>`.

**TTLs and caching.** Answers are cached for their TTL, and **NXDOMAIN is cached too** (negative caching). If you
query a record before creating it, you may keep getting "doesn't exist" for minutes. Some runtimes cache in-process
and ignore TTLs (older JVMs cached forever by default). That is why "I changed DNS and nothing happened" is common.

**Why "it's always DNS".** Almost everything starts with a lookup, the failures look like other problems (timeouts,
"connection refused" to a stale IP), and caching means the fix doesn't appear right away.

**`dig` vs what your app sees.** `dig` asks the DNS server directly and **skips `/etc/hosts` and nsswitch**.
`getent hosts <name>` goes through the same path your app uses. When they disagree, that tells you something.

**Try it.**
```bash
cat /etc/resolv.conf
getent hosts my-svc                    # what the app's resolver returns
dig my-svc.default.svc.cluster.local +short
dig api.github.com +search +showsearch # show every search-suffix attempt (newer dig)
dig @8.8.8.8 example.com               # ask a specific server
dig example.com +trace                 # walk from the root servers down
dig example.com | grep -A1 'ANSWER SECTION'   # the number before IN is the remaining TTL
kubectl -n kube-system logs -l k8s-app=kube-dns   # CoreDNS logs (enable the `log` plugin to see queries)
```

## 2.2 TCP basics

**The handshake:** client → `SYN`, server → `SYN-ACK`, client → `ACK`. Then data flows. When this fails, *how* it
fails tells you where to look:

| Symptom | What happened | Usually means |
|---------|---------------|---------------|
| **Connection refused** (fast) | the host answered with `RST` | host reachable, **nothing listening** on that port (or listening only on `127.0.0.1`) |
| **Timeout** (slow) | no answer at all | packets **dropped**: firewall, security group, NetworkPolicy, wrong route, wrong IP |
| **No route to host** | ICMP unreachable | routing problem, or a firewall that REJECTs instead of DROPping |
| **Connection reset by peer** | `RST` mid-connection | the other side or a middlebox killed it: crashed app, idle timeout, proxy |

**The bind address trap.** An app listening on `127.0.0.1:8080` inside a container only accepts connections from
inside that container's network namespace. From another pod you get **refused**. It must listen on `0.0.0.0:8080`
(or `:8080` in Go).

**TIME_WAIT.** The side that **closes first** keeps the connection in `TIME_WAIT` for 60s (on Linux) so stray late
packets aren't mistaken for a new connection. A client opening and closing thousands of short connections per second
to one destination can **run out of ephemeral ports** (about 28k by default). The fix is **connection reuse**
(HTTP keep-alive, connection pools), not kernel tuning.

**Keepalives and idle timeouts.** Load balancers, NATs and firewalls drop connections that stay idle too long (for
example, AWS ALB defaults to 60s, NLB 350s). Two rules:
- A **backend's** keep-alive idle timeout must be **longer than the load balancer's**. Otherwise the backend closes
  a connection the LB is about to reuse, and you get random **502s**.
- Long-lived idle connections (database pools, gRPC streams) need TCP or application keepalives shorter than the
  smallest idle timeout on the path.

**Try it.**
```bash
ss -tlnp                         # listening TCP sockets + owning process: check the address column!
ss -tan state time-wait | wc -l  # how many in TIME_WAIT
ss -tan state established        # live connections
ss -s                            # summary
nc -zv my-svc 8080               # does the handshake complete? refused vs timeout
curl -v --connect-timeout 3 http://my-svc:8080/
```

## 2.3 IP addressing and CIDR

**What it is.** `10.0.0.0/16` means the first 16 bits are fixed: 2^(32−16) = 65,536 addresses.

| CIDR | Addresses | Typical use |
|------|-----------|-------------|
| `/16` | 65,536 | a VPC |
| `/20` | 4,096 | a subnet / pod range |
| `/24` | 256 | a small subnet; GKE gives each node a /24 for pods by default |
| `/28` | 16 | tiny subnets (e.g. GKE control plane) |
| `/32` | 1 | a single host (firewall rules) |

Private ranges (RFC 1918): `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`. The cloud reserves some addresses
in each subnet (AWS 5, GCP 4).

**Kubernetes needs three ranges that must not overlap** with each other, or with anything you will ever connect to
(peered VPCs, VPN, on-prem, kind's Docker network on your laptop):

1. **Node range**: the subnet the VMs live in.
2. **Pod range**: on GKE (VPC-native), a *secondary range* on the subnet. On EKS with the VPC CNI, **pods take real
   IPs from the node subnet**, so subnets run out fast and ENI limits cap max pods per node.
3. **Service range**: **virtual**. ClusterIPs exist only as iptables/IPVS rules from kube-proxy; no interface owns
   them. That is why `ping <ClusterIP>` normally fails even when the Service works. Test with `curl`, not `ping`.

**Why you care.** CIDR choices are **hard to change later**: changing a subnet or pod range usually means
recreating the cluster or the VPC. The common mistakes:
- A pod range too small: new nodes can't get a pod block, so the cluster can't scale.
- Overlap with a VPC you peer with a year later.
- Ranges reused between dev and prod, which breaks the day they need to talk to each other.

Plan them once, on paper, in Terraform variables.

**Try it.**
```bash
ip -br addr                    # interfaces and their CIDRs
ipcalc 10.0.16.0/20            # network, broadcast, host range (apt install ipcalc)
kubectl get nodes -o jsonpath='{.items[*].spec.podCIDR}'   # per-node pod ranges
kubectl cluster-info dump | grep -m1 service-cluster-ip-range
```

## 2.4 Routing and NAT

**Routing.** Each host has a route table. For each packet the kernel picks the **most specific** matching route;
`default` (0.0.0.0/0) catches everything else. Cloud VPCs work the same way, with route tables attached to subnets.

- **Public subnet**: its route table has `0.0.0.0/0 → internet gateway`. Instances with public IPs are directly
  reachable.
- **Private subnet**: no route to the internet gateway. Instances can't be reached from outside, *and can't reach
  out* either.

**NAT (Network Address Translation).** To let private instances reach the internet *outbound only*, add a
**NAT gateway** (AWS) or **Cloud NAT** (GCP). It rewrites the source address to its own public IP (SNAT). Replies
come back through it; unsolicited inbound connections can't start.

**Egress vs ingress:**
- **Ingress**: traffic *into* your thing (users → load balancer → pods).
- **Egress**: traffic *out of* it (pods → external APIs, registries, package mirrors).

**Why you care.** "A private node can't pull an image" is a routing question. The image registry is on the internet,
or behind a cloud API. The node needs one of:
- a NAT route to the internet, or
- **private endpoints**: GCP *Private Google Access* on the subnet (for Artifact Registry), or AWS **VPC endpoints**
  (ECR needs `ecr.api`, `ecr.dkr`, *and* an S3 gateway endpoint, because image layers are served from S3).

**NAT also changes how the outside world sees you:**
- Pod traffic is usually SNATed to the node IP, then to the NAT gateway's IP. **That NAT IP is what a partner's
  allowlist must contain.**
- A NAT has a limited number of ports per VM. Many connections to the same destination can hit **NAT port
  exhaustion** (`dropped` counters on Cloud NAT, `ErrorPortAllocation` on AWS NAT gateways), which looks like random
  connection timeouts.

**Try it.**
```bash
ip route                         # the route table
ip route get 8.8.8.8             # which route + interface a packet to 8.8.8.8 would use
ip route get 10.96.0.10
curl -s ifconfig.me              # the public IP you appear as (= the NAT IP from a private node)
iptables -t nat -L -n | head -50 # on a node: kube-proxy's NAT rules (KUBE-SERVICES, KUBE-SVC-...)
```

## 2.5 Load balancing

**L4 vs L7:**

| | L4 (TCP/UDP) | L7 (HTTP) |
|---|---|---|
| Sees | IPs and ports | method, path, host, headers, cookies |
| Can route by | port | host name, URL path, header |
| TLS | passed through (or terminated, on some products) | terminated at the LB |
| Examples | AWS NLB, GCP passthrough Network LB, a `type: LoadBalancer` Service | AWS ALB, GCP HTTP(S) LB, Ingress / Gateway controllers |
| Client IP | preserved, or lost to SNAT | lost; passed in `X-Forwarded-For` |

**Health checks.** The LB probes backends and stops sending traffic to ones that fail. Three different checks
are in play in Kubernetes, and they mean different things:
- **LB health check**: is this node or pod a valid target?
- **readinessProbe**: should this pod get traffic *right now*? (Failing removes it from endpoints; nothing restarts.)
- **livenessProbe**: is it wedged and needs a restart? (Failing kills the container. **Never** make it depend on a
  database: a DB outage would then restart every pod at once.)

**Where TLS terminates.** Usually at the L7 LB or the ingress controller. From there to the pod is plain HTTP
unless you re-encrypt or run a mesh with mTLS. Know where your boundary is, because headers like
`X-Forwarded-Proto: https` are how the app learns the original request was secure (for redirects and cookie flags).

**The lost client IP.**
- Behind an L7 proxy, the TCP source IP is the proxy's. The real client is in `X-Forwarded-For`. Only **trust**
  that header when it comes from proxies you know (in Gin: `SetTrustedProxies`). Otherwise any client can spoof
  its IP.
- Behind a Kubernetes `LoadBalancer`/`NodePort` Service, kube-proxy may forward to a pod on another node, SNATing
  on the way. `externalTrafficPolicy: Local` keeps the client IP, at the cost of only sending to nodes that run a
  pod (which can be uneven).
- **PROXY protocol** is how an L4 LB passes the client IP to a backend that understands it.

**Try it.**
```bash
kubectl get endpointslices -l kubernetes.io/service-name=my-svc   # which pod IPs are actually behind it
kubectl describe svc my-svc        # Selector + Endpoints: empty endpoints = selector or readiness problem
curl -v -H 'Host: app.example.com' http://<lb-ip>/   # test host-based routing directly
```

## 2.6 TLS

**What it is.** TLS gives you encryption plus **identity**: the server proves it owns the name through a
certificate chain:

```
leaf cert (app.example.com) ← signed by → intermediate CA ← signed by → root CA (in the client's trust store)
```

- **The server must send the leaf *and* the intermediates.** The root is already on the client.
- **A missing intermediate** is the classic "works in my browser, fails in curl / Go / Java" bug. Browsers often
  repair the chain themselves (cached intermediates, or fetching them from the cert's AIA URL). Most other clients
  don't, and fail with "unable to get local issuer certificate" / "x509: certificate signed by unknown authority".
- **SNI (Server Name Indication).** One IP serves many host names, each with its own cert. The client sends the host
  name in the first TLS message so the server can pick the right cert. Without SNI, or with the wrong name, you get
  the default cert and a name-mismatch error. That is why testing by IP fails while testing by name works.
- **Expiry.** Certs expire (Let's Encrypt every 90 days). Automate renewal (**cert-manager** in Kubernetes) and
  alert on expiry, because an expired cert is an outage.
- **mTLS.** The client presents a cert too. Used between services, in service meshes, and by some APIs.

**Try it.**
```bash
# Full handshake, with SNI, showing the chain the server sends
openssl s_client -connect example.com:443 -servername example.com -showcerts </dev/null

# Just the leaf's subject, issuer, dates and names
openssl s_client -connect example.com:443 -servername example.com </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates -ext subjectAltName

# Look for "Verify return code: 0 (ok)" at the end. Anything else names the problem.
curl -v https://example.com 2>&1 | grep -iE 'subject|issuer|expire|SSL'
kubectl get certificate -A        # cert-manager: READY and expiry
```

## 2.7 Firewalls: security groups, firewall rules, NetworkPolicies

**Stateful vs stateless:**
- **Stateful** (AWS security groups, GCP firewall rules, Linux conntrack/iptables, NetworkPolicies): allow the
  outgoing request and **the reply is allowed automatically**.
- **Stateless** (AWS network ACLs): each direction is checked on its own. Allow inbound 443 and you must *also*
  allow outbound to the client's **ephemeral ports** (1024–65535), or replies get dropped. That causes timeouts
  that look impossible.

**The cloud defaults:**
- **AWS security groups**: deny all inbound, allow all outbound. Rules can name *another security group* as the
  source ("allow from the ALB's SG"), which is better than CIDRs.
- **GCP firewall rules**: VPC-wide, with an implied deny-all ingress and allow-all egress. Targets are picked by
  **network tags** or **service accounts**. A rule that targets a tag your nodes lack does nothing.

**Kubernetes NetworkPolicy:**
- Enforced by the **CNI plugin**, not by Kubernetes itself. If the CNI doesn't support it, policies are silently
  ignored. (Check your kind CNI: recent kind ships kindnet with NetworkPolicy support, older versions don't. GKE
  needs Dataplane V2 or network policy enabled. EKS needs the VPC CNI's policy agent turned on, or Calico/Cilium.)
- **Default allow** until a policy selects a pod. Once any policy selects a pod for `Ingress` (or `Egress`),
  everything in that direction that is *not* explicitly allowed is denied.
- **The classic gotcha:** you add a default-deny **egress** policy and suddenly *everything* times out, because
  DNS (UDP *and* TCP port 53 to CoreDNS in `kube-system`) is egress too. Always allow DNS first.

**Why you care.** A firewall drop **times out**; it doesn't refuse. A timeout between two things that "should" talk
means: check the SG / firewall rule / NACL / NetworkPolicy on **both** sides, in **both** directions.

**Try it.**
```bash
kubectl get networkpolicy -A
kubectl describe networkpolicy <name>
# Test from a pod with the same labels as the one that's failing
kubectl run t --rm -it --image=nicolaka/netshoot --labels=app=web -- nc -zv -w3 my-db 5432
iptables -L -n -v | head -50     # on a node: rules and their packet counters (which rule is dropping?)
```

## 2.8 The tools

| Tool | Answers | Examples |
|------|---------|----------|
| `dig` | what does DNS say? | `dig +short name`, `dig @server name`, `dig name +trace` |
| `getent hosts` | what does *the app's* resolver say? | `getent hosts my-svc` |
| `curl -v` | the full story of one HTTP request: DNS, connect, TLS, headers | see below |
| `ss` | what is listening / connected on this host? | `ss -tlnp`, `ss -tan`, `ss -s` |
| `nc` | does a TCP handshake to host:port complete? | `nc -zv -w3 host 5432` |
| `tcpdump` | **do packets arrive at all?** | see below |
| `traceroute` / `mtr` | where along the path do packets stop? | `mtr -rwc 20 host` |
| `ip` | interfaces, addresses, routes | `ip -br addr`, `ip route get <ip>` |

```bash
# curl: skip DNS and force a name → IP mapping (great for testing a new LB before switching DNS)
curl -v --resolve app.example.com:443:203.0.113.10 https://app.example.com/

# curl: where does the time go?
curl -o /dev/null -s -w 'dns:%{time_namelookup} connect:%{time_connect} tls:%{time_appconnect} ttfb:%{time_starttransfer} total:%{time_total}\n' https://example.com

# tcpdump: watch DNS queries leave (see the ndots search-list storm with your own eyes)
tcpdump -i any -nn port 53

# tcpdump: do SYNs arrive on the server? If you see SYN and no SYN-ACK → nothing listening/firewall on host.
# If you never see the SYN → it's dropped before reaching this host (SG, NACL, route, NetworkPolicy).
tcpdump -i any -nn 'tcp port 8080 and tcp[tcpflags] & tcp-syn != 0'
```

`tcpdump` is the final word in an argument about whether traffic reaches you. Run it on **both ends**.

---

# Part 3: Am I "enough"? The scenarios

Try each before reading the answer. Being able to narrow every one down is the bar.

### 1. A pod is `Running`, but another service can't reach it

Work from the outside in:
1. **DNS**: `getent hosts my-svc` from the caller. Does it resolve? Is it the same namespace (else use `my-svc.<ns>`)?
2. **Service → endpoints**: `kubectl get endpointslices -l kubernetes.io/service-name=my-svc`. Empty means the
   selector doesn't match the pod labels, or the pod isn't Ready.
3. **Ports**: Service `port` → `targetPort` must match the port the container really listens on.
4. **Bind address**: `kubectl exec` into the pod and run `ss -tlnp`. `127.0.0.1:8080` won't work; it needs
   `0.0.0.0:8080` / `*:8080`.
5. **NetworkPolicy**: a timeout (rather than refused) points here.

### 2. A container restart-loops with exit code 137

`kubectl describe pod` → `Last State`:
- `Reason: OOMKilled` → it hit its memory limit. Raise the limit or fix the leak; check the runtime knows its limit.
- `Reason: Error`, 137, with **Liveness probe failed** in the events → the kubelet killed it. The probe is wrong,
  or the app is too slow to start (use a `startupProbe`).
- 137 after exactly the grace period on shutdown → SIGTERM never reached the app (PID 1 / shell form).

### 3. A private GKE/EKS node can't pull an image

`kubectl describe pod` → `ErrImagePull` / `ImagePullBackOff` and the message:
- `i/o timeout` / `dial tcp ... timeout` → **network**: no NAT, no route, or no private endpoint for the registry.
  On AWS, remember the S3 gateway endpoint as well.
- `403` / `unauthorized` / `denied` → **IAM**: the node's service account or instance role can't read the registry.
- `not found` / `manifest unknown` → wrong image name, tag or region.

### 4. HTTPS works in the browser but fails from curl or your service

`openssl s_client -connect host:443 -servername host -showcerts`:
- The chain shows only the leaf → **missing intermediate**. Browsers repair it, other clients don't. Serve the
  full chain (`fullchain.pem`, not `cert.pem`).
- The wrong cert comes back → **SNI**: the client isn't sending the name, or you are testing by IP.
- `certificate has expired` → renewal is broken.
- `unknown authority` with an internal CA → the client's trust store doesn't include your CA.

### 5. Requests are slow only from inside the cluster

- `tcpdump -i any port 53` while making one request. A storm of `NXDOMAIN` queries for
  `name.<ns>.svc.cluster.local` and friends → **ndots:5**. Use FQDNs with a trailing dot, or lower `ndots`.
- Intermittent delays of exactly **5 seconds** → a DNS packet got dropped and the resolver retried after its 5s
  timeout (a known conntrack race with parallel A/AAAA lookups over UDP). NodeLocal DNSCache fixes it.
- Use `curl -w` timings to see whether the time goes to `dns`, `connect` or `ttfb`.
- No connection reuse → a new TCP + TLS handshake on every call. Check for a client that is created per request
  instead of shared.

### 6. Terraform works in dev, but prod pods can't talk across zones

- **Firewall rules / security groups** scoped by tag, SG or subnet that only cover one zone's subnet or node pool.
- **Overlapping or reused CIDRs** copied from dev, clashing with a peered network in prod.
- **Network ACLs** (stateless) on the new subnets missing the ephemeral return range.
- **NetworkPolicies** that match pods by labels that differ between environments.
- Test across zones directly: `nc -zv -w3 <pod-ip-in-other-zone> <port>` from a debug pod, and `tcpdump` on the
  receiving node to see whether the SYN arrives.

---

# Part 4: Break your own clusters

Do these on your kind cluster (and then on dev). Break one thing, predict the symptom, observe it, fix it:

| Break | Expected symptom | Where you'd see it |
|-------|------------------|--------------------|
| set `limits.memory: 20Mi` | `OOMKilled`, 137, CrashLoopBackOff | `kubectl describe pod` |
| set `limits.cpu: 50m` | slow responses, no restarts | `cat /sys/fs/cgroup/cpu.stat` (throttled) |
| point `livenessProbe` at a wrong port | restarts every ~30s, 137 | pod events |
| point `readinessProbe` at a wrong port | pod Running, 0/1 Ready, Service has no endpoints | `kubectl get endpointslices` |
| change the Service `selector` | DNS resolves, connections hang or refuse | empty endpoints |
| make the app listen on `127.0.0.1` | refused from other pods, works via `kubectl exec` curl localhost | `ss -tlnp` |
| apply default-deny egress | everything times out, *including DNS* | `nslookup` fails |
| switch the Dockerfile to shell-form `CMD` | rollouts take +30s per pod | `time kubectl delete pod` |
| fill a pod's `emptyDir` (`dd if=/dev/zero ...`) with a `sizeLimit` | pod Evicted | `kubectl get events` |
| (cloud dev) remove the NAT route from the private subnet | new pods: `ImagePullBackOff` timeout | `kubectl describe pod` |

When you can predict every row before you run it, the "Linux & Networking" box on the roadmap is ticked.
