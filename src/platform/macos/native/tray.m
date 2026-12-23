// The menu bar icon and its menu, listed anew each time it opens.
#import "internal.h"

#define ICON_POINTS 18

@interface MajTray : NSObject <NSMenuDelegate>
@end

static NSStatusItem *g_item;
static MajTray *g_tray;
static void (*g_build)(void);
static void (*g_picked)(uint16_t id);
// The menu being filled, last its innermost submenu.
static NSMutableArray<NSMenu *> *g_filling;

@implementation MajTray

- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (menu != g_item.menu) return;
    [menu removeAllItems];
    g_filling = [NSMutableArray arrayWithObject:menu];
    g_build();
    g_filling = nil;
}

// Once the menu has closed, as an item may open a window that runs a loop of its own.
- (void)pick:(NSMenuItem *)item {
    uint16_t number = (uint16_t)item.tag;
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopDefaultMode, ^{ g_picked(number); });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

@end

static NSString *textFrom(const char *bytes, size_t length) { return [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding] ?: @""; }

bool maj_tray_show(MajImage icon, void (*build)(void), void (*picked)(uint16_t id)) {
    CGImageRef pixels = maj_image_create(icon);
    if (pixels == NULL) return false;
    NSImage *image = [[NSImage alloc] initWithCGImage:pixels size:NSMakeSize(ICON_POINTS, ICON_POINTS)];
    CGImageRelease(pixels);
    g_build = build;
    g_picked = picked;
    g_tray = [MajTray new];
    g_item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    g_item.button.image = image;
    g_item.button.toolTip = @"EVE-Maj Preview";
    NSMenu *menu = [NSMenu new];
    menu.autoenablesItems = NO;
    menu.delegate = g_tray;
    g_item.menu = menu;
    return true;
}

void maj_tray_hide(void) {
    if (g_item == nil) return;
    [NSStatusBar.systemStatusBar removeStatusItem:g_item];
    g_item = nil;
}

void maj_tray_add_item(uint16_t number, const char *label, size_t length, bool is_checked, bool is_enabled) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:textFrom(label, length) action:@selector(pick:) keyEquivalent:@""];
    item.target = g_tray;
    item.tag = number;
    item.state = is_checked ? NSControlStateValueOn : NSControlStateValueOff;
    item.enabled = is_enabled;
    [g_filling.lastObject addItem:item];
}

void maj_tray_add_rule(void) { [g_filling.lastObject addItem:NSMenuItem.separatorItem]; }

void maj_tray_begin_submenu(const char *label, size_t length) {
    NSMenu *submenu = [NSMenu new];
    submenu.autoenablesItems = NO;
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:textFrom(label, length) action:nil keyEquivalent:@""];
    item.submenu = submenu;
    [g_filling.lastObject addItem:item];
    [g_filling addObject:submenu];
}

void maj_tray_end_submenu(void) { [g_filling removeLastObject]; }
