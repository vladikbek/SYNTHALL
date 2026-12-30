#include "Plugin.hpp"
#include "ChatLook.hpp"
#include "Library.hpp"
#include "LibraryLook.hpp"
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
- (BOOL)mount:(NSView*)parent;
- (void)resizeHost:(NSSize)size;
- (void)unmount;
- (void)releaseKeys;
- (BOOL)handleKey:(unichar)key down:(BOOL)down;
- (int)parameterAt:(NSPoint)point;
- (BOOL)readPasteboard:(NSPasteboard*)board;
- (void)sendRequest;
- (void)closeOverlay;
@end

@interface SACover : NSObject
@property (nonatomic, strong) SAJob* task;
@property (nonatomic, strong) NSMutableDictionary* card;
@property (nonatomic, copy) NSArray<NSString*>* tags;
@property (nonatomic, strong) NSMutableArray<NSURL*>* files;
@property (nonatomic, copy) NSString* image;
@property (nonatomic) BOOL finished;
@end
@implementation SACover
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
constexpr int NoPanel = 0, SetupPanel = 1, CodePanel = 2, LibraryPanel = 3, ModelPanel = 4, ResetPanel = 5,
              AboutPanel = 6;
enum MenuItem {
    OpenAudio = 400,
    OpenPatch,
    SavePatch,
    EditPython,
    CaptureSound,
    Silence,
    CopyPython,
    RetryArt,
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
    SAJob *_job, *_check;
    SAConversation* _conversation;
    NSMutableSet<SACover*>* _covers;
    SACover *_draftCover, *_nowCover;
    NSArray* _remembered;
    NSDictionary* _before;
    __weak NSView* _parent;
    double _stageStart, _progress;
    SALibrary* _library;
    NSMutableArray* _cards;
    NSMutableArray<NSURL*>* _queue;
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
    int _stage, _page, _hover, _drag, _root, _piano;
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
        _covers = [NSMutableSet set];
        _queue = [NSMutableArray array];
        _piano = -1;
        _root = 48;
        _drag = -1;
        _phase = .25;
        _ideas = ideas::draw();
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
        if ([_patch[@"empty"] boolValue]) _instrumentMode = NO;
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
        for (int item : {Fresh, QuickSave, More, About, Presets}) {
            [self addToolTipRect:box(item) owner:self userData:reinterpret_cast<void*>(intptr_t(item))];
        }
        [self setAccessibilityLabel:@"SYNTHALL instrument"];
        [self setAccessibilityRole:NSAccessibilityGroupRole];
    }
    return self;
}
- (BOOL)isFlipped {
    return YES;
}
- (NSString*)view:(NSView*)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)p userData:(void*)data {
    if (_panel) return @"";
    switch (reinterpret_cast<intptr_t>(data)) {
    case Fresh:
        return @"New sound";
    case About:
        return @"About SYNTHALL";
    case Presets:
        return @"Saved presets";
    case QuickSave:
        return @"Save preset";
    default:
        return @"Sound menu";
    }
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

// The VST host owns its native window, title, visibility and size.
// Retain the editing session when the host temporarily removes the view.
- (BOOL)mount:(NSView*)parent {
    if (_parent && _parent != parent) return NO;
    _parent = parent;
    [parent addSubview:self];
    [self update];
    self.needsDisplay = YES;
    return YES;
}
- (void)resizeHost:(NSSize)size {
    [self setFrame:NSMakeRect(0, 0, size.width, size.height)];
    self.bounds = rect(0, 0, W, H);
    self.needsDisplay = YES;
}
- (void)unmount {
    [self releaseKeys];
    [self endGesture];
    [_microphone cancel];
    _microphone = nil;
    if (_recording) {
        _recording = NO;
        _pending = nil;
    }
    [self removeFromSuperview];
    _parent = nil;
}
- (void)detach {
    if (_detached) return;
    _detached = YES;
    [self releaseKeys];
    [_timer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_job cancel];
    [self retireConversation];
    [_check cancel];
    [_microphone cancel];
    for (SACover* job in _covers)
        [job.task cancel];
    [_covers removeAllObjects];
    _parent = nil;
    [self removeFromSuperview];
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
    if (_patch[@"rootKey"]) {
        int key = [_patch[@"rootKey"] intValue];
        if (key < _root || key > _root + 36) _root = std::clamp((key / 12 - 1) * 12, 0, 84);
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
        [self retireConversation];
        [self releaseKeys];
        [_undo removeAllObjects];
        [_redo removeAllObjects];
        [_messages removeAllObjects];
        [_files removeAllObjects];
        _text.string = @"";
        [_library removeFromSuperview];
        _library = nil;
        _panel = NoPanel;
        _remembered = nil;
        _nowCover = nil;
        [self refreshPatch];
        _instrumentMode = ![_patch[@"empty"] boolValue];
        if ([_patch[@"empty"] boolValue]) _instrumentMode = NO;
        [self syncInput];
    }
    if (!self.window) return;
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
        int rank = [state isEqual:@"listen"]    ? 1
                   : [state isEqual:@"test"]    ? 3
                   : [state isEqual:@"compare"] ? 4
                                                : 2;
        int stage = _hasReference ? rank : std::max(1, rank - 1);
        if (stage > std::abs(_stage)) {
            _stage = _hasReference ? stage : -stage;
            _stageStart = now;
            [self ease:.13];
        }
        if ([state isEqual:@"repair"])
            _pending = @"Refining the sound";
        else if (rank == 4)
            _pending = _hasReference ? @"Comparing the sound" : @"Reviewing the sound";
        else if (rank == 3)
            _pending = @"Checking the sound";
        else if (rank == 1)
            _pending = @"Listening to the reference";
        else
            _pending = @"Designing your instrument";
    }
    if (_sentDraft && _stage) {
        double elapsed = std::max(0., now - _stageStart);
        double speed = _stage == 1 ? .52 : std::abs(_stage) == (_hasReference ? 2 : 1) ? 12. : 3.4;
        double target = std::abs(_stage) - 1 + .965 - .89 * std::exp(-elapsed / speed);
        _progress = std::max(_progress, _progress + (target - _progress) * .24);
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
    if (changed || _pending || _recording || _panel == AboutPanel || meter > .0005) {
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
    shell(_instrumentMode, _hover, _undo.count, _redo.count, _sentDraft != nil, _phase);
    if (_instrumentMode) {
        float wave[768];
        _instrument->scope(wave, 768);
        instrument(_patch, values, _page, _hover, meter > .001 ? wave : nullptr, _phase);
    } else {
        if (_messages.count || _pending) {
            [_cards removeAllObjects];
            _maxScroll = chatFeed(_messages, _scroll, _files.count && !_sentDraft, _phase, [self busyLabel],
                                  _hover, _stage, _cards,
                                  NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion
                                      ? std::max(0, std::abs(_stage) - 1) + .52
                                      : _progress);
        } else
            home(_hover, _phase, _files.count, _ideas);
        bool pendingFiles = _files.count && !_sentDraft;
        input(_hover, !_text.string.length, _job != nil, _microphone != nil,
              self.window.firstResponder == _text, _dictation, pendingFiles, [self hasAudio],
              _sentDraft != nil);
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
    NSString* activity = !_pending && _nowCover && !_nowCover.finished ? @"Creating cover" : nil;
    keyboard(_patch, values, _hover, _root, playing, meter, _instrument->count(), activity);
    disk(box(QuickSave), white([_patch[@"empty"] boolValue] ? .25 : .76));
    if (_panel == ResetPanel) confirmReset(_hover);
    if (_panel == AboutPanel) aboutPanel(_hover, _phase);
    if (_dropping) rim(rect(15, 65, 890, 578), 16, accent(), 2.5);
    if (_panel == ModelPanel)
        modelPopover(_model, _effort, _connection[@"models"], _modelList, _hover, _listOffset,
                     [self hasAudio], _position);
    if (_panel == SetupPanel) setupPanel(_connection, _hover, _check != nil);
    if (_panel == CodePanel) codePanel(_hover, _job != nil);
    if (_notice) toast(_notice, _panel ? 102 : 68, _warn);
}

- (void)retireConversation {
    [_conversation invalidate];
    _conversation = nil;
}
- (void)selectModel:(NSDictionary*)chosen {
    if (!chosen) return;
    if (_model && ![_model[@"id"] isEqual:chosen[@"id"]]) [self retireConversation];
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
    if (login) [self retireConversation];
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
    if (_before) {
        [_messages setArray:_before[@"chat"]];
        _before = nil;
    }
    if (_sentDraft && !_text.string.length) _text.string = _sentDraft;
    _sentDraft = nil;
    _stage = 0;
}
- (void)stopJob {
    if (_sentDraft) [self retireConversation];
    [self restoreDraft];
    [self cancelDraftCover];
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
    _stageStart = _started = NSProcessInfo.processInfo.systemUptime;
    _pending = status;
    _scroll = 0;
    __weak SACanvas* weak = self;
    uint64_t revision = _revision;
    BOOL chat = [request[@"keepAlive"] boolValue];
    if (chat && !_conversation) _conversation = [SAConversation new];
    _job = [SAJob
             request:request
        conversation:chat ? _conversation : nil
               reply:^(NSDictionary* result) {
                   SACanvas* v = weak;
                   if (!v || v->_detached) return;
                   v->_job = nil;
                   v->_pending = nil;
                   v->_stage = 0;
                   [v ease:.16];
                   v.needsDisplay = YES;
                   if (revision != v->_instrument->version()) return;
                   for (NSString* mid in result[@"receipts"])
                       [v received:mid];
                   if (result[@"error"]) {
                       if (chat) [v retireConversation];
                       [v cancelDraftCover];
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
    // Retain the words for a cold restart, but not an unlimited number
    // of large preset snapshots and source images. Undo owns its copies.
    if (_messages.count > 60) {
        NSUInteger i = _messages.count - 61;
        NSDictionary* item = _messages[i];
        if (item[@"patch"] || item[@"attachments"]) {
            NSMutableDictionary* words = item.mutableCopy;
            [words removeObjectsForKeys:@[ @"patch", @"attachments" ]];
            _messages[i] = words;
        }
    }
    _scroll = 0;
    self.needsDisplay = YES;
}

// One immutable history entry per completed user action. Message metadata
// may still receive cover artwork. Audio never becomes part of a chat log
// on disk, and undo does not reload or rerun the model.
- (NSDictionary*)checkpoint {
    NSMutableDictionary* entry = [@{
        @"patch" : _instrument->snapshot(),
        @"chat" : _messages.copy,
        @"root" : @(_root),
        @"scroll" : @(_scroll),
        @"page" : @(_page)
    } mutableCopy];
    if (_remembered) entry[@"originals"] = _remembered;
    if (_nowCover) entry[@"cover"] = _nowCover;
    return entry.copy;
}
- (void)remember:(NSDictionary*)entry {
    if (!entry) return;
    [_undo addObject:entry];
    if (_undo.count > 18) [_undo removeObjectAtIndex:0];
    [_redo removeAllObjects];
}
- (BOOL)loadPatch:(NSDictionary*)patch storeUndo:(BOOL)store {
    if (!_instrument || !patch) return NO;
    [self releaseKeys];
    NSDictionary* previous = store ? (_before ? _before : [self checkpoint]) : nil;
    if (!_instrument->install(patch, true)) {
        [self retireConversation];
        [self show:@"That patch is incompatible. Your current sound is unchanged." error:YES];
        return NO;
    }
    if (!_sentDraft) [self retireConversation];
    _nowCover = nil;
    if (store) {
        [self remember:previous];
        _before = nil;
    }
    [self refreshPatch];
    _instrumentMode = ![_patch[@"empty"] boolValue];
    _panel = NoPanel;
    [self syncInput];
    [self.window makeFirstResponder:self];
    return YES;
}
- (void)applyCover:(SACover*)job {
    if (!_instrument || !job.card || !job.finished) return;
    if (!job.image.length) {
        if (_nowCover == job) [self show:@"Cover unavailable. Retry in the sound menu." error:NO];
        return;
    }
    NSMutableDictionary* patch = [job.card[@"patch"] mutableCopy];
    if (!patch) return;
    patch[@"art"] = job.image;
    job.card[@"patch"] = patch.copy;
    if (_nowCover == job && _instrument->setArt(job.image, _revision)) {
        _patch = _instrument->snapshot();
        job.card[@"patch"] = _patch;
    }
    for (NSURL* url in job.files)
        [SALibrary addArt:job.image toFile:url matching:patch[@"source"]];
    [job.files removeAllObjects];
    for (NSMutableArray* stack in @[ _undo, _redo ])
        for (NSUInteger i = 0; i < stack.count; ++i) {
            NSDictionary* item = stack[i][@"patch"];
            if (!item[@"art"] && [item[@"name"] isEqual:patch[@"name"]] &&
                [item[@"source"] isEqual:patch[@"source"]] && [item[@"sources"] isEqual:patch[@"sources"]]) {
                NSMutableDictionary* updated = item.mutableCopy;
                updated[@"art"] = job.image;
                NSMutableDictionary* entry = [stack[i] mutableCopy];
                entry[@"patch"] = updated.copy;
                stack[i] = entry.copy;
            }
        }
    [self ease:.18];
    self.needsDisplay = YES;
}
- (SACover*)startCover:(NSArray*)tags {
    if (!tags.count || !_instrument) return nil;
    SACover* job = [SACover new];
    job.files = [NSMutableArray array];
    job.tags = tags;
    [_covers addObject:job];
    __weak SACanvas* weak = self;
    __weak SACover* ticket = job;
    job.task = [SAJob request:@{@"task" : @"cover", @"tags" : tags}
                        reply:^(NSDictionary* result) {
                            SACanvas* v = weak;
                            SACover* cover = ticket;
                            if (!v || v->_detached || !cover) return;
                            cover.finished = YES;
                            cover.image = result[@"art"];
                            cover.task = nil;
                            [v applyCover:cover];
                            [v->_covers removeObject:cover];
                        }];
    return job;
}
- (void)cancelDraftCover {
    [_draftCover.task cancel];
    if (_draftCover) [_covers removeObject:_draftCover];
    _draftCover = nil;
}
- (void)requestArt:(NSMutableDictionary*)card {
    if (!_instrument || _patch[@"art"] || ![_patch[@"tags"] count]) {
        [self cancelDraftCover];
        return;
    }
    if (_draftCover &&
        ![[_draftCover.tags.firstObject lowercaseString] isEqual:[_patch[@"tags"][0] lowercaseString]])
        [self cancelDraftCover];
    _nowCover = _draftCover ? _draftCover : [self startCover:_patch[@"tags"]];
    _draftCover = nil;
    _nowCover.card = card ? card : [@{@"patch" : _patch} mutableCopy];
    [self applyCover:_nowCover];
}
- (void)clearSound {
    [self stopJob];
    [self retireConversation];
    [self releaseKeys];
    [self endGesture];
    _instrument->panic();
    for (SACover* job in _covers)
        [job.task cancel];
    [_covers removeAllObjects];
    _nowCover = _draftCover = nil;
    _remembered = nil;
    [_queue removeAllObjects];
    [_messages removeAllObjects];
    [_cards removeAllObjects];
    [_files removeAllObjects];
    [_undo removeAllObjects];
    [_redo removeAllObjects];
    [_instrument->ui removeAllObjects];
    _text.string = @"";
    _source.string = @"";
    [_text.undoManager removeAllActionsWithTarget:_text];
    _stage = 0;
    _scroll = _maxScroll = 0;
    _ideas = ideas::draw();
    _instrument->install(emptyState(), true);
    [self refreshPatch];
    _instrumentMode = NO;
    _panel = NoPanel;
    _root = 48;
    [self syncInput];
    [self.window makeFirstResponder:_text];
}
- (void)received:(NSString*)identifier {
    if (!identifier.length) return;
    for (NSMutableDictionary* message in _messages)
        if ([message[@"id"] isEqual:identifier]) {
            message[@"received"] = @YES;
            self.needsDisplay = YES;
            return;
        }
}

- (void)stepHistory:(BOOL)forward {
    NSMutableArray* from = forward ? _redo : _undo;
    NSMutableArray* to = forward ? _undo : _redo;
    if (!from.count || _job || _microphone) return;
    NSDictionary* current = [self checkpoint];
    NSDictionary* entry = from.lastObject;
    BOOL instrument = _instrumentMode;
    if ([self loadPatch:entry[@"patch"] storeUndo:NO]) {
        [to addObject:current];
        [from removeLastObject];
        [_messages setArray:entry[@"chat"]];
        [_cards removeAllObjects];
        _root = [entry[@"root"] intValue];
        _page = [entry[@"page"] intValue];
        _scroll = [entry[@"scroll"] doubleValue];
        _remembered = entry[@"originals"];
        _nowCover = entry[@"cover"];
        _instrumentMode = instrument && ![_patch[@"empty"] boolValue];
        [self syncInput];
        [self ease:.15];
    }
}
- (void)sendRequest {
    if (!_instrument) return;
    if (_microphone) {
        [_microphone finish];
        return;
    }
    if (_panel) return;
    NSString* prompt =
        [_text.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (prompt.length > 4000) {
        [self show:@"Keep your request under 4,000 characters." error:YES];
        return;
    }
    if (_job) {
        if (!_sentDraft) {
            [self stopJob];
            return;
        }
        if (!prompt.length) {
            [self.window makeFirstResponder:_text];
            return;
        }
        NSString* mid = NSUUID.UUID.UUIDString;
        if (![_job steer:prompt identifier:mid]) return;
        _text.string = @"";
        [self message:prompt user:YES];
        ((NSMutableDictionary*)_messages.lastObject)[@"id"] = mid;
        [self.window makeFirstResponder:_text];
        [self ease:.11];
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
    request[@"stream"] = @YES;
    request[@"keepAlive"] = @YES;
    request[@"clientId"] = NSUUID.UUID.UUIDString;
    request[@"transport"] = _instrument->transportInfo();
    request[@"fresh"] = @([_patch[@"empty"] boolValue]);
    if (_remembered.count && ![self hasAudio]) request[@"remembered"] = _remembered;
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
        NSMutableArray* history = [NSMutableArray array];
        for (NSDictionary* m in _messages)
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
    _before = [self checkpoint];
    _sentDraft = _text.string;
    _text.string = @"";
    _hasReference = references.count > 0 || _remembered.count > 0 || [_patch[@"sources"] count] > 0;
    _progress = 0;
    _stage = _hasReference ? 1 : -1;
    [self ease:.17];
    [self message:prompt user:YES];
    ((NSMutableDictionary*)_messages.lastObject)[@"id"] = request[@"clientId"];
    NSUInteger initialIndex = _messages.count - 1;
    if (attachments.count) {
        NSMutableDictionary* message = (NSMutableDictionary*)_messages.lastObject;
        message[@"attachments"] = attachments.copy;
    }
    [self.window makeFirstResponder:self];
    [self job:request
             label:references.count ? @"Designing and comparing audio" : @"Designing your instrument"
        completion:^(SACanvas* v, NSDictionary* result) {
            NSMutableDictionary* proposed = [result[@"patch"] mutableCopy];
            if (proposed) {
                // A player's gestures during design are newer than the snapshot
                // the designer heard. Keep them on the same automation slots.
                NSDictionary* live = v->_instrument->snapshot();
                NSDictionary* before = request[@"current"];
                for (NSString* name in @[ @"master", @"expression", @"dry" ])
                    if (live[name]) proposed[name] = live[name];
                if ([result[@"intent"] isEqual:@"edit"]) {
                    NSMutableArray* params = [proposed[@"values"] mutableCopy];
                    NSArray* origins = result[@"slotOrigins"];
                    for (NSUInteger i = 0; i < params.count && i < origins.count; ++i) {
                        NSInteger from = [origins[i] integerValue];
                        if (from < 0 || NSUInteger(from) >= [live[@"values"] count] ||
                            NSUInteger(from) >= [before[@"values"] count])
                            continue;
                        bool sameType = [live[@"controls"][from][@"kind"] isEqual:@"switch"] ==
                                        [proposed[@"controls"][i][@"kind"] isEqual:@"switch"];
                        if (sameType && ![live[@"values"][from] isEqual:before[@"values"][from]])
                            params[i] = live[@"values"][from];
                    }
                    proposed[@"values"] = params;
                    // Undoing the edit must keep gestures made during generation.
                    if (v->_before) {
                        NSMutableDictionary* original = v->_before.mutableCopy;
                        original[@"patch"] = live;
                        v->_before = original.copy;
                    }
                }
            }
            if (proposed && ![v loadPatch:proposed storeUndo:YES]) {
                [v restoreDraft];
                return;
            }
            if (!result[@"patch"]) {
                [v remember:v->_before];
                v->_before = nil;
            }
            if (references.count)
                v->_remembered = references.copy;
            else if ([result[@"intent"] isEqual:@"design"] && [result[@"referenceUse"] isEqual:@"none"])
                v->_remembered = nil;
            v->_sentDraft = nil;
            [v->_files removeAllObjects];
            // A steer may race the worker's final response. Re-submit just
            // the unacknowledged text as a continuation, never the original.
            NSMutableArray* late = [NSMutableArray array];
            for (NSInteger i = NSInteger(v->_messages.count) - 1; i > NSInteger(initialIndex); --i) {
                NSDictionary* m = v->_messages[i];
                if (m[@"id"] && ![m[@"received"] boolValue]) {
                    [late insertObject:m[@"text"] atIndex:0];
                    [v->_messages removeObjectAtIndex:i];
                }
            }
            [v message:valueOr(result[@"reply"], @"Your instrument is ready.") user:NO];
            if (result[@"patch"]) {
                NSMutableDictionary* card = (NSMutableDictionary*)v->_messages.lastObject;
                card[@"patch"] = v->_patch;
                [v requestArt:card];
            }
            if (!result[@"patch"] || late.count) {
                [v cancelDraftCover];
                v->_instrumentMode = NO;
                [v syncInput];
            }
            if (late.count) {
                NSString* draft = v->_text.string;
                v->_text.string = [late componentsJoinedByString:@"\n"];
                [v sendRequest];
                if (!v->_text.string.length) v->_text.string = draft;
            }
        }];
    __weak SACanvas* weak = self;
    __weak SAJob* current = _job;
    _job.event = ^(NSDictionary* evt) {
        SACanvas* v = weak;
        if (!v || v->_detached || !current || v->_job != current) return;
        if ([evt[@"type"] isEqual:@"received"]) [v received:evt[@"id"]];
        if ([evt[@"type"] isEqual:@"art"] && !v->_draftCover) v->_draftCover = [v startCover:evt[@"tags"]];
    };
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
                        v->_remembered = @[ f[@"reference"] ];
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
    auto snapshot = _instrument->snapshot();
    [self job:@{
        @"task" : @"compile",
        @"name" : _patch[@"name"],
        @"about" : _patch[@"about"],
        @"sources" : _patch[@"sources"],
        @"tags" : _patch[@"tags"],
        @"previous" : @{@"controls" : snapshot[@"controls"], @"values" : snapshot[@"values"]},
        @"source" : _source.string
    }
             label:@"Checking Python"
        completion:^(SACanvas* v, NSDictionary* result) {
            NSMutableDictionary* patch = [result[@"patch"] mutableCopy];
            NSDictionary* live = v->_instrument->snapshot();
            for (NSString* name in @[ @"master", @"expression", @"dry" ])
                if (live[name]) patch[name] = live[name];
            if (v->_patch[@"art"]) patch[@"art"] = v->_patch[@"art"];
            if (v->_patch[@"trim"]) patch[@"trim"] = v->_patch[@"trim"];
            [v loadPatch:patch storeUndo:YES];
        }];
}
- (void)addMedia:(NSDictionary*)media label:(NSString*)name {
    if (media[@"error"]) {
        [self show:media[@"error"] error:YES];
        return;
    }
    if (media[@"patch"]) {
        if ([self loadPatch:media[@"patch"] storeUndo:YES]) _remembered = nil;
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
    } else if (media[@"pcm"] || media[@"full"]) {
        if (_files.count >= 4) {
            [self show:@"Use up to four attachments at once." error:YES];
            return;
        }
        NSMutableDictionary* analyze = media.mutableCopy;
        analyze[@"task"] = @"analyze";
        [self job:analyze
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
    if (save && [_patch[@"empty"] boolValue]) {
        [self show:@"Create a sound before saving." error:NO];
        return;
    }
    _panel = LibraryPanel;
    [self syncInput];
    _library = [[SALibrary alloc] initWithPatch:_instrument->snapshot() save:save];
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
        if (v->_nowCover && !v->_nowCover.finished)
            [v->_nowCover.files addObject:url];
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
    case RetryArt:
        [self requestArt:nil];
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
        if ([_patch[@"empty"] boolValue] && (tag == SavePatch || tag == CaptureSound || tag == CopyPython))
            item.enabled = NO;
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
            if (![_patch[@"empty"] boolValue] && !_patch[@"art"] && (!_nowCover || _nowCover.finished))
                add(@"Create cover", RetryArt);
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
    if (action >= FirstCard && action < FirstCard + int(_messages.count)) {
        NSDictionary* past = _messages[action - FirstCard][@"patch"];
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
    case Fresh:
        if (_messages.count || _files.count || _text.string.length || _job || _microphone ||
            ![_patch[@"empty"] boolValue]) {
            _panel = ResetPanel;
            [self syncInput];
        } else
            [self clearSound];
        break;
    case About:
        _panel = AboutPanel;
        [self syncInput];
        break;
    case OpenRepo:
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://github.com/vladikbek/SYNTHALL"]];
        break;
    case DismissAbout:
        [self closeOverlay];
        break;
    case ConfirmFresh:
        [self clearSound];
        break;
    case Keep:
        [self closeOverlay];
        break;
    case QuickSave:
        [self openShelf:YES];
        break;
    case StopDesign:
        [self stopJob];
        [self show:@"Stopped. Your sound is unchanged." error:NO];
        break;
    case StartDesign:
        _instrumentMode = NO;
        [self syncInput];
        [self.window makeFirstResponder:_text];
        break;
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
    if (_panel == AboutPanel) {
        if (NSPointInRect(p, box(OpenRepo))) return OpenRepo;
        if (NSPointInRect(p, box(DismissAbout)) || !NSPointInRect(p, rect(282, 214, 356, 226)))
            return DismissAbout;
        return None;
    }
    if (_panel == ResetPanel) {
        if (NSPointInRect(p, box(ConfirmFresh))) return ConfirmFresh;
        return NSPointInRect(p, box(Keep)) || !NSPointInRect(p, rect(261, 228, 398, 210)) ? Keep : None;
    }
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
    for (int i : {Chat, InstrumentTab, Fresh, About, Undo, Redo, Setup, Presets, QuickSave, More, Lower,
                  Raise, Keyboard})
        if (NSPointInRect(p, box(i))) return i;
    if (_instrumentMode) {
        if ([_patch[@"empty"] boolValue] && NSPointInRect(p, box(StartDesign))) return StartDesign;
        if ([_patch[@"controls"] count] > 8)
            for (int i : {PageDown, PageUp})
                if (NSPointInRect(p, box(i))) return i;
    } else {
        if (_sentDraft) {
            if (NSPointInRect(p, box(StopDesign))) return StopDesign;
            if (NSPointInRect(p, box(Add))) return None;
        }
        for (int i : {Add, Dictate, Send})
            if (NSPointInRect(p, box(i))) return i;
        if (_microphone && NSPointInRect(p, box(Record))) return Record;
        if (!_microphone && NSPointInRect(p, modelChip(_model, _effort))) return ModelMenu;
        if (!_messages.count && !_files.count && !_pending)
            for (int i = 0; i < 3; ++i)
                if (NSPointInRect(p, suggestionBox(_ideas, i))) return Prompt1 + i;
        if (!_pending && _messages.count)
            for (NSDictionary* hit in _cards)
                if (NSPointInRect(p, [hit[@"frame"] rectValue])) return FirstCard + [hit[@"index"] intValue];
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
        if (_panel == ResetPanel || _panel == AboutPanel)
            [self closeOverlay];
        else if (_pending)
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
void closeInterface(Instrument* instrument) {
    SACanvas* canvas = instrument->editorSession;
    [canvas detach];
    instrument->editorSession = nil;
}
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
        if (!owner->editorSession) owner->editorSession = [[SACanvas alloc] initWithInstrument:owner];
        canvas = owner->editorSession;
        if (![canvas mount:view]) {
            canvas = nil;
            return kResultFalse;
        }
        fit();
        return EditorView::attached(parent, type);
    }
    void fit() {
        scale = rect.getWidth() / W;
        [canvas resizeHost:NSMakeSize(rect.getWidth(), rect.getHeight())];
    }
    tresult PLUGIN_API removed() override {
        [canvas unmount];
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
