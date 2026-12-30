"""Small activity events and input receipts for a single design request."""

import json
import os
import re
import select
import sys
import time
from collections import OrderedDict

stream = sys.stderr


def activity(message):
    print(message, file=stream, flush=True)


def notify(kind, **data):
    msg = json.dumps({"type": kind, **data}, separators=(",", ":"))
    if len(msg) <= 3000:
        activity("event/" + msg)


def message_id(value):
    return value if isinstance(value, str) and re.fullmatch("[a-zA-Z0-9-]{1,64}", value) else None


class Session:
    def __init__(self, request, record):
        self.deadline = time.monotonic() + 900
        self.lab = None
        self.fd = sys.stdin.fileno() if request.get("stream") else None
        self.buffer = request.get("_input", b"")
        self.pending = OrderedDict()
        self.received = []
        self.record = record
        self.art = None
        self.has_cover = bool((request.get("current") or {}).get("art") and not request.get("sources"))
        self.first = message_id(request.get("clientId"))
        self.research = 0
        self.followups = []

    def receipt(self, key):
        if not key or (key != self.first and key not in self.pending) or key in self.received:
            return
        self.received.append(key)
        self.pending.pop(key, None)
        notify("received", id=key)
        self.record("received", sequence=len(self.received))

    def poll(self):
        while self.fd is not None:
            if b"\n" not in self.buffer:
                if not select.select([self.fd], [], [], 0)[0]:
                    break
                part = os.read(self.fd, 65536)
                if not part or len(self.buffer) > 131072:
                    self.fd = None
                    break
                self.buffer += part
            while b"\n" in self.buffer:
                line, self.buffer = self.buffer.split(b"\n", 1)
                try:
                    obj = json.loads(line)
                    key = message_id(obj.get("id"))
                    prompt = obj.get("text", "").strip()
                except (ValueError, TypeError, AttributeError):
                    continue
                if not key or not prompt or key in self.received or key in self.pending:
                    continue
                self.pending[key] = [prompt[:4000], None]
                self.followups.append(prompt[:4000])
                self.record("steer", sequence=len(self.followups))

    def brief(self, tags, name=""):
        if self.art or not tags or not isinstance(tags, list):
            return
        public = [
            t.strip()[:22]
            for t in tags[:5]
            if isinstance(t, str) and re.fullmatch(r"[A-Za-z0-9 +#/-]{1,22}", t)
        ]
        if not public:
            return
        self.art = public
        notify("art", tags=public)
        self.record("art_brief")

    def delta(self, source):
        if self.art or len(source) > 4096:
            return
        intent = re.search(r'"intent"\s*:\s*"(design|edit)"', source)
        if not intent or (intent[1] == "edit" and self.has_cover):
            return
        tag = re.search(r'"tags"\s*:\s*(\[[^]]+\])', source)
        if tag:
            try:
                self.brief(json.loads(tag[1]))
            except ValueError:
                pass
