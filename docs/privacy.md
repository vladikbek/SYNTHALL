# What travels with a sound

The VST3 runs the signal graph locally. A saved instrument needs no network connection to play. Chat uses Codex CLI with a ChatGPT sign-in. SYNTHALL checks that sign-in type before asking for work. There is no API-key input.

## When you use Chat

| Action | Data sent through Codex |
| --- | --- |
| Open Chat or check setup | Account and available model capabilities |
| Send a request or steer it | Your message, patch source, sound metadata, live settings and musical transport data. A fresh conversation can also receive prior messages from this instance. |
| Send an attachment | Decoded audio, a resized image or both, plus audio measurements |
| Refine the current instrument | A rendered note, optional original recording from this conversation, focused listening copies and comparisons |
| Run a lab experiment | Requested measurements, plots and audio selected by the designer |
| Dictate | Your recording for transcription when dictation stops |
| Record a sound | The recording stays in the composer until you send it |
| Create a cover | A separate visual brief from short English sound tags |
| Research a technique | A public web search query formulated by the designer |

The CLI manages [authentication](https://developers.openai.com/codex/auth/). SYNTHALL does not read the credential file. The design session is ephemeral and uses a small set of tools. Search uses a separate invocation with public web access. The search tool accepts a short text query and has no attachment or file interface. Cover generation uses another ephemeral invocation. The CLI may keep image files in its own generated-images folder.

One instrument uses one temporary design session. This lets later messages reuse earlier context, including audio that has already been supplied. The helper checks the account type before each request. It exits after 15 minutes of inactivity. Changing models, going back in history, opening a different patch or clearing the instrument retires the session. The next request can rebuild context from the editor's in-memory text history, current instrument and most recent reference. After compaction the designer can request the recording again. Closing the project releases that in-memory history.

The plug-in does not write a local token cache. Codex controls prompt caching and context compaction. Diagnostic tests can request timing and usage counts. A cache hit does not mean an operation stayed offline. No token counters, CLI identifiers, measurements of account limits or conversation IDs are serialized in a preset.

The private [lab](lab.md) and patch compiler interpret a bounded subset of Python. Generated code has no file, process, network or arbitrary attribute access. The lab can examine the active instrument and the audio supplied to this conversation. The microphone companion uses a local socket and terminates when its connection closes.

## When you save or share

The DAW state and exported presets contain the patch program, compiled graph, parameter values, tags, generated spectra and tables, any required sampled layers or impulse response, and available artwork. A spectral patch can reproduce a recording very closely. Treat its coefficients as sensitive if the recording is sensitive. Review any names and source comments before sharing.

The editor keeps the conversation, the last active batch of audio references and undo history in memory for the loaded instance. Older messages keep their text as heavy card snapshots and image previews age out. Closing and reopening its window retains them. Starting a new sound clears that history. Saving and reopening a project restores the instrument without chat messages, source paths, account identifiers, transcription recordings or original image attachments.

Preset files are local to the Mac. The plug-in runs no telemetry service or listening TCP port.
