# train

`train` is a merge/release train runner and curses watcher (python3 >= 3.11). A
train is a plan of `key|label|command` steps stored under
`~/.local/state/train/<id>/`.

Running steps:

- Exit 0 marks a step done, 75 hands it to a human (needs-user), and anything
  else stalls the train.
- Rerunning `train run` resumes past done steps.
- `train run --parallel` runs every unfinished step at once for steps that wait
  on independent outcomes.
- Step stderr streams through while the runner keeps a tail as the failure
  detail.
- For steps driven externally via `train mark` (such as another agent session),
  use `exit 75` as the placeholder command so `train run` hands them over
  instead of completing them.

Marks mirror to the reeds whisper network on `train.<id>.<key>` when the daemon
is reachable. The watcher's `--whispers [prefix]` flag splits the screen 50/50
with a live reeds feed (default prefix `train`). On narrow windows, the two
panes stack instead of sitting side-by-side.

In tmux, `prefix+M` pops up that split view. It shows every attended incomplete
train as its own section, falls back to the latest train when all are done, and
idles when there are none. The popup closes itself when the shown trains
complete on its watch, or you can press `q` or `Esc` to dismiss it.

A train counts as attended if it has a fresh runner heartbeat (`train run`
touches one every 15s) or marks within 4h, stretched to 24h while a step waits
on a human. If a section's live step has a stale heartbeat, it shows "runner
heartbeat lost".

Steps waiting on a human get numbered badges. Press the digit to select a step,
then `d` to mark it done or `s` to skip it (Esc cancels the selection). Rerun
`train run` afterwards if the runner had exited. Because a popup swallows all
keys including the tmux prefix, run `tmux display-popup -C` from any other
terminal if one ever refuses to die.

## A train in one sitting

```sh
train new demo "release demo" <<'EOF'
685|!685 -> main|glab-merge web/app 685
tag|tag rc/demo|git push origin refs/tags/rc/demo
EOF
train run demo      # stops on fail/needs-user; rerun to resume
train watch         # curses table; q quits, exits 0 on completion
train ls
```

## glab-merge

`glab-merge <project> <iid>` waits for a GitLab MR to become mergeable, then
merges it. It exits 75 on human-shaped blocks (conflicts, approvals, tag
protection), so it slots straight into a train step. `GLAB_MERGE_TIMEOUT` caps
the wait in seconds (default 600).
