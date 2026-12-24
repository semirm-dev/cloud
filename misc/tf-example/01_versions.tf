terraform {
  required_version = "~> 1.11" # 1.11 is the first version with write-only arguments

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
    http = {
      source  = "hashicorp/http"
      version = "~> 3.5"
    }
  }

  # Backends can't read variables, so the bucket is passed at init:
  # terraform init -backend-config="bucket=<your-state-bucket>"
  backend "s3" {
    key          = "platform.tfstate"
    region       = "eu-central-1"
    use_lockfile = true # one apply at a time, S3 has no locking without this
  }
}
