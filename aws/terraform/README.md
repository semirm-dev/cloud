# AWS with Terraform

The [AWS diagrams](../) as code, for a made-up company `acme`: an EKS platform with a dev and a prod account.

| Folder | What it is | Diagram |
|---|---|---|
| `org/` | accounts, guardrails, people, audit log | Accounts, IAM |
| `ci/` | image registry, GitHub login without keys, for images and for Terraform | CICD, IAM |
| `envs/dev`, `envs/prod` | one per env, only sizes and names | |
| `modules/platform/` | everything in an env, one file per topic | below |
| `modules/vm-app/` | the same app path on plain EC2 | VPC, Security |

| Diagram | File in `modules/platform/` | Off until you set |
|---|---|---|
| VPC, Security | `network.tf` | |
| EKS | `eks.tf`, `nodes.tf`, `addons.tf` | |
| IAM | `pod-identity.tf`, `apps.tf` | |
| Secrets | `apps.tf` | |
| DNS and TLS | `dns.tf` | |
| Load Balancing | `waf.tf`, the controller role in `pod-identity.tf` | |
| Databases A / B / C | `rds.tf` / `cnpg.tf` / `rds-replica.tf` | B `cnpg_backups`, C `replica` |
| Connectivity | `connectivity.tf` | `vpc_peers`, `transit_gateway`, `office_vpn`, `interface_endpoints` |
| VPC, with EC2 | `vm-app.tf` | `vm_app` |

## Run it

This costs money. Replace `acme`, `example.com`, the emails and `kubectl_cidrs` first. You need a CLI profile per account, named like the account, and versioned private buckets for the state: `acme-org-tfstate` in the management account, `acme-tfstate` in ops.

```bash
gh api repos/acme/shop/actions/oidc/customization/sub # shows how GitHub names your repo, for github_subject in ci/
gh api repos/acme/infra/actions/oidc/customization/sub # the same for the repo with this Terraform, for github_infra_subject

# In this order: org, ci, envs/dev, envs/prod
terraform -chdir=org init
terraform -chdir=org plan -out=tfplan
terraform -chdir=org apply tfplan
```

Then point your domain at the `name_servers` from the output. For the dev subdomain, put them in `delegations` of prod.

Not Terraform, install with Helm: AWS Load Balancer Controller, cluster autoscaler, External Secrets, ExternalDNS, cert-manager, Argo CD. Their roles are ready in `pod-identity.tf`, which also lists the namespace and service account each one must use. Label the `apps` namespace `pod-security.kubernetes.io/enforce=baseline`.

An app with `database = true` needs its user created once: `CREATE USER "orders-api"; GRANT rds_iam TO "orders-api";`

## Pipelines

[`../ci`](../ci) has the GitHub Actions workflows, to copy into `.github/workflows/` of the repo they are for. What each needs is at the top of the file.

| File | Repo | What it does |
|---|---|---|
| `app.yaml` | `acme/shop` | tests, builds the image once, pushes, signs, writes it to dev and opens a PR for prod |
| `terraform.yaml`, `terraform-env.yaml` | `acme/infra`, this folder as its root | plans on a PR, applies dev on merge, then prod after approval |

Apply `ci/` by hand, it holds the roles the pipelines use. It also sets the bucket policy of `acme-tfstate`, replacing one you made yourself. If the pipeline creates the cluster, only its role is cluster admin, so put yours in `cluster_admin_role_arns` first.

Left out: Direct Connect (a physical line), Client VPN (needs your own certificates), and the shared network account.
