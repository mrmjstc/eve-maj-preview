// The app's own windows: a live preview or a plain colour at the bottom, and the picture the app draws above it.
#import "internal.h"
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>

// Above a client that covers the menu bar, which sits at the status bar's level while it's active.
#define TOPMOST_LEVEL (NSStatusWindowLevel + 1)
#define WHEEL_NOTCH 120
// How far a trackpad scrolls for one notch.
#define POINTS_PER_NOTCH 24

static NSMutableDictionary<NSNumber *, NSWindow *> *g_windows;

@interface MajView : NSView
@property(nonatomic) MajInput input;
@property(nonatomic) uintptr_t source;
@property(nonatomic) MajRect placed;
@property(nonatomic) NSRect placedFrame;
@property(nonatomic) CGFloat scrolled;
@property(nonatomic, readonly) CALayer *base;
@property(nonatomic, readonly) CALayer *capture;
@property(nonatomic, readonly) CALayer *overlay;
@end

static MajView *viewOf(uintptr_t window) { return (MajView *)g_windows[@(window)].contentView; }

static void withoutAnimation(void (^change)(void)) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    change();
    [CATransaction commit];
}

@implementation MajView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    CALayer *root = [CALayer layer];
    root.geometryFlipped = YES;
    _base = [CALayer layer];
    _capture = [CALayer layer];
    _capture.contentsGravity = kCAGravityResize;
    _overlay = [CALayer layer];
    _overlay.contentsGravity = kCAGravityResize;
    _overlay.contentsScale = MAJ_PIXELS_PER_POINT;
    [_base addSublayer:_capture];
    [root addSublayer:_base];
    [root addSublayer:_overlay];
    self.layer = root;
    self.wantsLayer = YES;
    NSTrackingAreaOptions options = NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect;
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:options owner:self userInfo:nil]];
    return self;
}

- (void)layoutLayers {
    withoutAnimation(^{
        self.base.frame = self.bounds;
        self.capture.frame = self.base.bounds;
    });
}

- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [self layoutLayers];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    (void)event;
    return YES;
}

- (BOOL)acceptsFirstResponder { return YES; }

- (void)sendKind:(MajEventKind)kind x:(int32_t)x y:(int32_t)y value:(int32_t)value {
    uintptr_t number = (uintptr_t)self.window.windowNumber;
    if (self.input == NULL || g_windows[@(number)] == nil) return;
    self.input(number, (MajEvent){kind, x, y, value});
}

- (void)sendKind:(MajEventKind)kind at:(NSEvent *)event {
    NSPoint point = event.locationInWindow;
    [self sendKind:kind x:(int32_t)floor(point.x * MAJ_PIXELS_PER_POINT) y:(int32_t)floor((NSHeight(self.bounds) - point.y) * MAJ_PIXELS_PER_POINT) value:0];
}

- (void)mouseMoved:(NSEvent *)event { [self sendKind:MajEventPointerMove at:event]; }
- (void)mouseDragged:(NSEvent *)event { [self sendKind:MajEventPointerMove at:event]; }
- (void)rightMouseDragged:(NSEvent *)event { [self sendKind:MajEventPointerMove at:event]; }
- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [self sendKind:MajEventPointerLeave x:0 y:0 value:0];
}
- (void)mouseEntered:(NSEvent *)event { [self sendKind:MajEventPointerMove at:event]; }
- (void)mouseDown:(NSEvent *)event { [self sendKind:MajEventLeftPress at:event]; }
- (void)mouseUp:(NSEvent *)event { [self sendKind:MajEventLeftRelease at:event]; }
- (void)rightMouseDown:(NSEvent *)event { [self sendKind:MajEventRightPress at:event]; }
- (void)rightMouseUp:(NSEvent *)event { [self sendKind:MajEventRightRelease at:event]; }

// Whole notches, a trackpad's gathered from its many small steps.
- (void)scrollWheel:(NSEvent *)event {
    CGFloat delta = event.scrollingDeltaY;
    if (delta == 0) return;
    int32_t notches = delta > 0 ? 1 : -1;
    if (event.hasPreciseScrollingDeltas) {
        self.scrolled += delta;
        notches = (int32_t)(self.scrolled / POINTS_PER_NOTCH);
        if (notches == 0) return;
        self.scrolled -= notches * POINTS_PER_NOTCH;
    }
    MajPoint screen = maj_point_from_appkit(NSEvent.mouseLocation);
    [self sendKind:MajEventWheel x:screen.x y:screen.y value:notches * WHEEL_NOTCH];
}

- (void)keyDown:(NSEvent *)event {
    [self sendKind:MajEventKeyPress x:0 y:0 value:event.keyCode];
    if (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) return;
    NSString *typed = event.characters;
    for (NSUInteger index = 0; index < typed.length; index++) {
        unichar character = [typed characterAtIndex:index];
        // Arrows and the other keys without a character.
        if (character >= NSUpArrowFunctionKey && character <= 0xF8FF) continue;
        if (character == NSDeleteCharacter) character = NSBackspaceCharacter;
        [self sendKind:MajEventTextInput x:0 y:0 value:character];
    }
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    // A nested menu or window handles its own; here it would only beep.
    [self keyDown:event];
    return YES;
}

@end

@interface MajManagedWindow : NSWindow
@end

@interface MajWindowDelegate : NSObject <NSWindowDelegate>
@end

@implementation MajWindowDelegate

- (MajView *)view:(NSNotification *)notification { return (MajView *)((NSWindow *)notification.object).contentView; }

- (void)windowDidResignKey:(NSNotification *)notification { [[self view:notification] sendKind:MajEventFocusLost x:0 y:0 value:0]; }

- (void)windowDidResize:(NSNotification *)notification {
    if (![notification.object isKindOfClass:MajManagedWindow.class]) return;
    MajView *view = [self view:notification];
    [view sendKind:MajEventResized x:(int32_t)(NSWidth(view.bounds) * MAJ_PIXELS_PER_POINT) y:(int32_t)(NSHeight(view.bounds) * MAJ_PIXELS_PER_POINT) value:0];
}

// The owner hides the window instead.
- (BOOL)windowShouldClose:(NSWindow *)window {
    maj_window_request_close((uintptr_t)window.windowNumber);
    return NO;
}

- (void)windowDidEndLiveResize:(NSNotification *)notification { [[self view:notification] sendKind:MajEventMoveEnded x:0 y:0 value:0]; }

@end

static MajWindowDelegate *g_delegate;

@interface MajPopup : NSPanel
@property(nonatomic) BOOL takesKeyboard;
@end

@implementation MajPopup
- (BOOL)canBecomeKeyWindow { return self.takesKeyboard; }
- (BOOL)canBecomeMainWindow { return NO; }
- (NSRect)constrainFrameRect:(NSRect)frame toScreen:(NSScreen *)screen {
    (void)screen;
    return frame;
}
@end

@implementation MajManagedWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
- (NSRect)constrainFrameRect:(NSRect)frame toScreen:(NSScreen *)screen {
    (void)screen;
    return frame;
}
@end

// Lets the app choose the pointer's shape while another app is active; not public, so looked up, and only a nicety.
static void allowBackgroundCursor(void) {
    int (*connection)(void) = dlsym(RTLD_DEFAULT, "CGSMainConnectionID");
    int (*set)(int, int, CFStringRef, CFTypeRef) = dlsym(RTLD_DEFAULT, "CGSSetConnectionProperty");
    if (connection != NULL && set != NULL) set(connection(), connection(), CFSTR("SetsCursorInBackground"), kCFBooleanTrue);
}

static void applyLevel(NSWindow *window, bool is_topmost) {
    window.level = is_topmost ? TOPMOST_LEVEL : NSNormalWindowLevel;
    BOOL is_popup = [window isKindOfClass:MajPopup.class];
    NSWindowCollectionBehavior behavior = NSWindowCollectionBehaviorDefault;
    if (is_topmost || is_popup) behavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    if (is_popup) behavior |= NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorIgnoresCycle;
    // The green button zooms, as full screen would take the window to a space of its own.
    if (!is_popup) behavior |= is_topmost ? 0 : NSWindowCollectionBehaviorFullScreenNone;
    window.collectionBehavior = behavior;
}

uintptr_t maj_window_create(MajWindowOptions options) {
    if (g_windows == nil) {
        g_windows = [NSMutableDictionary dictionary];
        g_delegate = [MajWindowDelegate new];
        allowBackgroundCursor();
    }
    MajRect rect = options.rect;
    rect.right = MAX(rect.right, rect.left + 1);
    rect.bottom = MAX(rect.bottom, rect.top + 1);
    NSRect frame = maj_rect_to_appkit(rect);
    NSWindow *window;
    if (options.kind == MajWindowManaged) {
        NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView | NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskClosable;
        window = [[MajManagedWindow alloc] initWithContentRect:frame styleMask:style backing:NSBackingStoreBuffered defer:NO];
        window.titlebarAppearsTransparent = YES;
        window.titleVisibility = NSWindowTitleHidden;
        window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        // The app moves it, so it snaps and can be locked.
        window.movable = NO;
    } else {
        MajPopup *popup = [[MajPopup alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        popup.takesKeyboard = options.kind == MajWindowRegion;
        popup.hidesOnDeactivate = NO;
        popup.canHide = NO;
        window = popup;
    }
    if (window == nil || window.windowNumber <= 0) return 0;
    window.releasedWhenClosed = NO;
    window.opaque = NO;
    window.backgroundColor = NSColor.clearColor;
    window.hasShadow = options.kind == MajWindowManaged;
    window.animationBehavior = NSWindowAnimationBehaviorNone;
    window.title = (options.title != NULL ? [NSString stringWithUTF8String:options.title] : nil) ?: @"";
    [window disableCursorRects];
    applyLevel(window, options.is_topmost);
    if (options.kind == MajWindowRegion) window.level = NSScreenSaverWindowLevel;

    MajView *view = [[MajView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(frame), NSHeight(frame))];
    view.input = options.input;
    view.source = options.source;
    view.overlay.hidden = options.kind == MajWindowPopup && options.source != 0;
    window.contentView = view;
    [window makeFirstResponder:view];
    uintptr_t number = (uintptr_t)window.windowNumber;
    g_windows[@(number)] = window;
    maj_window_set_rect(number, rect);
    // Set either way, so a click on a see-through pixel stays here too.
    window.ignoresMouseEvents = options.is_click_through;
    window.delegate = g_delegate;
    return number;
}

void maj_window_destroy(uintptr_t number) {
    NSWindow *window = g_windows[@(number)];
    if (window == nil) return;
    maj_capture_stop(number);
    [g_windows removeObjectForKey:@(number)];
    window.delegate = nil;
    [window close];
}

bool maj_window_is_own(uintptr_t window) { return g_windows[@(window)] != nil || [NSApp windowWithWindowNumber:(NSInteger)window] != nil; }

uintptr_t maj_window_source(uintptr_t window) { return viewOf(window).source; }

bool maj_window_is_shown(uintptr_t window) { return g_windows[@(window)].visible; }

void maj_window_show(uintptr_t number, bool is_shown) {
    NSWindow *window = g_windows[@(number)];
    // One in the Dock isn't visible, but still has to leave it.
    if (window.visible == is_shown && !window.miniaturized) return;
    if (!is_shown) {
        [window orderOut:nil];
        return;
    }
    if (window.miniaturized) [window deminiaturize:nil];
    [window orderFrontRegardless];
}

// The rect last asked for while the window is still there, as AppKit may round it to whole points.
bool maj_window_rect(uintptr_t number, MajRect *rect) {
    NSWindow *window = g_windows[@(number)] ?: [NSApp windowWithWindowNumber:(NSInteger)number];
    if (window == nil) return false;
    *rect = maj_rect_from_appkit(window.frame);
    if ([window.contentView isKindOfClass:MajView.class]) {
        MajView *view = (MajView *)window.contentView;
        if (NSEqualRects(view.placedFrame, window.frame)) *rect = view.placed;
    }
    return true;
}

void maj_window_set_rect(uintptr_t number, MajRect rect) {
    NSWindow *window = g_windows[@(number)] ?: [NSApp windowWithWindowNumber:(NSInteger)number];
    if (window == nil) return;
    [window setFrame:maj_rect_to_appkit(rect) display:NO];
    if (![window.contentView isKindOfClass:MajView.class]) return;
    MajView *view = (MajView *)window.contentView;
    view.placed = rect;
    view.placedFrame = window.frame;
}

void maj_window_raise(uintptr_t number) {
    NSWindow *window = g_windows[@(number)];
    if (window.visible) [window orderFrontRegardless];
}

void maj_window_set_topmost(uintptr_t window, bool is_topmost) { applyLevel(g_windows[@(window)], is_topmost); }

void maj_window_set_click_through(uintptr_t window, bool is_click_through) { g_windows[@(window)].ignoresMouseEvents = is_click_through; }

void maj_window_set_title(uintptr_t window, const char *title) { g_windows[@(window)].title = [NSString stringWithUTF8String:title] ?: @""; }

void maj_window_set_minimum_size(uintptr_t window, int32_t width, int32_t height) {
    g_windows[@(window)].contentMinSize = NSMakeSize((CGFloat)width / MAJ_PIXELS_PER_POINT, (CGFloat)height / MAJ_PIXELS_PER_POINT);
}

void maj_window_take_keyboard(uintptr_t number) {
    NSWindow *window = g_windows[@(number)] ?: [NSApp windowWithWindowNumber:(NSInteger)number];
    if (window == nil) return;
    if (window.miniaturized) [window deminiaturize:nil];
    // A nonactivating panel gets the keyboard without the app coming forward.
    if (!(window.styleMask & NSWindowStyleMaskNonactivatingPanel)) [NSApp activateIgnoringOtherApps:YES];
    [window makeKeyAndOrderFront:nil];
    [window orderFrontRegardless];
}

void maj_window_minimize(uintptr_t window) { [g_windows[@(window)] miniaturize:nil]; }

void maj_window_toggle_maximized(uintptr_t window) { [g_windows[@(window)] zoom:nil]; }

bool maj_window_is_maximized(uintptr_t window) { return g_windows[@(window)].zoomed; }

void maj_window_request_close(uintptr_t window) {
    // The run loop's queue, not the main queue, which stops while a nested loop runs under one of its blocks.
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        [viewOf(window) sendKind:MajEventCloseRequested x:0 y:0 value:0];
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

bool maj_window_buttons(uintptr_t number, MajRect *rect) {
    NSWindow *window = g_windows[@(number)];
    NSButton *close = [window standardWindowButton:NSWindowCloseButton];
    NSButton *zoom = [window standardWindowButton:NSWindowZoomButton];
    if (close == nil || zoom == nil) return false;
    NSRect both = NSUnionRect([close convertRect:close.bounds toView:nil], [zoom convertRect:zoom.bounds toView:nil]);
    CGFloat height = NSHeight(window.frame);
    rect->left = (int32_t)floor(NSMinX(both) * MAJ_PIXELS_PER_POINT);
    rect->top = (int32_t)floor((height - NSMaxY(both)) * MAJ_PIXELS_PER_POINT);
    rect->right = (int32_t)ceil(NSMaxX(both) * MAJ_PIXELS_PER_POINT);
    rect->bottom = (int32_t)ceil((height - NSMinY(both)) * MAJ_PIXELS_PER_POINT);
    return true;
}

uint32_t maj_window_refresh_hz(uintptr_t window) { return (uint32_t)g_windows[@(window)].screen.maximumFramesPerSecond; }

CGImageRef maj_image_create(MajImage image) {
    if (image.width == 0 || image.height == 0) return NULL;
    size_t row = image.row_width * sizeof(uint32_t);
    // A part of a wider picture ends with its last row's own pixels.
    CFDataRef data = CFDataCreate(NULL, (const UInt8 *)image.pixels, (CFIndex)(row * (image.height - 1) + image.width * sizeof(uint32_t)));
    if (data == NULL) return NULL;
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef made = CGImageCreate(image.width, image.height, 8, 32, row, space, (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little, provider, NULL, false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    CFRelease(data);
    return made;
}

void maj_window_present(uintptr_t window, MajImage image, uint8_t opacity) {
    MajView *view = viewOf(window);
    if (view == nil) return;
    CGImageRef picture = maj_image_create(image);
    if (picture == NULL) return;
    withoutAnimation(^{
        view.overlay.frame = CGRectMake(0, 0, (CGFloat)image.width / MAJ_PIXELS_PER_POINT, (CGFloat)image.height / MAJ_PIXELS_PER_POINT);
        view.overlay.contents = (__bridge id)picture;
        view.overlay.opacity = opacity / 255.0f;
    });
    CGImageRelease(picture);
}

void maj_window_show_overlay(uintptr_t window, bool is_shown) {
    withoutAnimation(^{ viewOf(window).overlay.hidden = !is_shown; });
}

bool maj_window_is_overlay_shown(uintptr_t window) {
    MajView *view = viewOf(window);
    return view != nil && view.window.visible && !view.overlay.hidden;
}

void maj_window_set_background(uintptr_t window, uint32_t color) {
    withoutAnimation(^{
        viewOf(window).base.backgroundColor = [NSColor colorWithSRGBRed:((color >> 16) & 0xFF) / 255.0 green:((color >> 8) & 0xFF) / 255.0 blue:(color & 0xFF) / 255.0 alpha:1].CGColor;
    });
}

void maj_window_set_background_opacity(uintptr_t window, uint8_t opacity) {
    withoutAnimation(^{ viewOf(window).base.opacity = opacity / 255.0f; });
}

CALayer *maj_window_capture_layer(uintptr_t window) { return viewOf(window).capture; }

static NSCursor *resizeCursor(MajCursor cursor) {
    if (@available(macOS 15.0, *)) {
        switch (cursor) {
            case MajCursorResizeHorizontal: return NSCursor.columnResizeCursor;
            case MajCursorResizeVertical: return NSCursor.rowResizeCursor;
            case MajCursorResizeDiagonalDown: return [NSCursor frameResizeCursorFromPosition:NSCursorFrameResizePositionBottomRight inDirections:NSCursorFrameResizeDirectionsAll];
            default: return [NSCursor frameResizeCursorFromPosition:NSCursorFrameResizePositionTopRight inDirections:NSCursorFrameResizeDirectionsAll];
        }
    }
    if (cursor == MajCursorResizeHorizontal) return NSCursor.resizeLeftRightCursor;
    if (cursor == MajCursorResizeVertical) return NSCursor.resizeUpDownCursor;
    return NSCursor.crosshairCursor;
}

static NSCursor *cursorFor(MajCursor cursor) {
    switch (cursor) {
        case MajCursorArrow: return NSCursor.arrowCursor;
        case MajCursorCrosshair: return NSCursor.crosshairCursor;
        case MajCursorHand: return NSCursor.pointingHandCursor;
        case MajCursorText: return NSCursor.IBeamCursor;
        case MajCursorMove: return NSCursor.openHandCursor;
        case MajCursorHelp: return NSCursor.contextualMenuCursor;
        default: return resizeCursor(cursor);
    }
}

void maj_cursor_set(uint32_t cursor) { [cursorFor((MajCursor)cursor) set]; }
