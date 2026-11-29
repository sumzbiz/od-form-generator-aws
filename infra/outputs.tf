output "site_url" {
  description = "Open this to use the OD Form Generator."
  value       = "https://${aws_cloudfront_distribution.site.domain_name}"
}

output "distribution_id" {
  description = "Needed to refresh the CloudFront cache after changing the site."
  value       = aws_cloudfront_distribution.site.id
}

output "bucket_name" {
  value = aws_s3_bucket.site.bucket
}

output "user_pool_id" {
  description = "Cognito user pool, for adding users in the AWS Console."
  value       = aws_cognito_user_pool.users.id
}

output "sign_in_domain" {
  value = "https://${aws_cognito_user_pool_domain.users.domain}.auth.${var.aws_region}.amazoncognito.com"
}
