# dfai case launcher

Terraform modules that stand up a defendA SIFT Plus workstation in your AWS account and attach one volume per case. One workstation can serve several cases at once. Add a case to open it, and remove the case to close it.

## Modules

| Module | Created | Contents |
|---|---|---|
| `modules/workstation` | Once | The SIFT Plus instance, its IAM role and instance profile, and a security group with no inbound rules |
| `modules/case` | Once per case | An encrypted gp3 volume, a policy on the workstation role for the case's S3 prefixes, an optional evidence bucket, and SSM documents that mount the volume and take in the evidence |

## What a case gets

When you apply a case module, an SSM command runs on the workstation that:

1. Formats the case volume the first time, and mounts it at `/srv/dfai/cases/<case>`.
2. Creates the layout the dfai agents use: `images/`, `docs/`, `docs/missions/` and `scratch/`.
3. Takes in the evidence from `s3://<bucket>/<case>/evidence/`:
   - `copy` (the default): copies the evidence into `images/` and removes write permission from it.
   - `mount`: mounts the prefix read-only on `images/` with Mountpoint for Amazon S3, for evidence too large to copy. The `mount-s3` command must be installed on the AMI.
4. Records chain-of-custody files in `docs/`:
   - `evidence_s3_listing.json`: the S3 object listing, with ETags, sizes and timestamps
   - `evidence_hashes.txt`: SHA-256 hashes of every evidence file
   - `evidence_intake.md`: the source, method, time, instance and volume

The workstation role can read the case's evidence prefix and write to its reports prefix (`s3://<bucket>/<case>/reports/`). It cannot read other cases' prefixes.

## Requirements

- Terraform 1.6 or later, with AWS provider 6.0 or later
- The AWS CLI where Terraform runs. Closing a case uses it to unmount the volume before detaching it.
- The SIFT Plus AMI available in your region

## Getting started

1. Copy `examples/multi-case` and edit `main.tf` to list your cases.
2. Copy `terraform.tfvars.example` to `terraform.tfvars` and set the region, AMI ID and a bucket name.
3. Upload the evidence for each case to `s3://<bucket>/<case>/evidence/`. You can upload after the apply instead, then run the case's setup document again (see below).
4. Apply:

   ```bash
   terraform init
   terraform apply
   ```

5. Connect with Session Manager. No SSH keys or inbound ports are needed:

   ```bash
   aws ssm start-session --target <instance_id>
   sudo -iu ubuntu
   cd /srv/dfai
   dfai provider login
   dfai
   ```

Run `dfai` from `/srv/dfai`, because the agents look for `cases/` below the working directory.

## Opening and closing cases

- **Open a case:** add a `module "case_<name>"` block with a unique `case_name` and `device_name` (`/dev/sdf` to `/dev/sdp`), then run `terraform apply`.
- **Take in evidence uploaded later:**

  ```bash
  aws ssm send-command --document-name dfai-case-<case>-setup --instance-ids <instance_id>
  ```

- **Close a case:** start the workstation if it is stopped, remove the case's module block, and run `terraform apply`. Terraform unmounts the volume, takes a final snapshot (unless `final_snapshot = false`) and deletes the volume. It does not delete the evidence bucket or its objects. A created bucket can only be deleted once it is empty.
- **Export reports:** copy case documents to the reports prefix:

  ```bash
  aws s3 sync /srv/dfai/cases/<case>/docs s3://<bucket>/<case>/reports/
  ```

## LLM providers and network access

Terraform does not configure an LLM provider. Log in with `dfai provider login` after connecting, and use a different provider per agent if you want to.

The security group allows all outbound traffic by default, because providers such as Anthropic, Google, Cerebras and OpenRouter each use their own endpoints. Security groups cannot filter by domain name. For tighter control:

- Set `egress_cidr_blocks` to the ranges you allow.
- Route traffic through your own proxy or AWS Network Firewall with a domain allowlist.
- Set `enable_bedrock = true` to keep inference in your account with Amazon Bedrock. It adds Bedrock invoke permissions to the instance role. Pair it with a Bedrock VPC endpoint to avoid internet access for inference.

The `fetch` tool and remote MCP servers need outbound access to their own destinations.

## Costs

The instance is billed per hour while it runs, and each case volume is billed for its size while it exists. Stop the instance between sessions to pause compute charges. The case volumes stay attached and keep their data. Final snapshots are billed until you delete them.
