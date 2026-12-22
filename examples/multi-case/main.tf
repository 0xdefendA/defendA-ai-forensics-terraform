terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0"
    }
  }
}

provider "aws" {
  region = var.region
}

module "evidence_bucket" {
  source = "../../modules/evidence-bucket"
  count  = var.create_bucket ? 1 : 0

  bucket_name         = var.evidence_bucket
  object_lock_enabled = var.object_lock_enabled
}

module "workstation" {
  source = "../../modules/workstation"

  name           = var.workstation_name
  ami_id         = var.ami_id
  instance_type  = var.instance_type
  analyst_user   = var.analyst_user
  enable_bedrock = var.enable_bedrock
  apparmor_mode  = var.apparmor_mode
}

# One case per entry in var.cases. Add an entry to open a case, remove it to
# close the case: the volume is snapshotted, then detached and deleted. A
# protected case must have protect_volume = false applied first.
module "case" {
  source   = "../../modules/case"
  for_each = var.cases

  case_name      = each.key
  workstation    = module.workstation.workstation
  device_name    = each.value.device_name
  volume_size_gb = each.value.volume_size_gb
  final_snapshot = each.value.final_snapshot
  protect_volume = each.value.protect_volume

  bucket_name     = var.create_bucket ? module.evidence_bucket[0].bucket_name : var.evidence_bucket
  evidence_prefix = each.value.evidence_prefix
  intake_mode     = each.value.intake_mode
  hash_evidence   = each.value.hash_evidence
}
