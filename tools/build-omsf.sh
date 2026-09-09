#!/usr/bin/env bash
#
# Builds the `omsf` packages from a checkout of omelhorsite-fuse.
#
# Two architectures, each built by a native toolchain in a container of that
# platform. The default feature set (linux-mount) talks to the kernel ABI
# directly, so no libfuse headers are needed at build time; fuse3 is a runtime
# dependency only. macOS needs macFUSE headers and is not built here yet.

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

need docker

[ -d "$OMSF_DIR" ] || die "no checkout at $OMSF_DIR (set OMSF_DIR)"

VERSION="$(omsf_version)"
[ -n "$VERSION" ] || die "could not read the version out of $OMSF_DIR/Cargo.toml"

BIN_NAME="$(sed -n '/^\[\[bin\]\]/,/^\[/p' "$OMSF_DIR/Cargo.toml" | sed -n 's/^name = "\(.*\)"$/\1/p' | head -1)"
[ "$BIN_NAME" = "omsf" ] || die "the binary in $OMSF_DIR/Cargo.toml is called '$BIN_NAME', expected 'omsf'"

mkdir -p "$BUILD_DIR"
OUT="$BUILD_DIR/stage/omsf"
rm -rf "$OUT"
mkdir -p "$OUT"

docker volume create oms-cargo-registry >/dev/null

say "Building omsf $VERSION from $OMSF_DIR"

for arch in amd64 arm64; do
  say "cargo build --release on linux/$arch"
  docker volume create "oms-target-$arch" >/dev/null
  docker_run "linux/$arch" \
    -v oms-cargo-registry:/usr/local/cargo/registry \
    -v "oms-target-$arch:/build/target" \
    -v "$OMSF_DIR:/src:ro" \
    -v "$OUT:/out" \
    -w /build \
    "$RUST_IMAGE" bash -euo pipefail -c '
      cp -r /src/src /src/Cargo.toml /src/Cargo.lock /build/
      cargo build --release --locked
      strip target/release/omsf
      cp target/release/omsf "/out/omsf-'"$arch"'"
    '
  note "$(cd "$OUT" && ls -la "omsf-$arch" | awk '{print $5" bytes"}')"
done

for arch in amd64 arm64; do
  ROOT="$BUILD_DIR/stage/omsf-deb-$arch"
  rm -rf "$ROOT"
  mkdir -p "$ROOT/DEBIAN" "$ROOT/usr/bin"
  install -m 755 "$OUT/omsf-$arch" "$ROOT/usr/bin/omsf"

  size_kb=$(( ($(wc -c < "$OUT/omsf-$arch") + 1023) / 1024 ))

  cat > "$ROOT/DEBIAN/control" <<CONTROL
Package: omsf
Version: $VERSION
Architecture: $arch
Maintainer: $MAINTAINER
Installed-Size: $size_kb
Depends: fuse3
Section: utils
Priority: optional
Homepage: $HOMEPAGE
Description: Mount omelhorsite storage as a local filesystem
 omsf mounts OMS Storage on a directory over FUSE, so ordinary tools read and
 write it without knowing there is an API underneath. Metadata is cached,
 reads are fetched in blocks and writes are staged locally before upload.
CONTROL

  DEB="omsf_${VERSION}_${arch}.deb"
  docker_run linux/arm64 -v "$BUILD_DIR:/build" "$DEBIAN_IMAGE" \
    dpkg-deb --build --root-owner-group "/build/stage/omsf-deb-$arch" "/build/$DEB" >/dev/null
  note "$DEB"

  TAR="omsf-${VERSION}-linux-${arch}.tar.gz"
  rm -rf "$OUT/tar-$arch"
  mkdir -p "$OUT/tar-$arch"
  install -m 755 "$OUT/omsf-$arch" "$OUT/tar-$arch/omsf"
  rm -f "$BUILD_DIR/$TAR"
  COPYFILE_DISABLE=1 tar --no-xattrs --uid 0 --gid 0 --uname root --gname root \
    -czf "$BUILD_DIR/$TAR" -C "$OUT/tar-$arch" omsf
  note "$TAR"
done

rm -rf "$BUILD_DIR/stage"
say "omsf $VERSION is in $BUILD_DIR"
