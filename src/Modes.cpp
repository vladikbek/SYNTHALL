// Real-time additive renderer. No FFT, file access, resampling, waveform
// history, background work or allocation inside synthesize().
#include "Modes.hpp"
#include <algorithm>
#include <arm_neon.h>
#include <bit>
#include <cmath>
#include <cstring>
#include <numbers>
#include <zlib.h>

namespace synth {
namespace {
constexpr double tau = 2 * std::numbers::pi;
constexpr int steps = 16384;
struct Circle {
    std::array<float, steps + 1> s{};
    Circle() {
        for (int i = 0; i <= steps; ++i)
            s[i] = float(std::sin(tau * i / steps));
    }
};
const Circle& circle() {
    static const Circle data;
    return data;
}
inline float ramp(float x) {
    x = std::clamp(x, 0.f, 1.f);
    return x * x * (3 - 2 * x);
}
inline int bandFor(double f) {
    return f < 158 ? 0 : f < 2100 ? 1 : f < 8600 ? 2 : 3;
}
template <class T> bool take(std::span<const uint8_t>& data, T& value) {
    if (data.size() < sizeof(T)) return false;
    std::memcpy(&value, data.data(), sizeof(T));
    data = data.subspan(sizeof(T));
    return true;
}
float weight(const Mode& m) {
    return m.realL * m.realL + m.imagL * m.imagL + m.realR * m.realR + m.imagR * m.imagR;
}
struct Phase {
    float c, s;
};
inline Phase phase(const float* table, double cycles) {
    double x = (cycles - std::floor(cycles)) * steps;
    int n = int(x);
    float t = float(x - n);
    n &= steps - 1;
    int k = (n + steps / 4) & (steps - 1);
    return {table[k] + (table[k + 1] - table[k]) * t, table[n] + (table[n + 1] - table[n]) * t};
}
struct alignas(64) Mix {
    float x[8][modeBlock]{};
};
// The oscillator phase is computed from independent note time and the
// integral of the pitch control. Transposition never changes the lifetime
// of an envelope. Four consecutive values of a sine fit one NEON vector.
inline void oscillator(Mix& sum, const Mode& m, int n, const float* table, double cycles, double hz,
                       double step, float gain) {
    auto p = phase(table, cycles);
    float* left = sum.x[m.group];
    float* right = sum.x[4 + m.group];
    float lc = m.realL * gain, ls = m.imagL * gain, rc = m.realR * gain, rs = m.imagR * gain;
    if (n == 1) {
        left[0] += lc * p.c + ls * p.s;
        right[0] += rc * p.c + rs * p.s;
        return;
    }
    auto v = phase(table, hz * step);
    float c1 = p.c * v.c - p.s * v.s, s1 = p.s * v.c + p.c * v.s;
    float c2 = 2 * v.c * c1 - p.c, s2 = 2 * v.c * s1 - p.s;
    float c3 = 2 * v.c * c2 - c1, s3 = 2 * v.c * s2 - s1;
    float32x4_t cs = {p.c, c1, c2, c3}, sn = {p.s, s1, s2, s3};
    float x = 2 * v.c * v.c - 1, y = 2 * v.c * v.s, cd = 2 * x * x - 1, sd = 2 * x * y;
    for (int i = 0; i < n; i += 4) {
        vst1q_f32(left + i, vfmaq_n_f32(vfmaq_n_f32(vld1q_f32(left + i), cs, lc), sn, ls));
        vst1q_f32(right + i, vfmaq_n_f32(vfmaq_n_f32(vld1q_f32(right + i), cs, rc), sn, rs));
        float32x4_t temp = vfmsq_n_f32(vmulq_n_f32(cs, cd), sn, sd);
        sn = vfmaq_n_f32(vmulq_n_f32(sn, cd), cs, sd);
        cs = temp;
    }
}

float pitchAnchor(float hz, float pitch, float spacing) {
    if (hz <= 0) return 0;
    if (pitch > 24 && pitch < 2400) {
        float harmonic = std::round(hz / pitch) * pitch;
        if (harmonic > 0 && std::abs(harmonic - hz) < std::max(spacing * .65f, pitch * .17f)) return harmonic;
    }
    return hz;
}
} // namespace

namespace {
Material::Blend locate(const std::vector<float>& grid, float value) noexcept {
    auto p = std::upper_bound(grid.begin(), grid.end(), value);
    int i = std::clamp(int(p - grid.begin()) - 1, 0, int(grid.size()) - 2);
    return {i, std::clamp((value - grid[i]) / (grid[i + 1] - grid[i]), 0.f, 1.f)};
}
} // namespace
bool Material::prepare(std::span<const uint8_t> data) {
    uint32_t magic;
    if (!take(data, magic) || (magic != 0x314d4153 && magic != 0x334d4153) || !take(data, count) ||
        !take(data, decay) || !take(data, spread) || !take(data, stiffness))
        return false;
    if (count < 1 || count > (magic == 0x314d4153 ? 256 : 1024) ||
        !(decay >= .01f && decay <= 64 && spread >= 0 && spread <= 1200 && stiffness >= 0 && stiffness <= 1))
        return false;
    std::vector<float> keyPoints;
    if (magic == 0x314d4153) {
        for (int i = 24; i <= 96; i += 6)
            keyPoints.push_back(i);
        forcePoints = {.24f, .68f, 1.f};
        timePoints = {0, .004f, .018f, .055f, .14f, .32f, .70f, 1.4f, 2.8f, 5.6f, 10.f};
    } else {
        uint32_t nk, nv, nt;
        if (!take(data, nk) || !take(data, nv) || !take(data, nt) || nk < 2 || nk > 128 || nv < 2 ||
            nv > 32 || nt < 2 || nt > 512)
            return false;
        auto readAxis = [&](std::vector<float>& axis, int length, float maximum) {
            axis.resize(length);
            float last = -1;
            for (auto& x : axis) {
                if (!take(data, x) || !(x >= 0 && x <= maximum && x - last >= 1.e-7f)) return false;
                last = x;
            }
            return true;
        };
        if (!readAxis(keyPoints, nk, 127) || !readAxis(forcePoints, nv, 1) || !readAxis(timePoints, nt, 120))
            return false;
    }
    if (data.size() != size_t(count) * keyPoints.size() * (forcePoints.size() * timePoints.size() + 12))
        return false;
    (void)circle();
    struct Position {
        float ratio, phase, pan;
    };
    std::vector<Position> layout(keyPoints.size() * count);
    for (auto& v : layout) {
        if (!take(data, v.ratio) || !take(data, v.phase) || !take(data, v.pan) ||
            !(v.ratio > 0 && v.ratio <= 10000 && v.phase >= 0 && v.phase <= 1 && std::abs(v.pan) <= 1))
            return false;
    }
    response.clear();
    response.reserve(data.size());
    std::array<float, 256> magnitudes{};
    for (int i = 0; i < 255; ++i)
        magnitudes[i] = float(std::pow(10., (50 - i) / 40.));
    for (auto level : data)
        response.push_back(magnitudes[level]);
    for (int k = 0; k < 128; ++k) {
        auto& note = keys[k];
        note.clear();
        note.reserve(count);
        keyBlend[k] = locate(keyPoints, k);
        auto [base, f] = keyBlend[k];
        for (int j = 0; j < count; ++j) {
            const auto& a = layout[base * count + j];
            const auto& b = layout[(base + 1) * count + j];
            float ratio = a.ratio + f * (b.ratio - a.ratio);
            ratio *= std::sqrt((1 + stiffness * ratio * ratio) / (1 + stiffness));
            float pan = a.pan + (b.pan - a.pan) * f;
            float phase = a.phase + std::remainder(b.phase - a.phase, 1.f) * f;
            int band = j == 0 ? 0 : j < 4 ? 1 : j < 9 ? 2 : 3;
            note.push_back({ratio, phase, spread, std::min(1.f, 1.f - pan), std::min(1.f, 1.f + pan), band});
        }
    }
    return true;
}

void Material::synthesize(ModeOutput& out, int n, float rate, int key, double seconds, double cycles,
                          double hz, float force, float variation) const noexcept {
    out = {};
    const auto* trig = circle().s.data();
    const double dt = 1. / rate;
    auto [pt, q] = locate(timePoints, float(seconds / decay));
    auto [v0, vw] = locate(forcePoints, force);
    auto [lo, kw] = keyBlend[key];
    size_t velocityStride = timePoints.size() * count;
    size_t keyStride = forcePoints.size() * velocityStride;
    auto a = response.data() + lo * keyStride + v0 * velocityStride + pt * count;
    auto gain = [&](const float* row) { return row[0] + q * (row[count] - row[0]); };
    Mix sum{};
    auto& note = keys[key];
    for (int i = 0; i < count; ++i) {
        const auto& m = note[i];
        double f = m.ratio * hz;
        if (f > rate * .49) continue;
        float soft = gain(a + i), hard = gain(a + i + velocityStride);
        float softHigh = gain(a + i + keyStride), hardHigh = gain(a + i + keyStride + velocityStride);
        float strength =
            (soft + (hard - soft) * vw) * (1 - kw) + (softHigh + (hardHigh - softHigh) * vw) * kw;
        if (strength < .00006f) continue;
        float level = strength;
        float phaseOffset = std::min(1.f, spread) * (variation - .5f) * .12f;
        double ph = cycles * m.ratio + m.phase + phaseOffset;
        Mode partial{0, 0, m.left, 0, m.right, 0, m.band};
        float split = std::min(1.f, m.spread * 3);
        float width = .55f;
        oscillator(sum, partial, n, trig, ph, f, dt, level * (1 - width * split));
        if (split > 0) {
            for (int j : {-1, 1}) {
                float cents = m.spread * (j > 0 ? .94f : -.72f) * (1.f + phaseOffset);
                double delta = std::exp2(cents / 1200.) - 1.;
                if (f * (1 + delta) > rate * .49) continue;
                partial.realL = m.left * (j < 0 ? 1.35f : .65f);
                partial.realR = m.right * (j < 0 ? .65f : 1.35f);
                oscillator(sum, partial, n, trig, ph + cycles * m.ratio * delta + .042 * j, f * (1 + delta),
                           dt, level * width * .5f * split);
            }
        }
    }
    for (int j = 0; j < n; ++j) {
        for (int c = 0; c < 2; ++c)
            for (int b = 0; b < 4; ++b)
                out.signal[c * 4 + b][j] = sum.x[c * 4 + b][j];
    }
}

bool SpectralBank::prepare(std::span<const uint8_t> data, float pitch) {
    uint32_t header = 0, bytes = 0;
    if (!take(data, header) || header != modeFormat || !take(data, frames) || !take(data, sampleRate) ||
        !take(data, channels) || !take(data, onset) || !take(data, bytes) || !take(data, nativeGain) ||
        !take(data, convertedGain))
        return false;
    if ((sampleRate != 44100 && sampleRate != 48000) || frames < sampleRate / 40 || frames > 8 * sampleRate ||
        (channels != 1 && channels != 2) || onset < 0 || onset >= frames ||
        !(nativeGain >= .05f && nativeGain <= 1 && convertedGain >= .05f && convertedGain <= 1))
        return false;
    if (bytes < 12 || bytes > 6 * 1024 * 1024 || bytes > uint32_t(frames) * 16 + 32768) return false;
    std::vector<uint8_t> buffer(bytes);
    uLongf length = bytes;
    if (uncompress(buffer.data(), &length, data.data(), data.size()) != Z_OK || length != bytes) return false;
    std::span<const uint8_t> raw(buffer);
    (void)circle();
    for (size_t i = 0; i < layers.size(); ++i) {
        bool detail = i == 2;
        int size = modeSpans[i], hop = size / 2;
        const float spacing = float(sampleRate) / size;
        for (int t = 0; t < frames + hop; t += hop) {
            uint16_t count;
            float scale;
            if (!take(raw, count) || count > (detail ? hop + 1 : (i ? 16 : 22)) || !take(raw, scale) ||
                !(scale > 0 && scale < .001f))
                return false;
            auto& tones = layers[i].emplace_back().oscillators;
            tones.reserve(count);
            int last = -1;
            for (int j = 0; j < count; ++j) {
                Mode m;
                if (detail) {
                    uint8_t bin;
                    if (!take(raw, bin) || bin > hop || bin <= last) return false;
                    last = bin;
                    m.frequency = bin * spacing;
                } else if (!take(raw, m.frequency) || !(m.frequency >= 0 && m.frequency <= sampleRate * .5f))
                    return false;
                int16_t a, b, c, d;
                if (!take(raw, a) || !take(raw, b)) return false;
                if (channels == 2) {
                    if (!take(raw, c) || !take(raw, d)) return false;
                } else {
                    c = a;
                    d = b;
                }
                m.realL = a * scale;
                m.imagL = b * scale;
                m.realR = c * scale;
                m.imagR = d * scale;
                m.center = pitchAnchor(m.frequency, pitch, spacing);
                m.group = bandFor(m.frequency);
                // At key-up, phase remains continuous while neighboring
                // sidebands settle onto the same physical resonance. Decay
                // of the upper modes is faster than the vibrating body.
                float nearest = pitch > 0 ? std::round(m.frequency / pitch) * pitch : 0;
                bool pitched = nearest > 0 && std::abs(nearest - m.frequency) < pitch * .36f;
                m.restingHz = pitched ? nearest : m.frequency;
                m.loss = (pitched ? .05f : 4.f) + std::min(8.f, m.frequency * .00042f);
                tones.push_back(m);
            }
            oscillatorCount += count;
        }
    }
    if (!raw.empty() || !oscillatorCount) return false;
    // Find a stable body past the strike. These partials continue to
    // oscillate on a held note. No phrase or interval is repeated.
    const auto& tones = layers[0];
    std::vector<float> energy(tones.size());
    float best = 0;
    int pick = 0;
    for (size_t i = 0; i < tones.size(); ++i)
        for (const auto& mode : tones[i].oscillators)
            energy[i] += weight(mode);
    float peak = *std::max_element(energy.begin(), energy.end());
    int last = 0;
    for (int i = 0; i < int(energy.size()); ++i)
        if (energy[i] > peak * .002) last = i;
    int limit = std::min(frames, (last + 1) * modeSpans[0] / 2);
    for (int i = 0; i <= last; ++i) {
        int t = i * modeSpans[0] / 2;
        double seconds = (t - onset) / double(sampleRate);
        float quality = std::sqrt(energy[i]) * (.15f + .85f * ramp(float(seconds / .085)));
        if (quality > best) {
            best = quality;
            pick = i;
        }
    }
    sustainCenter = pick * modeSpans[0] * .5 / sampleRate;
    transition = std::clamp(sustainCenter + .012, double(onset) / sampleRate,
                            std::max(double(onset), double(limit) * .85) / sampleRate);
    fade = std::clamp(.25 * (limit - onset) / sampleRate, .009, .095);
    resonances = tones[pick].oscillators;
    if (resonances.empty()) {
        for (const auto& f : layers[1]) {
            if (f.oscillators.size() > resonances.size()) resonances = f.oscillators;
        }
    }
    // Consolidate each voiced cluster instead of sustaining a transient
    // analysis window. Keep stereo phase differences from its leading mode.
    std::vector<Mode> ringing;
    for (auto mode : resonances) {
        if (mode.restingHz < 20) continue;
        mode.center = mode.frequency = mode.restingHz;
        auto same = std::find_if(ringing.begin(), ringing.end(), [&](const Mode& a) {
            return std::abs(a.frequency - mode.frequency) < std::max(9.f, mode.frequency * .005f);
        });
        if (same == ringing.end())
            ringing.push_back(mode);
        else {
            float total = weight(*same) + weight(mode);
            if (weight(mode) > weight(*same)) *same = mode;
            float multiplier = std::sqrt(total / std::max(weight(*same), 1.e-18f));
            same->realL *= multiplier;
            same->realR *= multiplier;
            same->imagL *= multiplier;
            same->imagR *= multiplier;
        }
    }
    if (!ringing.empty()) resonances = std::move(ringing);
    float power = 0;
    for (const auto& v : resonances)
        power += weight(v);
    float gain = std::min(.87f, .36f / std::sqrt(std::max(1.e-15f, power)));
    for (auto& v : resonances) {
        v.realL *= gain;
        v.realR *= gain;
        v.imagL *= gain;
        v.imagR *= gain;
    }
    return true;
}

float SpectralBank::amplitude(float hz, float position) const noexcept {
    if (!(hz > 0 && hz < sampleRate * .5)) return 0;
    float energy = 0;
    for (int scale = 0; scale < 3; ++scale) {
        int span = modeSpans[scale];
        const auto& framesAt = layers[scale];
        double step = std::clamp(position, 0.f, 1.f) * (frames - 1) / (span * .5);
        int first = int(step);
        for (int j = first; j <= first + 1 && j < int(framesAt.size()); ++j) {
            float envelope = 1 - std::abs(float(step - j));
            for (const auto& v : framesAt[j].oscillators) {
                float w = std::max(0.f, 1 - std::abs(v.frequency - hz) * span / sampleRate);
                energy += .5f * envelope * w * w * weight(v);
            }
        }
    }
    return std::sqrt(energy);
}

void SpectralBank::synthesize(ModeOutput& out, int n, float rate, uint64_t clock, uint64_t release,
                              double bendSeconds, double delta) const noexcept {
    out = {};
    const double dt = 1. / rate;
    const double now = clock * dt;
    const bool released = release != UINT64_MAX;
    const double age = std::min(clock, release) * dt;
    const double releasedFor = now - age;
    double settling = 0, shiftSeconds = 0;
    if (released) {
        settling = 1. - std::exp(-releasedFor * 280.);
        shiftSeconds = releasedFor - settling / 280.;
    }
    const auto* trig = circle().s.data();
    const double f = age * sampleRate;
    const double secondsPerSample = released ? 0 : dt;
    if (f < frames) {
        for (int i = 0; i < int(layers.size()); ++i) {
            const int span = modeSpans[i], hop = span / 2;
            bool detail = i == 2;
            if (releasedFor > (detail ? .033 : i == 1 ? .15 : 20.)) continue;
            int first = int(f / hop);
            int last = std::min(int(layers[i].size()) - 1,
                                int((f + (n - 1) * sampleRate * secondsPerSample) / hop) + 1);
            for (int index = first; index <= last; ++index) {
                const auto& frame = layers[i][index];
                if (frame.oscillators.empty()) continue;
                Mix sum{};
                double center = index * hop / double(sampleRate);
                for (const auto& m : frame.oscillators) {
                    double freq = m.frequency + delta * m.center;
                    if (freq < 0 || freq > rate * .5 || m.center * delta < -m.frequency) continue;
                    double startPhase = m.frequency * (now - center) + m.center * bendSeconds;
                    float level = 1.f;
                    if (released && i == 0) {
                        double adjust = m.restingHz - m.frequency;
                        freq += settling * adjust;
                        startPhase += adjust * shiftSeconds;
                        level = std::exp(float(-releasedFor) * m.loss);
                    }
                    oscillator(sum, m, n, trig, startPhase, freq, dt, level);
                }
                float releaseGain = 1;
                if (released && i > 0) releaseGain = float(std::exp(-releasedFor * (detail ? 248. : 55.)));
                for (int j = 0; j < n; ++j) {
                    double t = f + j * secondsPerSample * sampleRate;
                    double u = (t - index * hop + .5) / span;
                    if (std::abs(u) >= .5 || t >= frames) continue;
                    float window = phase(trig, u * .5).c;
                    if (!detail) window *= window;
                    window *= releaseGain;
                    for (int ch = 0; ch < 2; ++ch)
                        for (int b = 0; b < 4; ++b)
                            out.signal[ch * parts + b][j] += sum.x[ch * 4 + b][j] * window;
                }
            }
        }
    }
    for (int j = 0; j < n; ++j) {
        double t = age + j * secondsPerSample;
        float strike = 1 - ramp(float((t * sampleRate - onset - 144) / 1056.));
        float q = ramp(float((t - transition) / fade));
        out.crossfade[j] = q;
        for (int c = 0; c < 2; ++c)
            for (int b = 0; b < 4; ++b) {
                float& voice = out.signal[c * parts + b][j];
                float contact = voice * strike;
                voice -= contact;
                out.signal[c * parts + 4][j] += contact;
            }
    }
    if (out.crossfade[n - 1] > 0) {
        Mix sum{};
        for (const auto& m : resonances) {
            double freq = m.frequency + delta * m.center;
            if (freq <= 0 || freq > rate * .49) continue;
            double ph = m.frequency * (now - sustainCenter) + m.center * bendSeconds;
            oscillator(sum, m, n, trig, ph, freq, dt,
                       released ? std::exp(float(-releasedFor) * m.frequency * .00042f) : 1.f);
        }
        for (int ch = 0; ch < 2; ++ch)
            for (int b = 0; b < 4; ++b)
                std::copy_n(sum.x[ch * 4 + b], n, out.sustain[ch * parts + b]);
    }
}
} // namespace synth
