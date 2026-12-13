variable "name" {
  description = "Name for the workstation and its IAM role, security group and tags."
  type        = string
  default     = "dfai-workstation"

  validation {
    condition     = can(regex("^[A-Za-z0-9-]{1,40}$", var.name))
    error_message = "Use 1 to 40 letters, digits or hyphens."
  }
}

variable "ami_id" {
  description = "ID of the defendA AI Forensics AMI in the current region."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type. Memory analysis and DuckDB queries benefit from RAM, so the default is memory optimized."
  type        = string
  default     = "r7i.2xlarge"
}

variable "subnet_id" {
  description = "Subnet to launch into. Leave null to use a subnet of the default VPC."
  type        = string
  default     = null
}

variable "root_volume_size_gb" {
  description = "Size of the root volume in GiB. Case data goes on separate per-case volumes."
  type        = number
  default     = 100
}

variable "kms_key_arn" {
  description = "KMS key for the root volume. Leave null to use the AWS managed EBS key."
  type        = string
  default     = null
}

variable "egress_cidr_blocks" {
  description = "Destinations the workstation may reach. The default allows any LLM provider, package mirror and fetch target. Narrow it, or route through a proxy, for restricted cases."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "enable_bedrock" {
  description = "Allow the instance role to invoke Amazon Bedrock models. Other LLM providers need no IAM permissions."
  type        = bool
  default     = false
}

variable "analyst_user" {
  description = "Local account that owns /srv/dfai and the case directories."
  type        = string
  default     = "ubuntu"
}

variable "tags" {
  description = "Tags added to every resource."
  type        = map(string)
  default     = {}
}

variable "session_idle_timeout_minutes" {
  description = "Minutes without input before Session Manager ends a shell session, from 1 to 60. Run long dfai sessions inside tmux to keep them running after a disconnect."
  type        = number
  default     = 60

  validation {
    condition     = var.session_idle_timeout_minutes >= 1 && var.session_idle_timeout_minutes <= 60
    error_message = "Use 1 to 60 minutes."
  }
}

variable "apparmor_mode" {
  description = "How AppArmor treats forensic tools. case-dir (default): profiled tools such as tshark may read and write under /srv/dfai and stay confined elsewhere. complain: profiles log denials without blocking. disabled: AppArmor is turned off, which removes a layer of protection against tools exploited by hostile evidence."
  type        = string
  default     = "case-dir"

  validation {
    condition     = contains(["case-dir", "complain", "disabled"], var.apparmor_mode)
    error_message = "Use case-dir, complain or disabled."
  }
}

variable "session_theme" {
  description = "Terminal background for dfai in Session Manager shells, dark or light. dfai otherwise queries the terminal, and over Session Manager the late reply can appear as stray characters."
  type        = string
  default     = "dark"

  validation {
    condition     = contains(["dark", "light"], var.session_theme)
    error_message = "Use dark or light."
  }
}
