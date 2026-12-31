"""What the benchmark asks of Windows: processes and their CPU, windows, screenshots and facts about the PC."""

import ctypes
import os
import struct
import time
import uuid
import winreg
import zlib
from ctypes import wintypes
from dataclasses import dataclass
from pathlib import Path

WM_CLOSE = 0x0010
WM_COMMAND = 0x0111
SW_MINIMIZE = 6
GWL_STYLE = -16
MINIMIZABLE = 0x00C00000 | 0x00020000  # WS_CAPTION and WS_MINIMIZEBOX
VK_MENU = 0x12
KEYEVENTF_KEYUP = 0x0002
SRCCOPY = 0x00CC0020
CAPTUREBLT = 0x40000000
STATUS_INFO_LENGTH_MISMATCH = 0xC0000004
SYSTEM_PROCESS_INFORMATION = 5
FOLDERID_DOCUMENTS = uuid.UUID("FDD39AD0-238F-46AF-ADB4-6C85480369C7")

kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
ntdll = ctypes.WinDLL("ntdll")
user32 = ctypes.WinDLL("user32", use_last_error=True)
gdi32 = ctypes.WinDLL("gdi32")
shell32 = ctypes.WinDLL("shell32")
ole32 = ctypes.WinDLL("ole32")
version = ctypes.WinDLL("version")

ULONGLONG_POINTER = ctypes.POINTER(ctypes.c_ulonglong)
WNDENUMPROC = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)

ntdll.NtQuerySystemInformation.restype = ctypes.c_long
ntdll.NtQuerySystemInformation.argtypes = [ctypes.c_ulong, ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong)]
kernel32.GetCurrentThread.restype = wintypes.HANDLE
kernel32.QueryThreadCycleTime.argtypes = [wintypes.HANDLE, ULONGLONG_POINTER]
kernel32.GetSystemTimes.argtypes = [ULONGLONG_POINTER] * 3
kernel32.SetThreadExecutionState.argtypes = [ctypes.c_ulong]
user32.EnumWindows.argtypes = [WNDENUMPROC, wintypes.LPARAM]
user32.GetClassNameW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
user32.GetWindowTextW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
user32.GetWindowThreadProcessId.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.DWORD)]
user32.GetWindowThreadProcessId.restype = wintypes.DWORD
user32.IsWindowVisible.argtypes = [wintypes.HWND]
user32.IsIconic.argtypes = [wintypes.HWND]
user32.GetWindowRect.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.RECT)]
user32.GetDpiForWindow.argtypes = [wintypes.HWND]
user32.PostMessageW.argtypes = [wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM]
user32.ShowWindow.argtypes = [wintypes.HWND, ctypes.c_int]
user32.SetForegroundWindow.argtypes = [wintypes.HWND]
user32.GetForegroundWindow.restype = wintypes.HWND
user32.BringWindowToTop.argtypes = [wintypes.HWND]
user32.AttachThreadInput.argtypes = [wintypes.DWORD, wintypes.DWORD, wintypes.BOOL]
user32.keybd_event.argtypes = [wintypes.BYTE, wintypes.BYTE, wintypes.DWORD, ctypes.c_void_p]
user32.GetDC.argtypes = [wintypes.HWND]
user32.GetDC.restype = wintypes.HDC
user32.ReleaseDC.argtypes = [wintypes.HWND, wintypes.HDC]
user32.SetProcessDpiAwarenessContext.argtypes = [ctypes.c_void_p]
gdi32.CreateCompatibleDC.argtypes = [wintypes.HDC]
gdi32.CreateCompatibleDC.restype = wintypes.HDC
gdi32.CreateCompatibleBitmap.argtypes = [wintypes.HDC, ctypes.c_int, ctypes.c_int]
gdi32.CreateCompatibleBitmap.restype = wintypes.HBITMAP
gdi32.SelectObject.argtypes = [wintypes.HDC, wintypes.HGDIOBJ]
gdi32.SelectObject.restype = wintypes.HGDIOBJ
gdi32.BitBlt.argtypes = [wintypes.HDC, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, wintypes.HDC, ctypes.c_int, ctypes.c_int, wintypes.DWORD]
gdi32.GetDIBits.argtypes = [wintypes.HDC, wintypes.HBITMAP, wintypes.UINT, wintypes.UINT, ctypes.c_void_p, ctypes.c_void_p, wintypes.UINT]
gdi32.DeleteObject.argtypes = [wintypes.HGDIOBJ]
gdi32.DeleteDC.argtypes = [wintypes.HDC]
shell32.SHGetKnownFolderPath.argtypes = [ctypes.c_char_p, wintypes.DWORD, wintypes.HANDLE, ctypes.POINTER(ctypes.c_void_p)]
shell32.SHGetKnownFolderPath.restype = ctypes.c_long
ole32.CoTaskMemFree.argtypes = [ctypes.c_void_p]
version.GetFileVersionInfoSizeW.argtypes = [wintypes.LPCWSTR, ctypes.POINTER(wintypes.DWORD)]
version.GetFileVersionInfoW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, ctypes.c_void_p]
version.VerQueryValueW.argtypes = [ctypes.c_void_p, wintypes.LPCWSTR, ctypes.POINTER(ctypes.c_void_p), ctypes.POINTER(wintypes.UINT)]

# Per-monitor aware, so window sizes are in physical pixels.
user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))


@dataclass(frozen=True)
class Process:
    pid: int
    parent: int
    name: str
    created: int
    cycles: int
    switches: int
    threads: int
    private_bytes: int

    @property
    def key(self) -> tuple[int, int]:
        """Windows reuses process IDs, so a process is its ID and when it started."""
        return self.pid, self.created


def processes() -> dict[int, Process]:
    size = 1 << 21
    while True:
        buffer = ctypes.create_string_buffer(size)
        needed = ctypes.c_ulong()
        status = ntdll.NtQuerySystemInformation(SYSTEM_PROCESS_INFORMATION, buffer, size, ctypes.byref(needed)) & 0xFFFFFFFF
        if status == STATUS_INFO_LENGTH_MISMATCH:
            size = max(size * 2, needed.value + 65536)
            continue
        if status != 0:
            raise OSError(f"NtQuerySystemInformation failed: {status:#x}")
        break
    raw, base = buffer.raw, ctypes.addressof(buffer)
    found, offset = {}, 0
    while True:
        next_offset, thread_count = struct.unpack_from("<II", raw, offset)
        cycles, created = struct.unpack_from("<Qq", raw, offset + 0x18)
        name_length, = struct.unpack_from("<H", raw, offset + 0x38)
        name_pointer, = struct.unpack_from("<Q", raw, offset + 0x40)
        pid, parent = struct.unpack_from("<QQ", raw, offset + 0x50)
        private_bytes, = struct.unpack_from("<Q", raw, offset + 0xC8)
        name = ""
        if name_pointer and name_length:
            start = name_pointer - base
            name = raw[start:start + name_length].decode("utf-16-le", errors="replace")
        switches = sum(struct.unpack_from("<I", raw, offset + 0x100 + index * 0x50 + 0x40)[0] for index in range(thread_count))
        found[pid] = Process(pid, parent, name, created, cycles, switches, thread_count, private_bytes)
        if next_offset == 0:
            return found
        offset += next_offset


def process_tree(everything: dict[int, Process], root: int) -> dict[int, Process]:
    """`root` and what it started, directly or not; empty once it has exited."""
    if root not in everything:
        return {}
    members = {root: everything[root]}
    grew = True
    while grew:
        grew = False
        for pid, process in everything.items():
            parent = members.get(process.parent)
            # An older process whose parent's ID was reused isn't a child.
            if pid not in members and parent and process.created >= parent.created:
                members[pid] = process
                grew = True
    return members


def system_busy_ms() -> float:
    idle, kernel, user = ctypes.c_ulonglong(), ctypes.c_ulonglong(), ctypes.c_ulonglong()
    kernel32.GetSystemTimes(ctypes.byref(idle), ctypes.byref(kernel), ctypes.byref(user))
    return (kernel.value + user.value - idle.value) / 1e4


def cycles_per_second() -> float:
    """What a fully busy thread is charged, to turn cycles into time."""
    best, thread = 0.0, kernel32.GetCurrentThread()
    for _ in range(3):
        first, second = ctypes.c_ulonglong(), ctypes.c_ulonglong()
        kernel32.QueryThreadCycleTime(thread, ctypes.byref(first))
        start = time.perf_counter()
        while time.perf_counter() - start < 0.7:
            pass
        kernel32.QueryThreadCycleTime(thread, ctypes.byref(second))
        best = max(best, (second.value - first.value) / (time.perf_counter() - start))
    return best


@dataclass(frozen=True)
class Window:
    hwnd: int
    class_name: str
    title: str
    pid: int
    is_minimized: bool
    # Has a title bar with a minimise button.
    can_minimize: bool
    width: int
    height: int
    dpi: int


def visible_windows() -> list[Window]:
    handles: list[int] = []
    user32.EnumWindows(WNDENUMPROC(lambda hwnd, _lparam: handles.append(hwnd) or True), 0)
    windows = []
    for hwnd in handles:
        if not user32.IsWindowVisible(hwnd):
            continue
        text = ctypes.create_unicode_buffer(256)
        user32.GetClassNameW(hwnd, text, 256)
        class_name = text.value
        text.value = ""
        user32.GetWindowTextW(hwnd, text, 256)
        pid, rect = wintypes.DWORD(), wintypes.RECT()
        user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
        user32.GetWindowRect(hwnd, ctypes.byref(rect))
        can_minimize = user32.GetWindowLongW(hwnd, GWL_STYLE) & MINIMIZABLE == MINIMIZABLE
        windows.append(Window(hwnd, class_name, text.value, pid.value, bool(user32.IsIconic(hwnd)), can_minimize,
                              rect.right - rect.left, rect.bottom - rect.top, user32.GetDpiForWindow(hwnd) or 96))
    return windows


def close_window(hwnd: int):
    user32.PostMessageW(hwnd, WM_CLOSE, 0, 0)


def answer_dialog(hwnd: int, command: int):
    user32.PostMessageW(hwnd, WM_COMMAND, command, 0)


def minimize_window(hwnd: int):
    user32.ShowWindow(hwnd, SW_MINIMIZE)


def bring_forward(hwnd: int) -> bool:
    """Whether the window came to the front."""
    # Windows lets a process that just sent a key change the foreground window.
    user32.keybd_event(VK_MENU, 0, 0, None)
    user32.keybd_event(VK_MENU, 0, KEYEVENTF_KEYUP, None)
    user32.SetForegroundWindow(hwnd)
    time.sleep(0.05)
    if user32.GetForegroundWindow() == hwnd:
        return True
    front_thread = user32.GetWindowThreadProcessId(user32.GetForegroundWindow(), None)
    own_thread = kernel32.GetCurrentThreadId()
    user32.AttachThreadInput(own_thread, front_thread, True)
    user32.BringWindowToTop(hwnd)
    user32.SetForegroundWindow(hwnd)
    user32.AttachThreadInput(own_thread, front_thread, False)
    time.sleep(0.05)
    return user32.GetForegroundWindow() == hwnd


def screenshot(path: Path):
    """The whole desktop, as a PNG."""
    left, top, width, height = (user32.GetSystemMetrics(index) for index in (76, 77, 78, 79))
    screen = user32.GetDC(None)
    memory = gdi32.CreateCompatibleDC(screen)
    bitmap = gdi32.CreateCompatibleBitmap(screen, width, height)
    previous = gdi32.SelectObject(memory, bitmap)
    gdi32.BitBlt(memory, 0, 0, width, height, screen, left, top, SRCCOPY | CAPTUREBLT)
    gdi32.SelectObject(memory, previous)
    header = ctypes.create_string_buffer(struct.pack("<IiiHHIIiiII", 40, width, -height, 1, 32, 0, 0, 0, 0, 0, 0))
    pixels = ctypes.create_string_buffer(width * height * 4)
    gdi32.GetDIBits(memory, bitmap, 0, height, pixels, header, 0)
    gdi32.DeleteObject(bitmap)
    gdi32.DeleteDC(memory)
    user32.ReleaseDC(None, screen)
    blue_first = pixels.raw
    colours = bytearray(width * height * 3)
    for channel in range(3):
        colours[channel::3] = blue_first[2 - channel::4]
    rows = b"".join(b"\0" + colours[y * width * 3:(y + 1) * width * 3] for y in range(height))

    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                     + chunk(b"IDAT", zlib.compress(rows, 6)) + chunk(b"IEND", b""))


def documents_folder() -> Path:
    """Where Windows says Documents is, which OneDrive may have moved."""
    pointer = ctypes.c_void_p()
    status = shell32.SHGetKnownFolderPath(FOLDERID_DOCUMENTS.bytes_le, 0, None, ctypes.byref(pointer))
    if status != 0:
        raise OSError(f"SHGetKnownFolderPath failed: {status & 0xFFFFFFFF:#x}")
    folder = ctypes.wstring_at(pointer.value)
    ole32.CoTaskMemFree(pointer)
    return Path(folder)


def file_version(path: Path) -> str:
    """The version in an exe's properties, without a zero fourth part; empty when it has none."""
    size = version.GetFileVersionInfoSizeW(str(path), None)
    if size == 0:
        return ""
    data = ctypes.create_string_buffer(size)
    value, length = ctypes.c_void_p(), wintypes.UINT()
    if not version.GetFileVersionInfoW(str(path), 0, size, data) or not version.VerQueryValueW(data, "\\", ctypes.byref(value), ctypes.byref(length)):
        return ""
    high, low = struct.unpack_from("<II", ctypes.string_at(value.value, length.value), 8)
    parts = [high >> 16, high & 0xFFFF, low >> 16, low & 0xFFFF]
    if parts[-1] == 0:
        parts.pop()
    return "" if not any(parts) else ".".join(map(str, parts))


def keep_awake(is_on: bool):
    """Holds off sleep and the display turning off, which would change what is measured."""
    kernel32.SetThreadExecutionState(0x80000000 | (0x3 if is_on else 0))


def is_on_battery() -> bool:
    status = ctypes.create_string_buffer(12)
    return bool(kernel32.GetSystemPowerStatus(status)) and status.raw[0] == 0


def registry_value(key: str, name: str) -> str:
    try:
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, key) as handle:
            return str(winreg.QueryValueEx(handle, name)[0]).strip()
    except OSError:
        return ""


def machine() -> dict[str, str]:
    """What a reader needs to judge the figures; nothing that names the PC or its user."""
    build = int(registry_value(r"SOFTWARE\Microsoft\Windows NT\CurrentVersion", "CurrentBuildNumber") or 0)
    release = registry_value(r"SOFTWARE\Microsoft\Windows NT\CurrentVersion", "DisplayVersion")
    model = registry_value(r"HARDWARE\DESCRIPTION\System\BIOS", "SystemProductName").lower()
    processor = registry_value(r"HARDWARE\DESCRIPTION\System\CentralProcessor\0", "ProcessorNameString")
    device = ctypes.create_string_buffer(840)
    struct.pack_into("<I", device, 0, 840)
    user32.EnumDisplayDevicesW(None, 0, device, 0)
    graphics = device.raw[4 + 64:4 + 64 + 256].decode("utf-16-le").split("\0", 1)[0]
    return {
        "processor": f"{processor}, {os.cpu_count()} threads",
        "windows": f"Windows {11 if build >= 22000 else 10} {release} (build {build})",
        "graphics": graphics,
        "desktop": f"{user32.GetSystemMetrics(78)}x{user32.GetSystemMetrics(79)}, {user32.GetSystemMetrics(80)} monitor(s)",
        "is virtual machine": "yes" if any(word in model for word in ("virtual", "vmware", "kvm")) else "no",
    }
