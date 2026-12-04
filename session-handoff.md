# Session Handoff

Status: inactive
Updated: never

A handoff carries the unfinished, branch-local state of one session to the next session on the same
branch. It is not project status: `PROGRESS.md` remains authoritative for what the project has verified.
The repository-root copy of this file is both the template and the mechanism. Never activate the root
copy in place — copy it to the branch-scoped path below and set the status there.

## When to create a handoff

Create one when **any** of these is true and the issue's acceptance criteria are not yet met:

1. **Three commits or tasks.** Three commits is the observable proxy for three tasks:
   `git rev-list --count origin/master..HEAD` prints `3` or more.
2. **Three areas.** The branch touches three or more distinct top-level paths:
   `git diff --name-only origin/master...HEAD | cut -d/ -f1 | sort -u | wc -l` prints `3` or more.
3. **Unresolved verification.** A required check fails and the session ends before it is fixed or
   explained. The failing command and its output go in **Broken**.
4. **An explicit boundary.** A signal says the session is ending, compacting, or changing owner before
   the issue is done: the user asks for a handoff, the runtime's pre-compaction hook fires, or the
   agent is about to switch the `agent:<role>` label. The hook is a reliable compaction signal; do not
   infer a future compaction from a guess about remaining context.

Wall-clock time is not a trigger: a fresh session cannot observe how long the previous one ran. Do not
create a handoff for a finished issue, a single-file typo, or a session that can finish in one more step.

### Runtime trigger (OpenCode)

`.opencode/plugins/handoff-trigger/` is a dependency-free local plugin that registers OpenCode's
`compaction` and `context` session hooks. When a session on a branch with pending work compacts, it
writes the scaffold at `tasks/<n>-<slug>.handoff.md` and injects a reminder into the next model call.
It never overwrites an existing handoff and never blocks compaction.

The scaffold is a starting point, not a finished handoff: fill every section marked "Not recorded by
the hook" from the compaction summary and the working tree, then commit it. If the hook is absent, or
the runtime does not support the V2 session hooks, the commit, area, and verification triggers and the
startup check below are unchanged. OpenCode v2.4.1 exposes no session-exit hook, so a session that
ends without compacting still relies on an explicit request or those triggers.

## Startup: the next session

1. Derive the path from the branch. For `issue/<n>-<slug>`, the handoff is
   `tasks/<n>-<slug>.handoff.md` (replace `issue/` with `tasks/` and append `.handoff.md`). For a branch
   without an issue number, use `tasks/<slug>.handoff.md`.
2. Check that path **before** reading `PROGRESS.md`'s Current Verified State. `./init.sh` does not check
   it; the check is yours.
3. If it exists, read it first. It outranks `PROGRESS.md` for this branch's unfinished work when its
   `Updated` date is newer than the newest `PROGRESS.md` date. `PROGRESS.md` still outranks it for
   project-wide verified facts. If the handoff is older, trust `PROGRESS.md`, confirm its durable facts
   are already folded, and delete it. If the pre-compaction hook created it, treat it as a scaffold and
   fill any section still marked "Not recorded by the hook" before folding.
4. Fold the durable outcome into `PROGRESS.md` (a session entry, and the Current Verified State block if
   the state changed), then delete the handoff. Do this before the pull request merges.
5. If no handoff exists, proceed with `PROGRESS.md` as usual.

### Role handoff

Changing the owning role is a handoff, not a new issue. The sending session writes the handoff, sets
`Next` to the receiving role and its first action, switches the `agent:<role>` label on the issue and
pull request, and stops. The receiving session checks the same path, reads the handoff before
`PROGRESS.md`, folds durable facts, deletes the handoff, and continues. The pull request may stay open
while ownership changes; the handoff must be gone before merge. If the receiving role cannot write the
branch, it folds the facts into its report and returns ownership to a role that can delete the file.

## Lifecycle

1. **Create** when a trigger fires: copy this file to the path above and set `Status: active` and
   `Updated: YYYY-MM-DD`, or accept the scaffold the pre-compaction hook writes and fill it.
2. **Populate and commit** before the session ends, not later. A handoff written from memory after the
   fact is missing the command output that makes it useful. Commit it so a fresh session in another
   worktree can see it; the deletion is a later commit.
3. **Fold** durable facts into `PROGRESS.md` as soon as they are verified; do not wait for the next
   session. The handoff holds only what is still unfinished.
4. **Delete** the handoff before the pull request merges. Prefer deleting it before opening the pull
   request; if a role handoff or review keeps the pull request open, the receiving session deletes it
   in the same branch before merge. Never merge a pull request that carries a handoff. A handoff on
   `master` after merge is a defect: fold and delete it in a follow-up pull request.

## What each section holds

- **Verified** — what actually ran and what it returned, one line per check, as `command → result`.
  Anything not run belongs in **Broken** or **Next**, never here.
- **Changed** — files and behaviour, one line each. Name an adjacent area you deliberately did not
  touch when a reader might assume you did.
- **Broken** — one entry per failure: the exact command, the exact error or exit code, and what was
  tried. "Does not work" without a command is not an entry. Fold a failure into `PROGRESS.md` as soon
  as it is fixed; leave it here only while it is unresolved.
- **Next** — one next action, specific enough to start without this transcript. Name the issue and the
  first command. Fold it into `PROGRESS.md` when it becomes the project's next action.
- **Commands** — copy-pasteable commands, one per line. Include `cd <path>` when the working directory
  is not the repository root. No placeholders that require the previous transcript.

## Verification

Run this from the repository root before opening or merging the pull request. It fails while any
handoff remains on the branch, and it also fails on `master` if a stale handoff was committed:

```bash
branch=$(git branch --show-current)
case "$branch" in
  issue/*) handoff="tasks/${branch#issue/}.handoff.md" ;;
  *) handoff="" ;;
esac
found=""
if [ -n "$handoff" ] && [ -f "$handoff" ]; then found="$handoff"; fi
if [ -z "$found" ]; then
  for f in tasks/*.handoff.md; do
    if [ -e "$f" ]; then found="$f"; break; fi
  done
fi
if [ -n "$found" ]; then
  printf 'active handoff: %s\nRead it, fold durable facts into PROGRESS.md, then delete it before merge.\n' "$found" >&2
  exit 1
fi
printf 'no active handoff for %s\n' "${branch:-detached HEAD}"
```

## Handoff

In a live handoff, keep the sections below and replace each placeholder with the entry.

### Verified

### Changed

### Broken

### Next

### Commands
