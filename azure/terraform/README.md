# Azure with Terraform

The [Azure diagrams](../) as code, for a made-up company `acme`: an AKS platform with a dev and a prod subscription.

| Folder | What it is | Diagram |
|---|---|---|
| `org/` | management groups, policy, people, audit log | Subscriptions, IAM |
| `ci/` | image registry, GitHub login without secrets, for images and for Terraform | CICD, IAM |
| `envs/dev`, `envs/prod` | one per env, only sizes and names | |
| `modules/platform/` | everything in an env, one file per topic | below |
| `modules/vm-app/` | the same app path on plain VMs | VNet, Security |

| Diagram | File in `modules/platform/` | Off until you set |
|---|---|---|
| VNet, Security | `network.tf` | |
| AKS | `aks.tf` | |
| IAM, Secrets | `apps.tf` | |
| DNS and TLS | `dns.tf` | |
| Load Balancing | `load-balancer.tf` | |
| Databases A / B / C | `flexible-server.tf` / `cnpg.tf` / `flexible-server-replica.tf` | B `backup_account`, C `replica` |
| Connectivity | `connectivity.tf` | `vnet_peers`, `hub`, `office_vpn`, `private_endpoint` |
| VNet, with VMs | `vm-app.tf` | `vm_app` |

## Run it

This costs money. Replace `acme`, `example.com` and `kubectl_cidrs` first. By hand you create the three subscriptions (IDs go in `subscriptions.json`), the versioned storage account `acmetfstate` in resource group `ops`, and the Entra groups `developers` and `admins`. Be in `admins` yourself.

```bash
az login

# Azure allows one Network Watcher per region, the flow logs need it. Repeat for acme-prod.
az group create --name NetworkWatcherRG --location northeurope --subscription acme-dev
az network watcher configure --resource-group NetworkWatcherRG --locations northeurope --enabled true --subscription acme-dev

gh api repos/acme/shop/actions/oidc/customization/sub # shows how GitHub names your repo, for github_subject in ci/
gh api repos/acme/infra/actions/oidc/customization/sub # the same for the repo with this Terraform, for github_infra_subject

# In this order: org, ci, envs/dev, envs/prod
terraform -chdir=org init
terraform -chdir=org plan -out=tfplan
terraform -chdir=org apply tfplan
```

`org` prints the ID of the `admins` group, put it in `envs/*/main.tf`. New roles take a few minutes to work: if the first apply of an env gets a 403 from Key Vault, plan and apply again.

Then point your domain at the `name_servers` from the output. For the dev subdomain, put them in `delegations` of prod.

Not Terraform, install with Helm: ALB Controller, External Secrets, ExternalDNS, cert-manager, Argo CD. Annotate their service accounts with the IDs from the outputs `pod_client_ids` and `alb_client_id`. Label the `apps` namespace `pod-security.kubernetes.io/enforce=baseline`.

An app that uses the database needs its user created once, by someone in `admins`, in the `postgres` database: `SELECT * FROM pgaadauth_create_principal('dev-orders-api', false, false);`

## Pipelines

[`../ci`](../ci) has the GitHub Actions workflows, to copy into `.github/workflows/` of the repo they are for. What each needs is at the top of the file.

| File | Repo | What it does |
|---|---|---|
| `app.yaml` | `acme/shop` | tests, builds the image once, pushes, signs, writes it to dev and opens a PR for prod |
| `terraform.yaml`, `terraform-env.yaml` | `acme/infra`, this folder as its root | plans on a PR, applies dev on merge, then prod after approval |

Apply `ci/` by hand, it holds the identities the pipelines use. The plan on a PR compares with the state, not with Azure: a full one reads the secrets in the vault, and a PR can run its own code. The plan after the merge is a full one, so read that before you approve prod.

Left out: ExpressRoute (a physical line), point-to-site VPN, Virtual WAN, and the hub network itself.
