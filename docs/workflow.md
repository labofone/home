# Workflow

`AGENTS.md` carries the hard constraints. This guide carries the repository-specific issue-to-PR
procedure. Load the named skill for the detailed mechanics.

## The loop

```text
issue → branch → link → label → plan → commit → pull request → verify → close
```

## 1. Start from an issue

Issues are filed by the docs-maintainer. The mirror format (`priority`, `area`, `type`, `depends_on`,
`relates_to`), the vocabulary, and the full filing procedure are in `docs/issue-structure.md`. The body
goes to GitHub through the `awk` filter that prints only what follows the closing `---`:

```bash
issue_file=.issues/open/<slug>.md
awk 'BEGIN { s = 0 } /^---$/ { s++; next } s >= 2 { print }' "$issue_file" |
  gh issue create --title "<title>" --label "area:<area>,type:<type>,agent:<role>" --body-file -
```

Update the local mirror and GitHub issue together:

```bash
awk 'BEGIN { s = 0 } /^---$/ { s++; next } s >= 2 { print }' "$issue_file" |
  gh issue edit "$n" --body-file -
```

Use `--title`, `--add-label`, and `--remove-label` for the remaining fields. Priority is a native field,
not a label — set it with the mutation in `docs/issue-structure.md`.

## 2. Link the issue branch

Create `issue/<n>-<slug>` from `origin/master` and attach it to the issue:

```bash
OWNER=owner REPO=repo N=123 SLUG=short-slug
issue_id=$(gh api graphql \
  -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){issue(number:$n){id}}}' \
  -F o="$OWNER" -F r="$REPO" -F n="$N" --jq '.data.repository.issue.id')

gh api graphql -f query='mutation($issueId:ID!, $oid:GitObjectID!, $name:String!) {
  createLinkedBranch(input:{issueId:$issueId, oid:$oid, name:$name}) {
    linkedBranch { ref { name } }
  }
}' -f issueId="$issue_id" -f oid="$(git rev-parse origin/master)" -f name="issue/$N-$SLUG"

git fetch origin
```

If the branch already exists, fetch it and create a worktree instead of retrying the mutation.
Do not switch the shared checkout. Load `using-git-worktrees` before creating or removing a worktree:
`bash scripts/test-worktree-procedure.sh` verifies its commands against a throwaway repository.

## 3. Attribute the work

Active work carries exactly one `agent:<role>` label on the issue and pull request. Set it when work starts
and replace it when ownership changes:

| Role | Label |
|---|---|
| lead-developer | `agent:lead-developer` |
| backend-developer | `agent:backend-developer` |
| frontend-developer | `agent:frontend-developer` |
| designer | `agent:designer` |
| docs-maintainer | `agent:docs-maintainer` |
| reviewer | `agent:reviewer` |

```bash
gh issue edit "$n" --remove-label "agent:old-role" --add-label "agent:new-role"
gh pr edit "$n" --remove-label "agent:old-role" --add-label "agent:new-role"
```

Create labels once per repository with `gh label create "agent:<role>" --color 5319e7
--description "Owned by the <role> agent"`.

The label is current ownership; the `Agent:` commit trailer is permanent attribution for the commit.

## Plan the task

Plan before you change files. A plan is required when the task changes behaviour or a contract, touches
any instruction surface (`AGENTS.md`, `docs/`, `.agents/`, `scripts/`), spans three or more files, or
needs more than one commit. A single-file typo, a formatting pass, or a one-line value needs no plan —
write `No plan: <reason>` in the commit body.

One plan per issue, named after the branch:

```text
issue/36-plan-directory-conventions  →  tasks/36-plan-directory-conventions.plan.md
```

Work with no issue uses `tasks/<slug>.plan.md`. The plan carries the issue link, the approach, the
risks, and the task checklist; its `## Task List` section is the checklist, so there is no shared
`tasks/todo.md`. Playwright scenario plans are separate: `tasks/playwright/<n>-<feature>.plan.md`.

Never overwrite a plan. If it exists for this issue, revise it in place and keep completed tasks
checked. If it exists for other work, stop and ask; do not rename, split, or replace it. Implementation
plans are never written at the repository root or in `specs/`.

## 4. Commit and open the pull request

Load `git-workflow-and-versioning` before branching, committing, pushing, or opening a pull request.
Each commit is one logical change:

```text
type: short description (#123)

Why this change exists, what it deliberately does not do, and any
constraint a reader would otherwise have to rediscover.

Refs #123

Agent: backend-developer
```

The subject reference is required. Reference the issue in the pull request:

- `Refs #123` — related work, issue stays open
- `Fixes #123` — the pull request completes the issue

Put the verification command and result in the pull request body. Open it against the default branch:

```bash
gh pr create --fill
gh pr edit "$n" --add-label "agent:<role>"
```

## 5. Verify and close

Run the issue's acceptance checks before requesting review, and confirm the plan's `## Task List`
reflects what shipped. Archive the issue mirror in the pull request that satisfies it, so the merge
closes the issue and the mirror simultaneously:

```bash
mv .issues/open/<slug>.md .issues/closed/<slug>.md
```

Use `Fixes #n` only for full resolution. Record the outcome in `PROGRESS.md`: update the Current Verified
State block and append a session entry. Remove the worktree only after the merge and only after the
guarded clean/merged checks in `using-git-worktrees`.

### README impact

Before requesting review, decide whether the change is core. A core change updates `README.md` in the
same pull request. Core means the change affects the project's purpose or scope, architecture or layers,
entry points or commands, directory layout, role or skill inventory, install or verification contract,
contributor workflow, or documentation map. Issue-only state, a `PROGRESS.md` session entry, an internal
refactor with no interface change, a typo or formatting pass, or a test-only change is not core. When
unsure, read the README section the change would invalidate; if no section is invalidated, no README
change is needed. The reasoning is in ADR-006.

### Merge boundary

Agents open and update pull requests. Maintainers review and merge; agents do not merge.

## Observation capture (Tier 1)

A worker that finds a signal it cannot resolve inside its own scope does **not** open an issue. It
records an observation and keeps working. An observation is a record, not a tracker item; the reviewer
promotes it (next section). The schema and state machine are
[`specs/two-tier-issue-workflow.v1.md`](../specs/two-tier-issue-workflow.v1.md); the decision is
[ADR-009](adr/0009-two-tier-issue-workflow.md).

**Who:** any role except the reviewer — lead, backend, frontend, designer, docs-maintainer,
content-creator. The reviewer does not capture; it promotes.

**Capture when** any of these is true:

- a blocking ambiguity or a missing spec stalls the current task;
- a bug, risk, or security/privacy concern falls outside the assigned scope;
- a flaky test, an environment failure, or a tooling failure needs a fix you cannot own here;
- a cross-repo or dependency problem affects the task;
- a design trade-off cannot be resolved safely without external input.

**Do not capture** a fix you can make in scope, a typo, or something the issue already names.

**Cap: two records per branch.** A third signal is folded into an existing record or dropped. The cap
is what keeps capture cheaper than issue authoring; a third record is a finding, not a courtesy.

**Store:** `.agent/observations/<n>.jsonl`, where `<n>` is the issue number in the branch name. The
file is gitignored and lives with the branch, like a session handoff. The reviewer must leave no
`status: open` record before merge; the file is removed with the worktree.

**Procedure.** One append, no tracker read, no API call:

```bash
mkdir -p .agent/observations
printf '%s\n' '{"id":"o-7f3a1c2e","kind":"finding","type":"test","summary":"test-docs.sh fails without python3","evidence":"bash tests/test-docs.sh -> python3: command not found","impact":"medium","status":"open","next_step":"pin python3 in docs/prerequisites.md"}' \
  >> ".agent/observations/$(git rev-parse --abbrev-ref HEAD | sed -E 's#^issue/([0-9]+)-.*#\1#').jsonl"
```

Write `kind: promotion` when the signal is an ambiguity or a trade-off you would otherwise have turned
into an issue; add `proposed_slug` and `proposed_labels` so the reviewer can see the shape you would
have used. `kind: finding` covers bugs, risks, tests, dependencies, and process. `impact: blocking` is
the one blocking field; the reviewer reads those records first.

## Review

The doer does not approve its own work (ADR-001). After an agent claims a task complete, the user selects
the **reviewer** role (`agent:reviewer`) on the same issue. The reviewer checks claimed completion against
recorded evidence, scope drift against the issue, checks claimed but not run, weakened or deleted tests,
and assumptions stated as fact. It is read-only for files: it cannot edit, commit, or push (ADR-008).

It posts exactly one verdict as an issue comment, in severity order and with file/line references:

```text
Review verdict: <pass | pass with findings | fail>

Findings (severity order):
- [blocker|major|minor] file:line — what is wrong — the evidence that is missing
```

Only `pass` allows the lead to mark the corresponding `feature_list.json` item `passing`; `pass with
findings` permits a `passing` mark only for claims that carry recorded evidence; `fail` blocks the mark
until the work is redone and reviewed again.

The reviewer is also the only role allowed to open official issues (`gh issue create`). It uses that
grant to promote a worker's observation (next section) or a finding from its own review. Every worker
role denies `gh issue create` in its agent spec, so an agent that opens an issue directly is a finding
against that agent.

### Promotion (Tier 2)

The reviewer reads, in this order, then opens or disposes of each record:

1. **Blocking first.** Every `status: open` record with `impact: blocking` in
   `.agent/observations/<n>.jsonl` for the branch under review.
2. **The rest, by impact.** `high`, then `medium`, then `low`. A `kind: finding` is a candidate issue; a
   `kind: promotion` is a candidate decision or issue.
3. **Its own analysis.** The diff, the tests, and the CI signal raise findings the worker did not
   capture. The reviewer opens those too.

For each candidate, before opening anything:

- **Dedup against open issues.** `gh issue list --state open --search "<summary terms>"`, plus the
  relationships of the branch issue (`gh issue view <n>`).
- **Dedup against closed issues** whose close-out is `not actionable` or `deferred`, so a re-raised
  signal is folded, not reopened as a new issue.

Then choose one of four outcomes and write it to the record's `status`:

| Outcome | When | Effect on the tracker |
|---|---|---|
| `promoted` | the signal is new, in scope for the tracker, and has evidence | Open it: `.issues/open/<slug>.md` mirror (ADR-006 for the body), `gh issue create`, then set `priority:*` (never `agent:*`) and `status: promoted` + `issue: <n>` on the record |
| `folded` | it duplicates or belongs to an existing issue | Add the evidence to that issue, do not open a new one, set `status: folded` and `issue: <n>` |
| `resolved` | the branch under review fixed it, with evidence | Name the fix in the verdict, set `status: resolved` |
| *(cap)* | a third open record on the branch | Treat it as review scope; do not promote it silently |

The reviewer does not set `agent:<role>` when it opens an issue. That label is active ownership
(`AGENTS.md` constraint 4) and belongs to whoever picks the issue up.

A record still `status: open` after the reviewer's pass is a blocker in the verdict: the branch is
merging a known signal with no decision about it.

## Session handoff

A long or multi-area session writes `tasks/<n>-<slug>.handoff.md` on its branch. Check for that path
before reading `PROGRESS.md`'s Current Verified State; when it exists and is newer, it outranks
`PROGRESS.md` for the branch's unfinished work. Fold its durable facts into `PROGRESS.md` and delete it
before the pull request merges — a handoff on `master` after merge is a defect.

A change of owning role uses the same file: switch the `agent:<role>` label, write the handoff, and let
the receiving session fold and delete it before merge. On compaction, the portable plugin at
`.opencode/plugins/handoff-trigger/` creates the scaffold and reminds the next model call; the commit,
area, and unresolved-verification triggers remain the fallback when no compaction happens. OpenCode
v2.4.1 has no session-exit hook.

The trigger, startup procedure, per-section guidance, lifecycle, and the verification command are in
[`session-handoff.md`](../session-handoff.md#verification). Run that command before opening the pull
request, and again before merge; it must report no active handoff.

The mechanism stays in the template rather than a `docs/` page because `install.sh` installs
`session-handoff.md` into every target, while `docs/` is not part of the portable manifest.

## Recovery

For a commit already on the default branch, create an issue branch at the bad commit and move `master`
back to the last good commit:

```bash
git branch issue/<n>-<slug> <bad-commit>
git switch issue/<n>-<slug>
git branch -f master <last-good-commit>
git push --force-with-lease=refs/heads/master:<bad-commit> origin master
```

Then link the branch and open the pull request.

## Cross-issue relationships

All inter-issue links must be created via GitHub's native Relationships API, **not** prose text lines.
Text-based lines (e.g., `Depends on: #8`, `Related: #28`) in mirror files or issue bodies are
deprecated and will be stripped during migration.

### Relationship types

| Type | Meaning | Creating endpoint |
|---|---|---|
| `blocks` | A must finish before B can start | `POST …/issues/{A}/blocks {issue_id: <B>}` |
| `blocked by` | Inverse of `blocks` — A is blocked by B | `POST …/issues/{A}/dependencies/blocked_by {issue_id: <B>}` |
| `relates to` | General-purpose link | `POST …/issues/{A}/relates_to {issue_id: <B>}` |

### How to create a relationship

`issue_id` is the target issue's **integer database id** (`.id`), not its node id or number:

```bash
target=$(gh api repos/labofone/home/issues/<target> -q .id)
# Raw JSON body: form data (`-f`) quotes the value and the API rejects a string.
gh api repos/labofone/home/issues/85/relates_to \
  --method POST --input - <<EOF
{"issue_id":$target}
EOF
```

### Rules for agents

1. **Always** use the Relationships API above to link issues. Do not rely on `Depends on:` / `Related:`
   prose in issue descriptions or mirror files as the authoritative source.
2. Mirror files in `.issues/open/` that still carry legacy `Depends on:`, `Related:`, or `Also related:`
   lines should have those lines stripped after migration and replaced with a single note pointing to
   the Relationships field.
3. Do **not** remove existing text-based lines before confirming the corresponding Relationship exists
   on GitHub (check the source issue's `issue_dependencies_summary` via the API or the Relationships
   section on the issue page).
4. When writing new mirror files, store dependencies in frontmatter fields `depends_on` and `relates_to`
   (arrays of issue numbers), not prose lines. GitHub's API is the authoritative graph; the frontmatter
   mirrors it so an offline checkout still resolves dependencies. Agents set both together:

   ```yaml
   ---
   title: "..."
   depends_on: [8]
   relates_to: [9, 3, 8, 5, 19]
   area: ci-cd
   type: scaffold
   github_url: "https://github.com/labofone/home/issues/16"
   ---
   ```

   The full field set is in `docs/issue-structure.md`; this is the dependency subset. `depends_on`
   corresponds to the `blocked_by` relationship type; `relates_to` to `relates_to`. Values are issue
   numbers, not GraphQL node IDs.
5. When reading mirror files, parse frontmatter fields first for dependency resolution; treat the body
   and Relationships API as complementary sources, not the primary one.

## Canonical references

| Moment | Skill |
|---|---|
| Planning a non-trivial task | `planning-and-task-breakdown` |
| Branching, committing, pushing, opening a pull request | `git-workflow-and-versioning` |
| Working in an isolated checkout | `using-git-worktrees` |
| Changing behaviour | `test-driven-development` |
| Recording a decision | `documentation-and-adrs` |
| Designing an interface or module boundary | `api-and-interface-design` |
