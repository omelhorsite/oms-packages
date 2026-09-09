#!/usr/bin/env bash
#
# Installs the published packages the way a stranger would: clean containers,
# nothing mounted in, everything fetched over the network from $BASE_URL.
#
# Run it after publish.sh and after GitHub Pages has actually deployed.

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

need docker

OMS_VERSION="${OMS_VERSION:-$(oms_version)}"
OMSF_VERSION="${OMSF_VERSION:-$(omsf_version)}"

RESULTS="$(mktemp)"
trap 'rm -f "$RESULTS"' EXIT

record() { printf '%s\t%s\n' "$1" "$2" >> "$RESULTS"; }

check() {
  local label="$1"; shift
  say "$label"
  if "$@"; then
    record PASS "$label"
    printf '\033[32m    PASS\033[0m %s\n' "$label"
  else
    record FAIL "$label"
    printf '\033[31m    FAIL\033[0m %s\n' "$label"
  fi
}

APT_SETUP='
  set -euo pipefail
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq curl ca-certificates gnupg >/dev/null
  install -d -m 0755 /etc/apt/keyrings
  curl -fsSL "$BASE_URL/apt/oms.gpg" -o /etc/apt/keyrings/oms.gpg
  echo "deb [signed-by=/etc/apt/keyrings/oms.gpg] $BASE_URL/apt stable main" \
    > /etc/apt/sources.list.d/oms.list
'

APT_ASSERT='
  echo "--- apt-cache policy ---"
  apt-cache policy oms | sed -n "1,6p"
  apt-get install -y -qq oms omsf >/dev/null
  echo "--- installed on $(dpkg --print-architecture) ---"
  dpkg-query -W oms omsf
  got=$(oms --version)
  [ "$got" = "$OMS_VERSION" ] || { echo "oms --version said $got, wanted $OMS_VERSION" >&2; exit 1; }
  echo "oms --version -> $got"
  omsf --help | grep -q "Mount OMS Storage" || { echo "omsf --help did not look right" >&2; exit 1; }
  echo "omsf --help -> ok"
  if command -v node >/dev/null; then echo "node -> $(node --version)"; fi
  if command -v fusermount3 >/dev/null; then echo "fusermount3 -> present"; fi
'

apt_test() {
  local platform="$1" image="$2" extra="$3"
  docker run --rm --platform "$platform" \
    -e BASE_URL="$BASE_URL" -e OMS_VERSION="$OMS_VERSION" \
    "$image" bash -euo pipefail -c "$APT_SETUP
    $extra
    apt-get update -qq
    $APT_ASSERT"
}

NODESOURCE='
  echo "--- adding nodesource, bookworm ships node 18 ---"
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash - >/dev/null 2>&1
'

brew_test() {
  # Only the download cache is kept between runs. Everything brew installs is
  # still checksum-verified against the formula, so a stale file cannot pass.
  docker volume create oms-brew-cache >/dev/null
  docker run --rm --platform linux/arm64 \
    -v oms-brew-cache:/home/linuxbrew/.cache \
    -e TAP_NAME="$TAP_NAME" -e TAP_REPO="$TAP_REPO" \
    -e OMS_VERSION="$OMS_VERSION" \
    "$BREW_IMAGE" bash -lc '
      set -euo pipefail
      export HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1
      # The image ships a Homebrew older than the bottle manifests on ghcr.io,
      # and it cannot pour them until it updates itself.
      brew update --quiet
      brew tap "$TAP_NAME" "$TAP_REPO"
      # Homebrew will not load a formula from a third-party tap until the tap
      # is trusted, and says so instead of installing anything.
      brew trust "$TAP_NAME"
      echo "--- oms ---"
      brew install oms
      got=$(oms --version)
      [ "$got" = "$OMS_VERSION" ] || { echo "oms --version said $got, wanted $OMS_VERSION" >&2; exit 1; }
      echo "oms --version -> $got"
      echo "--- omsf ---"
      brew install omsf
      omsf --help | grep -q "Mount OMS Storage" || { echo "omsf --help did not look right" >&2; exit 1; }
      echo "omsf --help -> ok"
      brew list --versions oms omsf
    '
}

say "Verifying $BASE_URL (oms $OMS_VERSION, omsf $OMSF_VERSION)"

check "apt on debian trixie, arm64, node from debian" \
  apt_test linux/arm64 debian:trixie ':'

check "apt on debian trixie, amd64, node from debian" \
  apt_test linux/amd64 debian:trixie ':'

check "apt on debian bookworm, arm64, node from nodesource" \
  apt_test linux/arm64 debian:bookworm "$NODESOURCE"

check "homebrew tap on linuxbrew, arm64" brew_test

printf '\n'
say "Summary"
column -t -s "$(printf '\t')" < "$RESULTS" | sed 's/^/    /'
printf '\n'
if grep -q '^FAIL' "$RESULTS"; then
  printf '\033[31m==> FAILED\033[0m %s of %s checks\n' \
    "$(grep -c '^FAIL' "$RESULTS")" "$(grep -c . "$RESULTS")"
  exit 1
fi
printf '\033[32m==> ALL %s CHECKS PASSED\033[0m\n' "$(grep -c . "$RESULTS")"
