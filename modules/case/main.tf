data "aws_partition" "current" {}
data "aws_region" "current" {}

locals {
  evidence_prefix = coalesce(var.evidence_prefix, "${var.case_name}/evidence/")
  reports_prefix  = coalesce(var.reports_prefix, "${var.case_name}/reports/")
  case_dir        = "/srv/dfai/cases/${var.case_name}"
  bucket_arn      = "arn:${data.aws_partition.current.partition}:s3:::${var.bucket_name}"
  resource_name   = "dfai-case-${var.case_name}"
  tags            = merge({ "dfai:case" = var.case_name }, var.tags)
}

# Evidence bucket, created only on request

resource "aws_s3_bucket" "evidence" {
  count               = var.create_bucket ? 1 : 0
  bucket              = var.bucket_name
  object_lock_enabled = var.object_lock_enabled
  force_destroy       = false
  tags                = local.tags
}

resource "aws_s3_bucket_ownership_controls" "evidence" {
  count  = var.create_bucket ? 1 : 0
  bucket = aws_s3_bucket.evidence[0].id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "evidence" {
  count                   = var.create_bucket ? 1 : 0
  bucket                  = aws_s3_bucket.evidence[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "evidence" {
  count  = var.create_bucket ? 1 : 0
  bucket = aws_s3_bucket.evidence[0].id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "evidence" {
  count  = var.create_bucket ? 1 : 0
  bucket = aws_s3_bucket.evidence[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = var.bucket_kms_key_arn == null ? "AES256" : "aws:kms"
      kms_master_key_id = var.bucket_kms_key_arn
    }
    bucket_key_enabled = var.bucket_kms_key_arn != null
  }
}

# Access for this case only: read the evidence prefix, write the reports
# prefix

data "aws_iam_policy_document" "case" {
  statement {
    sid       = "ListCasePrefixes"
    actions   = ["s3:ListBucket"]
    resources = [local.bucket_arn]

    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["${local.evidence_prefix}*", "${local.reports_prefix}*"]
    }
  }

  statement {
    sid       = "ReadEvidence"
    actions   = ["s3:GetObject", "s3:GetObjectVersion", "s3:GetObjectAttributes"]
    resources = ["${local.bucket_arn}/${local.evidence_prefix}*"]
  }

  statement {
    sid       = "WriteReports"
    actions   = ["s3:PutObject"]
    resources = ["${local.bucket_arn}/${local.reports_prefix}*"]
  }

  dynamic "statement" {
    for_each = var.bucket_kms_key_arn == null ? [] : [var.bucket_kms_key_arn]

    content {
      sid       = "UseEvidenceKey"
      actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
      resources = [statement.value]
    }
  }
}

resource "aws_iam_role_policy" "case" {
  name   = local.resource_name
  role   = var.workstation.role_name
  policy = data.aws_iam_policy_document.case.json
}

# Case volume

resource "aws_ebs_volume" "case" {
  availability_zone = var.workstation.availability_zone
  size              = var.volume_size_gb
  type              = "gp3"
  iops              = var.volume_iops
  throughput        = var.volume_throughput
  encrypted         = true
  kms_key_id        = var.volume_kms_key_arn
  final_snapshot    = var.final_snapshot
  tags              = merge(local.tags, { Name = local.resource_name })
}

resource "aws_volume_attachment" "case" {
  device_name = var.device_name
  volume_id   = aws_ebs_volume.case.id
  instance_id = var.workstation.instance_id
}

# Setup on the running workstation: format and mount the volume, create the
# case layout, and take in the evidence

locals {
  script_vars = {
    case_name       = var.case_name
    case_dir        = local.case_dir
    analyst_user    = var.workstation.analyst_user
    volume_id       = aws_ebs_volume.case.id
    region          = data.aws_region.current.region
    bucket          = var.bucket_name
    evidence_prefix = local.evidence_prefix
    reports_prefix  = local.reports_prefix
    intake_mode     = var.intake_mode
    hash_evidence   = var.hash_evidence
  }
}

resource "aws_ssm_document" "setup" {
  name          = "${local.resource_name}-setup"
  document_type = "Command"
  tags          = local.tags

  content = jsonencode({
    schemaVersion = "2.2"
    description   = "Mount the volume for case ${var.case_name} and take in its evidence"
    mainSteps = [{
      action = "aws:runShellScript"
      name   = "setup"
      inputs = {
        timeoutSeconds = "86400"
        runCommand     = split("\n", templatefile("${path.module}/setup.sh.tftpl", local.script_vars))
      }
    }]
  })
}

resource "aws_ssm_association" "setup" {
  name             = aws_ssm_document.setup.name
  association_name = "${local.resource_name}-setup"

  targets {
    key    = "InstanceIds"
    values = [var.workstation.instance_id]
  }

  depends_on = [
    aws_volume_attachment.case,
    aws_iam_role_policy.case,
    aws_s3_bucket.evidence,
  ]
}

# Teardown: unmount before the volume is detached

resource "aws_ssm_document" "teardown" {
  name          = "${local.resource_name}-teardown"
  document_type = "Command"
  tags          = local.tags

  content = jsonencode({
    schemaVersion = "2.2"
    description   = "Unmount the volume for case ${var.case_name}"
    mainSteps = [{
      action = "aws:runShellScript"
      name   = "teardown"
      inputs = {
        runCommand = split("\n", templatefile("${path.module}/teardown.sh.tftpl", local.script_vars))
      }
    }]
  })
}

resource "terraform_data" "unmount_on_destroy" {
  input = {
    document    = aws_ssm_document.teardown.name
    instance_id = var.workstation.instance_id
    region      = data.aws_region.current.region
  }

  # Requires the AWS CLI where Terraform runs
  provisioner "local-exec" {
    when        = destroy
    interpreter = ["/bin/bash", "-c"]
    command     = <<-EOT
      set -euo pipefail
      id=$(aws ssm send-command --region '${self.input.region}' \
        --instance-ids '${self.input.instance_id}' \
        --document-name '${self.input.document}' \
        --query Command.CommandId --output text)
      aws ssm wait command-executed --region '${self.input.region}' \
        --command-id "$id" --instance-id '${self.input.instance_id}'
    EOT
  }

  depends_on = [aws_volume_attachment.case, aws_ssm_association.setup]
}
