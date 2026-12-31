"""Compile legacy patches for the external test host only."""

import json
import base64
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "python"))
from patch import compile_patch  # noqa: E402

bank = []
for f in sorted((root / "tests" / "fixtures").glob("*.py")):
    title, about, tags, source = f.read_text(encoding="utf8").split("\n", 3)
    bank.append(compile_patch(source.strip(), title[2:], about[2:], tags=tags[2:].split(", ")))
bank[0]["art"] = base64.b64encode((root / "tests/fixtures/prism.jpg").read_bytes()).decode()
# A sustained voice exposes stale held notes that a decaying pluck can hide.
for kind in ("mono", "poly", "clock"):
    source = """performance(1,legato=1,glide=.04)
tone = knob("Tone", .42)
width = knob("Width", .5)
touch = knob("Touch", .14)
release = slider("Release", .1)
x = sine(freq, .125)*(.25+.35*tone + touch*vel)
output(x,x*width*1.5,attack=.001,sustain=1,release=.003+.03*release,gain=.6)
"""
    if kind == "poly":
        source = source.replace("performance(1,legato=1,glide=.04)", "performance(12)")
    if kind == "clock":
        source = source.replace(
            "output(x,", "x = x*(.6+.2*sync(.5)+.08*bar_phase+.01*bar_beats+.03*playing)\noutput(x,"
        )
    bank.append(compile_patch(source, kind.title()))
for depth in ("12", "tone * 24"):
    program = bank[9]["source"].replace("performance(12)", "")
    program += f"\nperformance(12, bend={depth})\n"
    bank.append(compile_patch(program, "Bend range"))
text = json.dumps({"patches": bank}, separators=(",", ":"), allow_nan=False)
# Avoid compiler string length limits even with many morphing tables.
pieces = [str(x) for x in text.encode("utf8")]
lines = [",".join(pieces[i : i + 32]) for i in range(0, len(pieces), 32)]
Path(sys.argv[1]).write_text(
    "static constexpr unsigned char fixtureData[] = {\n" + ",\n".join(lines) + ",0};\n"
)
