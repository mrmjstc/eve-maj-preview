//! Windows' alert sounds: Media Foundation decodes WAV or MP3 to PCM, and winmm plays it to its end.
const std = @import("std");
const clock = @import("../clock.zig");
const win32 = @import("win32.zig");
const os_error = @import("os_error.zig");

const GUID = win32.GUID;
const HANDLE = win32.HANDLE;
const HRESULT = win32.HRESULT;

const WCHAR = u16;

const MF_MT_MAJOR_TYPE: GUID = .{
    .Data1 = 0x48eba18e,
    .Data2 = 0xf8c9,
    .Data3 = 0x4687,
    .Data4 = [8]u8{ 0xbf, 0x11, 0x0a, 0x74, 0xc9, 0xf9, 0x6a, 0x8f },
};
const MF_MT_SUBTYPE: GUID = .{
    .Data1 = 0xf7e34c9a,
    .Data2 = 0x42e8,
    .Data3 = 0x4714,
    .Data4 = [8]u8{ 0xb7, 0x4b, 0xcb, 0x29, 0xd7, 0x2c, 0x35, 0xe5 },
};
const MF_MT_AUDIO_NUM_CHANNELS: GUID = .{
    .Data1 = 0x37e48bf5,
    .Data2 = 0x645e,
    .Data3 = 0x4c5b,
    .Data4 = [8]u8{ 0x89, 0xde, 0xad, 0xa9, 0xe2, 0x9b, 0x69, 0x6a },
};
const MF_MT_AUDIO_SAMPLES_PER_SECOND: GUID = .{
    .Data1 = 0x5faeeae7,
    .Data2 = 0x0290,
    .Data3 = 0x4c31,
    .Data4 = [8]u8{ 0x9e, 0x8a, 0xc5, 0x34, 0xf6, 0x8d, 0x9d, 0xba },
};
const MF_MT_AUDIO_BITS_PER_SAMPLE: GUID = .{
    .Data1 = 0xf2deb57f,
    .Data2 = 0x40fa,
    .Data3 = 0x4764,
    .Data4 = [8]u8{ 0xaa, 0x33, 0xed, 0x4f, 0x2d, 0x1f, 0xf6, 0x69 },
};

const MF_VERSION: u32 = (0x0002 << 16) | 0x0070;
const MFSTARTUP_LITE: u32 = 0x1;
const MF_SOURCE_READER_FIRST_AUDIO_STREAM: u32 = 0xfffffffd;
const MF_SOURCE_READERF_ENDOFSTREAM: u32 = 0x2;

const WAVE_MAPPER: u32 = 0xFFFFFFFF;
const CALLBACK_EVENT: u32 = 0x00050000;
const WAVE_FORMAT_PCM: u16 = 1;
/// Added to the clip's length before giving up on WOM_DONE, so a device that never reports it can't hold up the alerts behind it.
const PLAYBACK_GRACE_MS: u64 = 2000;
/// How often a playing sound checks whether to stop.
const STOP_POLL_MS = 50;

extern "mfplat" fn MFStartup(version: u32, flags: u32) callconv(.c) HRESULT;
extern "mfplat" fn MFShutdown() callconv(.c) HRESULT;
extern "mfplat" fn MFCreateMediaType(pp_type: *?*IMFMediaType) callconv(.c) HRESULT;
extern "mfreadwrite" fn MFCreateSourceReaderFromURL(url: [*:0]const WCHAR, attributes: ?*anyopaque, reader: *?*IMFSourceReader) callconv(.c) HRESULT;

extern "winmm" fn waveOutOpen(phwo: *?HWAVEOUT, device_id: u32, format: *const WAVEFORMATEX, callback: usize, instance: usize, flags: u32) callconv(.c) u32;
extern "winmm" fn waveOutPrepareHeader(hwo: HWAVEOUT, header: *WAVEHDR, size: u32) callconv(.c) u32;
extern "winmm" fn waveOutUnprepareHeader(hwo: HWAVEOUT, header: *WAVEHDR, size: u32) callconv(.c) u32;
extern "winmm" fn waveOutWrite(hwo: HWAVEOUT, header: *WAVEHDR, size: u32) callconv(.c) u32;
extern "winmm" fn waveOutReset(hwo: HWAVEOUT) callconv(.c) u32;
extern "winmm" fn waveOutClose(hwo: HWAVEOUT) callconv(.c) u32;
extern "winmm" fn waveOutSetVolume(hwo: ?HWAVEOUT, volume: u32) callconv(.c) u32;

const MFMediaType_Audio: GUID = .{
    .Data1 = 0x73647561,
    .Data2 = 0x0000,
    .Data3 = 0x0010,
    .Data4 = [8]u8{ 0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71 },
};
const MFAudioFormat_PCM: GUID = .{
    .Data1 = 0x00000001,
    .Data2 = 0x0000,
    .Data3 = 0x0010,
    .Data4 = [8]u8{ 0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71 },
};

// Vtables follow mingw-w64's mfobjects.h/mfreadwrite.h: Microsoft's docs list methods alphabetically, not in ABI order.
const IMFMediaType = extern struct {
    vtable: *const Vtbl,

    const Vtbl = extern struct {
        QueryInterface: *const anyopaque,
        AddRef: *const anyopaque,
        Release: *const fn (*IMFMediaType) callconv(.c) u32,
        GetItem: *const anyopaque,
        GetItemType: *const anyopaque,
        CompareItem: *const anyopaque,
        Compare: *const anyopaque,
        GetUINT32: *const fn (*IMFMediaType, *const GUID, *u32) callconv(.c) HRESULT,
        GetUINT64: *const anyopaque,
        GetDouble: *const anyopaque,
        GetGUID: *const anyopaque,
        GetStringLength: *const anyopaque,
        GetString: *const anyopaque,
        GetAllocatedString: *const anyopaque,
        GetBlobSize: *const anyopaque,
        GetBlob: *const anyopaque,
        GetAllocatedBlob: *const anyopaque,
        GetUnknown: *const anyopaque,
        SetItem: *const anyopaque,
        DeleteItem: *const anyopaque,
        DeleteAllItems: *const anyopaque,
        SetUINT32: *const anyopaque,
        SetUINT64: *const anyopaque,
        SetDouble: *const anyopaque,
        SetGUID: *const fn (*IMFMediaType, *const GUID, *const GUID) callconv(.c) HRESULT,
    };

    fn release(self: *IMFMediaType) void {
        _ = self.vtable.Release(self);
    }
};

const IMFMediaBuffer = extern struct {
    vtable: *const Vtbl,

    const Vtbl = extern struct {
        QueryInterface: *const anyopaque,
        AddRef: *const anyopaque,
        Release: *const fn (*IMFMediaBuffer) callconv(.c) u32,
        Lock: *const fn (*IMFMediaBuffer, *?[*]u8, ?*u32, *u32) callconv(.c) HRESULT,
        Unlock: *const fn (*IMFMediaBuffer) callconv(.c) HRESULT,
    };

    fn release(self: *IMFMediaBuffer) void {
        _ = self.vtable.Release(self);
    }
};

const IMFSample = extern struct {
    vtable: *const Vtbl,

    const Vtbl = extern struct {
        QueryInterface: *const anyopaque,
        AddRef: *const anyopaque,
        Release: *const fn (*IMFSample) callconv(.c) u32,
        // The IMFAttributes base's 30 slots, none of them called.
        GetItem: *const anyopaque,
        GetItemType: *const anyopaque,
        CompareItem: *const anyopaque,
        Compare: *const anyopaque,
        GetUINT32: *const anyopaque,
        GetUINT64: *const anyopaque,
        GetDouble: *const anyopaque,
        GetGUID: *const anyopaque,
        GetStringLength: *const anyopaque,
        GetString: *const anyopaque,
        GetAllocatedString: *const anyopaque,
        GetBlobSize: *const anyopaque,
        GetBlob: *const anyopaque,
        GetAllocatedBlob: *const anyopaque,
        GetUnknown: *const anyopaque,
        SetItem: *const anyopaque,
        DeleteItem: *const anyopaque,
        DeleteAllItems: *const anyopaque,
        SetUINT32: *const anyopaque,
        SetUINT64: *const anyopaque,
        SetDouble: *const anyopaque,
        SetGUID: *const anyopaque,
        SetString: *const anyopaque,
        SetBlob: *const anyopaque,
        SetUnknown: *const anyopaque,
        LockStore: *const anyopaque,
        UnlockStore: *const anyopaque,
        GetCount: *const anyopaque,
        GetItemByIndex: *const anyopaque,
        CopyAllItems: *const anyopaque,
        GetSampleFlags: *const anyopaque,
        SetSampleFlags: *const anyopaque,
        GetSampleTime: *const anyopaque,
        SetSampleTime: *const anyopaque,
        GetSampleDuration: *const anyopaque,
        SetSampleDuration: *const anyopaque,
        GetBufferCount: *const anyopaque,
        GetBufferByIndex: *const anyopaque,
        ConvertToContiguousBuffer: *const fn (*IMFSample, *?*IMFMediaBuffer) callconv(.c) HRESULT,
    };

    fn release(self: *IMFSample) void {
        _ = self.vtable.Release(self);
    }
};

const IMFSourceReader = extern struct {
    vtable: *const Vtbl,

    const Vtbl = extern struct {
        QueryInterface: *const anyopaque,
        AddRef: *const anyopaque,
        Release: *const fn (*IMFSourceReader) callconv(.c) u32,
        GetStreamSelection: *const anyopaque,
        SetStreamSelection: *const anyopaque,
        GetNativeMediaType: *const anyopaque,
        GetCurrentMediaType: *const fn (*IMFSourceReader, u32, *?*IMFMediaType) callconv(.c) HRESULT,
        SetCurrentMediaType: *const fn (*IMFSourceReader, u32, ?*u32, *IMFMediaType) callconv(.c) HRESULT,
        SetCurrentPosition: *const anyopaque,
        ReadSample: *const fn (*IMFSourceReader, u32, u32, ?*u32, ?*u32, ?*i64, *?*IMFSample) callconv(.c) HRESULT,
    };

    fn release(self: *IMFSourceReader) void {
        _ = self.vtable.Release(self);
    }
};

const HWAVEOUT = *opaque {};

const WAVEFORMATEX = extern struct {
    wFormatTag: u16 = WAVE_FORMAT_PCM,
    nChannels: u16,
    nSamplesPerSec: u32,
    nAvgBytesPerSec: u32,
    nBlockAlign: u16,
    wBitsPerSample: u16,
    cbSize: u16 = 0,
};

const WAVEHDR = extern struct {
    lpData: [*]u8,
    dwBufferLength: u32,
    dwBytesRecorded: u32 = 0,
    dwUser: usize = 0,
    dwFlags: u32 = 0,
    dwLoops: u32 = 0,
    lpNext: ?*WAVEHDR = null,
    reserved: usize = 0,
};

const DecodedPcm = struct {
    /// Owned; freed by deinit.
    data: []u8,
    channels: u16,
    samples_per_second: u32,
    bits_per_sample: u16,

    fn deinit(self: *DecodedPcm, allocator: std.mem.Allocator) void {
        allocator.free(self.data);
    }
};

/// Keeps Media Foundation started while it's in use, as the sound worker's thread holds it.
pub const SoundPlayer = struct {
    pub fn init() !SoundPlayer {
        try os_error.check(.err, MFStartup(MF_VERSION, MFSTARTUP_LITE), error.MFStartupFailed);
        return .{};
    }

    pub fn deinit(self: *SoundPlayer) void {
        _ = self;
        _ = MFShutdown();
    }

    /// Decodes and plays `path`, blocking until it ends, times out or `should_stop` is set.
    pub fn play(self: *const SoundPlayer, io: std.Io, allocator: std.mem.Allocator, path: []const u8, volume_percent: u8, should_stop: *const std.atomic.Value(bool)) !void {
        _ = self;
        _ = io;
        try playBlocking(allocator, path, volume_percent, should_stop);
    }
};

fn packVolume(volume_percent: u8) u32 {
    const clamped = @min(volume_percent, 100);
    const level: u32 = @as(u32, clamped) * 0xFFFF / 100;
    return (level << 16) | level;
}

fn decodeToPcm(allocator: std.mem.Allocator, terminated_path: [*:0]const WCHAR, should_stop: *const std.atomic.Value(bool)) !DecodedPcm {
    var reader_pointer: ?*IMFSourceReader = null;
    try os_error.check(.warn, MFCreateSourceReaderFromURL(terminated_path, null, &reader_pointer), error.CreateSourceReaderFailed);
    const reader = reader_pointer orelse return error.CreateSourceReaderFailed;
    defer reader.release();

    var pcm_type_pointer: ?*IMFMediaType = null;
    try os_error.check(.warn, MFCreateMediaType(&pcm_type_pointer), error.CreateMediaTypeFailed);
    const pcm_type = pcm_type_pointer orelse return error.CreateMediaTypeFailed;
    defer pcm_type.release();

    try os_error.check(.warn, pcm_type.vtable.SetGUID(pcm_type, &MF_MT_MAJOR_TYPE, &MFMediaType_Audio), error.SetMediaTypeFailed);
    try os_error.check(.warn, pcm_type.vtable.SetGUID(pcm_type, &MF_MT_SUBTYPE, &MFAudioFormat_PCM), error.SetMediaTypeFailed);

    // Asking for PCM makes Media Foundation insert its MP3 decoder.
    try os_error.check(.warn, reader.vtable.SetCurrentMediaType(reader, MF_SOURCE_READER_FIRST_AUDIO_STREAM, null, pcm_type), error.SetCurrentMediaTypeFailed);

    var actual_type_pointer: ?*IMFMediaType = null;
    try os_error.check(.warn, reader.vtable.GetCurrentMediaType(reader, MF_SOURCE_READER_FIRST_AUDIO_STREAM, &actual_type_pointer), error.GetCurrentMediaTypeFailed);
    const actual_type = actual_type_pointer orelse return error.GetCurrentMediaTypeFailed;
    defer actual_type.release();

    var channels: u32 = 0;
    var samples_per_second: u32 = 0;
    var bits_per_sample: u32 = 0;
    _ = actual_type.vtable.GetUINT32(actual_type, &MF_MT_AUDIO_NUM_CHANNELS, &channels);
    _ = actual_type.vtable.GetUINT32(actual_type, &MF_MT_AUDIO_SAMPLES_PER_SECOND, &samples_per_second);
    _ = actual_type.vtable.GetUINT32(actual_type, &MF_MT_AUDIO_BITS_PER_SAMPLE, &bits_per_sample);
    if (channels == 0 or samples_per_second == 0 or bits_per_sample == 0) return error.InvalidAudioFormat;

    var pcm_data: std.ArrayList(u8) = .empty;
    errdefer pcm_data.deinit(allocator);

    while (true) {
        if (should_stop.load(.acquire)) return error.Canceled;
        var sample_flags: u32 = 0;
        var sample_pointer: ?*IMFSample = null;
        const read_result = reader.vtable.ReadSample(reader, MF_SOURCE_READER_FIRST_AUDIO_STREAM, 0, null, &sample_flags, null, &sample_pointer);
        try os_error.check(.warn, read_result, error.ReadSampleFailed);
        if (sample_flags & MF_SOURCE_READERF_ENDOFSTREAM != 0) break;
        const sample = sample_pointer orelse continue;
        defer sample.release();

        var buffer_pointer: ?*IMFMediaBuffer = null;
        try os_error.check(.warn, sample.vtable.ConvertToContiguousBuffer(sample, &buffer_pointer), error.ConvertBufferFailed);
        const buffer = buffer_pointer orelse return error.ConvertBufferFailed;
        defer buffer.release();

        var data_pointer: ?[*]u8 = null;
        var current_length: u32 = 0;
        try os_error.check(.warn, buffer.vtable.Lock(buffer, &data_pointer, null, &current_length), error.LockBufferFailed);
        defer _ = buffer.vtable.Unlock(buffer);
        const data = data_pointer orelse return error.LockBufferFailed;
        try pcm_data.appendSlice(allocator, data[0..current_length]);
    }

    return .{
        .data = try pcm_data.toOwnedSlice(allocator),
        .channels = @intCast(channels),
        .samples_per_second = samples_per_second,
        .bits_per_sample = @intCast(bits_per_sample),
    };
}

/// Media Foundation must already be started (see SoundPlayer).
fn playBlocking(allocator: std.mem.Allocator, path: []const u8, volume_percent: u8, should_stop: *const std.atomic.Value(bool)) !void {
    const terminated_path = try std.unicode.utf8ToUtf16LeAllocZ(allocator, path);
    defer allocator.free(terminated_path);

    var pcm = try decodeToPcm(allocator, terminated_path, should_stop);
    defer pcm.deinit(allocator);

    const format: WAVEFORMATEX = .{
        .nChannels = pcm.channels,
        .nSamplesPerSec = pcm.samples_per_second,
        .nBlockAlign = pcm.channels * (pcm.bits_per_sample / 8),
        .nAvgBytesPerSec = pcm.samples_per_second * @as(u32, pcm.channels) * (pcm.bits_per_sample / 8),
        .wBitsPerSample = pcm.bits_per_sample,
    };

    const event = win32.CreateEventA(null, win32.TRUE, win32.FALSE, null) orelse return os_error.last(.warn, error.CreateEventFailed);
    defer _ = win32.CloseHandle(event);

    var hwo_pointer: ?HWAVEOUT = null;
    const open_result = waveOutOpen(&hwo_pointer, WAVE_MAPPER, &format, @intFromPtr(event), 0, CALLBACK_EVENT);
    if (open_result != 0) return os_error.withCode(.warn, open_result, error.WaveOutOpenFailed);
    const hwo = hwo_pointer orelse return error.WaveOutOpenFailed;
    defer _ = waveOutClose(hwo);

    // waveOutOpen signals `event` once on its own (WOM_OPEN); clear that before waiting on WOM_DONE.
    _ = win32.ResetEvent(event);
    _ = waveOutSetVolume(hwo, packVolume(volume_percent));

    var header: WAVEHDR = .{ .lpData = pcm.data.ptr, .dwBufferLength = @intCast(pcm.data.len) };
    const prepare_result = waveOutPrepareHeader(hwo, &header, @sizeOf(WAVEHDR));
    if (prepare_result != 0) return os_error.withCode(.warn, prepare_result, error.WaveOutPrepareFailed);
    defer _ = waveOutUnprepareHeader(hwo, &header, @sizeOf(WAVEHDR));

    const write_result = waveOutWrite(hwo, &header, @sizeOf(WAVEHDR));
    if (write_result != 0) return os_error.withCode(.warn, write_result, error.WaveOutWriteFailed);
    // Returns the header to the app, so the deferred unprepare and close succeed.
    errdefer _ = waveOutReset(hwo);

    const length_ms = @as(u64, pcm.data.len) * 1000 / @max(format.nAvgBytesPerSec, 1);
    try waitUntilPlayed(event, length_ms + PLAYBACK_GRACE_MS, should_stop);
}

/// `played_event`: signalled once the sound ends.
fn waitUntilPlayed(played_event: HANDLE, timeout_ms: u64, should_stop: *const std.atomic.Value(bool)) !void {
    const started: clock.Ticks = .now();
    while (clock.Ticks.now().elapsedSince(started) < timeout_ms) {
        switch (win32.WaitForSingleObject(played_event, STOP_POLL_MS)) {
            win32.WAIT_OBJECT_0 => return,
            win32.WAIT_TIMEOUT => if (should_stop.load(.acquire)) return error.Canceled,
            else => return os_error.last(.warn, error.WaitFailed),
        }
    }
    return error.PlaybackTimedOut;
}
