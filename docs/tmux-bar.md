# tmux status bar

## bar

`bar`: second tmux status row built from modules. A module publishes its
segment into the tmux option `@bar_<name>` (daemons via `bin/bar-lib`, one-shots
via `bar set <name> <text>`); `bar mount` builds `status-format[1]` from
`~/.config/tmux/bar/modules`, so no `#()` runs on the row. Modules: `bar-sys`
(statmon's samples plus cpu and battery), `bar-pr` (open PRs per repo from
`~/.config/tmux/bar/repos`), `bar-reeds` (whisper topics waiting on a human).

## statmon

`statmon`: sampler daemon behind the tmux status bar. It writes files under
`~/.statmon/` and the bar cats them; samplers are never forked from `#()`.

## throb

`throb`: rainbow throbber for the tmux status bar with room for a passing
thought (`throb -t "..."`); `prefix+T` toggles it, log in `~/.throb/`.
