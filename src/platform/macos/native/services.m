// The system services that need AppKit or another framework, plus libproc, whose structs are safer read from C.
#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <Carbon/Carbon.h>
#import <CoreText/CoreText.h>
#import <ServiceManagement/ServiceManagement.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <libproc.h>
#include <netinet/in.h>
#include <netinet/tcp_fsm.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "services.h"

static NSString *string_from(const char *bytes, size_t length) {
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
}

static uint8_t *copy_bytes(const void *bytes, size_t length) {
    uint8_t *copy = malloc(length > 0 ? length : 1);
    if (copy != NULL && length > 0) memcpy(copy, bytes, length);
    return copy;
}

static bool copy_string(NSString *string, char **text, size_t *text_length) {
    NSData *data = [string dataUsingEncoding:NSUTF8StringEncoding];
    if (data == nil) return false;
    *text = (char *)copy_bytes(data.bytes, data.length);
    *text_length = data.length;
    return *text != NULL;
}

static void write_error(char *error_text, size_t capacity, NSString *message) {
    if (capacity == 0) return;
    strlcpy(error_text, message.UTF8String ?: "unknown error", capacity);
}

// A binary run outside an .app has no identity for the system to register.
static bool is_bundled(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    return bundle.bundleIdentifier != nil && [bundle.bundlePath.pathExtension isEqualToString:@"app"];
}

bool services_open_url(const char *url, size_t url_length) {
    @autoreleasepool {
        NSString *text = string_from(url, url_length);
        NSURL *target = text ? [NSURL URLWithString:text] : nil;
        return target != nil && [NSWorkspace.sharedWorkspace openURL:target];
    }
}

bool services_open_folder(const char *path, size_t path_length) {
    @autoreleasepool {
        NSString *folder = string_from(path, path_length);
        BOOL is_folder = NO;
        if (folder == nil || ![NSFileManager.defaultManager fileExistsAtPath:folder isDirectory:&is_folder] || !is_folder) return false;
        // Shows the folder in Finder, so one that is an app bundle is never launched.
        return [NSWorkspace.sharedWorkspace selectFile:nil inFileViewerRootedAtPath:folder];
    }
}

bool services_clipboard_set(const char *text, size_t text_length) {
    @autoreleasepool {
        NSString *content = string_from(text, text_length);
        if (content == nil) return false;
        NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
        [pasteboard clearContents];
        return [pasteboard setString:content forType:NSPasteboardTypeString];
    }
}

bool services_clipboard_copy(char **text, size_t *text_length) {
    @autoreleasepool {
        NSString *content = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
        return content != nil && copy_string(content, text, text_length);
    }
}

static NSArray<UTType *> *content_types(NSString *extensions) {
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    for (NSString *extension in [extensions componentsSeparatedByString:@";"]) {
        UTType *type = extension.length > 0 ? [UTType typeWithFilenameExtension:extension] : nil;
        if (type != nil) [types addObject:type];
    }
    return types;
}

int services_pick_path(const char *title, size_t title_length, const char *extensions, size_t extensions_length,
                       const char *start_folder, size_t start_folder_length, uintptr_t owner_window_number,
                       char **path, size_t *path_length) {
    @autoreleasepool {
        // Waiting on the main thread for a panel that the main thread runs would never end.
        if (NSThread.isMainThread) return -1;
        NSString *message = string_from(title, title_length);
        NSString *suffixes = string_from(extensions, extensions_length);
        NSString *folder = string_from(start_folder, start_folder_length);
        __block NSString *picked = nil;
        __block int result = 0;
        dispatch_semaphore_t closed = dispatch_semaphore_create(0);
        // Shown without a modal loop, so the main queue keeps draining while the panel is open.
        dispatch_async(dispatch_get_main_queue(), ^{
            NSOpenPanel *panel = [NSOpenPanel openPanel];
            panel.message = message ?: @"";
            panel.canChooseDirectories = suffixes.length == 0;
            panel.canChooseFiles = suffixes.length > 0;
            panel.allowsMultipleSelection = NO;
            if (suffixes.length > 0) panel.allowedContentTypes = content_types(suffixes);
            if (folder.length > 0) panel.directoryURL = [NSURL fileURLWithPath:folder isDirectory:YES];
            NSWindow *owner = owner_window_number != 0 ? [NSApp windowWithWindowNumber:(NSInteger)owner_window_number] : nil;
            panel.level = MAX((NSInteger)NSFloatingWindowLevel, owner != nil ? owner.level + 1 : 0);
            [NSApp activate];
            [panel beginWithCompletionHandler:^(NSModalResponse response) {
                if (response == NSModalResponseOK) {
                    picked = panel.URL.path;
                    result = picked != nil ? 1 : -1;
                }
                dispatch_semaphore_signal(closed);
            }];
        });
        dispatch_semaphore_wait(closed, DISPATCH_TIME_FOREVER);
        if (result == 1 && !copy_string(picked, path, path_length)) return -1;
        return result;
    }
}

int services_set_login_item(bool is_enabled, char *error_text, size_t error_capacity) {
    @autoreleasepool {
        if (!is_bundled()) return SERVICES_LOGIN_ITEM_NOT_BUNDLED;
        SMAppService *service = SMAppService.mainAppService;
        SMAppServiceStatus status = service.status;
        NSError *error = nil;
        if (!is_enabled) {
            if (status != SMAppServiceStatusEnabled && status != SMAppServiceStatusRequiresApproval) return SERVICES_LOGIN_ITEM_UNCHANGED;
            if ([service unregisterAndReturnError:&error]) return SERVICES_LOGIN_ITEM_UNREGISTERED;
        } else {
            if (status == SMAppServiceStatusEnabled) return SERVICES_LOGIN_ITEM_UNCHANGED;
            // The user turned it off in System Settings, which registering again wouldn't undo.
            if (status == SMAppServiceStatusRequiresApproval) return SERVICES_LOGIN_ITEM_NEEDS_APPROVAL;
            if ([service registerAndReturnError:&error]) return SERVICES_LOGIN_ITEM_REGISTERED;
        }
        write_error(error_text, error_capacity, error.localizedDescription);
        return SERVICES_LOGIN_ITEM_FAILED;
    }
}

int services_claim_url_scheme(const char *scheme, void (*done)(const char *error_text)) {
    @autoreleasepool {
        if (!is_bundled()) return SERVICES_URL_HANDLER_NOT_BUNDLED;
        NSString *name = @(scheme);
        NSURL *probe = [NSURL URLWithString:[name stringByAppendingString:@"://"]];
        if (probe == nil) return SERVICES_URL_HANDLER_FAILED;
        NSURL *current = [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:probe];
        NSURL *own = NSBundle.mainBundle.bundleURL;
        if ([current.path.stringByStandardizingPath isEqualToString:own.path.stringByStandardizingPath]) return SERVICES_URL_HANDLER_ALREADY_DEFAULT;
        [NSWorkspace.sharedWorkspace setDefaultApplicationAtURL:own
                                           toOpenURLsWithScheme:name
                                              completionHandler:^(NSError *error) {
                                                  done(error.localizedDescription.UTF8String);
                                              }];
        return SERVICES_URL_HANDLER_REQUESTED;
    }
}

bool services_launch(const char *path, const char *bundle_path, const char *const *arguments, size_t argument_count,
                     const char *working_folder, char *error_text, size_t error_capacity) {
    @autoreleasepool {
        NSMutableArray<NSString *> *passed = [NSMutableArray array];
        for (size_t index = 0; index < argument_count; index++) [passed addObject:@(arguments[index])];
        NSTask *task = [[NSTask alloc] init];
        if (bundle_path != NULL) {
            // Through LaunchServices, so the new copy is its own app to the system rather than the old one's child.
            task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/open"];
            NSMutableArray<NSString *> *open_arguments = [NSMutableArray arrayWithObjects:@"-n", @(bundle_path), @"--args", nil];
            [open_arguments addObjectsFromArray:passed];
            task.arguments = open_arguments;
        } else {
            task.executableURL = [NSURL fileURLWithPath:@(path)];
            task.arguments = passed;
        }
        task.currentDirectoryURL = [NSURL fileURLWithPath:@(working_folder) isDirectory:YES];
        task.standardInput = NSFileHandle.fileHandleWithNullDevice;
        task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
        task.standardError = NSFileHandle.fileHandleWithNullDevice;
        NSError *error = nil;
        if (![task launchAndReturnError:&error]) {
            write_error(error_text, error_capacity, error.localizedDescription);
            return false;
        }
        if (bundle_path == NULL) return true;
        [task waitUntilExit];
        if (task.terminationStatus == 0) return true;
        write_error(error_text, error_capacity, [NSString stringWithFormat:@"open exited with status %d", task.terminationStatus]);
        return false;
    }
}

// Set as the app quits, so its threads don't wait for what's still playing or being spoken.
static atomic_bool g_is_silenced;

void services_silence(void) { atomic_store(&g_is_silenced, true); }

bool services_play_sound(const char *path, size_t path_length, float volume, double max_seconds, const atomic_bool *should_stop,
                         char *error_text, size_t error_capacity) {
    @autoreleasepool {
        NSString *file = string_from(path, path_length);
        if (file == nil) {
            write_error(error_text, error_capacity, @"the path isn't UTF-8");
            return false;
        }
        NSError *error = nil;
        AVAudioPlayer *player = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:file] error:&error];
        if (player == nil) {
            write_error(error_text, error_capacity, error.localizedDescription);
            return false;
        }
        player.volume = volume;
        if (![player play]) {
            write_error(error_text, error_capacity, @"the player didn't start");
            return false;
        }
        // Polled, as the delegate would need a run loop that the sound's thread doesn't run.
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:max_seconds];
        while (player.isPlaying && deadline.timeIntervalSinceNow > 0 && !atomic_load(should_stop)) usleep(20000);
        [player stop];
        return true;
    }
}

@interface ServicesVoice : NSObject <AVSpeechSynthesizerDelegate>
@property(nonatomic, strong) AVSpeechSynthesizer *synthesizer;
@property(atomic, strong) dispatch_semaphore_t finished;
@property(atomic, strong) AVSpeechUtterance *current;
@end

@implementation ServicesVoice
// A phrase stopped late must not end the wait for the one after it.
- (void)end:(AVSpeechUtterance *)utterance {
    if (utterance == self.current) dispatch_semaphore_signal(self.finished);
}
- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer didFinishSpeechUtterance:(AVSpeechUtterance *)utterance {
    (void)synthesizer;
    [self end:utterance];
}
- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer didCancelSpeechUtterance:(AVSpeechUtterance *)utterance {
    (void)synthesizer;
    [self end:utterance];
}
@end

void *services_voice_create(void) {
    @autoreleasepool {
        ServicesVoice *voice = [[ServicesVoice alloc] init];
        voice.synthesizer = [[AVSpeechSynthesizer alloc] init];
        if (voice.synthesizer == nil) return NULL;
        voice.synthesizer.delegate = voice;
        return (void *)CFBridgingRetain(voice);
    }
}

void services_voice_destroy(void *handle) {
    @autoreleasepool {
        ServicesVoice *voice = CFBridgingRelease(handle);
        voice.synthesizer.delegate = nil;
        [voice.synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
    }
}

bool services_voice_speak(void *handle, const char *text, size_t text_length, float volume, float rate, uint64_t timeout_ms) {
    @autoreleasepool {
        ServicesVoice *voice = (__bridge ServicesVoice *)handle;
        NSString *phrase = string_from(text, text_length);
        if (phrase == nil) return false;
        AVSpeechUtterance *utterance = [AVSpeechUtterance speechUtteranceWithString:phrase];
        utterance.volume = volume;
        utterance.rate = rate;
        voice.finished = dispatch_semaphore_create(0);
        voice.current = utterance;
        [voice.synthesizer speakUtterance:utterance];
        // In steps, as a quitting app's main thread waits for this one and can't report the end.
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout_ms / 1000.0];
        while (!atomic_load(&g_is_silenced) && deadline.timeIntervalSinceNow > 0) {
            if (dispatch_semaphore_wait(voice.finished, dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC)) == 0) return true;
        }
        [voice.synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
        return atomic_load(&g_is_silenced);
    }
}

// The face of `matches` nearest the weight and slant asked for, at normal width.
static CTFontDescriptorRef nearest_face(CFArrayRef matches, bool is_bold, bool is_italic) {
    CTFontDescriptorRef best = NULL;
    double best_distance = INFINITY;
    for (CFIndex index = 0; index < CFArrayGetCount(matches); index++) {
        CTFontDescriptorRef face = CFArrayGetValueAtIndex(matches, index);
        NSDictionary *traits = CFBridgingRelease(CTFontDescriptorCopyAttribute(face, kCTFontTraitsAttribute));
        double weight = [traits[(__bridge NSString *)kCTFontWeightTrait] doubleValue];
        double width = [traits[(__bridge NSString *)kCTFontWidthTrait] doubleValue];
        uint32_t symbolic = [traits[(__bridge NSString *)kCTFontSymbolicTrait] unsignedIntValue];
        bool face_is_italic = (symbolic & kCTFontTraitItalic) != 0;
        double distance = fabs(weight - (is_bold ? 0.4 : 0.0)) + fabs(width) + (face_is_italic == is_italic ? 0.0 : 10.0);
        if (distance < best_distance) {
            best = face;
            best_distance = distance;
        }
    }
    return best;
}

int services_find_font(const char *name, size_t name_length, bool is_bold, bool is_italic, struct services_font *font) {
    @autoreleasepool {
        NSString *wanted = string_from(name, name_length);
        if (wanted.length == 0) return 0;
        NSArray<NSString *> *attributes = @[
            (__bridge NSString *)kCTFontFamilyNameAttribute,
            (__bridge NSString *)kCTFontDisplayNameAttribute,
            (__bridge NSString *)kCTFontNameAttribute,
        ];
        for (NSString *attribute in attributes) {
            CTFontDescriptorRef query = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef) @{attribute : wanted});
            // Mandatory, so a missing font matches nothing rather than a substitute.
            NSArray *matches = CFBridgingRelease(CTFontDescriptorCreateMatchingFontDescriptors(query, (__bridge CFSetRef)[NSSet setWithObject:attribute]));
            CFRelease(query);
            CTFontDescriptorRef face = matches.count > 0 ? nearest_face((__bridge CFArrayRef)matches, is_bold, is_italic) : NULL;
            if (face == NULL) continue;
            NSURL *url = CFBridgingRelease(CTFontDescriptorCopyAttribute(face, kCTFontURLAttribute));
            NSData *data = url != nil ? [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL] : nil;
            if (data == nil) return -1;
            CTFontRef matched = CTFontCreateWithFontDescriptor(face, 12, NULL);
            NSData *table = CFBridgingRelease(CTFontCopyTable(matched, kCTFontTableName, kCTFontTableOptionNoOptions));
            CFRelease(matched);
            font->data = copy_bytes(data.bytes, data.length);
            font->data_length = data.length;
            font->name_table = copy_bytes(table.bytes, table.length);
            font->name_table_length = table.length;
            if (font->data != NULL && font->name_table != NULL) return 1;
            free(font->data);
            free(font->name_table);
            return -1;
        }
        return 0;
    }
}

uint32_t services_typed_character(uint16_t key_code, bool is_shifted) {
    @autoreleasepool {
        // Text Input Sources aborts the process when asked off the main thread.
        if (!NSThread.isMainThread) return 0;
        TISInputSourceRef source = TISCopyCurrentKeyboardLayoutInputSource();
        if (source == NULL) return 0;
        uint32_t character = 0;
        CFDataRef layout_data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData);
        if (layout_data != NULL) {
            const UCKeyboardLayout *layout = (const UCKeyboardLayout *)CFDataGetBytePtr(layout_data);
            UInt32 dead_key_state = 0;
            UniChar units[4];
            UniCharCount unit_count = 0;
            OSStatus status = UCKeyTranslate(layout, key_code, kUCKeyActionDisplay, is_shifted ? (shiftKey >> 8) & 0xFF : 0,
                                             LMGetKbdType(), kUCKeyTranslateNoDeadKeysMask, &dead_key_state, 4, &unit_count, units);
            // Every layout's unshifted and shifted keys type within the basic plane.
            if (status == noErr && unit_count == 1) character = units[0];
        }
        CFRelease(source);
        return character;
    }
}

bool services_process_usage(int32_t process_id, uint64_t *user_time, uint64_t *system_time, uint64_t *footprint_bytes) {
    struct rusage_info_v2 usage;
    if (proc_pid_rusage(process_id, RUSAGE_INFO_V2, (rusage_info_t *)&usage) != 0) return false;
    *user_time = usage.ri_user_time;
    *system_time = usage.ri_system_time;
    *footprint_bytes = usage.ri_phys_footprint;
    return true;
}

// True for an established connection to `remote_port` over IPv4, mapped into IPv6 or not.
static bool connects_to(const struct socket_info *socket, uint16_t remote_port, uint32_t *address) {
    if (socket->soi_kind != SOCKINFO_TCP) return false;
    const struct tcp_sockinfo *tcp = &socket->soi_proto.pri_tcp;
    if (tcp->tcpsi_state != TSI_S_ESTABLISHED) return false;
    const struct in_sockinfo *internet = &tcp->tcpsi_ini;
    if ((internet->insi_vflag & INI_IPV4) == 0) return false;
    if (ntohs((uint16_t)internet->insi_fport) != remote_port) return false;
    *address = internet->insi_faddr.ina_46.i46a_addr4.s_addr;
    return true;
}

bool services_tcp_remote_address(int32_t process_id, uint16_t remote_port, uint32_t *address) {
    int size = proc_pidinfo(process_id, PROC_PIDLISTFDS, 0, NULL, 0);
    if (size <= 0) return false;
    struct proc_fdinfo *descriptors = malloc((size_t)size);
    if (descriptors == NULL) return false;
    size = proc_pidinfo(process_id, PROC_PIDLISTFDS, 0, descriptors, size);
    bool found = false;
    for (int index = 0; !found && index < size / (int)PROC_PIDLISTFD_SIZE; index++) {
        if (descriptors[index].proc_fdtype != PROX_FDTYPE_SOCKET) continue;
        struct socket_fdinfo info;
        int read = proc_pidfdinfo(process_id, descriptors[index].proc_fd, PROC_PIDFDSOCKETINFO, &info, PROC_PIDFDSOCKETINFO_SIZE);
        if (read < (int)PROC_PIDFDSOCKETINFO_SIZE) continue;
        found = connects_to(&info.psi, remote_port, address);
    }
    free(descriptors);
    return found;
}
