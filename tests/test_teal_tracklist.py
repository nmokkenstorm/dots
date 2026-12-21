"""teal-tracklist: timestamped tracklists in YouTube descriptions and comments, as playable segments."""

import importlib.machinery
import importlib.util
import unittest
from pathlib import Path

PATH = Path(__file__).resolve().parents[1] / "lib" / "teal" / "teal-tracklist"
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


class Heard(unittest.TestCase):
    """Without a playback position, listened time is read as a straight run from 0:00."""

    SEGMENTS = (
        tt.Segment(0, 200, "A", "One", None),
        tt.Segment(200, 400, "B", "Two", None),
        tt.Segment(400, 450, "C", "Short", "under 90 seconds"),
        tt.Segment(450, 1000, "D", "Four", None),
    )
    HALF = staticmethod(lambda seconds: seconds / 2)

    def titles(self, listened):
        return [s.title for s in tt.heard(self.SEGMENTS, listened, 1000, self.HALF)]

    def test_cases(self):
        cases = [
            (1000, ["One", "Two", "Four"]),
            (1020, ["One", "Two", "Four"]),
            (300, ["One", "Two"]),
            (299, ["One"]),
            (724, ["One", "Two"]),
            (725, ["One", "Two", "Four"]),
            (199, []),
            (1031, []),
        ]
        for listened, expected in cases:
            with self.subTest(listened=listened):
                self.assertEqual(self.titles(listened), expected)

    def test_segments_without_a_threshold_never_count(self):
        self.assertEqual(tt.heard(self.SEGMENTS, 1000, 1000, lambda seconds: None), [])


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


class SettingsFile(unittest.TestCase):
    def test_parses_and_converts_units(self):
        settings = tt.parse_settings({"enabled": False, "min_video_minutes": 30, "min_heard_fraction": 0.5,
                                      "min_segment_seconds": 60, "comments": 5})
        self.assertEqual(settings, tt.Settings(enabled=False, min_video_seconds=1800, min_heard_fraction=0.5,
                                               min_segment_seconds=60, comments=5))

    def test_rejects_unknown_keys_and_wrong_types(self):
        cases = [{"min_segment": 60}, {"comments": "20"}, {"enabled": 1}, {"comments": True}]
        for table in cases:
            with self.subTest(table=table):
                with self.assertRaises(ValueError):
                    tt.parse_settings(table)

    def test_missing_file_means_defaults(self):
        self.assertEqual(tt.load_settings(Path("/nonexistent/settings.toml")), tt.Settings())

    def test_min_segment_setting_reaches_the_skip_reason(self):
        segments = tt.segments(tt.parse_tracklist(DESCRIPTION), video_duration=600, channel="c", min_segment=200)
        self.assertEqual([s.skip for s in segments], ["under 200 seconds", None, None])


class Find(unittest.TestCase):
    def test_a_video_with_a_tracklist_becomes_a_mix(self):
        video = {"webpage_url": "https://www.youtube.com/watch?v=x", "duration": 600, "channel": "ScrappyVibes",
                 "description": DESCRIPTION, "comments": [], "chapters": []}
        mix = tt.mix_of(video)
        self.assertEqual((mix.url, mix.duration, len(mix.segments)), ("https://www.youtube.com/watch?v=x", 600, 3))
        self.assertEqual(mix.segments[0].artist, "ScrappyVibes")

    def test_short_or_listless_videos_are_not_mixes(self):
        listless = {"webpage_url": "u", "duration": 3600, "channel": "c", "description": "", "comments": []}
        short = {"webpage_url": "u", "duration": 600, "channel": "c", "description": DESCRIPTION, "comments": []}
        self.assertIsNone(tt.mix_of(listless))
        self.assertIsNone(tt.mix_of(None))
        self.assertIsNone(tt.mix_of(short, min_duration=1200))


if __name__ == "__main__":
    unittest.main()
