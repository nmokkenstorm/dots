# Zscaler schedule

A root launchd job ticks every 5 minutes, switching Zscaler off in the evening and on in the morning.
The times live in the dotfile `.config/zscaler-schedule/schedule`, and edits apply on the next tick without sudo.

```sh
sudo macos/zscaler-schedule/install       # once; --remove to uninstall
zscaler-hold                              # keep Zscaler on tonight
zscaler-hold 2026-11-20                   # keep it on up to and including that day
zscaler-hold --release
zscaler-hold --status                     # what the job will actually use, and the next slot
```

If the laptop sleeps through a slot, it runs once on wake.
A fresh install or an edit never fires a slot already in the past.
A hold only stops the switch-off: once Zscaler is off, the next on slot brings it back.
