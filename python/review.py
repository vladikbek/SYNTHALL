"""One designer owns the draft, its audition and the decision to finish.

Only the successful path returns a patch. DSP measurements are evidence.
No timbre name, target spectrum or preset-specific score makes the decision.
"""

import json
import time

from provider import ProviderError, SCHEMA, REVIEW_SCHEMA, TIMEOUT


def review_prompt(assessment, audio):
    mode = (
        "Listen to the attached native renders. "
        if audio
        else "Use the native measurements. Audio is unavailable on this model. Never claim a listen. "
    )
    return (
        mode
        + (
            "This is a private draft. Decide whether the musician can use this exact result. "
            "Check the requested identity, timbre, performance and relevant controls. The current request "
            "and all subsequent instructions are the target. Compare the audible result with that intent. "
            "Measurements can flag side effects, but are not an aesthetic rule. Reproduce an unexpected "
            "observation in the lab under the right conditions before treating it as a defect. "
            "Use decision ready with empty source if this result fulfills the request. "
            "If a meaningful defect remains, return revise, an audible observation in feedback, and a "
            "complete better source or take(n). You may first run experiments. Use a different approach "
            "if the last approach stalled. A correction must be rendered again. Omit controlChanges unless "
            "the player requested a new position. If a genuinely missing user input prevents progress, use "
            "needs_input and a concise question. No internal narration in reply. "
        )
        + json.dumps(assessment, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    )


def changed(previous, response):
    """A revision inherits the request, its routing, metadata and explicit user adjustments."""
    revised = dict(previous)
    source = response.get("source", "").strip()
    if source:
        revised["source"] = source
        if revised.get("referenceUse") == "match" and not source.startswith("match("):
            revised["referenceUse"] = "resynthesis"
    if response.get("controlChanges"):
        positions = {c["name"].casefold(): c for c in previous.get("controlChanges", [])}
        positions.update({c["name"].casefold(): c for c in response["controlChanges"]})
        revised["controlChanges"] = list(positions.values())
    revised["auditionKey"] = response.get("auditionKey", previous.get("auditionKey", 60))
    revised["reply"] = response.get("reply") or previous.get("reply", "")
    return revised


def author(server, session, prompt, media, build, record, progress):
    """Run until an exact draft is accepted, the musician interrupts, or the job expires."""
    ready = None
    proposal = None
    serial = 0
    next_id = session.first
    schema = SCHEMA
    stalled = 0
    last_error = None
    seen = 0
    while True:
        if time.monotonic() >= session.deadline:
            raise ProviderError("timeout", TIMEOUT)
        # At a boundary, the next turn consumes the message as user input.
        # While a turn is active the provider uses turn/steer instead.
        session.poll()
        if serial and session.pending:
            next_id, packet = next(iter(session.pending.items()))
            packet[1] = "next"
            prompt = (
                "The musician added a direction before the draft was approved. Apply it to this "
                "same request and submit the updated instrument for another audition.\n" + packet[0]
            )
            record("continuation")
            schema = SCHEMA
            media = ()
        if schema is SCHEMA:
            progress("design" if not serial else "repair")
        else:
            progress("compare")
        before = len(session.followups)
        raw = server.generate(prompt, media, schema=schema, client_id=next_id)
        serial += 1
        next_id = None
        media = ()
        session.poll()
        steered = len(session.followups) != before
        try:
            response = json.loads(raw)
            if not isinstance(response, dict):
                raise ValueError("Expected a result object.")
            if schema is REVIEW_SCHEMA:
                decision = response["decision"]
                if decision not in ("ready", "revise", "needs_input"):
                    raise ValueError("Choose ready, revise or needs_input.")
                record("decision", number=seen, decision=decision, steered=steered)
                if steered or session.pending:
                    # Do not commit an approval that raced a message. The
                    # full schema permits the musician to change scope too.
                    prompt = (
                        "A message arrived during review. Incorporate the musician's latest direction "
                        "and resubmit the complete updated design or take(n) for audition. "
                        "If they cancelled the change or asked only a question, answer it."
                    )
                    schema = SCHEMA
                    continue
                source = response.get("source", "").strip()
                positions = response.get("controlChanges") or []
                if decision == "needs_input":
                    return {"reply": response["reply"], "intent": "answer", "review": "needs_input"}
                if decision == "ready" and not source and not positions:
                    # This approval belongs to the previously rendered object.
                    # No rebuilding, leveling or reordering after the audition.
                    ready["reply"] = response.get("reply") or ready["reply"]
                    ready["review"] = (
                        "revised"
                        if seen > 1
                        else ("auditioned" if "audio" in server.modalities else "meters")
                    )
                    ready["auditions"] = seen
                    return ready
                if not source and not positions:
                    schema = SCHEMA
                    prompt = (
                        "Improve the current draft using the review feedback below. "
                        "Return a complete replacement or take(n). Keep all user constraints.\n"
                        + str(response.get("feedback", ""))[:700]
                    )
                    continue
                obj = changed(proposal, response)
            else:
                obj = response
                if obj["intent"] == "answer":
                    if session.pending:
                        continue
                    return {"reply": obj["reply"], "intent": "answer"}
            if session.pending:
                continue
            progress("test" if not seen else "repair")
            trial, assessment, media = build(obj, ready)
            if ready and trial["patch"] == ready["patch"] and not steered:
                raise ValueError(
                    "That revision is identical. Keep it if it works, otherwise change the program."
                )
            ready = trial
            proposal = obj
            seen += 1
            session.lab.last = ready["patch"]
            record("audition", number=seen, media=sum(m.get("type") == "audio" for m in media))
            prompt = review_prompt(assessment, "audio" in server.modalities)
            schema = REVIEW_SCHEMA
            stalled = 0
            last_error = None
        except (ValueError, KeyError, TypeError, AttributeError, ArithmeticError) as exc:
            # A malformed revision does not destroy or approve the draft.
            msg = str(exc)[:270]
            record("rejected", attempt=serial, error=msg)
            marker = (msg, hash(raw))
            stalled = stalled + 1 if marker == last_error else 1
            last_error = marker
            if stalled >= 3:
                raise ProviderError(
                    "stalled", "The same invalid result repeated. Your sound is unchanged."
                ) from None
            media = ()
            schema = SCHEMA
            prompt = (
                "The proposed change could not be compiled or auditioned. "
                + msg
                + ". Keep the original goal. Correct the issue and submit the complete JSON again. "
                "Use the lab for a different approach. Report the sound only. Omit retries."
            )
