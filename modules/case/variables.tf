variable "case_name" {
  description = "Case name. Used for the case directory, S3 prefixes and resource names."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_-]{0,47}$", var.case_name))
    error_message = "Use 1 to 48 letters, digits, underscores or hyphens, starting with a letter or digit."
  }
}

variable "workstation" {
  description = "The workstation module's `workstation` output."
  type = object({
    instance_id       = string
    availability_zone = string
    role_name         = string
    analyst_user      = string
  })
}

variable "device_name" {
  description = "EC2 device name for the case volume. Give each case on a workstation a different one."
  type        = string

  validation {
    condition     = can(regex("^/dev/sd[f-p]$", var.device_name))
    error_message = "Use /dev/sdf to /dev/sdp."
  }
}

variable "volume_size_gb" {
  description = "Size of the case volume in GiB. Allow room for the evidence plus extracted and parsed data, often two to three times the evidence size."
  type        = number
}

variable "volume_iops" {
  description = "Provisioned IOPS for the gp3 case volume. Leave null for the gp3 baseline."
  type        = number
  default     = null
}

variable "volume_throughput" {
  description = "Provisioned throughput in MiB/s for the gp3 case volume. Leave null for the gp3 baseline."
  type        = number
  default     = null
}

variable "volume_kms_key_arn" {
  description = "KMS key for the case volume. Leave null to use the AWS managed EBS key."
  type        = string
  default     = null
}

variable "final_snapshot" {
  description = "Snapshot the case volume when the case is destroyed."
  type        = bool
  default     = true
}

variable "bucket_name" {
  description = "S3 bucket that holds the evidence. Created when create_bucket is true, otherwise it must exist."
  type        = string
}

variable "create_bucket" {
  description = "Create the evidence bucket with versioning, encryption and public access blocked."
  type        = bool
  default     = false
}

variable "object_lock_enabled" {
  description = "Enable S3 Object Lock on a created bucket. It can only be set when the bucket is created."
  type        = bool
  default     = false
}

variable "bucket_kms_key_arn" {
  description = "KMS key that encrypts the evidence objects. Leave null when the bucket uses SSE-S3."
  type        = string
  default     = null
}

variable "evidence_prefix" {
  description = "S3 prefix of the evidence. Defaults to <case_name>/evidence/."
  type        = string
  default     = null
}

variable "reports_prefix" {
  description = "S3 prefix the workstation may write reports and exports to. Defaults to <case_name>/reports/."
  type        = string
  default     = null
}

variable "intake_mode" {
  description = "copy: copy the evidence onto the case volume. mount: mount the evidence prefix read-only with Mountpoint for Amazon S3, for evidence too large to copy."
  type        = string
  default     = "copy"

  validation {
    condition     = contains(["copy", "mount"], var.intake_mode)
    error_message = "Use copy or mount."
  }
}

variable "hash_evidence" {
  description = "Write SHA-256 hashes of the evidence to docs/evidence_hashes.txt at intake. In mount mode this reads every object once from S3."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Tags added to every resource."
  type        = map(string)
  default     = {}
}
