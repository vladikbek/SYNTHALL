"""Build the offline bank into the instrument so hosts never need a worker to scan it."""

import json
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "python"))
from patch import compile_patch  # noqa: E402

bank = []
for f in sorted((root / "patches").glob("*.py")):
    title, about, tags, source = f.read_text(encoding="utf8").split("\n", 3)
    bank.append(compile_patch(source.strip(), title[2:], about[2:], tags=tags[2:].split(", ")))
    bank[-1]["coverFile"] = f.stem + ".jpg"
text = json.dumps({"patches": bank}, separators=(",", ":"), allow_nan=False)
# Avoid compiler string length limits even with many morphing tables.
pieces = [str(x) for x in text.encode("utf8")]
lines = [",".join(pieces[i : i + 32]) for i in range(0, len(pieces), 32)]
Path(sys.argv[1]).write_text("static constexpr unsigned char bankData[] = {\n" + ",\n".join(lines) + ",0};\n")
