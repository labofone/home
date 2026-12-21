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
# The boundary is docs/adr/0004-script-boundaries.md; the consumption model is
# docs/adr/0005-portable-layer-consumption.md; the release artifact and its
# workflow are docs/adr/0010-release-artifacts-and-workflow.md.
#
# Exit: 0 installed, 1 failed, 2 usage, 3 archive could not be extracted.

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

Exit codes: 0 installed, 1 failed, 2 usage, 3 the archive could not be read.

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
    step "keep opencode.jsonc (exists; --force replaces it)"
    return 0
  fi
  copy_file "$SOURCE/opencode.jsonc" "$dest"
}

main() {
  local d f modes tag project_hint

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
  configure_target_text "$AGENTS_CREATED"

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
