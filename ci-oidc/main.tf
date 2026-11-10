# ============================================================
# main.tf — GitHub OIDC provider + Stage 2 CI roles
#
# This root owns ONLY: the account's GitHub OIDC provider, and two
# roles (gha-stage2-plan, gha-stage2-apply) that CI assumes instead
# of static AWS keys. It does not own, and must never be given
# permission to touch, anything in the main root's state key other
# than the two object paths listed below.
#
# IAM action names below were verified against AWS's own
# machine-readable service-reference JSON
# (https://servicereference.us-east-1.amazonaws.com/v1/<service>/<service>.json,
# linked from
# https://docs.aws.amazon.com/service-authorization/latest/reference/service-reference.html),
# not assumed from CloudTrail event names, which for several
# services differ from the IAM action name (see README.md).
# ============================================================

data "aws_caller_identity" "current" {}

# ─────────────────────────────────────────────────────────────────────────────
# LOCALS — ARN construction (account ID from the data source only)
# ─────────────────────────────────────────────────────────────────────────────

locals {
  account_id = data.aws_caller_identity.current.account_id

  data_bucket_arn   = "arn:aws:s3:::${var.data_bucket_name}"
  athena_bucket_arn = "arn:aws:s3:::${var.athena_results_bucket_name}"
  state_bucket_arn  = "arn:aws:s3:::${var.state_bucket_name}"

  main_state_object_arn      = "${local.state_bucket_arn}/${var.main_state_key}"
  main_state_lock_object_arn = "${local.state_bucket_arn}/${var.main_state_key}.tflock"

  # Directory prefix of the main state key, for a scoped ListBucket condition.
  main_state_key_segments = split("/", var.main_state_key)
  main_state_prefix       = join("/", slice(local.main_state_key_segments, 0, length(local.main_state_key_segments) - 1))

  poller_role_arn             = "arn:aws:iam::${local.account_id}:role/${var.poller_role_name}"
  firehose_role_arn           = "arn:aws:iam::${local.account_id}:role/${var.firehose_role_name}"
  cw_firehose_role_arn        = "arn:aws:iam::${local.account_id}:role/${var.cw_firehose_role_name}"
  siem_responder_role_arn     = "arn:aws:iam::${local.account_id}:role/${var.siem_responder_role_name}"
  poller_instance_profile_arn = "arn:aws:iam::${local.account_id}:instance-profile/${var.poller_instance_profile_name}"

  poller_lambda_role_arn = "arn:aws:iam::${local.account_id}:role/${var.poller_lambda_role_name}"

  # Includes the poller Lambda's execution role alongside the 4 pre-existing
  # roles -- the same GetRole/GetRolePolicy/ListRolePolicies/ListAttachedRolePolicies
  # (plan) and the matching write actions (apply) apply identically to all 5.
  # iam:ListRoleTags is deliberately NOT granted anywhere: the 4 existing roles
  # are already tagged (main root's default_tags) and have refreshed in every
  # live plan and the no-op apply without this action on either CI role -- it
  # was never actually exercised, so it isn't carried forward for the 5th role.
  managed_role_arns = [
    local.poller_role_arn,
    local.firehose_role_arn,
    local.cw_firehose_role_arn,
    local.siem_responder_role_arn,
    local.poller_lambda_role_arn,
  ]

  dynamodb_table_arn   = "arn:aws:dynamodb:${var.aws_region}:${local.account_id}:table/${var.dynamodb_table_name}"
  firehose_stream_arn  = "arn:aws:firehose:${var.aws_region}:${local.account_id}:deliverystream/${var.firehose_stream_name}"
  log_group_arn        = "arn:aws:logs:${var.aws_region}:${local.account_id}:log-group:${var.log_group_name}:*"
  log_group_arn_bare   = "arn:aws:logs:${var.aws_region}:${local.account_id}:log-group:${var.log_group_name}"
  sns_topic_arn        = "arn:aws:sns:${var.aws_region}:${local.account_id}:${var.sns_topic_name}"
  lambda_function_arn  = "arn:aws:lambda:${var.aws_region}:${local.account_id}:function:${var.lambda_function_name}"
  eventbridge_rule_arn = "arn:aws:events:${var.aws_region}:${local.account_id}:rule/${var.eventbridge_rule_name}"

  poller_lambda_function_arn       = "arn:aws:lambda:${var.aws_region}:${local.account_id}:function:${var.poller_lambda_function_name}"
  poller_lambda_log_group_arn      = "arn:aws:logs:${var.aws_region}:${local.account_id}:log-group:${var.poller_lambda_log_group_name}:*"
  poller_lambda_log_group_arn_bare = "arn:aws:logs:${var.aws_region}:${local.account_id}:log-group:${var.poller_lambda_log_group_name}"
  poller_lambda_rule_arn           = "arn:aws:events:${var.aws_region}:${local.account_id}:rule/${var.poller_lambda_rule_name}"
  athena_workgroup_arn             = "arn:aws:athena:${var.aws_region}:${local.account_id}:workgroup/${var.athena_workgroup_name}"
  cloudtrail_arn                   = "arn:aws:cloudtrail:${var.aws_region}:${local.account_id}:trail/${var.cloudtrail_name}"
  cloudwatch_alarm_arn             = "arn:aws:cloudwatch:${var.aws_region}:${local.account_id}:alarm:${var.cloudwatch_alarm_name}"

  glue_catalog_arn    = "arn:aws:glue:${var.aws_region}:${local.account_id}:catalog"
  glue_database_arn   = "arn:aws:glue:${var.aws_region}:${local.account_id}:database/${var.glue_database_name}"
  glue_table_arn      = "arn:aws:glue:${var.aws_region}:${local.account_id}:table/${var.glue_database_name}/${var.glue_table_name}"
  glue_dedup_view_arn = "arn:aws:glue:${var.aws_region}:${local.account_id}:table/${var.glue_database_name}/${var.glue_dedup_view_name}"
  glue_db_level_arns  = [local.glue_catalog_arn, local.glue_database_arn]
  glue_table_level_arns = [
    local.glue_catalog_arn,
    local.glue_database_arn,
    local.glue_table_arn,
    local.glue_dedup_view_arn,
  ]

  backend_bucket_ssm_parameter_arn = "arn:aws:ssm:${var.aws_region}:${local.account_id}:parameter${var.backend_bucket_ssm_parameter_path}"
  okta_domain_ssm_parameter_arn    = "arn:aws:ssm:${var.aws_region}:${local.account_id}:parameter${var.okta_domain_ssm_parameter_path}"

  plan_role_arn  = "arn:aws:iam::${local.account_id}:role/${var.plan_role_name}"
  apply_role_arn = "arn:aws:iam::${local.account_id}:role/${var.apply_role_name}"
}

# ─────────────────────────────────────────────────────────────────────────────
# 1. OIDC PROVIDER
# ─────────────────────────────────────────────────────────────────────────────

# thumbprint_list is intentionally omitted: Optional as of the pinned
# hashicorp/aws provider (5.100.0) — AWS validates GitHub's OIDC endpoint
# against its own trusted root CA bundle for providers like GitHub,
# falling back to a configured thumbprint only if that TLS validation
# can't be done. See README.md for the exact source quoted.
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

# ─────────────────────────────────────────────────────────────────────────────
# 2. TRUST POLICIES
# ─────────────────────────────────────────────────────────────────────────────

data "aws_iam_policy_document" "plan_trust" {
  statement {
    sid     = "GitHubOIDCPlan"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [var.plan_sub_pattern]
    }
  }
}

# apply_sub must be the repo's CUSTOM sub claim (job_workflow_ref baked in
# via the GitHub OIDC customization API), confirmed by a claims probe —
# see variables.tf and README.md. Default GitHub sub claims for push,
# schedule, and workflow_dispatch on main are IDENTICAL, so a default-sub
# StringEquals here could not tell "deploy.yml's gated apply job" apart
# from any other trigger on main.
data "aws_iam_policy_document" "apply_trust" {
  statement {
    sid     = "GitHubOIDCApply"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [var.apply_sub]
    }
  }
}

# ─────────────────────────────────────────────────────────────────────────────
# 3. ROLES
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_iam_role" "plan" {
  name                 = var.plan_role_name
  assume_role_policy   = data.aws_iam_policy_document.plan_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role" "apply" {
  name                 = var.apply_role_name
  assume_role_policy   = data.aws_iam_policy_document.apply_trust.json
  max_session_duration = 3600
}

# ─────────────────────────────────────────────────────────────────────────────
# 4. PLAN ROLE PERMISSIONS — read-only, derived from observed CloudTrail
#    evidence (Terraform-agent events, last 24h), mapped to IAM action
#    names via the AWS service-reference JSON. See README.md for the
#    event-name -> action-name differences found.
# ─────────────────────────────────────────────────────────────────────────────

data "aws_iam_policy_document" "plan_permissions" {
  # EC2 Describe* calls do not support resource-level scoping in IAM —
  # confirmed via the service-reference JSON (empty Resources list) —
  # Resource "*" here is an accepted limitation, not an oversight.
  statement {
    sid    = "EC2DescribeUnscoped"
    effect = "Allow"
    actions = [
      "ec2:DescribeInstances",
      "ec2:DescribeInstanceAttribute",
      "ec2:DescribeInstanceCreditSpecifications",
      "ec2:DescribeInstanceTypes",
      "ec2:DescribeRouteTables",
      "ec2:DescribeSecurityGroups",
      "ec2:DescribeSubnets",
      "ec2:DescribeTags",
      "ec2:DescribeVolumes",
      "ec2:DescribeVpcAttribute",
      "ec2:DescribeVpcs",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "IAMReadManagedRoles"
    effect = "Allow"
    actions = [
      "iam:GetRole",
      "iam:GetRolePolicy",
      "iam:ListRolePolicies",
      "iam:ListAttachedRolePolicies",
    ]
    resources = local.managed_role_arns
  }

  statement {
    sid       = "IAMReadInstanceProfile"
    effect    = "Allow"
    actions   = ["iam:GetInstanceProfile"]
    resources = [local.poller_instance_profile_arn]
  }

  # iam:ListRoleTags was considered for the new poller Lambda role here, but
  # dropped: the 4 pre-existing roles are already tagged by the main root's
  # default_tags and have refreshed cleanly in every live plan and the no-op
  # apply without this action on the plan role either -- it was never
  # actually needed, so it is not granted on the 5th role either.

  # Bucket-level config reads only in this statement -- still never
  # s3:GetObject on the data or Athena-results buckets (no object-CONTENT
  # access for plan). This comment used to also say "never ListBucket"
  # here; that assumption was wrong. The AWS provider's aws_s3_bucket
  # resource refresh calls HeadBucket, which IAM authorizes via
  # s3:ListBucket (there is no separate HeadBucket action) -- with no
  # s3:prefix context, so a scoped condition can never satisfy it. See
  # the separate S3ListBucketDataAndAthena statement below: it grants
  # s3:ListBucket, unconditioned, on exactly these two bucket ARNs. That
  # exposes object KEY NAMES only (ListBucket's response), never content.
  statement {
    sid    = "S3BucketConfigReads"
    effect = "Allow"
    actions = [
      "s3:GetBucketAcl",
      "s3:GetBucketCORS",
      "s3:GetBucketPolicy",
      "s3:GetBucketPublicAccessBlock",
      "s3:GetBucketVersioning",
      "s3:GetBucketLogging",
      "s3:GetBucketObjectLockConfiguration",
      "s3:GetBucketRequestPayment",
      "s3:GetBucketTagging",
      "s3:GetBucketWebsite",
      "s3:GetAccelerateConfiguration",
      "s3:GetEncryptionConfiguration",  # CloudTrail logs this call as "GetBucketEncryption" — the IAM action name differs, see README.md
      "s3:GetLifecycleConfiguration",   # CloudTrail logs this call as "GetBucketLifecycle" — the IAM action name differs, see README.md
      "s3:GetReplicationConfiguration", # CloudTrail logs this call as "GetBucketReplication" — the IAM action name differs, see README.md
    ]
    resources = [local.data_bucket_arn, local.athena_bucket_arn, local.state_bucket_arn]
  }

  # Additive: the aws_s3_bucket resource refresh for these two buckets
  # calls HeadBucket, authorized via s3:ListBucket with no s3:prefix
  # context available -- a scoped condition can never satisfy it, so this
  # is unconditioned. Exposes object key names only, never object content
  # or the state bucket (that bucket's own scoped ListBucket grant is the
  # separate MainStateListScoped statement above).
  statement {
    sid       = "S3ListBucketDataAndAthena"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [local.data_bucket_arn, local.athena_bucket_arn]
  }

  # Main root's state object only — never this root's own state key.
  statement {
    sid       = "MainStateObjectRead"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = [local.main_state_object_arn]
  }

  # Scoped list, prefix-limited to the main state key's own "directory" —
  # intended for `terraform plan -lock=false`, which never needs the
  # lock object itself.
  statement {
    sid       = "MainStateListScoped"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [local.state_bucket_arn]

    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = [local.main_state_prefix, "${local.main_state_prefix}/*"]
    }
  }

  statement {
    sid    = "DynamoDBRead"
    effect = "Allow"
    actions = [
      "dynamodb:DescribeTable",
      "dynamodb:DescribeContinuousBackups",
      "dynamodb:DescribeTimeToLive",
      "dynamodb:ListTagsOfResource",
    ]
    resources = [local.dynamodb_table_arn]
  }

  statement {
    sid    = "FirehoseRead"
    effect = "Allow"
    actions = [
      "firehose:DescribeDeliveryStream",
      "firehose:ListTagsForDeliveryStream",
    ]
    resources = [local.firehose_stream_arn]
  }

  # DescribeLogGroups does not support resource-level scoping (confirmed
  # via service-reference JSON); the rest scope to the one log group.
  statement {
    sid       = "LogsDescribeGroupsUnscoped"
    effect    = "Allow"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["*"]
  }

  statement {
    sid    = "LogsReadScoped"
    effect = "Allow"
    actions = [
      "logs:DescribeLogStreams",
      "logs:DescribeSubscriptionFilters",
      "logs:DescribeMetricFilters",
      "logs:ListTagsForResource",
      "logs:ListTagsLogGroup",
    ]
    resources = [
      local.log_group_arn, local.log_group_arn_bare,
      local.poller_lambda_log_group_arn, local.poller_lambda_log_group_arn_bare,
    ]
  }

  # cloudwatch:DescribeAlarms IS resource-scopable (service-reference JSON:
  # resource type "alarm") — scoped here, not left at "*".
  statement {
    sid    = "CloudWatchAlarmRead"
    effect = "Allow"
    actions = [
      "cloudwatch:DescribeAlarms",
      "cloudwatch:ListTagsForResource",
    ]
    resources = [local.cloudwatch_alarm_arn]
  }

  statement {
    sid    = "SNSRead"
    effect = "Allow"
    actions = [
      "sns:GetTopicAttributes",
      "sns:GetSubscriptionAttributes", # service-reference JSON: scopes to the "topic" resource type, not a separate subscription ARN
      "sns:ListTagsForResource",
    ]
    resources = [local.sns_topic_arn]
  }

  statement {
    sid    = "LambdaRead"
    effect = "Allow"
    actions = [
      "lambda:GetFunction",
      "lambda:GetPolicy",
      "lambda:GetFunctionCodeSigningConfig",
      "lambda:ListVersionsByFunction",
      "lambda:GetFunctionEventInvokeConfig",
    ]
    resources = [local.lambda_function_arn, local.poller_lambda_function_arn]
  }

  statement {
    sid    = "EventsRead"
    effect = "Allow"
    actions = [
      "events:DescribeRule",
      "events:ListTargetsByRule",
      "events:ListTagsForResource",
    ]
    resources = [local.eventbridge_rule_arn, local.poller_lambda_rule_arn]
  }

  statement {
    sid    = "GlueRead"
    effect = "Allow"
    actions = [
      "glue:GetDatabase",
      "glue:GetTable",
      "glue:GetPartitionIndexes",
      "glue:GetTags",
    ]
    resources = local.glue_table_level_arns
  }

  statement {
    sid    = "AthenaRead"
    effect = "Allow"
    actions = [
      "athena:GetWorkGroup",
      "athena:ListTagsForResource",
    ]
    resources = [local.athena_workgroup_arn]
  }

  # cloudtrail:DescribeTrails does not support resource-level scoping
  # (confirmed via service-reference JSON); the rest scope to the trail.
  statement {
    sid       = "CloudTrailDescribeUnscoped"
    effect    = "Allow"
    actions   = ["cloudtrail:DescribeTrails"]
    resources = ["*"]
  }

  statement {
    sid    = "CloudTrailReadScoped"
    effect = "Allow"
    actions = [
      "cloudtrail:GetTrailStatus",
      "cloudtrail:GetInsightSelectors",
      "cloudtrail:ListTags",
    ]
    resources = [local.cloudtrail_arn]
  }

  # ssm:DescribeParameters does not support resource-level scoping
  # (confirmed via service-reference JSON).
  statement {
    sid       = "SSMDescribeUnscoped"
    effect    = "Allow"
    actions   = ["ssm:DescribeParameters"]
    resources = ["*"]
  }

  statement {
    sid    = "SSMReadScoped"
    effect = "Allow"
    actions = [
      "ssm:GetParameter",
      "ssm:ListTagsForResource",
    ]
    resources = [local.backend_bucket_ssm_parameter_arn, local.okta_domain_ssm_parameter_arn]
  }

  # Not resource-scopable; no condition keys available to narrow further.
  statement {
    sid       = "STSCallerIdentity"
    effect    = "Allow"
    actions   = ["sts:GetCallerIdentity"]
    resources = ["*"]
  }

  # Deliberately absent: secretsmanager:DescribeSecret. okta_secret_arn is
  # not referenced anywhere in the main root's main.tf (confirmed by grep
  # in an earlier pass), so Terraform never calls Secrets Manager during
  # plan — granting it would be an unused permission.
}

resource "aws_iam_role_policy" "plan" {
  name   = "gha-stage2-plan-policy"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.plan_permissions.json
}

# ─────────────────────────────────────────────────────────────────────────────
# 5. APPLY ROLE PERMISSIONS — full CRUD for every resource type the main
#    root's main.tf declares, scoped by name/ARN, plus explicit denies.
#    This is NOT derived from the one apply observed in evidence (which
#    only exercised glue:CreateTable/UpdateTable) — it covers the whole
#    resource inventory, per the approved design.
# ─────────────────────────────────────────────────────────────────────────────

data "aws_iam_policy_document" "apply_permissions" {
  # ---- EC2: instance + security group; Resource "*" for the same reason
  #      as the plan role (most of these do not support resource-level
  #      scoping; RunInstances/TerminateInstances/CreateTags/
  #      ModifyInstanceAttribute DO support it in principle, but only
  #      against an instance ID that doesn't exist until after the first
  #      apply and would create a circular dependency to hardcode — so
  #      this mirrors the already-accepted trade-off in
  #      stage2-hardening-scope.md's A.3). No ec2:*KeyPair* actions are
  #      granted: main.tf never manages a key pair resource, only
  #      references one by name via var.key_name.
  statement {
    sid    = "EC2Manage"
    effect = "Allow"
    actions = [
      "ec2:DescribeInstances",
      "ec2:DescribeInstanceAttribute",
      "ec2:DescribeInstanceCreditSpecifications",
      "ec2:DescribeInstanceTypes",
      "ec2:DescribeRouteTables",
      "ec2:DescribeSecurityGroups",
      "ec2:DescribeSubnets",
      "ec2:DescribeTags",
      "ec2:DescribeVolumes",
      "ec2:DescribeVpcAttribute",
      "ec2:DescribeVpcs",
      "ec2:RunInstances",
      "ec2:TerminateInstances",
      "ec2:CreateTags",
      "ec2:ModifyInstanceAttribute",
      "ec2:CreateSecurityGroup",
      "ec2:DeleteSecurityGroup",
      "ec2:AuthorizeSecurityGroupIngress",
      "ec2:AuthorizeSecurityGroupEgress",
      "ec2:RevokeSecurityGroupIngress",
      "ec2:RevokeSecurityGroupEgress",
    ]
    resources = ["*"]
  }

  # ---- IAM: the 4 managed roles + the one instance profile only ---------
  statement {
    sid    = "IAMManageRoles"
    effect = "Allow"
    actions = [
      "iam:CreateRole",
      "iam:DeleteRole",
      "iam:GetRole",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:GetRolePolicy",
      "iam:ListRolePolicies",
      "iam:ListAttachedRolePolicies",
      "iam:UpdateAssumeRolePolicy",
      "iam:TagRole",
      "iam:UntagRole",
    ]
    resources = local.managed_role_arns
  }

  # iam:ListRoleTags: dropped (see the matching plan-side comment) -- not
  # granted on the apply role either. The 4 pre-existing roles refresh and
  # apply cleanly without it; it was never actually exercised.

  statement {
    sid    = "IAMManageInstanceProfile"
    effect = "Allow"
    actions = [
      "iam:CreateInstanceProfile",
      "iam:DeleteInstanceProfile",
      "iam:GetInstanceProfile",
      "iam:AddRoleToInstanceProfile",
      "iam:RemoveRoleFromInstanceProfile",
      "iam:TagInstanceProfile",
    ]
    resources = [local.poller_instance_profile_arn]
  }

  # One PassRole statement per role, each scoped to exactly the one
  # service that role's own trust policy actually trusts (derived from
  # main.tf's role_arn/iam_instance_profile attributes, not assumed).
  statement {
    sid       = "PassPollerRoleToEC2"
    effect    = "Allow"
    actions   = ["iam:PassRole"]
    resources = [local.poller_role_arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ec2.amazonaws.com"]
    }
  }

  statement {
    sid       = "PassFirehoseRoleToFirehose"
    effect    = "Allow"
    actions   = ["iam:PassRole"]
    resources = [local.firehose_role_arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["firehose.amazonaws.com"]
    }
  }

  statement {
    sid       = "PassCWFirehoseRoleToLogs"
    effect    = "Allow"
    actions   = ["iam:PassRole"]
    resources = [local.cw_firehose_role_arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["logs.amazonaws.com"]
    }
  }

  # Covers both Lambda-trusted roles (the existing responder role and the
  # new poller Lambda role) -- same service condition, so one statement with
  # two resources rather than two near-identical statements.
  statement {
    sid       = "PassResponderRoleToLambda"
    effect    = "Allow"
    actions   = ["iam:PassRole"]
    resources = [local.siem_responder_role_arn, local.poller_lambda_role_arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["lambda.amazonaws.com"]
    }
  }

  # ---- EXPLICIT DENIES — privilege-escalation guardrails ----------------
  # No permissions boundary this phase (per decision); these denies are
  # the interim control. All three deny statements take precedence over
  # every Allow above and below, regardless of statement order.

  statement {
    sid    = "DenyIAMWritesOnCIsOwnResources"
    effect = "Deny"
    actions = [
      "iam:*",
    ]
    resources = [
      local.plan_role_arn,
      local.apply_role_arn,
      aws_iam_openid_connect_provider.github.arn,
    ]
  }

  statement {
    sid    = "DenyUserAndGroupCreation"
    effect = "Deny"
    actions = [
      "iam:CreateUser",
      "iam:CreateAccessKey",
      "iam:CreateLoginProfile",
      "iam:AttachUserPolicy",
      "iam:AttachGroupPolicy",
      "iam:PutUserPolicy",
      "iam:PutGroupPolicy",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "DenyManagedPolicyEscalationPaths"
    effect = "Deny"
    actions = [
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:CreatePolicyVersion",
      "iam:SetDefaultPolicyVersion",
    ]
    resources = ["*"]
  }

  # ---- S3: both buckets, full config CRUD; object access only on the
  #      main root's one state object + lock object. Never this root's
  #      own state key.
  # The state bucket's own lifecycle resource (main.tf manages this too —
  # see ADR-style comment in the main root). Config-level only, never
  # bucket policy/versioning/deletion on the state bucket.
  statement {
    sid    = "S3StateBucketLifecycleOnly"
    effect = "Allow"
    actions = [
      "s3:GetLifecycleConfiguration",
      "s3:PutLifecycleConfiguration",
      "s3:GetReplicationConfiguration",
    ]
    resources = [local.state_bucket_arn]
  }

  statement {
    sid       = "MainStateObjectReadWrite"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = [local.main_state_object_arn]
  }

  statement {
    sid       = "MainStateLockObject"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = [local.main_state_lock_object_arn]
  }

  statement {
    sid       = "MainStateListScoped"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [local.state_bucket_arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = [local.main_state_prefix, "${local.main_state_prefix}/*"]
    }
  }

  statement {
    sid    = "FirehoseManage"
    effect = "Allow"
    actions = [
      "firehose:CreateDeliveryStream",
      "firehose:DeleteDeliveryStream",
      "firehose:DescribeDeliveryStream",
      "firehose:UpdateDestination",
      "firehose:ListTagsForDeliveryStream",
      "firehose:TagDeliveryStream",
      "firehose:UntagDeliveryStream",
    ]
    resources = [local.firehose_stream_arn]
  }

  statement {
    sid    = "CloudWatchAlarmManage"
    effect = "Allow"
    actions = [
      "cloudwatch:PutMetricAlarm",
      "cloudwatch:DeleteAlarms",
      "cloudwatch:DescribeAlarms",
      "cloudwatch:TagResource",
      "cloudwatch:UntagResource",
      "cloudwatch:ListTagsForResource",
    ]
    resources = [local.cloudwatch_alarm_arn]
  }

  statement {
    sid    = "SNSManage"
    effect = "Allow"
    actions = [
      "sns:CreateTopic",
      "sns:DeleteTopic",
      "sns:GetTopicAttributes",
      "sns:SetTopicAttributes",
      "sns:Subscribe",
      "sns:Unsubscribe",
      "sns:GetSubscriptionAttributes",
      "sns:TagResource",
      "sns:UntagResource",
      "sns:ListTagsForResource",
    ]
    resources = [local.sns_topic_arn]
  }

  statement {
    sid    = "AthenaManage"
    effect = "Allow"
    actions = [
      "athena:CreateWorkGroup",
      "athena:UpdateWorkGroup",
      "athena:DeleteWorkGroup",
      "athena:GetWorkGroup",
      "athena:TagResource",
      "athena:UntagResource",
      "athena:ListTagsForResource",
    ]
    resources = [local.athena_workgroup_arn]
  }

  statement {
    sid       = "STSCallerIdentity"
    effect    = "Allow"
    actions   = ["sts:GetCallerIdentity"]
    resources = ["*"]
  }

  # Deliberately absent, same reasoning as the plan role: no
  # secretsmanager actions — okta_secret_arn is unreferenced in main.tf.
}

# ─────────────────────────────────────────────────────────────────────────────
# Apply role, second policy: data-plane "services" -- split out of the
# inline document above purely for size (see audit notes). Attached as a
# customer-managed policy (separate 6,144-char limit, tracked independently
# of the inline aggregate). Every statement below is moved WHOLE and
# unchanged from the inline document -- same sid, same actions, same
# resources, same conditions (none of these have any). Nothing reshaped.
# ─────────────────────────────────────────────────────────────────────────────

data "aws_iam_policy_document" "apply_permissions_services" {
  statement {
    sid    = "S3ManageDataAndAthenaBuckets"
    effect = "Allow"
    actions = [
      "s3:CreateBucket",
      "s3:DeleteBucket",
      "s3:GetBucketAcl",
      "s3:GetBucketCORS",
      "s3:GetBucketPolicy",
      "s3:PutBucketPolicy",
      "s3:DeleteBucketPolicy",
      "s3:GetBucketPublicAccessBlock",
      "s3:PutBucketPublicAccessBlock",
      "s3:GetBucketVersioning",
      "s3:PutBucketVersioning",
      "s3:GetBucketLogging",
      "s3:GetBucketObjectLockConfiguration",
      "s3:GetBucketRequestPayment",
      "s3:GetBucketTagging",
      "s3:PutBucketTagging",
      "s3:GetBucketWebsite",
      "s3:GetAccelerateConfiguration",
      "s3:GetEncryptionConfiguration",
      "s3:PutEncryptionConfiguration",
      "s3:GetLifecycleConfiguration",
      "s3:PutLifecycleConfiguration",
      "s3:GetReplicationConfiguration",
    ]
    resources = [local.data_bucket_arn, local.athena_bucket_arn]
  }

  # Additive: see the matching S3ListBucketDataAndAthena statement on the
  # plan role's permissions document for why this is unconditioned and
  # scoped only to these two bucket ARNs.
  statement {
    sid       = "S3ListBucketDataAndAthena"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [local.data_bucket_arn, local.athena_bucket_arn]
  }

  statement {
    sid    = "DynamoDBManage"
    effect = "Allow"
    actions = [
      "dynamodb:CreateTable",
      "dynamodb:DeleteTable",
      "dynamodb:DescribeTable",
      "dynamodb:UpdateTable",
      "dynamodb:DescribeContinuousBackups",
      "dynamodb:DescribeTimeToLive",
      "dynamodb:ListTagsOfResource",
      "dynamodb:TagResource",
      "dynamodb:UntagResource",
    ]
    resources = [local.dynamodb_table_arn]
  }

  statement {
    sid       = "LogsManageGroupUnscoped"
    effect    = "Allow"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["*"]
  }

  statement {
    sid    = "LogsManageScoped"
    effect = "Allow"
    actions = [
      "logs:CreateLogGroup",
      "logs:DeleteLogGroup",
      "logs:PutRetentionPolicy",
      "logs:DeleteRetentionPolicy",
      "logs:CreateLogStream",
      "logs:DeleteLogStream",
      "logs:DescribeLogStreams",
      "logs:PutSubscriptionFilter",
      "logs:DeleteSubscriptionFilter",
      "logs:DescribeSubscriptionFilters",
      "logs:PutMetricFilter",
      "logs:DeleteMetricFilter",
      "logs:DescribeMetricFilters",
      "logs:TagLogGroup",
      "logs:UntagLogGroup",
      "logs:ListTagsLogGroup",
      "logs:ListTagsForResource",
    ]
    resources = [
      local.log_group_arn, local.log_group_arn_bare,
      local.poller_lambda_log_group_arn, local.poller_lambda_log_group_arn_bare,
    ]
  }

  statement {
    sid    = "LambdaManage"
    effect = "Allow"
    actions = [
      "lambda:CreateFunction",
      "lambda:UpdateFunctionConfiguration",
      "lambda:UpdateFunctionCode",
      "lambda:DeleteFunction",
      "lambda:GetFunction",
      "lambda:GetPolicy",
      "lambda:GetFunctionCodeSigningConfig",
      "lambda:ListVersionsByFunction",
      "lambda:AddPermission",
      "lambda:RemovePermission",
      "lambda:TagResource",
      "lambda:UntagResource",
      "lambda:GetFunctionEventInvokeConfig",
      "lambda:PutFunctionEventInvokeConfig",
      "lambda:DeleteFunctionEventInvokeConfig",
    ]
    resources = [local.lambda_function_arn, local.poller_lambda_function_arn]
  }

  statement {
    sid    = "EventsManage"
    effect = "Allow"
    actions = [
      "events:PutRule",
      "events:DeleteRule",
      "events:DescribeRule",
      "events:PutTargets",
      "events:RemoveTargets",
      "events:ListTargetsByRule",
      "events:TagResource",
      "events:UntagResource",
      "events:ListTagsForResource",
    ]
    resources = [local.eventbridge_rule_arn, local.poller_lambda_rule_arn]
  }

  statement {
    sid    = "GlueManage"
    effect = "Allow"
    actions = [
      "glue:CreateDatabase",
      "glue:UpdateDatabase",
      "glue:DeleteDatabase",
      "glue:GetDatabase",
      "glue:CreateTable",
      "glue:UpdateTable",
      "glue:DeleteTable",
      "glue:GetTable",
      "glue:GetPartitionIndexes",
      "glue:GetTags",
      "glue:TagResource",
      "glue:UntagResource",
    ]
    resources = local.glue_table_level_arns
  }

  statement {
    sid       = "CloudTrailDescribeUnscoped"
    effect    = "Allow"
    actions   = ["cloudtrail:DescribeTrails"]
    resources = ["*"]
  }

  statement {
    sid    = "CloudTrailManageScoped"
    effect = "Allow"
    actions = [
      "cloudtrail:CreateTrail",
      "cloudtrail:UpdateTrail",
      "cloudtrail:DeleteTrail",
      "cloudtrail:GetTrailStatus",
      "cloudtrail:PutInsightSelectors",
      "cloudtrail:GetInsightSelectors",
      "cloudtrail:StartLogging",
      "cloudtrail:StopLogging",
      "cloudtrail:AddTags",
      "cloudtrail:RemoveTags",
      "cloudtrail:ListTags",
    ]
    resources = [local.cloudtrail_arn]
  }

  statement {
    sid       = "SSMDescribeUnscoped"
    effect    = "Allow"
    actions   = ["ssm:DescribeParameters"]
    resources = ["*"]
  }

  statement {
    sid    = "SSMManageScoped"
    effect = "Allow"
    actions = [
      "ssm:GetParameter",
      "ssm:PutParameter",
      "ssm:DeleteParameter",
      "ssm:AddTagsToResource",
      "ssm:RemoveTagsFromResource",
      "ssm:ListTagsForResource",
    ]
    resources = [local.backend_bucket_ssm_parameter_arn, local.okta_domain_ssm_parameter_arn]
  }
}

resource "aws_iam_role_policy" "apply" {
  name   = "gha-stage2-apply-policy"
  role   = aws_iam_role.apply.id
  policy = data.aws_iam_policy_document.apply_permissions.json

  # Ordering only, not a privilege dependency: this makes sure the managed
  # services policy is attached BEFORE this inline policy is written in its
  # now-smaller (post-split) form, so permissions never dip even briefly
  # during an apply. On destroy, Terraform reverses a depends_on edge, so
  # this inline policy is destroyed BEFORE the attachment is detached --
  # i.e. the role never ends up with neither the services it needs inline
  # nor the managed policy at the same point in a destroy sequence either.
  depends_on = [aws_iam_role_policy_attachment.apply_services]
}

resource "aws_iam_policy" "apply_services" {
  name   = var.apply_services_policy_name
  policy = data.aws_iam_policy_document.apply_permissions_services.json
}

resource "aws_iam_role_policy_attachment" "apply_services" {
  role       = aws_iam_role.apply.name
  policy_arn = aws_iam_policy.apply_services.arn
}
