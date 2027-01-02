data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

locals {
  partition = data.aws_partition.current.partition

  # AWS principals allowed to assume the role. With the defaults this is the
  # same [account root, deployer user] pair as v0.1.0.
  aws_trust_principals = concat(
    var.trust_account_root ? ["arn:${local.partition}:iam::${data.aws_caller_identity.current.account_id}:root"] : [],
    aws_iam_user.user[*].arn,
  )

  # Both inputs are required; the precondition on the role reports a mismatch.
  github_oidc_enabled = var.github_oidc_provider_arn != null && length(var.github_subjects) > 0
}

# These resources had no `count` in v0.1.0; the moved blocks keep existing
# state in place instead of planning a destroy/create.
moved {
  from = aws_iam_user.user
  to   = aws_iam_user.user[0]
}

moved {
  from = aws_iam_policy.assume_role_policy
  to   = aws_iam_policy.assume_role_policy[0]
}

moved {
  from = aws_iam_user_policy_attachment.attach_assume_role_policy
  to   = aws_iam_user_policy_attachment.attach_assume_role_policy[0]
}

resource "aws_iam_user" "user" {
  count = var.create_iam_user ? 1 : 0

  name = "deployer-user-${var.deployer_name}"
}

resource "aws_iam_role" "role" {
  name = "deployer-role-${var.deployer_name}"

  assume_role_policy = data.aws_iam_policy_document.role_policy.json

  lifecycle {
    precondition {
      condition     = (var.github_oidc_provider_arn == null) == (length(var.github_subjects) == 0)
      error_message = "Set github_oidc_provider_arn and github_subjects together: both or neither."
    }
    precondition {
      condition     = length(local.aws_trust_principals) > 0 || local.github_oidc_enabled
      error_message = "The deployer role would trust nobody: keep create_iam_user or trust_account_root true, or set github_oidc_provider_arn and github_subjects."
    }
  }
}

data "aws_iam_policy_document" "role_policy" {
  dynamic "statement" {
    for_each = length(local.aws_trust_principals) > 0 ? [1] : []
    content {
      effect = "Allow"
      actions = [
        "sts:AssumeRole",
        "sts:TagSession"
      ]
      principals {
        type        = "AWS"
        identifiers = local.aws_trust_principals
      }
    }
  }

  dynamic "statement" {
    for_each = local.github_oidc_enabled ? [1] : []
    content {
      sid    = "GitHubOIDC"
      effect = "Allow"
      actions = [
        "sts:AssumeRoleWithWebIdentity",
        "sts:TagSession"
      ]
      principals {
        type        = "Federated"
        identifiers = [var.github_oidc_provider_arn]
      }
      condition {
        test     = "StringEquals"
        variable = "token.actions.githubusercontent.com:aud"
        values   = ["sts.amazonaws.com"]
      }
      condition {
        test     = "StringLike"
        variable = "token.actions.githubusercontent.com:sub"
        values   = var.github_subjects
      }
    }
  }
}

resource "aws_iam_policy" "s3_upload_policy" {
  name        = "S3UploadPolicy-${var.bucket_name}-${var.deployer_name}"
  description = "Policy for uploading files to S3 bucket ${var.bucket_name} for user ${var.deployer_name}"

  policy = <<EOF
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Action": [
                "s3:ListBucket"
            ],
            "Resource": [
                "arn:${local.partition}:s3:::${var.bucket_name}"
            ]
        },
        {
            "Effect": "Allow",
            "Action": [
                "s3:GetObject",
                "s3:PutObject",
                "s3:DeleteObject"
            ],
            "Resource": [
                "arn:${local.partition}:s3:::${var.bucket_name}/*"
            ]
        }
    ]
}
EOF
}

resource "aws_iam_role_policy_attachment" "s3_upload_attachment" {
  policy_arn = aws_iam_policy.s3_upload_policy.arn
  role       = aws_iam_role.role.name
}

# optional: let the role invalidate specific CloudFront distributions

resource "aws_iam_policy" "cloudfront_invalidation_policy" {
  count = length(var.cloudfront_distribution_arns) > 0 ? 1 : 0

  name        = "CloudFrontInvalidationPolicy-${var.deployer_name}"
  description = "Policy allowing CloudFront invalidations for deployer ${var.deployer_name}"

  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Action   = ["cloudfront:CreateInvalidation"],
        Effect   = "Allow",
        Resource = var.cloudfront_distribution_arns,
      },
    ],
  })
}

resource "aws_iam_role_policy_attachment" "cloudfront_invalidation_attachment" {
  count = length(var.cloudfront_distribution_arns) > 0 ? 1 : 0

  policy_arn = aws_iam_policy.cloudfront_invalidation_policy[0].arn
  role       = aws_iam_role.role.name
}

# create the IAM user that can assume-role

resource "aws_iam_policy" "assume_role_policy" {
  count = var.create_iam_user ? 1 : 0

  name        = "AssumeRolePolicyFor${var.deployer_name}"
  description = "Policy allowing assuming the GitHub ECR Uploader IAM role"

  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Action = [
          "sts:AssumeRole",
          "sts:TagSession"
        ],
        Effect   = "Allow",
        Resource = aws_iam_role.role.arn,
      },
    ],
  })
}

resource "aws_iam_user_policy_attachment" "attach_assume_role_policy" {
  count = var.create_iam_user ? 1 : 0

  user       = aws_iam_user.user[0].name
  policy_arn = aws_iam_policy.assume_role_policy[0].arn
}
