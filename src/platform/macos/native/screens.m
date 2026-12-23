// Screens, the pointer and the change between AppKit's coordinates and the app's.
#import "internal.h"

static CGFloat primaryHeight(void) { return CGDisplayBounds(CGMainDisplayID()).size.height; }

static int32_t pixels(CGFloat points) { return (int32_t)lround(points * MAJ_PIXELS_PER_POINT); }

MajRect maj_rect_from_global(CGRect rect) {
    return (MajRect){pixels(CGRectGetMinX(rect)), pixels(CGRectGetMinY(rect)), pixels(CGRectGetMaxX(rect)), pixels(CGRectGetMaxY(rect))};
}

MajRect maj_rect_from_appkit(NSRect rect) {
    CGFloat top = primaryHeight() - NSMaxY(rect);
    return maj_rect_from_global(CGRectMake(NSMinX(rect), top, NSWidth(rect), NSHeight(rect)));
}

NSRect maj_rect_to_appkit(MajRect rect) {
    CGFloat scale = MAJ_PIXELS_PER_POINT;
    CGFloat height = (rect.bottom - rect.top) / scale;
    return NSMakeRect(rect.left / scale, primaryHeight() - rect.top / scale - height, (rect.right - rect.left) / scale, height);
}

MajPoint maj_point_from_appkit(NSPoint point) { return (MajPoint){pixels(point.x), pixels(primaryHeight() - point.y)}; }

static uint32_t displayOf(NSScreen *screen) { return [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue]; }

size_t maj_screens(MajScreen *screens, size_t capacity) {
    size_t count = 0;
    for (NSScreen *screen in NSScreen.screens) {
        if (count == capacity) break;
        screens[count++] = (MajScreen){displayOf(screen), maj_rect_from_appkit(screen.frame), maj_rect_from_appkit(screen.visibleFrame)};
    }
    return count;
}

size_t maj_screen_name(uint32_t id, char *buffer, size_t capacity) {
    for (NSScreen *screen in NSScreen.screens) {
        if (displayOf(screen) != id) continue;
        NSString *name = screen.localizedName;
        NSUInteger length = 0;
        [name getBytes:buffer maxLength:capacity usedLength:&length encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(0, name.length) remainingRange:NULL];
        return length;
    }
    return 0;
}

bool maj_screen_pixels(uint32_t id, MajPoint *size) {
    for (NSScreen *screen in NSScreen.screens) {
        if (displayOf(screen) != id) continue;
        NSSize pixel_size = [screen convertRectToBacking:screen.frame].size;
        *size = (MajPoint){(int32_t)lround(pixel_size.width), (int32_t)lround(pixel_size.height)};
        return true;
    }
    return false;
}

bool maj_cursor_position(MajPoint *point) {
    CGEventRef event = CGEventCreate(NULL);
    if (event == NULL) return false;
    CGPoint location = CGEventGetLocation(event);
    CFRelease(event);
    *point = (MajPoint){pixels(location.x), pixels(location.y)};
    return true;
}

uint32_t maj_double_click_ms(void) { return (uint32_t)(NSEvent.doubleClickInterval * 1000); }
