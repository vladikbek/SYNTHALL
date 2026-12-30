<p align="center">
  <img src="docs/media/mark.gif" width="104" height="104" alt="">
</p>

<h1 align="center">SYNTHALL</h1>
<p align="center">A VST3 instrument you design in chat and play over MIDI.</p>
<p align="center">
  <strong>macOS 13+</strong> &nbsp; / &nbsp; Apple silicon &nbsp; / &nbsp; MIT
</p>
<p align="center">
  <a href="../../releases/latest/download/SYNTHALL-1.0.0-macOS-arm64.pkg"><strong>Download installer</strong></a> &nbsp; | &nbsp;
  <a href="../../releases/latest/download/SYNTHALL-1.0.0-macOS-arm64.zip">VST3 zip</a> &nbsp; | &nbsp;
  <a href="docs/guide.md">User guide</a> &nbsp; | &nbsp;
  <a href="docs/patches.md">Write a patch</a>
</p>

![The Prism Keys instrument with eight controls, pitch bend, mod wheel and a playable keyboard](docs/media/instrument.jpg)

[Watch the 12-second MIDI demo](docs/media/preview.mp4?raw=true)

> Make an electric guitar. Let velocity move the pick from soft fingers to a hard nail. Put vibrato on the wheel.

Start with words, a picture, a one-shot or a recording. SYNTHALL writes a Python patch, renders a test note and checks the controls. Switch to **Instrument** to play it. Ask for another change in the same conversation.

Your DAW saves the playable signal graph, control positions, source, wave tables and any audio the patch needs. A collaborator with the same plug-in can open the session offline. Only the designer needs a ChatGPT account with Codex access.

## First note

1. Download the [installer](../../releases/latest/download/SYNTHALL-1.0.0-macOS-arm64.pkg) and quit your audio host. The installer uses your personal VST3 folder.
2. Reopen your host in native Apple silicon mode and scan VST3 instruments. Put **SYNTHALL** on a MIDI track.
3. Play a note. The eight factory presets work immediately. Open **Chat** to design another sound.

The plug-in is ad hoc signed. The installer is unsigned and the release is not notarized. macOS may ask you to approve it. See [installation, verification and removal](docs/install.md).

## Two views, one sound

| Chat | Instrument |
| --- | --- |
| ![Audio and image attachments above the message](docs/media/attachment.jpg) | ![The resulting Faceted Wire Guitar with instrument-specific controls](docs/media/generated.jpg) |
| Add a sound and a picture to the same prompt. Use the microphone for dictation. | Move a control to record host automation. Use **Dry** to hear the unprocessed signal when available. |

**Chat** uses the signed-in Codex CLI. The settings panel checks the connection and offers sign-in. It defaults to GPT-6.3 Astra with Medium reasoning when available. The model menu follows the capabilities of your account. GPT Image makes cover art separately, so you can play while it renders.

**Instrument** runs the DSP in native code. The audio callback has no network, Python, model calls or added lookahead. Each patch chooses its own voice allocation, MIDI behavior, signal flow and effects.

## Inside the bank

[Listen to the orchestra](../../releases/latest/download/Grand-Arc-Orchestra.mp3) &nbsp; / &nbsp; [Fingerstyle guitar](../../releases/latest/download/Palmwood-Guitar.mp3) &nbsp; / &nbsp; [Multiband bass](../../releases/latest/download/Serrated-Jaw-Bass.mp3)

Each preview is a short MIDI performance rendered directly by the VST3 test host.

| Instrument | What to try | Source |
| --- | --- | --- |
| Prism Keys | Strike a chord softly, then bring up Glass. | [FM keys](patches/01_prism.py) |
| Snap Core Bass | Overlap two low notes to hear the glide. | [Mono bass](patches/02_snap_core.py) |
| Tidal Pad | Move Morph to travel between wave shapes. | [Wavetable](patches/03_tidal.py) |
| Strata Lead | Blend detuned saws and sweep the filter. | [Lead](patches/04_strata.py) |
| Lattice Pluck | Change the spacing of reflections with Size. | [Feedback](patches/05_lattice.py) |
| Palmwood Guitar | Change Pick Position and Palm Mute on the same note. | [Physical model](patches/06_palmwood.py) |
| Grand Arc Orchestra | Hold a chord and raise the wheel to bring in brass, winds and choir. | [Ensemble](patches/07_stage.py) |
| Serrated Jaw Bass | Sweep the vowel and compare the three-band processing against Dry. | [Multiband bass](patches/08_razor.py) |

Save a patch from **Presets**. Names and tags are searchable. Export a single `.synthall` file to use it on another Mac.

## Build

On Apple silicon with Xcode, CMake 3.25+ and Python 3.9+ available, run

```sh
./scripts/build.sh
./scripts/test.sh
```

The build pins the Steinberg SDK and verifies the CPython source archive. It leaves your plug-in folders alone. See [engineering notes](docs/development.md) for the package build and test host.

[Install](docs/install.md) | [Play and automate](docs/guide.md) | [Patch language](docs/patches.md) | [Data flow](docs/privacy.md) | [Validation](docs/validation.md) | [Changes](CHANGELOG.md)

[MIT license](LICENSE) for SYNTHALL. [Third-party notices](THIRD_PARTY.md) cover the SDK, Python and Onest. Independent project.
