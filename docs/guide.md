# Play, design and share

## Start a sound

Load SYNTHALL on a MIDI instrument track. A new instance opens in Chat and makes no sound until you create or load an instrument. Play a controller or click the piano keys. When incoming MIDI moves outside the displayed range, the keyboard follows it. Only the visible keys change. The incoming pitch and the sound's tuning stay the same.

Arm the MIDI track in your DAW and use its computer MIDI keyboard and octave commands. SYNTHALL leaves the note keys to the host. In Live, MIDI note 60 is labeled C3. The on-screen keys still audition the instrument and send notes on the optional VST3 output. Recording those events depends on the host's plug-in MIDI routing.

## Window in Live

Open the editor with Live's standard plug-in window control. SYNTHALL requests an independent macOS window automatically. Drag the title bar or an empty part of the top strip. No global Live preferences are changed. Live still controls when it opens and closes plug-in views, including its Auto-Hide option.

## Make a sound

![Chat on first open](media/chat.jpg)

Each instance has one conversation. Click the SYNTHALL wordmark to check the installed version and open the repository. The three suggestions come from a local library of word pairs. Clicking one fills the input. Edit it before sending.

- Type any description and press Return. Shift + Return inserts a line break.
- Drag audio or images onto the window, paste them, or choose **+** to browse. The composer accepts four attachments in total.
- For a quick match, send a single audio file with an empty prompt. Add text to change the result. A clean isolated note gives the clearest pitch and envelope measurements.
- For a loop, describe which timbre to focus on. The designer can build a new instrument inspired by the sound.
- Use **+ > Record a sound** to capture an audio reference. The microphone beside Send is for dictation. Stop it, check the transcript and send it with the attachments.
- **+ > Resample current sound** captures a three-second C note from the actual engine. Use it as a layer in another design.
- For an offline sketch, attach audio and choose **+ > Make an instant patch offline**. This builds an instrument from the first audio attachment with a local spectral model. No request goes to ChatGPT.

The decoder takes the first eight seconds. Mono and stereo recordings keep their channel layout. Native 44.1 and 48 kHz material keeps its original analysis clock. Other rates are converted to 48 kHz. The designer receives a full-band WAV and measurements. A separate 24 kHz analysis copy is used to estimate periods. The microphone tool can record up to eight seconds of sound or sixty seconds of dictation. If access is denied, check **System Settings > Privacy & Security > Microphone** for SYNTHALL Capture.

## Play a spectral match

A match fits oscillators to the input. The keyboard marks the detected root. On an isolated note, play that key at velocity 100 with Output at 75%, the default controls and no bend or wheel to check the original level. Tune at 50 keeps the measured tuning. A stable pitch that falls between keys may start with a correction. Changing pitch leaves the time positions of the envelopes intact.

Sustain can extend the body with independently oscillating modes. Release damps the current sound after key-up. A patch can also use a minimum gate for hits that should finish on short MIDI notes. For an instrument that must follow key length immediately, ask for a normal MIDI gate.

A chord contains several pitches and some recordings have no stable root. Say which note you expect and ask for a tuning change if needed. A single recording supplies one articulation. The surrounding notes and velocity response are synthesized.

## Choose a model

![Reasoning slider in the composer](media/model.jpg)

Select the model label beside the microphone. Drag the slider to choose a reasoning level. Click the model name to see alternatives. Audio and image icons show what the CLI reports for each model. Higher effort can take longer. Dictation uses a compatible audio model separately.

Your sound stays playable during a request. Send another message with Return or the arrow to steer the same request. The adjacent square stops it. One check marks a sent message. Two checks mean Codex has acknowledged the message. They do not mean the edit has finished. An instruction that arrives at the end of a turn continues in the same conversation.

The three steps for a text request are Design, Test and Review. An audio reference adds Listen and replaces Review with Compare. The current segment estimates progress between events. A moving icon on Chat shows work in progress while you play in Instrument. The designer hears the rendered draft when the model supports audio. It can request another pass. A revision is rendered again. Only the approved result replaces the current instrument. If a review fails or you stop it, the existing sound stays playable.

![Steering a request from Chat](media/design.jpg)

The illustration is generated separately. You can start playing right away. If generation fails, use **Create cover** in the sound menu when available.

![A completed request with a playable patch card](media/answer.jpg)

Select a card to open that version. The header arrows move the sound, its macro values, the conversation and remembered reference together. A new edit after Undo replaces the redo branch. A new project instance starts its own conversation. Reopening the editor on the same loaded instance keeps recent messages. Reopening a DAW project restores sound and code, without the chat transcript.

The plus next to the preset name starts a **New sound**. Confirm to clear the conversation, sound and local undo history. Save a sound first if you want to keep it. The plus inside the composer adds attachments.

## Set pitch bend range

Ask in Chat, “Set pitch bend to ±12 semitones and keep everything else unchanged.” The range belongs to the instrument. The default is ±2 semitones. Use zero to disable bending or choose a range up to ±96 semitones. You can also ask for a dedicated Bend Range macro to automate the depth. The PB wheel controls the current bend and springs back to center.

## Shape and automate

A new design defaults to eight controls including Release. Ask for more controls to add pages, up to 32. Each slot keeps its VST parameter ID. The title begins with its slot number. Refinements retain matching names when possible. Changing the timbre preserves dialed-in macro positions, including compatible changes made while the designer works. To move a control explicitly, ask for its name and setting, for example, “Set only Delay to 21%.” A new instrument can assign a different meaning to the same slot. Audition old automation after replacing a patch.

| Gesture | Result |
| --- | --- |
| Drag up or right | Raise a knob |
| Shift + drag | Make a fine adjustment |
| Double-click or Option + click | Restore the patch default |
| Drag PB and release | Bend pitch, then return to center |
| Drag MW | Change the mod wheel |
| Dry | Bypass the effect chain and use the optional clean voice tap |
| Output | Set the master level |

Dry keeps the original voice when the patch has no separate clean tap. Embedded voice processing can be part of the instrument itself.

For Live, show the plug-in's parameter panel, enter Configure when needed and move the control in SYNTHALL. Choose that parameter in the automation lane. See [Configure Mode](https://www.ableton.com/en/manual/using-plug-ins/) and [recording automation](https://www.ableton.com/en/manual/automation-and-editing-envelopes/).

For FL Studio, move a control, then use **Tools > Last tweaked > Create automation clip**. Confirm the intended name at the top of the menu. See [Image-Line's Tools menu](https://www.image-line.com/fl-studio-learning/fl-studio-online-manual/html/menu_tools.htm).

Host tempo, quarter-note position, meter, play state and loop range are available to the designer when supplied by the host. A patch can sync its movement to the timeline, or run freely.

MIDI CC1, CC7 and CC64 map to Mod Wheel, Output and Sustain. Pitch bend and channel pressure have dedicated parameters. Additional per-control CC mappings and VST3 Note Expression depend on host support. When a host intercepts CC1, automate the exposed Mod Wheel parameter directly.

## Save a preset

![Preset library with names and tags](media/collection.jpg)

Click the sound name above the keyboard to open **Presets**. Choose **Save current**, edit the name, add tags with comma or Return, then save. Click a tag's cross to remove it. Search by name or tag. The disk button beside the sound name opens the same save form. With the editor focused, Command + S also works when the host forwards it.

Use the three-dot menu to open or export a `.synthall` file, inspect or edit Python, resample the current sound or release all notes. The library lives in `~/Library/Application Support/SYNTHALL/Presets/`. Copying a preset file into this directory makes it available the next time you open the library.

## Collaborate

1. Save the DAW project after the instrument loads. Save again if you want artwork that arrived later.
2. Share the project or export one `.synthall` file. MIDI notes and automation lanes belong to the DAW project.
3. The other musician installs the same SYNTHALL version on Apple silicon. The stored patch runs without Codex, a ChatGPT account, a separate Python installation or the original file path.

A patch that plays a sampled layer embeds its audio. A spectral patch embeds derived coefficients. Check [what travels with a project](privacy.md) before sharing.
