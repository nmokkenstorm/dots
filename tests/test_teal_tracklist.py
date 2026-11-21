"""teal-tracklist: timestamped tracklists in YouTube descriptions and comments, as playable segments."""

import importlib.machinery
import importlib.util
import unittest
from pathlib import Path

PATH = Path(__file__).resolve().parents[1] / "bin" / "teal-tracklist"
loader = importlib.machinery.SourceFileLoader("teal_tracklist", str(PATH))
spec = importlib.util.spec_from_loader("teal_tracklist", loader)
tt = importlib.util.module_from_spec(spec)
loader.exec_module(tt)

DESCRIPTION = """sixteen warm instrumentals.

tracklist
0:00 Keep Driving
3:13 Sand Over the Line
6:34 Heat Shimmer

support the project
"""

COMMENT = """TRACKLIST, help me out
00:00 Cloudchord & Soul Food Horns - Morning Crackle (Yue Remix)
01:24 Nu:Logic - Everlasting Days (Ft. Lifford)
02:56 ID - ID
03:36 Molecular - One Dub
13:12 Fox Stevenson - ID (Nitroglycerin)🤯(Unreleased)
"""


class ParseLine(unittest.TestCase):
    CASES = [
        ("0:00 Keep Driving", (0, None, "Keep Driving")),
        ("01:24 Nu:Logic - Everlasting Days", (84, "Nu:Logic", "Everlasting Days")),
        ("1:02:33 Artist – Song", (3753, "Artist", "Song")),
        ("[12:05] Artist - Song", (725, "Artist", "Song")),
        ("3. Artist - Song (12:05)", (725, "Artist", "Song")),
        ("Artist - Song [12:05]", (725, "Artist", "Song")),
        ("09:07 Document One & Dynamite MC - Lights Go Down 😏", (547, "Document One & Dynamite MC", "Lights Go Down")),
        ("12:05 - Artist - Song", (725, "Artist", "Song")),
    ]

    def test_lines(self):
        for line, (start, artist, title) in self.CASES:
            with self.subTest(line=line):
                self.assertEqual(tt.parse_line(line), tt.Entry(start, artist, title))

    def test_non_tracklist_lines(self):
        for line in ["tracklist", "", "support the project", "https://example.com/watch?t=12:05", "12:05"]:
            with self.subTest(line=line):
                self.assertIsNone(tt.parse_line(line))


class ParseTracklist(unittest.TestCase):
    def test_description_with_titles_only(self):
        self.assertEqual(
            tt.parse_tracklist(DESCRIPTION),
            (tt.Entry(0, None, "Keep Driving"), tt.Entry(193, None, "Sand Over the Line"), tt.Entry(394, None, "Heat Shimmer")),
        )

    def test_comment_with_artists(self):
        entries = tt.parse_tracklist(COMMENT)
        self.assertEqual(len(entries), 5)
        self.assertEqual(entries[1], tt.Entry(84, "Nu:Logic", "Everlasting Days (Ft. Lifford)"))

    def test_rejects_too_few_entries(self):
        self.assertEqual(tt.parse_tracklist("50:04 GAS & KEYS MENTIONED\n51:00 lol"), ())

    def test_rejects_non_increasing_timestamps(self):
        self.assertEqual(tt.parse_tracklist("0:00 A\n5:00 B\n3:00 C\n9:00 D"), ())


class Segments(unittest.TestCase):
    def test_each_entry_runs_until_the_next_and_the_last_until_the_end(self):
        segments = tt.segments(tt.parse_tracklist(DESCRIPTION), video_duration=600, channel="ScrappyVibes")
        self.assertEqual(
            [(s.start, s.end, s.artist, s.title) for s in segments],
            [(0, 193, "ScrappyVibes", "Keep Driving"), (193, 394, "ScrappyVibes", "Sand Over the Line"),
             (394, 600, "ScrappyVibes", "Heat Shimmer")],
        )

    def test_unknown_ids_and_short_segments_are_skipped(self):
        segments = tt.segments(tt.parse_tracklist(COMMENT), video_duration=900, channel="Liquicity")
        self.assertEqual(
            [s.skip for s in segments],
            ["under 90 seconds", None, "unknown track", None, "unknown track"],
        )

    def test_playlist_tracks_are_all_playable(self):
        segments = tt.segments(tt.parse_tracklist(DESCRIPTION), video_duration=600, channel="ScrappyVibes")
        self.assertEqual([s.skip for s in segments], [None, None, None])

    def test_origin_uri_points_at_the_segment_start(self):
        cases = [
            ("https://www.youtube.com/watch?v=bQR83w1_GZ0", 193, "https://www.youtube.com/watch?v=bQR83w1_GZ0&t=193"),
            ("https://www.youtube.com/watch?v=abc&t=12", 0, "https://www.youtube.com/watch?v=abc&t=0"),
            ("https://youtu.be/abc", 60, "https://youtu.be/abc?t=60"),
        ]
        for url, start, expected in cases:
            with self.subTest(url=url):
                self.assertEqual(tt.origin_uri(url, start), expected)

    def test_segment_at(self):
        segments = tt.segments(tt.parse_tracklist(DESCRIPTION), video_duration=600, channel="c")
        cases = [(0, "Keep Driving"), (192.9, "Keep Driving"), (193, "Sand Over the Line"), (599, "Heat Shimmer")]
        for position, title in cases:
            with self.subTest(position=position):
                self.assertEqual(tt.segment_at(segments, position).title, title)
        self.assertIsNone(tt.segment_at(segments, 600))


class BestTracklist(unittest.TestCase):
    def video(self, description="", comments=(), chapters=()):
        return {"description": description, "comments": [{"text": text} for text in comments], "chapters": list(chapters)}

    def test_prefers_the_longest_list(self):
        source, entries = tt.best_tracklist(self.video(description=DESCRIPTION, comments=[COMMENT]))
        self.assertEqual((source, len(entries)), ("comment", 5))

    def test_ties_go_to_the_uploader(self):
        source, _ = tt.best_tracklist(self.video(description=DESCRIPTION, comments=[DESCRIPTION]))
        self.assertEqual(source, "description")

    def test_chapters_count_as_a_tracklist(self):
        chapters = [{"start_time": 0.0, "title": "A - One"}, {"start_time": 60.0, "title": "B - Two"},
                    {"start_time": 120.0, "title": "C - Three"}]
        source, entries = tt.best_tracklist(self.video(chapters=chapters))
        self.assertEqual((source, entries[2]), ("chapters", tt.Entry(120, "C", "Three")))

    def test_none_found(self):
        self.assertIsNone(tt.best_tracklist(self.video(description="no list here", comments=["nice set"])))


class MatchesVideo(unittest.TestCase):
    TITLE = "Yue | Live from Liquicity Festival 2026"
    CASES = [
        ({"title": TITLE, "duration": 3542, "channel": "Liquicity"}, 3541, True),
        ({"title": TITLE, "duration": 3542, "channel": "Liquicity"}, None, True),
        ({"title": TITLE, "duration": 3542, "channel": "Liquicity and 2 more"}, 3541, True),
        ({"title": TITLE, "duration": 3542, "channel": "Someone Else"}, 3541, False),
        ({"title": TITLE, "duration": 1200, "channel": "Liquicity"}, 3541, False),
        ({"title": "Koven | Live from Liquicity Festival 2026", "duration": 3542, "channel": "Liquicity"}, 3541, False),
    ]

    def test_cases(self):
        for video, duration, expected in self.CASES:
            with self.subTest(video=video, duration=duration):
                self.assertEqual(tt.matches_video(video, self.TITLE, "Liquicity", duration), expected)


if __name__ == "__main__":
    unittest.main()
