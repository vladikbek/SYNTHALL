#include "State.hpp"
#import <ImageIO/ImageIO.h>
#include <algorithm>
#include <bitset>
#include <cmath>
#include <cstring>
#include <memory>
#include <string_view>

namespace synth {
namespace {
using namespace std::literals;
struct Description {
    std::string_view name;
    Op type;
    int count;
};
constexpr Description symbols[] = {{"const", Op::Const, 1},
                                   {"control", Op::Control, 1},
                                   {"tempo", Op::Tempo, 0},
                                   {"wheel", Op::Wheel, 0},
                                   {"pressure", Op::Pressure, 0},
                                   {"bend", Op::Bend, 0},
                                   {"add", Op::Add, 2},
                                   {"sub", Op::Sub, 2},
                                   {"mul", Op::Mul, 2},
                                   {"div", Op::Div, 2},
                                   {"mod", Op::Mod, 2},
                                   {"pow", Op::Pow, 2},
                                   {"abs", Op::Abs, 1},
                                   {"min", Op::Min, 2},
                                   {"max", Op::Max, 2},
                                   {"clip", Op::Clip, 3},
                                   {"mix", Op::Mix, 3},
                                   {"fold", Op::Fold, 1},
                                   {"sin", Op::Sin, 1},
                                   {"cos", Op::Cos, 1},
                                   {"tanh", Op::Tanh, 1},
                                   {"sqrt", Op::Sqrt, 1},
                                   {"exp", Op::Exp, 1},
                                   {"log", Op::Log, 1},
                                   {"floor", Op::Floor, 1},
                                   {"fract", Op::Fract, 1},
                                   {"detune", Op::Detune, 2},
                                   {"harmonic", Op::Harmonic, 2},
                                   {"freq", Op::Freq, 0},
                                   {"note", Op::Note, 0},
                                   {"vel", Op::Velocity, 0},
                                   {"t", Op::Time, 0},
                                   {"random", Op::Random, 0},
                                   {"gate", Op::Gate, 0},
                                   {"touch", Op::Touch, 0},
                                   {"lift", Op::Lift, 0},
                                   {"slide", Op::Slide, 0},
                                   {"sine", Op::Sine, 2},
                                   {"saw", Op::Saw, 2},
                                   {"tri", Op::Triangle, 2},
                                   {"square", Op::Square, 3},
                                   {"phase", Op::Phase, 1},
                                   {"noise", Op::Noise, 0},
                                   {"rand", Op::Rand, 0},
                                   {"fm", Op::FM, 3},
                                   {"decay", Op::Decay, 1},
                                   {"rise", Op::Rise, 1},
                                   {"lfo", Op::Lfo, 2},
                                   {"lp", Op::Lowpass, 3},
                                   {"hp", Op::Highpass, 3},
                                   {"bp", Op::Bandpass, 3},
                                   {"notch", Op::Notch, 3},
                                   {"slew", Op::Slew, 2},
                                   {"hold", Op::Hold, 2},
                                   {"resynth", Op::Resynth, 3},
                                   {"contour", Op::Contour, 2},
                                   {"sr", Op::Rate, 0},
                                   {"pow2", Op::Pow2, 1},
                                   {"less", Op::Less, 2},
                                   {"choose", Op::Choose, 3},
                                   {"left", Op::Left, 0},
                                   {"right", Op::Right, 0},
                                   {"wavetable", Op::TableOsc, 3},
                                   {"sample", Op::Sample, 3},
                                   {"sample_at", Op::SampleAt, 2},
                                   {"history", Op::History, 1},
                                   {"remember", Op::Remember, 2},
                                   {"tap", Op::Tap, 2},
                                   {"send", Op::Send, 2},
                                   {"partial", Op::Partial, 3},
                                   {"resonator", Op::Resonator, 3},
                                   {"residual", Op::Residual, 2}};
struct FxDescription {
    std::string_view name;
    Fx type;
    int count;
};
constexpr FxDescription effects[] = {{"reverb", Fx::Reverb, 3}, {"delay", Fx::Delay, 3},
                                     {"chorus", Fx::Chorus, 3}, {"drive", Fx::Drive, 2},
                                     {"width", Fx::Width, 1},   {"compress", Fx::Compress, 2},
                                     {"crush", Fx::Crush, 2},   {"eq", Fx::EQ, 3},
                                     {"phaser", Fx::Phaser, 3}, {"stereo", Fx::Stereo, 2}};

bool numeric(id value, double min, double max) {
    if (![value isKindOfClass:NSNumber.class] ||
        CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID())
        return false;
    double v = [value doubleValue];
    return v >= min && v <= max;
}
bool string(id v, NSUInteger min, NSUInteger max) {
    return [v isKindOfClass:NSString.class] && [v length] >= min && [v length] <= max && [v UTF8String] &&
           std::strlen([v UTF8String]) == [v lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
}
bool array(id v, NSUInteger min, NSUInteger max) {
    return [v isKindOfClass:NSArray.class] && [v count] >= min && [v count] <= max;
}
template <typename T> bool index(id v, int high, T& dst) {
    if (!numeric(v, 0, high - 1) || [v doubleValue] != [v intValue]) return false;
    dst = T([v intValue]);
    return true;
}

bool unpack(NSString* encoded, Spectra& result) {
    if (!string(encoded, 1, 6000)) return false;
    NSData* bytes = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
    std::array<int16_t, kFrames * kBins * 2> coeffs;
    if (!bytes || bytes.length != sizeof(coeffs)) return false;
    [bytes getBytes:coeffs.data() length:bytes.length];
    result.load(coeffs.data());
    return true;
}

bool spectra(NSDictionary* ref, Spectra& result) {
    if (![ref isKindOfClass:NSDictionary.class] ||
        ref.count != (ref[@"pcm"] ? 8 : 7) + (ref[@"residual"] ? 1 : 0) || !numeric(ref[@"root"], 20, 2100) ||
        !numeric(ref[@"duration"], .001, 8.01) || !numeric(ref[@"attack"], 0, 8) ||
        !numeric(ref[@"confidence"], 0, 1) || !numeric(ref[@"centroid"], 0, 24000) ||
        !array(ref[@"levels"], kFrames, kFrames) || !string(ref[@"partials"], 1, 6000))
        return false;
    for (int i = 0; i < kFrames; ++i) {
        id level = ref[@"levels"][i];
        if (!numeric(level, 0, 1)) return false;
        result.levels[i] = [level floatValue];
    }
    if (ref[@"residual"]) {
        if (!array(ref[@"residual"], kFrames, kFrames)) return false;
        for (int f = 0; f < kFrames; ++f) {
            NSArray* bands = ref[@"residual"][f];
            if (!array(bands, 8, 8)) return false;
            for (int i = 0; i < 8; ++i) {
                if (!numeric(bands[i], 0, 1)) return false;
                result.residual[f][i] = [bands[i] floatValue];
            }
        }
        result.hasResidual = true;
    }
    result.root = [ref[@"root"] floatValue];
    if (ref[@"pcm"]) {
        if (!string(ref[@"pcm"], 1, 512000)) return false;
        NSData* pcm = [[NSData alloc] initWithBase64EncodedString:ref[@"pcm"] options:0];
        if (pcm.length < 1200 || pcm.length % 2 || pcm.length > 384000) return false;
        result.pcm.resize(pcm.length / 2);
        [pcm getBytes:result.pcm.data() length:pcm.length];
    }
    return unpack(ref[@"partials"], result);
}
} // namespace

NSDictionary* parseJSON(NSData* data) {
    if (!data || !data.length || data.length > maxBytes) return nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
}

NSData* encodeJSON(id value) {
    if (!value || ![NSJSONSerialization isValidJSONObject:value]) return nil;
    return [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingSortedKeys error:nil];
}

bool validArtwork(NSString* art) {
    if (!string(art, 12, 430000)) return false;
    NSData* data = [[NSData alloc] initWithBase64EncodedString:art options:0];
    if (data.length < 16 || data.length > 320000) return false;
    auto bytes = static_cast<const uint8_t*>(data.bytes);
    if (bytes[0] != 0xff || bytes[1] != 0xd8 || bytes[2] != 0xff) return false;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, nullptr);
    if (!source) return false;
    NSDictionary* info = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, nullptr));
    CFRelease(source);
    return numeric(info[(id)kCGImagePropertyPixelWidth], 1, 1280) &&
           numeric(info[(id)kCGImagePropertyPixelHeight], 1, 1280);
}

NSDictionary* withValues(NSDictionary* patch, const Values& values) {
    if (!patch) return nil;
    NSMutableDictionary* result = patch.mutableCopy;
    NSMutableArray* saved = [NSMutableArray array];
    for (NSUInteger i = 0; i < [patch[@"controls"] count]; ++i)
        [saved addObject:@(values[i])];
    result[@"values"] = saved.copy;
    result[@"master"] = @(values[Master]);
    result[@"dry"] = @(values[Dry]);
    result[@"expression"] = @[ @(values[Bend]), @(values[Wheel]), @(values[Sustain]), @(values[Pressure]) ];
    return result.copy;
}

NSDictionary* decode(NSDictionary* patch, Program& p, Values& values) {
    if (![patch isKindOfClass:NSDictionary.class] || !numeric(patch[@"version"], 1, 1) ||
        !string(patch[@"name"], 1, 36) || !string(patch[@"source"], 1, 65536) ||
        !string(patch[@"about"], 0, 180) || !numeric(patch[@"master"], 0, 1))
        return nil;
    if (patch[@"tags"] && !array(patch[@"tags"], 1, 8)) return nil;
    for (id tag in patch[@"tags"])
        if (!string(tag, 1, 22)) return nil;
    NSArray* ui = patch[@"controls"];
    NSArray* nodes = patch[@"nodes"];
    NSArray* out = patch[@"out"];
    NSArray* fx = patch[@"fx"];
    if (!array(ui, 4, kMacros) || !array(patch[@"values"], ui.count, ui.count) || !array(nodes, 1, kNodes) ||
        !array(out, 7, 7) || !array(fx, 0, int(Fx::Count)))
        return nil;

    values.fill(0);
    values[Master] = [patch[@"master"] floatValue];
    values[Bend] = .5f;
    if (patch[@"dry"] && !numeric(patch[@"dry"], 0, 1)) return nil;
    if (patch[@"dry"]) values[Dry] = [patch[@"dry"] floatValue] >= .5f;
    if (NSArray* extra = patch[@"expression"]) {
        if (!array(extra, 4, 4)) return nil;
        for (int i = 0; i < 4; ++i) {
            if (!numeric(extra[i], 0, 1)) return nil;
            values[Bend + i] = [extra[i] floatValue];
        }
    }
    p.globalCount = p.localCount = p.postCount = p.fxCount = p.switchMask = 0;
    p.wheelAssigned = false;
    std::bitset<128> mapped;
    NSMutableSet* names = [NSMutableSet set];
    for (NSUInteger i = 0; i < ui.count; ++i) {
        NSDictionary* c = ui[i];
        if (![c isKindOfClass:NSDictionary.class] || c.count != 4 || !string(c[@"name"], 1, 18) ||
            ![@[ @"knob", @"slider", @"switch" ] containsObject:(c[@"kind"] ? c[@"kind"] : @"")] ||
            !numeric(c[@"default"], 0, 1) || !numeric(patch[@"values"][i], 0, 1) ||
            [names containsObject:[c[@"name"] lowercaseString]])
            return nil;
        [names addObject:[c[@"name"] lowercaseString]];
        uint8_t cc;
        if (!index(c[@"cc"], 120, cc) || cc == 1 || cc == 7 || cc == 64 || (cc && mapped.test(cc)))
            return nil;
        mapped.set(cc);
        if ([c[@"kind"] isEqual:@"switch"]) p.switchMask |= 1u << i;
        values[i] = [patch[@"values"][i] floatValue];
    }

    std::bitset<kNodes> local;
    std::vector<uint32_t> deps(nodes.count);
    Index boundary;
    p.voiceTaps = 0;
    p.tapIndex.fill(-1);
    p.global.clear();
    p.local.clear();
    p.post.clear();
    if (!index(patch[@"boundary"], int(nodes.count + 1), boundary)) return nil;
    if (!array(patch[@"sources"], 0, 4) || !array(patch[@"tables"], 0, 128)) return nil;
    p.spectral.fill(nullptr);
    int slot = 0;
    for (NSDictionary* ref in patch[@"sources"]) {
        auto data = std::make_shared<Spectra>();
        if (!spectra(ref, *data)) return nil;
        p.spectral[slot++] = data;
    }
    slot = 4;
    for (NSString* wave in patch[@"tables"]) {
        auto data = std::make_shared<Spectra>();
        if (!unpack(wave, *data)) return nil;
        p.spectral[slot++] = data;
    }
    // Slot indices can affect memory addresses. They must reference a literal,
    // never a signal or mutable parameter, even in an untrusted project file.
    std::vector<int> literal(nodes.count, -1);
    p.serialFeedback = false;
    p.voiceStride = p.busCells = 0;
    uint32_t storedDeps = 0;
    for (NSUInteger i = 0; i < nodes.count; ++i) {
        NSArray* item = nodes[i];
        if (!array(item, 1, 4) || !string(item[0], 1, 12)) return nil;
        std::string_view name([item[0] UTF8String]);
        auto op =
            std::find_if(std::begin(symbols), std::end(symbols), [&](auto& a) { return a.name == name; });
        if (op == std::end(symbols) || item.count != NSUInteger(1 + op->count)) return nil;
        Node n{};
        n.op = op->type;
        n.dst = Index(i);
        if (n.op == Op::Const) {
            if (!numeric(item[1], -1.e6, 1.e6)) return nil;
            n.value = [item[1] floatValue];
            if (n.value >= 0 && n.value < kMemorySlots && n.value == int(n.value)) literal[i] = int(n.value);
        } else if (n.op == Op::Control) {
            if (!index(item[1], int(ui.count), n.a)) return nil;
            deps[i] = 1u << n.a;
        } else {
            p.wheelAssigned |= n.op == Op::Wheel;
            bool perVoice = n.op >= Op::Freq;
            Index* args[] = {&n.a, &n.b, &n.c};
            for (int j = 0; j < op->count; ++j) {
                if (!index(item[j + 1], int(i), *args[j])) return nil;
                if (i >= boundary && *args[j] < boundary && local.test(*args[j])) return nil;
                perVoice |= local.test(*args[j]);
                deps[i] |= deps[*args[j]];
            }
            local.set(i, perVoice);
            if (n.op == Op::Resynth || n.op == Op::TableOsc || n.op == Op::Partial || n.op == Op::Contour ||
                n.op == Op::Residual || n.op == Op::Sample || n.op == Op::SampleAt) {
                int src =
                    literal[(n.op == Op::Resynth || n.op == Op::TableOsc || n.op == Op::Partial) ? n.c : n.b];
                if (src < 0 || src >= (n.op == Op::TableOsc ? 128 : 4)) return nil;
                const auto& data = p.spectral[src + (n.op == Op::TableOsc ? 4 : 0)];
                if (!data || (n.op == Op::Residual && !data->hasResidual) ||
                    ((n.op == Op::Sample || n.op == Op::SampleAt) && data->pcm.empty()))
                    return nil;
            }
            if (n.op == Op::History || n.op == Op::Remember || n.op == Op::Tap || n.op == Op::Send) {
                if (literal[n.a] < 0) return nil;
                if (n.op == Op::Tap || n.op == Op::Send) {
                    const int key = literal[n.a];
                    if (i >= boundary) {
                        if (key > 3) return nil;
                    } else {
                        if (key >= kDelaySlots) return nil;
                        if (p.tapIndex[key] < 0) p.tapIndex[key] = p.voiceTaps++;
                    }
                }
                if (n.op == Op::Remember || n.op == Op::Send) storedDeps |= deps[i];
            }
            if (i < boundary && (n.op == Op::Left || n.op == Op::Right)) return nil;
        }
        if (n.op == Op::Remember || n.op == Op::Send || n.op == Op::Tap || n.op == Op::History)
            p.serialFeedback = true;
        // Allocate state only for signal generators and dynamic processors.
        bool stateful = n.op >= Op::Sine;
        if (local.test(i) && i >= boundary) {
            if (stateful) {
                n.state = p.busCells;
                p.busCells += n.op == Op::Residual ? 3 : 1;
            }
            ++p.postCount;
            p.post.push_back(n);
        } else if (local.test(i)) {
            if (stateful) {
                n.state = p.voiceStride;
                p.voiceStride += n.op == Op::Residual ? 3 : 1;
            }
            ++p.localCount;
            p.local.push_back(n);
        } else {
            ++p.globalCount;
            p.global.push_back(n);
        }
    }
    uint32_t used = storedDeps;
    NSArray* perf = patch[@"performance"];
    uint8_t count, legato;
    if (!array(perf, 5, 5) || !index(perf[0], 129, count) || count == 0 || !index(perf[1], 2, legato))
        return nil;
    p.voiceCount = count;
    p.legato = legato != 0;
    for (int i = 0; i < 3; ++i) {
        if (!index(perf[i + 2], int(nodes.count), p.performance[i]) || local.test(p.performance[i]))
            return nil;
        used |= deps[p.performance[i]];
    }
    for (int i = 0; i < 7; ++i) {
        if (!index(out[i], boundary, p.out[i])) return nil;
        used |= deps[p.out[i]];
    }
    if (!local.test(p.out[0]) && !local.test(p.out[1])) return nil;
    if (patch[@"direct"] && !array(patch[@"direct"], 0, 2)) return nil;
    p.hasDirect = [patch[@"direct"] count] == 2;
    if (p.hasDirect) {
        for (int i = 0; i < 2; ++i) {
            if (!index(patch[@"direct"][i], boundary, p.direct[i])) return nil;
            used |= deps[p.direct[i]];
        }
    } else if ([patch[@"direct"] count])
        return nil;
    std::bitset<int(Fx::Count)> seen;
    for (NSArray* item in fx) {
        if (!array(item, 2, 4) || !string(item[0], 1, 12)) return nil;
        std::string_view name([item[0] UTF8String]);
        auto it =
            std::find_if(std::begin(effects), std::end(effects), [&](auto& a) { return a.name == name; });
        if (it == std::end(effects) || item.count != NSUInteger(1 + it->count) || seen.test(int(it->type)))
            return nil;
        seen.set(int(it->type));
        Effect e{it->type};
        Index* args[] = {&e.a, &e.b, &e.c};
        for (int i = 0; i < it->count; ++i) {
            if (!index(item[i + 1], int(nodes.count), *args[i])) return nil;
            if (local.test(*args[i]) && (it->type != Fx::Stereo || *args[i] < boundary)) return nil;
            used |= deps[*args[i]];
        }
        p.effects[p.fxCount++] = e;
    }
    if (used != (1ull << ui.count) - 1) return nil;
    if (p.postCount && !seen.test(int(Fx::Stereo))) return nil;
    if (p.postCount) p.serialFeedback = true;
    p.state.reset(new (std::nothrow) Cell[1 + size_t(p.voiceStride) * p.voiceCount + p.busCells]);
    p.signals.reset(new (std::nothrow) Signal[nodes.count + 1]{});
    if (!p.signals || !p.state) return nil;
    NSArray* keys = @[
        @"version", @"source", @"name", @"about", @"controls", @"values", @"boundary", @"sources", @"tables",
        @"master", @"performance", @"nodes", @"out", @"fx"
    ];
    NSMutableDictionary* safe = [[patch dictionaryWithValuesForKeys:keys] mutableCopy];
    if (p.hasDirect) safe[@"direct"] = patch[@"direct"];
    if (validArtwork(patch[@"art"])) safe[@"art"] = patch[@"art"];
    safe[@"tags"] = patch[@"tags"] ? patch[@"tags"] : @[ @"Synth" ];
    if (patch[@"dry"]) safe[@"dry"] = patch[@"dry"];
    if (patch[@"expression"]) safe[@"expression"] = patch[@"expression"];
    return safe.copy;
}

} // namespace synth
