output "connect" {
  description = "Command that opens a shell on the workstation."
  value       = "aws ssm start-session --region ${var.region} --target ${module.workstation.instance_id}"
}

output "cases" {
  description = "Case directories and evidence locations."
  value = {
    for case in [module.case_acme_bec, module.case_laptop_0042] :
    case.case_dir => {
      evidence = case.evidence_uri
      reports  = case.reports_uri
      volume   = case.volume_id
    }
  }
}
