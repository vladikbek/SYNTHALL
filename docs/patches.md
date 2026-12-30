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

Use assignments, arithmetic, simple helper functions with a final return, comparisons, conditional expressions and bounded `for i in range(...)` loops. Helpers can return several signals as a tuple. A statement-level `if` operates on compile-time numbers. For a real-time condition use an expression or `choose`. Expressions operate on numbers and signals. A loop builds independent layers when its body creates oscillators or stateful processors. Keep a reference to a signal when you want to reuse its exact samples.

This is an interpreted Python subset. Imports, attribute access, file operations, arbitrary external libraries, unbounded loops, classes and direct execution are excluded. A rendered graph has at most 65,535 nodes. Each loop permits up to 4,096 iterations. The parser accepts up to 64 KiB of source, with a separate construction budget. These limits protect the host. A graph can still cost more CPU than the host has available.

## Controls and note behavior

| Call | Meaning |
| --- | --- |
| `knob(name, default=.5, cc=None)` | Continuous value from 0 to 1 |
| `slider(name, default=.5, cc=None)` | Continuous value with a linear control |
| `switch(name, default=.5, cc=None)` | Two positions, 0 and 1 |
| `performance(voices=16, legato=0, glide=0, bend=2, velocity=1)` | Voice count 1 to 128, mono legato, glide in seconds, bend in semitones and velocity sensitivity |
| `minimum_gate(seconds)` | Optional earliest key-up time for a triggered voice |
| `oversample(factor)` | 1, 2 or 4. The higher rates add 16 host samples of latency |
| `dry(left, right=None)` | Optional signal before per-voice processing, used by Dry |
| `output(left, right=None, attack=.006, decay=.25, sustain=.75, release=.08, gain=.5)` | Route one voice through its amplitude envelope. Omit right for mono. Call once |

Use four to 32 connected controls. Chat defaults to eight, including a control named Release that reaches the release time of the output envelope. Use short, unique English labels. The order assigns automation slots. Additional CC numbers can be set from 2 to 119 except 7 and 64. CC1 is always the wheel.

`voices=1` enables last-note priority. Set `legato=1` for connected notes to keep oscillator and envelope state. The glide, bend range and velocity response can themselves use global controls.

| Signal | Range or unit |
| --- | --- |
| `freq`, `note` | Note frequency in Hz including bend and glide, MIDI note number |
| `vel`, `lift`, `gate` | Strike velocity, release velocity, held or sustained gate |
| `touch`, `slide` | Per-note pressure and brightness |
| `random`, `rand()` | Shared random value for the note, independent random value per call |
| `t`, `sr`, `tempo` | Age in seconds, sample rate in Hz, host tempo in BPM |
| `beat`, `bar_phase`, `bar_beats`, `playing` | Project quarter notes, position within bar from 0 to 1, bar length in quarters and transport state |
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

- `sync(beats,phase=0)` is a bipolar LFO locked to quarter notes of project time. A period of .5 is an eighth note. With transport stopped the local clock can free-run.
- `latch(x,phase)` samples a value at the start of a note and each downward wrap of a phase signal. `integrate(rate,phase=0)` accumulates a rate per second and resets at those wraps.
- `lookup(position,shape,size=2048)` samples an author-defined numeric function over 0..1 at compile time, then interpolates at runtime. The size can be 2 to 16,384 entries. `lookup(position,points)` also accepts a list of numeric knots. A compile-time index reads one value from the list. A continuous position interpolates between adjacent values.

## Programmable partials

`material(shape,partials=64,decay=1,spread=0,stiffness=0,ratios=None,phases=None,panning=None,keys=None,forces=None,times=None)` builds a surface of amplitudes from a four-argument numeric function. Its arguments are partial number (starting at 1), MIDI key, normalized strike velocity and time in seconds. Supply the function itself and omit optional arguments you do not need.

By default the helper evaluates the response at 13 key positions from MIDI 24 to 96, three velocities and eleven time points spanning zero to ten seconds. The native oscillators interpolate between these positions. The last point remains active under the output envelope. Use `decay` to scale the time axis, `spread` for unison in cents and `stiffness` for frequency stretching. Optional two-argument functions of partial number and key define frequency ratios, initial phases in cycles and pan from -1 to 1.

You can specify a different measurement grid for each material. Each axis is an increasing list. Use 2 to 128 `keys` in the range 0 to 127, 2 to 32 `forces` between 0 and 1, and 2 to 512 `times` between 0 and 120 seconds. Allocate points where the response changes quickly. All of an instrument's materials share 8 MiB of parameter data. Per key and partial, the layout takes 12 bytes and every pair of force and time points needs one byte.

```python
def amplitudes(i, key, v, t):
    return (.24 + .38*v) * exp(-t * sqrt(i)) / i

def ratios(i, key):
    return i + .006 * (i - 1)**1.5

bank = material(amplitudes, 96, ratios=ratios,
                forces=[0,.3,.55,.8,1], times=[0,.001,.005,.02,.08,.35,1,2,4,8])
x = modes(freq, vel, bank, side=0)
```

`modes(hz,force,material,part=-1,side=0,time=None)` reads the entire bank for one channel. Omit time to use note age, or pass a live signal in seconds to traverse the amplitude surface independently of pitch. A live decay scale on `material` changes the default clock rate continuously. An explicit `time` signal overrides the live clock. Parts 0, 1, 2 and 3 select partial 1, partials 2-4, partials 5-9 and the remaining partials. Side 0 is left and 1 is right. Use up to 1,024 partials per bank and 16 banks. These numeric functions can use arithmetic, loops and other numeric helpers. Connect live signals outside those functions.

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
| `band(hz,part,side=0,slot=0,hold=0)` | Live stereo spectral components. Parts 0 to 4 address low, body, presence, air and strike. Hold blends into continuing modes |
| `strength(hz,position=0,slot=0)` | Magnitude at an arbitrary frequency in a full spectral model |
| `resynth(hz,position=0,slot=0)` | A pitched oscillator interpolated between measured spectra |
| `contour(position,slot=0)` | Measured level at this point |
| `partial(harmonic,position=0,slot=0)` | Amplitude at the requested harmonic up to the analyzed bandwidth. Older tables contain 64 harmonics |
| `residual(position,slot=0)` | Generated noise shaped by eight measured frequency bands |
| `sample(hz,slot=0,start=0,side=-1)` | Play an embedded recording from a normalized start position |
| `sample_at(position,slot=0,side=-1)` | Read an individual interpolated point in embedded audio |

A match sums five independently adjustable components on each side. The pitch ratio advances oscillator phase. Elapsed time drives the amplitude envelopes. On key-up, active components decay without scheduling later attacks. No phase loop replays a phrase.

A patch retains source PCM only for sample playback. Sample side -1 is the mid channel, 0 left, 1 right. Explicit sample playback can change duration as pitch changes. To change a spectral-only preset into a sampler, attach the recording again. A noisy hit, a chord or a loop may have no useful single pitch. The estimated root is a guide.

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

## Author an impulse response

`convolve(mix,shape,seconds=.35)` is a stereo FIR processor. Supply a numeric shape function of time in seconds and side (0 or 1). The helper bakes up to two seconds at 48 kHz. The engine normalizes the stereo energy and prepares the partitions for the processing rate when loading. Keep the response within 524,288 frames at the effective rate.

```python
def impulse(t, side):
    return exp(-35*t) * sin(tau*(380 + side*13)*t)

convolve(.15, impulse, .25)
```

Use [the design lab](lab.md) to audition a program before committing it.
