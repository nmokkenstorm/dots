#!/usr/bin/env bash
# Usage: scripts/install-gleam.sh <dest-dir>
# Downloads the pinned Linux musl Gleam release binary and verifies its SHA-256 checksum.
set -euo pipefail

version="1.19.2"
dest="${1:?usage: scripts/install-gleam.sh <dest-dir>}"

case "$(uname -m)" in
  x86_64)
    target="x86_64-unknown-linux-musl"
    sha256="2ba2afb66ca9f6dcc01a4a6e9169b6942963bad6483bec9571ddc078cfe6f41f"
    ;;
  aarch64 | arm64)
    target="aarch64-unknown-linux-musl"
    sha256="d1d1a9d53f6b317c0563a4806873c8ccace54291ead023373728af379402d4f1"
    ;;
  *)
    echo "install-gleam: unsupported architecture $(uname -m)" >&2
    exit 1
    ;;
esac

archive="gleam-v${version}-${target}.tar.gz"
url="https://github.com/gleam-lang/gleam/releases/download/v${version}/${archive}"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

curl -fsSL "$url" -o "$tmp/$archive"
printf '%s  %s\n' "$sha256" "$tmp/$archive" | sha256sum -c -
mkdir -p "$dest"
tar -xzf "$tmp/$archive" -C "$dest" gleam
"$dest/gleam" --version
