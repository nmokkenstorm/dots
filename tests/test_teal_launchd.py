"""teal-launchd: the agent plist and the launchctl output parser, with a fake runner in place of launchctl."""

import importlib.machinery
import importlib.util
import plistlib
import tempfile
import unittest
from pathlib import Path

PATH = Path(__file__).resolve().parents[1] / "lib" / "teal" / "teal-launchd"
loader = importlib.machinery.SourceFileLoader("teal_launchd", str(PATH))
tl = importlib.util.module_from_spec(importlib.util.spec_from_loader("teal_launchd", loader))
loader.exec_module(tl)

RUNNING = """gui/501/dev.mokkenstorm.teal-now = {
\tactive count = 1
\tpath = /Users/me/Library/LaunchAgents/dev.mokkenstorm.teal-now.plist
\ttype = LaunchAgent
\tstate = running

\tprogram = /Users/me/.local/bin/teal-now
\tproperties = {
\t\tstate = active
\t}
\tpid = 4242
\tendpoints = {
\t\t"x" = {
\t\t\tstate = active
\t\t}
\t}
}
"""
WAITING = RUNNING.replace("state = running", "state = waiting").replace("\tpid = 4242\n", "")


def fake(responses):
    calls = []

    def runner(args):
        calls.append(args)
        return responses.get(args[0], (0, ""))

    runner.calls = calls
    return runner


class Render(unittest.TestCase):
    def setUp(self):
        self.plist = plistlib.loads(tl.render("/Users/me/.local/bin/teal-now", "/Users/me", "/Users/me/.local/state/teal-now/teal-now.log").encode())

    def test_keeps_the_daemon_alive(self):
        self.assertEqual(self.plist["Label"], "dev.mokkenstorm.teal-now")
        self.assertEqual(self.plist["ProgramArguments"], ["/Users/me/.local/bin/teal-now", "run"])
        self.assertIs(self.plist["RunAtLoad"], True)
        self.assertIs(self.plist["KeepAlive"], True)
        self.assertEqual(self.plist["ThrottleInterval"], 30)

    def test_path_finds_media_control_and_goat(self):
        entries = self.plist["EnvironmentVariables"]["PATH"].split(":")
        self.assertIn("/Users/me/.local/bin", entries)
        self.assertIn("/opt/homebrew/bin", entries)

    def test_logs_to_the_state_log(self):
        self.assertEqual(self.plist["StandardOutPath"], "/Users/me/.local/state/teal-now/teal-now.log")
        self.assertEqual(self.plist["StandardErrorPath"], self.plist["StandardOutPath"])

    def test_no_tilde_survives(self):
        self.assertNotIn("~", tl.render("/a/teal-now", "/Users/me", "/a/log"))


class ParsePrint(unittest.TestCase):
    def test_cases(self):
        cases = [(RUNNING, tl.Job("running", 4242)), (WAITING, tl.Job("waiting", None)), ("", None)]
        for text, expected in cases:
            with self.subTest(expected=expected):
                self.assertEqual(tl.parse_print(text), expected)


class Lifecycle(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.path = Path(self.dir.name) / "LaunchAgents" / "x.plist"

    def test_start_bootstraps_when_not_loaded(self):
        runner = fake({"print": (113, "")})
        tl.start(runner, 501, self.path, "<plist/>")
        self.assertEqual(runner.calls, [["print", "gui/501/dev.mokkenstorm.teal-now"], ["bootstrap", "gui/501", str(self.path)]])
        self.assertEqual(self.path.read_text(), "<plist/>")

    def test_start_is_a_no_op_when_loaded(self):
        runner = fake({"print": (0, RUNNING)})
        tl.start(runner, 501, self.path, "<plist/>")
        self.assertEqual([call[0] for call in runner.calls], ["print"])
        self.assertFalse(self.path.exists())

    def test_start_reports_a_failed_bootstrap(self):
        runner = fake({"print": (113, ""), "bootstrap": (5, "Input/output error")})
        with self.assertRaises(RuntimeError):
            tl.start(runner, 501, self.path, "<plist/>")

    def test_stop_boots_out_and_deletes_the_plist(self):
        self.path.parent.mkdir()
        self.path.write_text("x")
        runner = fake({"print": (0, RUNNING)})
        tl.stop(runner, 501, self.path)
        self.assertIn(["bootout", "gui/501/dev.mokkenstorm.teal-now"], runner.calls)
        self.assertFalse(self.path.exists())

    def test_stop_when_not_loaded_still_deletes_the_plist(self):
        self.path.parent.mkdir()
        self.path.write_text("x")
        runner = fake({"print": (113, "")})
        tl.stop(runner, 501, self.path)
        self.assertEqual([call[0] for call in runner.calls], ["print"])
        self.assertFalse(self.path.exists())


if __name__ == "__main__":
    unittest.main()
