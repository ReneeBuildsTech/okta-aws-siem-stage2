# ============================================================
# main.tf  —  Stage 2 AWS Resource Definitions
#
# Resource build order (Terraform resolves deps automatically):
#  1.  Data sources        — account ID, default VPC/subnets
#  2.  IAM                 — poller role, instance profile,
#                            Firehose role, CW->Firehose role
#  3.  CloudWatch          — log group, log stream
#  4.  S3                  — data lake bucket, Athena results bucket
#  5.  Kinesis Firehose    — CW -> S3 delivery stream
#  6.  CW subscription     — filter -> Firehose
#  7.  DynamoDB            — cursor state table
#  8.  Glue                — catalog database + table
#  9.  Athena              — workgroup
# 10.  SNS                 — alert topic + email subscription
# 11.  EC2                 — security group, instance, SSM param
# 12.  CW Alarm            — heartbeat silence -> SNS
# ============================================================


# ─────────────────────────────────────────────────────────────────────────────
# 1. DATA SOURCES
# ─────────────────────────────────────────────────────────────────────────────

data "aws_caller_identity" "current" {}

# Use supplied vpc_id, or fall back to the account default VPC.
data "aws_vpc" "target" {
  id      = var.vpc_id != "" ? var.vpc_id : null
  default = var.vpc_id == "" ? true : null
}

data "aws_subnets" "target" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.target.id]
  }
}


# ─────────────────────────────────────────────────────────────────────────────
# 2. IAM
# ─────────────────────────────────────────────────────────────────────────────

# -- Poller role + instance profile ------------------------------------------
resource "aws_iam_role" "okta_poller" {
  name = "okta-siem-poller-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "okta_poller" {
  name = "okta-siem-poller-policy"
  role = aws_iam_role.okta_poller.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "CloudWatchLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
          "logs:DescribeLogStreams"
        ]
        Resource = "arn:aws:logs:${var.aws_region}:${data.aws_caller_identity.current.account_id}:log-group:/okta/siem:*"
      },
      {
        Sid    = "DynamoDBCursor"
        Effect = "Allow"
        Action = [
          "dynamodb:GetItem",
          "dynamodb:PutItem",
          "dynamodb:UpdateItem"
        ]
        Resource = "arn:aws:dynamodb:${var.aws_region}:${data.aws_caller_identity.current.account_id}:table/okta-siem-cursor"
      },
      {
        # Scoped to okta/siem/* prefix — covers rotation suffix on your verified ARN
        Sid      = "SecretsManagerRead"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = "arn:aws:secretsmanager:${var.aws_region}:${data.aws_caller_identity.current.account_id}:secret:okta/siem/*"
      },
      {
        Sid      = "SNSPublish"
        Effect   = "Allow"
        Action   = ["sns:Publish"]
        Resource = "arn:aws:sns:${var.aws_region}:${data.aws_caller_identity.current.account_id}:okta-siem-alerts"
      },
      {
        Sid      = "SSMReadOktaDomain"
        Effect   = "Allow"
        Action   = ["ssm:GetParameter"]
        Resource = "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/okta-siem/*"
      }
    ]
  })
}

resource "aws_iam_instance_profile" "okta_poller" {
  name       = "okta-siem-poller-profile"
  role       = aws_iam_role.okta_poller.name
  depends_on = [aws_iam_role_policy.okta_poller]
}

# -- Firehose delivery role ---------------------------------------------------
resource "aws_iam_role" "firehose" {
  name = "okta-siem-firehose-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "firehose.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "firehose" {
  name = "okta-siem-firehose-policy"
  role = aws_iam_role.firehose.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = ["s3:PutObject", "s3:GetBucketLocation", "s3:ListBucket"]
      Resource = [
        aws_s3_bucket.org_siem_logs.arn,
        "${aws_s3_bucket.org_siem_logs.arn}/*"
      ]
    }]
  })
}

# -- CloudWatch -> Firehose subscription role ---------------------------------
resource "aws_iam_role" "cloudwatch_firehose" {
  name = "okta-siem-cw-firehose-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "logs.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "cloudwatch_firehose" {
  name = "okta-siem-cw-firehose-policy"
  role = aws_iam_role.cloudwatch_firehose.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["firehose:PutRecord", "firehose:PutRecordBatch"]
      Resource = aws_kinesis_firehose_delivery_stream.okta_siem.arn
    }]
  })
}


# ─────────────────────────────────────────────────────────────────────────────
# 3. CLOUDWATCH — Log Group + Stream
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_cloudwatch_log_group" "okta_siem" {
  name              = "/okta/siem"
  retention_in_days = 30
}

resource "aws_cloudwatch_log_stream" "okta_events" {
  name           = "okta-events"
  log_group_name = aws_cloudwatch_log_group.okta_siem.name
}


# ─────────────────────────────────────────────────────────────────────────────
# 4. S3 — Data Lake + Athena Results
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_s3_bucket" "org_siem_logs" {
  bucket = "org-siem-logs-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket_versioning" "org_siem_logs" {
  bucket = aws_s3_bucket.org_siem_logs.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "org_siem_logs" {
  bucket = aws_s3_bucket.org_siem_logs.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_public_access_block" "org_siem_logs" {
  bucket                  = aws_s3_bucket.org_siem_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket" "athena_results" {
  bucket = "okta-siem-athena-results-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket_public_access_block" "athena_results" {
  bucket                  = aws_s3_bucket.athena_results.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}


# ─────────────────────────────────────────────────────────────────────────────
# 5. KINESIS FIREHOSE — CloudWatch → S3
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_kinesis_firehose_delivery_stream" "okta_siem" {
  name        = "okta-siem-firehose"
  destination = "extended_s3"

  extended_s3_configuration {
    role_arn            = aws_iam_role.firehose.arn
    bucket_arn          = aws_s3_bucket.org_siem_logs.arn
    prefix              = "source=okta/year=!{timestamp:yyyy}/month=!{timestamp:MM}/day=!{timestamp:dd}/"
    error_output_prefix = "source=okta-errors/!{firehose:error-output-type}/year=!{timestamp:yyyy}/month=!{timestamp:MM}/"
    buffering_size      = 1  # MB  — minimum (near-real-time delivery)
    buffering_interval  = 60 # sec — minimum
    compression_format  = "UNCOMPRESSED"
  }
}


# ─────────────────────────────────────────────────────────────────────────────
# 6. CLOUDWATCH SUBSCRIPTION FILTER — Log Group → Firehose
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_cloudwatch_log_subscription_filter" "okta_to_firehose" {
  name            = "okta-to-firehose"
  log_group_name  = aws_cloudwatch_log_group.okta_siem.name
  filter_pattern  = "" # empty string = forward all events
  destination_arn = aws_kinesis_firehose_delivery_stream.okta_siem.arn
  role_arn        = aws_iam_role.cloudwatch_firehose.arn
}


# ─────────────────────────────────────────────────────────────────────────────
# 7. DYNAMODB — Cursor State Table
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_dynamodb_table" "okta_siem_cursor" {
  name         = "okta-siem-cursor"
  billing_mode = "PAY_PER_REQUEST" # free-tier friendly; no capacity planning needed
  hash_key     = "poller_id"

  attribute {
    name = "poller_id"
    type = "S"
  }
}


# ─────────────────────────────────────────────────────────────────────────────
# 8. GLUE DATA CATALOG
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_glue_catalog_database" "siem" {
  name = "okta_siem_db"
}

resource "aws_glue_catalog_table" "okta_siem_logs" {
  name          = "okta_siem_logs"
  database_name = aws_glue_catalog_database.siem.name
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    "classification"            = "json"
    "projection.enabled"        = "true"
    "projection.source.type"    = "enum"
    "projection.source.values"  = "okta"
    "projection.year.type"      = "integer"
    "projection.year.range"     = "2024,2030"
    "projection.month.type"     = "integer"
    "projection.month.range"    = "1,12"
    "projection.month.digits"   = "2"
    "projection.day.type"       = "integer"
    "projection.day.range"      = "1,31"
    "projection.day.digits"     = "2"
    "storage.location.template" = "s3://${aws_s3_bucket.org_siem_logs.bucket}/source=$${source}/year=$${year}/month=$${month}/day=$${day}/"
  }

  storage_descriptor {
    location      = "s3://${aws_s3_bucket.org_siem_logs.bucket}/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      serialization_library = "org.openx.data.jsonserde.JsonSerDe"
    }

    columns {
      name = "eventtype"
      type = "string"
    }
    columns {
      name = "actor"
      type = "struct<login:string,displayName:string,alternateId:string>"
    }
    columns {
      name = "client"
      type = "struct<geographicalContext:struct<country:string,city:string>,ipAddress:string>"
    }
    columns {
      name = "outcome"
      type = "struct<result:string,reason:string>"
    }
    columns {
      name = "target"
      type = "array<struct<login:string,displayName:string,type:string>>"
    }
    columns {
      name = "published"
      type = "string"
    }
    columns {
      name = "uuid"
      type = "string"
    }
  }

  partition_keys {
    name = "source"
    type = "string"
  }
  partition_keys {
    name = "year"
    type = "int"
  }
  partition_keys {
    name = "month"
    type = "int"
  }
  partition_keys {
    name = "day"
    type = "int"
  }
}

# Deduplicated view over okta_siem_logs. Dedup key is uuid; rows with a null
# uuid fall back to a canonical-JSON rendering of `target` plus `published`
# (never a bare CAST of a struct/array to varchar) so they dedupe against
# their own matching rows instead of collapsing into one global null group.
# Tie-break keeps the earliest-delivered copy of each event (ORDER BY
# year, month, day, published ASC) so per-day counts from the view mean
# "events first delivered on this day," not "events active on this day."
# The PARTITION BY key is not the partition columns, so this view scans the
# whole base table on every query, regardless of any year/month/day filter
# a consumer applies against the view -- see WAVE_BUILD_LOG/plan notes.
# depends_on is required: the view's encoded definition references the
# `uuid` column, which must exist on the base table before the view is
# created or Athena can surface the inconsistency as a stale/invalid view
# at query time.
resource "aws_glue_catalog_table" "okta_siem_logs_dedup" {
  name          = "okta_siem_logs_dedup"
  database_name = aws_glue_catalog_database.siem.name
  table_type    = "VIRTUAL_VIEW"

  parameters = {
    presto_view = "true"
  }

  view_original_text = "/* Presto View: eyJvcmlnaW5hbFNxbCI6IlNFTEVDVCBldmVudHR5cGUsIGFjdG9yLCBjbGllbnQsIG91dGNvbWUsIHRhcmdldCwgcHVibGlzaGVkLCB1dWlkLCBzb3VyY2UsIHllYXIsIG1vbnRoLCBkYXlcbkZST00gKFxuU0VMRUNUIGV2ZW50dHlwZSwgYWN0b3IsIGNsaWVudCwgb3V0Y29tZSwgdGFyZ2V0LCBwdWJsaXNoZWQsIHV1aWQsIHNvdXJjZSwgeWVhciwgbW9udGgsIGRheSxcbiAgICBST1dfTlVNQkVSKCkgT1ZFUiAoXG4gICAgICAgIFBBUlRJVElPTiBCWSBDT0FMRVNDRSh1dWlkLCBDT05DQVQoanNvbl9mb3JtYXQoQ0FTVCh0YXJnZXQgQVMgSlNPTikpLCAnfCcsIHB1Ymxpc2hlZCkpXG4gICAgICAgIE9SREVSIEJZIHllYXIgQVNDLCBtb250aCBBU0MsIGRheSBBU0MsIHB1Ymxpc2hlZCBBU0NcbiAgICApIEFTIHJuXG5GUk9NIG9rdGFfc2llbV9kYi5va3RhX3NpZW1fbG9nc1xuKVxuV0hFUkUgcm4gPSAxIiwiY2F0YWxvZyI6ImF3c2RhdGFjYXRhbG9nIiwic2NoZW1hIjoib2t0YV9zaWVtX2RiIiwiY29sdW1ucyI6W3sibmFtZSI6ImV2ZW50dHlwZSIsInR5cGUiOiJ2YXJjaGFyIn0seyJuYW1lIjoiYWN0b3IiLCJ0eXBlIjoicm93KGxvZ2luIHZhcmNoYXIsIGRpc3BsYXlOYW1lIHZhcmNoYXIsIGFsdGVybmF0ZUlkIHZhcmNoYXIpIn0seyJuYW1lIjoiY2xpZW50IiwidHlwZSI6InJvdyhnZW9ncmFwaGljYWxDb250ZXh0IHJvdyhjb3VudHJ5IHZhcmNoYXIsIGNpdHkgdmFyY2hhciksIGlwQWRkcmVzcyB2YXJjaGFyKSJ9LHsibmFtZSI6Im91dGNvbWUiLCJ0eXBlIjoicm93KHJlc3VsdCB2YXJjaGFyLCByZWFzb24gdmFyY2hhcikifSx7Im5hbWUiOiJ0YXJnZXQiLCJ0eXBlIjoiYXJyYXkocm93KGxvZ2luIHZhcmNoYXIsIGRpc3BsYXlOYW1lIHZhcmNoYXIsIHR5cGUgdmFyY2hhcikpIn0seyJuYW1lIjoicHVibGlzaGVkIiwidHlwZSI6InZhcmNoYXIifSx7Im5hbWUiOiJ1dWlkIiwidHlwZSI6InZhcmNoYXIifSx7Im5hbWUiOiJzb3VyY2UiLCJ0eXBlIjoidmFyY2hhciJ9LHsibmFtZSI6InllYXIiLCJ0eXBlIjoiaW50ZWdlciJ9LHsibmFtZSI6Im1vbnRoIiwidHlwZSI6ImludGVnZXIifSx7Im5hbWUiOiJkYXkiLCJ0eXBlIjoiaW50ZWdlciJ9XX0= */"
  view_expanded_text = "/* Presto View */"

  storage_descriptor {
    ser_de_info {
      name                  = "-"
      serialization_library = "-"
    }

    columns {
      name = "eventtype"
      type = "string"
    }
    columns {
      name = "actor"
      type = "struct<login:string,displayName:string,alternateId:string>"
    }
    columns {
      name = "client"
      type = "struct<geographicalContext:struct<country:string,city:string>,ipAddress:string>"
    }
    columns {
      name = "outcome"
      type = "struct<result:string,reason:string>"
    }
    columns {
      name = "target"
      type = "array<struct<login:string,displayName:string,type:string>>"
    }
    columns {
      name = "published"
      type = "string"
    }
    columns {
      name = "uuid"
      type = "string"
    }
    columns {
      name = "source"
      type = "string"
    }
    columns {
      name = "year"
      type = "int"
    }
    columns {
      name = "month"
      type = "int"
    }
    columns {
      name = "day"
      type = "int"
    }
  }

  depends_on = [aws_glue_catalog_table.okta_siem_logs]
}


# ─────────────────────────────────────────────────────────────────────────────
# 9. ATHENA WORKGROUP
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_athena_workgroup" "siem" {
  name = "okta-siem-workgroup"

  configuration {
    result_configuration {
      output_location = "s3://${aws_s3_bucket.athena_results.bucket}/results/"
    }
  }
}


# ─────────────────────────────────────────────────────────────────────────────
# 10. SNS — Alert Topic + Email Subscription
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_sns_topic" "siem_alerts" {
  name = "okta-siem-alerts"
}

resource "aws_sns_topic_subscription" "email_alert" {
  topic_arn = aws_sns_topic.siem_alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}


# ─────────────────────────────────────────────────────────────────────────────
# 11. EC2 — Security Group, Instance, SSM Parameter
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_security_group" "okta_poller" {
  name        = "okta-siem-poller-sg"
  description = "Okta SIEM poller - SSH inbound from admin IP only; HTTPS outbound only"
  vpc_id      = data.aws_vpc.target.id

  # SSH — restricted to your IP only (set allowed_ssh_cidr in tfvars)
  ingress {
    description = "SSH from admin CIDR"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.allowed_ssh_cidr]
  }

  # HTTPS outbound — required for Okta API + all AWS service endpoints
  egress {
    description = "HTTPS to Okta and AWS endpoints"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # DNS — required for endpoint name resolution
  egress {
    description = "DNS UDP"
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_instance" "okta_poller" {
  ami                    = var.ami_id
  instance_type          = var.instance_type
  key_name               = var.key_name
  subnet_id              = var.subnet_id != "" ? var.subnet_id : data.aws_subnets.target.ids[0]
  vpc_security_group_ids = [aws_security_group.okta_poller.id]
  iam_instance_profile   = aws_iam_instance_profile.okta_poller.name

  # Minimal bootstrap only — Ansible owns full configuration.
  # dnf install covers the Python stack the poller needs at runtime.
  user_data = <<-USERDATA
    #!/bin/bash
    set -euo pipefail
    dnf install -y python3 python3-pip
    pip3 install boto3 requests tenacity
    mkdir -p /opt/okta-poller
    chown -R ec2-user:ec2-user /opt/okta-poller
  USERDATA

  # IMDSv2 enforced — prevents SSRF attacks from reaching instance metadata
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  # Lifecycle Rule Addition
  lifecycle {
    ignore_changes = [key_name]
  }

  # Cost-audit tagging pass (2026-09-04). AutoShutdown=false, not true —
  # this is the continuous okta-siem log poller; a nightly/weekend
  # scheduled stop (Step 5's auto-shutdown module) would create real gaps
  # in log ingestion, so it's explicitly excluded from that automation.
  tags = {
    Environment  = "dev"
    AutoShutdown = "false"
  }



  root_block_device {
    volume_size           = 20
    volume_type           = "gp3"
    encrypted             = true
    delete_on_termination = true
  }

  # Explicit dependency: ensure the instance profile is fully attached
  # before the instance boots, avoiding a race condition where user_data
  # runs before the IAM role is functional.
  depends_on = [aws_iam_instance_profile.okta_poller]
}

# SSM Parameter — lets the Python poller read okta_domain at runtime
# without baking it into the script or Ansible vars.
resource "aws_ssm_parameter" "okta_domain" {
  name  = "/okta-siem/okta_domain"
  type  = "String"
  value = var.okta_domain
}


# ─────────────────────────────────────────────────────────────────────────────
# 12. CLOUDWATCH ALARM — Heartbeat Silence Detection
# ─────────────────────────────────────────────────────────────────────────────

# Metric filter: every log event written to /okta/siem increments PollerHeartbeat.
# A healthy poller produces events every run cycle.
# Zero events for N consecutive minutes means the poller is silent.
resource "aws_cloudwatch_log_metric_filter" "poller_heartbeat" {
  name           = "okta-poller-heartbeat"
  log_group_name = aws_cloudwatch_log_group.okta_siem.name
  pattern        = "" # match all log events

  metric_transformation {
    name      = "PollerHeartbeat"
    namespace = "OktaSIEM"
    value     = "1"
    unit      = "Count"
  }
}

resource "aws_cloudwatch_metric_alarm" "poller_silence" {
  alarm_name          = "okta-poller-silence"
  alarm_description   = "Okta SIEM poller has not written logs in ${var.poller_silence_threshold_minutes} minutes."
  namespace           = "OktaSIEM"
  metric_name         = "PollerHeartbeat"
  statistic           = "Sum"
  period              = 60 # evaluate every 1 minute
  evaluation_periods  = var.poller_silence_threshold_minutes
  threshold           = 0
  comparison_operator = "LessThanOrEqualToThreshold"

  # treat_missing_data = "breaching" means silence == alarm, not OK.
  # This is intentional — a missing metric is a failed poller.
  treat_missing_data = "breaching"

  alarm_actions = [aws_sns_topic.siem_alerts.arn]
  ok_actions    = [aws_sns_topic.siem_alerts.arn]
}

# ─────────────────────────────────────────────────────────────────────────────
# 13. S3 BUCKET POLICY — Firehose + CloudTrail + Org Member Access
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_s3_bucket_policy" "org_siem_logs" {
  bucket = aws_s3_bucket.org_siem_logs.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowFirehosePutObject"
        Effect    = "Allow"
        Principal = { Service = "firehose.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.org_siem_logs.arn}/*"
      },
      {
        Sid       = "AllowCloudTrailWrite"
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = ["s3:GetBucketAcl", "s3:PutObject"]
        Resource = [
          aws_s3_bucket.org_siem_logs.arn,
          "${aws_s3_bucket.org_siem_logs.arn}/*"
        ]
      }

    ]
  })
}


# ─────────────────────────────────────────────────────────────────────────────
# 14. CLOUDTRAIL — Org-Level Trail with Insights
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_cloudtrail" "org_trail" {
  name                          = "org-siem-trail"
  s3_bucket_name                = aws_s3_bucket.org_siem_logs.id
  s3_key_prefix                 = "source=cloudtrail"
  is_organization_trail         = false
  is_multi_region_trail         = true
  include_global_service_events = true
  enable_log_file_validation    = true

  insight_selector {
    insight_type = "ApiCallRateInsight"
  }

  depends_on = [aws_s3_bucket_policy.org_siem_logs]

  tags = { Project = "org-siem" }
}


# ─────────────────────────────────────────────────────────────────────────────
# 15. S3 LIFECYCLE — Glacier IR at 90 days, 7-year expiry
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_s3_bucket_lifecycle_configuration" "org_siem_logs" {
  bucket = aws_s3_bucket.org_siem_logs.id

  rule {
    id     = "siem-log-lifecycle"
    status = "Enabled"

    filter { prefix = "" }

    transition {
      days          = 90
      storage_class = "GLACIER_IR"
    }

    expiration {
      days = 2555
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "athena_results" {
  bucket = aws_s3_bucket.athena_results.id

  rule {
    id     = "athena-scratch-results-expiry"
    status = "Enabled"

    filter { prefix = "" }

    expiration {
      days = 30
    }
  }
}

# Terraform state bucket lifecycle (cost audit, 2026-09-04) — this project's
# own backend.tf/backend.hcl bucket, a bootstrap resource that predates this
# state. The bucket name is fully deterministic from the account ID (this
# project's own naming convention), so it's built as a plain string rather
# than looked up via a data source -- the lookup required s3:ListBucket
# without a prefix, which the plan role's scoped grant does not allow.
# Versioning is confirmed Enabled (live-checked), so this only expires OLD
# noncurrent versions after 90 days — the current/live state object is
# never touched.
resource "aws_s3_bucket_lifecycle_configuration" "tfstate" {
  bucket = "okta-siem-terraform-state-${data.aws_caller_identity.current.account_id}"

  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"

    filter { prefix = "" }

    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }
}

# ─────────────────────────────────────────────────────────────────────────────
# 16. IAM — Lambda Execution Role
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_iam_role" "siem_responder" {
  name = "okta-siem-responder-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "siem_responder" {
  name = "okta-siem-responder-policy"
  role = aws_iam_role.siem_responder.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "BedrockInvoke"
        Effect   = "Allow"
        Action   = ["bedrock:InvokeModel"]
        Resource = "*"
      },
      {
        Sid      = "SNSPublish"
        Effect   = "Allow"
        Action   = ["sns:Publish"]
        Resource = aws_sns_topic.siem_alerts.arn
      },
      {
        Sid    = "CloudWatchLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "arn:aws:logs:*:*:*"
      }
    ]
  })
}


# ─────────────────────────────────────────────────────────────────────────────
# 17. LAMBDA — SIEM Responder Function
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_lambda_function" "siem_responder" {
  function_name    = "okta-siem-responder"
  role             = aws_iam_role.siem_responder.arn
  handler          = "lambda_function.lambda_handler"
  runtime          = "python3.12"
  filename         = "${path.module}/lambda/siem-responder/siem-responder.zip"
  source_code_hash = filebase64sha256("${path.module}/lambda/siem-responder/siem-responder.zip")
  timeout          = 30

  environment {
    variables = {
      BEDROCK_MODEL_ID = var.bedrock_model_id
      SNS_TOPIC_ARN    = aws_sns_topic.siem_alerts.arn
      SIEM_AWS_REGION  = var.aws_region
    }
  }

  depends_on = [aws_iam_role_policy.siem_responder]
}


# ─────────────────────────────────────────────────────────────────────────────
# 18. EVENTBRIDGE — Rule + Lambda Target
# ─────────────────────────────────────────────────────────────────────────────

resource "aws_cloudwatch_event_rule" "okta_failed_logins" {
  name        = "okta-failed-logins"
  description = "Trigger Lambda on Okta failed login events"

  event_pattern = jsonencode({
    source      = ["aws.partner/okta.com"]
    detail-type = ["Okta Event"]
    detail = {
      eventType = ["user.session.start"]
      outcome = {
        result = ["FAILURE"]
      }
    }
  })
}

resource "aws_cloudwatch_event_target" "siem_responder" {
  rule      = aws_cloudwatch_event_rule.okta_failed_logins.name
  target_id = "siem-responder-lambda"
  arn       = aws_lambda_function.siem_responder.arn
}

resource "aws_lambda_permission" "eventbridge" {
  statement_id  = "AllowEventBridgeInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.siem_responder.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.okta_failed_logins.arn
}
