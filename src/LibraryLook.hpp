#pragma once
#include "ChatLook.hpp"

namespace look {
inline void disk(NSRect r, NSColor* c) {
    NSPoint p = center(r);
    // The lower slot shares the outer baseline. Stroke each edge once,
    // including when the disabled icon is translucent.
    NSBezierPath* path = [NSBezierPath bezierPath];
    [path moveToPoint:{p.x - 4.5, p.y - 6.5}];
    [path lineToPoint:{p.x + 2.5, p.y - 6.5}];
    [path lineToPoint:{p.x + 6.5, p.y - 2.5}];
    [path lineToPoint:{p.x + 6.5, p.y + 4.5}];
    [path curveToPoint:{p.x + 4.5, p.y + 6.5}
         controlPoint1:{p.x + 6.5, p.y + 6}
         controlPoint2:{p.x + 6, p.y + 6.5}];
    [path lineToPoint:{p.x - 4.5, p.y + 6.5}];
    [path curveToPoint:{p.x - 6.5, p.y + 4.5}
         controlPoint1:{p.x - 6, p.y + 6.5}
         controlPoint2:{p.x - 6.5, p.y + 6}];
    [path lineToPoint:{p.x - 6.5, p.y - 4.5}];
    [path curveToPoint:{p.x - 4.5, p.y - 6.5}
         controlPoint1:{p.x - 6.5, p.y - 6}
         controlPoint2:{p.x - 6, p.y - 6.5}];
    [path closePath];
    [path moveToPoint:{p.x - 3.3, p.y + 6.5}];
    [path lineToPoint:{p.x - 3.3, p.y + 1.9}];
    [path curveToPoint:{p.x - 2.3, p.y + .9}
         controlPoint1:{p.x - 3.3, p.y + 1.3}
         controlPoint2:{p.x - 2.9, p.y + .9}];
    [path lineToPoint:{p.x + 2.3, p.y + .9}];
    [path curveToPoint:{p.x + 3.3, p.y + 1.9}
         controlPoint1:{p.x + 2.9, p.y + .9}
         controlPoint2:{p.x + 3.3, p.y + 1.3}];
    [path lineToPoint:{p.x + 3.3, p.y + 6.5}];
    path.lineJoinStyle = NSLineJoinStyleRound;
    path.lineWidth = 1.5;
    [c setStroke];
    [path stroke];
    line({p.x - 2.3, p.y - 3.5}, {p.x + 1, p.y - 3.5}, c, 1.5);
}
inline NSRect libraryFrame() {
    return rect(170, 59, 580, 542);
}
inline NSRect libraryClose() {
    return rect(693, 76, 36, 36);
}
inline NSRect librarySave() {
    return rect(526, 77, 153, 34);
}
inline NSRect librarySearch() {
    return rect(196, 127, 528, 39);
}
inline NSRect libraryBody() {
    return rect(185, 180, 550, 399);
}
inline NSRect libraryHeader(int section, int saved, double offset) {
    return rect(204, 180 - offset + (section && saved ? 30 + 56 * saved + 8 : 0), 498, 28);
}
inline NSRect libraryRow(int index, int saved, double offset) {
    return rect(188, 210 + 56 * index - offset + ((saved && index >= saved) ? 38 : 0), 544, 54);
}
inline NSRect savePanel() {
    return rect(211, 137, 498, 386);
}
inline NSRect saveOK() {
    return rect(450, 449, 222, 40);
}
inline NSRect saveCancel() {
    return rect(246, 449, 191, 40);
}
inline NSRect tagFrame(NSArray* tags, int index) {
    double x = 254;
    for (int i = 0; i < index; ++i) {
        double w = std::ceil([tags[i] sizeWithAttributes:@{NSFontAttributeName : font(12, 560)}].width);
        x += std::min(w + 37., 89.) + 7;
        if (i == 3) x = 254;
    }
    if (index >= int(tags.count)) return NSZeroRect;
    double w = std::ceil([tags[index] sizeWithAttributes:@{NSFontAttributeName : font(12, 560)}].width);
    return rect(x, 343 + (index / 4) * 32, std::min(w + 37., 89.), 26);
}
inline NSRect tagEntry(NSArray* tags) {
    int n = int(tags.count);
    if (!n) return rect(255, 344, 404, 24);
    NSRect last = tagFrame(tags, n - 1);
    if (n % 4 && 661 - NSMaxX(last) > 68)
        return rect(NSMaxX(last) + 7, last.origin.y + 1, 657 - NSMaxX(last), 24);
    return rect(255, NSMaxY(last) + 7, 405, 24);
}
inline void saveForm(NSDictionary* patch, int hover, NSArray* tags) {
    overlay();
    auto r = savePanel();
    gradient(r, 22, rgb(0x2a2933), rgb(0x1e1d23));
    rim(r, 22, white(.13));
    label(@"Save preset", rect(244, 164, 272, 39), 22, 650, ink(), NSTextAlignmentLeft, -.45);
    artTile(patch, rect(572, 160, 100, 49), 0);
    label(@"Name", rect(246, 222, 330, 24), 13.2, 560, white(.7));
    label(@"Tags", rect(246, 306, 330, 24), 13.2, 560, white(.7));
    for (auto field : {rect(246, 250, 426, 41), rect(246, 335, 426, 99)}) {
        fill(field, 10, rgb(0x121215, .78));
        rim(field, 10, white(.10));
    }
    for (int i = 0; i < int(tags.count); ++i) {
        auto pill = tagFrame(tags, i);
        fill(pill, 13, rgb(0xcdaeff, hover == 100 + i ? .24 : .14));
        label(tags[i], rect(pill.origin.x + 10, pill.origin.y, pill.size.width - 30, 26), 12, 560,
              rgb(0xe2d0ff));
        icon(@"xmark", rect(NSMaxX(pill) - 22, pill.origin.y, 17, 26), white(.64), 9);
    }
    fill(saveOK(), 12, hover == -5 ? accent() : ink());
    fill(saveCancel(), 12, white(hover == -4 ? .13 : .067));
    centered(@"Cancel", saveCancel(), 13.5, 590, ink());
    disk(rect(515, 449, 28, 40), rgb(0x211f26));
    label(@"Save", rect(552, 449, 99, 40), 13.5, 640, rgb(0x211f26));
}
inline void library(NSArray* entries, int saved, NSString* current, CGFloat offset, NSInteger hover,
                    bool searchEmpty, bool hasSearchField) {
    overlay();
    NSRect panel = libraryFrame();
    gradient(panel, 22, rgb(0x2b2934), rgb(0x1b1a20));
    rim(panel, 22, white(.13));
    label(@"Presets", rect(197, 74, 258, 39), 22, 650, ink(), NSTextAlignmentLeft, -.45);
    if (hover == -2) fill(libraryClose(), 18, white(.09));
    icon(@"xmark", libraryClose(), white(.7), 16);
    if (current) {
        fill(librarySave(), 17, hover == -3 ? accent() : ink());
        disk(rect(540, 77, 24, 34), rgb(0x241f2f));
        label(@"Save current", rect(570, 77, 108, 34), 13, 610, rgb(0x1e1c25));
    }
    fill(librarySearch(), 11, rgb(0x15151a, .77));
    rim(librarySearch(), 11, white(.055));
    icon(@"magnifyingglass", rect(202, 127, 33, 39), muted(), 16);
    if (searchEmpty && !hasSearchField)
        label(@"Search names or tags", rect(239, 127, 392, 39), 14, 440, white(.44));
    [NSGraphicsContext saveGraphicsState];
    [rounded(libraryBody(), 10) addClip];
    if (saved) label(@"Saved", libraryHeader(0, saved, offset), 12, 610, muted());
    for (int i = 0; i < int(entries.count); ++i) {
        NSRect r = libraryRow(i, saved, offset);
        if (!NSIntersectsRect(r, libraryBody())) continue;
        NSDictionary* item = entries[i];
        bool active = [current isEqual:item[@"name"]];
        if (active || i == hover) fill(r, 12, active ? rgb(0xc4a5ff, .12) : white(.057));
        artTile(item, rect(r.origin.x + 14, r.origin.y + 8, 80, 38), i);
        label(item[@"name"], rect(298, r.origin.y, 177, 54), 14.5, 590, active ? ink() : white(.92),
              NSTextAlignmentLeft, -.17);
        double x = 477;
        for (NSString* tag in item[@"tags"]) {
            if ([item[@"name"] localizedCaseInsensitiveContainsString:tag]) continue;
            double w =
                std::ceil([tag sizeWithAttributes:@{NSFontAttributeName : font(11.5, 530)}].width) + 16;
            if (x + w > 690) break;
            NSRect pill = rect(x, r.origin.y + 16, w, 22);
            fill(pill, 11, white(.062));
            centered(tag, pill, 11.5, 530, white(.74));
            x += w + 5;
        }
        if (active) icon(@"checkmark", rect(692, r.origin.y, 28, 54), accent(), 17, NSFontWeightBold);
    }
    if (!entries.count) {
        icon(@"tray", rect(422, 295, 76, 52), accent(), 32);
        centered(searchEmpty ? @"Your saved sounds will appear here" : @"No matching presets",
                 rect(190, 352, 540, 32), 16, 570, ink());
        if (searchEmpty)
            centered(current ? @"Save this sound to use it in another project."
                             : @"Design a sound in Chat, then save it here.",
                     rect(190, 385, 540, 27), 13, 460, muted());
    }
    [NSGraphicsContext restoreGraphicsState];
    double all = 30 + entries.count * 56 + (saved && int(entries.count) > saved ? 38 : 0);
    if (all > 399) fill(rect(737, 180 + offset * 399 / all, 3, 399 * 399 / all), 1.5, white(.15));
}
} // namespace look
