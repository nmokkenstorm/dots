# researchmon

`researchmon` tracks Codex research threads you explicitly select on the shared
local app server. It talks to the existing daemon socket and never starts or
resumes Codex tasks. It requires a Codex daemon with the local WebSocket
control interface.

Commands (inside a Codex tool shell, the thread ID defaults to
`CODEX_THREAD_ID`):

- `researchmon track <thread-id>` adds a thread.
- `untrack` removes one.
- `list` prints the tracked IDs.
- `researchmon sample` queries live status.
- `status` reads the cached copy and reports disconnected once it goes stale.

The sampler polls every five seconds and updates the tmux option
`@research_line`, which the bar reads without forking. It shows waiting, idle,
unloaded, and error states separately. Idle does not imply research is done.

The tool is written in Gleam (`gleam/`, with tests via `gleam test`).
`install.sh` builds the erlang-shipment that the `bin/researchmon` wrapper
runs, so the sampler needs both Erlang and Gleam.

Environment overrides:

- `RESEARCHMON_SOCKET`: point to a different Unix socket.
- `RESEARCHMON_HOME`: point to a different state directory. Keep the path
  short, because the daemon lock is a Unix socket inside it and macOS caps
  socket paths at 104 bytes.
