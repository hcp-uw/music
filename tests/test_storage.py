"""Run with:  .venv/bin/python -m unittest"""

import tempfile
import unittest
from pathlib import Path

from storage import Store, clean_title
from transcription import Note

NOTES = [Note(0.0, 0.4, 60, 0.8), Note(0.5, 0.9, 64, 0.7)]


class StoreTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.store = Store(Path(self.tmp.name))
        self.me = self.store.local_user().id
        self.count = 0

    def recording(self, owner=None):
        """A recording with real (empty) files on disk, as the website leaves them."""
        self.count += 1
        audio, midi = f"r{self.count}.wav", f"r{self.count}.mid"
        (self.store.files / audio).write_bytes(b"audio")
        (self.store.files / midi).write_bytes(b"midi")
        return self.store.add_recording(owner or self.me, "take.wav", audio, midi, NOTES, 2.0, 0.1, 0.5, 0.25)

    def project(self, title="Twinkle", owner=None):
        return self.store.create_project(owner or self.me, title, self.recording(owner))

    def files(self):
        return sorted(p.name for p in self.store.files.iterdir())

    def test_local_user_is_always_the_same(self):
        self.assertEqual(self.store.local_user().id, self.me)
        self.assertEqual(Store(Path(self.tmp.name)).local_user().id, self.me)   # and after a restart

    def test_recording_keeps_its_notes(self):
        r = self.store.get_recording(self.me, self.recording())
        self.assertEqual(r.notes, NOTES)
        self.assertEqual((r.filename, r.audio_length, r.silence_start, r.silence_end), ("take.wav", 2.0, 0.5, 0.25))

    def test_new_project_has_no_attempts(self):
        pid = self.project()
        p = self.store.list_projects(self.me)[0]
        self.assertEqual((p.id, p.title, p.attempt_count, p.last_attempt_at), (pid, "Twinkle", 0, None))
        self.assertEqual(self.store.list_attempts(self.me, pid), [])

    def test_attempts_are_numbered_from_one(self):
        pid = self.project()
        a1 = self.store.add_attempt(self.me, pid, self.recording())
        a2 = self.store.add_attempt(self.me, pid, self.recording())
        self.assertEqual((a1.number, a1.title), (1, "Attempt #1"))
        self.assertEqual((a2.number, a2.title), (2, "Attempt #2"))
        self.assertEqual([a.number for a in self.store.list_attempts(self.me, pid)], [2, 1])   # newest first
        self.assertEqual(self.store.list_projects(self.me)[0].attempt_count, 2)

    def test_numbers_are_not_reused_after_a_delete(self):
        pid = self.project()
        self.store.add_attempt(self.me, pid, self.recording())
        a2 = self.store.add_attempt(self.me, pid, self.recording())
        self.store.delete_attempt(self.me, pid, a2.id)
        a3 = self.store.add_attempt(self.me, pid, self.recording())
        self.assertEqual(a3.title, "Attempt #3")
        self.assertEqual([a.number for a in self.store.list_attempts(self.me, pid)], [3, 1])

    def test_each_project_has_its_own_numbering(self):
        first, second = self.project("One"), self.project("Two")
        self.store.add_attempt(self.me, first, self.recording())
        self.assertEqual(self.store.add_attempt(self.me, second, self.recording()).number, 1)

    def test_rename(self):
        pid = self.project()
        a = self.store.add_attempt(self.me, pid, self.recording())
        self.store.rename_project(self.me, pid, "Für Elise")
        self.store.rename_attempt(self.me, pid, a.id, "Slow, hands separate")
        self.assertEqual(self.store.get_project(self.me, pid).title, "Für Elise")
        self.assertEqual(self.store.get_attempt(self.me, pid, a.id).title, "Slow, hands separate")
        self.store.rename_attempt(self.me, pid, a.id, "")   # an empty title puts the default back
        self.assertEqual(self.store.get_attempt(self.me, pid, a.id).title, "Attempt #1")

    def test_deleting_an_attempt_removes_its_files_only(self):
        pid = self.project()                                      # r1
        a = self.store.add_attempt(self.me, pid, self.recording())   # r2
        self.store.add_attempt(self.me, pid, self.recording())       # r3
        self.store.delete_attempt(self.me, pid, a.id)
        self.assertEqual(self.files(), ["r1.mid", "r1.wav", "r3.mid", "r3.wav"])
        self.assertIsNone(self.store.get_attempt(self.me, pid, a.id))
        self.assertIsNone(self.store.get_recording(self.me, a.recording_id))

    def test_deleting_a_project_removes_everything_in_it(self):
        keep = self.project("Keep")                               # r1
        pid = self.project("Drop")                                # r2
        self.store.add_attempt(self.me, pid, self.recording())       # r3
        self.store.add_attempt(self.me, pid, self.recording())       # r4
        self.store.delete_project(self.me, pid)
        self.assertEqual(self.files(), ["r1.mid", "r1.wav"])
        self.assertEqual([p.id for p in self.store.list_projects(self.me)], [keep])
        self.assertEqual(self.store.list_attempts(self.me, pid), [])

    def test_most_recently_used_project_is_listed_first(self):
        old, new = self.project("Old"), self.project("New")
        self.assertEqual([p.id for p in self.store.list_projects(self.me)], [new, old])

    def test_another_user_cannot_see_or_change_anything(self):
        pid = self.project()
        a = self.store.add_attempt(self.me, pid, self.recording())
        other = self.store.create_user("Someone else").id

        self.assertEqual(self.store.list_projects(other), [])
        self.assertIsNone(self.store.get_project(other, pid))
        self.assertEqual(self.store.list_attempts(other, pid), [])
        self.assertIsNone(self.store.get_attempt(other, pid, a.id))
        self.assertIsNone(self.store.get_recording(other, a.recording_id))
        self.assertIsNone(self.store.add_attempt(other, pid, self.recording(other)))

        self.store.rename_project(other, pid, "Mine now")
        self.store.rename_attempt(other, pid, a.id, "Mine now")
        self.store.delete_attempt(other, pid, a.id)
        self.store.delete_project(other, pid)
        self.assertEqual(self.store.get_project(self.me, pid).title, "Twinkle")
        self.assertEqual(self.store.get_attempt(self.me, pid, a.id).title, "Attempt #1")
        self.assertTrue((self.store.files / "r1.wav").exists() and (self.store.files / "r2.wav").exists())

    def test_attempt_must_be_asked_for_through_its_own_project(self):
        first, second = self.project("One"), self.project("Two")
        a = self.store.add_attempt(self.me, first, self.recording())
        self.assertIsNone(self.store.get_attempt(self.me, second, a.id))


class CleanTitleTest(unittest.TestCase):
    def test_trims_and_collapses_spaces(self):
        self.assertEqual(clean_title("  Für   Elise \n"), "Für Elise")
        self.assertEqual(clean_title(None), "")
        self.assertEqual(clean_title("   "), "")

    def test_cuts_very_long_titles(self):
        self.assertEqual(len(clean_title("x" * 500)), 80)


if __name__ == "__main__":
    unittest.main()
