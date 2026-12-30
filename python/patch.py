"""Bounded interpreter for the Python used to author SYNTHALL instruments.

Patch code is data. Only the explicitly handled AST nodes have semantics. Signal
expressions build a forward-only graph. Python never runs in a host callback.
"""

import ast
import array
import base64
import math
import operator
from itertools import repeat
import re

from analyze import FRAMES, synthesize_table


class Invalid(ValueError):
    pass


class Signal:
    __slots__ = ("i",)

    def __init__(self, index):
        self.i = index


class Points(tuple):
    """Immutable numeric measurements. These are never an array of signal objects."""


# Arguments before a default are required. The same names work as keywords.
OPS = {
    "sine": ("hz phase", (0,)),
    "saw": ("hz phase", (0,)),
    "tri": ("hz phase", (0,)),
    "square": ("hz width phase", (0.5, 0)),
    "phase": ("hz", ()),
    "noise": ("", ()),
    "rand": ("", ()),
    "fm": ("hz ratio index", (2, 1)),
    "decay": ("seconds", ()),
    "rise": ("seconds", ()),
    "lfo": ("hz phase", (0,)),
    "sync": ("beats phase", (0,)),
    "lp": ("x hz resonance", (0.15,)),
    "hp": ("x hz resonance", (0.15,)),
    "bp": ("x hz resonance", (0.4,)),
    "notch": ("x hz resonance", (0.3,)),
    "sin": ("x", ()),
    "cos": ("x", ()),
    "abs": ("x", ()),
    "tanh": ("x", ()),
    "sqrt": ("x", ()),
    "exp": ("x", ()),
    "log": ("x", ()),
    "floor": ("x", ()),
    "fract": ("x", ()),
    "fold": ("x", ()),
    "min": ("a b", ()),
    "max": ("a b", ()),
    "clip": ("x lo hi", (-1, 1)),
    "mix": ("a b amount", ()),
    "pow": ("a b", ()),
    "slew": ("x seconds", (0.01,)),
    "hold": ("x hz", ()),
    "resynth": ("hz position slot", (0, 0)),
    "band": ("hz part side slot hold", (0, 0, 0)),
    "contour": ("position slot", (0,)),
    "sample": ("hz slot start side", (0, 0, -1)),
    "sample_at": ("position slot side", (0, -1)),
    "latch": ("x phase", ()),
    "integrate": ("rate phase", (0,)),
    "lookup": ("position shape size", (2048,)),
    "residual": ("position slot", (0,)),
    "partial": ("harmonic position slot", (0, 0)),
    "strength": ("hz position slot", (0, 0)),
    "material": (
        "shape partials decay spread stiffness ratios phases panning keys forces times",
        (64, 1, 0, 0, None, None, None, None, None, None),
    ),
    "modes": ("hz force material part side time", (-1, 0, None)),
    "resonator": ("x hz seconds", (0.25,)),
    "history": ("slot", ()),
    "remember": ("slot value", ()),
    "tap": ("slot seconds", ()),
    "send": ("slot value", ()),
    "pow2": ("x", ()),
    "less": ("a b", ()),
    "choose": ("test a b", ()),
    "harmonic": ("hz partial", (1,)),
    "detune": ("hz cents", ()),
}
FX = {
    "convolve": ("mix shape seconds", (0.35,)),
    "reverb": ("mix size damp", (0.6, 0.5)),
    "delay": ("mix time feedback", (0.3, 0.35)),
    "chorus": ("mix rate depth", (0.35, 0.5)),
    "drive": ("mix amount", (0.3,)),
    "width": ("amount", ()),
    "compress": ("mix amount", (0.5,)),
    "crush": ("mix bits", (8,)),
    "eq": ("low mid high", (0, 0, 0)),
    "phaser": ("mix rate depth", (0.22, 0.6)),
    "stereo": ("left right", ()),
}
ARGUMENTS = {
    **OPS,
    **FX,
    "dry": ("left right", (None,)),
    "oversample": ("factor", ()),
    "minimum_gate": ("seconds", ()),
    "performance": ("voices legato glide bend velocity", (16, 0, 0, 2, 1)),
    "output": ("left right attack decay sustain release gain", (None, 0.006, 0.25, 0.75, 0.08, 0.5)),
    **{name: ("name default cc", (0.5, None)) for name in ("knob", "slider", "switch")},
}
BIN = {
    ast.Add: ("add", operator.add),
    ast.Sub: ("sub", operator.sub),
    ast.Mult: ("mul", operator.mul),
    ast.Div: ("div", operator.truediv),
    ast.Pow: ("pow", math.pow),
    ast.Mod: ("mod", operator.mod),
}
GLOBAL = {"beat", "bar_phase", "bar_beats", "playing", "tempo", "wheel", "pressure", "bend", "sr"}
VOICE = {"freq", "note", "vel", "t", "random", "gate", "touch", "lift", "slide", "left", "right"}
PURE = {
    "sync",
    "sin",
    "cos",
    "abs",
    "tanh",
    "sqrt",
    "exp",
    "log",
    "floor",
    "fract",
    "fold",
    "min",
    "max",
    "clip",
    "mix",
    "pow",
    "detune",
    "harmonic",
    "add",
    "sub",
    "mul",
    "div",
    "mod",
    "pow2",
    "less",
    "choose",
}


def number(value):
    if isinstance(value, Signal):
        raise Invalid("Expected a compile-time number. Move the live signal to a playback expression.")
    if type(value) not in (int, float) or not -1e6 <= value <= 1e6:
        raise Invalid("Use a finite number between -1000000 and 1000000.")
    return float(value)


def bind(name, args, keywords, spec):
    names, defaults = spec
    keys = names.split()
    values = dict(zip(keys[::-1], defaults[::-1]))
    if len(args) > len(keys):
        raise Invalid(f"Too many arguments for {name}({names}).")
    for key, value in zip(keys, args):
        values[key] = value
    for key, value in keywords.items():
        if key not in keys or key in keys[: len(args)]:
            raise Invalid(f"Check argument {key} in {name}({names}).")
        values[key] = value
    if any(key not in values for key in keys):
        raise Invalid(f"Missing argument for {name}({names}).")
    return [values[key] for key in keys]


class Builder:
    def __init__(self, reference):
        self.references = (reference if isinstance(reference, list) else [reference]) if reference else []
        reference = self.references[0] if self.references else None
        self.tables = {}
        self.curves = {}
        self.materials = []
        self.clocks = {}
        self.impulse = None
        self.baking = False
        self.writes = []
        self.boundary = None
        self.env = {
            "pi": math.pi,
            "tau": math.tau,
            "duration": float(reference["duration"]) if reference else 1.0,
            "root": float(reference["root"]) if reference else 261.625565,
        }
        self.nodes = []
        self.controls = []
        self.effects = []
        self.out = None
        self.direct = []
        self.performance = None
        self.minimum = None
        self.factor = None
        self.cache = {}
        self.functions = {}
        self.budget = 600000
        self.wave_budget = 100000000
        self.depth = 0

    def emit(self, op, *args):
        if self.baking:
            raise Invalid("Wave functions may only use numeric math and their two inputs.")
        key = (op, *args, self.out is not None and op in VOICE)
        share = op in PURE | VOICE | GLOBAL | {"const"}
        if share and key in self.cache:
            return self.cache[key]
        if len(self.nodes) >= 65535:
            raise Invalid("Limit the graph to 65535 nodes. Bake static harmonics into a wavetable.")
        ref = Signal(len(self.nodes))
        self.nodes.append([op, *args])
        if share:
            self.cache[key] = ref
        return ref

    def index(self, arg):
        return arg.i if isinstance(arg, Signal) else self.emit("const", number(arg)).i

    def numeric(self, fn, args):
        def finite(v):
            if type(v) not in (int, float) or not -1.0e50 <= v <= 1.0e50:
                raise Invalid("Non-finite value in numeric function.")
            return v

        # Run an entire table through each math operator. The AST is traversed
        # once per shape and local subexpressions are shared across its frames.
        if not any(isinstance(a, list) for a in args):
            return finite(fn(*(finite(a) for a in args)))
        self.wave_budget -= max(len(a) for a in args if isinstance(a, list))
        if self.wave_budget < 0:
            raise Invalid("Simplify numeric wavetable formulas or reuse a shape.")
        inputs = (a if isinstance(a, list) else repeat(finite(a)) for a in args)
        return [finite(v) for v in map(fn, *inputs)]

    def binary(self, op, a, b):
        if type(op) not in BIN:
            raise Invalid("Unsupported arithmetic.")
        name, fn = BIN[type(op)]
        if self.baking:
            return self.numeric(fn, [a, b])
        if not isinstance(a, Signal) and not isinstance(b, Signal):
            return number(fn(number(a), number(b)))
        return self.emit(name, self.index(a), self.index(b))

    def call(self, name, args, kw):
        if name in self.functions:
            if self.depth >= 6:
                raise Invalid("Use at most six levels of helper calls.")
            func = self.functions[name]
            keys = [arg.arg for arg in func.args.args]
            vals = bind(name, args, kw, (" ".join(keys), ()))
            outer = self.env
            self.env = dict(outer, **dict(zip(keys, vals)))
            self.depth += 1
            try:
                for line in func.body[:-1]:
                    self.statement(line)
                return self.expr(func.body[-1].value)
            finally:
                self.depth -= 1
                self.env = outer
        if name == "wavetable" and not self.baking:
            hz, pos, func = bind(name, args, kw, ("hz position shape", ()))
            if not isinstance(func, str) or func not in self.functions:
                raise Invalid("Use wavetable(freq, position, shape) with a two-argument Python function.")
            if func not in self.tables:
                if len(self.tables) >= 128:
                    raise Invalid("Use up to 128 morphing tables.")
                self.baking = True
                try:
                    phases = [i / 256 for i in range(256)] * FRAMES
                    morphs = [i / (FRAMES - 1) for i in range(FRAMES) for _ in range(256)]
                    table = self.call(func, [phases, morphs], {})
                    if not isinstance(table, list):
                        raise Invalid("Wave shape must depend on phase.")
                    self.tables[func] = synthesize_table(table)
                finally:
                    self.baking = False
            return self.emit(
                "wavetable", self.index(hz), self.index(pos), self.index(list(self.tables).index(func))
            )
        if name not in ARGUMENTS:
            raise Invalid(f"Unknown function {name}. Use the supplied signal functions.")
        vals = bind(name, args, kw, ARGUMENTS[name])
        if name == "lookup" and isinstance(vals[1], Points):
            pos, points, _ = vals
            if len(points) < 2 or len(args) > 2 or "size" in kw:
                raise Invalid("Use lookup(position, points) with at least two values.")
            if self.baking or not isinstance(pos, Signal):

                def interpolate(value):
                    x = max(0.0, min(1.0, value)) * (len(points) - 1)
                    left = min(int(x), len(points) - 2)
                    return points[left] + (points[left + 1] - points[left]) * (x - left)

                return self.numeric(interpolate, [pos])
            self.budget -= len(points)
            if points not in self.curves:
                if len(self.curves) >= 128:
                    raise Invalid("Reuse a lookup curve.")
                self.curves[points] = base64.b64encode(array.array("f", points).tobytes()).decode("ascii")
            return self.emit("lookup", self.index(pos), self.index(list(self.curves).index(points)))
        if self.baking:
            funcs = {
                "sin": math.sin,
                "cos": math.cos,
                "sqrt": math.sqrt,
                "pow": math.pow,
                "tanh": math.tanh,
                "exp": math.exp,
                "log": math.log,
                "floor": math.floor,
                "abs": abs,
                "min": min,
                "max": max,
                "fract": lambda x: x % 1,
                "fold": lambda x: 1 - 4 * abs((x + 1) / 4 % 1 - 0.5),
                "mix": lambda a, b, c: a + (b - a) * c,
                "clip": lambda x, a, b: max(a, min(b, x)),
                "less": lambda a, b: int(a < b),
                "choose": lambda t, a, b: a if t else b,
                "pow2": lambda a: 2.0**a,
            }
            if name not in funcs:
                raise Invalid("Only numeric math is available inside wavetable shapes.")
            return self.numeric(funcs[name], vals)
        if name in ("knob", "slider", "switch"):
            title, default, cc = vals
            if (
                not isinstance(title, str)
                or not re.fullmatch(r"[A-Za-z0-9 +/#%().-]{1,18}", title)
                or not title.strip()
            ):
                raise Invalid("Use short English control names (1 to 18 characters).")
            if len(self.controls) >= 32 or title.lower() in {c["name"].lower() for c in self.controls}:
                raise Invalid("Give up to 32 controls unique names.")
            if not 0 <= number(default) <= 1:
                raise Invalid(f"{title} needs a 0 to 1 default.")
            if name == "switch":
                default = int(default >= 0.5)
            if cc is not None:
                if not 2 <= number(cc) <= 119 or cc in (7, 64) or int(cc) != cc:
                    raise Invalid("Use a free CC between 2 and 119, excluding 7 and 64.")
                if any(c["cc"] == cc for c in self.controls):
                    raise Invalid("Assign each CC to one control.")
            self.controls.append({"kind": name, "name": title, "default": default, "cc": int(cc or 0)})
            return self.emit("control", len(self.controls) - 1)
        if name == "lookup":
            pos, func, size = vals
            if (
                not isinstance(func, str)
                or func not in self.functions
                or not 2 <= number(size) <= 16384
                or size != int(size)
            ):
                raise Invalid("Supply a numeric lookup function and 2 to 16384 points.")
            key = (func, int(size))
            if key not in self.curves:
                if len(self.curves) >= 128:
                    raise Invalid("Reuse a lookup curve.")
                self.baking = True
                try:
                    result = self.call(func, [[i / (size - 1) for i in range(int(size))]], {})
                    if not isinstance(result, list):
                        raise Invalid("The lookup must vary with position.")
                    self.curves[key] = base64.b64encode(array.array("f", result).tobytes()).decode("ascii")
                finally:
                    self.baking = False
            return self.emit("lookup", self.index(pos), self.index(list(self.curves).index(key)))
        if name == "convolve":
            if not self.out or self.impulse:
                raise Invalid("Use convolve once after output.")
            wet, shape, duration = vals
            if (
                not isinstance(shape, str)
                or shape not in self.functions
                or not 0.00002 <= number(duration) <= 2
            ):
                raise Invalid("Supply a response function of time and side, and up to two seconds.")
            count = max(1, round(duration * 48000))
            self.baking = True
            try:
                t = [i / 48000 for i in range(count)]
                sides = [self.call(shape, [t, c], {}) for c in (0, 1)]
                if any(not isinstance(x, list) or len(x) != count for x in sides):
                    raise Invalid("Vary the impulse over time.")
                peak = max(max(map(abs, w)) for w in sides)
                if peak < 1.0e-10:
                    raise Invalid("Silent impulse.")
                samples = array.array("h", (round(32760 * y / peak) for pair in zip(*sides) for y in pair))
                self.impulse = base64.b64encode(samples.tobytes()).decode("ascii")
            finally:
                self.baking = False
            self.effects.append([name, self.index(wet)])
            return None
        if name == "material":
            from partials import MATERIAL_BYTES, material

            if len(self.materials) >= 16:
                raise Invalid("Reuse a material or create up to 16 banks.")
            shape, count, decay, spread, stiffness, *functions = vals[:8]
            axes = vals[8:]
            if any(x is not None and not isinstance(x, Points) for x in axes):
                raise Invalid("Use numeric lists for keys, forces and times.")
            if any(
                not isinstance(f, str) or f not in self.functions
                for f in [shape] + [v for v in functions if v is not None]
            ):
                raise Invalid("Supply your own numeric response function, not a material name.")
            # A live decay scale changes the clock rate, never the oscillator
            # frequency. Integrating rate avoids a discontinuity on automation.
            if isinstance(decay, Signal):
                speed = self.binary(ast.Div(), 1, self.call("clip", [decay, 0.01, 64], {}))
                self.clocks[len(self.materials)] = self.call("integrate", [speed], {})
                decay = 1
            if any(isinstance(x, Signal) for x in (count, spread, stiffness)):
                raise Invalid(
                    "Fix partial count, spread and stiffness when building material. Use live hz, force or time in modes."
                )
            self.baking = True
            try:
                self.materials.append(
                    material(
                        self.call,
                        shape,
                        number(count),
                        number(decay),
                        number(spread),
                        number(stiffness),
                        *functions,
                        *axes,
                        remaining=MATERIAL_BYTES
                        - sum(len(item) // 4 * 3 - item.count("=") for item in self.materials),
                    )
                )
            finally:
                self.baking = False
            return len(self.materials) - 1
        if name == "modes":
            hz, force, bank, part, side, clock = vals
            if not (
                0 <= number(bank) < len(self.materials)
                and bank == int(bank)
                and number(side) in (0, 1)
                and number(part) in (-1, 0, 1, 2, 3)
            ):
                raise Invalid(
                    "modes(hz,force,material,part,side) expects a material, part 0..3 and side 0..1."
                )
            indices = range(4) if part == -1 else [int(part)]
            if clock is None:
                clock = self.clocks.get(int(bank))
            result = 0
            for i in indices:
                inputs = [self.index(hz), self.index(force), self.index(bank * 8 + side * 4 + i)]
                node = (
                    self.emit("resonances", *inputs)
                    if clock is None
                    else self.emit("timed_modes", *inputs, self.index(clock))
                )
                result = self.binary(ast.Add(), result, node) if isinstance(result, Signal) else node
            return result
        if name == "oversample":
            if self.factor is not None or number(vals[0]) not in (1, 2, 4):
                raise Invalid("Call oversample once with 1, 2 or 4.")
            self.factor = int(vals[0])
            return None
        if name == "minimum_gate":
            if self.minimum is not None or self.out:
                raise Invalid("Call minimum_gate(seconds) once before output.")
            self.minimum = self.index(vals[0])
            return None
        if name == "band":
            hz, part, side, slot, hold = vals
            if not (0 <= number(part) < 5 and part == int(part) and number(side) in (0, 1)):
                raise Invalid("band(hz, part, side, slot) expects a part 0..4 and side 0 or 1.")
            if (
                not 0 <= number(slot) < min(4, len(self.references))
                or slot != int(slot)
                or "spectrum" not in self.references[int(slot)]
            ):
                raise Invalid("This sound lacks full-band spectra. Attach a new sound or use resynth.")
            return self.emit(
                "spectrum", self.index(hz), self.index(part + 5 * side + 10 * slot), self.index(hold)
            )
        if name in ("resynth", "partial", "strength", "residual", "contour", "sample", "sample_at"):
            slot = number(vals[2 if name in ("resynth", "partial", "strength") else 1])
            if slot != int(slot) or not 0 <= slot < min(len(self.references), 4):
                raise Invalid("Use an attached reference slot, numbered from zero.")
            if name == "strength" and "spectrum" not in self.references[int(slot)]:
                raise Invalid("Attach audio for full spectral resolution.")
            if name == "residual" and "residual" not in self.references[int(slot)]:
                raise Invalid("This older sound lacks noise data. Shape noise() with filters instead.")
            if name.startswith("sample") and "pcm" not in self.references[int(slot)]:
                raise Invalid("This stored reference supports resynthesis only. Use resynth.")
            if name.startswith("sample"):
                side = number(vals.pop())
                if side not in (-1, 0, 1):
                    raise Invalid("Use -1 for mid, 0 for left or 1 for right.")
                vals[1] = slot + 4 * (side + 1)
        if name in ("tap", "send", "history", "remember"):
            slot = number(vals[0])
            limit = (4 if self.out is not None else 32) if name in ("tap", "send") else 128
            if slot != int(slot) or not 0 <= slot < limit:
                raise Invalid("Use a constant memory slot in range.")
            if name in ("remember", "send"):
                self.writes.append(len(self.nodes))
                ref = self.emit(name, *(self.index(a) for a in vals))
                self.writes[-1] = ref.i
                return ref
        if name == "performance":
            if self.performance is not None:
                raise Invalid("Call performance once.")
            count, legato, *dynamic = vals
            if not 1 <= number(count) <= 128 or count != int(count) or number(legato) not in (0, 1):
                raise Invalid("Choose 1 to 128 voices and legato 0 or 1.")
            self.performance = [int(count), int(legato), *(self.index(v) for v in dynamic)]
            return None
        if name == "dry":
            if self.direct or self.out:
                raise Invalid("Call dry(signal) once before output.")
            self.direct = [self.index(vals[0]), self.index(vals[0] if vals[1] is None else vals[1])]
            return None
        if name == "output":
            if self.out is not None:
                raise Invalid("Call output once.")
            if vals[1] is None:
                vals[1] = vals[0]
            self.out = [self.index(a) for a in vals]
            self.boundary = len(self.nodes)
            return None
        if name in FX:
            if name == "stereo" and self.out is None:
                raise Invalid("Call stereo after output.")
            if name in {fx[0] for fx in self.effects}:
                raise Invalid(f"Use only one {name} on the master.")
            self.effects.append([name, *(self.index(a) for a in vals)])
            return None
        return self.emit(name, *(self.index(a) for a in vals))

    def tick(self):
        self.budget -= 1
        if self.budget < 0:
            raise Invalid("Patch exceeds the construction budget.")

    def expr(self, e):
        self.tick()
        if isinstance(e, ast.List):
            if self.baking or not 1 <= len(e.elts) <= 16384:
                raise Invalid("Declare 1 to 16384 numeric points outside the shape function.")
            return Points(number(self.expr(x)) for x in e.elts)
        if isinstance(e, ast.Tuple) and 1 <= len(e.elts) <= 32:
            values = tuple(self.expr(x) for x in e.elts)
            if any(isinstance(x, tuple) for x in values):
                raise Invalid("Use a flat tuple for parallel signal paths.")
            return values
        if isinstance(e, ast.Subscript) and not isinstance(e.slice, ast.Slice):
            items = self.expr(e.value)
            index = number(self.expr(e.slice))
            if not isinstance(items, tuple) or index != int(index) or not -len(items) <= index < len(items):
                raise Invalid("Use a fixed in-range index or lookup(position, points).")
            return items[int(index)]
        if isinstance(e, ast.Name):
            if e.id in self.functions:
                return e.id
            if e.id in ("left", "right") and not self.out:
                raise Invalid("left and right are master signals. Use them after output.")
            if e.id in self.env:
                return self.env[e.id]
            if e.id in GLOBAL | VOICE:
                return self.emit(e.id)
            raise Invalid(f"Unknown name {e.id}.")
        if isinstance(e, ast.Constant):
            if isinstance(e.value, str):
                return e.value
            return int(e.value) if isinstance(e.value, bool) else number(e.value)
        if (
            isinstance(e, ast.Compare)
            and len(e.ops) == 1
            and isinstance(e.ops[0], (ast.Lt, ast.Gt, ast.LtE, ast.GtE, ast.Eq, ast.NotEq))
        ):
            a, b = self.expr(e.left), self.expr(e.comparators[0])
            op = type(e.ops[0])
            if not self.baking and not isinstance(a, Signal) and not isinstance(b, Signal):
                return int(
                    {
                        ast.Lt: operator.lt,
                        ast.Gt: operator.gt,
                        ast.LtE: operator.le,
                        ast.GtE: operator.ge,
                        ast.Eq: operator.eq,
                        ast.NotEq: operator.ne,
                    }[op](number(a), number(b))
                )
            reverse = op in (ast.Gt, ast.LtE)
            result = self.call("less", [b, a] if reverse else [a, b], {})
            if op in (ast.Eq, ast.NotEq):
                result = self.binary(ast.Add(), result, self.call("less", [b, a], {}))
            return self.binary(ast.Sub(), 1, result) if op in (ast.Eq, ast.LtE, ast.GtE) else result
        if isinstance(e, ast.IfExp):
            test = self.expr(e.test)
            if not self.baking and not isinstance(test, Signal):
                return self.expr(e.body if number(test) else e.orelse)
            return self.call("choose", [test, self.expr(e.body), self.expr(e.orelse)], {})
        if isinstance(e, ast.BinOp):
            return self.binary(e.op, self.expr(e.left), self.expr(e.right))
        if isinstance(e, ast.UnaryOp) and isinstance(e.op, (ast.UAdd, ast.USub)):
            a = self.expr(e.operand)
            return a if isinstance(e.op, ast.UAdd) else self.binary(ast.Mult(), -1, a)
        if isinstance(e, ast.Call) and isinstance(e.func, ast.Name) and all(k.arg for k in e.keywords):
            return self.call(
                e.func.id, [self.expr(x) for x in e.args], {k.arg: self.expr(k.value) for k in e.keywords}
            )
        raise Invalid(f"Unsupported expression {type(e).__name__}.")

    def statement(self, s):
        self.tick()
        if isinstance(s, ast.Expr):
            self.expr(s.value)
        elif isinstance(s, ast.If) and not self.baking:
            condition = self.expr(s.test)
            if isinstance(condition, Signal):
                raise Invalid("Use a conditional expression or choose() for a real-time signal.")
            for line in s.body if number(condition) else s.orelse:
                self.statement(line)
        elif isinstance(s, ast.Assign) and all(isinstance(t, ast.Name) for t in s.targets):
            value = self.expr(s.value)
            for name in s.targets:
                self.env[name.id] = value
        elif isinstance(s, ast.Assign) and len(s.targets) == 1 and isinstance(s.targets[0], ast.Tuple):
            targets = s.targets[0].elts
            values = self.expr(s.value)
            if (
                not isinstance(values, tuple)
                or len(targets) != len(values)
                or not all(isinstance(t, ast.Name) for t in targets)
            ):
                raise Invalid("Assign matching tuples of names and expressions.")
            for name, value in zip(targets, values):
                self.env[name.id] = value
        elif isinstance(s, ast.AugAssign) and isinstance(s.target, ast.Name):
            self.env[s.target.id] = self.binary(s.op, self.expr(s.target), self.expr(s.value))
        elif (
            isinstance(s, ast.For)
            and isinstance(s.target, ast.Name)
            and not s.orelse
            and isinstance(s.iter, ast.Call)
            and isinstance(s.iter.func, ast.Name)
            and s.iter.func.id == "range"
            and 1 <= len(s.iter.args) <= 3
            and not s.iter.keywords
        ):
            seq = range(*(int(number(self.expr(n))) for n in s.iter.args))
            if len(seq) > 4096:
                raise Invalid("Use at most 4096 iterations per loop.")
            for i in seq:
                self.env[s.target.id] = i
                for line in s.body:
                    self.statement(line)
        elif (
            isinstance(s, ast.FunctionDef)
            and not self.depth
            and not s.decorator_list
            and isinstance(s.body[-1], ast.Return)
            and not s.args.defaults
            and not s.args.kwonlyargs
            and not s.args.posonlyargs
            and not s.args.kwarg
            and not s.args.vararg
            and s.name not in ARGUMENTS
        ):
            self.functions[s.name] = s
        else:
            raise Invalid(f"Unsupported statement {type(s).__name__}.")

    def validate(self, experiment=False):
        if not self.out or not (0 if experiment else 4) <= len(self.controls) <= 32:
            raise Invalid("Call output once and use four to 32 controls.")
        if self.performance is None:
            self.call("performance", [], {})
        reachable = set(
            self.out
            + self.direct
            + self.writes
            + self.performance[2:]
            + [i for effect in self.effects for i in effect[1:]]
        )
        if self.minimum is not None:
            reachable.add(self.minimum)
        local = set()
        for i, (op, *args) in enumerate(self.nodes):
            if op in VOICE or (
                op not in {"const", "control"} | GLOBAL and (op not in PURE or any(j in local for j in args))
            ):
                local.add(i)
        post = {i for i in local if i >= self.boundary}
        for i in post:
            if set(self.nodes[i][1:]).intersection(local - post):
                raise Invalid("After output, use left and right instead of per-note signals.")
        if post and not any(e[0] == "stereo" for e in self.effects):
            raise Invalid("Route master signals with stereo(left,right).")
        if local.intersection(self.performance[2:]):
            raise Invalid("Performance settings must be global.")
        for effect in self.effects:
            if effect[0] == "stereo":
                if set(effect[1:]).intersection(local - post):
                    raise Invalid("Use left and right as the stereo bus inputs.")
                continue
            if local.intersection(effect[1:]):
                raise Invalid(f"{effect[0]} arguments must be global. Use controls or constants.")
        if not local.intersection(self.out[:2]):
            raise Invalid("Use a pitched or time-varying voice source.")
        for i in reversed(range(len(self.nodes))):
            op, *args = self.nodes[i]
            if op == "control" and i not in reachable and not experiment:
                raise Invalid(f"Connect {self.controls[args[0]]['name']} to the sound.")
            if i in reachable and op not in ("control", "const"):
                reachable.update(args)
        return reachable


def compile_patch(source, name, about="", reference=None, tags=None, *, experiment=False):
    if not isinstance(source, str) or len(source.encode("utf-8")) > 65536:
        raise Invalid("Limit patch source to 64 KB.")
    if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z0-9 +/#%().'-]{1,36}", name.strip()):
        raise Invalid("Use a short English patch name.")
    tags = tags or ["Synth"]
    if (
        not isinstance(tags, list)
        or not 1 <= len(tags) <= 8
        or any(
            not isinstance(tag, str) or not re.fullmatch(r"[A-Za-z0-9 /+#-]{1,22}", tag) or not tag.strip()
            for tag in tags
        )
    ):
        raise Invalid("Use 1 to 8 short English tags.")
    graph = Builder(reference)
    line = None
    try:
        for line in ast.parse(source, mode="exec").body:
            graph.statement(line)
        used = graph.validate(experiment)
    except (Invalid, ArithmeticError, TypeError, SyntaxError, ValueError, RecursionError) as error:
        raise Invalid(
            f"Line {getattr(error, 'lineno', None) or getattr(line, 'lineno', 1)}. {error}"
        ) from None
    remap = {index: n for n, index in enumerate(sorted(used))}
    nodes = []
    for i in sorted(used):
        op, *args = graph.nodes[i]
        nodes.append([op, *(args if op in ("control", "const") else [remap[j] for j in args])])
    patch = {
        "version": 1,
        "name": name.strip(),
        "about": about[:160],
        "source": source,
        "tags": list(dict.fromkeys(tags)),
        "controls": graph.controls,
        "values": [c["default"] for c in graph.controls],
        "performance": graph.performance[:2] + [remap[i] for i in graph.performance[2:]],
        "boundary": sum(i < graph.boundary for i in used),
        "nodes": nodes,
        "out": [remap[i] for i in graph.out],
        "direct": [remap[i] for i in graph.direct],
        "fx": [[e[0], *(remap[i] for i in e[1:])] for e in graph.effects],
        "master": 0.75,
    }
    if graph.minimum is not None:
        patch["minimum"] = remap[graph.minimum]
    if graph.factor:
        patch["oversampling"] = graph.factor
    if graph.curves:
        patch["curves"] = list(graph.curves.values())
    if graph.impulse:
        patch["impulse"] = graph.impulse
    if graph.materials:
        patch["materials"] = graph.materials
    used_refs, raw, banks, active = set(), set(), set(), set()
    for op, *args in nodes:
        if op == "spectrum":
            slot = int(nodes[args[1]][1]) // 10
            used_refs.add(slot)
            banks.add(slot)
            active.add(slot)
        if op in ("resynth", "strength", "partial", "residual", "contour", "sample", "sample_at"):
            slot = int(nodes[args[2 if op in ("resynth", "partial", "strength") else 1]][1])
            if op.startswith("sample"):
                slot %= 4
            used_refs.add(slot)
            if op in ("partial", "strength") and "spectrum" in graph.references[slot]:
                banks.add(slot)
            if op.startswith("sample"):
                raw.add(slot)
    patch["sources"] = []
    for i in range(max(used_refs, default=-1) + 1):
        ref = graph.references[i]
        keep = {"root", "confidence", "duration", "attack", "centroid", "levels", "residual", "partials"}
        if i in raw:
            keep.add("pcm")
            if "full" in ref:
                full = array.array("f", base64.b64decode(ref["full"], validate=True))
                pcm = array.array("h", (max(-32768, min(32767, round(s * 32768))) for s in full))
                ref = dict(ref, pcm=base64.b64encode(pcm.tobytes()).decode("ascii"))
            if "channels" in ref:
                keep.add("channels")
        if i in banks:
            keep.update(("spectrum", "key", "tuning"))
        patch["sources"].append({key: v for key, v in ref.items() if key in keep})
    if 0 in active:
        patch["rootKey"] = graph.references[0]["key"]
    patch["tables"] = list(graph.tables.values())
    return patch


def slot_map(controls, previous):
    """Match identity first, then CC, then surviving slots for renamed controls."""
    names = {c["name"].casefold(): i for i, c in enumerate(previous)}
    matched = [names.get(c["name"].casefold()) for c in controls]
    ccs = {c["cc"]: i for i, c in enumerate(previous) if c.get("cc")}
    for i, c in enumerate(controls):
        cc = ccs.get(c.get("cc"))
        if matched[i] is None and cc is not None and cc not in matched:
            matched[i] = cc
    for i, v in enumerate(matched):
        if v is None and i < len(previous) and i not in matched:
            matched[i] = i
    remaining = iter(i for i in range(len(previous)) if i not in matched)
    return [x if x is not None else next(remaining, None) for x in matched]


def preserve_slots(patch, current, *, keep_values=True):
    """Keep the sound a player has actually dialed in, independently of new defaults."""
    previous = current.get("controls") or []
    ui = patch["controls"]
    matches = slot_map(ui, previous)
    order = [slot if slot is not None and slot < len(ui) else None for slot in matches]
    unused = iter(i for i in range(len(ui)) if i not in order)
    order = [next(unused) if i is None else i for i in order]
    for node in patch["nodes"]:
        if node[0] == "control":
            node[1] = order[node[1]]
    if keep_values:
        positions = current.get("values", [])
        for i, slot in enumerate(matches):
            if slot is None or slot >= len(positions):
                continue
            old = previous[slot]
            if (old["kind"] == "switch") != (ui[i]["kind"] == "switch"):
                continue
            patch["values"][i] = positions[slot]
    for field in ("values", "controls"):
        patch[field] = [value for _, value in sorted(zip(order, patch[field]))]


def set_requested_positions(patch, changes):
    """Only this explicit field can move an existing control during a code revision."""
    names = {c["name"].casefold(): i for i, c in enumerate(patch["controls"])}
    seen = set()
    for change in changes:
        slot = names.get(change["name"].casefold())
        value = number(change["value"])
        if slot is None or slot in seen or (value != -1 and not 0 <= value <= 1):
            raise Invalid("Name an existing control once with a value in 0..1, or -1 to reset it.")
        c = patch["controls"][slot]
        if value == -1:
            value = c["default"]
        patch["values"][slot] = int(value >= 0.5) if c["kind"] == "switch" else value
        seen.add(slot)
