"""usage-report, bar-usage, and agy-title: per-pane context/spend and account-wide rollups."""

import datetime
import json
import os
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

BIN = Path(__file__).resolve().parents[1] / "bin"


def make_fake_tmux(tmp_path: Path) -> Path:
    log = tmp_path / "tmux.log"
    fake = tmp_path / "tmux"
    fake.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$*\" >> {str(log)!r}\n")
    fake.chmod(fake.stat().st_mode | stat.S_IEXEC)
    return log


def clean_path(prefix: Path | None = None) -> str:
    """Drop mise shims so overriding HOME does not trip untrusted parent mise configs."""
    entries = [
        p
        for p in os.environ.get("PATH", "").split(os.pathsep)
        if p and not p.rstrip("/").endswith("/mise/shims")
    ]
    if prefix is not None:
        entries.insert(0, str(prefix))
    return os.pathsep.join(entries)


class UsageTests(unittest.TestCase):
    def test_claude_work_records_daily_spend_and_sets_pane_usage(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            state = tmp_path / "state"
            log = make_fake_tmux(tmp_path)
            env = {
                "PATH": clean_path(tmp_path),
                "HOME": str(tmp_path),
                "USAGE_STATE_DIR": str(state),
                "BAR_HOME": str(tmp_path / "bar"),
                "CLAUDE_CONFIG_DIR": "/Users/niels/.claude",
                "TMUX_PANE": "%11",
            }
            p1 = json.dumps({
                "session_id": "sess-a",
                "context_window": {"used_percentage": 47.4},
                "cost": {"total_cost_usd": 1.25},
            })
            p2 = json.dumps({
                "session_id": "sess-b",
                "context_window": {"used_percentage": 82.0},
                "cost": {"total_cost_usd": 2.50},
            })
            subprocess.run(
                [str(BIN / "usage-report"), "claude"],
                input=p1,
                env=env,
                cwd=tmp_path,
                text=True,
                check=True,
            )
            subprocess.run(
                [str(BIN / "usage-report"), "claude"],
                input=p2,
                env=env,
                cwd=tmp_path,
                text=True,
                check=True,
            )

            lines = log.read_text().strip().splitlines()
            self.assertIn("@pb_usage #[fg=#9ccfd8]47%#[default] #[fg=#908caa]$1.25#[default]", lines[0])
            self.assertIn("@pb_usage #[fg=#f6c177]82%#[default] #[fg=#908caa]$2.50#[default]", lines[1])

            today = datetime.date.today().isoformat()
            work_out = subprocess.run(
                [str(BIN / "bar-usage"), "summarise-work", today],
                env=env,
                cwd=tmp_path,
                capture_output=True,
                text=True,
                check=True,
            ).stdout.strip()
            self.assertEqual(work_out, "#[fg=#908caa]work #[fg=#ebbcba]$3.75#[fg=#e0def4]")

    def test_claude_personal_does_not_pollute_work_ledger(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            state = tmp_path / "state"
            make_fake_tmux(tmp_path)
            env = {
                "PATH": clean_path(tmp_path),
                "HOME": str(tmp_path),
                "USAGE_STATE_DIR": str(state),
                "CLAUDE_CONFIG_DIR": "/Users/niels/.claude-personal",
                "TMUX_PANE": "%12",
            }
            payload = json.dumps({
                "session_id": "sess-p",
                "context_window": {"used_percentage": 93},
                "cost": {"total_cost_usd": 4.0},
            })
            subprocess.run(
                [str(BIN / "usage-report"), "claude"],
                input=payload,
                env=env,
                cwd=tmp_path,
                text=True,
                check=True,
            )
            today = datetime.date.today().isoformat()
            self.assertFalse((state / f"claude-work-{today}").exists())

    def test_summarise_personal_5h_and_7d(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            cache = tmp_path / "personal.json"
            cache.write_text(json.dumps({
                "five_hour": {"utilization": 18.7},
                "seven_day": {"utilization": 74.2},
            }))
            out = subprocess.run(
                [str(BIN / "bar-usage"), "summarise-personal", str(cache)],
                env={"PATH": clean_path(), "HOME": tmp, "BAR_HOME": str(tmp_path / "bar")},
                cwd=tmp_path,
                capture_output=True,
                text=True,
                check=True,
            ).stdout.strip()
            self.assertEqual(
                out,
                "#[fg=#908caa]pers #[fg=#6e6a86]5h #[fg=#9ccfd8]18% #[fg=#6e6a86]7d #[fg=#f6c177]74%#[fg=#e0def4]",
            )

    def test_agy_title_and_quota_summary(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            state = tmp_path / "state"
            log = make_fake_tmux(tmp_path)
            env = {
                "PATH": clean_path(tmp_path),
                "HOME": str(tmp_path),
                "USAGE_STATE_DIR": str(state),
                "TMUX_PANE": "%15",
            }
            payload = json.dumps({
                "conversation_title": "Setting up usage billing",
                "agent_state": "working",
                "context_window": {"used_percentage": 31},
                "cost": {"total_usd": 0.42},
                "quota": {
                    "pro": {"remaining_fraction": 0.84, "reset_in_seconds": 3600},
                    "flash": {"remaining_fraction": 0.95},
                },
            })
            res = subprocess.run(
                [str(BIN / "agy-title")],
                input=payload,
                env=env,
                cwd=tmp_path,
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertEqual(res.stdout.strip(), "agy ● Setting up usage billing")
            self.assertIn("@pb_usage #[fg=#9ccfd8]31%#[default] #[fg=#908caa]$0.42#[default]", log.read_text())

            agy_out = subprocess.run(
                [str(BIN / "bar-usage"), "summarise-agy", str(state / "agy-quota.json")],
                env={"PATH": clean_path(), "HOME": str(tmp_path), "BAR_HOME": str(tmp_path / "bar")},
                cwd=tmp_path,
                capture_output=True,
                text=True,
                check=True,
            ).stdout.strip()
            self.assertEqual(agy_out, "#[fg=#908caa]agy #[fg=#9ccfd8]16%#[fg=#e0def4]")

            agy_compact = subprocess.run(
                [str(BIN / "bar-usage"), "summarise-agy-compact", str(state / "agy-quota.json")],
                env={"PATH": os.environ["PATH"], "HOME": str(tmp_path), "BAR_HOME": str(tmp_path / "bar")},
                capture_output=True,
                text=True,
                check=True,
            ).stdout.strip()
            self.assertEqual(agy_compact, "#[fg=#908caa]✦ #[fg=#9ccfd8]16%#[fg=#e0def4]")

    def test_summarise_personal_compact(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp) / "personal.json"
            cache.write_text(json.dumps({
                "five_hour": {"utilization": 18.7},
                "seven_day": {"utilization": 74.2},
            }))
            out = subprocess.run(
                [str(BIN / "bar-usage"), "summarise-personal-compact", str(cache)],
                env={"PATH": os.environ["PATH"], "HOME": tmp, "BAR_HOME": str(Path(tmp) / "bar")},
                capture_output=True,
                text=True,
                check=True,
            ).stdout.strip()
            self.assertEqual(
                out,
                "#[fg=#908caa] #[fg=#9ccfd8]18%#[fg=#6e6a86]/#[fg=#f6c177]74%#[fg=#e0def4]",
            )


if __name__ == "__main__":
    unittest.main()
