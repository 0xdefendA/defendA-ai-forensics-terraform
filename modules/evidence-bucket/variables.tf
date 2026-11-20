variable "bucket_name" {
  description = "Name of the evidence bucket. Bucket names are global, so include something unique to your organization."
  type        = string
}

variable "object_lock_enabled" {
  description = "Enable S3 Object Lock. It can only be set when the bucket is created."
  type        = bool
  default     = false
}

variable "kms_key_arn" {
  description = "KMS key for default encryption. Leave null to use SSE-S3."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags added to every resource."
  type        = map(string)
  default     = {}
}
