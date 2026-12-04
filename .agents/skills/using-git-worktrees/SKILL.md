---
name: using-git-worktrees
description: Use before changing files for an issue in this repository - creates, inspects, and removes the per-issue Git worktree that keeps each agent's checkout isolated
---

# Using Git Worktrees

Adapted from `obra/superpowers` v6.4.2 (`skills/using-git-worktrees`, MIT). The license and attribution
are in `.opencode/skills/ATTRIBUTION.md`. This version replaces the upstream consent prompt and
`.worktrees/` layout with this repository's rules.

## The rule

You cannot know whether another agent is working. Do not look for evidence that you are alone and do not
wait for it: isolation is unconditional. Before you change any file for an issue, that issue's branch must
be checked out in its own worktree. The shared checkout is shared whether or not you can see the other
agents using it. Do not stash, reset, or switch it to make room for yourself.

The only case where you do not create a worktree is when you are already inside a linked one (Step 0).

## Step 0: Are you already isolated?

```bash
GIT_DIR=$(cd "$(git rev-parse --git-dir)" && pwd -P)
GIT_COMMON=$(cd "$(git rev-parse --git-common-dir)" && pwd -P)
git rev-parse --show-superproject-working-tree 2>/dev/null
```

If `GIT_DIR` and `GIT_COMMON` differ and the last command printed nothing, you are in a linked worktree.
Verify `git branch --show-current` reports the issue's branch. If it does not, stop and report: the
worktree you inherited belongs to other work, and switching it would disturb whoever is using it. If it
does, stay there and do not nest another worktree. Otherwise you are in the shared checkout and must
create one.

## Step 1: Create the worktree

The branch is `issue/<n>-<slug>` and the directory is `../harness-issue-<n>`, a sibling of the repository.
The sibling path leaves the shared checkout untouched and makes the mapping obvious in `git worktree list`.

After the linked branch exists (`docs/workflow.md` §2) and `git fetch origin` has run, prefer the harness's
native tool:

1. `tools.opencode.worktree_create({name: "issue-<n>"})`, then move the session to the returned directory
   with `tools.opencode.session.move` and verify `git branch --show-current` reports `issue/<n>-<slug>`.
2. If no native tool is available, use Git:

   ```bash
   git worktree add "../harness-issue-$N" "issue/$N-$SLUG"
   ```

`git worktree add <path> <branch>` is resumable: it creates the local branch with tracking when only the
remote branch exists, and it reuses the local branch when that already exists. Git refuses when the branch
is checked out in another worktree; that refusal is the protection. Stop and report it — never fall back
to the shared checkout.

The harness does not preserve `cd` between shell calls. After creation, move the session
(`tools.opencode.session.move`) or pass the worktree path as `workdir` on every command.

If creation is blocked by a sandbox or permission error, stop and report. Working in the shared checkout
is not a fallback.

### Dependent work

For issue `$M` that depends on upstream issue `$N`, branch from the upstream tip and do not track it:

```bash
git worktree add --no-track -b "issue/$M-$M_SLUG" "../harness-issue-$M" "origin/issue/$N-$SLUG"
```

`--no-track` matters: without it the new branch's upstream is `origin/issue/$N-$SLUG`, so `git push`
either fails under `push.default=simple` or writes your commits to issue N's branch. When publishing:

```bash
git push -u origin "issue/$M-$M_SLUG"
```

Never check out a branch that another worktree already has.

## Step 2: Verify the baseline

Run the repository's verification command (the command the issue names, or the documented equivalent)
before changing anything. A failing baseline is reported before the change, not blamed on it.

## Step 3: Inspect

```bash
git worktree list
git worktree list --porcelain
```

The columns are the working directory, the commit, and the checked-out branch in `[brackets]`;
`(detached HEAD)` replaces the branch. Scripts should read `--porcelain`, where the branch appears as
`branch refs/heads/<name>`.

## Step 4: Remove, only after the merge

Verify the target, then remove without force:

```bash
git fetch origin
WTREE="../harness-issue-$N"
BRANCH="issue/$N-$SLUG"

test "$(git -C "$WTREE" rev-parse --abbrev-ref HEAD)" = "$BRANCH" \
  || { echo "target mismatch: keep the worktree"; exit 1; }
test -z "$(git -C "$WTREE" status --porcelain)" \
  || { echo "dirty: keep the worktree"; exit 1; }
git merge-base --is-ancestor "$BRANCH" origin/master \
  || { echo "unmerged: keep the worktree"; exit 1; }

git worktree remove "$WTREE"   # never --force, never rm -rf
git branch -d "$BRANCH"        # -d refuses if the branch is not merged
```

Each guard covers a distinct mistake. The branch assertion stops a mismatched `WTREE`/`BRANCH` pair from
removing another issue's checkout. The dirty check protects uncommitted work. The ancestry check protects
unmerged commits. If any guard fails, stop and leave the worktree in place.

If you moved the session into the worktree, move it back to the shared checkout before starting another
issue.

## Shared files

`skills.lock.json`, ADRs, and configuration are merge points, not coordination points. Keep edits minimal,
rebase on `origin/master` before opening the pull request, and resolve conflicts in the pull request. You
do not need to know who else edited them; the branch and the pull request are the coordination.

## Integration order

For whoever integrates, not for coordination between working agents: merge upstream branches before their
dependents, then by descending priority, then by oldest open pull request. The pull request list is the
evidence; no agent has to know what another agent is doing.

## Common rationalizations

| Excuse | Reality |
|---|---|
| "No one else is working, so the shared checkout is fine" | You cannot know that. Isolation is unconditional. |
| "I'll switch branches in the shared checkout" | `git switch` mutates the checkout every other agent may be using. Create a worktree. |
| "`git worktree add -b` is one step" | `-b` fails when the branch already exists, and it makes a dependent branch track the wrong upstream. Use the resumable form. |
| "`--force` saves time" | Force removal discards uncommitted work. A failed guard is information, not an obstacle. |
| "I'll clean up later" | Stale worktrees hide branches and make `git worktree list` lie about what is active. Remove after merge. |
