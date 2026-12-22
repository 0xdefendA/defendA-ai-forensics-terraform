data "aws_partition" "current" {}

data "aws_vpc" "default" {
  count   = var.subnet_id == null ? 1 : 0
  default = true
}

data "aws_subnets" "default" {
  count = var.subnet_id == null ? 1 : 0

  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default[0].id]
  }

  filter {
    name   = "default-for-az"
    values = ["true"]
  }
}

locals {
  subnet_id = var.subnet_id != null ? var.subnet_id : sort(data.aws_subnets.default[0].ids)[0]
  tags      = merge({ "dfai:workstation" = var.name }, var.tags)
}

data "aws_subnet" "selected" {
  id = local.subnet_id
}

# Instance role. Case modules attach their own S3 policies to it.

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "this" {
  name               = var.name
  assume_role_policy = data.aws_iam_policy_document.assume.json
  tags               = local.tags
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.this.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

data "aws_iam_policy_document" "bedrock" {
  statement {
    actions = [
      "bedrock:InvokeModel",
      "bedrock:InvokeModelWithResponseStream",
      "bedrock:Converse",
      "bedrock:ConverseStream",
      "bedrock:ListFoundationModels",
      "bedrock:ListInferenceProfiles",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "bedrock" {
  count  = var.enable_bedrock ? 1 : 0
  name   = "bedrock-invoke"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.bedrock.json
}

resource "aws_iam_instance_profile" "this" {
  name = var.name
  role = aws_iam_role.this.name
  tags = local.tags
}

# No inbound rules: analysts connect with SSM Session Manager.

resource "aws_security_group" "this" {
  name        = var.name
  description = "dfai workstation: no inbound access, outbound to the allowed destinations"
  vpc_id      = data.aws_subnet.selected.vpc_id
  tags        = local.tags

  egress {
    description = "Outbound access for LLM providers, packages and fetch"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = var.egress_cidr_blocks
  }
}

resource "aws_instance" "this" {
  ami                    = var.ami_id
  instance_type          = var.instance_type
  subnet_id              = local.subnet_id
  vpc_security_group_ids = [aws_security_group.this.id]
  iam_instance_profile   = aws_iam_instance_profile.this.name

  user_data_replace_on_change = false
  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    analyst_user = var.analyst_user
  })

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = var.root_volume_size_gb
    encrypted   = true
    kms_key_id  = var.kms_key_arn
    tags        = local.tags
  }

  # Tags only the root volume. volume_tags would also overwrite the tags of
  # every case volume attached to the instance.
  tags = merge(local.tags, { Name = var.name })

  # First-boot setup runs only on a new instance. Ignoring later changes
  # keeps Terraform from stopping and starting a workstation mid-case.
  lifecycle {
    ignore_changes = [ami, user_data]
  }
}

# Session Manager opens sessions as ssm-user in sh. This document opens a
# login bash shell as the analyst user in /srv/dfai instead, with history
# and tab completion, without changing the account's session preferences.

resource "aws_ssm_document" "shell" {
  name          = "${var.name}-shell"
  document_type = "Session"
  tags          = local.tags

  content = jsonencode({
    schemaVersion = "1.0"
    description   = "Bash login shell as ${var.analyst_user} in /srv/dfai"
    sessionType   = "Standard_Stream"
    inputs = {
      idleSessionTimeout = tostring(var.session_idle_timeout_minutes)
      shellProfile = {
        linux = "exec sudo -iu ${var.analyst_user} bash -c 'cd /srv/dfai && export DFAI_THEME=${var.session_theme} && exec bash -l'"
      }
    }
  })
}

# AppArmor mode, applied by Session Manager so a change reaches a running
# workstation without a restart. The association runs again whenever the
# document changes.

resource "aws_ssm_document" "apparmor" {
  name          = "${var.name}-apparmor"
  document_type = "Command"
  tags          = local.tags

  content = jsonencode({
    schemaVersion = "2.2"
    description   = "Apply the dfai AppArmor mode (${var.apparmor_mode})"
    mainSteps = [{
      action = "aws:runShellScript"
      name   = "apparmor"
      inputs = {
        runCommand = split("\n", templatefile("${path.module}/apparmor.sh.tftpl", {
          apparmor_mode = var.apparmor_mode
        }))
      }
    }]
  })
}

resource "aws_ssm_association" "apparmor" {
  name             = aws_ssm_document.apparmor.name
  association_name = "${var.name}-apparmor"
  document_version = aws_ssm_document.apparmor.latest_version

  targets {
    key    = "InstanceIds"
    values = [aws_instance.this.id]
  }
}
