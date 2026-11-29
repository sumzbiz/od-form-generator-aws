locals {
  site_dir = "${path.module}/../site"
  suffix   = random_id.suffix.hex

  content_types = {
    html = "text/html; charset=utf-8"
    js   = "application/javascript"
    css  = "text/css"
    json = "application/json"
    png  = "image/png"
    svg  = "image/svg+xml"
    ico  = "image/x-icon"
  }

  auth_parameter_name = "/${var.project_name}/auth-config"
}

resource "random_id" "suffix" {
  byte_length = 4
}

data "aws_caller_identity" "current" {}

# ---------------------------------------------------------------------------
# S3: private bucket holding the website files (only CloudFront can read it)
# ---------------------------------------------------------------------------
resource "aws_s3_bucket" "site" {
  bucket        = "${var.project_name}-site-${local.suffix}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "site" {
  bucket                  = aws_s3_bucket.site.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "site" {
  bucket = aws_s3_bucket.site.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "site" {
  bucket = aws_s3_bucket.site.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_object" "site" {
  for_each = fileset(local.site_dir, "**")

  bucket        = aws_s3_bucket.site.id
  key           = each.value
  source        = "${local.site_dir}/${each.value}"
  etag          = filemd5("${local.site_dir}/${each.value}")
  content_type  = lookup(local.content_types, lower(element(split(".", each.value), length(split(".", each.value)) - 1)), "application/octet-stream")
  cache_control = endswith(each.value, ".html") ? "no-cache" : "public, max-age=86400"
}

data "aws_iam_policy_document" "site_bucket" {
  statement {
    sid       = "AllowCloudFrontRead"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.site.arn}/*"]

    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.site.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "site" {
  bucket     = aws_s3_bucket.site.id
  policy     = data.aws_iam_policy_document.site_bucket.json
  depends_on = [aws_s3_bucket_public_access_block.site]
}

# ---------------------------------------------------------------------------
# Cognito: who may sign in
# ---------------------------------------------------------------------------
resource "aws_cognito_user_pool" "users" {
  name                     = "${var.project_name}-users"
  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]
  deletion_protection      = "INACTIVE"

  admin_create_user_config {
    allow_admin_create_user_only = true # no self sign-up: only people in var.users

    invite_message_template {
      email_subject = "Your OD Form Generator account"
      email_message = "You can now use the OD Form Generator.<br><br>Sign in with: {username}<br>Temporary password: {####}<br><br>You will be asked to choose a new password the first time you sign in."
      sms_message   = "OD Form Generator sign-in: {username}, temporary password {####}"
    }
  }

  password_policy {
    minimum_length                   = 8
    require_lowercase                = true
    require_uppercase                = false
    require_numbers                  = true
    require_symbols                  = false
    temporary_password_validity_days = 7
  }

  account_recovery_setting {
    recovery_mechanism {
      name     = "verified_email"
      priority = 1
    }
  }
}

resource "aws_cognito_user_pool_domain" "users" {
  domain       = "${var.project_name}-${local.suffix}"
  user_pool_id = aws_cognito_user_pool.users.id
}

resource "aws_cognito_user_pool_client" "site" {
  name         = "${var.project_name}-web"
  user_pool_id = aws_cognito_user_pool.users.id

  generate_secret                      = true
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = ["openid", "email"]
  supported_identity_providers         = ["COGNITO"]
  callback_urls                        = ["https://${aws_cloudfront_distribution.site.domain_name}/_auth/callback"]
  logout_urls                          = ["https://${aws_cloudfront_distribution.site.domain_name}/_auth/signed-out"]
  explicit_auth_flows                  = ["ALLOW_USER_SRP_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"]
  prevent_user_existence_errors        = "ENABLED"

  id_token_validity      = var.session_hours
  access_token_validity  = var.session_hours
  refresh_token_validity = 30

  token_validity_units {
    id_token      = "hours"
    access_token  = "hours"
    refresh_token = "days"
  }
}

resource "aws_cognito_user" "allowed" {
  for_each = toset([for u in var.users : lower(trimspace(u))])

  user_pool_id             = aws_cognito_user_pool.users.id
  username                 = each.value
  desired_delivery_mediums = ["EMAIL"]

  attributes = {
    email          = each.value
    email_verified = "true"
  }
}

# Cognito details for the edge function (Lambda@Edge cannot use environment variables).
resource "aws_ssm_parameter" "auth_config" {
  provider = aws.us_east_1
  name     = local.auth_parameter_name
  type     = "SecureString"
  value = jsonencode({
    region       = var.aws_region
    userPoolId   = aws_cognito_user_pool.users.id
    clientId     = aws_cognito_user_pool_client.site.id
    clientSecret = aws_cognito_user_pool_client.site.client_secret
    domain       = "${aws_cognito_user_pool_domain.users.domain}.auth.${var.aws_region}.amazoncognito.com"
  })
}

# ---------------------------------------------------------------------------
# Lambda@Edge: the sign-in gate in front of every request
# ---------------------------------------------------------------------------
data "archive_file" "auth" {
  type        = "zip"
  output_path = "${path.module}/build/auth.zip"

  source {
    filename = "index.js"
    content  = file("${path.module}/lambda/index.js")
  }

  source {
    filename = "settings.json"
    content = jsonencode({
      parameterName   = local.auth_parameter_name
      parameterRegion = "us-east-1"
    })
  }
}

data "aws_iam_policy_document" "edge_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com", "edgelambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "edge_auth" {
  name               = "${var.project_name}-edge-auth"
  assume_role_policy = data.aws_iam_policy_document.edge_assume.json
}

resource "aws_iam_role_policy_attachment" "edge_logs" {
  role       = aws_iam_role.edge_auth.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

data "aws_iam_policy_document" "edge_read_config" {
  statement {
    actions   = ["ssm:GetParameter"]
    resources = ["arn:aws:ssm:us-east-1:${data.aws_caller_identity.current.account_id}:parameter${local.auth_parameter_name}"]
  }

  statement {
    actions   = ["kms:Decrypt"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["ssm.us-east-1.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "edge_read_config" {
  name   = "read-auth-config"
  role   = aws_iam_role.edge_auth.id
  policy = data.aws_iam_policy_document.edge_read_config.json
}

resource "aws_lambda_function" "edge_auth" {
  provider         = aws.us_east_1
  function_name    = "${var.project_name}-edge-auth"
  role             = aws_iam_role.edge_auth.arn
  runtime          = "nodejs20.x"
  handler          = "index.handler"
  filename         = data.archive_file.auth.output_path
  source_code_hash = data.archive_file.auth.output_base64sha256
  publish          = true # CloudFront needs a numbered version
  timeout          = 5
  memory_size      = 128
}

# ---------------------------------------------------------------------------
# CloudFront: HTTPS address for the site
# ---------------------------------------------------------------------------
resource "aws_cloudfront_origin_access_control" "site" {
  name                              = "${var.project_name}-oac-${local.suffix}"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

data "aws_cloudfront_cache_policy" "optimized" {
  name = "Managed-CachingOptimized"
}

resource "aws_cloudfront_distribution" "site" {
  enabled             = true
  comment             = "OD Form Generator"
  default_root_object = "index.html"
  price_class         = var.price_class
  http_version        = "http2and3"

  origin {
    origin_id                = "site-bucket"
    domain_name              = aws_s3_bucket.site.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.site.id
  }

  default_cache_behavior {
    target_origin_id       = "site-bucket"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = data.aws_cloudfront_cache_policy.optimized.id
    compress               = true

    lambda_function_association {
      event_type   = "viewer-request"
      lambda_arn   = aws_lambda_function.edge_auth.qualified_arn
      include_body = false
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }
}
