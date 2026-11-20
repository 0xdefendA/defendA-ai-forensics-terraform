output "case_dir" {
  description = "Case directory on the workstation."
  value       = local.case_dir
}

output "volume_id" {
  description = "ID of the case EBS volume."
  value       = aws_ebs_volume.case.id
}

output "evidence_uri" {
  description = "S3 location the evidence is read from."
  value       = "s3://${var.bucket_name}/${local.evidence_prefix}"
}

output "reports_uri" {
  description = "S3 location the workstation may write reports to."
  value       = "s3://${var.bucket_name}/${local.reports_prefix}"
}

output "setup_document" {
  description = "SSM document that mounts the volume and takes in the evidence. Run it again to take in evidence added to the prefix later, as a new batch."
  value       = aws_ssm_document.setup.name
}
