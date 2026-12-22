variable "region" {
  description = "AWS region of the AMI and the evidence bucket."
  type        = string
}

variable "ami_id" {
  description = "ID of the defendA AI Forensics AMI in the region."
  type        = string
}

variable "workstation_name" {
  description = "Name for the workstation and its IAM role."
  type        = string
  default     = "dfai-workstation"
}

variable "instance_type" {
  description = "EC2 instance type for the workstation."
  type        = string
  default     = "r7i.2xlarge"
}

variable "analyst_user" {
  description = "Local account that owns the case directories."
  type        = string
  default     = "ubuntu"
}

variable "enable_bedrock" {
  description = "Allow the workstation to invoke Amazon Bedrock models."
  type        = bool
  default     = false
}

variable "apparmor_mode" {
  description = "AppArmor mode for the workstation: case-dir (default), complain or disabled. See the README."
  type        = string
  default     = "case-dir"
}

variable "evidence_bucket" {
  description = "Evidence bucket name. Bucket names are global, so include something unique to your organization."
  type        = string
}

variable "create_bucket" {
  description = "Create the evidence bucket. Set to false to use a bucket that already exists."
  type        = bool
  default     = true
}

variable "object_lock_enabled" {
  description = "Enable S3 Object Lock on a created bucket."
  type        = bool
  default     = false
}

variable "cases" {
  description = <<-EOT
    Open cases, keyed by case name. For each case:
    - device_name: EC2 device for the case volume, /dev/sdf to /dev/sdp, different for each case. Keep it unchanged while the case is open.
    - volume_size_gb: case volume size. Allow two to three times the evidence size for extracted data.
    - evidence_prefix: S3 prefix of the evidence. Defaults to <case>/evidence/.
    - intake_mode: copy (default) or mount.
    - hash_evidence: write SHA-256 hashes at intake (default true).
    - final_snapshot: snapshot the volume when the case is closed (default true).
    - protect_volume: refuse to destroy or replace the volume (default true). Set it to false and apply before closing the case.
  EOT
  type = map(object({
    device_name     = string
    volume_size_gb  = number
    evidence_prefix = optional(string)
    intake_mode     = optional(string, "copy")
    hash_evidence   = optional(bool, true)
    final_snapshot  = optional(bool, true)
    protect_volume  = optional(bool, true)
  }))
  default = {}

  validation {
    condition     = alltrue([for name in keys(var.cases) : can(regex("^[A-Za-z0-9][A-Za-z0-9_-]{0,47}$", name))])
    error_message = "Case names use 1 to 48 letters, digits, underscores or hyphens, starting with a letter or digit."
  }

  validation {
    condition     = length(distinct([for c in values(var.cases) : c.device_name])) == length(var.cases)
    error_message = "Give each case a different device_name."
  }
}
