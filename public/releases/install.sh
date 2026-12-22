#!/usr/bin/env bash
# install.sh — install the agent harness into a target git work tree.
#
#   curl -fsSL <release>/install.sh | bash      # one step, latest release
#   ./install.sh [--target DIR] [--release [TAG] | --archive FILE | --source DIR]
#                [--version V] [--project-name NAME]
#                [--project-description TEXT] [--repository-url URL]
#                [--force] [--dry-run]
#
# Copies the portable layer (roles, skills, references, plugins, locked
# configuration, templates) at a pinned version into DIR. The layer comes from
# the published release site (--release, the default for a standalone or piped
# installer), a release archive (--archive), or a checkout (--source). It links
# the OpenCode directories, creates the target's own state skeletons only when
# they are absent, and writes HARNESS_VERSION. It never copies this
# repository's state or development assets, never runs the target's init.sh,
# and leaves no download behind in the target.
#
# Every install records an install manifest (.harness/manifest.json). An upgrade
# reconciles a diverged portable layer by checksum-gated three-way merge: local
# edits are kept, upstream changes are applied, and a genuine conflict refuses
# the upgrade (exit 1) leaving the target untouched. See ADR-0017.
#
# The boundary is docs/adr/0004-script-boundaries.md; the consumption model is
# docs/adr/0005-portable-layer-consumption.md; the release artifact and its
# workflow are docs/adr/0010-release-artifacts-and-workflow.md; upgrade
# reconciliation is docs/adr/0017-reconcile-diverged-portable-files.md.
#
# Exit: 0 installed, 1 failed (including an upgrade conflict), 2 usage,
# 3 archive could not be extracted.

set -euo pipefail

# When the script is piped (curl | bash) BASH_SOURCE is empty; SELF_DIR must
# stay empty so the default mode fetches a release instead of installing from
# the current directory.
SELF_PATH=${BASH_SOURCE[0]:-}
if [ -n "$SELF_PATH" ] && [ -f "$SELF_PATH" ]; then
  SELF_DIR=$(cd "$(dirname "$SELF_PATH")" && pwd)
else
  SELF_DIR=""
fi

# The public distribution site. Release assets are published under
# public/releases/ in labofone/home, which GitHub Pages serves at this base.
RELEASE_BASE=${HARNESS_RELEASE_BASE:-https://labofone.github.io/home/releases}

TARGET="."
SOURCE=""
SOURCE_GIVEN=0
ARCHIVE=""
RELEASE=""
RELEASE_GIVEN=0
EXTRACT_DIR=""
EXTRACT_TOP=""
VERSION=""
DRY_RUN=0
FORCE=0
PROJECT_NAME="${TARGET_PROJECT_NAME:-}"
PROJECT_DESCRIPTION="${TARGET_PROJECT_DESCRIPTION:-}"
REPOSITORY_URL="${TARGET_REPOSITORY_URL:-}"
WORKTREE_SLUG=""
AGENTS_CREATED=0

# Upgrade reconciliation state (ADR-0017). The manifest is target-side installer
# state; PREV_VERSION is the version it recorded; STAGE_DIR holds merge results
# computed before any target write so a conflict can refuse the upgrade atomically.
MANIFEST_PATH=""
PREV_VERSION=""
HAS_MANIFEST=0
STAGE_DIR=""
ANCESTOR_SITE_VERSION=""
ANCESTOR_SITE_TREE=""
CONFLICT_FILES=()
MERGED_FILES=()
KEEP_FILES=()
PRUNE_FILES=()
KEPTDEL_FILES=()
AGENTS_STATUS=""

# Temporary directories to remove on exit. A release download and its
# extraction live here, never in the target.
CLEANUP=()
cleanup() {
  local d
  for d in ${CLEANUP[@]+"${CLEANUP[@]}"}; do
    rm -rf "$d" || true
  done
}
trap cleanup EXIT

# The closed portable manifest. Nothing outside these paths is installed.
PORTABLE_DIRS='.agents/agents
.agents/shared
.agents/skills
.opencode/references
.opencode/plugins
harness/templates'
PORTABLE_FILES='opencode.jsonc
skills.lock.json'
STATE_FILES='AGENTS.md
PROGRESS.md
feature_list.json
session-handoff.md
init.sh'

# Per-repo directories the target fills itself. They are created empty; no
# contents from this repository are ever copied into them.
SKELETON_DIRS='.issues/open
.issues/closed
tasks
specs
docs/adr'

usage() {
  cat <<'EOF'
Usage: ./install.sh [--target DIR] [--release [TAG] | --archive FILE | --source DIR]
                    [--version VERSION] [--project-name NAME]
                    [--project-description TEXT] [--repository-url URL]
                    [--force] [--dry-run] [--help]

Installs the agent harness into DIR (default: the current directory). DIR is
initialized as a git repository when it is not already a work tree; the
harness's workflow needs git. The portable layer is copied, the OpenCode
directories are linked, and the target's state skeletons are created only
where absent. Existing state is never replaced, even with --force; --force
only replaces opencode.jsonc.

The layer comes from the published release site (--release), a release archive
(--archive), or a checkout (--source). With none of them, a checkout installs
from itself and a standalone or piped installer fetches the latest release.
The three are mutually exclusive. A release is downloaded to a temporary
directory, verified against the published SHA256SUMS, extracted, and removed;
nothing is left in the target. --release needs curl and python3.

The version resolves from --version, then VERSION (or HARNESS_VERSION in a
checkout) in the source, then an exact git tag on a source checkout. Without
one the install fails rather than silently installing a working tree.

Every install records .harness/manifest.json. On an upgrade a portable file the
target edited is reconciled by three-way merge against the version it recorded:
the local edit is kept and the upstream change is applied. A file both sides
changed in the same region is a conflict: the upgrade is refused (exit 1), the
target is left untouched, and the conflicted files are named. An unmodified file
is overwritten as before. See docs/adr/0017-reconcile-diverged-portable-files.md.

Flags:
  --target DIR     The work tree to install into. Default: the current
                   directory. A plain directory is initialized as a git
                   repository; a subdirectory of another work tree is refused.
  --release [TAG]  Download the published release TAG (default: the latest).
                   Needs curl and python3; leaves nothing in the target.
  --source DIR     The harness checkout to copy from. Default: this script's
                   directory when it is a checkout. Mutually exclusive with
                   --release and --archive.
  --archive FILE   A release archive (.tar.gz, .tgz, or .zip). Its top-level
                   directory becomes the source and its VERSION the default.
  --version V      The version to record in DIR/HARNESS_VERSION.
  --project-name NAME
                   Replace {{PROJECT_NAME}} in a newly created AGENTS.md.
  --project-description TEXT
                   Replace {{PROJECT_DESCRIPTION}} in a newly created AGENTS.md.
  --repository-url URL
                   Replace {{REPOSITORY_URL}} in a newly created AGENTS.md.
  --force          Replace DIR/opencode.jsonc. State files are still kept.
  --dry-run        Print the actions; write and download nothing.
  --help           Show this help.

Exit codes: 0 installed, 1 failed (including an upgrade conflict), 2 usage,
3 the archive could not be read.

The installer never runs DIR/init.sh; it prints the command. Install the
runtime first (docs/prerequisites.md in the harness repository).

Target metadata may also be supplied with TARGET_PROJECT_NAME,
TARGET_PROJECT_DESCRIPTION, and TARGET_REPOSITORY_URL environment variables.
Flags override environment values. When a value is omitted, its placeholder
remains in installed target-owned state; the installer never guesses repository
identity from the source checkout.
EOF
}

say()  { printf '%s\n' "$*"; }
step() { printf '  %s\n' "$*"; }
dry()  { printf '[dry] %s\n' "$*"; }
die()  { printf 'install.sh: %s\n' "$*" >&2; exit 1; }
archive_error() { printf 'install.sh: %s\n' "$*" >&2; exit 3; }
usage_error() {
  printf 'install.sh: %s\n' "$*" >&2
  printf 'Try ./install.sh --help.\n' >&2
  exit 2
}

# Resolve a directory to an absolute, symlink-free path.
real_dir() { ( cd "$1" && pwd -P ); }

# The harness's workflow is git-based (branches, worktrees, commits), so a
# target that is not a work tree is initialized as one. A target inside
# another work tree but not at its root is refused: installing there would
# scatter the harness through a subdirectory of someone else's repository.
ensure_git_worktree() {
  local top
  if git -C "$TARGET" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    top=$(real_dir "$(git -C "$TARGET" rev-parse --show-toplevel)")
    [ "$top" = "$TARGET" ] \
      || die "target is not the root of its git work tree: $TARGET"
    return 0
  fi
  if [ "$DRY_RUN" = 1 ]; then
    dry "git init $TARGET"
    return 0
  fi
  git -C "$TARGET" init -q \
    || die "cannot initialize a git repository in $TARGET: git is required"
  step "initialized a git repository"
}

# Extract a release archive into a fresh temporary directory and set
# EXTRACT_TOP to its single top-level directory. The archive is data, not a
# checkout: nothing in it is executed, and a tree with more than one top-level
# entry is rejected so a stray file cannot change the layout the manifest is
# validated against. The directory is removed on exit.
extract_archive() {
  local file=$1
  [ -f "$file" ] || archive_error "archive not found: $file"
  file=$(real_dir "$(dirname "$file")")/$(basename "$file")
  EXTRACT_DIR=$(mktemp -d "${TMPDIR:-/tmp}/install-archive.XXXXXX") \
    || archive_error "cannot create a temporary directory"
  CLEANUP+=("$EXTRACT_DIR")
  case "$file" in
    *.tar.gz|*.tgz)
      tar -xzf "$file" -C "$EXTRACT_DIR" >/dev/null 2>&1 \
        || archive_error "cannot extract $file: not a readable gzip tar" ;;
    *.zip)
      unzip -q "$file" -d "$EXTRACT_DIR" >/dev/null 2>&1 \
        || archive_error "cannot extract $file: not a readable zip" ;;
    *)
      archive_error "unsupported archive type: $file (expected .tar.gz, .tgz, or .zip)" ;;
  esac
  local entries top
  entries=$(find "$EXTRACT_DIR" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')
  top=$(find "$EXTRACT_DIR" -mindepth 1 -maxdepth 1)
  if [ "$entries" != 1 ] || [ ! -d "$top" ]; then
    archive_error "unexpected archive layout: expected one top-level directory in $file"
  fi
  EXTRACT_TOP=$top
}

# Resolve the latest release tag. The public site has no server-side redirect,
# so it publishes the tag as a one-line latest.txt beside the version
# directories. HARNESS_LATEST_TAG pins the resolution for an offline mirror or
# a test.
resolve_latest_tag() {
  local tag
  if [ -n "${HARNESS_LATEST_TAG:-}" ]; then
    printf '%s\n' "$HARNESS_LATEST_TAG"
    return 0
  fi
  tag=$(curl -fsSL "$RELEASE_BASE/latest.txt" </dev/null) \
    || die "cannot read the latest tag at $RELEASE_BASE/latest.txt"
  tag=$(printf '%s\n' "$tag" | tr -d '[:space:]')
  if printf '%s\n' "$tag" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$'; then
    printf '%s\n' "$tag"
  else
    die "not a release tag in $RELEASE_BASE/latest.txt: ${tag:-<empty>}"
  fi
}

# Verify an archive against the SHA256SUMS published beside it. python3 is
# already required by init.sh; using it avoids a sha256sum dependency and works
# where only shasum exists.
verify_checksum() {
  local archive=$1 sums=$2 name=$3
  python3 - "$archive" "$sums" "$name" <<'PY'
import hashlib
import sys

archive, sums, name = sys.argv[1:4]
expected = None
with open(sums, encoding="utf-8") as handle:
    for line in handle:
        parts = line.split()
        if len(parts) == 2 and parts[1].lstrip("*") == name:
            expected = parts[0]
            break
if expected is None:
    sys.exit(f"no checksum for {name} in {sums}")
actual = hashlib.sha256(open(archive, "rb").read()).hexdigest()
if actual != expected:
    sys.exit(f"checksum mismatch for {name}: expected {expected}, got {actual}")
PY
}

# Download, verify, and extract a release, then set SOURCE to its tree. The
# download lives in a temporary directory removed on exit, so nothing lands in
# the target. TAG is a release tag or "latest".
fetch_release() {
  local tag=$1 dir archive sums url name
  command -v curl >/dev/null 2>&1 \
    || die "curl is required to download a release; use --archive for an offline install"
  command -v python3 >/dev/null 2>&1 \
    || die "python3 is required to verify a release download"
  if [ "$tag" = latest ]; then
    tag=$(resolve_latest_tag)
  fi
  if ! printf '%s\n' "$tag" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$'; then
    die "not a release tag: $tag (expected vMAJOR.MINOR.PATCH)"
  fi
  dir=$(mktemp -d "${TMPDIR:-/tmp}/install-release.XXXXXX") \
    || die "cannot create a temporary directory"
  CLEANUP+=("$dir")
  name="harness-$tag.tar.gz"
  archive="$dir/$name"
  sums="$dir/SHA256SUMS"
  url="$RELEASE_BASE/$tag"
  curl -fsSL -o "$archive" "$url/$name" </dev/null \
    || die "cannot download $url/$name"
  curl -fsSL -o "$sums" "$url/SHA256SUMS" </dev/null \
    || die "cannot download $url/SHA256SUMS"
  verify_checksum "$archive" "$sums" "$name" \
    || die "checksum verification failed for $name"
  extract_archive "$archive"
  SOURCE=$EXTRACT_TOP
}

resolve_version() {
  if [ -n "$VERSION" ]; then
    printf '%s\n' "$VERSION"
    return 0
  fi
  # A release archive records its version in VERSION; a checkout may record it
  # in HARNESS_VERSION. Either way VERSION wins over a tag because a checkout
  # tagged by hand may disagree with what the release considered current.
  local marker
  for marker in VERSION HARNESS_VERSION; do
    if [ -f "$SOURCE/$marker" ]; then
      local recorded
      recorded=$(tr -d '[:space:]' < "$SOURCE/$marker")
      if [ -n "$recorded" ]; then
        printf '%s\n' "$recorded"
        return 0
      fi
    fi
  done
  if git -C "$SOURCE" rev-parse --git-dir >/dev/null 2>&1; then
    local tag
    if tag=$(git -C "$SOURCE" describe --tags --exact-match HEAD 2>/dev/null); then
      tag=$(printf '%s\n' "$tag" | head -n 1)
      if [ -n "$tag" ]; then
        printf '%s\n' "$tag"
        return 0
      fi
    fi
  fi
  return 1
}

# Fail before writing anything if a path that must become a symlink is a real
# file or directory: replacing it would destroy the target's work.
check_link_conflicts() {
  local path
  for path in "$TARGET/.opencode/agents" "$TARGET/.opencode/skills" "$TARGET/.agents/references"; do
    if [ -L "$path" ]; then
      continue
    fi
    if [ -e "$path" ]; then
      die "refusing to replace $path: it exists and is not a symlink"
    fi
  done
}

copy_tree() {
  local src=$1 dest=$2
  if [ "$DRY_RUN" = 1 ]; then
    dry "copy $src -> $dest"
    return 0
  fi
  mkdir -p "$dest"
  cp -R "$src/." "$dest/"
}

copy_file() {
  local src=$1 dest=$2
  if [ "$DRY_RUN" = 1 ]; then
    dry "copy $src -> $dest"
    return 0
  fi
  mkdir -p "$(dirname "$dest")"
  cp "$src" "$dest"
}

link_dir() {
  local path=$1 target=$2
  if [ "$DRY_RUN" = 1 ]; then
    dry "link $path -> $target"
    return 0
  fi
  mkdir -p "$(dirname "$path")"
  rm -f "$path"
  ln -s "$target" "$path"
}

create_skeleton_dirs() {
  local d
  for d in $SKELETON_DIRS; do
    if [ -d "$TARGET/$d" ]; then
      step "keep directory $d"
      continue
    fi
    if [ "$DRY_RUN" = 1 ]; then
      dry "create directory $TARGET/$d"
      continue
    fi
    mkdir -p "$TARGET/$d"
    step "create directory $d"
  done
}

configure_target_text() {
  local agents_created=$1
  if [ "$DRY_RUN" = 1 ]; then
    dry "configure target metadata and the installed skill lock"
    return 0
  fi
  python3 - "$TARGET" "$PROJECT_NAME" "$PROJECT_DESCRIPTION" "$REPOSITORY_URL" "$WORKTREE_SLUG" "$agents_created" <<'PY'
import hashlib
import json
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
name, description, repository_url, worktree_slug = sys.argv[2:6]
agents_created = sys.argv[6] == "1"

skill = root / ".agents/skills/using-git-worktrees/SKILL.md"
text = skill.read_text(encoding="utf-8")
text = text.replace("../harness-issue-", f"../{worktree_slug}-issue-")
skill.write_text(text, encoding="utf-8")

lock_path = root / "skills.lock.json"
lock = json.loads(lock_path.read_text(encoding="utf-8"))
digest = hashlib.sha256(skill.read_bytes()).hexdigest()
lock["skills"]["using-git-worktrees"]["files"]["SKILL.md"] = f"sha256:{digest}"
lock_path.write_text(json.dumps(lock, indent=2) + "\n", encoding="utf-8")

if agents_created:
    agents = root / "AGENTS.md"
    text = agents.read_text(encoding="utf-8")
    values = {
        "{{PROJECT_NAME}}": name,
        "{{PROJECT_DESCRIPTION}}": description,
        "{{REPOSITORY_URL}}": repository_url,
    }
    for placeholder, value in values.items():
        if value:
            text = text.replace(placeholder, value)
    agents.write_text(text, encoding="utf-8")
PY

  if [ "$agents_created" = 1 ]; then
    local missing=() joined="" field
    [ -n "$PROJECT_NAME" ] || missing+=("PROJECT_NAME")
    [ -n "$PROJECT_DESCRIPTION" ] || missing+=("PROJECT_DESCRIPTION")
    [ -n "$REPOSITORY_URL" ] || missing+=("REPOSITORY_URL")
    if [ "${#missing[@]}" -gt 0 ]; then
      for field in "${missing[@]}"; do
        joined="${joined:+$joined, }$field"
      done
      printf 'warning: AGENTS.md has unresolved target placeholders: %s; edit AGENTS.md to replace them\n' \
        "$joined" >&2
    fi
  elif [ -n "$PROJECT_NAME" ] || [ -n "$PROJECT_DESCRIPTION" ] || [ -n "$REPOSITORY_URL" ]; then
    printf 'note: keeping the existing AGENTS.md; target metadata flags apply only when the installer creates it\n' >&2
  fi
}

create_state_file() {
  local name=$1
  local src="$SOURCE/harness/templates/$name"
  local dest="$TARGET/$name"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    step "keep $name (exists)"
    return 0
  fi
  copy_file "$src" "$dest"
  if [ "$name" = "AGENTS.md" ]; then
    AGENTS_CREATED=1
  fi
  if [ "$name" = "init.sh" ] && [ "$DRY_RUN" = 0 ]; then
    chmod +x "$dest"
  fi
}

install_config() {
  local dest="$TARGET/opencode.jsonc"
  if [ -e "$dest" ] && [ "$FORCE" = 0 ]; then
    if [ "$HAS_MANIFEST" = 1 ] && opencode_upstream_changed; then
      printf 'note: kept opencode.jsonc: upstream changed it (--force replaces the local copy)\n' >&2
    fi
    step "keep opencode.jsonc (exists; --force replaces it)"
    return 0
  fi
  copy_file "$SOURCE/opencode.jsonc" "$dest"
}

# ---- upgrade reconciliation (ADR-0017) --------------------------------------
#
# An upgrade may find the portable layer diverged in the target: local edits,
# upstream changes, or both. A checksum-gated three-way merge preserves local
# edits and applies upstream changes; a genuine conflict refuses the upgrade and
# leaves the target untouched. The ancestor (merge base) is the file at the
# recorded version, resolved from the source checkout's git history or the
# release site. The install manifest (.harness/manifest.json) records the
# installed hashes and the AGENTS.md content so the merge base is available.

# sha256 of a file, hex only.
sha256_hex() {
  python3 -c 'import hashlib,sys;print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$1"
}

# Read the recorded version from the manifest. Returns 1 if unreadable.
read_manifest_version() {
  local out
  out=$(python3 - "$MANIFEST_PATH" <<'PY'
import json, sys
try:
    m = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    sys.exit(1)
print(m.get("version", ""))
PY
  ) || return 1
  PREV_VERSION="$out"
  return 0
}

# The recorded ancestor version for a portable file: the manifest's per-file
# entry when the file was kept unmerged, otherwise the manifest version.
manifest_file_version() {
  python3 - "$MANIFEST_PATH" "$1" <<'PY'
import json, sys
manifest = json.load(open(sys.argv[1], encoding="utf-8"))
print(manifest.get("ancestors", {}).get(sys.argv[2], manifest.get("version", "")))
PY
}

# True when upstream changed opencode.jsonc since the recorded version and the
# target's kept copy differs from the new upstream file. The file is kept by
# contract unless --force, so a change is reported, never merged.
opencode_upstream_changed() {
  local rec cur new
  rec=$(python3 -c 'import json,sys;m=json.load(open(sys.argv[1]));print(m.get("files",{}).get("opencode.jsonc","").split("sha256:")[-1])' "$MANIFEST_PATH")
  [ -n "$rec" ] || return 1
  cur=$(sha256_hex "$TARGET/opencode.jsonc")
  new=$(sha256_hex "$SOURCE/opencode.jsonc")
  [ "$new" != "$rec" ] && [ "$new" != "$cur" ]
}

# Download, verify, and extract the release archive at TAG into a temporary
# directory; set DOWNLOADED_TREE to the extracted top-level directory. Returns 1
# on any failure so the caller can fall back to "keep and warn". Runs in the
# current shell so CLEANUP keeps the temporary directory. Used for the site
# ancestor.
DOWNLOADED_TREE=""
download_release_tree() {
  local tag=$1 dir ex archive sums name top entries
  DOWNLOADED_TREE=""
  command -v curl >/dev/null 2>&1 || return 1
  command -v python3 >/dev/null 2>&1 || return 1
  printf '%s\n' "$tag" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$' || return 1
  dir=$(mktemp -d "${TMPDIR:-/tmp}/install-ancestor.XXXXXX") || return 1
  CLEANUP+=("$dir")
  ex="$dir/extracted"
  mkdir -p "$ex" || return 1
  name="harness-$tag.tar.gz"
  archive="$dir/$name"
  sums="$dir/SHA256SUMS"
  url="$RELEASE_BASE/$tag"
  curl -fsSL -o "$archive" "$url/$name" </dev/null 2>/dev/null || return 1
  curl -fsSL -o "$sums" "$url/SHA256SUMS" </dev/null 2>/dev/null || return 1
  verify_checksum "$archive" "$sums" "$name" >/dev/null 2>&1 || return 1
  tar -xzf "$archive" -C "$ex" >/dev/null 2>&1 || return 1
  entries=$(find "$ex" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')
  top=$(find "$ex" -mindepth 1 -maxdepth 1)
  { [ "$entries" = 1 ] && [ -d "$top" ]; } || return 1
  DOWNLOADED_TREE="$top"
}

# Resolve the ancestor content at version $3 for a diverged portable file into
# $2. Order: the source checkout's git history, then the release site (downloaded
# once per version, lazily). Returns 1 when no ancestor is available.
resolve_ancestor() {
  local path=$1 out=$2 version=$3 ref
  if [ -n "$version" ] && git -C "$SOURCE" rev-parse --git-dir >/dev/null 2>&1; then
    for ref in "$version" "v$version"; do
      if [ -n "$ref" ] && git -C "$SOURCE" cat-file -e "$ref:$path" 2>/dev/null; then
        git -C "$SOURCE" show "$ref:$path" > "$out" && return 0
      fi
    done
  fi
  if [ "$ANCESTOR_SITE_VERSION" != "$version" ]; then
    ANCESTOR_SITE_VERSION="$version"
    if download_release_tree "$version"; then
      ANCESTOR_SITE_TREE="$DOWNLOADED_TREE"
    else
      ANCESTOR_SITE_TREE=""
    fi
  fi
  if [ -n "$ANCESTOR_SITE_TREE" ] && [ -f "$ANCESTOR_SITE_TREE/$path" ]; then
    cp "$ANCESTOR_SITE_TREE/$path" "$out" && return 0
  fi
  return 1
}

# Classify every tracked portable file against the manifest and print the
# decisions. Tracked files are the portable dirs plus opencode.jsonc; the lock
# file is machine-generated and replaced by contract, so it is not tracked.
classify_upgrade() {
  python3 - "$TARGET" "$SOURCE" "$MANIFEST_PATH" "$PORTABLE_DIRS" "$PORTABLE_FILES" <<'PY'
import hashlib, json, os, sys

target, source, manifest_path, dirs_arg, files_arg = sys.argv[1:6]
portable_dirs = dirs_arg.split()
portable_files = files_arg.split()

with open(manifest_path, encoding="utf-8") as handle:
    manifest = json.load(handle)
mf = manifest.get("files", {})

def digest(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()

def recorded(rel):
    value = mf.get(rel, "")
    return value.split("sha256:")[-1] if value else ""

source_files = set()
for d in portable_dirs:
    srcdir = os.path.join(source, d)
    if os.path.isdir(srcdir):
        for root, _dirs, files in os.walk(srcdir):
            for name in files:
                source_files.add(os.path.relpath(os.path.join(root, name), source))
for f in portable_files:
    if f == "opencode.jsonc" and os.path.isfile(os.path.join(source, f)):
        source_files.add(f)

for rel in sorted(source_files):
    if rel == "opencode.jsonc":
        # Kept by contract unless --force; divergence is reported separately,
        # never merged.
        continue
    tpath = os.path.join(target, rel)
    if not os.path.isfile(tpath):
        print(f"NEW {rel}")
        continue
    rec = recorded(rel)
    if not rec:
        print(f"DIVERGED {rel}")
    elif digest(tpath) == rec:
        print(f"UNMOD {rel}")
    else:
        print(f"DIVERGED {rel}")

tracked_prefixes = tuple(d.rstrip("/") + "/" for d in portable_dirs)
for rel in sorted(mf):
    if rel in source_files or rel == "opencode.jsonc":
        continue
    if not rel.startswith(tracked_prefixes):
        continue
    tpath = os.path.join(target, rel)
    if not os.path.isfile(tpath):
        print(f"GONE {rel}")
        continue
    if digest(tpath) == recorded(rel):
        print(f"PRUNE {rel}")
    else:
        print(f"KEPTDEL {rel}")
PY
}

# Stash a target file so apply_upgrade can restore it after copy_tree overwrites
# the bulk portable layer. Used when a diverged file is kept (no ancestor or a
# merge error) rather than merged or refused.
stash_target_file() {
  local path=$1
  mkdir -p "$STAGE_DIR/keep/$(dirname "$path")" && cp "$TARGET/$path" "$STAGE_DIR/keep/$path"
}

# Keep a diverged file unmerged: stage its copy so apply_upgrade can restore it
# after copy_tree, and abort if staging fails because the target would be
# overwritten without a copy.
keep_diverged_file() {
  local path=$1
  KEEP_FILES+=("$path")
  stash_target_file "$path" \
    || die "cannot stage the local copy of $path for an upgrade; nothing was written"
}

# Compute the three-way merge for a diverged file into the staging directory.
# The outcome is recorded in MERGED_FILES / CONFLICT_FILES / KEEP_FILES; the
# function itself always returns 0 so set -e does not abort on a conflict.
merge_diverged_file() {
  local path=$1 anc merged rc base_version
  anc="$STAGE_DIR/.ancestor/$path"
  merged="$STAGE_DIR/merged/$path"
  if ! mkdir -p "$(dirname "$anc")" "$(dirname "$merged")"; then
    keep_diverged_file "$path"
    return 0
  fi
  base_version=$(manifest_file_version "$path" 2>/dev/null) || base_version="$PREV_VERSION"
  [ -n "$base_version" ] || base_version="$PREV_VERSION"
  if ! resolve_ancestor "$path" "$anc" "$base_version"; then
    keep_diverged_file "$path"
    return 0
  fi
  if ! cp "$TARGET/$path" "$merged"; then
    keep_diverged_file "$path"
    return 0
  fi
  rc=0
  git merge-file --diff3 -L target -L installed -L upstream "$merged" "$anc" "$SOURCE/$path" || rc=$?
  if [ "$rc" -eq 0 ]; then
    MERGED_FILES+=("$path")
  elif [ "$rc" -ge 1 ] && [ "$rc" -le 127 ]; then
    CONFLICT_FILES+=("$path")
  else
    keep_diverged_file "$path"
  fi
  return 0
}

# Reconcile AGENTS.md against the new template. Writes the result into the
# staging directory and sets AGENTS_STATUS to SKIP/RECREATE/MERGE/CONFLICT/ERROR.
reconcile_agents_md() {
  local status
  status=$(python3 - "$TARGET" "$SOURCE" "$MANIFEST_PATH" "$STAGE_DIR" <<'PY'
import hashlib, json, os, shutil, subprocess, sys

target, source, manifest_path, stage = sys.argv[1:5]
with open(manifest_path, encoding="utf-8") as handle:
    manifest = json.load(handle)
agents = manifest.get("agents", {})
managed = agents.get("managed", False)
recorded = agents.get("content", "")
subs = agents.get("substitutions", {})

agents_path = os.path.join(target, "AGENTS.md")
if not managed or not os.path.isfile(agents_path):
    print("SKIP")
    sys.exit(0)

current = open(agents_path, encoding="utf-8").read()
recorded_hash = hashlib.sha256(recorded.encode("utf-8")).hexdigest()
current_hash = hashlib.sha256(current.encode("utf-8")).hexdigest()

template = open(os.path.join(source, "harness/templates/AGENTS.md"), encoding="utf-8").read()
values = {
    "{{PROJECT_NAME}}": subs.get("PROJECT_NAME", ""),
    "{{PROJECT_DESCRIPTION}}": subs.get("PROJECT_DESCRIPTION", ""),
    "{{REPOSITORY_URL}}": subs.get("REPOSITORY_URL", ""),
}
theirs = template
for placeholder, value in values.items():
    if value:
        theirs = theirs.replace(placeholder, value)

result_path = os.path.join(stage, "AGENTS.md")
if current_hash == recorded_hash:
    with open(result_path, "w", encoding="utf-8") as handle:
        handle.write(theirs)
    print("RECREATE")
    sys.exit(0)

base_path = os.path.join(stage, "agents-base")
theirs_path = os.path.join(stage, "agents-theirs")
with open(base_path, "w", encoding="utf-8") as handle:
    handle.write(recorded)
with open(theirs_path, "w", encoding="utf-8") as handle:
    handle.write(theirs)
shutil.copyfile(agents_path, result_path)
rc = subprocess.run(
    ["git", "merge-file", "--diff3", "-L", "target", "-L", "installed", "-L", "upstream",
     result_path, base_path, theirs_path]).returncode
if rc == 0:
    print("MERGE")
elif 1 <= rc <= 127:
    print("CONFLICT")
else:
    print("ERROR")
PY
  ) || { AGENTS_STATUS="ERROR"; return 0; }
  AGENTS_STATUS="$status"
  if [ "$AGENTS_STATUS" = "CONFLICT" ]; then
    CONFLICT_FILES+=("AGENTS.md")
  fi
}

# Record the install manifest after adaptation and AGENTS.md reconciliation.
# The recorded file set is the portable dirs plus opencode.jsonc, matching the
# set classify_upgrade compares against; skills.lock.json is machine-generated
# and replaced by contract, so it is not tracked.
record_manifest() {
  local managed=$1 name=$2 description=$3 repository_url=$4 version=$5 keep_list=$6
  mkdir -p "$TARGET/.harness" || return 1
  python3 - "$TARGET" "$SOURCE" "$MANIFEST_PATH" "$managed" "$name" "$description" \
    "$repository_url" "$version" "$HAS_MANIFEST" "$PORTABLE_DIRS" "$WORKTREE_SLUG" \
    "$keep_list" <<'PY'
import hashlib, json, os, sys

(target, source, manifest_path, managed, name, description, repository_url,
 version, has_manifest, dirs_arg, worktree_slug, keep_list) = sys.argv[1:13]
root = os.path.abspath(target)
source_root = os.path.abspath(source)
portable_dirs = dirs_arg.split()

# Record the installed upstream baseline, not the target's current content:
# a merged or kept file still differs from upstream on the next upgrade and
# must stay classified as diverged so its local edits survive.
tracked = ["opencode.jsonc"]
for d in portable_dirs:
    base = os.path.join(source_root, d)
    if not os.path.isdir(base):
        continue
    for dirpath, _dirs, fnames in os.walk(base):
        for fname in fnames:
            rel = os.path.relpath(os.path.join(dirpath, fname), source_root)
            tracked.append(rel)
tracked = sorted(set(tracked))

def baseline_hash(rel):
    full = os.path.join(source_root, rel)
    if not os.path.isfile(full):
        return None
    if rel == ".agents/skills/using-git-worktrees/SKILL.md":
        text = open(full, encoding="utf-8").read()
        text = text.replace("../harness-issue-", f"../{worktree_slug}-issue-")
        data = text.encode("utf-8")
    else:
        data = open(full, "rb").read()
    return "sha256:" + hashlib.sha256(data).hexdigest()

kept = set()
if keep_list:
    try:
        with open(keep_list, encoding="utf-8") as handle:
            kept = {line.rstrip("\n") for line in handle if line.strip()}
    except OSError:
        kept = set()

old = {}
old_files = {}
old_ancestors = {}
old_agents = {}
if has_manifest == "1" and os.path.isfile(manifest_path):
    try:
        old = json.load(open(manifest_path, encoding="utf-8"))
        old_files = old.get("files", {})
        old_ancestors = old.get("ancestors", {})
        old_agents = old.get("agents", {})
    except Exception:
        pass

files = {}
ancestors = {}
for rel in tracked:
    if rel in kept and isinstance(old_files.get(rel), str) and old_files.get(rel):
        files[rel] = old_files[rel]
        previous = old_ancestors.get(rel, old.get("version", ""))
        if previous and previous != version:
            ancestors[rel] = previous
        continue
    digest = baseline_hash(rel)
    if digest:
        files[rel] = digest

# A target installed by an older installer has HARNESS_VERSION but no
# manifest. Its existing AGENTS.md is harness-created state, even though this
# install keeps it unchanged; record it as managed from the new template so
# later upgrades reconcile it. A fresh target's own AGENTS.md stays unmanaged.
legacy = (has_manifest != "1"
          and os.path.isfile(os.path.join(root, "HARNESS_VERSION")))

def infer_legacy_substitutions(path):
    try:
        lines = open(path, encoding="utf-8").read().splitlines()
    except OSError:
        return None
    if (len(lines) < 5 or lines[1] != "" or lines[3] != ""
            or not lines[0].startswith("# ")
            or not lines[0].endswith(" Agent Router")
            or not lines[4].startswith("Repository: ")):
        return None
    values = {
        "PROJECT_NAME": lines[0][2:-len(" Agent Router")].strip(),
        "PROJECT_DESCRIPTION": lines[2],
        "REPOSITORY_URL": lines[4][len("Repository: "):].strip(),
    }
    for key, placeholder in (
        ("PROJECT_NAME", "{{PROJECT_NAME}}"),
        ("PROJECT_DESCRIPTION", "{{PROJECT_DESCRIPTION}}"),
        ("REPOSITORY_URL", "{{REPOSITORY_URL}}"),
    ):
        if values[key] == placeholder:
            values[key] = ""
    return values

# Preserve the managed flag and substitutions across upgrades; on a fresh
# install they come from the current flags.
old_managed = managed == "1"
old_subs = {"PROJECT_NAME": name, "PROJECT_DESCRIPTION": description,
            "REPOSITORY_URL": repository_url}
if has_manifest == "1" and os.path.isfile(manifest_path):
    old_managed = bool(old_agents.get("managed", False))
    old_subs = old_agents.get("substitutions", old_subs)
elif legacy and os.path.isfile(os.path.join(root, "AGENTS.md")):
    old_managed = True
    inferred = infer_legacy_substitutions(os.path.join(root, "AGENTS.md"))
    if inferred is not None:
        old_subs = inferred

# Record the template rendered with the substitutions, not the target's edited
# copy: it is the merge base that lets later upgrades keep those edits.
agents_content = ""
if old_managed:
    template_path = os.path.join(source_root, "harness/templates/AGENTS.md")
    if os.path.isfile(template_path):
        agents_content = open(template_path, encoding="utf-8").read()
        for key, placeholder in (
            ("PROJECT_NAME", "{{PROJECT_NAME}}"),
            ("PROJECT_DESCRIPTION", "{{PROJECT_DESCRIPTION}}"),
            ("REPOSITORY_URL", "{{REPOSITORY_URL}}"),
        ):
            value = old_subs.get(key, "")
            if value:
                agents_content = agents_content.replace(placeholder, value)
else:
    agents_path = os.path.join(root, "AGENTS.md")
    if os.path.isfile(agents_path):
        agents_content = open(agents_path, encoding="utf-8").read()

manifest = {
    "version": version,
    "files": files,
    "agents": {
        "managed": old_managed,
        "content": agents_content,
        "substitutions": old_subs,
    },
}
if ancestors:
    manifest["ancestors"] = ancestors
with open(manifest_path, "w", encoding="utf-8") as handle:
    json.dump(manifest, handle, indent=2, sort_keys=True)
    handle.write("\n")
PY
}

# Plan the upgrade: classify, merge diverged files, detect conflicts. Sets the
# decision arrays and AGENTS_STATUS. Called before any target write.
plan_upgrade() {
  local line path status listing
  STAGE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/install-stage.XXXXXX") || die "cannot create a temporary directory"
  CLEANUP+=("$STAGE_DIR")
  listing="$STAGE_DIR/classification"
  classify_upgrade > "$listing" \
    || die "cannot classify the target against the install manifest: $MANIFEST_PATH"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    path="${line#* }"
    status="${line%% *}"
    case "$status" in
      DIVERGED)
        if [ "$DRY_RUN" = 1 ]; then
          dry "would three-way merge $path (diverged)"
          continue
        fi
        merge_diverged_file "$path"
        ;;
      PRUNE)   PRUNE_FILES+=("$path") ;;
      KEPTDEL) KEPTDEL_FILES+=("$path") ;;
    esac
  done < "$listing"
  if [ "$DRY_RUN" = 1 ]; then
    return 0
  fi
  reconcile_agents_md
}

# Write the reconciliation results: merged files, prunes, kept reports. Called
# after the conflict check passes.
apply_upgrade() {
  local f
  for f in ${MERGED_FILES[@]+"${MERGED_FILES[@]}"}; do
    cp "$STAGE_DIR/merged/$f" "$TARGET/$f"
    step "merged $f (local edits kept, upstream applied)"
  done
  for f in ${KEEP_FILES[@]+"${KEEP_FILES[@]}"}; do
    if [ -f "$STAGE_DIR/keep/$f" ]; then
      cp "$STAGE_DIR/keep/$f" "$TARGET/$f"
    fi
    printf 'warning: kept %s: no usable merge base (ancestor or merge error) in the recorded history; the local copy was not overwritten\n' \
      "$f" >&2
    step "kept $f (no usable ancestor)"
  done
  for f in ${KEPTDEL_FILES[@]+"${KEPTDEL_FILES[@]}"}; do
    printf 'note: kept %s: upstream removed it but the target edited it; it was not pruned\n' "$f" >&2
    step "kept $f (locally edited; upstream deleted it)"
  done
  for f in ${PRUNE_FILES[@]+"${PRUNE_FILES[@]}"}; do
    rm -f "$TARGET/$f"
    step "pruned $f (upstream removed it; the target copy was unmodified)"
  done
  if [ -n "$AGENTS_STATUS" ]; then
    case "$AGENTS_STATUS" in
      RECREATE)
        cp "$STAGE_DIR/AGENTS.md" "$TARGET/AGENTS.md"
        step "recreated AGENTS.md from the new template"
        ;;
      MERGE)
        cp "$STAGE_DIR/AGENTS.md" "$TARGET/AGENTS.md"
        step "merged AGENTS.md (local edits kept, upstream template applied)"
        ;;
      ERROR)
        printf 'warning: AGENTS.md could not be merged; the local copy was kept\n' >&2
        ;;
    esac
  fi
}

# Report conflicts and refuse the upgrade. The target is untouched.
refuse_conflicts() {
  local f
  [ ${#CONFLICT_FILES[@]} -gt 0 ] || return 0
  printf 'install.sh: upgrade refused: %d file(s) conflict between the target and the new version:\n' \
    "${#CONFLICT_FILES[@]}" >&2
  for f in ${CONFLICT_FILES[@]+"${CONFLICT_FILES[@]}"}; do
    printf '  conflict: %s\n' "$f" >&2
  done
  printf 'install.sh: nothing was written; the target is untouched. Merge the new version into each conflicted file (the baseline recorded in .harness/manifest.json is the merge base), then re-run the installer.\n' >&2
  exit 1
}

main() {
  local d f modes tag project_hint keep_list

  modes=0
  [ "$SOURCE_GIVEN" = 1 ] && modes=$((modes + 1))
  [ -n "$ARCHIVE" ] && modes=$((modes + 1))
  [ "$RELEASE_GIVEN" = 1 ] && modes=$((modes + 1))
  [ "$modes" -le 1 ] \
    || usage_error "--source, --archive, and --release are mutually exclusive: pick one"

  [ -d "$TARGET" ] || die "target directory not found: $TARGET"
  TARGET=$(real_dir "$TARGET")
  project_hint=${PROJECT_NAME:-$(basename "$TARGET")}
  WORKTREE_SLUG=$(printf '%s' "$project_hint" |
    tr '[:upper:]' '[:lower:]' |
    sed -E 's/[^a-z0-9]+/-/g; s/^-+|-+$//g')
  [ -n "$WORKTREE_SLUG" ] || WORKTREE_SLUG=project

  # With no source named, a checkout installs from itself. A standalone or
  # piped installer has no layer beside it, so it fetches the latest release.
  if [ "$modes" -eq 0 ]; then
    if [ -n "$SELF_DIR" ] \
        && { [ -f "$SELF_DIR/scripts/release.sh" ] || [ -f "$SELF_DIR/VERSION" ]; }; then
      SOURCE=$SELF_DIR
    else
      RELEASE=latest
      RELEASE_GIVEN=1
    fi
  fi

  if [ "$RELEASE_GIVEN" = 1 ]; then
    if [ "$DRY_RUN" = 1 ]; then
      tag=$RELEASE
      [ "$tag" = latest ] && tag=$(resolve_latest_tag)
      say "[dry] download $RELEASE_BASE/$tag/harness-$tag.tar.gz"
      say "[dry] verify it against SHA256SUMS"
      say "[dry] install harness $tag into $TARGET"
      exit 0
    fi
    fetch_release "$RELEASE"
  elif [ -n "$ARCHIVE" ]; then
    extract_archive "$ARCHIVE"
    SOURCE=$EXTRACT_TOP
  fi

  [ -n "$SOURCE" ] || die "no source: pass --release, --archive, or --source"
  [ -d "$SOURCE" ] || die "source directory not found: $SOURCE"

  SOURCE=$(real_dir "$SOURCE")
  ensure_git_worktree

  [ "$TARGET" != "$SOURCE" ] \
    || die "target and source are the same directory: $TARGET"

  for d in $PORTABLE_DIRS; do
    [ -d "$SOURCE/$d" ] || die "source is missing $d: $SOURCE"
  done
  for f in $PORTABLE_FILES; do
    [ -f "$SOURCE/$f" ] || die "source is missing $f: $SOURCE"
  done
  for f in $STATE_FILES; do
    [ -f "$SOURCE/harness/templates/$f" ] || die "source is missing harness/templates/$f"
  done

  VERSION=$(resolve_version) \
    || die "cannot resolve the harness version: pass --version, set HARNESS_VERSION in the source, or tag the source"

  if [ "$DRY_RUN" = 0 ]; then
    command -v python3 >/dev/null 2>&1 \
      || die "python3 is required to configure installed metadata and the skill lock"
  fi

  check_link_conflicts

  say "Installing harness $VERSION into $TARGET"
  if [ "$DRY_RUN" = 1 ]; then
    dry "install harness $VERSION into $TARGET"
  fi

  # Upgrade reconciliation (ADR-0017). The manifest is target-side installer
  # state written by every install; an upgrade reads it to detect divergence.
  MANIFEST_PATH="$TARGET/.harness/manifest.json"
  if [ -f "$MANIFEST_PATH" ]; then
    HAS_MANIFEST=1
    read_manifest_version \
      || die "cannot read the install manifest: $MANIFEST_PATH"
    plan_upgrade
    refuse_conflicts
  elif [ -e "$TARGET/HARNESS_VERSION" ]; then
    printf 'warning: no .harness/manifest.json; this target was installed by an older installer. Local edits to the portable layer cannot be detected and will be overwritten. The manifest is recorded from now on.\n' >&2
  fi

  for d in $PORTABLE_DIRS; do
    copy_tree "$SOURCE/$d" "$TARGET/$d"
  done
  copy_file "$SOURCE/skills.lock.json" "$TARGET/skills.lock.json"

  link_dir "$TARGET/.opencode/agents" "../.agents/agents"
  link_dir "$TARGET/.opencode/skills" "../.agents/skills"
  link_dir "$TARGET/.agents/references" "../.opencode/references"

  install_config

  create_skeleton_dirs

  for f in $STATE_FILES; do
    create_state_file "$f"
  done

  # Write the reconciliation results: merged diverged files, pruned upstream
  # deletions, kept reports, and the reconciled AGENTS.md. Runs after the state
  # files exist and before adaptation so configure_target_text finalises the
  # merged skill and lock.
  if [ "$DRY_RUN" = 0 ] && [ "$HAS_MANIFEST" = 1 ]; then
    apply_upgrade
  fi

  configure_target_text "$AGENTS_CREATED"

  if [ "$DRY_RUN" = 0 ]; then
    keep_list=""
    if [ "$HAS_MANIFEST" = 1 ]; then
      keep_list="$STAGE_DIR/kept-files"
      if [ "${#KEEP_FILES[@]}" -gt 0 ]; then
        printf '%s\n' "${KEEP_FILES[@]}" > "$keep_list"
      else
        : > "$keep_list"
      fi
    fi
    record_manifest "$AGENTS_CREATED" "$PROJECT_NAME" "$PROJECT_DESCRIPTION" "$REPOSITORY_URL" "$VERSION" "$keep_list" \
      || die "cannot write the install manifest: $MANIFEST_PATH"
  fi

  if [ "$DRY_RUN" = 1 ]; then
    dry "write $TARGET/HARNESS_VERSION ($VERSION)"
  else
    printf '%s\n' "$VERSION" > "$TARGET/HARNESS_VERSION"
  fi

  say ""
  say "Next:"
  say "  cd \"$TARGET\" && ./init.sh"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --target)
      [ $# -ge 2 ] || usage_error "--target needs a directory"
      TARGET=$2; shift 2 ;;
    --source)
      [ $# -ge 2 ] || usage_error "--source needs a directory"
      SOURCE=$2; SOURCE_GIVEN=1; shift 2 ;;
    --archive)
      [ $# -ge 2 ] || usage_error "--archive needs a file"
      ARCHIVE=$2; shift 2 ;;
    --release)
      RELEASE_GIVEN=1
      RELEASE=latest
      if [ $# -ge 2 ] && [ "${2#-}" = "$2" ]; then
        RELEASE=$2; shift
      fi
      shift ;;
    --version)
      [ $# -ge 2 ] || usage_error "--version needs a value"
      VERSION=$2; shift 2 ;;
    --project-name)
      [ $# -ge 2 ] || usage_error "--project-name needs a value"
      PROJECT_NAME=$2; shift 2 ;;
    --project-description)
      [ $# -ge 2 ] || usage_error "--project-description needs a value"
      PROJECT_DESCRIPTION=$2; shift 2 ;;
    --repository-url)
      [ $# -ge 2 ] || usage_error "--repository-url needs a value"
      REPOSITORY_URL=$2; shift 2 ;;
    --force)    FORCE=1; shift ;;
    --dry-run)  DRY_RUN=1; shift ;;
    --help|-h)  usage; exit 0 ;;
    *) usage_error "unknown option: $1" ;;
  esac
done

main
