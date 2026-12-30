"""Offline probes for conversations, tool capabilities and sample timing."""

import array
import base64
import json
import math
import unittest
import zlib
from unittest.mock import patch

from offline import request, ROOT
from context import Context, audio_milliseconds, reference_identity
from listening import wav
from provider import Server, LONG_CONTEXT, OMIT_MEDIA
from worker import listening_context, receive, sources_for
from session import Session
from lab import Lab
from patch import Invalid, compile_patch
from sound import reference

BUS = """performance(8)
level=knob("Level",.45)
release=slider("Release",.25)
tone=knob("Tone",.44)
width=knob("Width",.53)
a=level*sine(freq)*(1+.2*touch)
output(a,a*.95,release=.01+release*.36,sustain=1)
u=tap(0,.015)
v=tap(1,.011)
send(0,left+.3*v)
send(1,right+.23*u)
wet=width*(.7+.2*sync(.4))
stereo(left*(.4+tone)+wet*u,right*(.6+wheel)+wet*v)"""

TIMELINE = """i=note(54,.001,.12,.5)
point("pedal",.07,1)
point("touch",.082,1,i)
point(2,.101,1)
point(3,.151,.03)
point("wheel",.182,.82)
note(61,.16,.09,.76)
point("pedal",.31,0)
"""


def lab(code, source=BUS, **kwargs):
    result = request("experiment", source=source, code=code, **kwargs)
    if "items" not in result:
        raise AssertionError(result)
    return result["items"]


def clips(items):
    return [
        array.array("h", base64.b64decode(x["audioUrl"].split(",")[1])[44:])
        for x in items
        if x["type"] == "inputAudio"
    ]


class Design(unittest.TestCase):
    def test_prototype_is_private(self):
        prototype = """def split(p):
    return sine(p),sine(p*1.01)
l,r=split(freq)
output(l,r)"""
        replies = lab(
            "x=render()\nlisten(x)\nprint(meter(x)['spectral_peaks'][0],audit()['quiet_macros'])", prototype
        )
        self.assertTrue(clips(replies))
        with self.assertRaises(Invalid):
            compile_patch(prototype, "Unfinished")
        program = compile_patch(prototype, "Unfinished", experiment=True)
        self.assertIn("error", request("listen", patch=program))
        self.assertIn("error", request("audit", patch=program))
        scratch = Lab({}, [], {})
        with self.assertRaises(Invalid):
            scratch.run("", prototype.replace("sine", "invalid"))
        scratch.run("""edit("invalid(p),invalid", "sine(p),sine")""", "retry()")
        self.assertEqual(scratch.resolve("take(2)"), prototype)

    def test_short_trials_share_storage_and_repeated_lines_can_be_edited(self):
        source = "x=sine(freq)\nx=x*.5\nx=x*.5\noutput(x)"
        code = """lines(2,3)
edit_lines(3,3,"x=x*.7")
for k in range(36,60):
    a=render(key=k,seconds=.05,gate=.04)
print(len(a))"""
        items = lab(code, source)
        self.assertTrue(any("3 x=x*.5" in item["text"] for item in items))
        self.assertEqual(items[-1]["text"], "2400")

    def test_analysis_buffers_are_shared(self):
        ref = request("analyze", **reference(0.18))["reference"]
        code = """data=ref()
for j in range(20):
    a = spectrum(ref(), 1024, j*.001, "left")
for i,name in [(1,"Low"),(2,"High")]:
    store(name+str(i), [1.0,0.5,0.0])
print(len(data),meter(data)["duration"])"""
        items = lab(code, "", sources=[ref])
        self.assertIn("8640 0.18", [i["text"] for i in items])

    def test_guide_matches_the_language(self):
        from brief import INSTRUCTIONS
        from patch import ARGUMENTS

        static = (ROOT / "docs/designer.md").read_text().strip()
        self.assertTrue(INSTRUCTIONS.startswith(static))
        for name in ARGUMENTS:
            self.assertIn("\n" + name + "(", INSTRUCTIONS)
        for word in ("piano", "guitar", "choir", "preset bank"):
            self.assertNotIn(word, INSTRUCTIONS.lower())

    def test_baked_measurements_and_edits(self):
        draft = compile_patch(BUS, "Signal")
        draft["values"][3] = 0.18
        pad = Lab(draft, [], {})
        pad.run("store('shape',[i**2/100 for i in range(11)])")
        code = "curve=measured('shape')\n" + BUS.replace("level*sine", "lookup(level,curve)*sine")
        pad.run("edit('.015','.017')", code)
        program = pad.resolve("take(2)")
        self.assertNotIn("measured", program)
        self.assertIn(".017", program)
        patch = compile_patch(program, "Saved")
        self.assertEqual(len(patch["curves"]), 1)
        self.assertIn("full", request("listen", patch=patch))
        pad.run("edit('.015','.02')", "current()")
        self.assertAlmostEqual(pad.draft["values"][3], 0.18)
        with self.assertRaises(Invalid):
            pad.run("edit('a','b')")
        with self.assertRaises(Invalid):
            pad.resolve("bad = measured('missing')")

    def test_measurements_in_a_numeric_function(self):
        body = """points=[1,.75,.1,.01]
def f(i,k,v,t):
    return v*lookup((i-1)/7,points)*exp(-t)
bank=material(f,8)
gain=0
for i in range(4):
    if i != 1:
        gain+=points[i]
"""
        program = body + BUS.replace("level*sine(freq)", "gain*level*modes(freq,vel,bank)")
        built = compile_patch(program, "Material")
        self.assertTrue(built["materials"])
        self.assertTrue(clips(lab("listen(render())", program)))
        for bad in ("[1,[2]]", "[freq, 1]", "[1,2][3]", "[1,2][t]"):
            with self.assertRaises(Invalid):
                compile_patch("x=" + bad + "\n" + BUS, "Bad")

    def test_irregular_axes_and_high_partial(self):
        from sound import bin_gain, listen, rms

        body = """def f(i,k,v,t):
    return (1 if i==301 else 0)*(.5 if k>=60 else .1)*v*clip(1-abs(t-.07)/.02,0,1)
bank=material(f,1024,keys=[23,45,60,82,100],forces=[0,.17,.51,.81,1],times=[0,.02,.05,.07,.09,.22])
"""
        program = body + BUS.replace("sine(freq)", "modes(50,vel,bank)")
        p = compile_patch(program, "Irregular")
        p["dry"] = 1
        x = listen(p, 16000, key=60, velocity=0.81)
        self.assertLess(rms(x[0:4600]), 1e-6)
        self.assertGreater(rms(x[5760:7680]), 0.01)
        self.assertLess(rms(x[11200:]), 1e-6)
        self.assertGreater(bin_gain(x[::2], 15050), 100 * bin_gain(x[::2], 14900))
        self.assertGreater(rms(x), 4 * rms(listen(p, 16000, key=45, velocity=0.81)))
        self.assertGreater(rms(x), 2 * rms(listen(p, 16000, key=60, velocity=0.51)))
        for bad in ("[0,.1,.1]", "[0,1,.8]", "[-.4,.8]", "[0,1.01]"):
            with self.assertRaises(Invalid):
                compile_patch(program.replace("[0,.17,.51,.81,1]", bad), "Bad")
        stored = base64.b64decode(p["materials"][0])
        for damaged in (
            stored[:-1],
            stored[:20] + bytes(4) + stored[24:],
            stored[:36] + stored[32:36] + stored[40:],
        ):
            self.assertIn(
                "error", request("listen", patch=dict(p, materials=[base64.b64encode(damaged).decode()]))
            )

    def test_live_spectral_clock(self):
        from sound import listen, rms, frequency

        program = """v=knob('Rate',.25)
gain=knob('Gain',.64)
tail=slider('Release',.2)
balance=knob('Balance',.5)
def envelope(i,k,v,t):
    return .38*exp(-10*t)
bank=material(envelope,1,decay=.5+2*v,times=[0,.012,.04,.08,.16,.32,.64,1])
x=modes(freq,vel,bank)
y=modes(freq,vel,bank,time=.02)
output(x*gain,y*balance,sustain=1,release=tail)
"""
        p = compile_patch(program, "Time")
        a = listen(p, 24000, key=69)
        p["values"][0] = 0.92
        b = listen(p, 24000, key=69)
        self.assertGreater(rms(b[22000:34000:2]), 3 * rms(a[22000:34000:2]))
        self.assertEqual(a[1::2], b[1::2])
        self.assertAlmostEqual(frequency(a[:32000]), 440, delta=1)
        self.assertAlmostEqual(frequency(b[:32000]), 440, delta=1)
        next(n for n in p["nodes"] if n[0] == "timed_modes")[4] = 65535
        self.assertIn("error", request("listen", patch=p))

    def test_one_bank_can_use_spare_storage(self):
        # 540672 points in one series used to fail a per-bank point cap.
        times = [i / 100 for i in range(132)]
        definition = f"""def strength_at(i,k,v,t):
    return .3*v if i==1 else 0
b=material(strength_at,512,keys=[40,72],forces=[0,.25,.75,1],times={times})
"""
        source = definition + BUS.replace("sine(freq)", "modes(freq,vel,b)")
        p = compile_patch(source, "Shared space")
        self.assertGreater(len(base64.b64decode(p["materials"][0])), 524288)
        self.assertIn("full", request("listen", patch=p, frames=12000))
        p["materials"] *= 16
        self.assertIn("error", request("listen", patch=p, frames=12000))

    def test_accounting_and_compaction(self):
        c = Context()
        first = dict(inputTokens=3000, cachedInputTokens=2000, outputTokens=350, totalTokens=3350)
        usage = dict(total=first, last=first, modelContextWindow=828400)
        self.assertEqual(c.usage(usage)["uncached"], 1000)
        self.assertIsNone(c.usage(usage))
        update = dict(inputTokens=6800, cachedInputTokens=4999, outputTokens=430, totalTokens=7230)
        u = c.usage(dict(total=update, last=dict(totalTokens=3880)))
        self.assertEqual((u["input"], u["uncached"], u["output"], u["occupied"]), (3800, 801, 80, 3880))
        self.assertEqual(c.usage(usage)["output"], 350)
        media = wav(bytes(96000), "Test", 2, 48000)
        c.media(media)
        self.assertEqual(c.audio_ms, 500)
        self.assertIsNone(audio_milliseconds("data:audio/wav;base64,hello"))
        c.references = reference_identity([{"full": "A"}])
        self.assertNotEqual(c.references, reference_identity([{"full": "B"}]))
        self.assertTrue(c.compact("event1"))
        self.assertFalse(c.compact("event1"))
        self.assertEqual(c.references, ())
        self.assertEqual(c.receipt()["compactions"], 1)
        self.assertEqual(c.sent, 0)

    def test_stable_prefix_and_isolation(self):
        session = Session({}, lambda *a, **kw: None)
        session.lab = Lab({}, [], {})
        s = Server(session)
        s.omit_echo = True
        called = []

        def rpc(method, params, **_):
            if method == "model/list":
                return {
                    "data": [
                        {
                            "model": "gpt-6.3-astra",
                            "inputModalities": ["audio", "text"],
                            "supportedReasoningEfforts": [{"reasoningEffort": "medium"}],
                        }
                    ]
                }
            if method == "thread/start":
                called.append(params)
                return {"thread": {"id": "stub", "ephemeral": True}}
            if method == "mcpServerStatus/list":
                return {"data": []}
            self.fail(method)

        s.rpc = rpc
        from brief import INSTRUCTIONS

        for _ in range(3):
            s.start(INSTRUCTIONS, {"audio"})
        self.assertEqual(len(called), 1)
        key = called[0]
        self.assertTrue(key["isolatedDynamicTools"] and key["ephemeral"])
        self.assertTrue(key["config"]["features." + OMIT_MEDIA])
        self.assertEqual(key["config"]["model_context_window"], LONG_CONTEXT)
        self.assertEqual(key["config"]["web_search"], "disabled")
        self.assertEqual(key["baseInstructions"], INSTRUCTIONS)
        self.assertEqual(key["environments"], [])
        self.assertTrue(s.reused)

    def test_rejected_optimization(self):
        s = Server()
        s.omit_echo = True
        sent = []
        s.send = lambda request: sent.append(json.loads(json.dumps(request)))
        s.recv = lambda deadline: (
            {"id": 1, "error": {"message": OMIT_MEDIA}}
            if len(sent) == 1
            else {"id": 2, "result": {"ok": True}}
        )
        flag = "features." + OMIT_MEDIA
        self.assertTrue(s.rpc("thread/start", {"config": {flag: True}})["ok"])
        self.assertIn(flag, sent[0]["params"]["config"])
        self.assertNotIn(flag, sent[1]["params"]["config"])
        self.assertEqual([m["method"] for m in sent], ["thread/start", "thread/start"])

    def test_history_and_transport(self):
        history = [{"role": "user", "text": str(i)} for i in range(98)]
        request = {"history": history, "prompt": "Keep it short"}
        clock = {"bpm": 138, "numerator": 6, "denominator": 8, "playing": True}
        for resumed in (True, False):
            context, media, _ = listening_context(
                request, {}, [], "", clock, lambda *a: None, resumed=resumed
            )
            self.assertEqual(context["transport"], clock)
            self.assertEqual(context["recent"], [] if resumed else history)
            self.assertFalse(media)
        with patch("os.read", side_effect=[b'{"task":"design"}\n{"id":"second","text":"bright"}\n']):
            record = receive()
        self.assertIn(b"bright", record["_input"])

    def test_audio_duration(self):
        signal = reference(seconds=0.1)
        signal["full"] = base64.b64encode(base64.b64decode(signal["full"]) + bytes(8 * 24000)).decode()
        ref = request("analyze", **signal)["reference"]
        self.assertAlmostEqual(ref["duration"], 0.6, places=5)
        self.assertLess(ref["analysis_span_seconds"], 0.15)
        context, media, modes = listening_context(
            {"prompt": "What was that?"},
            {},
            [ref],
            "Original",
            {},
            lambda *a, **k: None,
            retained=True,
            resumed=True,
        )
        self.assertFalse(media)
        self.assertIn("audio", modes)
        self.assertNotIn(ref["full"][:100], json.dumps(context))

    def test_recovered_bank_stays_playable(self):
        from listening import match

        original = request("analyze", **reference(0.26))["reference"]
        current = match(original)
        initial = json.dumps(current)
        sources, kind = sources_for({}, current)
        self.assertIsNot(sources, current["sources"])
        with (
            patch("listening.full_preview", return_value=b"test"),
            patch("listening.stats", return_value={"peak_db": -3}),
            patch("listening.hear", return_value=[]),
        ):
            ctx, _, _ = listening_context(
                {"prompt": "Listen only."}, current, sources, kind, {}, lambda *a, **k: None
            )
        self.assertEqual(ctx["references"][0]["frames"], original["frames"])
        self.assertIn("measurements", sources[0])
        self.assertEqual(initial, json.dumps(current))
        self.assertIn("full", request("listen", patch=current))

    def test_bus_and_event_accuracy(self):
        code = TIMELINE + "\n".join(f"listen(play(seconds=.65,block={n},beat=2.03))" for n in (1, 17, 64))
        takes = clips(lab(code))
        self.assertEqual(len(takes), 3)
        self.assertEqual(len(takes[0]), 62400)
        for take in takes[1:]:
            self.assertLessEqual(max(abs(a - b) for a, b in zip(takes[0], take)), 2)
        self.assertFalse(any(takes[0][:96]))
        self.assertGreater(max(takes[0][26000:28500]), 100)
        self.assertLess(max(map(abs, takes[0][-5000:])), 3)

    def test_modal_render_is_independent_of_the_host_buffer(self):
        from listening import match

        draft = """def amplitudes(i,k,v,t):
    return exp(-t*i*3)*v/(i*i)
bank=material(amplitudes,24,times=[0,.004,.012,.065,.4,1])
x=modes(freq*(1+.003*decay(.05)),vel,bank,time=t*1.12)
output(x*.25,release=.23)"""
        code = """note(60,.0011,.093,.77)
note(67,.05117,.127,.66)
point("wheel",.0893,.72)
"""
        code += "\n".join(f"listen(play(.47,block={size}))" for size in (1, 7, 16, 31, 64))
        ref = request("analyze", **reference(0.33))["reference"]
        for take in (dict(source=draft), dict(source="", current=match(ref))):
            audio = clips(lab(code, **take))
            self.assertEqual(len(audio), 5)
            self.assertTrue(any(audio[0]))
            for other in audio[1:]:
                self.assertEqual(audio[0], other)

    def test_playing_inputs(self):
        code = """i=note(60,.01,.26,.8)
listen(play(.4))
point("touch",.11,1,i)
listen(play(.4))
clear()
note(60,.01,.26,.8)
point("wheel",.11,1)
listen(play(.4))
"""
        a, b, c = clips(lab(code))
        self.assertEqual(a[:10560], b[:10560])
        self.assertNotEqual(a, b)
        self.assertEqual(a[:10560], c[:10560])
        self.assertNotEqual(a, c)

    def test_spectral_probes(self):
        code = """x=audio([.25*sin(tau*i*32/4096) for i in range(8192)])
spectrogram(x,n=1024,lo=50,hi=6000)
a=spectrum(x,n=4096)
print(argmax(a),round(a[32],3),round(phase(x)[32],4))
listen(x,side='left')
"""
        items = lab(code)
        image = next(i for i in items if i["type"] == "inputImage")
        raw = base64.b64decode(image["imageUrl"].split(",")[1])
        self.assertEqual(raw[:8], b"\x89PNG\r\n\x1a\n")
        p = raw.index(b"IDAT")
        data = zlib.decompress(raw[p + 4 :])
        # Maximum near 375 Hz at the central time column.
        bright = max(range(240), key=lambda row: data[(512 * 3 + 1) * row + 256 * 3 + 1])
        expected = 239 - 240 * math.log(375 / 50) / math.log(6000 / 50)
        self.assertAlmostEqual(bright, expected, delta=5)
        self.assertIn("32 -12.041 -1.5708", [i.get("text") for i in items])
        self.assertEqual(len(clips(items)[0]), 8192)

    def test_off_grid_amplitude_and_phase(self):
        # A tone without an integer period in a 50 ms window.
        code = """x=audio([.29*cos(tau*344.71*i/sr+.31) for i in range(19200)])
levels=track(x,344.71)
angles=track(x,344.71,angle=True)
print(len(levels),round(levels[15],3),round(angles[6],3),round(angles[32],3))
store("trace",levels)
"""
        items = lab(code, "")
        self.assertIn("40 0.29 0.31 0.31", [i["text"] for i in items])

    def test_sandbox_rejections(self):
        c = Lab({}, [], {})
        for statement in (
            "note(140)",
            "note(1,gate=0)",
            "point('pedal',-1,0)",
            "point('volume',.01,.4,1)",
            "audio([20 for i in range(2000)])",
            "audio(range(42))",
            "open('device')",
            "().__class__",
        ):
            with self.assertRaises((ValueError, Invalid, TypeError)):
                c.run(statement)
        c.modalities = {"text"}
        for call in ("plot([1,2])", "listen(1)", "compare(1,1)"):
            with self.assertRaises(Invalid):
                c.run(call)


if __name__ == "__main__":
    unittest.main(verbosity=2)
