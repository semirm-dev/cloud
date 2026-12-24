# GCP with Terraform

The [GCP diagrams](../) as code, for a made-up company `acme`: a GKE platform with a dev and a prod project.

| Folder | What it is | Diagram |
|---|---|---|
| `org/` | projects, org policies, people, audit log | Projects, IAM |
| `ci/` | image registry, GitHub login without keys, for images and for Terraform | CICD, IAM |
| `kms/dev`, `kms/prod` | the key for Kubernetes Secrets, never destroyed | Secrets |
| `billing/` | budget alerts | |
| `envs/dev`, `envs/prod` | one per env, only sizes and names | |
| `modules/platform/` | everything in an env, one file per topic | below |
| `modules/vm-app/` | the same app path on plain VMs | VPC, Security |

| Diagram | File in `modules/platform/` | Off until you set |
|---|---|---|
| VPC, Security | `network.tf` | |
| GKE | `cluster.tf`, `kms.tf` | |
| IAM, Secrets | `apps.tf` | |
| DNS and TLS | `dns.tf` | |
| Load Balancing | `load-balancer.tf` | |
| Databases A / B / C | `cloudsql.tf` / `cnpg.tf` / `cloudsql-replica.tf` | B `cnpg_backups`, C `replica_region` |
| Connectivity | `connectivity.tf` | `vpc_peers`, `ncc_hub`, `office_vpn`, `private_services` |
| VPC, with VMs | `vm-app.tf` | `vm_app` |

## Run it

This costs money. Replace `acme`, `example.com` and the emails first. By hand you create the `acme-ops` project with billing, the versioned private bucket `acme-tfstate` in it, and the Google groups `developers` and `admins`.

```bash
gcloud auth application-default login

# In this order: org, ci, billing, kms/dev, envs/dev, kms/prod, envs/prod
terraform -chdir=org init
terraform -chdir=org plan -out=tfplan
terraform -chdir=org apply tfplan
```

Then point your domain at the `name_servers` from the output. For the dev subdomain, put them in `delegations` of prod.

Not Terraform, install with Helm: External Secrets, ExternalDNS, cert-manager, Argo CD. Use the add-on's name as namespace and service account, `apps.tf` gives access to exactly those. Label the `apps` namespace `pod-security.kubernetes.io/enforce=baseline`.

If an operator like CloudNativePG times out on its webhook, set `control_plane_cidr` to the source range of GKE's own rule:

```bash
gcloud compute firewall-rules list --project=acme-dev --filter="name~^gke-.*-master$" --format='value(sourceRanges.list())'
```

## Pipelines

[`../ci`](../ci) has the GitHub Actions workflows, to copy into `.github/workflows/` of the repo they are for. What each needs is at the top of the file.

| File | Repo | What it does |
|---|---|---|
| `app.yaml` | `acme/shop` | tests, builds the image once, pushes, signs, writes it to dev and opens a PR for prod |
| `terraform.yaml`, `terraform-env.yaml` | `acme/infra`, this folder as its root | plans on a PR, applies dev on merge, then prod after approval |

Apply `ci/`, `billing/` and `kms/` by hand. `ci/` holds the identities the pipelines use. `acme-tfstate` needs uniform bucket-level access, or they can't be limited to one env's state.

Left out: Cloud Interconnect (a physical line) and the Shared VPC.
