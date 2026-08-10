# ============================================================
# providers.tf
# Pin the AWS provider version and configure the default region.
# Remote state backend is configured in backend.tf (key/region) +
# backend.hcl (bucket, gitignored — see backend.hcl.example).
# ============================================================

terraform {
  required_version = ">= 1.7.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "okta-siem"
      Stage     = "2"
      ManagedBy = "terraform"
    }
  }
}
