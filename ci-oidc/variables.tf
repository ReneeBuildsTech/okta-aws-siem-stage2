# ============================================================
# variables.tf
# Required variables carry no default so that nothing identifying
# (region, bucket names, repository, OIDC subject strings) can be
# committed by accident. Variables that merely restate a stable,
# already-public-in-this-repo resource name (role names, table
# name, etc. — identical to main.tf) default to that literal name,
# since repeating a known resource name is not a sensitive value.
# Real values for the no-default variables go in a local
# terraform.tfvars (gitignored), never in this file.
# ============================================================

# ── Global — no defaults: region/account are environment-specific ──────────
variable "aws_region" {
  description = "AWS region for the OIDC provider and CI roles."
  type        = string
}

# ── GitHub / OIDC — no defaults: these identify a specific repo ────────────
variable "github_repository" {
  description = "GitHub \"owner/repo\" this provider and these roles trust. Used only in comments/outputs, never interpolated into a literal elsewhere."
  type        = string
}

variable "plan_sub_pattern" {
  description = <<-EOT
    StringLike pattern for the plan role's trust-policy `sub` condition.
    GitHub's subject claim embeds numeric owner/repo IDs, not just their
    names, so this anchors on "repo:OWNER@OWNERID/REPO@REPOID:*"
    (placeholders: OWNER, OWNERID, REPOID), letting any push/PR/schedule/
    dispatch across all three Stage 2 workflows assume it. Pinning the
    numeric IDs means a recreated repository (deleted and remade, even
    under the same name) gets new IDs and no longer matches. The plan
    role is read-only by design, so a broad pattern here is an accepted
    trade-off, not an oversight.
  EOT
  type        = string

  validation {
    condition = (
      var.plan_sub_pattern != "*" &&
      can(regex("^repo:[^/:]+/[^:]+:", var.plan_sub_pattern))
    )
    error_message = "plan_sub_pattern must start with \"repo:\", contain a colon-separated owner/repo part followed by another colon (e.g. \"repo:OWNER/REPO:*\"), and must not be the bare wildcard \"*\"."
  }
}

variable "apply_sub" {
  description = <<-EOT
    EXACT StringEquals value for the apply role's trust-policy `sub`
    condition. This is the repo's CUSTOM subject claim (set via
    PUT /repos/{owner}/{repo}/actions/oidc/customization/sub with
    job_workflow_ref in include_claim_keys), not GitHub's default sub
    format — default sub is identical for push/schedule/workflow_dispatch
    on main, which cannot separate "plan-only" from "allowed to apply".
    The resulting subject has the form
    "repo:OWNER@OWNERID/REPO@REPOID:job_workflow_ref:OWNER/REPO/.github/workflows/FILE@REF"
    (placeholders: OWNER, OWNERID, REPOID, FILE, REF) -- it names the
    owner/repo twice, once as numeric IDs and once by name in the
    workflow path. Because this is an exact match over the whole string,
    a renamed repository (the name segment changes) or a recreated
    repository (the ID segment changes) cannot assume this role with the
    value pinned here.

    DO NOT GUESS THIS VALUE. It must be read from a real OIDC token
    after the custom claim template is configured on the repo (a
    "claims probe": a workflow step that requests an id-token and
    decodes its own JWT `sub`, printed as a value only you read — not
    committed). See README.md.
  EOT
  type        = string

  validation {
    condition     = length(var.apply_sub) > 0 && !can(regex("[*?]", var.apply_sub))
    error_message = "apply_sub must be a non-empty, exact subject string with no wildcard characters (* or ?) -- it is used in a StringEquals condition, not a pattern."
  }
}

# ── Data plane resources (bucket names embed the account ID) ──────────────
variable "data_bucket_name" {
  description = "Name of Stage 2's S3 data-lake bucket (main.tf: aws_s3_bucket.org_siem_logs)."
  type        = string
}

variable "athena_results_bucket_name" {
  description = "Name of Stage 2's Athena-results S3 bucket (main.tf: aws_s3_bucket.athena_results)."
  type        = string
}

variable "state_bucket_name" {
  description = "Name of the Terraform state bucket shared by the main root and this root."
  type        = string
}

variable "main_state_key" {
  description = "The main root's state object key inside state_bucket_name (e.g. \"okta-siem/stage2/terraform.tfstate\")."
  type        = string
}

# ── SSM parameters this project reads/manages (paths, not values) ─────────
variable "backend_bucket_ssm_parameter_path" {
  description = "SSM parameter path holding the backend bucket name (read by CI before `terraform init`, never printed)."
  type        = string
  default     = "/okta-siem/stage2/terraform-backend-bucket"
}

variable "okta_domain_ssm_parameter_path" {
  description = "SSM parameter path for the Okta domain (main.tf: aws_ssm_parameter.okta_domain)."
  type        = string
  default     = "/okta-siem/okta_domain"
}

# ── Stable resource names — identical to main.tf, not account-specific ────
variable "poller_role_name" {
  type    = string
  default = "okta-siem-poller-role"
}

variable "poller_instance_profile_name" {
  type    = string
  default = "okta-siem-poller-profile"
}

variable "firehose_role_name" {
  type    = string
  default = "okta-siem-firehose-role"
}

variable "cw_firehose_role_name" {
  type    = string
  default = "okta-siem-cw-firehose-role"
}

variable "siem_responder_role_name" {
  type    = string
  default = "okta-siem-responder-role"
}

variable "dynamodb_table_name" {
  type    = string
  default = "okta-siem-cursor"
}

variable "firehose_stream_name" {
  type    = string
  default = "okta-siem-firehose"
}

variable "log_group_name" {
  type    = string
  default = "/okta/siem"
}

variable "sns_topic_name" {
  type    = string
  default = "okta-siem-alerts"
}

variable "lambda_function_name" {
  type    = string
  default = "okta-siem-responder"
}

variable "eventbridge_rule_name" {
  type    = string
  default = "okta-failed-logins"
}

variable "glue_database_name" {
  type    = string
  default = "okta_siem_db"
}

variable "glue_table_name" {
  type    = string
  default = "okta_siem_logs"
}

variable "glue_dedup_view_name" {
  type    = string
  default = "okta_siem_logs_dedup"
}

variable "athena_workgroup_name" {
  type    = string
  default = "okta-siem-workgroup"
}

variable "cloudtrail_name" {
  type    = string
  default = "org-siem-trail"
}

variable "cloudwatch_alarm_name" {
  type    = string
  default = "okta-poller-silence"
}

# ── Poller Lambda (new stack; exact names only, no prefix wildcards) ───────
variable "poller_lambda_role_name" {
  type    = string
  default = "okta-siem-poller-lambda-role"

  validation {
    condition     = length(var.poller_lambda_role_name) > 0 && !can(regex("[*?]", var.poller_lambda_role_name))
    error_message = "poller_lambda_role_name must be a non-empty exact name with no wildcard characters (* or ?) -- it is interpolated into an exact-match ARN, not a pattern."
  }
}

variable "poller_lambda_function_name" {
  type    = string
  default = "okta-siem-poller-lambda"

  validation {
    condition     = length(var.poller_lambda_function_name) > 0 && !can(regex("[*?]", var.poller_lambda_function_name))
    error_message = "poller_lambda_function_name must be a non-empty exact name with no wildcard characters (* or ?) -- it is interpolated into an exact-match ARN, not a pattern."
  }
}

variable "poller_lambda_rule_name" {
  type    = string
  default = "okta-siem-poller-lambda-schedule"

  validation {
    condition     = length(var.poller_lambda_rule_name) > 0 && !can(regex("[*?]", var.poller_lambda_rule_name))
    error_message = "poller_lambda_rule_name must be a non-empty exact name with no wildcard characters (* or ?) -- it is interpolated into an exact-match ARN, not a pattern."
  }
}

variable "poller_lambda_log_group_name" {
  type    = string
  default = "/aws/lambda/okta-siem-poller-lambda"

  validation {
    condition     = length(var.poller_lambda_log_group_name) > 0 && !can(regex("[*?]", var.poller_lambda_log_group_name))
    error_message = "poller_lambda_log_group_name must be a non-empty exact name with no wildcard characters (* or ?) -- it is interpolated into an exact-match ARN, not a pattern."
  }
}

# ── CI role names (working names approved for this phase) ─────────────────
variable "plan_role_name" {
  type    = string
  default = "gha-stage2-plan"
}

variable "apply_role_name" {
  type    = string
  default = "gha-stage2-apply"
}

variable "apply_services_policy_name" {
  type    = string
  default = "gha-stage2-apply-services"

  validation {
    condition     = length(var.apply_services_policy_name) > 0 && !can(regex("[*?]", var.apply_services_policy_name))
    error_message = "apply_services_policy_name must be a non-empty exact name with no wildcard characters (* or ?) -- it is interpolated into an exact-match ARN, not a pattern."
  }
}
