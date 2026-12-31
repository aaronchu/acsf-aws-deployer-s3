# `acsf-aws-deployer-s3` Terraform Module

## Purpose

Create IAM resources that allow you to deploy a static website into an existing S3 bucket.

The module creates a deployer IAM role with `s3:ListBucket` on the bucket and `s3:GetObject`, `s3:PutObject` and `s3:DeleteObject` on its objects. Callers reach the role in one or more of these ways:

- **IAM user** (default): an IAM user that may only assume the role. You create its access key outside the module.
- **Account root** (default): IAM principals in the account that their own policies allow to assume the role.
- **GitHub OIDC** (opt-in): GitHub Actions workflows whose OIDC token matches `github_subjects`, with no long-lived keys.

All new behaviour in v0.2.0 is opt-in. With only `bucket_name` and `deployer_name` set, the module renders exactly what v0.1.0 rendered.

## Inputs

| Variable | Type | Default | Example | Description |
| - | - | - | - | - |
| `bucket_name` | `string` | (required) | `my-website-bucket` | The name of an existing S3 bucket to deploy into. The module does not create the bucket. |
| `deployer_name` | `string` | (required) | `mywebsite-deployer` | The name for this deployer. Used in the IAM user, role and policy names. |
| `create_iam_user` | `bool` | `true` | `false` | Create the IAM user `deployer-user-<deployer_name>` that can assume the role. When `false`, the user, its policy and attachment are not created and the user is dropped from the role's trust policy. |
| `trust_account_root` | `bool` | `true` | `false` | Trust the account root (`arn:<partition>:iam::<account>:root`) in the role's trust policy. |
| `github_oidc_provider_arn` | `string` | `null` | `arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com` | ARN of the account's GitHub Actions OIDC provider. The module does not create it (there is one per account). Must be set together with `github_subjects`. |
| `github_subjects` | `list(string)` | `[]` | `["repo:my-org/my-repo:environment:production"]` | GitHub OIDC `sub` claims allowed to assume the role (matched with `StringLike`, so `*` wildcards work inside a subject). A bare `"*"` is rejected. Must be set together with `github_oidc_provider_arn`. |
| `cloudfront_distribution_arns` | `list(string)` | `[]` | `["arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE"]` | CloudFront distributions the role may run `cloudfront:CreateInvalidation` on. When empty, no CloudFront policy is created. |

The role must trust at least one principal: the plan fails if `create_iam_user` and `trust_account_root` are both `false` and GitHub OIDC is not configured.

## Outputs

| Output | Description |
| - | - |
| `role_arn` | ARN of the deployer role. Use it as `role-to-assume` in `aws-actions/configure-aws-credentials`. |
| `user_name` | Name of the deployer IAM user, or `null` when `create_iam_user = false`. |

## Usage

Using the module:

```
module "static_website_deployer" {
  source        = "git::https://github.com/aaronchu/acsf-aws-deployer-s3.git?ref=v0.2.0"
  deployer_name = "github-actions-mydomainname-website"
  bucket_name   = "mydomainname-static-website"

  providers = {
    aws = aws.use1
  }
}
```

With GitHub OIDC and no IAM user:

```
module "static_website_deployer" {
  source        = "git::https://github.com/aaronchu/acsf-aws-deployer-s3.git?ref=v0.2.0"
  deployer_name = "github-actions-mydomainname-website"
  bucket_name   = "mydomainname-static-website"

  github_oidc_provider_arn = aws_iam_openid_connect_provider.github.arn
  github_subjects          = ["repo:my-org/mydomainname-website:environment:production"]
  create_iam_user          = false

  cloudfront_distribution_arns = [aws_cloudfront_distribution.website.arn]

  providers = {
    aws = aws.use1
  }
}
```

To create a provider in `us-east-1`:

```
provider "aws" {
  alias               = "use1"
  region              = "us-east-1"
  allowed_account_ids = ["YOUR_ACCOUNT_ID"]
  assume_role {
    role_arn     = "arn:aws:iam::YOUR_ACCOUNT_ID:role/YOUR_TERRAFORM_ROLE"
    session_name = "Terraform"
    duration     = "1h"
  }
}
```

## Migrating to GitHub OIDC

Moving an existing deployer from IAM user access keys to GitHub OIDC, without downtime:

1. **Create the GitHub OIDC provider once per AWS account** (outside this module; skip if the account already has one):

   ```
   resource "aws_iam_openid_connect_provider" "github" {
     url            = "https://token.actions.githubusercontent.com"
     client_id_list = ["sts.amazonaws.com"]
   }
   ```

   (Older `hashicorp/aws` 5.x releases also require `thumbprint_list`; AWS no longer uses it for this provider.)

2. **Trust the workflow.** Set the provider ARN and subjects on the module and apply. The IAM user keeps working alongside OIDC:

   ```
   github_oidc_provider_arn = aws_iam_openid_connect_provider.github.arn
   github_subjects          = ["repo:aaronchu/website-aaronchu:environment:production"]
   ```

   The subject must match the token GitHub issues: `repo:<owner>/<repo>:environment:<name>` for jobs with an `environment`, or `repo:<owner>/<repo>:ref:refs/heads/<branch>` for jobs without one.

3. **Update the workflow.** Grant the job an ID token and drop the key inputs:

   ```
   permissions:
     id-token: write
     contents: read

   steps:
     - uses: aws-actions/configure-aws-credentials@v4
       with:
         role-to-assume: arn:aws:iam::YOUR_ACCOUNT_ID:role/deployer-role-YOUR_DEPLOYER_NAME
         aws-region: us-east-1
         # aws-access-key-id / aws-secret-access-key removed
   ```

4. **Confirm a deploy** succeeds through OIDC.
5. **Remove the IAM user:** set `create_iam_user = false` and apply. This deletes the user and drops it from the role's trust policy. Delete any access key on the user first (or destroy the `aws_iam_access_key` resource if you manage it in Terraform), or IAM refuses to delete the user.
6. **Clean up secrets:** delete the old access key (if not already deleted) and remove the `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` secrets from the GitHub repository.

Optionally, set `trust_account_root = false` as well if nothing else in the account needs to assume the deployer role.

## Upgrading from v0.1.0

No input changes are needed. On the first plan after upgrading, Terraform reports that the IAM user, its assume-role policy and that policy's attachment moved to `[0]` addresses (via `moved` blocks in the module), with `0 to add, 0 to change, 0 to destroy`. After one apply, plans report no changes.

## Requirements

| Name | Version |
|------|---------|
| terraform | >= 1.5.7 |
| aws | ~> 5.0 |

## Providers

`aws` (see requirements)

## Notes

1. Intended for hobbyist use only.
2. When `create_iam_user = true`, you need to create the AWS IAM key and secret separately, managed outside of this module. Prefer GitHub OIDC (see above) where possible.
3. Built with `terraform` version `1.5.x` and intent to move to [`opentofu`](https://opentofu.org/) eventually.
