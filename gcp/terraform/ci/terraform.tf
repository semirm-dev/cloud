# What lets GitHub Actions in acme/infra run Terraform for envs/dev and envs/prod, with no key files.
# The workflows are in ../../ci. This root is applied by hand: the pipeline must not change its own access.

locals {
  # One pair per env, in the env's own project: plan can only read, apply can change things.
  terraform = {
    plan-dev   = { env = "dev", name = "plan", access = "plan", roles = ["roles/viewer", "roles/iam.securityReviewer"] }
    plan-prod  = { env = "prod", name = "plan", access = "plan", roles = ["roles/viewer", "roles/iam.securityReviewer"] }
    apply-dev  = { env = "dev", name = "apply", access = "apply-dev", roles = ["roles/owner"] }
    apply-prod = { env = "prod", name = "apply", access = "apply-prod", roles = ["roles/owner"] }
  }
}

# A service account's calls count against its own project, so these must be on before the first plan
resource "google_project_service" "terraform" {
  for_each = {
    for pair in setproduct(["dev", "prod"], [
      "artifactregistry.googleapis.com",
      "cloudresourcemanager.googleapis.com",
      "iam.googleapis.com",
      "iamcredentials.googleapis.com",
      "serviceusage.googleapis.com",
    ]) : "${pair[0]}/${pair[1]}" => { env = pair[0], api = pair[1] }
  }

  project            = "acme-${each.value.env}"
  service            = each.value.api
  disable_on_destroy = false
}

# Pull requests and main can plan. Only terraform-env.yaml on main, in the env's GitHub environment, can
# apply. "sub" ends the same way in both of GitHub's formats, with and without IDs.
resource "google_iam_workload_identity_pool_provider" "terraform" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github-terraform"
  display_name                       = "GitHub OIDC, Terraform"

  attribute_mapping = {
    "google.subject"   = "assertion.sub"
    "attribute.access" = <<-EOT
      assertion.sub.endsWith(':pull_request') || assertion.sub.endsWith(':ref:refs/heads/main') ? 'plan' :
      assertion.job_workflow_ref != 'acme/infra/.github/workflows/terraform-env.yaml@refs/heads/main' ? 'none' :
      assertion.sub.endsWith(':environment:dev') ? 'apply-dev' :
      assertion.sub.endsWith(':environment:production') ? 'apply-prod' : 'none'
    EOT
  }

  attribute_condition = "assertion.repository == 'acme/infra'"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

resource "google_service_account" "terraform" {
  for_each     = local.terraform
  project      = "acme-${each.value.env}"
  account_id   = "terraform-${each.value.name}"
  display_name = "Terraform ${each.value.name}, from GitHub Actions"

  depends_on = [google_project_service.terraform]
}

resource "google_service_account_iam_member" "terraform_wif" {
  for_each           = local.terraform
  service_account_id = google_service_account.terraform[each.key].name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.access/${each.value.access}"
}

# Plan reads settings and who has access, not the secrets. It can read files in the env's buckets, which
# GCP opens to every project viewer. A pull request can run its own code with it.
# Apply is owner, because modules/platform hands out roles, and whoever can do that can get the rest.
# What guards it is the login above and the reviewers on the GitHub environment.
resource "google_project_iam_member" "terraform" {
  for_each = merge([
    for key, sa in local.terraform : { for role in sa.roles : "${key}/${role}" => { key = key, env = sa.env, role = role } }
  ]...)

  project = "acme-${each.value.env}"
  role    = each.value.role
  member  = "serviceAccount:${google_service_account.terraform[each.value.key].email}"
}

# Each reaches its own env's state and no other. Listing works on the whole bucket, but shows only names.
resource "google_storage_bucket_iam_member" "terraform_state" {
  for_each = local.terraform
  bucket   = "acme-tfstate"
  role     = each.value.name == "apply" ? "roles/storage.objectUser" : "roles/storage.objectViewer"
  member   = "serviceAccount:${google_service_account.terraform[each.key].email}"

  condition {
    title      = "own-state"
    expression = <<-EOT
      resource.type == "storage.googleapis.com/Bucket" ||
      resource.name.startsWith("projects/_/buckets/acme-tfstate/objects/platform/${each.value.env}/")
    EOT
  }
}

# The platform module lets its nodes pull from the apps repository: plan reads that grant, apply makes it.
resource "google_project_iam_member" "terraform_plan_ops" {
  for_each = { for key, sa in local.terraform : key => sa if sa.name == "plan" }
  project  = "acme-ops"
  role     = "roles/iam.securityReviewer"
  member   = "serviceAccount:${google_service_account.terraform[each.key].email}"
}

resource "google_artifact_registry_repository_iam_member" "terraform_apply" {
  for_each   = { for key, sa in local.terraform : key => sa if sa.name == "apply" }
  location   = google_artifact_registry_repository.apps.location
  repository = google_artifact_registry_repository.apps.name
  role       = "roles/artifactregistry.admin"
  member     = "serviceAccount:${google_service_account.terraform[each.key].email}"
}

output "terraform_wif_provider" {
  value = google_iam_workload_identity_pool_provider.terraform.name
}
