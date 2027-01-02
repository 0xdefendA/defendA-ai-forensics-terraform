# dfai case launcher

Terraform modules that stand up a forensic workstation from the defendA AI Forensics AMI in your AWS account and attach one volume per case. One workstation can serve several cases at once. Add a case to open it, and remove the case to close it.

The workstation runs dfai, the defendA forensic agent harness. The [dfai reference](docs/dfai.md) covers its data handling, agents and configuration.

For a step-by-step walk-through of a case, from creating the bucket to closing the case, see the [user guide](docs/user-guide.md).

## Modules

| Module | Created | Contents |
|---|---|---|
| `modules/workstation` | Once | The workstation instance, its IAM role and instance profile, and a security group with no inbound rules |
| `modules/evidence-bucket` | Once, optional | An S3 bucket for evidence, with versioning, encryption, public access blocked and optional Object Lock. Terraform refuses to delete it. |
| `modules/case` | Once per case | An encrypted gp3 volume, a policy on the workstation role for the case's S3 prefixes, and SSM documents that mount the volume and take in the evidence |

`examples/multi-case` combines them. Cases are listed in the `cases` variable, so opening and closing cases only changes `terraform.tfvars`.

## What a case gets

When you apply a case module, an SSM command runs on the workstation that:

1. Formats the case volume the first time, and mounts it at `/srv/dfai/cases/<case>`.
2. Creates the layout the dfai agents use: `images/`, `docs/`, `docs/missions/` and `scratch/`.
3. Takes in the evidence from `s3://<bucket>/<case>/evidence/` as batch 001:
   - `copy` (the default): copies the evidence into `images/` and removes write permission from it.
   - `mount`: mounts the prefix read-only on `images/` with Mountpoint for Amazon S3, for evidence too large to copy. The `mount-s3` command must be installed on the AMI.
4. Records chain-of-custody files in `docs/`:
   - `evidence_intake.md`: one section per batch, with the time, instance, new files and any objects that changed in S3
   - `evidence_hashes.txt`: SHA-256 hashes of every evidence file, appended batch by batch
   - `evidence_s3_listing-<batch>.json`: the S3 object listing at each batch, with ETags, sizes and timestamps
   - `evidence_manifest.tsv`: each object taken in, with its ETag, size and batch
   - `evidence_changed.tsv`: objects that changed in S3 after intake

Files taken in are never overwritten. If an object changes in S3 after intake, the next batch reports it as changed and keeps the copy on the volume as it was.

The workstation role can read the case's evidence prefix and write to its reports prefix (`s3://<bucket>/<case>/reports/`). It cannot read other cases' prefixes.

## Requirements

- Terraform 1.6 or later, with AWS provider 6.0 or later
- The AWS CLI where Terraform runs. Closing a case uses it to unmount the volume before detaching it.
- A subscription to the defendA AI Forensics AMI in AWS Marketplace, and its AMI ID for your region

## Getting started

1. Copy `examples/multi-case`.
2. Copy `terraform.tfvars.example` to `terraform.tfvars`. Set the region, AMI ID and bucket name, and list your cases. Set `create_bucket = false` to use a bucket that already exists.
3. Upload the evidence for each case to `s3://<bucket>/<case>/evidence/`. You can upload after the apply instead, then run the case's setup document again (see below).
4. Apply:

   ```bash
   terraform init
   terraform apply
   ```

5. Connect with Session Manager. No SSH keys or inbound ports are needed:

   ```bash
   stty -onlcr; aws ssm start-session --target <instance_id> --document-name dfai-workstation-shell; stty onlcr
   dfai provider login
   dfai
   ```

   `eval "$(terraform output -raw connect)"` runs this command. The `stty` commands matter for tmux: the Session Manager plugin leaves your terminal adding a carriage return to each line feed, which leaves old text in tmux panes. `stty -onlcr` turns that off for the session, and `stty onlcr` turns it back on after. This applies to macOS and Linux, including WSL. Windows PowerShell has no `stty`: connect with the command from `terraform output connect_windows`. If `dfai-case-session` then warns that the terminal adds carriage returns, connect from WSL instead. The `dfai-workstation-shell` document opens a bash login shell as the analyst user in `/srv/dfai`, with history and tab completion. Without `--document-name`, Session Manager opens `sh` as `ssm-user`.

Run `dfai` from `/srv/dfai`, because the agents look for `cases/` below the working directory. Run long investigations inside `tmux`, so they keep running if the session disconnects or times out.

## Opening and closing cases

- **Open a case:** add an entry to `cases` in `terraform.tfvars`, then run `terraform apply`:

  ```hcl
  cases = {
    "acme-bec" = {
      device_name    = "/dev/sdf" # /dev/sdf to /dev/sdp, different for each case
      volume_size_gb = 200        # two to three times the evidence size
    }
  }
  ```

  Optional settings per case: `evidence_prefix` (default `<case>/evidence/`), `intake_mode` (`copy` or `mount`), `hash_evidence`, `final_snapshot` and `protect_volume` (all default `true`). `protect_volume` makes Terraform refuse to destroy or replace the case volume. Keep a case's `device_name` unchanged while it is open, since changing it reattaches the volume.
- **Take in new evidence during a case:** upload it under the case's evidence prefix, then run the case's `intake` command from `terraform output cases`:

  ```bash
  aws s3 cp new-image.E01 s3://<bucket>/<case>/evidence/
  aws ssm send-command --document-name dfai-case-<case>-setup --instance-ids <instance_id>
  ```

  Only objects not yet taken in are copied, as the next numbered batch. Tell the case lead about the new batch, or have it read `docs/evidence_intake.md`.

- **Close a case:** export its reports first. Start the workstation if it is stopped, set `protect_volume = false` for the case and apply, then remove the case from `cases` and apply again. Terraform unmounts the volume, takes a final snapshot (unless `final_snapshot = false`) and deletes the volume. The evidence in S3 is not touched.
- **Change the instance type:** set `instance_type` and apply. Terraform stops the workstation, changes its type and starts it again. The case volumes stay attached and mount again at boot.
- **Move to a new AMI:** Terraform ignores changes to `ami_id` on a running workstation, so a new AMI never replaces it by surprise mid-case. To move, set `ami_id` and replace the workstation:

  ```bash
  terraform apply -replace=module.workstation.aws_instance.this
  ```

  Before you confirm, check that the plan lists no `aws_ebs_volume` to destroy or replace. The case volumes move to the new instance with their data, and each case's setup runs there to mount them. If `/srv/dfai/cases/<case>` is still empty a few minutes after the apply, check the setup status and run it again:

  ```bash
  aws ssm describe-instance-associations-status --instance-id <instance_id>
  aws ssm send-command --document-name dfai-case-<case>-setup --instance-ids <instance_id>
  ```

  Instance types from the Nitro generation, such as the default `r7i.2xlarge`, suit forensic work best. Older Xen types such as `t2` work too, but burstable types slow down once their CPU credits run out.
- **Grow a case volume:** raise its `volume_size_gb` and apply, then run `sudo xfs_growfs /srv/dfai/cases/<case>` on the workstation.
- **Export reports:** copy case documents to the reports prefix, and the agents' conversations below it:

  ```bash
  aws s3 sync /srv/dfai/cases/<case>/docs s3://<bucket>/<case>/reports/
  cd /srv/dfai && dfai conversation export --case <case> --html /tmp/<case>-session
  aws s3 sync /tmp/<case>-session s3://<bucket>/<case>/reports/session/
  ```

## Testing

`examples/multi-case/tests` plans the example against a mocked AWS provider, with no AWS account needed:

```bash
cd examples/multi-case
terraform init -backend=false
terraform test
```

## LLM providers and network access

Terraform does not configure an LLM provider. Log in with `dfai provider login` after connecting, and use a different provider per agent if you want to.

The security group allows all outbound traffic by default, because providers such as Anthropic, Google, Cerebras and OpenRouter each use their own endpoints. Security groups cannot filter by domain name. For tighter control:

- Set `egress_cidr_blocks` to the ranges you allow.
- Route traffic through your own proxy or AWS Network Firewall with a domain allowlist.
- Set `enable_bedrock = true` to keep inference in your account with Amazon Bedrock. It adds Bedrock invoke permissions to the instance role. Pair it with a Bedrock VPC endpoint to avoid internet access for inference.

The `fetch` tool and remote MCP servers need outbound access to their own destinations.

## AppArmor

Ubuntu confines some programs with AppArmor profiles. Among forensic tools that includes `tshark`, `dumpcap` and `tcpdump`, and possibly ClamAV, document viewers and snap packages. A profile limits the paths a program can open, and it applies to root too, so a confined tool can fail on a readable file with a "permission" error. Most forensic tools, including the Sleuth Kit, Volatility, Plaso and `dfai`, have no profile and are not affected.

Set `apparmor_mode` on the workstation:

| Mode | Effect |
|---|---|
| `case-dir` (default) | Every profile that supports local overrides may read and write under `/srv/dfai`. Profiles stay enforced for all other paths. |
| `complain` | Profiles log what they would block but block nothing. Use it to find out why a tool fails. |
| `disabled` | AppArmor is stopped and its profiles are unloaded. |

Keep AppArmor enabled where you can. The workstation parses hostile data, and parsers such as `tshark`'s protocol dissectors have had code execution bugs triggered by crafted files. A profile limits what a compromised tool can reach. File permissions keep the evidence in `images/` read-only in every mode.

The mode is applied through Session Manager, so changing it and running `terraform apply` updates a running workstation without a restart. To check whether AppArmor blocked a tool, run:

```bash
sudo dmesg | grep 'apparmor="DENIED"'
```

## Costs

The instance is billed per hour while it runs, and each case volume is billed for its size while it exists. Stop the instance between sessions to pause compute charges. The case volumes stay attached and keep their data. Final snapshots are billed until you delete them.

## License

Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).
