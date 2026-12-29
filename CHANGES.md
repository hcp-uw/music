# Changes

What changed in how the tool behaves, newest first, with the reason and what it did to real results. Decisions and open questions live in [PLAN.md](PLAN.md).

## 28 December 2026: side menu and tidier pages

No scores change.

- **Side menu** on every page: the projects, the attempts of the one being looked at, and Settings at the bottom ("Advanced settings" is now just "Settings"). On narrow screens it sits behind a "Menu" button.
- **Projects can be dragged into any order** in the side menu, or moved with Alt+Up and Alt+Down. The order is saved in the database (a new `position` column, added to existing databases when the site starts). Once the user has arranged them, practising a song no longer moves it to the top.
- **Rename and Delete** are in a "⋯" menu next to the title. Double-clicking the title still renames it. In lists, a trash can appears on the row under the pointer. Deleting always asks first.
- **Add attempt** is inside the Attempts box, and the form opens there.
- **Dates** read "Today, 2:01 PM", "Yesterday" or "Dec 28". They follow the clock of the computer running the site, which has to change once it is hosted for people in other time zones.
- A logo, and hover effects on buttons and rows.

Not built yet: dragging by touch, and the trash can on touch screens (use the "⋯" menu there).

## 28 December 2026: faint reference notes are not scored

### What was wrong

A good attempt at a dense piece (Liebeslied) scored 67% on notes. Looking at the mistakes:

- Neighbouring notes were almost never confused: 5 of the 241 "wrong" notes were one key away. Most (193) were a third, fourth, fifth or sixth away, that is, another note of the same chord or an overtone.
- Whether a reference note had a counterpart in the attempt depended on how strongly Basic Pitch had detected it:

| "Loudness" of the reference note | Notes | No counterpart in the attempt |
|---|---|---|
| 0.30 to 0.35 | 286 | 51% |
| 0.35 to 0.40 | 463 | 38% |
| 0.40 to 0.50 | 945 | 14% |
| 0.50 and up | 933 | 4% |

Clearly detected notes matched 96% of the time. Faintly detected ones were a coin flip, and every lost flip counted against the player.

### What changed

- The reference recording has its own cut-off: **reference notes with loudness below 0.40 are not scored.** The attempt's cut-off stays at 0.30, so a faintly detected note still counts as played.
- Settings has a slider for each. The old single setting is now the attempt's cut-off.
- `scripts/compare.py` has `--reference-min-loudness` (default 0.4).

Code: `comparison.py` (`compare` takes `reference_min_loudness`), `scoring.py` (the setting), `app.py`, `templates/settings.html`, `scripts/compare.py`.

### What it did to scores

| Attempt | | Before | After |
|---|---|---|---|
| Project Two (Liebeslied), Attempt #1 | final | 82% | 85% |
| | notes | 67% (1768 of 2627) | 79% (1482 of 1878) |
| | rhythm | 85% | 85% |
| Let It Be, Attempt #1 (a weaker, different take) | final | 39% | 44% |
| | notes | 40% (174 of 437) | 46% (156 of 342) |
| | rhythm | 30% | 37% |
| Let It Be, Attempt #2 (the reference's own MIDI) | final | 100% | 100% |

Rhythm moves a little because fewer notes are matched, so fewer are timed.

Other cut-offs tried on the Liebeslied attempt, with the attempt's cut-off at 0.30:

| Reference cut-off | Reference notes no longer scored | Notes score |
|---|---|---|
| 0.30 (as before) | none | 67% |
| 0.40 (chosen) | 749 (29%) | 79% |
| 0.45 | 1,247 (47%) | 86% |
| 0.50 | 1,694 (64%) | 92% |

Raising the cut-off to 0.40 on both sides gave only 70%.

### Cost and side effects

- Quiet notes in the reference are no longer checked. A player who left out a soft inner voice would not lose points for it.
- The "extra" count on the results page goes up (538 to 882 on the Liebeslied attempt), because the attempt's faint notes no longer have a scored counterpart. Extra notes never lower the score.
- No new automated tests were written for this. The existing tests pass unchanged.

## 28 December 2026: rhythm and tempo are measured around each note

### What was wrong

Rhythm and tempo came from one straight line through the whole take, which assumes the player keeps one speed, relative to the reference, from start to finish. On an expressive piece that is never true. The first long real piece (Liebeslied, 4.5 minutes) scored 6% on rhythm for a good attempt: the two players sped up and slowed down differently, so the attempt wandered from 1.6 seconds ahead of the line to 2.3 seconds behind it, and only 57 of 983 matched notes counted as on time.

### What changed

- **Rhythm.** Each note is now judged against a short line through the matched notes around it (4 seconds of the reference, centred on the note, widened in sparse passages until it holds 6 other notes). A note is never part of its own line.
- **Tempo.** The slope of each short line is the speed at that moment. The tempo score is now the average of the tempo score at every note, not the score of the average speed. A take that speeds up or slows down partway loses points even when it averages out to the right tempo.
- **Change of speed.** The results page says in words when the player sped up or slowed down between the start and the end of the take.
- The overall tempo shown on the results page ("12% slower than the reference") is unchanged and still comes from one line through the whole take.
- The rhythm tolerance setting works as before (150 ms by default); it is now measured from the local line.

Code: `timing.py` (the measurement), `scoring.py` (`tempo_score_over_take`), `templates/attempt.html` and `scripts/compare.py` (the new sentence), `templates/settings.html` (wording).

### What it did to scores

Saved attempts are scored afresh every time a page is opened, so every existing score changed with this.

| Attempt | | Before | After |
|---|---|---|---|
| Project Two (Liebeslied), Attempt #1 | final | 58% | 82% |
| | rhythm | 6% (57 of 983 notes) | 85% (838 of 983 notes) |
| | tempo | 100% | 93% |
| Let It Be, Attempt #1 | final | 38% | 39% |
| | rhythm | 15% | 30% |
| | tempo | 60% | 49% |
| Let It Be, Attempt #2 | final | 100% | 100% |

Let It Be Attempt #1 is a short, different recording of the song, so it is rightly still low; the page now adds that it sped up from 17% faster to 46% faster.

Checked on made-up takes of 240 notes with 20 ms of random timing error:

| Take | Rhythm | Tempo | Says |
|---|---|---|---|
| Same as the reference | 100% | 100% | |
| Steadily 12% slower | 100% | 85% | |
| Speeds up from 10% slow to 10% fast | 100% | 97% | "You sped up" |
| Speeds up from the right tempo to 25% fast | 100% | 82% | "You sped up" |
| One 1.5 second hesitation halfway | 98% | 99% | |
| 20% slower for the middle third only | 100% | 90% | |
| Sloppy: 120 ms of random error on every note | 76% | 99% | |
| Two notes rushed by 200 ms, every 24 notes | 92% | 100% | |

The old method scored "speeds up from 10% slow to 10% fast" at 100% on tempo, because the average speed was right.

### Cost

About 0.06 seconds for the 983 matched notes of Liebeslied. Lining up the notes is still the slow step.

### Not settled

- The 4 second window and the 6-note minimum are first guesses.
- Tempo within 5% of the reference still gets full marks, so gentle drifting costs little.
- No new automated tests were written for this. The existing timing and scoring tests pass unchanged.
