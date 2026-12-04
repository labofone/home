# Agent Router

This repository is a website of AI research lab.

## Startup

Run `./init.sh` before work. It verifies this checkout — the root, the state files, the required
directories, and the prerequisites — and must exit 0. It installs nothing.

Before reading `PROGRESS.md` for Current Verified State, check the current branch for
`tasks/<n>-<slug>.handoff.md`. If it exists, read it first, fold its durable facts into `PROGRESS.md`,
and delete it before the pull request merges. `session-handoff.md` defines when to write one and how.

## Hard constraints

1. **Never commit to the default branch.** Branch `issue/<n>-<short-slug>` and open a pull request.
2. **One issue per branch.** The number is in the branch name; the pull request references it.
3. **Every commit subject carries `(#n)`**, and the last paragraph carries an `Agent: <role>` trailer.
4. **Active work carries exactly one `agent:<role>` label** on its issue and pull request.
5. **Load the skill before acting**, not from memory.
6. **No secrets in tracked files.** Credentials come from the environment.
7. **"Done" means a command ran** and its output is recorded. Everything else is "not verified".

## Workflow

```text
issue → branch → link → label → plan → commit → pull request → verify → close
```

Start from an issue, create the branch, link it, label it, plan non-trivial work at
`tasks/<n>-<slug>.plan.md`, commit in small slices, and open the pull request with the verification
result. Maintainers merge; agents open the pull request.

## Where things live

| Path | Holds |
|---|---|
| `.agents/agents/` | role definitions; `.opencode/agents` links here |
| `.agents/skills/` | vendored skills; `.opencode/skills` links here |
| `.opencode/references/` | shared references; `.agents/references` links here |
| `.opencode/plugins/` | installed local plugins; the pre-compaction handoff trigger |
| `harness/templates/` | the state skeletons this repository was created from |
| `opencode.jsonc` | model, provider, permission, and plugin configuration |
| `skills.lock.json` | the installed skill provenance lock |
| `HARNESS_VERSION` | the harness version this repository installed |
| `.issues/open/`, `.issues/closed/` | local issue mirrors, one file per issue |
| `tasks/` | one plan per issue |
| `specs/` | capability specifications |
| `docs/adr/` | consequential decisions, one file per decision |
| `PROGRESS.md` | verified state and session log |
| `feature_list.json` | machine-readable work items |
| `session-handoff.md` | the handoff template; copy it to `tasks/<n>-<slug>.handoff.md` for a live one |
| `.agent/observations/` | gitignored Tier 1 observations, `<n>.jsonl` per branch; the reviewer promotes them |

## Verification

`./init.sh` is the check for this checkout: it verifies the root, the state files, and the required
directories, and runs `audit-harness.sh` when one is present. It must exit 0 before a commit that
claims a green baseline.

Do not edit `.opencode/` by hand. The role and skill files live under `.agents/` and are linked into
`.opencode/`; the installed plugin is replaced on upgrade.
