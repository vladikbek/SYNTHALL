# Lattice Pluck
# A bright resonator with stereo feedback.
# Pluck, Metallic, Resonant, Feedback
performance(10, bend=5, velocity=0.96)
tone = knob("Strike", 0.45)
metal = knob("Metal", 0.38)
damping = knob("Damping", 0.52)
size = knob("Size", 0.2)
air = knob("Air", 0.14)
mute = switch("Damped", 0)
tail = slider("Release", 0.46)
room = knob("Space", 0.28)
ping = sine(freq) + metal * sine(freq * 3.01) * decay(0.25)
x = mix(ping, fm(freq, 2.71, metal * 2.8 * decay(0.08)), tone * 0.8)
x += air * hp(noise(), 1500) * decay(0.022)
output(
    lp(x, 1200 + 7800 * vel + wheel * 4600),
    attack=0.0015,
    decay=0.13 + 3 * tail**2,
    sustain=0,
    release=0.08 + 0.88 * tail,
    gain=0.56,
)
a = tap(0, 0.038 + size * 0.053)
b = tap(1, 0.052 + size * 0.061)
send(0, tanh(left + b * (0.27 + 0.42 * damping)))
send(1, tanh(right + a * (0.27 + 0.42 * damping)))
stereo(left + a * 0.34 * (1 - mute), right + b * 0.34 * (1 - mute))
reverb(room * 0.61, 0.58, 0.61)
