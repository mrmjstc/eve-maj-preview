//! Win32 declarations and thin helpers over them; helpers report failure through their return value and leave logging to callers.
const std = @import("std");

pub const BOOL = c_int;
pub const BYTE = u8;
pub const WORD = u16;
pub const DWORD = u32;
pub const UINT = c_uint;
pub const INT = c_int;
pub const LONG = c_long;
pub const LPARAM = isize;
pub const WPARAM = usize;
pub const LRESULT = isize;
pub const HANDLE = *anyopaque;
pub const HWND = *opaque {};
pub const HDC = *opaque {};
pub const HINSTANCE = *opaque {};
pub const HICON = *opaque {};
pub const HCURSOR = HICON;
pub const HBRUSH = *opaque {};
pub const HMENU = *opaque {};
pub const HFONT = *opaque {};
pub const HBITMAP = *opaque {};
pub const HTHUMBNAIL = *opaque {};
pub const HMODULE = HINSTANCE;
pub const HKEY = *opaque {};
pub const LPVOID = ?*anyopaque;
pub const LPCSTR = [*:0]const u8;
pub const LPSTR = [*:0]u8;

pub const WS_POPUP = 0x80000000;
/// A title bar with close, minimize and maximize, and a sizing border.
pub const WS_OVERLAPPEDWINDOW = 0x00CF0000;

pub const WS_EX_TOPMOST = 0x00000008;
pub const WS_EX_TRANSPARENT = 0x00000020;
pub const WS_EX_TOOLWINDOW = 0x00000080;
pub const WS_EX_LAYERED = 0x00080000;
pub const WS_EX_NOACTIVATE = 0x08000000;

pub const WM_DESTROY = 0x0002;
pub const WM_MOVING = 0x0216;
pub const WM_ACTIVATE = 0x0006;
/// WM_ACTIVATE's low word when the window is losing activation.
pub const WA_INACTIVE = 0;
pub const WM_KILLFOCUS = 0x0008;
pub const WM_SIZE = 0x0005;
/// WM_SIZE's wParam when the window was minimized, and its size means nothing.
pub const SIZE_MINIMIZED = 1;
pub const WM_PAINT = 0x000F;
pub const WM_GETMINMAXINFO = 0x0024;
pub const WM_CLOSE = 0x0010;
/// wParam is FALSE when the shutdown or logoff was cancelled.
pub const WM_ENDSESSION = 0x0016;
pub const WM_ERASEBKGND = 0x0014;
pub const WM_NCHITTEST = 0x0084;
/// lParam is an NCCALCSIZE_PARAMS when wParam is TRUE.
pub const WM_NCCALCSIZE = 0x0083;
pub const WM_NCLBUTTONDOWN = 0x00A1;
/// wParam is the WM_NCHITTEST result under the cursor; sent without CS_DBLCLKS.
pub const WM_NCLBUTTONDBLCLK = 0x00A3;
pub const WM_TIMER = 0x0113;
pub const WM_KEYDOWN = 0x0100;
pub const WM_KEYUP = 0x0101;
pub const WM_CHAR = 0x0102;
pub const WM_SYSKEYDOWN = 0x0104;
pub const WM_SYSKEYUP = 0x0105;
pub const KEY_EXTENDED_BIT: LPARAM = 1 << 24;
pub const WM_LBUTTONDOWN = 0x0201;
pub const WM_LBUTTONUP = 0x0202;
pub const WM_LBUTTONDBLCLK = 0x0203;
pub const WM_MOUSEMOVE = 0x0200;
pub const WM_RBUTTONDOWN = 0x0204;
pub const WM_RBUTTONUP = 0x0205;
pub const WM_MBUTTONDOWN = 0x0207;
pub const WM_MBUTTONUP = 0x0208;
pub const WM_MOUSEWHEEL = 0x020A;
pub const WM_XBUTTONDOWN = 0x020B;
pub const WM_XBUTTONUP = 0x020C;
pub const WM_CAPTURECHANGED = 0x0215;
pub const WM_MOUSELEAVE = 0x02A3;
pub const WM_NCMOUSELEAVE = 0x02A2;
pub const WM_NCMOUSEMOVE = 0x00A0;
pub const WM_NCXBUTTONDBLCLK = 0x00AD;
pub const WM_KEYLAST = 0x0109;
pub const WM_MOUSELAST = 0x020E;
pub const WM_MOUSEHOVER = 0x02A1;
pub const WM_SETCURSOR = 0x0020;
/// WM_NCHITTEST results; WM_SETCURSOR carries one in its lParam's low word.
pub const HTCLIENT: LRESULT = 1;
pub const HTCAPTION: LRESULT = 2;
/// Windows 11 opens Snap Layouts over it.
pub const HTMAXBUTTON: LRESULT = 9;
pub const HTTOP: LRESULT = 12;
pub const HTTOPLEFT: LRESULT = 13;
pub const HTTOPRIGHT: LRESULT = 14;
pub const WM_ENTERSIZEMOVE = 0x0231;
pub const WM_EXITSIZEMOVE = 0x0232;
pub const WM_SYSCOMMAND = 0x0112;
/// WM_SYSCOMMAND's move, in wParam's top bits; the low four carry how it was asked for.
pub const SC_MOVE = 0xF010;
pub const SC_MINIMIZE = 0xF020;
pub const SC_MAXIMIZE = 0xF030;
pub const SC_CLOSE = 0xF060;
pub const SC_RESTORE = 0xF120;
pub const WM_SETICON = 0x0080;
pub const ICON_SMALL = 0;
pub const ICON_BIG = 1;
pub const WM_HOTKEY = 0x0312;
pub const WM_DPICHANGED = 0x02E0;
pub const WM_COPYDATA = 0x004A;
pub const WM_USER = 0x0400;
pub const WM_APP = 0x8000;
/// The end of WM_APP's private range; RegisterWindowMessage's IDs start after it.
pub const WM_APP_LAST = 0xBFFF;
pub const WM_QUIT = 0x0012;
pub const WM_COMMAND = 0x0111;

pub const SPI_GETWORKAREA = 0x0030;
pub const SPI_GETANIMATION = 0x0048;
pub const SPI_SETANIMATION = 0x0049;

pub const SW_HIDE = 0;
pub const SW_SHOWNOACTIVATE = 4;
pub const SW_SHOW = 5;
pub const SW_SHOWNA = 8;
pub const SW_SHOWMINIMIZED = 2;
pub const SW_SHOWMAXIMIZED = 3;
pub const SW_RESTORE = 9;
pub const SW_FORCEMINIMIZE = 11;
pub const TRUE = 1;
pub const FALSE = 0;
pub const DWM_TNP_VISIBLE = 0x8;
pub const DWM_TNP_RECTDESTINATION = 0x1;
pub const DWM_TNP_SOURCECLIENTAREAONLY = 0x10;

pub const INVALID_HANDLE_VALUE: HANDLE = @ptrFromInt(@as(usize, @bitCast(@as(isize, -1))));
pub const FILE_NOTIFY_CHANGE_FILE_NAME = 0x00000001;
pub const WAIT_OBJECT_0 = 0x00000000;
pub const WAIT_ABANDONED = 0x00000080;
pub const WAIT_TIMEOUT = 0x00000102;
pub const WAIT_FAILED = 0xFFFFFFFF;

pub const HWND_TOPMOST: HWND = @ptrFromInt(@as(usize, @bitCast(@as(isize, -1))));
pub const HWND_NOTOPMOST: HWND = @ptrFromInt(@as(usize, @bitCast(@as(isize, -2))));
pub const SWP_NOSIZE = 0x0001;
pub const SWP_NOMOVE = 0x0002;
pub const SWP_NOZORDER = 0x0004;
pub const SWP_NOACTIVATE = 0x0010;
pub const SWP_SHOWWINDOW = 0x0040;
pub const SWP_ASYNCWINDOWPOS = 0x4000;

pub const GWLP_USERDATA = -21;
pub const GWLP_WNDPROC = -4;
pub const GWL_EXSTYLE = -20;

pub const IDC_ARROW: LPCSTR = @ptrFromInt(32512);
pub const IDC_CROSS: LPCSTR = @ptrFromInt(32515);
pub const IDC_IBEAM: LPCSTR = @ptrFromInt(32513);
pub const IDC_SIZENESW: LPCSTR = @ptrFromInt(32643);
pub const IDC_SIZENWSE: LPCSTR = @ptrFromInt(32642);
pub const IDC_SIZEWE: LPCSTR = @ptrFromInt(32644);
pub const IDC_SIZENS: LPCSTR = @ptrFromInt(32645);
pub const IDC_SIZEALL: LPCSTR = @ptrFromInt(32646);
pub const IDC_HAND: LPCSTR = @ptrFromInt(32649);
pub const IDC_HELP: LPCSTR = @ptrFromInt(32651);

pub const ERROR_ALREADY_EXISTS = 183;

pub const INFINITE = 0xFFFFFFFF;

pub const HKEY_CURRENT_USER: HKEY = @ptrFromInt(0x80000001);
pub const KEY_WRITE: DWORD = 0x20006;
pub const REG_SZ: DWORD = 1;
pub const RRF_RT_REG_SZ: DWORD = 0x00000002;
pub const REG_OPTION_NON_VOLATILE: DWORD = 0;
pub const ERROR_SUCCESS: LONG = 0;
pub const ERROR_FILE_NOT_FOUND: LONG = 2;

pub const POINT = extern struct {
    x: LONG,
    y: LONG,
};

pub const TME_LEAVE = 0x00000002;
/// With TME_LEAVE, for WM_NCMOUSELEAVE instead.
pub const TME_NONCLIENT = 0x00000010;
pub const TRACKMOUSEEVENT = extern struct {
    cbSize: DWORD,
    dwFlags: DWORD,
    hwndTrack: HWND,
    dwHoverTime: DWORD,
};
pub const WPF_RESTORETOMAXIMIZED = 0x0002;
pub const WINDOWPLACEMENT = extern struct {
    length: UINT,
    flags: UINT,
    showCmd: UINT,
    ptMinPosition: POINT,
    ptMaxPosition: POINT,
    rcNormalPosition: RECT,
};

pub const ANIMATIONINFO = extern struct {
    cbSize: UINT,
    iMinAnimate: INT,
};

pub const MSLLHOOKSTRUCT = extern struct {
    pt: POINT,
    mouseData: DWORD,
    flags: DWORD,
    time: DWORD,
    dwExtraInfo: usize,
};

pub const KBDLLHOOKSTRUCT = extern struct {
    vkCode: DWORD,
    scanCode: DWORD,
    flags: DWORD,
    time: DWORD,
    dwExtraInfo: usize,
};
pub const LLKHF_EXTENDED: DWORD = 0x01;
/// nCode value meaning a WH_KEYBOARD_LL/WH_MOUSE_LL hook must process the event.
pub const HC_ACTION: c_int = 0;
pub const RECT = extern struct {
    left: LONG,
    top: LONG,
    right: LONG,
    bottom: LONG,
};

pub fn rectWidth(rect: RECT) LONG {
    return rect.right - rect.left;
}

pub fn rectHeight(rect: RECT) LONG {
    return rect.bottom - rect.top;
}

/// The rectangle every monitor fits in, in physical pixels.
pub fn virtualScreenRect() RECT {
    const left = GetSystemMetrics(SM_XVIRTUALSCREEN);
    const top = GetSystemMetrics(SM_YVIRTUALSCREEN);
    return .{ .left = left, .top = top, .right = left + GetSystemMetrics(SM_CXVIRTUALSCREEN), .bottom = top + GetSystemMetrics(SM_CYVIRTUALSCREEN) };
}

pub fn rectCenter(rect: RECT) POINT {
    return .{ .x = rect.left + @divTrunc(rectWidth(rect), 2), .y = rect.top + @divTrunc(rectHeight(rect), 2) };
}

/// Half-open like GDI: the left/top edges are inside, right/bottom aren't.
pub fn rectContains(rect: RECT, point: POINT) bool {
    return point.x >= rect.left and point.x < rect.right and point.y >= rect.top and point.y < rect.bottom;
}

pub fn clampRect(rect: RECT, bounds: RECT) RECT {
    return .{
        .left = std.math.clamp(rect.left, bounds.left, bounds.right),
        .top = std.math.clamp(rect.top, bounds.top, bounds.bottom),
        .right = std.math.clamp(rect.right, bounds.left, bounds.right),
        .bottom = std.math.clamp(rect.bottom, bounds.top, bounds.bottom),
    };
}

/// The logical DPI Windows scales everything else from.
pub const USER_DEFAULT_SCREEN_DPI: u32 = 96;

pub fn dpiToScale(dpi: u32) f32 {
    return @as(f32, @floatFromInt(dpi)) / @as(f32, @floatFromInt(USER_DEFAULT_SCREEN_DPI));
}

/// From logical (96-DPI) pixels, rounded to nearest.
pub fn scalePixels(value: i32, scale: f32) i32 {
    if (scale == 1.0) return value;
    return @intFromFloat(@round(@as(f32, @floatFromInt(value)) * scale));
}

pub const MSG = extern struct {
    hwnd: ?HWND,
    message: UINT,
    wParam: WPARAM,
    lParam: LPARAM,
    time: DWORD,
    pt: POINT,
};

pub const COPYDATASTRUCT = extern struct {
    dwData: usize,
    cbData: DWORD,
    lpData: ?*const anyopaque,
};

pub const PAINTSTRUCT = extern struct {
    hdc: HDC,
    fErase: BOOL,
    rcPaint: RECT,
    fRestore: BOOL,
    fIncUpdate: BOOL,
    rgbReserved: [32]BYTE,
};

/// WM_GETMINMAXINFO's lParam.
pub const MINMAXINFO = extern struct {
    ptReserved: POINT,
    ptMaxSize: POINT,
    ptMaxPosition: POINT,
    ptMinTrackSize: POINT,
    ptMaxTrackSize: POINT,
};

/// WM_NCCALCSIZE's lParam; rgrc[0] is the window's new rect in, and its client area out.
pub const NCCALCSIZE_PARAMS = extern struct {
    rgrc: [3]RECT,
    lppos: ?*anyopaque,
};

pub const WNDPROC = *const fn (HWND, UINT, WPARAM, LPARAM) callconv(.c) LRESULT;

pub const WNDCLASSEXA = extern struct {
    cbSize: UINT,
    style: UINT,
    lpfnWndProc: WNDPROC,
    cbClsExtra: c_int,
    cbWndExtra: c_int,
    hInstance: HINSTANCE,
    hIcon: ?HICON,
    hCursor: ?HCURSOR,
    hbrBackground: ?HBRUSH,
    lpszMenuName: ?LPCSTR,
    lpszClassName: LPCSTR,
    hIconSm: ?HICON,
};

pub const DWM_THUMBNAIL_PROPERTIES = extern struct {
    dwFlags: DWORD,
    rcDestination: RECT,
    rcSource: RECT,
    opacity: BYTE,
    fVisible: BOOL,
    fSourceClientAreaOnly: BOOL,
};

pub const WNDENUMPROC = *const fn (HWND, LPARAM) callconv(.c) BOOL;

pub extern "user32" fn GetMessageA(lpMsg: *MSG, hWnd: ?HWND, wMsgFilterMin: UINT, wMsgFilterMax: UINT) callconv(.c) BOOL;
pub extern "user32" fn TranslateMessage(lpMsg: *const MSG) callconv(.c) BOOL;
pub extern "user32" fn DispatchMessageA(lpMsg: *const MSG) callconv(.c) LRESULT;
pub extern "user32" fn PostQuitMessage(nExitCode: c_int) callconv(.c) void;
pub extern "user32" fn PeekMessageA(lpMsg: *MSG, hWnd: ?HWND, wMsgFilterMin: UINT, wMsgFilterMax: UINT, wRemoveMsg: UINT) callconv(.c) BOOL;
pub extern "user32" fn PostThreadMessageA(idThread: DWORD, Msg: UINT, wParam: WPARAM, lParam: LPARAM) callconv(.c) BOOL;
pub const PM_NOREMOVE: UINT = 0x0000;
pub const PM_REMOVE: UINT = 0x0001;
pub extern "user32" fn PostMessageA(hWnd: HWND, Msg: UINT, wParam: WPARAM, lParam: LPARAM) callconv(.c) BOOL;
pub extern "user32" fn DefWindowProcA(hWnd: HWND, Msg: UINT, wParam: WPARAM, lParam: LPARAM) callconv(.c) LRESULT;
pub extern "user32" fn RegisterClassExA(lpWndClass: *const WNDCLASSEXA) callconv(.c) WORD;
pub extern "user32" fn CreateWindowExA(
    dwExStyle: DWORD,
    lpClassName: LPCSTR,
    lpWindowName: LPCSTR,
    dwStyle: DWORD,
    X: c_int,
    Y: c_int,
    nWidth: c_int,
    nHeight: c_int,
    hWndParent: ?HWND,
    hMenu: ?HMENU,
    hInstance: HINSTANCE,
    lpParam: LPVOID,
) callconv(.c) ?HWND;
pub extern "user32" fn ShowWindow(hWnd: HWND, nCmdShow: c_int) callconv(.c) BOOL;
pub extern "user32" fn ShowWindowAsync(hWnd: HWND, nCmdShow: c_int) callconv(.c) BOOL;
pub extern "user32" fn UpdateWindow(hWnd: HWND) callconv(.c) BOOL;
pub extern "user32" fn SystemParametersInfoA(uiAction: UINT, uiParam: UINT, pvParam: ?*anyopaque, fWinIni: UINT) callconv(.c) BOOL;
pub extern "user32" fn DestroyWindow(hWnd: HWND) callconv(.c) BOOL;
pub extern "user32" fn SetForegroundWindow(hWnd: HWND) callconv(.c) BOOL;
pub extern "user32" fn GetForegroundWindow() callconv(.c) ?HWND;
pub extern "user32" fn FindWindowA(lpClassName: ?[*:0]const u8, lpWindowName: ?[*:0]const u8) callconv(.c) ?HWND;
pub extern "user32" fn SendMessageA(hWnd: HWND, Msg: UINT, wParam: WPARAM, lParam: LPARAM) callconv(.c) LRESULT;
pub const SMTO_BLOCK: UINT = 0x0001;
pub const SMTO_ABORTIFHUNG: UINT = 0x0002;
/// 0 on failure or timeout, with GetLastError saying which.
pub extern "user32" fn SendMessageTimeoutA(hWnd: HWND, Msg: UINT, wParam: WPARAM, lParam: LPARAM, fuFlags: UINT, uTimeout: UINT, lpdwResult: ?*usize) callconv(.c) LRESULT;
pub extern "user32" fn RegisterWindowMessageA(lpString: LPCSTR) callconv(.c) UINT;
pub const MSGFLT_ALLOW = 1;
pub extern "user32" fn ChangeWindowMessageFilterEx(hwnd: HWND, message: UINT, action: DWORD, pChangeFilterStruct: ?*anyopaque) callconv(.c) BOOL;
pub const MB_OK = 0x00000000;
pub const MB_ICONERROR = 0x00000010;
pub extern "user32" fn MessageBoxA(hWnd: ?HWND, lpText: [*:0]const u8, lpCaption: [*:0]const u8, uType: UINT) callconv(.c) c_int;

pub extern "kernel32" fn CreateMutexW(lpMutexAttributes: ?*anyopaque, bInitialOwner: BOOL, lpName: [*:0]const u16) callconv(.c) ?HANDLE;
pub extern "kernel32" fn GetLastError() callconv(.c) DWORD;
pub extern "kernel32" fn SetLastError(dwErrCode: DWORD) callconv(.c) void;

pub const EXCEPTION_MAXIMUM_PARAMETERS = 15;
pub const EXCEPTION_RECORD = extern struct {
    ExceptionCode: DWORD,
    ExceptionFlags: DWORD,
    ExceptionRecord: ?*EXCEPTION_RECORD,
    ExceptionAddress: ?*anyopaque,
    NumberParameters: DWORD,
    ExceptionInformation: [EXCEPTION_MAXIMUM_PARAMETERS]usize,
};
pub const CONTEXT = std.os.windows.CONTEXT;
pub const EXCEPTION_POINTERS = extern struct {
    ExceptionRecord: ?*EXCEPTION_RECORD,
    ContextRecord: ?*CONTEXT,
};
pub const EXCEPTION_CONTINUE_SEARCH: LONG = 0;
pub const TopLevelExceptionFilter = *const fn (*EXCEPTION_POINTERS) callconv(.c) LONG;
pub extern "kernel32" fn SetUnhandledExceptionFilter(lpTopLevelExceptionFilter: ?TopLevelExceptionFilter) callconv(.c) ?TopLevelExceptionFilter;

pub const ULONG = u32;
// Sees first-chance exceptions before Zig's handler rethrows them as a breakpoint, so only it can log the real fault address.
pub extern "kernel32" fn AddVectoredExceptionHandler(First: ULONG, Handler: ?TopLevelExceptionFilter) callconv(.c) ?*anyopaque;

pub const EXCEPTION_DATATYPE_MISALIGNMENT: DWORD = 0x80000002;
pub const EXCEPTION_ACCESS_VIOLATION: DWORD = 0xc0000005;
pub const EXCEPTION_ILLEGAL_INSTRUCTION: DWORD = 0xc000001d;
pub const EXCEPTION_STACK_OVERFLOW: DWORD = 0xc00000fd;

pub extern "kernel32" fn GetCurrentProcess() callconv(.c) HANDLE;
pub extern "kernel32" fn GetCurrentProcessId() callconv(.c) DWORD;
pub extern "kernel32" fn CreateFileW(
    lpFileName: [*:0]const u16,
    dwDesiredAccess: DWORD,
    dwShareMode: DWORD,
    lpSecurityAttributes: ?*anyopaque,
    dwCreationDisposition: DWORD,
    dwFlagsAndAttributes: DWORD,
    hTemplateFile: ?HANDLE,
) callconv(.c) HANDLE;
pub const GENERIC_WRITE: DWORD = 0x40000000;
pub const FILE_SHARE_READ: DWORD = 0x00000001;
pub const CREATE_ALWAYS: DWORD = 2;
pub const FILE_ATTRIBUTE_NORMAL: DWORD = 0x80;

/// dbghelp.h packs its structs to 4 bytes, so ExceptionPointers sits at offset 4, not its natural 8.
pub const MINIDUMP_EXCEPTION_INFORMATION = extern struct {
    ThreadId: DWORD,
    ExceptionPointers: ?*EXCEPTION_POINTERS align(4),
    ClientPointers: BOOL,
};

comptime {
    std.debug.assert(@offsetOf(MINIDUMP_EXCEPTION_INFORMATION, "ExceptionPointers") == 4);
    std.debug.assert(@sizeOf(MINIDUMP_EXCEPTION_INFORMATION) == 16);
}
/// Stack traces for every thread, without memory contents.
pub const MiniDumpNormal: DWORD = 0x00000000;
pub extern "dbghelp" fn MiniDumpWriteDump(
    hProcess: HANDLE,
    ProcessId: DWORD,
    hFile: HANDLE,
    DumpType: DWORD,
    ExceptionParam: ?*MINIDUMP_EXCEPTION_INFORMATION,
    UserStreamParam: ?*anyopaque,
    CallbackParam: ?*anyopaque,
) callconv(.c) BOOL;

pub extern "kernel32" fn SetCurrentDirectoryA(lpPathName: LPCSTR) callconv(.c) BOOL;
pub extern "advapi32" fn RegCreateKeyExA(
    hKey: HKEY,
    lpSubKey: LPCSTR,
    Reserved: DWORD,
    lpClass: ?LPCSTR,
    dwOptions: DWORD,
    samDesired: DWORD,
    lpSecurityAttributes: ?*anyopaque,
    phkResult: *HKEY,
    lpdwDisposition: ?*DWORD,
) callconv(.c) LONG;
pub extern "advapi32" fn RegSetValueExA(
    hKey: HKEY,
    lpValueName: ?LPCSTR,
    Reserved: DWORD,
    dwType: DWORD,
    lpData: [*]const u8,
    cbData: DWORD,
) callconv(.c) LONG;
pub extern "advapi32" fn RegOpenKeyExA(
    hKey: HKEY,
    lpSubKey: LPCSTR,
    ulOptions: DWORD,
    samDesired: DWORD,
    phkResult: *HKEY,
) callconv(.c) LONG;
pub extern "advapi32" fn RegGetValueA(
    hkey: HKEY,
    lpSubKey: ?LPCSTR,
    lpValue: ?LPCSTR,
    dwFlags: DWORD,
    pdwType: ?*DWORD,
    pvData: ?*anyopaque,
    pcbData: ?*DWORD,
) callconv(.c) LONG;
pub extern "advapi32" fn RegCloseKey(hKey: HKEY) callconv(.c) LONG;
pub extern "advapi32" fn RegDeleteValueA(hKey: HKEY, lpValueName: ?LPCSTR) callconv(.c) LONG;
pub extern "user32" fn BringWindowToTop(hWnd: HWND) callconv(.c) BOOL;
pub extern "user32" fn SetFocus(hWnd: HWND) callconv(.c) ?HWND;
pub extern "user32" fn GetWindowPlacement(hWnd: HWND, lpwndpl: *WINDOWPLACEMENT) callconv(.c) BOOL;
pub extern "user32" fn AttachThreadInput(idAttach: DWORD, idAttachTo: DWORD, fAttach: BOOL) callconv(.c) BOOL;
pub extern "user32" fn GetCurrentThreadId() callconv(.c) DWORD;
pub extern "kernel32" fn GetCurrentThread() callconv(.c) HANDLE;
pub extern "kernel32" fn SetThreadPriority(hThread: HANDLE, nPriority: c_int) callconv(.c) BOOL;
pub const THREAD_PRIORITY_TIME_CRITICAL: c_int = 15;
pub extern "user32" fn IsWindow(hWnd: HWND) callconv(.c) BOOL;
pub extern "user32" fn IsIconic(hWnd: HWND) callconv(.c) BOOL;
pub extern "user32" fn IsZoomed(hWnd: HWND) callconv(.c) BOOL;
pub extern "user32" fn GetWindowTextA(hWnd: HWND, lpString: LPSTR, nMaxCount: c_int) callconv(.c) c_int;
pub extern "user32" fn GetWindowTextW(hWnd: HWND, lpString: [*:0]u16, nMaxCount: c_int) callconv(.c) c_int;
pub extern "user32" fn SetWindowTextA(hWnd: HWND, lpString: LPCSTR) callconv(.c) BOOL;
pub extern "user32" fn GetWindowThreadProcessId(hWnd: HWND, lpdwProcessId: ?*DWORD) callconv(.c) DWORD;
pub extern "user32" fn IsWindowVisible(hWnd: HWND) callconv(.c) BOOL;
pub extern "user32" fn GetClassNameA(hWnd: HWND, lpClassName: LPSTR, nMaxCount: c_int) callconv(.c) c_int;
pub extern "user32" fn EnumWindows(lpEnumFunc: WNDENUMPROC, lParam: LPARAM) callconv(.c) BOOL;
pub extern "user32" fn GetTopWindow(hWnd: ?HWND) callconv(.c) ?HWND;
pub extern "user32" fn GetWindow(hWnd: HWND, uCmd: UINT) callconv(.c) ?HWND;
pub const GW_HWNDNEXT = 2;
pub extern "user32" fn EnumThreadWindows(dwThreadId: DWORD, lpfn: WNDENUMPROC, lParam: LPARAM) callconv(.c) BOOL;
pub extern "user32" fn GetClientRect(hWnd: HWND, lpRect: *RECT) callconv(.c) BOOL;
pub extern "user32" fn GetWindowRect(hWnd: HWND, lpRect: *RECT) callconv(.c) BOOL;
pub extern "user32" fn AdjustWindowRectExForDpi(lpRect: *RECT, dwStyle: DWORD, bMenu: BOOL, dwExStyle: DWORD, dpi: UINT) callconv(.c) BOOL;
pub extern "user32" fn BeginPaint(hWnd: HWND, lpPaint: *PAINTSTRUCT) callconv(.c) ?HDC;
pub extern "user32" fn EndPaint(hWnd: HWND, lpPaint: *const PAINTSTRUCT) callconv(.c) BOOL;
pub extern "user32" fn InvalidateRect(hWnd: HWND, lpRect: ?*const RECT, bErase: BOOL) callconv(.c) BOOL;
pub extern "user32" fn GetDC(hWnd: ?HWND) callconv(.c) ?HDC;
pub extern "user32" fn ReleaseDC(hWnd: ?HWND, hDC: HDC) callconv(.c) c_int;
pub extern "user32" fn LoadCursorA(hInstance: ?HINSTANCE, lpCursorName: LPCSTR) callconv(.c) ?HCURSOR;
pub extern "user32" fn SetCursor(hCursor: ?HCURSOR) callconv(.c) ?HCURSOR;
pub extern "user32" fn SetLayeredWindowAttributes(hwnd: HWND, crKey: DWORD, bAlpha: BYTE, dwFlags: DWORD) callconv(.c) BOOL;
pub extern "user32" fn UpdateLayeredWindow(
    hWnd: HWND,
    hdcDst: ?HDC,
    pptDst: ?*POINT,
    psize: ?*SIZE,
    hdcSrc: ?HDC,
    pptSrc: ?*POINT,
    crKey: DWORD,
    pblend: ?*const BLENDFUNCTION,
    dwFlags: DWORD,
) callconv(.c) BOOL;
pub extern "user32" fn SetWindowPos(
    hWnd: HWND,
    hWndInsertAfter: HWND,
    X: c_int,
    Y: c_int,
    cx: c_int,
    cy: c_int,
    uFlags: UINT,
) callconv(.c) BOOL;

// EndDeferWindowPos applies the batch atomically, so DWM never composites a half-reordered frame.
pub const HDWP = *opaque {};
pub extern "user32" fn BeginDeferWindowPos(nNumWindows: c_int) callconv(.c) ?HDWP;
pub extern "user32" fn DeferWindowPos(
    hWinPosInfo: HDWP,
    hWnd: HWND,
    hWndInsertAfter: HWND,
    x: c_int,
    y: c_int,
    cx: c_int,
    cy: c_int,
    uFlags: UINT,
) callconv(.c) ?HDWP;
pub extern "user32" fn EndDeferWindowPos(hWinPosInfo: HDWP) callconv(.c) BOOL;
pub extern "user32" fn SetWinEventHook(
    eventMin: DWORD,
    eventMax: DWORD,
    hmodWinEventProc: ?HMODULE,
    pfnWinEventProc: WINEVENTPROC,
    idProcess: DWORD,
    idThread: DWORD,
    dwFlags: DWORD,
) callconv(.c) ?HWINEVENTHOOK;
pub extern "user32" fn UnhookWinEvent(hWinEventHook: HWINEVENTHOOK) callconv(.c) BOOL;

/// Out-of-context hook for a single event across all processes and threads.
pub fn setWinEventHook(event: DWORD, proc: WINEVENTPROC) ?HWINEVENTHOOK {
    return setWinEventHookForProcess(event, proc, 0);
}

/// Out-of-context hook for a single event from one process only; 0 means every process.
pub fn setWinEventHookForProcess(event: DWORD, proc: WINEVENTPROC, process_id: DWORD) ?HWINEVENTHOOK {
    return setWinEventRangeHookForProcess(event, event, proc, process_id);
}

/// Out-of-context hook for the events `first` through `last` from one process only.
pub fn setWinEventRangeHookForProcess(first: DWORD, last: DWORD, proc: WINEVENTPROC, process_id: DWORD) ?HWINEVENTHOOK {
    return SetWinEventHook(first, last, null, proc, process_id, 0, WINEVENT_OUTOFCONTEXT);
}

pub extern "user32" fn SetWindowLongPtrA(hWnd: HWND, nIndex: c_int, dwNewLong: isize) callconv(.c) isize;
pub extern "user32" fn GetWindowLongPtrA(hWnd: HWND, nIndex: c_int) callconv(.c) isize;
/// For subclassing a Unicode window, which the A versions would hand converted messages.
pub extern "user32" fn SetWindowLongPtrW(hWnd: HWND, nIndex: c_int, dwNewLong: isize) callconv(.c) isize;
pub extern "user32" fn CallWindowProcW(lpPrevWndFunc: isize, hWnd: HWND, Msg: UINT, wParam: WPARAM, lParam: LPARAM) callconv(.c) LRESULT;
pub extern "user32" fn SetPropA(hWnd: HWND, lpString: LPCSTR, hData: HANDLE) callconv(.c) BOOL;
pub extern "user32" fn GetPropA(hWnd: HWND, lpString: LPCSTR) callconv(.c) ?HANDLE;
pub extern "user32" fn RemovePropA(hWnd: HWND, lpString: LPCSTR) callconv(.c) ?HANDLE;
pub extern "user32" fn SetTimer(hWnd: ?HWND, nIDEvent: usize, uElapse: UINT, lpTimerFunc: ?*const anyopaque) callconv(.c) usize;
pub extern "user32" fn KillTimer(hWnd: ?HWND, uIDEvent: usize) callconv(.c) BOOL;
pub extern "user32" fn SetCapture(hWnd: HWND) callconv(.c) ?HWND;
pub extern "user32" fn ReleaseCapture() callconv(.c) BOOL;
pub extern "user32" fn ScreenToClient(hWnd: HWND, lpPoint: *POINT) callconv(.c) BOOL;
pub extern "user32" fn TrackMouseEvent(lpEventTrack: *TRACKMOUSEEVENT) callconv(.c) BOOL;
pub extern "user32" fn GetParent(hWnd: HWND) callconv(.c) ?HWND;
pub extern "user32" fn GetSystemMetrics(nIndex: c_int) callconv(.c) c_int;
pub extern "user32" fn GetSystemMetricsForDpi(nIndex: c_int, dpi: UINT) callconv(.c) c_int;
pub extern "user32" fn GetAsyncKeyState(vKey: c_int) callconv(.c) c_short;
pub extern "user32" fn MapVirtualKeyW(uCode: UINT, uMapType: UINT) callconv(.c) UINT;
pub extern "user32" fn VkKeyScanW(ch: u16) callconv(.c) c_short;
pub const MAPVK_VK_TO_CHAR: UINT = 2;
pub extern "user32" fn keybd_event(bVk: BYTE, bScan: BYTE, dwFlags: DWORD, dwExtraInfo: usize) callconv(.c) void;
pub const KEYEVENTF_KEYUP: DWORD = 0x0002;

pub const LSFW_LOCK: UINT = 1;
pub const LSFW_UNLOCK: UINT = 2;
pub extern "user32" fn LockSetForegroundWindow(uLockCode: UINT) callconv(.c) BOOL;
/// Only for focus_grant.zig's foreground-lock workaround; real hotkeys go through the low-level hooks.
pub extern "user32" fn RegisterHotKey(hWnd: ?HWND, id: c_int, fsModifiers: UINT, vk: UINT) callconv(.c) BOOL;
pub extern "user32" fn UnregisterHotKey(hWnd: ?HWND, id: c_int) callconv(.c) BOOL;

pub const HHOOK = *opaque {};
pub const WH_KEYBOARD_LL: c_int = 13;
pub const WH_MOUSE_LL: c_int = 14;
pub const HOOKPROC = *const fn (c_int, WPARAM, LPARAM) callconv(.c) LRESULT;

/// A thread's window creation, see CBT_CREATEWND; used to place a window a library creates before it's shown.
pub const WH_CBT: c_int = 5;
pub const HCBT_CREATEWND: c_int = 3;

/// The window-name and class pointers are UTF-16 or ANSI depending on the creating call, so they're left opaque.
pub const CREATESTRUCT = extern struct {
    lpCreateParams: ?*anyopaque,
    hInstance: ?HINSTANCE,
    hMenu: ?HMENU,
    hwndParent: ?HWND,
    cy: c_int,
    cx: c_int,
    y: c_int,
    x: c_int,
    style: LONG,
    lpszName: ?*const anyopaque,
    lpszClass: ?*const anyopaque,
    dwExStyle: DWORD,
};

/// lParam of a WH_CBT hook's HCBT_CREATEWND; the window is created from `lpcs` once the hook returns.
pub const CBT_CREATEWND = extern struct {
    lpcs: *CREATESTRUCT,
    hwndInsertAfter: ?HWND,
};

pub extern "user32" fn SetWindowsHookExA(idHook: c_int, lpfn: HOOKPROC, hmod: ?HINSTANCE, dwThreadId: DWORD) callconv(.c) ?HHOOK;
pub extern "user32" fn UnhookWindowsHookEx(hhk: HHOOK) callconv(.c) BOOL;
pub extern "user32" fn CallNextHookEx(hhk: ?HHOOK, nCode: c_int, wParam: WPARAM, lParam: LPARAM) callconv(.c) LRESULT;

pub extern "kernel32" fn FindFirstChangeNotificationW(
    lpPathName: [*:0]const u16,
    bWatchSubtree: BOOL,
    dwNotifyFilter: DWORD,
) callconv(.c) HANDLE;
pub extern "kernel32" fn FindNextChangeNotification(hChangeHandle: HANDLE) callconv(.c) BOOL;
pub extern "kernel32" fn FindCloseChangeNotification(hChangeHandle: HANDLE) callconv(.c) BOOL;
pub extern "kernel32" fn WaitForSingleObject(hHandle: HANDLE, dwMilliseconds: DWORD) callconv(.c) DWORD;
pub extern "kernel32" fn CreateEventA(lpEventAttributes: ?*anyopaque, bManualReset: BOOL, bInitialState: BOOL, lpName: ?LPCSTR) callconv(.c) ?HANDLE;
pub extern "kernel32" fn SetEvent(hEvent: HANDLE) callconv(.c) BOOL;
pub extern "kernel32" fn ResetEvent(hEvent: HANDLE) callconv(.c) BOOL;

pub const MAX_PATH = 260;
pub const FILE_ATTRIBUTE_DIRECTORY = 0x00000010;

pub const WIN32_FIND_DATAW = extern struct {
    dwFileAttributes: DWORD,
    ftCreationTime: FILETIME,
    ftLastAccessTime: FILETIME,
    ftLastWriteTime: FILETIME,
    nFileSizeHigh: DWORD,
    nFileSizeLow: DWORD,
    dwReserved0: DWORD,
    dwReserved1: DWORD,
    cFileName: [MAX_PATH]u16,
    cAlternateFileName: [14]u16,
};

/// Filters by a name pattern such as "Local_*.txt".
pub extern "kernel32" fn FindFirstFileW(lpFileName: [*:0]const u16, lpFindFileData: *WIN32_FIND_DATAW) callconv(.c) HANDLE;
pub extern "kernel32" fn FindNextFileW(hFindFile: HANDLE, lpFindFileData: *WIN32_FIND_DATAW) callconv(.c) BOOL;
pub extern "kernel32" fn FindClose(hFindFile: HANDLE) callconv(.c) BOOL;

pub const FILE_ATTRIBUTE_READONLY = 0x00000001;
pub const INVALID_FILE_ATTRIBUTES: DWORD = 0xFFFFFFFF;
pub extern "kernel32" fn GetFileAttributesW(lpFileName: [*:0]const u16) callconv(.c) DWORD;
pub extern "kernel32" fn SetFileAttributesW(lpFileName: [*:0]const u16, dwFileAttributes: DWORD) callconv(.c) BOOL;

pub extern "user32" fn CreatePopupMenu() callconv(.c) ?HMENU;
pub extern "user32" fn AppendMenuW(
    hMenu: HMENU,
    uFlags: UINT,
    uIDNewItem: usize,
    lpNewItem: ?[*:0]const u16,
) callconv(.c) BOOL;
pub extern "user32" fn SetMenuDefaultItem(hMenu: HMENU, uItem: UINT, fByPos: UINT) callconv(.c) BOOL;
pub extern "user32" fn TrackPopupMenu(
    hMenu: HMENU,
    uFlags: UINT,
    x: c_int,
    y: c_int,
    nReserved: c_int,
    hWnd: HWND,
    prcRect: ?*const RECT,
) callconv(.c) BOOL;
pub extern "user32" fn DestroyMenu(hMenu: HMENU) callconv(.c) BOOL;
pub extern "user32" fn GetCursorPos(lpPoint: *POINT) callconv(.c) BOOL;
pub extern "user32" fn WindowFromPoint(point: POINT) callconv(.c) ?HWND;
pub extern "user32" fn LoadIconA(hInstance: ?HINSTANCE, lpIconName: LPCSTR) callconv(.c) ?HICON;
pub extern "user32" fn DestroyIcon(hIcon: HICON) callconv(.c) BOOL;
pub extern "user32" fn LoadImageA(
    hInst: ?HINSTANCE,
    name: LPCSTR,
    type_: UINT,
    cx: c_int,
    cy: c_int,
    fuLoad: UINT,
) callconv(.c) ?HANDLE;
pub extern "shell32" fn Shell_NotifyIconA(
    dwMessage: DWORD,
    lpData: *NOTIFYICONDATAA,
) callconv(.c) BOOL;
pub extern "shell32" fn ShellExecuteA(
    hwnd: ?HWND,
    lpOperation: LPCSTR,
    lpFile: LPCSTR,
    lpParameters: ?LPCSTR,
    lpDirectory: ?LPCSTR,
    nShowCmd: c_int,
) callconv(.c) ?HANDLE;

pub const SM_CXSCREEN = 0;
pub const SM_CYSCREEN = 1;
pub const SM_XVIRTUALSCREEN = 76;
pub const SM_YVIRTUALSCREEN = 77;
pub const SM_CXVIRTUALSCREEN = 78;
pub const SM_CYVIRTUALSCREEN = 79;
pub const SM_CYSIZEFRAME = 33;
pub const SM_CXPADDEDBORDER = 92;

pub const NIM_ADD = 0x00000000;
pub const NIM_MODIFY = 0x00000001;
pub const NIM_DELETE = 0x00000002;
pub const NIF_MESSAGE = 0x00000001;
pub const NIF_ICON = 0x00000002;
pub const NIF_TIP = 0x00000004;

pub const TPM_RIGHTBUTTON = 0x0002;
pub const TPM_BOTTOMALIGN = 0x0020;
pub const MF_STRING = 0x00000000;
pub const MF_SEPARATOR = 0x00000800;
pub const MF_POPUP = 0x00000010;
pub const MF_CHECKED = 0x00000008;
pub const MF_GRAYED = 0x00000001;
/// IDI_ICON1 in app.rc: the icon built into the exe.
pub const APP_ICON_ID = 101;

pub const IDI_APPLICATION: LPCSTR = @ptrFromInt(32512);
pub const IMAGE_ICON = 1;

// Only the modifiers isCtrlPressed and its siblings read; virtual_keys.zig holds every key code and aliases these.
pub const VK_SHIFT = 0x10;
pub const VK_CONTROL = 0x11;
/// Alt.
pub const VK_MENU = 0x12;
pub const VK_LWIN = 0x5B;
pub const VK_RWIN = 0x5C;

// The side button, in the high word of WM_XBUTTON*'s wParam or MSLLHOOKSTRUCT's mouseData.
pub const XBUTTON1: WORD = 0x0001;
pub const XBUTTON2: WORD = 0x0002;

pub extern "kernel32" fn GetModuleHandleA(lpModuleName: ?LPCSTR) callconv(.c) ?HINSTANCE;
pub const GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT: DWORD = 0x2;
pub const GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS: DWORD = 0x4;
pub extern "kernel32" fn GetModuleHandleExA(dwFlags: DWORD, lpModuleName: ?*const anyopaque, phModule: *?HMODULE) callconv(.c) BOOL;
pub extern "kernel32" fn OpenProcess(dwDesiredAccess: DWORD, bInheritHandle: BOOL, dwProcessId: DWORD) callconv(.c) ?HANDLE;
pub extern "kernel32" fn CloseHandle(hObject: HANDLE) callconv(.c) BOOL;

// Process access rights, priority and efficiency mode.
pub const PROCESS_QUERY_LIMITED_INFORMATION: DWORD = 0x1000;
pub const PROCESS_SET_INFORMATION: DWORD = 0x0200;
pub const NORMAL_PRIORITY_CLASS: DWORD = 0x0020;
pub const BELOW_NORMAL_PRIORITY_CLASS: DWORD = 0x4000;
pub const ABOVE_NORMAL_PRIORITY_CLASS: DWORD = 0x8000;
pub extern "kernel32" fn SetPriorityClass(hProcess: HANDLE, dwPriorityClass: DWORD) callconv(.c) BOOL;
/// 0 on failure.
pub extern "kernel32" fn GetPriorityClass(hProcess: HANDLE) callconv(.c) DWORD;
/// SetProcessInformation's class for power throttling.
pub const PROCESS_POWER_THROTTLING_CLASS: c_int = 4;
pub const PROCESS_POWER_THROTTLING_CURRENT_VERSION: ULONG = 1;
pub const PROCESS_POWER_THROTTLING_EXECUTION_SPEED: ULONG = 0x1;
/// ControlMask says which bits are ours to set, StateMask turns them on; a bit in neither is left to Windows.
pub const PROCESS_POWER_THROTTLING_STATE = extern struct {
    Version: ULONG = PROCESS_POWER_THROTTLING_CURRENT_VERSION,
    ControlMask: ULONG = 0,
    StateMask: ULONG = 0,
};
pub extern "kernel32" fn SetProcessInformation(hProcess: HANDLE, ProcessInformationClass: c_int, ProcessInformation: *const anyopaque, ProcessInformationSize: DWORD) callconv(.c) BOOL;

pub extern "kernel32" fn GetModuleFileNameExA(hProcess: HANDLE, hModule: ?HMODULE, lpFilename: LPSTR, nSize: DWORD) callconv(.c) DWORD;
pub extern "kernel32" fn GetModuleFileNameA(hModule: ?HMODULE, lpFilename: LPSTR, nSize: DWORD) callconv(.c) DWORD;
/// Unlike std.Io.Dir.rename, renames a running exe.
pub extern "kernel32" fn MoveFileExA(lpExistingFileName: LPCSTR, lpNewFileName: LPCSTR, dwFlags: DWORD) callconv(.c) BOOL;

pub const ALL_PROCESSOR_GROUPS: WORD = 0xFFFF;
pub extern "kernel32" fn GetActiveProcessorCount(GroupNumber: WORD) callconv(.c) DWORD;

/// Only WorkingSetSize is read; the rest keeps the real layout.
pub const PROCESS_MEMORY_COUNTERS = extern struct {
    cb: DWORD,
    PageFaultCount: DWORD,
    PeakWorkingSetSize: usize,
    WorkingSetSize: usize,
    QuotaPeakPagedPoolUsage: usize,
    QuotaPagedPoolUsage: usize,
    QuotaPeakNonPagedPoolUsage: usize,
    QuotaNonPagedPoolUsage: usize,
    PagefileUsage: usize,
    PeakPagefileUsage: usize,
};
pub extern "psapi" fn GetProcessMemoryInfo(hProcess: HANDLE, ppsmemCounters: *PROCESS_MEMORY_COUNTERS, cb: DWORD) callconv(.c) BOOL;

// PDH (Performance Data Helper) - per-process VRAM has no simpler API than its "GPU Process Memory" counter.
pub const PDH_HQUERY = *opaque {};
pub const PDH_HCOUNTER = *opaque {};
pub const PDH_STATUS = LONG;
pub const PDH_MORE_DATA: PDH_STATUS = @bitCast(@as(u32, 0x800007D2));
pub const PDH_FMT_LARGE: DWORD = 0x00000400;

pub const PDH_FMT_COUNTERVALUE = extern struct {
    CStatus: DWORD,
    value: extern union {
        longValue: LONG,
        doubleValue: f64,
        largeValue: i64,
    },
};
pub const PDH_FMT_COUNTERVALUE_ITEM_A = extern struct {
    szName: LPSTR,
    FmtValue: PDH_FMT_COUNTERVALUE,
};

pub extern "pdh" fn PdhOpenQueryA(szDataSource: ?LPCSTR, dwUserData: usize, phQuery: *?PDH_HQUERY) callconv(.c) PDH_STATUS;
// English variant deliberately: PdhAddCounterA expects OS-localized counter names, which would break VRAM_COUNTER_PATH on non-English Windows.
pub extern "pdh" fn PdhAddEnglishCounterA(hQuery: PDH_HQUERY, szFullCounterPath: LPCSTR, dwUserData: usize, phCounter: *?PDH_HCOUNTER) callconv(.c) PDH_STATUS;
pub extern "pdh" fn PdhCollectQueryData(hQuery: PDH_HQUERY) callconv(.c) PDH_STATUS;
pub extern "pdh" fn PdhGetFormattedCounterArrayA(hCounter: PDH_HCOUNTER, dwFormat: DWORD, lpdwBufferSize: *DWORD, lpdwItemCount: *DWORD, ItemBuffer: ?[*]u8) callconv(.c) PDH_STATUS;
pub extern "pdh" fn PdhCloseQuery(hQuery: PDH_HQUERY) callconv(.c) PDH_STATUS;

// DPAPI - secrets encrypted to the Windows account, for the settings files.
pub const CRYPTPROTECT_UI_FORBIDDEN: DWORD = 0x1;

pub const DATA_BLOB = extern struct {
    cbData: DWORD = 0,
    pbData: ?[*]u8 = null,
};

extern "crypt32" fn CryptProtectData(pDataIn: *const DATA_BLOB, szDataDescr: ?[*:0]const u16, pOptionalEntropy: ?*const DATA_BLOB, pvReserved: ?*anyopaque, pPromptStruct: ?*anyopaque, dwFlags: DWORD, pDataOut: *DATA_BLOB) callconv(.c) BOOL;
extern "crypt32" fn CryptUnprotectData(pDataIn: *const DATA_BLOB, ppszDataDescr: ?*?[*:0]u16, pOptionalEntropy: ?*const DATA_BLOB, pvReserved: ?*anyopaque, pPromptStruct: ?*anyopaque, dwFlags: DWORD, pDataOut: *DATA_BLOB) callconv(.c) BOOL;
extern "kernel32" fn LocalFree(hMem: ?*anyopaque) callconv(.c) ?*anyopaque;

/// Caller frees; only the same Windows account, passing the same `entropy`, can read it back.
pub fn protectData(allocator: std.mem.Allocator, plain: []const u8, entropy: []const u8) ![]u8 {
    const input = constBlob(plain);
    const entropy_blob = constBlob(entropy);
    var output: DATA_BLOB = .{};
    if (!toBool(CryptProtectData(&input, null, &entropy_blob, null, null, CRYPTPROTECT_UI_FORBIDDEN, &output))) return error.ProtectDataFailed;
    defer _ = LocalFree(output.pbData);
    const data = output.pbData orelse return error.ProtectDataFailed;
    return allocator.dupe(u8, data[0..output.cbData]);
}

/// Caller frees; fails for data another Windows account or a different `entropy` protected.
pub fn unprotectData(allocator: std.mem.Allocator, protected: []const u8, entropy: []const u8) ![]u8 {
    const input = constBlob(protected);
    const entropy_blob = constBlob(entropy);
    var output: DATA_BLOB = .{};
    if (!toBool(CryptUnprotectData(&input, null, &entropy_blob, null, null, CRYPTPROTECT_UI_FORBIDDEN, &output))) return error.UnprotectDataFailed;
    defer _ = LocalFree(output.pbData);
    const data = output.pbData orelse return error.UnprotectDataFailed;
    const plain = data[0..output.cbData];
    // Wiped before LocalFree returns the memory to the heap.
    defer std.crypto.secureZero(u8, plain);
    return allocator.dupe(u8, plain);
}

/// DPAPI never writes through an input blob, which only the C signature makes mutable.
fn constBlob(bytes: []const u8) DATA_BLOB {
    return .{ .cbData = @intCast(bytes.len), .pbData = @constCast(bytes.ptr) };
}

// IP Helper - which server each client is connected to, and an ICMP echo to it.
pub const AF_INET = 2;
pub const TCP_TABLE_OWNER_PID_CONNECTIONS = 4;
pub const MIB_TCP_STATE_ESTAB = 5;
pub const ERROR_INSUFFICIENT_BUFFER = 122;
pub const ERROR_IO_PENDING = 997;
pub const IP_SUCCESS = 0;
/// Network byte order.
pub const IPAddr = u32;

/// Addresses are in network byte order, and ports in the low 16 bits, also in network byte order.
pub const MIB_TCPROW_OWNER_PID = extern struct {
    dwState: DWORD,
    dwLocalAddr: DWORD,
    dwLocalPort: DWORD,
    dwRemoteAddr: DWORD,
    dwRemotePort: DWORD,
    dwOwningPid: DWORD,
};

pub const IP_OPTION_INFORMATION = extern struct {
    Ttl: u8,
    Tos: u8,
    Flags: u8,
    OptionsSize: u8,
    OptionsData: ?*u8,
};

pub const ICMP_ECHO_REPLY = extern struct {
    Address: IPAddr,
    Status: ULONG,
    RoundTripTime: ULONG,
    DataSize: u16,
    Reserved: u16,
    Data: ?*anyopaque,
    Options: IP_OPTION_INFORMATION,
};

pub extern "iphlpapi" fn GetExtendedTcpTable(pTcpTable: ?*anyopaque, pdwSize: *DWORD, bOrder: BOOL, ulAf: ULONG, TableClass: c_int, Reserved: ULONG) callconv(.c) DWORD;
pub extern "iphlpapi" fn IcmpCreateFile() callconv(.c) HANDLE;
pub extern "iphlpapi" fn IcmpCloseHandle(IcmpHandle: HANDLE) callconv(.c) BOOL;
pub extern "iphlpapi" fn IcmpSendEcho2(
    IcmpHandle: HANDLE,
    Event: ?HANDLE,
    ApcRoutine: ?*anyopaque,
    ApcContext: ?*anyopaque,
    DestinationAddress: IPAddr,
    RequestData: *const anyopaque,
    RequestSize: WORD,
    RequestOptions: ?*IP_OPTION_INFORMATION,
    ReplyBuffer: *anyopaque,
    ReplySize: DWORD,
    Timeout: DWORD,
) callconv(.c) DWORD;
pub extern "iphlpapi" fn IcmpParseReplies(ReplyBuffer: *anyopaque, ReplySize: DWORD) callconv(.c) DWORD;

// WinHTTP - HTTPS requests.
pub const HINTERNET = *opaque {};
pub const WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY: DWORD = 4;
pub const WINHTTP_FLAG_SECURE: DWORD = 0x00800000;
pub const WINHTTP_QUERY_STATUS_CODE: DWORD = 19;
pub const WINHTTP_QUERY_RETRY_AFTER: DWORD = 36;
pub const WINHTTP_QUERY_FLAG_NUMBER: DWORD = 0x20000000;
pub const WINHTTP_OPTION_URL: DWORD = 34;
pub const INTERNET_SCHEME_HTTPS: c_int = 2;
pub const ERROR_WINHTTP_TIMEOUT: DWORD = 12002;

pub const URL_COMPONENTS = extern struct {
    dwStructSize: DWORD = @sizeOf(URL_COMPONENTS),
    lpszScheme: ?[*]u16 = null,
    dwSchemeLength: DWORD = 0,
    nScheme: c_int = 0,
    lpszHostName: ?[*]u16 = null,
    dwHostNameLength: DWORD = 0,
    nPort: u16 = 0,
    lpszUserName: ?[*]u16 = null,
    dwUserNameLength: DWORD = 0,
    lpszPassword: ?[*]u16 = null,
    dwPasswordLength: DWORD = 0,
    lpszUrlPath: ?[*]u16 = null,
    dwUrlPathLength: DWORD = 0,
    lpszExtraInfo: ?[*]u16 = null,
    dwExtraInfoLength: DWORD = 0,
};

pub extern "winhttp" fn WinHttpOpen(agent: ?[*:0]const u16, access_type: DWORD, proxy: ?[*:0]const u16, proxy_bypass: ?[*:0]const u16, flags: DWORD) callconv(.c) ?HINTERNET;
pub extern "winhttp" fn WinHttpSetTimeouts(handle: HINTERNET, resolve_ms: c_int, connect_ms: c_int, send_ms: c_int, receive_ms: c_int) callconv(.c) BOOL;
pub extern "winhttp" fn WinHttpCrackUrl(url: [*]const u16, url_length: DWORD, flags: DWORD, components: *URL_COMPONENTS) callconv(.c) BOOL;
pub extern "winhttp" fn WinHttpConnect(session: HINTERNET, server_name: [*:0]const u16, server_port: u16, reserved: DWORD) callconv(.c) ?HINTERNET;
pub extern "winhttp" fn WinHttpOpenRequest(connection: HINTERNET, verb: [*:0]const u16, object_name: [*:0]const u16, version: ?[*:0]const u16, referrer: ?[*:0]const u16, accept_types: ?*const ?[*:0]const u16, flags: DWORD) callconv(.c) ?HINTERNET;
pub extern "winhttp" fn WinHttpSendRequest(request: HINTERNET, headers: ?[*]const u16, headers_length: DWORD, optional: ?*const anyopaque, optional_length: DWORD, total_length: DWORD, context: usize) callconv(.c) BOOL;
pub extern "winhttp" fn WinHttpReceiveResponse(request: HINTERNET, reserved: ?*anyopaque) callconv(.c) BOOL;
pub extern "winhttp" fn WinHttpQueryHeaders(request: HINTERNET, info_level: DWORD, name: ?[*:0]const u16, buffer: ?*anyopaque, buffer_length: *DWORD, index: ?*DWORD) callconv(.c) BOOL;
pub extern "winhttp" fn WinHttpQueryOption(handle: HINTERNET, option: DWORD, buffer: ?*anyopaque, buffer_length: *DWORD) callconv(.c) BOOL;
pub extern "winhttp" fn WinHttpReadData(request: HINTERNET, buffer: [*]u8, bytes_to_read: DWORD, bytes_read: *DWORD) callconv(.c) BOOL;
pub extern "winhttp" fn WinHttpCloseHandle(handle: HINTERNET) callconv(.c) BOOL;

pub const FILETIME = extern struct {
    dwLowDateTime: DWORD,
    dwHighDateTime: DWORD,

    /// 100-nanosecond intervals since Jan 1, 1601.
    pub fn toU64(self: FILETIME) u64 {
        return (@as(u64, self.dwHighDateTime) << 32) | @as(u64, self.dwLowDateTime);
    }

    pub fn toUnixSeconds(self: FILETIME) i64 {
        const seconds: i64 = @intCast(self.toU64() / 10_000_000);
        return seconds + std.time.epoch.windows;
    }
};
pub extern "kernel32" fn GetSystemTimeAsFileTime(lpSystemTimeAsFileTime: *FILETIME) callconv(.c) void;

/// The wall clock, UTC.
pub fn unixSecondsNow() i64 {
    var now: FILETIME = undefined;
    GetSystemTimeAsFileTime(&now);
    return now.toUnixSeconds();
}

pub extern "kernel32" fn GetProcessTimes(hProcess: HANDLE, lpCreationTime: *FILETIME, lpExitTime: *FILETIME, lpKernelTime: *FILETIME, lpUserTime: *FILETIME) callconv(.c) BOOL;

pub const SYSTEMTIME = extern struct {
    wYear: WORD,
    wMonth: WORD,
    wDayOfWeek: WORD,
    wDay: WORD,
    wHour: WORD,
    wMinute: WORD,
    wSecond: WORD,
    wMilliseconds: WORD,
};
pub extern "kernel32" fn GetLocalTime(lpSystemTime: *SYSTEMTIME) callconv(.c) void;
pub extern "kernel32" fn GetTickCount64() callconv(.c) u64;
pub extern "kernel32" fn QueryPerformanceCounter(lpPerformanceCount: *i64) callconv(.c) BOOL;
pub extern "kernel32" fn QueryPerformanceFrequency(lpFrequency: *i64) callconv(.c) BOOL;

pub extern "gdi32" fn GdiFlush() callconv(.c) BOOL;
pub extern "gdi32" fn GetDeviceCaps(hdc: ?HDC, index: c_int) callconv(.c) c_int;
pub const VREFRESH: c_int = 116;
pub const SRCCOPY: DWORD = 0x00CC0020;
pub extern "gdi32" fn BitBlt(hdc: HDC, x: c_int, y: c_int, cx: c_int, cy: c_int, hdcSrc: HDC, x1: c_int, y1: c_int, rop: DWORD) callconv(.c) BOOL;
pub extern "gdi32" fn TextOutA(hdc: HDC, x: c_int, y: c_int, lpString: LPCSTR, c: c_int) callconv(.c) BOOL;
pub extern "gdi32" fn GetTextFaceA(hdc: HDC, c: c_int, lpName: [*]u8) callconv(.c) c_int;
pub const LF_FACESIZE = 32;
pub const TEXTMETRICA = extern struct {
    tmHeight: LONG,
    tmAscent: LONG,
    tmDescent: LONG,
    tmInternalLeading: LONG,
    tmExternalLeading: LONG,
    tmAveCharWidth: LONG,
    tmMaxCharWidth: LONG,
    tmWeight: LONG,
    tmOverhang: LONG,
    tmDigitizedAspectX: LONG,
    tmDigitizedAspectY: LONG,
    tmFirstChar: BYTE,
    tmLastChar: BYTE,
    tmDefaultChar: BYTE,
    tmBreakChar: BYTE,
    tmItalic: BYTE,
    tmUnderlined: BYTE,
    tmStruckOut: BYTE,
    tmPitchAndFamily: BYTE,
    tmCharSet: BYTE,
};
pub extern "gdi32" fn GetTextMetricsA(hdc: HDC, lptm: *TEXTMETRICA) callconv(.c) BOOL;
pub extern "gdi32" fn GetTextExtentPoint32A(hdc: HDC, lpString: LPCSTR, c: c_int, psizl: *SIZE) callconv(.c) BOOL;
pub const CP_UTF8: UINT = 65001;
pub extern "kernel32" fn MultiByteToWideChar(CodePage: UINT, dwFlags: DWORD, lpMultiByteStr: [*]const u8, cbMultiByte: c_int, lpWideCharStr: [*]u16, cchWideChar: c_int) callconv(.c) c_int;
pub extern "gdi32" fn TextOutW(hdc: HDC, x: c_int, y: c_int, lpString: [*]const u16, c: c_int) callconv(.c) BOOL;
pub extern "gdi32" fn GetTextExtentPoint32W(hdc: HDC, lpString: [*]const u16, c: c_int, psizl: *SIZE) callconv(.c) BOOL;
pub extern "gdi32" fn SetBkMode(hdc: HDC, mode: c_int) callconv(.c) c_int;
pub extern "gdi32" fn SetTextColor(hdc: HDC, color: DWORD) callconv(.c) DWORD;
/// Returns the previous spacing, or 0x80000000 on failure.
pub extern "gdi32" fn SetTextCharacterExtra(hdc: HDC, extra: c_int) callconv(.c) c_int;
pub extern "gdi32" fn AddFontMemResourceEx(pFileView: [*]const u8, cjSize: DWORD, pvReserved: ?*anyopaque, pNumFonts: *DWORD) callconv(.c) ?HANDLE;
pub extern "gdi32" fn CreateFontA(
    cHeight: c_int,
    cWidth: c_int,
    cEscapement: c_int,
    cOrientation: c_int,
    cWeight: c_int,
    bItalic: DWORD,
    bUnderline: DWORD,
    bStrikeOut: DWORD,
    iCharSet: DWORD,
    iOutPrecision: DWORD,
    iClipPrecision: DWORD,
    iQuality: DWORD,
    iPitchAndFamily: DWORD,
    pszFaceName: ?LPCSTR,
) callconv(.c) ?HFONT;
pub extern "gdi32" fn SelectObject(hdc: HDC, h: HANDLE) callconv(.c) ?HANDLE;
pub extern "gdi32" fn DeleteObject(ho: HANDLE) callconv(.c) BOOL;
pub extern "gdi32" fn CreateCompatibleDC(hdc: ?HDC) callconv(.c) ?HDC;
pub extern "gdi32" fn CreateDIBSection(
    hdc: ?HDC,
    pbmi: *const BITMAPINFO,
    usage: UINT,
    ppvBits: *?*anyopaque,
    hSection: ?HANDLE,
    offset: DWORD,
) callconv(.c) ?HBITMAP;
pub extern "gdi32" fn DeleteDC(hdc: HDC) callconv(.c) BOOL;
pub extern "gdi32" fn CreateSolidBrush(color: DWORD) callconv(.c) ?HBRUSH;
pub extern "gdi32" fn GetStockObject(i: c_int) callconv(.c) ?HANDLE;
/// Returns the previous colour, not success.
pub extern "gdi32" fn SetDCBrushColor(hdc: HDC, color: DWORD) callconv(.c) DWORD;
pub extern "user32" fn FillRect(hDC: HDC, lprc: *const RECT, hbr: HBRUSH) callconv(.c) c_int;
/// GetStockObject's brush whose colour SetDCBrushColor sets, so a fill needs no brush of its own.
pub const DC_BRUSH = 18;

pub extern "dwmapi" fn DwmRegisterThumbnail(
    hwndDestination: HWND,
    hwndSource: HWND,
    phThumbnailId: *HTHUMBNAIL,
) callconv(.c) LONG;
pub extern "dwmapi" fn DwmUnregisterThumbnail(hThumbnailId: HTHUMBNAIL) callconv(.c) LONG;
pub extern "dwmapi" fn DwmUpdateThumbnailProperties(
    hThumbnailId: HTHUMBNAIL,
    ptnProperties: *const DWM_THUMBNAIL_PROPERTIES,
) callconv(.c) LONG;
pub extern "dwmapi" fn DwmSetWindowAttribute(
    hwnd: HWND,
    dwAttribute: DWORD,
    pvAttribute: *const anyopaque,
    cbAttribute: DWORD,
) callconv(.c) LONG;
pub extern "dwmapi" fn DwmGetWindowAttribute(
    hwnd: HWND,
    dwAttribute: DWORD,
    pvAttribute: *anyopaque,
    cbAttribute: DWORD,
) callconv(.c) LONG;

pub const DWMWA_EXTENDED_FRAME_BOUNDS: DWORD = 9;
pub const DWMWA_USE_IMMERSIVE_DARK_MODE: DWORD = 20;
/// Windows 11 only, like the two after it; earlier versions reject them.
pub const DWMWA_BORDER_COLOR: DWORD = 34;
pub const DWMWA_CAPTION_COLOR: DWORD = 35;
pub const DWMWA_TEXT_COLOR: DWORD = 36;

pub const TRANSPARENT = 1;
pub const FW_NORMAL = 400;
pub const FW_SEMIBOLD = 600;
pub const FW_BOLD = 700;
pub const DEFAULT_CHARSET = 1;
pub const OUT_DEFAULT_PRECIS = 0;
pub const CLIP_DEFAULT_PRECIS = 0;
pub const ANTIALIASED_QUALITY = 4;
pub const DEFAULT_PITCH = 0;

pub const LWA_ALPHA = 0x00000002;
pub const ULW_ALPHA = 0x00000002;
pub const AC_SRC_OVER = 0x00;
pub const AC_SRC_ALPHA = 0x01;

pub const HWINEVENTHOOK = *opaque {};
pub const WINEVENTPROC = *const fn (
    hWinEventHook: HWINEVENTHOOK,
    event: DWORD,
    hwnd: HWND,
    idObject: LONG,
    idChild: LONG,
    idEventThread: DWORD,
    dwmsEventTime: DWORD,
) callconv(.c) void;

pub const EVENT_SYSTEM_FOREGROUND = 0x0003;
pub const EVENT_SYSTEM_MINIMIZESTART = 0x0016;
pub const EVENT_SYSTEM_MINIMIZEEND = 0x0017;
pub const EVENT_OBJECT_DESTROY = 0x8001;
pub const EVENT_OBJECT_NAMECHANGE = 0x800C;
pub const WINEVENT_OUTOFCONTEXT = 0x0000;

pub const BI_RGB = 0;
pub const DIB_RGB_COLORS = 0;

pub const BLENDFUNCTION = extern struct {
    BlendOp: BYTE,
    BlendFlags: BYTE,
    SourceConstantAlpha: BYTE,
    AlphaFormat: BYTE,
};

pub const SIZE = extern struct {
    cx: LONG,
    cy: LONG,
};

pub const BITMAPINFOHEADER = extern struct {
    biSize: DWORD,
    biWidth: LONG,
    biHeight: LONG,
    biPlanes: WORD,
    biBitCount: WORD,
    biCompression: DWORD,
    biSizeImage: DWORD,
    biXPelsPerMeter: LONG,
    biYPelsPerMeter: LONG,
    biClrUsed: DWORD,
    biClrImportant: DWORD,
};

pub const RGBQUAD = extern struct {
    rgbBlue: BYTE,
    rgbGreen: BYTE,
    rgbRed: BYTE,
    rgbReserved: BYTE,
};

pub const BITMAPINFO = extern struct {
    bmiHeader: BITMAPINFOHEADER,
    bmiColors: [1]RGBQUAD,
};

pub const NOTIFYICONDATAA = extern struct {
    cbSize: DWORD,
    hWnd: HWND,
    uID: UINT,
    uFlags: UINT,
    uCallbackMessage: UINT,
    hIcon: HICON,
    szTip: [128]u8,
    dwState: DWORD,
    dwStateMask: DWORD,
    szInfo: [256]u8,
    uTimeout: UINT,
    szInfoTitle: [64]u8,
    dwInfoFlags: DWORD,
    guidItem: [16]u8,
    hBalloonIcon: HICON,
};

pub const HMONITOR = *opaque {};
pub const MONITORINFO = extern struct {
    cbSize: DWORD,
    rcMonitor: RECT,
    rcWork: RECT,
    dwFlags: DWORD,
};

/// The monitor containing `point`, or the closest one if it's off every screen.
pub fn nearestMonitor(point: POINT) ?HMONITOR {
    return MonitorFromPoint(point, MONITOR_DEFAULTTONEAREST);
}

pub fn isOnMonitor(point: POINT) bool {
    return MonitorFromPoint(point, MONITOR_DEFAULTTONULL) != null;
}

/// Effective DPI, or USER_DEFAULT_SCREEN_DPI if the query fails.
pub fn monitorDpi(monitor: HMONITOR) u32 {
    var dpi_x: UINT = USER_DEFAULT_SCREEN_DPI;
    var dpi_y: UINT = USER_DEFAULT_SCREEN_DPI;
    _ = GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &dpi_x, &dpi_y);
    return dpi_x;
}

/// Effective DPI of the monitor nearest `point`, or USER_DEFAULT_SCREEN_DPI if there's none.
pub fn dpiForPoint(point: POINT) u32 {
    const monitor = nearestMonitor(point) orelse return USER_DEFAULT_SCREEN_DPI;
    return monitorDpi(monitor);
}

/// Taskbar included; null if the lookup fails.
pub fn monitorRect(monitor: HMONITOR) ?RECT {
    return (monitorInfo(monitor) orelse return null).rcMonitor;
}

/// Without the taskbar; null if the lookup fails.
pub fn monitorWorkRect(monitor: HMONITOR) ?RECT {
    return (monitorInfo(monitor) orelse return null).rcWork;
}

fn monitorInfo(monitor: HMONITOR) ?MONITORINFO {
    var info: MONITORINFO = .{ .cbSize = @sizeOf(MONITORINFO), .rcMonitor = undefined, .rcWork = undefined, .dwFlags = 0 };
    if (GetMonitorInfoA(monitor, &info) == FALSE) return null;
    return info;
}

pub const MONITORENUMPROC = *const fn (
    hMonitor: HMONITOR,
    hdcMonitor: ?HDC,
    lprcMonitor: ?*RECT,
    dwData: LPARAM,
) callconv(.c) BOOL;

pub extern "user32" fn EnumDisplayMonitors(
    hdc: ?HDC,
    lprcClip: ?*RECT,
    lpfnEnum: MONITORENUMPROC,
    dwData: LPARAM,
) callconv(.c) BOOL;

pub extern "user32" fn GetMonitorInfoA(
    hMonitor: HMONITOR,
    lpmi: *MONITORINFO,
) callconv(.c) BOOL;

pub const MONITOR_DEFAULTTONULL: DWORD = 0x00000000;
pub const MONITOR_DEFAULTTONEAREST: DWORD = 0x00000002;

pub extern "user32" fn MonitorFromPoint(
    pt: POINT,
    dwFlags: DWORD,
) callconv(.c) ?HMONITOR;

pub extern "user32" fn MonitorFromWindow(
    hwnd: HWND,
    dwFlags: DWORD,
) callconv(.c) ?HMONITOR;

pub const HRESULT = i32;
pub const MDT_EFFECTIVE_DPI: c_int = 0;
pub extern "shcore" fn GetDpiForMonitor(hMonitor: HMONITOR, dpiType: c_int, dpiX: *UINT, dpiY: *UINT) callconv(.c) HRESULT;

pub extern "user32" fn GetDpiForWindow(hWnd: HWND) callconv(.c) UINT;
pub extern "user32" fn GetDpiForSystem() callconv(.c) UINT;

/// Sentinel pointer value, not a real pointer, like HWND_TOPMOST/HWND_NOTOPMOST.
pub const DPI_AWARENESS_CONTEXT = *opaque {};
pub const DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2: DPI_AWARENESS_CONTEXT = @ptrFromInt(@as(usize, @bitCast(@as(isize, -4))));
pub extern "user32" fn SetProcessDpiAwarenessContext(value: DPI_AWARENESS_CONTEXT) callconv(.c) BOOL;

pub extern "kernel32" fn GetConsoleWindow() callconv(.c) ?HWND;
pub extern "kernel32" fn AllocConsole() callconv(.c) BOOL;

pub const CTRL_C_EVENT: DWORD = 0;
pub const CTRL_BREAK_EVENT: DWORD = 1;
pub const CTRL_CLOSE_EVENT: DWORD = 2;
pub const CTRL_LOGOFF_EVENT: DWORD = 5;
pub const CTRL_SHUTDOWN_EVENT: DWORD = 6;
pub const PHANDLER_ROUTINE = *const fn (DWORD) callconv(.c) BOOL;
pub extern "kernel32" fn SetConsoleCtrlHandler(HandlerRoutine: PHANDLER_ROUTINE, Add: BOOL) callconv(.c) BOOL;

pub const STD_INPUT_HANDLE: DWORD = @bitCast(@as(i32, -10));
pub const ENABLE_QUICK_EDIT_MODE: DWORD = 0x0040;
pub const ENABLE_EXTENDED_FLAGS: DWORD = 0x0080;
pub extern "kernel32" fn GetStdHandle(nStdHandle: DWORD) callconv(.c) ?HANDLE;
pub extern "kernel32" fn GetConsoleMode(hConsoleHandle: HANDLE, lpMode: *DWORD) callconv(.c) BOOL;
pub extern "kernel32" fn SetConsoleMode(hConsoleHandle: HANDLE, dwMode: DWORD) callconv(.c) BOOL;

pub fn getWindowTitle(hwnd: HWND, buffer: []u8) ![]const u8 {
    if (buffer.len == 0) return error.BufferTooSmall;
    const buffer_ptr: [*:0]u8 = @ptrCast(buffer.ptr);
    const title_length = GetWindowTextA(hwnd, buffer_ptr, @intCast(buffer.len));
    if (title_length == 0) return error.MissingWindowTitle;
    return buffer[0..@intCast(title_length)];
}

/// Longest title getWindowTitleUtf8 reads, in UTF-16 units; its buffer needs 3 bytes per unit.
pub const WINDOW_TITLE_MAX_UNITS = 512;

/// The title as UTF-8, read as UTF-16 since GetWindowTextA's code-page text isn't UTF-8 past ASCII; null if there's none or it can't be converted.
pub fn getWindowTitleUtf8(hwnd: HWND, buffer: *[WINDOW_TITLE_MAX_UNITS * 3]u8) ?[]const u8 {
    var wide: [WINDOW_TITLE_MAX_UNITS:0]u16 = undefined;
    const wide_length = GetWindowTextW(hwnd, &wide, wide.len);
    if (wide_length <= 0) return null;
    const length = std.unicode.utf16LeToUtf8(buffer, wide[0..@intCast(wide_length)]) catch return null;
    return buffer[0..length];
}

pub fn getClassName(hwnd: HWND, buffer: []u8) ?[]const u8 {
    if (buffer.len == 0) return null;
    const buffer_ptr: [*:0]u8 = @ptrCast(buffer.ptr);
    const class_length = GetClassNameA(hwnd, buffer_ptr, @intCast(buffer.len));
    if (class_length <= 0) return null;
    return buffer[0..@intCast(class_length)];
}

/// Borrows executable_path_buffer; null if the process can't be opened or queried.
pub fn queryProcessExecutablePath(process_id: DWORD, executable_path_buffer: *[MAX_PATH:0]u8) ?[]const u8 {
    const handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process_id) orelse return null;
    defer _ = CloseHandle(handle);
    const path_length = GetModuleFileNameExA(handle, null, executable_path_buffer, executable_path_buffer.len);
    if (path_length == 0) return null;
    return executable_path_buffer[0..@intCast(path_length)];
}

pub fn processStartTime(process_id: DWORD) ?FILETIME {
    const handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process_id) orelse return null;
    defer _ = CloseHandle(handle);
    var created: FILETIME = .{ .dwLowDateTime = 0, .dwHighDateTime = 0 };
    var unused: FILETIME = .{ .dwLowDateTime = 0, .dwHighDateTime = 0 };
    if (!toBool(GetProcessTimes(handle, &created, &unused, &unused, &unused))) return null;
    return created;
}

/// The file name alone, borrowing executable_path_buffer; null if its process can't be queried.
pub fn windowExecutableName(hwnd: HWND, executable_path_buffer: *[MAX_PATH:0]u8) ?[]const u8 {
    var process_id: DWORD = 0;
    _ = GetWindowThreadProcessId(hwnd, &process_id);
    if (process_id == 0) return null;
    const path = queryProcessExecutablePath(process_id, executable_path_buffer) orelse return null;
    return std.Io.Dir.path.basename(path);
}

/// Sets WS_EX_TRANSPARENT on a live window, so click_through applies without recreating it.
pub fn setClickThroughStyle(hwnd: HWND, is_click_through: bool) void {
    const current = GetWindowLongPtrA(hwnd, GWL_EXSTYLE);
    const new_style = if (is_click_through) current | WS_EX_TRANSPARENT else current & ~@as(isize, WS_EX_TRANSPARENT);
    if (new_style != current) {
        _ = SetWindowLongPtrA(hwnd, GWL_EXSTYLE, new_style);
    }
}

pub fn isOwnProcessWindow(hwnd: HWND) bool {
    var process_id: DWORD = 0;
    _ = GetWindowThreadProcessId(hwnd, &process_id);
    return process_id != 0 and process_id == GetCurrentProcessId();
}

/// Progman or a WorkerW.
pub fn isDesktopShellWindow(hwnd: HWND) bool {
    var class_buffer: [32]u8 = undefined;
    const class_name = getClassName(hwnd, &class_buffer) orelse return false;
    return std.mem.eql(u8, class_name, "Progman") or std.mem.eql(u8, class_name, "WorkerW");
}

/// The taskbar, tray, Start menu or anything else of explorer.exe's.
pub fn isExplorerOwned(hwnd: HWND) bool {
    var process_id: DWORD = 0;
    _ = GetWindowThreadProcessId(hwnd, &process_id);
    if (process_id == 0) return false;

    var executable_path_buffer: [MAX_PATH:0]u8 = undefined;
    const executable_path = queryProcessExecutablePath(process_id, &executable_path_buffer) orelse return false;
    const suffix = "\\explorer.exe";
    if (executable_path.len < suffix.len) return false;
    return std.ascii.eqlIgnoreCase(executable_path[executable_path.len - suffix.len ..], suffix);
}

/// Stands in for std.fs.selfExecutablePath, which Zig 0.16 removed.
pub fn selfExecutablePath(buffer: []u8) ![]const u8 {
    const length = GetModuleFileNameA(null, @ptrCast(buffer.ptr), @intCast(buffer.len));
    if (length == 0) return error.GetModuleFileNameFailed;
    if (length == buffer.len) return error.NameTooLong;
    return buffer[0..@intCast(length)];
}

/// Stands in for std.fs.selfExecutableDirPath, which Zig 0.16 removed.
pub fn selfExecutableDirPath(buffer: []u8) ![]const u8 {
    const full_path = try selfExecutablePath(buffer);
    return std.Io.Dir.path.dirname(full_path) orelse return error.MissingDirname;
}

/// `target` is a file path or URL, opened with its default handler.
pub fn shellOpen(target: [*:0]const u8, working_directory: ?[*:0]const u8) bool {
    return shellRun(target, null, working_directory);
}

/// Starts the program at `path` with `parameters`.
pub fn shellRun(path: [*:0]const u8, parameters: ?[*:0]const u8, working_directory: ?[*:0]const u8) bool {
    const result = ShellExecuteA(null, "open", path, parameters, working_directory, SW_SHOW);
    return @intFromPtr(result) > 32;
}

/// Whether `url` is http(s), so the shell opens it in a browser rather than running a file or another handler.
pub fn isWebUrl(url: []const u8) bool {
    return std.ascii.startsWithIgnoreCase(url, "https://") or std.ascii.startsWithIgnoreCase(url, "http://");
}

/// shellOpen for an unterminated web URL; false if it isn't isWebUrl, is too long to terminate, or the shell refuses it.
pub fn shellOpenUrl(url: []const u8) bool {
    if (!isWebUrl(url)) return false;
    var buffer: [1024]u8 = undefined;
    const terminated_url = std.mem.printSentinel(&buffer, "{s}", .{url}, 0) catch return false;
    return shellOpen(terminated_url.ptr, null);
}

pub extern "user32" fn OpenClipboard(hWndNewOwner: ?HWND) callconv(.c) BOOL;
pub extern "user32" fn CloseClipboard() callconv(.c) BOOL;
pub extern "user32" fn EmptyClipboard() callconv(.c) BOOL;
pub extern "user32" fn GetClipboardData(uFormat: UINT) callconv(.c) ?HANDLE;
pub extern "user32" fn SetClipboardData(uFormat: UINT, hMem: HANDLE) callconv(.c) ?HANDLE;
pub extern "kernel32" fn GlobalAlloc(uFlags: UINT, dwBytes: usize) callconv(.c) ?HANDLE;
pub extern "kernel32" fn GlobalFree(hMem: HANDLE) callconv(.c) ?HANDLE;
pub extern "kernel32" fn GlobalLock(hMem: HANDLE) callconv(.c) ?*anyopaque;
pub extern "kernel32" fn GlobalUnlock(hMem: HANDLE) callconv(.c) BOOL;

/// UTF-16, since CF_TEXT is in the system code page and garbles anything past ASCII.
const CF_UNICODETEXT: UINT = 13;
const GMEM_MOVEABLE: UINT = 0x0002;

/// Caller-owned UTF-8 copy of the clipboard's text, or null if there's none or it isn't valid UTF-16.
pub fn getClipboardText(allocator: std.mem.Allocator) ?[]u8 {
    if (!toBool(OpenClipboard(null))) return null;
    defer _ = CloseClipboard();

    const handle = GetClipboardData(CF_UNICODETEXT) orelse return null;
    const locked = GlobalLock(handle) orelse return null;
    defer _ = GlobalUnlock(handle);

    const text: [*:0]const u16 = @ptrCast(@alignCast(locked));
    return std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.span(text)) catch null;
}

/// Replaces the clipboard contents with UTF-8 `text`, handing the clipboard its memory; false if it isn't valid UTF-8 or the clipboard refuses it.
pub fn setClipboardText(text: []const u8) bool {
    const unit_count = std.unicode.calcUtf16LeLen(text) catch return false;
    if (!toBool(OpenClipboard(null))) return false;
    defer _ = CloseClipboard();

    const handle = GlobalAlloc(GMEM_MOVEABLE, (unit_count + 1) * @sizeOf(u16)) orelse return false;
    const locked = GlobalLock(handle) orelse {
        _ = GlobalFree(handle);
        return false;
    };
    const units: [*]u16 = @ptrCast(@alignCast(locked));
    _ = std.unicode.utf8ToUtf16Le(units[0..unit_count], text) catch {
        _ = GlobalUnlock(handle);
        _ = GlobalFree(handle);
        return false;
    };
    units[unit_count] = 0;
    _ = GlobalUnlock(handle);

    _ = EmptyClipboard();
    if (SetClipboardData(CF_UNICODETEXT, handle) == null) {
        _ = GlobalFree(handle);
        return false;
    }
    return true;
}

/// The longest menu item text appendMenuText takes, in UTF-16 units.
pub const MENU_TEXT_MAX_UNITS = 256;

/// Adds an item showing UTF-8 `text` exactly, `&` as a plain character; false if `text` is invalid or too long, or Windows refuses it.
pub fn appendMenuText(menu: HMENU, flags: UINT, id: usize, text: []const u8) bool {
    const unit_count = std.unicode.calcUtf16LeLen(text) catch return false;
    if (unit_count > MENU_TEXT_MAX_UNITS) return false;
    var units: [MENU_TEXT_MAX_UNITS]u16 = undefined;
    _ = std.unicode.utf8ToUtf16Le(&units, text) catch return false;

    var escaped: [MENU_TEXT_MAX_UNITS * 2:0]u16 = undefined;
    var length: usize = 0;
    for (units[0..unit_count]) |unit| {
        if (unit == '&') {
            escaped[length] = '&';
            length += 1;
        }
        escaped[length] = unit;
        length += 1;
    }
    escaped[length] = 0;
    return toBool(AppendMenuW(menu, flags, id, escaped[0..length :0]));
}

pub const GUID = extern struct {
    Data1: u32,
    Data2: u16,
    Data3: u16,
    Data4: [8]u8,
};

const CLSID_FileOpenDialog: GUID = .{
    .Data1 = 0xDC1C5A9C,
    .Data2 = 0xE88A,
    .Data3 = 0x4dde,
    .Data4 = .{ 0xA5, 0xA1, 0x60, 0xF8, 0x2A, 0x20, 0xAE, 0xF7 },
};

const IID_IFileOpenDialog: GUID = .{
    .Data1 = 0xD57C7288,
    .Data2 = 0xD4AD,
    .Data3 = 0x4768,
    .Data4 = .{ 0xBE, 0x02, 0x9D, 0x96, 0x95, 0x32, 0xD9, 0x60 },
};

const FOS_PICKFOLDERS: u32 = 0x00000020;
const SIGDN_FILESYSPATH: u32 = 0x80058000;

/// CoInitializeEx's "already initialized on this thread", which is fine.
pub const S_FALSE: c_long = 0x1;
pub const COINIT_MULTITHREADED: u32 = 0x0;
pub const COINIT_APARTMENTTHREADED: u32 = 0x2;
pub const COINIT_DISABLE_OLE1DDE: u32 = 0x4;
pub const CLSCTX_INPROC_SERVER: u32 = 0x1;

pub extern "ole32" fn CoInitializeEx(pvReserved: ?*anyopaque, dwCoInit: u32) callconv(.c) c_long;
pub extern "ole32" fn CoUninitialize() callconv(.c) void;
pub extern "ole32" fn CoCreateInstance(
    rclsid: *const GUID,
    pUnkOuter: ?*anyopaque,
    dwClsContext: u32,
    riid: *const GUID,
    ppv: *?*anyopaque,
) callconv(.c) c_long;
pub extern "ole32" fn CLSIDFromProgID(lpszProgID: [*:0]const u16, lpclsid: *GUID) callconv(.c) c_long;
extern "ole32" fn CoTaskMemFree(pv: ?*anyopaque) callconv(.c) void;

const IFileOpenDialog = extern struct {
    vtable: *const IFileOpenDialogVtbl,

    const IFileOpenDialogVtbl = extern struct {
        QueryInterface: *const fn (*IFileOpenDialog, *const GUID, *?*anyopaque) callconv(.c) c_long,
        AddRef: *const fn (*IFileOpenDialog) callconv(.c) u32,
        Release: *const fn (*IFileOpenDialog) callconv(.c) u32,
        Show: *const fn (*IFileOpenDialog, ?HWND) callconv(.c) c_long,
        SetFileTypes: *const fn (*IFileOpenDialog, u32, ?*const anyopaque) callconv(.c) c_long,
        SetFileTypeIndex: *const fn (*IFileOpenDialog, u32) callconv(.c) c_long,
        GetFileTypeIndex: *const fn (*IFileOpenDialog, *u32) callconv(.c) c_long,
        Advise: *const fn (*IFileOpenDialog, ?*anyopaque, *u32) callconv(.c) c_long,
        Unadvise: *const fn (*IFileOpenDialog, u32) callconv(.c) c_long,
        SetOptions: *const fn (*IFileOpenDialog, u32) callconv(.c) c_long,
        GetOptions: *const fn (*IFileOpenDialog, *u32) callconv(.c) c_long,
        SetDefaultFolder: *const fn (*IFileOpenDialog, ?*anyopaque) callconv(.c) c_long,
        SetFolder: *const fn (*IFileOpenDialog, ?*anyopaque) callconv(.c) c_long,
        GetFolder: *const fn (*IFileOpenDialog, *?*anyopaque) callconv(.c) c_long,
        GetCurrentSelection: *const fn (*IFileOpenDialog, *?*anyopaque) callconv(.c) c_long,
        SetFileName: *const fn (*IFileOpenDialog, [*:0]const u16) callconv(.c) c_long,
        GetFileName: *const fn (*IFileOpenDialog, *[*:0]u16) callconv(.c) c_long,
        SetTitle: *const fn (*IFileOpenDialog, [*:0]const u16) callconv(.c) c_long,
        SetOkButtonLabel: *const fn (*IFileOpenDialog, [*:0]const u16) callconv(.c) c_long,
        SetFileNameLabel: *const fn (*IFileOpenDialog, [*:0]const u16) callconv(.c) c_long,
        GetResult: *const fn (*IFileOpenDialog, *?*IShellItem) callconv(.c) c_long,
        AddPlace: *const fn (*IFileOpenDialog, ?*anyopaque, u32) callconv(.c) c_long,
        SetDefaultExtension: *const fn (*IFileOpenDialog, [*:0]const u16) callconv(.c) c_long,
        Close: *const fn (*IFileOpenDialog, c_long) callconv(.c) c_long,
        SetClientGuid: *const fn (*IFileOpenDialog, *const GUID) callconv(.c) c_long,
        ClearClientData: *const fn (*IFileOpenDialog) callconv(.c) c_long,
        SetFilter: *const fn (*IFileOpenDialog, ?*anyopaque) callconv(.c) c_long,
    };

    fn release(self: *IFileOpenDialog) void {
        _ = self.vtable.Release(self);
    }

    fn setOptions(self: *IFileOpenDialog, options: u32) c_long {
        return self.vtable.SetOptions(self, options);
    }

    fn setTitle(self: *IFileOpenDialog, title: [*:0]const u16) c_long {
        return self.vtable.SetTitle(self, title);
    }

    fn show(self: *IFileOpenDialog, hwnd: ?HWND) c_long {
        return self.vtable.Show(self, hwnd);
    }

    fn getResult(self: *IFileOpenDialog) ?*IShellItem {
        var result: ?*IShellItem = null;
        const hr = self.vtable.GetResult(self, &result);
        if (hr < 0) return null;
        return result;
    }

    fn setFileTypes(self: *IFileOpenDialog, specs: []const COMDLG_FILTERSPEC) c_long {
        return self.vtable.SetFileTypes(self, @intCast(specs.len), specs.ptr);
    }

    fn setFolder(self: *IFileOpenDialog, folder: *IShellItem) c_long {
        return self.vtable.SetFolder(self, folder);
    }
};

const COMDLG_FILTERSPEC = extern struct {
    pszName: [*:0]const u16,
    pszSpec: [*:0]const u16,
};

const IShellItem = extern struct {
    vtable: *const IShellItemVtbl,

    const IShellItemVtbl = extern struct {
        QueryInterface: *const fn (*IShellItem, *const GUID, *?*anyopaque) callconv(.c) c_long,
        AddRef: *const fn (*IShellItem) callconv(.c) u32,
        Release: *const fn (*IShellItem) callconv(.c) u32,
        BindToHandler: *const fn (*IShellItem, ?*anyopaque, *const GUID, *const GUID, *?*anyopaque) callconv(.c) c_long,
        GetParent: *const fn (*IShellItem, *?*IShellItem) callconv(.c) c_long,
        GetDisplayName: *const fn (*IShellItem, u32, *[*:0]u16) callconv(.c) c_long,
        GetAttributes: *const fn (*IShellItem, u32, *u32) callconv(.c) c_long,
        Compare: *const fn (*IShellItem, *IShellItem, u32, *i32) callconv(.c) c_long,
    };

    fn release(self: *IShellItem) void {
        _ = self.vtable.Release(self);
    }

    fn getDisplayName(self: *IShellItem, sigdn_name: u32) ?[*:0]u16 {
        var name: [*:0]u16 = undefined;
        const hr = self.vtable.GetDisplayName(self, sigdn_name, &name);
        if (hr < 0) return null;
        return name;
    }
};

const IID_IShellItem: GUID = .{
    .Data1 = 0x43826D1E,
    .Data2 = 0xE718,
    .Data3 = 0x42EE,
    .Data4 = .{ 0xBC, 0x55, 0xA1, 0xE2, 0x61, 0xC3, 0x7B, 0xFE },
};

extern "shell32" fn SHCreateItemFromParsingName(pszPath: [*:0]const u16, pbc: ?*anyopaque, riid: *const GUID, ppv: *?*IShellItem) callconv(.c) c_long;

/// The folder the user picks (caller frees), or null if cancelled; a given `owner` keeps the picker above it, even when the owner is topmost.
pub fn showFolderPicker(allocator: std.mem.Allocator, title: []const u8, owner: ?HWND) !?[]const u8 {
    try initDialogCom();
    defer CoUninitialize();
    const dialog = try createFileOpenDialog();
    defer dialog.release();

    _ = dialog.setOptions(FOS_PICKFOLDERS);
    const title_wide = try std.unicode.utf8ToUtf16LeAllocZ(allocator, title);
    defer allocator.free(title_wide);
    _ = dialog.setTitle(title_wide.ptr);

    return showAndGetPath(allocator, dialog, owner);
}

/// Restricted to `filter_spec` (e.g. "*.wav;*.mp3") and opened in `start_folder` when it exists.
pub fn showFilePicker(allocator: std.mem.Allocator, title: []const u8, filter_name: []const u8, filter_spec: []const u8, start_folder: ?[]const u8, owner: ?HWND) !?[]const u8 {
    try initDialogCom();
    defer CoUninitialize();
    const dialog = try createFileOpenDialog();
    defer dialog.release();

    if (start_folder) |folder| {
        const folder_wide = try std.unicode.utf8ToUtf16LeAllocZ(allocator, folder);
        defer allocator.free(folder_wide);
        var folder_item: ?*IShellItem = null;
        // A missing folder leaves the picker where Windows last left it.
        if (SHCreateItemFromParsingName(folder_wide.ptr, null, &IID_IShellItem, &folder_item) >= 0) {
            if (folder_item) |item| {
                defer item.release();
                _ = dialog.setFolder(item);
            }
        }
    }

    const title_wide = try std.unicode.utf8ToUtf16LeAllocZ(allocator, title);
    defer allocator.free(title_wide);
    _ = dialog.setTitle(title_wide.ptr);

    const filter_name_wide = try std.unicode.utf8ToUtf16LeAllocZ(allocator, filter_name);
    defer allocator.free(filter_name_wide);
    const filter_spec_wide = try std.unicode.utf8ToUtf16LeAllocZ(allocator, filter_spec);
    defer allocator.free(filter_spec_wide);
    const specs = [_]COMDLG_FILTERSPEC{.{ .pszName = filter_name_wide.ptr, .pszSpec = filter_spec_wide.ptr }};
    _ = dialog.setFileTypes(&specs);

    return showAndGetPath(allocator, dialog, owner);
}

/// The caller pairs it with CoUninitialize.
fn initDialogCom() !void {
    const hr = CoInitializeEx(null, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    if (hr < 0 and hr != S_FALSE) return error.ComInitFailed;
}

/// Caller releases it.
fn createFileOpenDialog() !*IFileOpenDialog {
    var dialog_ptr: ?*anyopaque = null;
    if (CoCreateInstance(&CLSID_FileOpenDialog, null, CLSCTX_INPROC_SERVER, &IID_IFileOpenDialog, &dialog_ptr) < 0) return error.CreateDialogFailed;
    const created = dialog_ptr orelse return error.CreateDialogFailed;
    return @ptrCast(@alignCast(created));
}

/// Caller frees; null if cancelled.
fn showAndGetPath(allocator: std.mem.Allocator, dialog: *IFileOpenDialog, owner: ?HWND) !?[]const u8 {
    if (dialog.show(owner) < 0) return null;
    const result_item = dialog.getResult() orelse return null;
    defer result_item.release();

    const path_wide = result_item.getDisplayName(SIGDN_FILESYSPATH) orelse return null;
    defer CoTaskMemFree(path_wide);
    return try std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.span(path_wide));
}

/// CoInitializeEx's "already initialized as multithreaded", which still lets this thread use COM.
const RPC_E_CHANGED_MODE: c_long = @bitCast(@as(u32, 0x80010106));

const CLSID_TaskbarList: GUID = .{
    .Data1 = 0x56FDF344,
    .Data2 = 0xFD6D,
    .Data3 = 0x11D0,
    .Data4 = .{ 0x95, 0x8A, 0x00, 0x60, 0x97, 0xC9, 0xA0, 0x90 },
};

const IID_ITaskbarList2: GUID = .{
    .Data1 = 0x602D4995,
    .Data2 = 0xB13A,
    .Data3 = 0x429B,
    .Data4 = .{ 0xA6, 0x6E, 0x19, 0x35, 0xE4, 0x4F, 0x43, 0x17 },
};

const ITaskbarList2 = extern struct {
    vtable: *const ITaskbarList2Vtbl,

    const ITaskbarList2Vtbl = extern struct {
        QueryInterface: *const fn (*ITaskbarList2, *const GUID, *?*anyopaque) callconv(.c) c_long,
        AddRef: *const fn (*ITaskbarList2) callconv(.c) u32,
        Release: *const fn (*ITaskbarList2) callconv(.c) u32,
        HrInit: *const fn (*ITaskbarList2) callconv(.c) c_long,
        AddTab: *const fn (*ITaskbarList2, HWND) callconv(.c) c_long,
        DeleteTab: *const fn (*ITaskbarList2, HWND) callconv(.c) c_long,
        ActivateTab: *const fn (*ITaskbarList2, HWND) callconv(.c) c_long,
        SetActiveAlt: *const fn (*ITaskbarList2, HWND) callconv(.c) c_long,
        MarkFullscreenWindow: *const fn (*ITaskbarList2, HWND, BOOL) callconv(.c) c_long,
    };
};

/// Explorer's taskbar, for marking windows it treats as fullscreen; init and deinit on the same thread.
pub const TaskbarList = struct {
    list: *ITaskbarList2,
    /// False when the thread already ran multithreaded COM, which deinit then leaves alone.
    owns_com: bool,

    pub fn init() !TaskbarList {
        const hr = CoInitializeEx(null, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
        if (hr < 0 and hr != RPC_E_CHANGED_MODE) return error.ComInitFailed;
        const owns_com = hr >= 0;
        errdefer if (owns_com) CoUninitialize();
        var list_ptr: ?*anyopaque = null;
        if (CoCreateInstance(&CLSID_TaskbarList, null, CLSCTX_INPROC_SERVER, &IID_ITaskbarList2, &list_ptr) < 0) return error.CreateTaskbarListFailed;
        const list: *ITaskbarList2 = @ptrCast(@alignCast(list_ptr orelse return error.CreateTaskbarListFailed));
        errdefer _ = list.vtable.Release(list);
        if (list.vtable.HrInit(list) < 0) return error.TaskbarListInitFailed;
        return .{ .list = list, .owns_com = owns_com };
    }

    pub fn deinit(self: *TaskbarList) void {
        _ = self.list.vtable.Release(self.list);
        if (self.owns_com) CoUninitialize();
    }

    /// While a marked window is active, Explorer puts the taskbar behind it, whatever its size.
    pub fn markFullscreen(self: *const TaskbarList, hwnd: HWND, is_fullscreen: bool) !void {
        if (self.list.vtable.MarkFullscreenWindow(self.list, hwnd, if (is_fullscreen) TRUE else FALSE) < 0) return error.MarkFullscreenFailed;
    }
};

extern "shell32" fn SHGetKnownFolderPath(
    rfid: *const GUID,
    dwFlags: u32,
    hToken: ?HANDLE,
    ppszPath: *?[*:0]u16,
) callconv(.c) c_long;

pub const FOLDERID_Documents: GUID = .{
    .Data1 = 0xFDD39AD0,
    .Data2 = 0x238F,
    .Data3 = 0x46AF,
    .Data4 = .{ 0xAD, 0xB4, 0x6C, 0x85, 0x48, 0x03, 0x69, 0xC7 },
};

/// Caller frees; backslash-separated, as Windows returns it.
pub fn getKnownFolderPath(allocator: std.mem.Allocator, folder_id: GUID) ![]u8 {
    var path_ptr: ?[*:0]u16 = null;
    const hr = SHGetKnownFolderPath(&folder_id, 0, null, &path_ptr);
    // Freed even on failure, as SHGetKnownFolderPath's contract asks.
    defer CoTaskMemFree(path_ptr);
    if (hr < 0) return error.KnownFolderFailed;
    const path = path_ptr orelse return error.KnownFolderFailed;

    return std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.span(path));
}

/// Monotonic milliseconds since boot, a type of its own so a wall-clock time can't be compared against it by mistake.
pub const Ticks = struct {
    ms: u64 = 0,

    pub fn now() Ticks {
        return .{ .ms = GetTickCount64() };
    }

    /// In ms; 0 if `earlier` is somehow later.
    pub fn elapsedSince(self: Ticks, earlier: Ticks) u64 {
        return self.ms -| earlier.ms;
    }

    pub fn isZero(self: Ticks) bool {
        return self.ms == 0;
    }
};

/// Monotonic microseconds, for timing work too short for Ticks; 0 if the counter can't be read.
pub fn microsecondsNow() u64 {
    var count: i64 = 0;
    var frequency: i64 = 0;
    if (!toBool(QueryPerformanceCounter(&count)) or !toBool(QueryPerformanceFrequency(&frequency)) or frequency <= 0 or count < 0) return 0;
    return @intCast(@divTrunc(@as(i128, count) * std.time.us_per_s, frequency));
}

pub fn toBool(value: BOOL) bool {
    return value != 0;
}

pub fn isWindowVisible(hwnd: HWND) bool {
    return toBool(IsWindowVisible(hwnd));
}

/// The window's drawn frame, without a normal window's invisible resize borders; null if neither DWM nor GetWindowRect can read it.
pub fn visibleWindowRect(hwnd: HWND) ?RECT {
    var rect: RECT = undefined;
    if (DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &rect, @sizeOf(RECT)) == 0) return rect;
    if (toBool(GetWindowRect(hwnd, &rect))) return rect;
    return null;
}

/// Null if the batch failed.
pub fn deferRaiseTopmost(hdwp: HDWP, hwnd: HWND) ?HDWP {
    return DeferWindowPos(hdwp, hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

/// Asks for one WM_MOUSELEAVE when the cursor next leaves `hwnd`; false if it couldn't be armed.
pub fn trackMouseLeave(hwnd: HWND) bool {
    var event: TRACKMOUSEEVENT = .{ .cbSize = @sizeOf(TRACKMOUSEEVENT), .dwFlags = TME_LEAVE, .hwndTrack = hwnd, .dwHoverTime = 0 };
    return toBool(TrackMouseEvent(&event));
}

/// Like trackMouseLeave, for one WM_NCMOUSELEAVE when the cursor leaves `hwnd`'s frame.
pub fn trackFrameMouseLeave(hwnd: HWND) bool {
    var event: TRACKMOUSEEVENT = .{ .cbSize = @sizeOf(TRACKMOUSEEVENT), .dwFlags = TME_LEAVE | TME_NONCLIENT, .hwndTrack = hwnd, .dwHoverTime = 0 };
    return toBool(TrackMouseEvent(&event));
}

pub fn isWindowIconic(hwnd: HWND) bool {
    return toBool(IsIconic(hwnd));
}

pub fn isWindowZoomed(hwnd: HWND) bool {
    return toBool(IsZoomed(hwnd));
}

pub fn isWindow(hwnd: HWND) bool {
    return toBool(IsWindow(hwnd));
}

pub fn hwndToUserData(hwnd: HWND) isize {
    return @as(isize, @bitCast(@intFromPtr(hwnd)));
}

pub fn userDataToHwnd(user_data: isize) ?HWND {
    if (user_data == 0) return null;
    return @ptrFromInt(@as(usize, @bitCast(user_data)));
}

/// The live window whose handle is stored in hwnd's GWLP_USERDATA, or null.
pub fn linkedWindow(hwnd: HWND) ?HWND {
    const linked = userDataToHwnd(GetWindowLongPtrA(hwnd, GWLP_USERDATA)) orelse return null;
    return if (isWindow(linked)) linked else null;
}

/// GET_X_LPARAM: signed, since coordinates left of the primary monitor are negative.
pub fn lparamX(lParam: LPARAM) i32 {
    return @as(i16, @truncate(lParam));
}

/// GET_Y_LPARAM: signed, since coordinates above the primary monitor are negative.
pub fn lparamY(lParam: LPARAM) i32 {
    return @as(i16, @truncate(lParam >> 16));
}

/// `pointer` is any pointer.
pub fn ptrToLparam(pointer: anytype) LPARAM {
    return @as(LPARAM, @bitCast(@intFromPtr(pointer)));
}

pub fn lparamToPtr(comptime T: type, lParam: LPARAM) *T {
    return @ptrFromInt(@as(usize, @bitCast(lParam)));
}

const KEY_DOWN_BIT: c_short = @bitCast(@as(c_ushort, 0x8000));

/// Whether `virtual_key`, a key or mouse button, is held now.
pub fn isKeyDown(virtual_key: c_int) bool {
    return (GetAsyncKeyState(virtual_key) & KEY_DOWN_BIT) != 0;
}

pub fn isCtrlPressed() bool {
    return isKeyDown(VK_CONTROL);
}

pub fn isAltPressed() bool {
    return isKeyDown(VK_MENU);
}

pub fn isShiftPressed() bool {
    return isKeyDown(VK_SHIFT);
}

// No one VK code covers both Win keys.
pub fn isWinPressed() bool {
    return isKeyDown(VK_LWIN) or isKeyDown(VK_RWIN);
}

pub fn getXButton(mouse_data: DWORD) WORD {
    return @truncate(mouse_data >> 16);
}

/// One notch of a mouse wheel, as getWheelDelta reports it.
pub const WHEEL_DELTA = 120;

/// The signed wheel delta in a MSLLHOOKSTRUCT's mouseData high word, in multiples of WHEEL_DELTA, positive scrolling up.
pub fn getWheelDelta(mouse_data: DWORD) i16 {
    return @bitCast(@as(u16, @truncate(mouse_data >> 16)));
}

test "isWebUrl takes http and https links in any case, and nothing else" {
    try std.testing.expect(isWebUrl("https://adashboard.info/intel"));
    try std.testing.expect(isWebUrl("HTTP://example.com"));
    try std.testing.expect(!isWebUrl("opened.cmd"));
    try std.testing.expect(!isWebUrl("file:///C:/Windows/notepad.exe"));
    try std.testing.expect(!isWebUrl("C:\\Windows\\notepad.exe"));
    try std.testing.expect(!isWebUrl("https:"));
}
