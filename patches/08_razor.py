# Serrated Jaw Bass
# Sub and a shifting three-band growl.
# Bass, Dubstep, Growl, Wavetable, Multiband
sub = knob("Sub", 0.74)
morph = knob("Morph", 0.44)
throat = knob("Throat", 0.57)
metal = knob("Metal", 0.38)
rip = knob("Rip", 0.68)
ott = knob("OTT", 0.66)
punch = knob("Punch", 0.57)
rel = slider("Release", 0.17)
performance(1, legato=1, glide=0.043, bend=12, velocity=0.64)


def jaw(p, m):
    a = tau * p
    b = a + 0.58 * m * sin(3 * a) + 0.19 * m * sin(7 * a)
    x = (
        sin(b)
        + 0.46 * sin(2 * b + 0.6 * m)
        + 0.29 * sin(3 * b)
        + 0.18 * m * sin(5 * b)
        + 0.13 * m * sin(9 * b)
    )
    return 0.79 * tanh((1.15 + 2.5 * m) * x)


v = clip(
    0.06 + 0.48 * morph + 0.67 * wheel + 0.15 * pressure + 0.1 * touch + 0.036 * lfo(0.83 + wheel * 1.7), 0, 1
)
strike = decay(0.064) * (0.32 + 0.68 * vel)
scan = clip(
    0.08 + 0.68 * morph + 0.29 * wheel + 0.13 * vel + 0.09 * lfo(1.17 + 0.8 * wheel) + 0.12 * strike, 0, 1
)
f = freq
fund = sine(f)
cleanSub = (0.36 + 0.54 * sub) * fund * sub
wt = wavetable(f * 2, scan, jaw)
idx = 0.65 + 3.8 * throat + 2.4 * v + 1.4 * strike
voice = fm(f * 2, 2 + v * 1.04, idx)
steel = fm(detune(f * 4, 5), 3.47 + 1.13 * v, 1.2 + 5.6 * metal + 1.5 * pressure)
texture = hp(steel, 680, 0.18) * metal * 0.28
raw = 0.62 * wt + 0.32 * voice + texture
upper = hp(hp(raw, 118, 0.18), 112, 0.18)
clean = cleanSub + 0.72 * upper
dry(clean)
f1 = 290 + 620 * v + 130 * sin(pi * v)
f2 = 760 + 1750 * v**1.6
f3 = 2100 + 1450 * v + 330 * throat
mouth = bp(upper, f1, 0.72) * 0.83 + bp(upper, f2, 0.77) * 0.69 + bp(upper, f3, 0.67) * 0.38
vocal = 0.54 * upper + (0.44 + 1.05 * throat) * mouth
sweep = 0.5 + 0.5 * lfo(0.64 + 1.25 * wheel)
cut1 = 420 + 1300 * (1 - v) + 230 * sweep
cut2 = 1550 + 2550 * v + 460 * (1 - sweep)
carved = notch(notch(vocal, cut1, 0.67), cut2, 0.71)
edge = hp(carved, 850, 0.18)
razor = tanh(edge * (2.4 + 10 * rip) + 0.38 * metal * steel)
growl = tanh(carved * (1.35 + 4.8 * rip) + 0.43 * rip * razor)
body = hp(hp(0.69 * growl + 0.22 * rip * razor, 105, 0.12), 110, 0.12)
# Complementary crossovers keep the fundamental on its own path.
lowBody = lp(body, 175, 0.12)
rest = body - lowBody
mid = lp(rest, 2350, 0.12)
high = rest - mid
low = cleanSub + lowBody


# Independent fast and slow level followers with bounded upward gain.
def squeeze(x, threshold, floorlevel, up, down, limit, attacktime, releasetime):
    fast = slew(abs(x), attacktime)
    slow = slew(abs(x), releasetime)
    env = max(fast, slow * 0.83)
    ratio = threshold / max(env, floorlevel)
    lift = min(limit, max(1, ratio) ** up)
    reduction = min(1, ratio) ** down
    target = lift * reduction
    gain = slew(target, 0.0035)
    return x * mix(1, gain, ott)


loC = squeeze(low, 0.39, 0.11, 0.16, 0.46, 1.23, 0.009, 0.105)
midC = squeeze(mid, 0.215, 0.019, 0.54, 0.72, 3.15, 0.003, 0.074)
hiC = squeeze(high, 0.093, 0.007, 0.65, 0.78, 4.2, 0.0015, 0.047)
# Saturate the compressed upper bands without clipping the sub.
upperC = midC + hiC * (1 + 0.22 * ott)
heat = tanh(upperC * (1.15 + 1.9 * rip)) * 0.74
finished = hp(mix(upperC, heat, 0.27 + 0.43 * rip), 102, 0.12)
# Parallel articulation preserves the initial uncompressed bite.
snap = hp(upper, 170, 0.15) * (0.11 + 0.82 * strike) * punch
bass = hp(loC, 19, 0.08)
out = 0.83 * bass + 0.78 * finished + 0.47 * snap
output(out, attack=0.0025, decay=0.16, sustain=0.93, release=0.025 + rel**2 * 2, gain=0.73)
