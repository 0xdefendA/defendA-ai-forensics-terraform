output "connect" {
  # The Session Manager plugin leaves the local terminal adding a carriage
  # return to each line feed, which breaks tmux panes. The stty commands turn
  # that off for the session and back on after it.
  description = "Command that opens a shell on the workstation from macOS or Linux. Run it with eval \"$(terraform output -raw connect)\"."
  value       = "stty -onlcr; aws ssm start-session --region ${var.region} --target ${module.workstation.instance_id} --document-name ${module.workstation.shell_document}; stty onlcr"
}

output "connect_windows" {
  description = "Command that opens a shell on the workstation from Windows PowerShell, which has no stty."
  value       = "aws ssm start-session --region ${var.region} --target ${module.workstation.instance_id} --document-name ${module.workstation.shell_document}"
}

output "cases" {
  description = "Case directories, evidence locations and volumes."
  value = {
    for name, case in module.case : name => {
      directory = case.case_dir
      evidence  = case.evidence_uri
      reports   = case.reports_uri
      volume    = case.volume_id
      intake    = "aws ssm send-command --region ${var.region} --document-name ${case.setup_document} --instance-ids ${module.workstation.instance_id}"
    }
  }
}
