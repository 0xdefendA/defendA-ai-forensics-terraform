# dfai reference

`dfai` is the command-line AI agent harness for digital forensics and incident response installed on the defendA AI Forensics AMI. It works with the LLM provider you configure. This page covers how it handles data, its agents, and its configuration. For a walk-through of a whole case, see the [user guide](user-guide.md).

## Data handling

`dfai` runs on the workstation and keeps case data there, except for what you send to the services you configure.

- **Telemetry:** none. Logs are written only to local files under `~/.dfai/logs`.
- **Updates:** `dfai` never updates itself. New versions ship with new versions of the AMI.
- **Network connections:** `dfai` connects only to:
  - the LLM provider you log in to, which receives your prompts and the content the agents read
  - MCP servers you add
  - URLs an agent requests with its fetch tool

Treat the LLM provider as a recipient of case data. Choose a provider and account whose data retention terms fit your case handling requirements.

## Commands

```bash
dfai provider login              # log in to an LLM provider
dfai                             # start an interactive session
dfai -p "Summarize the files in this directory"   # run one prompt and exit
dfai --help                      # all commands
```

Inside a session, `dfai list commands` lists the commands available.

## Forensic agents

`dfai` includes four agents that work as a team. A session starts with the case lead.

| Agent | Command | Role |
|---|---|---|
| `forensic-investigator` | `:lead` | Case lead. Maintains the case report and timeline, and delegates missions to the specialists. It has no shell and runs no forensic tools. |
| `data-analyst` | `:analyst` | Runs SQL with the `query` tool over Parquet, JSON Lines and CSV data extracted from the evidence. |
| `sniper-forensics` | `:sniper` | Runs the forensic tools installed on the workstation (for example the Sleuth Kit, Plaso and Volatility) to extract and parse specific artifacts. |
| `case-reviewer` | — | Tests a draft conclusion against the evidence before the case lead presents it as final. It looks for unsupported claims and other explanations, and returns a verdict with objections. |

The case lead hands work to a specialist as a mission card, a Markdown file with one objective and a tool-call budget. Every agent records hard facts in a shared facts file that all agents read before they start. The built-in skills `delegating-mission-cards-sop` and `shared-facts-sop` describe both procedures.

The agents use this layout below the directory where `dfai` runs, which is `/srv/dfai` on the workstation:

| Path | Contents |
|---|---|
| `cases/<case>/images/` | Source evidence. The agents treat it as read-only. |
| `cases/<case>/docs/case_report.md` | The case report, with a UTC timeline mapped to MITRE ATT&CK, written for readers outside the investigation |
| `cases/<case>/docs/case_status.md` | The lead's working record: current state, leads and their status, reviews and objections, and report corrections |
| `cases/<case>/docs/shared_facts.md` | Facts shared by all agents |
| `cases/<case>/docs/missions/` | Mission cards and their audit trails |
| `cases/<case>/scratch/` | Extracted and parsed data, and `iocs.jsonl` with one indicator per line |

## Models per agent

By default every agent uses the session model. To give an agent its own model, add an `[agents.<id>]` section to `~/.dfai/.dfai.toml`. Either key can be left out:

```toml
[agents.data-analyst]
provider_id = "cerebras"
model_id = "gpt-oss-120b"
```

Environment variables work too. Write the agent ID with underscores, because variable names cannot contain hyphens:

```bash
DFAI_AGENTS__DATA_ANALYST__MODEL_ID=gpt-oss-120b dfai
```

### Hugging Face routing

The `huggingface` provider uses the Hugging Face router with your Hugging Face access token. Log in with `dfai provider login`, or set `HF_TOKEN`. The router sends each request to one of the downstream providers that serve the model. The model list includes each model that has at least one live provider with tool support, in these forms:

| Model ID | Provider used |
|---|---|
| `openai/gpt-oss-120b` | Chosen by Hugging Face |
| `openai/gpt-oss-120b:fastest` | The provider with the highest throughput |
| `openai/gpt-oss-120b:cheapest` | The lowest-priced provider |
| `openai/gpt-oss-120b:groq` | Always the named provider |

The model list shows the context length, throughput and price for each named provider. For `:fastest`, `:cheapest` and the plain model ID, it shows the smallest context length among the providers the request can reach.

To stay within one provider's rate limits, use `:cheapest`, or name a different provider for the agents that make the most requests:

```toml
[agents.data-analyst]
provider_id = "huggingface"
model_id = "openai/gpt-oss-120b:groq"
```

## Customizing agents

To change an agent's prompt, tools or limits, export its definition, edit it, and save it in `~/.dfai/agents/` or in `.dfai/agents/` below the directory where you run `dfai`. A definition with the same `id` replaces the built-in agent. A definition with a new `id` adds a separate agent.

```bash
dfai agent export data-analyst -o ~/.dfai/agents/data-analyst.md
```

The [user guide](user-guide.md#optional-customize-an-agent) covers this step by step, including how to add a new agent the case lead can delegate to.

## Configuration

`dfai` stores its configuration and data in `~/.dfai`. Set `DFAI_CONFIG` to use a different directory.

| Path | Contents |
|---|---|
| `~/.dfai/.dfai.toml` | Global configuration |
| `~/.dfai/agents/` | Custom agents available in every directory |
| `~/.dfai/skills/` | Custom skills available in every directory |
| `~/.dfai/commands/` | Custom commands available in every directory |
| `~/.dfai/logs/` | Log files |
| `.dfai/agents/`, `.dfai/skills/`, `.dfai/commands/` | Agents, skills and commands for the current directory only |
| `/usr/local/share/dfai/skills/`, `/usr/local/share/dfai/agents/` | Skills and agents installed on the AMI for every user, including the forensic skill pack. Set `DFAI_SYSTEM_DIR` to use a different directory. |

When two skills or agents share a name, the more specific location wins: the current directory, then `~/.agents/skills` (skills only), then `~/.dfai`, then the system directory, then the built-in ones.

Use the `config` command to read and change settings:

```bash
dfai config list
dfai config set model <provider_id> <model_id>
dfai config path
```

Override any setting for one run with a `DFAI_` environment variable. Separate nested keys with a double underscore:

```bash
DFAI_SESSION__MODEL_ID=<model_id> dfai
```

### Terminal colors

Code is highlighted for a dark terminal background. Set `DFAI_THEME=light` for a light background, or `DFAI_THEME=auto` to ask the terminal for its background color. Asking is off by default because over slow connections, such as AWS Session Manager, the terminal's answer can arrive late and appear as stray characters at the prompt.

Commands that agents run get `NO_COLOR=1`, so tools write plain text.

## Licenses

`dfai` is derived from [ForgeCode](https://github.com/tailcallhq/forgecode) and licensed under the Apache License, Version 2.0. The license, the notice and the licenses of bundled dependencies are installed with it on the AMI.
