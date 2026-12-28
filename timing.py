"""Tempo and rhythm, measured from the note pairing that comparison.py produces.

Every correctly matched event gives two moments: when the reference played it and
when the student did. Plot reference time against student time and a steady
performance is a straight line. The slope is the tempo (1.12 means the student
took 12 percent longer, so played 12 percent slower). How far a point sits above
or below the line is how late or early that note was.

Players do not hold one tempo for a whole piece, so each note is judged against
a short line through the matched notes around it only (WINDOW seconds of the
reference, centred on the note). That answers "is this note evenly placed among
its neighbours?", which is what rhythm means to a listener. Slowing down for a
phrase, or one hesitation, no longer marks every later note as late.

The slope of each short line is the student's speed at that moment, relative to
the reference at that moment. Those local speeds are what the tempo score is
built from (see scoring.py), so speeding up or slowing down partway through the
take costs points even when it averages out, while following the reference's own
changes of speed costs nothing.

A note is never part of the line it is judged against, and the short lines are
fitted so that a stray neighbour cannot tilt them: the slope is the median of the
slopes between every pair of points (the Theil-Sen method). That matters most at
the very start and end of a take, where a note has neighbours on one side only.
The whole-take line, still used for the overall tempo, is fitted the older way:
fit, drop points further than three times the median distance, fit again.
"""

from dataclasses import dataclass, field

import numpy as np

from comparison import Comparison

MIN_POINTS = 4          # fewer matched notes than this and timing is not reported
DEFAULT_TOLERANCE = 0.15  # seconds; a note within this of its local line counts as on time
WINDOW = 4.0            # seconds of the reference around each note that its local line is fitted on
MIN_WINDOW_POINTS = 6   # a sparse passage widens the window until it holds this many other notes
DRIFT_SHARE = 0.25      # the first and last quarter of the take are compared to see a change of speed
DRIFT_WORTH_SAYING = 5.0  # percent; a smaller change of speed between start and end is not mentioned


@dataclass
class Timing:
    tolerance: float
    matched: int                   # matched events with a timing (correct or octave)
    tempo_percent: float | None    # whole take: +12 means 12% slower than the reference, -8 means 8% faster
    rhythm_score: float | None     # share of matched events within the tolerance of their local line
    within_tolerance: int
    typical_error_ms: float | None  # median distance from the local line, in ms
    used_for_line: int             # how many points the whole-take line was fitted on
    local_tempo: list[float] = field(default_factory=list)   # per matched event: speed around it, as tempo_percent
    tempo_start_percent: float | None = None   # typical local tempo over the first quarter of the take
    tempo_end_percent: float | None = None     # and over the last quarter


def fit_line(ref: np.ndarray, stu: np.ndarray, tolerance: float):
    """Straight line stu = slope * ref + offset, ignoring stray points. Returns (slope, offset, kept)."""
    keep = np.ones(len(ref), dtype=bool)
    for _ in range(3):
        slope, offset = np.polyfit(ref[keep], stu[keep], 1)
        distance = np.abs(stu - (slope * ref + offset))
        cutoff = max(3 * float(np.median(distance[keep])), tolerance)
        new_keep = distance <= cutoff
        if new_keep.sum() < MIN_POINTS or np.array_equal(new_keep, keep):
            break
        keep = new_keep
    return float(slope), float(offset), keep


def local_line(ref: np.ndarray, stu: np.ndarray) -> tuple[float, float]:
    """Straight line through a handful of points that up to a quarter of them cannot pull off course.

    Slope: the median of the slopes between every pair of points. Offset: the median
    of what is left over. Returns (slope, offset).
    """
    a, b = np.triu_indices(len(ref), 1)
    gap = ref[b] - ref[a]
    slope = float(np.median((stu[b] - stu[a])[gap > 0] / gap[gap > 0]))
    return slope, float(np.median(stu - slope * ref))


def neighbours(ref: np.ndarray, i: int) -> np.ndarray:
    """Indexes of the other notes that note i is judged against.

    Everything within WINDOW / 2 seconds either side. If that is fewer than
    MIN_WINDOW_POINTS notes, the nearest ones beyond are added until it is.
    """
    lo = int(np.searchsorted(ref, ref[i] - WINDOW / 2, "left"))
    hi = int(np.searchsorted(ref, ref[i] + WINDOW / 2, "right"))   # one past the last
    while hi - lo - 1 < MIN_WINDOW_POINTS and (lo > 0 or hi < len(ref)):
        if hi == len(ref) or (lo > 0 and ref[i] - ref[lo - 1] <= ref[hi] - ref[i]):
            lo -= 1
        else:
            hi += 1
    return np.array([j for j in range(lo, hi) if j != i])


def measure_timing(c: Comparison, tolerance: float = DEFAULT_TOLERANCE) -> Timing:
    """Fill in each row's offset_ms and return tempo and rhythm figures."""
    rows = [r for r in c.rows
            if r.ref_time is not None and r.stu_time is not None
            and any(n.label in ("correct", "octave") for n in r.notes)]
    if len(rows) < MIN_POINTS:
        return Timing(tolerance, len(rows), None, None, 0, None, 0)

    ref = np.array([r.ref_time for r in rows])
    stu = np.array([r.stu_time for r in rows])

    off = np.zeros(len(rows))     # positive = late, negative = early (seconds)
    speed = np.zeros(len(rows))   # local slope
    for i in range(len(rows)):
        near = neighbours(ref, i)
        slope, offset = local_line(ref[near], stu[near])
        off[i] = stu[i] - (slope * ref[i] + offset)
        speed[i] = slope
    for r, o in zip(rows, off):
        r.offset_ms = float(1000 * o)

    whole_slope, _, kept = fit_line(ref, stu, tolerance)   # one line through everything: the overall tempo
    local_tempo = 100 * (speed - 1)
    edge = max(1, round(DRIFT_SHARE * len(rows)))
    within = int((np.abs(off) <= tolerance).sum())
    return Timing(
        tolerance=tolerance,
        matched=len(rows),
        tempo_percent=100 * (whole_slope - 1),
        rhythm_score=within / len(rows),
        within_tolerance=within,
        typical_error_ms=float(1000 * np.median(np.abs(off))),
        used_for_line=int(kept.sum()),
        local_tempo=[float(x) for x in local_tempo],
        tempo_start_percent=float(np.median(local_tempo[:edge])),
        tempo_end_percent=float(np.median(local_tempo[-edge:])),
    )


def describe_tempo(tempo_percent: float | None) -> str:
    if tempo_percent is None:
        return "not enough matched notes to tell"
    if abs(tempo_percent) < 2:
        return "same tempo as the reference"
    word = "slower" if tempo_percent > 0 else "faster"
    return f"{abs(tempo_percent):.0f}% {word} than the reference"


def describe_drift(t: Timing) -> str | None:
    """A sentence about speeding up or slowing down over the take, or None if there is nothing to say."""
    if t.tempo_start_percent is None or t.tempo_end_percent is None:
        return None
    change = t.tempo_end_percent - t.tempo_start_percent
    if abs(change) < DRIFT_WORTH_SAYING:
        return None

    def at(p: float) -> str:
        return "the reference's tempo" if abs(p) < 2 else f"{abs(p):.0f}% {'slower' if p > 0 else 'faster'}"

    verb = "slowed down" if change > 0 else "sped up"
    return f"You {verb} against the reference: from {at(t.tempo_start_percent)} at the start to {at(t.tempo_end_percent)} by the end."
