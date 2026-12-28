[ -r "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"
[ -r "$HOME/.rover/env" ] && source "$HOME/.rover/env"

# settings.env in mise config is ignored for profile resolution (2026.9.1); only this var selects mise.dev.toml
export MISE_ENV=dev

# fnox resolves secrets on every cd; without this a stale AWS session turns
# that into a blocking prompt instead of a warning.
export FNOX_NON_INTERACTIVE=1

# Whisper name: REEDS_PREFIX (from Claude settings.json) plus a sayable suffix
# derived from the session id. Composed, never appended, so the many shells a
# session spawns all land on the same value. Cached: the profile re-runs on
# every Bash tool call.
if [[ -n ${CLAUDE_CODE_SESSION_ID:-} ]]; then
  _reeds_cache="${XDG_CACHE_HOME:-$HOME/.cache}/reeds/sender-v2-${CLAUDE_CODE_SESSION_ID:0:8}"
  if [[ ! -r $_reeds_cache ]]; then
    mkdir -p "${_reeds_cache:h}"
    if command -v reeds-name >/dev/null 2>&1; then
      reeds-name "$CLAUDE_CODE_SESSION_ID" > "$_reeds_cache" 2>/dev/null || true
    fi
  fi
  if [[ -r $_reeds_cache ]]; then
    _reeds_suffix="$(<$_reeds_cache)"
    if [[ -n $_reeds_suffix ]]; then
      _reeds_base="${REEDS_PREFIX:-${REEDS_SENDER:-claude}}"
      export REEDS_SENDER="${_reeds_base%-$_reeds_suffix}-$_reeds_suffix"
    fi
  fi
  unset _reeds_cache _reeds_suffix _reeds_base
fi
