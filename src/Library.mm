#include "Library.hpp"
#include "LibraryLook.hpp"
#include "State.hpp"
#import <QuartzCore/QuartzCore.h>

using namespace look;
namespace {
NSURL* directory() {
    auto* support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                         inDomains:NSUserDomainMask]
                        .firstObject;
    return [support URLByAppendingPathComponent:@"SYNTHALL/Presets" isDirectory:YES];
}
NSString* trimmed(NSString* s) {
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

NSDictionary* readItem(NSURL* url) {
    NSNumber *size = nil, *regular = nil, *link = nil;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    [url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil];
    [url getResourceValue:&link forKey:NSURLIsSymbolicLinkKey error:nil];
    if (link.boolValue || !regular.boolValue || size.unsignedLongLongValue > synth::maxBytes) return nil;
    return synth::parseJSON([NSData dataWithContentsOfURL:url]);
}

NSArray* loadSaved() {
    NSArray* entries = [NSFileManager.defaultManager
          contentsOfDirectoryAtURL:directory()
        includingPropertiesForKeys:@[
            NSURLFileSizeKey, NSURLIsRegularFileKey, NSURLContentModificationDateKey
        ]
                           options:NSDirectoryEnumerationSkipsHiddenFiles
                             error:nil];
    NSMutableArray* sounds = [NSMutableArray array];
    for (NSURL* url in entries)
        @autoreleasepool {
            if (![url.pathExtension.lowercaseString isEqual:@"synthall"]) continue;
            auto* state = readItem(url);
            if (!state) continue;
            auto program = std::make_unique<synth::Program>();
            synth::Values values;
            NSDictionary* safe = synth::decode(state, *program, values);
            if (!safe) continue;
            NSDate* modified = nil;
            [url getResourceValue:&modified forKey:NSURLContentModificationDateKey error:nil];
            NSMutableDictionary* item = [@{
                @"url" : url,
                @"name" : safe[@"name"],
                @"tags" : safe[@"tags"],
                @"date" : modified ? modified : NSDate.distantPast
            } mutableCopy];
            if (safe[@"art"]) item[@"art"] = safe[@"art"];
            [sounds addObject:item.copy];
        }
    [sounds sortUsingComparator:^NSComparisonResult(NSDictionary* a, NSDictionary* b) {
        return [b[@"date"] compare:a[@"date"]];
    }];
    return sounds.copy;
}
} // namespace

@implementation SALibrary {
    NSDictionary* _current;
    NSArray *_saved, *_factory, *_visible;
    NSTextField *_search, *_name, *_tags;
    NSString* _error;
    NSMutableArray* _tokens;
    CGFloat _offset;
    NSInteger _hover;
    int _savedCount;
    BOOL _saving, _direct;
    NSTrackingArea* _tracking;
}

- (NSTextField*)field:(NSRect)r placeholder:(NSString*)hint {
    NSTextField* field = [[NSTextField alloc] initWithFrame:r];
    field.bordered = NO;
    field.bezeled = NO;
    field.drawsBackground = NO;
    field.textColor = ink();
    field.font = font(14, 460);
    field.placeholderString = hint;
    field.delegate = self;
    field.focusRingType = NSFocusRingTypeNone;
    field.cell.usesSingleLineMode = YES;
    [field setAccessibilityLabel:hint];
    [self addSubview:field];
    return field;
}
- (instancetype)initWithPatch:(NSDictionary*)patch factory:(NSArray*)factory save:(BOOL)save {
    if ((self = [super initWithFrame:rect(0, 0, W, H)])) {
        self.wantsLayer = YES;
        _direct = save;
        _saving = save;
        _current = patch;
        _hover = -1;
        _factory = factory;
        _search = [self field:rect(237, 136, 468, 24) placeholder:@"Search names or tags"];
        _name = [self field:rect(257, 260, 404, 24) placeholder:@"Preset name"];
        _name.stringValue = patch[@"name"];
        _tokens = [patch[@"tags"] mutableCopy];
        _tags = [self field:tagEntry(_tokens) placeholder:@"Add tag"];
        [self filter];
        __weak SALibrary* weak = self;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSArray* items = loadSaved();
            dispatch_async(dispatch_get_main_queue(), ^{
                SALibrary* v = weak;
                if (!v) return;
                v->_saved = items;
                [v filter];
            });
        });
    }
    return self;
}
- (BOOL)isFlipped {
    return YES;
}
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (void)ease {
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
    CATransition* transition = [CATransition animation];
    transition.duration = .14;
    transition.type = kCATransitionFade;
    transition.timingFunction = [CAMediaTimingFunction functionWithControlPoints:.2:.82:.22:1];
    [self.layer addAnimation:transition forKey:@"shelf"];
}
- (void)focus {
    _search.hidden = _saving;
    _name.hidden = _tags.hidden = !_saving;
    [self.window makeFirstResponder:_saving ? _name : _search];
    self.needsDisplay = YES;
}
- (void)filter {
    NSArray* tokens = [trimmed(_search.stringValue)
        componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSMutableArray* list = [NSMutableArray array];
    _savedCount = 0;
    for (NSArray* group in @[ (_saved ? _saved : @[]), _factory ]) {
        for (NSDictionary* sound in group) {
            NSString* key = [NSString
                stringWithFormat:@"%@ %@", sound[@"name"], [sound[@"tags"] componentsJoinedByString:@" "]];
            BOOL matches = YES;
            for (NSString* term in tokens)
                if (term.length && ![key localizedCaseInsensitiveContainsString:term]) {
                    matches = NO;
                    break;
                }
            if (matches) {
                [list addObject:sound];
                if (group == _saved) ++_savedCount;
            }
        }
    }
    _visible = list.copy;
    _offset = 0;
    _hover = -1;
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirty {
    if (_saving) {
        saveForm(_current, int(_hover), _tokens);
        if (_error) toast(_error, 98, true);
    } else
        library(_visible, _savedCount, _current[@"name"], _offset, _hover, _search.stringValue.length == 0,
                true);
}
- (void)save {
    NSString* name = trimmed(_name.stringValue);
    [self commitTags:YES];
    if (_error) return;
    NSArray* tags = _tokens.copy;
    if (name.length < 1 || name.length > 36)
        _error = @"Choose a name up to 36 characters.";
    else if (!tags.count || tags.count > 8)
        _error = @"Use one to eight tags.";
    for (NSString* tag in tags)
        if (tag.length > 22) _error = @"Keep each tag under 23 characters.";
    if (_error) {
        self.needsDisplay = YES;
        return;
    }
    NSMutableDictionary* patch = _current.mutableCopy;
    patch[@"name"] = name;
    patch[@"tags"] = tags;
    NSData* data = synth::encodeJSON(patch);
    NSURL* folder = directory();
    if (!folder || !data || data.length > synth::maxBytes ||
        ![NSFileManager.defaultManager createDirectoryAtURL:folder
                                withIntermediateDirectories:YES
                                                 attributes:@{NSFilePosixPermissions : @0700}
                                                      error:nil]) {
        _error = @"The preset folder is unavailable.";
        self.needsDisplay = YES;
        return;
    }
    NSString* filename = [[name
        componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:."]]
        componentsJoinedByString:@"-"];
    NSString* suffix = [NSUUID.UUID.UUIDString substringToIndex:8];
    NSURL* url =
        [folder URLByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@.synthall", filename, suffix]];
    if (![data writeToURL:url options:NSDataWritingWithoutOverwriting error:nil]) {
        _error = @"Could not save this preset.";
        self.needsDisplay = YES;
        return;
    }
    if (_didSave) _didSave(name, url);
}
+ (void)addArt:(NSString*)image toFile:(NSURL*)url matching:(NSString*)source {
    if (!image || !url || !source || ![url.URLByDeletingLastPathComponent.path isEqual:directory().path])
        return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableDictionary* stored = readItem(url).mutableCopy;
        if (!stored || stored[@"art"] || ![stored[@"source"] isEqual:source]) return;
        stored[@"art"] = image;
        NSData* data = synth::encodeJSON(stored);
        if (data.length && data.length <= synth::maxBytes)
            [data writeToURL:url options:NSDataWritingAtomic error:nil];
    });
}

- (void)selectItem:(NSInteger)index {
    if (index < 0 || index >= NSInteger(_visible.count)) return;
    NSDictionary* item = _visible[index];
    if (_selectPatch) _selectPatch(item);
}
- (void)back {
    if (!_saving || _direct) {
        if (_closePanel) _closePanel();
        return;
    }
    _saving = NO;
    _error = nil;
    [self ease];
    [self focus];
}
- (NSInteger)actionAtPoint:(NSPoint)p {
    if (_saving) {
        for (int i = 0; i < int(_tokens.count); ++i)
            if (NSPointInRect(p, tagFrame(_tokens, i))) return 100 + i;
        if (NSPointInRect(p, rect(246, 335, 426, 99))) return -6;
        if (NSPointInRect(p, saveCancel())) return -4;
        if (NSPointInRect(p, saveOK())) return -5;
        return -1;
    }
    if (NSPointInRect(p, libraryClose()) || !NSPointInRect(p, libraryFrame())) return -2;
    if (NSPointInRect(p, librarySave())) return -3;
    if (NSPointInRect(p, libraryBody())) {
        for (int i = 0; i < int(_visible.count); ++i)
            if (NSPointInRect(p, libraryRow(i, _savedCount, _offset))) return i;
    }
    return -1;
}
- (void)mouseDown:(NSEvent*)event {
    NSInteger hit = [self actionAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    if (hit == -2 || hit == -4) [self back];
    if (hit == -3) {
        _saving = YES;
        [self ease];
        [self focus];
    }
    if (hit == -5) [self save];
    if (_saving && hit >= 100) {
        [_tokens removeObjectAtIndex:hit - 100];
        _tags.frame = tagEntry(_tokens);
        _error = nil;
        [self ease];
        self.needsDisplay = YES;
    } else if (_saving && hit == -6)
        [self.window makeFirstResponder:_tags];
    else if (hit >= 0)
        [self selectItem:hit];
}
- (void)scrollWheel:(NSEvent*)event {
    if (_saving) return;
    double height = 30 + 56 * _visible.count + (_savedCount && int(_visible.count) > _savedCount ? 38 : 0);
    double delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 15);
    _offset = std::clamp(_offset - delta, 0., std::max(0., height - libraryBody().size.height));
    self.needsDisplay = YES;
}
- (void)updateTrackingAreas {
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingMouseMoved | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
               owner:self
            userInfo:nil];
    [self addTrackingArea:_tracking];
    [super updateTrackingAreas];
}
- (void)mouseMoved:(NSEvent*)event {
    NSInteger hover = [self actionAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    if (hover != _hover) {
        _hover = hover;
        [self ease];
        self.needsDisplay = YES;
    }
    if (hover != -1)
        [NSCursor.pointingHandCursor set];
    else
        [NSCursor.arrowCursor set];
}
- (void)commitTags:(BOOL)all {
    NSString* text = _tags.stringValue;
    if (!all && ![text containsString:@","]) return;
    NSArray* parts = [text componentsSeparatedByString:@","];
    NSMutableArray* result = _tokens.mutableCopy;
    _error = nil;
    for (NSUInteger i = 0; i < parts.count - (all ? 0 : 1); ++i) {
        NSString* candidate = trimmed(parts[i]);
        if (!candidate.length) continue;
        BOOL exists = NO;
        for (NSString* old in result)
            if ([old caseInsensitiveCompare:candidate] == NSOrderedSame) exists = YES;
        if (exists) continue;
        if (candidate.length > 22 || result.count >= 8) {
            _error = @"Use up to eight tags with 22 characters each.";
            self.needsDisplay = YES;
            return;
        }
        [result addObject:candidate];
    }
    _tokens = result;
    _tags.stringValue = all ? @"" : parts.lastObject;
    _tags.frame = tagEntry(_tokens);
    if (_tags.currentEditor) {
        _tags.currentEditor.string = _tags.stringValue;
        [_tags.currentEditor setSelectedRange:NSMakeRange(_tags.stringValue.length, 0)];
    }
    [self ease];
    self.needsDisplay = YES;
}
- (void)controlTextDidChange:(NSNotification*)note {
    _error = nil;
    if (!_saving)
        [self filter];
    else if (note.object == _tags)
        [self commitTags:NO];
    self.needsDisplay = YES;
}
- (BOOL)control:(NSControl*)control textView:(NSTextView*)text doCommandBySelector:(SEL)cmd {
    if (control == _tags && cmd == @selector(deleteBackward:) && !_tags.stringValue.length && _tokens.count) {
        [_tokens removeLastObject];
        _tags.frame = tagEntry(_tokens);
        [self ease];
        self.needsDisplay = YES;
        return YES;
    }
    if (control == _tags && cmd == @selector(insertNewline:) && _tags.stringValue.length) {
        [self commitTags:YES];
        return YES;
    }
    if (cmd == @selector(cancelOperation:)) {
        [self back];
        return YES;
    }
    if (cmd == @selector(insertNewline:)) {
        if (_saving)
            [self save];
        else if (_visible.count)
            [self selectItem:0];
        return YES;
    }
    return NO;
}
@end
