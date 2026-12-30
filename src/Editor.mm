#include "Plugin.hpp"
#include "ChatLook.hpp"
#include "Library.hpp"
#include "ModelLook.hpp"
#include "Ideas.hpp"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <cstring>
#import <QuartzCore/QuartzCore.h>

using namespace look;
using namespace synth;

@class SACanvas;
@interface SAInput : NSTextView
@property (nonatomic, weak) SACanvas* owner;
@end

@interface SACanvas : NSView <NSTextViewDelegate, NSDraggingDestination>
- (instancetype)initWithInstrument:(Instrument*)instrument;
- (void)detach;
- (void)releaseKeys;
- (BOOL)handleKey:(unichar)key down:(BOOL)down;
- (int)parameterAt:(NSPoint)point;
- (BOOL)readPasteboard:(NSPasteboard*)board;
- (void)sendRequest;
- (void)closeOverlay;
@end

@implementation SAInput
- (BOOL)performKeyEquivalent:(NSEvent*)event {
    if ((event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask) == NSEventModifierFlagCommand) {
        NSString* key = event.charactersIgnoringModifiers.lowercaseString;
        if ([key isEqual:@"v"]) {
            [self paste:nil];
            return YES;
        }
        if ([key isEqual:@"c"]) {
            [self copy:nil];
            return YES;
        }
        if ([key isEqual:@"a"]) {
            [self selectAll:nil];
            return YES;
        }
        if ([key isEqual:@"x"]) {
            [self cut:nil];
            return YES;
        }
        if ([key isEqual:@"z"] && self.undoManager.canUndo) {
            [self.undoManager undo];
            return YES;
        }
    }
    return [super performKeyEquivalent:event];
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info {
    if ([info.draggingPasteboard
            availableTypeFromArray:@[ NSPasteboardTypeFileURL, NSPasteboardTypePNG, NSPasteboardTypeTIFF ]])
        return [_owner draggingEntered:info];
    return [super draggingEntered:info];
}
- (void)draggingExited:(id<NSDraggingInfo>)info {
    [_owner draggingExited:info];
    [super draggingExited:info];
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
    if ([_owner performDragOperation:info]) return YES;
    return [super performDragOperation:info];
}
- (void)paste:(id)sender {
    if (!_owner || ![_owner readPasteboard:NSPasteboard.generalPasteboard]) [super pasteAsPlainText:sender];
}
- (void)keyDown:(NSEvent*)event {
    if (event.keyCode == 53) {
        [_owner closeOverlay];
        return;
    }
    if ((event.keyCode == 36 || event.keyCode == 76) && !(event.modifierFlags & NSEventModifierFlagShift)) {
        [_owner sendRequest];
        return;
    }
    [super keyDown:event];
}
@end

namespace {
NSScrollView* makeInput(NSRect rect, SACanvas* owner, bool code) {
    NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:rect];
    scroll.drawsBackground = NO;
    scroll.borderType = NSNoBorder;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    NSTextView* text = code ? [[NSTextView alloc] initWithFrame:scroll.bounds]
                            : [[SAInput alloc] initWithFrame:scroll.bounds];
    if (!code) ((SAInput*)text).owner = owner;
    text.delegate = owner;
    text.richText = NO;
    text.drawsBackground = NO;
    text.allowsUndo = YES;
    text.automaticDashSubstitutionEnabled = NO;
    text.automaticQuoteSubstitutionEnabled = NO;
    text.automaticTextReplacementEnabled = NO;
    text.automaticSpellingCorrectionEnabled = NO;
    text.continuousSpellCheckingEnabled = NO;
    text.automaticLinkDetectionEnabled = NO;
    text.font = code ? [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular] : font(16, 440);
    text.insertionPointColor = accent();
    text.textColor = ink();
    text.selectedTextAttributes =
        @{NSBackgroundColorAttributeName : rgb(0x7b619b), NSForegroundColorAttributeName : ink()};
    text.textContainerInset = NSMakeSize(0, 3);
    text.textContainer.lineFragmentPadding = 0;
    text.textContainer.widthTracksTextView = YES;
    text.verticallyResizable = YES;
    text.horizontallyResizable = NO;
    text.autoresizingMask = NSViewWidthSizable;
    text.minSize = scroll.bounds.size;
    text.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    scroll.documentView = text;
    return scroll;
}

NSString* valueOr(NSString* text, NSString* fallback) {
    return text.length ? text : fallback;
}
constexpr int NoPanel = 0, SetupPanel = 1, CodePanel = 2, LibraryPanel = 3, ModelPanel = 4;
enum MenuItem {
    OpenAudio = 400,
    OpenPatch,
    SavePatch,
    EditPython,
    CaptureSound,
    Silence,
    CopyPython,
    RecordAudio
};
} // namespace

@implementation SACanvas {
    Instrument* _instrument;
    NSScrollView *_composer, *_code;
    SAInput* _text;
    NSTextView* _source;
    NSTimer* _timer;
    NSTrackingArea* _tracking;
    NSDictionary *_patch, *_connection;
    NSMutableArray<NSDictionary*>*_messages, *_files, *_undo, *_redo;
    SAJob *_job, *_check, *_art;
    SALibrary* _library;
    NSMutableArray* _cards;
    NSMutableArray<NSURL*>*_awaitingArt, *_queue;
    SAMicrophone* _microphone;
    NSString *_notice, *_pending, *_sentDraft;
    BOOL _hasReference;
    NSArray* _ideas;
    NSDictionary* _model;
    NSString* _effort;
    BOOL _modelList, _sliding;
    int _listOffset;
    double _position, _destination;
    NSInteger _panel;
    BOOL _instrumentMode, _warn, _recording, _dictation, _dropping, _detached;
    double _expires, _phase, _started, _scroll, _maxScroll;
    int _stage, _page, _hover, _drag, _root, _piano, _bankIndex;
    NSPoint _last;
    float _dragValue;
    uint64_t _revision;
    bool _keyDown[128];
    int _computer[128];
    uint32_t _playing[4];
    Values _lastValues;
    float _lastMeter;
    int _lastCount;
}

- (instancetype)initWithInstrument:(Instrument*)instrument {
    if ((self = [super initWithFrame:rect(0, 0, W, H)])) {
        _instrument = instrument;
        self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        self.wantsLayer = YES;
        _cards = [NSMutableArray array];
        _awaitingArt = [NSMutableArray array];
        _queue = [NSMutableArray array];
        _piano = -1;
        _root = 48;
        _drag = -1;
        _phase = .25;
        _ideas = ideas::draw();
        _bankIndex = -1;
        std::fill_n(_computer, 128, -1);
        _composer = makeInput(rect(146, 351, 622, 66), self, false);
        _text = (SAInput*)_composer.documentView;
        _code = makeInput(rect(145, 156, 630, 324), self, true);
        _source = _code.documentView;
        [self addSubview:_composer];
        [self addSubview:_code];
        [self
            registerForDraggedTypes:@[ NSPasteboardTypeFileURL, NSPasteboardTypePNG, NSPasteboardTypeTIFF ]];
        NSMutableDictionary* ui = instrument->ui;
        BOOL same = [ui[@"revision"] unsignedLongLongValue] == _instrument->version();
        if (!same) [ui removeAllObjects];
        _messages = ui[@"chat"] ? ui[@"chat"] : [NSMutableArray array];
        _files = ui[@"files"] ? ui[@"files"] : [NSMutableArray array];
        _undo = ui[@"undo"] ? ui[@"undo"] : [NSMutableArray array];
        _redo = ui[@"redo"] ? ui[@"redo"] : [NSMutableArray array];
        _text.string = valueOr(ui[@"draft"], @"");
        _connection = ui[@"connection"];
        _model = ui[@"model"];
        _effort = valueOr(ui[@"effort"], @"medium");
        _instrumentMode = same ? [ui[@"instrument"] boolValue] : _instrument->version() > 1;
        if (ui[@"root"]) _root = [ui[@"root"] intValue];
        [self refreshPatch];
        [self syncInput];
        __weak SACanvas* weak = self;
        _timer = [NSTimer timerWithTimeInterval:1. / 30.
                                        repeats:YES
                                          block:^(NSTimer*) {
                                              [weak update];
                                          }];
        [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(blur:)
                                                   name:NSWindowDidResignKeyNotification
                                                 object:nil];
        if (!_instrumentMode) [self connect:NO];
        [self setAccessibilityLabel:@"SYNTHALL instrument"];
        [self setAccessibilityRole:NSAccessibilityGroupRole];
    }
    return self;
}
- (BOOL)isFlipped {
    return YES;
}
- (BOOL)isOpaque {
    return YES;
}
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (BOOL)acceptsFirstMouse:(NSEvent*)event {
    return YES;
}

- (void)detach {
    if (_detached) return;
    _detached = YES;
    [self releaseKeys];
    [_timer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_job cancel];
    [_check cancel];
    [_art cancel];
    [_microphone cancel];
    if (_instrument && _revision == _instrument->version()) {
        NSMutableDictionary* ui = _instrument->ui;
        ui[@"revision"] = @(_revision);
        ui[@"chat"] = _messages;
        ui[@"files"] = _files;
        ui[@"undo"] = _undo;
        ui[@"redo"] = _redo;
        ui[@"root"] = @(_root);
        ui[@"draft"] = valueOr(_text.string, valueOr(_sentDraft, @""));
        ui[@"instrument"] = @(_instrumentMode);
        ui[@"connection"] = _connection;
        ui[@"model"] = _model;
        ui[@"effort"] = _effort;
    }
    _instrument = nullptr;
    _text.delegate = nil;
    _source.delegate = nil;
}
- (void)dealloc {
    [self detach];
}
- (void)blur:(NSNotification*)event {
    if (event.object == self.window) [self releaseKeys];
}
- (void)ease:(double)seconds {
    if (_detached || !self.window || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion)
        return;
    CATransition* fade = [CATransition animation];
    fade.duration = seconds;
    fade.timingFunction = [CAMediaTimingFunction functionWithControlPoints:.2:.82:.22:1];
    fade.type = kCATransitionFade;
    [self.layer addAnimation:fade forKey:@"synthall.transition"];
}
- (void)refreshPatch {
    _patch = _instrument->snapshot();
    _revision = _instrument->version();
    _page = 0;
    _bankIndex = -1;
    int index = 0;
    for (NSDictionary* entry in bank()) {
        if ([_patch[@"source"] isEqual:entry[@"source"]]) _bankIndex = index;
        ++index;
    }
    self.needsDisplay = YES;
}
- (void)syncInput {
    [self ease:.17];
    _composer.hidden = _instrumentMode || _panel;
    _code.hidden = _panel != CodePanel;
    if (_composer.hidden && self.window.firstResponder == _text) [self.window makeFirstResponder:self];
    self.needsDisplay = YES;
}
- (void)show:(NSString*)text error:(BOOL)error {
    [self ease:.13];
    _notice = text;
    _warn = error;
    _expires = NSProcessInfo.processInfo.systemUptime + (error ? 7 : 3);
    self.needsDisplay = YES;
}
- (void)update {
    if (!_instrument) return;
    if (_instrument->version() != _revision) {
        [self stopJob];
        [self releaseKeys];
        [_undo removeAllObjects];
        [_redo removeAllObjects];
        [_messages removeAllObjects];
        [_files removeAllObjects];
        _text.string = @"";
        [_library removeFromSuperview];
        _library = nil;
        _panel = NoPanel;
        _instrumentMode = YES;
        [self refreshPatch];
        [self syncInput];
    }
    double now = NSProcessInfo.processInfo.systemUptime;
    if (!_instrumentMode && !_panel && !_messages.count && !_pending &&
        (self.window.occlusionState & NSWindowOcclusionStateVisible) && !self.hiddenOrHasHiddenAncestor &&
        !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        _phase += .026;
        [self setNeedsDisplayInRect:rect(360, 68, 200, 142)];
    }
    if (_notice && now >= _expires) {
        [self ease:.13];
        _notice = nil;
        self.needsDisplay = YES;
    }
    if (_panel == ModelPanel && _position != _destination) {
        _position += (_destination - _position) * .46;
        if (std::abs(_destination - _position) < .002 ||
            NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion)
            _position = _destination;
        self.needsDisplay = YES;
    }
    if (_job.stage.length && _sentDraft) {
        NSString* state = _job.stage;
        int previous = _stage;
        if ([state isEqual:@"listen"]) {
            _stage = 1;
            _pending = @"Listening to the reference";
        } else if ([state isEqual:@"test"]) {
            _stage = _hasReference ? 3 : -2;
            _pending = @"Checking the sound";
        } else if ([state isEqual:@"compare"]) {
            _stage = 4;
            _pending = @"Comparing the render";
        } else {
            _stage = _hasReference ? 2 : -1;
            _pending = [state isEqual:@"repair"] ? @"Refining the patch" : @"Designing your instrument";
        }
        if (previous != _stage) [self ease:.13];
    }
    float meter = _instrument->meter();
    auto values = _instrument->values();
    int count = _instrument->count();
    bool changed = values != _lastValues || count != _lastCount || std::abs(meter - _lastMeter) > .001;
    for (int k = 0; k < 128; ++k) {
        unsigned mask = 1u << (k % 32);
        bool down = _instrument->playing(k);
        if (down != bool(_playing[k / 32] & mask)) {
            _playing[k / 32] ^= mask;
            changed = true;
        }
    }
    if (changed || _pending || _recording || meter > .0005) {
        _lastValues = values;
        _lastMeter = meter;
        _lastCount = count;
        if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion)
            _phase += (_pending ? .048 : .018 + .11 * meter);
        self.needsDisplay = YES;
    }
}
- (void)textDidChange:(NSNotification*)notification {
    self.needsDisplay = YES;
}
- (void)textDidBeginEditing:(NSNotification*)notification {
    [self releaseKeys];
    self.needsDisplay = YES;
}
- (void)textDidEndEditing:(NSNotification*)notification {
    self.needsDisplay = YES;
}
- (BOOL)hasAudio {
    for (NSDictionary* f in _files)
        if (f[@"reference"]) return YES;
    return NO;
}
- (NSString*)busyLabel {
    if (!_pending) return nil;
    int elapsed = int(NSProcessInfo.processInfo.systemUptime - _started);
    if (_recording)
        return [NSString stringWithFormat:@"%@   0:%02d", _dictation ? @"Dictating" : @"Recording", elapsed];
    return elapsed < 2 ? _pending : [NSString stringWithFormat:@"%@   %d s", _pending, elapsed];
}
- (void)drawRect:(NSRect)dirty {
    if (!_instrument) return;
    if (!_instrumentMode && !_panel && !_messages.count && !_pending &&
        NSContainsRect(rect(359, 67, 202, 144), dirty)) {
        [rgb(0x131316) setFill];
        NSRectFill(dirty);
        crystal(_phase);
        return;
    }
    auto values = _instrument->values();
    float meter = _instrument->meter();
    shell(_instrumentMode, _hover, _undo.count, _redo.count);
    if (_instrumentMode) {
        float wave[768];
        _instrument->scope(wave, 768);
        instrument(_patch, values, _page, _hover, meter > .001 ? wave : nullptr, _phase);
    } else {
        if (_messages.count || _pending) {
            [_cards removeAllObjects];
            _maxScroll = chatFeed(_messages, _scroll, _files.count && !_sentDraft, _phase, [self busyLabel],
                                  _hover, _stage, _cards);
        } else
            home(_hover, _phase, _files.count, _ideas);
        bool pendingFiles = _files.count && !_sentDraft;
        input(_hover, !_text.string.length, _job != nil, _microphone != nil,
              self.window.firstResponder == _text, _dictation, pendingFiles, [self hasAudio]);
        if (pendingFiles) files(_files, _hover);
        if (!_microphone) chip(_model, _effort, _hover == ModelMenu || _panel == ModelPanel);
        if (!_pending && !_check && ![_connection[@"status"] isEqual:@"connected"]) {
            NSRect banner = rect(618, 70, 272, 29);
            label(@"Connect ChatGPT in Settings", banner, 12, 550, accent(), NSTextAlignmentRight);
        }
    }
    bool playing[128];
    for (int i = 0; i < 128; ++i)
        playing[i] = _keyDown[i] || _instrument->playing(i);
    keyboard(_patch, values, _hover, _root, playing, meter, _instrument->count());
    if (_pending && _instrumentMode) toast([self busyLabel], 446, false);
    if (_dropping) rim(rect(15, 65, 890, 578), 16, accent(), 2.5);
    if (_panel == ModelPanel)
        modelPopover(_model, _effort, _connection[@"models"], _modelList, _hover, _listOffset,
                     [self hasAudio], _position);
    if (_panel == SetupPanel) setupPanel(_connection, _hover, _check != nil);
    if (_panel == CodePanel) codePanel(_hover, _job != nil);
    if (_notice) toast(_notice, _panel ? 102 : 68, _warn);
}

- (void)selectModel:(NSDictionary*)chosen {
    if (!chosen) return;
    _model = chosen;
    NSArray* levels = chosen[@"efforts"];
    if (![levels containsObject:_effort]) _effort = valueOr(chosen[@"effort"], @"medium");
    NSInteger i = [levels indexOfObject:_effort];
    _destination = _position = i == NSNotFound ? .5 : i / double(std::max<NSInteger>(1, levels.count - 1));
    _modelList = NO;
    self.needsDisplay = YES;
}
- (void)setReasoningAt:(NSPoint)point {
    NSArray* levels = _model[@"efforts"];
    if (levels.count < 2) return;
    auto r = rail();
    double fraction = std::clamp((point.x - r.origin.x - 18.5) / (r.size.width - 37), 0., 1.);
    NSUInteger slot = NSUInteger(std::round(fraction * (levels.count - 1)));
    _effort = levels[slot];
    _destination = slot / double(levels.count - 1);
    self.needsDisplay = YES;
}
- (void)connect:(BOOL)login {
    if (_check) return;
    __weak SACanvas* weak = self;
    _check = [SAJob request:@{@"task" : login ? @"login" : @"status"}
                      reply:^(NSDictionary* result) {
                          SACanvas* v = weak;
                          if (!v || v->_detached) return;
                          v->_check = nil;
                          v->_connection = result;
                          if ([result[@"models"] count]) {
                              NSString* wanted = v->_model ? v->_model[@"id"] : @"gpt-6.3-astra";
                              NSDictionary* fallback = [result[@"models"] firstObject];
                              for (NSDictionary* m in result[@"models"]) {
                                  if ([m[@"default"] boolValue]) fallback = m;
                                  if ([m[@"id"] isEqual:wanted]) {
                                      fallback = m;
                                      break;
                                  }
                              }
                              [v selectModel:fallback];
                          }
                          if (login && [result[@"status"] isEqual:@"connected"]) {
                              [v show:@"Connected to ChatGPT" error:NO];
                              [v closeOverlay];
                          } else if (result[@"error"] && !v->_panel && !v->_instrumentMode && !v->_pending &&
                                     ![v->_instrument->ui[@"skipSetup"] boolValue] &&
                                     !v->_text.string.length && !v->_files.count) {
                              v->_panel = SetupPanel;
                              [v syncInput];
                          }
                          v.needsDisplay = YES;
                      }];
    self.needsDisplay = YES;
}
- (void)closeOverlay {
    _sliding = NO;
    if (_panel == SetupPanel && _instrument) _instrument->ui[@"skipSetup"] = @YES;
    if (_panel == CodePanel && _job) [self stopJob];
    [_library removeFromSuperview];
    _library = nil;
    _panel = NoPanel;
    [self.window makeFirstResponder:self];
    [self syncInput];
}
- (void)restoreDraft {
    if (_sentDraft && !_text.string.length) _text.string = _sentDraft;
    _sentDraft = nil;
    _stage = 0;
}
- (void)stopJob {
    [self restoreDraft];
    [_job cancel];
    [_queue removeAllObjects];
    _job = nil;
    [_microphone cancel];
    _microphone = nil;
    _recording = NO;
    _pending = nil;
    self.needsDisplay = YES;
}
- (void)job:(NSDictionary*)request
         label:(NSString*)status
    completion:(void (^)(SACanvas*, NSDictionary*))completion {
    if (_job || _microphone || !_instrument) return;
    _started = NSProcessInfo.processInfo.systemUptime;
    _pending = status;
    _scroll = 0;
    __weak SACanvas* weak = self;
    uint64_t revision = _revision;
    _job =
        [SAJob request:request
                 reply:^(NSDictionary* result) {
                     SACanvas* v = weak;
                     if (!v || v->_detached) return;
                     v->_job = nil;
                     v->_pending = nil;
                     v->_stage = 0;
                     [v ease:.16];
                     v.needsDisplay = YES;
                     if (revision != v->_instrument->version()) return;
                     if (result[@"error"]) {
                         [v restoreDraft];
                         [v->_queue removeAllObjects];
                         [v show:result[@"error"] error:YES];
                         if ([result[@"status"] isEqual:@"missing"] || [result[@"status"] isEqual:@"login"]) {
                             v->_connection = result;
                             v->_panel = SetupPanel;
                             [v syncInput];
                         }
                         return;
                     }
                     completion(v, result);
                     if (!v->_job && v->_queue.count) [v nextFile];
                 }];
    self.needsDisplay = YES;
}

- (void)message:(NSString*)text user:(BOOL)user {
    if (!text.length) return;
    [_messages addObject:[@{@"role" : user ? @"user" : @"assistant", @"text" : text} mutableCopy]];
    if (_messages.count > 60) [_messages removeObjectAtIndex:0];
    _scroll = 0;
    self.needsDisplay = YES;
}

- (BOOL)loadPatch:(NSDictionary*)patch storeUndo:(BOOL)store {
    if (!_instrument || !patch) return NO;
    [self releaseKeys];
    NSDictionary* previous = _instrument->snapshot();
    if (!_instrument->install(patch, true)) {
        [self show:@"That patch is incompatible. Your current sound is unchanged." error:YES];
        return NO;
    }
    [_art cancel];
    _art = nil;
    [_awaitingArt removeAllObjects];
    if (store) {
        [_undo addObject:previous];
        if (_undo.count > 18) [_undo removeObjectAtIndex:0];
        [_redo removeAllObjects];
    }
    [self refreshPatch];
    _instrumentMode = YES;
    _panel = NoPanel;
    [self syncInput];
    [self.window makeFirstResponder:self];
    return YES;
}
- (void)requestArt:(NSMutableDictionary*)card {
    if (!_instrument || _art || !_patch[@"tags"]) return;
    if (_patch[@"art"]) return;
    uint64_t version = _revision;
    __weak SACanvas* weak = self;
    _art = [SAJob request:@{@"task" : @"cover", @"tags" : _patch[@"tags"]}
                    reply:^(NSDictionary* result) {
                        SACanvas* v = weak;
                        if (!v || v->_detached) return;
                        v->_art = nil;
                        if (version != v->_instrument->version()) return;
                        if (![result[@"art"] length]) {
                            [v show:@"Artwork is unavailable. The sound is ready." error:NO];
                            return;
                        }
                        if (v->_instrument->setArt(result[@"art"], version)) {
                            [v ease:.2];
                            v->_patch = v->_instrument->snapshot();
                            if (card) card[@"patch"] = v->_patch;
                            for (NSURL* url in v->_awaitingArt) {
                                [SALibrary addArt:result[@"art"] toFile:url matching:v->_patch[@"source"]];
                            }
                            [v->_awaitingArt removeAllObjects];
                            v.needsDisplay = YES;
                        }
                    }];
}
- (void)stepHistory:(BOOL)forward {
    NSMutableArray* from = forward ? _redo : _undo;
    NSMutableArray* to = forward ? _undo : _redo;
    if (!from.count || _job || _microphone) return;
    auto* previous = _instrument->snapshot();
    if ([self loadPatch:from.lastObject storeUndo:NO]) {
        [to addObject:previous];
        [from removeLastObject];
    }
}
- (void)sendRequest {
    if (!_instrument) return;
    if (_microphone) {
        [_microphone finish];
        return;
    }
    if (_job) {
        [self stopJob];
        [self show:@"Stopped. Your sound is unchanged." error:NO];
        return;
    }
    if (_panel) return;
    NSString* prompt =
        [_text.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (prompt.length > 4000) {
        [self show:@"Keep your request under 4,000 characters." error:YES];
        return;
    }
    if (!prompt.length && !_files.count) {
        [self.window makeFirstResponder:_text];
        return;
    }
    if (!prompt.length && _files.count == 1 && [self hasAudio] && _connection &&
        ![_connection[@"status"] isEqual:@"connected"]) {
        [self resynthesize];
        return;
    }
    if ([_connection[@"status"] isEqual:@"login"] || [_connection[@"status"] isEqual:@"missing"]) {
        _panel = SetupPanel;
        [self syncInput];
        return;
    }
    NSMutableDictionary* request = [@{@"task" : @"design", @"current" : _instrument->snapshot()} mutableCopy];
    request[@"fresh"] = @(!_messages.count && _bankIndex >= 0);
    if (_model) {
        if ([self hasAudio] && ![_model[@"modalities"] containsObject:@"audio"]) {
            [self show:@"Choose a model with audio input to use this reference." error:YES];
            [self action:ModelMenu];
            _modelList = YES;
            return;
        }
        request[@"model"] = _model[@"id"];
        request[@"effort"] = _effort;
    }
    if (_messages.count) {
        NSRange range = NSMakeRange(_messages.count - std::min<NSUInteger>(_messages.count, 6),
                                    std::min<NSUInteger>(_messages.count, 6));
        NSMutableArray* history = [NSMutableArray array];
        for (NSDictionary* m in [_messages subarrayWithRange:range])
            [history addObject:@{@"role" : m[@"role"], @"text" : m[@"text"]}];
        request[@"history"] = history;
    }
    NSMutableArray* references = [NSMutableArray array];
    NSMutableArray* images = [NSMutableArray array];
    for (NSDictionary* f in _files) {
        if (f[@"image"]) [images addObject:f[@"image"]];
        if (f[@"reference"]) [references addObject:f[@"reference"]];
    }
    if (references.count) request[@"sources"] = references;
    if (images.count) request[@"images"] = images;
    prompt = valueOr(prompt, references.count ? @"Resynthesize this sound as a playable instrument."
                                              : @"Make a playable instrument inspired by this image.");
    request[@"prompt"] = prompt;
    NSMutableArray* attachments = [NSMutableArray array];
    for (NSDictionary* f in _files) {
        if (f[@"image"])
            [attachments addObject:@{@"image" : f[@"image"]}];
        else
            [attachments addObject:@{
                @"label" : f[@"label"],
                @"levels" : f[@"reference"][@"levels"],
                @"duration" : f[@"reference"][@"duration"]
            }];
    }
    _sentDraft = _text.string;
    _text.string = @"";
    _hasReference = references.count > 0;
    _stage = _hasReference ? 1 : -1;
    [self ease:.17];
    [self message:prompt user:YES];
    if (attachments.count) {
        NSMutableDictionary* message = (NSMutableDictionary*)_messages.lastObject;
        message[@"attachments"] = attachments.copy;
    }
    [self.window makeFirstResponder:self];
    [self job:request
             label:references.count ? @"Designing and comparing audio" : @"Designing your instrument"
        completion:^(SACanvas* v, NSDictionary* result) {
            if (result[@"patch"] && ![v loadPatch:result[@"patch"] storeUndo:YES]) {
                [v restoreDraft];
                return;
            }
            v->_sentDraft = nil;
            [v->_files removeAllObjects];
            [v message:valueOr(result[@"reply"], @"Your instrument is ready.") user:NO];
            if (result[@"patch"]) {
                NSMutableDictionary* card = (NSMutableDictionary*)v->_messages.lastObject;
                card[@"patch"] = v->_patch;
                [v requestArt:card];
            }
            if ([result[@"review"] isEqual:@"skipped"])
                [v show:@"Sound ready. The second listening pass was unavailable." error:NO];
            if (!result[@"patch"]) {
                v->_instrumentMode = NO;
                [v syncInput];
            }
        }];
}
- (void)resynthesize {
    for (NSDictionary* f in _files)
        if (f[@"reference"]) {
            [self job:@{
                @"task" : @"resynthesize",
                @"reference" : f[@"reference"],
                @"current" : _instrument->snapshot()
            }
                     label:@"Building a local instrument"
                completion:^(SACanvas* v, NSDictionary* result) {
                    if ([v loadPatch:result[@"patch"] storeUndo:YES]) {
                        [v message:result[@"reply"] user:NO];
                        NSMutableDictionary* card = (NSMutableDictionary*)v->_messages.lastObject;
                        card[@"patch"] = v->_patch;
                        [v->_files removeObject:f];
                    }
                }];
            return;
        }
}
- (void)editPython {
    if (_job || _microphone) return;
    _panel = CodePanel;
    _source.string = _patch[@"source"];
    [_source scrollRangeToVisible:NSMakeRange(0, 0)];
    [self syncInput];
    [self.window makeFirstResponder:_source];
}
- (void)applyPython {
    if (_job) return;
    [self job:@{
        @"task" : @"compile",
        @"name" : _patch[@"name"],
        @"about" : _patch[@"about"],
        @"sources" : _patch[@"sources"],
        @"tags" : _patch[@"tags"],
        @"source" : _source.string
    }
             label:@"Checking Python"
        completion:^(SACanvas* v, NSDictionary* result) {
            NSMutableDictionary* patch = [result[@"patch"] mutableCopy];
            patch[@"master"] = @(v->_instrument->values()[Master]);
            if (v->_patch[@"art"]) patch[@"art"] = v->_patch[@"art"];
            [v loadPatch:patch storeUndo:YES];
        }];
}
- (void)addMedia:(NSDictionary*)media label:(NSString*)name {
    if (media[@"error"]) {
        [self show:media[@"error"] error:YES];
        return;
    }
    if (media[@"patch"]) {
        [self loadPatch:media[@"patch"] storeUndo:YES];
        return;
    }
    _instrumentMode = NO;
    [self syncInput];
    if (media[@"image"]) {
        if (_files.count >= 4) {
            [self show:@"Use up to four attachments at once." error:YES];
            return;
        }
        [_files addObject:@{@"image" : media[@"image"], @"label" : name}];
        [self.window makeFirstResponder:_text];
    } else if (media[@"pcm"]) {
        if (_files.count >= 4) {
            [self show:@"Use up to four attachments at once." error:YES];
            return;
        }
        [self job:@{@"task" : @"analyze", @"pcm" : media[@"pcm"]}
                 label:@"Measuring the sound"
            completion:^(SACanvas* v, NSDictionary* result) {
                NSString* label =
                    [media[@"trimmed"] boolValue] ? [name stringByAppendingString:@" (8 s)"] : name;
                [v->_files addObject:@{@"reference" : result[@"reference"], @"label" : label}];
                if ([media[@"trimmed"] boolValue]) [v show:@"Using the first 8 seconds." error:NO];
                [v.window makeFirstResponder:v->_text];
            }];
    }
    self.needsDisplay = YES;
}
- (void)nextFile {
    if (!_queue.count || _job) return;
    NSURL* file = _queue.firstObject;
    [_queue removeObjectAtIndex:0];
    [self attachURL:file];
}
- (void)attachURLs:(NSArray<NSURL*>*)urls {
    if (!urls.count || _job) return;
    for (NSURL* url in urls) {
        if ([url.pathExtension.lowercaseString isEqual:@"synthall"]) {
            if (urls.count == 1)
                [self attachURL:url];
            else
                [self show:@"Open one preset at a time." error:YES];
            return;
        }
    }
    if (_files.count + urls.count > 4) {
        [self show:@"Use up to four attachments at once." error:YES];
        return;
    }
    [_queue addObjectsFromArray:urls];
    [self nextFile];
}
- (void)attachURL:(NSURL*)url {
    [self job:@{@"task" : @"file", @"url" : url}
             label:@"Reading file"
        completion:^(SACanvas* v, NSDictionary* result) {
            [v addMedia:result label:url.lastPathComponent];
        }];
}
- (BOOL)readPasteboard:(NSPasteboard*)board {
    if (_job || _microphone || _panel) return NO;
    NSArray* urls = [board readObjectsForClasses:@[ NSURL.class ]
                                         options:@{NSPasteboardURLReadingFileURLsOnlyKey : @YES}];
    if (urls.count) {
        [self attachURLs:urls];
        return YES;
    }
    for (NSString* format in @[ NSPasteboardTypePNG, NSPasteboardTypeTIFF ]) {
        NSData* data = [board dataForType:format];
        if (data) {
            [self addMedia:SAImageData(data) label:@"Image"];
            return YES;
        }
    }
    return NO;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info {
    if (_job || _microphone || _panel) return NSDragOperationNone;
    _dropping = YES;
    self.needsDisplay = YES;
    return NSDragOperationCopy;
}
- (void)draggingExited:(id<NSDraggingInfo>)info {
    _dropping = NO;
    self.needsDisplay = YES;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
    [self draggingExited:info];
    return [self readPasteboard:info.draggingPasteboard];
}
- (void)captureSound {
    _instrumentMode = NO;
    [self syncInput];
    NSString* name = _patch[@"name"];
    [self job:@{@"task" : @"capture", @"patch" : _instrument->snapshot()}
             label:@"Resampling this instrument"
        completion:^(SACanvas* v, NSDictionary* result) {
            [v addMedia:result label:name];
        }];
}
- (void)record:(BOOL)dictation {
    if (_microphone) {
        [_microphone finish];
        return;
    }
    if (_job) return;
    if (dictation && _connection && ![_connection[@"status"] isEqual:@"connected"]) {
        _panel = SetupPanel;
        [self syncInput];
        return;
    }
    _microphone = [SAMicrophone new];
    _pending = @"Opening microphone";
    _dictation = dictation;
    _started = NSProcessInfo.processInfo.systemUptime;
    __weak SACanvas* weak = self;
    [_microphone start:dictation
        ready:^{
            SACanvas* v = weak;
            if (!v || v->_detached) return;
            v->_recording = YES;
            v->_started = NSProcessInfo.processInfo.systemUptime;
            v.needsDisplay = YES;
        }
        reply:^(NSDictionary* result) {
            SACanvas* v = weak;
            if (!v || v->_detached) return;
            v->_recording = NO;
            v->_pending = nil;
            v->_microphone = nil;
            v.needsDisplay = YES;
            if (result[@"error"]) {
                [v show:result[@"error"] error:YES];
                return;
            }
            if (!dictation) {
                [v addMedia:result label:@"Recording"];
                return;
            }
            [v job:@{@"task" : @"transcribe", @"pcm" : result[@"pcm"]}
                     label:@"Transcribing with ChatGPT"
                completion:^(SACanvas* editor, NSDictionary* words) {
                    NSString* before = editor->_text.string;
                    editor->_text.string = before.length
                                               ? [NSString stringWithFormat:@"%@ %@", before, words[@"text"]]
                                               : words[@"text"];
                    [editor.window makeFirstResponder:editor->_text];
                    [editor->_text setSelectedRange:NSMakeRange(editor->_text.string.length, 0)];
                }];
        }];
}

- (void)openShelf:(BOOL)save {
    if (_job || _microphone || _library) return;
    _panel = LibraryPanel;
    [self syncInput];
    _library = [[SALibrary alloc] initWithPatch:_instrument->snapshot() factory:bank() save:save];
    __weak SACanvas* weak = self;
    _library.closePanel = ^{
        [weak closeOverlay];
    };
    _library.selectPatch = ^(NSDictionary* item) {
        SACanvas* v = weak;
        if (!v || v->_detached) return;
        [v closeOverlay];
        if (item[@"url"])
            [v attachURL:item[@"url"]];
        else
            [v loadPatch:item storeUndo:YES];
    };
    _library.didSave = ^(NSString* name, NSURL* url) {
        SACanvas* v = weak;
        if (!v || v->_detached) return;
        if (v->_art)
            [v->_awaitingArt addObject:url];
        else if (v->_patch[@"art"])
            [SALibrary addArt:v->_patch[@"art"] toFile:url matching:v->_patch[@"source"]];
        [v closeOverlay];
        [v show:[NSString stringWithFormat:@"Saved %@ to Presets", name] error:NO];
    };
    [self addSubview:_library];
    [_library focus];
}
- (void)openFile:(BOOL)onlyPatch {
    if (!_instrument || _job || _microphone) return;
    NSOpenPanel* panel = NSOpenPanel.openPanel;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = !onlyPatch;
    UTType* patchType = [UTType typeWithFilenameExtension:@"synthall"];
    panel.allowedContentTypes = onlyPatch ? @[ patchType ] : @[ UTTypeAudio, UTTypeImage, patchType ];
    panel.prompt = onlyPatch ? @"Load" : @"Add";
    __weak SACanvas* weak = self;
    [panel beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse response) {
                      if (response == NSModalResponseOK && panel.URLs.count) [weak attachURLs:panel.URLs];
                  }];
}
- (void)saveFile {
    NSSavePanel* panel = NSSavePanel.savePanel;
    panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"synthall"] ];
    panel.nameFieldStringValue = [[_patch[@"name"] stringByReplacingOccurrencesOfString:@"/" withString:@" "]
        stringByAppendingPathExtension:@"synthall"];
    NSData* data = encodeJSON(_instrument->snapshot());
    __weak SACanvas* weak = self;
    [panel beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse response) {
                      if (response == NSModalResponseOK && panel.URL) {
                          BOOL ok = [data writeToURL:panel.URL options:NSDataWritingAtomic error:nil];
                          [weak show:ok ? @"Patch saved" : @"Could not save the patch." error:!ok];
                      }
                  }];
}
- (void)copy:(NSString*)string {
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:string forType:NSPasteboardTypeString];
    [self show:@"Copied" error:NO];
}
- (void)pick:(NSMenuItem*)item {
    if (!_instrument) return;
    switch (item.tag) {
    case Local:
        [self resynthesize];
        break;
    case OpenAudio:
        [self openFile:NO];
        break;
    case RecordAudio:
        [self record:NO];
        break;
    case OpenPatch:
        [self openFile:YES];
        break;
    case SavePatch:
        [self saveFile];
        break;
    case CaptureSound:
        [self captureSound];
        break;
    case CopyPython:
        [self copy:_patch[@"source"]];
        break;
    case EditPython:
        [self editPython];
        break;
    case Silence:
        [self releaseKeys];
        _instrument->panic();
        break;
    default:
        break;
    }
}
- (void)menu:(int)action {
    NSMenu* menu = [NSMenu new];
    menu.autoenablesItems = NO;
    auto add = [&](NSString* title, int tag) {
        auto* item = [menu addItemWithTitle:title action:@selector(pick:) keyEquivalent:@""];
        item.tag = tag;
        item.target = self;
        item.enabled = (!_job && !_microphone) || tag == SavePatch || tag == CopyPython || tag == Silence;
    };
    if (action == Add) {
        add(@"Add audio or image...", OpenAudio);
        add(@"Record a sound", RecordAudio);
        if ([self hasAudio]) add(@"Make an instant patch offline", Local);
        add(@"Resample current sound", CaptureSound);
        add(@"Open patch...", OpenPatch);
    } else {
        add(@"Open patch...", OpenPatch);
        add(@"Save patch as...", SavePatch);
        if (action == More) {
            [menu addItem:NSMenuItem.separatorItem];
            add(@"Resample current sound", CaptureSound);
            add(@"Edit Python...", EditPython);
            add(@"Copy Python", CopyPython);
            [menu addItem:NSMenuItem.separatorItem];
            add(@"All notes off", Silence);
        }
    }
    NSRect r = box(action);
    menu.appearance = self.appearance;
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(r.origin.x, NSMaxY(r) + 3) inView:self];
}
- (void)action:(int)action {
    if (!_instrument) return;
    _notice = nil;
    if (action) [self ease:.125];
    if (action >= 300 && action < 300 + int([_connection[@"models"] count])) {
        NSDictionary* choice = _connection[@"models"][action - 300];
        if ([self hasAudio] && ![choice[@"modalities"] containsObject:@"audio"]) {
            [self show:@"This model cannot hear attached audio." error:YES];
        } else
            [self selectModel:choice];
        return;
    }
    if (action >= 200 && action < 200 + int(_messages.count)) {
        NSDictionary* past = _messages[action - 200][@"patch"];
        if (past && !_job && !_microphone) {
            if ([past[@"source"] isEqual:_patch[@"source"]] && [past[@"name"] isEqual:_patch[@"name"]]) {
                _instrumentMode = YES;
                [self syncInput];
            } else
                [self loadPatch:past storeUndo:YES];
        }
        return;
    }
    if (action >= FirstFile && action < FirstFile + int(_files.count)) {
        if (!_job && !_microphone) [_files removeObjectAtIndex:action - FirstFile];
        self.needsDisplay = YES;
        return;
    }
    switch (action) {
    case ModelMenu:
        if (_panel == ModelPanel) {
            [self closeOverlay];
            break;
        }
        if (![_connection[@"models"] count]) {
            [self action:Setup];
            break;
        }
        _panel = ModelPanel;
        _modelList = NO;
        _listOffset = 0;
        [self syncInput];
        break;
    case ChooseModel:
        _modelList = YES;
        _listOffset = 0;
        break;
    case ModelBack:
        _modelList = NO;
        break;
    case Chat:
    case InstrumentTab:
        _instrumentMode = action == InstrumentTab;
        if (!_instrumentMode && !_connection) [self connect:NO];
        [self syncInput];
        break;
    case Setup:
        _panel = SetupPanel;
        [self syncInput];
        if (!_connection) [self connect:NO];
        break;
    case Close:
    case Cancel:
        [self closeOverlay];
        break;
    case Apply:
        [self applyPython];
        break;
    case CopyCommand:
        if ([_connection[@"status"] isEqual:@"missing"])
            [self copy:SAInstallCommand()];
        else if ([_connection[@"status"] isEqual:@"login"])
            [self copy:@"codex login"];
        break;
    case Connect:
        if ([_connection[@"status"] isEqual:@"connected"])
            [self closeOverlay];
        else if ([_connection[@"status"] isEqual:@"login"])
            [self connect:YES];
        else if ([_connection[@"status"] isEqual:@"missing"])
            [self action:Docs];
        else
            [self connect:NO];
        break;
    case Check:
        [self connect:NO];
        break;
    case Docs:
        [NSWorkspace.sharedWorkspace
            openURL:[NSURL URLWithString:@"https://developers.openai.com/codex/cli/"]];
        break;
    case Prompt1:
    case Prompt2:
    case Prompt3:
        _text.string = _ideas[action - Prompt1][@"prompt"];
        [self.window makeFirstResponder:_text];
        [_text setSelectedRange:NSMakeRange(_text.string.length, 0)];
        break;
    case Add:
        if (_microphone)
            [self stopJob];
        else
            [self menu:action];
        break;
    case More:
        [self menu:action];
        break;
    case Presets:
        [self openShelf:NO];
        break;
    case Record:
    case Dictate:
        [self record:action == Dictate];
        break;
    case Send:
        [self sendRequest];
        break;
    case Undo:
    case Redo:
        [self stepHistory:action == Redo];
        break;
    case Previous:
    case Next: {
        if (_job || _microphone) break;
        int size = int(bank().count);
        int next = (_bankIndex + size + (action == Previous ? -1 : 1)) % size;
        if (_bankIndex == -1 && action == Previous) next = size - 1;
        [self loadPatch:bank()[next] storeUndo:YES];
        break;
    }
    case PageDown:
    case PageUp:
        _page =
            std::clamp(_page + (action == PageUp ? 1 : -1), 0, (int([_patch[@"controls"] count]) - 1) / 8);
        break;
    case Raise:
    case Lower:
        [self releaseKeys];
        _root = std::clamp(_root + (action == Raise ? 12 : -12), 0, 84);
        break;
    default:
        break;
    }
    self.needsDisplay = YES;
}
- (int)parameterAt:(NSPoint)p {
    if (_panel || !_instrument) return -1;
    for (int i : {Bend, Wheel, Master, Dry})
        if (NSPointInRect(p, box(FirstParameter + i))) return i;
    if (_instrumentMode) {
        int n = std::min(8, int([_patch[@"controls"] count]) - _page * 8);
        for (int j = 0; j < n; ++j)
            if (NSPointInRect(p, controlBox(j, n))) return j + 8 * _page;
    }
    return -1;
}
- (int)actionAt:(NSPoint)p {
    if (_panel == ModelPanel) {
        if (_modelList) {
            int count = int([_connection[@"models"] count]);
            if (!NSPointInRect(p, modelList(count))) return Close;
            for (int i = _listOffset; i < std::min(count, _listOffset + 9); ++i)
                if (NSPointInRect(p, modelRow(i - _listOffset, count))) return 300 + i;
            return ModelBack;
        }
        if (NSPointInRect(p, chooseModel())) return ChooseModel;
        if (NSPointInRect(p, rail())) return EffortControl;
        return NSPointInRect(p, chooser()) ? None : Close;
    }
    if (_panel == SetupPanel) {
        for (int i : {Close, Connect, Check, Docs, CopyCommand})
            if (NSPointInRect(p, box(i))) return i;
        return NSPointInRect(p, rect(224, 146, 472, 364)) ? None : Close;
    }
    if (_panel == CodePanel) {
        for (int i : {Apply, Cancel})
            if (NSPointInRect(p, box(i))) return i;
        return None;
    }
    int parameter = [self parameterAt:p];
    if (parameter >= 0) return FirstParameter + parameter;
    for (int i :
         {Chat, InstrumentTab, Undo, Redo, Setup, Presets, Previous, Next, More, Lower, Raise, Keyboard})
        if (NSPointInRect(p, box(i))) return i;
    if (_instrumentMode) {
        if ([_patch[@"controls"] count] > 8)
            for (int i : {PageDown, PageUp})
                if (NSPointInRect(p, box(i))) return i;
    } else {
        for (int i : {Add, Dictate, Send})
            if (NSPointInRect(p, box(i))) return i;
        if (_microphone && NSPointInRect(p, box(Record))) return Record;
        if (!_microphone && NSPointInRect(p, modelChip(_model, _effort))) return ModelMenu;
        if (!_messages.count && !_files.count && !_pending)
            for (int i = 0; i < 3; ++i)
                if (NSPointInRect(p, suggestionBox(_ideas, i))) return Prompt1 + i;
        if (!_pending && _messages.count)
            for (NSDictionary* hit in _cards)
                if (NSPointInRect(p, [hit[@"frame"] rectValue])) return 200 + [hit[@"index"] intValue];
        if (!_pending && !_check && ![_connection[@"status"] isEqual:@"connected"] &&
            NSPointInRect(p, rect(618, 70, 272, 29)))
            return Setup;
        if (!_sentDraft)
            for (int i = 0; i < int(_files.count); ++i)
                if (NSPointInRect(p, removeAttachment(attachment(_files, i)))) return FirstFile + i;
    }
    return None;
}
- (int)pitch:(NSPoint)p {
    if (!NSPointInRect(p, box(Keyboard))) return -1;
    for (bool black : {true, false})
        for (int i = 0; i < 22; ++i) {
            if (black && (i == 21 || whiteKey(i + 1) - whiteKey(i) != 2)) continue;
            if (NSPointInRect(p, NSInsetRect(keyRect(i, black), black ? 0 : -.62, 0)))
                return _root + whiteKey(i) + black;
        }
    return -1;
}
- (void)key:(int)pitch velocity:(float)velocity {
    if (pitch < 0 || pitch > 127 || !_instrument) return;
    if (_keyDown[pitch] == (velocity > 0)) return;
    _keyDown[pitch] = velocity > 0;
    _instrument->key(pitch, velocity);
    self.needsDisplay = YES;
}
- (void)setPiano:(NSPoint)p {
    int note = [self pitch:p];
    if (note == _piano) return;
    [self key:_piano velocity:0];
    _piano = note;
    [self key:note velocity:std::clamp(float(.38 + (p.y - 546) * .007), .25f, 1.f)];
}
- (void)releaseKeys {
    if (!_instrument) return;
    for (int i = 0; i < 128; ++i)
        if (_keyDown[i]) [self key:i velocity:0];
    std::fill_n(_computer, 128, -1);
    _piano = -1;
    [self endGesture];
}
- (BOOL)handleKey:(unichar)key down:(BOOL)down {
    if (!_instrument || _panel || !key || key > 127 || self.window.firstResponder != self) return NO;
    const char* keys = "awsedftgyhujkolp;";
    int letter = std::tolower(int(key));
    const char* ptr = std::strchr(keys, letter);
    if (!ptr) return NO;
    if (down) {
        if (_computer[letter] < 0) {
            _computer[letter] = _root + 12 + int(ptr - keys);
            [self key:_computer[letter] velocity:.82f];
        }
    } else {
        [self key:_computer[letter] velocity:0];
        _computer[letter] = -1;
    }
    return YES;
}
- (void)keyDown:(NSEvent*)event {
    if (event.keyCode == 53) {
        if (_pending)
            [self stopJob];
        else
            [self closeOverlay];
        return;
    }
    NSString* s = event.charactersIgnoringModifiers;
    if (event.modifierFlags & NSEventModifierFlagCommand) {
        if ([s isEqual:@"s"] && !_panel) {
            [self openShelf:YES];
            return;
        }
        if ([s isEqual:@"v"] && [self readPasteboard:NSPasteboard.generalPasteboard]) return;
        if ([s.lowercaseString isEqual:@"z"]) {
            [self stepHistory:(event.modifierFlags & NSEventModifierFlagShift) != 0];
            return;
        }
    } else if (s.length && [self handleKey:[s characterAtIndex:0] down:YES])
        return;
    [super keyDown:event];
}
- (void)keyUp:(NSEvent*)event {
    NSString* s = event.charactersIgnoringModifiers;
    if (!s.length || ![self handleKey:[s characterAtIndex:0] down:NO]) [super keyUp:event];
}
- (BOOL)resignFirstResponder {
    [self releaseKeys];
    return [super resignFirstResponder];
}
- (void)updateTrackingAreas {
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                             options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited |
                                                     NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                               owner:self
                                            userInfo:nil];
    [self addTrackingArea:_tracking];
    [super updateTrackingAreas];
}
- (NSPoint)point:(NSEvent*)event {
    return [self convertPoint:event.locationInWindow fromView:nil];
}
- (void)mouseMoved:(NSEvent*)event {
    int hover = [self actionAt:[self point:event]];
    if (_hover != hover) {
        if (_drag < 0 && _piano < 0) [self ease:.115];
        _hover = hover;
        self.needsDisplay = YES;
    }
    if (hover >= FirstParameter && hover < FirstParameter + NumParams && hover != FirstParameter + Dry)
        [NSCursor.resizeUpDownCursor set];
    else if (hover)
        [NSCursor.pointingHandCursor set];
    else
        [NSCursor.arrowCursor set];
}
- (void)mouseExited:(NSEvent*)event {
    [self ease:.115];
    _hover = None;
    self.needsDisplay = YES;
}
- (void)endGesture {
    if (_drag < 0 || !_instrument) return;
    if (_drag == Bend) _instrument->gesture(Bend, .5);
    _instrument->endEdit(paramID(_drag));
    _drag = -1;
}
- (void)dragTo:(NSPoint)p fine:(BOOL)fine {
    if (_drag < 0 || !_instrument) return;
    int index = _drag % 8;
    int n = std::min(8, int([_patch[@"controls"] count]) - _page * 8);
    NSString* kind = _drag < kMacros && _drag < int([_patch[@"controls"] count])
                         ? _patch[@"controls"][_drag][@"kind"]
                         : @"";
    if (_drag == Master && !fine)
        _dragValue = (p.x - 734) / 99;
    else if ((_drag == Bend || _drag == Wheel) && !fine)
        _dragValue = (604 - p.y) / 50;
    else if ([kind isEqual:@"slider"] && !fine)
        _dragValue = (p.x - NSMidX(controlBox(index, n)) + 59) / 118;
    else
        _dragValue += float((_last.y - p.y + p.x - _last.x) / (fine ? 1250. : 145.));
    _last = p;
    _dragValue = std::clamp(_dragValue, 0.f, 1.f);
    _instrument->gesture(_drag, _dragValue);
    self.needsDisplay = YES;
}
- (void)mouseDown:(NSEvent*)event {
    if (!_instrument) return;
    NSPoint p = [self point:event];
    int hit = [self actionAt:p];
    if (!hit && !_panel && !_instrumentMode && NSPointInRect(p, composer(_files.count && !_sentDraft))) {
        [self.window makeFirstResponder:_text];
        return;
    }
    [self.window makeFirstResponder:self];
    if (hit == EffortControl) {
        _sliding = YES;
        [self setReasoningAt:p];
        return;
    }
    if (hit == Keyboard) {
        [self setPiano:p];
        return;
    }
    if (hit >= FirstParameter && hit < FirstParameter + NumParams) {
        _last = p;
        _drag = hit - FirstParameter;
        _dragValue = _instrument->getParamNormalized(paramID(_drag));
        _instrument->beginEdit(paramID(_drag));
        auto* param = _instrument->getParameterObject(paramID(_drag));
        if (event.clickCount >= 2 || (event.modifierFlags & NSEventModifierFlagOption)) {
            _instrument->gesture(_drag, param->getInfo().defaultNormalizedValue);
            [self endGesture];
        } else if (param->getInfo().stepCount == 1) {
            _instrument->gesture(_drag, _dragValue < .5 ? 1 : 0);
            [self endGesture];
        } else
            [self dragTo:p fine:(event.modifierFlags & NSEventModifierFlagShift) != 0];
        self.needsDisplay = YES;
        return;
    }
    [self action:hit];
}
- (void)mouseDragged:(NSEvent*)event {
    if (_sliding) {
        [self setReasoningAt:[self point:event]];
        return;
    }
    if (_drag >= 0)
        [self dragTo:[self point:event] fine:(event.modifierFlags & NSEventModifierFlagShift) != 0];
    else if (_piano >= 0)
        [self setPiano:[self point:event]];
}
- (void)mouseUp:(NSEvent*)event {
    _sliding = NO;
    [self endGesture];
    if (_piano >= 0) {
        [self key:_piano velocity:0];
        _piano = -1;
    }
}
- (void)scrollWheel:(NSEvent*)event {
    if (_panel == ModelPanel && _modelList) {
        int limit = std::max(0, int([_connection[@"models"] count]) - 9);
        _listOffset = std::clamp(_listOffset + (event.scrollingDeltaY < 0 ? 1 : -1), 0, limit);
        self.needsDisplay = YES;
        return;
    }
    if (!_panel && !_instrumentMode && _messages.count) {
        double delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10);
        _scroll = std::clamp(_scroll + delta, 0., _maxScroll);
        self.needsDisplay = YES;
    } else
        [super scrollWheel:event];
}
@end

namespace synth {
class View final : public EditorView, public IParameterFinder {
    SACanvas* canvas = nil;
    Instrument* owner;
    double scale = 1;

  public:
    explicit View(Instrument* plugin) : EditorView(plugin, nullptr), owner(plugin) {
        rect = ViewRect(0, 0, W, H);
    }
    ~View() override {
        if (canvas) removed();
    }
    tresult PLUGIN_API isPlatformTypeSupported(FIDString type) override {
        return type && std::strcmp(type, kPlatformTypeNSView) == 0 ? kResultTrue : kResultFalse;
    }
    tresult PLUGIN_API attached(void* parent, FIDString type) override {
        if (canvas || !parent || isPlatformTypeSupported(type) != kResultTrue) return kResultFalse;
        NSView* view = (__bridge NSView*)parent;
        canvas = [[SACanvas alloc] initWithInstrument:owner];
        [view addSubview:canvas];
        fit();
        return EditorView::attached(parent, type);
    }
    void fit() {
        scale = rect.getWidth() / W;
        [canvas setFrame:NSMakeRect(0, 0, rect.getWidth(), rect.getHeight())];
        [canvas setBounds:NSMakeRect(0, 0, W, H)];
        canvas.needsDisplay = YES;
    }
    tresult PLUGIN_API removed() override {
        [canvas detach];
        [canvas removeFromSuperview];
        canvas = nil;
        return EditorView::removed();
    }
    tresult PLUGIN_API onSize(ViewRect* size) override {
        if (!size || size->getWidth() <= 0 || size->getHeight() <= 0) return kInvalidArgument;
        auto result = EditorView::onSize(size);
        fit();
        return result;
    }
    tresult PLUGIN_API canResize() override { return kResultTrue; }
    tresult PLUGIN_API checkSizeConstraint(ViewRect* size) override {
        if (!size) return kInvalidArgument;
        double s = std::clamp(std::min(size->getWidth() / W, size->getHeight() / H), .8, 1.8);
        size->right = size->left + int32(std::round(W * s));
        size->bottom = size->top + int32(std::round(H * s));
        return kResultTrue;
    }
    tresult PLUGIN_API findParameter(int32 x, int32 y, ParamID& result) override {
        if (!canvas) return kResultFalse;
        int slot = [canvas parameterAt:NSMakePoint(x / scale, y / scale)];
        if (slot < 0) return kResultFalse;
        result = paramID(slot);
        return kResultTrue;
    }
    tresult PLUGIN_API onKeyDown(char16 key, int16, int16 modifiers) override {
        return !modifiers && [canvas handleKey:key down:YES] ? kResultTrue : kResultFalse;
    }
    tresult PLUGIN_API onKeyUp(char16 key, int16, int16) override {
        return [canvas handleKey:key down:NO] ? kResultTrue : kResultFalse;
    }
    tresult PLUGIN_API onFocus(TBool focus) override {
        if (!focus) [canvas releaseKeys];
        return kResultOk;
    }
    DEFINE_INTERFACES
    DEF_INTERFACE(IParameterFinder)
    END_DEFINE_INTERFACES(EditorView)
    REFCOUNT_METHODS(EditorView)
};

IPlugView* PLUGIN_API Instrument::createView(FIDString type) {
    return type && std::strcmp(type, ViewType::kEditor) == 0 ? new View(this) : nullptr;
}
} // namespace synth
