// What the Objective-C files share with each other.
#pragma once
#import <AppKit/AppKit.h>
#include "native.h"

// From AppKit's points, which start at the bottom of the primary screen.
MajRect maj_rect_from_appkit(NSRect rect);
NSRect maj_rect_to_appkit(MajRect rect);
MajPoint maj_point_from_appkit(NSPoint point);
// From the window server's points, which start at the top.
MajRect maj_rect_from_global(CGRect rect);
// The layer a capture draws in; nil for a window that isn't the app's.
CALayer *maj_window_capture_layer(uintptr_t window);
// A window's number changes nothing about the app's own list, so clients.m skips these.
bool maj_window_is_own(uintptr_t window);
// Copies the pixels; null if it can't.
CGImageRef maj_image_create(MajImage image) CF_RETURNS_RETAINED;
// False if the configuration window doesn't have the keyboard.
bool maj_dialog_close_if_key(void);
