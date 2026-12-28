# Changes

What changed in how the tool behaves, newest first, with the reason and what it did to real results. Decisions and open questions live in [PLAN.md](PLAN.md).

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
