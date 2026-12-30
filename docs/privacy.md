# Data flow

SYNTHALL has two paths. The VST3 plays notes locally. Chat uses the official Codex CLI and your signed-in ChatGPT account. The app checks the account type before it asks a model for work. It has no API-key field.

| Action | What leaves the Mac through Codex |
| --- | --- |
| Play, automate, save, open a patch | Nothing required by playback |
| Open Chat or check setup | Codex checks the account and available models |
| Type a request | Message, up to six recent messages, the current patch source, name, tags and control settings |
| Edit an existing sound with an audio-capable model | A short local audition may accompany the request |
| Attach a reference and send | Decoded audio, pitch and envelope measurements, or a resized JPEG. A follow-up can include a rendered note and technical checks |
| Dictate | The microphone recording for transcription when recording stops |
| Record a sound | It stays in the composer until you send it. Local resynthesis works offline |
| Create artwork | A separate image request uses a visual brief derived from short sound tags |

The connection follows [OpenAI's Codex authentication and workspace rules](https://developers.openai.com/codex/auth/). Subscription usage and feature availability depend on the account. SYNTHALL never reads the CLI's credential file. The audio designer uses ephemeral sessions without inherited tools. Image generation uses a separate ephemeral CLI invocation. The CLI may keep images in its own generated-images folder.

The DAW state and exported presets include the Python source, compiled graph, parameter values, tags, reference spectra, used sampled layers and available cover art. Original image attachments, dictation, prompts, account identifiers and local source paths are not added to the patch format. User-written comments and names are part of the patch. Review them before exporting.

The editor retains recent conversation data in memory while the instance is loaded. The library is local. No telemetry service, open TCP port or application account is required. The microphone companion opens a private local socket for the recording session and stops when its connection closes.

The Python interpreter is bundled in a separate helper. Generated code passes through a bounded syntax interpreter. Imports, arbitrary attribute access, external programs and file operations are outside the patch language. Session recall reads the signal graph directly. The stored source is inert unless explicitly submitted for editing.
