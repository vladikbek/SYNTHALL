# Strata Lead
# Split saw with glide and tape echo.
# Lead, Saw, Mono, Glide
performance(1, legato=1, glide=0.12, bend=12, velocity=0.7)
cut = knob("Cutoff", 0.53, cc=74)
res = knob("Resonance", 0.32, cc=71)
spread = knob("Detune", 0.45)
grit = knob("Drive", 0.26)
octave = switch("Octave", 0)
tail = slider("Release", 0.34)
echo = knob("Repeat", 0.28)
space = knob("Room", 0.18)
f = freq * (1 + octave) * (1 + 0.013 * wheel * lfo(5.4))
x = 0
for i in range(-2, 3):
    x += saw(detune(f, i * 9 * spread), 0.31 * i)
cutoff = 240 + 10400 * cut**2 + 2100 * decay(0.18) + pressure * 3700
output(
    tanh(lp(x / 4, cutoff, res) * (1 + grit * 4)),
    attack=0.005,
    decay=0.22,
    sustain=0.78,
    release=0.05 + tail * 0.8,
    gain=0.61,
)
chorus(0.11, 0.4, 0.52)
delay(echo * 0.75, 30 / tempo, 0.42)
reverb(0.58 * space, 0.48, 0.46)
