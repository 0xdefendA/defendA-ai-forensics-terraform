variable "region" {
  description = "AWS region of the AMI and the evidence bucket."
  type        = string
}

variable "ami_id" {
  description = "ID of the defendA SIFT Plus AMI in the region."
  type        = string
}

variable "evidence_bucket" {
  description = "Name for the evidence bucket. Bucket names are global, so include something unique to your organization."
  type        = string
}
