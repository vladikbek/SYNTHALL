# Build and test

Use a native Apple silicon shell with macOS, Xcode or the Apple command line tools, CMake 3.25 or newer, Git and Python 3.9 or newer. The initial build needs network access to fetch the dependencies.

```sh
./scripts/build.sh
./scripts/test.sh
GUI_TESTS=1 ./scripts/test.sh
./scripts/package.sh
```

`build/dist` contains the VST3, a zip archive, a per-user Installer package and SHA-256 checksums. Packaging extracts both archives, compares their files, checks code signatures and runs the host against each copy. None of the scripts install the plug-in. The optional GUI tests need a macOS login session. They use a synthetic input fixture and an isolated preset directory.

### Reproducible inputs

| Variable | Default | Use |
| --- | --- | --- |
| `BUILD_DIR` | `build` | Output directory for build, test and package commands |
| `DEPS_DIR` | `.deps` | Downloaded source trees |
| `VST3_SDK` | `.deps/vst3sdk` | Optional local SDK checkout. Supply the pinned revision with base, cmake, pluginterfaces and public.sdk initialized |
| `JOBS` | `6` | Parallel build jobs |

The SDK is pinned in [sdk.sh](../scripts/sdk.sh). [runtime.sh](../scripts/runtime.sh) checks the SHA-256 digest of CPython 3.14.11. It builds a static interpreter for the helper, without a system install. Start with a fresh dependency directory after changing that interpreter build.

## Signal path

1. [The editor](../src/Editor.mm) collects a request and typed attachments. Each editor has a private line-framed pipe for successive design requests and additional steering messages. Other jobs use a single request per helper. The CLI owns authentication. The microphone application has its own permission prompt.
2. [The designer](../python/worker.py) selects a model and reasoning effort from the CLI. The designer can render drafts and inspect WAVs in the [private lab](lab.md). A structured response supplies metadata, a short answer and Python source. An explicit test request with `trace` enabled can also return stage timing, graph size, validation errors and measurements. The UI does not store this trace.
3. [The compiler](../python/patch.py) interprets whitelisted Python syntax, expands loops, shares pure subexpressions, removes unreachable nodes and generates a forward-only signal graph. [Reference analysis](../python/analyze.py) extracts harmonic, residual and envelope descriptors. The [offline fitter](../src/Fit.cpp) estimates sinusoidal components with independent stereo coefficients at three time resolutions. The [oscillator bank](../src/Modes.cpp) renders the parameters directly and keeps oscillator phase advancement separate from the note clock.
4. [Native validation](../src/State.mm) checks sizes, operation arity, reference indices, slot addresses, dependencies and scopes. It builds the band-limited tables before publishing the program. A corrupt or unsupported state fails without replacing the current graph.
5. The helper [auditions](../src/Render.mm) the compiled sound using the same native engine as the VST3. The [offline checks](../src/Audit.hpp) exercise different registers, velocity, overlapping notes, the wheel and the controls. The helper supplies the designer with native renders and measurement data. Checks for stereo, integrated loudness and true peak run outside the audio callback.
6. [The processor](../src/Plugin.mm) swaps the prepared graph at the start of a block. A three-slot exchange moves ownership between one serialized writer and one audio reader. Audio processing never allocates patch storage or frees the previous graph.
7. [The engine](../src/Engine.cpp) evaluates short runs of 16 frames between events. Feedback and custom stereo graphs retain single-sample order. Each active spectral voice advances its oscillator bank in note-relative tiles. Host block boundaries leave the partials, phase and envelope clock intact. A key change or release invalidates pending samples at the event. VST3 events split the run at the requested sample offsets. Automation follows the host's value queues, with smoothing on continuous parameters.

## Conversation lifetime

The [designer guide](designer.md) ships as Markdown in the helper's resource archive. [The prefix builder](../python/brief.py) appends a deterministic compiler index. User text, live values, attachments and transport stay in the turn. Do not add dates, instance identifiers, random examples or attachment text to the shared prefix.

The editor uses a dedicated ephemeral thread for one instance. It can keep that thread through window removal. The worker times out after 15 idle minutes. History changes and external patch replacements retire it immediately. A new conversation can replay the editor's text history and current reference. The thread has no external MCP services, shell, writable workspace or personal instructions. The account is checked on connection and before reuse. Editing never requires changing global Codex configuration.

The client requests a window of 872,000 for the tested Astra model. Trust the returned `modelContextWindow` for the actual capacity. The [numeric receipt tracker](../python/context.py) uses the difference between cumulative reports and falls back to the latest sample if totals restart. Cached input is already part of input. Reasoning is already part of output. A compaction invalidates media residency hints. The original recording can always be requested again while retained, and a saved spectrum has its own reconstruction path.

If the CLI advertises `omit_app_server_notification_media`, the client asks it to omit redundant media in notifications. An explicit rejection of that flag is retried before the prompt, with the optimization removed. A failed design request is never automatically replayed for this reason.

## Drafts and approval

[The review loop](../python/review.py) keeps proposals private. It compiles a proposal, renders it, returns the evidence to the author and waits for an explicit decision. Any new source, selected take or control adjustment requires a new render. A late steering message invalidates an approval in flight. If a user stops work, a provider call fails or an essential input is missing, no unapproved patch reaches the editor. The designer can iterate without a fixed number of creative passes. A 15-minute job deadline and a stop for the same invalid response repeated three times protect against stalled requests.

The graph format, required output, control wiring, sample use, valid numeric data, bounded resource use and memory addresses are structural checks. A quiet note, high peaks, DC, a weak mono sum, a control that depends on playing technique and a slow local probe are observations for the designer. They cannot silently rewrite or discard an instrument. There is no fixed similarity score for artistic acceptance. An explicit `audit` request returns `report` and `observations`.

Host parameter numbers stay stable across an edit. The compiler matches labels first, then MIDI assignments and surviving slots. It remaps the signals before auditioning the actual current values. A separate list describes explicit requests to move a control. The editor merges gestures that arrived during generation just before it installs the result.

## Extension points

- The [analysis helpers](../src/LabSpectrum.hpp) run on the worker. Use the same signal math in the test host and plug-in. A lab-only prototype can omit controls, but saved and installed patches always pass full control validation.
- The Python program, waveform functions, spectral response functions and custom processors live in the patch. An audio thread does not load generated code or libraries. Opening an older project validates data without interpreting the Python source.
- `Engine::process` processes oversampled patches internally and decimates through a windowed sinc filter. The processor notifies the host about changes to its 16-frame delay. Default patches report zero.
- The [convolver](../src/Convolution.cpp) evaluates the first 128 response taps directly and schedules the remaining partitions ahead of time. It prepares kernels at the processing rate outside playback.
- The host owns the VST3 view lifetime. In Live the [window adapter](../src/EditorWindow.hpp) detaches the dedicated editor panel from the arrangement and requests a managed primary window. It restores the panel properties on removal. For a slot embedded in a larger project view, it creates its own resizable window and leaves the surrounding window unchanged. Other hosts retain their own window behavior. The plug-in keeps its canvas for the lifetime of the instrument so in-flight work can finish while the view is detached. Conversation history stays in memory.

## Compatibility

The class ID is `61D6EC97F6B44A1A88E9F2782D42C534`. The component has a stereo output, one 16-channel event input and an optional event output for the virtual keyboard. Both 32-bit and 64-bit VST audio buffers are accepted. Internal audio processing uses float samples.

| VST3 parameter ID | Destination |
| --- | --- |
| 1000-1031 | Design slots 1-32 |
| 1032 | Output |
| 1033 | Pitch bend |
| 1034 | Mod wheel |
| 1035 | Sustain |
| 1036 | Channel pressure |
| 1037 | Hidden all-notes-off command |
| 1038 | Dry |

The editor uses begin, perform and end gestures for parameter changes. A patch change requests refreshed parameter titles, values and MIDI assignments. Host parameter and mapping behavior is documented in [Steinberg's hosting notes](https://steinbergmedia.github.io/vst3_dev_portal/pages/FAQ/Hosting.html).

`.synthall` files contain versioned JSON. The component state wraps the same JSON with a twelve-byte little-endian header containing the `SYN1` magic, byte length and CRC32. A 40 MiB payload cap bounds reads. The decoder validates the graph independently of the source.

## Run the host

```sh
vst="$PWD/build/dist/SYNTHALL.vst3"
./build/synthall-host "$vst" test
./build/synthall-host "$vst" performance
./build/synthall-host "$vst" bench "My Sound.synthall" 4 64
./build/synthall-host "$vst" render "My Sound.synthall" preview.f32
```

The last command renders a single MIDI note at 48 kHz into interleaved stereo float32. A second optional output argument writes test state with non-default controls. Use `probe` with a preset, an existing output directory, reference frequency and note duration to check the control deltas and recall at different buffer sizes.

`synthall-host PLUGIN ui DIRECTORY` opens the editor inside an offscreen test window and checks the connection. `online` also makes a real request and can consume subscription usage. Supply an optional audio filename as the last argument to exercise drag and drop. These checks must use material intended for that account.

## Release checklist

- Run the validator, offline suite, capture fixture and library test from a clean build.
- Confirm a real prompt, a reference request, an edit and cancellation on an authorized ChatGPT account.
- Check the package contents and release checksums. Keep private audio, account details and machine-specific files out of version control.
- Verify host compatibility claims against the applications actually tested. List untested hosts and signing status in the release notes.
