from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from pathlib import Path
import os
import unittest
from unittest import mock

SCRIPT = str(Path(__file__).parents[1] / "bin/gh-attach")


def load():
    loader = SourceFileLoader("gh_attach", SCRIPT)
    module = module_from_spec(spec_from_loader("gh_attach", loader))
    loader.exec_module(module)
    return module


gh_attach = load()


class AttachmentUrlTests(unittest.TestCase):
    """Reads the attachment URLs GitHub writes into a comment box after an upload."""

    def test_extracts_urls_in_order(self):
        cases = [
            ("markdown image", "![shot](https://github.com/user-attachments/assets/abc-1)", ["https://github.com/user-attachments/assets/abc-1"]),
            ("html image", '<img width="640" alt="shot" src="https://github.com/user-attachments/assets/abc-2" />', ["https://github.com/user-attachments/assets/abc-2"]),
            (
                "mixed, in order",
                'text\n![a](https://x/1)\n<img alt="b" src="https://x/2">\n![c](https://x/3)',
                ["https://x/1", "https://x/2", "https://x/3"],
            ),
            ("upload still in progress", "![Uploading shot.png…]()", []),
            ("plain link is not an image", "[docs](https://x/4)", []),
            ("empty box", "", []),
        ]
        for name, text, expected in cases:
            with self.subTest(name):
                self.assertEqual(gh_attach.attachment_urls(text), expected)


class PageUrlTests(unittest.TestCase):
    """Picks the GitHub page whose comment box does the uploading."""

    def test_page_url(self):
        cases = [
            ("owner/repo", "https://github.com/owner/repo/issues/new"),
            ("https://github.com/owner/repo/pull/12", "https://github.com/owner/repo/pull/12"),
        ]
        for target, expected in cases:
            with self.subTest(target):
                self.assertEqual(gh_attach.page_url(target), expected)

    def test_rejects_anything_else(self):
        for target in ("repo", "owner/repo/extra", "http://example.com/x", ""):
            with self.subTest(target), self.assertRaises(ValueError):
                gh_attach.page_url(target)


class ProfileDirTests(unittest.TestCase):
    """Keeps the signed-in browser profile in XDG state, outside any repo."""

    def test_uses_xdg_state_home(self):
        with mock.patch.dict(os.environ, {"XDG_STATE_HOME": "/tmp/state"}):
            self.assertEqual(gh_attach.profile_dir(), Path("/tmp/state/gh-attach/profile"))

    def test_falls_back_to_local_state(self):
        env = {k: v for k, v in os.environ.items() if k != "XDG_STATE_HOME"}
        with mock.patch.dict(os.environ, env, clear=True):
            self.assertEqual(gh_attach.profile_dir(), Path.home() / ".local/state/gh-attach/profile")


class MarkdownTests(unittest.TestCase):
    """Formats one image line per uploaded file, alt text from the file name."""

    def test_markdown_line(self):
        self.assertEqual(
            gh_attach.markdown_line(Path("/tmp/mega-menu-desktop.png"), "https://x/1"),
            "![mega-menu-desktop](https://x/1)",
        )


if __name__ == "__main__":
    unittest.main()
