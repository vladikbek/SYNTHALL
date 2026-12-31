# Validation for 1.1.1

Tests ran natively on one Apple silicon Mac. The test host loaded the VST3 from disk. It did not launch a DAW or use an audio device. Live and FL Studio instructions are based on the manufacturers' manuals. In-host behavior remains a separate check.

## Release checks

| Area | Result |
| --- | --- |
| Steinberg SDK validator | 47 passed, 0 failed |
| Offline Python suites | 51 tests across the compiler, renderer, lab, conversation, revision decisions and saved state |
| Empty instance | Silent before and after saving, resetting and reopening |
| MIDI | Note offsets, velocity changes, ID reuse, missing IDs, stale note-offs, overlaps, sustain, pressure, wheel and bend |
| Host transport | Position, tempo, time signature, seek and block-size changes |
| Latency | Zero frames by default, 16 host frames at 2x and 4x |
| Audio formats | Float and double host buffers, including 44.1, 48, 96 and 192 kHz |
| Editor | Real attachment and follow-up, in-flight steering, receipts, tab changes, undo, redo, edit after undo, reset and a delayed cover after editor reattachment |
| Presets | Save, add and remove tags, search, reload and keep the library across a reset |
| Capture | A synthetic one-second input produced 48,000 mono samples. Dictation used a separate speech fixture |
| Window | Move, resize, detach, reattach and a ScreenCaptureKit recording of the test host's own plug-in window |
| Backward compatibility | Pedalboard opened state from 1.0 in a new process. Its legacy render matched the earlier output sample for sample |
| Packages | Extract the PKG and ZIP, compare the payloads, verify ad hoc signatures, check module metadata and load both copies with the host |

## Pitch bend

Two consecutive Chat edits changed a sustained A4 test instrument from ±2 semitones to ±12 and then ±7. The renderer measured the following frequencies after smoothing settled. All eight control positions and labels stayed unchanged.

| Range | Full down | Center | Full up |
| --- | ---: | ---: | ---: |
| ±2 | 391.995 Hz | 440 Hz | 493.883 Hz |
| ±12 | 220 Hz | 440 Hz | 880 Hz |
| ±7 | 293.665 Hz | 440 Hz | 659.255 Hz |

The offline host also verifies parameter 1033 after saving and restoring state, including a macro-controlled depth. Each measurement must be within one cent of the target.

## Window and keyboard

The 1.1.1 window test uses the Steinberg host with a simulated Live host name. It attaches the editor to a transient child panel and then to a slot inside a larger document. It checks independent movement, resizing, cleanup and restoration of the original window properties. A separate ScreenCaptureKit run recorded just the editor. The MIDI test verifies computer key pass-through, click-generated note numbers, and low and high register changes through note 127.

These are controlled host tests. They do not establish how a particular Live installation groups windows on a second display or in Stage Manager.

## Edits and decisions in 1.1.0

The interactive test used the native editor and a real ChatGPT session. The host changed all eight macros, then asked for a timbre edit. A manual gesture and a VST3 parameter change arrived while work was in flight. After the edit the audio differed, all eight final positions matched, and Undo and Redo restored the corresponding program and chat. A second request changed only Delay to 21%. A new process reopened the resulting state.

A separate run sent a request for a dotted-eighth delay during review. The first audition received a revision decision. The designer produced a tempo-dependent delay, auditioned again and approved the second result. Only one state reached the editor. Without additional user feedback, two acoustic studies took two and three auditions respectively. The reviewer made its own decisions. The result from a single reference was more convincing than the text-only keyboard study.

The deterministic tests also exercise seven consecutive revisions, an invalid intermediate program, a new program sent with an approval, an interrupted review and an approval that races a user message. These test the state machine, not subjective sound quality.

## Context and media

One four-turn test used Astra at medium reasoning with a two-second stereo signal. The model identified which channel began first, recalled a project label and a changed tempo, called the lab to replay the recording and reported its duration. The client reported 828,400 usable context tokens. On a repeat run 16,785 of 17,003 input tokens came from cache on the second turn. The last turn used 17,367 cached tokens out of 17,578. These are observed values for one session, not a guaranteed cache rate.

An offline transport test used Codex CLI 0.180.0 against a local test responder with generated WAVs. With notification media omitted, the responder still received the same 35 byte-identical audio parts across the requests. The client returned zero redundant audio copies instead of nine. In both runs the first audio compaction followed 1,398 seconds retained plus another second submitted. All nine text messages survived. That separate audio budget can be reached long before the text window fills. This test measures transport, not model perception.

## Spectral reconstruction

A private exercise used 42 isolated references across a range of durations and spectra. The designer used a ChatGPT session through Codex CLI. Test material and reference-derived presets are excluded from the repository.

Each comparison used the original sample rate, the detected anchor note, velocity 100, Output at 75%, centered Tune and the original envelope. The reference and render were subtracted directly with no time alignment. The median residual was **-92.5 dB relative to the input RMS**. Two floating-point sources exceeded full scale and received a linked gain reduction. The largest reduction was 1.24 dB. As a separate diagnostic, after fitting one common gain per stereo pair, the median residual was -92.6 dB.

Across octave shifts, median cosine similarity of 5 ms smoothed amplitude envelopes was 0.993. The median change in the last audible window was 7.5 ms and the largest was 90 ms. Frequency shifts, the listening threshold and energy close to Nyquist can affect the measured endpoint. The note clock itself runs independently of pitch.

The trials exposed a control-test blind spot. Ten early one-shot requests were rejected when the test moved Release only toward its maximum. The revised test checks both directions and an interior value. All ten passed a new run. These observations cover the tested recordings. They cannot establish that a synthesized instrument will sound identical on every key or that a text prompt will always produce a realistic instrument.

## Processing probes

- A host-buffer regression used calls of 1, 7, 16, 31 and 64 frames with two overlapping notes, a wheel gesture and note release. A separate VST3 host rendered five instruments in 31- and 128-frame buffers. Their float samples matched exactly.
- On a stereo spectral instrument with shared feedback and reverb, eight active voices at 48 kHz in 64-frame blocks used about 19% of a block on average. No block missed the deadline in this 1,125-block run. This percentage describes one audio thread, not system CPU.
- A sinusoid at 344.71 Hz with amplitude 0.29 and phase 0.31 radians verified the arbitrary-frequency meter. An irregular response grid with 1,024 partials produced a selected component at index 301. Changing the spectral envelope clock left the measured fundamental stable.

- A 9.1 kHz saturated sine at 48 kHz produced a 20.7 kHz alias about 10 dB below the fundamental. With 2x oversampling the component was about 93 dB below it. This is one nonlinear test, not a general distortion specification.
- A 250 ms stereo response was checked against offline linear convolution. The relative RMS difference was below -119 dB in each channel.
- On the test machine, an eight-note spectral patch at 48 kHz and a 64-frame buffer used about 9% of the block period on average. A 12-note stress run had one late block out of 1,125. A dense 30-layer experiment used over half a block with four simultaneous notes. CPU demand depends on the program, voice count, buffer size and other work on the machine.

## Boundaries

The microphone test exercises the transport and conversion path with a known signal. It does not verify a physical microphone or an individual Mac's privacy permissions. Screen recording used one display. The package has no Apple Developer ID signature or notarization. The plug-in and helper have local ad hoc signatures.

See [build and test](development.md) for the reproducible offline checks.
