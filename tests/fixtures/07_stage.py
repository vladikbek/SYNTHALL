# Grand Arc Orchestra
# Bowed strings open into a full orchestra.
# Orchestra, Cinematic, Ensemble, Swell
bow = knob("Bow", 0.58)
horns = knob("Horns", 0.66)
winds = knob("Woodwinds", 0.53)
brass = knob("Low Brass", 0.56)
choir = knob("Choir", 0.38)
mallet = knob("Timpani", 0.32)
hall = knob("Hall", 0.39)
release_control = slider("Release", 0.63)
performance(32, legato=0, glide=0, bend=2, velocity=0.65)


def bowed(p, m):
    a = 0
    for i in range(1, 25):
        a = (
            a
            + sin(tau * i * p + 0.13 * i) * (1 - 0.32 * cos(i * 1.41)) * exp(-i * (0.19 - 0.16 * m)) / i**0.88
        )
    return a * 0.63


def hornwave(p, m):
    a = 0
    for i in range(1, 17):
        a = a + sin(tau * i * p + 0.08 * i) * exp(-(i - 1) * (0.65 - 0.48 * m)) / i**0.49
    return a * 0.72


def reedwave(p, m):
    a = 0
    for i in range(1, 13):
        a = a + sin(tau * i * p) * (1 - 0.37 * cos(pi * i)) * exp(-(i - 1) * (0.49 - 0.29 * m)) / i**0.8
    return a * 0.59


def brasswave(p, m):
    a = 0
    for i in range(1, 23):
        a = a + sin(tau * i * p + 0.19 * i) * exp(-(i - 1) * (0.4 - 0.32 * m)) / i**0.63
    return a * 0.62


def vocalwave(p, m):
    a = 0
    for i in range(1, 21):
        a = a + sin(tau * i * p + 0.25 * i) * exp(-i * (0.14 - 0.08 * m)) / i**0.83
    return a * 0.65


sw = slew(wheel, 0.095)
press = slew(pressure + 0.45 * touch, 0.06)
energy = clip(0.12 + 0.58 * sw + 0.24 * vel + 0.16 * press, 0, 1)
lo = clip((72 - note) / 23, 0, 1)
hi = clip((note - 42) / 24, 0, 1)
mid = clip((note - 32) / 17, 0, 1) * clip((91 - note) / 19, 0, 1)
windzone = clip((note - 43) / 18, 0, 1) * clip((105 - note) / 16, 0, 1)
basezone = clip((65 - note) / 18, 0, 1)
vocalzone = clip((note - 39) / 15, 0, 1) * clip((93 - note) / 18, 0, 1)
r = random
vib = rise(0.32) * (2.4 + 5.5 * energy)
slow = lfo(0.29 + 0.13 * r, r)
fast = lfo(5.12 + 0.43 * r, r)
lf = detune(freq, -3.4 + 1.8 * slow + vib * fast)
lf2 = detune(freq, 3.8 + 2.1 * lfo(0.41, 0.32 + r) + vib * lfo(4.83 + 0.34 * r, 0.6))
hf = detune(freq, -4.6 + 2.3 * lfo(0.37, 0.23 + r) + vib * lfo(5.69 + 0.27 * r, 0.28))
hf2 = detune(freq, 4.1 + 1.9 * lfo(0.51, r) + vib * lfo(5.34 + 0.33 * r, 0.84))
bmotion = 0.045 * slow + 0.028 * lfo(1.37, r)
shade = clip(0.09 + 0.46 * bow + 0.42 * energy + bmotion, 0, 1)
low1 = wavetable(lf, shade, bowed)
low2 = wavetable(lf2, clip(shade - 0.09, 0, 1), bowed)
high1 = wavetable(hf, clip(shade + 0.08, 0, 1), bowed)
high2 = wavetable(hf2, shade, bowed)
friction = bp(noise(), 1600 + 2300 * bow, 0.26) * (0.018 + 0.045 * bow) * (0.36 + 0.64 * decay(0.15))
lowenv = rise(0.045 + 0.095 * (1 - vel) + 0.022 * r) * (0.84 + 0.08 * slow + 0.18 * sw) * lo
highenv = rise(0.026 + 0.071 * (1 - vel) + 0.017 * r) * (0.79 + 0.07 * lfo(0.67, r) + 0.23 * sw) * hi
low1 = lp(low1 + friction, 1200 + 3900 * shade + freq * 1.5, 0.16) * lowenv
low2 = lp(low2, 1050 + 3700 * shade + freq * 1.6, 0.13) * lowenv * rise(0.024)
high1 = lp(high1 + friction, 2450 + 6500 * shade, 0.12) * highenv
high2 = lp(high2, 2150 + 5900 * shade, 0.14) * highenv * rise(0.018)
lefts = 0.17 * low1 + 0.115 * low2 + 0.25 * high1 + 0.185 * high2
rights = 0.25 * low1 + 0.185 * low2 + 0.135 * high1 + 0.15 * high2
hfreq = detune(freq, 1.7 + 2.1 * lfo(0.34, r) + 2.6 * rise(0.38) * lfo(4.62, r) - 9 * decay(0.045))
hfreq2 = detune(freq, -4.1 + 1.7 * lfo(0.43, 0.7 + r) + 2.2 * lfo(4.94, 0.13) * rise(0.31))
hcolor = clip(0.08 + 0.68 * energy + 0.12 * vel + 0.06 * lfo(0.48, r), 0, 1)
h1 = wavetable(hfreq, hcolor, hornwave)
h2 = wavetable(hfreq2, hcolor * 0.88, hornwave)
henv = rise(0.076 + 0.095 * (1 - vel) + 0.025 * r) * mid * horns * (0.09 + 0.91 * sw) * (0.7 + 0.3 * vel)
h1 = lp(h1, 1100 + 3100 * hcolor, 0.2) * henv
h2 = lp(h2, 970 + 2750 * hcolor, 0.17) * henv * rise(0.039)
wf = detune(freq, 3.3 + 1.5 * lfo(0.68, r) + rise(0.21) * (3 + 2 * sw) * lfo(5.87 + 0.3 * r, 0.4))
wenv = (
    rise(0.031 + 0.062 * (1 - vel) + 0.013 * r)
    * windzone
    * winds
    * (0.24 + 0.65 * sw + 0.11 * press)
    * (0.92 + 0.08 * lfo(0.79, r))
)
reed = wavetable(wf, clip(0.18 + 0.58 * energy, 0, 1), reedwave)
flute = sine(detune(freq, -3.7 + 3.6 * lfo(5.21, r) * rise(0.26)))
air = bp(noise(), 2800 + 1800 * vel, 0.32) * (0.075 + 0.045 * decay(0.08))
wood = (0.59 * reed + 0.42 * flute + air) * wenv
bf = detune(freq, -2.2 + 1.6 * lfo(0.36, 0.6 + r) - 15 * decay(0.054))
benv = (
    rise(0.058 + 0.11 * (1 - vel) + 0.018 * r)
    * basezone
    * brass
    * (0.035 + 0.965 * sw**1.45)
    * (0.53 + 0.47 * vel)
)
bcolor = clip(0.09 + 0.66 * energy + 0.19 * vel * decay(0.22), 0, 1)
bass = lp(wavetable(bf, bcolor, brasswave), 920 + 3850 * bcolor, 0.18) * benv
cf1 = detune(freq, -6.1 + 3.8 * lfo(4.91 + 0.19 * r, r) * rise(0.39) + 2 * lfo(0.27, 0.17))
cf2 = detune(freq, 5.6 + 4.2 * lfo(5.27 + 0.23 * r, 0.41) * rise(0.44) + 1.8 * lfo(0.32, r))
cenv = rise(0.24 + 0.12 * r) * vocalzone * choir * (0.04 + 0.96 * sw**1.3)
ca = wavetable(cf1, 0.44 + 0.22 * sw, vocalwave)
cb = wavetable(cf2, 0.36 + 0.28 * sw, vocalwave)
ca = (
    0.33 * ca + 0.79 * bp(ca, 730 + 55 * slow, 0.66) + 0.42 * bp(ca, 1120, 0.62) + 0.18 * bp(ca, 2540, 0.57)
) * cenv
cb = (
    (0.33 * cb + 0.77 * bp(cb, 685 - 46 * slow, 0.65) + 0.44 * bp(cb, 1190, 0.63) + 0.17 * bp(cb, 2670, 0.56))
    * cenv
    * rise(0.07)
)
strike = mallet * (0.18 + 0.82 * vel**2) * (0.38 + 0.62 * sw)
head = freq * (1 + 0.055 * decay(0.024))
drum = (
    0.72 * sine(head) * decay(0.58)
    + 0.32 * sine(head * 1.496) * decay(0.34)
    + 0.17 * sine(head * 1.982) * decay(0.22)
    + 0.1 * sine(head * 2.438) * decay(0.14)
)
beater = lp(noise(), 950 + 2350 * vel, 0.19) * decay(0.019) * 0.57
hit = (drum + beater) * strike * clip((74 - note) / 24, 0, 1)
L = lefts + 0.21 * h1 + 0.16 * h2 + 0.19 * wood + 0.22 * bass + 0.11 * ca + 0.065 * cb + 0.24 * hit
R = rights + 0.14 * h1 + 0.13 * h2 + 0.24 * wood + 0.29 * bass + 0.065 * ca + 0.11 * cb + 0.26 * hit
output(L, R, attack=0.003, decay=1.2, sustain=0.94, release=0.025 + release_control**2 * 2, gain=0.68)
reverb(0.08 + 0.43 * hall, 0.79 + 0.17 * hall, 0.46)
width(1.16)
compress(0.22, 0.31)
