// Pure logic for the pre-compaction handoff trigger.
//
// The OpenCode plugin in index.js supplies the hook context; this module owns
// the branch-to-path rule, the git facts, and the scaffold text so it can be
// tested without a running server.

import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

const MAX_COMMITS = 10;
const MAX_FILES = 10;
const MAX_PLAN_ITEMS = 5;
const BASE_REFS = ["origin/master", "master", "origin/main", "main"];

function defaultBase(root) {
  const remoteHead = git(root, ["symbolic-ref", "--quiet", "refs/remotes/origin/HEAD"]);
  if (remoteHead) {
    const ref = remoteHead.replace(/^refs\/remotes\//, "");
    if (git(root, ["rev-parse", "--verify", "--quiet", ref]) !== null) return ref;
  }
  return BASE_REFS.find((ref) => git(root, ["rev-parse", "--verify", "--quiet", ref]) !== null) ?? null;
}


function git(cwd, args) {
  try {
    return execFileSync("git", args, {
      cwd,
      encoding: "utf8",
      stdio: ["ignore", "pipe", "ignore"],
    }).trim();
  } catch {
    return null;
  }
}

function lines(text) {
  return text
    ? text
        .split("\n")
        .map((line) => line.trimEnd())
        .filter(Boolean)
    : [];
}

// `git status --porcelain` v1 prefixes two status columns and a space. A rename
// renders as `R  old -> new`; the new path is the one a reader needs.
function statusPaths(status) {
  return lines(status)
    .map((line) => {
      const raw = line.slice(3).trim();
      const arrow = raw.lastIndexOf(" -> ");
      return (arrow === -1 ? raw : raw.slice(arrow + 4)).replace(/^"|"$/g, "");
    })
    .filter(Boolean);
}

// issue/<n>-<slug> is the harness branch convention; issue/<n> is the fallback.
// The hook writes nothing on master or a detached HEAD. A non-issue branch uses
// the startup procedure's tasks/<slug>.handoff.md fallback.
export function handoffPathForBranch(branch) {
  if (!branch || branch === "HEAD") return null;
  const issue = /^issue\/(\d+)(?:-(.+))?$/.exec(branch);
  if (issue) return `tasks/${issue[1]}${issue[2] ? `-${issue[2]}` : ""}.handoff.md`;
  const named = /^[a-z][a-z0-9-]*\/(.+)$/.exec(branch);
  if (named) return `tasks/${named[1].replaceAll("/", "-")}.handoff.md`;
  return null;
}

export function collectFacts({ directory, now = new Date() } = {}) {
  if (!directory) return { ok: false, reason: "no-directory" };

  const root = git(directory, ["rev-parse", "--show-toplevel"]);
  if (!root) return { ok: false, reason: "not-a-worktree" };

  const branch = git(root, ["rev-parse", "--abbrev-ref", "HEAD"]);
  if (!branch || branch === "HEAD") return { ok: false, reason: "detached" };

  const handoffPath = handoffPathForBranch(branch);
  if (!handoffPath) return { ok: false, reason: "branch" };

  const base = defaultBase(root);
  const ahead = base ? parseInt(git(root, ["rev-list", "--count", `${base}..HEAD`]) ?? "0", 10) || 0 : 0;
  const subjects = base ? lines(git(root, ["log", "--format=%s", `${base}..HEAD`])) : [];
  const committed = base ? lines(git(root, ["diff", "--name-only", `${base}...HEAD`])) : [];
  const dirty = statusPaths(git(root, ["status", "--porcelain"]));
  const areas = [...new Set([...committed, ...dirty].map((path) => path.split("/")[0]).filter(Boolean))];

  // The plan is the best available source for Next while the session is
  // compacting; the agent replaces it with the summary's next action.
  const planFile = join(root, handoffPath.replace(/\.handoff\.md$/, ".plan.md"));
  const planItems = existsSync(planFile)
    ? readFileSync(planFile, "utf8")
        .split("\n")
        .map((line) => /^\s*-\s*\[ \]\s*(.+?)\s*$/.exec(line))
        .filter(Boolean)
        .map((match) => match[1])
        .slice(0, MAX_PLAN_ITEMS)
    : [];

  return {
    ok: true,
    root,
    branch,
    handoffPath,
    absolutePath: join(root, handoffPath),
    base,
    ahead,
    subjects: subjects.slice(0, MAX_COMMITS),
    committed: committed.slice(0, MAX_FILES),
    dirty: dirty.slice(0, MAX_FILES),
    areas,
    planItems,
    hasWork: ahead > 0 || dirty.length > 0,
    now,
  };
}

export function renderHandoff(facts) {
  const date = (facts.now instanceof Date ? facts.now : new Date()).toISOString().slice(0, 10);
  const changed = [];
  if (facts.subjects.length) changed.push(...facts.subjects.map((subject) => `- commit: ${subject}`));
  if (facts.dirty.length) changed.push(...facts.dirty.map((path) => `- uncommitted: ${path}`));
  if (!changed.length) changed.push("- Not recorded by the hook.");

  const next = facts.planItems.length
    ? facts.planItems.map((item) => `- ${item}`)
    : ["- Read the compaction summary and name the next action."];

  return [
    "# Session Handoff",
    "",
    "Status: active",
    `Updated: ${date}`,
    `Branch: ${facts.branch}`,
    "Trigger: pre-compaction (OpenCode hook)",
    `Base: ${facts.base ?? "none"}`,
    "",
    "This file was created by `.opencode/plugins/handoff-trigger` when the session compacted.",
    "Fill it from the compaction summary and the working tree, commit it, and delete it after its",
    "facts are folded into `PROGRESS.md` and before the pull request merges. Guidance:",
    "`session-handoff.md`.",
    "",
    "## Handoff",
    "",
    "### Verified",
    "- Not recorded by the hook; copy the checks and results from the compaction summary.",
    "",
    "### Changed",
    ...changed,
    "",
    "### Broken",
    "- Not recorded by the hook; copy any failing command and its output from the summary.",
    "",
    "### Next",
    ...next,
    "",
    "### Commands",
    "- `git status --short`",
    "- `./init.sh`",
    "",
  ].join("\n");
}

// Compaction is the explicit boundary, so any pending work is enough. The
// 3-commit/3-area rules remain the fallback when no boundary fires. A clean
// branch at the base commit has nothing to hand off.
export function createHandoff({ directory, now = new Date() } = {}) {
  const facts = collectFacts({ directory, now });
  if (!facts.ok) return { created: false, reason: facts.reason };
  if (!facts.hasWork) return { created: false, reason: "no-work", path: facts.handoffPath, facts };
  if (existsSync(facts.absolutePath)) {
    return { created: false, exists: true, path: facts.handoffPath, facts };
  }

  mkdirSync(dirname(facts.absolutePath), { recursive: true });
  try {
    writeFileSync(facts.absolutePath, renderHandoff(facts), { flag: "wx" });
  } catch (error) {
    if (error && error.code === "EEXIST") {
      return { created: false, exists: true, path: facts.handoffPath, facts };
    }
    throw error;
  }
  return { created: true, exists: false, path: facts.handoffPath, facts };
}

export function summaryInstruction(result) {
  if (!result?.path) return null;
  if (result.exists) {
    return `An active session handoff already exists at \`${result.path}\`. Preserve in this summary the branch, uncommitted files, the next planned step, and any failing command with its output, so the handoff can be updated.`;
  }
  return `A session handoff was created at \`${result.path}\`. Preserve in this summary the current branch, uncommitted files, the next planned step, and any failing command with its output; the next session reads the handoff before PROGRESS.md.`;
}

export function reminderFor(result) {
  if (!result?.path) return null;
  if (result.exists) {
    return `An active session handoff exists at \`${result.path}\`. Before continuing, read it and update Verified, Changed, Broken, Next, and Commands from the compaction summary and the working tree, then commit it. Fold its facts into PROGRESS.md and delete it before merge.`;
  }
  return `The pre-compaction hook created \`${result.path}\`. Before continuing, read it and fill Verified, Changed, Broken, Next, and Commands from the compaction summary and the working tree, then commit it. Fold its facts into PROGRESS.md and delete it before merge.`;
}
