# Install SYNTHALL

You need an Apple silicon Mac, macOS 13 or later and a host that accepts VST3 instruments. Use the native arm64 version of the host. There is no Audio Unit, VST2 or Intel binary.

## Install for this user

1. Quit the host. Download the macOS package from [Releases](../../../releases/latest).
2. Open the package in Finder and complete installation for the current user.
3. Open the DAW, scan for VST3 plug-ins and add SYNTHALL as an instrument.

The package places one bundle at `~/Library/Audio/Plug-Ins/VST3/SYNTHALL.vst3`. It does not install a background service, system Python or Codex.

For manual installation, unzip the VST3 archive. In Finder press **Shift + Command + G**, enter `~/Library/Audio/Plug-Ins/VST3/` and copy the entire `SYNTHALL.vst3` bundle there. Create the VST3 folder if needed. Use a single copy so the scanner sees one instrument.

## Verify a download

The release includes `SHA256SUMS.txt`. In Terminal, open the folder containing the downloaded files and run the line that matches your download.

```sh
shasum -a 256 SYNTHALL-1.0.0-macOS-arm64.pkg
shasum -a 256 SYNTHALL-1.0.0-macOS-arm64.zip
```

Compare the result with the corresponding line in the release checksum file. The bundle uses a local ad hoc signature. The package has no Developer ID Installer signature or Apple notarization. If macOS blocks the package, review [Apple's instructions for opening a trusted download](https://support.apple.com/en-us/102445). You can also build from [the source](development.md).

## Connect ChatGPT

Play a factory preset first. Open the gear in Chat to see what is available on this Mac.

| Status | Action |
| --- | --- |
| ChatGPT connected | Close settings and type a request. |
| Install Codex CLI | Open the [official install guide](https://developers.openai.com/codex/cli/) or copy the command from settings and run it in Terminal. Choose **Check setup**. |
| Sign in with ChatGPT | Choose **Sign in with ChatGPT** and complete the browser flow. The CLI handles credentials. |
| Connection unavailable | Check the network and update the CLI. Test `codex login status` in Terminal. |
| Attachment unsupported | Select a model marked with the matching audio or image icon. |

The tested CLI is 0.180.0. Features are discovered at runtime. A ChatGPT plan with Codex access is required for chat. The plug-in does not offer API-key billing. See [Codex authentication](https://developers.openai.com/codex/auth/).

![The connection panel showing available inputs](media/setup.jpg)

## Scan a host

**Ableton Live**. Go to Settings, open Plug-Ins, enable the VST3 system folders and rescan. Find SYNTHALL under Plug-Ins and drag it to a MIDI track. [Live plug-in manual](https://www.ableton.com/en/live-manual/12/using-plug-ins/)

**FL Studio**. Open Options, File settings, Manage plugins. Enable Verify plugins and scan for installed plug-ins. Open SYNTHALL under Generators in the plug-in database. [FL Studio plug-in manual](https://www.image-line.com/fl-studio-learning/fl-studio-online-manual/html/basics_externalplugins.htm)

These are host-manual instructions. Release testing used the SDK validator, an independent test host and Pedalboard. Live and FL Studio were not opened.

## Backup and removal

Save any open sessions and copy the saved sounds you want to keep from `~/Library/Application Support/SYNTHALL/Presets/`. Quit the host. Remove only `SYNTHALL.vst3` from your personal VST3 folder and rescan. Presets remain in Application Support. Reinstall the matching version before opening projects that depend on it.
