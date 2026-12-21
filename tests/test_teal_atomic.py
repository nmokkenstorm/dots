"""teal-atomic: whole-file writes that survive a failing disk."""

import errno
import importlib.machinery
import importlib.util
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

PATH = Path(__file__).resolve().parents[1] / "lib" / "teal" / "teal-atomic"
loader = importlib.machinery.SourceFileLoader("teal_atomic", str(PATH))
ta = importlib.util.module_from_spec(importlib.util.spec_from_loader("teal_atomic", loader))
loader.exec_module(ta)


def full_disk(*_):
    raise OSError(errno.ENOSPC, "No space left on device")


class WriteText(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.target = Path(self.dir.name) / "cache.json"

    def test_replaces_the_target(self):
        self.target.write_text("old")
        ta.write_text(self.target, "new")
        self.assertEqual(self.target.read_text(), "new")
        self.assertEqual(os.listdir(self.dir.name), ["cache.json"])

    def test_a_failure_leaves_the_target_and_no_temp_file(self):
        self.target.write_text("old")
        for broken in ("os.fsync", "os.replace"):
            with self.subTest(broken=broken), mock.patch(broken, full_disk):
                with self.assertRaises(OSError):
                    ta.write_text(self.target, "new")
                self.assertEqual(self.target.read_text(), "old")
                self.assertEqual(os.listdir(self.dir.name), ["cache.json"])


class Attempt(unittest.TestCase):
    def test_reports_the_errno_name_without_the_contents(self):
        lines = []
        self.assertFalse(ta.attempt(full_disk, Path("x"), "secret contents", lines.append, "cache"))
        self.assertEqual(lines, ["cache write failed: ENOSPC"])

    def test_success_reports_nothing(self):
        lines = []
        self.assertTrue(ta.attempt(lambda *_: None, Path("x"), "t", lines.append, "cache"))
        self.assertEqual(lines, [])


if __name__ == "__main__":
    unittest.main()
