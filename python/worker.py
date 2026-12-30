"""Private, line-framed editor IPC. No network listener or persisted conversation."""

import json
import os
import base64
import time
import re
import signal
import sys

from analyze import summary
import listening
import audition as ears
from patch import compile_patch, Invalid, preserve_slots, set_requested_positions, slot_map
from provider import Conversation, ProviderError, Server, run_login
from review import author
from context import reference_identity
import session as events
from brief import INSTRUCTIONS
from session import Session
from lab import Lab


def clean(text, length=340):
    text = re.sub(r"[\u2013\u2014\u2022\u00b7]", "-", str(text))
    return re.sub(r"[\U0001F000-\U0001FAFF\u2600-\u27bf\ufe0f]", "", text).strip()[:length]


def progress(stage):
    # Closed vocabulary only. The host never displays model internals or stderr.
    events.activity("stage/" + stage)


def audio_input(pcm, label):
    return listening.wav(listening.decode(pcm), label)


def transcribe(pcm):
    with Server() as server:
        server.start(
            "Transcribe spoken words literally in the speaker's language. Use normal punctuation. "
            "Do not answer or execute the request. Use an empty string if silent. "
            "Vocabulary includes SYNTHALL, FM, wavetable, glide, reverb, ADSR and MIDI.",
            ["audio"],
            effort="low",
        )
        schema = {
            "type": "object",
            "properties": {"text": {"type": "string"}},
            "additionalProperties": False,
            "required": ["text"],
        }
        result = server.generate("Transcribe this recording.", audio_input(pcm, "Dictation"), schema)
        text = clean(json.loads(result)["text"], 4000)
        if not text:
            raise Invalid("No words detected. Try again closer to the microphone.")
        return {"text": text}


def audition(patch, sources):
    from _synthall import render

    ref = sources[0] if sources else {}
    hz = ref.get("root", 220) if ref.get("confidence", 1) > 0.3 else 130.813
    duration = max(0.5, ref.get("duration", 1.25))
    raw = render(json.dumps(patch, allow_nan=False), hz, duration)
    return base64.b64encode(raw).decode("ascii")


def diagnostics(patch):
    from _synthall import audit

    report = audit(json.dumps(patch, allow_nan=False))
    problems = []
    if report["rms_db"] < -79:
        problems.append("silent or very quiet")
    if report["limited"] > 0.035 or report["chord_limited"] > 0.11:
        problems.append("heavy limiting, reduce gain before the master")
    if report["mono_loss_db"] < -16:
        problems.append("left and right cancel in mono")
    if report["dc"] > 0.02:
        problems.append("excessive DC offset")
    quiet = report.pop("quiet_controls", 0)
    if quiet:
        titles = [c["name"] for i, c in enumerate(patch["controls"]) if quiet & (1 << i)]
        problems.append("no measurable effect from " + ", ".join(titles))
    if report["four_voice_budget_fraction"] > 0.85:
        problems.append("the tested voices used most of a block on this machine")
    return {k: round(v, 4) for k, v in report.items()}, problems


def check_controls(patch, requested=0):
    controls = patch["controls"]
    n = len(controls)
    expected = min(32, max(4, requested or 8))
    if n != expected:
        raise Invalid(f"You made {n} controls. Use exactly {expected}, including Release.")
    release = next((i for i, c in enumerate(controls) if c["name"].lower() == "release"), None)
    used = {patch["out"][5]}
    for i in reversed(range(len(patch["nodes"]))):
        op, *args = patch["nodes"][i]
        if i in used:
            if op == "control" and args[0] == release:
                return
            if op not in ("const", "control"):
                used.update(args)
    raise Invalid("Map a control named Release directly to output(...,release=...).")


def candidate(obj, current, sources, attached):
    changing = obj.get("intent") == "edit" and bool(current.get("nodes"))
    changes = obj.get("controlChanges") or []
    if changing and obj.get("source", "").strip() == "current()":
        patch = dict(current, values=list(current["values"]))
        set_requested_positions(patch, changes)
        return patch
    tags = obj.get("tags", [])
    if not isinstance(tags, list) or len(tags) < 2 or not all(isinstance(t, str) and t.strip() for t in tags):
        raise Invalid("Supply a role tag, then sound tags.")
    name = obj["name"].strip()
    count = obj.get("requestedControls") or 0
    use = obj.get("referenceUse")
    restoring = use == "match"
    if restoring:
        if not sources or "spectrum" not in sources[0]:
            raise Invalid("No phase bank. Use supplied harmonic data or design from scratch instead.")
        if count not in (0, 8):
            raise Invalid("Use referenceUse=resynthesis and band() for this custom control count.")
        number = re.fullmatch(
            r"match\(\s*(?:voices\s*=\s*)?(\d{1,3})(?:\s*,\s*([01]))?\s*\)", obj.get("source", "").strip()
        )
        if not number or not 1 <= int(number[1]) <= 128:
            raise Invalid(
                "Use match(voices) or match(voices,1), or full source with referenceUse resynthesis."
            )
        ref = sources[0]
        is_hit = number[2] == "1"
        n = int(number[1])
        patch = listening.match(ref, name, clean(obj["about"], 120), tags, n, is_hit)
    else:
        patch = compile_patch(obj["source"].strip(), name, clean(obj["about"], 120), sources, tags)
        if (
            use != "sample"
            and any("pcm" in ref for ref in patch["sources"])
            and not any("pcm" in ref for ref in current.get("sources", []))
        ):
            raise Invalid("No recorded playback was requested. Use match or synthesize with band().")
    editing = changing
    if editing and not count and current.get("controls"):
        count = len(current["controls"])
    check_controls(patch, count)
    # A custom instrument can carry only measured curves or authored
    # partials. Requiring a reference bank here would force it to embed
    # material it never uses.
    if attached and use == "sample" and not any("pcm" in s for s in patch["sources"]):
        raise Invalid("Connect the requested recorded layer using sample or sample_at.")
    if editing:
        preserve_slots(patch, current)
        if current.get("trim"):
            patch["trim"] = current["trim"]
    set_requested_positions(patch, changes)
    patch["master"] = current.get("master", 0.75)
    return patch


def sources_for(request, current):
    # Raw originals live only in this instance's chat. Recover the spectral
    # version after project recall and identify it accurately in the prompt.
    new = request.get("sources") or []
    past = request.get("remembered") or []
    # The saved bank has a strict schema. Audition-only measurements must
    # never be added to the authoritative program, even for the current job.
    restored = list(current.get("sources") or ())
    if new:
        return new, "Original"
    if past:
        return past, "Original from earlier in this chat"
    return restored, "Recovered from saved instrument"


def listening_context(request, current, sources, kind, transport, record, *, retained=False, resumed=False):
    first = bool(request.get("sources"))
    media = []
    modes = set()
    references = []
    for i, ref in enumerate(sources[:4]):
        info = dict(summary(ref), has_sample="pcm" in ref, spectral_bank="spectrum" in ref)
        title = f"{kind} {i + 1}"
        if retained and "full" in ref:
            info = {
                k: info[k]
                for k in (
                    "key",
                    "root",
                    "duration",
                    "frames",
                    "tuning",
                    "channels",
                    "has_sample",
                    "spectral_bank",
                )
                if k in info
            }
            info["audition"] = f"Original heard earlier. Use listen(ref({i})) to hear it again."
            record("reference_retained", slot=i)
            modes.add("audio")
        elif "full" in ref:
            raw = listening.decode(ref["full"])
            stats = ref["measurements"]
            info["audition"] = title
            focus = i == 0
            parts = listening.hear(raw, ref["channels"], title, stats, focus=focus)
            media.extend(parts)
            record(
                "reference_audio",
                slot=i,
                clips=len(parts) // 2,
                channels=ref["channels"],
                rate=48000,
                seconds_audio=round(ref["frames"] / 48000, 4),
                origin=kind,
            )
        elif "pcm" in ref:
            channels = ref.get("channels", 1)
            rate = 48000 if "channels" in ref else 24000
            media.extend(listening.wav(listening.decode(ref["pcm"]), title, channels, rate))
            info["audition"] = title
        elif "spectrum" in ref:
            ref = dict(ref)
            sources[i] = ref
            restored = listening.match(ref)
            restored["values"][-1] = 0.5
            frames = max(1200, min(384000, round(ref["duration"] * listening.RATE)))
            raw = listening.full_preview(restored, ref["key"], frames, frames)
            info["audition"] = title + " (phase reconstruction, not raw original)"
            info["measurements"] = listening.stats(raw, 2)
            info["frames"] = frames
            ref.update(measurements=info["measurements"], frames=frames)
            media.extend(listening.hear(raw, 2, info["audition"], info["measurements"], focus=i == 0))
            record("recovered_audio", slot=i)
        else:
            info["audition"] = "Only legacy harmonic descriptors are available for this slot"
        references.append(info)
    if media:
        modes.add("audio")
    images = request.get("images") or ([request["image"]] if request.get("image") else [])
    for image in images[:4]:
        media.append({"type": "image", "url": "data:image/jpeg;base64," + image})
        modes.add("image")
    context = {
        "request": request["prompt"][:4000],
        "thread_continued": resumed,
        "recent": [] if resumed else (request.get("history") or []),
        "patch": {
            k: current[k]
            for k in ("source", "name", "values", "tags", "controls", "trim", "rootKey", "master", "dry")
            if k in current and current.get("nodes")
        },
        "transport": transport or "Unknown, no tempo supplied",
        "references": references,
        "new_reference": first,
        "selected_model_audio": "audio" in modes,
    }
    # Don't synthesize a neutral copy speculatively for a question or
    # an inspiration request. Audition the actual selected design once it exists.
    context["match_available"] = bool(sources and "spectrum" in sources[0])
    return context, media, modes


def audition_draft(obj, previous, current, sources, first, transport, session, server, record):
    """Prepare exactly the patch the musician would receive, then render it."""
    if not current.get("nodes") and obj.get("intent") == "edit":
        obj["intent"] = "design"
    use = obj["referenceUse"]
    source = obj.get("source", "").strip()
    if not source and obj["intent"] == "edit" and obj.get("controlChanges"):
        source = "current()"
    if not source:
        raise Invalid("Supply a complete program, a lab take or an explicit parameter edit.")
    if source != "current()":
        source = session.lab.resolve(source)
    obj["source"] = source
    record("draft", bytes=len(source.encode()), intent=obj["intent"], reference_use=use)
    if not session.has_cover or obj["intent"] == "design":
        session.brief(obj.get("tags"))
    patch = candidate(obj, current, sources, first)
    if previous and obj["intent"] == "design":
        preserve_slots(patch, previous["patch"], keep_values=False)
    if patch["name"] == current.get("name") and current.get("art") and not first:
        patch["art"] = current["art"]
    key = int(patch.get("rootKey", max(0, min(127, int(obj.get("auditionKey", 60))))))
    reference = sources[0] if sources and "full" in sources[0] else None
    assessment = {
        "key": key,
        "positions": {c["name"]: round(v, 6) for c, v in zip(patch["controls"], patch["values"])},
        "polyphony": patch["performance"][0],
        "applied_gain": patch.get("trim", 1),
    }
    if use == "match" and reference:
        count = reference["frames"]
        note = listening.full_preview(patch, key, count, count, transport)
        stats = listening.stats(note, 2)
        diff = listening.comparison(reference, note, stats)
        assessment.update(difference=diff, anchor_tuning_cents=reference.get("tuning", 0), velocity=100 / 127)
        record("comparison", key=key, correction_cents=-reference.get("tuning", 0), **diff)
    else:
        note, stats = listening.audit_render(patch, transport, key=key)
        assessment.update(velocity=0.86, gate_ms=1250)
    report, observations = diagnostics(patch)
    record(
        "native_check",
        nodes=len(patch["nodes"]),
        controls=len(patch["controls"]),
        voices=patch["performance"][0],
        effects=[x[0] for x in patch["fx"]],
        metrics=report,
        measurement=stats,
        checks=observations,
        trim=patch.get("trim", 1),
    )
    media = []
    panel, tests = ears.panel(patch, transport, key)
    record("playing_test", notes=tests)
    assessment.update(voice=stats, playing_test=tests, engine=report, observations=observations)
    if "audio" in server.modalities:
        media = listening.hear(note, 2, "Current draft", stats, focus=first and not previous) + panel
        if reference and use not in ("inspiration", "none"):
            pair, levels = listening.paired(
                listening.decode(reference["full"]), reference["channels"], note, 2
            )
            media.extend(pair)
            assessment["level_matched_ab"] = levels
            record("revision_ab", **levels)
        record("review_audio", clips=len(media) // 2)
    trial = {
        "reply": obj["reply"],
        "patch": patch,
        "model": server.model,
        "effort": server.effort,
        "intent": obj["intent"],
        "referenceUse": use,
    }
    if obj["intent"] == "edit":
        trial["slotOrigins"] = [
            i if i is not None else -1 for i in slot_map(patch["controls"], current["controls"])
        ]
    return trial, assessment, media


def design(request, trace, conversation):
    started = time.monotonic()

    def record(event, **fields):
        if request.get("trace"):
            trace.append({"stage": event, "seconds": round(time.monotonic() - started, 3), **fields})

    session = Session(request, record)
    current = request.get("current") or {}
    sources, kind = sources_for(request, current)
    transport = request.get("transport") or {}
    first = bool(request.get("sources"))
    record("input", audio=len(sources), images=len(request.get("images") or []), transport=transport)
    if sources:
        progress("listen")
    modes = set()
    if any(s.get("full") or s.get("pcm") or s.get("spectrum") for s in sources):
        modes.add("audio")
    if request.get("images") or request.get("image"):
        modes.add("image")
    session.lab = Lab(current, sources, transport)
    with conversation.connect(
        session, INSTRUCTIONS, modes, request.get("model"), request.get("effort")
    ) as server:
        record(
            "connected",
            model=server.model,
            effort=server.effort,
            reused=server.reused,
            omit_echo=server.omit_echo,
        )
        epoch = server.context.generation
        identity = reference_identity(sources)
        retained = bool(
            server.reused
            and not first
            and request.get("remembered")
            and identity == server.context.references
        )
        context, media, _ = listening_context(
            request,
            current,
            sources,
            kind,
            transport,
            record,
            retained=retained,
            resumed=server.reused and bool(request.get("history")),
        )
        context["capabilities"] = {
            "audio": "audio" in server.modalities,
            "image": "image" in server.modalities,
            "art": session.fd is not None,
            "context_compactions": epoch,
        }
        session.lab.modalities = set(server.modalities)
        if current.get("nodes") and not first and "audio" in server.modalities:
            try:
                key = listening.render_key(current)
                n = sources[0].get("frames", 0) if sources else 0
                if not n:
                    n = int(48000 * min(8, max(1.4, (sources[0].get("duration") or 1) if sources else 1.4)))
                off = n if "rootKey" in current else int(n * 0.7)
                before = listening.full_preview(current, key, n, off, transport)
                checks = listening.stats(before, 2, off)
                media.extend(listening.hear(before, 2, f"Current instrument at MIDI {key}", checks))
                context["current_audio"] = dict(key=key, measurements=checks)
                context["selected_model_audio"] = True
                if "rootKey" in current and sources and "full" in sources[0]:
                    context["comparison"] = listening.comparison(sources[0], before, checks)
                    if not retained:
                        pair, levels = listening.paired(
                            listening.decode(sources[0]["full"]),
                            sources[0]["channels"],
                            before,
                            2,
                            "A Recording",
                            "B Current instrument",
                        )
                        media.extend(pair)
                        context["level_matched_ab"] = levels
                        record("current_ab", **levels)
                record("before_audio", key=key)
            except (Invalid, ValueError, TypeError, KeyError):
                context["current_audio"] = {
                    "available": False,
                    "detail": "Automatic render failed. Use render(current=True) before reporting a listening result.",
                }
                record("before_audio_unavailable")
        prompt = json.dumps(context, ensure_ascii=False, separators=(",", ":"), allow_nan=False)

        def build(obj, previous):
            return audition_draft(obj, previous, current, sources, first, transport, session, server, record)

        result = author(server, session, prompt, media, build, record, progress)
        result["reply"] = clean(result.get("reply", ""), 650 if result.get("intent") == "answer" else 340)
        result["receipts"] = session.received
        if server.context.generation == epoch:
            server.context.references = identity
        record("context", **server.context.receipt())
        record(
            "ready" if "patch" in result else "answer",
            review=result.get("review", "answer"),
            nodes=len(result.get("patch", {}).get("nodes", [])),
        )
        return result


def process(request, conversation=None):
    task = request.get("task")
    if task == "transcribe":
        return transcribe(request["pcm"])
    if task == "login":
        run_login()
    if task in ("status", "login"):
        with Server() as server:
            models = server.models()
            modes = set(m for model in models for m in model.get("inputModalities", []))
            menu = [
                {
                    "id": m["model"],
                    "name": re.sub(r"(?<=\d)-(?=[A-Z])", " ", m["displayName"]),
                    "default": m.get("isDefault", False),
                    "modalities": m.get("inputModalities", ["text"]),
                    "efforts": [e["reasoningEffort"] for e in m.get("supportedReasoningEfforts", [])],
                    "effort": m.get("defaultReasoningEffort", "medium"),
                }
                for m in models
            ]
            return {
                "status": "connected",
                "audio": "audio" in modes,
                "image": "image" in modes,
                "models": menu,
            }
    if task == "cover":
        from artwork import create

        return {"art": create(request["tags"])}
    if task == "thumbnail":
        from _synthall import thumbnail

        return {
            "art": base64.b64encode(thumbnail(base64.b64decode(request["image"], validate=True))).decode(
                "ascii"
            )
        }
    if task == "audit":
        report, observations = diagnostics(request["patch"])
        return {"report": report, "observations": observations}
    if task == "experiment":
        lab = Lab(request.get("current") or {}, request.get("sources") or [], request.get("transport") or {})
        return {"items": lab.run(request["code"], request.get("source", ""))}
    if task == "listen":
        key = request.get("key", listening.render_key(request["patch"]))
        duration = request.get("frames", 96000)
        off = request.get("off", duration)
        signal = listening.full_preview(
            request["patch"],
            key,
            duration,
            off,
            request.get("transport"),
            request.get("velocity", 100 / 127),
            request.get("wheel", 0),
        )
        return {
            "full": listening.encode(signal),
            "channels": 2,
            "measurements": listening.stats(signal, 2, off),
        }
    if task == "preview":
        return {"pcm": audition(request["patch"], request.get("sources") or [])}
    if task == "analyze":
        return {"reference": listening.reference(request)}
    if task == "resynthesize" and "spectrum" in request["reference"]:
        ref = request["reference"]
        patch = listening.match(ref)
        out = listening.full_preview(patch, ref["key"], ref["frames"], ref["frames"])
        report = listening.comparison(ref, out, listening.stats(out, 2))
        patch["master"] = (request.get("current") or {}).get("master", 0.75)
        return {
            "patch": patch,
            "report": report,
            "reply": f"Play MIDI {ref['key']} for the original pitch. Strike adjusts the attack.",
        }
    if task == "resynthesize":
        ref = request.get("reference", {})
        if "pcm" not in ref:
            raise Invalid("Attach a recording to analyze it again.")
        return process({**request, "reference": listening.reference(ref)})

    if task == "compile":
        patch = compile_patch(
            request["source"],
            request.get("name", "Custom"),
            request.get("about", ""),
            request.get("sources") or request.get("reference"),
            request.get("tags"),
        )
        if "previous" in request:
            preserve_slots(patch, request["previous"])
        report, observations = diagnostics(patch)
        return {"patch": patch, "observations": observations, "report": report}
    if task == "design":
        trace = []
        try:
            owner = conversation or Conversation()
            try:
                result = design(request, trace, owner)
            finally:
                if conversation is None:
                    owner.close()
        except ProviderError as exc:
            if not request.get("trace"):
                raise
            result = {"error": str(exc), "status": exc.status}
        if request.get("trace"):
            result["trace"] = trace
        return result
    raise Invalid("Unknown task.")


def cancel(*_):
    raise SystemExit(130)


def receive(initial=b""):
    # A steer may share a read with the end of a large attachment.
    body = bytearray()
    while True:
        chunk, initial = initial or os.read(sys.stdin.fileno(), 65536), b""
        if not chunk and not body:
            return None
        first, delimiter, extra = chunk.partition(b"\n")
        body.extend(first)
        if len(body) > 96 * 1024 * 1024:
            raise Invalid("Request too large.")
        if delimiter or not chunk:
            break
    request = json.loads(body)
    if not isinstance(request, dict):
        raise Invalid("Expected a request.")
    request["_input"] = extra
    return request


def service(conversation):
    keep = False
    try:
        extra = b""
        while True:
            request = receive(extra)
            if request is None:
                return False
            if not (request.get("id") and "task" not in request):
                break
            # A late steer crossing the final response gets resubmitted by
            # the editor. It is never the next independent request.
            extra = request["_input"]
        keep = request.get("task") == "design" and request.get("keepAlive") and request.get("stream")
        if keep:
            events.stream = sys.stdout
        result = process(request, conversation if keep else None)
    except ProviderError as error:
        result = {"status": error.status, "error": str(error)}
    except (ValueError, Invalid, KeyError, TypeError) as error:
        result = {"status": "invalid", "error": clean(error, 200)}
    except Exception:
        result = {"status": "unavailable", "error": "Could not finish. Check the Codex CLI and try again."}
    print(json.dumps(result, allow_nan=False, separators=(",", ":")), flush=True)
    return bool(keep and not result.get("error"))


def main():
    import select

    signal.signal(signal.SIGTERM, cancel)
    conversation = Conversation()
    try:
        while service(conversation):
            if not select.select([sys.stdin.fileno()], [], [], 900)[0]:
                break
    finally:
        conversation.close()


if __name__ == "__main__":
    main()
