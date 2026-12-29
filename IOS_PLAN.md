# iOS app plan

How Musifier moves from the website to an iPhone app. Written 28 December 2026, last updated 29 December 2026. Update it when a decision changes. The product plan is in [PLAN.md](PLAN.md); this file covers only the move to iOS.

## Status

As of 29 December 2026, steps 1 to 4 of "Order of building" are built: the app does what the website does. It is in the `ios/` folder; open `ios/MusicTool.xcodeproj` in Xcode. Of step 5, finding the hardest parts, practising a part and the countdown are built; the notes on screen are not (see "After parity: the practice loop"). The screens were then redesigned to be easier to use (see "The screens"). Step 6 is not started.

- **Scoring:** matches Python on every row of 12 comparisons, including the three saved attempts.
- **Transcription:** 99.4% to 99.8% of notes agree with Python on the four saved recordings. The saved attempts score 43.6% (website 44.0%) and 85.5% (website 85.4%) from audio to final score.
- **Speed:** a 4.5-minute recording takes about 4 seconds on the Mac. Not timed on an iPhone yet.
- **Checked in the iPhone 17 simulator (iOS 26.5):** creating a project from a file, an audio and a MIDI attempt from files, the results and note-by-note screens, recording from the microphone, playback, a settings change, renaming, deleting, a damaged file, and data surviving a relaunch.
- **Practising a part, checked in the same simulator:** the suggestions, the trimmer, a take of a part from a file, looping at half speed, renaming, deleting, a settings change, dark mode, and opening data saved by the earlier version.
- **The redesigned screens, checked in the same simulator:** the result picture with playback of both recordings, the rough spots, the new trimmer, one-tap recording, "Start over", "Record again", the graph, the three strictness levels, dark mode, and opening data saved by the earlier version. Microphone recording was only tried in a quiet room, not with a piano.
- **Waveforms, sound for MIDI songs, countdown and automatic names, checked in the same simulator** by using them; no tests were written for them. The made sound of "Let It Be" was run through Basic Pitch: 438 of its 444 notes were found again at the right pitch and time. Nobody has judged yet how it sounds.
- **Not checked yet:** whether the countdown's ticks can be heard in a recording, or change its quality, on a real iPhone; a real iPhone (including recording with the screen locked, and a phone call during a recording), a piano recorded through the microphone in the new screens, reordering songs, iPad, and iOS 17 to 25.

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
5. The practice loop: hardest parts, practising a part, countdown, notes on screen (see "After parity").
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

PLAN.md says everything should answer "what should I fix next?" The website's results page answers "how did I do?" The practice loop adds four features, designed on 28 December 2026. The first three are built. They bring P1 (practise one section) and P2 (point out the weakest parts) from PLAN.md forward.

1. The app finds the parts of the song the player is worst at.
2. The player can practise one part: a suggested one, or one they choose.
3. A countdown before recording starts.
4. Notes shown on screen while recording. How is not decided; see "Notes on screen".

### The screens

Redesigned on 29 December 2026. "Projects" are called **songs** in the app; the code still says `Project`.

```
Your songs
└─ Song
   ├─ Listen to the song        the reference, at the top
   ├─ Latest score and a graph  the graph appears from the second attempt
   ├─ [ Attempts | Parts ]
   │  ├─ Attempts               full attempts only
   │  │  └─ Attempt → result
   │  └─ Parts
   │     ├─ Suggested           the hardest parts the app found
   │     └─ Your parts          → a part: listen, loop, slower, its takes
   │        └─ Choose a part…   → the trimmer
   └─ Record                    always at the bottom, within reach of the thumb

Result
├─ Score and a short verdict
├─ Picture of the song, with the rough spots boxed and numbered
├─ One card per rough spot: hear You / Reference, practise this part
├─ What the score is made of
├─ All details                  the counts, timing and note-by-note list
└─ Record again                 at the bottom
```

- **Recording:** Record starts at once, and Stop compares by itself. "…" next to it offers a file or a part. After an interruption, such as a phone call, the app asks before comparing.
- **Hardly any notes heard** (fewer than are needed to measure timing): nothing is saved, and the app says so. Attempts are saved without asking, so a tap by mistake must not leave a 1% attempt behind.
- **Rough spots are shown on the result screen.** The first design kept the hardest part off it. The song screen still shows it only under Parts. A rough spot comes from one attempt; a suggested part comes from several.
- **The pictures:** a whole song is drawn as a waveform, as in Voice Memos, because hundreds of notes on a phone are only dots. On a result it is the player's own recording, laid out on the reference's times, so the same place on the picture is the same place in the music for both. Tapping plays from there and a line follows.
- **Mistakes are always shown on a piano roll,** because a waveform cannot show them: in the rough spots, and on the result of a part. Each bar is a note, longer bars are longer notes, and higher notes are further up. Grey is right, a red cross is wrong, hollow orange is missed.
- **Settings → Pictures** switches the whole song and the selected part to a piano roll. "Show the notes" under a selected part is the same setting.
- **The trimmer:** a strip of the whole song on top with the rough spots boxed, and the chosen part large below it.
- **Settings:** Relaxed, Normal or Strict. The separate settings are under Advanced.
- **Names:** a song without a title becomes "Untitled song 1", "Untitled song 2" and so on.
- **Postponed:** a sample song for new users, until there is a good one.
- Attempts | Parts is a segmented control and not a tab bar, because Apple keeps tab bars for the top-level areas of a whole app.

### Finding the hardest parts

- Split the reference into passages of roughly 5 to 15 seconds at natural pauses, score each from the per-note results the comparison already produces, and list the lowest.
- A part is a start and an end time on the reference. Finding bars is not needed.
- The transcriber is noisy, so a short passage can look bad by accident. Only suggest a part that is clearly below the song's average, and prefer parts that were weak in several attempts. With too few attempts, or nothing standing out, say so and suggest nothing.
- **How it decides:** it looks at the last five full attempts and names at most three parts. A part must be at least 5 points below the song's average, further below when it has few notes, and weak in more than half of those attempts. Takes of a part are not used.
- **Attempts that are too different from the reference** (another piece, or very wrong) are left out. If most of them are, the app says so and suggests nothing. If an attempt stops early, the unplayed passages are not blamed.
- **Measured:**
  - Liebeslied: 2:59–3:10 (77%, against 86% for the song), then 1:11–1:25.
  - Let It Be: no suggestion, because the attempts are too different from the reference.
  - Made-up attempts: a hard passage planted in one was found at least 19 times in 20, and evenly played ones gave no false suggestion in 80 tries. Of 40 attempts that stopped halfway, 2 had a wrong passage blamed.
- **Still to learn:** whether the suggestions match what a player feels. Only one real attempt has produced any so far.

### Practising a part

- A part is chosen from the suggestions, the rough spots of a result, the parts used before, or with the trimmer. The trimmer draws what the Pictures setting says.
- A part is saved the first time it is used, so the player can repeat exactly the same range and see progress. It can be renamed.
- "Record this part" on a part's screen starts recording that part at once.
- A take of a part is compared only with the reference notes in that range. It is filed under its part and never appears in Attempts.
- **Part scores do not count** toward the best score, the latest score or the graph shown on the song.
- The reference for a part can be looped and slowed down. iOS slows audio without changing its pitch.
- **Short takes line up well.** The 2:59–3:10 part, cut out of a full attempt and scored alone, gets 75%, against 77% inside the full attempt. A short take is treated as played in another key only when that clearly fits better, because short takes were sometimes misjudged.
- A MIDI file has no sound, so the app makes one from its notes: a plain piano-like tone, written to a file once (`Sound.swift`). Listening, looping, slowing down and the waveform then work as for a recording. The file is in the caches folder and is made again if iOS clears it.
- Players skip the silence around the music, so the times they show match the times of the parts.

### Countdown

Built. It runs before every recording, also of a reference and after "Start over".

- Large 3, 2, 1 numerals with a tick on each. Tapping skips the rest, and Cancel still works. Settings can turn it off, ticks included.
- The microphone is made ready before the 3, which hides its start-up delay.
- Recording starts 0.3 seconds after the last tick and not at zero, so a first note played a little early is kept. The timer starts at zero.
- The ticks are short and have no pitch, because a leaked beep with a pitch could be read as a note.
- Playing and recording together needs a different audio mode from recording alone. It is set to use the phone's own microphone and never a headset's. **Check on a real iPhone** that this does not change the recording quality. With the countdown off, the old mode is used.

### Notes on screen

Not decided. The options:

| Option | What the player sees | Work |
|---|---|---|
| Sheet music the player uploads (PDF or photo) | Their own score, pages turned by hand | Small |
| Notes taken from the reference | Falling bars over a keyboard, moving at the reference's speed or slower | Medium |
| Staff notation made from the recording | Engraved sheet music | Large, and not advised: it needs the key, the bars and a split into hands, and transcription mistakes would make it look wrong |

- The app does not listen while the player plays, so no display can follow them. It moves at a set speed or the player moves it.
- Whichever is chosen, the recording screen becomes full screen, with the notes filling it and a slim bar for the timer, the level and Stop. It should work in landscape.

### Apple's guidelines, for all of it

- One main action on each screen, with details below it.
- Standard controls and the system's text sizes.
- VoiceOver labels, including the countdown numbers.
- A plain fade and no scaling when Reduce Motion is on.
- Never colour alone: a weak part is also labelled.

### Order of building

1. Finding the hardest parts, and the Parts list. Built.
2. Practising a part, with the trimmer. Built.
3. Countdown. Built.
4. Notes on screen, once decided.

These are built in the app only. The website stays as it is.

### Related choices

- **Point at weak passages, not single wrong notes.** Most "wrong" notes in the Liebeslied analysis were chord notes or overtones, which points at the transcriber, not the player (see CHANGES.md).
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
- How should notes be shown while recording (see "Notes on screen")?
- Do the suggested parts match what players find hard? This needs more real attempts.
