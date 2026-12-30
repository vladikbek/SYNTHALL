#pragma once
#include "Look.hpp"

namespace look {
inline NSString* reasoningName(NSString* level) {
    if ([level isEqual:@"xhigh"]) return @"Extra high";
    if ([level isEqual:@"none"]) return @"Instant";
    return level.length ? level.capitalizedString : @"Medium";
}
inline NSString* displayName(NSDictionary* model) {
    return model[@"name"] ? model[@"name"] : @"GPT-6.3 Astra";
}
inline NSRect modelChip(NSDictionary* model, NSString* level) {
    CGFloat name = [displayName(model) sizeWithAttributes:@{NSFontAttributeName : font(13.2, 510)}].width;
    CGFloat effort = [reasoningName(level) sizeWithAttributes:@{NSFontAttributeName : font(13, 590)}].width;
    CGFloat w = std::clamp(std::ceil(name + effort) + 57., 143., 306.);
    return rect(693 - w, 425, w, 34);
}
inline NSRect chooser() {
    return rect(399, 261, 294, 155);
}
inline NSRect chooseModel() {
    return rect(417, 310, 256, 33);
}
inline NSRect rail() {
    return rect(419, 357, 254, 37);
}
inline NSRect modelList(int count) {
    double h = std::min(count, 9) * 36 + 54.;
    return rect(380, 415 - h, 313, h);
}
inline NSRect modelRow(int index, int count) {
    auto p = modelList(count);
    return rect(p.origin.x + 9, p.origin.y + 43 + index * 36, p.size.width - 18, 34);
}
inline void chip(NSDictionary* model, NSString* effort, bool hover) {
    auto r = modelChip(model, effort);
    fill(r, 17, white(hover ? .11 : .049));
    NSString* name = displayName(model);
    NSString* level = reasoningName(effort);
    double w = std::ceil([level sizeWithAttributes:@{NSFontAttributeName : font(13, 590)}].width);
    auto x = NSMaxX(r) - w - 33;
    label(name, rect(r.origin.x + 10, r.origin.y, x - r.origin.x - 19, r.size.height), 13.2, 510, white(.88),
          NSTextAlignmentRight);
    label(level, rect(x, r.origin.y, w + 5, r.size.height), 13, 590, accent());
    icon(@"chevron.up", rect(NSMaxX(r) - 29, r.origin.y, 20, r.size.height), white(.53), 11);
}
inline void modelPopover(NSDictionary* model, NSString* level, NSArray* all, bool showingList, int hover,
                         int offset, bool hasAudio, double position) {
    NSRect frame = showingList ? modelList(int(all.count)) : chooser();
    [NSGraphicsContext saveGraphicsState];
    NSShadow* shadow = [NSShadow new];
    shadow.shadowColor = rgb(0, .48);
    shadow.shadowBlurRadius = 30;
    shadow.shadowOffset = NSMakeSize(0, -6);
    [shadow set];
    fill(frame, 22, rgb(0x302d39));
    [NSGraphicsContext restoreGraphicsState];
    gradient(frame, 22, rgb(0x34313e), rgb(0x25232d));
    rim(frame, 22, white(.15));
    if (showingList) {
        icon(@"chevron.left", rect(390, frame.origin.y + 5, 34, 34), muted(), 14);
        centered(@"Model", rect(420, frame.origin.y + 5, 230, 34), 14, 630, ink());
        for (int i = offset; i < std::min(int(all.count), offset + 9); ++i) {
            NSDictionary* m = all[i];
            auto r = modelRow(i - offset, int(all.count));
            bool active = [m[@"id"] isEqual:model[@"id"]];
            bool audio = [m[@"modalities"] containsObject:@"audio"];
            bool allowed = !hasAudio || audio;
            if (active || hover == 300 + i) fill(r, 10, active ? rgb(0xcab2ff, .12) : white(.07));
            label(displayName(m), rect(r.origin.x + 14, r.origin.y, 195, r.size.height), 13.7, 550,
                  allowed ? (active ? accent() : ink()) : white(.36));
            if (audio) icon(@"waveform", rect(594, r.origin.y, 27, r.size.height), muted(), 15);
            if ([m[@"modalities"] containsObject:@"image"])
                icon(@"photo", rect(621, r.origin.y, 27, r.size.height), allowed ? muted() : white(.32), 15);
            if (active) icon(@"checkmark", rect(651, r.origin.y, 25, r.size.height), accent(), 16);
        }
        return;
    }
    centered(reasoningName(level), rect(414, 275, 264, 37), 18, 650, accent(), -.25);
    if (hover == ChooseModel) fill(chooseModel(), 10, white(.065));
    centered(displayName(model), NSOffsetRect(chooseModel(), -6, 0), 13.5, 530, white(.75));
    CGFloat textWidth =
        [displayName(model) sizeWithAttributes:@{NSFontAttributeName : font(13.5, 530)}].width;
    icon(@"chevron.right", rect(546 + textWidth * .5, 310, 18, 33), muted(), 11);
    auto bar = rail();
    fill(bar, 18.5, white(.08));
    double left = bar.origin.x + 18.5;
    double x = left + (bar.size.width - 37) * position;
    gradient(rect(bar.origin.x, bar.origin.y, x - bar.origin.x + 18.5, 37), 18.5, rgb(0x6d4bac),
             rgb(0xcbaeff), 12);
    int steps = int([model[@"efforts"] count]);
    for (int i = 0; i < steps; ++i) {
        CGFloat xp = left + i * (bar.size.width - 37) / std::max(1, steps - 1);
        fill(rect(xp - 2, NSMidY(bar) - 2, 4, 4), 2, white(.65));
    }
    fill(rect(x - 16.5, NSMidY(bar) - 16.5, 33, 33), 16.5, ink());
    icon([level isEqual:@"persistent"] ? @"infinity" : @"sparkle", rect(x - 14, NSMidY(bar) - 14, 28, 28),
         rgb(0x6f4e94), 16);
}
} // namespace look
