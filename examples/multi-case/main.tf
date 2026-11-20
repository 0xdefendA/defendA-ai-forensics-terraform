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

module "workstation" {
  source = "../../modules/workstation"

  name           = "dfai-workstation"
  ami_id         = var.ami_id
  instance_type  = "r7i.2xlarge"
  enable_bedrock = false
}

# One module block per case. Add a block to open a case, remove it to
# close the case: the volume is snapshotted, then detached and deleted.

module "case_acme_bec" {
  source = "../../modules/case"

  case_name      = "acme-bec"
  workstation    = module.workstation.workstation
  device_name    = "/dev/sdf"
  volume_size_gb = 200

  bucket_name   = var.evidence_bucket
  create_bucket = true
}

module "case_laptop_0042" {
  source = "../../modules/case"

  case_name      = "laptop-0042"
  workstation    = module.workstation.workstation
  device_name    = "/dev/sdg"
  volume_size_gb = 500

  # Shares the bucket created by the first case, under its own prefix
  bucket_name = var.evidence_bucket
  intake_mode = "copy"

  depends_on = [module.case_acme_bec]
}
