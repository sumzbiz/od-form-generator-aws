variable "project_name" {
  description = "Name used for every resource (lowercase letters, digits and hyphens)."
  type        = string
  default     = "od-form-generator"

  validation {
    condition     = can(regex("^[a-z0-9-]{3,30}$", var.project_name))
    error_message = "Use 3-30 lowercase letters, digits or hyphens."
  }
}

variable "aws_region" {
  description = "Region for the S3 bucket and the Cognito user pool. ap-south-1 is Mumbai."
  type        = string
  default     = "ap-south-1"
}

variable "users" {
  description = "Email addresses allowed to sign in. Each gets an email from Cognito with a temporary password."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for u in var.users : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", u))])
    error_message = "Every entry in users must be an email address."
  }
}

variable "session_hours" {
  description = "How long a sign-in lasts before the user has to sign in again (1-24 hours)."
  type        = number
  default     = 12

  validation {
    condition     = var.session_hours >= 1 && var.session_hours <= 24
    error_message = "session_hours must be between 1 and 24."
  }
}

variable "price_class" {
  description = "CloudFront edge locations to use. PriceClass_200 includes India; PriceClass_100 is North America and Europe only."
  type        = string
  default     = "PriceClass_200"
}
