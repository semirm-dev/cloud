# Terraform HCL Reference & Cheat Sheet

A practical reference covering core Terraform configuration blocks, loops, conditionals, and resource meta-arguments with real-world AWS & EKS examples.

---

## Part 1: Core HCL Building Blocks

### 1. `terraform` (Settings & Backend Block)
* **What it does:** Configures Terraform's own behavior, minimum CLI version, required provider sources/versions, and where the `.tfstate` file is stored remotely.
* **What it is used for:** Pinning provider versions across a team so `terraform apply` behaves identically on every laptop and CI runner, and enabling remote state locking (S3 needs `use_lockfile = true`).

```hcl
terraform {
  required_version = "~> 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    bucket       = "my-org-tfstate-prod"
    key          = "prod/eks-platform.tfstate"
    region       = "eu-central-1"
    use_lockfile = true # S3 has no locking without this
  }
}
```

---

### 2. `provider` (Cloud API Plugin Configuration)
* **What it does:** Configures authentication, default region, and default tags for a cloud or SaaS API (AWS, Google Cloud, Cloudflare, Kubernetes).
* **What it is used for:** Connecting HCL declarations to actual cloud APIs, or defining multiple `alias` providers to deploy across two regions or two AWS accounts in one run.

```hcl
provider "aws" {
  region              = "eu-central-1"
  allowed_account_ids = ["222222222222"] # refuses to run while logged in to another account

  default_tags {
    tags = { env = "prod", managed-by = "terraform" }
  }
}

# Secondary aliased provider for multi-region resources
provider "aws" {
  alias  = "dr"
  region = "eu-west-1"
}
```

---

### 3. `variable` (Input Parameters & Validation)
* **What it does:** Declares typed input arguments for a root configuration or reusable module, optionally with default values and `validation` rules.
* **What it is used for:** Parameterizing environments (`dev`, `staging`, `prod`) and catching invalid inputs (like malformed CIDRs) before any cloud API call runs.

```hcl
variable "environment" {
  description = "Deployment environment name"
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "Environment must be dev, staging, or prod."
  }
}

variable "node_pools" {
  description = "Map of EKS node pool configurations"
  type = map(object({
    instance_types = list(string)
    min_nodes      = number
    max_nodes      = number
    spot           = optional(bool, false)
  }))
}
```

---

### 4. `locals` (Private Computed Values & Constants)
* **What it does:** Defines internal named expressions scoped strictly to the current `.tf` module.
* **What it is used for:** Avoiding repetitive string interpolation, merging common tags, and reshaping variables for loops.

```hcl
locals {
  name_prefix = "${var.environment}-platform"

  common_tags = {
    env        = var.environment
    managed-by = "terraform"
    team       = "platform"
  }
}
```

---

### 5. `data` (Read-Only External Lookups)
* **What it does:** Queries existing infrastructure or metadata from cloud APIs without taking ownership or modifying it.
* **What it is used for:** Fetching a VPC created by another team, looking up the current AWS account ID, or reading outputs from another state file.

```hcl
data "aws_caller_identity" "current" {}

data "aws_vpc" "shared" {
  tags = { Name = "prod-vpc" }
}
```

---

### 6. `resource` (Managed Infrastructure Objects)
* **What it does:** Declares a real cloud object (VPC, subnet, EKS cluster, IAM role) that Terraform creates, updates, and destroys to match your code.
* **What it is used for:** Every piece of infrastructure owned and lifecycle-managed by this Terraform state.

```hcl
resource "aws_subnet" "nodes" {
  vpc_id            = data.aws_vpc.shared.id
  availability_zone = "eu-central-1a"
  cidr_block        = "10.10.0.0/20"

  tags = { Name = "${local.name_prefix}-nodes" }
}
```

---

### 7. `output` (Return Values)
* **What it does:** Exports values from a module or root stack to the CLI terminal, parent modules, or `terraform_remote_state` consumers.
* **What it is used for:** Passing created VPC IDs, cluster endpoints, or IAM role ARNs into downstream layers.

```hcl
output "subnet_id" {
  description = "ID of the EKS worker nodes subnet"
  value       = aws_subnet.nodes.id
}
```

---

### 8. `module` (Reusable Infrastructure Packages)
* **What it does:** Instantiates another directory of `.tf` files (local path, Git repo, or Terraform Registry) as a single encapsulated component.
* **What it is used for:** Reusing identical VPC, EKS, or IAM patterns across `dev`, `staging`, and `prod` without copy-pasting hundreds of lines of HCL.

```hcl
module "eks_cluster" {
  source = "../../modules/eks_cluster"

  cluster_name    = local.name_prefix
  node_subnet_ids = { "eu-central-1a" = aws_subnet.nodes.id }
}
```

---

### 9. `ephemeral` & Write-Only Arguments (Secrets Without State Storage)
* **What it does:** Generates or fetches temporary values (passwords, short-lived tokens) during `plan`/`apply` that are **never persisted** to `terraform.tfstate`. Paired with `*_wo` (write-only) resource arguments.
* **What it is used for:** Provisioning API secrets or signing keys cleanly without leaking plaintext secrets into remote state files. For an RDS admin password you don't need it: `manage_master_user_password = true` lets AWS generate and rotate it.

```hcl
ephemeral "random_password" "signing_key" {
  length  = 64
  special = false
}

resource "aws_secretsmanager_secret" "signing_key" {
  name_prefix = "orders-signing-key-"
}

resource "aws_secretsmanager_secret_version" "signing_key" {
  secret_id                = aws_secretsmanager_secret.signing_key.id
  secret_string_wo         = ephemeral.random_password.signing_key.result
  secret_string_wo_version = 1 # Increment this number to rotate the key
}
```

---

### 10. `moved`, `import`, & `removed` (Declarative State Refactoring)
* **What it does:** Alters how Terraform maps HCL addresses to real cloud resources without destructive `destroy + create` operations.
* **What it is used for:**
  * `moved`: Renaming a resource or moving it inside a module safely.
  * `import`: Adopting an existing manually created cloud resource into Terraform.
  * `removed`: Detaching a resource from Terraform state while leaving it running in AWS.

```hcl
# Safely rename a resource without destroying the live node group
moved {
  from = aws_eks_node_group.default
  to   = aws_eks_node_group.app_general
}

# Adopt an existing manual S3 bucket into Terraform code
import {
  to = aws_s3_bucket.assets
  id = "my-existing-prod-assets-bucket"
}

# Stop managing a resource in Terraform without deleting it in AWS
removed {
  from = aws_security_group.legacy
  lifecycle {
    destroy = false
  }
}
```

---

### 11. `check` (Continuous Post-Apply Assertions)
* **What it does:** Runs assertions after infrastructure is provisioned and prints non-blocking warnings if live behavior violates expectations.
* **What it is used for:** Smoke-testing endpoints, DNS resolution, or SSL certificates right at the end of `terraform apply`.

```hcl
check "api_health" {
  data "http" "healthz" {
    url = "https://api.example.com/healthz"
  }

  assert {
    condition     = data.http.healthz.status_code == 200
    error_message = "Public API health check returned ${data.http.healthz.status_code}!"
  }
}
```

---

## Part 2: Loops, Conditionals & Meta-Arguments

### 1. `for_each` (Map/Set Resource Loop — **Preferred**)
* **What it does:** Creates one instance of a `resource` or `module` per item in a `map` or `set(string)`, tracking each instance by its **key name** (`each.key` and `each.value`).
* **What it is used for:** Creating multiple node groups, subnets, security group rules, or microservice IAM roles where adding/removing one item must not affect the others.

```hcl
resource "aws_eks_node_group" "pools" {
  for_each = var.node_pools

  cluster_name    = aws_eks_cluster.primary.name
  node_group_name = each.key
  node_role_arn   = aws_iam_role.nodes.arn
  subnet_ids      = [aws_subnet.nodes.id]
  instance_types  = each.value.instance_types
  capacity_type   = each.value.spot ? "SPOT" : "ON_DEMAND"

  scaling_config {
    min_size     = each.value.min_nodes
    max_size     = each.value.max_nodes
    desired_size = each.value.min_nodes
  }
}
# Reference a specific instance later via:
# aws_eks_node_group.pools["system"].id
```

---

### 2. `count` (Numeric Index Loop & Feature Toggles)
* **What it does:** Creates $N$ copies of a resource indexed by integer (`count.index`: `0`, `1`, `2`...).
* **What it is used for:** **Boolean feature flags** (`count = var.enable_nat ? 1 : 0`) or identical numbered instances. *(Avoid `count` on lists—deleting element `0` shifts every subsequent index and forces Terraform to destroy/recreate resources).*

```hcl
# Feature toggle: only create the NAT gateway when enabled
resource "aws_nat_gateway" "nat" {
  count = var.enable_nat ? 1 : 0

  allocation_id = aws_eip.nat[0].id
  subnet_id     = aws_subnet.public.id
}
```

---

### 3. `for` Expressions (Inline Data Transformation)
* **What it does:** Transforms a `list` or `map` into a new `list` (`[...]`) or `map` (`{...}`) inside any expression, with optional `if` filtering.
* **What it is used for:** Converting a list of objects into a map for `for_each`, extracting IDs from splat/map resources, or filtering items.

```hcl
variable "microservices" {
  type    = list(string)
  default = ["orders-api", "payments-api", "billing-worker"]
}

locals {
  # List transformation -> ["prod-orders-api", "prod-payments-api", "prod-billing-worker"]
  role_names = [for svc in var.microservices : "prod-${svc}"]

  # Map transformation -> { "orders-api" = "prod-orders-api", ... }
  role_map = { for svc in var.microservices : svc => "prod-${svc}" }

  # Filtered list -> ["orders-api", "payments-api"]
  apis_only = [for svc in var.microservices : svc if endswith(svc, "-api")]
}
```

---

### 4. `dynamic` Blocks (Repeated Nested Blocks Inside One Resource)
* **What it does:** Dynamically generates multiple nested configuration blocks *inside* a single resource (such as multiple alerts inside one budget or multiple taints inside one node group).
* **What it is used for:** Avoiding hardcoded repetition of nested blocks when the number of entries varies by environment.

```hcl
variable "alert_thresholds" {
  type    = list(number)
  default = [50, 90, 100]
}

resource "aws_budgets_budget" "monthly" {
  name         = "monthly"
  budget_type  = "COST"
  limit_amount = "100"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = var.alert_thresholds
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = ["you@example.com"]
    }
  }
}
```

---

### 5. Ternary Conditionals (`condition ? true_val : false_val`)
* **What it does:** Evaluates a boolean condition inline and returns one of two expressions of the same type.
* **What it is used for:** Adjusting sizing, deletion protection, or high availability between `prod` and non-prod environments.

```hcl
resource "aws_db_instance" "main" {
  identifier          = "${local.name_prefix}-postgres"
  instance_class      = var.environment == "prod" ? "db.m7g.large" : "db.t4g.medium"
  multi_az            = var.environment == "prod"
  deletion_protection = var.environment == "prod"
  # ...
}
```

---

### 6. `depends_on` (Explicit Dependency Ordering)
* **What it does:** Forces Terraform to finish creating/updating a target resource before starting the dependent resource, even when no attribute is referenced directly between them.
* **What it is used for:** Waiting for IAM permissions or network routes before provisioning resources that rely on them. On a whole module it also delays every data source inside until apply, so prefer passing a value that already carries the dependency.

```hcl
resource "aws_iam_role_policy_attachment" "nodes" {
  role       = aws_iam_role.nodes.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
}

resource "aws_eks_node_group" "app" {
  cluster_name  = aws_eks_cluster.primary.name
  node_role_arn = aws_iam_role.nodes.arn # references the role, not its permissions
  # ...

  # Nodes that boot before the role has its permissions never join the cluster
  depends_on = [aws_iam_role_policy_attachment.nodes]
}
```

---

### 7. `lifecycle` (Custom Create, Update & Destroy Rules)
* **What it does:** Overrides Terraform's default resource lifecycle behavior on a per-resource basis.
* **What it is used for:**
  * `prevent_destroy`: Blocks accidental `terraform destroy` on stateful databases or production VPCs.
  * `create_before_destroy`: Builds a replacement resource before deleting the old one (zero-downtime swaps).
  * `ignore_changes`: Prevents Terraform from reverting attributes managed externally (such as Cluster Autoscaler node counts or Kubernetes labels added by operators).

```hcl
resource "aws_db_instance" "prod_db" {
  identifier     = "prod-postgres"
  engine         = "postgres"
  engine_version = "16"
  instance_class = "db.m7g.large"
  # ...

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_eks_node_group" "app" {
  # ...

  lifecycle {
    ignore_changes = [scaling_config[0].desired_size] # The cluster autoscaler changes it
  }
}
```
---

## Part 3: When an Apply Goes Wrong

Back up the state first, and always read a fresh `plan` before applying again:

```bash
terraform state pull > backup.tfstate # can contain secrets, don't commit it
```

**When is the state saved?** In memory after each resource, to the backend about every 20 seconds (older versions: only at the end), and once more when the apply ends, even if it failed. So a normal error keeps the state correct, but a hard kill can lose the latest changes.

### 1. Half Applied, Half Failed
* **How it happens:** Terraform has no transactions and doesn't roll back. A missing permission, quota, timeout or rejected value stops it partway.
* **State:** Usually fine, Terraform records what succeeded.
* **Fix:** Fix the cause, then run `plan` and `apply` again. It continues with what's missing. Resources that were created but failed during setup may be marked *tainted* and get replaced, so check the plan.

### 2. Stuck Lock
* **How it happens:** The process was killed before it could unlock: cancelled CI job, runner out of memory, lost connection.
* **Fix:** Make sure nobody is really running it, then:

```bash
terraform force-unlock <LOCK_ID> # the ID is in the error message
terraform plan
```

### 3. State Doesn't Match Reality
* **How it happens:** Terraform was killed after the cloud created a resource but before saving it, the state upload failed, or someone changed things by hand. Often shows up as "resource already exists", but resources without unique names (like EC2 instances with generated IDs) just get created twice. Check CloudTrail for what the run created.
* **Fix:**
  * Resource exists but isn't in state: use an `import` block (Part 1, section 10) or `terraform import`.
  * State upload failed: Terraform leaves `errored.tfstate` in the working directory, so run `terraform state push errored.tfstate`. In CI the file disappears with the runner, so `ci/terraform_ci.yaml` retries the push and, if that fails too, keeps an encrypted copy as the `errored-tfstate` artifact for 7 days. To recover from it:

    ```bash
    # In the stack's directory, after terraform init, with no apply running.
    # Clear the stuck lock first if there is one.
    openssl cms -decrypt -binary -inform DER -in errored.tfstate.enc -inkey state-recovery.key -out errored.tfstate
    terraform state push errored.tfstate
    terraform plan
    rm errored.tfstate # holds secrets
    ```
  * State file is damaged: restore an older version from the bucket, then `plan` and import what's missing.

### How to Avoid It
* Remote state with locking, and versioning turned on for the bucket.
* Apply only from CI, one run at a time, and never kill an apply midway.
* Keep states small, so one failure affects less.
