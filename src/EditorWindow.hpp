#pragma once
#import <Cocoa/Cocoa.h>

// Only used for Live. Preserve its editor handle, view hierarchy and close
// button when it provides a dedicated window. Never reconfigure a project window.
@interface SAEditorWindow : NSObject <NSWindowDelegate>
- (void)present:(NSView*)canvas inHost:(NSView*)host;
- (BOOL)ownsPresentation:(NSWindow*)window;
- (void)reset;
@end

@implementation SAEditorWindow {
    __weak NSWindow* _wrapper;
    __weak NSWindow* _owner;
    NSWindowCollectionBehavior _original;
    BOOL _hides, _movable, _excluded;
    NSWindow* _independent;
    NSButton* _anchor;
    __weak NSView* _canvas;
}

static NSWindowCollectionBehavior editorBehavior(NSWindowCollectionBehavior flags) {
    // Keep the host's full-screen and tiling choices. A transient palette
    // is otherwise omitted from Mission Control and window cycling.
    flags &= ~(NSWindowCollectionBehaviorTransient | NSWindowCollectionBehaviorStationary |
               NSWindowCollectionBehaviorIgnoresCycle | NSWindowCollectionBehaviorAuxiliary |
               NSWindowCollectionBehaviorCanJoinAllApplications | NSWindowCollectionBehaviorCanJoinAllSpaces);
    return flags | NSWindowCollectionBehaviorPrimary | NSWindowCollectionBehaviorManaged |
           NSWindowCollectionBehaviorParticipatesInCycle;
}

- (void)bringForward {
    _anchor.hidden = YES;
    [_independent makeKeyAndOrderFront:nil];
}
- (void)windowWillClose:(NSNotification*)event {
    if (event.object == _independent) _anchor.hidden = NO;
}
- (BOOL)ownsPresentation:(NSWindow*)window {
    return window && (window == _wrapper || window == _independent);
}
- (void)windowDidResize:(NSNotification*)event {
    if (event.object != _independent) return;
    _canvas.frame = _independent.contentView.bounds;
    _canvas.bounds = NSMakeRect(0, 0, 920, 660);
}

- (void)present:(NSView*)canvas inHost:(NSView*)host {
    NSWindow* window = host.window;
    if (!window || _independent || !window.visible || window.sheetParent) return;
    if (_wrapper == window) {
        // Some hosts establish the child link after showing the editor.
        if (window.parentWindow && !_owner) {
            _owner = window.parentWindow;
            [_owner removeChildWindow:window];
        }
        return;
    }
    if (_wrapper) [self reset];
    NSView* content = window.contentView;
    if (!content || !NSWidth(host.bounds) || !NSHeight(host.bounds)) return;
    NSRect area = [host convertRect:host.bounds toView:content];
    BOOL fills = fabs(NSWidth(area) - NSWidth(content.bounds)) < 12 &&
                 fabs(NSHeight(area) - NSHeight(content.bounds)) < 80;
    BOOL dedicated =
        fills && (host == content || window.parentWindow || [window isKindOfClass:NSPanel.class] ||
                  [window.title localizedCaseInsensitiveContainsString:@"SYNTHALL"]);
    if (dedicated) {
        _wrapper = window;
        _owner = window.parentWindow;
        _original = window.collectionBehavior;
        _hides = window.hidesOnDeactivate;
        _excluded = window.excludedFromWindowsMenu;
        _movable = window.movable;
        if (_owner) [_owner removeChildWindow:window];
        window.collectionBehavior = editorBehavior(_original);
        window.hidesOnDeactivate = NO;
        window.excludedFromWindowsMenu = NO;
        window.movable = YES;
        return;
    }
    // Wait for title and layout on a not-yet-configured editor shell.
    if (fills || NSWidth(area) > NSWidth(content.bounds) || NSHeight(area) > NSHeight(content.bounds)) return;
    // A slot inside the arrangement has no top-level window of its own.
    // Leave only a way to raise the same window if it was closed.
    _canvas = canvas;
    _anchor = [NSButton buttonWithTitle:@"Show SYNTHALL" target:self action:@selector(bringForward)];
    _anchor.bordered = NO;
    _anchor.frame = canvas.frame;
    _anchor.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [host addSubview:_anchor];
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
    _independent = [[NSWindow alloc] initWithContentRect:canvas.frame
                                               styleMask:style
                                                 backing:NSBackingStoreBuffered
                                                   defer:NO];
    _independent.releasedWhenClosed = NO;
    _independent.tabbingMode = NSWindowTabbingModeDisallowed;
    _independent.title = @"SYNTHALL";
    _independent.appearance = canvas.appearance;
    _independent.collectionBehavior = editorBehavior(0);
    _independent.delegate = self;
    _independent.contentAspectRatio = NSMakeSize(920, 660);
    _independent.contentMinSize = NSMakeSize(736, 528);
    _independent.contentMaxSize = NSMakeSize(1656, 1188);
    [canvas removeFromSuperview];
    [_independent.contentView addSubview:canvas];
    canvas.frame = _independent.contentView.bounds;
    canvas.bounds = NSMakeRect(0, 0, 920, 660);
    [_independent center];
    [self bringForward];
}
- (void)reset {
    NSWindow* window = _wrapper;
    _wrapper = nil;
    if (window) {
        window.collectionBehavior = _original;
        window.hidesOnDeactivate = _hides;
        window.excludedFromWindowsMenu = _excluded;
        window.movable = _movable;
        if (_owner && !window.parentWindow && window.visible && _owner.visible)
            [_owner addChildWindow:window ordered:NSWindowAbove];
    }
    _owner = nil;
    if (_independent) {
        _independent.delegate = nil;
        [_canvas removeFromSuperview];
        _canvas = nil;
        [_independent close];
        _independent = nil;
        [_anchor removeFromSuperview];
        _anchor = nil;
    }
}
@end
