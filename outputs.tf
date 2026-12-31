output "role_arn" {
  description = "ARN of the deployer IAM role (use as role-to-assume)."
  value       = aws_iam_role.role.arn
}

output "user_name" {
  description = "Name of the deployer IAM user, or null when create_iam_user is false."
  value       = one(aws_iam_user.user[*].name)
}
