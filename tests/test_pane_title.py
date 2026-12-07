"""pane-title & agy-pane-title: portable OSC 2 / tmux title updates and smart agy hook formatting."""

import json
import os
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PANE_TITLE = ROOT / "bin" / "pane-title"
AGY_HOOK = ROOT / "bin" / "agy-pane-title"


def make_fake_tmux(tmp_path: Path) -> Path:
    log = tmp_path / "tmux.log"
    fake = tmp_path / "tmux"
    fake.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$*\" >> {str(log)!r}\n")
    fake.chmod(fake.stat().st_mode | stat.S_IEXEC)
    return log


class PaneTitleTests(unittest.TestCase):
    def test_inside_tmux_uses_select_pane_and_sanitizes(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            log = make_fake_tmux(tmp_path)
            env = {
                "PATH": f"{tmp_path}:{os.environ['PATH']}",
                "TMUX": "/tmp/tmux-1000/default,123,0",
                "TMUX_PANE": "%7",
            }
            subprocess.run([str(PANE_TITLE), "ssh asahi\n\x07ok"], env=env, check=True)
            self.assertEqual(log.read_text().strip(), "select-pane -t %7 -T ssh asahi ok")

    def test_agy_hook_strips_filler_and_marks_state(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            log = make_fake_tmux(tmp_path)
            env = {
                "PATH": f"{tmp_path}:{os.environ['PATH']}",
                "TMUX": "/tmp/tmux-1000/default,123,0",
                "TMUX_PANE": "%9",
            }
            payload = json.dumps({
                "hookEventName": "PreInvocation",
                "lastUserInput": "please can you inspect https://github.com/nusje2000/dots/tree/feat/single-session-tmux?",
                "cwd": "/repo/dots",
            })
            res = subprocess.run([str(AGY_HOOK)], input=payload, env=env, capture_output=True, text=True, check=True)
            self.assertEqual(res.stdout.strip(), "{}")

            stop_payload = json.dumps({
                "hookEventName": "Stop",
                "lastUserInput": "[disconnected]\n=== log ===\ncan we also reload our local config?",
                "cwd": "/repo/dots",
            })
            res2 = subprocess.run([str(AGY_HOOK)], input=stop_payload, env=env, capture_output=True, text=True, check=True)
            self.assertEqual(res2.stdout.strip(), "{}")

            lines = log.read_text().strip().splitlines()
            self.assertEqual(lines[0], "select-pane -t %9 -T agy ● inspect single-session-tmux")
            self.assertEqual(lines[1], "select-pane -t %9 -T agy ✓ can we also reload our local config")


if __name__ == "__main__":
    unittest.main()
