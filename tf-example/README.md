# Terraform example project

Everything from [tfchtsht.md](../tfchtsht.md) in one small GCP platform: a VPC, a private GKE cluster, Postgres with a password that never touches state, service accounts for a few microservices, and a bucket.

## Where to find each topic

| Topic | File | What it does here |
|---|---|---|
| `terraform` + backend | `01_versions.tf` | Pins versions, keeps state in GCS |
| `provider` + `alias` | `02_providers.tf` | EU by default, `google.us` for the DR subnet |
| `variable` + `validation` | `03_variables.tf` | Rejects a bad environment or `env_cidr` |
| `locals` | `04_locals.tf` | Names, address ranges cut from `env_cidr`, reshaped service lists |
| `data` | `04_locals.tf`, `06_gke.tf` | Looks up the project number and the KMS key from `kms/` |
| `resource` | everywhere | |
| `output` | `10_outputs.tf` | Prints the kubectl command, IDs, emails |
| `module` | `06_gke.tf` -> `modules/gke_cluster/` | Cluster and node pools |
| `ephemeral` + `*_wo` | `07_database.tf` | DB password goes to Cloud SQL and Secret Manager, not state |
| `moved`, `import`, `removed` | `12_refactoring.tf` | Does nothing on a fresh project, see the comments |
| `check` | `11_checks.tf` | Calls the cluster's `/healthz` over the DNS endpoint after apply |
| `for_each` | `modules/gke_cluster/main.tf`, `08_services.tf` | Node pools, service accounts |
| `count` | `05_network.tf` | Turns Cloud NAT on or off, one or two static NAT IPs |
| `for` | `04_locals.tf` | List to map, filtered list |
| `dynamic` | `05_network.tf` | Pod and service IP ranges |
| Ternary | `06_gke.tf`, `07_database.tf` | Small and zonal in dev, big and regional in prod |
| `depends_on` | `05_network.tf`, `07_database.tf` | Waits for APIs and the SQL peering |
| `lifecycle` | `07_database.tf` | All three: `prevent_destroy`, `ignore_changes`, `create_before_destroy` |

## What order to write things in

The numbers are the order I'd normally write the files in. They're only for you: Terraform loads every `.tf` file in the folder at once and works out the create order from the references between resources. Most real projects leave the numbers out.

1. `01_versions.tf`, `02_providers.tf`: nothing runs without these, so run `terraform init` right after.
2. `03_variables.tf` and `dev.tfvars`: what changes per environment. Both grow as you go. `prod.tfvars` comes once dev works.
3. `04_locals.tf`: names and labels everything else uses.
4. `05_network.tf`: the cluster and database both sit on it.
5. `modules/gke_cluster/` (`variables.tf`, `main.tf`, `outputs.tf`), then `06_gke.tf`, which calls it.
6. `07_database.tf`, `08_services.tf`, `09_storage.tf`: services need the cluster and the DB secret. Storage stands alone, so it could go anywhere after locals.
7. `10_outputs.tf`, `11_checks.tf`: once there's something to print and test.
8. `12_refactoring.tf`: only later, when you rename, adopt or drop something that already exists.

Plan and apply after each step instead of writing it all first.

## Check it without a GCP account

```bash
terraform init -backend=false
terraform validate
terraform -chdir=kms init -backend=false
terraform -chdir=kms validate
```

## Run it for real

This costs money (GKE nodes, Cloud SQL, NAT). You need a project with billing and a GCS bucket for state. Set `project_id` in `dev.tfvars` first, and give each env its own `env_cidr` so they never overlap.

```bash
gcloud auth application-default login
gcloud services enable cloudresourcemanager.googleapis.com serviceusage.googleapis.com cloudbilling.googleapis.com --project <project>

# The key that encrypts the cluster's Secrets. Once per env, and never destroyed.
terraform -chdir=kms init -backend-config="bucket=<your-state-bucket>"
terraform -chdir=kms apply -var project_id=<project> -var environment=dev

terraform init -backend-config="bucket=<your-state-bucket>"
terraform plan -var-file=dev.tfvars -out=tfplan
terraform apply tfplan
```

The cluster has no public IP endpoint. kubectl goes through the DNS endpoint and your Google login is checked on every request, so `kubeconfig_command` adds `--dns-endpoint`.

For prod, use `prod.tfvars` and a different state bucket (`terraform init -reconfigure ...`). Don't point both at the same bucket, or prod will try to replace dev.

## Things to try

- Rotate the DB password: bump `db_password_version` and apply.
- Add a pool to `node_pools`: only that pool shows up in the plan.
- Set `enable_cloud_nat = false`: the router and NAT go away.
- Set `environment = "qa"`: validation stops the plan.

## Tear it down

`terraform destroy` fails on purpose because the database has `prevent_destroy`. Remove that line first. In prod, also set `deletion_protection` and `deletion_protection_enabled` to false on the cluster and database and apply that before destroying.

Leave `kms/` alone. GCP never deletes a key ring, so its name stays taken, and the next apply here picks the same key up again.
