"""reeds-name, reeds-pane-bind, and reeds-claude-hooks: tmux pane identity and hook wiring."""

import json
import os
import re
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REEDS_NAME = ROOT / "bin" / "reeds-name"
REEDS_PANE_BIND = ROOT / "bin" / "reeds-pane-bind"
REEDS_CLAUDE_HOOKS = ROOT / "bin" / "reeds-claude-hooks"


def make_fake_tmux(tmp_path: Path, state: dict[str, str]) -> tuple[Path, Path]:
    state_file = tmp_path / "tmux_state.json"
    state_file.write_text(json.dumps(state), encoding="utf-8")
    log_file = tmp_path / "tmux.log"
    fake = tmp_path / "tmux"
    fake.write_text(
        f"""#!{sys.executable}
import json, sys
from pathlib import Path

state_path = Path({str(state_file)!r})
log_path = Path({str(log_file)!r})
with log_path.open("a", encoding="utf-8") as fh:
    fh.write(" ".join(sys.argv[1:]) + "\\n")

state = json.loads(state_path.read_text(encoding="utf-8"))
args = sys.argv[1:]
if args[:3] == ["show-options", "-pqv", "-t"]:
    opt = args[4]
    val = state.get(opt, "")
    if val:
        print(val)
elif args[:3] == ["set-option", "-pq", "-t"]:
    state[args[4]] = args[5]
    state_path.write_text(json.dumps(state), encoding="utf-8")
elif args[:3] == ["set-option", "-puq", "-t"]:
    state.pop(args[4], None)
    state_path.write_text(json.dumps(state), encoding="utf-8")
""",
        encoding="utf-8",
    )
    fake.chmod(fake.stat().st_mode | stat.S_IEXEC)
    return state_file, log_file


class ReedsHooksTests(unittest.TestCase):
    def test_reeds_name_is_deterministic_valid_segment(self):
        out1 = subprocess.check_output([str(REEDS_NAME), "session-123"], text=True).strip()
        out2 = subprocess.check_output([str(REEDS_NAME), "session-123"], text=True).strip()
        self.assertEqual(out1, out2)
        self.assertRegex(out1, r"^[a-z0-9_-]+$")

    def test_pane_bind_sets_and_clears_auto_name(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            state_file, _ = make_fake_tmux(tmp_path, {})
            env = {
                "PATH": f"{tmp_path}:{os.environ['PATH']}",
                "TMUX_PANE": "%12",
            }
            payload = json.dumps({"hookEventName": "SessionStart", "conversationId": "conv-abc"})
            res = subprocess.run(
                [str(REEDS_PANE_BIND), "--agent", "agy"],
                input=payload,
                env=env,
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertEqual(res.stdout.strip(), "{}")
            state = json.loads(state_file.read_text(encoding="utf-8"))
            self.assertTrue(state["@reeds_name"].startswith("agy-"))
            self.assertEqual(state["@reeds_auto_name"], state["@reeds_name"])
            self.assertTrue(re.match(r"^[a-z0-9_-]{1,48}$", state["@reeds_name"]))

            end_payload = json.dumps({"hook_event_name": "SessionEnd", "session_id": "conv-abc"})
            subprocess.run(
                [str(REEDS_PANE_BIND)],
                input=end_payload,
                env=env,
                capture_output=True,
                text=True,
                check=True,
            )
            state_after = json.loads(state_file.read_text(encoding="utf-8"))
            self.assertEqual(state_after, {})

    def test_pane_bind_preserves_manual_override(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            state_file, _ = make_fake_tmux(tmp_path, {"@reeds_name": "crate"})
            env = {
                "PATH": f"{tmp_path}:{os.environ['PATH']}",
                "TMUX_PANE": "%4",
            }
            payload = json.dumps({"hook_event_name": "SessionStart", "session_id": "sess-999"})
            subprocess.run(
                [str(REEDS_PANE_BIND), "--agent", "claude"],
                input=payload,
                env=env,
                capture_output=True,
                text=True,
                check=True,
            )
            subprocess.run(
                [str(REEDS_PANE_BIND), "--clear"],
                input="{}",
                env=env,
                capture_output=True,
                text=True,
                check=True,
            )
            state = json.loads(state_file.read_text(encoding="utf-8"))
            self.assertEqual(state, {"@reeds_name": "crate"})

    def test_reeds_claude_hooks_merges_idempotently(self):
        with tempfile.TemporaryDirectory() as tmp:
            settings_path = Path(tmp) / "settings.json"
            initial = {
                "env": {"REEDS_SENDER": "claude-main"},
                "hooks": {
                    "Stop": [{"matcher": "", "hooks": [{"type": "command", "command": "peon.sh"}]}]
                },
            }
            settings_path.write_text(json.dumps(initial), encoding="utf-8")

            subprocess.run([str(REEDS_CLAUDE_HOOKS), str(settings_path)], check=True)
            first = json.loads(settings_path.read_text(encoding="utf-8"))
            self.assertEqual(first["env"]["REEDS_PREFIX"], "claude")
            self.assertEqual(first["env"]["REEDS_PERM_TIMEOUT"], "120")
            self.assertEqual(len(first["hooks"]["Stop"]), 2)
            self.assertEqual(len(first["hooks"]["PermissionRequest"]), 1)
            self.assertEqual(len(first["hooks"]["SessionStart"]), 1)
            self.assertEqual(len(first["hooks"]["SessionEnd"]), 1)

            subprocess.run([str(REEDS_CLAUDE_HOOKS), str(settings_path)], check=True)
            second = json.loads(settings_path.read_text(encoding="utf-8"))
            self.assertEqual(first, second)


if __name__ == "__main__":
    unittest.main()
