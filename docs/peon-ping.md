# peon-ping

`install.sh` links `.claude/hooks/peon-ping/config.json` and applies
`patches/peon-ping-*.patch` to the Homebrew `peon.sh`. Because `brew upgrade`
overwrites `peon.sh`, rerun `install.sh` after upgrading. It tells you if a
patch no longer applies.

`peon-ping-headphones.patch` changes `headphones_only` so it checks the output
device sounds actually play on. It counts only Bluetooth, USB, and
headphone-named outputs, leaving aggregate, virtual, and display outputs quiet.
