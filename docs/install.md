# Install SYNTHALL

You need an Apple silicon Mac, macOS 13 or later and a host that accepts VST3 instruments. Use the native arm64 version of the host. There is no Audio Unit, VST2 or Intel binary.

## Install this preview

If you have the local 1.1.1 package, use it with its supplied checksums. The 1.1.1 preview is not on the public releases page. You can also [build this checkout](development.md). Use the following request with the ZIP and checksum file attached.

> Install this local SYNTHALL 1.1.1 VST3 for my user only. Verify the attached ZIP against its supplied checksum, check that the host is closed, back up the current bundle and install the complete plug-in. Confirm arm64, version and signature. Keep my presets, projects and security settings unchanged.

## Ask your coding agent to install a public release

Send your agent [this repository](https://github.com/vladikbek/SYNTHALL) and the following request.

> Install the latest stable SYNTHALL release on this Apple silicon Mac. Use its official arm64 ZIP and check the SHA-256 digest against the release. Check for existing copies and wait until any hosts using the plug-in are closed. Back up the installed bundle, install the whole VST3 for my user and verify the installed version, architecture and signature. Keep my presets and projects. Check Codex CLI and guide me through ChatGPT sign-in if needed. Leave security settings alone.

Your agent needs permission to work with local files. The manual steps below work without an agent.

## Install for this user

1. Quit the host. Use the matching local macOS package or choose a published build from [Releases](https://github.com/vladikbek/SYNTHALL/releases).
2. Open the package in Finder and complete installation for the current user.
3. Open the DAW, scan for VST3 plug-ins and add SYNTHALL as an instrument. Click the wordmark to verify the version.
4. Describe a sound in Chat, send a reference, or choose a saved preset. Play a MIDI note when the instrument is ready.

The package places one bundle at `~/Library/Audio/Plug-Ins/VST3/SYNTHALL.vst3`. It does not install a background service, system Python or Codex.

For manual installation, unzip the VST3 archive. In Finder press **Shift + Command + G**, enter `~/Library/Audio/Plug-Ins/VST3/` and copy the entire `SYNTHALL.vst3` bundle there. Create the VST3 folder if needed. Use a single copy so the scanner sees one instrument.

## Verify a download

The release includes `SHA256SUMS.txt`. In Terminal, open the folder containing the downloaded files and run the line that matches your download.

```sh
shasum -a 256 SYNTHALL-1.1.1-macOS-arm64.pkg
shasum -a 256 SYNTHALL-1.1.1-macOS-arm64.zip
```

For another version, substitute its actual filenames. Compare the result with the corresponding line in the matching checksum file. The bundle uses a local ad hoc signature. The package has no Developer ID Installer signature or Apple notarization. If macOS blocks the package, review [Apple's instructions for opening a trusted download](https://support.apple.com/en-us/102445). You can also build from [the source](development.md).

## Connect ChatGPT

A new instance is silent. Open the gear in Chat to check this Mac. You can play saved sounds without connecting.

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

In **Ableton Live**, go to Settings, open Plug-Ins, enable the VST3 system folders and rescan. Find SYNTHALL under Plug-Ins and drag it to a MIDI track. Use the plug-in edit button to show its window. Auto-Open and Auto-Hide are Live settings. [Live plug-in manual](https://www.ableton.com/en/manual/using-plug-ins/)

In **FL Studio**, open Options, File settings, Manage plugins. Enable Verify plugins and scan for installed plug-ins. Open SYNTHALL under Generators in the plug-in database. [FL Studio plug-in manual](https://www.image-line.com/fl-studio-learning/fl-studio-online-manual/html/basics_externalplugins.htm)

These are host-manual instructions. Release testing used the SDK validator, an independent test host and Pedalboard. The 1.1 release was not tested inside either DAW.

## Backup and removal

Save any open sessions and copy the saved sounds you want to keep from `~/Library/Application Support/SYNTHALL/Presets/`. Quit the host. Remove only `SYNTHALL.vst3` from your personal VST3 folder and rescan. Presets remain in Application Support. Reinstall the matching version before opening projects that depend on it.
