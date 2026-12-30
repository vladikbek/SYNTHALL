"""Infer the musical root without trusting filenames or a single period measurement."""

import math
import re

NOTES = "C C# D D# E F F# G G# A A# B".split()


def hints(stem):
    # Only a pitch class and a chord flag can leave this function.
    stem = stem.replace("_", " ")[:256]
    keys = re.findall(r"(?<![A-Za-z0-9])([A-Ga-g])([#b]?)(m|min|maj|minor|major)?[0-8]?(?![a-zA-Z0-9])", stem)
    if not keys:
        return None, False
    note, accidental, chord = keys[-1]
    pc = (NOTES.index(note.upper()) + {"#": 1, "b": -1, "": 0}[accidental]) % 12
    return pc, bool(chord)


def midi(hz):
    return 69 + 12 * math.log2(hz / 440)


def frequency(note):
    return 440 * 2 ** ((note - 69) / 12)


def label(key):
    return f"{NOTES[key % 12]}{key // 12 - 1}"


def tune(ref, peaks, stem):
    hint, chord = hints(stem)
    m = ref["measurements"]
    # The period estimate can lock onto a low common divisor of a chord.
    # Validate it independently against ridges in the sustained body.
    root = ref["root"]
    score = ref["confidence"]
    candidates = [(hz, db) for hz, db in peaks if 25 < hz < 3200 and db > -32]
    periodic = score >= 0.68 and 26 < root < 2100
    pc = round(midi(root)) % 12
    low = sum(10 ** (db / 10) for db in m["bands_db"][:2])
    if low > 0.45 and ref["duration"] < 0.82 and m["peak_ms"] < 100:
        bass = [(f, a) for f, a in candidates if 26 <= f < 160 and a > -18]
        if bass:
            f = bass[0][0]
            if not periodic or abs(midi(f) - midi(root)) > 1.1:
                root = f
            periodic = True
            pc = round(midi(root)) % 12
    if hint is not None:
        labeled = [(f, a) for f, a in candidates if round(midi(f)) % 12 == hint and a > -23]
        # A key tag can disambiguate a chord. A confident isolated note
        # contradicting a stale filename wins over that tag.
        if labeled and (not periodic or chord or (pc != hint and score < 0.88)):
            high = max(a for _, a in labeled)
            root = min(f for f, a in labeled if a > high - 13 and f > 24)
            periodic = True
        elif not periodic and chord:
            root = frequency(48 + hint)
            periodic = True
    if not periodic and candidates and candidates[0][1] > -4 and m["peak_bin_db"] > -12:
        root = candidates[0][0]
        periodic = True
    if not periodic:
        ref.update(key=60, tuning=0.0, pitched=False)
        return
    key = round(midi(root))
    target = frequency(key)
    # Estimate tuning in cents at the body, ignoring the detuned attack and
    # averaging a symmetric unison instead of tuning to its loudest saw.
    positions = []
    for hz, db in peaks:
        harmonic = round(hz / target)
        if harmonic < 1 or harmonic > 16 or db < -34:
            continue
        cents = 1200 * math.log2(hz / (target * harmonic))
        if abs(cents) > 49:
            continue
        positions.append((cents, 10 ** (db / 16) / math.sqrt(harmonic)))
    cents = (midi(root) - key) * 100
    if positions:
        total = sum(weight for _, weight in positions)
        cents = sum(c * weight for c, weight in positions) / total
    if abs(cents) < 4:
        cents = 0.0
    # Correct a stable center only. A sliding or weakly periodic gesture
    # has no single detuning value. Preserve its original contour.
    stable = [f for _, f, c in ref["pitch_track"] if c > 0.74]
    if (
        len(stable) < 2
        or max(stable) / min(stable) > 1.04
        or (score > 0.94 and abs(100 * (midi(root) - key)) < 4)
    ):
        cents = 0.0
    if score < 0.47 and hint is None and low < 0.3:
        periodic = False
        key = 60
        cents = 0.0
    ref.update(key=key, tuning=round(cents, 3), pitched=periodic)
