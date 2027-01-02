variable "bucket_name" {
  description = "The name of an existing S3 bucket to deploy into. The module does not create the bucket."
  type        = string
}

variable "deployer_name" {
  description = "The name for this deployer"
  type        = string
}

variable "create_iam_user" {
  description = "Create the IAM user that can assume the deployer role (for access-key based CI). Set to false once you deploy with GitHub OIDC."
  type        = bool
  default     = true
}

variable "trust_account_root" {
  description = "Allow the account root (i.e. IAM principals in this account granted sts:AssumeRole by their own policies) to assume the deployer role."
  type        = bool
  default     = true
}

variable "github_oidc_provider_arn" {
  description = "ARN of the account's existing GitHub Actions OIDC provider (token.actions.githubusercontent.com). The module does not create it. Required when github_subjects is set."
  type        = string
  default     = null
}

variable "github_subjects" {
  description = "GitHub OIDC subject claims allowed to assume the deployer role, e.g. [\"repo:my-org/my-repo:environment:production\"]. Wildcards (StringLike) are allowed, but not a bare \"*\". Empty disables GitHub OIDC trust."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for s in var.github_subjects : trimspace(s) != "*" && trimspace(s) != ""])
    error_message = "github_subjects must not contain an empty string or a bare \"*\"; scope each subject to a repository, e.g. \"repo:my-org/my-repo:environment:production\"."
  }
}

variable "cloudfront_distribution_arns" {
  description = "Optional CloudFront distribution ARNs the deployer role may create invalidations for. Empty grants no CloudFront access."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for a in var.cloudfront_distribution_arns : can(regex("^arn:[^:]+:cloudfront::[0-9]{12}:distribution/[A-Za-z0-9]+$", a))])
    error_message = "Each cloudfront_distribution_arns entry must be a distribution ARN, e.g. \"arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE\"."
  }
}
