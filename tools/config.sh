# shellcheck shell=bash
# Shared settings. Sourced by every script in this directory.

# Where the published site answers. Changing this and re-publishing moves every
# URL in the apt sources line, the formulas and the install page.
BASE_URL="${BASE_URL:-https://omelhorsite.github.io/oms-packages}"

TAP_REPO="${TAP_REPO:-https://github.com/omelhorsite/homebrew-oms}"
TAP_NAME="${TAP_NAME:-omelhorsite/oms}"

MAINTAINER="Afonso Coutinho <packages@omelhorsite.pt>"
HOMEPAGE="https://omelhorsite.pt"

KEY_NAME="O Melhor Site packages"
KEY_EMAIL="packages@omelhorsite.pt"

SIGNING_DIR="${SIGNING_DIR:-$HOME/.oms-packages/signing}"
SECRET_KEY="$SIGNING_DIR/oms-packages-secret.asc"
PUBLIC_KEY="$SIGNING_DIR/oms-packages-public.asc"

# Source checkouts the build scripts read.
OMS_CLI_DIR="${OMS_CLI_DIR:-$HOME/Documents/omelhorsite-cli}"
OMSF_DIR="${OMSF_DIR:-$HOME/Documents/omelhorsite-fuse}"

TAP_DIR="${TAP_DIR:-$HOME/Documents/homebrew-oms}"

# How many versions of each tool stay on the site.
KEEP_VERSIONS="${KEEP_VERSIONS:-3}"

DEBIAN_IMAGE="debian:bookworm"
RUST_IMAGE="rust:1-bookworm"
NODE_IMAGE="node:22-bookworm-slim"
BREW_IMAGE="homebrew/brew"
