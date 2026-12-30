"""Offline contract tests for the shipped helper, compiler and VST3."""

import base64
import copy
import json
import math
import os
from pathlib import Path
import statistics
import struct
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
BUILD = Path(os.environ.get("BUILD_DIR", str(ROOT / "build"))).resolve()
VST = BUILD / "dist/SYNTHALL.vst3"
WORKER = VST / "Contents/Helpers/synthall-worker"
HOST = BUILD / "synthall-host"
sys.path.insert(0, str(ROOT / "python"))
from patch import compile_patch, Invalid  # noqa: E402
from worker import check_controls, preserve_slots  # noqa: E402
from analyze import analyze  # noqa: E402

BASIC = """tone=knob("Tone",.45)
edge=knob("Edge",.4)
tail=slider("Release",.38)
room=knob("Room",.18)
x=mix(tri(freq),saw(freq),edge)
output(lp(x,300+9000*tone**2), release=.03+tail**2*2)
reverb(room)
"""


def request(task, **args):
    proc = subprocess.run(
        [WORKER],
        input=json.dumps(dict(task=task, **args)).encode(),
        capture_output=True,
        timeout=75,
        check=True,
    )
    return json.loads(proc.stdout)


def tone(hz=220, seconds=0.62):
    raw = b"".join(
        struct.pack("<h", int(22500 * math.sin(i * math.tau * hz / 24000) * math.exp(-i / 13400)))
        for i in range(int(seconds * 24000))
    )
    return base64.b64encode(raw).decode()


def bank():
    for path in sorted((ROOT / "tests" / "fixtures").glob("*.py")):
        title, about, tags, source = path.read_text().split("\n", 3)
        yield compile_patch(source.strip(), title[2:], about[2:], tags=tags[2:].split(", "))


class Offline(unittest.TestCase):
    def test_legacy_patches(self):
        sounds = list(bank())
        self.assertEqual(len(sounds), 8)
        for p in sounds:
            with self.subTest(name=p["name"]):
                check_controls(p)
                self.assertGreaterEqual(len(p["tags"]), 3)
                r = request("audit", patch=p)
                self.assertIn("report", r, r)
                self.assertLess(r["report"]["limited"], 0.035)
                self.assertGreater(r["report"]["rms_db"], -60)
                self.assertGreater(r["report"]["mono_loss_db"], -16)

    def test_rejected_source(self):
        for statement in [
            "import pathlib",
            "open('output')",
            "x=().__class__",
            "while 1: pass",
            "for k in range(999999): pass",
            "exec('pass')",
            "x=1e999",
            "x=10**1000000",
            "def f(x): return f(x)\nf(1)",
            "tap(33, .1)",
            "history(128)",
            "tap(freq, .1)",
            "resynth(freq,0)",
            "p=knob('Name',10)",
            "x=[v for v in range(5)]",
        ]:
            with self.subTest(statement=statement):
                with self.assertRaises(Invalid):
                    compile_patch(statement + "\n" + BASIC, "Rejected")
        with self.assertRaises(Invalid):
            compile_patch("x=knob('Ghost',.5)\n" + BASIC, "Unconnected")
        # Conditional or intentionally silent auditions are observations.
        # The graph itself still has to pass all structural validation.
        silent = request("compile", source=BASIC.replace("output(lp", "output(0*lp"))
        self.assertTrue(silent["observations"])
        self.assertIn("patch", silent)

    def test_graphs_are_data(self):
        patch = compile_patch(BASIC, "Basic")
        expected = request("preview", patch=patch)
        self.assertIn("pcm", expected, expected)
        # A stored source string cannot run code. Only the validated graph is read.
        altered = {**patch, "source": "raise RuntimeError('do not run')"}
        self.assertEqual(request("preview", patch=altered), expected)
        for key, bad in [
            ("nodes", [["add", 12, 1]]),
            ("nodes", [["invalid"]]),
            ("out", [999] * 7),
            ("boundary", -2),
            ("performance", [129, 0, 1, 2, 3]),
            ("master", "0.2"),
            ("fx", [["delay", -1, 0, 1]]),
            ("controls", [None] * 8),
            ("version", 2),
            ("tables", ["bad"]),
            ("tags", [3]),
            ("direct", [0, 100000]),
        ]:
            with self.subTest(field=key):
                self.assertIn("error", request("preview", patch={**patch, key: bad}))
        wrong = copy.deepcopy(patch)
        wrong["nodes"][0] = ["history", 0]
        self.assertIn("error", request("preview", patch=wrong))
        wrong = copy.deepcopy(patch)
        wrong["nodes"][-1] = ["send", 0, 1]
        self.assertIn("error", request("preview", patch=wrong))

    def test_automation_slots(self):
        p = compile_patch(BASIC, "Initial")
        lines = BASIC.splitlines()
        lines[1], lines[3] = lines[3], lines[1]
        q = compile_patch("\n".join(lines), "Edited")
        preserve_slots(q, p)
        self.assertEqual(q["controls"], p["controls"])
        self.assertEqual(q["values"], p["values"])
        self.assertEqual(request("preview", patch=p), request("preview", patch=q))

    def test_resynthesis(self):
        errors = []
        for f in (43.65, 82.4, 220, 440, 880, 1174.66):
            hz = analyze(tone(f))["root"]
            errors.append(abs(1200 * math.log2(f / hz)))
        self.assertLess(max(errors), 8)
        self.assertLess(statistics.median(errors), 1)
        r = request("analyze", pcm=tone())
        self.assertIn("reference", r, r)
        ref = r["reference"]
        self.assertEqual(len(ref["levels"]), 16)
        self.assertEqual(len(ref["residual"]), 16)
        self.assertEqual(len(base64.b64decode(ref["partials"])), 16 * 64 * 4)
        local = request("resynthesize", reference=ref)
        self.assertIn("patch", local, local)
        self.assertNotIn("pcm", local["patch"]["sources"][0])
        self.assertIn("pcm", request("preview", patch=local["patch"]))
        p = compile_patch(
            BASIC.replace("tri(freq)", "residual(t/duration) + partial(1,t/duration)*sine(freq)"),
            "Partial",
            reference=[ref],
        )
        self.assertIn("pcm", request("preview", patch=p))
        self.assertIn("error", request("analyze", pcm=base64.b64encode(bytes(49000)).decode()))

    def test_hybrid_recall(self):
        a, b = analyze(tone()), analyze(tone(330))
        source = BASIC.replace("tri(freq)", "resynth(freq, .25, 0)").replace("saw(freq)", "sample(freq,1)")
        patch = compile_patch(source, "Hybrid", reference=[a, b])
        self.assertNotIn("pcm", patch["sources"][0])
        self.assertEqual(patch["sources"][1]["pcm"], b["pcm"])
        with tempfile.TemporaryDirectory(dir=BUILD) as directory:
            path = Path(directory)
            f = path / "sample.synthall"
            state = path / "project.bin"
            f.write_text(json.dumps(patch))
            subprocess.run([HOST, VST, "render", f, path / "a", state], check=True)
            subprocess.run([HOST, VST, "render", state, path / "b"], check=True)
            self.assertEqual((path / "a").read_bytes(), (path / "b").read_bytes())

    def test_large_graph_and_tables(self):
        layers = "x=0\nfor i in range(1,601):\n    x+=sine(detune(freq,i*.023),i*.017)*decay(.15+i*.004)*(.01+edge*.02)\n"
        p = compile_patch(BASIC.replace("x=mix(tri(freq),saw(freq),edge)\n", layers), "Dense")
        self.assertGreater(len(p["nodes"]), 4096)
        self.assertEqual(sum(n[0] == "sine" for n in p["nodes"]), 600)
        self.assertIn("pcm", request("preview", patch=p))
        tables = "\n".join(f"def w{i}(p,m): return sin(tau*p + {i}*m*.1)" for i in range(8))
        mix = "+".join(f"wavetable(freq,edge,w{i})" for i in range(8))
        p = compile_patch(
            tables + "\n" + BASIC.replace("mix(tri(freq),saw(freq),edge)", f"({mix})/8"), "Many"
        )
        self.assertEqual(len(p["tables"]), 8)
        self.assertIn("pcm", request("preview", patch=p))

    def test_feedback_and_stereo(self):
        layer = "tapped=tap(0, 1/freq)\nsend(0,tanh(x*.2 + tapped*.6))\nx=x*.4+tapped\n"
        p = compile_patch(
            BASIC.replace("output(", layer + "dry(x)\noutput(")
            + "s=history(0)\nremember(0, left*.4)\nstereo(left,right+s*.1)",
            "Feedback",
        )
        self.assertIn("report", request("audit", patch=p))
        # Near-complete cancellation must be caught before a patch reaches a host.
        cancelled = compile_patch(
            BASIC.replace("output(lp(x,300+9000*tone**2),", "x=lp(x,300+9000*tone**2)\noutput(x,-x,").replace(
                "reverb(room)", "width(1+room)"
            ),
            "Side Only",
        )
        self.assertIn("left and right cancel in mono", request("audit", patch=cancelled)["observations"])

    def test_gain_and_dead_controls(self):
        for replacement in ("x*0", "x*9000"):
            p = compile_patch(BASIC.replace("lp(x,", f"lp({replacement},"), "Overload")
            self.assertTrue(request("audit", patch=p)["observations"])
        ghost = compile_patch(BASIC.replace("reverb(room)", "reverb(room*0)"), "Hidden Control")
        self.assertIn("Room", " ".join(request("audit", patch=ghost)["observations"]))


if __name__ == "__main__":
    unittest.main(verbosity=2)
