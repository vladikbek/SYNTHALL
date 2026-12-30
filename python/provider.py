"""Short-lived, isolated Codex app-server client. No API key or personal tools."""

import json
import os
import select
import signal
import subprocess
import time


class ProviderError(Exception):
    def __init__(self, status, message):
        self.status = status
        super().__init__(message)


def cli():
    home = os.path.expanduser("~")
    bins = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        home + "/.local/bin",
        home + "/.npm-global/bin",
        "/Applications/Codex.app/Contents/Resources",
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS",
        home + "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS",
    ]
    for directory in bins:
        binary = os.path.join(directory, "codex")
        if os.path.isfile(binary) and os.access(binary, os.X_OK):
            return binary
    raise ProviderError("missing", "Install the Codex CLI, then choose Connect.")


def environment():
    env = {k: os.environ[k] for k in ("HOME", "USER", "LOGNAME", "TMPDIR", "CODEX_HOME") if os.environ.get(k)}
    env.update(
        PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        LANG="en_US.UTF-8",
        LC_ALL="en_US.UTF-8",
        NO_COLOR="1",
    )
    return env


def run_login():
    # Codex owns the browser flow and the credential store.
    try:
        result = subprocess.run(
            [cli(), "login"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            env=environment(),
            cwd="/",
            timeout=240,
        )
    except subprocess.TimeoutExpired:
        raise ProviderError("login", "Sign-in timed out. Choose Connect to try again.") from None
    if result.returncode:
        raise ProviderError("login", "Complete sign-in with ChatGPT using codex login.")


OFF = {
    flag: False
    for flag in (
        "features.plugins",
        "features.remote_plugin",
        "features.apps",
        "features.image_generation",
        "features.memories",
        "features.external_agent_memory_import",
        "memories.generate_memories",
        "memories.use_memories",
        "features.multi_agent",
        "features.multi_agent_v2",
    )
}
SCHEMA = {
    "type": "object",
    "additionalProperties": False,
    "properties": {
        **{key: {"type": "string"} for key in ("name", "about", "reply", "source")},
        "tags": {"type": "array", "items": {"type": "string"}},
        "intent": {"type": "string", "enum": ["design", "edit", "answer"]},
        "referenceUse": {"type": "string", "enum": ["none", "inspiration", "resynthesis", "sample"]},
        "requestedControls": {"type": "integer"},
    },
    "required": ["name", "about", "reply", "source", "tags", "intent", "referenceUse", "requestedControls"],
}
TIMEOUT = "Codex took too long. Your sound is unchanged. Try again."
UNAVAILABLE = "Codex is unavailable. Check your connection and CLI version."
LOGIN = "Sign in to Codex with ChatGPT to design new sounds."
LIMIT = "The ChatGPT usage limit was reached. Try again after it resets."


def failure(error):
    message = str(error).lower()
    if any(s in message for s in ("usage limit", "rate limit", "ratelimit", "quota", "429", "usagelimit")):
        raise ProviderError("limit", LIMIT)
    if any(s in message for s in ("sign in", "not logged in", "authentication", "unauthorized", "401")):
        raise ProviderError("login", LOGIN)
    raise ProviderError("unavailable", UNAVAILABLE)


class Server:
    def __init__(self):
        self.options = {**OFF, "features.shell_tool": False}
        self.buffer = b""
        self.serial = 0
        self.process = None

    def __enter__(self):
        args = [cli(), "app-server", "--stdio"]
        for key, enabled in self.options.items():
            args.extend(["-c", key + ("=true" if enabled else "=false")])
        try:
            self.process = subprocess.Popen(
                args,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                cwd="/",
                env=environment(),
                start_new_session=True,
                bufsize=0,
            )
            self.rpc(
                "initialize",
                {
                    "clientInfo": {"name": "synthall", "title": "SYNTHALL", "version": "1.0.0"},
                    "capabilities": {"experimentalApi": True},
                },
            )
            self.send({"method": "initialized"})
            account = self.rpc("account/read", {"refreshToken": False}).get("account")
            if not account or account.get("type") != "chatgpt":
                raise ProviderError("login", LOGIN)
            return self
        except BaseException:
            self.close()
            raise

    def close(self):
        p = self.process
        if not p:
            return
        self.process = None
        p.stdin.close()
        if p.poll() is None:
            try:
                os.killpg(p.pid, signal.SIGTERM)
                p.wait(timeout=1)
            except subprocess.TimeoutExpired:
                os.killpg(p.pid, signal.SIGKILL)
                p.wait(timeout=2)
            except ProcessLookupError:
                pass
        p.stdout.close()

    def __exit__(self, *_):
        self.close()

    def send(self, body):
        msg = memoryview(json.dumps(body, ensure_ascii=False, allow_nan=False).encode() + b"\n")
        while msg:
            n = self.process.stdin.write(msg)
            if not n:
                raise ProviderError("unavailable", UNAVAILABLE)
            msg = msg[n:]

    def recv(self, deadline):
        while b"\n" not in self.buffer:
            left = deadline - time.monotonic()
            if left <= 0 or not select.select([self.process.stdout], [], [], left)[0]:
                raise ProviderError("timeout", TIMEOUT)
            part = os.read(self.process.stdout.fileno(), 65536)
            if not part or len(self.buffer) + len(part) > 8 * 1024 * 1024:
                raise ProviderError("unavailable", UNAVAILABLE)
            self.buffer += part
        data, self.buffer = self.buffer.split(b"\n", 1)
        msg = json.loads(data)
        if "id" in msg and "method" in msg:
            self.send({"id": msg["id"], "error": {"code": -32601, "message": "Tools disabled"}})
            raise ProviderError("isolation", "Codex requested a tool. Generation stopped.")
        return msg

    def rpc(self, method, params):
        self.serial += 1
        self.send({"id": self.serial, "method": method, "params": params})
        deadline = time.monotonic() + 22
        while True:
            msg = self.recv(deadline)
            if msg.get("id") != self.serial:
                continue
            if "error" in msg:
                failure(msg["error"])
            return msg.get("result") or {}

    def models(self):
        return [m for m in self.rpc("model/list", {}).get("data", []) if not m.get("hidden")]

    def start(self, instructions, modalities=(), requested=None, effort=None):
        choices = [m for m in self.models() if set(modalities) <= set(m.get("inputModalities", []))]
        if not choices:
            raise ProviderError(
                "unsupported", "This ChatGPT account has no compatible model for these attachments."
            )
        default = next((m for m in choices if m.get("isDefault")), choices[0])
        default = next((m for m in choices if m["model"] == "gpt-6.3-astra"), default)
        model = next((m for m in choices if m["model"] == requested), None) if requested else default
        if not model:
            raise ProviderError("unsupported", "Pick a model that supports these attachments.")
        self.model = model["model"]
        self.modalities = model.get("inputModalities", [])
        efforts = {e["reasoningEffort"] for e in model.get("supportedReasoningEfforts", [])}
        self.effort = (
            effort
            if effort in efforts
            else "medium"
            if "medium" in efforts
            else model.get("defaultReasoningEffort")
        )
        self.timeout = 720 if self.effort in ("max", "ultra", "persistent") else 270
        started = self.rpc(
            "thread/start",
            {
                "model": self.model,
                "ephemeral": True,
                "isolatedDynamicTools": True,
                "dynamicTools": [],
                "environments": [],
                "approvalPolicy": "never",
                "sandbox": "read-only",
                "cwd": "/",
                "config": {**self.options, "web_search": "disabled"},
                "baseInstructions": instructions,
                "developerInstructions": "Use only the given description and patch. Return the requested JSON.",
            },
        )
        self.thread = started["thread"]["id"]
        if (
            started["thread"].get("ephemeral") is not True
            or started.get("instructionSources")
            or self.rpc("mcpServerStatus/list", {"threadId": self.thread}).get("data")
        ):
            raise ProviderError("isolation", "Update Codex to enable isolated sound design.")

    def generate(self, text, media=(), schema=SCHEMA):
        turn = self.rpc(
            "turn/start",
            {
                "threadId": self.thread,
                "model": self.model,
                "outputSchema": schema,
                "summary": "none",
                "serviceTier": "default",
                "effort": self.effort,
                "environments": [],
                "input": [{"type": "text", "text": text, "text_elements": []}, *media],
            },
        )["turn"]["id"]
        answer = ""
        deadline = time.monotonic() + self.timeout
        while True:
            msg = self.recv(deadline)
            event, p = msg.get("method"), msg.get("params") or {}
            if p.get("threadId") != self.thread or p.get("turnId", turn) != turn:
                continue
            if event == "item/completed" and p["item"]["type"] == "agentMessage":
                answer = p["item"].get("text", "")
            elif event == "turn/completed" and p["turn"]["id"] == turn:
                if p["turn"]["status"] != "completed":
                    failure(p["turn"].get("error"))
                return answer
            elif event == "error" and not p.get("willRetry"):
                failure(p.get("error"))
