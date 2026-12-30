# Prism Keys
# A glassy pluck with a soft, shifting edge.
# Keys, FM, Glass, Plucked
performance(16, bend=2, velocity=0.82)
color = knob("Color", 0.54)
glass = knob("Glass", 0.36)
drift = knob("Drift", 0.28)
body = knob("Body", 0.42)
fall = slider("Decay", 0.42)
release = slider("Release", 0.37)
echo = knob("Echo", 0.16)
space = knob("Space", 0.24)
env = decay(0.035 + 0.36 * fall)
f = freq * (1 + drift * 0.003 * lfo(0.61, random))
a = fm(f, 2, (0.12 + glass * 3) * (0.22 + env) * (0.4 + 0.75 * vel))
b = tri(detune(f, 4 + 12 * drift), 0.25)
x = mix(a, b, 0.52 * body) + 0.18 * body * sine(f * 0.5)
cut = 420 + (color**2 + 0.25 * wheel + 0.15 * touch) * (2700 + 13200 * env) + pressure * 2700
x = lp(x, cut, 0.2)
output(x, attack=0.0025, decay=0.18 + 2.7 * fall**2, sustain=0.24, release=0.04 + 3.4 * release**2, gain=0.61)
chorus(0.08 + drift * 0.23, 0.23, 0.38)
delay(echo * 0.65, 45 / tempo, 0.31)
reverb(space * 0.8, 0.67, 0.48)
