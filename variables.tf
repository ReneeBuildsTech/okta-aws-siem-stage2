# ============================================================
# variables.tf
# All input variables for the Stage 2 infrastructure.
# Actual values live in terraform.tfvars (never committed).
# ============================================================

# ── Global ───────────────────────────────────────────────────────────────────
variable "aws_region" {
  description = "AWS region for all resources."
  type        = string
  default     = "us-east-1"
}

# ── Secrets ──────────────────────────────────────────────────────────────────
variable "okta_secret_arn" {
  description = "Full ARN of the Secrets Manager secret storing the Okta API token."
  type        = string
  # arn:aws:secretsmanager:us-east-1:123456789012:secret:okta/siem/api_token-abc123
}

variable "okta_domain" {
  description = "Your Okta developer domain (e.g. dev-12345678.okta.com)."
  type        = string
}

# ── Alerting ─────────────────────────────────────────────────────────────────
variable "alert_email" {
  description = "Email address for SNS security alert subscriptions."
  type        = string
}

# ── EC2 / Compute ────────────────────────────────────────────────────────────
variable "ami_id" {
  type        = string
  description = "The AMI ID for the Amazon Linux 2023 instance"
  default     = "ami-041a9f57d0026c465"
}

variable "instance_type" {
  description = "EC2 instance type. t3.micro qualifies for free tier."
  type        = string
  default     = "t3.micro"
}

variable "key_name" {
  description = "Name of the EC2 Key Pair for SSH access (must already exist in AWS)."
  type        = string
}

variable "allowed_ssh_cidr" {
  description = <<-EOT
    CIDR block allowed to SSH into the poller instance.
    Find your IP: curl ifconfig.me  -> append /32
    DO NOT use 0.0.0.0/0.
  EOT
  type        = string
  default     = ""
  validation {
    condition     = var.allowed_ssh_cidr != "" && can(cidrhost(var.allowed_ssh_cidr, 0)) && var.allowed_ssh_cidr != "0.0.0.0/0"
    error_message = "allowed_ssh_cidr must be a valid, non-empty CIDR block and cannot be 0.0.0.0/0."
  }
}

# ── Networking ───────────────────────────────────────────────────────────────
variable "vpc_id" {
  description = "VPC ID to deploy into. Leave blank to use the account default VPC."
  type        = string
  default     = ""
}

variable "subnet_id" {
  description = "Subnet ID for the EC2 instance. Leave blank to auto-select first default subnet."
  type        = string
  default     = ""
}

# ── CloudWatch Alarm ─────────────────────────────────────────────────────────
variable "poller_silence_threshold_minutes" {
  description = "Minutes of log silence before the heartbeat alarm fires."
  type        = number
  default     = 15
}


variable "bedrock_model_id" {
  description = "Amazon Bedrock foundation model ID"
  type        = string
  default     = "us.anthropic.claude-sonnet-4-6"
}
