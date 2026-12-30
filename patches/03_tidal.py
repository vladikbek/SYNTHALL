# Tidal Pad
# A moving wavetable that slowly opens into stereo.
# Pad, Wavetable, Soft, Wide
performance(12, bend=7, velocity=0.68)
tint = knob("Morph", 0.55)
depth = knob("Motion", 0.47)
spread = knob("Spread", 0.42)
tone = knob("Air", 0.62)
onset = slider("Attack", 0.39)
tail = slider("Release", 0.57)
phase_mix = knob("Phase", 0.21)
room = knob("Hall", 0.49)


def wave(p, m):
    a = sin(tau * p + (1 - m) * 1.4 * sin(tau * 2 * p))
    b = tanh(2.7 * sin(tau * p) + 0.8 * sin(tau * 3 * p + m * 3))
    return mix(a, b, m)


pos = clip(tint + depth * 0.32 * lfo(0.14 + 0.09 * random) + wheel * 0.36, 0, 1)
l = wavetable(detune(freq, -8 * spread), pos, wave)
r = wavetable(detune(freq, 9 * spread), pos, wave)
mid = sine(freq) * 0.2
cutoff = 400 + 12500 * tone**2 + 4700 * pressure
output(
    lp(l + mid, cutoff),
    lp(r + mid, cutoff),
    attack=0.02 + 2.7 * onset**2,
    decay=1.8,
    sustain=0.72,
    release=0.2 + 5 * tail**2,
    gain=0.49,
)
phaser(0.42 * phase_mix, 0.13, 0.56)
reverb(0.68 * room, 0.82, 0.42)
