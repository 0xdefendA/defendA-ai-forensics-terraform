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

  # A new zone would replace the volume and its data. Keep the volume and
  # let the attachment fail instead.
  lifecycle {
    ignore_changes = [availability_zone]
  }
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
    device_name     = var.device_name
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

# Refuses to destroy or replace a protected case volume. It depends on every
# other case resource, so Terraform destroys it first and stops before the
# volume is unmounted, detached or deleted.

resource "terraform_data" "volume_guard" {
  triggers_replace = aws_ebs_volume.case.id

  input = {
    case_name = var.case_name
    protected = var.protect_volume
  }

  # Requires bash where Terraform runs
  provisioner "local-exec" {
    when        = destroy
    interpreter = ["/bin/bash", "-c"]
    command     = self.input.protected ? "echo 'The volume for case ${self.input.case_name} is protected. To close the case or replace its volume, set protect_volume = false for it and apply, then make the change.' >&2; exit 1" : "true"
  }

  depends_on = [
    aws_volume_attachment.case,
    aws_ssm_association.setup,
    terraform_data.unmount_on_destroy,
  ]
}
