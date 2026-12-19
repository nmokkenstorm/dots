# tmux status bar

## bar

`bar` is a second tmux status row built from modules. Each module publishes its
segment into the tmux option `@bar_<name>`: daemons go through `bin/bar-lib`,
and one-shots call `bar set <name> <text>`. `bar mount` builds
`status-format[1]` from `~/.config/tmux/bar/modules`, so no `#()` runs on the
row.

Modules:

- `bar-sys`: statmon's samples plus CPU and battery
- `bar-pr`: open PRs per repo from `~/.config/tmux/bar/repos`
- `bar-reeds`: whisper topics waiting on a human

## statmon

`statmon` is the sampler daemon behind the tmux status bar. It writes files
under `~/.statmon/` and the bar cats them, so samplers are never forked from
`#()`.

## throb

`throb` puts a rainbow throbber in the tmux status bar with room for a passing
thought via `throb -t "..."`. Press `prefix+T` to toggle it; its log lives
under `~/.throb/`.
