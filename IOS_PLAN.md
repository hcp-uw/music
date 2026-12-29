# iOS app plan

How Musifier moves from the website to an iPhone app. Written 28 December 2026. Update it when a decision changes. The product plan is in [PLAN.md](PLAN.md); this file covers only the move to iOS.

## Status

As of 28 December 2026, steps 1 to 4 of "Order of building" are built: the app does what the website does. It is in the `ios/` folder; open `ios/MusicTool.xcodeproj` in Xcode. Steps 5 and 6 are not started.

- **Scoring:** matches Python on every row of 12 comparisons, including the three saved attempts.
- **Transcription:** 99.4% to 99.8% of notes agree with Python on the four saved recordings. The saved attempts score 43.6% (website 44.0%) and 85.5% (website 85.4%) from audio to final score.
- **Speed:** a 4.5-minute recording takes about 4 seconds on the Mac. Not timed on an iPhone yet.
- **Checked in the iPhone 17 simulator (iOS 26.5):** creating a project from a file, an audio and a MIDI attempt from files, the results and note-by-note screens, recording from the microphone, playback, a settings change, renaming, deleting, a damaged file, and data surviving a relaunch.
- **Not checked yet:** a real iPhone (including recording with the screen locked), reordering projects, iPad, and iOS 17 to 25.

To run the tests of the Swift code (add `--filter ScoringTests` and so on for one group):

```bash
cd ios/MusicEngine && swift test
```

After changing the scoring or transcription in Python, run `.venv/bin/python scripts/export_fixtures.py` first. It writes the results the Swift tests compare against. The notes of your own recordings go into `saved-*.json`, which git ignores; the tests that need them are skipped on other computers.

## What the app does

The same as the website:

1. The user creates a project for a song and gives it a reference recording (the "ideal" performance).
2. They record themselves playing it on the phone.
3. They get a comparison: a final score, the notes, rhythm and tempo scores, and a note-by-note breakdown.
4. Every attempt is saved, so they can see whether they are improving.

## Decisions

- **iOS app, not a phone-friendly website.** The phone is the natural recorder because it sits on the piano. An app records reliably and needs no server.
- **iPhone and iPad only.** No Android for now; it may come later.
- **Everything runs on the phone.** Transcription and scoring happen on the device. There is no server.
- **No account.** Recordings, notes, attempts and settings are stored on the phone. Nothing leaves it.
- **Basic Pitch stays.** The app uses the same trained model as the website.
- **The Python code stays** as the place to try scoring ideas, and as the reference the app is tested against. The app and the website do not share data.
- **The app lives in `ios/`,** in the same repository as the website. `MusicTool/` holds the screens and storage; `MusicEngine/` is a Swift package with the scoring and transcription, and their tests.
- **iOS 17 is the minimum,** because SwiftData needs it.

### What "no account" means for the user

- Backups come from the phone's own iCloud backup. With it on, a new phone restores their songs. With it off, deleting the app or losing the phone loses the attempts.
- Syncing between an iPhone and an iPad is optional and comes later. iCloud does it through the user's Apple ID, still with no account of ours.
- Recordings take about 1 MB per minute of audio. A hundred 3-minute attempts is around 300 MB. Settings should show the total, and deleting old attempts should be easy.

PLAN.md lists "Creating an account" as a core requirement. For the app it becomes "the user's data is kept between sessions", which local storage meets. Check that this is acceptable if the requirement comes from a class or a grader.

## Why it can run on the phone

- Basic Pitch ships a Core ML version of its model, the format iPhones run natively. It is in the installed package (`basic_pitch/saved_models/icassp_2022/nmp.mlpackage`), is 272 KB, and takes raw audio.
- On the Mac this project was built on, the saved 4.5-minute recordings took 7 to 8 seconds each to transcribe, and comparing them took about 1.5 seconds.
- **Not measured yet: speed on a real iPhone.** This is the first thing to time now that transcription is ported.

## Basic Pitch on iOS

- **Licence:** Apache 2.0. It allows use in an App Store app, including a paid one. The app must include Spotify's copyright notice and the licence text, on an "Acknowledgements" screen in Settings. The Swift file ported from the library should say it is derived from Basic Pitch.
- **The model is reused as it is.** We copy the file into the Xcode project.
- **The Python library cannot run on an iPhone.** On the website one call (`predict` in `transcription.py`) does four steps. In the app we write those steps in Swift:

| Step | Website | App |
|---|---|---|
| Cut audio into 2-second overlapping windows | Inside the library | We write it (short) |
| Run the model on each window | Inside the library | Core ML does it (a few lines) |
| Stitch the windows back together | Inside the library | We write it (short) |
| Turn the model's output into notes | Inside the library | We port it (about 500 lines of Python) |

- This is a port of the one path `predict` takes, roughly 500 to 600 lines. Training code, the other model formats, the command line tool, pitch bends and the export options are left out; the website does not use them either.
- A web search for an existing Swift port found none, so ours is written from the Python code.

## What happens to each part

| Today | In the app | Work |
|---|---|---|
| `comparison.py`, `timing.py`, `scoring.py` | The same logic in Swift | Straight port, about 500 lines. Only arithmetic on note lists. |
| Basic Pitch model | The Core ML file, added to the Xcode project | None. Runs on iOS 15 and later. |
| Basic Pitch's code around the model | Swift | The main work. See the table above. |
| Silence trimming in `transcription.py` | Swift | Small port. |
| `afconvert`, and the browser's conversion to WAV | AVFoundation | Built in. Reads M4A, MP3, WAV and AIFF and converts to 22,050 Hz mono. |
| Browser recorder (`templates/_recorder.html`) | AVAudioRecorder in measurement mode, so there is no voice processing. It keeps recording when the screen locks | New, small. |
| `storage.py` (SQLite and files) | SwiftData with the same three records (project, attempt, recording); audio files in the app's folder | New, small. The owner checks go away because there is one user. |
| `app.py` and `templates/` | SwiftUI screens | New. Only the wording carries over. |
| Settings cookie | UserDefaults | Trivial. |
| MIDI reading (`pretty_midi`) | A small MIDI file reader | Small. |
| `scripts/transcribe.py`, `scripts/compare.py` | Stay in Python | None. |

## Keeping the scores the same

The risk is that the Swift version scores differently from the Python one and nobody notices. The seam between the parts is a plain note list, which makes this testable:

1. **Export fixtures from Python:** the note lists of the saved recordings, and the full result of comparing each pair (counts, the offset of every note, the scores).
2. **Port the scoring first.** Test that Swift gives the same numbers from the same note lists. This needs no audio. The existing Python tests are translated into Swift tests as well.
3. **Port transcription second.** Test that the same audio file gives the same notes as Python, within a small tolerance.

What to expect:

- **Scoring will match exactly.** It is plain arithmetic.
- **Transcription may differ by a few notes on the same file,** because iOS converts audio to the model's sample rate with a different method than the Python library. The tests measure this. The aim is scores within about a point of the website's; this is not confirmed until it has been run.

## Order of building

1. An Xcode project with a Swift package for the analysis, and the fixtures.
2. The scoring port, passing the fixture tests.
3. The transcription port, passing the audio tests. Time it on a real iPhone.
4. A plain app: the list of songs, a new song from a file, record, the result, past attempts. This equals the website.
5. The practice loop (see below).
6. iCloud sync, then the App Store.

## What changes for the user

Carries over in full:

- Projects with a locked reference, numbered attempts, rename, delete, and putting projects in order.
- Recording in the app, or bringing a file (WAV, M4A, MP3, AIFF, MIDI).
- The final score, the three metric scores, the note-by-note breakdown, and the sentence about speeding up or slowing down.
- All the settings.
- Old attempts being scored again when the settings change.

Different or lost:

- **No access from a computer.** The Python site still exists for our own use.
- **OGG and WebM files** cannot be read by iOS and are dropped. They are rare for piano recordings.
- **Sharing straight from Voice Memos** is not built. Save the memo to Files, then choose it in the app.
- **MIDI download** is postponed. When it comes back it is a Share button and needs a small MIDI writer.

## After parity: the practice loop

PLAN.md says everything should answer "what should I fix next?" The website's results page answers "how did I do?" Once the app equals the website, the result screen changes:

- **Show one spot first,** for example "0:42 to 0:51: you rushed here", with the reference and the attempt playable at that moment.
- **Practise that spot:** loop those seconds, slow them down, record only that part again, and see whether it improved.
- **Show the song as a strip** coloured by where the player struggles.

This brings P1 (practise one section) and P2 (point out the weakest parts) from PLAN.md forward. Sections are measured in seconds, so finding bars is not needed. `timing.py` already works out the speed around every note.

Related choices:

- **Point at weak passages, not single wrong notes.** Most "wrong" notes in the Liebeslied analysis were chord notes or overtones, which points at the transcriber, not the player (see CHANGES.md).
- **Simpler settings** (Relaxed, Normal, Strict) with the loudness cut-offs behind an "Advanced" section. Optional.
- **MIDI keyboards.** A digital piano plugged into the phone gives exact notes and skips transcription. Later.
- **No live feedback while playing.** The comparison works on finished takes.

## Where the reference recording comes from

- An app cannot take audio from YouTube, YouTube Music, Apple Music or Spotify. Their terms forbid it and Apple rejects apps that do it. None of them offers MIDI files.
- The app is built around "bring your own file":
  - Import from the Files app, or share from Voice Memos.
  - A MIDI file. Many free ones exist for classical piano.
  - Openly licensed recordings, for example from IMSLP or Musopen.
  - A recording bought as a file without copy protection.
  - A teacher or friend playing the piece, recorded in the app.
- A small built-in library of classical pieces, so a new user can start at once. Check the licence of each file before including it.

## To fix on the way

- **MIDI references and the loudness cut-off.** For a MIDI file, "loudness" is how hard the key was pressed, not how surely the note was detected. With the reference cut-off at 0.40, softly played notes in a MIDI reference (velocity 50 or lower, out of 127) are not scored, although we know they are in the piece. The app skips both cut-offs for MIDI files. **The website still has this problem.**

## Open questions

- Is dropping the account requirement acceptable (see "Decisions")?
- How fast is transcription on a real iPhone, and on the oldest iPhone we support?
- The app's name on the App Store, and which pieces go in the built-in library.
- Does MIDI download need to be in the first version?
