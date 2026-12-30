#pragma once
#include "Look.hpp"
#import <Accelerate/Accelerate.h>

namespace look {
inline void button(int id, int hover, NSString* text, bool primary = false) {
    NSRect r = box(id);
    fill(r, 11, primary ? (hover == id ? accent() : ink()) : white(hover == id ? .125 : .07));
    centered(text, r, 13.2, 620, primary ? rgb(0x18161e) : ink());
}

inline void overlay() {
    fill(rect(0, 0, W, H), 0, rgb(0x06060c, .68));
}

inline void aboutPanel(int hover, double phase) {
    overlay();
    NSRect r = rect(282, 214, 356, 226);
    gradient(r, 23, rgb(0x302b3c), rgb(0x1b1b22), 86);
    rim(r, 23, white(.12));
    shimmer(rect(439, 233, 42, 32), phase);
    centered(@"SYNTHALL", rect(323, 274, 274, 32), 22, 760, ink(), .35);
    centered([NSString stringWithFormat:@"Version %s", SYNTHALL_VERSION], rect(315, 308, 290, 22), 12, 520,
             muted());
    centered(@"Made by @vladikbek", rect(309, 335, 302, 22), 14, 540, white(.86));
    fill(box(OpenRepo), 13, white(hover == OpenRepo ? .15 : .07));
    centered(@"View on GitHub", rect(358, 374, 184, 36), 13, 570, accent());
    icon(@"arrow.up.right", rect(507, 374, 38, 36), accent(), 13);
    if (hover == DismissAbout) fill(box(DismissAbout), 15, white(.09));
    icon(@"xmark", box(DismissAbout), muted(), 14);
}

inline void confirmReset(int hover) {
    overlay();
    auto panel = rect(261, 228, 398, 210);
    gradient(panel, 22, rgb(0x2b2934), rgb(0x1c1b22));
    rim(panel, 22, white(.12));
    label(@"Start a new sound?", rect(293, 252, 342, 38), 21, 650, ink(), NSTextAlignmentLeft, -.35);
    label(@"This clears the chat and current sound.", rect(294, 304, 338, 21), 14, 470, white(.77));
    label(@"Saved presets stay in your library.", rect(294, 326, 338, 21), 14, 470, white(.77));
    button(Keep, hover, @"Cancel");
    button(ConfirmFresh, hover, @"New sound", true);
}

inline void setupPanel(NSDictionary* status, int hover, bool checking) {
    overlay();
    auto panel = rect(224, 146, 472, 364);
    gradient(panel, 22, rgb(0x2a2833), rgb(0x1c1b21));
    rim(panel, 22, white(.11));
    if (hover == Close) fill(box(Close), 16, white(.08));
    icon(@"xmark", box(Close), muted(), 15);
    NSString* state = status[@"status"];
    bool connected = [state isEqual:@"connected"];
    bool missing = [state isEqual:@"missing"];
    bool login = [state isEqual:@"login"];
    label(@"ChatGPT connection", rect(257, 173, 370, 34), 22, 650, ink(), NSTextAlignmentLeft, -.45);
    label(@"Codex CLI connects sound design to your subscription.", rect(258, 211, 416, 23), 13.5, 460,
          white(.67));
    label(@"Playback and saved patches work offline.", rect(258, 234, 416, 23), 13.5, 460, white(.67));
    fill(rect(256, 274, 406, 48), 12, white(.055));
    icon(checking    ? @"clock"
         : connected ? @"checkmark.circle"
                     : @"exclamationmark.circle",
         rect(267, 274, 30, 48), connected ? rgb(0x97dfc4) : accent(), 19);
    NSString* title = checking    ? @"Checking Codex"
                      : connected ? @"ChatGPT connected"
                      : missing   ? @"Install Codex CLI"
                      : login     ? @"Sign in with ChatGPT"
                                  : @"Connection unavailable";
    label(title, rect(305, 274, 340, 48), 14.2, 610, ink());
    if (connected) {
        NSString* line = [status[@"audio"] boolValue] && [status[@"image"] boolValue]
                             ? @"Text, image, audio and dictation are available."
                             : @"Text is ready. Some attachments are unavailable.";
        label(line, rect(258, 332, 412, 36), 13, 490, white(.72));
    } else if (missing || login) {
        fill(box(CopyCommand), 8, white(hover == CopyCommand ? .1 : .055));
        label(missing ? @"Copy install command for Terminal" : @"Copy codex login for Terminal",
              rect(268, 332, 355, 36), 12.8, 520, white(.78));
        icon(@"doc.on.doc", rect(622, 332, 35, 36), muted(), 15);
    } else {
        label(checking ? @"This takes a few seconds." : status[@"error"], box(CopyCommand), 12.5, 450,
              muted());
    }
    button(Connect, hover,
           connected ? @"Done"
           : missing ? @"Open install guide"
           : login   ? @"Sign in with ChatGPT"
                     : @"Try again",
           true);
    button(Check, hover, connected ? @"Check again" : @"Check setup");
    label(@"Codex setup guide", box(Docs), 12.5, 520, accent());
    icon(@"arrow.up.right", rect(363, 444, 19, 26), accent(), 13);
}

inline void codePanel(int hover, bool busy) {
    overlay();
    fill(rect(109, 83, 702, 481), 21, rgb(0x211f29));
    rim(rect(109, 83, 702, 481), 21, white(.12));
    label(@"Python patch", rect(134, 100, 210, 32), 19, 650, ink());
    label(@"Edits are checked before playback.", rect(338, 100, 444, 32), 12.5, 480, muted(),
          NSTextAlignmentRight);
    fill(rect(130, 144, 660, 349), 13, rgb(0x121215));
    button(Apply, hover, busy ? @"Checking" : @"Apply", true);
    button(Cancel, hover, @"Cancel");
}

inline void outgoingBubble(NSRect frame) {
    // Three rounded corners and a short corner at the sender's edge.
    auto x = NSMinX(frame), y = NSMinY(frame), w = NSMaxX(frame), h = NSMaxY(frame);
    double r = std::min(16., frame.size.width * .45);
    NSBezierPath* p = [NSBezierPath bezierPath];
    [p moveToPoint:{x + r, y}];
    [p appendBezierPathWithArcFromPoint:{w, y} toPoint:{w, h} radius:r];
    [p appendBezierPathWithArcFromPoint:{w, h} toPoint:{x, h} radius:4];
    [p appendBezierPathWithArcFromPoint:{x, h} toPoint:{x, y} radius:r];
    [p appendBezierPathWithArcFromPoint:{x, y} toPoint:{w, y} radius:r];
    [p closePath];
    [rgb(0x35323f) setFill];
    [p fill];
}

inline NSRect attachment(NSArray* items, int index) {
    CGFloat x = 140;
    int images = 0;
    for (NSDictionary* item in items)
        if (item[@"image"]) ++images;
    CGFloat audioWidth = std::min(216., (644 - images * 69.) / std::max(1, int(items.count) - images) - 8);
    for (int i = 0; i < index; ++i)
        x += (items[i][@"image"] ? 61. : audioWidth) + 8;
    return rect(x, 289, items[index][@"image"] ? 61. : audioWidth, 51);
}
inline NSRect removeAttachment(NSRect r) {
    return rect(NSMaxX(r) - 13, r.origin.y - 5, 19, 19);
}
inline void mediaThumb(NSDictionary* item, NSRect r) {
    if (item[@"image"]) {
        artTile(@{@"art" : item[@"image"]}, r, 0);
    } else {
        fill(r, 10, rgb(0x37343f));
        rim(r, 10, white(.07));
        NSArray* levels = item[@"levels"];
        if (!levels) levels = item[@"reference"][@"levels"];
        for (int k = 0; k < 16; ++k) {
            double h = std::max(1.5, 12 * std::sqrt([levels[k] doubleValue]));
            double x = r.origin.x + 10 + k * 1.85;
            line({x, NSMidY(r) - h}, {x, NSMidY(r) + h}, tint(k / 15.), 1.24);
        }
        label(item[@"label"], rect(r.origin.x + 48, r.origin.y + 6, r.size.width - 60, 21), 12.2, 560, ink());
        double length = item[@"duration"] ? [item[@"duration"] doubleValue]
                                          : [item[@"reference"][@"duration"] doubleValue];
        label([NSString stringWithFormat:@"%.2f s", length],
              rect(r.origin.x + 48, r.origin.y + 26, r.size.width - 58, 18), 11.2, 500, muted());
    }
}
inline void files(NSArray* items, int hover) {
    for (int i = 0; i < int(items.count); ++i) {
        NSRect r = attachment(items, i);
        mediaThumb(items[i], r);
        NSRect close = removeAttachment(r);
        fill(close, 9.5, hover == FirstFile + i ? ink() : rgb(0x4b4954));
        rim(close, 9.5, white(.16));
        icon(@"xmark", close, hover == FirstFile + i ? rgb(0x1b1921) : ink(), 10, NSFontWeightSemibold);
    }
}

constexpr int FirstCard = 1024;
inline double drawFeed(NSArray* history, double scroll, bool files, double phase, NSString* pending,
                       int hover, int stage, NSMutableArray* hits, double fraction = .4) {
    CGFloat left = 135, right = 785;
    NSRect clip = rect(118, 60, 680, files ? 209 : 269);
    [NSGraphicsContext saveGraphicsState];
    [rounded(clip, 8) addClip];
    double y = NSMaxY(clip) + scroll;
    if (pending) {
        y -= stage ? 100 : 52;
        shimmer(rect(left - 2, y + 3, 40, 36), phase);
        label(pending, rect(left + 48, y, 550, 42), 15, 570, ink());
        if (stage) {
            NSArray* steps = stage > 0 ? @[ @"Listen", @"Design", @"Test", @"Compare" ]
                                       : @[ @"Design", @"Test", @"Review" ];
            stage = std::abs(stage);
            for (int i = 0; i < int(steps.count); ++i) {
                NSRect track = rect(left + 49 + i * 83, y + 53, 76, 3);
                fill(track, 1.5, white(.105));
                if (fraction > i) {
                    track.size.width *= std::clamp(fraction - i, .01, 1.);
                    fill(track, 1.5, tint(i / 3.));
                }
                label(steps[i], rect(track.origin.x, y + 60, 80, 22), 11.5, 540,
                      i == stage - 1 ? accent() : white(i < stage ? .68 : .38));
            }
        }
    }
    int position = int(history.count);
    NSMutableParagraphStyle* lineStyle = [NSMutableParagraphStyle new];
    lineStyle.lineSpacing = 3;
    NSDictionary* attrs = @{
        NSFontAttributeName : font(15, 460),
        NSForegroundColorAttributeName : ink(),
        NSParagraphStyleAttributeName : lineStyle
    };
    auto options = NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading;
    for (NSDictionary* message in history.reverseObjectEnumerator) {
        --position;
        NSDictionary* patch = message[@"patch"];
        if (patch) {
            NSRect card = rect(left + 44, y - 65, 359, 53);
            if (NSIntersectsRect(card, clip)) {
                [hits addObject:@{
                    @"index" : @(position),
                    @"frame" : [NSValue valueWithRect:NSIntersectionRect(card, clip)]
                }];
                fill(card, 14, white(hover == FirstCard + position ? .12 : .063));
                rim(card, 14, white(.065));
                artTile(patch, rect(card.origin.x + 8, card.origin.y + 7, 69, 39), position);
                label(patch[@"name"], rect(card.origin.x + 90, card.origin.y + 5, 220, 23), 14.5, 640, ink());
                NSString* summary =
                    [NSString stringWithFormat:@"%lu controls", (unsigned long)[patch[@"controls"] count]];
                label(summary, rect(card.origin.x + 90, card.origin.y + 27, 190, 19), 12, 480, muted());
                icon(@"arrow.up.right", rect(NSMaxX(card) - 47, card.origin.y, 42, card.size.height),
                     accent(), 17);
            }
            y = card.origin.y - 14;
        }
        bool mine = [message[@"role"] isEqual:@"user"];
        NSString* text = message[@"text"];
        NSValue* cached = message[@"bounds"];
        NSRect b =
            cached
                ? cached.rectValue
                : [text boundingRectWithSize:NSMakeSize(526, CGFLOAT_MAX) options:options attributes:attrs];
        if (!cached && [message isKindOfClass:NSMutableDictionary.class])
            ((NSMutableDictionary*)message)[@"bounds"] = [NSValue valueWithRect:b];
        double w = std::min(530., std::ceil(b.size.width) + 4), h = std::ceil(b.size.height) + 4;
        y -= h + (mine ? 22 : 6);
        if (y < NSMaxY(clip) && y + h + 30 >= NSMinY(clip)) {
            double inset = mine && message[@"id"] ? 21 : 0;
            if (mine) {
                outgoingBubble(rect(right - w - 28 - inset, y, w + 28 + inset, h + 20));
                if (inset > 0) {
                    bool seen = [message[@"received"] boolValue];
                    auto c = seen ? rgb(0xc9b1ff) : white(.51);
                    for (int j = 0; j < (seen ? 2 : 1); ++j) {
                        double x = right - 24 + j * 4.5, mid = y + h + 5;
                        line({x, mid}, {x + 3, mid + 2.8}, c, 1.35);
                        line({x + 3, mid + 2.8}, {x + 8.4, mid - 3.7}, c, 1.35);
                    }
                }
            } else
                logo(rect(left + 4, y + 1, 24, 22), accent());
            [text drawWithRect:rect(mine ? right - w - 12 - inset : left + 44, y + (mine ? 12 : 1), w, h)
                       options:options
                    attributes:attrs];
        }
        if ([message[@"attachments"] count]) {
            CGFloat edge = right;
            y -= 57;
            for (NSDictionary* item in [message[@"attachments"] reverseObjectEnumerator]) {
                CGFloat width = item[@"image"] ? 65 : 154;
                edge -= width;
                if (y < NSMaxY(clip) && y + 51 > NSMinY(clip)) mediaThumb(item, rect(edge, y, width, 51));
                edge -= 8;
            }
        }
        y -= 20;
    }
    [NSGraphicsContext restoreGraphicsState];
    return std::max(0., NSMinY(clip) + 31 - y + scroll);
}

// Only the top 50 points are blurred. Use a small bitmap on the UI thread.
// Messages below it remain native-resolution text, including on Retina.
inline double chatFeed(NSArray* history, double scroll, bool files, double phase, NSString* pending,
                       int hover, int stage, NSMutableArray* hits, double fraction = .4) {
    double maxScroll = drawFeed(history, scroll, files, phase, pending, hover, stage, hits, fraction);
    if (maxScroll <= scroll + .5) return maxScroll;
    constexpr int scale = 2, w = 680 * scale, h = 50 * scale;
    auto* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil
                                                        pixelsWide:w
                                                        pixelsHigh:h
                                                     bitsPerSample:8
                                                   samplesPerPixel:4
                                                          hasAlpha:YES
                                                          isPlanar:NO
                                                    colorSpaceName:NSDeviceRGBColorSpace
                                                       bytesPerRow:w * 4
                                                      bitsPerPixel:32];
    if (!rep) return maxScroll;
    auto* context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    NSRect band = rect(118, 60, w / scale, h / scale);
    [NSGraphicsContext saveGraphicsState];
    CGContextRef ctx = context.CGContext;
    CGContextTranslateCTM(ctx, -band.origin.x * scale, NSMaxY(band) * scale);
    CGContextScaleCTM(ctx, scale, -scale);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    [rgb(0x131316) setFill];
    NSRectFill(band);
    drawFeed(history, scroll, files, phase, pending, hover, stage, nil, fraction);
    [NSGraphicsContext restoreGraphicsState];
    std::vector<uint8_t> blurred(w * h * 4);
    vImage_Buffer src = {rep.bitmapData, h, w, w * 4}, dest = {blurred.data(), h, w, w * 4};
    if (vImageTentConvolve_ARGB8888(&src, &dest, nullptr, 0, 0, 17, 17, nullptr, kvImageEdgeExtend) ==
        kvImageNoError) {
        auto* bytes = rep.bitmapData;
        for (int y = 0; y < h; ++y) {
            float t = std::clamp(1.f - y / float(h - 1), 0.f, 1.f);
            float blend = t * t * (3 - 2 * t);
            for (int i = y * w * 4; i < (y + 1) * w * 4; ++i)
                bytes[i] = uint8_t(bytes[i] + (int(blurred[i]) - bytes[i]) * blend + .5f);
        }
        NSImage* blurredBand = [[NSImage alloc] initWithSize:band.size];
        rep.size = band.size;
        [blurredBand addRepresentation:rep];
        [blurredBand drawInRect:band
                       fromRect:NSZeroRect
                      operation:NSCompositingOperationCopy
                       fraction:1
                 respectFlipped:YES
                          hints:nil];
    }
    auto* fade =
        [[NSGradient alloc] initWithColorsAndLocations:rgb(0x131316), 0., rgb(0x131316, .87), .22,
                                                       rgb(0x131316, .25), .72, rgb(0x131316, 0), 1., nil];
    [fade drawInRect:band angle:90];
    return maxScroll;
}

inline void toast(NSString* text, double y, bool warning) {
    if (!text.length) return;
    double width = std::clamp([text sizeWithAttributes:@{NSFontAttributeName : font(12.5, 550)}].width + 34.,
                              147., 775.);
    NSRect r = rect((W - width) * .5, y, width, 34);
    fill(r, 12, rgb(0x35323f));
    rim(r, 12, white(.12));
    centered(text, NSInsetRect(r, 11, 0), 12.5, 550, warning ? rgb(0xffbeb1) : ink());
}
} // namespace look
