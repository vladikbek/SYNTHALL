# Snap Core Bass
# Punchy FM bass with a warm sub.
# Bass, FM, Mono, Legato
performance(1, legato=True, glide=0.07)
bright = knob("Brightness", 0.55)
sub = knob("Sub", 0.48)
sat = knob("Saturation", 0.36)
punch = knob("Punch", 0.58)
snap = knob("Snap", 0.32)
body = knob("Body", 0.56)
tone = knob("Tone", 0.62)
tail = knob("Release", 0.18)
env = decay(0.025 + 0.22 * snap)
f = freq * (1 + 0.16 * punch * decay(0.018))
idx = 0.12 + bright * (0.65 + 3.6 * env) * (0.5 + 0.5 * vel)
core = fm(f, 2, idx)
low = sine(f * 0.5)
x = mix(core, low, sub * 0.62)
x = x * (0.76 + 0.3 * punch * env)
dry(x)
x = tanh(x * (1 + 3.8 * sat)) * 0.86
cut = 350 + tone**2 * 5500 + env * bright * 3200
x = lp(x, cut, 0.16)
output(
    x,
    attack=0.002,
    decay=0.09 + 0.36 * body,
    sustain=0.28 + 0.57 * body,
    release=0.025 + 0.38 * tail,
    gain=0.62,
)
