"""Native analysis and two-way listening, outside the audio callback."""

import array
import base64
import json
import struct

from analyze import analyze
from tuning import tune
from patch import Invalid, compile_patch

RATE = 48000


def encode(data):
    return base64.b64encode(data).decode("ascii")


def decode(data):
    return base64.b64decode(data, validate=True)


def text(label):
    return {"type": "text", "text": label, "text_elements": []}


def wav(samples, label, channels=1, rate=24000):
    if (
        len(samples) < rate * channels * 0.05
        or len(samples) > 60 * rate * channels * 2
        or len(samples) % (2 * channels)
    ):
        raise Invalid("Check the length of the recording.")
    header = struct.pack(
        "<4sI4s4sIHHIIHH4sI",
        b"RIFF",
        len(samples) + 36,
        b"WAVE",
        b"fmt ",
        16,
        1,
        channels,
        rate,
        rate * 2 * channels,
        2 * channels,
        16,
        b"data",
        len(samples),
    )
    return [text(label), {"type": "audio", "url": "data:audio/wav;base64," + encode(header + samples)}]


def stats(data, channels, off=-1):
    import _synthall as engine

    report = engine.inspect_audio(data, channels, off)
    report["padded_ms"] = max(0, 400 - (len(data) // (channels * 4)) / 48)
    return {k: [round(a, 2) for a in v] if isinstance(v, list) else round(v, 3) for k, v in report.items()}


def reference(data):
    """The archive uses native time and phase. Only pitch estimation uses a mono copy."""
    import _synthall as engine

    if data.get("full"):
        ch = int(data.get("channels", 1))
        raw = decode(data["full"])
        rate = int(data.get("rate", RATE))
    else:
        raw = decode(data["pcm"])
        if not 1200 <= len(raw) <= 384000:
            raise Invalid("Use an audio clip between 25 ms and 8 seconds.")
        mono = array.array("h", raw)
        ch = 1
        rate = 24000
        raw = array.array("f", (v / 32768 for v in mono)).tobytes()
    full, mono = engine.convert(raw, ch, rate)
    measures = stats(full, ch)
    if measures["peak_db"] < -75:
        raise Invalid("The reference is silent. Try a louder note.")
    # A hit can be almost entirely above 12 kHz or shorter than a pitch
    # analysis window. In that case use no invented harmonic information.
    try:
        ref = analyze(encode(mono), details=True)
    except ValueError:
        ref = dict(
            root=261.6256,
            confidence=0.0,
            duration=len(full) / (ch * 4 * RATE),
            attack=0,
            centroid=measures["centroid"],
            levels=[1.0] * 16,
            partials=encode(bytes(4096)),
            pitch_track=[],
            pcm=encode(mono),
        )
    if rate == 24000:
        raw, rate = full, RATE
    ref.update(
        full=encode(full),
        channels=ch,
        rate=rate,
        frames=len(full) // (ch * 4),
        spectrum=encode(engine.pack(raw, ch, rate)),
        measurements=measures,
    )
    peaks = engine.peaks(full, ch)
    ref["spectral_peaks"] = peaks[:16]
    tune(ref, peaks, data.get("hint", ""))
    # The pitch tracker trims near-silence. Keep that span distinct from
    # the file and the clock that drives the full spectral reconstruction.
    ref["analysis_span_seconds"] = ref["duration"]
    ref["duration"] = ref["frames"] / RATE
    if not ref["pitched"]:
        ref["confidence"] = min(ref["confidence"], 0.45)
    return ref


def hear(data, channels, title, metrics, *, focus=False):
    """Original level first. Translated copies are explicitly tagged as probes."""
    import _synthall as engine

    peak = metrics["peak_db"]
    if peak > 0:
        gain = -peak - 1
        media = wav(
            engine.scaled(data, channels, gain),
            title + f", {gain:.2f} dB to avoid PCM clipping",
            channels,
            RATE,
        )
    else:
        media = wav(engine.pcm16(data, channels), title + " at original gain", channels, RATE)
    if -80 < peak < -28:
        gain = min(24, -12 - peak)
        media.extend(
            wav(
                engine.scaled(data, channels, gain),
                title + f", quiet detail at +{gain:.2f} dB",
                channels,
                RATE,
            )
        )
    if focus and channels == 2 and metrics["side_db"] > -50:
        mid, side, left, right = engine.channels(data[: RATE * channels * 4 * 2], channels)
        for label, part in (("Mid", mid), ("Side", side)):
            media.extend(wav(part, title + ", " + label + " (same level)", 1, RATE))
        asymmetric = any(
            abs(ldB - rdB) > 3 and max(ldB, rdB) > -42
            for ldB, rdB in zip(metrics["left_bands_db"], metrics["right_bands_db"])
        )
        if (
            asymmetric
            or abs(metrics["right_minus_left_db"]) > 0.8
            or any(abs(x) > 1.6 for x in metrics["pan_db"])
        ):
            media.extend(wav(left, title + ", Left", 1, RATE))
            media.extend(wav(right, title + ", Right", 1, RATE))
    if focus:
        low, top, air = engine.extremes(data[: RATE * 4 * channels * 2], channels)
        bands = metrics["bands_db"]
        for section, level, label in (
            (low, max(bands[:2]), "22-160 Hz shifted up"),
            (top, bands[4], "5-12 kHz shifted down"),
            (air, bands[5], "12-20 kHz shifted down"),
        ):
            if section and level > -52:
                media.extend(
                    wav(section, title + ", isolated " + label + ". Timing probe only, level boosted.")
                )
    return media


def full_preview(
    patch,
    key,
    n,
    off,
    transport=None,
    velocity=100 / 127,
    wheel=0,
    *,
    events=None,
    block=64,
    experiment=False,
):
    import _synthall as engine

    transport = transport or {}
    bar = 4 * (transport.get("numerator") or 4) / (transport.get("denominator") or 4)
    return engine.listen(
        json.dumps(patch, separators=(",", ":"), allow_nan=False),
        key,
        n,
        off,
        velocity,
        transport.get("bpm") or 120,
        transport.get("quarterNotes") or 0,
        bar,
        wheel,
        events,
        transport.get("barStart", float("nan")),
        bool(transport.get("playing", True)) if events is not None else True,
        block,
        experiment,
    )


def comparison(ref, output, metrics):
    import _synthall as engine

    original = ref["measurements"]
    result = engine.difference(decode(ref["full"]), ref["channels"], output)
    delta = {
        k: round(metrics[k] - original[k], 3)
        for k in (
            "peak_db",
            "active_db",
            "side_db",
            "peak_ms",
            "crest_db",
            "lr_correlation",
            "right_minus_left_db",
        )
    }
    for key in ("lufs", "dbtp"):
        if key in original:
            delta[key] = round(metrics[key] - original[key], 3)
    delta["bands_db"] = [round(a - b, 2) for a, b in zip(metrics["bands_db"], original["bands_db"])]
    return {**{k: round(v, 6) for k, v in result.items()}, "delta": delta}


def matched_source(ref, voices=8, hit_mode=False):
    """Neutral gains exactly sum five complementary, independently pitched paths."""
    voices = max(1, min(int(voices), 128))
    bands = ref.get("measurements", {}).get("bands_db", [0.0] * 6)
    knobs = [
        ("weight", "Weight", max(bands[:2])),
        ("body", "Body", bands[2]),
        ("edge", "Bite", max(bands[3:5])),
        ("air", "Air", bands[5]),
    ]
    code = [f"performance({voices}, velocity=1)", "hit = knob('Strike',.5)"]
    missing = 0
    fallback = [
        "grit = knob('Drive',0)",
        "fall = knob('Bend Down',0)",
        "soft = knob('Swell',0)",
        "pan = knob('Pan',.5)",
    ]
    for var, label, level in knobs:
        if level > -50:
            code.append(f"{var} = knob('{label}',.5)")
        else:
            code.extend([f"{var} = .5", fallback[missing]])
            missing += 1
    code.extend(
        [
            "hold = slider('Sustain',0)",
            "tail = slider('Release',.19)",
            f"tune = knob('Tune',{0.5 - ref.get('tuning', 0) / 200:.6f})",
        ]
    )
    hz = "detune(freq,(tune-.5)*200)"
    if missing > 1:
        hz = f"({hz})*(1+fall*2*decay(.027))"
    code.append("pitch = " + hz)
    if hit_mode:
        code.append("minimum_gate(duration*min(1,tail*6)*(1-hold))")
    code.append("ring = hold")
    code.append("expression = vel - 100/127")
    for side, var in enumerate(["x", "y"]):
        code.extend(
            [
                f"base{side} = weight*band(pitch,0,{side},hold=ring) + body*band(pitch,1,{side},hold=ring)",
                f"top{side} = edge*band(pitch,2,{side},hold=ring) + air*band(pitch,3,{side},hold=ring)",
                f"{var} = 2*(hit*(1+.45*expression)*band(pitch,4,{side}) + base{side} + top{side}*(1+.28*expression+.38*wheel+.22*pressure))",
            ]
        )
    if missing == 4:
        code.extend(["x = x*min(1,2-2*pan)", "y = y*min(1,2*pan)"])
    attack = "soft**2*.11" if missing > 2 else "0"
    code.extend(
        [
            "dry(x,y)",
            f"output(x,y,attack={attack},decay=.01,sustain=1,release=.006+tail**3*9,gain=1)",
            "drive(min(1,grit+wheel*.34),.45)" if missing else "drive(wheel*.35,.45)",
        ]
    )
    return "\n".join(code)


def match(
    ref,
    name="Captured Hit",
    about="Strike shapes the attack. Sustain holds the tone.",
    tags=None,
    voices=8,
    hit_mode=False,
):
    return compile_patch(
        matched_source(ref, voices, hit_mode), name, about, [ref], tags or ["Hit", "Spectral"]
    )


def render_key(patch):
    return int(patch.get("rootKey", 60))


def audit_render(patch, transport=None, *, key=None):
    if key is None:
        key = render_key(patch)
    off = int(1.25 * RATE)
    frames = off + int(RATE * 1.45)
    note = full_preview(patch, key, frames, off, transport, velocity=0.86)
    return note, stats(note, 2, off)


def paired(ref_a, ch_a, ref_b, ch_b, label_a="A Original", label_b="B Instrument"):
    """Perceptual A/B with independent original levels in the report."""
    import _synthall as engine

    a, b = stats(ref_a, ch_a), stats(ref_b, ch_b)

    def level(report):
        return report["lufs"] if report["lufs"] > -70 else report["active_db"]

    common = min(-18.0, level(a) - a["dbtp"] - 1.5, level(b) - b["dbtp"] - 1.5, level(a) + 16, level(b) + 16)
    pair = []
    for raw, ch, m, title in ((ref_a, ch_a, a, label_a), (ref_b, ch_b, b, label_b)):
        gain = max(-70, min(16, common - level(m)))
        pcm = engine.scaled(raw, ch, gain)
        pair.extend(wav(pcm, f"{title}, listening gain {gain:+.2f} dB", ch, RATE))
    return pair, {
        "target_lufs": round(common, 3),
        "original_lufs": [a["lufs"], b["lufs"]],
        "peak_dbtp": [a["dbtp"], b["dbtp"]],
        "lufs_difference": round(b["lufs"] - a["lufs"], 3),
    }
