"""teal-now: the pure fold from Now Playing snapshots to teal.fm records."""

import importlib.machinery
import importlib.util
import errno
import json
import os
import signal
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest import mock

PATH = Path(__file__).resolve().parents[1] / "lib" / "teal" / "teal-now"
loader = importlib.machinery.SourceFileLoader("teal_now", str(PATH))
spec = importlib.util.spec_from_loader("teal_now", loader)
tn = importlib.util.module_from_spec(spec)
loader.exec_module(tn)

T0 = datetime(2026, 11, 21, 12, 0, tzinfo=timezone.utc)
POLICY = tn.Policy(trusted=frozenset({"com.spotify.client"}), classified=frozenset())
MUSIC = lambda track, raw: tn.Music(None)
UNSURE = lambda track, raw: tn.Unsure("no match")
NOT_MUSIC = lambda track, raw: tn.NotMusic("talk")


def snap(title="Song", artist="Artist", duration=200, playing=True, source="com.spotify.client", key="k1", album="LP"):
    return {"title": title, "artist": artist, "duration": duration, "playing": playing, "playbackRate": 1,
            "bundleIdentifier": source, "contentItemIdentifier": key, "album": album}


def kinds(effects):
    return [effect[0] for effect in effects]


def at(seconds):
    return T0 + timedelta(seconds=seconds)


class Threshold(unittest.TestCase):
    def test_rule(self):
        cases = [(90, 90), (150, 120), (200, 120), (300, 150), (600, 240), (30, None), (10, None), (None, 30)]
        for duration, expected in cases:
            with self.subTest(duration=duration):
                track = tn.track_of(snap(duration=duration))
                self.assertEqual(tn.threshold(track), expected)


class Normalise(unittest.TestCase):
    def test_artist_cleanup(self):
        cases = [("ABEL - Topic", ("ABEL",)), ("Simon & Garfunkel", ("Simon & Garfunkel",)), ("", ())]
        for raw, expected in cases:
            with self.subTest(raw=raw):
                self.assertEqual(tn.artists_of(raw), expected)

    def test_untitled_snapshot_is_no_track(self):
        self.assertIsNone(tn.track_of({"title": "  "}))

    def test_merge_applies_diffs(self):
        base = tn.merge({}, {"type": "data", "diff": False, "payload": snap()})
        merged = tn.merge(base, {"type": "data", "diff": True, "payload": {"playing": False}})
        self.assertFalse(merged["playing"])
        self.assertEqual(merged["title"], "Song")
        replaced = tn.merge(merged, {"type": "data", "diff": False, "payload": {"title": "Other"}})
        self.assertEqual(replaced, {"title": "Other"})


class Fold(unittest.TestCase):
    def test_start_publishes_status(self):
        play, effects = tn.step(None, snap(), T0, POLICY, MUSIC)
        self.assertEqual(kinds(effects), ["status"])
        self.assertEqual(effects[0][1]["item"]["trackName"], "Song")
        self.assertEqual(effects[0][1]["expiry"], tn.iso(at(260)))

    def test_unlisted_source_publishes_nothing(self):
        play, effects = tn.step(None, snap(source="org.mozilla.firefox"), T0, POLICY, MUSIC)
        self.assertIsNone(play)
        self.assertEqual(effects, [])

    def test_scrobbles_once_after_threshold(self):
        play, _ = tn.step(None, snap(), T0, POLICY, MUSIC)
        play, effects = tn.tick(play, at(119))
        self.assertEqual(effects, [])
        play, effects = tn.tick(play, at(120))
        self.assertEqual(kinds(effects), ["play"])
        record = effects[0][1]
        self.assertEqual(record["$type"], "fm.teal.feed.play")
        self.assertEqual(record["playedTime"], tn.iso(T0))
        self.assertEqual(record["duration"], 200)
        self.assertEqual(record["releaseName"], "LP")
        play, effects = tn.tick(play, at(190))
        self.assertEqual(effects, [])

    def test_paused_time_does_not_count(self):
        play, _ = tn.step(None, snap(), T0, POLICY, MUSIC)
        play, effects = tn.step(play, snap(playing=False), at(60), POLICY, MUSIC)
        self.assertEqual(kinds(effects), ["clear_status"])
        play, effects = tn.tick(play, at(500))
        self.assertEqual(effects, [])
        play, effects = tn.step(play, snap(), at(500), POLICY, MUSIC)
        self.assertEqual(kinds(effects), ["status"])
        play, effects = tn.tick(play, at(559))
        self.assertEqual(effects, [])
        play, effects = tn.tick(play, at(560))
        self.assertEqual(kinds(effects), ["play"])

    def test_skip_before_threshold_never_scrobbles(self):
        play, _ = tn.step(None, snap(), T0, POLICY, MUSIC)
        play, effects = tn.step(play, snap(title="Next", key="k2"), at(20), POLICY, MUSIC)
        self.assertEqual(kinds(effects), ["status"])
        self.assertEqual(play.track.title, "Next")

    def test_switch_to_unlisted_source_clears_status(self):
        play, _ = tn.step(None, snap(), T0, POLICY, MUSIC)
        play, effects = tn.step(play, snap(source="org.mozilla.firefox", key="k9"), at(10), POLICY, MUSIC)
        self.assertIsNone(play)
        self.assertEqual(kinds(effects), ["clear_status"])

    def test_short_track_never_scrobbles(self):
        play, _ = tn.step(None, snap(duration=25), T0, POLICY, MUSIC)
        play, effects = tn.tick(play, at(600))
        self.assertEqual(effects, [])

    def test_unknown_duration_uses_four_minutes_and_omits_duration(self):
        play, effects = tn.step(None, snap(duration=None, album=""), T0, POLICY, MUSIC)
        self.assertEqual(effects[0][1]["expiry"], tn.iso(at(600)))
        play, effects = tn.tick(play, at(30))
        record = effects[0][1]
        self.assertNotIn("duration", record)
        self.assertNotIn("releaseName", record)


def recording(title, artists, length=None, score=100, release=("rel-1", "LP")):
    return {"id": "rec-1", "score": score, "title": title, "length": length,
            "artist-credit": [{"name": name, "artist": {"id": f"art-{name}"}} for name in artists],
            "releases": [{"id": release[0], "title": release[1]}]}


FIREFOX = tn.Policy(trusted=frozenset({"com.spotify.client"}), classified=frozenset({"org.mozilla.firefox"}),
                    allow=frozenset({"ABEL"}), deny=frozenset({"Some Podcast"}))


def judge_ff(title, artist, album="", duration=200, found=()):
    payload = snap(title=title, artist=artist, album=album, duration=duration, source="org.mozilla.firefox")
    track = tn.track_of(payload)
    return tn.classify(track, artist, FIREFOX, lambda a, t: list(found))


class Classify(unittest.TestCase):
    def test_verdicts(self):
        cases = [
            ("allowlisted artist", judge_ff("Anything", "ABEL - Topic"), tn.Music),
            ("denylisted artist", judge_ff("Ep 12", "Some Podcast", found=[recording("Ep 12", ["Some Podcast"])]), tn.NotMusic),
            ("too long", judge_ff("Mix", "DJ", duration=3600), tn.NotMusic),
            ("musicbrainz match", judge_ff("Hete Take", "Sef", duration=172, found=[recording("HETE TAKE", ["Abel", "Sef"], 172000)]), tn.Music),
            ("topic channel without match", judge_ff("Song", "Band - Topic"), tn.Music),
            ("album without match", judge_ff("Song", "Band", album="LP"), tn.Music),
            ("talk word without match", judge_ff("Conference keynote", "Some Channel"), tn.NotMusic),
            ("talk word with match", judge_ff("Talk", "Hozier", found=[recording("Talk", ["Hozier"])]), tn.Music),
            ("unknown video", judge_ff("Something", "Random Channel"), tn.Unsure),
        ]
        for name, verdict, expected in cases:
            with self.subTest(name):
                self.assertIsInstance(verdict, expected)

    def test_youtube_title_is_split_and_denoised(self):
        track = tn.track_of(snap(title="Abel - Hete Take (Official Video) [4K]", artist="AbelVideos", album=""))
        self.assertEqual(tn.search_terms(track, "AbelVideos"), ("Abel", "Hete Take"))

    def test_match_keeps_remixes_apart(self):
        cases = [
            ("Soul Food (Nymfo remix)", "Soul Food (Dossa Remix)", False),
            ("Soul Food (Nymfo Remix)", "Soul Food (Nymfo remix)", True),
            ("Soul Food", "Soul Food (Dossa Remix)", False),
            ("Soul Food (Dossa Remix)", "Soul Food", False),
            ("Soul Food", "Soul Food (feat. Someone)", True),
            ("Hold Me [VIP]", "Hold Me (VIP)", True),
            ("Hold Me - Radio Edit", "Hold Me (radio edit)", True),
            ("Soul Food", "Soul Food", True),
        ]
        for found, wanted, matches in cases:
            with self.subTest(found=found, wanted=wanted):
                result = tn.best_match([recording(found, ["Ruck P"])], "Ruck P", wanted, None)
                self.assertEqual(result is not None, matches)

    def test_match_rejects_wrong_length_or_artist(self):
        found = [recording("Hete Take", ["Abel"], 400000)]
        self.assertIsNone(tn.best_match(found, "Abel", "Hete Take", 172))
        self.assertIsNone(tn.best_match([recording("Hete Take", ["Someone Else"])], "Abel", "Hete Take", None))
        self.assertIsNone(tn.best_match([recording("Hete Take", ["Abel"], score=50)], "Abel", "Hete Take", None))

    def test_match_carries_musicbrainz_ids_into_the_play(self):
        match = tn.best_match([recording("HETE TAKE", ["Abel", "Sef"], 172000)], "Abel", "Hete Take", 172)
        play = tn.Play(tn.track_of(snap(album="")), tn.Music(match), T0, 0.0, T0, False)
        record = tn.play_record(play)
        self.assertEqual(record["recordingMbId"], "mbid:rec-1")
        self.assertEqual(record["releaseMbId"], "mbid:rel-1")
        self.assertEqual(record["releaseName"], "LP")
        self.assertEqual([a["artistName"] for a in record["artists"]], ["Abel", "Sef"])
        self.assertEqual(record["artists"][0]["artistMbId"], "mbid:art-Abel")

    def test_origin_uri_is_carried_only_when_known(self):
        track = tn.track_of(snap())
        linked = tn.Track(**{**track.__dict__, "origin_uri": "https://www.youtube.com/watch?v=abc&t=193"})
        self.assertNotIn("originUri", tn.play_record(tn.Play(track, MUSIC(track, ""), T0, 0.0, T0, False)))
        self.assertEqual(
            tn.play_record(tn.Play(linked, MUSIC(linked, ""), T0, 0.0, T0, False))["originUri"],
            "https://www.youtube.com/watch?v=abc&t=193",
        )


def mix_verdict():
    return tn.tracklist.Mix("https://www.youtube.com/watch?v=x", 1000, (
        tn.tracklist.Segment(0, 300, "Abel", "Hete Take", None),
        tn.tracklist.Segment(300, 1000, "ScrappyVibes", "Keep Driving", None),
    ))


class Mixes(unittest.TestCase):
    BROWSER = tn.Policy(trusted=frozenset(), classified=frozenset({"org.mozilla.firefox"}))

    def mix_snap(self, **kw):
        return snap(title="put this on", artist="ScrappyVibes", duration=None, source="org.mozilla.firefox",
                    album="", **kw)

    def test_a_mix_publishes_nothing_while_it_plays(self):
        judge = lambda track, raw: mix_verdict()
        play, effects = tn.step(None, self.mix_snap(), T0, self.BROWSER, judge)
        self.assertEqual(effects, [])
        play, effects = tn.tick(play, at(900))
        self.assertEqual(effects, [])

    def test_leaving_a_mix_hands_over_its_listened_time(self):
        judge = lambda track, raw: mix_verdict()
        play, _ = tn.step(None, self.mix_snap(), T0, self.BROWSER, judge)
        play, _ = tn.step(play, self.mix_snap(playing=False), at(100), self.BROWSER, judge)
        play, _ = tn.step(play, self.mix_snap(), at(200), self.BROWSER, judge)
        _, effects = tn.step(play, snap(title="Other", source="org.mozilla.firefox"), at(1100), self.BROWSER, NOT_MUSIC)
        self.assertEqual(kinds(effects), ["mix"])
        self.assertEqual(effects[0][1]["listened"], 1000.0)
        self.assertEqual(effects[0][1]["play"].verdict, mix_verdict())

    def test_a_mix_already_playing_at_startup_is_never_scrobbled(self):
        judge = lambda track, raw: mix_verdict()
        play, _ = tn.step(None, self.mix_snap(), T0, self.BROWSER, judge, late=True)
        _, effects = tn.step(play, snap(title="Other", source="org.mozilla.firefox"), at(1000), self.BROWSER, NOT_MUSIC)
        self.assertEqual(kinds(effects), ["mix"])
        self.assertTrue(effects[0][1]["late"])
        self.assertEqual(tn.mix_effects(effects[0][1], lambda track: tn.Music(None), at(1000)), [])

    def test_only_the_startup_play_counts_as_late(self):
        judge = lambda track, raw: mix_verdict()
        play, _ = tn.step(None, snap(title="Song", source="org.mozilla.firefox"), T0, self.BROWSER, NOT_MUSIC, late=True)
        play, _ = tn.step(play, self.mix_snap(), at(10), self.BROWSER, judge)
        self.assertFalse(play.late)

    def test_mix_effects_judge_each_heard_segment(self):
        judge = lambda track, raw: mix_verdict()
        play, _ = tn.step(None, self.mix_snap(), T0, self.BROWSER, judge)
        verdicts = {"Hete Take": tn.Music(None), "Keep Driving": tn.Unsure("no match")}
        effects = tn.mix_effects({"play": play, "listened": 1000.0}, lambda track: verdicts[track.title], at(1000))
        self.assertEqual(kinds(effects), ["play", "review"])
        played = effects[0][1]
        self.assertEqual(played["trackName"], "Hete Take")
        self.assertEqual(played["playedTime"], tn.iso(T0))
        self.assertEqual(played["originUri"], "https://www.youtube.com/watch?v=x&t=0")
        self.assertEqual(effects[1][1]["record"]["playedTime"], tn.iso(at(300)))
        self.assertEqual(effects[1][1]["record"]["originUri"], "https://www.youtube.com/watch?v=x&t=300")
        self.assertEqual(effects[1][1]["group"], {"title": "put this on", "url": "https://www.youtube.com/watch?v=x"})

    def test_wants_a_tracklist(self):
        browser = tn.track_of(self.mix_snap())
        cases = [
            (browser, tn.Unsure("no match"), True),
            (browser, tn.NotMusic("longer than 20 minutes"), True),
            (browser, tn.Music(None), False),
            (tn.Track(**{**browser.__dict__, "duration": 300.0}), tn.Unsure("no match"), False),
            (tn.Track(**{**browser.__dict__, "duration": 3600.0}), tn.NotMusic("longer than 20 minutes"), True),
            (tn.track_of(snap()), tn.Unsure("no match"), False),
        ]
        for track, verdict, expected in cases:
            with self.subTest(track=track.duration, verdict=verdict):
                self.assertEqual(tn.wants_tracklist(track, verdict, self.BROWSER), expected)


class Gating(unittest.TestCase):
    def test_unsure_plays_go_to_review_and_never_publish_status(self):
        play, effects = tn.step(None, snap(), T0, POLICY, UNSURE)
        self.assertEqual(effects, [])
        play, effects = tn.tick(play, at(120))
        self.assertEqual(kinds(effects), ["review"])
        self.assertEqual(effects[0][1]["reason"], "no match")

    def test_not_music_publishes_nothing(self):
        play, effects = tn.step(None, snap(), T0, POLICY, NOT_MUSIC)
        play, later = tn.tick(play, at(500))
        self.assertEqual(effects + later, [])

    def test_judge_runs_once_per_track(self):
        calls = []
        judge = lambda track, raw: calls.append(track.key) or tn.Music(None)
        play, _ = tn.step(None, snap(), T0, POLICY, judge)
        play, _ = tn.step(play, snap(playing=False), at(5), POLICY, judge)
        play, _ = tn.step(play, snap(), at(9), POLICY, judge)
        self.assertEqual(len(calls), 1)


class Identity(unittest.TestCase):
    def test_new_content_id_for_the_same_song_keeps_the_play(self):
        play, _ = tn.step(None, snap(key="a"), T0, POLICY, MUSIC)
        play, effects = tn.step(play, snap(key="b"), at(30), POLICY, MUSIC)
        self.assertEqual(effects, [])
        self.assertEqual(play.started, T0)

    def test_musicbrainz_length_fills_a_missing_duration(self):
        match = tn.best_match([recording("Song", ["Artist"], 172000)], "Artist", "Song", None)
        judge = lambda track, raw: tn.Music(match)
        play, _ = tn.step(None, snap(duration=None), T0, POLICY, judge)
        self.assertEqual(play.track.duration, 172)
        play, _ = tn.step(play, snap(duration=None, playing=True), at(10), POLICY, judge)
        self.assertEqual(play.track.duration, 172)
        play, effects = tn.tick(play, at(120))
        self.assertEqual(kinds(effects), ["play"])
        self.assertEqual(effects[0][1]["duration"], 172)


class Editions(unittest.TestCase):
    def test_known_edition_wins_over_ranking(self):
        on_new = {**recording("Song", ["Artist"]), "id": "rec-new", "releases": [{"id": "rel-new", "status": "Official", "date": "2020-01-01"}]}
        on_known = {**recording("Song", ["Artist"]), "id": "rec-known", "releases": [{"id": "rel-known", "status": "Official", "date": "2026-01-01"}]}
        match = tn.best_match([on_new, on_known], "Artist", "Song", None, frozenset({"rel-known"}))
        self.assertEqual((match.recording, match.release), ("rec-known", "rel-known"))
        self.assertEqual(tn.best_match([on_new, on_known], "Artist", "Song", None).release, "rel-new")


class KnownArtists(unittest.TestCase):
    def test_unmatched_play_borrows_a_known_artist(self):
        class Lookup:
            def __call__(self, artist, title):
                return []

            def artist(self, name):
                return tn.Artist("Abel", "art-abel") if tn.normalise(name) == "abel" else None

        track = tn.track_of(snap(title="New Single", artist="ABEL - Topic", album="", source="org.mozilla.firefox"))
        verdict = tn.classify(track, "ABEL - Topic", FIREFOX, Lookup())
        self.assertEqual(verdict.known_artists, (tn.Artist("Abel", "art-abel"),))
        play = tn.Play(track, verdict, T0, 0.0, T0, False)
        self.assertEqual(tn.play_record(play)["artists"], [{"artistName": "Abel", "artistMbId": "mbid:art-abel"}])

    def test_unknown_artist_keeps_the_raw_name(self):
        track = tn.track_of(snap(title="Song", artist="Band - Topic", album="", source="org.mozilla.firefox"))
        verdict = tn.classify(track, "Band - Topic", FIREFOX, lambda a, t: [])
        self.assertEqual(verdict.known_artists, ())


class CoverArt(unittest.TestCase):
    def test_edition_with_cover_art_wins(self):
        releases = [{"id": "no-art", "status": "Official", "date": "2026-02-06"},
                    {"id": "art", "status": "Official", "date": "2026-03-27"}]
        self.assertEqual(tn.pick_release(releases, has_art=lambda r: r == "art")["id"], "art")

    def test_known_edition_still_beats_art(self):
        releases = [{"id": "pinned"}, {"id": "art"}]
        self.assertEqual(tn.pick_release(releases, frozenset({"pinned"}), lambda r: r == "art")["id"], "pinned")


class Enrichment(unittest.TestCase):
    def test_release_pick_is_stable_and_prefers_earliest_official(self):
        releases = [{"id": "b", "status": "Official", "date": "2026-03-27"},
                    {"id": "a", "status": "Official", "date": "2026-02-06"},
                    {"id": "c", "status": "Bootleg", "date": "2025-01-01"}]
        self.assertEqual(tn.pick_release(releases)["id"], "a")
        self.assertEqual(tn.pick_release(list(reversed(releases)))["id"], "a")

    def test_play_without_ids_gets_them(self):
        record = {"$type": "fm.teal.feed.play", "trackName": "OPPBOTS", "artists": [{"artistName": "ABEL"}],
                  "playedTime": "2026-11-21T14:14:03.165Z", "submissionClientAgent": tn.AGENT, "duration": 167}
        found = [recording("OPPBOTS", ["Abel", "Sef"], 167200)]
        out = tn.enriched(record, lambda a, t: found)
        self.assertEqual(out["recordingMbId"], "mbid:rec-1")
        self.assertEqual([a["artistName"] for a in out["artists"]], ["Abel", "Sef"])
        self.assertEqual(out["playedTime"], record["playedTime"])
        self.assertEqual(out["releaseName"], "LP")

    def test_enrichment_leaves_matched_or_foreign_plays_alone(self):
        found = [recording("Song", ["Artist"])]
        settled = tn.enriched({"trackName": "Song", "artists": [{"artistName": "Artist"}], "submissionClientAgent": tn.AGENT},
                              lambda a, t: found)
        cases = [settled,
                 {"trackName": "Song", "artists": [{"artistName": "Artist"}], "submissionClientAgent": "piper/1.0"},
                 {"trackName": "Song", "artists": [{"artistName": "Nobody"}], "submissionClientAgent": tn.AGENT}]
        for record in cases:
            with self.subTest(record=record):
                self.assertIsNone(tn.enriched(record, lambda a, t: found))


def full_disk(*_, **__):
    raise OSError(errno.ENOSPC, "No space left on device")


class FullDisk(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        state = Path(self.dir.name)
        for name in ("STATE", "OUTBOX", "REVIEW", "CACHE", "LOG"):
            patcher = mock.patch.object(tn, name, state if name == "STATE" else state / name.lower())
            patcher.start()
            self.addCleanup(patcher.stop)
        self.lines = []
        logger = mock.patch.object(tn, "log", self.lines.append)
        logger.start()
        self.addCleanup(logger.stop)
        queue = mock.patch.object(tn, "queue_of", lambda: tn.ReviewQueue(tn.REVIEW, nudge=lambda count: None))
        queue.start()
        self.addCleanup(queue.stop)
        tn.UNSAVED.clear()
        tn.DELIVERED.clear()

    def test_a_failed_cache_write_is_one_line_and_not_fatal(self):
        with mock.patch.object(tn, "WRITE", full_disk):
            self.assertFalse(tn.save(tn.CACHE, {"k": "secret"}, "cache"))
        self.assertEqual(self.lines, ["cache write failed: ENOSPC"])

    def test_a_play_whose_outbox_write_fails_is_retried(self):
        play = {"trackName": "Song"}
        with mock.patch.object(tn, "write_play", lambda record: (False, "offline")), \
             mock.patch.object(tn, "append_jsonl", full_disk):
            tn.apply(("play", play), False)
        self.assertEqual(len(tn.UNSAVED), 1)
        with mock.patch.object(tn, "write_play", lambda record: (False, "offline")):
            tn.flush_outbox()
        self.assertEqual(tn.read_jsonl(tn.OUTBOX), [play])
        self.assertEqual(tn.UNSAVED, [])

    def test_a_held_play_whose_review_write_fails_is_retried(self):
        row = {"record": {"trackName": "Song"}, "reason": "no match"}
        queue = tn.queue_of()
        disk = [full_disk]
        flaky = mock.Mock(append=lambda held: disk[0](held) or queue.append(held))
        with mock.patch.object(tn, "queue_of", lambda: flaky):
            tn.apply(("review", row), False)
        self.assertEqual(len(tn.UNSAVED), 1)
        disk[0] = lambda held: None
        with mock.patch.object(tn, "write_play", lambda record: (False, "offline")):
            tn.flush_outbox()
        self.assertEqual(tn.UNSAVED, [])
        self.assertEqual(queue.read(), [row])

    def test_a_failed_outbox_rewrite_does_not_republish(self):
        tn.append_jsonl(tn.OUTBOX, {"trackName": "Song"})
        published = []
        send = lambda record: (published.append(record) or True, "")
        with mock.patch.object(tn, "write_play", send), mock.patch.object(tn, "WRITE", full_disk):
            tn.flush_outbox()
            tn.flush_outbox()
        self.assertEqual(published, [{"trackName": "Song"}])
        with mock.patch.object(tn, "write_play", send):
            tn.flush_outbox()
        self.assertEqual(tn.read_jsonl(tn.OUTBOX), [])

    def test_goat_temp_file_failure_is_a_failed_publish_not_a_crash(self):
        with mock.patch.object(tn.tempfile, "NamedTemporaryFile", full_disk):
            self.assertEqual(tn.goat_with(["record", "create"], {}), (False, "record file: ENOSPC"))


class RunLoop(unittest.TestCase):
    def test_an_exception_in_one_step_does_not_end_run(self):
        with tempfile.TemporaryDirectory() as directory:
            reader, writer = os.pipe()
            os.write(writer, b'{"type": "data", "payload": {"title": "a"}}\n{"type": "data", "payload": {"title": "b"}}\n')
            os.close(writer)
            stream = mock.Mock(stdout=os.fdopen(reader, "r"), poll=lambda: None)
            outcomes = [RuntimeError("boom"), (None, [])]
            calls = []

            def step(*args, **kwargs):
                calls.append(args[1]["title"])
                outcome = outcomes.pop(0)
                return outcome if isinstance(outcome, tuple) else (_ for _ in ()).throw(outcome)

            lines = []
            previous = signal.getsignal(signal.SIGTERM)
            self.addCleanup(signal.signal, signal.SIGTERM, previous)
            with mock.patch.object(tn, "STATE", Path(directory)), mock.patch.object(tn, "log", lines.append), \
                 mock.patch.object(tn.subprocess, "Popen", lambda *a, **k: stream), mock.patch.object(tn, "step", step):
                tn.run(True)
            self.assertEqual(calls, ["a", "b"])
            self.assertTrue(any("cycle failed" in line and "boom" in line for line in lines))


if __name__ == "__main__":
    unittest.main()
