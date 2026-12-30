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

1. [The editor](../src/Editor.mm) collects a request and typed attachments. It talks to a one-request helper through pipes. The CLI owns authentication. The microphone application has its own permission prompt.
2. [The designer](../python/worker.py) selects a model and reasoning effort from the CLI. A structured response supplies metadata, a short answer and Python source. An explicit test request with `trace` enabled can also return stage timing, graph size, validation errors and measurements. The UI does not store this trace.
3. [The compiler](../python/patch.py) interprets whitelisted Python syntax, expands loops, shares pure subexpressions, removes unreachable nodes and generates a forward-only signal graph. [Reference analysis](../python/analyze.py) extracts harmonics, residual bands and an amplitude contour.
4. [Native validation](../src/State.mm) checks sizes, operation arity, reference indices, slot addresses, dependencies and scopes. It builds the band-limited tables before publishing the program. A corrupt or unsupported state fails without replacing the current graph.
5. The helper [auditions](../src/Render.mm) the compiled sound using the same native engine as the VST3. The [offline checks](../src/Audit.hpp) exercise different registers, velocity, overlapping notes, the wheel and the controls. A reference request can send a comparison render back to the model.
6. [The processor](../src/Plugin.mm) swaps the prepared graph at the start of a block. A three-slot exchange moves ownership between one serialized writer and one audio reader. Audio processing never allocates patch storage or frees the previous graph.
7. [The engine](../src/Engine.cpp) evaluates short runs of 16 frames between events. Feedback and custom stereo graphs retain single-sample order. VST3 events split the run at the requested sample offsets. Automation follows the host's value queues, with smoothing on continuous parameters.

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

`.synthall` files contain versioned JSON. The component state wraps the same JSON with a twelve-byte little-endian header containing the `SYN1` magic, byte length and CRC32. An 8 MiB payload cap bounds reads. The decoder validates the graph independently of the source.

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
