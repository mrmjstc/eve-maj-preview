//! Windows' spoken alerts: SAPI's SpVoice, driven through its IDispatch interface.
const std = @import("std");
const win32 = @import("../win32.zig");
const log = @import("../../log.zig");

const HRESULT = win32.HRESULT;
const slog = log.Scoped("speech");

const IID_IDISPATCH: win32.GUID = .{
    .Data1 = 0x00020400,
    .Data2 = 0x0000,
    .Data3 = 0x0000,
    .Data4 = [8]u8{ 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46 },
};

const IID_NULL: win32.GUID = .{
    .Data1 = 0,
    .Data2 = 0,
    .Data3 = 0,
    .Data4 = [8]u8{ 0, 0, 0, 0, 0, 0, 0, 0 },
};

// SpVoice's member names aren't localized, so any valid LCID works.
const LCID_EN_US: u32 = 0x0409;

const DISPATCH_METHOD: u16 = 0x1;
const DISPATCH_PROPERTYGET: u16 = 0x2;
const DISPATCH_PROPERTYPUT: u16 = 0x4;
const DISPID_PROPERTYPUT: i32 = -3;

const VT_I4: u16 = 3;
const VT_BSTR: u16 = 8;

extern "oleaut32" fn SysAllocString(psz: [*:0]const u16) callconv(.c) ?[*:0]u16;
extern "oleaut32" fn SysFreeString(bstr: ?[*:0]u16) callconv(.c) void;

const VARIANT = extern struct {
    vt: u16 = 0,
    reserved1: u16 = 0,
    reserved2: u16 = 0,
    reserved3: u16 = 0,
    payload: u64 = 0,

    fn fromI32(value: i32) VARIANT {
        return .{ .vt = VT_I4, .payload = @as(u64, @bitCast(@as(i64, value))) };
    }

    fn fromBstr(bstr: [*:0]u16) VARIANT {
        return .{ .vt = VT_BSTR, .payload = @intFromPtr(bstr) };
    }
};

const DISPPARAMS = extern struct {
    rgvarg: ?[*]VARIANT,
    rgdispidNamedArgs: ?[*]i32,
    cArgs: u32,
    cNamedArgs: u32,
};

/// Driven through late-bound Invoke, since ISpVoice's real vtable order is easy to mis-transcribe.
const IDispatch = extern struct {
    vtable: *const IDispatchVtbl,

    const IDispatchVtbl = extern struct {
        QueryInterface: *const fn (*IDispatch, *const win32.GUID, *?*anyopaque) callconv(.c) HRESULT,
        AddRef: *const fn (*IDispatch) callconv(.c) u32,
        Release: *const fn (*IDispatch) callconv(.c) u32,
        GetTypeInfoCount: *const fn (*IDispatch, *u32) callconv(.c) HRESULT,
        GetTypeInfo: *const fn (*IDispatch, u32, u32, *?*anyopaque) callconv(.c) HRESULT,
        GetIDsOfNames: *const fn (*IDispatch, *const win32.GUID, [*]const [*:0]const u16, u32, u32, [*]i32) callconv(.c) HRESULT,
        Invoke: *const fn (*IDispatch, i32, *const win32.GUID, u32, u16, *DISPPARAMS, ?*VARIANT, ?*anyopaque, ?*u32) callconv(.c) HRESULT,
    };

    fn release(self: *IDispatch) void {
        _ = self.vtable.Release(self);
    }

    fn dispatchId(self: *IDispatch, name: [*:0]const u16) !i32 {
        var names = [_][*:0]const u16{name};
        var dispids = [_]i32{0};
        const hr = self.vtable.GetIDsOfNames(self, &IID_NULL, &names, 1, LCID_EN_US, &dispids);
        if (hr < 0) return error.GetIDsOfNamesFailed;
        return dispids[0];
    }

    fn invokeMethod(self: *IDispatch, dispid: i32, args: []VARIANT) !void {
        var params: DISPPARAMS = .{
            .rgvarg = args.ptr,
            .rgdispidNamedArgs = null,
            .cArgs = @intCast(args.len),
            .cNamedArgs = 0,
        };
        // SpVoice rejects DISPATCH_METHOD on its own.
        const hr = self.vtable.Invoke(self, dispid, &IID_NULL, LCID_EN_US, DISPATCH_METHOD | DISPATCH_PROPERTYGET, &params, null, null, null);
        if (hr < 0) return error.InvokeFailed;
    }

    fn invokePropertyPut(self: *IDispatch, dispid: i32, value: i32) !void {
        var args = [_]VARIANT{VARIANT.fromI32(value)};
        var named_args = [_]i32{DISPID_PROPERTYPUT};
        var params: DISPPARAMS = .{
            .rgvarg = &args,
            .rgdispidNamedArgs = &named_args,
            .cArgs = 1,
            .cNamedArgs = 1,
        };
        const hr = self.vtable.Invoke(self, dispid, &IID_NULL, LCID_EN_US, DISPATCH_PROPERTYPUT, &params, null, null, null);
        if (hr < 0) return error.InvokeFailed;
    }
};

/// Worker thread only, every method: COM objects belong to the STA thread that created them.
pub const Voice = struct {
    dispatch: *IDispatch,
    speak_dispid: i32,
    rate_dispid: i32,
    volume_dispid: i32,

    pub fn init() !Voice {
        const hr_init = win32.CoInitializeEx(null, win32.COINIT_APARTMENTTHREADED | win32.COINIT_DISABLE_OLE1DDE);
        if (hr_init < 0 and hr_init != win32.S_FALSE) {
            return error.ComInitFailed;
        }
        errdefer win32.CoUninitialize();

        var clsid: win32.GUID = undefined;
        const progid = std.unicode.utf8ToUtf16LeStringLiteral("SAPI.SpVoice");
        if (win32.CLSIDFromProgID(progid, &clsid) < 0) {
            return error.ResolveSapiFailed;
        }

        var dispatch_pointer: ?*anyopaque = null;
        const create_hr = win32.CoCreateInstance(&clsid, null, win32.CLSCTX_INPROC_SERVER, &IID_IDISPATCH, &dispatch_pointer);
        if (create_hr < 0) return error.CreateSpVoiceFailed;

        const dispatch: *IDispatch = @ptrCast(@alignCast(dispatch_pointer orelse return error.CreateSpVoiceFailed));
        errdefer dispatch.release();

        const speak_dispid = try dispatch.dispatchId(std.unicode.utf8ToUtf16LeStringLiteral("Speak"));
        const rate_dispid = try dispatch.dispatchId(std.unicode.utf8ToUtf16LeStringLiteral("Rate"));
        const volume_dispid = try dispatch.dispatchId(std.unicode.utf8ToUtf16LeStringLiteral("Volume"));

        return .{
            .dispatch = dispatch,
            .speak_dispid = speak_dispid,
            .rate_dispid = rate_dispid,
            .volume_dispid = volume_dispid,
        };
    }

    pub fn setVolume(self: *Voice, volume_percent: u8) void {
        self.dispatch.invokePropertyPut(self.volume_dispid, @intCast(volume_percent)) catch |err| {
            slog.warn("Failed to set TTS volume: {}", .{err});
        };
    }

    pub fn setRate(self: *Voice, rate: i8) void {
        self.dispatch.invokePropertyPut(self.rate_dispid, @intCast(rate)) catch |err| {
            slog.warn("Failed to set TTS rate: {}", .{err});
        };
    }

    /// Blocks until spoken, as SpVoice's Invoke rejects the Flags that would make it asynchronous.
    pub fn speak(self: *const Voice, io: std.Io, allocator: std.mem.Allocator, text: []const u8) void {
        _ = io;
        const wide_text = std.unicode.utf8ToUtf16LeAllocZ(allocator, text) catch |err| {
            slog.warn("Failed to convert TTS text to UTF-16: {}", .{err});
            return;
        };
        defer allocator.free(wide_text);

        const bstr = SysAllocString(wide_text) orelse {
            slog.warn("Failed to allocate a BSTR for TTS text", .{});
            return;
        };
        defer SysFreeString(bstr);

        var args = [_]VARIANT{VARIANT.fromBstr(bstr)};
        self.dispatch.invokeMethod(self.speak_dispid, &args) catch |err| {
            slog.warn("Failed to speak TTS alert: {}", .{err});
        };
    }

    pub fn deinit(self: *Voice) void {
        self.dispatch.release();
        win32.CoUninitialize();
    }
};
