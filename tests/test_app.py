"""Run with:  .venv/bin/python -m unittest

The website is driven through Flask's test client. Basic Pitch is replaced by a
stand-in that reads the "recording" as a list of pitches, so these tests need no
audio and run instantly.
"""

import io
import tempfile
import unittest
from pathlib import Path

from app import create_app, safe_next
from transcription import Note, Transcription

TWINKLE = "60 60 67 67 69 69 67 65 65 64 64 62 62 60"
TWO_WRONG = "60 60 67 61 69 69 67 65 61 64 64 62 62 60"   # 12 of 14 right


def fake_transcribe(audio_path: Path, midi_path: Path) -> Transcription:
    """Treat the file's text as space-separated MIDI pitches, one every half second."""
    text = Path(audio_path).read_text()
    if text.startswith("broken"):
        raise ValueError("not audio")
    notes = [Note(0.5 * i, 0.5 * i + 0.3, int(p), 0.8) for i, p in enumerate(text.split())]
    Path(midi_path).write_bytes(b"MThd")
    return Transcription(notes, midi_path, 0.1, 0.5 * len(notes), 0.0, 0.0)


def upload(field: str, text: str, filename: str = "take.wav") -> dict:
    return {field: (io.BytesIO(text.encode()), filename)}


class AppTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.app = create_app(Path(self.tmp.name), fake_transcribe, secret="test")
        self.store = self.app.store
        self.client = self.app.test_client()

    def new_project(self, title="Twinkle", pitches=TWINKLE):
        r = self.client.post("/projects", data={"title": title, **upload("reference", pitches, "ideal.m4a")})
        self.assertEqual(r.status_code, 302, r.get_data(as_text=True))
        return r.headers["Location"]

    def new_attempt(self, project_url, pitches=TWINKLE):
        r = self.client.post(project_url + "/attempts", data=upload("student", pitches))
        self.assertEqual(r.status_code, 302, r.get_data(as_text=True))
        return r.headers["Location"]

    def page(self, url, status=200):
        r = self.client.get(url)
        self.assertEqual(r.status_code, status)
        return r.get_data(as_text=True)

    def files(self):
        return list(self.store.files.iterdir())

    # projects

    def test_front_page_starts_empty(self):
        self.assertIn("No projects yet", self.page("/"))

    def test_create_project(self):
        url = self.new_project("Für Elise")
        self.assertIn("Für Elise", self.page("/"))
        html = self.page(url)
        self.assertIn("Für Elise", html)
        self.assertIn("Record your first attempt", html)
        self.assertEqual(len(self.files()), 2)   # audio and MIDI

    def test_project_needs_a_title(self):
        r = self.client.post("/projects", data={"title": "   ", **upload("reference", TWINKLE)})
        self.assertEqual(r.status_code, 400)
        self.assertIn("give the project a title", r.get_data(as_text=True))
        self.assertEqual(self.files(), [])

    def test_project_needs_a_reference(self):
        r = self.client.post("/projects", data={"title": "Twinkle"})
        self.assertEqual(r.status_code, 400)
        self.assertIn('value="Twinkle"', r.get_data(as_text=True))   # the title they typed is kept

    def test_unreadable_reference_leaves_nothing_behind(self):
        r = self.client.post("/projects", data={"title": "Twinkle", **upload("reference", "broken")})
        self.assertEqual(r.status_code, 400)
        self.assertIn("Could not read", r.get_data(as_text=True))
        self.assertEqual(self.files(), [])
        self.assertIn("No projects yet", self.page("/"))

    def test_reference_with_no_notes_is_refused(self):
        r = self.client.post("/projects", data={"title": "Twinkle", **upload("reference", "")})
        self.assertEqual(r.status_code, 400)
        self.assertIn("No notes were found", r.get_data(as_text=True))
        self.assertEqual(self.files(), [])

    def test_only_audio_files_are_accepted(self):
        r = self.client.post("/projects", data={"title": "Twinkle", **upload("reference", TWINKLE, "page.html")})
        self.assertEqual(r.status_code, 400)
        self.assertEqual(self.files(), [])

    def test_rename_project(self):
        url = self.new_project()
        self.client.post(url + "/rename", data={"title": "Twinkle, hands together"})
        self.assertIn("Twinkle, hands together", self.page(url))
        self.client.post(url + "/rename", data={"title": ""})   # empty keeps the old title
        self.assertIn("Twinkle, hands together", self.page(url))

    def test_delete_project(self):
        url = self.new_project()
        self.new_attempt(url)
        r = self.client.post(url + "/delete")
        self.assertEqual(r.headers["Location"], "/")
        self.page(url, 404)
        self.assertEqual(self.files(), [])

    def test_titles_are_escaped(self):
        url = self.new_project("<script>alert(1)</script>")
        self.assertNotIn("<script>alert(1)</script>", self.page(url))
        self.assertNotIn("<script>alert(1)</script>", self.page("/"))

    # attempts

    def test_perfect_attempt_scores_100(self):
        url = self.new_project()
        attempt_url = self.new_attempt(url)
        html = self.page(attempt_url)
        self.assertIn("Attempt #1", html)
        self.assertIn('<div class="score">100%</div>', html)
        self.assertIn("14 of 14 reference notes played correctly", html)

    def test_attempt_with_wrong_notes_scores_lower(self):
        url = self.new_project()
        html = self.page(self.new_attempt(url, TWO_WRONG))
        self.assertIn("12 of 14 reference notes played correctly", html)
        self.assertNotIn('<div class="score">100%</div>', html)

    def test_project_page_lists_attempts_with_scores(self):
        url = self.new_project()
        self.new_attempt(url, TWO_WRONG)
        self.new_attempt(url)
        html = self.page(url)
        self.assertLess(html.index("Attempt #2"), html.index("Attempt #1"))   # newest first
        self.assertIn('<span class="row-score">100%</span>', html)
        self.assertIn("2 attempts", self.page("/"))

    def test_attempt_needs_a_recording(self):
        url = self.new_project()
        r = self.client.post(url + "/attempts", data={})
        self.assertEqual(r.status_code, 400)
        self.assertIn("Please record or choose a file", r.get_data(as_text=True))
        self.assertIn("Record your first attempt", self.page(url))

    def test_unreadable_attempt_does_not_use_up_a_number(self):
        url = self.new_project()
        r = self.client.post(url + "/attempts", data=upload("student", "broken"))
        self.assertEqual(r.status_code, 400)
        self.assertIn("Attempt #1", self.page(self.new_attempt(url)))

    def test_rename_attempt(self):
        url = self.new_project()
        attempt_url = self.new_attempt(url)
        self.client.post(attempt_url + "/rename", data={"title": "Slow practice"})
        self.assertIn("<h1>Slow practice</h1>", self.page(attempt_url))
        self.assertIn("Slow practice", self.page(url))
        self.client.post(attempt_url + "/rename", data={"title": " "})   # empty puts the default back
        self.assertIn("<h1>Attempt #1</h1>", self.page(attempt_url))

    def test_delete_attempt_and_numbers_are_not_reused(self):
        url = self.new_project()
        self.new_attempt(url)
        second = self.new_attempt(url)
        r = self.client.post(second + "/delete")
        self.assertEqual(r.headers["Location"], url)
        self.page(second, 404)
        self.assertEqual(len(self.files()), 4)   # reference and first attempt remain
        self.assertIn("<h1>Attempt #3</h1>", self.page(self.new_attempt(url)))

    def test_attempt_only_opens_under_its_own_project(self):
        first, second = self.new_project("One"), self.new_project("Two")
        attempt_id = self.new_attempt(first).rsplit("/", 1)[1]
        self.page(f"{second}/attempts/{attempt_id}", 404)

    def test_scores_follow_the_current_settings(self):
        url = self.new_project()
        attempt_url = self.new_attempt(url, TWO_WRONG)
        before = self.page(attempt_url)
        self.assertIn("Average of notes 86%, rhythm 100%, tempo 100%", before)
        r = self.client.post("/settings", data={"include_notes": "on", "rhythm_tolerance_ms": "150",
                                                "min_loudness": "0.3", "octave_ok": "on", "next": attempt_url})
        self.assertEqual(r.headers["Location"], attempt_url)
        after = self.page(attempt_url)
        self.assertIn('<div class="score">86%</div>', after)
        self.assertIn('<span class="row-score">86%</span>', self.page(url))

    # recordings and ownership

    def test_audio_and_midi_can_be_fetched(self):
        url = self.new_project()
        project = self.store.list_projects(self.store.local_user().id)[0]
        audio = self.client.get(f"/recordings/{project.reference_id}/audio")
        self.assertEqual(audio.get_data(as_text=True), TWINKLE)
        audio.close()
        midi = self.client.get(f"/recordings/{project.reference_id}/midi")
        self.assertEqual(midi.data, b"MThd")
        self.assertIn("ideal.mid", midi.headers["Content-Disposition"])
        midi.close()
        self.page(f"/recordings/{project.reference_id}/secrets", 404)
        self.page("/recordings/999/audio", 404)

    def test_another_users_work_is_not_reachable(self):
        other = self.store.create_user("Someone else")
        (self.store.files / "theirs.wav").write_text(TWINKLE)
        (self.store.files / "theirs.mid").write_bytes(b"MThd")
        rid = self.store.add_recording(other.id, "theirs.wav", "theirs.wav", "theirs.mid", [Note(0, 1, 60, 0.8)], 1, 0, 0, 0)
        pid = self.store.create_project(other.id, "Their song", rid)
        attempt = self.store.add_attempt(other.id, pid, rid)

        self.assertNotIn("Their song", self.page("/"))
        self.page(f"/projects/{pid}", 404)
        self.page(f"/projects/{pid}/attempts/{attempt.id}", 404)
        self.page(f"/recordings/{rid}/audio", 404)
        self.page(f"/recordings/{rid}/midi", 404)
        for action in ("rename", "delete", "attempts", f"attempts/{attempt.id}/rename", f"attempts/{attempt.id}/delete"):
            r = self.client.post(f"/projects/{pid}/{action}", data={"title": "Mine now", **upload("student", TWINKLE)})
            self.assertEqual(r.status_code, 404, action)
        self.assertEqual(self.store.get_project(other.id, pid).title, "Their song")
        self.assertEqual(len(self.store.list_attempts(other.id, pid)), 1)
        self.assertEqual(len(self.files()), 2)   # nothing of mine was saved along the way

    def test_unknown_project_is_404(self):
        self.page("/projects/999", 404)


class SafeNextTest(unittest.TestCase):
    def test_only_links_on_this_site(self):
        self.assertEqual(safe_next("/projects/3"), "/projects/3")
        for bad in (None, "", "https://example.com", "//example.com", "/\\example.com", "projects/3"):
            self.assertIsNone(safe_next(bad))


if __name__ == "__main__":
    unittest.main()
