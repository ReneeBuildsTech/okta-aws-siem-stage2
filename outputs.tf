# ============================================================
# outputs.tf
# Values printed after `terraform apply`.
# ec2_public_ip is the primary value — goes into ansible/inventory.ini.
# ============================================================

output "ec2_public_ip" {
  description = "Public IP of the poller EC2 instance — add to ansible/inventory.ini"
  value       = aws_instance.okta_poller.public_ip
}

output "ec2_instance_id" {
  description = "EC2 instance ID — use for `aws ec2 describe-instances` or SSM Session Manager"
  value       = aws_instance.okta_poller.id
}

output "security_group_id" {
  description = "Poller security group ID"
  value       = aws_security_group.okta_poller.id
}

output "s3_data_lake_bucket" {
  description = "S3 data lake bucket name (Firehose delivery target)"
  value       = aws_s3_bucket.org_siem_logs.bucket
}

output "s3_athena_results_bucket" {
  description = "S3 Athena query results bucket name"
  value       = aws_s3_bucket.athena_results.bucket
}

output "firehose_stream_name" {
  description = "Kinesis Firehose delivery stream name"
  value       = aws_kinesis_firehose_delivery_stream.okta_siem.name
}

output "cloudwatch_log_group" {
  description = "CloudWatch log group receiving Okta events"
  value       = aws_cloudwatch_log_group.okta_siem.name
}

output "dynamodb_cursor_table" {
  description = "DynamoDB table name storing the poller cursor"
  value       = aws_dynamodb_table.okta_siem_cursor.name
}

output "sns_topic_arn" {
  description = "SNS alert topic ARN — used by the poller script and CloudWatch alarm"
  value       = aws_sns_topic.siem_alerts.arn
}

output "ssm_okta_domain_param" {
  description = "SSM parameter path — readable by the EC2 instance profile at runtime"
  value       = aws_ssm_parameter.okta_domain.name
}

output "iam_instance_profile_name" {
  description = "EC2 Instance Profile name — reference in Ansible if needed"
  value       = aws_iam_instance_profile.okta_poller.name
}
