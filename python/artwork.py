"""Generate cover art through the signed-in Codex CLI, independently of playback."""

import base64
import json
import os
import re
import signal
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
    "After generation return only the local path provided by the image tool."
)
SUBJECTS = {
    "keys": "several sculptural glass electric piano keys in diagonal perspective",
    "bass": "the taut chrome strings and huge ribbed bridge of a sculptural bass guitar",
    "lead": "an invented analog synthesizer, three finely knurled tuning dials in perspective",
    "orchestra": "a sweeping ensemble of translucent violin necks, a brass French horn and a cello bridge on a dark concert stage",
    "choir": "an abstract human choir made of softly glowing tall vocal shapes in a vaulted hall",
    "dubstep": "a massive sculpted metallic speaker cone fracturing into jagged iridescent glass fins",
    "pad": "a weightless flowing swell of finely pleated iridescent silk suspended in glass",
    "pluck": "glowing wires pulled tight across the faceted bridge of a futuristic glass harp",
    "guitar": "a guitar in close-up with visible strings, frets and a luminous hollow body",
    "strings": "a violin bridge, bow and four delicate strings",
    "drums": "a percussion drum skin in close-up with polished steel tension bolts",
    "bell": "a sculptural glass bell hanging at a tilt",
    "brass": "the flared bell and tubing of a glass trumpet",
    "organ": "a row of tall gleaming fluted pipe organ tubes",
    "texture": "overlapping sheets of molten glass catching the light like sound waves",
    "fx": "a shockwave of crystalline prisms in motion",
    "synth": "the silver controls of a finely detailed modular synthesizer",
}
ERROR = "Artwork is unavailable. Your sound is ready."


def description(tags):
    safe = [re.sub("[^a-zA-Z0-9 -]", "", tag)[:22].strip() for tag in tags[:6]]
    role = next((word for tag in safe for word in tag.lower().split() if word in SUBJECTS), "synth")
    for special in ("guitar", "choir", "orchestra", "dubstep"):
        if any(special in tag.lower() for tag in safe):
            role = special
    return STYLE.format(subject=SUBJECTS[role], tags=", ".join(safe))


def create(tags):
    from _synthall import thumbnail

    # Require subscription authentication before launching the separate image
    # surface. No access to project text, shell tools or the audio attachments.
    with Server() as server:
        if not server.rpc("modelProvider/capabilities/read", {}).get("imageGeneration"):
            raise ProviderError("unsupported", ERROR)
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
    )
    try:
        output, _ = proc.communicate(description(tags).encode("utf8"), timeout=230)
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
    thread = None
    for line in output.splitlines():
        event = json.loads(line)
        if event.get("type") == "thread.started":
            thread = event.get("thread_id") or event.get("threadId")
    if proc.returncode or not thread or not re.fullmatch(r"[a-f0-9-]{36}", thread):
        raise ProviderError("art", ERROR)
    # Never follow free-form paths from model text. Accept only fresh PNGs in
    # this invocation's own Codex image directory.
    directory = root / thread
    if directory.is_symlink() or not directory.is_dir():
        raise ProviderError("art", ERROR)
    for path in sorted(directory.glob("*.png")):
        if path.is_symlink() or not path.is_file() or path.resolve().parent != directory:
            continue
        info = path.stat()
        if not 1000 < info.st_size < 24 * 1024 * 1024 or info.st_mtime < started - 2:
            continue
        data = path.read_bytes()
        if data.startswith(b"\x89PNG\r\n\x1a\n"):
            return base64.b64encode(thumbnail(data)).decode("ascii")
    raise ProviderError("art", ERROR)
