output "instance_id" {
  description = "ID of the workstation instance. Connect with: aws ssm start-session --target <instance_id>"
  value       = aws_instance.this.id
}

output "availability_zone" {
  description = "Availability zone of the instance. Case volumes are created here."
  value       = aws_instance.this.availability_zone
}

output "role_name" {
  description = "Name of the instance role. Case modules attach their S3 policies to it."
  value       = aws_iam_role.this.name
}

output "shell_document" {
  description = "Session Manager document that opens a bash shell as the analyst user. Connect with: aws ssm start-session --target <instance_id> --document-name <shell_document>"
  value       = aws_ssm_document.shell.name
}

output "analyst_user" {
  description = "Local account that owns the case directories."
  value       = var.analyst_user
}

output "security_group_id" {
  description = "ID of the workstation security group."
  value       = aws_security_group.this.id
}

output "workstation" {
  description = "The values a case module needs, as one object."
  value = {
    instance_id = aws_instance.this.id
    # From the subnet, not the instance: it is known at plan time and stays
    # the same when the instance is replaced, so case volumes are kept
    availability_zone = data.aws_subnet.selected.availability_zone
    role_name         = aws_iam_role.this.name
    analyst_user      = var.analyst_user
  }
}
