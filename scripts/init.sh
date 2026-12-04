#!/usr/bin/env bash
# init.sh — verify this checkout is ready for agent work.
#
#   ./init.sh             Verify the root, state files, prerequisites, and audit.
#   ./init.sh --dry-run   Report the directories it would create; write nothing.
#
# This file is installed into a target repository by the harness. It verifies
# that checkout only: it creates missing empty local directories, checks the
# tracked state files, and runs the harness audit when present. It does not
# install, seed state, or touch GitHub.
#
# Exit: 0 ready, 1 broken baseline, 2 usage.

set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "$ROOT"

DRY_RUN=0
NO_AUDIT=0
STRICT=0
QUIET=0
WARNINGS=0
MISSING=0

# Files the harness installs. They are tracked, so a fresh clone has them; a
# missing file is a broken baseline, not something this script reconstructs.
REQUIRED_FILES='AGENTS.md
PROGRESS.md
feature_list.json
session-handoff.md
opencode.jsonc
skills.lock.json
HARNESS_VERSION'

usage() {
  cat <<'EOF'
Usage: ./init.sh [--dry-run] [--no-audit] [--strict] [--quiet] [--help]

Verifies this checkout is ready for agent work. It creates missing empty local
directories, checks the installed state files, and runs the harness audit when
one is present. It never writes a file, never touches GitHub, and never
installs anything.

Flags:
  --dry-run   Print the directories that would be created; write nothing.
  --no-audit  Skip the audit-harness.sh run.
  --strict    Treat warnings as failures (missing optional tools, missing audit).
  --quiet     Print only warnings and failures.
  --help      Show this help.

Exit codes: 0 ready, 1 broken baseline, 2 usage.

Requires bash, git, python3, and the agent runtime. The audit is looked up at
$HARNESS_AUDIT, ./audit-harness.sh, harness/audit/audit-harness.sh,
scripts/audit-harness.sh, or tools/audit-harness.sh.
EOF
}

ok()   { [ "$QUIET" = 1 ] || printf '[ok] %s\n' "$*"; }
info() { [ "$QUIET" = 1 ] || printf '%s\n' "$*"; }
warn() { WARNINGS=$((WARNINGS + 1)); printf '[warn] %s\n' "$*" >&2; }
fail() { printf '[fail] %s\n' "$*" >&2; }
die()  { printf '[fail] %s\n' "$*" >&2; exit 1; }
usage_error() {
  printf 'init.sh: %s\n' "$*" >&2
  printf 'Try ./init.sh --help.\n' >&2
  exit 2
}

preflight() {
  command -v git >/dev/null 2>&1 || die "git is required"
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "not inside a git work tree: $ROOT"
  command -v python3 >/dev/null 2>&1 || die "python3 is required"
  command -v mkdir >/dev/null 2>&1 || die "mkdir is required"
  ok "baseline tools present"
  local tool
  for tool in gh opencode node; do
    if command -v "$tool" >/dev/null 2>&1; then
      ok "$tool present"
    else
      warn "$tool not found (optional for local work)"
    fi
  done
}

ensure_dirs() {
  local d
  for d in .issues/open .issues/closed tasks specs docs/adr; do
    if [ -d "$d" ]; then
      ok "directory $d exists"
      continue
    fi
    if [ "$DRY_RUN" = 1 ]; then
      info "[dry] would create directory $d"
      continue
    fi
    mkdir -p "$d"
    ok "created directory $d"
  done
}

verify_files() {
  local f
  MISSING=0
  for f in $REQUIRED_FILES; do
    if [ -f "$f" ]; then
      ok "file $f exists"
      continue
    fi
    fail "missing required file: $f (restore it from git, or reinstall the harness)"
    MISSING=1
  done
  [ "$MISSING" = 0 ]
}

find_audit() {
  local candidate
  for candidate in \
    "${HARNESS_AUDIT:-}" \
    "$ROOT/audit-harness.sh" \
    "$ROOT/harness/audit/audit-harness.sh" \
    "$ROOT/scripts/audit-harness.sh" \
    "$ROOT/tools/audit-harness.sh"; do
    [ -n "$candidate" ] || continue
    if [ -f "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

run_audit() {
  if [ "$NO_AUDIT" = 1 ]; then
    info "audit skipped (--no-audit)"
    return 0
  fi
  local audit
  if ! audit=$(find_audit); then
    warn "no audit-harness.sh found; the check was not run"
    return 0
  fi
  if [ "$DRY_RUN" = 1 ]; then
    info "[dry] would run audit: $audit"
    return 0
  fi
  info "audit: $audit"
  if bash "$audit" "$ROOT"; then
    ok "audit passed"
    return 0
  fi
  fail "audit failed"
  return 1
}

print_next() {
  info ""
  info "Next:"
  info "  opencode"
  info "  gh issue list --state open --limit 20"
}

main() {
  preflight
  ensure_dirs
  verify_files || exit 1
  run_audit || exit 1
  print_next

  if [ "$STRICT" = 1 ] && [ "$WARNINGS" -gt 0 ]; then
    printf '[fail] %s warning(s) treated as failures by --strict\n' "$WARNINGS" >&2
    exit 1
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run)  DRY_RUN=1; shift ;;
    --no-audit) NO_AUDIT=1; shift ;;
    --strict)   STRICT=1; shift ;;
    --quiet)    QUIET=1; shift ;;
    --help|-h)  usage; exit 0 ;;
    *) usage_error "unknown option: $1" ;;
  esac
done

main
