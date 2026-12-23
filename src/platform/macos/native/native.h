// The app's C interface to AppKit, ScreenCaptureKit, Accessibility and the window server; src/platform/macos/native.zig declares the same.
// Coordinates are pixels from the top left of the primary screen, MAJ_PIXELS_PER_POINT to a point on every screen.
// Everything runs on the main thread unless it says otherwise.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define MAJ_PIXELS_PER_POINT 2

typedef struct {
    int32_t left, top, right, bottom;
} MajRect;

typedef struct {
    int32_t x, y;
} MajPoint;

// Premultiplied BGRA rows, top first, with no padding.
typedef struct {
    const uint32_t *pixels;
    size_t width, height;
    // From one row's start to the next, in pixels.
    size_t row_width;
} MajImage;

// loop.m

typedef void (*MajDeliver)(bool is_timer, uint32_t kind, uintptr_t payload);

void maj_app_start(MajDeliver deliver);
// Until something arrives or `timeout_ms` passes, -1 for no limit.
void maj_loop_turn(int32_t timeout_ms);
// Any thread.
void maj_post(uint32_t kind, uintptr_t payload);
void maj_timer_start(uintptr_t id, uint32_t interval_ms);
void maj_timer_stop(uintptr_t id);
// Any thread; ends the current maj_loop_turn.
void maj_loop_wake(void);

// windows.m

typedef enum {
    MajEventPointerMove,
    MajEventPointerLeave,
    MajEventLeftPress,
    MajEventLeftRelease,
    MajEventRightPress,
    MajEventRightRelease,
    // `value` is the delta, `x` and `y` are on the screen.
    MajEventWheel,
    // `value` is the hardware key code.
    MajEventKeyPress,
    // `value` is a UTF-16 code unit.
    MajEventTextInput,
    MajEventFocusLost,
    // `x` and `y` are the new size; only for a managed window.
    MajEventResized,
    MajEventMoveEnded,
    MajEventCloseRequested,
} MajEventKind;

typedef struct {
    uint32_t kind;
    int32_t x, y, value;
} MajEvent;

typedef void (*MajInput)(uintptr_t window, MajEvent event);

typedef enum {
    // Borderless, never activated by a click.
    MajWindowPopup,
    // An ordinary window with the system's frame and buttons, whose title bar its owner draws.
    MajWindowManaged,
    // Borderless, above everything, and takes the keyboard.
    MajWindowRegion,
} MajWindowKind;

typedef struct {
    MajRect rect;
    const char *title;
    uint32_t kind;
    bool is_topmost;
    bool is_click_through;
    // Null for a window that takes no input.
    MajInput input;
    // What maj_window_source gives back.
    uintptr_t source;
} MajWindowOptions;

typedef enum {
    MajCursorArrow,
    MajCursorCrosshair,
    MajCursorHand,
    MajCursorText,
    MajCursorMove,
    MajCursorHelp,
    MajCursorResizeHorizontal,
    MajCursorResizeVertical,
    MajCursorResizeDiagonalDown,
    MajCursorResizeDiagonalUp,
} MajCursor;

// 0 if it couldn't be made; hidden until maj_window_show.
uintptr_t maj_window_create(MajWindowOptions options);
void maj_window_destroy(uintptr_t window);
bool maj_window_is_own(uintptr_t window);
uintptr_t maj_window_source(uintptr_t window);
bool maj_window_is_shown(uintptr_t window);
void maj_window_show(uintptr_t window, bool is_shown);
bool maj_window_rect(uintptr_t window, MajRect *rect);
void maj_window_set_rect(uintptr_t window, MajRect rect);
void maj_window_raise(uintptr_t window);
void maj_window_set_topmost(uintptr_t window, bool is_topmost);
void maj_window_set_click_through(uintptr_t window, bool is_click_through);
void maj_window_set_title(uintptr_t window, const char *title);
void maj_window_set_minimum_size(uintptr_t window, int32_t width, int32_t height);
void maj_window_take_keyboard(uintptr_t window);
void maj_window_minimize(uintptr_t window);
void maj_window_toggle_maximized(uintptr_t window);
bool maj_window_is_maximized(uintptr_t window);
// Arrives as MajEventCloseRequested once the current event is done.
void maj_window_request_close(uintptr_t window);
uint32_t maj_window_refresh_hz(uintptr_t window);
// The close, minimize and zoom buttons together, from the window's top-left corner; false without them.
bool maj_window_buttons(uintptr_t window, MajRect *rect);
// The window's picture, from its top-left corner.
void maj_window_present(uintptr_t window, MajImage image, uint8_t opacity);
void maj_window_show_overlay(uintptr_t window, bool is_shown);
bool maj_window_is_overlay_shown(uintptr_t window);
// What's under the picture: a colour as 0xRRGGBB, which a live preview covers.
void maj_window_set_background(uintptr_t window, uint32_t color);
void maj_window_set_background_opacity(uintptr_t window, uint8_t opacity);
void maj_cursor_set(uint32_t cursor);

// screens.m

typedef struct {
    uint32_t id;
    MajRect rect, work;
} MajScreen;

// The primary one first.
size_t maj_screens(MajScreen *screens, size_t capacity);
// The length written, or 0 without a name.
size_t maj_screen_name(uint32_t id, char *buffer, size_t capacity);
// In the screen's own pixels rather than MAJ_PIXELS_PER_POINT; false once it's gone.
bool maj_screen_pixels(uint32_t id, MajPoint *size);
bool maj_cursor_position(MajPoint *point);
uint32_t maj_double_click_ms(void);

// clients.m

typedef struct {
    uintptr_t window;
    int32_t process_id;
    MajRect rect;
    bool is_on_screen;
    bool has_title;
} MajClientWindow;

typedef enum { MajClientRenamed, MajClientMinimized, MajClientDestroyed } MajClientEvent;
typedef void (*MajClientReport)(uint32_t event, uintptr_t window);
typedef void (*MajForegroundChanged)(void);

// Other apps' ordinary windows, front to back.
size_t maj_client_windows(MajClientWindow *windows, size_t capacity);
bool maj_client_window(uintptr_t window, MajClientWindow *found);
// The length written, or 0 without a title.
size_t maj_client_title(uintptr_t window, char *buffer, size_t capacity);
bool maj_client_is_minimized(uintptr_t window);
bool maj_client_is_full_screen(uintptr_t window);
bool maj_client_close(uintptr_t window);
bool maj_client_set_minimized(uintptr_t window, bool is_minimized);
bool maj_client_leave_full_screen(uintptr_t window);
bool maj_client_set_rect(uintptr_t window, MajPoint top_left, const MajPoint *size);
bool maj_client_activate(uintptr_t window);
// 0 when no window has focus.
uintptr_t maj_foreground_window(void);
bool maj_foreground_watch(MajForegroundChanged changed);
// What maj_client_watch hears; null stops the reports.
void maj_client_reports(MajClientReport report);
// `window`'s renames and minimizes, and its end or its process's; false without the Accessibility permission, which leaves only the process's end.
bool maj_client_watch(uintptr_t window);
void maj_client_unwatch(uintptr_t window);
// The length written, or 0 if the process can't be queried.
size_t maj_process_path(int32_t process_id, char *buffer, size_t capacity);
// UTC Unix seconds, or 0 if the process can't be queried.
int64_t maj_process_start_seconds(int32_t process_id);

// capture.m

// Shows `source` scaled to `width`×`height` under the picture of `destination`; false without the Screen Recording permission.
bool maj_capture_start(uintptr_t destination, uintptr_t source, int32_t width, int32_t height);
void maj_capture_resize(uintptr_t destination, int32_t width, int32_t height);
void maj_capture_stop(uintptr_t destination);
bool maj_capture_is_lost(uintptr_t destination);

// app.m

// `text` lasts only for the call.
typedef void (*MajText)(const char *text, size_t length);

// False while another instance holds the lock file at `path`, which is released when the process ends.
bool maj_instance_claim(const char *path);
// To the instance holding the lock, which gets it through maj_app_commands.
void maj_instance_send(const char *text);
// `command` hears protocol URLs, other launches' maj_instance_send, and `reopen_text` when the app is opened again; `quit` hears Cmd+Q, SIGINT and SIGTERM, and a logout, which ends the process as soon as it returns.
void maj_app_commands(MajText command, const char *reopen_text, void (*quit)(bool is_logout));
// Modal, in front of everything.
void maj_app_alert(const char *title, const char *message);
// Whether the app has a Dock icon and a menu bar, as it does while the configuration window is open.
void maj_app_set_in_dock(bool is_in_dock);

// input.m

typedef enum {
    // `code` is a hardware key code.
    MajTapKeyDown,
    MajTapKeyUp,
    // `code` is the button's number, 2 for the middle one.
    MajTapButtonDown,
    MajTapButtonUp,
    // `code` is 1 away from the user and -1 towards them.
    MajTapWheel,
    // Input was missed, so nothing may be taken as held.
    MajTapReset,
} MajTapKind;

typedef struct {
    uint32_t kind;
    int32_t code;
    uint32_t modifiers;
    bool is_repeat;
} MajTapEvent;

typedef enum { MajModifierOption = 1, MajModifierControl = 2, MajModifierShift = 4, MajModifierCommand = 8 } MajModifier;

// On the tap's thread; true keeps the event from every app.
typedef bool (*MajTapHandler)(MajTapEvent event);

void maj_tap_start(MajTapHandler handler);
void maj_tap_stop(void);
// Runs `function` on the tap's thread and waits for it; false if the thread isn't running.
bool maj_tap_call(void (*function)(void *context), void *context);
// Listens or stops listening; false without the Accessibility permission. On the tap's thread.
bool maj_tap_enable(bool is_enabled);
bool maj_key_is_down(uint16_t code);
bool maj_button_is_down(uint32_t button);
uint32_t maj_held_modifiers(void);

// tray.m

// `build` fills the menu each time it opens, with the calls below; `picked` hears the chosen item's ID.
bool maj_tray_show(MajImage icon, void (*build)(void), void (*picked)(uint16_t id));
void maj_tray_hide(void);
// Picking a switch leaves the menu open, and lists it again for what the switch changed.
void maj_tray_add_item(uint16_t id, const char *label, size_t length, bool is_checked, bool is_switch, bool is_enabled);
void maj_tray_add_rule(void);
// Items go into the submenu until maj_tray_end_submenu.
void maj_tray_begin_submenu(const char *label, size_t length);
void maj_tray_end_submenu(void);

// dialog.m

typedef enum {
    MajDialogKeyDown,
    MajDialogKeyUp,
    MajDialogButtonUp,
    MajDialogWheel,
    MajDialogFocusLost,
    MajDialogCloseRequested,
} MajDialogKind;

// Whether the app took it, which keeps it from the window.
typedef bool (*MajDialogInput)(uint32_t kind, int32_t value);

// `window` is an NSWindow; its window number, or 0 if it has none.
uintptr_t maj_dialog_attach(void *window, MajDialogInput input);
void maj_dialog_detach(void);
// Above the app's other windows too.
void maj_dialog_set_topmost(bool is_topmost);
// Arrives as MajDialogCloseRequested once the current event is done.
void maj_dialog_request_close(void);

// permissions.m

typedef enum { MajPermissionScreenRecording, MajPermissionAccessibility } MajPermission;

bool maj_permission_is_granted(uint32_t permission);

typedef struct {
    const char *title, *introduction;
    const char *names[2];
    const char *reasons[2];
    const char *stale, *grant, *granted, *restart, *close;
} MajPermissionTexts;

// The window listing both, in front; `restart` is what its button runs. The texts are copied.
void maj_permissions_show(MajPermissionTexts texts, void (*restart)(void));
