"""Give the author a real playing test, without a category classifier or a preset bank."""

from listening import RATE, full_preview, stats, wav


def panel(patch, transport, center=None):
    import _synthall as engine

    key = int(patch.get("rootKey", 60)) if center is None else max(0, min(127, int(center)))
    tests = [
        (max(0, key - 12), 0.82, 1.05),
        (key, 0.42, 0.38),
        (key, 0.95, 1.25),
        (min(127, key + 12), 0.78, 0.91),
    ]
    clips = []
    metrics = []
    for pitch, velocity, gate in tests:
        off = int(RATE * gate)
        n = off + int(RATE * 0.42)
        note = full_preview(patch, pitch, n, off, transport, velocity)
        m = stats(note, 2, off)
        mid, _, left, right = engine.channels(note, 2)
        if m["mid_db"] < -10:
            mid = right if m["right_minus_left_db"] > 0 else left
        clips.extend([mid, bytes(2 * int(RATE * 0.10))])
        metrics.append(
            {
                "key": pitch,
                "velocity": velocity,
                "gate_ms": round(gate * 1000),
                **{
                    k: m[k]
                    for k in (
                        "peak_db",
                        "active_db",
                        "peak_ms",
                        "tail_ms",
                        "bands_db",
                        "side_db",
                        "dbtp",
                        "lufs",
                    )
                },
            }
        )
    return wav(b"".join(clips), "Four isolated MIDI notes at a common level", 1, RATE), metrics
