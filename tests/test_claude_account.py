from pathlib import Path
import os
import subprocess
import tempfile
import unittest

SCRIPT = str(Path(__file__).parents[1] / "bin/claude-account")


class ClaudeAccountTests(unittest.TestCase):
    """Maps a directory to the Claude account whose config dir a shell should export."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(os.path.realpath(self.tmp.name))
        for sub in ("Developer/client/app", "Developer/clientx", "Developer/other/app", "Developer/personal/dots", "Developer/second/app"):
            (self.home / sub).mkdir(parents=True)
        (self.home / "client-link").symlink_to(self.home / "Developer/client/app")

    def tearDown(self):
        self.tmp.cleanup()

    def run_script(self, *args, account=None, roots=None):
        env = {k: v for k, v in os.environ.items() if k != "CLAUDE_ACCOUNT"}
        env["HOME"] = str(self.home)
        env["CLAUDE_WORK_ROOTS"] = roots if roots is not None else f"{self.home}/Developer/client:{self.home}/Developer/second"
        if account is not None:
            env["CLAUDE_ACCOUNT"] = account
        return subprocess.run(["/bin/bash", SCRIPT, *args], env=env, text=True, capture_output=True, timeout=10)

    def test_routes_directories(self):
        cases = [
            ("Developer/client", "work"),
            ("Developer/client/app", "work"),
            ("client-link", "work"),
            ("Developer/clientx", "personal"),
            ("Developer/other/app", "personal"),
            ("Developer/personal/dots", "personal"),
            ("Developer/second/app", "work"),
            ("", "personal"),
        ]
        for sub, expected in cases:
            with self.subTest(sub=sub):
                result = self.run_script(str(self.home / sub))
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout, expected + "\n")

    def test_override_wins_over_directory(self):
        cases = [("work", "Developer/other/app"), ("personal", "Developer/client/app")]
        for account, sub in cases:
            with self.subTest(account=account):
                result = self.run_script(str(self.home / sub), account=account)
                self.assertEqual(result.stdout, account + "\n")

    def test_rejects_unknown_override(self):
        result = self.run_script(str(self.home), account="client")
        self.assertEqual(result.returncode, 64)
        self.assertIn("CLAUDE_ACCOUNT", result.stderr)

    def test_env_lines(self):
        cases = [
            ("Developer/client/app", f"export CLAUDE_CONFIG_DIR='{self.home}/.claude'\n"),
            ("Developer/other/app", f"export CLAUDE_CONFIG_DIR='{self.home}/.claude-personal'\n"),
        ]
        for sub, expected in cases:
            with self.subTest(sub=sub):
                result = self.run_script("--env", str(self.home / sub))
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout, expected)

    def test_without_work_roots_everything_is_personal(self):
        for roots in ("", ":"):
            with self.subTest(roots=roots):
                result = self.run_script(str(self.home / "Developer/client/app"), roots=roots)
                self.assertEqual(result.stdout, "personal\n")

    def test_missing_directory_routes_by_path(self):
        result = self.run_script(str(self.home / "Developer/client/not-cloned"))
        self.assertEqual(result.stdout, "work\n")


if __name__ == "__main__":
    unittest.main()
