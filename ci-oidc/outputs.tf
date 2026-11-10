# ============================================================
# outputs.tf
# Role NAMES only — never the ARN (which embeds the account ID).
# Workflows should reference the role by name and construct the
# assume-role input from a repo variable they set once, not from
# a printed ARN.
# ============================================================

output "plan_role_name" {
  description = "Name of the read-only plan role CI assumes for plan-only runs."
  value       = aws_iam_role.plan.name
}

output "apply_role_name" {
  description = "Name of the apply role CI assumes only on deploy.yml's gated apply job."
  value       = aws_iam_role.apply.name
}
