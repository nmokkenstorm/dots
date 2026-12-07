#!/usr/bin/env bash
# Mirror the checked-out commit to GitHub main from a Tangled Spindle push workflow.
# Requires GITHUB_MIRROR_TOKEN (fine-grained PAT with contents:write on the mirror repo).
set -euo pipefail

repo="${GITHUB_MIRROR_REPO:-nmokkenstorm/dots}"
branch="${GITHUB_MIRROR_BRANCH:-main}"

if [ -z "${GITHUB_MIRROR_TOKEN:-}" ]; then
  echo "mirror-github: GITHUB_MIRROR_TOKEN is not set in Tangled repo secrets" >&2
  exit 1
fi

# Pass credentials via GIT_ASKPASS so the token never appears in argv or git remote errors.
askpass=$(mktemp)
trap 'rm -f "$askpass"' EXIT
chmod 700 "$askpass"
cat >"$askpass" <<'EOF'
#!/bin/sh
case "$1" in
  *Username*) printf '%s\n' "x-access-token" ;;
  *) printf '%s\n' "$GITHUB_MIRROR_TOKEN" ;;
esac
EOF

GIT_TERMINAL_PROMPT=0 GIT_ASKPASS="$askpass" \
  git push "https://github.com/${repo}.git" "HEAD:refs/heads/${branch}"
