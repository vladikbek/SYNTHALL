"""Bake author-defined partial envelopes, frequency ratios and stereo fields."""

import array
import base64
import math
import struct

KEYS = range(24, 97, 6)
FORCES = (0.24, 0.68, 1.0)
TIMES = (0.0, 0.004, 0.018, 0.055, 0.14, 0.32, 0.70, 1.4, 2.8, 5.6, 10.0)


def sample_axis(points, name, limit, highest):
    # Check spacing after the exact same conversion used by the player.
    entries = list(points)
    quantized = array.array("f", entries)
    if (
        not 2 <= len(entries) <= limit
        or not 0 <= entries[0] < entries[-1] <= highest
        or any(b - a < 1e-7 for a, b in zip(quantized, quantized[1:]))
    ):
        raise ValueError(f"Choose 2 to {limit} increasing {name} between 0 and {highest}.")
    return entries


MATERIAL_BYTES = 8 * 1024 * 1024


def material(
    call,
    shape,
    count,
    decay,
    spread,
    stiffness,
    ratios,
    phases,
    panning,
    keys=None,
    forces=None,
    times=None,
    remaining=MATERIAL_BYTES,
):
    if (
        not 1 <= count <= 1024
        or count != int(count)
        or not 0.01 <= decay <= 64
        or not 0 <= spread <= 1200
        or not 0 <= stiffness <= 1
    ):
        raise ValueError(
            "Use 1 to 1024 partials, duration scale .01..64, spread 0..1200 cents and stiffness 0..1."
        )
    count = int(count)
    adaptive = count > 256 or any(x is not None for x in (keys, forces, times))
    keys = sample_axis(KEYS if keys is None else keys, "MIDI keys", 128, 127)
    forces = sample_axis(FORCES if forces is None else forces, "strike forces", 32, 1)
    times = sample_axis(TIMES if times is None else times, "times", 512, 120)
    header_size = 32 + 4 * (len(keys) + len(forces) + len(times)) if adaptive else 20
    required = header_size + len(keys) * count * (12 + len(forces) * len(times))
    if required > remaining:
        raise ValueError(f"These axes need {required} bytes. {remaining} bytes remain across the banks.")

    def evaluate(function, axes):
        values = call(function, axes, {})
        if type(values) in (int, float):
            return [values] * len(axes[0])
        if not isinstance(values, list) or len(values) != len(axes[0]):
            raise ValueError("Invalid response shape.")
        return values

    index = list(range(1, count + 1)) * len(keys)
    key_values = [k for k in keys for _ in range(count)]
    positions = [
        evaluate(fn, [index, key_values]) if fn else [value] * len(key_values)
        for fn, value in ((phases, 0), (panning, 0))
    ]
    ratios = evaluate(ratios, [index, key_values]) if ratios else index
    modes = array.array("f")
    for r, phi, pan in zip(ratios, *positions):
        if not 0 < r <= 10000 or not -1 <= pan <= 1 or not math.isfinite(phi):
            raise ValueError("Use positive ratios, finite phase in cycles and pan from -1 to 1.")
        modes.extend((r, phi % 1, pan))
    # Evaluate in tiles to bound scratch space even for a dense time grid.
    curve = bytearray()
    size = len(keys) * len(forces) * len(times) * count
    for start in range(0, size, 16384):
        indices = range(start, min(size, start + 16384))
        axes = [
            [n % count + 1 for n in indices],
            [keys[n // (count * len(times) * len(forces))] for n in indices],
            [forces[n // (count * len(times)) % len(forces)] for n in indices],
            [times[n // count % len(times)] for n in indices],
        ]
        amplitudes = evaluate(shape, axes)
        if not all(0 <= a <= 16 for a in amplitudes):
            raise ValueError("Return an amplitude from 0 to 16 for each partial.")
        # Half-decibel steps with a dedicated zero retain quiet modes.
        curve.extend(
            min(254, max(0, round(50 - 40 * math.log10(a)))) if a > 1.0e-6 else 255 for a in amplitudes
        )
    header = struct.pack("<IIfff", 0x334D4153 if adaptive else 0x314D4153, count, decay, spread, stiffness)
    if adaptive:
        header += struct.pack("<III", len(keys), len(forces), len(times))
        header += array.array("f", keys + forces + times).tobytes()
    return base64.b64encode(header + modes.tobytes() + curve).decode("ascii")
