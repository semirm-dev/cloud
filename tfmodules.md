```text
  Root Folder (e.g. envs/prod/main.tf)          Child Module (modules/platform/)
 ┌──────────────────────────────────┐          ┌──────────────────────────────────┐
 │ module "platform" {              │          │ variable "env_cidr" {}           │
 │   source   = "../../modules/..." │ ──IN──▶  │ variable "node_min" {}           │
 │   env_cidr = "10.20.0.0/18"      │          │                                  │
 │   node_min = 3                   │          │ locals { cidr = cidrsubnet(...) }│
 │ }                                │          │ resource "google_container_..."  │
 │                                  │          │                                  │
 │ # Reading values back out:       │ ◀─OUT──  │ output "cluster_endpoint" {      │
 │ module.platform.cluster_endpoint │          │   value = ...                    │
 └──────────────────────────────────┘          │ }                                │
                                               └──────────────────────────────────┘
```