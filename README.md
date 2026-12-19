# dots

Personal dotfiles for zsh, git, tmux, alacritty, nvim, starship, and btop, plus
a few homegrown tools in `bin/`.

The canonical repo and Spindle CI (`.tangled/workflows/test.yml`) live on
[Tangled](https://tangled.org/@mokkenstorm.dev/dots). GitHub mirrors `main`.

## Install

```sh
./install.sh
```

The script installs brew deps, oh-my-zsh, and TPM, clones alacritty themes, and
symlinks configs into place, including `bin/` tools into `~/.local/bin`. It is
idempotent, so rerun it after adding a tool or config.

## Docs

Longer docs live in [`docs/`](docs/), one page per tool or topic. Keep this
README limited to the install step and the index below: put new tools on their
own page in `docs/` and add one line here instead of appending a section.

- [Neovim worktree picker](docs/nvim-worktree-picker.md): `<leader>gw` worktree
  and branch picker with dirty state, divergence, and CI status
- [tmux status bar](docs/tmux-bar.md): `bar`, `statmon`, and `throb`
- [researchmon](docs/researchmon.md): tracked Codex research threads in the bar
- [train](docs/train.md): merge/release trains, the curses watcher, and
  `glab-merge`
- [transcribe-call](docs/transcribe-call.md): live call transcription with
  whisper.cpp
- [peon-ping](docs/peon-ping.md): config link and patches for the Homebrew hook
- [Stale host routes](docs/stale-routes.md): root job that clears host routes a
  VPN client left behind
- [Zscaler schedule](docs/zscaler-schedule.md): Zscaler off in the evening, on
  in the morning, with holds
