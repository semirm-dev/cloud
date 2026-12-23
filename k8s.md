# Kubernetes notes

## Pods

- group multiple containers together as a single unit
- multiple containers in same pod share same linux network and uts namespace but not filesystem
- all pods in all nodes can see each other, same network space, no NAT needed
- pods are single scalable units, can not scale single container in pod, only a whole pod
- use volumes to share data across all containers in a pod
- volume is defined in pod definition
- volumeMount is used in container definition to mount volume
- mounting directories in volumeMount will completely override existing directory, use subPath in volumeMount
- volume lifecycle is tied to pod (most of volume types), if pod dies then volumes die also
- nodeSelector for simple pod:node matching
- affinity:matchExpressions for complex pod:node matching
- volume types:
  - emptyDir{}, empty directory, tied to pod lifecycle
  - gitRepo{}, emptyDir{} with github repository branch as initial content, tied to pod lifecycle
  - hostPath{}, filesystem from node (host) where pod is scheduled, tied to node lifecycle
  - NAS (network attached storage) volumes | NFS (network file system):
    - types: gcePersistentDisk, awsElasticBlockStore, azureFile, azureDisk...
    - lifecycle not tied to node/pod, storage on remote location (cloud)
    - best option to store persistent data, it will survive node/pod crash
  - PersistentVolume{}, nfs volume definitions, cluster level, not used in pods directly
  - PersistentVolumeClaim{}, used in pod definitions to request PersistentVolume
  - storageClass{} for dynamic persistenv volume provisioning, specific to storage provider
  - configMap{}, each entry of ConfigMap will create a file to container, all files are updated automatically (but not in processes)
  - secret{}, stored on tmpfs (memory), stored only on nodes that run pods that need access to. Only base64-encoded by default, not encrypted, unless encryption at rest is turned on
- service account
  - two types of accounts: user (admin, developer) and service (k8s api, prometheus, jenkins)
  - each namespace has default service account with limited access
  - service account requires secret token (<1.22 token automatically created, >1.24 requires manual creation)
  - each pod is by default assigned volume from default service account
- node taint
  - kubectl taint nodes node1 [params] to organize pods scheduling
  - taint tells node to accept specific pods, but it doesnt mean pod will be scheduled on tainted node!
  - add toleration config to pod definition to tell pod to tolerate specific node taint
- taint/toleration vs affinity
  - taint/toleration, node side, protect node from pods
  - affinity, pod side, protect pod being placed on node
- patterns
  - sidecar, logs, send logs to log server
  - adapter, middleware between sidecar container and destination (log server)
  - ambassador, proxy container between pod and external destination (db, access external svc as localhost)
- pod ready state control, when the application is ready to be used
- readiness probe, healthchecks, delays, interval to run, initially on pod start
- liveness probe, continues healthchecks after pod is deployed, after container crashes/restarts
- use initContainer for requirements setup (db create...)
- kubectl describe pod -> conditions to check pod scheduling conditions


## Load balancing

- LoadBalancer service kind requires its own load balancer and publich IP
  - means n services = n load balancers + public IPs
- Ingress kind requires only one, host and path is used to forward traffic to different services
  - means n services = 1 Ingress (load balancer + IP)
  - multiple hosts (foo.example.com and bar.example.com) should/could point to same Ingress Controller IP - this is the difference from LoadBalancer
  - configure ingress controller (nginx, haproxy) + define ingress resource (k8s manifest)
  - ingress controller =
    - k8s nginx-ingress-controller container deployment
    - service (nodeport), expose ingress controller to external world
    - service account, with some custom roles/permissions, requires to let nginx-controller do some intelligent logic
  - ingress resource =
    - define routing rules

### Headless service

- creates dns for each pod, podname+headless-svc-name+host
- does not provide loadbalancing
- clusterIP: None

## IAM

- create iam role, assign desired policies
- create k8s service account, assign it to deployment/pod
- annotate k8s service account with iam role
  - annotations:

    ```yaml
    eks.amazonaws.com/role-arn: my-aws-iam-role-arn
    ```

- Services → AWS (IRSA): your pods needed to call AWS. Create an IAM role and put it in the service account's annotation.
- Engineers → cluster (access entries): people needed to use kubectl. Their AWS identity mapped with an EKS access entry, and access policies or RBAC decide what they can do. Older clusters use the aws-auth configMap for this.

## Production Cloud & GKE Reference Stack

### 1. Foundation (Network & Compute)

- **VPC & Subnets:** Isolated network carved from 10.0.0.0/8 with non-overlapping CIDRs (Non-Prod vs. Prod VPCs; separate ranges for Nodes, Pods, and Services).
- **GKE Worker Nodes (VMs):** Private compute instances (no public IPs) running containerized microservices.

### 2. Traffic & Connectivity

- **Cloud Router + Cloud NAT:** Regional control plane + SNAT gateway enabling outbound internet access (image pulls, external APIs) from private nodes.
- **Cloud Load Balancer + Cloud DNS + TLS:** Public HTTPS front door routing inbound user traffic directly to Pods via Network Endpoint Groups (NEGs).
- **VPC Firewall Rules:** Ingress traffic control allowing Google Load Balancer health probes (35.191.0.0/16, 130.211.0.0/22) and IAP SSH (35.235.240.0/20) while isolating internal tiers.
- **Private Service Access:** private VPC Network Peering tunnel between your VPC and Google's managed-service VPC

### 3. Security, Delivery & Operations

- **IAM & Workload Identity:** Binds Kubernetes ServiceAccounts to dedicated GCP IAM roles so Pods access Secret Manager/Storage without static JSON keys.
- **Artifact Registry:** Regional private container registry storing microservice Docker images.
- **GitOps (ArgoCD / Flux):** Continuous delivery syncing Helm charts/manifests from Git into dev, stg, and prod clusters.
- **Observability:** Cloud Logging, Cloud Monitoring (or Prometheus/Grafana/OpenTelemetry), and billing budget alerts.

## Cloud NAT

Cloud NAT gateways (like GCP Cloud NAT, AWS NAT Gateway, and Azure NAT Gateway) are strictly for outbound-initiated traffic.

Technically, NAT works in both directions for a single established connection:

- Outbound (SNAT — Source NAT): Your private VM (10.10.0.5) sends a request to api.stripe.com. Cloud NAT rewrites the source IP to its public NAT IP and records the connection in a temporary mapping table.
- Return Inbound (DNAT — Destination NAT): When api.stripe.com sends the HTTP response back, Cloud NAT checks its mapping table, sees it belongs to an existing outbound session, and forwards the reply back to 10.10.0.5.

However, if a random client on the internet tries to initiate a new, unsolicited inbound connection to that NAT public IP, Cloud NAT drops it immediately because there is no matching outbound entry in its table.

### How Inbound User Traffic Actually Enters (If Not Through NAT)?

Because Cloud NAT blocks unsolicited inbound connections, cloud architectures split ingress and egress into two completely separate paths:

- Outbound Traffic (Egress): Private Pods/VMs -> Cloud NAT -> External Internet
- Inbound Traffic (Ingress): Internet Users -> Cloud Load Balancer (which holds a public IP and TLS certificate) -> Private GKE Pods/VMs (10.10.x.x / 10.20.x.x)

## PodDisruptionBudget

```yaml
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: payments-api-pdb
  namespace: prod
spec:
  minAvailable: 2
  selector:
    matchLabels:
      app: payments-api
```

## ResourceQuota

```yaml
apiVersion: v1
kind: ResourceQuota
metadata:
  name: team-payments-quota
  namespace: team-payments
spec:
  hard:
    requests.cpu: "16"
    requests.memory: 32Gi
    limits.cpu: "32"
    limits.memory: 64Gi
    pods: "50"
```

## LimitRange

```yaml
apiVersion: v1
kind: LimitRange
metadata:
  name: default-container-limits
  namespace: team-payments
spec:
  limits:
    - type: Container
      defaultRequest:
        cpu: 250m
        memory: 256Mi
      default:
        cpu: "1"
        memory: 1Gi
      max:
        cpu: "4"
        memory: 8Gi
```

## PriorityClass

```yaml
apiVersion: scheduling.k8s.io/v1
kind: PriorityClass
metadata:
  name: tier-1-critical
value: 100000
globalDefault: false
preemptionPolicy: PreemptLowerPriority
description: "Customer-facing critical services"
```

## Pod settings that share the node

Normally a pod is isolated from the node it runs on. Each of these settings removes a part of that isolation. A normal app needs none of them.

### `hostPID: true`

Shares the node's **processes**: the pod sees everything running on the node, not just itself.

- **Risk:** sees passwords passed as command arguments. As root, may read other apps' env vars or kill them
- **Needed by:** monitoring and debugging tools
- **Safer option:** `shareProcessNamespace: true` shares processes only between containers in the same pod

### `hostNetwork: true`

Shares the node's **network**: the pod uses the node's IP, ports and localhost.

- **Risk:** reaches IMDS (the node's IAM role) even with hop limit 1, and services listening only on the node's localhost
- **Needed by:** kube-proxy, network plugins, node monitoring
- **Safer option:** a Service or Ingress to expose an app

### `hostPath` volume

Shares the node's **files**: mounts a folder from the node into the pod.

- **Risk:** can read or change the node's files, depending on the path. Mounting `/` exposes everything
- **Needed by:** log collectors, storage and network plugins
- **Safer option:** `emptyDir` for temporary files, a PersistentVolumeClaim for data to keep

### `privileged: true`

Removes **almost all isolation**: the container is effectively root on the node.

- **Risk:** the worst of the four. Together with `hostPID` it gives a root shell on the node: `nsenter -t 1 -a`
- **Needed by:** kube-proxy, some storage and network plugins
- **Safer option:** add only the one capability needed, with `capabilities.add`

### How to block and find them

Block all four with a label on the app namespace (not on kube-system, system pods need them):

```yaml
metadata:
  labels:
    pod-security.kubernetes.io/enforce: baseline
```

Find pods that use `hostPID` (for `hostNetwork`, change the name in the command):

```bash
kubectl get pods -A -o json | jq -r '.items[] | select(.spec.hostPID) | "\(.metadata.namespace)/\(.metadata.name)"'
```
