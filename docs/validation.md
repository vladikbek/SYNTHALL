# Validation for 1.0.0

The tests below ran on one Apple silicon Mac. The Steinberg host loaded the built VST3 bundle from disk. The authoring helper ran as a separate process.

## What passed

| Check | Result |
| --- | --- |
| Steinberg SDK 3.8.1 validator | 47 passed, 0 failed |
| Offline test suite | 9 groups, including corrupted state, silence, excessive limiting, mono cancellation and an unused control |
| Factory bank | Eight patches compiled and passed native audio checks |
| MIDI timing | Note event at frame 13, first nonzero output at frame 14 for Prism Keys. Host latency reported as zero |
| Editor | Both views, knob gestures, the Dry switch, preview notes, patch history and reattachment |
| Presets | Save, remove a tag, enter tags with commas, search and restore with art |
| Second host | Pedalboard 0.9.26 recognized the instrument. CC1, pitch bend, sustain and channel pressure changed the audio. State restored with identical output across 64 and 128 frames |
| Online | Text, simultaneous audio and image input, cover generation, dictation from recorded speech, and an edit from eight controls to twelve |
| Microphone transport | Synthetic 48 kHz input returned exactly 24,000 mono frames in one second |
| Distribution | The zip and package payloads were extracted, compared against the staged bundle, signature checked and loaded into the host |

## Reference trials

A private set of 36 input sounds covered 21 one-shots, 10 loops, four vocal clips and one texture. Twenty-two requests targeted resynthesis and fourteen used a sound for inspiration. All produced playable patches with eight controls including Release. Median first-series design time was 28.24 seconds with GPT-6.3 Astra on Medium, excluding artwork. Program behavior and service latency can change.

The final selection was rendered in fresh processes with network, child processes and the source volume blocked. Each of the 36 matched its own saved render sample for sample. This tests **recall**. It does not measure identity to the recording. Acoustic bodies, choirs, changing pitch and irregular transients remain difficult. The original recordings, generated reference bank and prompts are private.

## Complex designs

- Grand Arc Orchestra uses five distinct custom wavetable families. Ten table oscillators feed overlapping instrumental sections. The mod wheel changes the balance.
- Serrated Jaw Bass uses a mono sub, a custom table, FM, moving notches and three independent gain curves. The low and high crossovers are 175 Hz and 2,350 Hz. This is a custom dynamics chain, without an external compressor.
- Palmwood Guitar uses tuned feedback, a noise burst, body resonances, sympathetic vibration and a release brush. Its six voices keep long overlapping tails within a practical budget for this build.

At 48 kHz and a 64-frame buffer, one block lasts 1.333 ms. The host measured 1,125 consecutive blocks per patch, including modulation. Times measure the VST3 process call on the test machine. They are not system CPU percentages.

| Instrument | Held notes | Mean | 99th percentile |
| --- | ---: | ---: | ---: |
| Grand Arc Orchestra | 6 | 0.279 ms | 0.332 ms |
| Serrated Jaw Bass | 1 | 0.026 ms | 0.034 ms |
| Palmwood Guitar | 6 | 0.747 ms | 0.855 ms |

All three completed this 64-frame run within the block duration. A separate guitar test at 128 frames recorded one late block in 562. A 30-layer stress patch with four notes went from 1.909 ms to 0.515 ms per 64-frame block after batching. It still had one outlier. A 512-layer stress patch with a single note missed 23 deadlines in 1,125 blocks. Large graphs may need fewer active voices, simpler modulation or a baked table.

## Limits of these results

Ableton Live, FL Studio, physical MIDI hardware, a live microphone permission prompt and a second physical Mac were not tested. The capture fixture exercises the recording transport with injected samples. The VST3 has a local ad hoc signature. The installer is unsigned and the release has no Apple notarization.
