"""A bounded numeric scratchpad for the sound designer.

Only this interpreter can evaluate lab statements. No exec, eval, imports,
attribute access, filesystem, sockets or access to the host process.
"""

import array
import ast
import base64
import json
import math
import operator
import re
import struct
import zlib

from analyze import fft
from listening import RATE, decode, full_preview, stats, hear, paired, match
from patch import compile_patch, Invalid, preserve_slots

LAB = {
    "type": "function",
    "name": "synth_lab",
    "description": "Work privately on a candidate. Compile source, render a note or an event sequence "
    "through the real engine, inspect spectra, phase, stereo, levels and CPU, or hear a recording again. "
    "The documented lab language is separate from the instrument language. Only a final patch changes playback.",
    "inputSchema": {
        "type": "object",
        "properties": {
            "code": {
                "type": "string",
                "description": "Analysis statements with real newlines. Use listen for audio, plot or spectrogram for images, print for numbers.",
            },
            "source": {
                "type": "string",
                "description": "A complete instrument program, take(n) for a draft in this request, or an empty string for the last candidate.",
            },
        },
        "required": ["code", "source"],
        "additionalProperties": False,
    },
}


class Audio:
    def __init__(self, data, channels):
        self.raw = data
        self.channels = channels

    def __len__(self):
        return len(self.raw) // (self.channels * 4)


def chart(values):
    if not 2 <= len(values) <= 500000:
        raise Invalid("Plot two to 500000 values.")
    low, high = min(values), max(values)
    if not math.isfinite(low) or not math.isfinite(high):
        raise Invalid("Plot needs finite data.")
    width, height = 624, 202
    cells = bytearray(bytes((22, 21, 29)) * width * height)

    def put(x, y, color):
        i = 3 * (y * width + x)
        cells[i : i + 3] = color

    for y in range(10, height - 9, 45):
        for x in range(12, width - 12):
            put(x, y, b"\x36\x32\x41")

    def row(v):
        return 190 - int(178 * (v - low) / max(1.0e-12, high - low))

    previous = row(values[0])
    for x in range(600):
        a = x * len(values) // 600
        b = max(a + 1, (x + 1) * len(values) // 600)
        part = values[a:b]
        top, bottom = row(max(part)), row(min(part))
        for y in range(min(top, previous), max(previous, bottom) + 2):
            put(x + 12, y, b"\xc9\xb4\xff")
        previous = row(values[b - 1])
    return png(cells, width, height)


def png(cells, width, height):
    pixels = b"".join(b"\x00" + cells[y * width * 3 : (y + 1) * width * 3] for y in range(height))

    def block(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    png = b"\x89PNG\r\n\x1a\n" + block(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    png += block(b"IDAT", zlib.compress(pixels, 2)) + block(b"IEND", b"")
    return "data:image/png;base64," + base64.b64encode(png).decode("ascii")


BIN = {
    ast.Add: operator.add,
    ast.Sub: operator.sub,
    ast.Mult: operator.mul,
    ast.Div: operator.truediv,
    ast.FloorDiv: operator.floordiv,
    ast.Mod: operator.mod,
    ast.Pow: math.pow,
}
COMPARE = {
    ast.Eq: operator.eq,
    ast.NotEq: operator.ne,
    ast.Lt: operator.lt,
    ast.Gt: operator.gt,
    ast.LtE: operator.le,
    ast.GtE: operator.ge,
}


def numeric(x):
    if type(x) not in (int, float, bool) or not -1.0e15 <= x <= 1.0e15:
        raise Invalid("Use a bounded real number.")
    return x


def collection(obj):
    if not isinstance(obj, (array.array, list, tuple, range, str)):
        raise Invalid("Use a sequence.")
    return obj


def signal(obj):
    if not isinstance(obj, Audio):
        raise Invalid("Supply audio from ref() or render().")
    return obj


class Lab:
    def __init__(self, current, sources, transport):
        self.current = current
        self.sources = sources
        self.transport = transport
        self.saved = {}
        self.calls = 0
        self.last = current
        self.depth = 0
        self.modalities = {"text", "image", "audio"}
        self.measurements = {}
        self.failed_source = None

    def store(self, name, points):
        """Hand numeric results to the compiler, without copying a sound or a file handle."""
        if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]{0,39}", name):
            raise Invalid("Use a short identifier for the measurement.")
        if name not in self.measurements and len(self.measurements) >= 128:
            raise Invalid("Reuse a measurement name.")
        n = len(collection(points))
        if not 1 <= n <= 16384:
            raise Invalid("Store 1 to 16384 numeric points.")
        self.tick(n)
        numbers = [numeric(v) for v in points]
        if max(map(abs, numbers)) > 1e6:
            raise Invalid("Scale the measurement into the instrument's numeric range.")
        encoded = "[" + ",".join(format(v, ".9g") for v in numbers) + "]"
        if len(encoded) > 65536:
            raise Invalid("Reduce the number of points to fit the program.")
        self.measurements[name] = encoded
        self.say("Stored", name, n, "points.", len(encoded), "source bytes.")

    def resolve(self, source):
        if not isinstance(source, str) or len(source.encode()) > 65536:
            raise Invalid("Use up to 64 KiB of instrument source.")
        selection = re.fullmatch(r"take\((\d+)\)", source.strip())
        if selection:
            try:
                return self.saved[int(selection[1])]
            except KeyError:
                raise Invalid("No such take in this request. Supply the full source.") from None
        if source.strip() == "current()":
            if not self.current.get("source"):
                raise Invalid("No current instrument.")
            return self.current["source"]
        if "measured" not in source:
            return source
        # Expand only a complete, top-level declaration. Replacement text
        # consists entirely of digits, punctuation and numeric exponents.
        remaining = 65536
        lines = []
        for line in source.splitlines():
            m = re.fullmatch(r"""([a-zA-Z_]\w*)\s*=\s*measured\(\s*['"]([a-zA-Z]\w*)['"]\s*\)\s*""", line)
            if m:
                if m[2] not in self.measurements:
                    raise Invalid("Call store with this measurement name first.")
                line = m[1] + "=" + self.measurements[m[2]]
            remaining -= len(line.encode()) + 1
            if remaining < 0:
                raise Invalid("Reduce the number of measurements to fit 64 KiB.")
            lines.append(line)
        return "\n".join(lines)

    def compile(self, source, base=None):
        program = self.resolve(source)
        self.failed_source = program
        patch = compile_patch(program, "Audition", reference=self.sources, experiment=True)
        self.failed_source = None
        if base:
            preserve_slots(patch, base)
            if base.get("trim"):
                patch["trim"] = base["trim"]
        self.draft = self.last = patch
        self.saved[self.calls] = program
        self.env["values"] = patch["values"]
        self.say("Draft", self.calls, "ready.", len(patch["nodes"]), "nodes.")

    def edit(self, *pairs):
        """Make exact edits to the private draft. Compile all replacements together."""
        source = self.draft.get("source")
        if not source or not pairs or len(pairs) % 2:
            raise Invalid("Use edit(old, new, ...) on a draft or the current instrument.")
        for old, new in zip(pairs[::2], pairs[1::2]):
            if not isinstance(old, str) or not isinstance(new, str) or not old or source.count(old) != 1:
                raise Invalid(
                    "Each original fragment must occur exactly once. Include more surrounding text."
                )
            source = source.replace(old, new, 1)
            if len(source) > 65536:
                raise Invalid("Reduce the edit size.")
        self.compile(source, self.draft)

    def lines(self, first=1, last=32, current=False):
        """Read a numbered slice when a repeated fragment would be ambiguous."""
        text = (self.current if current else self.draft).get("source", "")
        rows = text.splitlines()
        if not (1 <= numeric(first) <= len(rows) and first <= numeric(last)):
            raise Invalid("Choose an existing one-based source range.")
        selected = range(int(first) - 1, min(int(last), len(rows), int(first) + 63))
        self.say("\n".join(f"{i + 1} {rows[i]}" for i in selected))

    def edit_lines(self, first, last, replacement):
        source = self.draft.get("source", "")
        rows = source.splitlines()
        if not (
            isinstance(replacement, str)
            and 1 <= numeric(first) <= numeric(last) <= len(rows)
            and int(first) == first
            and int(last) == last
        ):
            raise Invalid("Replace an inclusive range of existing lines.")
        rows[int(first) - 1 : int(last)] = replacement.splitlines()
        self.compile("\n".join(rows), self.draft)

    def run(self, code, source=""):
        self.calls += 1
        if not isinstance(code, str) or not isinstance(source, str):
            raise Invalid("Use text for source and code.")
        if len(code) > 12000 or len(source.encode("utf8")) > 65536:
            raise Invalid("Reduce the experiment size.")
        self.budget = 1600000
        self.samples = 8000000
        self.renders = 0
        self.media = 0
        self.input_cache = {}
        self.channel_cache = {}
        self.events = []
        self.note_id = 0
        self.out = []
        self.env = {"pi": math.pi, "tau": math.tau, "sr": RATE, "bpm": self.transport.get("bpm") or 120}
        self.functions = {}
        self.draft = self.last
        if source.strip() == "retry()":
            if not self.failed_source:
                raise Invalid("No failed program to edit.")
            self.draft = {"source": self.failed_source}
        elif source:
            self.compile(source, self.current if source.strip() == "current()" else None)
        self.tools = {
            "store": self.store,
            "edit": self.edit,
            "lines": self.lines,
            "edit_lines": self.edit_lines,
            "ref": self.reference,
            "render": self.render,
            "note": self.note,
            "point": self.point,
            "play": self.play,
            "clear": self.clear,
            "audit": self.audit,
            "audio": self.audio,
            "spectrogram": self.spectrogram,
            "phase": self.phase,
            "track": self.track,
            "meter": self.meter,
            "listen": self.listen,
            "compare": self.compare,
            "samples": self.channel,
            "spectrum": self.spectrum,
            "envelope": self.envelope,
            "plot": self.plot,
            "print": self.say,
            "range": self.sequence,
            "sin": math.sin,
            "cos": math.cos,
            "exp": math.exp,
            "log": math.log,
            "log10": math.log10,
            "sqrt": math.sqrt,
            "tanh": math.tanh,
            "atan2": math.atan2,
            "floor": math.floor,
            "abs": abs,
            "round": round,
            "int": int,
            "str": lambda x: str(numeric(x)),
            "len": len,
            "enumerate": lambda x: enumerate(collection(x)),
            "zip": lambda *xs: zip(*(collection(x) for x in xs)),
            "argmax": lambda x: self.index_of(x, True),
            "argmin": lambda x: self.index_of(x, False),
            "min": self.minimum,
            "max": self.maximum,
            "sum": self.total,
            "rms": self.rms,
            "db": lambda x: 20 * math.log10(max(1.0e-12, abs(x))),
        }
        self.env["values"] = self.draft.get("values", [])
        self.env["beat"] = self.transport.get("quarterNotes") or 0
        self.env["bar_beats"] = (
            4 * (self.transport.get("numerator") or 4) / (self.transport.get("denominator") or 4)
        )
        tree = ast.parse(code)
        if len(list(ast.walk(tree))) > 1500:
            raise Invalid("Split the experiment.")
        for step in tree.body:
            try:
                self.statement(step)
            except (ArithmeticError, ValueError, IndexError, KeyError, TypeError) as exc:
                raise Invalid(f"Experiment line {step.lineno}. {exc}") from None
        if not self.out:
            self.say("Done.")
        return self.out

    def tick(self, cost=1):
        self.budget -= cost
        if self.budget < 0:
            raise Invalid("Shorten the experiment or use vector helpers.")

    def allocate(self, length):
        self.samples -= length
        if self.samples < 0:
            raise Invalid("Use a shorter excerpt or fewer arrays.")

    def sequence(self, *values):
        r = range(*(int(numeric(v)) for v in values))
        if len(r) > 192000:
            raise Invalid("Use shorter loops.")
        return r

    def index_of(self, x, high):
        self.tick(len(collection(x)) // 8 + 1)
        return (max if high else min)(range(len(x)), key=x.__getitem__)

    def minimum(self, *args):
        if len(args) > 1:
            return min(map(numeric, args))
        data = collection(args[0])
        self.tick(len(data) // 32 + 1)
        return min(map(numeric, data))

    def maximum(self, *args):
        if len(args) > 1:
            return max(map(numeric, args))
        data = collection(args[0])
        self.tick(len(data) // 32 + 1)
        return max(map(numeric, data))

    def total(self, x):
        self.tick(len(collection(x)) // 32 + 1)
        return math.fsum(map(numeric, x))

    def rms(self, x):
        self.tick(len(collection(x)) // 32 + 1)
        return math.sqrt(math.fsum(numeric(v) ** 2 for v in x) / max(1, len(x)))

    def reference(self, i=0):
        i = int(numeric(i))
        if not 0 <= i < len(self.sources):
            raise Invalid("No reference at that index.")
        if i not in self.input_cache:
            audio = self.load_reference(i)
            self.allocate(len(audio) * audio.channels)
            self.input_cache[i] = audio
        return self.input_cache[i]

    def load_reference(self, i):
        ref = self.sources[i]
        if "full" in ref:
            return Audio(decode(ref["full"]), ref["channels"])
        if "pcm" in ref:
            import _synthall as engine

            channels = ref.get("channels", 1)
            pcm = array.array("h", decode(ref["pcm"]))
            raw = array.array("f", (v / 32768 for v in pcm)).tobytes()
            if "channels" not in ref:
                raw, _ = engine.convert(raw, channels, 24000)
            return Audio(raw, channels)
        if "spectrum" in ref:
            neutral = match(ref)
            neutral["values"][-1] = 0.5
            n = ref.get("frames", min(384000, max(1200, int(ref["duration"] * RATE))))
            return Audio(full_preview(neutral, ref["key"], n, n), 2)
        raise Invalid("Attach a recording for this experiment.")

    def candidate(self, values, current, dry):
        self.renders += 1
        patch = dict(self.current if current else self.draft)
        if not patch.get("nodes"):
            raise Invalid("Supply source or choose an existing instrument.")
        if values is not None:
            if len(values) != len(patch["values"]):
                raise Invalid("Supply one value for each macro.")
            patch["values"] = [max(0, min(1, numeric(x))) for x in values]
        if dry:
            patch["dry"] = 1
        return patch

    def render(self, key=60, v=0.8, gate=0.5, seconds=1.5, wheel=0, values=None, current=False, dry=False):
        patch = self.candidate(values, current, dry)
        if not (
            0 <= numeric(key) <= 127
            and 0.025 <= numeric(seconds) <= 8
            and 0 <= numeric(gate) <= 8
            and 0 <= numeric(v) <= 1
            and 0 <= numeric(wheel) <= 1
        ):
            raise Invalid("Check key, velocity, time or wheel.")
        self.allocate(2 * int(seconds * RATE))
        return Audio(
            full_preview(
                patch,
                int(key),
                int(seconds * RATE),
                int(gate * RATE),
                self.transport,
                v,
                wheel,
                experiment=True,
            ),
            2,
        )

    def audit(self, values=None, current=False):
        import _synthall as engine

        patch = self.candidate(values, current, False)
        self.tick(140000)
        result = engine.audit(json.dumps(patch, allow_nan=False), True)
        mask = int(result.pop("quiet_controls"))
        result["quiet_macros"] = [c["name"] for i, c in enumerate(patch["controls"]) if mask & (1 << i)]
        return result

    def clear(self):
        self.events.clear()
        self.note_id = 0

    def note(self, key, start=0, gate=0.5, v=0.8, lift=0.5, cents=0):
        if not (
            0 <= numeric(key) <= 127
            and key == int(key)
            and 0 <= numeric(start) < 8
            and 0 < numeric(gate) <= 8
            and 0 < numeric(v) <= 1
            and 0 <= numeric(lift) <= 1
            and -1200 <= numeric(cents) <= 1200
            and len(self.events) <= 4094
        ):
            raise Invalid("Check note key, start, gate, velocity, lift or tuning.")
        self.note_id += 1
        first = round(start * RATE)
        end = max(first + 1, round((start + gate) * RATE))
        self.events.extend(
            [(first, 2, int(key), self.note_id, v, cents), (end, 1, int(key), self.note_id, lift, 0)]
        )
        return self.note_id

    def point(self, target, time, value, voice=0):
        if not (
            0 <= numeric(time) < 8
            and 0 <= numeric(value) <= 1
            and 0 <= numeric(voice) <= self.note_id
            and voice == int(voice)
            and len(self.events) < 4096
        ):
            raise Invalid("Use seconds, normalized values and an existing voice ID.")
        if voice:
            targets = {"volume": 0, "pan": 1, "tuning": 2, "touch": 4, "slide": 5}
            if target not in targets:
                raise Invalid("Use volume, pan, tuning, touch or slide with a note ID.")
            index = targets[target]
        elif isinstance(target, str):
            targets = {"bend": 33, "wheel": 34, "pedal": 35, "pressure": 36, "dry": 38}
            if target not in targets:
                raise Invalid("Use bend, wheel, pedal, pressure, dry or a zero-based macro slot.")
            index = targets[target]
        elif 0 <= numeric(target) < 32 and int(target) == target:
            index = int(target)
        else:
            raise Invalid("Invalid macro slot.")
        self.events.append((round(time * RATE), 3 if voice else 0, index, int(voice), value, 0))

    def play(
        self, seconds=2, values=None, current=False, dry=False, tempo=None, beat=None, playing=True, block=64
    ):
        patch = self.candidate(values, current, dry)
        if not self.note_id or not 0.025 <= numeric(seconds) <= 8:
            raise Invalid("Queue at least one note and render 0.025 to 8 seconds.")
        if not 1 <= numeric(block) <= 64 or int(block) != block:
            raise Invalid("Choose an integer render block from 1 to 64.")
        clock = {**self.transport, "playing": bool(numeric(playing))}
        if tempo is not None:
            if not 10 <= numeric(tempo) <= 999:
                raise Invalid("Use 10 to 999 BPM.")
            clock["bpm"] = tempo
        if beat is not None:
            clock["quarterNotes"] = numeric(beat)
            clock.pop("barStart", None)
        if any(e[1] == 0 and len(patch["controls"]) <= e[2] < 32 for e in self.events):
            raise Invalid("Macro slot is not present in the selected patch.")
        events = sorted(self.events, key=lambda e: e[:2])
        frames = round(seconds * RATE)
        self.allocate(2 * frames)
        return Audio(
            full_preview(patch, 60, frames, frames, clock, events=events, block=int(block), experiment=True),
            2,
        )

    def audio(self, left, right=None):
        n = len(collection(left))
        if not 1200 <= n <= 384000 or (right is not None and len(collection(right)) != n):
            raise Invalid("Use 1200 to 384000 samples and channels of equal length.")
        channels = 1 if right is None else 2
        self.allocate(n * channels)
        self.tick(n * channels)
        raw = array.array("f", map(numeric, left))
        if right is not None:
            stereo = array.array("f", [0]) * (2 * n)
            stereo[::2] = raw
            stereo[1::2] = array.array("f", map(numeric, right))
            raw = stereo
        if max(map(abs, raw)) > 16:
            raise Invalid("Scale down the experiment.")
        return Audio(raw.tobytes(), channels)

    def meter(self, x):
        import _synthall as engine

        signal(x)
        self.tick(5000 + len(x) // 5)
        report = stats(x.raw, x.channels)
        report["spectral_peaks"] = engine.peaks(x.raw, x.channels)[:24]
        report["frames"] = len(x)
        report["duration"] = len(x) / RATE
        return report

    def channel(self, x, side="mid"):
        signal(x)
        if side not in ("left", "right", "mid", "side"):
            raise Invalid("Use left, right, mid or side.")
        if (x, side) not in self.channel_cache:
            self.allocate(len(x))
            self.channel_cache[x, side] = self.extract(x, side)
        return self.channel_cache[x, side]

    def extract(self, x, side):
        a = array.array("f", x.raw)
        if x.channels == 1:
            return a if side != "side" else array.array("f", [0]) * len(x)
        if side == "left":
            return a[::2]
        if side == "right":
            return a[1::2]
        sign = 1 if side == "mid" else -1
        return array.array("f", ((a[i] + sign * a[i + 1]) * 0.5 for i in range(0, len(a), 2)))

    def transform(self, x, n, start, side, angle):
        x = self.channel(x, side) if isinstance(x, Audio) else collection(x)
        n = int(numeric(n))
        if n < 32 or n > 65536 or n & (n - 1):
            raise Invalid("Use a power of two from 32 to 65536.")
        first = max(0, int(numeric(start) * RATE))
        self.allocate(n // 2)
        if isinstance(x, array.array) and x.typecode == "f":
            import _synthall as engine

            self.tick(n // 10 + 200)
            return array.array("f", engine.frequency_probe(x.tobytes(), n, first, angle, 0))
        self.tick(n * 3)
        win = [
            numeric(x[first + i]) * (0.5 - 0.5 * math.cos(math.tau * i / n)) if first + i < len(x) else 0.0
            for i in range(n)
        ]
        bins = fft(win)[: n // 2]
        if angle:
            return [math.atan2(z.imag, z.real) for z in bins]
        return [20 * math.log10(max(1e-7, (4 if i else 2) * abs(z) / n)) for i, z in enumerate(bins)]

    def spectrum(self, x, n=4096, start=0, side="mid"):
        return self.transform(x, n, start, side, False)

    def phase(self, x, n=4096, start=0, side="mid"):
        return self.transform(x, n, start, side, True)

    def track(self, x, hz, ms=50, step=10, side="mid", angle=False):
        import _synthall as engine

        if not 0 < numeric(hz) < 24000 or not 1 <= numeric(ms) <= 1000 or not 1 <= numeric(step) <= 8000:
            raise Invalid("Track a positive frequency below 24 kHz, with window and step in milliseconds.")
        samples = self.channel(x, side)
        n, hop = round(ms * 48), round(step * 48)
        length = (len(samples) + hop - 1) // hop
        self.allocate(length)
        self.tick(500 + length * n // 256)
        return array.array("f", engine.frequency_probe(samples.tobytes(), n, hop, bool(angle), hz))

    def spectrogram(self, x, n=2048, side="mid", lo=30, hi=20000, floor_db=-90):
        import _synthall as engine

        if "image" not in self.modalities:
            raise Invalid("The selected model has no image input. Print numeric bins.")
        self.tick(110000)
        mono = self.channel(x, side)
        gray = engine.spectrogram(
            mono.tobytes(), int(numeric(n)), numeric(lo), numeric(hi), numeric(floor_db)
        )
        palette = [
            bytes((14 + 240 * i // 255, min(255, 12 + i * i // 270), min(255, 26 + i * 2)))
            for i in range(256)
        ]
        picture = png(b"".join(palette[b] for b in gray), 512, 240)
        self.say(
            f"{side}: 0 to {len(x) / RATE:.4f} s, bottom to top {lo} to {hi} Hz log, "
            f"dark to bright {floor_db} to 0 dBFS. Hann {n}, bin spacing {RATE / n:.3f} Hz."
        )
        self.out.append({"type": "inputImage", "imageUrl": picture})

    def envelope(self, x, ms=5, side="mid"):
        x = self.channel(x, side) if isinstance(x, Audio) else collection(x)
        step = max(1, int(numeric(ms) * RATE / 1000))
        self.allocate(1 + len(x) // step)
        return [self.rms(x[i : i + step]) for i in range(0, len(x), step)]

    def say(self, *items):
        if len(self.out) >= 24:
            raise Invalid("Return a compact summary.")

        def brief(value):
            if isinstance(value, (tuple, list, array.array, range)):
                return json.dumps(list(value[:128]), allow_nan=False, default=lambda _: "audio")[:3800]
            if isinstance(value, dict):
                return json.dumps(value, allow_nan=False)[:3800]
            if isinstance(value, Audio):
                return f"Audio {len(value) / RATE:.3f} s"
            return str(value)[:1800]

        result = " ".join(brief(v) for v in items)[:4000]
        self.out.append({"type": "inputText", "text": result})

    def plot(self, values, title=""):
        if "image" not in self.modalities:
            raise Invalid("The selected model has no image input. Print numeric bins.")
        if len(values) > 500000:
            self.tick(600000)
        self.tick(17000 + len(collection(values)) // 6)
        self.say(title, "bins", len(values), "range", self.minimum(values), self.maximum(values))
        self.out.append({"type": "inputImage", "imageUrl": chart(values)})

    def add(self, items):
        for item in items:
            if item["type"] == "text":
                self.say(item["text"])
            else:
                self.media += 1
                if self.media > 10:
                    raise Invalid("Return fewer listening clips.")
                self.out.append({"type": "inputAudio", "audioUrl": item["url"]})

    def listen(self, x, title="Trial", focus=False, side=None):
        signal(x)
        if "audio" not in self.modalities:
            raise Invalid("The selected model has no audio input. Use measurements.")
        if not isinstance(title, str):
            raise Invalid("Use a short label.")
        if side is not None:
            x = self.audio(self.channel(x, side))
            title = title[:60] + ", " + side
        self.add(hear(x.raw, x.channels, title[:84], self.meter(x), focus=bool(focus)))

    def compare(self, x, y):
        if "audio" not in self.modalities:
            raise Invalid("The selected model has no audio input. Use measurements.")
        signal(x)
        signal(y)
        self.tick(40000)
        items, levels = paired(x.raw, x.channels, y.raw, y.channels)
        self.say(levels)
        self.add(items)

    def assign(self, name, value):
        if isinstance(name, ast.Name):
            self.env[name.id] = value
        elif isinstance(name, (ast.Tuple, ast.List)) and len(name.elts) == len(collection(value)):
            for key, item in zip(name.elts, value):
                self.assign(key, item)
        else:
            raise Invalid("Use a variable or a matching tuple of names.")

    def iterate(self, data):
        if isinstance(data, (zip, enumerate)):
            return data
        return collection(data)

    def statement(self, node):
        self.tick()
        if isinstance(node, ast.Expr):
            self.expr(node.value)
        elif isinstance(node, ast.Assign):
            value = self.expr(node.value)
            for name in node.targets:
                self.assign(name, value)
        elif isinstance(node, ast.AugAssign) and isinstance(node.target, ast.Name):
            name = node.target.id
            self.env[name] = self.binary(node.op, self.env[name], self.expr(node.value))
        elif isinstance(node, ast.For) and not node.orelse:
            for value in self.iterate(self.expr(node.iter)):
                self.assign(node.target, value)
                for line in node.body:
                    self.statement(line)
        elif isinstance(node, ast.If):
            for line in node.body if self.expr(node.test) else node.orelse:
                self.statement(line)
        elif (
            isinstance(node, ast.FunctionDef)
            and not node.decorator_list
            and isinstance(node.body[-1], ast.Return)
        ):
            self.functions[node.name] = node
        else:
            raise Invalid("Use assignments, loops, conditions, simple functions or analysis calls.")

    def binary(self, op, a, b):
        if isinstance(op, ast.Add) and isinstance(a, str) and isinstance(b, str):
            if len(a) + len(b) > 4096:
                raise Invalid("Shorten the text.")
            self.tick(len(a) + len(b))
            return a + b
        if isinstance(op, ast.Add) and isinstance(a, list) and isinstance(b, list):
            self.allocate(len(a) + len(b))
            self.tick(len(a) + len(b))
            return a + b
        fn = BIN.get(type(op))
        if not fn:
            raise Invalid("Unsupported arithmetic.")
        return numeric(fn(numeric(a), numeric(b)))

    def expr(self, e):
        self.tick()
        if isinstance(e, ast.Name):
            return self.env[e.id]
        if isinstance(e, ast.Constant):
            if isinstance(e.value, str):
                return e.value
            return numeric(e.value)
        if isinstance(e, (ast.List, ast.Tuple)):
            values = [self.expr(x) for x in e.elts]
            for value in values:
                if isinstance(value, list):
                    self.allocate(len(value))
                    self.tick(len(value))
                    if len(value) > 4096 or not all(type(item) in (int, float, str, bool) for item in value):
                        raise Invalid("Use rows of scalar values.")
                elif type(value) not in (int, float, str, bool):
                    raise Invalid("Use numbers, labels or short rows in a literal list.")
            return values
        if isinstance(e, ast.ListComp) and len(e.generators) == 1:
            g = e.generators[0]
            if g.is_async:
                raise Invalid("No async loops.")
            data = self.iterate(self.expr(g.iter))
            result = []
            for x in data:
                self.allocate(1)
                self.assign(g.target, x)
                if all(self.expr(test) for test in g.ifs):
                    result.append(numeric(self.expr(e.elt)))
            return result
        if isinstance(e, ast.Subscript):
            data = self.expr(e.value)
            if isinstance(e.slice, ast.Slice):
                a, b, c = [
                    int(numeric(self.expr(x))) if x else None
                    for x in (e.slice.lower, e.slice.upper, e.slice.step)
                ]
                interval = slice(a, b, c)
                if isinstance(data, Audio):
                    if c not in (None, 1):
                        raise Invalid("Audio slices use consecutive frames.")
                    i, j, _ = interval.indices(len(data))
                    self.allocate(max(0, j - i) * data.channels)
                    return Audio(data.raw[i * 4 * data.channels : j * 4 * data.channels], data.channels)
                self.allocate(len(collection(data)[interval]))
                return data[interval]
            key = self.expr(e.slice)
            if isinstance(data, dict):
                return data[key]
            return collection(data)[int(numeric(key))]
        if isinstance(e, ast.BinOp):
            return self.binary(e.op, self.expr(e.left), self.expr(e.right))
        if isinstance(e, ast.UnaryOp) and isinstance(e.op, (ast.UAdd, ast.USub)):
            a = numeric(self.expr(e.operand))
            return a if isinstance(e.op, ast.UAdd) else -a
        if isinstance(e, ast.Compare) and len(e.ops) == 1 and type(e.ops[0]) in COMPARE:
            a, b = self.expr(e.left), self.expr(e.comparators[0])
            if isinstance(a, str) and isinstance(b, str):
                return COMPARE[type(e.ops[0])](a, b)
            return COMPARE[type(e.ops[0])](numeric(a), numeric(b))
        if isinstance(e, ast.IfExp):
            return self.expr(e.body if self.expr(e.test) else e.orelse)
        if isinstance(e, ast.Call) and isinstance(e.func, ast.Name) and all(k.arg for k in e.keywords):
            args = [self.expr(x) for x in e.args]
            kw = {k.arg: self.expr(k.value) for k in e.keywords}
            if e.func.id in self.tools:
                self.tick(10)
                return self.tools[e.func.id](*args, **kw)
            if e.func.id not in self.functions:
                raise Invalid("Unknown lab function " + e.func.id)
            if self.depth >= 8:
                raise Invalid("Excessive function recursion.")
            func = self.functions[e.func.id]
            if len(func.args.args) != len(args) or kw:
                raise Invalid("Use positional arguments for helper functions.")
            old = self.env
            self.depth += 1
            self.env = {**old, **{k.arg: v for k, v in zip(func.args.args, args)}}
            try:
                for step in func.body[:-1]:
                    self.statement(step)
                return self.expr(func.body[-1].value)
            finally:
                self.env = old
                self.depth -= 1
        raise Invalid("Unsupported lab expression.")
