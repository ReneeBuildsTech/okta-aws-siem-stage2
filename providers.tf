# ============================================================
# providers.tf
# Pin the AWS provider version and configure the default region.
# Remote state backend block is commented out — uncomment once
# you have an S3 bucket for state (recommended before Stage 3).
# ============================================================

terraform {
  required_version = ">= 1.7.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # ── Optional: Remote State (S3 + DynamoDB locking) ──────────────────────
  # Uncomment and fill in values once your state bucket exists.
  #
  # backend "s3" {
  #   bucket         = "YOUR-NAME-terraform-state"
  #   key            = "okta-siem/stage2/terraform.tfstate"
  #   region         = "us-east-1"
  #   encrypt        = true
  #   dynamodb_table = "terraform-state-lock"
  # }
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
