#!/bin/bash
# Usage: scripts/check-bash-syntax.sh
# Parses every bash script in the repo with bash -n, so a syntax error fails CI before any test runs.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"

is_bash() {
  head -n 1 "$1" | grep -q 'bash'
}

bin_scripts() {
  local file
  for file in "$root"/bin/*; do
    [ -f "$file" ] && is_bash "$file" && echo "$file"
  done
  return 0
}

check() {
  bash -n "$1" && echo "ok $1"
}

check "$root/install.sh"
check "$root/bin/bar-lib"
bin_scripts | while IFS= read -r file; do
  check "$file"
done
