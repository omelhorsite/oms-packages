#!/usr/bin/env bash
#
# Takes whatever the build scripts left in build/, folds it into the published
# site, regenerates and signs the apt index, rewrites the tap formulas, and
# pushes both repositories.
#
# Safe to run twice. Everything it writes is derived from build/, config.sh and
# the templates, so a second run with the same inputs produces the same tree.

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

need docker
need git

[ -f "$SECRET_KEY" ] || die "no signing key at $SECRET_KEY. Run tools/gen-key.sh first."
[ -d "$TAP_DIR" ] || die "no tap checkout at $TAP_DIR (set TAP_DIR)"
FINGERPRINT="$(cat "$SIGNING_DIR/fingerprint.txt")"

require_clean_tree "$REPO_DIR"
require_clean_tree "$TAP_DIR"

git -C "$REPO_DIR" remote get-url origin >/dev/null 2>&1 || die "$REPO_DIR has no origin remote"
git -C "$TAP_DIR" remote get-url origin >/dev/null 2>&1 || die "$TAP_DIR has no origin remote"

shopt -s nullglob
debs=("$BUILD_DIR"/*.deb)
tarballs=("$BUILD_DIR"/*.tar.gz)
[ "${#debs[@]}" -gt 0 ] || [ "${#tarballs[@]}" -gt 0 ] || die "nothing to publish in $BUILD_DIR"

TOUCHED=""
touch_tool() {
  case " $TOUCHED " in *" $1 "*) ;; *) TOUCHED="$TOUCHED $1" ;; esac
}

say "Taking in artefacts from $BUILD_DIR"

for deb in "${debs[@]}"; do
  base="$(basename "$deb")"
  name="${base%%_*}"
  dest="$REPO_DIR/apt/pool/main/o/$name"
  mkdir -p "$dest"
  install -m 644 "$deb" "$dest/$base"
  touch_tool "$name"
  note "apt/pool/main/o/$name/$base"
done

for tar in "${tarballs[@]}"; do
  base="$(basename "$tar")"
  stem="${base%.tar.gz}"
  tool="${stem%%-*}"
  rest="${stem#*-}"
  version="${rest%%-*}"
  dest="$REPO_DIR/releases/$tool/$version"
  mkdir -p "$dest"
  install -m 644 "$tar" "$dest/$base"
  printf '%s  %s\n' "$(sha256_of "$tar")" "$base" > "$dest/$base.sha256"
  touch_tool "$tool"
  note "releases/$tool/$version/$base"
done

# --- prune ----------------------------------------------------------------

versions_of() {
  local tool="$1"
  {
    [ -d "$REPO_DIR/releases/$tool" ] && ls -1 "$REPO_DIR/releases/$tool"
    for f in "$REPO_DIR/apt/pool/main/o/$tool"/*.deb; do
      base="$(basename "$f")"; base="${base#*_}"; printf '%s\n' "${base%%_*}"
    done
  } 2>/dev/null | sort -uV
}

newest_version() { versions_of "$1" | tail -1; }

say "Pruning to the last $KEEP_VERSIONS versions of each tool"
for tool in oms omsf; do
  all="$(versions_of "$tool")"
  [ -n "$all" ] || continue
  total="$(printf '%s\n' "$all" | grep -c .)"
  if [ "$total" -le "$KEEP_VERSIONS" ]; then
    note "$tool: $total version(s), nothing to drop"
    continue
  fi
  drop="$(printf '%s\n' "$all" | head -n "$(( total - KEEP_VERSIONS ))")"
  printf '%s\n' "$drop" | while IFS= read -r v; do
    [ -n "$v" ] || continue
    rm -rf "$REPO_DIR/releases/$tool/$v"
    rm -f "$REPO_DIR/apt/pool/main/o/$tool/${tool}_${v}_"*.deb
    note "$tool: dropped $v"
  done
done

# --- the apt index --------------------------------------------------------

say "Regenerating and signing the apt index"

docker_run linux/arm64 \
  -v "$REPO_DIR/apt:/apt" \
  -v "$SIGNING_DIR:/signing:ro" \
  "$DEBIAN_IMAGE" bash -euo pipefail -c '
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq gnupg dpkg-dev apt-utils >/dev/null

    export GNUPGHOME=/tmp/gnupg
    mkdir -p "$GNUPGHOME"
    chmod 700 "$GNUPGHOME"
    gpg --batch --quiet --import /signing/oms-packages-secret.asc

    cd /apt
    rm -rf dists

    # Uncompressed Packages only. GitHub Pages answers for a .gz with a
    # Content-Encoding header, clients decompress it in flight, and the
    # checksum in Release then never matches what apt has in hand.
    for arch in amd64 arm64 all; do
      mkdir -p "dists/stable/main/binary-$arch"
      dpkg-scanpackages --arch "$arch" pool /dev/null \
        > "dists/stable/main/binary-$arch/Packages" 2>/dev/null
    done

    # Written outside the tree first: a Release file already sitting in
    # dists/stable ends up listed among its own checksums.
    apt-ftparchive \
      -o APT::FTPArchive::Release::Origin="O Melhor Site" \
      -o APT::FTPArchive::Release::Label="oms" \
      -o APT::FTPArchive::Release::Suite="stable" \
      -o APT::FTPArchive::Release::Codename="stable" \
      -o APT::FTPArchive::Release::Architectures="amd64 arm64 all" \
      -o APT::FTPArchive::Release::Components="main" \
      -o APT::FTPArchive::Release::Description="omelhorsite command line tools" \
      release dists/stable > /tmp/Release
    mv /tmp/Release dists/stable/Release

    gpg --batch --yes --quiet --clearsign \
      -o dists/stable/InRelease dists/stable/Release
    gpg --batch --yes --quiet --detach-sign --armor \
      -o dists/stable/Release.gpg dists/stable/Release

    gpg --batch --quiet --armor --export > /apt/oms.asc
    gpg --batch --quiet --export > /tmp/pub.gpg
    cp /tmp/pub.gpg /apt/oms.gpg

    chmod 644 /apt/oms.asc /apt/oms.gpg
    find dists -type f -exec chmod 644 {} +
  '

for arch in amd64 arm64 all; do
  n="$(grep -c '^Package: ' "$REPO_DIR/apt/dists/stable/main/binary-$arch/Packages" || true)"
  note "binary-$arch: $n package(s)"
done

# --- the tap --------------------------------------------------------------

OMS_VERSION="$(newest_version oms)"
OMSF_VERSION="$(newest_version omsf)"

tarball_sha() {
  local tool="$1" version="$2" file="$3"
  cut -d' ' -f1 < "$REPO_DIR/releases/$tool/$version/$file.sha256"
}

case " $TOUCHED " in *" oms "*)
  say "Writing Formula/oms.rb for $OMS_VERSION"
  f="oms-$OMS_VERSION-any.tar.gz"
  cat > "$TAP_DIR/Formula/oms.rb" <<FORMULA
# Generated by tools/publish.sh in omelhorsite/oms-packages. Do not edit by hand.
class Oms < Formula
  desc "Command line client for omelhorsite"
  homepage "$HOMEPAGE"
  url "$BASE_URL/releases/oms/$OMS_VERSION/$f"
  version "$OMS_VERSION"
  sha256 "$(tarball_sha oms "$OMS_VERSION" "$f")"

  depends_on "node"

  def install
    libexec.install "oms.js"
    chmod 0755, libexec/"oms.js"
    (bin/"oms").write_env_script libexec/"oms.js",
                                 PATH: "#{Formula["node"].opt_bin}:\$PATH"
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/oms --version")
  end
end
FORMULA
;;
esac

case " $TOUCHED " in *" omsf "*)
  say "Writing Formula/omsf.rb for $OMSF_VERSION"
  amd="omsf-$OMSF_VERSION-linux-amd64.tar.gz"
  arm="omsf-$OMSF_VERSION-linux-arm64.tar.gz"
  cat > "$TAP_DIR/Formula/omsf.rb" <<FORMULA
# Generated by tools/publish.sh in omelhorsite/oms-packages. Do not edit by hand.
class Omsf < Formula
  desc "Mount omelhorsite storage as a local filesystem over FUSE"
  homepage "$HOMEPAGE"
  version "$OMSF_VERSION"

  depends_on :linux

  on_intel do
    url "$BASE_URL/releases/omsf/$OMSF_VERSION/$amd"
    sha256 "$(tarball_sha omsf "$OMSF_VERSION" "$amd")"
  end

  on_arm do
    url "$BASE_URL/releases/omsf/$OMSF_VERSION/$arm"
    sha256 "$(tarball_sha omsf "$OMSF_VERSION" "$arm")"
  end

  def install
    bin.install "omsf"
  end

  def caveats
    <<~CAVEAT
      omsf mounts over FUSE and needs fuse3 present:
        Debian, Ubuntu   sudo apt-get install fuse3
        Fedora           sudo dnf install fuse3
        Arch             sudo pacman -S fuse3

      macOS is not supported yet. That build needs macFUSE headers and will
      arrive as its own release.
    CAVEAT
  end

  test do
    assert_match "Mount OMS Storage", shell_output("#{bin}/omsf --help")
  end
end
FORMULA
;;
esac

# --- the pages ------------------------------------------------------------

say "Generating index.html and README.md for $BASE_URL"

render() {
  sed -e "s|@BASE_URL@|$BASE_URL|g" \
      -e "s|@TAP_REPO@|$TAP_REPO|g" \
      -e "s|@TAP_NAME@|$TAP_NAME|g" \
      -e "s|@OMS_VERSION@|$OMS_VERSION|g" \
      -e "s|@OMSF_VERSION@|$OMSF_VERSION|g" \
      -e "s|@FINGERPRINT@|$FINGERPRINT|g" \
      -e "s|@KEEP_VERSIONS@|$KEEP_VERSIONS|g" \
      "$1" > "$2"
}

render "$TOOLS_DIR/templates/index.html.tmpl" "$REPO_DIR/index.html"
render "$TOOLS_DIR/templates/README.md.tmpl" "$REPO_DIR/README.md"
touch "$REPO_DIR/.nojekyll"

host="$(printf '%s' "$BASE_URL" | sed -E 's#^https?://([^/]+).*#\1#')"
if [ "$host" = "omelhorsite.github.io" ]; then
  rm -f "$REPO_DIR/CNAME"
else
  printf '%s\n' "$host" > "$REPO_DIR/CNAME"
  note "CNAME $host"
fi

cat > "$TAP_DIR/README.md" <<TAPREADME
<p align="center">
  <img src="./docs/brand/logo.svg" width="84" alt="O Melhor Site · Homebrew">
</p>

# O Melhor Site · Homebrew

Homebrew tap for the omelhorsite command line tools. The formulas are generated
by \`tools/publish.sh\` in
[omelhorsite/oms-packages](https://github.com/omelhorsite/oms-packages) and download
tarballs from <$BASE_URL>.

## Install the tools

\`\`\`sh
brew tap $TAP_NAME $TAP_REPO
brew trust $TAP_NAME
brew install oms
brew install omsf   # Linux only for now
\`\`\`

Homebrew will not load a formula from a third-party tap until the tap is
trusted, so \`brew trust\` is required rather than advisory.

| Formula | Version | Platforms |
| --- | --- | --- |
| \`oms\` | $OMS_VERSION | macOS and Linux, needs node 20 or newer |
| \`omsf\` | $OMSF_VERSION | Linux amd64 and arm64, needs fuse3 |

Debian and Ubuntu users can use the signed apt repository instead, which is
described on <$BASE_URL>.

Editing a formula here by hand is pointless: the next publish overwrites it.
TAPREADME

# --- commit and push -----------------------------------------------------

published=""
for tool in $TOUCHED; do
  case "$tool" in
    oms) published="$published oms $OMS_VERSION," ;;
    omsf) published="$published omsf $OMSF_VERSION," ;;
  esac
done
published="$(printf '%s' "$published" | sed 's/^ //; s/,$//')"

commit_and_push() {
  local dir="$1" subject="$2"
  if [ -z "$(git -C "$dir" status --porcelain)" ]; then
    note "$(basename "$dir"): nothing changed"
    return
  fi
  git -C "$dir" add -A
  git -C "$dir" commit -q -F - <<MSG
$subject

Built from local checkouts and published as static files. The apt index is
regenerated whole and signed with the repository key; the formulas and the
install page are generated from tools/templates.

Claude-Session: https://claude.ai/code/session_01VBvQEsTxCyxWn3UjEFzMij
MSG
  git -C "$dir" push -q origin HEAD
  say "$(basename "$dir"): $(git -C "$dir" log --oneline -1)"
}

commit_and_push "$REPO_DIR" "publish $published"
commit_and_push "$TAP_DIR" "publish $published"

say "Published to $BASE_URL"
note "apt   deb [signed-by=/etc/apt/keyrings/oms.gpg] $BASE_URL/apt stable main"
note "brew  brew tap $TAP_NAME $TAP_REPO && brew trust $TAP_NAME"
