#pragma once
#include "Engine.hpp"
#include <algorithm>
#include <cmath>
#include <chrono>

// Offline only. These accumulators are compiled into the Python helper, never the
// VST bundle executable. Thresholds are for repair decisions, not mastering targets.
namespace synth {
struct Audit {
    double l2{}, r2{}, lr{}, sumL{}, sumR{}, tail{}, peak{}, jump{};
    int frames{}, limited{}, releaseSamples{};
    Pair previous{};
    void add(Pair x, bool after) {
        ++frames;
        l2 += x.l * x.l;
        r2 += x.r * x.r;
        lr += x.l * x.r;
        sumL += x.l;
        sumR += x.r;
        double v = std::max(std::abs(x.l), std::abs(x.r));
        peak = std::max(peak, v);
        jump = std::max(jump, double(std::max(std::abs(x.l - previous.l), std::abs(x.r - previous.r))));
        limited += v > .958;
        if (after) {
            tail += x.l * x.l + x.r * x.r;
            ++releaseSamples;
        }
        previous = x;
    }
    static double db(double a) { return 20 * std::log10(std::max(1.e-6, a)); }
    double rms() const { return std::sqrt((l2 + r2) / (2 * frames)); }
    double rmsDb() const { return db(rms()); }
    double tailDb() const { return db(std::sqrt(tail / (2 * std::max(releaseSamples, 1)))); }
    double monoLoss() const {
        return 10 * std::log10(std::max(1.e-12, (l2 + r2 + 2 * lr) / (2 * (l2 + r2) + 1.e-15)));
    }
    double correlation() const { return lr / std::max(1.e-12, std::sqrt(l2 * r2)); }
    double offset() const { return (std::max(std::abs(sumL), std::abs(sumR))) / frames; }
    double overload() const { return double(limited) / frames; }
};

inline Audit probe(Engine& e, const Program& p, Values v, int note, float velocity, int voices, float wheel) {
    v[Master] = .75f;
    v[Wheel] = wheel;
    v[Sustain] = 0;
    e.load(&p, v);
    e.reset(v);
    constexpr int notes[] = {0, 7, 12, 16};
    for (int i = 0; i < voices; ++i)
        e.noteOn(0, note + notes[i], velocity, i + 1);
    Audit a;
    std::array<Values, 64> targets;
    targets.fill(v);
    Pair samples[64];
    for (int i = 0; i < 48000; i += 64) {
        if (i == 28800)
            for (int j = 0; j < voices; ++j)
                e.noteOff(0, note + notes[j], j + 1);
        e.process(targets.data(), samples, 64);
        for (int j = 0; j < 64; ++j)
            a.add(samples[j], i + j >= 43200);
    }
    return a;
}
// Render an overlapping pair with expression as well as a short dry attack.
// This catches disconnected controls without mistaking wheel depth or glide
// for an unused parameter when the musician is only holding a single key.
inline void exercise(Engine& e, const Program& p, Values values, std::vector<Pair>& buffer, bool expressive,
                     bool held = false) {
    values[Master] = .75f;
    values[Dry] = 0;
    values[Wheel] = expressive ? .81f : 0;
    values[Pressure] = expressive ? .45f : 0;
    values[Sustain] = 0;
    e.load(&p, values);
    e.reset(values);
    int pitch = expressive ? 48 : 64;
    if (p.matched && p.spectral[0])
        pitch = int(std::round(69 + 12 * std::log2(p.spectral[0]->anchor / 440.)));
    e.noteOn(0, pitch, .82f, 1);
    if (expressive) {
        e.polyPressure(0, pitch, 1, .58f);
        e.expression(1, 5, .62f);
    }
    std::array<Values, 64> targets;
    targets.fill(values);
    for (int i = 0; i < int(buffer.size()); i += 64) {
        if (!held && expressive && i == (p.matched ? 42240 : 8192)) e.noteOn(0, pitch + 7, .66f, 2);
        if (!held && i == (expressive ? (p.matched ? 48000 : 16384) : (p.matched ? 512 : 2432)))
            e.noteOff(0, pitch, 1, .65f);
        if (!held && expressive && i == (p.matched ? 54272 : 23040)) e.noteOff(0, pitch + 7, 2, .60f);
        e.process(targets.data(), buffer.data() + i, std::min(64, int(buffer.size()) - i));
    }
}

inline double budgetFraction(Engine& e, const Program& p, Values values) {
    e.load(&p, values);
    e.reset(values);
    for (int i = 0; i < std::min(4, p.voiceCount); ++i)
        e.noteOn(0, 48 + 5 * i, .78f, i + 1);
    std::array<Values, 64> targets;
    Pair samples[64];
    std::array<double, 48> elapsed{};
    for (int i = 0; i < 48; ++i) {
        values[Wheel] = i / 48.f;
        targets.fill(values);
        auto start = std::chrono::steady_clock::now();
        e.process(targets.data(), samples, 64);
        elapsed[i] = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
    }
    std::sort(elapsed.begin(), elapsed.end());
    return elapsed[24] * 48000 / 64;
}

inline uint32_t controlAudit(Engine& e, const Program& p, const Values& values, int count) {
    uint32_t remaining = uint32_t((uint64_t(1) << count) - 1);
    for (int pass = 0; pass < (p.matched ? 3 : 2); ++pass) {
        bool expressive = pass == 0, held = pass == 2;
        if (!remaining) break;
        std::vector<Pair> baseline(held         ? 8 * 48000 + 4096
                                   : expressive ? (p.matched ? 65024 : 44000)
                                                : 24000),
            test(baseline.size());
        exercise(e, p, values, baseline, expressive, held);
        for (int j = 0; j < count; ++j) {
            if (!(remaining & (1u << j))) continue;
            // A one-shot may already play to the end at its default.
            // Check both directions and an interior point for controls
            // whose effect is only audible on part of their range.
            for (float value : {values[j] >= .5f ? 0.f : 1.f, values[j] >= .5f ? 1.f : 0.f, .5f}) {
                if (std::abs(value - values[j]) < 1.e-6f) continue;
                if ((p.switchMask & (1u << j)) && value == .5f) continue;
                auto changed = values;
                changed[j] = value;
                exercise(e, p, changed, test, expressive, held);
                double error = 0;
                for (size_t i = 0; i < baseline.size(); ++i) {
                    auto delta = baseline[i] - test[i];
                    error += delta.l * delta.l + delta.r * delta.r;
                    if (error > 1.e-7) break;
                }
                if (error > 1.e-7) {
                    remaining &= ~(1u << j);
                    break;
                }
            }
        }
    }
    return remaining;
}
} // namespace synth
