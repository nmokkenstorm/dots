"""Tracklists read by a local model: nothing it says survives unless the text backs it up."""

import importlib.machinery
import importlib.util
import json
import unittest
from pathlib import Path

LIB = Path(__file__).resolve().parents[1] / "lib" / "teal"


def load(name):
    loader = importlib.machinery.SourceFileLoader(name.replace("-", "_"), str(LIB / name))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    loader.exec_module(module)
    return module


tt = load("teal-tracklist")
llm = load("teal-tracklist-llm")

COMMENT = """tracklist!! 🔥
00:00 Cloudchord & Soul Food Horns - Morning Crackle (Yue Remix)
1:24 Nu:Logic - Everlasting Days
2:56 ??? banger
3:36 Molecular - One Dub
"""

MESSY = """tracklist!! 🔥
00:00 Cloudchord & Soul Food Horns - Morning Crackle (Yue Remix)
1:24 Nu:Logic - Everlasting Days
3:36 Molecular - One Dub
2:56 (forgot this one) ??? banger
"""


def answer(*tracks):
    return json.dumps({"tracks": [dict(zip(("start", "artist", "title"), track)) for track in tracks]})


class EntriesFromAnswer(unittest.TestCase):
    def test_grounded_answer_becomes_entries(self):
        raw = answer(("00:00", "Cloudchord & Soul Food Horns", "Morning Crackle (Yue Remix)"),
                     ("1:24", "Nu:Logic", "Everlasting Days"), ("2:56", None, "ID"), ("3:36", "Molecular", "One Dub"))
        self.assertEqual(tt.entries_from_answer(raw, COMMENT), (
            tt.Entry(0, "Cloudchord & Soul Food Horns", "Morning Crackle (Yue Remix)"),
            tt.Entry(84, "Nu:Logic", "Everlasting Days"),
            tt.Entry(176, None, "ID"),
            tt.Entry(216, "Molecular", "One Dub"),
        ))

    def test_a_title_repeated_as_artist_is_no_artist(self):
        raw = answer(("00:00", "Morning Crackle", "Morning Crackle"), ("1:24", "Nu:Logic", "Everlasting Days"),
                     ("3:36", "Molecular", "One Dub"))
        self.assertIsNone(tt.entries_from_answer(raw, COMMENT)[0].artist)

    def test_ungrounded_answers_are_refused(self):
        cases = {
            "invented timestamp": answer(("0:00", "A", "Morning Crackle"), ("1:24", "Nu:Logic", "Everlasting Days"),
                                         ("9:99", "Molecular", "One Dub")),
            "invented title": answer(("00:00", "Cloudchord", "Morning Crackle"), ("1:24", "Nu:Logic", "Everlasting Nights"),
                                     ("3:36", "Molecular", "One Dub")),
            "invented artist": answer(("00:00", "Cloudchord", "Morning Crackle"), ("1:24", "Noisia", "Everlasting Days"),
                                      ("3:36", "Molecular", "One Dub")),
            "out of order": answer(("3:36", "Molecular", "One Dub"), ("1:24", "Nu:Logic", "Everlasting Days"),
                                   ("00:00", "Cloudchord", "Morning Crackle")),
            "too short": answer(("1:24", "Nu:Logic", "Everlasting Days")),
            "not json": "sure! here is the tracklist",
            "wrong shape": json.dumps({"tracks": [{"start": 0}]}),
        }
        for label, raw in cases.items():
            with self.subTest(label):
                self.assertIsNone(tt.entries_from_answer(raw, COMMENT))


class Parser(unittest.TestCase):
    GOOD = answer(("00:00", "Cloudchord & Soul Food Horns", "Morning Crackle (Yue Remix)"),
                  ("1:24", "Nu:Logic", "Everlasting Days"), ("3:36", "Molecular", "One Dub"))

    def test_a_list_the_regex_reads_never_reaches_the_model(self):
        calls = []
        parse = tt.grounded_parser(lambda text: calls.append(text) or self.GOOD, cache={})
        self.assertEqual(parse(COMMENT), tt.parse_tracklist(COMMENT))
        self.assertEqual(calls, [])

    def test_the_model_reads_what_the_regex_cannot(self):
        self.assertEqual(tt.parse_tracklist(MESSY), ())
        self.assertEqual(len(tt.grounded_parser(lambda text: self.GOOD, cache={})(MESSY)), 3)

    def test_a_failing_or_lying_model_leaves_nothing(self):
        def down(text):
            raise OSError("connection refused")

        for complete in (down, lambda text: "nonsense"):
            with self.subTest(complete=complete):
                self.assertEqual(tt.grounded_parser(complete, cache={})(MESSY), ())

    def test_texts_without_a_tracklist_never_reach_the_model(self):
        calls = []
        parse = tt.grounded_parser(lambda text: calls.append(text) or "", cache={})
        self.assertEqual(parse("great set! 50:04 was insane"), ())
        self.assertEqual(calls, [])

    def test_answers_are_cached_per_text(self):
        calls = []
        parse = tt.grounded_parser(lambda text: calls.append(text) or self.GOOD, cache={})
        parse(MESSY)
        parse(MESSY)
        self.assertEqual(len(calls), 1)


class Request(unittest.TestCase):
    def test_body_asks_for_schema_shaped_json(self):
        body = llm.request_body("qwen3-vl:8b-instruct", COMMENT)
        self.assertEqual(body["model"], "qwen3-vl:8b-instruct")
        self.assertEqual(body["response_format"]["type"], "json_schema")
        self.assertIn(COMMENT, body["messages"][-1]["content"])
        self.assertEqual(body["temperature"], 0)

    def test_reply_text_is_the_first_choice(self):
        self.assertEqual(llm.reply_text({"choices": [{"message": {"content": "{}"}}]}), "{}")


class ParserFor(unittest.TestCase):
    def test_regex_unless_asked(self):
        self.assertIs(tt.parser_for(tt.Settings()), tt.parse_tracklist)
        self.assertIsNot(tt.parser_for(tt.Settings(parser="llm")), tt.parse_tracklist)


if __name__ == "__main__":
    unittest.main()
