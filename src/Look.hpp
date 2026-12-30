#pragma once
#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#include "Bridge.hpp"
#include "Engine.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <numbers>

namespace look {
using namespace synth;
constexpr CGFloat W = 920, H = 660;
constexpr double tau = std::numbers::pi * 2;
constexpr NSRect rect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    return {{x, y}, {w, h}};
}
inline NSPoint center(NSRect r) {
    return {NSMidX(r), NSMidY(r)};
}
inline NSColor* rgb(uint32_t c, double alpha = 1) {
    return [NSColor colorWithSRGBRed:((c >> 16) & 255) / 255.
                               green:((c >> 8) & 255) / 255.
                                blue:(c & 255) / 255.
                               alpha:alpha];
}
inline NSColor* white(double opacity) {
    return rgb(0xffffff, opacity);
}
inline NSColor* ink() {
    return rgb(0xf5f3fa);
}
inline NSColor* muted() {
    return rgb(0xa7a5b1);
}
inline NSColor* accent() {
    return rgb(0xd3baff);
}
inline NSColor* tint(double t) {
    if (t < .52) return [rgb(0x9dcaff) blendedColorWithFraction:t / .52 ofColor:rgb(0xc69aff)];
    return [rgb(0xc69aff) blendedColorWithFraction:(t - .52) / .48 ofColor:rgb(0xffbdab)];
}

inline NSFont* font(CGFloat size, int weight = 500) {
    static NSMutableDictionary* cache = [NSMutableDictionary dictionary];
    NSNumber* key = @(int(size * 10) * 1000 + weight);
    if (NSFont* hit = cache[key]) return hit;
    static NSFont* base = []() -> NSFont* {
        NSURL* url = SAResource(@"Onest.ttf");
        CGDataProviderRef provider = CGDataProviderCreateWithURL((__bridge CFURLRef)url);
        if (!provider) return nil;
        CGFontRef cg = CGFontCreateWithDataProvider(provider);
        CGDataProviderRelease(provider);
        if (!cg) return nil;
        CTFontRef ct = CTFontCreateWithGraphicsFont(cg, 14, nullptr, nullptr);
        CGFontRelease(cg);
        return CFBridgingRelease(ct);
    }();
    NSFont* result = nil;
    if (base) {
        NSDictionary* attributes = @{(id)kCTFontVariationAttribute : @{@(0x77676874) : @(weight)}};
        CTFontDescriptorRef descriptor =
            CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)attributes);
        result = CFBridgingRelease(
            CTFontCreateCopyWithAttributes((__bridge CTFontRef)base, size, nullptr, descriptor));
        CFRelease(descriptor);
    }
    if (!result)
        result =
            [NSFont systemFontOfSize:size weight:weight > 550 ? NSFontWeightSemibold : NSFontWeightRegular];
    cache[key] = result;
    return result;
}
inline void label(NSString* s, NSRect r, CGFloat size, int weight, NSColor* color,
                  NSTextAlignment align = NSTextAlignmentLeft, CGFloat spacing = 0) {
    if (!s.length) return;
    NSFont* f = font(size, weight);
    NSMutableParagraphStyle* style = [NSMutableParagraphStyle new];
    style.alignment = align;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary* attrs = @{
        NSFontAttributeName : f,
        NSForegroundColorAttributeName : color,
        NSParagraphStyleAttributeName : style,
        NSKernAttributeName : @(spacing)
    };
    CGFloat h = ceil([@"Ag" sizeWithAttributes:attrs].height);
    [s drawInRect:rect(r.origin.x, round(NSMidY(r) - h / 2), r.size.width, h + 1) withAttributes:attrs];
}
inline void centered(NSString* s, NSRect r, CGFloat size, int weight, NSColor* color, CGFloat spacing = 0) {
    label(s, r, size, weight, color, NSTextAlignmentCenter, spacing);
}
inline NSBezierPath* rounded(NSRect r, CGFloat radius) {
    return [NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius];
}
inline void fill(NSRect r, CGFloat radius, NSColor* color) {
    [color setFill];
    [rounded(r, radius) fill];
}
inline void line(NSPoint a, NSPoint b, NSColor* c, double width = 1) {
    NSBezierPath* path = [NSBezierPath bezierPath];
    [path moveToPoint:a];
    [path lineToPoint:b];
    [c setStroke];
    path.lineWidth = width;
    path.lineCapStyle = NSLineCapStyleRound;
    [path stroke];
}
inline void rim(NSRect r, CGFloat radius, NSColor* color, double width = 1) {
    [color setStroke];
    auto* p = rounded(NSInsetRect(r, width * .5, width * .5), radius);
    p.lineWidth = width;
    [p stroke];
}
inline void gradient(NSRect r, double radius, NSColor* a, NSColor* b, double angle = 90) {
    NSGradient* g = [[NSGradient alloc] initWithStartingColor:a endingColor:b];
    [g drawInBezierPath:rounded(r, radius) angle:angle];
}
inline void symbol(NSString* name, NSRect r, NSColor* c, double weight = NSFontWeightMedium) {
    NSImage* image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    auto* config = [NSImageSymbolConfiguration configurationWithPointSize:r.size.height weight:weight];
    config = [config configurationByApplyingConfiguration:[NSImageSymbolConfiguration
                                                              configurationWithPaletteColors:@[ c ]]];
    image = [image imageWithSymbolConfiguration:config];
    if (!image || image.size.width == 0) return;
    double scale = std::min(r.size.width / image.size.width, r.size.height / image.size.height);
    double w = image.size.width * scale, h = image.size.height * scale;
    [image drawInRect:rect(NSMidX(r) - w * .5, NSMidY(r) - h * .5, w, h)
              fromRect:NSZeroRect
             operation:NSCompositingOperationSourceOver
              fraction:1
        respectFlipped:YES
                 hints:nil];
}
inline void icon(NSString* name, NSRect r, NSColor* c, double size = 18, double weight = NSFontWeightMedium) {
    symbol(name, rect(NSMidX(r) - size * .5, NSMidY(r) - size * .5, size, size), c, weight);
}
inline void logo(NSRect r, NSColor* c) {
    for (int i = 0; i < 5; ++i) {
        CGFloat x = r.origin.x + 2 + 4.7 * i;
        double h[] = {9, 16, 23, 16, 9};
        double dy[] = {1, 2, 0, -2, -1};
        double y = NSMidY(r) + dy[i];
        line({x - 1.5, y + h[i] * .5}, {x + 1.5, y - h[i] * .5}, c, 2.7);
    }
}

// A continuous family of harmonic curves, drawn at the display's native scale.
inline void ribbon(NSRect area, double phase, bool wide, const float* wave = nullptr) {
    [NSGraphicsContext saveGraphicsState];
    [rounded(area, 16) addClip];
    NSPoint origin = center(area);
    double w = area.size.width, h = area.size.height;
    double energy = 0;
    if (wave) {
        for (int i = 0; i < 768; ++i)
            energy += wave[i] * wave[i];
        energy = std::min(1., std::sqrt(energy / 768.) * 4);
    }
    NSGradient* glow = [[NSGradient alloc] initWithStartingColor:rgb(0x9970eb, wide ? .14 : .12)
                                                     endingColor:rgb(0x9970eb, 0)];
    [glow drawFromCenter:origin radius:0 toCenter:origin radius:h * .49 options:0];
    int n = wide ? 41 : 47;
    for (int j = 0; j < n; j++) {
        double f = j / double(n - 1);
        NSBezierPath* p = [NSBezierPath bezierPath];
        for (int k = 0; k <= 200; ++k) {
            double u = k / 200.;
            double envelope = std::pow(std::sin(u * std::numbers::pi), 1.18);
            double a = tau * (u * (wide ? 2.05 : 1.7) + .52 * f - .24) + phase;
            double y =
                .27 * std::sin(a) + .135 * std::sin(tau * (u * 2.25 - .65 * f + .4) + phase) + .14 * (f - .5);
            y += .078 * energy * std::sin(tau * (u * 2.65 + f * .31) + phase * 1.37);
            double edge = std::min(1., std::min(u, 1 - u) * 10);
            double offset = envelope * y + .056 * (f - .5) * edge * edge * (3 - 2 * edge);
            offset *= .946 / (1. + .16 * energy);
            NSPoint point{origin.x + (u - .5) * (w - 12), origin.y + h * offset};
            if (!k)
                [p moveToPoint:point];
            else
                [p lineToPoint:point];
        }
        p.lineCapStyle = NSLineCapStyleRound;
        p.lineWidth = j % 5 ? .8 : 1.15;
        [[tint(f) colorWithAlphaComponent:.34 + .5 * std::pow(2 * f - 1, 2)] setStroke];
        [p stroke];
    }
    [NSGraphicsContext restoreGraphicsState];
}

enum Action : int {
    None,
    Chat,
    InstrumentTab,
    Undo,
    Redo,
    Setup,
    Presets,
    Add,
    Record,
    Dictate,
    Send,
    Prompt1,
    Prompt2,
    Prompt3,
    Lower,
    Raise,
    Keyboard,
    More,
    PageDown,
    PageUp,
    Close,
    Connect,
    CopyCommand,
    Check,
    Docs,
    Local,
    Apply,
    Cancel,
    ModelMenu,
    ChooseModel,
    EffortControl,
    ModelBack,
    Fresh,
    About,
    OpenRepo,
    DismissAbout,
    ConfirmFresh,
    Keep,
    StartDesign,
    QuickSave,
    StopDesign,
    FirstFile = 64
};
constexpr int FirstParameter = 100;
inline NSRect suggestionBox(NSArray* entries, int index) {
    std::array<NSRect, 3> result;
    CGFloat width = 0;
    for (int i = 0; i < 3; ++i) {
        CGFloat text =
            std::ceil([entries[i][@"title"] sizeWithAttributes:@{NSFontAttributeName : font(13, 540)}].width);
        result[i] = rect(width, 287, 16 + 16 + 10 + text + 16, 32);
        width += result[i].size.width + 9;
    }
    return NSOffsetRect(result[index], std::round((W - width + 9) * .5), 0);
}
inline NSRect box(int id) {
    switch (id) {
    case Chat:
        return rect(346, 14, 92, 32);
    case InstrumentTab:
        return rect(440, 14, 134, 32);
    case Fresh:
        return rect(240, 501, 32, 32);
    case About:
        return rect(17, 10, 142, 40);
    case OpenRepo:
        return rect(334, 374, 252, 36);
    case DismissAbout:
        return rect(600, 226, 30, 30);
    case ConfirmFresh:
        return rect(461, 370, 167, 38);
    case Keep:
        return rect(292, 370, 156, 38);
    case StartDesign:
        return rect(367, 333, 186, 38);
    case StopDesign:
        return rect(700, 424, 36, 36);
    case QuickSave:
        return rect(274, 501, 32, 32);
    case Undo:
        return rect(784, 13, 34, 34);
    case Redo:
        return rect(820, 13, 34, 34);
    case Setup:
        return rect(867, 13, 34, 34);
    case Add:
        return rect(138, 425, 34, 34);
    case Record:
        return rect(176, 425, 134, 34);
    case Dictate:
        return rect(700, 424, 36, 36);
    case Send:
        return rect(744, 423, 38, 38);
    case Presets:
        return rect(29, 499, 210, 36);
    case More:
        return rect(308, 501, 32, 32);
    case Lower:
        return rect(31, 612, 31, 26);
    case Raise:
        return rect(31, 546, 31, 26);
    case Keyboard:
        return rect(157, 546, 731, 88);
    case PageDown:
        return rect(781, 206, 30, 26);
    case PageUp:
        return rect(851, 206, 30, 26);
    case FirstParameter + Bend:
        return rect(73, 546, 33, 88);
    case FirstParameter + Wheel:
        return rect(111, 546, 33, 88);
    case FirstParameter + Dry:
        return rect(597, 504, 63, 26);
    case FirstParameter + Master:
        return rect(734, 499, 155, 36);
    case Close:
        return rect(651, 163, 32, 32);
    case Connect:
        return rect(258, 383, 235, 39);
    case Check:
        return rect(503, 383, 155, 39);
    case Docs:
        return rect(254, 444, 190, 26);
    case CopyCommand:
        return rect(255, 332, 407, 36);
    case Apply:
        return rect(658, 508, 123, 36);
    case Cancel:
        return rect(133, 508, 103, 36);
    default:
        return NSZeroRect;
    }
}
inline NSRect composer(bool attached = false) {
    return attached ? rect(123, 277, 674, 198) : rect(123, 336, 674, 139);
}
inline NSRect controlBox(int index, int count) {
    if (count <= 0) return NSZeroRect;
    int rows = count <= 4 ? 1 : 2;
    int cols = rows == 1 ? count : (count + 1) / 2;
    int start = index >= cols ? cols : 0;
    int n = start ? count - cols : cols;
    double w = 854. / n;
    return rect(33 + (index - start) * w, (rows == 1 ? 253 : 235) + (start ? 122 : 0), w,
                rows == 1 ? 190 : 119);
}

inline void chatActivity(NSRect bounds, double angle) {
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform* turn = NSAffineTransform.transform;
    [turn translateXBy:NSMidX(bounds) yBy:NSMidY(bounds)];
    [turn rotateByDegrees:angle];
    [turn concat];
    for (int k = 0; k < 26; ++k) {
        double u = k / 26.;
        double start = (u * .77 - .16) * 2 * std::numbers::pi;
        double end = ((u + 1. / 26.) * .77 - .16) * 2 * std::numbers::pi;
        line({7 * std::cos(start), 7 * std::sin(start)}, {7 * std::cos(end), 7 * std::sin(end)},
             [tint(u) colorWithAlphaComponent:.12 + .88 * u], 1.9);
    }
    [NSGraphicsContext restoreGraphicsState];
}
inline void shell(bool instrument, int hover, bool undo, bool redo, bool working = false, double phase = 0) {
    gradient(rect(0, 0, W, H), 0, rgb(0x40344f), rgb(0x231f2b), 87);
    fill(rect(10, 60, W - 20, H - 70), 18, rgb(0x131316));
    rim(rect(10, 60, W - 20, H - 70), 18, white(.045));
    if (hover == About) fill(box(About), 14, white(.075));
    logo(rect(25, 15, 24, 30), hover == About ? accent() : ink());
    label(@"SYNTHALL", rect(59, 12, 150, 36), 16, 770, ink(), NSTextAlignmentLeft, .35);
    fill(rect(342, 10, 236, 40), 20, rgb(0x100f16, .45));
    for (int i = 0; i < 2; ++i) {
        int id = i ? InstrumentTab : Chat;
        NSRect b = box(id);
        bool active = instrument == bool(i);
        if (active || hover == id) fill(b, 16, active ? ink() : white(.06));
        NSColor* c = active ? rgb(0x1b1820) : white(.78);
        if (!i && instrument && working)
            chatActivity(rect(b.origin.x + 12, 14, 24, 32), phase * 240 - 12 * std::sin(phase * 3));
        else
            icon(i ? @"slider.horizontal.3" : @"bubble.left", rect(b.origin.x + 12, 14, 24, 32), c, 16);
        label(i ? @"Instrument" : @"Chat", rect(b.origin.x + 41, 14, b.size.width - 41, 32), 13.6, 620, c);
    }
    for (int id : {Undo, Redo, Setup}) {
        if (hover == id) fill(box(id), 14, white(.09));
        bool enabled = id == Undo ? undo : id == Redo ? redo : true;
        icon(id == Undo   ? @"arrow.uturn.backward"
             : id == Redo ? @"arrow.uturn.forward"
                          : @"gearshape",
             box(id), white(enabled ? .84 : .29), id == Setup ? 19 : 17);
    }
}

// A larger, optically shaded version of the five strokes in the wordmark.
inline void crystal(double phase) {
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform* tr = [NSAffineTransform transform];
    [tr translateXBy:W * .5 yBy:145];
    [tr rotateByDegrees:12];
    [tr concat];
    NSGradient* halo =
        [[NSGradient alloc] initWithStartingColor:rgb(0xa487e0, .2) endingColor:rgb(0x9b7eff, 0)];
    [halo drawFromCenter:{0, 0} radius:4 toCenter:{0, 0} radius:78 options:0];
    double light = .5 - .66 * std::cos(phase * 1.27);
    for (int j = 0; j < 5; ++j) {
        [NSGraphicsContext saveGraphicsState];
        double f = j * .25;
        double h[] = {42, 74, 106, 74, 42};
        double rise[] = {12, 12, 0, -12, -12};
        double x = (j - 2) * 21.4, y = rise[j] + 1.45 * std::sin(phase * 1.6 + j * .74), width = 14.4,
               height = h[j];
        double angle[] = {18.4, 10.6, 7.4, 10.6, 18.4};
        NSAffineTransform* tilt = [NSAffineTransform transform];
        [tilt translateXBy:x yBy:y];
        [tilt rotateByDegrees:angle[j] - 12 + .65 * std::sin(phase * 1.2 + j)];
        [tilt translateXBy:-x yBy:-y];
        [tilt concat];
        NSRect b = rect(x - width * .5, y - height * .5, width, height);
        NSColor* tone = tint(f);
        NSColor* deep = [tone blendedColorWithFraction:.6 ofColor:rgb(0x27163d)];
        NSColor* opposite = tint(1 - f);
        NSColor* core = [tone blendedColorWithFraction:.21 ofColor:rgb(0x28223f)];
        double lit = std::exp(-std::pow((f - light) * 3.25, 2));
        NSShadow* shadow = [NSShadow new];
        shadow.shadowColor = [tone colorWithAlphaComponent:.26 + .17 * lit];
        shadow.shadowBlurRadius = 14 + 4 * lit;
        shadow.shadowOffset = NSMakeSize(0, 0);
        [shadow set];
        fill(b, width * .5, [tone colorWithAlphaComponent:.82]);
        [[NSShadow new] set];
        [rounded(b, width * .5) addClip];
        auto* g = [[NSGradient alloc]
            initWithColorsAndLocations:[tone blendedColorWithFraction:.65 ofColor:ink()], 0., tone, .08, deep,
                                       .21, core, .44, [tone blendedColorWithFraction:.2 ofColor:ink()], .71,
                                       [opposite blendedColorWithFraction:.2 ofColor:ink()], .88, deep, 1.,
                                       nil];
        [g drawInRect:b angle:0];
        auto* reflection = [[NSGradient alloc]
            initWithColorsAndLocations:white(.84), 0., [tone colorWithAlphaComponent:.16], .12,
                                       rgb(0x191127, .12), .33, [tint(.86) colorWithAlphaComponent:.36], .58,
                                       [opposite colorWithAlphaComponent:.3], .79, white(.81), 1., nil];
        [reflection drawInRect:b angle:83];
        for (int k = 0; k < 14; ++k) {
            double q = k / 13.;
            auto* stripe = [NSBezierPath bezierPath];
            double u = x + (q - .5) * width;
            [stripe moveToPoint:{u, y - height * .5}];
            [stripe curveToPoint:{u, y + height * .5}
                   controlPoint1:{u - 2 + 5 * q, y - height * .15}
                   controlPoint2:{u + 3 - 6 * q, y + height * .24}];
            stripe.lineWidth = .39;
            [white(.13 + .28 * std::pow(2 * q - 1, 2)) setStroke];
            [stripe stroke];
        }
        NSGradient* glint =
            [[NSGradient alloc] initWithStartingColor:white(.38 + .41 * lit) endingColor:white(0)];
        NSPoint center = {x - 4, y - height * .19 + std::sin(phase + j) * 7};
        [glint drawFromCenter:center radius:0 toCenter:center radius:height * .27 options:0];
        rim(b, width * .5, white(.68), .85);
        rim(NSInsetRect(b, 1.55, 1.55), width * .5 - 1.55, white(.31), .55);
        [NSGraphicsContext restoreGraphicsState];
    }
    [NSGraphicsContext restoreGraphicsState];
}

inline void home(int hover, double phase, bool attachments, NSArray* entries) {
    crystal(phase);
    centered(@"What do you want to play?", rect(70, 205, 780, 42), 28, 610, ink(), -.9);
    centered(@"Describe a sound, drop a one-shot or add an image.", rect(70, 248, 780, 24), 14.5, 440,
             muted());
    if (attachments) return;
    for (int i = 0; i < 3; ++i) {
        auto r = suggestionBox(entries, i);
        fill(r, 16, white(hover == Prompt1 + i ? .10 : .045));
        rim(r, 16, white(.065));
        icon(entries[i][@"icon"], rect(r.origin.x + 14, r.origin.y, 20, 32), tint(.06 + i * .43), 16);
        label(entries[i][@"title"], rect(r.origin.x + 42, r.origin.y, r.size.width - 54, 32), 13, 540,
              white(.84));
    }
}
inline void input(int hover, bool empty, bool busy, bool recording, bool focus, bool recordingVoice,
                  bool attached = false, bool audioFile = false, bool steering = false) {
    auto c = composer(attached);
    gradient(c, 22, rgb(0x29282f), rgb(0x232329));
    rim(c, 22, focus ? rgb(0xc9b1ff, .42) : white(.13));
    if (empty) {
        NSString* hint = attached   ? (audioFile ? @"Send to recreate, or describe a change"
                                                 : @"Send for inspiration, or describe a sound")
                         : steering ? @"Add a detail while I work"
                                    : @"Describe a sound or ask for a change";
        label(hint, rect(146, 351, 601, 26), 16, 430, white(.45));
    }
    for (int i : {Add, Dictate})
        if (hover == i) fill(box(i), 16, white(.085));
    icon(@"plus", box(Add), white(steering ? .25 : .88), 19);
    if (recording) {
        fill(rect(187, 437, 10, 10), 2, rgb(0xff837b));
        label(recordingVoice ? @"Stop dictation" : @"Stop recording", rect(206, 425, 165, 34), 13, 550,
              rgb(0xff9c96));
    }
    if (steering) {
        fill(box(StopDesign), 18, white(hover == StopDesign ? .18 : .085));
        fill(NSInsetRect(box(StopDesign), 12, 12), 2.5, white(.87));
    } else if (!recording)
        icon(@"mic", box(Dictate), white(.87), 20);
    fill(box(Send), 19, hover == Send ? accent() : ink());
    if ((busy && !steering) || recording)
        fill(NSInsetRect(box(Send), 12, 12), 3, rgb(0x1e1925));
    else
        icon(@"arrow.up", box(Send), rgb(0x211e28), 21, NSFontWeightBold);
}
} // namespace look

namespace look {
inline int whiteKey(int index) {
    static const int offset[] = {0, 2, 4, 5, 7, 9, 11};
    return index / 7 * 12 + offset[index % 7];
}
inline NSRect keyRect(int i, bool black) {
    auto r = box(Keyboard);
    double w = r.size.width / 22;
    if (black) return rect(r.origin.x + (i + 1) * w - w * .32, r.origin.y - 1, w * .64, 55);
    return rect(r.origin.x + i * w + .6, r.origin.y, w - 1.2, r.size.height);
}
inline void keyboard(NSDictionary* state, const Values& v, int hover, int root, const bool* pressed,
                     float level, int count, NSString* activity = nil) {
    line({32, 490}, {888, 490}, white(.065));
    for (int i : {Presets, Fresh, More, Raise, Lower, QuickSave})
        if (i == hover) fill(box(i), 10, white(.07));
    bool silent = [state[@"empty"] boolValue];
    icon(silent ? @"tray" : @"waveform.path", rect(34, 500, 28, 34), accent(), 20);
    label(silent ? @"Presets" : state[@"name"], rect(69, 499, 143, 36), 14.5, 620, ink());
    icon(@"chevron.down", rect(209, 499, 24, 36), muted(), 13);
    icon(@"plus", box(Fresh), hover == Fresh ? ink() : white(.77), 17);
    icon(@"ellipsis", box(More), white(.66), 17);
    int voices = silent ? 0 : [state[@"performance"][0] intValue];
    NSString* poly = voices == 1 ? @"Mono" : [NSString stringWithFormat:@"%d voices", voices];
    if (state[@"rootKey"] && !count) {
        int key = [state[@"rootKey"] intValue];
        NSArray* names = @[ @"C", @"C#", @"D", @"D#", @"E", @"F", @"F#", @"G", @"G#", @"A", @"A#", @"B" ];
        poly = [NSString stringWithFormat:@"%@   /   Root %@%d", poly, names[key % 12], key / 12 - 1];
    }
    if (activity.length)
        centered(activity, rect(373, 500, 218, 34), 11.4, 550, accent());
    else if (!silent)
        centered(count > 0 ? [NSString stringWithFormat:@"%d / %d active", count, voices] : poly,
                 rect(366, 500, 188, 34), 12, 510, white(.46));
    bool dry = v[Dry] >= .5f;
    auto dryRect = box(FirstParameter + Dry);
    fill(dryRect, 13, dry ? accent() : white(hover == FirstParameter + Dry ? .13 : .062));
    centered(@"Dry", dryRect, 12.2, 590, dry ? rgb(0x19171d) : white(.73));
    icon(@"speaker.wave.2", rect(688, 501, 35, 32), white(.7), 19);
    auto master = box(FirstParameter + Master);
    NSRect slider = rect(master.origin.x, 515, 99, 4);
    fill(slider, 2, white(.14));
    fill(rect(slider.origin.x, slider.origin.y, slider.size.width * v[Master], 4), 2, accent());
    fill(rect(slider.origin.x + slider.size.width * v[Master] - 5, 512, 10, 10), 5, ink());
    if (level > .001)
        fill(rect(slider.origin.x, 522, slider.size.width * std::min(1.f, level), 2), 1, tint(.15));
    label([NSString stringWithFormat:@"%d%%", int(std::round(v[Master] * 100))], rect(841, 499, 45, 36), 12.5,
          580, white(.76), NSTextAlignmentRight);
    fill(rect(30, 546, 33, 88), 9, white(.055));
    icon(@"chevron.up", box(Raise), muted(), 13);
    icon(@"chevron.down", box(Lower), muted(), 13);
    centered([NSString stringWithFormat:@"C%d", root / 12 - 1], rect(29, 577, 35, 25), 12, 590, ink());
    for (int i : {Bend, Wheel}) {
        NSRect r = box(FirstParameter + i);
        gradient(r, 8, rgb(0x28272d), rgb(0x1c1c21));
        rim(r, 8, white(.055));
        for (int k = 0; k < 9; ++k)
            line({r.origin.x + 9, r.origin.y + 9 + 6. * k}, {r.origin.x + 24, r.origin.y + 9 + 6. * k},
                 white(.13));
        double y = r.origin.y + 58 - 50 * v[i];
        fill(rect(r.origin.x + 6, y - 2, 21, 4), 2, i == Wheel ? accent() : white(.85));
        centered(i == Bend ? @"PB" : @"MW", rect(r.origin.x, 610, 33, 20), 9, 640, white(.55));
    }
    for (bool black : {false, true})
        for (int i = 0; i < 22; ++i) {
            if (black && (i == 21 || whiteKey(i + 1) - whiteKey(i) != 2)) continue;
            int key = root + whiteKey(i) + black;
            bool down = key <= 127 && pressed[key];
            auto r = keyRect(i, black);
            if (black) {
                fill(NSOffsetRect(r, 0, 2), 4, rgb(0, .36));
                gradient(r, 4, down ? rgb(0x9470b7) : rgb(0x15151a), down ? accent() : rgb(0x2e2d34));
                rim(r, 4, rgb(0x09090d), 1.5);
                line({r.origin.x + 4, NSMaxY(r) - 5}, {NSMaxX(r) - 4, NSMaxY(r) - 5}, white(.16));
                if (state[@"rootKey"] && key == [state[@"rootKey"] intValue])
                    fill(rect(NSMidX(r) - 4, NSMaxY(r) - 12, 8, 3), 1.5, accent());
            } else {
                gradient(r, 5, down ? rgb(0x9c77c1) : rgb(0xc2c0cb), down ? accent() : rgb(0xeeeef2));
                fill(rect(r.origin.x + 2, NSMaxY(r) - 3, r.size.width - 4, 2), 1, rgb(0x030303, .14));
                if (state[@"rootKey"] && key == [state[@"rootKey"] intValue])
                    fill(rect(NSMidX(r) - 6, NSMaxY(r) - 5, 12, 2.5), 1.25, rgb(0x7449b9));
                if (key % 12 == 0)
                    centered([NSString stringWithFormat:@"C%d", key / 12 - 1],
                             rect(r.origin.x, 610, r.size.width, 17), 10, 640, rgb(0x54515e, .7));
            }
        }
}

inline void arc(NSPoint center, double r, double start, double end, NSColor* col, double width) {
    NSBezierPath* path = [NSBezierPath bezierPath];
    [path appendBezierPathWithArcWithCenter:center radius:r startAngle:start endAngle:end clockwise:NO];
    path.lineCapStyle = NSLineCapStyleRound;
    path.lineWidth = width;
    [col setStroke];
    [path stroke];
}

inline NSImage* cover(NSString* encoded) {
    if (!encoded.length) return nil;
    static NSCache<NSString*, NSImage*>* cache = [] {
        NSCache* result = [NSCache new];
        result.countLimit = 12;
        return result;
    }();
    if (NSImage* hit = [cache objectForKey:encoded]) return hit;
    NSData* compressed = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
    NSImage* picture = compressed ? [[NSImage alloc] initWithData:compressed] : nil;
    if (picture && picture.size.width > 0 && picture.size.height > 0)
        [cache setObject:picture forKey:encoded];
    return picture;
}

inline void artTile(NSDictionary* entry, NSRect bounds, int index) {
    [NSGraphicsContext saveGraphicsState];
    [rounded(bounds, 8) addClip];
    if (auto* art = cover(entry[@"art"])) {
        double s = std::max(bounds.size.width / art.size.width, bounds.size.height / art.size.height);
        double w = s * art.size.width, h = s * art.size.height;
        [art drawInRect:rect(NSMidX(bounds) - w * .5, NSMidY(bounds) - h * .5, w, h)
                  fromRect:NSZeroRect
                 operation:NSCompositingOperationSourceOver
                  fraction:1
            respectFlipped:YES
                     hints:nil];
    } else {
        gradient(bounds, 8, rgb(0x393344), rgb(0x171720), 45);
        ribbon(NSInsetRect(bounds, 0, 1), index * .55, false);
    }
    [NSGraphicsContext restoreGraphicsState];
    rim(bounds, 8, white(.08));
}
inline void shimmer(NSRect r, double phase) {
    double dx = .5 - .68 * std::cos(phase * 1.27);
    for (int i = 0; i < 5; ++i) {
        double f = i / 4.;
        double k = std::exp(-std::pow((dx - f) * 3.5, 2));
        NSColor* base = [rgb(0x9085b4) blendedColorWithFraction:.51 + .47 * k ofColor:tint(f)];
        NSColor* lit = [base blendedColorWithFraction:.86 * k ofColor:ink()];
        double h[] = {9, 16, 23, 16, 9}, y[] = {1, 2, 0, -2, -1};
        double x = NSMidX(r) - 9.4 + i * 4.7;
        double cy = NSMidY(r) + y[i];
        double a = h[i] * .5;
        if (k > .02) {
            line({x - 1.5, cy + a}, {x + 1.5, cy - a}, [lit colorWithAlphaComponent:.06 * k], 8);
            line({x - 1.5, cy + a}, {x + 1.5, cy - a}, [lit colorWithAlphaComponent:.18 * k], 4.5);
        }
        line({x - 1.5, cy + a}, {x + 1.5, cy - a}, lit, 2.8);
    }
}

inline void hero(NSRect top, NSDictionary* patch, const float* wave, double phase) {
    fill(top, 15, rgb(0x24212e));
    NSImage* art = cover(patch[@"art"]);
    if (art && art.size.width && art.size.height) {
        [NSGraphicsContext saveGraphicsState];
        [rounded(top, 15) addClip];
        NSRect image = rect(326, top.origin.y, 566, top.size.height);
        double scale = std::max(image.size.width / art.size.width, image.size.height / art.size.height);
        double w = scale * art.size.width, h = scale * art.size.height;
        [art drawInRect:rect(NSMaxX(top) - w, NSMidY(top) - h * .5, w, h)
                  fromRect:NSZeroRect
                 operation:NSCompositingOperationSourceOver
                  fraction:1
            respectFlipped:YES
                     hints:nil];
        gradient(rect(28, 77, 323, 133), 0, rgb(0x24212e), rgb(0x24212e), 0);
        NSGradient* fade = [[NSGradient alloc]
            initWithColorsAndLocations:rgb(0x24212e), 0., rgb(0x24212e, .94), .16, rgb(0x24212e, .50), .52,
                                       rgb(0x24212e, 0), 1., nil];
        [fade drawInRect:rect(350, 77, 251, 133) angle:0];
        [NSGraphicsContext restoreGraphicsState];
    } else {
        ribbon(rect(392, 78, 487, 131), phase, true, wave);
    }
}

inline void instrument(NSDictionary* patch, const Values& v, int page, int hover, const float* wave,
                       double phase) {
    if ([patch[@"empty"] boolValue]) {
        crystal(phase);
        centered(@"No sound yet", rect(195, 213, 530, 41), 26, 680, ink(), -.55);
        centered(@"Describe a sound in Chat or open a saved preset.", rect(150, 266, 620, 24), 14.5, 480,
                 muted());
        fill(box(StartDesign), 19, hover == StartDesign ? accent() : ink());
        centered(@"Create a sound", box(StartDesign), 14, 620, rgb(0x1b1820));
        return;
    }
    auto top = rect(28, 77, 864, 133);
    hero(top, patch, wave, phase);
    label(patch[@"name"], rect(51, 96, 353, 42), 29, 650, ink(), NSTextAlignmentLeft, -.9);
    label(patch[@"about"], rect(52, 138, 344, 25), 13.4, 440, white(.65));
    double pos = 51;
    for (NSString* tag in patch[@"tags"]) {
        double width =
            std::ceil([tag sizeWithAttributes:@{NSFontAttributeName : font(11.5, 560)}].width) + 20;
        if (pos + width > 408) break;
        NSRect r = rect(pos, 171, width, 23);
        fill(r, 11.5, rgb(0xd4c0fa, .095));
        centered(tag, r, 11.5, 560, rgb(0xdecafc));
        pos += width + 6;
    }
    NSArray* controls = patch[@"controls"];
    int total = int(controls.count);
    int visible = std::min(8, total - page * 8);
    if (total > 8) {
        icon(@"chevron.left", box(PageDown), muted(), 12);
        icon(@"chevron.right", box(PageUp), muted(), 12);
        centered([NSString stringWithFormat:@"%d / %d", page + 1, (total + 7) / 8], rect(810, 206, 42, 26),
                 11, 560, muted());
    }
    for (int i = 0; i < visible; ++i) {
        auto r = controlBox(i, visible);
        int slot = i + page * 8;
        NSDictionary* c = controls[slot];
        float value = v[slot];
        NSColor* color = tint((i % 4) / 3.);
        if (hover == FirstParameter + slot) fill(NSInsetRect(r, 6, 1), 13, white(.044));
        NSPoint mid = center(r);
        mid.y -= 9;
        NSRect block = rect(mid.x - 74, mid.y - 37, 148, 74);
        if ([c[@"kind"] isEqual:@"knob"]) {
            arc(mid, 30, 135, 405, white(.125), 4);
            if (value > 0) arc(mid, 30, 135, 135 + 270 * value, color, 4);
            gradient(rect(mid.x - 24, mid.y - 24, 48, 48), 24, rgb(0x36353c), rgb(0x242429));
            rim(rect(mid.x - 24, mid.y - 24, 48, 48), 24, white(.085));
            double rad = (135 + 270 * value) * tau / 360;
            line({mid.x + 14 * std::cos(rad), mid.y + 14 * std::sin(rad)},
                 {mid.x + 20 * std::cos(rad), mid.y + 20 * std::sin(rad)}, ink(), 2);
            centered([NSString stringWithFormat:@"%d", int(std::round(value * 100))], block, 12.5, 600,
                     white(.9));
        } else if ([c[@"kind"] isEqual:@"switch"]) {
            fill(rect(mid.x - 27, mid.y - 13, 54, 26), 13, value >= .5 ? color : white(.14));
            fill(rect(mid.x - 23 + (value >= .5 ? 28 : 0), mid.y - 9, 18, 18), 9,
                 value >= .5 ? rgb(0x28242c) : ink());
        } else {
            centered([NSString stringWithFormat:@"%d%%", int(std::round(value * 100))],
                     NSOffsetRect(block, 0, -9), 13, 550, color);
            fill(rect(mid.x - 59, mid.y + 11, 118, 5), 2.5, white(.125));
            fill(rect(mid.x - 59, mid.y + 11, 118 * value, 5), 2.5, color);
            fill(rect(mid.x - 65 + value * 118, mid.y + 7.5, 12, 12), 6, ink());
        }
        centered(c[@"name"], rect(r.origin.x, mid.y + 35, r.size.width, 22), 13, 540, white(.83));
    }
}
} // namespace look
