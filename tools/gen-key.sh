#!/usr/bin/env bash
#
# One-off: the key that signs the apt repository.
#
# The private key never enters this repository. It is written to $SIGNING_DIR at
# mode 600 and belongs in a password manager; losing it means every client has
# to trust a new key by hand.

. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

need docker

if [ -f "$SECRET_KEY" ]; then
  die "$SECRET_KEY already exists. Refusing to replace a key that clients may already trust."
fi

mkdir -p "$SIGNING_DIR"
chmod 700 "$SIGNING_DIR"

say "Generating an ed25519 signing key in $DEBIAN_IMAGE"

docker_run linux/arm64 -v "$SIGNING_DIR:/out" \
  -e KEY_NAME="$KEY_NAME" -e KEY_EMAIL="$KEY_EMAIL" \
  "$DEBIAN_IMAGE" bash -euo pipefail -c '
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq gnupg >/dev/null

    export GNUPGHOME=/tmp/gnupg
    mkdir -p "$GNUPGHOME"
    chmod 700 "$GNUPGHOME"

    cat > /tmp/keyparams <<PARAMS
Key-Type: eddsa
Key-Curve: Ed25519
Key-Usage: sign
Name-Real: $KEY_NAME
Name-Email: $KEY_EMAIL
Expire-Date: 0
%no-protection
%commit
PARAMS

    gpg --batch --quiet --generate-key /tmp/keyparams

    fpr=$(gpg --batch --with-colons --list-keys | awk -F: "/^fpr:/ {print \$10; exit}")
    gpg --batch --quiet --armor --export-secret-keys "$fpr" > /out/oms-packages-secret.asc
    gpg --batch --quiet --armor --export "$fpr" > /out/oms-packages-public.asc
    gpg --batch --quiet --export "$fpr" | gpg --batch --dearmor > /out/oms-packages-public.gpg
    printf "%s\n" "$fpr" > /out/fingerprint.txt
  '

chmod 600 "$SECRET_KEY"
chmod 644 "$PUBLIC_KEY" "$SIGNING_DIR/oms-packages-public.gpg" "$SIGNING_DIR/fingerprint.txt"

say "Done"
note "private key  $SECRET_KEY  (mode 600, back this up, never commit it)"
note "public key   $PUBLIC_KEY"
note "fingerprint  $(cat "$SIGNING_DIR/fingerprint.txt")"
