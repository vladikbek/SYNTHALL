<p align="center">
  <img src="docs/media/mark.gif" width="92" height="92" alt="">
</p>

<h1 align="center">SYNTHALL</h1>
<p align="center">A VST3 instrument you design in chat and play over MIDI.</p>
<p align="center">
  <strong>1.1.1</strong> &nbsp; / &nbsp; Apple silicon &nbsp; / &nbsp; macOS 13+ &nbsp; / &nbsp; MIT
</p>
<p align="center">
  <a href="https://github.com/vladikbek/SYNTHALL/releases/download/v1.1.1/SYNTHALL-1.1.1-macOS-arm64.pkg"><strong>Download installer</strong></a> &nbsp; | &nbsp;
  <a href="https://github.com/vladikbek/SYNTHALL/releases/download/v1.1.1/SYNTHALL-1.1.1-macOS-arm64.zip">VST3 ZIP</a> &nbsp; | &nbsp;
  <a href="docs/development.md">Build this version</a> &nbsp; | &nbsp;
  <a href="docs/install.md">Installation</a> &nbsp; | &nbsp;
  <a href="docs/guide.md">User guide</a> &nbsp; | &nbsp;
  <a href="docs/patches.md">Patch language</a>
</p>

![Ribbon Lead, a sound designed in chat, with eight controls and the keyboard](docs/media/instrument.jpg)

[Watch Ribbon Lead respond to MIDI, wheel and automation](docs/media/preview.mp4?raw=true)

> Build a wide, bright lead with a sharp attack and a soft edge. Let velocity add bite.

This request produced the instrument above. The next message asked for a wheel mapping while the designer was still working. Both messages shaped the same patch.

## First session

1. Quit your audio host and [install SYNTHALL](docs/install.md). You can also send the installation guide to a coding agent.
2. Load the plug-in on a MIDI track. A new instance starts silent. Open the gear to check Codex CLI and sign in with ChatGPT.
3. Describe an instrument or drop in a one-shot and press Return. Play the result, move its controls, then ask for a change in the same chat.

[Release notes and checksums](https://github.com/vladikbek/SYNTHALL/releases/tag/v1.1.1)

The VST3 has an ad hoc signature. The installer is unsigned and the release is not notarized. Read [verification and installation](docs/install.md) before opening it.

## One chat, one instrument

| Start from a reference | Refine it while it renders |
| --- | --- |
| ![Audio and image attached inside the message](docs/media/attachment.jpg) | ![Additional instructions in the active request](docs/media/design.jpg) |
| Combine text with audio, images or microphone input. Dictation writes editable text. | Send a follow-up while the patch is in progress. Stop is a separate action. |

**Play an uploaded sound.** A spectral match fits oscillator frequencies, envelopes and stereo phase. The pitch clock is independent of the envelope clock. Release damps the components that are already sounding. Sustain can extend a tone without repeating its attack. Literal sampling is available on request.

**Change how it works.** The designer writes a bounded Python program. It can render drafts, run its own calculations, plot spectra, audition different notes and compare against your reference at equal loudness. Open the sound menu to inspect or edit the source. The compiled graph runs in native code.

**Keep the result.** Use the disk icon to save a preset. Undo and Redo move the sound and conversation together. The plus beside the preset name starts over after confirmation. Saved presets stay in the library.

**Hand off the session.** The DAW stores the graph, controls, spectra, any required audio and available artwork. A collaborator with the same plug-in version can play it offline. No account, source files or external Python installation are needed for playback.

## Inside the designer

The [sound design guide](docs/designer.md) is the instruction text shipped with the instrument. The build includes the same Markdown file, and the designer appends the function signatures from the compiler. The [private lab](docs/lab.md) can play MIDI gestures through the engine, measure a single frequency over time and turn the result into editable data. No instrument name selects a hidden sound generator.

## Hosting and authoring

Chat uses the signed-in Codex CLI. Available models and reasoning levels come from the account. GPT Image runs independently, so playback can start before the cover is ready. ChatGPT access, feature availability and usage limits depend on the subscription.

The audio callback has no model calls, Python, file access or network work. Patches select their own voice count. Default processing adds zero frames of latency. Optional 2x or 4x oversampling adds 16 frames, reported to the host. Complex programs can still use substantial CPU.

## Build from source

Use an Apple silicon Mac with the Xcode command line tools, CMake 3.25+ and Python 3.9+.

```sh
./scripts/build.sh
./scripts/test.sh
./scripts/package.sh
```

Builds go to `build/dist`. The build scripts leave the installed plug-in alone.

[Install](docs/install.md) | [Play and automate](docs/guide.md) | [Python and DSP](docs/patches.md) | [Private lab](docs/lab.md) | [Data flow](docs/privacy.md) | [Engineering](docs/development.md) | [Validation](docs/validation.md) | [Changes](CHANGELOG.md)

[MIT license](LICENSE) for SYNTHALL. [Third-party notices](THIRD_PARTY.md) cover the SDK, Python and Onest.
