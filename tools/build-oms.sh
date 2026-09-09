#!/usr/bin/env bash
#
# Builds the `oms` package from a checkout of omelhorsite-cli.
#
# The npm build leaves dependencies external and lets the registry install them.
# A .deb and a Homebrew tarball cannot, so everything is bundled into one file
# that node runs on its own; the only runtime dependency left is node itself.

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

need docker
need bun

[ -d "$OMS_CLI_DIR" ] || die "no checkout at $OMS_CLI_DIR (set OMS_CLI_DIR)"

VERSION="$(oms_version)"
[ -n "$VERSION" ] || die "could not read the version out of $OMS_CLI_DIR/package.json"

STAGE="$BUILD_DIR/stage/oms"
rm -rf "$STAGE"
mkdir -p "$STAGE" "$BUILD_DIR"

say "Building oms $VERSION from $OMS_CLI_DIR"

( cd "$OMS_CLI_DIR" && bun install --frozen-lockfile )

# No --packages external: the bundle carries the SDK and citty with it.
( cd "$OMS_CLI_DIR" && bun build src/main.ts \
    --target node \
    --format esm \
    --banner '#!/usr/bin/env node' \
    --outfile "$STAGE/oms.js" )

chmod 755 "$STAGE/oms.js"
note "bundle $(( $(wc -c < "$STAGE/oms.js") / 1024 )) KiB"

say "Checking the bundle runs on stock node"
reported="$(docker_run linux/arm64 -v "$STAGE:/stage:ro" "$NODE_IMAGE" \
  node /stage/oms.js --version 2>&1 | tr -d '\r')"
[ "$reported" = "$VERSION" ] || die "the bundle reports '$reported', expected '$VERSION'. A dependency did not survive bundling."
note "node says $reported"

# --- the .deb -------------------------------------------------------------

ROOT="$BUILD_DIR/stage/oms-deb"
rm -rf "$ROOT"
mkdir -p "$ROOT/DEBIAN" "$ROOT/usr/lib/oms" "$ROOT/usr/bin"

install -m 644 "$STAGE/oms.js" "$ROOT/usr/lib/oms/oms.js"

# Debian calls the interpreter nodejs; NodeSource and everyone else call it
# node. Try both rather than depend on which one is installed.
cat > "$ROOT/usr/bin/oms" <<'SHIM'
#!/bin/sh
if command -v node >/dev/null 2>&1; then
  exec node /usr/lib/oms/oms.js "$@"
fi
if command -v nodejs >/dev/null 2>&1; then
  exec nodejs /usr/lib/oms/oms.js "$@"
fi
echo "oms: node 20 or newer is required but was not found on PATH" >&2
exit 1
SHIM
chmod 755 "$ROOT/usr/bin/oms"

size_kb=$(( ($(wc -c < "$STAGE/oms.js") + 1023) / 1024 + 1 ))

cat > "$ROOT/DEBIAN/control" <<CONTROL
Package: oms
Version: $VERSION
Architecture: all
Maintainer: $MAINTAINER
Installed-Size: $size_kb
Depends: nodejs (>= 20)
Section: utils
Priority: optional
Homepage: $HOMEPAGE
Description: Command line client for omelhorsite
 oms drives the omelhorsite API from a shell: authentication, storage,
 tickets, quotas, short links and cron jobs. It has a stable exit code
 contract, prints JSON when stdout is not a terminal, and describes every
 command it has with "oms manifest --json".
CONTROL

DEB="oms_${VERSION}_all.deb"
docker_run linux/arm64 -v "$BUILD_DIR:/build" "$DEBIAN_IMAGE" \
  dpkg-deb --build --root-owner-group /build/stage/oms-deb "/build/$DEB" >/dev/null
note "$DEB"

# --- the tarball Homebrew downloads ---------------------------------------

TAR="oms-${VERSION}-any.tar.gz"
rm -f "$BUILD_DIR/$TAR"
# --no-xattrs or macOS writes a com.apple.provenance header that every tar on
# the installing side warns about. Ownership is normalised for the same reason.
COPYFILE_DISABLE=1 tar --no-xattrs --uid 0 --gid 0 --uname root --gname root \
  -czf "$BUILD_DIR/$TAR" -C "$STAGE" oms.js
note "$TAR"

rm -rf "$BUILD_DIR/stage"
say "oms $VERSION is in $BUILD_DIR"
