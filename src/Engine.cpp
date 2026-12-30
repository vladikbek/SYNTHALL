#include "Engine.hpp"
#include <algorithm>
#include <cmath>
#include <numbers>

namespace synth {
namespace {
using std::clamp;
constexpr float pi = std::numbers::pi_v<float>, tau = pi * 2;
inline float bounded(float v) noexcept {
    return std::isfinite(v) ? clamp(v, -1.e6f, 1.e6f) : 0.f;
}
inline float unit(float x) noexcept {
    return clamp(x, 0.f, 1.f);
}
inline float fract(float x) noexcept {
    return x - std::floor(x);
}
inline float mix(float a, float b, float x) noexcept {
    return a + (b - a) * x;
}
inline Pair mix(Pair a, Pair b, float x) noexcept {
    return a + (b - a) * x;
}
inline float blep(float t, float dt) noexcept {
    if (t < dt) {
        float x = t / dt - 1;
        return -x * x;
    }
    if (t > 1 - dt) {
        float x = (t - 1) / dt + 1;
        return x * x;
    }
    return 0;
}
inline float limit(float v) noexcept {
    // Linear through the normal working range, then a soft safety knee.
    float a = std::abs(v);
    if (a <= .78f) return v;
    return std::copysign(.78f + .20f * std::tanh((a - .78f) * 5), v);
}
inline float advance(float& phase, float step) noexcept {
    float value = phase;
    phase = fract(value + step);
    return value;
}

// Keep the same oscillator integration intervals even if a DAW splits a
// block into 1, 31 or 128 frames. An actual note event can end a tile early.
// No look-ahead or delayed note start is needed.
template <int N, class Render>
inline void modalFrames(ModeHistory& h, ModeView& view, const Voice& voice, Render render) noexcept {
    auto prepare = [&](int offset) {
        uint64_t frame = voice.frames + offset;
        h.phase = frame ? h.phase + double(frame - h.start) * h.increment : 0.;
        h.start = frame;
        h.release = voice.releaseFrame;
        h.note = voice.note;
        h.increment = render(h.block, offset, frame, h.phase);
    };
    if (!voice.frames || voice.frames - h.start >= modeBlock || h.release != voice.releaseFrame ||
        h.note != voice.note)
        prepare(0);
    int skip = int(voice.frames - h.start);
    if (skip + N <= modeBlock) {
        view.data = &h.block;
        view.offset = skip;
        return;
    }
    auto copy = [&](int begin, int dest, int count) {
        auto part = [&](float* dst, const float* src) { std::copy_n(src + begin, count, dst + dest); };
        part(view.joined.crossfade, h.block.crossfade);
        for (int i = 0; i < 2 * parts; ++i) {
            part(view.joined.signal[i], h.block.signal[i]);
            part(view.joined.sustain[i], h.block.sustain[i]);
        }
    };
    int first = modeBlock - skip;
    copy(skip, 0, first);
    prepare(first);
    copy(0, first, N - first);
    view.data = &view.joined;
    view.offset = 0;
}
} // namespace

void Spectra::load(const int16_t* coefficients) {
    // Build octave bands once at patch load, with aligned phases at all levels.
    for (int f = 0; f < kFrames; ++f) {
        Table partial{};
        int band = 0;
        for (int h = 1; h <= kBins; ++h) {
            double a = *coefficients++ / 32767., b = *coefficients++ / 32767.;
            amplitudes[f][h - 1] = float(std::sqrt(a * a + b * b));
            double omega = 2 * std::numbers::pi * h / kTable;
            double c = std::cos(omega), s = std::sin(omega);
            for (int i = 0; i < kTable; ++i) {
                partial[i] += float(a);
                double t = a * c + b * s;
                b = b * c - a * s;
                a = t;
            }
            if (h == 1 << band) {
                partial[kTable] = partial[0];
                waves[f][band++] = partial;
            }
        }
    }
}

float Spectra::read(float phase, float position, float dt) const noexcept {
    float t = std::sqrt(unit(position)) * (kFrames - 1);
    int frame = std::min(kFrames - 2, int(t));
    float pos = phase * kTable;
    int i = std::min(kTable - 1, int(pos));
    float octave = clamp(std::log2(.46f / std::max(dt, .00001f)), 0.f, float(kMip));
    int top = std::min(kMip - 1, int(octave));
    auto lookup = [&](int index) {
        auto value = [&](int m) {
            const auto& w = waves[index][m];
            return mix(w[i], w[i + 1], pos - i);
        };
        return top ? mix(value(top - 1), value(top), unit((octave - top) * 3)) : value(0);
    };
    return mix(lookup(frame), lookup(frame + 1), t - frame);
}

float Spectra::level(float position) const noexcept {
    float t = std::sqrt(unit(position)) * (kFrames - 1);
    int index = std::min(kFrames - 2, int(t));
    return mix(levels[index], levels[index + 1], t - index);
}

float Spectra::partial(int harmonic, float position) const noexcept {
    if (bank && harmonic > 0) return bank->amplitude(root * harmonic, position);
    if (harmonic < 1 || harmonic > kBins) return 0;
    float t = std::sqrt(unit(position)) * (kFrames - 1);
    int frame = std::min(kFrames - 2, int(t));
    return mix(amplitudes[frame][harmonic - 1], amplitudes[frame + 1][harmonic - 1], t - frame);
}

float Spectra::sample(float position, int side) const noexcept {
    if (!(position >= 0 && position < 1) || pcm.size() < 2) return 0;
    auto n = pcm.size() / channels;
    float p = position * (n - 1);
    size_t frame = std::min(n - 2, size_t(p));
    auto read = [&](int ch) {
        size_t i = frame * channels + ch;
        return mix(pcm[i], pcm[i + channels], p - frame) / 32768.f;
    };
    if (channels == 1) return read(0);
    return side == -1 ? (read(0) + read(1)) * .5f : read(side);
}

float Voice::nextRandom() noexcept {
    rng ^= rng << 13;
    rng ^= rng >> 17;
    rng ^= rng << 5;
    return float(rng >> 8) * (1.f / 16777216.f);
}

void DelayLine::prepare(int n) {
    capacity = n + 4;
    data.reset(new float[capacity]);
    clear();
}

void DelayLine::write(float v) noexcept {
    data[head] = bounded(v);
    if (++head >= capacity) head = 0;
    if (valid < capacity) ++valid;
}

float DelayLine::read(float delay) const noexcept {
    float d = clamp(delay, 1.f, float(capacity - 2));
    int n = int(d);
    if (valid <= n) return 0;
    int i = head - n;
    if (i < 0) i += capacity;
    return mix(data[i], data[i ? i - 1 : capacity - 1], d - n);
}

void Effects::prepare(float capacityRate) {
    for (auto& line : delay)
        line.prepare(int(capacityRate * 1.51f));
    for (auto& line : chorus)
        line.prepare(int(capacityRate * .06f));
    for (auto& line : tank)
        line.prepare(int(capacityRate * .061f) + 3);
}
void Effects::configure(float sampleRate) noexcept {
    rate = sampleRate;
    constexpr float lengths[] = {.0297f, .0331f, .0371f, .0411f, .0437f, .0479f, .0531f, .0593f};
    for (int i = 0; i < 8; ++i)
        length[i] = std::round(lengths[i] * rate);
    dcRate = std::exp(-tau * 12 / rate);
    lowRate = 1 - std::exp(-tau * 200 / rate);
    highRate = 1 - std::exp(-tau * 4400 / rate);
    delaySlew = 1 - std::exp(-1.f / (rate * .045f));
    compAttack = 1 - std::exp(-1.f / (rate * .004f));
    compRelease = 1 - std::exp(-1.f / (rate * .13f));
    reset();
}

void Effects::reset() noexcept {
    for (auto& l : delay)
        l.clear();
    for (auto& l : chorus)
        l.clear();
    for (auto& l : tank)
        l.clear();
    damping.fill(0);
    allpass.fill({});
    chorusPhase = phaserPhase = delayTime = envelope = 0;
    dcIn = dcOut = low = high = {};
}

Pair Effects::verb(Pair in, float wet, float size, float damp) noexcept {
    // Eight unequal paths, a Householder reflection and frequency-dependent loss.
    float sum = 0;
    float pole = .08f + unit(damp) * .84f;
    for (int i = 0; i < 8; ++i) {
        damping[i] = mix(tank[i].read(length[i]), damping[i], pole);
        sum += damping[i];
    }
    float feedback = .44f + .52f * unit(size);
    for (int i = 0; i < 8; ++i) {
        float source = (i & 1) ? in.r : in.l;
        tank[i].write((sum * .25f - damping[i]) * feedback + (i & 2 ? -.38f : .38f) * source);
    }
    Pair diffuse{damping[0] - damping[3] + damping[5] - damping[6],
                 damping[1] - damping[2] - damping[4] + damping[7]};
    return mix(in, diffuse * .55f, unit(wet));
}

Pair Effects::process(Pair in, Pair direct, const Program& patch, int frame, float gain, float dry,
                      Engine& engine) noexcept {
    Pair v = in;
    for (int i = 0; i < patch.fxCount; ++i) {
        const Effect& fx = patch.effects[i];
        float a = patch.signals[fx.a].sample[frame], b = patch.signals[fx.b].sample[frame],
              c = patch.signals[fx.c].sample[frame];
        switch (fx.op) {
        case Fx::Stereo:
            v = engine.stereo(v, fx, frame);
            break;
        case Fx::Convolve: {
            auto& filter = *patch.convolver;
            Pair y{filter.process(0, v.l), filter.process(1, v.r)};
            v = mix(v, y, unit(a));
            break;
        }
        case Fx::Reverb:
            v = verb(v, a, b, c);
            break;
        case Fx::Delay: {
            float d = clamp(b, .005f, 1.5f) * rate;
            delayTime = delayTime == 0 ? d : mix(delayTime, d, delaySlew);
            Pair y{delay[0].read(delayTime), delay[1].read(delayTime)};
            float fb = clamp(c, -.92f, .92f);
            delay[0].write(v.l + y.r * fb);
            delay[1].write(v.r + y.l * fb);
            v = mix(v, y, unit(a));
            break;
        }
        case Fx::Chorus: {
            float ph = advance(chorusPhase, clamp(b, .01f, 12.f) / rate);
            float depth = unit(c) * .007f;
            float l = chorus[0].read(rate * (.015f + depth * std::sin(tau * ph)));
            float r = chorus[1].read(rate * (.018f + depth * std::cos(tau * ph)));
            chorus[0].write(v.l);
            chorus[1].write(v.r);
            v = mix(v, {l, r}, unit(a));
            break;
        }
        case Fx::Drive: {
            float amount = 1 + 14 * unit(b);
            float trim = 1 / std::sqrt(amount);
            v = mix(v, Pair{std::tanh(v.l * amount), std::tanh(v.r * amount)} * trim, unit(a));
            break;
        }
        case Fx::Width: {
            float mid = (v.l + v.r) * .5f, side = (v.l - v.r) * .5f * clamp(a, 0.f, 2.f);
            v = {mid + side, mid - side};
            break;
        }
        case Fx::Compress: {
            float peak = std::max(std::abs(v.l), std::abs(v.r));
            envelope = mix(envelope, peak, peak > envelope ? compAttack : compRelease);
            float threshold = .48f - .39f * unit(b);
            float scale = envelope > threshold ? std::pow(threshold / envelope, .7f) : 1;
            v = mix(v, v * (scale * (1 + unit(b) * .72f)), unit(a));
            break;
        }
        case Fx::Crush: {
            float scale = std::exp2(clamp(b, 2.f, 20.f) - 1);
            v = mix(v, {std::round(v.l * scale) / scale, std::round(v.r * scale) / scale}, unit(a));
            break;
        }
        case Fx::EQ: {
            low = mix(low, v, lowRate);
            high = mix(high, v, highRate);
            auto db = [](float d) { return std::exp2(clamp(d, -24.f, 18.f) / 6.0206f); };
            v = low * db(a) + (high - low) * db(b) + (v - high) * db(c);
            break;
        }
        case Fx::Phaser: {
            float ph = advance(phaserPhase, clamp(b, .01f, 12.f) / rate);
            float g = std::tan(
                pi * std::min(.45f, (750.f * std::exp2(2.5f * unit(c) * std::sin(tau * ph))) / rate));
            float coeff = (g - 1) / (g + 1);
            Pair y = v;
            for (auto& memory : allpass) {
                Pair next = memory + y * coeff;
                memory = y - next * coeff;
                y = next;
            }
            v = mix(v, y, unit(a));
            break;
        }
        default:
            break;
        }
        v = {clamp(bounded(v.l), -16.f, 16.f), clamp(bounded(v.r), -16.f, 16.f)};
    }
    v = mix(v, direct, dry);
    if (patch.matched) {
        // Preserve phase and the initial sample for a measured voice. The
        // transparent range extends through full scale on the reference key.
        return {clamp(v.l * gain, -1.f, 1.f), clamp(v.r * gain, -1.f, 1.f)};
    }
    dcOut = v - dcIn + dcOut * dcRate;
    dcIn = v;
    return {limit(dcOut.l * gain), limit(dcOut.r * gain)};
}

void Engine::LowPass::prepare(int multiplier) {
    // Linear-phase, Blackman-windowed sinc. Both factors have the same
    // delay in host samples. This is only used when a patch opts in.
    const int radius = filterDelay * multiplier;
    double sum = 0;
    for (int i = -radius; i <= radius; ++i) {
        double x = double(i) / multiplier;
        double s = i ? std::sin(std::numbers::pi * .91 * x) / (std::numbers::pi * x) : .91;
        double w = .42 + .5 * std::cos(std::numbers::pi * i / radius) +
                   .08 * std::cos(2 * std::numbers::pi * i / radius);
        sum += s * w;
        taps[i + radius] = float(s * w);
    }
    for (auto& x : taps)
        x /= float(sum);
}
void Engine::prepare(double sampleRate) {
    hostRate = float(clamp(sampleRate, 1000., 1536000.));
    twice.prepare(2);
    fourfold.prepare(4);
    if (!echoMemory) echoMemory.reset(new float[echoCapacity]);
    effects.prepare(hostRate * maxFactor);
    for (auto& line : taps)
        line.prepare(int(hostRate * maxFactor * 2));
    configure(program ? program->oversampling : 1);
    reset(current);
}
void Engine::configure(int multiplier) noexcept {
    factor = multiplier;
    rate = hostRate * multiplier;
    effects.configure(rate);
    step = 1.f / rate;
    smoothing = 1 - std::exp(-step / .003f);
    stealFade = std::exp(-step / .0015f);
    for (int i = 0; i < 7; ++i)
        bandFilters[i] = 1 - std::exp(-tau * (130 << i) * step);
}
void Engine::reset(const Values& parameters) noexcept {
    current = parameters;
    head = 0;
    down.fill({});
    reusable = 0;
    for (auto& v : voices)
        v.stage = Voice::Off;
    serial = 0;
    heldCount = 0;
    priorPitch = 0;
    beat = barStart = 0;
    playing = false;
    pedal = current[Sustain] >= .5f;
    effects.reset();
    if (program && program->convolver) program->convolver->reset();
    bus = {};
    bus.rng = 13753;
    if (nodeMemory && program) {
        bus.state = nodeMemory + program->voiceCount * program->voiceStride;
        std::fill_n(bus.state, program->busCells, Cell{});
        echoSpan = echoCapacity / std::max(1, program->voiceCount * program->voiceTaps);
    }
    for (auto& line : taps)
        line.clear();
    retiring = lastOutput = swapTail = {};
    fadeLeft = 0;
}

void Engine::transport(double bpm, double ppq, double downbeat, double beats, bool running) noexcept {
    if (std::isfinite(bpm) && bpm >= 10 && bpm <= 999) tempo = float(bpm);
    if (std::isfinite(beats) && beats > .01 && beats <= 128) barLength = beats;
    if (running && std::isfinite(ppq)) {
        beat = ppq;
        barStart = std::isfinite(downbeat) ? downbeat : std::floor(ppq / barLength) * barLength;
    }
    if (!running && playing) {
        allNotesOff(false);
        priorPitch = 0;
    }
    playing = running;
}

void Engine::load(const Program* patch, const Values& parameters) noexcept {
    auto before = lastOutput;
    program = patch;
    if ((patch ? patch->oversampling : 1) != factor) configure(patch ? patch->oversampling : 1);
    nodeMemory = patch ? patch->state.get() : nullptr;
    values = patch ? patch->signals.get() : nullptr;
    reset(parameters);
    if (std::abs(before.l) + std::abs(before.r) > 1e-6f) {
        swapTail = before;
        fadeLeft = 128;
    }
}

void Engine::noteOn(int channel, int pitch, float velocity, int id, float tuning) noexcept {
    if (pitch < 0 || pitch > 127 || !std::isfinite(velocity)) return;
    if (velocity <= 0) {
        noteOff(channel, pitch, id);
        return;
    }
    float cents = std::isfinite(tuning) ? clamp(tuning, -1200.f, 1200.f) : 0;
    float hz = 440 * std::exp2((pitch - 69 + .01f * cents) / 12);
    Key key{channel, pitch, id, unit(velocity), hz};
    if (!program || !nodeMemory) return;
    // Hosts can reissue an active note while editing its velocity. Replace
    // its key rather than pushing a second entry that no note-off can clear.
    auto sameKey = [&](int ch, int note, int noteId) {
        return ch == channel && ((id >= 0 && noteId >= 0) ? noteId == id : note == pitch);
    };
    if (program->voiceCount == 1) {
        bool repeated = false;
        for (int i = heldCount - 1; i >= 0; --i) {
            auto k = held[i];
            if (!sameKey(k.channel, k.note, k.id)) continue;
            repeated |= i == heldCount - 1;
            std::move(held.begin() + i + 1, held.begin() + heldCount, held.begin() + i);
            --heldCount;
        }
        if (heldCount == int(held.size())) {
            std::move(held.begin() + 1, held.end(), held.begin());
            --heldCount;
        }
        held[heldCount++] = key;
        start(voices.front(), key, heldCount > 1 && !repeated);
        return;
    }
    for (int i = 0; i < program->voiceCount; ++i) {
        auto& v = voices[i];
        if ((v.down || v.deferred) && v.stage != Voice::Off && sameKey(v.channel, v.note, v.id)) {
            start(v, key, false);
            return;
        }
    }
    Voice* selected = nullptr;
    for (int i = 0; i < program->voiceCount; ++i) {
        auto& v = voices[i];
        if (v.stage == Voice::Off) {
            selected = &v;
            break;
        }
        if (!selected || (v.stage == Voice::Release && selected->stage != Voice::Release) ||
            (v.stage == selected->stage && v.level < selected->level) ||
            (v.stage != Voice::Release && selected->stage != Voice::Release && v.serial < selected->serial))
            selected = &v;
    }
    start(*selected, key, false);
}

void Engine::start(Voice& v, Key key, bool connected) noexcept {
    float from = connected ? v.hz : (program->legato ? key.hz : priorPitch);
    if (!(program->legato && connected && v.stage != Voice::Off && v.stage != Voice::Release)) {
        if (v.stage != Voice::Off) retiring = retiring + v.last;
        v = {};
        v.state = nodeMemory + (&v - voices.data()) * program->voiceStride;
        std::fill_n(v.state, program->voiceStride, Cell{});
        v.stage = Voice::Attack;
        v.serial = ++serial;
        v.rng = uint32_t(v.serial * 747796405ULL + 2891336453ULL + key.note * 673) | 1;
        v.random = v.nextRandom();
    }
    v.id = key.id;
    v.note = key.note;
    v.channel = key.channel;
    v.down = true;
    v.pendingRelease = false;
    v.deferred = false;
    v.velocity = key.velocity;
    v.slide = v.pressure = v.lift = 0;
    v.pan = .5f;
    v.tuning = v.volume = 1;
    v.glideElapsed = 0;
    v.glideStart = v.hz = from > 0 ? from : key.hz;
    priorPitch = v.destination = key.hz;
}

void Engine::release(Voice& v) noexcept {
    v.pendingRelease = false;
    v.deferred = false;
    v.down = false;
    if (v.stage == Voice::Release || v.stage == Voice::Off) return;
    v.stage = Voice::Release;
    v.releaseFrame = v.frames;
    v.releaseStart = v.level;
    v.releaseTime = 0;
}

void Engine::noteOff(int channel, int pitch, int id, float lift) noexcept {
    auto matches = [&](int ch, int key, int noteId) {
        if (ch != channel || (pitch >= 0 && key != pitch)) return false;
        return id < 0 || noteId < 0 || id == noteId;
    };
    if (program && program->voiceCount == 1) {
        for (int i = 0; i < heldCount; ++i) {
            const auto& k = held[i];
            if (!matches(k.channel, k.note, k.id)) continue;
            std::move(held.begin() + i + 1, held.begin() + heldCount, held.begin() + i);
            --heldCount;
            if (i < heldCount) return;
            if (heldCount) {
                start(voices.front(), held[heldCount - 1], true);
                return;
            }
            break;
        }
    }
    Voice* oldest = nullptr;
    for (auto& v : voices) {
        if (!v.down || v.stage == Voice::Off || v.channel != channel) continue;
        if (matches(v.channel, v.note, v.id) && (!oldest || v.serial < oldest->serial)) oldest = &v;
    }
    if (oldest) {
        oldest->lift = unit(bounded(lift));
        oldest->down = false;
        if (pedal)
            oldest->deferred = true;
        else if (program && program->hasMinimum)
            oldest->pendingRelease = true;
        else
            release(*oldest);
    }
}

void Engine::expression(int id, int kind, float normalized) noexcept {
    if (id < 0 || !std::isfinite(normalized)) return;
    float x = unit(normalized);
    for (auto& v : voices)
        if (v.stage != Voice::Off && v.stage != Voice::Release && v.id == id) {
            switch (kind) {
            case 0:
                v.volume = 4 * x;
                break;
            case 1:
                v.pan = x;
                break;
            case 2:
                v.tuning = std::exp2(20 * (x - .5f));
                break;
            case 4:
                v.pressure = x;
                break;
            case 5:
                v.slide = x;
                break;
            }
        }
}

void Engine::polyPressure(int channel, int pitch, int id, float value) noexcept {
    if (!std::isfinite(value)) return;
    for (auto& v : voices)
        if (v.channel == channel && (id >= 0 ? v.id == id : v.note == pitch)) v.pressure = unit(value);
}

void Engine::pedalChange(bool isDown) noexcept {
    if (pedal && !isDown)
        for (auto& v : voices)
            if (v.deferred) {
                if (program && program->hasMinimum) {
                    v.pendingRelease = true;
                    v.deferred = false;
                } else
                    release(v);
            }
    pedal = isDown;
}

void Engine::allNotesOff(bool hard) noexcept {
    heldCount = 0;
    if (hard)
        reset(current);
    else
        for (auto& v : voices)
            release(v);
}

int Engine::activeNotes(std::array<uint32_t, 4>& mask) const noexcept {
    mask.fill(0);
    int count = 0;
    for (const auto& v : voices) {
        if (v.stage == Voice::Off) continue;
        ++count;
        if (v.down || v.deferred) mask[v.note / 32] |= uint32_t(1) << (v.note % 32);
    }
    return count;
}

float Engine::voiceTap(Voice& voice, int slot, float delay) const noexcept {
    const auto& ring = voice.delays[slot];
    float d = clamp(delay, 1.f, float(echoSpan - 2));
    int n = int(d);
    if (ring.valid <= n) return 0;
    int index = ring.head - n;
    if (index < 0) index += echoSpan;
    auto channel = (&voice - voices.data()) * program->voiceTaps + program->tapIndex[slot];
    const float* line = echoMemory.get() + channel * echoSpan;
    return mix(line[index], line[index ? index - 1 : echoSpan - 1], d - n);
}
void Engine::voiceSend(Voice& voice, int slot, float value) noexcept {
    auto& ring = voice.delays[slot];
    auto channel = (&voice - voices.data()) * program->voiceTaps + program->tapIndex[slot];
    echoMemory[channel * echoSpan + ring.head] = value;
    if (++ring.head >= echoSpan) ring.head = 0;
    if (ring.valid < echoSpan) ++ring.valid;
}

// Dispatch once per instruction for a short run of samples. Each lane is still
// a sample at the host's time. Stateful calculations advance in order. Feedback
// graphs use the same evaluator with N=1 to preserve their one-sample latency.
template <int N> void Engine::evaluate(const Node* nodes, int count, Voice* v, int frame) noexcept {
    for (int i = 0; i < count; ++i) {
        const Node& n = nodes[i];
        float* __restrict dst = values[n.dst].sample;
        const float* a = values[n.a].sample + ((n.perFrame & 1) ? frame : 0);
        const float* b = values[n.b].sample + ((n.perFrame & 2) ? frame : 0);
        const float* c = values[n.c].sample + ((n.perFrame & 4) ? frame : 0);
        auto calc = [&](auto formula) {
            for (int j = 0; j < N; ++j)
                dst[j] = bounded(formula(j));
        };
        auto fill = [&](float x) { std::fill_n(dst, N, bounded(x)); };
        switch (n.op) {
        case Op::Const:
            fill(n.value);
            break;
        case Op::Control:
            calc([&](int j) { return controls[j][n.a]; });
            break;
        case Op::Beat:
        case Op::BarPhase:
        case Op::Sync: {
            double inc = tempo / (60. * rate);
            calc([&](int j) {
                double ppq = beat + (frame + j) * inc;
                if (n.op == Op::Beat) return float(ppq);
                if (n.op == Op::BarPhase) {
                    double turns = (ppq - barStart) / barLength;
                    return float(turns - std::floor(turns));
                }
                double ph = ppq / std::max(.001, double(a[j])) + b[j];
                return float(std::sin((ph - std::floor(ph)) * 2 * std::numbers::pi));
            });
            break;
        }
        case Op::BarBeats:
            fill(float(barLength));
            break;
        case Op::Playing:
            fill(playing ? 1.f : 0.f);
            break;
        case Op::Tempo:
            fill(tempo);
            break;
        case Op::Rate:
            fill(rate);
            break;
        case Op::Less:
            calc([&](int j) { return float(a[j] < b[j]); });
            break;
        case Op::Choose:
            calc([&](int j) { return a[j] != 0 ? b[j] : c[j]; });
            break;
        case Op::Pow2:
            calc([&](int j) { return std::exp2(clamp(a[j], -80.f, 19.f)); });
            break;
        case Op::Left:
            fill(v->last.l);
            break;
        case Op::Right:
            fill(v->last.r);
            break;
        case Op::History:
            fill(v->memory[int(a[0])]);
            break;
        case Op::Remember:
            fill(v->memory[int(a[0])] = b[0]);
            break;
        case Op::Tap:
            fill(v == &bus ? taps[int(a[0])].read(b[0] * rate) : voiceTap(*v, int(a[0]), b[0] * rate));
            break;
        case Op::Send:
            if (v == &bus)
                taps[int(a[0])].write(b[0]);
            else
                voiceSend(*v, int(a[0]), b[0]);
            fill(b[0]);
            break;
        case Op::Residual: {
            const auto& ref = *program->spectral[int(b[0])];
            auto* cells = v->state + n.state;
            auto& rng = cells[0].rng;
            if (!rng) rng = (v->rng ^ (0x9e3779b9u * uint32_t(n.dst + 1))) | 1;
            float* filters[] = {&cells[0].x, &cells[0].y, &cells[0].z, &cells[1].x,
                                &cells[1].y, &cells[1].z, &cells[2].x};
            calc([&](int j) {
                rng ^= rng << 13;
                rng ^= rng >> 17;
                rng ^= rng << 5;
                const float noise = float(rng >> 8) * (2.f / 16777216.f) - 1;
                float t = std::sqrt(unit(a[j])) * (kFrames - 1);
                int f = std::min(kFrames - 2, int(t));
                float previous = 0, total = 0;
                for (int k = 0; k < 8; ++k) {
                    float part = noise;
                    if (k < 7) {
                        part = mix(*filters[k], noise, bandFilters[k]);
                        *filters[k] = part;
                    }
                    constexpr float gain[] = {14.f, 22.f, 16.f, 11.f, 8.f, 6.f, 5.f, 3.f};
                    total +=
                        (part - previous) * mix(ref.residual[f][k], ref.residual[f + 1][k], t - f) * gain[k];
                    previous = part;
                }
                return total;
            });
            break;
        }
        case Op::Partial: {
            const auto& source = *program->spectral[int(c[0])];
            calc([&](int j) { return source.partial(int(a[j]), b[j]); });
            break;
        }
        case Op::Resonator: {
            auto& s = v->state[n.state];
            calc([&](int j) {
                float angle = tau * clamp(b[j] * step, 0.f, .49f);
                float loss = std::exp(-6.907755f * step / clamp(c[j], .001f, 20.f));
                float real = loss * std::cos(angle), imag = loss * std::sin(angle);
                float old = s.x;
                s.x = bounded(real * s.x - imag * s.y + a[j]);
                s.y = bounded(imag * old + real * s.y);
                return s.y;
            });
            break;
        }
        case Op::Wheel:
            calc([&](int j) { return controls[j][Wheel]; });
            break;
        case Op::Pressure:
            calc([&](int j) { return controls[j][Pressure]; });
            break;
        case Op::Bend:
            calc([&](int j) { return controls[j][Bend] * 2 - 1; });
            break;
        case Op::Add:
            calc([&](int j) { return a[j] + b[j]; });
            break;
        case Op::Sub:
            calc([&](int j) { return a[j] - b[j]; });
            break;
        case Op::Harmonic:
        case Op::Mul:
            calc([&](int j) { return a[j] * b[j]; });
            break;
        case Op::Div:
            calc([&](int j) { return std::abs(b[j]) > 1.e-10f ? a[j] / b[j] : 0.f; });
            break;
        case Op::Mod:
            calc([&](int j) {
                return std::abs(b[j]) > 1.e-10f ? a[j] - b[j] * std::floor(a[j] / b[j]) : 0.f;
            });
            break;
        case Op::Pow:
            calc([&](int j) {
                return b[j] == 2
                           ? a[j] * a[j]
                           : (b[j] == 3 ? a[j] * a[j] * a[j] : std::pow(a[j], clamp(b[j], -32.f, 32.f)));
            });
            break;
        case Op::Abs:
            calc([&](int j) { return std::abs(a[j]); });
            break;
        case Op::Min:
            calc([&](int j) { return std::min(a[j], b[j]); });
            break;
        case Op::Max:
            calc([&](int j) { return std::max(a[j], b[j]); });
            break;
        case Op::Clip:
            calc([&](int j) { return clamp(a[j], std::min(b[j], c[j]), std::max(b[j], c[j])); });
            break;
        case Op::Mix:
            calc([&](int j) { return mix(a[j], b[j], c[j]); });
            break;
        case Op::Fold:
            calc([&](int j) { return 1 - 4 * std::abs(fract((a[j] + 1) * .25f) - .5f); });
            break;
        case Op::Sin:
            calc([&](int j) { return std::sin(a[j]); });
            break;
        case Op::Cos:
            calc([&](int j) { return std::cos(a[j]); });
            break;
        case Op::Tanh:
            calc([&](int j) { return std::tanh(a[j]); });
            break;
        case Op::Sqrt:
            calc([&](int j) { return std::sqrt(std::max(a[j], 0.f)); });
            break;
        case Op::Exp:
            calc([&](int j) { return std::exp(clamp(a[j], -80.f, 14.f)); });
            break;
        case Op::Log:
            calc([&](int j) { return std::log(std::max(a[j], 1.e-10f)); });
            break;
        case Op::Floor:
            calc([&](int j) { return std::floor(a[j]); });
            break;
        case Op::Fract:
            calc([&](int j) { return fract(a[j]); });
            break;
        case Op::Detune:
            calc([&](int j) { return a[j] * std::exp2(clamp(b[j] / 1200, -8.f, 8.f)); });
            break;
        case Op::Freq:
            calc([&](int j) { return frequency[j]; });
            break;
        case Op::Lift:
            fill(v->lift);
            break;
        case Op::Slide:
            fill(v->slide);
            break;
        case Op::Note:
            fill(float(v->note));
            break;
        case Op::Time:
            calc([&](int j) { return age[j]; });
            break;
        case Op::Velocity:
            fill(v->velocity);
            break;
        case Op::Gate:
            fill(v->stage != Voice::Release);
            break;
        case Op::Touch:
            fill(v->pressure);
            break;
        case Op::Random:
            fill(v->random);
            break;
        case Op::Rand: {
            auto& s = v->state[n.state];
            if (age[0] == 0) s.x = v->nextRandom();
            fill(s.x);
            break;
        }
        case Op::Noise: {
            auto& rng = v->state[n.state].rng;
            if (!rng) rng = v->rng ^ (0x9e3779b9u * uint32_t(n.dst + 1));
            if (!rng) rng = 1;
            calc([&](int) {
                rng ^= rng << 13;
                rng ^= rng >> 17;
                rng ^= rng << 5;
                return float(rng >> 8) * (2.f / 16777216.f) - 1;
            });
            break;
        }
        case Op::Sine:
        case Op::Saw:
        case Op::Triangle:
        case Op::Square:
        case Op::Phase:
        case Op::Lfo:
        case Op::FM:
        case Op::Resynth:
        case Op::TableOsc: {
            auto& state = v->state[n.state];
            calc([&](int j) {
                float inc = clamp(a[j] * step, -.49f, .49f);
                float dt = std::abs(inc);
                float ph = advance(state.x, inc);
                if (n.op == Op::Phase) return ph;
                if (n.op == Op::FM) {
                    float pm = advance(state.y, clamp(inc * b[j], -.49f, .49f));
                    return std::sin(tau * ph + c[j] * std::sin(tau * pm));
                }
                if (n.op == Op::Resynth || n.op == Op::TableOsc)
                    return program->spectral[int(c[j]) + (n.op == Op::TableOsc ? 4 : 0)]->read(ph, b[j], dt);
                ph = fract(ph + (n.op == Op::Square ? c[j] : b[j]));
                if (n.op == Op::Sine || n.op == Op::Lfo) return std::sin(tau * ph);
                if (n.op == Op::Triangle) return 1 - 4 * std::abs(ph - .5f);
                if (n.op == Op::Saw) return 2 * ph - 1 - blep(ph, dt);
                float width = clamp(b[j], .02f, .98f);
                return (ph < width ? 1.f : -1.f) + blep(ph, dt) - blep(fract(ph - width), dt);
            });
            break;
        }
        case Op::Decay:
        case Op::Rise:
            calc([&](int j) {
                float e = std::exp(-std::min(80.f, age[j] / std::max(a[j], .0001f)));
                return n.op == Op::Decay ? e : 1 - e;
            });
            break;
        case Op::Lowpass:
        case Op::Highpass:
        case Op::Bandpass:
        case Op::Notch: {
            auto& s = v->state[n.state];
            calc([&](int j) {
                float g = std::tan(pi * clamp(b[j] * step, 8 * step, .465f));
                float k = 2.f - 1.88f * unit(c[j]);
                float bp = (s.x + g * (a[j] - s.y)) / (1 + g * (g + k));
                float lp = s.y + g * bp;
                s.x = bounded(2 * bp - s.x);
                s.y = bounded(2 * lp - s.y);
                if (n.op == Op::Lowpass) return lp;
                if (n.op == Op::Highpass) return a[j] - lp - k * bp;
                if (n.op == Op::Bandpass) return bp;
                return a[j] - k * bp;
            });
            break;
        }
        case Op::Slew: {
            auto& s = v->state[n.state];
            calc([&](int j) { return s.x = mix(s.x, a[j], step / (step + std::max(0.f, b[j]))); });
            break;
        }
        case Op::Hold: {
            auto& s = v->state[n.state];
            calc([&](int j) {
                if (age[j] == 0 || s.y >= 1) {
                    s.y = fract(s.y);
                    s.x = a[j];
                }
                s.y += unit(b[j] * step);
                return s.x;
            });
            break;
        }
        case Op::Contour:
            calc([&](int j) { return program->spectral[int(b[j])]->level(a[j]); });
            break;
        case Op::SampleAt: {
            const int slot = int(b[0]);
            calc([&](int j) { return program->spectral[slot % 4]->sample(a[j], slot / 4 - 1); });
            break;
        }
        case Op::Lookup: {
            auto& table = program->curves[int(b[0])];
            calc([&](int j) {
                float pos = unit(a[j]) * (table.size() - 1);
                auto i = std::min(size_t(pos), table.size() - 2);
                return mix(table[i], table[i + 1], pos - i);
            });
            break;
        }
        case Op::Latch: {
            auto& s = v->state[n.state];
            calc([&](int j) {
                if (!s.z || b[j] < s.y) s.x = a[j];
                s.z = 1;
                s.y = b[j];
                return s.x;
            });
            break;
        }
        case Op::Integrator: {
            auto& s = v->state[n.state];
            calc([&](int j) {
                if (!s.z || b[j] < s.z - 1) s.x = s.y = 0;
                s.z = unit(b[j]) + 1;
                float value = s.x;
                float change = a[j] * step - s.y;
                float next = bounded(s.x + change);
                s.y = (next - s.x) - change;
                s.x = next;
                return value;
            });
            break;
        }
        case Op::Strength: {
            const auto& model = *program->spectral[int(c[0])]->bank;
            calc([&](int j) { return model.amplitude(a[j], b[j]); });
            break;
        }
        case Op::TimedModes:
        case Op::Resonances: {
            auto& view = program->banks[n.bankOutput];
            int which = int(c[0]);
            if (n.leader) {
                auto& h = program->histories[(v - voices.data()) * program->bankCount + n.bankOutput];
                modalFrames<N>(h, view, *v, [&](ModeOutput& bank, int j, uint64_t clock, double phi) {
                    double hz = clamp(a[j], 0.f, rate * .49f);
                    const auto& material = program->materials[which / 8];
                    double position = n.op == Op::TimedModes ? values[n.d].sample[j] : double(clock) / rate;
                    material.synthesize(bank, modeBlock, rate, v->note, position, phi, hz, unit(b[j]),
                                        v->random);
                    return hz / rate;
                });
            }
            calc([&](int j) { return view.data->signal[which % 8][j + view.offset]; });
            break;
        }
        case Op::Spectrum: {
            auto& source = *program->spectral[int(b[0]) / (2 * parts)];
            auto& view = program->banks[n.bankOutput];
            const int part = int(b[0]) % (2 * parts);
            if (n.leader) {
                auto& h = program->histories[(v - voices.data()) * program->bankCount + n.bankOutput];
                modalFrames<N>(h, view, *v, [&](ModeOutput& bank, int j, uint64_t clock, double phi) {
                    double ratio = clamp(a[j] / source.anchor, 0.f, 256.f);
                    if (std::abs(ratio - 1) < 1.e-6) ratio = 1.;
                    source.bank->synthesize(bank, modeBlock, rate, clock, v->releaseFrame, phi, ratio - 1);
                    return (ratio - 1) / rate;
                });
            }
            calc([&](int j) {
                int i = j + view.offset;
                float sustain = unit(c[j]) * view.data->crossfade[i];
                return mix(view.data->signal[part][i], view.data->sustain[part][i], sustain);
            });
            break;
        }
        case Op::Sample: {
            auto& s = v->state[n.state];
            const int slot = int(b[0]);
            const auto& sample = *program->spectral[slot % 4];
            calc([&](int j) {
                if (!s.z) {
                    s.x = unit(c[j]);
                    s.z = 1;
                }
                float x = sample.sample(s.x, slot / 4 - 1);
                float increment =
                    (a[j] / sample.root) * sample.pcmRate * step / (sample.pcm.size() / sample.channels) -
                    s.y;
                float next = s.x + increment;
                s.y = (next - s.x) - increment;
                s.x = next;
                return x;
            });
            break;
        }
        }
    }
}

Pair Engine::stereo(Pair input, const Effect& fx, int frame) noexcept {
    bus.last = input;
    age[0] = float(bus.age);
    frequency[0] = 0;
    evaluate<1>(program->post.data(), program->postCount, &bus, frame);
    bus.age += step;
    return {values[fx.a].sample[(fx.perFrame & 1) ? frame : 0],
            values[fx.b].sample[(fx.perFrame & 2) ? frame : 0]};
}

Pair Engine::envelope(Voice& v, int frame, Pair& direct) noexcept {
    const auto& out = program->out;
    if (v.pendingRelease && v.age >= clamp(values[program->minimum].sample[frame], 0.f, 8.f)) release(v);
    float a = clamp(values[out[2]].sample[frame], program->matched ? step : .0005f, 15.f);
    float d = clamp(values[out[3]].sample[frame], .001f, 20.f);
    float s = unit(values[out[4]].sample[frame]);
    float r = clamp(values[out[5]].sample[frame], .003f, 20.f);
    switch (v.stage) {
    case Voice::Attack:
        v.level += step / a;
        if (v.level >= 1) {
            v.level = 1;
            v.stage = Voice::Decay;
        }
        break;
    case Voice::Decay:
    case Voice::Sustain:
        v.level += (s - v.level) * std::min(1.f, 5.f * step / d);
        if (std::abs(s - v.level) < 1.e-5f) v.stage = Voice::Sustain;
        if (s == 0 && v.level < 1.e-6f) v.stage = Voice::Off;
        break;
    case Voice::Release: {
        v.releaseTime += step / r;
        float remain = 1 - unit(v.releaseTime);
        v.level = v.releaseStart * remain * remain * remain;
        if (remain <= 0 || v.level < 1.e-7f) v.stage = Voice::Off;
        break;
    }
    default:
        return {};
    }
    ++v.frames;
    v.age += step;
    float gain = clamp(values[out[6]].sample[frame], 0.f, 4.f) * v.level *
                 mix(1, program->matched ? std::min(v.velocity * 1.27f, 1.f) : v.velocity,
                     unit(values[program->performance[2]].sample[frame])) *
                 v.volume;
    v.last =
        Pair{clamp(values[out[0]].sample[frame], -4.f, 4.f), clamp(values[out[1]].sample[frame], -4.f, 4.f)} *
        gain;
    v.last.l *= unit(2 - 2 * v.pan);
    v.last.r *= unit(2 * v.pan);
    if (program->hasDirect) {
        direct.l += clamp(values[program->direct[0]].sample[frame], -4.f, 4.f) * gain * unit(2 - 2 * v.pan);
        direct.r += clamp(values[program->direct[1]].sample[frame], -4.f, 4.f) * gain * unit(2 * v.pan);
    }
    return v.last;
}

template <int N> void Engine::render(const Values* target, Pair* out) noexcept {
    if (!program || !values || !nodeMemory) {
        std::fill_n(out, N, Pair{});
        return;
    }
    Pair direct[N]{};
    bool changed = program->clocked || previousTempo != tempo;
    previousTempo = tempo;
    for (int j = 0; j < N; ++j) {
        for (int i = 0; i < NumParams; ++i) {
            float old = current[i];
            float dest = target[j][i];
            if (i < kMacros && (program->switchMask & (1u << i)))
                current[i] = dest >= .5f;
            else if (old != dest)
                current[i] = std::abs(dest - old) < 1.e-5f ? dest : mix(old, dest, smoothing);
            changed |= old != current[i];
        }
        controls[j] = current;
        out[j] = retiring;
        retiring = retiring * stealFade;
        if (std::abs(retiring.l) + std::abs(retiring.r) < 1.e-8f) retiring = {};
    }
    if (changed || reusable < N) {
        evaluate<N>(program->global.data(), program->globalCount, nullptr);
        for (int j = 0; j < N; ++j)
            bendFactors[j] = std::exp2((controls[j][Bend] - .5f) *
                                       clamp(values[program->performance[1]].sample[j], 0.f, 96.f) / 6);
        reusable = changed ? 0 : N;
    }
    int sounding = 0;
    for (int voice = 0; voice < program->voiceCount; ++voice) {
        Voice& v = voices[voice];
        if (v.stage == Voice::Off) continue;
        ++sounding;
        double t = v.age;
        for (int j = 0; j < N; ++j) {
            if (v.hz != v.destination) {
                float glide = clamp(values[program->performance[0]].sample[j], 0.f, 10.f);
                v.glideElapsed += step;
                if (v.glideElapsed >= glide)
                    v.hz = v.destination;
                else
                    v.hz = v.glideStart * std::pow(v.destination / v.glideStart, v.glideElapsed / glide);
            }
            age[j] = float(t);
            t += step;
            frequency[j] = v.hz * bendFactors[j] * v.tuning;
            if (!program->wheelAssigned && controls[j][Wheel] > 0)
                frequency[j] *= 1 + .016f * controls[j][Wheel] * std::sin(tau * 5.3f * age[j]);
        }
        evaluate<N>(program->local.data(), program->localCount, &v);
        for (int j = 0; j < N && v.stage != Voice::Off; ++j)
            out[j] = out[j] + envelope(v, j, direct[j]);
    }
    for (int j = 0; j < N; ++j) {
        float amplitude = controls[j][Master] * controls[j][Master] * 1.6f * program->trim;
        if (program->matched) {
            const auto& bank = *program->spectral[0]->bank;
            amplitude *= (rate == bank.sampleRate ? bank.nativeGain : bank.convertedGain) / .558f;
        }
        lastOutput = effects.process(out[j] * .62f, (program->hasDirect ? direct[j] : out[j]) * .62f,
                                     *program, j, amplitude, controls[j][Dry], *this);
        if (program->matched && sounding > 1) {
            lastOutput = {limit(lastOutput.l), limit(lastOutput.r)};
        }
        if (fadeLeft > 0) {
            lastOutput = mix(lastOutput, swapTail, fadeLeft / 128.f);
            --fadeLeft;
        }
        out[j] = lastOutput;
    }
    beat += double(N) * tempo / (60. * rate);
}

Pair Engine::tick(const Values& target) noexcept {
    Pair sample;
    process(&target, &sample, 1);
    return sample;
}
void Engine::processInternal(const Values* target, Pair* out, int count) noexcept {
    int i = 0;
    if (program && !program->serialFeedback) {
        for (; i + tileSize <= count; i += tileSize)
            render<tileSize>(target + i, out + i);
    }
    for (; i < count; ++i) {
        pedalChange(target[i][Sustain] >= .5f);
        render<1>(target + i, out + i);
    }
}
void Engine::process(const Values* target, Pair* out, int count) noexcept {
    if (factor == 1) {
        processInternal(target, out, count);
        return;
    }
    std::array<Values, tileSize> expanded;
    Pair chunk[tileSize];
    const auto& coefficients = (factor == 2 ? twice : fourfold).taps;
    while (count > 0) {
        int n = std::min(count, tileSize / factor);
        for (int i = 0; i < n; ++i)
            std::fill_n(expanded.data() + i * factor, factor, target[i]);
        processInternal(expanded.data(), chunk, n * factor);
        for (int i = 0; i < n * factor; ++i) {
            down[head] = chunk[i];
            if (i % factor == 0) {
                Pair sample{};
                for (int tap = 0; tap <= 2 * factor * filterDelay; ++tap)
                    sample = sample + down[(head - tap) & 255] * coefficients[tap];
                *out++ = {clamp(sample.l, -1.f, 1.f), clamp(sample.r, -1.f, 1.f)};
            }
            head = (head + 1) & 255;
        }
        count -= n;
        target += n;
    }
}
} // namespace synth
