# Terraform example project

Everything from [tfchtsht.md](tfchtsht.md) in one small AWS platform: a VPC, an EKS cluster with private nodes, Postgres without passwords in state, an IAM role for each microservice, a bucket, and a budget alert.

## Where to find each topic

| Topic | File | What it does here |
|---|---|---|
| `terraform` + backend | `01_versions.tf` | Pins versions, keeps state in S3 with locking |
| `provider` + `alias` | `02_providers.tf` | Frankfurt by default, `aws.dr` for the backup copies in Ireland |
| `variable` + `validation` | `03_variables.tf` | Rejects a bad environment, `env_cidr`, or an API endpoint open to everyone |
| `locals` | `04_locals.tf` | Names, address ranges cut from `env_cidr`, reshaped service lists |
| `data` | `04_locals.tf`, `06_eks.tf` | Looks up the zones and the KMS key from `kms/` |
| `resource` | everywhere | |
| `output` | `10_outputs.tf` | Prints the kubectl command, IDs, role ARNs |
| `module` | `06_eks.tf` -> `modules/eks_cluster/` | Cluster, add-ons and node groups |
| `ephemeral` + `*_wo` | `08_services.tf` | The APIs' signing key goes to Secrets Manager, not state |
| `moved`, `import`, `removed` | `12_refactoring.tf` | Does nothing on a fresh account, see the comments |
| `check` | `11_checks.tf` | Calls the cluster's `/healthz` after apply |
| `for_each` | `05_network.tf`, `08_services.tf`, `modules/eks_cluster/nodes.tf` | Subnets, service roles, node groups |
| `count` | `07_database.tf` | Copies database backups to a second region, only in prod |
| `for` | `04_locals.tf` | List to map, filtered list |
| `dynamic` | `13_budget.tf`, `modules/eks_cluster/nodes.tf` | Budget alerts, a taint only on Spot nodes |
| Ternary | `04_locals.tf`, `06_eks.tf`, `07_database.tf` | Small and in one zone in dev, big and in three in prod |
| `depends_on` | `05_network.tf`, `modules/eks_cluster/` | Waits for IAM permissions, routes and add-ons that no attribute references |
| `lifecycle` | `07_database.tf`, `modules/eks_cluster/nodes.tf` | `prevent_destroy`, `create_before_destroy`, `ignore_changes` |

## What order to write things in

The numbers are the order I'd normally write the files in. They're only for you: Terraform loads every `.tf` file in the folder at once and works out the create order from the references between resources. Most real projects leave the numbers out.

1. `01_versions.tf`, `02_providers.tf`: nothing runs without these, so run `terraform init` right after.
2. `03_variables.tf` and `dev.tfvars`: what changes per environment. Both grow as you go. `prod.tfvars` comes once dev works.
3. `04_locals.tf`: names and tags everything else uses. `13_budget.tf` can go in right after, so you get the alert before anything costs money.
4. `05_network.tf`: the cluster and database both sit on it.
5. `kms/`, then `modules/eks_cluster/` (`variables.tf`, `main.tf`, `addons.tf`, `nodes.tf`, `outputs.tf`), then `06_eks.tf`, which calls it.
6. `07_database.tf`, `08_services.tf`, `09_storage.tf`: services need the cluster and the database. Storage stands alone, so it could go anywhere after locals.
7. `10_outputs.tf`, `11_checks.tf`: once there's something to print and test.
8. `12_refactoring.tf`: only later, when you rename, adopt or drop something that already exists.

Plan and apply after each step instead of writing it all first.

## Check it without an AWS account

```bash
terraform init -backend=false
terraform validate
terraform -chdir=kms init -backend=false
terraform -chdir=kms validate
```

## Run it for real

This costs money (EKS, nodes, RDS, NAT). Use a separate AWS account per env. Set `account_id`, `kubectl_cidrs` and `alert_emails` in `dev.tfvars` first, and give each env its own `env_cidr` so they never overlap.

```bash
aws login
aws sts get-caller-identity # the right account?

# The bucket for the state. Terraform can't create the bucket it keeps its own state in.
BUCKET=<your-state-bucket>
aws s3api create-bucket --bucket $BUCKET --region eu-central-1 --create-bucket-configuration LocationConstraint=eu-central-1
aws s3api put-bucket-versioning --bucket $BUCKET --versioning-configuration Status=Enabled
aws s3api put-public-access-block --bucket $BUCKET \
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

# The key that encrypts the cluster's data, Secrets included. Once per env, and never destroyed while the cluster runs.
terraform -chdir=kms init -backend-config="bucket=$BUCKET"
terraform -chdir=kms apply -var account_id=<account> -var environment=dev

terraform init -backend-config="bucket=$BUCKET"
terraform plan -var-file=dev.tfvars -out=tfplan
terraform apply tfplan
```

The nodes have no public IPs. The Kubernetes API is reachable from `kubectl_cidrs` only, and your AWS login is checked on every request.

For prod, log in to the prod account, use `prod.tfvars` and that account's own state bucket (`terraform init -reconfigure ...`). Don't point both at the same bucket, or prod will try to replace dev.

### After the first apply

Services run in the `app` namespace. The label blocks pods that could get at the node they run on:

```bash
kubectl create namespace app
kubectl label namespace app pod-security.kubernetes.io/enforce=baseline
```

The APIs log in to Postgres with their IAM role, so there's no password to share. Create the user once, from a pod in the cluster, with the admin login from `db_admin_secret_arn`:

```sql
CREATE USER orders_svc;
GRANT rds_iam TO orders_svc;
```

Not included: the cluster autoscaler's Helm chart (its IAM role is here), an ingress controller, and CI.

## Things to try

- Rotate the signing key: bump `signing_key_version` and apply.
- Add a pool to `node_pools`: only that pool's node groups show up in the plan.
- Set `enable_nat = false`: the NAT gateway, its IP and the routes to it go away. On a running cluster the nodes lose internet access.
- Set `environment = "qa"`: validation stops the plan.
- Log in to another account: `allowed_account_ids` stops the plan.

## Tear it down

`terraform destroy` fails on purpose because the database has `prevent_destroy`. Remove that line first. In prod, also set `deletion_protection` to false on the cluster and database and apply that before destroying.

- Each teardown leaves a final database snapshot behind, which costs a little until you delete it.
- The flow logs bucket must be empty before it can be deleted, and so must the assets bucket, old versions included.
- Delete load balancers and volumes created from Kubernetes first. Terraform doesn't know about them, and they block the VPC.

Leave `kms/` alone. The next apply here picks the same key up again. Each key costs about $1 a month.
