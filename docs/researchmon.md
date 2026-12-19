# researchmon

`researchmon`: tracks explicitly selected Codex research threads on the shared
local app server. `researchmon track <thread-id>` adds a thread; `untrack`
removes it, and `list` prints tracked IDs. Inside a Codex tool shell, the ID
defaults to `CODEX_THREAD_ID`. The sampler polls every five seconds and sets
the tmux option `@research_line`, which the bar reads without forking. Waiting,
idle, unloaded, and error states are shown separately. Idle does not imply
research is done. `researchmon sample` queries live status; `status` reads the
cached copy and reports disconnected once it goes stale. Written in Gleam
(`gleam/`, tests via `gleam test`); `install.sh` builds the erlang-shipment
the `bin/researchmon` wrapper runs, so the sampler needs Erlang and Gleam.
It uses the existing daemon socket without starting or resuming Codex tasks.
Override `RESEARCHMON_SOCKET` for a different Unix socket or
`RESEARCHMON_HOME` for a different state directory (keep it short: the daemon
lock is a unix socket in it, capped at 104 bytes on macOS). Requires
a Codex daemon with the local WebSocket control interface.
