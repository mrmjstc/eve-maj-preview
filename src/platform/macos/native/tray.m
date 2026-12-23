// The menu bar icon and its menu, listed anew each time it opens.
#import "internal.h"

#define ICON_POINTS 18
// How AppKit draws the item under the pointer.
#define HIGHLIGHT_INSET 5
#define HIGHLIGHT_RADIUS 8
#define CHECK_OVERHANG 4
#define CHECK_GAP 1
#define LABEL_INSET 2

@interface MajTray : NSObject <NSMenuDelegate>
@end

// A menu item that stays open when clicked, which AppKit offers only through a view, so this draws the item too.
@interface MajSwitch : NSView
@property(nonatomic) uint16_t number;
@property(nonatomic) bool isOn;
@property(nonatomic) bool isHighlighted;
@end

// Where AppKit puts an item's parts, in points.
typedef struct {
    CGFloat row_height;
    CGFloat padding;
    CGFloat check_width;
} MajMenuMetrics;

static NSStatusItem *g_item;
static MajTray *g_tray;
static void (*g_build)(void);
static void (*g_picked)(uint16_t id);
// The menu being filled, last its innermost submenu.
static NSMutableArray<NSMenu *> *g_filling;

static void fill(NSMenu *menu) {
    g_filling = [NSMutableArray arrayWithObject:menu];
    g_build();
    g_filling = nil;
}

// Lists the open menu again in place, as replacing its items would close it.
static void refresh(NSMenu *menu) {
    NSMenu *fresh = [NSMenu new];
    fresh.autoenablesItems = NO;
    fill(fresh);
    if (fresh.numberOfItems != menu.numberOfItems) {
        [menu cancelTracking];
        return;
    }
    for (NSInteger index = 0; index < menu.numberOfItems; index++) {
        NSMenuItem *shown = [menu itemAtIndex:index];
        NSMenuItem *item = [fresh itemAtIndex:index];
        if ([shown.view isKindOfClass:MajSwitch.class] && [item.view isKindOfClass:MajSwitch.class]) {
            ((MajSwitch *)shown.view).isOn = ((MajSwitch *)item.view).isOn;
        }
        NSMenu *submenu = item.submenu;
        if (submenu == nil) continue;
        item.submenu = nil;
        shown.submenu = submenu;
    }
}

static MajMenuMetrics measureMenu(void) {
    NSMenu *menu = [NSMenu new];
    NSMenuItem *item = [menu addItemWithTitle:@"M" action:nil keyEquivalent:@""];
    NSSize plain = menu.size;
    CGFloat text = ceil([item.title sizeWithAttributes:@{NSFontAttributeName : [NSFont menuFontOfSize:0]}].width);
    item.state = NSControlStateValueOn;
    CGFloat check = menu.size.width - plain.width;
    [menu addItemWithTitle:@"M" action:nil keyEquivalent:@""];
    return (MajMenuMetrics){.row_height = menu.size.height - plain.height, .padding = floor((plain.width - text) / 2), .check_width = check};
}

@implementation MajSwitch {
    NSVisualEffectView *_highlight;
    NSImageView *_check;
    NSTextField *_label;
}

- (instancetype)initWithLabel:(NSString *)label {
    MajMenuMetrics metrics = measureMenu();
    NSFont *font = [NSFont menuFontOfSize:0];
    _label = [NSTextField labelWithString:label];
    _label.font = font;
    [_label sizeToFit];
    CGFloat text_left = metrics.padding + metrics.check_width;
    self = [super initWithFrame:NSMakeRect(0, 0, text_left + ceil(NSWidth(_label.frame)) + metrics.padding, metrics.row_height)];
    self.autoresizingMask = NSViewWidthSizable;

    _highlight = [[NSVisualEffectView alloc] initWithFrame:NSInsetRect(self.bounds, HIGHLIGHT_INSET, 0)];
    _highlight.autoresizingMask = NSViewWidthSizable;
    _highlight.material = NSVisualEffectMaterialSelection;
    _highlight.state = NSVisualEffectStateActive;
    _highlight.emphasized = YES;
    _highlight.wantsLayer = YES;
    _highlight.layer.cornerRadius = HIGHLIGHT_RADIUS;
    _highlight.layer.cornerCurve = kCACornerCurveContinuous;
    _highlight.layer.masksToBounds = YES;
    _highlight.hidden = YES;
    [self addSubview:_highlight];

    NSImageSymbolConfiguration *symbol = [NSImageSymbolConfiguration configurationWithPointSize:font.pointSize - 2 weight:NSFontWeightBold];
    _check = [NSImageView imageViewWithImage:[[NSImage imageWithSystemSymbolName:@"checkmark" accessibilityDescription:nil] imageWithSymbolConfiguration:symbol]];
    _check.frame = NSMakeRect(metrics.padding - CHECK_OVERHANG, 0, metrics.check_width - CHECK_GAP, metrics.row_height);
    _check.imageAlignment = NSImageAlignCenter;
    _check.hidden = YES;
    [self addSubview:_check];

    // A label's text starts a little inside its frame.
    _label.frameOrigin = NSMakePoint(text_left - LABEL_INSET, round((metrics.row_height - NSHeight(_label.frame)) / 2));
    [self addSubview:_label];
    [self setIsHighlighted:false];
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityCheckBoxRole;
    self.accessibilityLabel = label;
    return self;
}

- (void)setIsOn:(bool)isOn {
    _isOn = isOn;
    _check.hidden = !isOn;
    self.accessibilityValue = @(isOn);
}

- (void)setIsHighlighted:(bool)isHighlighted {
    _isHighlighted = isHighlighted;
    _highlight.hidden = !isHighlighted;
    NSColor *color = isHighlighted ? NSColor.selectedMenuItemTextColor : NSColor.labelColor;
    _label.textColor = color;
    _check.contentTintColor = color;
}

- (NSView *)hitTest:(NSPoint)point { return NSPointInRect(point, self.frame) ? self : nil; }

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    (void)event;
    return YES;
}

- (void)mouseUp:(NSEvent *)event {
    (void)event;
    [self flip];
}

- (BOOL)accessibilityPerformPress {
    [self flip];
    return YES;
}

// Not on the main queue, which waits for the menu to close.
- (void)flip {
    uint16_t number = self.number;
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        g_picked(number);
        if (g_item != nil) refresh(g_item.menu);
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

@end

@implementation MajTray

- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (menu != g_item.menu) return;
    [menu removeAllItems];
    fill(menu);
}

- (void)menu:(NSMenu *)menu willHighlightItem:(NSMenuItem *)highlighted {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.view isKindOfClass:MajSwitch.class]) ((MajSwitch *)item.view).isHighlighted = item == highlighted;
    }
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

void maj_tray_add_item(uint16_t number, const char *label, size_t length, bool is_checked, bool is_switch, bool is_enabled) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:textFrom(label, length) action:@selector(pick:) keyEquivalent:@""];
    item.target = g_tray;
    item.tag = number;
    item.state = is_checked ? NSControlStateValueOn : NSControlStateValueOff;
    item.enabled = is_enabled;
    // Holds the check column's room, which an item drawn by a view doesn't.
    if (g_filling.count == 1) item.offStateImage = [[NSImage alloc] initWithSize:NSMakeSize(MAX(measureMenu().check_width - CHECK_GAP, 1), 1)];
    if (is_switch) {
        MajSwitch *view = [[MajSwitch alloc] initWithLabel:item.title];
        view.number = number;
        view.isOn = is_checked;
        item.view = view;
    }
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
