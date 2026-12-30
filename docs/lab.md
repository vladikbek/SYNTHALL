# The design lab

The lab is a private tool in the instrument's existing conversation. The musician can request a test in ordinary language. The designer can also run its own experiments during a turn. Lab code and graphs stay out of the instrument UI.

## Audition an idea

A tool call has two fields. `source` is a complete [patch program](patches.md), an earlier draft such as `take(2)`, or an empty string for the last successful draft. Before the first draft, an empty string uses the current instrument. `code` is a short numeric experiment. The draft becomes the active sound only after the designer returns it and it passes native validation.

```python
a = ref(0)
b = render(key=60, v=100/127, gate=1.0, seconds=1.6)
print(meter(a))
print(meter(b))
compare(a, b)
plot(spectrum(b, 8192, start=.04)[:1500], "Spectrum in dB")
plot(envelope(b, ms=5), "Level over time")
```

A draft can be inspected across the keyboard.

```python
for key in (48, 60, 72):
    soft = render(key, .3, .3, 1.2)
    hard = render(key, .9, .3, 1.2)
    print(key, meter(soft)["lufs"], meter(hard)["lufs"])
    listen(hard)
```

Use `track(x,hz,ms=50,step=10,side="mid",angle=False)` for a series of amplitudes at a frequency between FFT bins. With `angle=True` the result is phase in radians relative to a continuous cosine. The first and last windows can include zero padding.

## Design an experiment

An early draft can consist of a source and an output alone. Final instruments require connected controls. To work on the active source, pass `current()` in the source field. Use `edit(old,new,...)` in the code field for one or more unambiguous literal replacements. For repeated fragments, inspect numbered source with `lines(first,last)` and use `edit_lines(first,last,replacement)` to change an inclusive range. A failed compile remains editable with `retry()`. Selected drafts are recompiled as complete programs before playback.

Queue events to test the same gesture at different tempos or with different settings. All event positions are in seconds. The test only runs in the helper.

```python
first = note(60, start=.02, gate=.25, v=.45)
point("touch", .16, .8, first)
point("pedal", .2, 1)
note(67, start=.22, gate=.37, v=.86)
point("wheel", .33, .75)
point("pedal", .81, 0)
x = play(seconds=2, tempo=125, beat=8)
listen(x, "Overlap and pedal")
spectrogram(x, n=4096, side="side")
print(audit()["four_voice_budget_fraction"])
```

Use `clear()` before constructing another performance. Control steps use normalized values. An integer target selects a zero-based macro slot. Named lanes include bend, wheel, pedal, pressure and dry. With a note ID, choose volume, pan, tuning, touch or slide. The complete [designer instructions](designer.md) specify the units, timeline, response surfaces and lab syntax shipped with the plug-in.

## Available measurements

| Call | Output |
| --- | --- |
| `ref(i=0)` | Submitted recording or a reconstructed reference from a saved bank |
| `render(key=60, v=.8, gate=.5, seconds=1.5, wheel=0, values=None, current=False, dry=False)` | A 48 kHz stereo note rendered by the same native engine as the VST3 |
| `meter(audio)` | Peak, estimated true peak, loudness, crest, envelope, stereo correlation, balance, phase, coherence and band energy |
| `listen(audio, title="Trial", focus=False, side=None)` | Actual WAV input to the listening model, with optional frequency probes and separate channels |
| `compare(a,b)` | Two listening copies at a common loudness and a report of the unmodified levels |
| `samples(audio,side="mid")` | Samples for left, right, mid or side |
| `spectrum(audio,n=4096,start=0,side="mid")` | Windowed magnitude in dB. Bin `i` represents `48000*i/n` Hz. The offset is in seconds |
| `phase(audio,n=4096,start=0,side="mid")` | Phase of the corresponding bins in radians |
| `track(audio,hz,ms=50,step=10,side="mid",angle=False)` | Windowed amplitude or phase of a precise frequency over time |
| `spectrogram(audio,n=2048,side="mid",lo=30,hi=20000,floor_db=-90)` | Time against log frequency at a consistent brightness scale |
| `audio(left,right=None)` | A private audition from one or two numeric arrays |
| `audit(values=None,current=False)` | Native checks, response to control changes and four-voice processing cost |
| `envelope(audio,ms=5,side="mid")` | RMS amplitude in successive windows |
| `plot(values,title="")` | A compact chart sent to the model with the range and item count |

Times for `gate` and `seconds` are in seconds. A slice of an audio object uses frame offsets. Numeric helpers include `range`, `zip`, `enumerate`, `len`, `sum`, `abs`, `min`, `max`, `argmin`, `argmax`, `rms`, `db`, `round`, `int`, `sqrt`, `sin`, `cos`, `exp`, `log` and `log10`. The constants are `pi`, `tau`, `sr` and `bpm`.

## Carry measurements into the patch

Use `store("trace", track(ref(0), 344.71))` to retain an amplitude curve during this request. Choose the frequency for the actual signal. In a subsequent instrument program, put `levels = measured("trace")` on its own line. A call such as `lookup(position,levels)` interpolates the result. The helper expands the declaration to editable numbers before saving. There is no dependency on a scratch file or a lab session.

## What the numbers mean

The worker measures the stereo signal before making audition copies. It treats mono input as the same channel on both outputs. Mid is (L+R)/2 and Side is (L-R)/2. Side power alone does not distinguish stereo width from hard panning or inverted polarity. Read channel balance and phase together. Ignore phase in quiet bins and bands with weak coherence.

Loudness uses the 48 kHz K-weighting and 400 ms gates in [ITU-R BS.1770-5](https://www.itu.int/rec/R-REC-BS.1770/en). Shorter recordings use a zero-padded window, identified by `padded_ms`. The true peak estimate uses four-phase band-limited interpolation. These are creative checks, not certification meters. A loudness-matched audition changes the listening copies only. The unmodified render is the authority for gain and headroom.

## Decision loop

The native renderer supplies a fresh note and a playing test for every proposed sound, including straightforward spectral matches. The same designer can approve the take, revise it or ask for a missing input. A changed take must return to the renderer. Measurements accompany the audio and never select an instrument for the musician. The previous sound remains active until the approved result arrives.

## Isolation

The [interpreter](../python/lab.py) accepts bounded numeric Python syntax. It has no import, attribute access, file or process API. Limits on work, memory and output size protect the session. A separate public search tool can look up sound-design techniques and instrument manuals. See [data flow](privacy.md).
