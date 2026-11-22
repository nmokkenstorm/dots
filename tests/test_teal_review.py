"""teal-review: the held-play queue as pure decisions and a locked file shared with the daemon."""

import importlib.machinery
import importlib.util
import tempfile
import unittest
from pathlib import Path

PATH = Path(__file__).resolve().parents[1] / "bin" / "teal-review"
loader = importlib.machinery.SourceFileLoader("teal_review", str(PATH))
tr = importlib.util.module_from_spec(importlib.util.spec_from_loader("teal_review", loader))
loader.exec_module(tr)

MIX = {"title": "Liquicity x Chillhop", "url": "https://www.youtube.com/watch?v=x"}


def row(track, artist, group=None, at="2026-11-21T14:35:16.955Z"):
    record = {"trackName": track, "artists": [{"artistName": artist}], "playedTime": at}
    return {"record": record, "reason": "no match", "at": at, **({"group": group} if group else {})}


SET = row("Tomorrowland 2026", "Andromedik")
HOENN = row("Hoenn Routes", "kylekrempy")
DESH = row("Wherever You Are", "Desh", MIX)
SWEEPS = row("Bloom", "Sweeps", MIX)
QUEUE = [SET, DESH, HOENN, SWEEPS]


class Decide(unittest.TestCase):
    def test_cases(self):
        cases = [
            (True, False, tr.Decision(publish=(DESH, SWEEPS), drop=(), allow=(), deny=())),
            (True, True, tr.Decision(publish=(DESH, SWEEPS), drop=(), allow=("Desh", "Sweeps"), deny=())),
            (False, False, tr.Decision(publish=(), drop=(DESH, SWEEPS), allow=(), deny=())),
            (False, True, tr.Decision(publish=(), drop=(DESH, SWEEPS), allow=(), deny=("Desh", "Sweeps"))),
        ]
        for approve, remember, expected in cases:
            with self.subTest(approve=approve, remember=remember):
                self.assertEqual(tr.decide((DESH, SWEEPS), approve, remember), expected)

    def test_an_artist_is_remembered_once(self):
        self.assertEqual(tr.decide((DESH, DESH), True, True).allow, ("Desh",))


class OpenCommand(unittest.TestCase):
    def test_fills_the_placeholder_and_expands_home(self):
        self.assertEqual(tr.open_command(["firefox", "--new-tab", "{url}"], "https://x"), ["firefox", "--new-tab", "https://x"])
        self.assertEqual(tr.open_command(["~/bin/b", "{url}"], "u")[0], str(Path.home() / "bin/b"))


class Remove(unittest.TestCase):
    def test_a_failing_writer_leaves_the_queue_intact(self):
        def full_disk(path, text):
            raise OSError(28, "No space left on device")

        with tempfile.TemporaryDirectory() as directory:
            queue = tr.Queue(Path(directory) / "review.jsonl", nudge=lambda count: None, write=full_disk)
            queue.append(SET)
            with self.assertRaises(OSError):
                queue.remove([SET])
            self.assertEqual(queue.read(), [SET])


class CarryOut(unittest.TestCase):
    def test_failed_publishes_stay_held_and_lists_are_updated(self):
        remembered = []
        with tempfile.TemporaryDirectory() as directory:
            queue = tr.Queue(Path(directory) / "review.jsonl", nudge=lambda count: None)
            for held in QUEUE:
                queue.append(held)
            publish = lambda record: (record["trackName"] != "Bloom", "boom")
            outcome = tr.carry_out(queue, tr.decide((DESH, SWEEPS), True, True), publish,
                                   lambda name, artist: remembered.append((name, artist)))
            left = [r["record"]["trackName"] for r in queue.read()]
        self.assertEqual(outcome, "approved 1, 1 failed to publish and stay held")
        self.assertEqual(left, ["Tomorrowland 2026", "Hoenn Routes", "Bloom"])
        self.assertEqual(remembered, [("allow", "Desh"), ("allow", "Sweeps")])

    def test_rejecting_publishes_nothing(self):
        with tempfile.TemporaryDirectory() as directory:
            queue = tr.Queue(Path(directory) / "review.jsonl", nudge=lambda count: None)
            queue.append(SET)
            outcome = tr.carry_out(queue, tr.decide((SET,), False, False), lambda record: self.fail("published"),
                                   lambda *args: None)
            self.assertEqual((outcome, queue.read()), ("rejected 1", []))


class QueueFile(unittest.TestCase):
    def test_append_read_and_remove_by_identity(self):
        with tempfile.TemporaryDirectory() as directory:
            queue = tr.Queue(Path(directory) / "review.jsonl", nudge=lambda count: None)
            self.assertEqual(queue.read(), [])
            for held in QUEUE:
                queue.append(held)
            queue.remove((DESH, HOENN))
            queue.append(row("Late", "Arrival"))
            self.assertEqual([r["record"]["trackName"] for r in queue.read()], ["Tomorrowland 2026", "Bloom", "Late"])

    def test_every_change_reports_the_new_count(self):
        counts = []
        with tempfile.TemporaryDirectory() as directory:
            queue = tr.Queue(Path(directory) / "review.jsonl", nudge=counts.append)
            queue.append(SET)
            queue.append(HOENN)
            queue.remove((SET, HOENN))
        self.assertEqual(counts, [1, 2, 0])


class Settings(unittest.TestCase):
    def test_review_table(self):
        self.assertEqual(tr.parse_settings({}), tr.Settings())
        self.assertEqual(tr.parse_settings({"open_command": ["open", "{url}"]}).open_command, ("open", "{url}"))
        for table in ({"open_command": "open {url}"}, {"open_command": ["open"]}, {"bogus": 1}):
            with self.subTest(table=table):
                with self.assertRaises(ValueError):
                    tr.parse_settings(table)


if __name__ == "__main__":
    unittest.main()
