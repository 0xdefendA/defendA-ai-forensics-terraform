# User guide: running a case with dfai on AWS

This guide takes one case from start to finish: setting up the workstation, taking in the evidence, running the investigation with dfai, and closing the case. It uses the modules in this repository and the defendA AI Forensics AMI from AWS Marketplace, which comes with dfai and its forensic skills installed.

The [README](../README.md) is the reference for this repository's settings, and the [dfai reference](dfai.md) covers dfai's data handling, agents and configuration. This guide links to both instead of repeating them.

In the commands below, replace:

| Placeholder | Meaning |
|---|---|
| `<bucket>` | Your evidence bucket name |
| `<case>` | The case name, for example `acme-bec`. It is also the S3 prefix and the directory name, and it is case-sensitive. |
| `<instance_id>` | The workstation's instance ID, from `terraform output connect` |
| `<region>` | Your AWS region |

## 1. Before you start

On the computer you work from, install:

- Terraform 1.6 or later
- The AWS CLI, signed in to the account that will hold the case, with permission to create EC2, IAM, S3 and SSM resources
- The [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html) for the AWS CLI

You also need:

- A subscription to the defendA AI Forensics AMI in AWS Marketplace, in the account that will run the workstation. EC2 will not launch the AMI until the account is subscribed. After subscribing, choose **Continue to Configuration**, select the version and your region, and note the AMI ID shown.
- An account with an LLM provider, such as Anthropic, Google, Cerebras or OpenRouter, or Amazon Bedrock in your AWS account. The provider receives the prompts and the evidence content the agents read. Choose one whose data retention terms fit how you handle case data.

## 2. Set up a deployment directory

Keep your deployment outside the repository's tracked files, so your variables and Terraform state are never committed. The `deployments/` directory is ignored by Git:

```bash
mkdir -p deployments
cp -r examples/multi-case deployments/my-lab
cd deployments/my-lab
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars`. Set the region, the AMI ID and a bucket name, and start with no cases:

```hcl
region          = "us-east-1"
ami_id          = "ami-0123456789abcdef0"
evidence_bucket = "example-org-dfai-evidence" # bucket names are global; include something unique

cases = {}
```

To use a bucket you already have, add `create_bucket = false`. Other workstation settings, such as `instance_type`, `enable_bedrock` and `apparmor_mode`, are described in the README.

The Terraform state in this directory records your resources. Keep it safe, or configure a [remote backend](https://developer.hashicorp.com/terraform/language/backend/s3) if more than one person runs Terraform.

## 3. Create the bucket and the workstation

```bash
terraform init
terraform apply
```

This creates the evidence bucket and the workstation. The bucket has versioning and encryption, blocks public access, and Terraform refuses to delete it.

The first boot takes a few minutes. The workstation can then receive Session Manager connections.

## 4. Upload the evidence

Upload the evidence to the case's evidence prefix:

```bash
aws s3 cp nitroba.pcap s3://<bucket>/<case>/evidence/
aws s3 cp --recursive ./laptop-0042/ s3://<bucket>/<case>/evidence/
```

Include case material the agents should read, such as a scenario description or a list of the people involved. Plain text or Markdown works best.

### EC2 instances

To collect a running EC2 instance, capture memory first, since a snapshot does not include it and a reboot loses it. Then snapshot the disks.

1. **Memory.** On the instance, capture memory with [AVML](https://github.com/microsoft/avml) and upload it to the evidence prefix. Put `memory` in the file name so triage treats it as a memory image:

   ```bash
   sudo ./avml web01-memory.lime
   aws s3 cp web01-memory.lime s3://<bucket>/<case>/evidence/memory/
   ```

2. **Disks.** In the account that owns the instance, snapshot each volume:

   ```bash
   aws ec2 create-snapshot --volume-id vol-0123456789abcdef0 --description "<case> web01 root"
   ```

   If the workstation is in a different account, share the snapshot with that account. A snapshot encrypted with the default EBS key cannot be shared. Copy it with a customer managed key first, and let the other account use the key.

3. **Download.** Download each snapshot as a raw disk image with `coldsnap`, which reads the snapshot directly with no volume to attach. It is installed on the workstation, and also builds on macOS and Linux with `cargo install coldsnap`. It needs credentials that can read the snapshot (`ebs:ListSnapshotBlocks` and `ebs:GetSnapshotBlock`), which the workstation's own role does not have. Then upload the image to the evidence prefix like any other evidence:

   ```bash
   coldsnap download snap-0123456789abcdef0 web01-root.raw
   aws s3 cp web01-root.raw s3://<bucket>/<case>/evidence/
   ```

   The image is the full size of the volume. If you download it on the workstation, put it in `scratch/`, since `images/` is read-only, and delete it once it is uploaded. Size the case volume for both copies (step 5). Uploading the image means the case setup records its hash and its intake batch like any other evidence. For a case that is already open, run the intake command as in "Adding evidence during a case" (step 9).

Amazon Linux and RHEL instances use XFS, and some use LVM. `dfai-mount-evidence` has not been tested on these images yet. If an image does not mount, see Troubleshooting.

## 5. Open the case

Add the case to `cases` in `terraform.tfvars`:

```hcl
cases = {
  "acme-bec" = {
    device_name    = "/dev/sdf" # /dev/sdf to /dev/sdp, different for each open case
    volume_size_gb = 200        # two to three times the evidence size
  }
}
```

For evidence too large to copy, add `intake_mode = "mount"` to mount the S3 prefix read-only instead. The README lists the other per-case settings.

Apply:

```bash
terraform apply
```

Terraform creates the case volume and runs the case setup on the workstation. The setup mounts the volume at `/srv/dfai/cases/<case>`, creates the directories the agents use, and copies in the evidence as batch 001. It also writes the chain-of-custody records: `docs/evidence_intake.md`, `docs/evidence_hashes.txt` and the S3 listing.

`terraform output cases` shows each case's directory, evidence location, reports location and intake command.

## 6. Connect to the workstation

```bash
eval "$(terraform output -raw connect)"
```

This opens a bash login shell as the analyst user in `/srv/dfai` through Session Manager. No SSH keys or inbound ports are involved.

The command starts with `stty -onlcr` and ends with `stty onlcr`. The Session Manager plugin leaves your terminal adding a carriage return to each line feed, which leaves old text on the screen in tmux panes. The first command turns that off for the session, and the last turns it back on. If you connect another way from macOS or Linux, run the same two commands around `aws ssm start-session`.

On Windows, PowerShell has no `stty` or `eval`. Run the command from `terraform output connect_windows` instead, which is the same session without the `stty` commands. `dfai-case-session` checks the terminal before it opens tmux. If it warns that the terminal adds a carriage return to each line feed, connect from WSL, where the macOS and Linux command works.

Check that the evidence arrived:

```bash
ls -l cases/<case>/images/
cat cases/<case>/docs/evidence_intake.md
```

Start `tmux` before anything long-running. Session Manager ends idle sessions after 60 minutes by default, and an investigation can run longer than that. If you are disconnected, reconnect and run `tmux attach`.

## 7. Process the evidence

Before you start dfai, process the evidence into Parquet tables with the `dfai-triage` and `dfai-pcap2parquet` commands. The agents query these tables directly. If you skip this step, the first missions run the same processing, and you pay for the agents' tokens while they wait.

Processing a large disk or memory image can take an hour or more. Run it in a tmux window, and configure dfai (step 8) in another window while it runs.

### The case layout

Each case directory has these subdirectories:

| Path | Contents |
|---|---|
| `cases/<case>/images/` | The source evidence, as copied in from S3. Nothing writes to it. |
| `cases/<case>/mounts/` | Disk images mounted read-only, one directory per image |
| `cases/<case>/scratch/` | Processed data. Each piece of evidence gets its own directory, with the Parquet tables in a `parquet/` directory below it. |
| `cases/<case>/docs/` | The chain-of-custody records, and the case report, case status, shared facts and mission cards the agents write |

Evidence can sit in subdirectories of `images/`, and the `mounts/` and `scratch/` directories mirror that path. For example, `images/memory/web01.raw` is processed into `scratch/memory/web01.raw/parquet/`.

Run the commands below from `/srv/dfai`, as the agents do.

### Disk images

Disk images, such as `.E01`, `.dd`, `.raw` and `.vmdk` files, must be mounted before triage. Mount every disk image in the case:

```bash
dfai-mount-evidence --case <case> --all
```

Then run triage on one image, or on every mounted image and memory image with `--all`:

```bash
dfai-triage --case <case> --evidence laptop-0042.E01
```

Triage detects the operating system and writes these tables to `scratch/<image>/parquet/`, one `.parquet` file each:

| Table | Contents |
|---|---|
| `timeline` | One row per timestamp from every other table, sorted by time, so file system, registry, event log, execution, USB, browser and memory activity can be read in one time order. Built last. Every operating system. |
| `fs_timeline` | The file system timeline, from fls and mactime. Every operating system. |
| `artifacts_timeline` | A plaso timeline of the registry, event logs and other Windows artifacts. Windows only. |
| `windows_event_logs` | Every event log record. Windows only. |
| `registry_keys`, `registry_values` | Every key and value of the system hives, each user's hives and Amcache. Windows only. |
| `prefetch`, `lnk`, `jumplists`, `shellbags`, `mru`, `userassist`, `shimcache` | Program execution and file and folder access, one table each. Windows only. |
| `amcache_files`, `amcache_programs`, `amcache_application_files`, `amcache_applications` | Amcache entries. Which ones have rows depends on the Windows version. Windows only. |
| `usb`, `runkeys`, `services`, `scheduled_tasks`, `browser_history` | USB devices, persistence and browser history, one table each. Windows only. |
| `linux_auth_log`, `linux_journal`, `linux_syslog`, `linux_audit`, `linux_wtmp`, `linux_btmp`, `linux_lastlog`, `linux_shell_history`, `linux_cron`, `linux_services`, `linux_ssh_authorized_keys`, `linux_ssh_known_hosts`, `linux_packages`, `linux_users` | Logs, logins, commands, persistence, SSH keys, package history and accounts, one table each. Linux only. |

The Windows tables other than `artifacts_timeline` and the registry tables, and the Linux tables, come from Dissect. A table can be missing or have no rows when the image has nothing for it. The summary at the end of triage says which.

For Linux images, triage also copies `/etc/passwd`, `/etc/shadow`, `/etc/group`, `auth.log` and `syslog` to `scratch/<image>/linux/`.

### Memory images

Memory images are read from `images/` and are not mounted. Triage treats a file as a memory image when its path contains `memory`, such as `images/memory/web01.raw` or `web01-memory.raw`, or when it ends in `.mem`, `.vmem` or `.lime`. Keep memory images in an `images/memory/` directory so they are not mistaken for disk images.

```bash
dfai-triage --case <case> --evidence memory/
```

Triage runs MemProcFS forensic analysis and writes its timeline and artifact tables, named `memory_<name>.parquet`, to `scratch/<image>/parquet/`. If MemProcFS fails, it runs Volatility 3 instead, which writes the process list, network connections and a timeline.

### Log exports

Triage converts JSON log exports from SIEMs and cloud services, such as `.ndjson.gz`, `.json`, `.jsonl` and `.ndjson` files, gzipped or not. Give a directory or file under `images/`:

```bash
dfai-triage --case <case> --logs logs/azure/
```

Leave out the path to convert every log export in `images/`. Files in the same directory whose names differ only by a date or a sequence number become one table: `cloudtrail-2026-12-01.ndjson.gz`, `cloudtrail-2026-12-02.ndjson.gz` and so on become `cloudtrail.parquet`. Each row keeps the name of the file it came from in the `_export_file` column. The tables go to `scratch/<directory under images>/parquet/`, so `images/logs/azure/` becomes `scratch/logs/azure/parquet/`.

### Packet captures

`dfai-triage` does not automatically process packet captures. Convert each one with `dfai-pcap2parquet`, writing to the path the agents expect:

```bash
mkdir -p cases/<case>/scratch/<filename>.pcap/parquet
dfai-pcap2parquet --pcap cases/<case>/images/<filename>.pcap \
  --output cases/<case>/scratch/<filename>.pcap/parquet/packets.parquet
```

`packets.parquet` has one row per packet: the time, addresses, ports, protocol, length and a summary. The summary holds the HTTP request line and host, the DNS query and answers, or the server name from a TLS handshake. The agents use `tshark` on the capture itself for anything more, such as following a stream or extracting files.

### Everything at once

For a case with several kinds of evidence, mount the disk images, run triage on everything, then convert any packet captures:

```bash
dfai-mount-evidence --case <case> --all
dfai-triage --case <case> --all
```

`--all` processes every mounted disk image, every memory image and every log export in `images/`. It also converts ZIPs of process memory collected by Velociraptor.

Triage runs in the foreground and shows its progress as it goes. To run it in the background instead, add `--background`. The output then goes to `scratch/triage.log`, which you can follow with:

```bash
tail -f cases/<case>/scratch/triage.log
```

### Check the output

List the tables triage created:

```bash
find cases/<case>/scratch -name '*.parquet' -size +0
```

If an image has no tables, look for lines starting with `[-]` in the triage output, or in `scratch/triage.log` for a background run.

## 8. Configure dfai

Do this once per workstation. The settings are kept in `~/.dfai` on the instance's root volume.

### Log in to a provider and choose a model

```bash
dfai provider login
dfai config set model <provider_id> <model_id>
```

The session model is used by every agent unless you give an agent its own.

### Optional: a different model per agent

You can mix and match providers and models in whatever way you think helps the work. 
The case lead benefits most from a strong reasoning model. The sniper and the data analyst make many small requests, so a faster or cheaper model can work there. Add sections to `~/.dfai/.dfai.toml`:

```toml
[agents.sniper-forensics]
provider_id = "<provider_id>"
model_id = "<model_id>"

[agents.data-analyst]
provider_id = "<provider_id>"
model_id = "<model_id>"
```

Here's an example using gemini as the default and cerebras for specialists: 
```toml
[session]
provider_id = "google_ai_studio"
model_id = "gemini-3.8-flash"

[agents.data-analyst]
provider_id = "cerebras"
model_id = "gpt-oss-120b"

[agents.sniper-forensics]
provider_id = "cerebras"
model_id = "qwen-3.8-27b"
```
The four agent IDs are `forensic-investigator` (the case lead), `sniper-forensics`, `data-analyst` and `case-reviewer`.

### Optional: stay under a provider's rate limit

Each request resends the agent's conversation, so a fast model with a large conversation can exceed a tokens-per-minute limit. If you see repeated rate-limit retries, compact conversations sooner, cap tool output and wait longer between retries:

```toml
max_stdout_prefix_lines = 40
max_stdout_suffix_lines = 40
max_read_lines = 500

[compact]
token_threshold = 40000

[retry]
min_delay_ms = 15000
```

To compact one agent's conversation sooner without changing the others, set `compact` in that agent's definition (see "Customize an agent" below). An agent's own setting takes priority over `[compact]` in `.dfai.toml`. The output limits and `[retry]` apply to every agent.

```yaml
compact:
  token_threshold: 40000
```

`dfai config list` shows the current settings.

### Optional: customize an agent

Each agent is a Markdown file: settings such as its tools, reasoning effort and request limits at the top, then its prompt. The built-in agents are part of the dfai binary. To change one, export its definition, edit the copy and save it where dfai looks for agents:

```bash
mkdir -p ~/.dfai/agents
dfai agent export sniper-forensics -o ~/.dfai/agents/sniper-forensics.md
```

Leave out `-o` to print the definition instead. dfai will not overwrite a file that exists.

| Location | Applies to |
|---|---|
| `~/.dfai/agents/` | Every dfai session the analyst user starts |
| `/srv/dfai/.dfai/agents/` | Sessions started from `/srv/dfai` only |

A file with the same `id` as a built-in agent replaces that agent completely. Start a new dfai session to load the change, and run `dfai list agents` to check which agents are loaded.

Your copy does not change when dfai is upgraded, so it misses later improvements to the built-in version. After an upgrade, export the new version and carry your edits over. Remove your copy to go back to the built-in agent.

### Optional: add a new agent

To add a specialist, export the agent closest to what you want, then give the copy a new `id`, a `title` and a `description`, and rewrite its prompt and `tools`:

```bash
dfai agent export data-analyst -o ~/.dfai/agents/email-analyst.md
```

```yaml
---
id: "email-analyst"
title: "Email and mailbox analysis"
description: "Parses mailbox exports (PST, MBOX, EML) and reports senders, recipients, headers and attachments for specific messages. Works one mission at a time within a tool-call budget."
...
```

The case lead reads the `description` to decide when to use the agent, so say what it does and what it does not do.

The case lead can only delegate to agents named in its own `tools` list. Export the lead as well, then add the new agent's `id` to its `tools` and a line for it under "Available Sub-Agents" in its prompt:

```bash
dfai agent export forensic-investigator -o ~/.dfai/agents/forensic-investigator.md
```

Keep the parts of a new agent's prompt that the other agents rely on: following the `shared-facts-sop` and `delegating-mission-cards-sop` skills, staying within the mission's tool-call budget, and writing results to its mission card and audit file.

## 9. Run the investigation

Start dfai with `dfai-case-session`:

```bash
dfai-case-session <case>
```

This opens a tmux session with dfai on the left and the case report on the right. The report pane shows `docs/case_report.md` in [leaf](https://github.com/RivoLink/leaf), a terminal Markdown viewer, and updates it as the lead edits it. Until the lead writes the report, the pane says it is waiting. Detach with `Ctrl-b d`, and run `dfai-case-session <case>` again to come back.

To start dfai without the session, run it from `/srv/dfai`, because the agents look for `cases/` below the working directory:

```bash
cd /srv/dfai
dfai
```

A session starts with the case lead. Give it the case name, what happened, what you want to know, and where any case material is. For example:

```text
Investigate case acme-bec. The finance team reports a wire transfer
requested by email that the CFO says she never sent. The background
is in cases/acme-bec/images/briefing.md. The evidence has been processed
with dfai-triage and the Parquet tables are in cases/acme-bec/scratch/.
Find out how the mailbox was accessed, by whom, and what else the
attacker did.
```

Tell the lead that the evidence is already processed. Otherwise its first missions may process it again.

What happens next:

1. **Orientation.** The lead creates `docs/case_report.md`, and has an agent inventory the evidence into `docs/shared_facts.md`.
2. **Early hypotheses.** The lead presents its first leads and asks whether they are worth pursuing. Answer at the prompt. You can redirect it at any point.
3. **Missions.** The lead writes a mission card for each task in `docs/missions/` and hands it to a specialist:
   - `sniper-forensics` runs forensic tools on the evidence and writes parsed tables to `scratch/`.
   - `data-analyst` runs SQL over those tables.

   Each mission has a tool-call budget, and each agent writes an audit file listing every command and query it ran.
4. **Review.** Before the lead presents a key conclusion as final, such as who did it or how they got in, it asks `case-reviewer` to test it against the evidence. The lead must answer every objection the reviewer raises, either with another mission or with the evidence that rules it out. It records each objection and its answer in `docs/case_status.md`.

The lead updates `docs/case_report.md` and `docs/case_status.md` after every mission. `case_status.md` starts with what the lead is waiting on, and lists the leads and their status. To watch it as well, open another tmux window and run:

```bash
leaf --watch cases/<case>/docs/case_status.md
```

### Adding evidence during a case

Upload the new files to the evidence prefix, then run the case's intake command from `terraform output cases` on your computer:

```bash
aws s3 cp new-image.E01 s3://<bucket>/<case>/evidence/
aws ssm send-command --region <region> --document-name dfai-case-<case>-setup --instance-ids <instance_id>
```

Only new objects are copied, as the next batch. On the workstation, process the new files as in step 7, naming them with `--evidence` or `--logs`. Then tell the case lead about the new evidence and where its tables are, or ask it to read `docs/evidence_intake.md`.

## 10. Review the results

The agents' conclusions are a starting point for your own analysis, not a finding you can rely on unchecked. Before you rely on one, check it against the evidence.

| File | Use it to |
|---|---|
| `docs/case_report.md` | Read the summary, the UTC timeline and the findings. Mission references such as `M12` point to `docs/missions/012-mission-*.md` |
| `docs/case_status.md` | See which leads were followed and their status, each review with its objections, and what report reviews corrected |
| `docs/missions/*.md` | See each mission's task, findings and the confidence for each |
| `docs/missions/*-audit.md` | Repeat a finding: every command and query, in order |
| `docs/missions/*case-reviewer*.md` | Read each review in full |
| `docs/shared_facts.md` | See the indicators, accounts and data tables the agents recorded |
| `scratch/iocs.jsonl` | Load the indicators of compromise, one per line |
| `docs/evidence_*` | Show chain of custody for the evidence |

Copy the case documents to the case's reports prefix in S3:

```bash
aws s3 sync /srv/dfai/cases/<case>/docs s3://<bucket>/<case>/reports/
```

Archive the agents' conversations with the reports. They are the full record of what each agent did, including sub-agents, and dfai keeps them outside the case directory. Run the export from `/srv/dfai`, where dfai was started:

```bash
cd /srv/dfai
dfai conversation export --case <case> --html /tmp/<case>-session
aws s3 sync /tmp/<case>-session s3://<bucket>/<case>/reports/session/
rm -rf /tmp/<case>-session
```

The folder has one JSON and one HTML file per conversation, and `manifest.json` with each file's SHA-256 hash and the conversation that started each sub-agent. The workstation may write only below the case's reports prefix, so the conversations go to `reports/session/`. The export goes to `/tmp` so that agents still working on the case do not find it under `cases/`. It needs a dfai release that has `conversation export`.

## 11. Pause and close

**Pause between sessions.** Stop the instance to stop compute charges. Case volumes stay attached and keep their data:

```bash
aws ec2 stop-instances --region <region> --instance-ids <instance_id>
aws ec2 start-instances --region <region> --instance-ids <instance_id>
```

**Close the case.** Export the reports first, and start the workstation if it is stopped. Then remove the case from `cases` in `terraform.tfvars` and apply:

```bash
terraform apply
```

Terraform unmounts the volume, takes a final snapshot unless `final_snapshot = false`, and deletes the volume. The evidence and reports in S3 are not touched. Final snapshots are billed until you delete them.

**Upgrade to a new AMI version.** New versions of dfai ship as new versions of the AMI, and dfai does not update itself. A running workstation keeps its AMI when you change `ami_id`, so Terraform never replaces it mid-case. To move to a new version:

1. On the workstation, save the dfai settings you want to keep onto an open case's volume. Everything in `~/.dfai` is on the root volume and is lost when the instance is replaced, while case volumes are kept:

   ```bash
   tar czf /srv/dfai/cases/<case>/.dfai-settings.tgz -C ~ .dfai/.dfai.toml .dfai/agents .dfai/skills
   ```

   Leave out any of the three you do not have. Provider logins are not included; log in again after the upgrade.
2. Stop any running dfai sessions. Set `ami_id` in `terraform.tfvars` to the new version's AMI ID, then replace the instance:

   ```bash
   terraform apply -replace='module.workstation.aws_instance.this'
   ```

   Terraform unmounts and detaches each case volume, creates the new instance and attaches the volumes to it. Case data and S3 are not touched.
3. Connect to the new instance. If a case directory under `/srv/dfai/cases` is empty, run that case's intake command from `terraform output cases`. It mounts the volume and takes in no evidence twice.
4. Restore the settings and log in:

   ```bash
   tar xzf /srv/dfai/cases/<case>/.dfai-settings.tgz -C ~
   rm /srv/dfai/cases/<case>/.dfai-settings.tgz
   dfai provider login
   ```

**Remove everything.** With no cases open, `terraform destroy` removes the workstation. The evidence bucket is protected from deletion; empty and delete it yourself if you need to.

## Troubleshooting

| Symptom | What to do |
|---|---|
| A tool fails with a "permission" error on a readable file | AppArmor may have blocked it. Run `sudo dmesg \| grep 'apparmor="DENIED"'`, and see the AppArmor section of the README. |
| Repeated rate-limit retries | Lower the context size and slow retries, as in step 8. Give a fast agent its own provider or model. |
| Old text stays on the screen in tmux, or a pane looks scrambled until you press Ctrl-L | The terminal is adding a carriage return to each line feed. On macOS or Linux, reconnect with the command from `terraform output connect`, which turns that off with `stty -onlcr`. On Windows, connect from WSL. |
| The session disconnected | Reconnect and run `tmux attach`. If dfai was not in tmux, start it again; the case files on disk keep the progress so far. |
| An agent's mission came back `[partially_completed]` | Read the mission card for what failed. The lead usually sends a follow-up mission; you can ask it to. |
| Stray characters such as `11;rgb:0000/0000/0000` at the prompt | The terminal answered a color query late. Set `DFAI_THEME=dark` or upgrade dfai, which no longer asks by default. |
| An image has no Parquet tables after triage | Look for lines starting with `[-]` in the triage output, or in `scratch/triage.log` for a background run. A disk image must be mounted with `dfai-mount-evidence` first. A memory image needs `memory` in its path or a `.mem`, `.vmem` or `.lime` extension. |
| A Windows table is marked `timed out` in the triage summary | Each Windows table built with Dissect may take 30 minutes, which a large image can need more than. Run triage again on that image with a longer limit, for example `dfai-triage --case <case> --evidence <image> --dissect-timeout 120`, or `--dissect-timeout 0` for no limit. |
| An EC2 disk image does not mount | Run `dfai-mount-evidence` again and read its output. Many Linux instances use XFS or LVM. If the image still does not mount, Dissect can read it without a mount: run `target-info cases/<case>/images/<image>` to check. |
| The case directory is empty after a restart | Case volumes mount again at boot. If one did not, run the case's intake command from `terraform output cases`. It mounts the volume again and takes in no files twice. |
