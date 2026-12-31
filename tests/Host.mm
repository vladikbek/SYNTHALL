// A small external VST 3 host. Uses only the public SDK interfaces for audio,
// automation, state and UI, just like a workstation.
#import <Cocoa/Cocoa.h>
#include "public.sdk/source/vst/hosting/module.h"
#include "public.sdk/source/vst/hosting/hostclasses.h"
#include "public.sdk/source/vst/hosting/parameterchanges.h"
#include "public.sdk/source/vst/hosting/eventlist.h"
#include "public.sdk/source/common/memorystream.h"
#include "pluginterfaces/vst/ivstaudioprocessor.h"
#include "pluginterfaces/vst/ivsteditcontroller.h"
#include "pluginterfaces/vst/ivstplugview.h"
#include "pluginterfaces/vst/ivstmidicontrollers.h"
#include "pluginterfaces/vst/ivstprocesscontext.h"
#include "pluginterfaces/gui/iplugview.h"
#include "pluginterfaces/base/ustring.h"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstring>
#include <numeric>
#include <string>
#include <vector>
#include <zlib.h>
#include "Fixtures.hpp"

using namespace Steinberg;
using namespace Steinberg::Vst;
@interface ReferenceDrag : NSObject
@property (strong) NSPasteboard* draggingPasteboard;
@end
@implementation ReferenceDrag
@end

namespace {
#define CHECK(expr)                                                                                          \
    do {                                                                                                     \
        if (!(expr)) {                                                                                       \
            fprintf(stderr, "Failed on line %d: %s\n", __LINE__, #expr);                                     \
            std::exit(1);                                                                                    \
        }                                                                                                    \
    } while (0)
#define OK(expr) CHECK((expr) == kResultOk)
constexpr int rate = 48000, block = 128;
constexpr ParamID first = 1000, master = 1032, bend = 1033, wheel = 1034, pedal = 1035, pressure = 1036,
                  dry = 1038;
using Audio = std::vector<float>;

double rms(const Audio& data) {
    double sum = 0;
    for (float s : data) {
        CHECK(std::isfinite(s) && std::abs(s) <= .981);
        sum += double(s) * s;
    }
    return std::sqrt(sum / data.size());
}
double diff(const Audio& a, const Audio& b) {
    CHECK(a.size() == b.size());
    double sum = 0;
    for (size_t i = 0; i < a.size(); ++i)
        sum += std::pow(a[i] - b[i], 2);
    return std::sqrt(sum / a.size());
}

class Monitor final : public IComponentHandler {
  public:
    int begin{}, edits{}, end{}, restarts{};
    ParamID last{};
    tresult PLUGIN_API queryInterface(const TUID id, void** result) override {
        if (!std::memcmp(id, IComponentHandler::iid, 16) || !std::memcmp(id, FUnknown::iid, 16)) {
            *result = static_cast<IComponentHandler*>(this);
            return kResultOk;
        }
        *result = nullptr;
        return kNoInterface;
    }
    uint32 PLUGIN_API addRef() override { return 1; }
    uint32 PLUGIN_API release() override { return 1; }
    tresult PLUGIN_API beginEdit(ParamID id) override {
        ++begin;
        last = id;
        return kResultOk;
    }
    tresult PLUGIN_API performEdit(ParamID id, ParamValue value) override {
        CHECK(id == last && value >= 0 && value <= 1);
        ++edits;
        return kResultOk;
    }
    tresult PLUGIN_API endEdit(ParamID id) override {
        CHECK(last == id);
        ++end;
        return kResultOk;
    }
    tresult PLUGIN_API restartComponent(int32 flags) override {
        restarts |= flags;
        return kResultOk;
    }
};

// Exercise the Live window policy without starting a DAW or opening a project.
struct WindowTestHost final : HostApplication {
    tresult PLUGIN_API getName(String128 name) override {
        constexpr char16 label[] = u"Ableton Live";
        std::copy(std::begin(label), std::end(label), name);
        return kResultOk;
    }
};
struct Host {
    VST3::Hosting::Module::Ptr module;
    IPtr<HostApplication> app;
    IPtr<IComponent> component;
    FUnknownPtr<IAudioProcessor> audio;
    FUnknownPtr<IEditController> editor;
    Monitor monitor;
    double hz;
    explicit Host(const char* path, double sr = rate, int type = kSample32, bool windowTest = false)
        : app(owned(windowTest ? static_cast<HostApplication*>(new WindowTestHost) : new HostApplication)),
          hz(sr) {
        std::string error;
        module = VST3::Hosting::Module::create(path, error);
        if (!module) fprintf(stderr, "%s\n", error.c_str());
        CHECK(module);
        auto& factory = module->getFactory();
        auto classes = factory.classInfos();
        CHECK(classes.size() == 1 && classes[0].name() == "SYNTHALL");
        component = factory.createInstance<IComponent>(classes.front().ID());
        CHECK(component);
        OK(component->initialize(app));
        audio = component.get();
        editor = component.get();
        CHECK(audio && editor);
        OK(editor->setComponentHandler(&monitor));
        SpeakerArrangement stereo = SpeakerArr::kStereo;
        OK(audio->setBusArrangements(nullptr, 0, &stereo, 1));
        OK(component->activateBus(kAudio, kOutput, 0, true));
        OK(component->activateBus(kEvent, kInput, 0, true));
        OK(component->activateBus(kEvent, kOutput, 0, true));
        ProcessSetup setup{kRealtime, type, 1024, hz};
        OK(audio->setupProcessing(setup));
        OK(component->setActive(true));
        OK(audio->setProcessing(true));
        CHECK(audio->getLatencySamples() == 0);
    }
    ~Host() {
        audio->setProcessing(false);
        component->setActive(false);
        editor->setComponentHandler(nullptr);
        component->terminate();
    }

    NSData* state() {
        MemoryStream stream;
        OK(component->getState(&stream));
        return [NSData dataWithBytes:stream.getData() length:stream.getSize()];
    }
    bool restore(NSData* data) {
        MemoryStream source(const_cast<void*>(data.bytes), data.length);
        return component->setState(&source) == kResultOk;
    }
    NSDictionary* patch() {
        auto* s = state();
        CHECK(s.length > 12);
        return [NSJSONSerialization JSONObjectWithData:[s subdataWithRange:NSMakeRange(12, s.length - 12)]
                                               options:0
                                                 error:nil];
    }
    void json(NSDictionary* patch) {
        auto* data = [NSJSONSerialization dataWithJSONObject:patch options:0 error:nil];
        CHECK(data && data.length <= 40 * 1024 * 1024);
        uint32_t header[] = {
            0x314E5953, uint32_t(data.length),
            uint32_t(crc32(0, static_cast<const Bytef*>(data.bytes), uint32_t(data.length)))};
        NSMutableData* s = [NSMutableData dataWithBytes:header length:sizeof(header)];
        [s appendData:data];
        CHECK(restore(s));
    }
    void open(NSString* path) {
        NSData* data = [NSData dataWithContentsOfFile:path];
        CHECK(data);
        if ([path.pathExtension isEqual:@"bin"]) {
            CHECK(restore(data));
            return;
        }
        NSDictionary* obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        json(obj[@"patch"] ? obj[@"patch"] : obj);
    }
    void reset() {
        OK(audio->setProcessing(false));
        OK(audio->setProcessing(true));
    }
    static void note(EventList& events, int pitch, int offset, bool on, float velocity = .86f, int id = 1) {
        Event e{};
        e.sampleOffset = offset;
        e.type = on ? Event::kNoteOnEvent : Event::kNoteOffEvent;
        if (on)
            e.noteOn = {0, int16(pitch), 0, velocity, 0, id};
        else
            e.noteOff = {0, int16(pitch), .52f, id, 0};
        OK(events.addEvent(e));
    }
    static void control(ParameterChanges& pc, ParamID id, int offset, ParamValue value) {
        int32 index;
        auto* q = pc.addParameterData(id, index);
        CHECK(q);
        OK(q->addPoint(offset, value, index));
    }
    template <class T>
    void run(int n, T* left, T* right, EventList& midi, ParameterChanges& params, EventList* out = nullptr,
             const ProcessContext* position = nullptr) {
        T* channels[] = {left, right};
        AudioBusBuffers output;
        output.numChannels = 2;
        if constexpr (sizeof(T) == 4)
            output.channelBuffers32 = (float**)channels;
        else
            output.channelBuffers64 = (double**)channels;
        ProcessContext context{};
        context.sampleRate = hz;
        context.tempo = 123;
        context.state = ProcessContext::kTempoValid | ProcessContext::kPlaying;
        ProcessData data;
        data.numSamples = n;
        data.numOutputs = 1;
        data.outputs = &output;
        data.symbolicSampleSize = sizeof(T) == 4 ? kSample32 : kSample64;
        data.inputParameterChanges = &params;
        data.inputEvents = &midi;
        data.outputEvents = out;
        if (position) context = *position;
        data.processContext = &context;
        OK(audio->process(data));
    }
    Audio play(int pitch = 57, float velocity = .86f, int frames = rate, int voices = 1, int buffer = block,
               ParamID automate = 0, float target = 1.f, bool useDouble = false, int noteLength = -1,
               float tuning = 0) {
        reset();
        Audio y(frames * 2);
        EventList events(384);
        ParameterChanges params(48);
        for (int pos = 0; pos < frames; pos += buffer) {
            int n = std::min(frames - pos, buffer);
            events.clear();
            params.clearQueue();
            int release = noteLength > 0 ? noteLength : frames / 2;
            if (pos <= 13 && pos + n > 13) {
                for (int v = 0; v < voices; ++v) {
                    note(events, (pitch + v) % 128, 13 - pos, true, velocity, v + 1);
                    events.getEventByIndex(v)->noteOn.tuning = tuning;
                }
            }
            if (pos <= release && pos + n > release)
                for (int v = 0; v < voices; ++v)
                    note(events, (pitch + v) % 128, release - pos, false, 0, v + 1);
            if (automate && pos == 0) {
                control(params, automate, 0, editor->getParamNormalized(automate));
                control(params, automate, n - 1, target);
            }
            if (useDouble) {
                double l[1024], r[1024];
                run(n, l, r, events, params);
                for (int i = 0; i < n; ++i) {
                    y[(pos + i) * 2] = float(l[i]);
                    y[(pos + i) * 2 + 1] = float(r[i]);
                }
            } else {
                float l[1024], r[1024];
                run(n, l, r, events, params);
                for (int i = 0; i < n; ++i) {
                    y[(pos + i) * 2] = l[i];
                    y[(pos + i) * 2 + 1] = r[i];
                }
            }
        }
        return y;
    }
};

void writeAudio(const Audio& y, NSString* path) {
    double level = rms(y);
    CHECK(level > 1.e-5);
    CHECK([[NSData dataWithBytes:y.data() length:y.size() * sizeof(float)] writeToFile:path atomically:YES]);
    printf("Rendered %zu stereo frames, RMS %.6f\n", y.size() / 2, level);
}

NSDictionary* fixture(int index) {
    static NSArray* items = []() -> NSArray* {
        NSData* data = [NSData dataWithBytes:fixtureData length:sizeof(fixtureData) - 1];
        return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"patches"];
    }();
    return items[index];
}

void noteEdits(Host& h) {
    for (int fixtureIndex : {8, 9}) {
        h.json(fixture(fixtureIndex));
        for (int mode = 0; mode < 5; ++mode) {
            h.reset();
            EventList events;
            ParameterChanges changes(8);
            float l[64], r[64];
            const int id = mode == 1 ? -1 : 27;
            double square = 0;
            for (int i = 0; i < 520; ++i) {
                events.clear();
                if (i == 0) Host::note(events, 48, 0, true, .38f, id);
                if (i == 37) Host::note(events, mode == 2 ? 55 : 48, 17, true, .91f, id);
                if (mode == 2 && i == 38) Host::note(events, 48, 9, false, 0, id);
                if (i == 110) Host::note(events, mode == 2 ? 55 : 48, 27, mode == 4, 0, id);
                if (mode == 3 && i == 130) Host::note(events, 57, 5, true, .56f, 42);
                if (mode == 3 && i == 160) Host::note(events, 57, 7, false, 0, 42);
                h.run(64, l, r, events, changes);
                if (i == 104) CHECK(rms(Audio(l, l + 64)) > .01);
                if (i > 400)
                    for (float v : l)
                        square += v * v;
            }
            CHECK(square < 1.e-12);
        }
    }
    printf("Velocity edits, idless retriggers, stale note-offs and key changes passed\n");
}

void bendTest(Host& h) {
    // Measure the output after the host automation ramp and parameter smoothing.
    for (int index : {9, 11, 12}) {
        h.json(fixture(index));
        if (index == 12) OK(h.editor->setParamNormalized(first, 7. / 24));
        auto saved = h.state();
        double depth = index == 9 ? 2 : index == 11 ? 12 : 7;
        for (double position : {0., .5, 1.}) {
            CHECK(h.restore(saved));
            auto y = h.play(69, .8f, rate, 1, 64, bend, position, false, rate - 1);
            int crossings = 0;
            double start = 0, last = 0;
            for (int i = rate / 4; i < rate * 3 / 4; ++i) {
                float a = y[2 * i], b = y[2 * i + 2];
                if (a >= 0 || b < 0) continue;
                last = i - a / (b - a);
                if (!crossings++) start = last;
            }
            CHECK(crossings > 2);
            double hz = (crossings - 1) * rate / (last - start);
            CHECK(std::abs(12 * std::log2(hz / 440.) - (position * 2 - 1) * depth) < .01);
        }
    }
    printf("Pitch bend range, macro depth and saved tuning passed\n");
}

void clockTest(Host& h) {
    h.json(fixture(10));
    auto take = [&](double bpm, double ppq, int numerator, int denominator, int buffer) {
        ProcessContext ctx{};
        ctx.sampleRate = rate;
        ctx.tempo = bpm;
        ctx.state = ProcessContext::kTempoValid | ProcessContext::kProjectTimeMusicValid |
                    ProcessContext::kBarPositionValid | ProcessContext::kTimeSigValid |
                    ProcessContext::kPlaying;
        ctx.timeSigNumerator = numerator;
        ctx.timeSigDenominator = denominator;
        Audio result;
        h.reset();
        EventList events;
        ParameterChanges changes(2);
        for (int i = 0; i < 24000; i += buffer) {
            int n = std::min(24000 - i, buffer);
            ctx.projectTimeMusic = ppq + double(i) * bpm / (60 * rate);
            double bar = 4. * numerator / denominator;
            ctx.barPositionMusic = std::floor(ctx.projectTimeMusic / bar) * bar;
            events.clear();
            if (!i) Host::note(events, 60, 9, true, .88f, 33);
            float l[512], r[512];
            h.run(n, l, r, events, changes, nullptr, &ctx);
            result.insert(result.end(), l, l + n);
        }
        return result;
    };
    auto base = take(120, 4, 4, 4, 64);
    CHECK(diff(base, take(120, 4, 4, 4, 17)) < 2.e-6);
    CHECK(diff(base, take(120, 8, 4, 4, 128)) < 2.e-6);
    CHECK(diff(base, take(87, 4, 4, 4, 64)) > .001);
    CHECK(diff(base, take(120, 4.25, 4, 4, 64)) > .001);
    CHECK(diff(base, take(120, 4, 7, 8, 64)) > .0001);
    printf("Project position, tempo, meter, seek and block size passed\n");
}

void test(Host& h) {
    auto* empty = h.state();
    CHECK([h.patch()[@"empty"] boolValue]);
    CHECK(rms(h.play()) == 0);
    noteEdits(h);
    bendTest(h);
    clockTest(h);
    CHECK(h.restore(empty));
    CHECK(rms(h.play(48, .9, 12000, 4)) == 0);
    CHECK(h.audio->getLatencySamples() == 0);
    for (int rate : {2, 4}) {
        NSMutableDictionary* over = [fixture(0) mutableCopy];
        over[@"oversampling"] = @(rate);
        h.json(over);
        CHECK(h.audio->getLatencySamples() == 16);
        CHECK(rms(h.play()) > .001);
    }
    h.json(fixture(0));
    CHECK(h.audio->getLatencySamples() == 0);
    auto* clean = h.state();
    NSMutableData* corrupt = [clean mutableCopy];
    static_cast<unsigned char*>([corrupt mutableBytes])[27] ^= 0x18;
    CHECK(!h.restore(corrupt));
    CHECK(!h.restore([clean subdataWithRange:NSMakeRange(0, 15)]));
    CHECK([h.state() isEqual:clean]);
    CHECK(h.editor->getParameterCount() == 39);
    for (int i = 0; i < 37; ++i) {
        ParameterInfo desc{};
        OK(h.editor->getParameterInfo(i, desc));
        CHECK(desc.id == first + i && (desc.flags & ParameterInfo::kCanAutomate));
    }
    FUnknownPtr<IMidiMapping> map(h.component);
    CHECK(map);
    for (int c = 0; c < 16; ++c)
        for (auto [number, expected] : std::array<std::pair<int, ParamID>, 5>{
                 {{1, wheel}, {7, master}, {64, pedal}, {128, pressure}, {129, bend}}}) {
            ParamID assigned = 0;
            OK(map->getMidiControllerAssignment(0, c, number, assigned));
            CHECK(assigned == expected);
        }
    auto a = h.play();
    CHECK(rms(a) > .001);
    for (int i = 0; i < 26; ++i)
        CHECK(a[i] == 0);
    int firstSound = 0;
    while (firstSound < int(a.size() / 2) && a[firstSound * 2] == 0 && a[firstSound * 2 + 1] == 0)
        ++firstSound;
    CHECK(firstSound >= 13 && firstSound < 17);
    auto quiet = h.play(57, .15f);
    CHECK(rms(quiet) < .75 * rms(a));
    CHECK(diff(a, h.play(57, .86f, rate, 1, 17)) == 0);
    CHECK(diff(a, h.play(57, .86f, rate, 1, 997)) == 0);
    for (ParamID param : {wheel, bend, pressure, master, first, dry}) {
        CHECK(h.restore(clean));
        auto b = h.play(57, .86f, rate, 1, 128, param, param == master ? 0.f : 1.f);
        CHECK(diff(a, b) > 1.e-6);
        printf("Parameter %u RMS difference %.7f\n", param, diff(a, b));
    }
    CHECK(h.restore(clean));
    int controls = int([h.patch()[@"controls"] count]);
    for (int i = 0; i < controls; ++i) {
        CHECK(h.restore(clean));
        auto id = first + i;
        double newValue = h.editor->getParamNormalized(id) < .5 ? 1 : 0;
        auto b = h.play(57, .86f, rate, 1, 128, id, newValue);
        double delta = diff(a, b);
        printf("Control %02d RMS difference %.7f\n", i + 1, delta);
        CHECK(delta > 1.e-6);
    }
    CHECK(h.restore(clean));
    auto sustained = h.play(57, .86f, rate, 1, 128, pedal, 1);
    CHECK(diff(a, sustained) > .0001);
    CHECK(h.restore(clean));
    CHECK(a == h.play());
    printf("First audible frame %d, note offset 13, latency %u, velocity RMS %.5f / %.5f\n", firstSound,
           h.audio->getLatencySamples(), rms(quiet), rms(a));
}

void probePatch(Host& host, NSString* out, double hz, double seconds) {
    auto pitchValue = 69 + 12 * std::log2(std::clamp(hz, 27., 1800.) / 440);
    int pitch = int(std::round(pitchValue));
    float tuning = float((pitchValue - pitch) * 100.);
    auto* before = host.state();
    auto* patch = host.patch();
    auto* controls = static_cast<NSArray*>(patch[@"controls"]);
    double duration = std::clamp(seconds, .45, 6.);
    auto y = host.play(pitch, .9f, int(rate * (duration + .55)), 1, 128, 0, 1, false,
                       int(rate * duration * .9), tuning);
    writeAudio(y, [out stringByAppendingPathComponent:@"audition.raw"]);
    CHECK([before writeToFile:[out stringByAppendingPathComponent:@"project.bin"] atomically:YES]);
    CHECK(host.restore(before));
    CHECK(y == host.play(pitch, .9f, int(rate * (duration + .55)), 1, 31, 0, 1, false,
                         int(rate * duration * .9), tuning));
    auto render = [&](int key, float v, int held, int size, ParamID change, float val) {
        CHECK(host.restore(before));
        if (change) OK(host.editor->setParamNormalized(change, val));
        return host.play(key, v, size, 1, 64, 0, 1, false, held);
    };
    auto expressive = [&](ParamID id, double value) {
        CHECK(host.restore(before));
        OK(host.editor->setParamNormalized(wheel, .81));
        OK(host.editor->setParamNormalized(pressure, .5));
        OK(host.editor->setParamNormalized(id, value));
        host.reset();
        EventList events;
        ParameterChanges changes(2);
        Audio y(48000 * 2);
        float left[64], right[64];
        for (int pos = 0; pos < 48000; pos += 64) {
            events.clear();
            if (!pos) Host::note(events, 48, 0, true, .79f, 3);
            if (pos == 8192) Host::note(events, 55, 0, true, .72f, 4);
            if (pos == 16384) Host::note(events, 48, 0, false, .54f, 3);
            if (pos == 23040) Host::note(events, 55, 0, false, .43f, 4);
            host.run(64, left, right, events, changes);
            for (int j = 0; j < 64; ++j) {
                y[(pos + j) * 2] = left[j];
                y[(pos + j) * 2 + 1] = right[j];
            }
        }
        return y;
    };
    auto main = render(pitch, .91, 17000, 54000, 0, 0);
    auto fast = render(pitch, .88, 1900, 16800, 0, 0);
    auto soft = render(pitch, .24, 17000, 54000, 0, 0);
    double mod = diff(main, render(pitch, .91, 17000, 54000, wheel, 1));
    double bypass = diff(main, render(pitch, .91, 17000, 54000, dry, 1));
    double pitchChange = diff(main, render(pitch, .91, 17000, 54000, bend, 1));
    NSMutableArray* results = [NSMutableArray array];
    for (int i = 0; i < int(controls.count); ++i) {
        double value = [patch[@"values"][i] doubleValue] < .5 ? 1 : 0;
        double delta = diff(main, render(pitch, .91, 17000, 54000, first + i, value));
        if (delta < 1.e-5)
            delta = std::max(delta, diff(fast, render(pitch, .88, 1900, 16800, first + i, value)));
        if (delta < 1.e-5) {
            for (int k : {42, 78}) {
                auto a = render(k, .9, 36000, 72000, first + i, 0);
                auto b = render(k, .9, 36000, 72000, first + i, 1);
                delta = std::max(delta, diff(a, b));
            }
        }
        if (delta < 1.e-5) delta = std::max(delta, diff(expressive(first + i, 0), expressive(first + i, 1)));
        [results addObject:@(delta)];
    }
    NSDictionary* metrics = @{
        @"deltas" : results,
        @"velocity" : @(diff(main, soft)),
        @"wheel" : @(mod),
        @"bend" : @(pitchChange),
        @"dry" : @(bypass),
        @"rms" : @(rms(y)),
        @"pitch" : @(pitch),
        @"rate" : @(rate)
    };
    CHECK([[NSJSONSerialization dataWithJSONObject:metrics options:NSJSONWritingPrettyPrinted error:nil]
        writeToFile:[out stringByAppendingPathComponent:@"host.json"]
         atomically:YES]);
}

Audio demonstrate(Host& h, std::string mode) {
    // These isolated notes and voicings are sound-design probes. The wheel
    // and note overlaps are real VST input, with no effects in the host.
    struct Hit {
        double start, end;
        int note;
        float velocity;
    };
    std::vector<Hit> hits;
    if (mode == "bass")
        hits = {{.06, 1.21, 29, .73f}, {1.65, 2.45, 29, .95f}, {2.30, 3.10, 36, .81f},
                {3.48, 5.35, 29, .9f}, {5.66, 6.02, 41, .78f}, {6.21, 7.28, 29, .98f}};
    else if (mode == "guitar")
        hits = {{.03, .83, 52, .58f},    {1.02, 1.74, 52, .91f}, {2., 3.7, 45, .78f},
                {2.034, 3.66, 52, .70f}, {2.06, 3.69, 57, .66f}, {2.087, 3.77, 60, .74f},
                {2.12, 3.71, 64, .62f},  {4.15, 5.07, 59, .57f}, {5.25, 6.95, 55, .94f},
                {5.3, 7.2, 62, .82f}};
    else if (mode == "orchestra")
        hits = {{.04, 1.54, 50, .64f},  {1.92, 6.82, 38, .85f}, {1.94, 6.88, 45, .75f},
                {2.02, 6.96, 50, .82f}, {2.09, 6.97, 57, .68f}, {2.17, 6.92, 65, .66f},
                {2.25, 6.86, 69, .64f}};
    else
        hits = {{.08, 1.2, 52, .60f},   {1.5, 2.32, 64, .89f},  {2.7, 5.32, 52, .82f},
                {2.74, 5.30, 59, .73f}, {2.78, 5.28, 64, .68f}, {5.71, 7., 60, .86f}};
    struct Change {
        int pos;
        bool down;
        int id;
    };
    std::vector<Change> schedule;
    for (int i = 0; i < int(hits.size()); ++i) {
        schedule.push_back({int(rate * hits[i].start), true, i});
        schedule.push_back({int(rate * hits[i].end), false, i});
    }
    std::sort(schedule.begin(), schedule.end(), [](auto a, auto b) { return a.pos < b.pos; });
    Audio y(rate * 9 * 2);
    h.reset();
    EventList events(96);
    ParameterChanges automation(40);
    size_t event = 0;
    for (int pos = 0; pos < rate * 9; pos += block) {
        int n = std::min(block, rate * 9 - pos);
        events.clear();
        automation.clearQueue();
        while (event < schedule.size() && schedule[event].pos < pos + n) {
            auto change = schedule[event++];
            auto hit = hits[change.id];
            Host::note(events, hit.note, change.pos - pos, change.down, hit.velocity, change.id + 1);
        }
        double t = (pos + n - 1) / double(rate);
        double value = mode == "bass" ? std::clamp((t - 1.5) / 3., 0., 1.) * (.55 + .45 * std::cos(t * 5.6))
                                      : std::clamp(std::min((t - 2.) / 3.4, (7. - t) / 1.35), 0., 1.);
        Host::control(automation, wheel, n - 1, value);
        float l[block], r[block];
        h.run(n, l, r, events, automation);
        for (int i = 0; i < n; ++i) {
            y[2 * (i + pos)] = l[i];
            y[2 * (i + pos) + 1] = r[i];
        }
    }
    return y;
}

void benchmark(Host& h, int polyphony, int buffer, int blocks) {
    h.reset();
    EventList events(256);
    ParameterChanges automation(40);
    std::vector<float> timings;
    timings.reserve(blocks);
    double sum = 0, peak = 0, energy = 0, deadline = 1e6 * buffer / h.hz;
    int missed = 0;
    float l[1024], r[1024];
    for (int index = 0; index < blocks; ++index) {
        events.clear();
        automation.clearQueue();
        if (index == 0)
            for (int i = 0; i < polyphony; ++i)
                Host::note(events, 43 + i, 0, true, .72f, i + 1);
        if (index % 27 == 0) Host::control(automation, wheel, buffer - 1, .44 + .35 * std::sin(index * .01));
        auto before = std::chrono::steady_clock::now();
        h.run(buffer, l, r, events, automation);
        double us =
            std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - before).count();
        timings.push_back(float(us));
        sum += us;
        missed += us > deadline;
        for (int j = 0; j < buffer; ++j) {
            CHECK(std::isfinite(l[j]) && std::isfinite(r[j]));
            peak = std::max(peak, double(std::max(std::abs(l[j]), std::abs(r[j]))));
            energy += l[j] * l[j] + r[j] * r[j];
        }
    }
    std::sort(timings.begin(), timings.end());
    printf("voices=%d buffer=%d blocks=%d deadline_us=%.2f mean_us=%.2f p99_us=%.2f max_us=%.2f misses=%d "
           "ratio=%.2f peak=%.5f rms=%.6f\n",
           polyphony, buffer, blocks, deadline, sum / blocks, timings[blocks * 99 / 100], timings.back(),
           missed, 100 * sum / (blocks * deadline), peak, std::sqrt(energy / (2 * blocks * buffer)));
}
void spin(double seconds) {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}
void shot(NSView* view, NSString* out, NSString* name) {
    [view setNeedsDisplay:YES];
    [view layoutSubtreeIfNeeded];
    NSBitmapImageRep* rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    NSData* png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    CHECK([png writeToFile:[out stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]]
                atomically:YES]);
}
void mouse(NSView* view, NSEventType type, double x, double y) {
    auto point = [view convertPoint:NSMakePoint(x, y) toView:nil];
    auto* e = [NSEvent mouseEventWithType:type
                                 location:point
                            modifierFlags:0
                                timestamp:0
                             windowNumber:view.window.windowNumber
                                  context:nil
                              eventNumber:1
                               clickCount:1
                                 pressure:1];
    if (type == NSEventTypeLeftMouseDown)
        [view mouseDown:e];
    else if (type == NSEventTypeLeftMouseDragged)
        [view mouseDragged:e];
    else
        [view mouseUp:e];
}
void click(NSView* view, double x, double y) {
    mouse(view, NSEventTypeLeftMouseDown, x, y);
    mouse(view, NSEventTypeLeftMouseUp, x, y);
    spin(.025);
}

void libraryTest(Host& h, NSView* canvas, NSString* out) {
    // Only a redirected Application Support directory can be written by this test.
    auto* folder = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                        inDomains:NSUserDomainMask]
                       .firstObject;
    CHECK([folder.path hasPrefix:[out stringByAppendingString:@"/"]]);
    click(canvas, 130, 517);
    spin(.2);
    NSView* shelf = canvas.subviews.lastObject;
    CHECK([NSStringFromClass(shelf.class) hasSuffix:@"SALibrary"]);
    shot(canvas, out, @"presets");
    click(shelf, 603, 94);
    spin(.2);
    NSMutableArray<NSTextField*>* fields = [NSMutableArray array];
    for (NSView* v in shelf.subviews)
        if ([v isKindOfClass:NSTextField.class]) [fields addObject:(NSTextField*)v];
    CHECK(fields.count == 3);
    [fields[1] setStringValue:@"Northern Glass Keys"];
    click(shelf, 290, 357);
    [fields[2] setStringValue:@"Bell, Iridescent,"];
    [NSNotificationCenter.defaultCenter postNotificationName:NSControlTextDidChangeNotification
                                                      object:fields[2]];
    CHECK(!fields[2].stringValue.length);
    spin(.2);
    shot(canvas, out, @"save");
    click(shelf, 560, 466);
    spin(.18);
    CHECK(!shelf.superview);
    h.json(fixture(1));
    spin(.24);
    CHECK([h.patch()[@"name"] isEqual:@"Snap Core Bass"]);
    click(canvas, 125, 517);
    spin(.35);
    shelf = canvas.subviews.lastObject;
    shot(canvas, out, @"collection");
    NSTextField* search = (NSTextField*)shelf.subviews.firstObject;
    [search setStringValue:@"iridescent"];
    [NSNotificationCenter.defaultCenter postNotificationName:NSControlTextDidChangeNotification
                                                      object:search];
    spin(.12);
    shot(canvas, out, @"filtered");
    click(shelf, 380, 237);
    spin(.5);
    CHECK([h.patch()[@"name"] isEqual:@"Northern Glass Keys"]);
    CHECK([h.patch()[@"tags"] containsObject:@"Iridescent"]);
    CHECK(![h.patch()[@"tags"] containsObject:@"Keys"]);
    CHECK([h.patch()[@"art"] length] > 100);
    click(canvas, 800, 30);
    CHECK([h.patch()[@"name"] isEqual:@"Snap Core Bass"]);
    click(canvas, 834, 30);
    CHECK([h.patch()[@"name"] isEqual:@"Northern Glass Keys"]);
    click(canvas, 77, 29);
    spin(.17);
    shot(canvas, out, @"about");
    click(canvas, 613, 243);
    click(canvas, 257, 519);
    spin(.18);
    click(canvas, 554, 389);
    CHECK([h.patch()[@"empty"] boolValue] && rms(h.play()) == 0);
    click(canvas, 117, 515);
    spin(.35);
    shelf = canvas.subviews.lastObject;
    click(shelf, 360, 236);
    spin(.36);
    CHECK([h.patch()[@"name"] isEqual:@"Northern Glass Keys"]);
    printf("Preset save, tags, search, image, undo, redo, reset and reload passed\n");
}

void drop(NSView* canvas, NSString* path) {
    ReferenceDrag* input = [ReferenceDrag new];
    input.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
    CHECK([input.draggingPasteboard writeObjects:@[ [NSURL fileURLWithPath:path] ]]);
    auto* drag = (id<NSDraggingInfo>)input;
    CHECK([canvas draggingEntered:drag] == NSDragOperationCopy);
    CHECK([canvas performDragOperation:drag]);
    spin(1.8);
    [input.draggingPasteboard releaseGlobally];
}

void windowTest(Host& h, NSString* out) {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    [NSApp finishLaunching];
    h.json(fixture(0));
    auto view = owned(h.editor->createView(ViewType::kEditor));
    CHECK(view);
    auto style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable;
    auto* project = [[NSWindow alloc] initWithContentRect:NSMakeRect(12, 32, 1220, 810)
                                                styleMask:style
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    auto* panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(26, 45, 920, 660)
                                             styleMask:style
                                               backing:NSBackingStoreBuffered
                                                 defer:NO];
    project.releasedWhenClosed = panel.releasedWhenClosed = NO;
    panel.title = @"SYNTHALL";
    panel.hidesOnDeactivate = YES;
    panel.collectionBehavior = NSWindowCollectionBehaviorTransient | NSWindowCollectionBehaviorIgnoresCycle |
                               NSWindowCollectionBehaviorAuxiliary;
    auto behavior = panel.collectionBehavior;
    auto projectFlags = project.collectionBehavior;
    [project orderBack:nil];
    [project addChildWindow:panel ordered:NSWindowAbove];
    OK(view->attached((__bridge void*)panel.contentView, kPlatformTypeNSView));
    [panel orderBack:nil];
    spin(.15);
    NSView* canvas = panel.contentView.subviews.firstObject;
    CHECK(canvas && canvas.window == panel && !panel.parentWindow && panel.visible);
    CHECK(!panel.hidesOnDeactivate && panel.movable);
    CHECK(panel.collectionBehavior & NSWindowCollectionBehaviorManaged);
    CHECK(panel.collectionBehavior & NSWindowCollectionBehaviorPrimary);
    CHECK(panel.collectionBehavior & NSWindowCollectionBehaviorParticipatesInCycle);
    CHECK(!(panel.collectionBehavior & NSWindowCollectionBehaviorTransient));
    auto pos = panel.frame.origin;
    [project setFrameOrigin:NSMakePoint(65, 80)];
    CHECK(NSEqualPoints(panel.frame.origin, pos));
    [panel setFrameOrigin:NSMakePoint(92, 103)];
    CHECK(!NSEqualPoints(panel.frame.origin, pos));
    CHECK(project.collectionBehavior == projectFlags);
    CHECK(view->onKeyDown('a', 0, 0) == kResultFalse && view->onKeyUp('a', 0, 0) == kResultFalse);
    EventList notes, outgoing;
    ParameterChanges edits(4);
    float l[64], r[64];
    auto play = [&]() {
        h.run(64, l, r, notes, edits, &outgoing);
        notes.clear();
        spin(.075);
    };
    play();
    CHECK(!outgoing.getEventCount());
    auto checkKey = [&](double x, int expected) {
        outgoing.clear();
        mouse(canvas, NSEventTypeLeftMouseDown, x, 618);
        play();
        CHECK(outgoing.getEventCount() == 1 && outgoing.getEventByIndex(0)->noteOn.pitch == expected);
        mouse(canvas, NSEventTypeLeftMouseUp, x, 618);
        play();
        CHECK(outgoing.getEventCount() == 2 && outgoing.getEventByIndex(1)->noteOff.pitch == expected);
        outgoing.clear();
    };
    checkKey(130, 48);
    Host::note(notes, 24, 0, true, .8f, 141);
    play();
    CHECK(!outgoing.getEventCount());
    checkKey(378, 24);
    Host::note(notes, 24, 0, false, 0, 141);
    play();
    Host::note(notes, 127, 0, true, .8f, 145);
    play();
    shot(canvas, out, @"upper-register");
    Host::note(notes, 127, 0, false, 0, 145);
    play();
    checkKey(872, 127);
    Host::note(notes, 60, 0, true, .86f, 146);
    play();
    shot(canvas, out, @"editor");
    OK(view->removed());
    CHECK(!canvas.window && panel.collectionBehavior == behavior && panel.parentWindow == project);
    [project removeChildWindow:panel];
    [panel close];
    NSView* slot = [[NSView alloc] initWithFrame:NSMakeRect(8, 12, 920, 660)];
    [project.contentView addSubview:slot];
    OK(view->attached((__bridge void*)slot, kPlatformTypeNSView));
    spin(.12);
    NSWindow* independent = canvas.window;
    CHECK(independent && independent != project && !independent.parentWindow && independent.visible);
    CHECK(project.collectionBehavior == projectFlags);
    [independent setContentSize:NSMakeSize(1104, 792)];
    spin(.1);
    CHECK(std::abs(NSWidth(canvas.frame) - 1104) < .001 && std::abs(NSWidth(canvas.bounds) - 920) < .001);
    OK(view->removed());
    CHECK(!independent.visible && !canvas.window && !slot.subviews.count);
    [project close];
    printf("Independent editor, parent restoration, keyboard routing and MIDI range passed\n");
}

void ui(Host& h, NSString* out, bool online, bool library, NSString* reference) {
    if (library) h.json(fixture(0));
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    [NSApp finishLaunching];
    auto view = owned(h.editor->createView(ViewType::kEditor));
    CHECK(view);
    ViewRect size;
    OK(view->getSize(&size));
    NSWindow* window =
        [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, size.getWidth(), size.getHeight())
                                    styleMask:NSWindowStyleMaskBorderless
                                      backing:NSBackingStoreBuffered
                                        defer:NO];
    window.releasedWhenClosed = NO;
    NSView* parent = window.contentView;
    OK(view->attached((__bridge void*)parent, kPlatformTypeNSView));
    NSView* canvas = parent.subviews.firstObject;
    CHECK(canvas);
    spin(.14);
    if (library) {
        libraryTest(h, canvas, out);
        OK(view->removed());
        [window close];
        return;
    }
    shot(canvas, out, @"chat");
    click(canvas, 881, 29);
    spin(2.6);
    shot(canvas, out, @"setup");
    click(canvas, 667, 178);
    click(canvas, 580, 440);
    spin(.22);
    shot(canvas, out, @"model");
    click(canvas, 542, 322);
    spin(.22);
    shot(canvas, out, @"models");
    click(canvas, 240, 229);
    click(canvas, 511, 28);
    shot(canvas, out, @"instrument");
    CHECK([h.patch()[@"empty"] boolValue]);
    h.json(fixture(0));
    spin(.18);
    FUnknownPtr<IParameterFinder> finder(view.get());
    CHECK(finder);
    ParamID param = 0;
    OK(finder->findParameter(140, 285, param));
    CHECK(param == first);
    double start = h.editor->getParamNormalized(first);
    mouse(canvas, NSEventTypeLeftMouseDown, 140, 285);
    mouse(canvas, NSEventTypeLeftMouseDragged, 140, 240);
    mouse(canvas, NSEventTypeLeftMouseUp, 140, 240);
    CHECK(h.monitor.begin == 1 && h.monitor.edits >= 1 && h.monitor.end == 1 && h.monitor.last == first);
    CHECK(h.editor->getParamNormalized(first) > start);
    OK(h.editor->setParamNormalized(first, start));
    click(canvas, 627, 517);
    CHECK(h.editor->getParamNormalized(dry) == 1 && h.monitor.last == dry);
    click(canvas, 627, 517);
    CHECK(h.editor->getParamNormalized(dry) == 0);

    float l[block], r[block];
    EventList midi, outgoing;
    ParameterChanges changes(38);
    mouse(canvas, NSEventTypeLeftMouseDown, 408, 621);
    h.run(block, l, r, midi, changes, &outgoing);
    CHECK(outgoing.getEventCount() == 1 && outgoing.getEventByIndex(0)->type == Event::kNoteOnEvent);
    for (int i = 0; i < 22; ++i)
        h.run(block, l, r, midi, changes);
    CHECK(std::abs(*std::max_element(l, l + block)) > 1e-6);
    spin(.1);
    shot(canvas, out, @"playing");
    mouse(canvas, NSEventTypeLeftMouseUp, 408, 621);
    h.run(block, l, r, midi, changes, &outgoing);
    CHECK(outgoing.getEventCount() == 2 && outgoing.getEventByIndex(1)->type == Event::kNoteOffEvent);
    CHECK(view->onKeyDown('a', 0, 0) == kResultFalse);
    CHECK(view->onKeyUp('a', 0, 0) == kResultFalse);
    click(canvas, 256, 517);
    spin(.16);
    shot(canvas, out, @"new");
    click(canvas, 546, 389);
    spin(.22);
    CHECK([h.patch()[@"empty"] boolValue] && rms(h.play()) == 0);
    CHECK(h.monitor.restarts & kParamTitlesChanged);
    click(canvas, 380, 28);
    click(canvas, 444, 300);
    NSTextView* text = nil;
    for (NSView* subview in canvas.subviews)
        if ([subview isKindOfClass:NSScrollView.class] && !subview.hidden)
            text = ((NSScrollView*)subview).documentView;
    CHECK(text && text.string.length);
    shot(canvas, out, @"draft");
    if (!online && reference) {
        drop(canvas, reference);
        NSString* picture = [out stringByAppendingPathComponent:@"Material.jpg"];
        if ([NSFileManager.defaultManager fileExistsAtPath:picture]) drop(canvas, picture);
        text.string = @"Use the attack from this one-shot and the texture of the image. Give me a bright "
                      @"pick control, keep the body warm and let the wheel add vibrato.";
        shot(canvas, out, @"attachments");
    }
    if (online) {
        if (reference) {
            drop(canvas, reference);
            NSString* picture = [out stringByAppendingPathComponent:@"Material.jpg"];
            if ([NSFileManager.defaultManager fileExistsAtPath:picture]) drop(canvas, picture);
            text.string =
                @"Use the attack of this audio and the texture of the image to design an electric guitar. "
                @"Keep the body warm and let the wheel add vibrato. Eight controls, no sample playback.";
            shot(canvas, out, @"attachment");
        } else
            text.string = @"Design a punchy mono bass, warm with soft attack. 8 controls. Use mono legato, "
                          @"glide, velocity and wheel.";
        click(canvas, 763, 442);
        spin(2);
        shot(canvas, out, @"design");
        for (int n = 0; n < 1250 && [h.patch()[@"empty"] boolValue]; ++n)
            spin(.1);
        shot(canvas, out, @"pending-cover");
        for (int n = 0; n < 1400 && !h.patch()[@"art"] && ![h.patch()[@"empty"] boolValue]; ++n)
            spin(.1);
        spin(.4);
        shot(canvas, out, @"generated");
        CHECK(h.patch()[@"art"]);
        CHECK(!reference || [h.patch()[@"sources"] count] > 0);
        CHECK([h.patch()[@"tags"] count] >= 2);
        CHECK([h.patch()[@"controls"] count] == 8);
        CHECK(![h.patch()[@"empty"] boolValue]);
        CHECK([h.state() writeToFile:[out stringByAppendingPathComponent:@"generated.bin"] atomically:YES]);
        click(canvas, 382, 29);
        spin(.2);
        shot(canvas, out, @"answer");
        auto sound = h.play(45, .9);
        CHECK(rms(sound) > .001);
        printf("Online generation in the live editor: %s RMS %.5f\n", [h.patch()[@"name"] UTF8String],
               rms(sound));
    }
    OK(view->removed());
    CHECK(parent.subviews.count == 0);
    OK(view->attached((__bridge void*)parent, kPlatformTypeNSView));
    spin(.14);
    shot(parent.subviews.firstObject, out, @"reopened");
    OK(view->removed());
    [window close];
    printf("Native UI, host gestures, note events, patch history and reattachment passed\n");
}
} // namespace

int main(int argc, char** argv) {
    @autoreleasepool {
        CHECK(argc >= 3);
        std::string mode = argv[2];
        Host h(argv[1], rate, kSample32, mode == "window");
        if (mode == "window" && argc == 4) {
            windowTest(h, @(argv[3]));
            return 0;
        }
        if (mode == "test") {
            test(h);
            for (auto sr : {44100., 48000., 96000., 192000.}) {
                Host other(argv[1], sr, kSample64);
                CHECK(rms(other.play(55, .8f, 12000, 4, 129, 0, 1, true)) == 0);
                other.json(fixture(0));
                auto sound = other.play(55, .8f, 12000, 4, 129, 0, 1, true);
                CHECK(rms(sound) > .0001);
            }
        } else if ((mode == "ui" || mode == "online" || mode == "library") && argc >= 4) {
            ui(h, @(argv[3]), mode == "online", mode == "library", argc > 4 ? @(argv[4]) : nil);
        } else if (mode == "render" && argc >= 5) {
            h.open(@(argv[3]));
            if (argc > 5) {
                OK(h.editor->setParamNormalized(first, .672));
                OK(h.editor->setParamNormalized(wheel, .42));
                CHECK([h.state() writeToFile:@(argv[5]) atomically:YES]);
            }
            writeAudio(h.play(57, .9f, rate * 3, 1, 128), @(argv[4]));
        } else if (mode == "probe" && argc == 7) {
            h.open(@(argv[3]));
            probePatch(h, @(argv[4]), std::stod(argv[5]), std::stod(argv[6]));
        } else if (mode == "demo" && argc == 6) {
            h.open(@(argv[3]));
            writeAudio(demonstrate(h, argv[5]), @(argv[4]));
        } else if (mode == "bench" && argc >= 5) {
            h.open(@(argv[3]));
            int voices = std::clamp(std::stoi(argv[4]), 1, 128);
            int buffer = argc > 5 ? std::clamp(std::stoi(argv[5]), 16, 1024) : 64;
            benchmark(h, voices, buffer, 72000 / buffer);
        } else if (mode == "performance") {
            h.json(fixture(0));
            for (int poly : {1, 4, 8, 16})
                for (int buf : {32, 64, 128, 512}) {
                    auto t = std::chrono::steady_clock::now();
                    auto y = h.play(42, .68f, rate * 2, poly, buf);
                    double ms =
                        std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t)
                            .count();
                    printf("%2d voices %3d frames %6.2f ms per 2 s  %5.2f%% wall time  RMS %.5f\n", poly, buf,
                           ms, ms * .05, rms(y));
                }
        } else {
            fprintf(stderr, "Usage: synthall-host PLUGIN test | ui DEST | online DEST | render PATCH AUDIO "
                            "[STATE] | performance\n");
            return 2;
        }
        return 0;
    }
}
