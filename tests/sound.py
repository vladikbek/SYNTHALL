"""Exercise the release worker with analytic signals. No recordings, login or DAW."""

import array
import base64
import copy
import json
import math
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from offline import BUILD, HOST, VST, ROOT, request

sys.path.insert(0, str(ROOT / "python"))
from patch import compile_patch, Invalid  # noqa: E402
from lab import Lab  # noqa: E402
from listening import match  # noqa: E402
from session import Session  # noqa: E402
from tuning import hints  # noqa: E402

SR = 48000
F = 440 * 2 ** ((53 - 69) / 12)


def reference(seconds=0.67, rate=SR, frequency=F):
    data = array.array("f")
    for i in range(round(seconds * rate)):
        t = i / rate
        amp = math.exp(-t * 4)
        attack = math.sin(t * math.tau * 6100) * math.exp(-t * 180)
        fundamental = 0.5 * math.sin(math.tau * t * frequency)
        partial = 0.12 * math.sin(math.tau * t * frequency * 3)
        side = 0.10 * math.sin(math.tau * t * frequency * 2 + 0.41)
        air = 0.02 * math.sin(math.tau * t * 15378)
        center = amp * (fundamental + partial + air) + 0.13 * attack
        data.extend([center + side * amp, center - side * amp])
    return dict(full=base64.b64encode(data.tobytes()).decode(), channels=2, rate=rate)


def signal(raw):
    return array.array("f", base64.b64decode(raw))


def listen(patch, n=24000, **options):
    reply = request("listen", patch=patch, frames=n, **options)
    if "error" in reply:
        raise AssertionError(reply["error"])
    return signal(reply["full"])


def rms(x):
    return math.sqrt(sum(a * a for a in x) / max(1, len(x)))


def frequency(x):
    # Locate the dominant spectral line independently of the plug-in's
    # periodicity estimate. High partials create extra zero crossings.
    from analyze import fft

    mono = x[::2]
    n = 32768
    win = [0.5 - 0.5 * math.cos(i * math.tau / len(mono)) for i in range(len(mono))]
    z = fft([v * w for v, w in zip(mono, win)] + [0.0] * (n - len(mono)))[: n // 2]
    i = max(range(1, len(z) - 1), key=lambda j: abs(z[j]))
    a, b, c = (math.log(max(abs(z[k]), 1.0e-12)) for k in (i - 1, i, i + 1))
    return SR * (i + 0.5 * (a - c) / (a + c - 2 * b)) / n


def bin_gain(x, hz):
    k = math.tau * hz / SR
    return math.hypot(
        sum(a * math.cos(k * i) for i, a in enumerate(x)), sum(a * math.sin(k * i) for i, a in enumerate(x))
    )


def change(patch, **controls):
    result = copy.deepcopy(patch)
    for name, value in controls.items():
        slot = next(i for i, c in enumerate(patch["controls"]) if c["name"] == name)
        result["values"][slot] = value
    return result


BASIC = """a=knob('Drive',.82)
b=knob('Level',.4)
c=knob('Pitch',.8)
tail=slider('Release',.2)
x=tanh(sine(11375*c)*a*9)*b
output(x,attack=.001,sustain=1,release=tail,gain=.4)"""


class Sound(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.audio = reference()
        cls.ref = request("analyze", **cls.audio)["reference"]
        cls.patch = match(cls.ref)

    def test_reconstruction(self):
        p = self.patch
        self.assertEqual(p["rootKey"], 53)
        self.assertEqual(len(p["controls"]), 8)
        self.assertFalse(any(n[0] in ("sample", "sample_at") for n in p["nodes"]))
        self.assertFalse({"full", "pcm", "hint"}.intersection(p["sources"][0]))
        self.assertIn("spectrum", p["sources"][0])
        x = signal(self.audio["full"])
        y = listen(p, len(x) // 2)
        self.assertLess(rms([a - b for a, b in zip(x, y)]) / rms(x), 0.0005)
        for c in (0, 1):
            self.assertAlmostEqual(rms(x[c::2]), rms(y[c::2]), places=4)
        meters = request("listen", patch=p, frames=len(x) // 2)["measurements"]
        self.assertLess(meters["side_db"], -8)
        self.assertGreater(meters["side_db"], -22)
        self.assertGreater(meters["bands_db"][-1], -34)

    def test_root_time_and_expression(self):
        p = self.patch
        base = listen(p, SR)
        # The amplitude clock cannot run twice as fast one octave up.
        for key in [41, 48, 53, 60, 65]:
            played = listen(p, SR, key=key)
            part = played[SR // 4 : SR]
            hz = frequency(part)
            self.assertLess(abs(1200 * math.log2(hz / (440 * 2 ** ((key - 69) / 12)))), 7)
            self.assertGreater(rms(played[51000:58000]), 0.004)
            self.assertLess(rms(played[68000:]), 1e-7)
        soft = listen(p, SR, velocity=0.22)
        hard = listen(p, SR, velocity=1.0)
        self.assertLess(rms(soft), rms(base) * 0.5)
        self.assertNotEqual(hard, base)
        self.assertNotEqual(listen(p, SR, wheel=1), base)
        for trial in (soft, hard):
            self.assertLess(abs(frequency(trial[12000:41000]) - F), 1)

    def test_release_does_not_retrigger(self):
        # Add a completely different second hit. On key-up the first
        # oscillators must decay without starting that hit.
        a = signal(self.audio["full"])
        for i in range(22000, len(a) // 2):
            a[2 * i] = a[2 * i + 1] = 0.5 * math.sin(math.tau * 3890 * i / SR)
        ref = request("analyze", full=base64.b64encode(a).decode(), channels=2)["reference"]
        p = change(match(ref), Release=0.68)
        short = listen(p, SR, off=4700)
        long = listen(p, SR, off=34000)
        self.assertGreater(rms(short[26000:36000]), 0.001)
        self.assertLess(bin_gain(short[47000:56000:2], 3890), 0.01 * bin_gain(long[47000:56000:2], 3890))
        sustained = listen(change(p, Sustain=1.0, Release=0.28), 3 * SR, off=2 * SR)
        self.assertGreater(rms(sustained[130000:180000]), 0.001)
        self.assertLess(rms(sustained[-8000:]), 1e-6)
        self.assertLess(rms(listen(p, 2 * SR, off=SR)[-18000:]), 1e-6)

    def test_instrument_survives_new_process(self):
        with tempfile.TemporaryDirectory(dir=BUILD) as root:
            path = Path(root)
            file = path / "model.synthall"
            file.write_text(json.dumps(self.patch))
            first = path / "a"
            second = path / "b"
            state = path / "saved.bin"
            subprocess.run([HOST, VST, "render", file, first, state], check=True)
            subprocess.run([HOST, VST, "render", state, second], check=True)
            self.assertEqual(first.read_bytes(), second.read_bytes())

    def test_archive_and_scope_validation(self):
        p = copy.deepcopy(self.patch)
        ref = p["sources"][0]
        ref["spectrum"] = ref["spectrum"][:80]
        self.assertIn("error", request("listen", patch=p))
        p = copy.deepcopy(self.patch)
        p["sources"][0]["tuning"] = 4000
        self.assertIn("error", request("listen", patch=p))
        p = copy.deepcopy(self.patch)
        next(n for n in p["nodes"] if n[0] == "spectrum")[2] = p["out"][0]
        self.assertIn("error", request("listen", patch=p))
        p = copy.deepcopy(self.patch)
        p["minimum"] = len(p["nodes"]) + 1
        self.assertIn("error", request("listen", patch=p))
        p = copy.deepcopy(self.patch)
        p["oversampling"] = 3
        self.assertIn("error", request("listen", patch=p))

    def test_meter(self):
        data = array.array("f")
        for i in range(SR):
            x = 0.1 * math.sin(math.tau * i / 48)
            data.extend((x, -x))
        m = request("analyze", full=base64.b64encode(data).decode(), channels=2)["reference"]["measurements"]
        self.assertAlmostEqual(m["lufs"], -20, delta=0.03)
        self.assertAlmostEqual(m["dbtp"], -20, delta=0.03)
        self.assertAlmostEqual(m["lr_correlation"], -1, places=3)
        self.assertAlmostEqual(abs(m["phase_deg"][3]), 180, delta=0.01)
        self.assertGreater(m["coherence"][3], 0.99)
        self.assertLess(m["mid_db"], -90)

    def test_custom_audio_programming(self):
        source = """def curve(i,k,v,t):
    return (1+v*.16*i)*exp(-t*i)/i
def waveshape(p):
    return tanh(2*p-1)
s=material(curve,11)
level=knob('Level',.6)
edge=knob('Velocity',.5)
motion=knob('Rate',.43)
release=slider('Release',.3)
clock=phase(2+motion*5)
amount=latch(noise(),clock)
age=integrate(1,clock)
x=modes(freq,vel*edge,s)
x=x*(1+amount*exp(-age*12)*.2)
output(lookup(.5+x*.5,waveshape)*level,release=release)"""
        patch = compile_patch(source, "Dynamic")
        self.assertGreater(rms(listen(patch)), 0.001)
        self.assertIn("report", request("audit", patch=patch))
        patch["materials"] = ["invalid"]
        self.assertIn("error", request("listen", patch=patch))

    def test_oversampling(self):
        def gain(factor):
            p = compile_patch("oversample(" + str(factor) + ")\n" + BASIC, "Fold")
            x = listen(p, 36000)[9600:67200:2]
            return bin_gain(x, 20700) / bin_gain(x, 9100)

        base = gain(1)
        self.assertGreater(base, 0.12)
        self.assertLess(gain(2), base * 0.004)
        self.assertLess(gain(4), base * 0.004)

    def test_response(self):
        kernel = """
def ir(t,c):
    return 1 if t<.00001 else (.7 if abs(t-.0125)<.000009 else 0)
convolve(1,ir,.04)
"""
        dry = listen(compile_patch(BASIC, "Clean"))[::2]
        patch = compile_patch(BASIC + kernel, "Colored")
        wet = listen(patch)[::2]
        ratio = 1 / math.sqrt(1 + 0.7**2)
        self.assertLess(
            max(
                abs(wet[i] - ratio * (dry[i] + (0.7 * dry[i - 600] if i >= 600 else 0)))
                for i in range(len(dry))
            ),
            0.00005,
        )
        patch.pop("impulse")
        self.assertIn("error", request("listen", patch=patch))

    def test_sample_only_when_requested(self):
        p = compile_patch(
            BASIC.replace("sine(11375*c)", "sample_at(t*c,side=0)"), "Grains", reference=self.ref
        )
        self.assertEqual(p["sources"][0]["channels"], 2)
        self.assertNotIn("spectrum", p["sources"][0])
        self.assertGreater(rms(listen(p)), 0.01)

    def test_lab_scope_and_receipts(self):
        lab = Lab(self.patch, [self.ref], {})
        notes = lab.run("x=[sin(tau*i/32) for i in range(256)]\nplot(spectrum(x,128))\nprint(rms(x))")
        self.assertTrue(any(x["type"] == "inputImage" for x in notes))
        for code in ("open('no')", "import sys", "x=().__class__", "x=[2]*1000000", "while True: pass"):
            with self.assertRaises((ValueError, TypeError, KeyError, Invalid)):
                lab.run(code)
        chat = Session({"clientId": "a"}, lambda *args, **kw: None)
        chat.receipt("unrelated")
        chat.receipt("a")
        chat.receipt("a")
        self.assertEqual(chat.received, ["a"])
        self.assertEqual(hints("Note A#2")[0], 10)


if __name__ == "__main__":
    unittest.main(verbosity=2)
