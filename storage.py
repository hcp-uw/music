"""Saved projects, attempts and recordings.

A project is one song the user is practising. It has one reference recording (the
version to compare to) and any number of attempts. Every recording is kept as the audio
file, the MIDI file and the list of notes Basic Pitch found. Scores are not stored:
they are worked out from the notes each time, so old attempts follow the current
settings and any later improvement to the scoring.

Everything lives in one folder (data/ by default, ignored by git):

    data/musifier.db        SQLite database
    data/recordings/        audio and MIDI files, named by a random id

Every project and recording belongs to a user, and every lookup here takes the
owner's id, so one user can never read or change another user's work. Until
sign-in exists there is a single built-in user (see Store.local_user).
"""

import json
import sqlite3
from contextlib import contextmanager
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

from transcription import Note

SCHEMA = """
CREATE TABLE IF NOT EXISTS users (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    email TEXT UNIQUE,
    created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS recordings (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    owner_id INTEGER NOT NULL REFERENCES users(id),
    filename TEXT NOT NULL,        -- what the user's file was called, for display
    audio_file TEXT NOT NULL,      -- name inside recordings/; same as midi_file if a MIDI file was uploaded
    midi_file TEXT NOT NULL,       -- name inside recordings/
    notes TEXT NOT NULL,           -- JSON list of [start, end, pitch, loudness]
    audio_length REAL NOT NULL,
    seconds_taken REAL NOT NULL,
    silence_start REAL NOT NULL,
    silence_end REAL NOT NULL,
    created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS projects (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    owner_id INTEGER NOT NULL REFERENCES users(id),
    title TEXT NOT NULL,
    reference_id INTEGER NOT NULL REFERENCES recordings(id),
    next_attempt_number INTEGER NOT NULL DEFAULT 1,   -- only ever goes up, so numbers are never reused
    created_at TEXT NOT NULL,
    position INTEGER               -- place in the user's own order; empty until they arrange their projects
);
CREATE TABLE IF NOT EXISTS attempts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    project_id INTEGER NOT NULL REFERENCES projects(id),
    number INTEGER NOT NULL,
    title TEXT NOT NULL,
    recording_id INTEGER NOT NULL REFERENCES recordings(id),
    created_at TEXT NOT NULL,
    UNIQUE (project_id, number)
);
"""

MAX_TITLE = 80


def clean_title(text: str | None) -> str:
    """Collapse whitespace and cut to MAX_TITLE characters. May return an empty string."""
    return " ".join((text or "").split())[:MAX_TITLE]


def default_attempt_title(number: int) -> str:
    return f"Attempt #{number}"


def now() -> str:
    return datetime.now().astimezone().isoformat(timespec="seconds")


@dataclass
class User:
    id: int
    name: str
    email: str | None


@dataclass
class Recording:
    id: int
    filename: str
    audio_file: str
    midi_file: str
    notes: list[Note]
    audio_length: float
    seconds_taken: float
    silence_start: float
    silence_end: float
    created_at: str

    @property
    def has_audio(self) -> bool:
        return self.audio_file != self.midi_file


@dataclass
class Project:
    id: int
    title: str
    reference_id: int
    created_at: str
    attempt_count: int = 0
    last_attempt_at: str | None = None


@dataclass
class Attempt:
    id: int
    project_id: int
    number: int
    title: str
    recording_id: int
    created_at: str


class Store:
    def __init__(self, folder: Path):
        self.folder = Path(folder)
        self.files = self.folder / "recordings"
        self.files.mkdir(parents=True, exist_ok=True)
        self.db_path = self.folder / "musifier.db"
        with self._db() as db:
            db.executescript(SCHEMA)
            # Databases made before projects could be arranged do not have this column yet.
            if "position" not in [c["name"] for c in db.execute("PRAGMA table_info(projects)")]:
                db.execute("ALTER TABLE projects ADD COLUMN position INTEGER")
        self.local_user()   # make sure the built-in user exists before anyone else can be added

    @contextmanager
    def _db(self):
        """One connection per operation; commits on success, rolls back on an error."""
        con = sqlite3.connect(self.db_path)
        con.row_factory = sqlite3.Row
        con.execute("PRAGMA foreign_keys = ON")
        try:
            with con:
                yield con
        finally:
            con.close()

    # users

    def local_user(self) -> User:
        """The single built-in user everything belongs to until sign-in exists."""
        with self._db() as db:
            row = db.execute("SELECT * FROM users ORDER BY id LIMIT 1").fetchone()
            if row is None:
                db.execute("INSERT INTO users (name, email, created_at) VALUES (?, NULL, ?)", ("Local user", now()))
                row = db.execute("SELECT * FROM users ORDER BY id LIMIT 1").fetchone()
        return User(row["id"], row["name"], row["email"])

    def create_user(self, name: str, email: str | None = None) -> User:
        with self._db() as db:
            cur = db.execute("INSERT INTO users (name, email, created_at) VALUES (?, ?, ?)", (name, email, now()))
        return User(cur.lastrowid, name, email)

    # recordings

    def add_recording(self, owner_id: int, filename: str, audio_file: str, midi_file: str, notes: list[Note],
                      audio_length: float, seconds_taken: float, silence_start: float, silence_end: float) -> int:
        """Record a transcribed recording whose two files are already in self.files. Returns its id."""
        packed = json.dumps([[float(n.start), float(n.end), int(n.pitch), float(n.loudness)] for n in notes])
        with self._db() as db:
            cur = db.execute(
                "INSERT INTO recordings (owner_id, filename, audio_file, midi_file, notes, audio_length,"
                " seconds_taken, silence_start, silence_end, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (owner_id, filename, audio_file, midi_file, packed, float(audio_length), float(seconds_taken),
                 float(silence_start), float(silence_end), now()),
            )
        return cur.lastrowid

    def get_recording(self, owner_id: int, recording_id: int) -> Recording | None:
        with self._db() as db:
            row = db.execute("SELECT * FROM recordings WHERE id = ? AND owner_id = ?", (recording_id, owner_id)).fetchone()
        if row is None:
            return None
        notes = [Note(s, e, p, l) for s, e, p, l in json.loads(row["notes"])]
        return Recording(row["id"], row["filename"], row["audio_file"], row["midi_file"], notes, row["audio_length"],
                         row["seconds_taken"], row["silence_start"], row["silence_end"], row["created_at"])

    def discard_recording(self, owner_id: int, recording_id: int) -> None:
        """Remove a recording nothing points to yet (used when a later step of an upload fails)."""
        with self._db() as db:
            self._delete_recordings(db, owner_id, [recording_id])

    def _delete_recordings(self, db, owner_id: int, recording_ids: list[int]) -> None:
        for rid in recording_ids:
            row = db.execute("SELECT audio_file, midi_file FROM recordings WHERE id = ? AND owner_id = ?",
                             (rid, owner_id)).fetchone()
            if row is None:
                continue
            db.execute("DELETE FROM recordings WHERE id = ?", (rid,))
            for name in (row["audio_file"], row["midi_file"]):
                (self.files / name).unlink(missing_ok=True)

    # projects

    def create_project(self, owner_id: int, title: str, reference_id: int) -> int:
        with self._db() as db:
            cur = db.execute("INSERT INTO projects (owner_id, title, reference_id, created_at) VALUES (?, ?, ?, ?)",
                             (owner_id, title, reference_id, now()))
        return cur.lastrowid

    def list_projects(self, owner_id: int) -> list[Project]:
        """The user's projects in the order they arranged them.

        Projects without a place come first, most recently used first. That is all of
        them until the user arranges the list, and only newly created ones after that.
        """
        with self._db() as db:
            rows = db.execute(
                "SELECT p.*, COUNT(a.id) AS attempt_count, MAX(a.created_at) AS last_attempt_at"
                " FROM projects p LEFT JOIN attempts a ON a.project_id = p.id"
                " WHERE p.owner_id = ? GROUP BY p.id"
                " ORDER BY p.position IS NOT NULL, p.position, COALESCE(MAX(a.created_at), p.created_at) DESC, p.id DESC",
                (owner_id,),
            ).fetchall()
        return [Project(r["id"], r["title"], r["reference_id"], r["created_at"], r["attempt_count"], r["last_attempt_at"])
                for r in rows]

    def arrange_projects(self, owner_id: int, project_ids: list[int]) -> None:
        """Save the user's own order. Ids that are not theirs are ignored.

        A project missing from the list (say, created in another tab since the page
        was loaded) goes to the top, where new projects appear.
        """
        existing = [p.id for p in self.list_projects(owner_id)]
        listed = [i for i in dict.fromkeys(project_ids) if i in existing]
        order = [i for i in existing if i not in listed] + listed
        with self._db() as db:
            db.executemany("UPDATE projects SET position = ? WHERE id = ? AND owner_id = ?",
                           [(place, i, owner_id) for place, i in enumerate(order)])

    def get_project(self, owner_id: int, project_id: int) -> Project | None:
        with self._db() as db:
            r = db.execute("SELECT * FROM projects WHERE id = ? AND owner_id = ?", (project_id, owner_id)).fetchone()
        return Project(r["id"], r["title"], r["reference_id"], r["created_at"]) if r else None

    def rename_project(self, owner_id: int, project_id: int, title: str) -> None:
        with self._db() as db:
            db.execute("UPDATE projects SET title = ? WHERE id = ? AND owner_id = ?", (title, project_id, owner_id))

    def delete_project(self, owner_id: int, project_id: int) -> None:
        """Delete a project with all its attempts, its reference and their files."""
        with self._db() as db:
            p = db.execute("SELECT reference_id FROM projects WHERE id = ? AND owner_id = ?",
                           (project_id, owner_id)).fetchone()
            if p is None:
                return
            recordings = [r["recording_id"] for r in
                          db.execute("SELECT recording_id FROM attempts WHERE project_id = ?", (project_id,))]
            db.execute("DELETE FROM attempts WHERE project_id = ?", (project_id,))
            db.execute("DELETE FROM projects WHERE id = ?", (project_id,))
            self._delete_recordings(db, owner_id, recordings + [p["reference_id"]])

    # attempts

    def add_attempt(self, owner_id: int, project_id: int, recording_id: int) -> Attempt | None:
        """Add an attempt titled "Attempt #N", where N is the project's next unused number."""
        with self._db() as db:
            p = db.execute("SELECT next_attempt_number FROM projects WHERE id = ? AND owner_id = ?",
                           (project_id, owner_id)).fetchone()
            if p is None:
                return None
            number = p["next_attempt_number"]
            db.execute("UPDATE projects SET next_attempt_number = ? WHERE id = ?", (number + 1, project_id))
            created = now()
            cur = db.execute("INSERT INTO attempts (project_id, number, title, recording_id, created_at) VALUES (?, ?, ?, ?, ?)",
                             (project_id, number, default_attempt_title(number), recording_id, created))
        return Attempt(cur.lastrowid, project_id, number, default_attempt_title(number), recording_id, created)

    def list_attempts(self, owner_id: int, project_id: int) -> list[Attempt]:
        """A project's attempts, newest first."""
        with self._db() as db:
            rows = db.execute(
                "SELECT a.* FROM attempts a JOIN projects p ON p.id = a.project_id"
                " WHERE a.project_id = ? AND p.owner_id = ? ORDER BY a.number DESC",
                (project_id, owner_id),
            ).fetchall()
        return [Attempt(r["id"], r["project_id"], r["number"], r["title"], r["recording_id"], r["created_at"]) for r in rows]

    def get_attempt(self, owner_id: int, project_id: int, attempt_id: int) -> Attempt | None:
        with self._db() as db:
            r = db.execute(
                "SELECT a.* FROM attempts a JOIN projects p ON p.id = a.project_id"
                " WHERE a.id = ? AND a.project_id = ? AND p.owner_id = ?",
                (attempt_id, project_id, owner_id),
            ).fetchone()
        return Attempt(r["id"], r["project_id"], r["number"], r["title"], r["recording_id"], r["created_at"]) if r else None

    def rename_attempt(self, owner_id: int, project_id: int, attempt_id: int, title: str) -> None:
        """Set an attempt's title. An empty title puts back "Attempt #N"."""
        a = self.get_attempt(owner_id, project_id, attempt_id)
        if a is None:
            return
        with self._db() as db:
            db.execute("UPDATE attempts SET title = ? WHERE id = ?", (title or default_attempt_title(a.number), attempt_id))

    def delete_attempt(self, owner_id: int, project_id: int, attempt_id: int) -> None:
        a = self.get_attempt(owner_id, project_id, attempt_id)
        if a is None:
            return
        with self._db() as db:
            db.execute("DELETE FROM attempts WHERE id = ?", (attempt_id,))
            self._delete_recordings(db, owner_id, [a.recording_id])
