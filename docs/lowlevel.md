# Linux & Networking

Notes on the Linux and networking you need for DevOps work. The goal is not to be a sysadmin. It is to know where to
look when a container, a pod or a VPC breaks.

## Setup

macOS doesn't have `ss`, `strace`, `ip`, `/proc` or cgroups. Run the commands inside Linux:

```bash
docker run --rm -it --privileged --pid=host nicolaka/netshoot bash   # Linux box with all the network tools
kubectl run tmp --rm -it --image=nicolaka/netshoot -- bash           # same, as a pod in the cluster
docker exec -it kind-control-plane bash                              # shell on a kind node
kubectl debug -it <pod> --image=nicolaka/netshoot --target=<container>  # join a running pod
```

---

# Linux

## Namespaces

A container is not a VM. It's a normal process, and the kernel limits what it can see. Each namespace hides one thing:

| Namespace | What the container gets |
|-----------|-------------------------|
| `pid` | its own process list; the app is PID 1 |
| `net` | its own interfaces, IP, routes, ports and `localhost` |
| `mnt` | its own filesystem |
| `uts` | its own hostname |
| `ipc` | its own shared memory |
| `user` | root inside can be a normal user outside |
| `cgroup` | its own view of cgroups |

Containers in one pod share the `net` namespace. That's why a sidecar can call your app on `localhost`, and why two
containers in a pod can't both use port 8080.

There are three ways to create or enter a namespace:

- **`clone()`**: the system call runtimes like `runc` use to start a process in new namespaces.
- **`unshare`**: starts a command in new namespaces from the shell.
- **`nsenter`**: enters the namespaces of a running process. `docker exec` does the same thing (the `setns()` call).

`ps` and `top` read `/proc`. A new PID namespace still shows the host's processes until you mount a fresh `/proc` in it.
That's what `--mount-proc` does below.

```bash
ls -l /proc/self/ns                          # namespaces of the current process
lsns                                         # all namespaces on the machine
unshare --pid --fork --mount-proc bash       # new PID namespace: you are PID 1, `ps` shows almost nothing
nsenter -t <pid> -n ip addr                  # run `ip addr` inside a container's network namespace
```

## cgroups

Namespaces limit what a process sees. cgroups limit how much it can use. Kubernetes limits are cgroup files:

| Pod spec | cgroup file | What happens at the limit |
|----------|-------------|---------------------------|
| `limits.memory` | `memory.max` | the process is killed (OOMKilled) |
| `limits.cpu` | `cpu.max` | the process is slowed down (throttled), not killed |
| `requests.cpu` | `cpu.weight` | its share of CPU when the node is busy |
| `requests.memory` | none | only used for scheduling and eviction |

Things to remember:

- **OOMKilled, exit code 137**: the container used more memory than its limit and the kernel killed it.
  137 = 128 + 9 (SIGKILL).
- **Too little CPU doesn't kill, it slows down.** An app at its CPU limit gets latency spikes. Many teams set CPU
  requests and no CPU limits.
- **File cache counts as memory.** Files the app reads are cached and counted against it. The kernel frees that cache
  first, so high "usage" isn't always a problem. Kubernetes looks at `working_set`, which leaves most of the cache out.
- **The runtime has to know the limit.** Older JVM and Node versions read the host's RAM, not the container's. In Go,
  set `GOMEMLIMIT` a bit below the limit.

```bash
cat /sys/fs/cgroup/memory.max       # memory limit
cat /sys/fs/cgroup/memory.current   # memory in use
cat /sys/fs/cgroup/cpu.max          # "50000 100000" = half a CPU
cat /sys/fs/cgroup/cpu.stat         # nr_throttled > 0 means the CPU limit is being hit

docker run --rm -m 50m python:3-slim python -c "x = bytearray(200*1024*1024)"; echo $?   # 137
```

You can make a cgroup by hand. It's a folder, and the limits are files in it (as root, on the Linux host):

```bash
mkdir /sys/fs/cgroup/my-app                               # the kernel fills it with control files
echo 104857600 > /sys/fs/cgroup/my-app/memory.max         # 100 MB
echo "50000 100000" > /sys/fs/cgroup/my-app/cpu.max       # half a CPU
echo 20 > /sys/fs/cgroup/my-app/pids.max                  # at most 20 processes and threads
echo <pid> > /sys/fs/cgroup/my-app/cgroup.procs           # move a process in; its new children stay in too
```

## What else makes a container

Namespaces and cgroups are most of it. The rest:

- **Capabilities**: root's power split into about 40 separate flags. Runtimes drop the dangerous ones (loading kernel
  modules, rebooting), so root in a container can do less than root on the host.
- **Seccomp**: a filter that blocks dangerous system calls before they run.
- **veth pairs**: a virtual cable. One end is in the container's network namespace, the other is on the host, often
  plugged into a bridge (`docker0`).
- **overlayfs**: the image layers plus a writable layer. See [Filesystems and disk](#filesystems-and-disk).

## PID 1

On a Linux machine, PID 1 is `systemd`. If it dies the machine goes down, so the kernel protects it: **PID 1 ignores
any signal it has no handler for.** A normal process with no SIGTERM handler exits. PID 1 with no handler ignores it.

In a container, your app is PID 1. So when Docker or Kubernetes sends SIGTERM and the app has no handler, nothing
happens. After 10s (Docker) or 30s (Kubernetes) comes SIGKILL, and the app dies mid-request with exit code 137.

Node and Python have no SIGTERM handler by default. Go and Java exit on their own, but without finishing open requests.

Fix it one of two ways:

- **Handle SIGTERM in the app**: stop taking new requests, finish the open ones, exit.
- **Use `docker run --init` (or `tini`)**: tini becomes PID 1, passes SIGTERM to your app, and also cleans up zombie
  processes.

```go
ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM)
defer stop()
<-ctx.Done()
srv.Shutdown(context.Background()) // finish open requests, then return
```

Python: `signal.signal(signal.SIGTERM, handler)`. Node: `process.on('SIGTERM', ...)`. Java: `Runtime.getRuntime().addShutdownHook(...)`.

```bash
docker run -d --name p1 alpine sleep 1000
time docker stop p1          # ~10s: SIGTERM ignored, then SIGKILL
docker rm p1
docker run -d --name p1 --init alpine sleep 1000
time docker stop p1          # instant
docker rm p1
```

## Shutdown in Kubernetes

When a pod is deleted:

1. The pod is marked Terminating. At the same time it's removed from the Service endpoints and the `preStop` hook runs.
2. When `preStop` is done, SIGTERM goes to every container.
3. Kubernetes waits up to `terminationGracePeriodSeconds` (30s by default, counted from step 1).
4. Whatever is still running gets SIGKILL.

Step 1 happens in parallel, so traffic can still arrive for a moment after SIGTERM. If the app exits right away, those
requests fail during deploys. A short `preStop` sleep (about 5s) gives the endpoints time to update.

Exit codes: `0` clean, `1` app error, `137` SIGKILL (OOM or grace period ran out), `143` died from SIGTERM,
`139` segfault.

## ENTRYPOINT and CMD

- **ENTRYPOINT** is the program.
- **CMD** is the default arguments, or the whole command if there's no ENTRYPOINT.

Docker joins them:

```dockerfile
ENTRYPOINT ["./app"]
CMD ["--port=8080"]
# runs: ./app --port=8080
```

What you can override:

| You run | ENTRYPOINT | CMD |
|---------|------------|-----|
| `docker run img` | kept | kept |
| `docker run img --port=9000` | kept | replaced → `./app --port=9000` |
| `docker run --entrypoint sh img` | replaced | cleared |

So CMD is the easy default and ENTRYPOINT is the fixed part.

- **Only CMD** (`CMD ["./app"]`): "run this by default, but you can run something else." `docker run img sh` gives a shell.
- **ENTRYPOINT + CMD**: "this image is this program, CMD holds default flags." `docker run img --help` runs `./app --help`.

Kubernetes uses other names for the same thing:

| Dockerfile | Pod spec |
|------------|----------|
| `ENTRYPOINT` | `command` |
| `CMD` | `args` |

If you set `command` in Kubernetes, the image's CMD is dropped too, even if you don't set `args`.

### `[...]` vs plain string

```dockerfile
CMD ["./app", "--port=8080"]   # exec form
CMD ./app --port=8080          # shell form
```

**Exec form** runs the program directly, with no shell:

- `./app` is PID 1 and gets SIGTERM.
- No shell features: `$PORT`, `&&`, `|` and `>` are passed as plain text. `["echo", "$HOME"]` prints `$HOME`.
- Works in images with no shell (distroless, `scratch`).

**Shell form** is run as `/bin/sh -c "./app --port=8080"`:

- Shell features work.
- `sh` can end up as PID 1 and not pass SIGTERM to the app.
- Needs `/bin/sh` in the image.

Gotchas:

1. **Use double quotes in the array.** It's JSON. `CMD ['./app']` isn't valid JSON, so Docker treats it as shell form
   and runs the text `['./app']`.
2. **A shell-form ENTRYPOINT ignores CMD and `docker run` arguments.** Always write ENTRYPOINT in exec form.
3. **Don't mix forms.** `ENTRYPOINT ["./app"]` with `CMD ./x` passes `/bin/sh -c ./x` as arguments to your app.

### Entrypoint scripts

When you need some setup before the app starts, use a script and end it with `exec`:

```sh
#!/bin/sh
# docker-entrypoint.sh
set -e
./migrate --db "$DATABASE_URL"
exec ./app "$@"
```

```dockerfile
ENTRYPOINT ["/docker-entrypoint.sh"]
CMD ["--port=8080"]
```

`exec` replaces the shell with the app, so the app becomes PID 1 and gets SIGTERM. `"$@"` passes the CMD arguments
through, so they can still be overridden. The official `postgres` and `nginx` images do this.

For a Go binary on distroless, this is enough:

```dockerfile
ENTRYPOINT ["/app"]
```

## Filesystems and disk

An image is a stack of read-only layers. A running container adds one writable layer on top (overlayfs).

- Changing a file from the image copies it into the writable layer first.
- Deleting a file in a later layer only hides it. The image doesn't get smaller. `RUN rm big.tar` in its own step saves
  nothing. Delete it in the same `RUN` that created it, or use a multi-stage build.
- **The writable layer is deleted with the container.** Anything that must survive goes on a volume: `emptyDir` (lives as
  long as the pod), a PersistentVolume (outlives the pod), a ConfigMap or Secret (read-only).

Problems you'll see:

- **Files gone after a restart**: they were written into the container, not a volume.
- **Node disk full**: logs, writable layers and images all live on the node's disk. When it fills up, the kubelet removes
  images, then evicts pods (`Evicted`, `DiskPressure`).
- **Out of inodes**: `df -h` shows free space but `df -i` shows 100%. Too many small files. Writes fail with
  "No space left on device".
- **Deleted file still taking space**: a process still has it open. `df` says full, `du` can't find it.
- `readOnlyRootFilesystem: true` is a good default. If the app writes to `/tmp`, mount an `emptyDir` there.

```bash
df -h; df -i                       # space and inodes
du -xh / 2>/dev/null | sort -h | tail -20
lsof +L1                           # deleted files that are still open
docker image history <image>       # size of each layer
docker diff <container>            # what the container changed
```

## CPU, load and memory

**Load average** (`uptime`) is the number of processes running, waiting for a CPU, or stuck waiting on disk (state `D`),
averaged over 1, 5 and 15 minutes. Compare it to the core count (`nproc`): load 8 on 8 cores is busy, on 2 cores it's
overloaded.

High load with low CPU usage means processes are waiting on disk or network storage. More CPU won't help.

**CPU in `top`**: `us` your code, `sy` kernel, `wa` waiting on disk, `st` stolen by the hypervisor (common on cheap
cloud instances like AWS `t3`).

**Memory in `free -h`**: `free` is supposed to be low, because Linux uses spare RAM as cache. Look at `available`.
When memory runs out, the OOM killer picks a process to kill.

Under memory pressure Kubernetes evicts pods in this order: `BestEffort` (no requests or limits) first, then
`Burstable`, then `Guaranteed` (requests equal limits).

```bash
uptime; nproc
top                    # press 1 for each core; watch us/sy/wa/st
vmstat 1               # r = waiting for CPU, b = stuck on IO, si/so = swap
iostat -x 1            # disk busy % and wait times
free -h
dmesg -T | grep -iE 'killed process|out of memory'   # OOM kills
kubectl top pod; kubectl top node
kubectl describe node <node> | grep -A5 Conditions   # MemoryPressure, DiskPressure
```

## When a process hangs

`/proc` isn't on disk. The kernel generates its files when you read them.
`/proc/<pid>/` shows a running process from the inside. `strace` shows its system calls: each file open, connect and
read. `lsof` lists its open files and sockets.

If an app hangs and the logs say nothing, `strace` shows what it's waiting on: a `connect()` that never gets an answer,
a `read()` that never gets data, a lock.

```bash
cat /proc/<pid>/status                  # state, threads, memory
cat /proc/<pid>/limits                  # its real limits
ls -l /proc/<pid>/fd                    # open files and sockets
cat /proc/<pid>/environ | tr '\0' '\n'  # its environment

strace -f -p <pid>                      # watch live
strace -f -e trace=network -p <pid>     # only network calls
strace -c -p <pid>                      # summary by syscall

lsof -p <pid>                           # everything it has open
lsof -i :8080                           # who uses port 8080
```

## File descriptors

Every open file, socket and pipe uses a file descriptor. Each process has a limit (`ulimit -n`).

- **"too many open files"** on a server almost always means sockets. Every incoming and outgoing connection uses one.
  A limit of 1024 runs out fast.
- **A leak** is when connections are never closed and the count keeps going up. In Go, a missing `resp.Body.Close()`
  is the usual cause.
- The limit comes from whatever started the process: `LimitNOFILE=` in systemd, the runtime's settings for containers.
  Changing `ulimit` in your shell doesn't affect a running service.

```bash
ulimit -n; ulimit -Hn                   # soft and hard limit
grep 'open files' /proc/<pid>/limits    # limit of a running process
ls /proc/<pid>/fd | wc -l               # how many it uses now
```

---

# Networking

## DNS

How Linux turns a name into an IP:

1. `/etc/nsswitch.conf` sets the order, usually `hosts: files dns`.
2. `files` is `/etc/hosts`.
3. `dns` is the servers in `/etc/resolv.conf`.

In a Kubernetes pod, `/etc/resolv.conf` looks like this:

```
nameserver 10.96.0.10
search default.svc.cluster.local svc.cluster.local cluster.local
options ndots:5
```

- `search`: suffixes to try. That's how `api` finds `api.default.svc.cluster.local`.
- `ndots:5`: a name with fewer than 5 dots is tried with every suffix first.

So a call to `api.github.com` (2 dots) does this:

```
api.github.com.default.svc.cluster.local   → not found
api.github.com.svc.cluster.local           → not found
api.github.com.cluster.local               → not found
(+ cloud suffixes like c.<project>.internal on GCP)
api.github.com                             → found
```

Each try is done twice (IPv4 and IPv6), so one lookup becomes 8–12 queries. Under load, DNS gets slow. Fixes:

- Add a trailing dot to external names: `api.github.com.`
- Lower `ndots` in the pod: `dnsConfig.options: [{name: ndots, value: "2"}]`
- Run NodeLocal DNSCache.

Service names: `<svc>.<ns>.svc.cluster.local` gives the Service IP. A headless Service (`clusterIP: None`) gives the pod
IPs. From another namespace, use `<svc>.<ns>`.

**Caching**: answers are cached for their TTL. "Not found" is cached too, so if you looked up a record before creating it,
you may keep getting "not found" for a while.

**`dig` vs `getent`**: `dig` asks the DNS server directly and skips `/etc/hosts`. `getent hosts <name>` goes the same way
your app does. If they disagree, that's a clue.

```bash
cat /etc/resolv.conf
getent hosts my-svc
dig my-svc.default.svc.cluster.local +short
dig @8.8.8.8 example.com           # ask a specific server
dig example.com +trace             # follow the lookup from the root
```

## TCP

A connection starts with a handshake: `SYN` → `SYN-ACK` → `ACK`. How it fails tells you where to look:

| Error | What happened | Usually |
|-------|---------------|---------|
| Connection refused (fast) | the host answered "no" | nothing listening on that port, or it listens only on `127.0.0.1` |
| Timeout (slow) | no answer at all | a firewall, security group or NetworkPolicy dropped it, or the route or IP is wrong |
| No route to host | the network said no | routing problem |
| Connection reset | the connection was cut | the app crashed, or a proxy or idle timeout closed it |

**Bind address**: an app listening on `127.0.0.1:8080` only accepts connections from inside its own container. Other pods
get "refused". Listen on `0.0.0.0:8080` (`:8080` in Go).

**TIME_WAIT**: the side that closes first keeps the connection for 60s. A client that opens and closes thousands of
connections per second can run out of ports. Reuse connections (keep-alive, pools).

**Idle timeouts**: load balancers and NATs drop idle connections (AWS ALB after 60s by default). Set the backend's idle
timeout longer than the load balancer's. Otherwise the backend closes connections the LB still uses, and you get random
502s.

```bash
ss -tlnp                           # listening ports and their process; check the address
ss -tan state time-wait | wc -l    # connections in TIME_WAIT
ss -s                              # summary
nc -zv my-svc 8080                 # does the handshake work?
curl -v --connect-timeout 3 http://my-svc:8080/
```

## IPs and CIDR

`10.0.0.0/16` means the first 16 bits are fixed, so 2^16 = 65,536 addresses.

| CIDR | Addresses | Used for |
|------|-----------|----------|
| `/16` | 65,536 | a VPC |
| `/20` | 4,096 | a subnet or pod range |
| `/24` | 256 | a small subnet; GKE gives each node a /24 for pods |
| `/28` | 16 | tiny subnets |
| `/32` | 1 | one host |

**Private ranges.** These three blocks are for private networks. They aren't routed on the internet, so anyone can use
them inside their own network:

| Range | Addresses | From – to |
|-------|-----------|-----------|
| `10.0.0.0/8` | ~16.7 million | 10.0.0.0 – 10.255.255.255 |
| `172.16.0.0/12` | ~1 million | 172.16.0.0 – 172.31.255.255 |
| `192.168.0.0/16` | 65,536 | 192.168.0.0 – 192.168.255.255 |

VPCs, subnets, pod ranges and service ranges all come from these. So do your home router (`192.168.x.x`) and Docker
(`172.17.x.x`). Everyone picks from the same three blocks, which is why overlaps are so common.

**Reserved addresses.** The cloud keeps a few addresses in every subnet. In `10.0.1.0/24` (256 addresses):

| | AWS | GCP |
|---|-----|-----|
| `.0` | network address | network address |
| `.1` | VPC router | default gateway |
| `.2` | DNS | usable |
| `.3` | reserved | usable |
| `.254` | usable | reserved |
| `.255` | broadcast | broadcast |
| **Usable** | **251** | **252** |

This only matters for small subnets. A `/28` has 16 addresses but only 11 usable on AWS. On EKS every pod takes an IP
from the subnet, so it fills up faster than the size suggests.

Kubernetes needs three ranges, and they must not overlap with each other or with any network you'll connect to later
(peered VPCs, VPN, on-prem):

1. **Nodes**: the subnet the VMs are in.
2. **Pods**: see below. EKS and GKE handle this differently.
3. **Services**: virtual. Service IPs exist only as kube-proxy rules. That's why `ping <service-ip>` fails even when the
   Service works. Test with `curl`.

These ranges are hard to change later: usually it means a new cluster or a new VPC. Plan them once, up front.

### Pod IPs: EKS vs GKE

On both clouds a pod gets a real VPC IP that anything in the VPC can reach. The difference is where the IP comes from.

**EKS: pods share the node subnet.** The AWS VPC CNI attaches extra network interfaces (ENIs) to each node and gives
pods IPs from the same subnet the nodes are in:

```
subnet 10.0.1.0/24 (251 usable)
├── node-1      10.0.1.10
│   ├── pod-a   10.0.1.11
│   └── pod-b   10.0.1.12
├── node-2      10.0.1.20
│   └── pod-c   10.0.1.21
```

Nodes and pods use the same pool. 3 nodes with 80 pods each fill a `/24`, and new pods stay `Pending`. Each instance
type also caps pods by how many ENIs and IPs it supports: a `t3.medium` fits 17 pods, whatever CPU is free.

Fixes: bigger subnets (a `/19` per zone), prefix delegation (a block of 16 IPs per ENI slot instead of one), or custom
networking (pods in their own subnets, often from an extra range like `100.64.0.0/16`).

**GKE: pods get their own range.** The subnet has separate ranges inside it:

```
subnet
├── primary range    10.0.0.0/20   → nodes
├── secondary range  10.4.0.0/14   → pods
└── secondary range  10.8.0.0/20   → services
```

Each node gets its own `/24` from the pod range (110 pods max by default):

```
node-1  10.0.0.2   pods: 10.4.0.0/24
node-2  10.0.0.3   pods: 10.4.1.0/24
```

Pods never use up node IPs. The catch is that **the pod range limits the number of nodes**: every node takes a full
`/24`, even with 5 pods on it. A `/14` pod range fits 1024 nodes; a `/20` fits only 16. Lowering max pods per node gives
each node a smaller block and fits more nodes.

| | EKS | GKE |
|---|-----|-----|
| Pod IPs come from | the node subnet | a separate pod range |
| What runs out | the subnet | the pod range, one `/24` per node |
| Pods per node limited by | instance type | max pods setting (110) |
| Ask yourself | is the subnet big enough for all pods? | is the pod range big enough for all nodes? |

**On kind** (and overlay plugins like Flannel or Calico in VXLAN mode), pods get IPs from a range that exists only inside
the cluster. The outside network doesn't know these IPs, so traffic goes through the node. No VPC IPs are used, but
nothing outside the cluster can reach a pod directly.

```bash
ip -br addr                                                 # interfaces and their CIDRs
ipcalc 10.0.16.0/20                                         # range details
kubectl get nodes -o jsonpath='{.items[*].spec.podCIDR}'    # pod range of each node
```

## Routing and NAT

Each host and each VPC subnet has a route table. The most specific match wins, and `0.0.0.0/0` catches everything else.

- **Public subnet**: has a route to the internet gateway.
- **Private subnet**: doesn't. Nothing can reach in, and nothing can reach out.

To let a private subnet reach out, add a **NAT gateway** (AWS) or **Cloud NAT** (GCP). Outgoing traffic leaves with the
NAT's public IP. Replies come back. New connections from outside can't get in.

- **Ingress**: traffic coming in (users → LB → pods).
- **Egress**: traffic going out (pods → external APIs, registries).

**A private node can't pull an image** because the registry is outside. It needs either a NAT route, or a private path:
Private Google Access on GCP, or VPC endpoints on AWS (ECR needs `ecr.api`, `ecr.dkr` and an S3 gateway endpoint, because
the image layers live in S3).

Because of NAT, the outside world sees the NAT's IP, not the pod's. That IP is what goes on a partner's allowlist. A NAT
also has a limited number of ports. Many connections to one destination can use them up and cause random timeouts.

```bash
ip route                 # route table
ip route get 8.8.8.8     # which route a packet would take
curl -s ifconfig.me      # your public IP (the NAT IP, from a private node)
```

## Load balancers

| | L4 | L7 |
|---|----|----|
| Sees | IPs and ports | HTTP: host, path, headers |
| Routes by | port | host name, path |
| TLS | passed through | ends at the LB |
| Examples | AWS NLB, `type: LoadBalancer` Service | AWS ALB, GCP HTTP(S) LB, Ingress |
| Client IP | kept or lost | in `X-Forwarded-For` |

There are three different health checks:

- **LB health check**: should the LB send traffic to this node or pod?
- **readinessProbe**: should this pod get traffic now? Failing removes it from the Service. Nothing restarts.
- **livenessProbe**: is the app stuck? Failing restarts the container. Don't make it check the database, or a database
  outage restarts every pod.

**TLS** usually ends at the LB or ingress. From there to the pod it's plain HTTP. The app learns the original request was
HTTPS from `X-Forwarded-Proto`.

**Client IP**: behind an L7 proxy, the real client IP is in `X-Forwarded-For`. Only trust that header from proxies you
know (in Gin: `SetTrustedProxies`), or anyone can fake it. For a `LoadBalancer` Service, `externalTrafficPolicy: Local`
keeps the client IP, but only nodes running the pod get traffic.

```bash
kubectl get endpointslices -l kubernetes.io/service-name=my-svc   # which pods are behind the Service
kubectl describe svc my-svc                                       # empty endpoints = wrong selector or pod not ready
curl -v -H 'Host: app.example.com' http://<lb-ip>/                # test host-based routing
```

## TLS

A certificate proves the server owns the name. It comes as a chain:

```
app.example.com  ←signed by←  intermediate CA  ←signed by←  root CA (already on the client)
```

- **The server must send its cert and the intermediates.** A missing intermediate usually works in a browser (browsers
  fix the chain themselves) and fails in curl, Go or Java with "unknown authority". Serve `fullchain.pem`, not `cert.pem`.
- **SNI**: one IP serves many names. The client sends the name it wants, and the server picks the matching cert. Test with
  an IP instead of the name and you get the wrong cert.
- **Expiry**: certs expire (Let's Encrypt every 90 days). Renew them automatically (cert-manager) and alert before they
  expire.
- **mTLS**: the client shows a cert too. Used between services.

```bash
openssl s_client -connect example.com:443 -servername example.com -showcerts </dev/null   # full chain
openssl s_client -connect example.com:443 -servername example.com </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates                                           # name, issuer, dates
# "Verify return code: 0 (ok)" at the end means the chain is good
kubectl get certificate -A          # cert-manager status
```

## Firewalls

A connection goes both ways: a request, then a reply.

**Stateful** firewalls remember the request, so the reply is allowed automatically. AWS security groups, GCP firewall
rules and NetworkPolicies all work this way.

```
rule: allow request
you ── request ──► ✅ ──► server
you ◄── reply ──── ✅ ◄── server      (allowed automatically)
```

**Stateless** firewalls don't remember. The reply needs its own rule, or it's blocked. AWS network ACLs work this way.

```
rule: allow request   (no rule for the reply)
you ── request ──► ✅ ──► server
you ◄──    ✖     ── ❌ ◄── server      (reply blocked → timeout)
```

The reply goes back to a random port on the client, so a NACL needs "allow outbound 1024–65535" for replies. If a
connection times out while the security group looks right, check the NACL.

**AWS security group**: attached to a server. By default nothing comes in and everything goes out:

```
internet ── request ──► ❌  server      (in: blocked)
server   ── request ──► ✅  internet    (out: allowed)
```

You add rules like "allow 443 in". A rule can also say "allow from the load balancer's security group" instead of an
IP, so the server only accepts traffic that came through the load balancer.

**GCP firewall rule**: same defaults. But a rule isn't attached to a server. You give servers a label (a **tag**), and
the rule says which tag it's for:

```
rule "allow 443 in"  → tag: web

server A  (tag: web)  ✅ rule applies
server B  (no tag)    ❌ rule ignored, still blocked
```

Forget the tag on a server and the rule does nothing for it. Rules can also target a service account instead of a tag.

**NetworkPolicy**:

- Enforced by the CNI plugin. If the CNI doesn't support it, policies are silently ignored. Check this on kind, and on
  GKE and EKS it has to be turned on.
- Everything is allowed until a policy selects a pod. After that, anything not allowed in that direction is blocked.
- With a default-deny **egress** policy, DNS breaks too and everything times out. Always allow port 53 (UDP and TCP) to
  CoreDNS.

A firewall drop shows up as a **timeout**, not "refused". When two things time out, check rules on both sides, in both
directions.

```bash
kubectl get networkpolicy -A
kubectl run t --rm -it --image=nicolaka/netshoot --labels=app=web -- nc -zv -w3 my-db 5432   # test with the same labels
iptables -L -n -v | head -50       # on a node: rules and how many packets each one matched
```

## Tools

| Tool | Answers |
|------|---------|
| `dig` | what does DNS say? |
| `getent hosts` | what does the app's resolver say? |
| `curl -v` | what happened in one HTTP request: DNS, connect, TLS, headers |
| `ss` | what's listening and connected here? |
| `nc -zv` | does a TCP connection to host:port work? |
| `tcpdump` | do packets arrive at all? |
| `traceroute` / `mtr` | where on the way do packets stop? |
| `ip` | interfaces, addresses, routes |

```bash
# send a name to a specific IP, without changing DNS (test a new LB)
curl -v --resolve app.example.com:443:203.0.113.10 https://app.example.com/

# where does the time go?
curl -o /dev/null -s -w 'dns:%{time_namelookup} connect:%{time_connect} tls:%{time_appconnect} first-byte:%{time_starttransfer} total:%{time_total}\n' https://example.com

# watch DNS queries (you can see the ndots retries)
tcpdump -i any -nn port 53

# do connection attempts reach the server?
tcpdump -i any -nn 'tcp port 8080 and tcp[tcpflags] & tcp-syn != 0'
```

`tcpdump` settles "is the traffic getting here or not". Run it on both ends.

---

# Is it enough?

Try each one before reading the answer. If you can work out where to look in all six, you know enough.

**1. The pod is Running, but another service can't reach it.**
1. DNS: `getent hosts my-svc` from the caller. Other namespace? Use `my-svc.<ns>`.
2. Endpoints: `kubectl get endpointslices`. Empty means the selector is wrong or the pod isn't ready.
3. Ports: the Service `targetPort` must match the port the app listens on.
4. Bind address: `ss -tlnp` in the pod. `127.0.0.1` won't work.
5. Timeout instead of refused? Check NetworkPolicy.

**2. A container keeps restarting with exit code 137.**
`kubectl describe pod`:
- `OOMKilled`: memory limit. Raise it or fix the leak.
- Events say the liveness probe failed: the probe is wrong, or the app starts slowly (add a `startupProbe`).
- 137 after exactly the grace period on stop: SIGTERM never reached the app (PID 1, shell form).

**3. A private node can't pull an image.**
Read the error in `kubectl describe pod`:
- `timeout`: network. No NAT, no route, or no endpoint for the registry (on AWS, also the S3 endpoint).
- `403` / `unauthorized`: IAM. The node can't read the registry.
- `not found`: wrong image name, tag or region.

**4. HTTPS works in the browser but not in curl or your service.**
Run `openssl s_client ... -showcerts`:
- Only one cert in the chain: missing intermediate. Serve the full chain.
- Wrong cert: SNI, or you're testing by IP.
- Expired: renewal is broken.
- Unknown authority with your own CA: the client doesn't trust that CA.

**5. Requests are slow only from inside the cluster.**
- `tcpdump -i any port 53` during one request. Lots of "not found" queries: `ndots:5`.
- Delays of exactly 5 seconds: a DNS packet was lost and retried. NodeLocal DNSCache helps.
- `curl -w` timings show whether time goes to DNS, connect or the response.
- A new connection for every call: create the HTTP client once and reuse it.

**6. It works in dev, but in prod pods can't talk across zones.**
- Firewall rules or security groups that only cover one zone's subnet or node pool.
- CIDRs copied from dev that overlap with something in prod.
- Network ACLs on the new subnets without the return port range.
- NetworkPolicies matching labels that differ between environments.
- Test directly with `nc -zv` to a pod in the other zone, and `tcpdump` on the receiving node.

---

# Break your own cluster

On kind, then on dev. Break one thing, guess what happens, check, fix:

| Break | What you should see | Where |
|-------|---------------------|-------|
| `limits.memory: 20Mi` | OOMKilled, 137, CrashLoopBackOff | `kubectl describe pod` |
| `limits.cpu: 50m` | slow, no restarts | `cpu.stat` throttling |
| liveness probe on a wrong port | restarts, 137 | pod events |
| readiness probe on a wrong port | Running but 0/1 Ready, no endpoints | `kubectl get endpointslices` |
| wrong Service selector | DNS works, connections fail | empty endpoints |
| app listens on `127.0.0.1` | refused from other pods | `ss -tlnp` |
| default-deny egress policy | everything times out, DNS too | `nslookup` fails |
| shell-form `CMD` | every rollout is 30s slower per pod | `time kubectl delete pod` |
| fill an `emptyDir` with a `sizeLimit` | pod Evicted | `kubectl get events` |
| remove the NAT route (cloud) | new pods can't pull images | `kubectl describe pod` |

When you can guess every row before you run it, you're done.
