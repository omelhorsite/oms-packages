# shellcheck shell=bash
# Helpers shared by the build, publish and verify scripts.

set -euo pipefail

TOOLS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$TOOLS_DIR/.." && pwd)"
BUILD_DIR="$REPO_DIR/build"

# shellcheck source=config.sh
. "$TOOLS_DIR/config.sh"

say() { printf '\033[1m==>\033[0m %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

need() { command -v "$1" >/dev/null 2>&1 || die "$1 is not on PATH"; }

# Nothing in this repository runs Debian tooling on the host.
docker_run() {
  local platform="$1"; shift
  docker run --rm --platform "$platform" "$@"
}

sha256_of() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | cut -d' ' -f1
  else
    sha256sum "$1" | cut -d' ' -f1
  fi
}

require_clean_tree() {
  local dir="$1"
  git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 || die "$dir is not a git repository"
  if [ -n "$(git -C "$dir" status --porcelain)" ]; then
    git -C "$dir" status --short >&2
    die "$dir has uncommitted changes. Commit or stash them first."
  fi
}

# The version a tool reports, read from its own source of truth.
oms_version() {
  sed -n 's/^  "version": "\(.*\)",$/\1/p' "$OMS_CLI_DIR/package.json" | head -1
}

omsf_version() {
  sed -n 's/^version = "\(.*\)"$/\1/p' "$OMSF_DIR/Cargo.toml" | head -1
}
