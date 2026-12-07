"""tmux-prefix: C-a over SSH, C-s locally, including dynamic reattach."""

import os
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "bin" / "tmux-prefix"


def run_with_fake_tmux(show_env_output, exit_code=0, env_extra=None, *args):
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        log = tmp_path / "tmux.log"
        fake = tmp_path / "tmux"
        fake.write_text(
            f"""#!/bin/sh
if [ "$1" = "show-environment" ]; then
  printf '%s\\n' {show_env_output!r}
  exit {exit_code}
fi
printf '%s\\n' "$*" >> {str(log)!r}
"""
        )
        fake.chmod(fake.stat().st_mode | stat.S_IEXEC)
        env = {"PATH": f"{tmp_path}:{os.environ['PATH']}", "HOME": str(tmp_path)}
        if env_extra:
            env.update(env_extra)
        res = subprocess.run([str(SCRIPT), *args], env=env, capture_output=True, text=True, check=True)
        assert res.stderr == ""
        return log.read_text().strip()


class TmuxPrefixTests(unittest.TestCase):
    def test_ssh_session_env_uses_ctrl_a(self):
        logged = run_with_fake_tmux("SSH_CONNECTION=1.2.3.4 5555 5.6.7.8 22", 0, {}, "main")
        self.assertEqual(logged, "unbind-key C-s ; set-option -g prefix C-a ; bind-key C-a send-prefix")

    def test_local_reattach_overrides_stale_server_ssh_env(self):
        logged = run_with_fake_tmux(
            "-SSH_CONNECTION",
            0,
            {"SSH_CONNECTION": "1.2.3.4 5555 5.6.7.8 22"},
            "main",
        )
        self.assertEqual(logged, "unbind-key C-a ; set-option -g prefix C-s ; bind-key C-s send-prefix")

    def test_fallback_to_process_env_when_show_env_empty(self):
        logged = run_with_fake_tmux("", 1, {"SSH_CONNECTION": "1.2.3.4 5555 5.6.7.8 22"})
        self.assertEqual(logged, "unbind-key C-s ; set-option -g prefix C-a ; bind-key C-a send-prefix")

    def test_local_default_uses_ctrl_s(self):
        logged = run_with_fake_tmux("", 1, {})
        self.assertEqual(logged, "unbind-key C-a ; set-option -g prefix C-s ; bind-key C-s send-prefix")


if __name__ == "__main__":
    unittest.main()
