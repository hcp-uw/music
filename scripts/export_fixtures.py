"""Write the files the iOS app's tests compare the Swift code against.

    .venv/bin/python scripts/export_fixtures.py [folder]

Run it again whenever the scoring or the transcription changes here, then run the
Swift tests to see whether the app still agrees. It writes:

    scoring.json      made-up takes with known faults, each with the full result of
                      comparing it with its reference
    synth.wav, .json  a short made-up piece and the notes Basic Pitch finds in it
    tempo.mid, .json  a MIDI file with tempo changes and drums, and its notes

and, from the attempts saved in data/, two files that git ignores because they hold
the notes of your own recordings. The tests that need them are skipped without them:

    saved-scoring.json      like scoring.json, for the saved attempts
    saved-recordings.json   the notes found in both recordings of each saved attempt, and
                            its score. The audio is not copied; the test reads it from data/
"""

import json
import random
import sys
import tempfile
from dataclasses import astuple
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

import mido  # noqa: E402
import numpy as np  # noqa: E402
import soundfile as sf  # noqa: E402

from comparison import compare  # noqa: E402
from scoring import Settings, final_score  # noqa: E402
from storage import Store  # noqa: E402
from timing import describe_drift, describe_tempo, measure_timing  # noqa: E402
from transcription import Note, transcribe  # noqa: E402

DEFAULT = ROOT / "ios/MusicEngine/Tests/MusicEngineTests/Fixtures"


def pack(notes):
    return [[float(n.start), float(n.end), int(n.pitch), float(n.loudness)] for n in notes]


def heard(r):
    return {"file": r.audio_file, "notes": pack(r.notes), "audioLength": r.audio_length,
            "silenceStart": r.silence_start, "silenceEnd": r.silence_end}


def scored(name, ref, stu, s):
    c = compare(ref, stu, s.min_loudness, s.octave_ok, s.reference_min_loudness)
    t = measure_timing(c, s.rhythm_tolerance)
    score, parts, fell_back = final_score(c, t, s)
    return {
        "name": name, "reference": pack(ref), "student": pack(stu), "settings": s.to_dict(),
        "noteScore": c.score, "counts": c.counts, "referenceNotes": c.reference_notes, "studentNotes": c.student_notes,
        "reachedNote": c.reached_note, "shift": c.shift,
        "rows": [{"refTime": r.ref_time, "stuTime": r.stu_time, "offsetMs": r.offset_ms, "extras": r.extras,
                  "notes": [list(astuple(n)) for n in r.notes]} for r in c.rows],
        "matched": t.matched, "tempoPercent": t.tempo_percent, "rhythmScore": t.rhythm_score,
        "withinTolerance": t.within_tolerance, "typicalErrorMs": t.typical_error_ms, "usedForLine": t.used_for_line,
        "localTempo": t.local_tempo, "tempoStart": t.tempo_start_percent, "tempoEnd": t.tempo_end_percent,
        "tempoText": describe_tempo(t.tempo_percent), "driftText": describe_drift(t),
        "score": score, "parts": [p.score for p in parts], "fellBack": fell_back,
    }


def made_up_cases():
    rng = random.Random(7)
    ref, at = [], 0.0
    for _ in range(150):
        for p in rng.sample(range(40, 85), rng.choice([1, 1, 2, 3])):
            ref.append(Note(at + rng.uniform(0, 0.02), at + 0.4, p, rng.uniform(0.25, 1)))
        at += rng.choice([0.2, 0.25, 0.5, 1.0])

    def play(speed=lambda x: x, jitter=0.02, wrong=0.0, missed=0.0, extra=0.0, shift=0):
        out = []
        for n in ref:
            if rng.random() < missed:
                continue
            p = n.pitch + shift + (rng.choice([-12, -2, -1, 1, 4, 12]) if rng.random() < wrong else 0)
            s = max(0, speed(n.start) + rng.gauss(0, jitter))
            out.append(Note(s, s + 0.3, p, rng.uniform(0.25, 1)))
            if rng.random() < extra:
                out.append(Note(s + 0.1, s + 0.3, rng.randrange(40, 85), rng.uniform(0.2, 0.6)))
        return sorted(out, key=lambda n: n.start)

    end = ref[-1].start
    d = Settings()
    return [
        scored("same", ref, ref, d),
        scored("slower and messy", ref, play(lambda x: 1.12 * x + 1, 0.05, 0.08, 0.05, 0.1), d),
        scored("speeds up", ref, play(lambda x: 1.1 * x - 0.15 * x * x / end), d),
        scored("transposed", ref, play(shift=1, wrong=0.03), d),
        scored("stops halfway", ref, [n for n in play() if n.start < end / 2], d),
        scored("strict settings", ref, play(wrong=0.2, jitter=0.1),
               Settings(include_tempo=False, rhythm_tolerance_ms=70, min_loudness=0.5, reference_min_loudness=0.3, octave_ok=False)),
        scored("nothing selected", ref, play(wrong=0.1), Settings(False, False, False)),
        scored("too few notes", ref[:3], ref[:3], d),
        scored("nothing played", ref, [], d),
    ]


def synth_piece():
    """About 12 seconds of decaying tones with overtones: single notes, chords and repeats."""
    sr, out = 22050, np.zeros(int(22050 * 12.3))
    rng = np.random.default_rng(3)
    pieces = [(0.5, [60]), (1.0, [64]), (1.5, [67]), (2.0, [72]), (2.5, [60, 64, 67]), (3.5, [48, 65, 69]),
              (4.5, [67]), (4.8, [67]), (5.1, [67]), (5.5, [55, 71, 74]), (6.5, [36, 60, 76]), (7.5, [84]), (7.9, [83]),
              (8.3, [81]), (8.7, [79]), (9.2, [48, 60, 64, 67, 72])]
    for start, pitches in pieces:
        for p in pitches:
            t = np.arange(int(sr * 1.4)) / sr
            f = 440 * 2 ** ((p - 69) / 12)
            wave = sum(np.sin(2 * np.pi * f * k * t) / k ** 1.5 for k in range(1, 7) if f * k < sr / 2)
            i = int(start * sr)
            out[i:i + len(t)] += 0.12 * wave * np.exp(-2.5 * t) * np.minimum(1, t / 0.005)
    return (out + 0.0003 * rng.standard_normal(len(out))).astype(np.float32), sr


def tempo_midi(path):
    m = mido.MidiFile(type=1, ticks_per_beat=480)
    tempos, piano, drums = mido.MidiTrack(), mido.MidiTrack(), mido.MidiTrack()
    m.tracks.extend([tempos, piano, drums])
    tempos += [mido.MetaMessage("set_tempo", tempo=500000, time=0), mido.MetaMessage("set_tempo", tempo=750000, time=960),
               mido.MetaMessage("set_tempo", tempo=400000, time=700)]
    piano.append(mido.MetaMessage("track_name", name="Piano", time=0))
    for i, p in enumerate([60, 62, 64, 65, 67, 60, 60]):
        piano.append(mido.Message("note_on", note=p, velocity=20 + 15 * i, time=0 if i == 0 else 60))
        if i % 2:   # both ways a note can end
            piano.append(mido.Message("note_on", note=p, velocity=0, time=420))
        else:
            piano.append(mido.Message("note_off", note=p, velocity=0, time=420))
    drums += [mido.Message("note_on", note=36, velocity=100, time=0, channel=9),
              mido.Message("note_off", note=36, velocity=0, time=200, channel=9)]
    m.save(path)


def main():
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT
    out.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp())

    cases, saved, recordings = made_up_cases(), [], []
    if (ROOT / "data/musifier.db").exists():
        store = Store(ROOT / "data")
        user = store.local_user().id
        for p in store.list_projects(user):
            ref = store.get_recording(user, p.reference_id)
            for a in store.list_attempts(user, p.id):
                rec = store.get_recording(user, a.recording_id)
                case = scored(f"{p.title}, {a.title}", ref.notes, rec.notes, Settings())
                saved.append(case)
                if ref.has_audio and rec.has_audio:
                    recordings.append({"name": case["name"], "reference": heard(ref), "attempt": heard(rec),
                                       "score": case["score"]})
    (out / "scoring.json").write_text(json.dumps(cases))
    (out / "saved-scoring.json").write_text(json.dumps(saved))
    (out / "saved-recordings.json").write_text(json.dumps(recordings))

    y, sr = synth_piece()
    sf.write(str(out / "synth.wav"), y, sr)
    t = transcribe(out / "synth.wav", tmp / "synth.mid")
    (out / "synth.json").write_text(json.dumps({"notes": pack(t.notes), "audioLength": t.audio_length,
                                                "silenceStart": t.silence_start, "silenceEnd": t.silence_end}))
    tempo_midi(out / "tempo.mid")
    t = transcribe(out / "tempo.mid", tmp / "tempo.mid")
    (out / "tempo.json").write_text(json.dumps({"notes": pack(t.notes), "audioLength": t.audio_length,
                                                "silenceStart": 0, "silenceEnd": 0}))
    print(f"Wrote {len(cases)} made-up and {len(saved)} saved comparisons, and {len(recordings)} recorded attempts to {out}")


if __name__ == "__main__":
    main()
