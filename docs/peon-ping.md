# peon-ping

`install.sh` links `.claude/hooks/peon-ping/config.json` and applies
`patches/peon-ping-*.patch` to the Homebrew `peon.sh`. `brew upgrade` overwrites
that file, so rerun `install.sh` after upgrading; it reports a patch that no
longer applies. `peon-ping-headphones.patch` makes `headphones_only` inspect
the device sounds actually play on and count only Bluetooth, USB and
headphone-named outputs, so aggregate, virtual and display outputs stay quiet.
