"""Extract a small, shareable spectral model from mono 24 kHz PCM."""

import array
import base64
import cmath
import math
import sys

RATE = 24000
FRAMES = 16
PARTIALS = 64


def estimate(samples, center):
    # Difference function with cumulative mean normalization (YIN).
    # Decimate a moving average to keep the search inexpensive on long notes.
    start = max(0, min(center - 1050, len(samples) - 2100))
    x = [sum(samples[i : i + 3]) / 3 for i in range(start, min(len(samples) - 2, start + 2100), 3)]
    size = min(300, len(x) // 2)
    if size < 18:
        return 130.813, 0.0
    differences = [1.0]
    total = 0.0
    for lag in range(1, size):
        diff = sum((a - b) ** 2 for a, b in zip(x[:size], x[lag : lag + size]))
        total += diff
        d = diff * lag / total if total > 1e-10 else 1.0
        differences.append(d)
        if lag > 5 and differences[-2] < 0.16 and d > differences[-2]:
            break
    k = min(range(4, len(differences) - 1), key=differences.__getitem__)
    y1, y, y2 = differences[k - 1 : k + 2]
    frac = 0.5 * (y1 - y2) / max(y1 + y2 - 2 * y, 1e-9)
    period = 3 * (k + max(-0.5, min(0.5, frac)))
    # A strong high harmonic can push the first YIN trough above threshold
    # on the decimated grid. Check possible shorter periods at full rate,
    # including fractional-sample lags, before reporting a subharmonic.
    window = samples[start : start + 2100]
    length = min(960, len(window) // 2 - 5)

    def difference(lag):
        n = int(lag)
        if n < 8 or n + length + 1 > len(window):
            return 2.0
        part = lag - n
        energy, error = 1e-15, 0.0
        for i in range(length):
            a = window[i]
            b = window[n + i] + part * (window[n + i + 1] - window[n + i])
            error += (a - b) ** 2
            energy += a * a + b * b
        return error / energy if energy > 1e-9 else 2.0

    def refine(lag):
        # A parabolic minimum followed by an interpolated-time check.
        n = round(lag)
        losses = [difference(n + shift) for shift in range(-2, 3)]
        index = min(range(1, 4), key=losses.__getitem__)
        a, b, c = losses[index - 1 : index + 2]
        frac = 0.5 * (a - c) / max(a + c - 2 * b, 1e-9)
        best = n + index - 2 + max(-0.5, min(0.5, frac))
        return best, difference(best)

    period, error = refine(period)
    if error < 0.26 and period >= 24:
        for divisor in (4, 3, 2):
            if period / divisor < 12:
                continue
            shorter, loss = refine(period / divisor)
            if loss < min(0.10, error + 0.027):
                period, error = shorter, loss
                break
    return RATE / max(1, period), min(1.0, max(0.0, 1.0 - error), max(0.0, 1.0 - y + 0.12))


def fft(x):
    if len(x) == 1:
        return x
    a, b = fft(x[0::2]), fft(x[1::2])
    z = [v * cmath.exp(-1j * math.tau * k / len(x)) for k, v in enumerate(b)]
    return [p + q for p, q in zip(a, z)] + [p - q for p, q in zip(a, z)]


def residual_bands(x, center, root, confidence):
    # Energy between harmonic peaks. Eight bands capture pick, bow and breath
    # noise independently of the pitch-tracking waveform. The source never
    # becomes a recording inside the synthesized noise generator.
    n = 1024
    start = max(0, min(int(center) - n // 2, len(x) - n))
    block = x[start : start + n]
    window = [v * (0.5 - 0.5 * math.cos(math.tau * i / n)) for i, v in enumerate(block)]
    bins = fft(window + [0.0] * (n - len(window)))
    edges = (130, 260, 520, 1040, 2080, 4160, 8000, 12000)
    energy = [0.0] * len(edges)
    band = 0
    for k in range(1, n // 2):
        hz = k * RATE / n
        while hz > edges[band]:
            band += 1
        dist = abs(hz - root * round(hz / root))
        # A narrow tone and its Hann sidelobes are not residual noise.
        keep = min(1.0, max(0.0, (dist - 24.0) / 32.0))
        local_floor = min(abs(bins[k - 1]), abs(bins[k + 1]), abs(bins[k]))
        power = (1 - confidence) * abs(bins[k]) ** 2 + confidence * (keep * local_floor) ** 2
        energy[band] += power
    return [round(min(1.0, math.sqrt(v * 2 / 0.375) / n), 6) for v in energy]


def analyze(encoded, details=False):
    raw = base64.b64decode(encoded, validate=True)
    if not 1200 <= len(raw) <= 2 * RATE * 8:
        raise ValueError("Use an audio clip between 25 ms and 8 seconds.")
    data = array.array("h")
    data.frombytes(raw)
    if sys.byteorder != "little":
        data.byteswap()
    peak = max(map(abs, data))
    if peak < 12:
        raise ValueError("The reference is silent. Try a louder note.")
    step = 96
    x = [a / peak for a in data]
    power = [sum(a * a for a in x[i : i + step]) / step for i in range(0, len(x), step)]
    threshold = max(power) * 0.0001
    active = [i for i, p in enumerate(power) if p > threshold]
    x = x[active[0] * step : (active[-1] + 1) * step]
    if len(x) < 256:
        raise ValueError("The sound is too short to measure.")
    duration = len(x) / RATE
    peak_i = (power.index(max(power)) - active[0]) * step
    centers = [peak_i, *(int(d * len(x)) for d in (0.08, 0.22, 0.42, 0.66))]
    guesses = []
    tracking = []
    for center in centers:
        w = x[max(0, center - 960) : center + 960]
        strength = math.sqrt(sum(v * v for v in w) / max(1, len(w)))
        if strength > 0.014:
            hz, clarity = estimate(x, center)
            guesses.append((hz, clarity, strength))
            if details:
                tracking.append([round(center * 1000 / RATE), round(hz, 2), round(clarity, 2)])
    if not guesses:
        guesses = [(130.813, 0.0, 0.0)]

    def strength_of(guess):
        hz, clarity, strength = guess
        consistent = sum(
            1 for other, score, _ in guesses if score > 0.4 and abs(math.log2(other / hz)) < 0.04
        )
        return clarity + 0.052 * consistent + 0.05 * min(1, strength * 4)

    root, confidence, _ = max(guesses, key=strength_of)
    if confidence < 0.37 or root < 26 or root > 1950:
        root = 130.813
        confidence = 0
    # Very low apparent pitch in a dense chord is often the common period
    # of its notes. Never present it as a confident sub-bass measurement.
    if root < 58:
        n = 4096
        start = max(0, min(peak_i - n // 3, len(x) - n))
        signal = x[start : start + n]
        spectrum = fft(
            [a * (0.5 - 0.5 * math.cos(math.tau * i / n)) for i, a in enumerate(signal)]
            + [0.0] * (n - len(signal))
        )
        energy = [abs(v) ** 2 for v in spectrum[1 : n // 2]]
        low_share = sum(energy[: round(root * 1.5 * n / RATE)]) / max(1e-9, sum(energy))
        if low_share < 0.013 and confidence < 0.94:
            root, confidence = 130.813, 0.0
    period = RATE / root
    levels, frames, dust = [], [], []
    for frame in range(FRAMES):
        # Position is quadratic. This puts more tables around the attack.
        t = (frame / (FRAMES - 1)) ** 2 * max(1, len(x) - 1)
        center = max(0, min(len(x) - 1, int(t)))
        dust.append(residual_bands(x, center, root, confidence))
        span = max(80, min(660, int(period)))
        window = x[max(0, center - span) : center + span]
        levels.append(math.sqrt(sum(a * a for a in window) / len(window)))
        cycle = [0.0] * 256
        start = max(0, min(t - 2 * period, len(x) - 4 * period - 2))
        for k in range(4):
            for i in range(256):
                pos = start + (i / 256 + k) * period
                j = int(pos)
                if j + 1 >= len(x):
                    continue
                weight = 0.5 - 0.5 * math.cos(math.tau * (k + i / 256) / 4)
                cycle[i] += weight * (x[j] + (pos - j) * (x[j + 1] - x[j]))
        bins = fft(cycle)[1 : PARTIALS + 1]
        frames.append([v if (i + 1) * root < RATE * 0.48 else 0j for i, v in enumerate(bins)])
    anchor = frames[levels.index(max(levels))]
    # Keep the phases of the loudest cycle through the morph. Free-running
    # phases from independent windows would cancel between frames.
    coeffs = array.array("h")
    for frame in frames:
        norm = max(0.001, math.sqrt(sum(abs(v) ** 2 for v in frame)))
        for i, value in enumerate(frame):
            z = cmath.rect(0.86 * abs(value) / norm, cmath.phase(anchor[i]))
            coeffs.extend((round(z.real * 32767), round(-z.imag * 32767)))
    if sys.byteorder != "little":
        coeffs.byteswap()
    magnitude = [abs(z) for z in anchor]
    centroid = root * sum((i + 1) * v for i, v in enumerate(magnitude)) / max(0.001, sum(magnitude))
    levels = [round(v / max(levels), 5) for v in levels]
    return {
        **({"pitch_track": sorted(tracking)} if details else {}),
        "residual": dust,
        "root": round(root, 4),
        "confidence": round(confidence, 3),
        "duration": round(duration, 5),
        "attack": round(peak_i / RATE, 4),
        "centroid": round(centroid, 2),
        "levels": levels,
        "partials": base64.b64encode(coeffs.tobytes()).decode("ascii"),
        "pcm": base64.b64encode(raw).decode("ascii"),
    }


def summary(reference):
    if not reference:
        return None
    # Audio travels as a separate typed attachment. Do not put binary data into text.
    fields = ("root", "confidence", "duration", "attack", "centroid", "levels")
    result = {key: reference[key] for key in fields}
    for name in (
        "measurements",
        "analysis_span_seconds",
        "key",
        "tuning",
        "pitched",
        "spectral_peaks",
        "pitch_track",
        "features",
        "rate",
        "channels",
        "frames",
    ):
        if name in reference:
            result[name] = reference[name]
    if "residual" in reference:
        bands = reference["residual"]
        result.update(
            attack_noise_bands=bands[0],
            sustained_noise_bands=bands[8],
            transient_noise_peak=max(round(math.sqrt(sum(v * v for v in row)), 4) for row in bands[:4]),
        )
    return result


def synthesize_table(samples):
    coeffs = array.array("h")
    for frame in range(FRAMES):
        cycle = samples[256 * frame : 256 * (frame + 1)]
        bins = fft(cycle)[1 : PARTIALS + 1]
        norm = max(1e-6, math.sqrt(sum(abs(z) ** 2 for z in bins)))
        for z in bins:
            coeffs.extend((round(z.real * 28000 / norm), round(-z.imag * 28000 / norm)))
    if sys.byteorder != "little":
        coeffs.byteswap()
    return base64.b64encode(coeffs.tobytes()).decode("ascii")
