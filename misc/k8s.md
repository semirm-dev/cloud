# Kubernetes notes

## Pods

- **Pod:** smallest unit you scale; its containers share network, not filesystem
- **Pod network:** every pod reaches every other pod without NAT
- **initContainer:** runs to completion before the app starts
- **Sidecar:** helper next to the app (logs, proxy)
- **Service account:** the pod's identity; token is short-lived and automatic

### Probes

- **startup:** gives a slow app time to start
- **readiness:** failing removes the pod from the Service
- **liveness:** failing restarts the container

### Scheduling

- **nodeSelector:** simple label match
- **Affinity:** attracts pods to nodes, with more complex rules
- **Topology spread constraints:** spread replicas evenly across zones or nodes; `maxSkew` is the allowed difference, `DoNotSchedule` is strict, `ScheduleAnyway` is best effort
- **Taint:** node repels pods
- **Toleration:** lets a pod onto a tainted node, doesn't force it there
- **Pending pod:** check events in `kubectl describe pod`

### Storage

- **emptyDir:** temporary, deleted with the pod
- **PersistentVolume (PV):** the actual storage, outlives the pod
- **PersistentVolumeClaim (PVC):** a pod's request for a PV
- **StorageClass:** creates PVs on demand
- **ConfigMap:** mounted files update, env vars and `subPath` mounts don't
- **Secret:** base64, not encrypted, unless encryption at rest is on
- **Mounting over a folder** hides its files; `subPath` mounts a single file

## Load balancing

- **ClusterIP:** default Service type, reachable only inside the cluster
- **NodePort:** opens the same port on every node
- **LoadBalancer:** usually one cloud load balancer per Service, public or internal
- **Ingress:** HTTP rules by host and path; many Services share one entry point
- **Ingress controller:** makes the rules work (Traefik, AWS Load Balancer Controller); without one, an Ingress does nothing
- **On AWS:** one ALB per Ingress, unless they share a `group.name`
- **Gateway API:** the newer alternative to Ingress; `Gateway` is the entry point, `HTTPRoute` the rules

### Headless service

- **`clusterIP: None`:** DNS returns the pod IPs, no load balancing
- **With a StatefulSet:** each pod gets a stable name, `pod-0.my-svc.my-ns.svc.cluster.local`
- **Used for:** databases and other apps where you need to reach a specific pod

## IAM on EKS

- **Pods → AWS:** give the pod's service account an IAM role, so no access keys are stored in the cluster
  - **Pod Identity:** newer and simpler; link the role to the service account with an EKS association, needs the Pod Identity Agent add-on
  - **IRSA:** older, still common; needs an OIDC provider and this annotation on the service account:

    ```yaml
    eks.amazonaws.com/role-arn: arn:aws:iam::<account-id>:role/<role-name>
    ```

- **People → cluster:** an access entry maps their AWS identity to the cluster; access policies or RBAC decide what they can do. Older clusters use the `aws-auth` ConfigMap

## PodDisruptionBudget

Limits how many pods a node drain or upgrade can take down at once. Here at least 2 stay running. Doesn't help when a node crashes.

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

## Topology spread constraints

Spreads replicas across zones or nodes, so losing one doesn't take down the whole app. Here zones may differ by at most 1 pod.

```yaml
# Deployment: goes in the pod template
spec:
  template:
    spec:
      topologySpreadConstraints:
        - maxSkew: 1
          topologyKey: topology.kubernetes.io/zone # kubernetes.io/hostname to spread across nodes
          whenUnsatisfiable: DoNotSchedule # or ScheduleAnyway (best effort)
          labelSelector:
            matchLabels:
              app: payments-api
```

## Taints and tolerations

Reserves nodes for certain pods. Here only pods with the toleration can be scheduled on `node1`.

```bash
kubectl taint nodes node1 dedicated=payments:NoSchedule    # add
kubectl taint nodes node1 dedicated=payments:NoSchedule-   # remove
```

```yaml
# Deployment: goes in the pod template
spec:
  template:
    spec:
      tolerations:
        - key: dedicated
          operator: Equal
          value: payments
          effect: NoSchedule # or PreferNoSchedule (best effort), NoExecute (also evicts running pods)
      nodeSelector: # the toleration only allows the node, this requires it
        dedicated: payments # node label, set separately from the taint
```

## ResourceQuota

Caps what a whole namespace can use in total, so one team can't take the entire cluster.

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

Sets default and maximum resources per container. Here a container without requests or limits gets the defaults, and one asking for more than `max` is rejected.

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

Decides which pods matter most when the cluster is full. Higher priority is scheduled first and can evict lower priority pods. Pods use it with `priorityClassName`.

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