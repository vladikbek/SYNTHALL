"""Numeric receipts and media residency for one ephemeral designer conversation.

The provider owns the token cache and compaction. These counters describe
observations, never a promise of retention or a price. No files are written.
"""

import struct


def count(value):
    return value if type(value) is int and value >= 0 else 0


def audio_milliseconds(url):
    """Read the canonical 44-byte header made by listening.wav, without decoding the samples."""
    import base64

    if not isinstance(url, str) or not url.startswith("data:audio/wav;base64,"):
        return None
    try:
        header = base64.b64decode(url[22:82], validate=True)
        if header[:4] != b"RIFF" or header[8:12] != b"WAVE" or header[36:40] != b"data":
            return None
        rate = struct.unpack_from("<I", header, 28)[0]
        size = struct.unpack_from("<I", header, 40)[0]
        return round(size * 1000 / rate) if rate else None
    except (ValueError, struct.error):
        return None


class Context:
    def __init__(self):
        self.total = None
        self.used = self.window = None
        self.compactions = set()
        self.generation = 0
        self.references = ()
        self.turns = 0
        self.sent = self.audio_ms = self.unknown = 0

    def usage(self, u):
        """Some clients repeat totals, especially after compaction or a tool result."""
        if not isinstance(u, dict):
            return None
        last, total = u.get("last"), u.get("total")
        if not isinstance(last, dict):
            return None
        self.used = count(last.get("totalTokens"))
        self.window = count(u.get("modelContextWindow")) or self.window
        prev = self.total
        self.total = total if isinstance(total, dict) else None
        incremental = (
            self.total is not None
            and prev is not None
            and all(count(total.get(k)) >= count(prev.get(k)) for k in ("inputTokens", "outputTokens"))
        )

        def delta(k):
            return max(0, count(total.get(k)) - count(prev.get(k))) if incremental else count(last.get(k))

        incoming, outgoing = delta("inputTokens"), delta("outputTokens")
        if not (incoming or outgoing):
            return None
        cached = min(incoming, delta("cachedInputTokens"))
        return dict(
            window=self.window,
            occupied=self.used,
            input=incoming,
            cached=cached,
            uncached=incoming - cached,
            cache_write=delta("cacheWriteInputTokens"),
            output=outgoing,
            reasoning=delta("reasoningOutputTokens"),
        )

    def compact(self, identifier):
        if not identifier or identifier in self.compactions:
            return False
        self.compactions.add(identifier)
        self.generation += 1
        # A compaction event does not name the surviving audio. The next
        # design reattaches the originals. The lab can also fetch them now.
        self.references = ()
        self.sent = self.audio_ms = self.unknown = 0
        return True

    def media(self, items):
        for item in items:
            if item.get("type") not in ("audio", "inputAudio"):
                continue
            self.sent += 1
            size = audio_milliseconds(item.get("url") or item.get("audioUrl"))
            if size is None:
                self.unknown += 1
            else:
                self.audio_ms += size

    def receipt(self):
        return dict(
            window=self.window,
            occupied=self.used,
            turns=self.turns,
            compactions=self.generation,
            audio_clips_since_compaction=self.sent,
            audio_ms_since_compaction=self.audio_ms,
            unknown_durations=self.unknown,
        )


def reference_identity(sources):
    """An in-process equality hint only. Never transmit or persist an identifier."""
    return tuple(
        (
            s.get("channels"),
            s.get("frames"),
            s.get("key"),
            hash(s.get("full") or s.get("spectrum") or s.get("pcm") or ""),
        )
        for s in sources
    )
