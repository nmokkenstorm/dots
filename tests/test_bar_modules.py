"""bar-pr and bar-reeds: the summarise step, fed fixture JSON on stdin."""

import json
import subprocess
import time
import unittest
from pathlib import Path

BIN = Path(__file__).resolve().parents[1] / "bin"


def run(tool, args, payload):
    return subprocess.run([str(BIN / tool), "summarise", *args], input=json.dumps(payload),
                          capture_output=True, text=True).stdout.strip()


def pr(author, decision="REVIEW_REQUIRED", requested=(), draft=False):
    return {"author": {"login": author}, "reviewDecision": decision, "isDraft": draft,
            "reviewRequests": [{"login": r} for r in requested]}


class BarPr(unittest.TestCase):
    def test_counts_open_approved_and_requested_from_me(self):
        prs = [pr("me", "APPROVED"), pr("other", requested=("me",)), pr("other"), pr("me", draft=True)]
        out = run("bar-pr", ["ai-gateway", "me"], prs)
        self.assertIn("#[fg=#c4a7e7]ai-gateway #[fg=#ebbcba]3 open", out)
        self.assertIn("#[fg=#9ccfd8]1 approved", out)
        self.assertIn("#[fg=#f6c177]1 for you", out)

    def test_zero_counts_are_omitted(self):
        out = run("bar-pr", ["ai-gateway", "me"], [pr("me")])
        self.assertIn("1 open", out)
        self.assertNotIn("approved", out)
        self.assertNotIn("for you", out)
        self.assertNotIn("#[fg=#f6c177]", out)
        self.assertNotIn("#[fg=#9ccfd8]", out)

    def test_my_own_pr_requesting_me_does_not_count(self):
        out = run("bar-pr", ["ai-gateway", "me"], [pr("me", requested=("me",))])
        self.assertNotIn("for you", out)

    def test_empty_repo_renders_nothing(self):
        self.assertEqual(run("bar-pr", ["ai-gateway", "me"], []), "")

    def test_parse_entries_supports_grouped_and_ungrouped_lines(self):
        raw = "# comment\nDPG/ai-gateway acct1\ndpg DPG/cicd acct1\nriotbyte org/app acct2\n"
        out = subprocess.run([str(BIN / "bar-pr"), "parse"], input=raw,
                             capture_output=True, text=True, check=True).stdout
        self.assertEqual(out.splitlines(), [
            "ai-gateway\tDPG/ai-gateway\tacct1",
            "dpg\tDPG/cicd\tacct1",
            "riotbyte\torg/app\tacct2",
        ])


NOW_MS = int(time.time() * 1000)


class BarReeds(unittest.TestCase):
    def test_counts_recent_needs_user_entries_only(self):
        state = {"entries": [{"kind": "needs-user", "ts": NOW_MS}, {"kind": "status", "ts": NOW_MS},
                             {"kind": "needs-user", "ts": NOW_MS - 3600_000},
                             {"kind": "needs-user", "ts": NOW_MS - 30 * 86400_000}]}
        self.assertIn("reeds 2 need you", run("bar-reeds", [], state))

    def test_nothing_pending_renders_nothing(self):
        self.assertEqual(run("bar-reeds", [], {"entries": [{"kind": "done", "ts": NOW_MS}]}), "")


def track(title="Polymath on Parade", artist="incognitothief", playing=True, **extra):
    return {"title": title, "artist": artist, "playing": playing, "bundleIdentifier": "com.google.Chrome", **extra}


class BarMusic(unittest.TestCase):
    def test_playing_track_shows_artist_and_title(self):
        out = run("bar-music", [], track())
        self.assertIn("incognitothief", out)
        self.assertIn("Polymath on Parade", out)
        self.assertIn("PLAY", out)
        self.assertNotIn("PAUSE", out)

    def test_paused_track_is_hidden(self):
        self.assertEqual(run("bar-music", [], track(playing=False)), "")

    def test_title_without_artist_shows_title_alone(self):
        out = run("bar-music", [], track(artist=None))
        self.assertIn("Polymath on Parade", out)
        self.assertNotIn("null", out)

    def test_long_titles_are_cut(self):
        out = run("bar-music", [], track(title="x" * 200))
        self.assertIn("x" * 70 + "…", out)
        self.assertNotIn("x" * 90, out)

    def test_hash_in_metadata_cannot_inject_tmux_styles(self):
        self.assertIn("##[fg=red]", run("bar-music", [], track(title="#[fg=red]")))

    def test_nothing_playing_renders_nothing(self):
        for payload in (None, {}, track(title="")):
            with self.subTest(payload=payload):
                self.assertEqual(run("bar-music", [], payload), "")


if __name__ == "__main__":
    unittest.main()
