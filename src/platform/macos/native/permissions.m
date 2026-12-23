// What macOS lets the app do: seeing the clients' windows, and switching between them.
#import "internal.h"
#import <ApplicationServices/ApplicationServices.h>

#define PERMISSION_COUNT 2
#define WINDOW_WIDTH 480
#define CHECK_SECONDS 1
// Set in the app's defaults once a permission has been asked for.
#define ASKED_KEY @"HasAskedForPermissions"

static NSString *const PAGES[PERMISSION_COUNT] = {
    @"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
    @"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
};

bool maj_permission_is_granted(uint32_t permission) { return permission == MajPermissionScreenRecording ? CGPreflightScreenCaptureAccess() : AXIsProcessTrusted(); }

// Asking adds the app to the permission's page in System Settings, which this opens; Accessibility only does so along with its own prompt.
static void request(uint32_t permission) {
    if (permission == MajPermissionScreenRecording) CGRequestScreenCaptureAccess();
    else AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef) @{(__bridge id)kAXTrustedCheckOptionPrompt : @YES});
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:PAGES[permission]]];
}

@interface MajPermissions : NSObject <NSWindowDelegate>
@property(nonatomic) NSWindow *window;
@property(nonatomic) NSTimer *timer;
@property(nonatomic) NSArray<NSButton *> *buttons;
@property(nonatomic) NSButton *restart;
@property(nonatomic) NSString *granted;
@property(nonatomic) NSString *grant;
@end

static MajPermissions *g_permissions;
static void (*g_restart)(void);

@implementation MajPermissions

- (void)ask:(NSButton *)button {
    // Out of System Settings' way.
    self.window.level = NSNormalWindowLevel;
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:ASKED_KEY];
    request((uint32_t)button.tag);
}

- (void)runRestart:(id)sender {
    (void)sender;
    g_restart();
}

- (void)showState {
    for (NSButton *button in self.buttons) {
        bool is_granted = maj_permission_is_granted((uint32_t)button.tag);
        button.title = is_granted ? self.granted : self.grant;
        button.enabled = !is_granted;
    }
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    [self.timer invalidate];
    // AppKit is still closing the window, which goes with this.
    MajPermissions *closed = g_permissions;
    g_permissions = nil;
    dispatch_async(dispatch_get_main_queue(), ^{ [closed.window setDelegate:nil]; });
}

@end

static NSString *textOf(const char *text) { return [NSString stringWithUTF8String:text] ?: @""; }

static NSStackView *createRow(NSString *name, NSString *reason, NSButton *button) {
    NSTextField *title = [NSTextField labelWithString:name];
    title.font = [NSFont systemFontOfSize:NSFont.systemFontSize weight:NSFontWeightSemibold];
    NSTextField *detail = [NSTextField wrappingLabelWithString:reason];
    detail.textColor = NSColor.secondaryLabelColor;
    NSStackView *texts = [NSStackView stackViewWithViews:@[ title, detail ]];
    texts.orientation = NSUserInterfaceLayoutOrientationVertical;
    texts.alignment = NSLayoutAttributeLeading;
    texts.spacing = 2;
    NSStackView *row = [NSStackView stackViewWithViews:@[ texts, button ]];
    row.spacing = 16;
    [button setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [button setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    return row;
}

void maj_permissions_show(MajPermissionTexts texts, void (*restart)(void)) {
    [NSApp activateIgnoringOtherApps:YES];
    if (g_permissions != nil) {
        [g_permissions.window makeKeyAndOrderFront:nil];
        return;
    }
    g_restart = restart;
    MajPermissions *shown = [MajPermissions new];
    shown.grant = textOf(texts.grant);
    shown.granted = textOf(texts.granted);
    NSTextField *introduction = [NSTextField wrappingLabelWithString:textOf(texts.introduction)];
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:introduction];
    NSMutableArray<NSButton *> *buttons = [NSMutableArray array];
    for (NSInteger index = 0; index < PERMISSION_COUNT; index++) {
        NSButton *button = [NSButton buttonWithTitle:shown.grant target:shown action:@selector(ask:)];
        button.tag = index;
        [buttons addObject:button];
        [views addObject:createRow(textOf(texts.names[index]), textOf(texts.reasons[index]), button)];
    }
    shown.buttons = buttons;
    // macOS keeps a switch on for an earlier build that it no longer counts for, as after an update that isn't signed.
    if ([NSUserDefaults.standardUserDefaults boolForKey:ASKED_KEY]) {
        NSTextField *stale = [NSTextField wrappingLabelWithString:textOf(texts.stale)];
        stale.textColor = NSColor.secondaryLabelColor;
        [views addObject:stale];
    }
    NSButton *close = [NSButton buttonWithTitle:textOf(texts.close) target:nil action:@selector(performClose:)];
    shown.restart = [NSButton buttonWithTitle:textOf(texts.restart) target:shown action:@selector(runRestart:)];
    shown.restart.keyEquivalent = @"\r";
    NSStackView *footer = [NSStackView new];
    [footer addView:close inGravity:NSStackViewGravityTrailing];
    [footer addView:shown.restart inGravity:NSStackViewGravityTrailing];
    [views addObject:footer];

    NSStackView *content = [NSStackView stackViewWithViews:views];
    content.orientation = NSUserInterfaceLayoutOrientationVertical;
    content.alignment = NSLayoutAttributeLeading;
    content.spacing = 16;
    content.edgeInsets = NSEdgeInsetsMake(20, 20, 20, 20);
    for (NSView *view in views) [view.widthAnchor constraintEqualToConstant:WINDOW_WIDTH - 40].active = YES;

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, WINDOW_WIDTH, 100) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    // Above the configuration window, which a first start opens too.
    window.level = NSFloatingWindowLevel;
    window.title = textOf(texts.title);
    window.contentView = content;
    [window setContentSize:content.fittingSize];
    window.delegate = shown;
    shown.window = window;
    g_permissions = shown;
    [shown showState];
    shown.timer = [NSTimer timerWithTimeInterval:CHECK_SECONDS target:shown selector:@selector(showState) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:shown.timer forMode:NSRunLoopCommonModes];
    [window center];
    [window makeKeyAndOrderFront:nil];
}
