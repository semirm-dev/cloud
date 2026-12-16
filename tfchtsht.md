# Terraform HCL Reference & Cheat Sheet

A practical reference covering core Terraform configuration blocks, loops, conditionals, and resource meta-arguments with real-world GCP & GKE examples.

---

## Part 1: Core HCL Building Blocks

### 1. `terraform` (Settings & Backend Block)
* **What it does:** Configures Terraform's own behavior, minimum CLI version, required provider sources/versions, and where the `.tfstate` file is stored remotely.
* **What it is used for:** Pinning provider versions across a team so `terraform apply` behaves identically on every laptop and CI runner, and enabling remote state locking (GCS/S3).

```hcl
terraform {
  required_version = "~> 1.11"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }

  backend "gcs" {
    bucket = "my-org-tfstate-prod"
    prefix = "prod/gke-platform"
  }
}
```

---

### 2. `provider` (Cloud API Plugin Configuration)
* **What it does:** Configures authentication, default project, and default region for a cloud or SaaS API (Google Cloud, AWS, Cloudflare, Kubernetes).
* **What it is used for:** Connecting HCL declarations to actual cloud APIs, or defining multiple `alias` providers to deploy across two regions or two GCP projects in one run.

```hcl
provider "google" {
  project = "my-prod-project"
  region  = "europe-west1"
}

# Secondary aliased provider for multi-region resources
provider "google" {
  alias   = "us"
  project = "my-prod-project"
  region  = "us-central1"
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
  description = "Map of GKE node pool configurations"
  type = map(object({
    machine_type = string
    min_nodes    = number
    max_nodes    = number
    spot         = optional(bool, false)
  }))
}
```

---

### 4. `locals` (Private Computed Values & Constants)
* **What it does:** Defines internal named expressions scoped strictly to the current `.tf` module.
* **What it is used for:** Avoiding repetitive string interpolation, merging common labels/tags, and reshaping variables for loops.

```hcl
locals {
  name_prefix = "gke-${var.environment}-eu"

  common_labels = {
    environment = var.environment
    managed_by  = "terraform"
    team        = "platform"
  }
}
```

---

### 5. `data` (Read-Only External Lookups)
* **What it does:** Queries existing infrastructure or metadata from cloud APIs without taking ownership or modifying it.
* **What it is used for:** Fetching a Shared VPC created by another team, looking up the current GCP project number, or reading outputs from another state file.

```hcl
data "google_project" "current" {}

data "google_compute_network" "shared_vpc" {
  name    = "vpc-prod"
  project = "net-host-project"
}
```

---

### 6. `resource` (Managed Infrastructure Objects)
* **What it does:** Declares a real cloud object (VPC, subnet, GKE cluster, IAM binding) that Terraform creates, updates, and destroys to match your code.
* **What it is used for:** Every piece of infrastructure owned and lifecycle-managed by this Terraform state.

```hcl
resource "google_compute_subnetwork" "gke_nodes" {
  name                     = "${local.name_prefix}-subnet"
  ip_cidr_range            = "10.10.0.0/20"
  region                   = "europe-west1"
  network                  = data.google_compute_network.shared_vpc.id
  private_ip_google_access = true
}
```

---

### 7. `output` (Return Values)
* **What it does:** Exports values from a module or root stack to the CLI terminal, parent modules, or `terraform_remote_state` consumers.
* **What it is used for:** Passing created VPC IDs, cluster endpoints, or Service Account emails into downstream layers.

```hcl
output "subnet_id" {
  description = "Self-link ID of the GKE worker nodes subnet"
  value       = google_compute_subnetwork.gke_nodes.id
}
```

---

### 8. `module` (Reusable Infrastructure Packages)
* **What it does:** Instantiates another directory of `.tf` files (local path, Git repo, or Terraform Registry) as a single encapsulated component.
* **What it is used for:** Reusing identical VPC, GKE, or IAM patterns across `dev`, `staging`, and `prod` without copy-pasting hundreds of lines of HCL.

```hcl
module "gke_cluster" {
  source = "../../modules/gke_cluster"

  cluster_name = local.name_prefix
  subnet_id    = google_compute_subnetwork.gke_nodes.id
  labels       = local.common_labels
}
```

---

### 9. `ephemeral` & Write-Only Arguments (Secrets Without State Storage)
* **What it does:** Generates or fetches temporary values (passwords, short-lived tokens) during `plan`/`apply` that are **never persisted** to `terraform.tfstate`. Paired with `*_wo` (write-only) resource arguments.
* **What it is used for:** Provisioning database passwords or API secrets cleanly without leaking plaintext secrets into remote state files.

```hcl
ephemeral "random_password" "db_pass" {
  length           = 24
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
}

resource "google_sql_user" "app_user" {
  name                = "orders_svc"
  instance            = google_sql_database_instance.main.name
  password_wo         = ephemeral.random_password.db_pass.result
  password_wo_version = 1 # Increment this number to rotate the password
}

# Save the same value to Secret Manager, otherwise nobody can ever read it
resource "google_secret_manager_secret" "db_pass" {
  secret_id = "orders-db-password"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "db_pass" {
  secret                 = google_secret_manager_secret.db_pass.id
  secret_data_wo         = ephemeral.random_password.db_pass.result
  secret_data_wo_version = 1 # Increment together with password_wo_version
}
```

---

### 10. `moved`, `import`, & `removed` (Declarative State Refactoring)
* **What it does:** Alters how Terraform maps HCL addresses to real cloud resources without destructive `destroy + create` operations.
* **What it is used for:**
  * `moved`: Renaming a resource or moving it inside a module safely.
  * `import`: Adopting an existing manually created cloud resource into Terraform.
  * `removed`: Detaching a resource from Terraform state while leaving it running in GCP/AWS.

```hcl
# Safely rename a resource without destroying the live GKE pool
moved {
  from = google_container_node_pool.default
  to   = google_container_node_pool.app_general
}

# Adopt an existing manual GCS bucket into Terraform code
import {
  to = google_storage_bucket.assets
  id = "my-existing-prod-assets-bucket"
}

# Stop managing a resource in Terraform without deleting it in GCP
removed {
  from = google_compute_firewall.legacy_rule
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
* **What it is used for:** Creating multiple node pools, subnets, firewall rules, or microservice IAM accounts where adding/removing one item must not affect the others.

```hcl
resource "google_container_node_pool" "pools" {
  for_each = var.node_pools

  name     = "${each.key}-pool"
  cluster  = google_container_cluster.primary.id
  location = "europe-west1"

  autoscaling {
    min_node_count = each.value.min_nodes
    max_node_count = each.value.max_nodes
  }

  node_config {
    machine_type = each.value.machine_type
    spot         = each.value.spot
  }
}
# Reference a specific instance later via:
# google_container_node_pool.pools["system"].id
```

---

### 2. `count` (Numeric Index Loop & Feature Toggles)
* **What it does:** Creates $N$ copies of a resource indexed by integer (`count.index`: `0`, `1`, `2`...).
* **What it is used for:** **Boolean feature flags** (`count = var.enable_nat ? 1 : 0`) or identical numbered instances. *(Avoid `count` on lists—deleting element `0` shifts every subsequent index and forces Terraform to destroy/recreate resources).*

```hcl
# Feature toggle: only create Cloud NAT when enabled
resource "google_compute_router_nat" "nat" {
  count = var.enable_cloud_nat ? 1 : 0

  name                               = "${local.name_prefix}-nat"
  router                             = google_compute_router.router.name
  region                             = "europe-west1"
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"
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
  # List transformation -> ["sa-orders-api", "sa-payments-api", "sa-billing-worker"]
  sa_names = [for svc in var.microservices : "sa-${svc}"]

  # Map transformation -> { "orders-api" = "sa-orders-api", ... }
  sa_map = { for svc in var.microservices : svc => "sa-${svc}" }

  # Filtered list -> ["orders-api", "payments-api"]
  apis_only = [for svc in var.microservices : svc if endswith(svc, "-api")]
}
```

---

### 4. `dynamic` Blocks (Repeated Nested Blocks Inside One Resource)
* **What it does:** Dynamically generates multiple nested configuration blocks *inside* a single resource (such as multiple `allow` rules inside one firewall or multiple secondary CIDR ranges inside one subnet).
* **What it is used for:** Avoiding hardcoded repetition of nested blocks when the number of entries varies by environment.

```hcl
variable "secondary_ranges" {
  type = map(string)
  default = {
    pods     = "10.16.0.0/16"
    services = "10.17.0.0/20"
  }
}

resource "google_compute_subnetwork" "gke" {
  name          = "gke-subnet"
  ip_cidr_range = "10.10.0.0/20"
  region        = "europe-west1"
  network       = "vpc-prod"

  dynamic "secondary_ip_range" {
    for_each = var.secondary_ranges
    content {
      range_name    = secondary_ip_range.key
      ip_cidr_range = secondary_ip_range.value
    }
  }
}
```

---

### 5. Ternary Conditionals (`condition ? true_val : false_val`)
* **What it does:** Evaluates a boolean condition inline and returns one of two expressions of the same type.
* **What it is used for:** Adjusting sizing, deletion protection, or release channels between `prod` and non-prod environments.

```hcl
resource "google_container_cluster" "primary" {
  name                = local.name_prefix
  location            = "europe-west1"
  deletion_protection = var.environment == "prod"

  release_channel {
    channel = var.environment == "prod" ? "REGULAR" : "RAPID"
  }
}
```

---

### 6. `depends_on` (Explicit Dependency Ordering)
* **What it does:** Forces Terraform to finish creating/updating a target resource before starting the dependent resource, even when no attribute is referenced directly between them.
* **What it is used for:** Waiting for GCP project APIs (`google_project_service`) or IAM permissions to propagate before provisioning resources that rely on them.

```hcl
resource "google_project_service" "container_api" {
  service            = "container.googleapis.com"
  disable_on_destroy = false
}

resource "google_container_cluster" "primary" {
  name     = "gke-prod"
  location = "europe-west1"

  # Wait until the Kubernetes Engine API is enabled before calling it
  depends_on = [google_project_service.container_api]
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
resource "google_sql_database_instance" "prod_db" {
  name             = "prod-postgres-primary"
  database_version = "POSTGRES_16"
  region           = "europe-west1"

  settings {
    edition = "ENTERPRISE" # Postgres 16 defaults to ENTERPRISE_PLUS, which rejects db-custom tiers
    tier    = "db-custom-4-16384"
  }

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [settings[0].disk_size] # Allow storage auto-increase without drift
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
* **How it happens:** Terraform was killed after the cloud created a resource but before saving it, the state upload failed, or someone changed things by hand. Often shows up as "resource already exists", but resources without unique names (like VMs with generated IDs) just get created twice. Check the cloud's audit log for what the run created.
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
