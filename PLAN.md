# Plan

A practice tool for musicians. Record yourself playing a piece, compare it to a reference recording of a professional musician, and see exactly where your take differs.

This file is the plan as of 28 December 2026. Update it when a decision changes.

## Who it is for

A beginner or intermediate player practicing alone at home, without a teacher in the room. They play a piece, it sounded off, and they do not know exactly where or why. Everything we build should answer one question: **what should I fix next?**

We start with piano.

## How it works

1. The user has two recordings: the reference (a professional musician playing the piece) and their own take.
2. Both go through Basic Pitch and become MIDI.
3. We align the two recordings and compare them note by note and bar by bar.
4. The user gets an overall percentage score and a breakdown by notes, rhythm, dynamics and tempo. They control the error thresholds and how much each metric counts toward the overall score.

## Core requirements (P0)

These four are the MVP. All of them must work.

| Feature | Description | Success criteria | Testing approach |
|---|---|---|---|
| **Creating an account** | Creating a user name and connecting it to an email. The user will be able to access their data between sessions by logging in. | Users are able to make accounts and save their data. | Create test users with different data and see if everything works across sessions. |
| **Converting from audio to MIDI** | Taking the recording from the professional musician and the one from the learner and converting both to MIDI. Using Basic Pitch (Spotify's free, open source library), we get the notes for the recordings and a MIDI file. | When we record someone playing the piano, at least 80% of notes are found correctly. The conversion should also take a reasonable amount of time (under 10 seconds?). | We will record William playing the piano and then check whether the notes he played were transcribed correctly. |
| **Percentage comparison between original audio and user's recording** | The user gets a score of how close their recording is to the recording of a professional musician playing. The tool lets the user set a weight for each metric, and the overall score is composed from all the subscores combined. | 1) A recording compared to itself receives a perfect score. 2) The lower the accuracy, the worse the score. 3) The score should change at a reasonable rate. | 1) Compare a recording to itself. 2) Upload recordings of different accuracies and check whether the tool gives scores that are accurate relative to one another. |
| **Breakdown of accuracy** | Metrics on how accurate the user's notes, rhythm, dynamics and tempo are throughout the song. Assign an error score to each measure for each of these metrics. For notes, each note gets "correct", "wrong" or "missed". For rhythm, each note gets a value for how early or late it was in milliseconds. For tempo, a stretch factor per bar. The user can set a threshold for how much error is allowed before it counts as an error. | 1) A recording compared to itself receives a perfect score in each category. 2) The lower the accuracy, the worse the score in each category. | 1) Compare a recording to itself. 2) Upload recordings with different accuracies in different metrics and check whether the tool gives scores for each metric that are accurate relative to one another. |

## What is built so far

As of 28 December 2026.

- **Audio to MIDI:** built, with silence trimmed from both ends first.
- **Comparison and breakdown:** built for notes, rhythm and tempo. Not built yet: dynamics, anything per bar (tempo is one figure for the whole take), and a weight per metric (each metric can only be switched on or off).
- **Projects and attempts:** built. A project is one song with one reference recording and any number of saved attempts.
- **Accounts:** not built. Everything belongs to one built-in user until sign-in is added.

## Projects and attempts

- A project has a title, one reference recording and its attempts. The reference recording is locked once the project exists, because replacing it would change every past score. It is stored as its own record so that a project can have more than one later.
- Every recording belongs to a project: the old "compare two files once" page is gone.
- An attempt is titled "Attempt #N" until the user renames it. N comes from a counter on the project that only goes up, so a number is never reused after a delete.
- We store the audio, the MIDI file and the notes of each recording, not the score. Scores are worked out when a page is opened, so old attempts follow the current settings and any later change to the scoring.
- The project page opens with an overview: best score, latest score, and improvement (latest minus first).
- A MIDI file is accepted in place of a recording and its notes are used as they are.
- Projects and attempts can be renamed and deleted. Deleting removes the files too.
- Every project and recording has an owner, and every page and download checks it. The website asks "who is the current user?" in one function (`current_user` in `app.py`); adding sign-in means changing that function.

## Post-MVP features (P1 to P4)

We build these if there is time. The priority numbers are placeholders; the order is not set yet.

| Priority | Feature | Description |
|---|---|---|
| P1 | **Practice one section of the song** | The user chooses a section of the original audio to focus on. They upload just that section and get comparison metrics for it. They can also choose to play that part slower. |
| P2 | **Point out the parts of the song the user needs to work on most** | Using the per-measure error scores, find the run of consecutive measures (about 15% of the song) where the error is highest. |
| P3 | **Make the notes from a recording easier to play** | Replace some notes with ones that sound the same but are easier to reach on the piano, so the user does not have to move their hands as much. |
| P4 | **iOS app** | An iOS version of the website, published on the App Store. |

## Data formats

The seams between features are data formats. Agree on these first so every part can be built and tested against fixtures without a microphone.

- A **note list**: pitch, onset, duration, velocity. This is what Basic Pitch produces and what the comparison consumes.
- A **comparison result**: per bar, the stretch factor and the list of wrong, missed and extra notes; per note, how early or late it was in milliseconds; per metric, an error score per bar.

## Decisions so far

- Piano first.
- Do not build transcription from scratch. Use Basic Pitch as is.
- The reference is a recording of a professional musician playing the piece. It goes through the same audio-to-MIDI step as the student's take.
- The user controls the error thresholds and the weight of each metric in the overall score.
- Website first. An iOS app is post-MVP.
- The website runs on a server (Flask). Basic Pitch and the comparison run there, not in the browser.
- The overall score is the plain average of the metrics the user has switched on. Weights per metric are still to come.
- Saved work is kept in SQLite, with the audio and MIDI files on disk.
- Sign-in is built after projects and attempts. Settings move from the browser cookie to the account at that point.

## Known limitations to come back to

- **Timing assumes one steady tempo.** Tempo and rhythm come from one straight line through the whole take (reference time against student time). A student who slows down for a hard passage and recovers will see the notes in that passage marked late or early even if the rhythm inside it was fine, and a single hesitation shifts every note after it. Likely fix: fit the line over a sliding window of notes, or score the gaps between consecutive notes instead of absolute positions. The "late, late, late, then early" pattern is also the signal for the later "you slowed down in bars 9 to 12" feature. Seen on the first real student-versus-reference pair (17 Nov 2026): the student drifted from 7% to 13% faster than the reference; the single line gave a rhythm score of 11% (typical error 375 ms), while a 12-note sliding window gave 89% (typical error 32 ms). Keep as is for now; tune later.
- **Timing tolerance defaults to 150 ms.** The user can change it in Advanced settings (50 to 2000 ms). Below about 100 ms it measures the transcriber's own timing jitter rather than the player.
- **No sign-in yet.** Everyone who can reach the running site shares one set of projects. It must not go on the public internet until sign-in is built.
- **Scores are remembered only while the site is running.** After a restart, opening a project works out every attempt's score again. That is quick for short pieces (about half a second for a 1000-note take) but will be slow for a project with many long attempts. Likely fix: save the scores next to the attempt and throw them away when the settings or the scoring change.
- **Noise is not filtered.** Silence is trimmed by loudness alone, so talking or a hum at the start or end of a take can be transcribed as notes. Likely fix: trim to the first and last stretch of confident notes.

## Open questions

- Sign-in with Google only, or Google plus a user name and password.
- The target time for transcription. The plan says under 10 seconds, with a question mark.
- How weights per metric should work, and what "changes at a reasonable rate" means in numbers.
- The order of the post-MVP features.
- Whole-take transposition. A phone recording of a MIDI file played back came out one semitone higher than the file (and about 9% faster). We need to find out why that happens, and decide how a take that is entirely in a different key should affect the score. Today the comparison detects the shift, lines the notes up after shifting, and scores as if the key were right; the page does not mention it.
