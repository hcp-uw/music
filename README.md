# Musifier

A practice tool for musicians. Record yourself playing a piece, compare it to a reference recording, and see exactly where your take differs. Every attempt is saved, so you can see whether you are improving.

Read [PLAN.md](PLAN.md) for the core requirements and post-MVP features. [CHANGES.md](CHANGES.md) records changes to how scores are worked out, with before and after numbers.

## Setup

Needs Python 3.10 or newer. On a Mac, non-WAV recordings are converted with the built-in `afconvert`; elsewhere install `ffmpeg`.

```bash
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
```

## Run the website

```bash
.venv/bin/python app.py
```

Then open <http://127.0.0.1:8000>.

1. **Create a project** for a song: give it a title and a reference recording (record it in the browser or choose a file). The reference recording cannot be changed afterwards.
2. **Add an attempt**: record yourself or choose a file. You get a final score, the note score (correct, wrong octave, wrong, missed, extra), tempo and rhythm, and the notes and a MIDI file for both recordings.
3. Come back to the project to see every attempt with its score. Attempts are titled "Attempt #1", "Attempt #2" and so on; a number is never reused, even after a delete. Projects and attempts can be renamed or deleted from the "⋯" menu next to their name, or deleted with the trash can that appears when you point at them in a list. The overview shows the best score, the latest score and the improvement since the first attempt.

A MIDI file can be used in place of a recording. Its notes are read directly, so nothing is transcribed, and it cannot be played back on the page.

"Settings" chooses which metrics make up the final score, the rhythm tolerance, and the note settings. Scores are worked out again each time a page is opened, so changing a setting changes the score of every saved attempt. Settings are kept in a browser cookie until there are accounts; the cookie is signed with a key in `.flask_secret`, created on first run and ignored by git.

### Where things are saved

Everything is in `data/`, which git ignores: `data/musifier.db` (a SQLite database of projects, attempts and the notes found in each recording) and `data/recordings/` (the audio and MIDI files). Delete the folder to start again from nothing.

There is no sign-in yet. Everything belongs to one built-in user, so everyone who can reach the running site shares the same projects. Do not put it on the public internet in this state.

## Transcribe one file from the command line

```bash
.venv/bin/python scripts/transcribe.py path/to/recording.m4a
```

Prints every note found and writes a `.mid` file next to the recording.

## Compare two recordings from the command line

```bash
.venv/bin/python scripts/compare.py reference.m4a student.m4a
```

Prints the score, the counts, and a note-by-note breakdown. `--min-loudness`, `--reference-min-loudness`, `--strict-octave`, `--rhythm-tolerance-ms` and `--score` match the website settings; `--rows` sets how many lines of the breakdown are printed. The command line does not save anything.

## Tests

```bash
.venv/bin/python -m unittest
```

## Layout

- `transcription.py` turns a recording into notes and a MIDI file with Basic Pitch. Everything else calls this.
- `comparison.py` lines up two note lists and scores the notes. Notes starting together are treated as a chord.
- `timing.py` takes that pairing and measures rhythm and tempo. Each note is judged against a short straight line through the matched notes around it (about 4 seconds' worth): how far it is from that line is the rhythm, and the slope of the line is the speed at that moment.
- `scoring.py` holds the user settings, turns tempo into a 0 to 100 score, and averages the chosen metrics into the final score.
- `storage.py` saves projects, attempts and recordings, and checks that each one belongs to the user asking for it.
- `app.py` and `templates/` are the website.
- `ios/` is the iPhone app: open `ios/MusicTool.xcodeproj` in Xcode. See [IOS_PLAN.md](IOS_PLAN.md).
- `scripts/transcribe.py` and `scripts/compare.py` are the command line versions.
- `scripts/export_fixtures.py` writes the expected results that the iOS app's tests are compared against (see [IOS_PLAN.md](IOS_PLAN.md)).
- `tests/` has unit tests for silence trimming, the comparison, timing, scoring, storage and the website. The website tests use a stand-in for Basic Pitch, so they need no audio.
