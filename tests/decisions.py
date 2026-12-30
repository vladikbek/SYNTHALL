"""Make publication and gesture preservation deterministic, without contacting a model."""

import json
import unittest

from offline import BASIC, request
from patch import Invalid, compile_patch
from provider import ProviderError, REVIEW_SCHEMA
from review import author
from session import Session
from worker import candidate


def changed_program():
    lines = (
        BASIC.replace('knob("Tone",.45)', 'slider("Tone",.98)')
        .replace('slider("Release",.38)', 'slider("Release",.86)')
        .splitlines()
    )
    lines[1], lines[3] = lines[3], lines[1]
    return "\n".join(lines)


def proposal(source, **kw):
    return dict(
        intent="edit",
        name="Signal",
        about="Soft attack",
        source=source,
        referenceUse="none",
        tags=["Keys", "Soft", "Wide"],
        reply="Updated",
        requestedControls=4,
        auditionKey=60,
        controlChanges=[],
        **kw,
    )


def decision(action, source="", feedback=""):
    return dict(
        decision=action, source=source, feedback=feedback, reply="Reviewed", controlChanges=[], auditionKey=60
    )


class Responses:
    modalities = ["audio"]

    def __init__(self, packets):
        self.packets = iter(packets)
        self.auditions = []

    def generate(self, text, media, schema=None, client_id=None):
        if schema is REVIEW_SCHEMA:
            self.auditions.append(media[0]["key"])
        item = next(self.packets)
        if isinstance(item, Exception):
            raise item
        return json.dumps(item() if callable(item) else item)


class Decisions(unittest.TestCase):
    def setUp(self):
        self.current = compile_patch(BASIC, "Signal")
        self.current["values"] = [0.63, 0.08, 0.25, 0.95]
        self.messages = []
        self.session = Session({}, self.record)
        self.session.lab = type("Scratch", (), {})()
        self.rendered = []

    def record(self, stage, **kwargs):
        self.messages.append((stage, kwargs))

    def build(self, obj, previous):
        if obj["source"] == "broken":
            raise Invalid("Malformed graph")
        p = {"source": obj["source"]}
        self.rendered.append(p)
        return (
            {"patch": p, "reply": "Draft"},
            {"issues": ["An observation"]},
            [{"key": p["source"], "type": "audio"}],
        )

    def run_loop(self, packets):
        self.server = Responses(packets)
        return author(self.server, self.session, "Make a change", [], self.build, self.record, lambda _: None)

    def test_approved_exact_render_after_seven_revisions(self):
        values = [proposal("v0")] + [decision("revise", f"v{i}", "Another test") for i in range(1, 8)]
        result = self.run_loop(values + [decision("ready")])
        self.assertEqual(result["auditions"], 8)
        self.assertEqual(self.server.auditions, [f"v{i}" for i in range(8)])
        self.assertIs(result["patch"], self.rendered[-1])
        self.assertEqual(result["patch"]["source"], "v7")

    def test_change_hidden_in_approval_requires_new_audition(self):
        result = self.run_loop([proposal("one"), decision("ready", "two"), decision("ready")])
        self.assertEqual(self.server.auditions, ["one", "two"])
        self.assertEqual(result["patch"]["source"], "two")

    def test_steer_invalidates_an_approval(self):
        def steer():
            self.session.followups.append("Keep the attack")
            return decision("ready")

        result = self.run_loop([proposal("before"), steer, proposal("after"), decision("ready")])
        self.assertEqual(result["patch"]["source"], "after")
        self.assertEqual(self.server.auditions, ["before", "after"])

    def test_error_or_cancel_never_commits(self):
        with self.assertRaises(ProviderError):
            self.run_loop([proposal("before"), ProviderError("timeout", "Interrupted")])
        result = self.run_loop([proposal("before"), decision("needs_input")])
        self.assertNotIn("patch", result)
        with self.assertRaises(ProviderError):
            self.run_loop([proposal("broken")] * 3)

    def test_invalid_revision_has_to_be_repaired(self):
        result = self.run_loop(
            [proposal("first"), decision("revise", "broken"), proposal("fixed"), decision("ready")]
        )
        self.assertEqual(self.server.auditions, ["first", "fixed"])
        self.assertEqual(result["patch"]["source"], "fixed")

    def test_patch_defaults_are_not_gestures(self):
        p = candidate(proposal(changed_program()), self.current, [], False)
        self.assertEqual(p["values"], self.current["values"])
        self.assertEqual(p["controls"][0]["default"], 0.98)
        self.assertEqual([c["name"] for c in p["controls"]], [c["name"] for c in self.current["controls"]])
        q = request("compile", source=changed_program(), previous=self.current)
        self.assertEqual(q["patch"]["values"], p["values"])
        self.assertIn("full", request("listen", patch=p))

    def test_rename_and_insert(self):
        src = (
            changed_program()
            .replace("Room", "Ambience")
            .replace("output(lp(x,", 'x=x*knob("Extra",.47)\noutput(lp(x,')
        )
        obj = proposal(src)
        obj["requestedControls"] = 5
        p = candidate(obj, self.current, [], False)
        self.assertEqual(p["values"], self.current["values"] + [0.47])
        self.assertEqual(p["controls"][3]["name"], "Ambience")

    def test_explicit_change_and_new_sound(self):
        obj = proposal("current()")
        obj["controlChanges"] = [dict(name="Tone", value=0.13), dict(name="Room", value=-1)]
        p = candidate(obj, self.current, [], False)
        self.assertEqual(p["values"], [0.13, 0.08, 0.25, 0.18])
        self.assertEqual(self.current["values"], [0.63, 0.08, 0.25, 0.95])
        self.assertEqual(p["source"], self.current["source"])
        obj["controlChanges"] = [dict(name="Room", value=2)]
        with self.assertRaises(Invalid):
            candidate(obj, self.current, [], False)
        self.assertEqual(
            candidate(dict(proposal(BASIC), intent="design"), self.current, [], False)["values"],
            [0.45, 0.4, 0.38, 0.18],
        )

    def test_instrument_can_use_numeric_results_only(self):
        obj = proposal(BASIC)
        obj["referenceUse"] = "resynthesis"
        self.assertEqual(candidate(obj, self.current, [dict(root=220, duration=1)], True)["sources"], [])

    def test_narrow_key_range_is_not_a_compilation_error(self):
        src = BASIC.replace("output(lp(x,", "output(lp(x*(note==67),")
        reply = request("compile", source=src)
        self.assertIn("patch", reply)
        self.assertTrue(reply["observations"])
        sound = request("listen", patch=reply["patch"], key=67)
        self.assertGreater(sound["measurements"]["peak_db"], -45)


if __name__ == "__main__":
    unittest.main(verbosity=2)
