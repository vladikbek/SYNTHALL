"""Assemble a deterministic, reviewable system prefix and the live compiler signatures."""

import zipimport
from patch import ARGUMENTS, GLOBAL, VOICE


def load_guide():
    if isinstance(__loader__, zipimport.zipimporter):
        return __loader__.get_data("designer.md").decode("utf-8")
    from pathlib import Path

    return (Path(__file__).resolve().parents[1] / "docs/designer.md").read_text(encoding="utf-8")


def signatures():
    for name, (arguments, defaults) in sorted(ARGUMENTS.items()):
        fields = arguments.split()
        first = len(fields) - len(defaults)
        for i, value in enumerate(defaults):
            if value is not None:
                fields[first + i] += "=" + str(value)
            else:
                fields[first + i] = "[" + fields[first + i] + "]"
        yield name + "(" + ", ".join(fields) + ")"
    yield "wavetable(hz, position, shape)"
    yield "lookup(position, points)"


def manual():
    # Keep transport, current programs, tools' results and requests out of this prefix.
    guide = load_guide().strip()
    return "\n".join(
        (
            guide,
            "",
            "## Compiler index",
            "",
            "Generated from the compiler. Brackets around a name mean the argument may be omitted.",
            "Leave such arguments out or pass their declared type. Do not pass None to the graph.",
            "Global signals are " + ", ".join(sorted(GLOBAL)) + ".",
            "Per-voice signals are " + ", ".join(sorted(VOICE - {"left", "right"})) + ".",
            "The stereo bus provides left and right after output. Its own age is t.",
            "",
            *signatures(),
            "",
        )
    )


INSTRUCTIONS = manual()
