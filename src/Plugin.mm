#include "Plugin.hpp"
#include "Bridge.hpp"
#include "public.sdk/source/main/pluginfactory.h"
#include "pluginterfaces/base/ustring.h"
#include "pluginterfaces/base/ibstream.h"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <zlib.h>

namespace synth {
static_assert(std::atomic<float>::is_always_lock_free && std::atomic<uint32_t>::is_always_lock_free);
namespace {
constexpr uint32_t magic = 0x314E5953; // SYN1
constexpr const char* extras[] = {"Output",   "Pitch Bend",    "Mod Wheel", "Sustain",
                                  "Pressure", "All Notes Off", "Dry"};
constexpr NoteExpressionTypeID expressionIDs[] = {kVolumeTypeID, kPanTypeID, kTuningTypeID, kExpressionTypeID,
                                                  kBrightnessTypeID};
constexpr const char* expressionNames[] = {"Volume", "Pan", "Tuning", "Expression", "Brightness"};

void text16(TChar* dst, NSString* value) {
    NSUInteger length = std::min<NSUInteger>(127, value.length);
    [value getCharacters:reinterpret_cast<unichar*>(dst) range:NSMakeRange(0, length)];
    dst[length] = 0;
}
bool readBytes(IBStream* stream, void* dst, int32 bytes) {
    int32 n = 0;
    return stream && stream->read(dst, bytes, &n) == kResultOk && n == bytes;
}
bool writeBytes(IBStream* stream, const void* data, int32 bytes) {
    int32 n = 0;
    return stream && stream->write(const_cast<void*>(data), bytes, &n) == kResultOk && n == bytes;
}
} // namespace

Instrument::Instrument() {
    ui = [NSMutableDictionary dictionary];
    processContextRequirements.needTempo()
        .needProjectTimeMusic()
        .needBarPositionMusic()
        .needTimeSignature()
        .needTransportState()
        .needCycleMusic();
}

tresult PLUGIN_API Instrument::initialize(FUnknown* host) {
    if (SingleComponentEffect::initialize(host) != kResultOk) return kResultFalse;
    addEventInput(STR16("MIDI"), 16);
    addEventOutput(STR16("Keyboard"), 16, kMain, 0);
    addAudioOutput(STR16("Stereo"), SpeakerArr::kStereo);
    for (int i = 0; i < NumParams; ++i) {
        auto* param = new RangeParameter(STR16("Control"), paramID(i), STR16("%"), 0, 100, 0, 0,
                                         ParameterInfo::kCanAutomate);
        param->setPrecision(1);
        parameters.addParameter(param);
    }
    return install(emptyState(), false) ? kResultOk : kResultFalse;
}

tresult PLUGIN_API Instrument::terminate() {
    ready = false;
    closeInterface(this);
    return SingleComponentEffect::terminate();
}

tresult PLUGIN_API Instrument::setBusArrangements(SpeakerArrangement*, int32 nIn, SpeakerArrangement* out,
                                                  int32 nOut) {
    return nIn == 0 && nOut == 1 && out && out[0] == SpeakerArr::kStereo ? kResultTrue : kResultFalse;
}

tresult PLUGIN_API Instrument::canProcessSampleSize(int32 size) {
    return (size == kSample32 || size == kSample64) ? kResultTrue : kResultFalse;
}

tresult PLUGIN_API Instrument::setupProcessing(ProcessSetup& setup) {
    if (!std::isfinite(setup.sampleRate) || setup.sampleRate < 1000 || setup.sampleRate > 1536000 ||
        setup.maxSamplesPerBlock < 0 || canProcessSampleSize(setup.symbolicSampleSize) != kResultTrue)
        return kResultFalse;
    if (SingleComponentEffect::setupProcessing(setup) != kResultOk) return kResultFalse;
    if (outputRate.exchange(setup.sampleRate) != setup.sampleRate) {
        std::lock_guard guard(lock);
        if (patch[@"impulse"]) {
            // Rebuild rate-dependent kernels while the host is stopped.
            auto program = std::make_unique<Program>();
            Values defaults;
            if (!decode(patch, *program, defaults, setup.sampleRate)) return kResultFalse;
            exchange.publish(std::move(*program));
        }
    }
    engine.prepare(setup.sampleRate);
    ready = true;
    return kResultOk;
}

tresult PLUGIN_API Instrument::setActive(TBool state) {
    if (state && !ready) {
        engine.prepare(processSetup.sampleRate);
        ready = true;
    }
    resetRequested.store(true);
    return kResultOk;
}

tresult PLUGIN_API Instrument::setProcessing(TBool) {
    resetRequested.store(true);
    for (auto& m : notes)
        m.store(0);
    active.store(0);
    level.store(0);
    return kResultOk;
}

uint32 PLUGIN_API Instrument::getTailSamples() {
    return uint32(std::max(1000., processSetup.sampleRate) * 30.);
}

Values Instrument::values() const noexcept {
    Values v;
    for (int i = 0; i < NumParams; ++i)
        v[i] = targets[i].load(std::memory_order_relaxed);
    return v;
}

NSDictionary* Instrument::snapshot() {
    std::lock_guard guard(lock);
    return withValues(patch, values());
}

void Instrument::titles(NSDictionary* model, const Values& v) {
    NSArray* controls = model[@"controls"];
    for (int i = 0; i < NumParams; ++i) {
        auto* parameter = getParameterObject(paramID(i));
        if (!parameter) continue;
        auto& info = parameter->getInfo();
        NSString* name;
        float initial = 0;
        info.stepCount = 0;
        info.flags = i == Panic ? ParameterInfo::kIsHidden : ParameterInfo::kCanAutomate;
        if (i < kMacros) {
            NSDictionary* c = i < int(controls.count) ? controls[i] : nil;
            controllers[i] = [c[@"cc"] intValue];
            NSString* label = c ? c[@"name"] : @"Macro";
            name = [NSString stringWithFormat:@"%02d %@", i + 1, label];
            initial = [c[@"default"] floatValue];
            if ([c[@"kind"] isEqual:@"switch"]) info.stepCount = 1;
        } else {
            name = @(extras[i - kMacros]);
            if (i == Bend) initial = .5f;
            if (i == Master) initial = .75f;
            if (i == Sustain || i == Panic || i == Dry) info.stepCount = 1;
        }
        text16(info.title, name);
        text16(info.shortTitle, name);
        info.defaultNormalizedValue = initial;
        parameter->setNormalized(v[i]);
    }
}

bool Instrument::install(NSDictionary* state, bool notify) {
    auto program = std::make_unique<Program>();
    Values v;
    NSDictionary* safe = decode(state, *program, v, outputRate.load());
    if (!safe) return false;
    uint32 delay = program->oversampling > 1 ? filterDelay : 0;
    bool latencyChanged = false;
    {
        std::lock_guard guard(lock);
        latencyChanged = latency.exchange(delay) != delay;
        patch = safe;
        for (int i = 0; i < NumParams; ++i)
            targets[i].store(v[i], std::memory_order_relaxed);
        exchange.publish(std::move(*program));
        revision.fetch_add(1, std::memory_order_release);
    }
    titles(safe, v);
    if (notify && componentHandler) {
        componentHandler->restartComponent(kParamTitlesChanged | kParamValuesChanged |
                                           kMidiCCAssignmentChanged | (latencyChanged ? kLatencyChanged : 0));
        setDirty(true);
    }
    return true;
}

bool Instrument::setArt(NSString* image, uint64_t expected) {
    if (!validArtwork(image)) return false;
    {
        std::lock_guard guard(lock);
        if (revision.load() != expected) return false;
        NSMutableDictionary* item = patch.mutableCopy;
        item[@"art"] = image;
        patch = item.copy;
    }
    setDirty(true);
    return true;
}

tresult PLUGIN_API Instrument::getState(IBStream* stream) {
    @autoreleasepool {
        NSData* data = encodeJSON(snapshot());
        if (!data || data.length > maxBytes) return kResultFalse;
        auto size = uint32_t(data.length);
        uint32_t header[] = {magic, size, uint32_t(crc32(0, static_cast<const Bytef*>(data.bytes), size))};
        return writeBytes(stream, header, sizeof(header)) && writeBytes(stream, data.bytes, int32(size))
                   ? kResultOk
                   : kResultFalse;
    }
}

tresult PLUGIN_API Instrument::setState(IBStream* stream) {
    @autoreleasepool {
        uint32_t header[3]{};
        if (!readBytes(stream, header, sizeof(header)) || header[0] != magic || !header[1] ||
            header[1] > maxBytes)
            return kResultFalse;
        NSMutableData* data = [NSMutableData dataWithLength:header[1]];
        if (!readBytes(stream, data.mutableBytes, int32(header[1])) ||
            crc32(0, static_cast<const Bytef*>(data.bytes), header[1]) != header[2])
            return kResultFalse;
        return install(parseJSON(data), false) ? kResultOk : kResultFalse;
    }
}

tresult PLUGIN_API Instrument::setComponentState(IBStream* stream) {
    // A combined component has already applied the processor state.
    return stream ? kResultOk : kInvalidArgument;
}

ParamValue PLUGIN_API Instrument::getParamNormalized(ParamID tag) {
    return validID(tag) ? targets[tag - firstID].load(std::memory_order_relaxed) : 0;
}

tresult PLUGIN_API Instrument::setParamNormalized(ParamID tag, ParamValue value) {
    if (!validID(tag) || !std::isfinite(value)) return kInvalidArgument;
    auto* param = getParameterObject(tag);
    if (!param) return kInvalidArgument;
    float normalized = float(std::clamp(value, 0., 1.));
    if (param->getInfo().stepCount == 1) normalized = normalized >= .5f;
    targets[tag - firstID].store(normalized, std::memory_order_relaxed);
    return SingleComponentEffect::setParamNormalized(tag, normalized);
}

void Instrument::gesture(int slot, float value) {
    auto tag = paramID(slot);
    if (setParamNormalized(tag, value) == kResultOk) performEdit(tag, getParamNormalized(tag));
}

tresult PLUGIN_API Instrument::getMidiControllerAssignment(int32 bus, int16 channel, CtrlNumber cc,
                                                           ParamID& result) {
    if (bus || channel < 0 || channel >= 16) return kResultFalse;
    switch (cc) {
    case kCtrlModWheel:
        result = paramID(Wheel);
        break;
    case kCtrlVolume:
        result = paramID(Master);
        break;
    case kPitchBend:
        result = paramID(Bend);
        break;
    case kCtrlSustainOnOff:
        result = paramID(Sustain);
        break;
    case kAfterTouch:
        result = paramID(Pressure);
        break;
    case kCtrlAllNotesOff:
    case kCtrlAllSoundsOff:
        result = paramID(Panic);
        break;
    default:
        if (cc > 0)
            for (int i = 0; i < kMacros; ++i)
                if (controllers[i] == cc) {
                    result = paramID(i);
                    return kResultTrue;
                }
        return kResultFalse;
    }
    return kResultTrue;
}

int32 PLUGIN_API Instrument::getNoteExpressionCount(int32 bus, int16 channel) {
    return !bus && channel >= 0 && channel < 16 ? int32(std::size(expressionIDs)) : 0;
}

tresult PLUGIN_API Instrument::getNoteExpressionInfo(int32 bus, int16 channel, int32 index,
                                                     NoteExpressionTypeInfo& info) {
    if (index < 0 || index >= getNoteExpressionCount(bus, channel)) return kResultFalse;
    info = {};
    info.typeId = expressionIDs[index];
    info.unitId = kRootUnitId;
    UString(info.title, 128).fromAscii(expressionNames[index]);
    UString(info.shortTitle, 128).fromAscii(expressionNames[index]);
    bool bipolar = info.typeId == kPanTypeID || info.typeId == kTuningTypeID;
    info.valueDesc = {bipolar ? .5 : (info.typeId == kVolumeTypeID ? .25 : 0), 0, 1, 0};
    info.flags = bipolar ? NoteExpressionTypeInfo::kIsBipolar : 0;
    return kResultTrue;
}

tresult PLUGIN_API Instrument::getNoteExpressionStringByValue(int32 bus, int16 channel,
                                                              NoteExpressionTypeID type,
                                                              NoteExpressionValue n, String128 str) {
    if (!str || !getNoteExpressionCount(bus, channel) || type == 3 || type > 5) return kResultFalse;
    return UString(str, 128).printFloat(n, 6) ? kResultTrue : kResultFalse;
}

tresult PLUGIN_API Instrument::getNoteExpressionValueByString(int32 bus, int16 channel,
                                                              NoteExpressionTypeID type, const TChar* str,
                                                              NoteExpressionValue& n) {
    if (!str || !getNoteExpressionCount(bus, channel) || type == 3 || type > 5) return kResultFalse;
    return UString(const_cast<TChar*>(str), 128).scanFloat(n) && n >= 0 && n <= 1 ? kResultTrue
                                                                                  : kResultFalse;
}

void Instrument::key(int pitch, float velocity) noexcept {
    if (pitch < 0 || pitch > 127 || !std::isfinite(velocity)) return;
    uint32_t w = keyIn.load(std::memory_order_relaxed);
    if (w - keyOut.load(std::memory_order_acquire) >= keyboard.size()) {
        panic();
        return;
    }
    keyboard[w % keyboard.size()] = {pitch, velocity};
    keyIn.store(w + 1, std::memory_order_release);
}

void Instrument::drain(IEventList* list) noexcept {
    uint32_t r = keyOut.load(std::memory_order_relaxed);
    uint32_t w = keyIn.load(std::memory_order_acquire);
    while (r != w) {
        const auto& k = keyboard[r++ % keyboard.size()];
        Event e{};
        e.flags = Event::kIsLive;
        int id = 0x50000000 + k.pitch;
        if (k.velocity > 0) {
            e.type = Event::kNoteOnEvent;
            e.noteOn = {0, int16(k.pitch), 0, k.velocity, 0, id};
        } else {
            e.type = Event::kNoteOffEvent;
            e.noteOff = {0, int16(k.pitch), 0, id, 0};
        }
        handle(e);
        if (list) list->addEvent(e);
    }
    keyOut.store(r, std::memory_order_release);
    if (emergency.exchange(false)) engine.allNotesOff(true);
}

void Instrument::handle(const Event& e) noexcept {
    if (e.busIndex != 0) return;
    if (e.type == Event::kNoteOnEvent) {
        auto& n = e.noteOn;
        engine.noteOn(n.channel, n.pitch, n.velocity, n.noteId, n.tuning);
    } else if (e.type == Event::kNoteOffEvent) {
        auto& n = e.noteOff;
        engine.noteOff(n.channel, n.pitch, n.noteId, n.velocity);
    } else if (e.type == Event::kPolyPressureEvent) {
        auto& n = e.polyPressure;
        engine.polyPressure(n.channel, n.pitch, n.noteId, n.pressure);
    } else if (e.type == Event::kNoteExpressionValueEvent) {
        auto& n = e.noteExpressionValue;
        engine.expression(n.noteId, int(n.typeId), float(n.value));
    }
}

bool Instrument::playing(int pitch) const noexcept {
    return pitch >= 0 && pitch <= 127 && (notes[pitch / 32].load() & (1u << (pitch % 32)));
}

void Instrument::scope(float* buffer, int size) const noexcept {
    uint32_t end = waveHead.load(std::memory_order_acquire);
    for (int i = 0; i < size; ++i)
        buffer[i] = waveform[(end - size + i) % scopeSize].load(std::memory_order_relaxed);
}

namespace {
// VST 3 queues interpolate from the last delivered value at sample -1.
struct Lane {
    IParamValueQueue* queue = nullptr;
    int slot{}, index{}, count{}, start = -1, next = -1;
    float from{}, end{}, slope{};
    bool discrete{};
    void advance() noexcept {
        while (index < count) {
            ParamValue value = 0;
            int32 t = 0;
            if (queue->getPoint(index++, t, value) != kResultOk || !std::isfinite(value)) continue;
            next = std::max(0, t);
            end = float(std::clamp(value, 0., 1.));
            if (discrete) end = end >= .5f;
            slope = discrete ? 0 : (end - from) / std::max(1., double(next) - start);
            return;
        }
        next = -1;
    }
    float at(int frame) noexcept {
        while (next >= 0 && frame >= next) {
            from = end;
            start = next;
            advance();
        }
        return next < 0 ? from : from + slope * (frame - start);
    }
};
} // namespace

void Instrument::readTransport(const ProcessContext* c) noexcept {
    if (!c) return;
    auto flags = c->state;
    if ((flags & ProcessContext::kTempoValid) && std::isfinite(c->tempo) && c->tempo >= 10 && c->tempo <= 999)
        lastBpm.store(c->tempo, std::memory_order_relaxed);
    else
        flags &= ~ProcessContext::kTempoValid;
    auto valid = [](double x) { return std::isfinite(x) && std::abs(x) < 1.e9; };
    if ((flags & ProcessContext::kProjectTimeMusicValid) && valid(c->projectTimeMusic))
        lastBeat.store(c->projectTimeMusic, std::memory_order_relaxed);
    else
        flags &= ~ProcessContext::kProjectTimeMusicValid;
    if ((flags & ProcessContext::kBarPositionValid) && valid(c->barPositionMusic))
        lastBar.store(c->barPositionMusic, std::memory_order_relaxed);
    else
        flags &= ~ProcessContext::kBarPositionValid;
    if ((flags & ProcessContext::kTimeSigValid) && c->timeSigNumerator > 0 && c->timeSigNumerator <= 64 &&
        c->timeSigDenominator > 0 && c->timeSigDenominator <= 64) {
        numerator.store(c->timeSigNumerator, std::memory_order_relaxed);
        denominator.store(c->timeSigDenominator, std::memory_order_relaxed);
    } else
        flags &= ~ProcessContext::kTimeSigValid;
    if ((flags & ProcessContext::kCycleValid) && valid(c->cycleStartMusic) && valid(c->cycleEndMusic) &&
        c->cycleEndMusic > c->cycleStartMusic) {
        cycleStart.store(c->cycleStartMusic, std::memory_order_relaxed);
        cycleEnd.store(c->cycleEndMusic, std::memory_order_relaxed);
    } else
        flags &= ~ProcessContext::kCycleValid;
    double beats =
        4. * numerator.load(std::memory_order_relaxed) / denominator.load(std::memory_order_relaxed);
    engine.transport(lastBpm.load(std::memory_order_relaxed),
                     flags & ProcessContext::kProjectTimeMusicValid ? c->projectTimeMusic : NAN,
                     flags & ProcessContext::kBarPositionValid ? c->barPositionMusic : NAN, beats,
                     flags & ProcessContext::kPlaying);
    clockFlags.store(flags, std::memory_order_release);
}

NSDictionary* Instrument::transportInfo() const {
    auto flags = clockFlags.load(std::memory_order_acquire);
    NSMutableDictionary* result = [NSMutableDictionary dictionary];
    if (lastBpm.load() > 0) result[@"bpm"] = @(lastBpm.load());
    if (flags & ProcessContext::kTimeSigValid) {
        result[@"numerator"] = @(numerator.load());
        result[@"denominator"] = @(denominator.load());
    }
    if (flags & ProcessContext::kProjectTimeMusicValid) result[@"quarterNotes"] = @(lastBeat.load());
    if (flags & ProcessContext::kBarPositionValid) result[@"barStart"] = @(lastBar.load());
    if (flags & ProcessContext::kCycleValid && flags & ProcessContext::kCycleActive)
        result[@"loop"] = @[ @(cycleStart.load()), @(cycleEnd.load()) ];
    result[@"playing"] = @((flags & ProcessContext::kPlaying) != 0);
    return result.copy;
}

tresult PLUGIN_API Instrument::process(ProcessData& d) {
    if (d.numSamples < 0 || canProcessSampleSize(d.symbolicSampleSize) != kResultTrue)
        return kInvalidArgument;
    if (!ready && d.numSamples) return kResultFalse;
    const auto* incoming = exchange.consume();
    auto v = values();
    const auto initial = v;
    if (incoming) {
        engine.load(incoming, v);
        activeSwitches = incoming->switchMask;
    }
    if (resetRequested.exchange(false)) engine.reset(v);
    readTransport(d.processContext);

    Lane lanes[NumParams];
    int laneCount = 0;
    if (auto* params = d.inputParameterChanges) {
        int count = std::min(params->getParameterCount(), int32(NumParams));
        for (int i = 0; i < count; ++i) {
            auto* queue = params->getParameterData(i);
            if (!queue || !validID(queue->getParameterId()) || queue->getPointCount() < 1) continue;
            int slot = int(queue->getParameterId() - firstID);
            auto& lane = lanes[laneCount++];
            lane.queue = queue;
            lane.count = queue->getPointCount();
            lane.from = v[slot];
            lane.slot = slot;
            lane.discrete = slot == Sustain || slot == Panic || slot == Dry ||
                            (slot < kMacros && (activeSwitches & (1u << slot)));
            lane.advance();
        }
    }

    auto* outputs = d.numOutputs > 0 ? d.outputs : nullptr;
    bool stereo = outputs && outputs[0].numChannels >= 2;
    auto** f32 = stereo && d.symbolicSampleSize == kSample32 ? outputs[0].channelBuffers32 : nullptr;
    auto** f64 = stereo && d.symbolicSampleSize == kSample64 ? outputs[0].channelBuffers64 : nullptr;
    uint64 silent = 3;
    float peak = 0;
    uint32_t head = waveHead.load(std::memory_order_relaxed);
    int eventIndex = 0, nEvents = d.inputEvents ? d.inputEvents->getEventCount() : 0;
    Event event{};
    auto popEvent = [&]() {
        while (eventIndex < nEvents)
            if (d.inputEvents->getEvent(eventIndex++, event) == kResultOk) return true;
        return false;
    };
    bool hasEvent = popEvent();
    if (d.numSamples) drain(d.outputEvents);
    int frames = std::max(d.numSamples, 1);
    bool discreteLane = false;
    for (int i = 0; i < laneCount; ++i)
        discreteLane |= lanes[i].slot == Panic || lanes[i].slot == Sustain;
    int frame = 0;
    while (frame < frames) {
        auto advanceParameters = [&](int offset) {
            for (int j = 0; j < laneCount; ++j) {
                auto& lane = lanes[j];
                if (lane.slot == Panic && lane.next >= 0 && offset >= lane.next) engine.allNotesOff(true);
                v[lane.slot] = lane.at(offset);
            }
        };
        advanceParameters(d.numSamples ? frame : INT32_MAX);
        engine.pedalChange(v[Sustain] >= .5f);
        while (hasEvent && event.sampleOffset <= frame) {
            handle(event);
            hasEvent = popEvent();
        }
        if (!d.numSamples) break;
        int count = std::min(tileSize, frames - frame);
        if (hasEvent) count = std::min(count, event.sampleOffset - frame);
        if (discreteLane) count = 1;
        Values targetsForBlock[tileSize];
        Pair samples[tileSize];
        targetsForBlock[0] = v;
        for (int j = 1; j < count; ++j) {
            advanceParameters(frame + j);
            targetsForBlock[j] = v;
        }
        engine.process(targetsForBlock, samples, count);
        for (int k = 0; k < count; ++k, ++frame) {
            Pair sample = samples[k];
            if (f32) {
                if (f32[0]) f32[0][frame] = sample.l;
                if (f32[1]) f32[1][frame] = sample.r;
            }
            if (f64) {
                if (f64[0]) f64[0][frame] = sample.l;
                if (f64[1]) f64[1][frame] = sample.r;
            }
            if (sample.l != 0) silent &= ~uint64(1);
            if (sample.r != 0) silent &= ~uint64(2);
            peak = std::max(peak, std::max(std::abs(sample.l), std::abs(sample.r)));
            waveform[head++ % scopeSize].store((sample.l + sample.r) * .5f, std::memory_order_relaxed);
        }
    }
    if (outputs) outputs[0].silenceFlags = silent;
    waveHead.store(head, std::memory_order_release);
    for (int i = 0; i < laneCount; ++i) {
        int slot = lanes[i].slot;
        float expected = initial[slot];
        targets[slot].compare_exchange_strong(expected, v[slot], std::memory_order_relaxed);
    }
    std::array<uint32_t, 4> held;
    active.store(engine.activeNotes(held), std::memory_order_relaxed);
    for (int i = 0; i < 4; ++i)
        notes[i].store(held[i], std::memory_order_relaxed);
    level.store(
        std::max(peak, level.load() * std::exp(-d.numSamples / float(processSetup.sampleRate * .12f))),
        std::memory_order_relaxed);
    return kResultOk;
}
} // namespace synth

BEGIN_FACTORY("SYNTHALL", "", "", Steinberg::PFactoryInfo::kNoFlags)
DEF_CLASS2(INLINE_UID(0x61D6EC97, 0xF6B44A1A, 0x88E9F278, 0x2D42C534), Steinberg::PClassInfo::kManyInstances,
           kVstAudioEffectClass, "SYNTHALL", 0, "Instrument|Synth", SYNTHALL_VERSION, kVstVersionString,
           synth::Instrument::create)
END_FACTORY
