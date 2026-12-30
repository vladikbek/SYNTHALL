"""Generate cover art through the signed-in Codex CLI, independently of playback."""

import base64
import json
import os
import re
import signal
import select
import subprocess
import time
from pathlib import Path
from provider import cli, environment, Server, ProviderError


STYLE = (
    "Use the built-in GPT Image generation tool once. Generate an original ultra-wide horizontal "
    "3:1 landscape macro photograph of an imaginary musical object, no lettering or typography. "
    "The subject is {subject}. Express the timbre {tags}. The instrument must read instantly. "
    "An uninterrupted close-up fills the width, with the focal point at right center and all "
    "essential detail in the middle horizontal third. Tactile translucent opal glass, machined "
    "micro-ridges, finely refracted pale periwinkle, cool blue and one peach light. A deep "
    "graphite midnight background. Moody studio side lighting, elegant minimal composition. "
    "No frame, UI, words, logo, text, people, brand, watermark or border. "
    "Smallest available wide format for an instrument banner. Finish immediately after image generation."
)
ERROR = "Artwork is unavailable. Your sound is ready."


def description(tags):
    safe = [re.sub("[^a-zA-Z0-9 -]", "", tag)[:22].strip() for tag in tags[:6]]
    if not safe or not safe[0]:
        raise ProviderError("invalid", ERROR)
    return STYLE.format(subject="the physical source suggested by " + safe[0], tags=", ".join(safe))


def create(tags):
    from _synthall import thumbnail

    # Require subscription authentication before launching the separate image
    # surface. No access to project text, shell tools or the audio attachments.
    with Server() as server:
        if not server.rpc("modelProvider/capabilities/read", {}).get("imageGeneration"):
            raise ProviderError("unsupported", ERROR)
        models = {m["model"] for m in server.models()}
    preferred = next((x for x in ("gpt-6.2-sol", "gpt-6-luna") if x in models), None)
    # The coordinator writes the brief. GPT Image remains the image tool.
    for number, model in enumerate((preferred, None)):
        try:
            image = generate(tags, model)
            return base64.b64encode(thumbnail(image)).decode("ascii")
        except (ProviderError, ValueError, OSError, subprocess.SubprocessError) as error:
            if number or getattr(error, "status", None) == "limit":
                break
    raise ProviderError("art", ERROR)


def generate(tags, model):
    env = environment()
    root = (Path(env.get("CODEX_HOME", str(Path.home() / ".codex"))) / "generated_images").resolve()
    args = [
        cli(),
        "exec",
        "--ignore-user-config",
        "--no-read-memories",
        "--ephemeral",
        "--skip-git-repo-check",
        "--no-subagents",
        "--sandbox",
        "read-only",
        "--web-search",
        "disabled",
        "--effort",
        "low",
        "--service-tier",
        "default",
        "--json",
    ]
    if model:
        args.extend(["--model", model])
    for flag in (
        "image_generation=true",
        "shell_tool=false",
        "unified_exec=false",
        "view_image=false",
        "apps=false",
        "plugins=false",
        "remote_plugin=false",
        "memories=false",
        "skip_host_skill_discovery=true",
        "multi_agent_v2=false",
        "code_mode=false",
    ):
        args.extend(["-c", "features." + flag])
    args.extend(
        [
            "-c",
            "project_doc_max_bytes=0",
            "-c",
            'developer_instructions="Make one original image using the built-in image tool only. '
            "Do not use external tools, browse, run commands or inspect files. "
            'Return only the image result path."',
            "-",
        ]
    )
    started = time.time()
    proc = subprocess.Popen(
        args,
        env=env,
        cwd="/",
        start_new_session=True,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        bufsize=0,
    )
    thread = None
    try:
        proc.stdin.write(description(tags).encode("utf8"))
        proc.stdin.close()
        buffer = bytearray()
        deadline = time.monotonic() + 115
        while time.monotonic() < deadline:
            if not select.select([proc.stdout], [], [], 0.35)[0]:
                if proc.poll() is not None:
                    break
                continue
            chunk = os.read(proc.stdout.fileno(), 65536)
            if not chunk or len(buffer) > 2 * 1024 * 1024:
                break
            buffer.extend(chunk)
            while b"\n" in buffer:
                i = buffer.index(b"\n")
                event = json.loads(buffer[:i])
                del buffer[: i + 1]
                if event.get("type") == "thread.started":
                    thread = event.get("thread_id") or event.get("threadId")
                item = event.get("item", {})
                if item.get("type") == "error" and "usage limit" in str(item).lower():
                    raise ProviderError("limit", ERROR)
                if event.get("type") in ("item.completed", "turn.completed") and thread:
                    image = fresh_image(root, thread, started)
                    if image:
                        return image
        if thread:
            image = fresh_image(root, thread, started)
            if image:
                return image
        raise ProviderError("art", ERROR)
    finally:
        if proc.poll() is None:
            try:
                os.killpg(proc.pid, signal.SIGTERM)
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait()
            except ProcessLookupError:
                pass
        proc.stdout.close()


def fresh_image(root, thread, started):
    if not re.fullmatch(r"[a-f0-9-]{36}", thread):
        return None
    # Never trust model-supplied paths. Only read a finished image from our
    # own single-use invocation. Strip metadata and shrink it in thumbnail().
    directory = root / thread
    if directory.is_symlink() or not directory.is_dir():
        return None
    for path in sorted(directory.iterdir()):
        if path.suffix.lower() not in (".png", ".jpg", ".jpeg", ".webp"):
            continue
        if path.is_symlink() or not path.is_file() or path.resolve().parent != directory:
            continue
        info = path.stat()
        if not 1000 < info.st_size < 24 * 1024 * 1024 or info.st_mtime < started - 2:
            continue
        raw = path.read_bytes()
        if raw.startswith(b"\x89PNG\r\n\x1a\n") and b"IEND" in raw[-16:]:
            return raw
        if raw.startswith(b"\xff\xd8") and raw.endswith(b"\xff\xd9"):
            return raw
        if raw[8:12] == b"WEBP" and len(raw) == 8 + int.from_bytes(raw[4:8], "little"):
            return raw
    return None
