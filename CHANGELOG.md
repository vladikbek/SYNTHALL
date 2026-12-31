# Changes

## 1.1.1 - 2026-12-31

- In Live, the editor opens as an independent window. Drag the title or unused header area to move it.
- The keyboard now follows incoming MIDI. Host shortcuts control computer notes and octaves. Removing the octave selector gives the playable keys more space.
- Fixed the doubled bottom stroke on the save icon.
- Verified per-patch pitch bend depth, including changes requested in Chat and ranges driven by an automatable macro.
- Added host tests for panel movement, resizing, view removal and MIDI range changes.

### Included from the 1.1 development cycle

### Play and edit

- New instances start silent. The plus beside the preset name clears the current sound and conversation after confirmation. Saved presets remain in the library.
- An edit keeps the current macro positions, including changes made while the designer is working. A request to set one control leaves the rest alone. Undo and Redo restore sound, settings and conversation together.
- Repeated notes, velocity edits, missing or reused note IDs and stale note-offs have dedicated host tests. Project tempo, play state, beat position and meter are available to the instrument.
- The Chat tab indicates background work while Instrument stays playable. Select the wordmark for version and project details.

### Design

- Send another message during a request, including during the listening pass. The designer reviews the revised instrument before applying it. The original stays playable throughout.
- Full-band stereo spectra keep note pitch independent of envelope timing. The writer can address partials, irregular velocity and time grids, continuous spectral clocks, lookup curves, custom feedback and stereo processing.
- The lab can play MIDI gestures, measure amplitude and phase at an arbitrary frequency, inspect spectrograms, listen to real renders and turn measurements into editable parameters.
- The ChatGPT session reuses a stable instruction prefix and the current conversation. Cover art runs separately. Installation and sharing are documented in English.

See the [designer guide](docs/designer.md), [lab](docs/lab.md) and [validation report](docs/validation.md).

## 1.0.0 - 2026-12-30

First macOS release for Apple silicon.

- Design a playable instrument from a description, image, recording or one-shot. Refine it in a single conversation.
- Use a ChatGPT subscription through Codex CLI. Select the model and reasoning level in the composer.
- Play eight factory instruments offline, including a physical guitar, an orchestral ensemble and a three-band growl bass.
- Automate control slots, pitch bend, mod wheel, sustain, pressure, Dry and output. Save presets with tags and cover art.
- Send a project to another Mac with the compiled patch and required audio inside the session.
- Edit Python directly. Inspect a patch before playing it with the same native engine used by the host.

See [test results and limitations](docs/validation.md) and [installation](docs/install.md).
