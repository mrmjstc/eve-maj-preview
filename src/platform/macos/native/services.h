// The C face of services.m, which the Zig backends beside it declare as extern functions.
// Text goes in as UTF-8 bytes with a length; anything returned in an out pointer is malloc'd for the caller to free.
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

bool services_open_url(const char *url, size_t url_length);
bool services_open_folder(const char *path, size_t path_length);

bool services_clipboard_set(const char *text, size_t text_length);
bool services_clipboard_copy(char **text, size_t *text_length);

// 1 once a path is picked, 0 if the user cancelled, -1 on failure; blocks until the panel closes.
// `extensions` is a ';' separated list, and empty to pick a folder. An `owner_window_number` of 0 means none.
int services_pick_path(const char *title, size_t title_length, const char *extensions, size_t extensions_length,
                       const char *start_folder, size_t start_folder_length, uintptr_t owner_window_number,
                       char **path, size_t *path_length);

enum services_login_item {
    SERVICES_LOGIN_ITEM_NOT_BUNDLED,
    SERVICES_LOGIN_ITEM_UNCHANGED,
    SERVICES_LOGIN_ITEM_REGISTERED,
    SERVICES_LOGIN_ITEM_UNREGISTERED,
    SERVICES_LOGIN_ITEM_NEEDS_APPROVAL,
    SERVICES_LOGIN_ITEM_FAILED,
};
// `error_text` is filled for SERVICES_LOGIN_ITEM_FAILED.
int services_set_login_item(bool is_enabled, char *error_text, size_t error_capacity);

enum services_url_handler {
    SERVICES_URL_HANDLER_NOT_BUNDLED,
    SERVICES_URL_HANDLER_ALREADY_DEFAULT,
    SERVICES_URL_HANDLER_REQUESTED,
    SERVICES_URL_HANDLER_FAILED,
};
// `done` runs later on any thread after SERVICES_URL_HANDLER_REQUESTED, with null for success.
int services_claim_url_scheme(const char *scheme, void (*done)(const char *error_text));

// Runs `path` with no input or output; a bundle's executable is started as a new instance of its app.
bool services_launch(const char *path, const char *bundle_path, const char *const *arguments, size_t argument_count,
                     const char *working_folder, char *error_text, size_t error_capacity);

// Blocks until the sound ends, `max_seconds` pass or another thread sets `should_stop`.
bool services_play_sound(const char *path, size_t path_length, float volume, double max_seconds, const atomic_bool *should_stop,
                         char *error_text, size_t error_capacity);

// Ends every sound and phrase, and any later one at once; for when the app quits.
void services_silence(void);

// Null if the synthesizer can't be made.
void *services_voice_create(void);
void services_voice_destroy(void *voice);
// Blocks until spoken; false if it wasn't within `timeout_ms`, which stops it. Never call it on the main thread.
bool services_voice_speak(void *voice, const char *text, size_t text_length, float volume, float rate, uint64_t timeout_ms);

struct services_font {
    uint8_t *data;
    size_t data_length;
    // The matched face's 'name' table, which tells it apart within a font collection.
    uint8_t *name_table;
    size_t name_table_length;
};
// 1 when found, 0 when no installed font has that name, -1 when its file can't be read.
int services_find_font(const char *name, size_t name_length, bool is_bold, bool is_italic, struct services_font *font);

// The character a key types on the current layout, or 0; 0 off the main thread, where the layout can't be read.
uint32_t services_typed_character(uint16_t key_code, bool is_shifted);

// The times are in mach absolute time units.
bool services_process_usage(int32_t process_id, uint64_t *user_time, uint64_t *system_time, uint64_t *footprint_bytes);

// The remote IPv4 address, in network order, of the process's established TCP connection to `remote_port`.
bool services_tcp_remote_address(int32_t process_id, uint16_t remote_port, uint32_t *address);
