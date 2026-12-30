# Palmwood Guitar
# Picked strings and a resonant wooden body.
# Guitar, Fingerstyle, Physical Model, Warm
pick = knob("Pick Position", 0.38)
flesh = knob("Fingertip", 0.62)
nail = knob("Nail", 0.31)
mute = knob("Palm Mute", 0.66)
bridge = knob("Bridge", 0.48)
body = knob("Body", 0.57)
friction = knob("Friction", 0.34)
rel = slider("Release", 0.24)
performance(6, legato=0, glide=0, bend=2, velocity=0.82)


# A displaced string with a movable picking point
def pull(p, m):
    q = 0.075 + 0.34 * m
    z = 0
    for i in range(1, 65):
        z = z + sin(pi * i * q) * sin(tau * i * p) / (i**1.28)
    return z / (0.88 + 1.42 * q)


# Fractional string period with compensated stiffness and distributed loss
def wire(slot, hz, exc, rate, shade, stiff):
    period = 1 / hz
    apd = 1 + sr * stiff / (1 + hz / 740)
    w = tau * hz / sr
    phasecost = apd - apd * (apd**2 - 1) * w**2 / 12
    samples = max(3, sr * period - phasecost)
    n = floor(samples)
    r = samples - n
    a = tap(slot, (n - 1) / sr)
    b = tap(slot, n / sr)
    c = tap(slot, (n + 1) / sr)
    d = tap(slot, (n + 2) / sr)
    u = a - 2 * b + c
    v = b - 2 * c + d
    interp = mix(b, c, r) - r * (1 - r) * ((2 - r) * u + (1 + r) * v) / 6
    loss = min(0.215, (sr / (tau * 1000)) ** 2 * period * shade / (1 + (hz / 1350) ** 2))
    damped = interp + loss * mix(u, v, r)
    g = (1 - apd) / (1 + apd)
    dispersed = g * damped + history(slot + 10)
    remember(slot + 10, damped - g * dispersed)
    wave = exc + exp(-period * rate) * dispersed
    send(slot, wave)
    return wave


# Smooth contact as the finger leaves the vibrating string
free = 1 - gate
fast = history(0) + (free - history(0)) * (1 - exp(-1 / (sr * 0.0065)))
slow = history(1) + (free - history(1)) * (1 - exp(-1 / (sr * 0.036)))
remember(0, fast)
remember(1, slow)
lifting = max(0, fast - slow)
hand = clip(mute**3 * (1 - 0.88 * wheel) + 0.43 * pressure + 0.22 * touch, 0, 1)
point = clip(pick + 0.026 * (random - 0.5), 0, 1)
pos = 0.075 + 0.34 * point
# Initial tension relaxes into very small, continuing pitch motion
settle = (0.65 + 4.6 * vel**2) * decay(0.027 + 0.028 * random) + 0.65 * vel * decay(0.15)
motion = (0.23 + 0.28 * vel + 5.8 * wheel) * lfo(4.25 + 0.69 * random, random) * rise(0.09)
drift = 0.29 * lfo(0.73 + 0.39 * random, 0.23 + random)
hz = max(20, detune(freq, settle + motion + drift))
period = 1 / hz
# Finite displacement, fingertip contact and a short nail stroke
seed = wavetable(hz, point, pull) * (t < period)
seed = lp(seed, min(sr * 0.4, 2300 + 5100 * (1 - flesh) + 2500 * vel + 2250 * nail + 2 * hz), 0.09)
pad = (
    bp(noise(), 740 + 1150 * vel + 1450 * (1 - flesh), 0.24) * rise(0.00032) * decay(0.0023 + 0.0027 * flesh)
)
tip = (
    hp(lp(noise(), min(sr * 0.4, 6500 + 4700 * vel), 0.12), 2200 + 900 * random, 0.16)
    * rise(0.00014)
    * decay(0.0012 + 0.001 * random)
)
grain = bp(noise(), 1450 + 1670 * random + 750 * vel, 0.38) * rise(0.0007) * decay(0.008 + 0.009 * flesh)
contact = (0.17 + 0.12 * flesh) * pad + nail * (0.18 + 0.36 * vel) * tip + 0.12 * friction * grain
reflection = tap(2, pos * period)
send(2, contact)
excite = seed * (0.78 + 0.20 * vel) + (0.72 * contact - 0.46 * reflection) / sqrt(max(1, hz / 360))
# A quiet release brush follows the energy still in the string
energy = history(2)
brush = bp(noise(), 950 + 1080 * random + 650 * slow, 0.31)
rub = brush * lifting * friction * (0.18 + 0.24 * lift) * min(1, 4.5 * energy)
# Two vibration planes transfer differently through the bridge
rate = 0.58 + 0.40 * bridge + 0.48 * (hz / 440) ** 0.78 + 3.1 * hand**2 + 13 * hand**4 + 17 * fast
shade = 0.32 + 0.36 * flesh + 0.24 * bridge + 1.45 * hand**2 + 1.1 * fast
primary = wire(0, hz, excite + 0.15 * rub, rate, shade, 0.000043)
otherhz = detune(hz, -1.12 - 1.15 * random - 0.45 * bridge)
secondary = wire(
    1, otherhz, 0.87 * excite - 0.14 * contact + 0.09 * rub, rate * 0.82 + 0.11, shade * 1.29, 0.000031
)
string = hp(0.79 * primary + 0.23 * secondary, 38, 0.1)
remember(2, energy + (abs(string) - energy) * (1 - exp(-1 / (sr * 0.016))))
# Bridge force and soundboard impulse
push = rise(0.00028) * decay(0.00125 + 0.00055 * flesh) * (0.26 + 0.24 * vel)
foot = (
    hp(lp(0.62 * primary + 0.38 * secondary, 950 + 1100 * bridge, 0.13), 56, 0.1)
    + push
    + 0.19 * pad
    + 0.24 * rub
)
brace = hp(0.90 * primary + 0.10 * secondary, 155, 0.12) + 0.38 * contact + 0.33 * rub
scale = 48000 / sr
air = resonator(foot, 101, 0.148) * 0.00215
top = resonator(foot, 188, 0.109) * 0.00335
back = resonator(foot, 236, 0.088) * 0.00285
rib = resonator(foot, 302, 0.078) * 0.00360
cross = resonator(brace, 414, 0.061) * 0.00365
plate = resonator(brace, 553, 0.047) * 0.00420
waist = resonator(brace, 728, 0.039) * 0.00435
upper = resonator(brace, 1035, 0.026) * 0.00485
wood = scale * (
    air + 0.91 * top + 0.76 * back + 0.68 * rib + 0.54 * cross + 0.42 * plate + 0.32 * waist + 0.23 * upper
)


# Open strings respond only to energy transferred through the bridge
def sympathetic(x, f, life):
    z = 0
    for j in range(1, 6):
        ring = life / (1 + 0.22 * (j - 1))
        mode = f * j * (1 + 0.000036 * (j * j - 1))
        z = z + resonator(x, mode, ring) * (0.000041 / (ring * j**0.42))
    return z


coupling = hp(string + 0.21 * wood + 0.15 * contact, 67, 0.12)
lowstrings = (
    sympathetic(coupling, 82.407, 1.62)
    + sympathetic(coupling, 110, 1.51)
    + sympathetic(coupling, 146.832, 1.38)
)
highstrings = (
    sympathetic(coupling, 195.998, 1.27)
    + sympathetic(coupling, 246.942, 1.17)
    + sympathetic(coupling, 329.628, 1.08)
)
sympathy = scale * (0.35 + 0.75 * bridge) * (1 - 0.85 * hand) * (lowstrings + 0.88 * highstrings)
# Direct string radiation retains fine upper partials
clear = lp(string, min(sr * 0.42, 5400 + 4400 * (1 - bridge) + 1700 * vel), 0.1)
shine = hp(string, 1750 + 450 * flesh, 0.13) * (0.11 + 0.24 * bridge + 0.17 * nail * vel)
clean = hp(
    0.79 * clear
    + shine
    + body * (0.97 * wood + 0.055 * clear)
    + sympathy
    + 0.29 * contact
    + 0.095 * friction * grain
    + 0.78 * rub,
    44,
    0.1,
)
dry(clean)
voice = tanh(1.22 * clean)
output(voice, attack=0.00065, decay=0.16, sustain=1, release=0.025 + rel**2 * 2, gain=0.67)
reverb(0.042 + 0.036 * body, 0.32, 0.57)
