# Write a playable patch

Choose **Edit Python** in the menu above the keyboard. A patch is a small Python program that constructs a signal graph. The bundled helper interprets its syntax and sends data to the native engine. No Python runs per sample, and reopening a project never runs its source.

## Start with a voice

```python
performance(10, bend=2, velocity=.8)
tone = knob("Tone", .53, cc=74)
edge = knob("Edge", .24)
body = knob("Body", .35)
motion = knob("Movement", .31)
attack = slider("Attack", .07)
release = slider("Release", .35)
echo = knob("Echo", .15)
space = knob("Space", .18)

pitch = detune(freq, (wheel * 16 + 3 * motion) * lfo(5.1, random))
bright = fm(pitch, 2, .15 + edge * (1 + vel * 4 * decay(.16)))
x = mix(bright, tri(pitch), body)
cutoff = 220 + 12000 * tone**2 + pressure * 1800
output(lp(x, cutoff), attack=.002 + attack**2, release=.025 + 2 * release**2, gain=.52)
delay(echo * .65, 45 / tempo, .3)
reverb(space * .7, .65, .48)
```

Play the same note softly and hard. Hold a second note, move the wheel and release both. If the render fails a check, the playing instrument stays active.

## Construction

Use assignments, arithmetic, simple helper functions with a final return, comparisons with `<` or `>`, conditional expressions and bounded `for i in range(...)` loops. Expressions operate on numbers and signals. A loop builds independent layers when its body creates oscillators or stateful processors. Keep a reference to a signal when you want to reuse its exact samples.

This is an interpreted Python subset. Imports, attribute access, file operations, arbitrary external libraries, unbounded loops, classes and direct execution are excluded. A rendered graph has at most 65,535 nodes. Each loop permits up to 4,096 iterations. The parser accepts up to 64 KiB of source, with a separate construction budget. These limits protect the host. A graph can still cost more CPU than the host has available.

## Controls and note behavior

| Call | Meaning |
| --- | --- |
| `knob(name, default=.5, cc=None)` | Continuous value from 0 to 1 |
| `slider(name, default=.5, cc=None)` | Continuous value with a linear control |
| `switch(name, default=.5, cc=None)` | Two positions, 0 and 1 |
| `performance(voices=16, legato=0, glide=0, bend=2, velocity=1)` | Voice count 1 to 128, mono legato, glide in seconds, bend in semitones and velocity sensitivity |
| `dry(left, right=None)` | Optional signal before per-voice processing, used by Dry |
| `output(left, right=None, attack=.006, decay=.25, sustain=.75, release=.35, gain=.5)` | Route one voice through its amplitude envelope. Omit right for mono. Call once |

Use four to 32 connected controls. Chat defaults to eight, including a control named Release that reaches the release time of the output envelope. Use short, unique English labels. The order assigns automation slots. Additional CC numbers can be set from 2 to 119 except 7 and 64. CC1 is always the wheel.

`voices=1` enables last-note priority. Set `legato=1` for connected notes to keep oscillator and envelope state. The glide, bend range and velocity response can themselves use global controls.

| Signal | Range or unit |
| --- | --- |
| `freq`, `note` | Note frequency in Hz including bend and glide, MIDI note number |
| `vel`, `lift`, `gate` | Strike velocity, release velocity, held or sustained gate |
| `touch`, `slide` | Per-note pressure and brightness |
| `random`, `rand()` | Shared random value for the note, independent random value per call |
| `t`, `sr`, `tempo` | Age in seconds, sample rate in Hz, host tempo in BPM |
| `wheel`, `pressure`, `bend` | Mod wheel and channel pressure from 0 to 1, bend from -1 to 1 |
| `duration`, `root` | First reference duration in seconds and estimated pitch in Hz |
| `pi`, `tau` | Numeric constants |

## Sources and math

- `sine(hz, phase=0)`, `saw(hz, phase=0)`, `tri(hz, phase=0)`, `square(hz, width=.5, phase=0)`, `lfo(hz, phase=0)` and `phase(hz)` use cycles for phase. The phase ramp runs from 0 to 1.
- `fm(hz, ratio=2, index=1)` uses radians for the modulation index. `noise()` is bipolar.
- `detune(hz, cents)` and `harmonic(hz, partial)` return frequencies.
- `decay(seconds)` falls to 1/e in one time constant. `rise(seconds)` rises to 1 - 1/e.
- `lp(x,hz,resonance=.15)`, `hp`, `bp` and `notch` are state-variable filters. Band-pass resonance defaults to .4 and notch to .3.
- `resonator(x,hz,seconds)` excites a damped resonator. The time describes the decay to -60 dB. Start with a small excitation.
- Use `slew(x,seconds)`, `hold(x,hz)`, `mix(a,b,amount)`, `clip(x,lo=-1,hi=1)`, `fold(x)`, `choose(test,a,b)`, `sin`, `cos`, `abs`, `tanh`, `sqrt`, `exp`, `log`, `min`, `max`, `floor`, `fract`, `pow` and `pow2` to build custom transfer functions.

## Wavetables and references

A two-argument numeric function can shape 16 band-limited frames. The helper bakes the table once. Up to 128 independent tables can travel with a patch.

```python
def shape(p, m):
    return sin(tau*p + m*1.9*sin(tau*3*p))

osc = wavetable(freq, .5 + .4*lfo(.2), shape)
```

For an attached audio reference, the first slot is 0. Normalized position runs from 0 to 1. Spectral frames are concentrated at the attack.

| Source | Result |
| --- | --- |
| `resynth(hz,position=0,slot=0)` | A pitched oscillator interpolated between measured spectra |
| `contour(position,slot=0)` | Measured level at this point |
| `partial(harmonic,position=0,slot=0)` | Amplitude of a single harmonic from 1 to 64 |
| `residual(position,slot=0)` | Generated noise shaped by eight measured frequency bands |
| `sample(hz,slot=0,start=0)` | Play an embedded recording from a normalized start position |
| `sample_at(position,slot=0)` | Read an individual interpolated point in embedded audio |

A patch retains source PCM only for sample playback. To change a spectral-only preset into a sampler, attach the recording again. A noisy hit, a chord or a loop may have no useful single pitch. The estimated root is a guide.

## Feedback and master effects

`history(slot)` reads a per-voice memory cell. `remember(slot,x)` updates it. Read before writing to introduce a one-sample delay. There are 128 cells per voice. `tap(slot,seconds)` and `send(slot,x)` provide 32 fractional delay lines per voice. They share 2,097,152 samples across the voice count and used slots. Longer reads clamp to the available length. Keep feedback below unity and bound nonlinear paths.

After `output`, use the stereo bus signals `left` and `right` and call `stereo(newLeft,newRight)` once for custom processing. The stereo bus has separate history and four two-second taps. Processors run in declaration order. Global effect arguments can depend on controls and global math. The following calls can each appear once.

```python
drive(mix, amount=.3)
eq(low=0, mid=0, high=0)
compress(mix, amount=.5)
crush(mix, bits=8)
chorus(mix, rate=.35, depth=.5)
phaser(mix, rate=.22, depth=.6)
delay(mix, time=.3, feedback=.35)
reverb(mix, size=.6, damp=.5)
width(amount)
```

Effect amounts generally range from 0 to 1. EQ uses dB, delay accepts up to 1.5 seconds and width runs from 0 to 2. For more complex chains, build individual stages in the graph.

Read [Palmwood Guitar](../patches/06_palmwood.py) for fractional delay and resonating bodies, [Grand Arc Orchestra](../patches/07_stage.py) for layered sections and [Serrated Jaw Bass](../patches/08_razor.py) for separate upward and downward gain across three bands.
