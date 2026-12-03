"""Fast cycling through clients that lag like EVE under heavy load; it prints any focus bounce, which the simulator gives too rarely to assert on."""

import os
import random
import re
import time
from collections import Counter

from harness import KEYEVENTF_KEYUP, VK_F13, TestFailure, check, describe, foreground_hwnd, user32, wait_for

GLOBAL_SETTINGS = {"logLevel": "debug"}
LAG_VARIABLE = "EVE_MAJ_SIM_CLIENT_LAG_MS"
CLIENT_LAG_MS = 400
PRESS_INTERVAL_S = 0.1
PRESS_COUNT = 30
# A second apart over the run and its settling; asked every tick instead, each client got ten or more.
MAX_MINIMIZE_REQUESTS = 3
NAMES = tuple(f"Load Pilot {n}" for n in range(1, 7))
FLUSH_NAME = "NotRunning"
CYCLE = re.compile(r"\[hotkeys\] Cycling \w+ to: (.+?) \(\d+/\d+\)$")
FOCUSED = re.compile(r"\[focus\] Tracked window focused: (.+)$")
MINIMIZED = re.compile(r"\[auto_minimize\] Auto-minimized (.+?) \(inactive \d+ms\)$")


def bounces(log_lines: list[str]) -> list[str]:
    """Each switch after which the client just left took focus back before the next press."""
    found = []
    focused = None
    previous, target, has_landed = None, None, False
    for line in log_lines:
        if cycle := CYCLE.search(line):
            previous, target, has_landed = focused, cycle.group(1), False
            continue
        if not (focus := FOCUSED.search(line)):
            continue
        name = focus.group(1)
        if name == target:
            has_landed = True
        elif has_landed and name == previous:
            found.append(f"{previous} -> {target} -> {previous}")
            target = None
        focused = name
    return found


def flush_log(session):
    """The app buffers info and debug lines until a warning, which a switch to a client that isn't running logs."""
    session.protocol(f"evemajpreview://switch/{FLUSH_NAME}")
    time.sleep(0.5)


def press_mid_switch(session, virtual_key: int):
    """Like session.press, but also while no window has focus, as happens while a lagging client takes it."""
    hwnd = foreground_hwnd()
    if hwnd and session.foreground_client() is None:
        raise TestFailure(f"Refused to press a key outside the test windows; focus is on {describe(hwnd)}")
    user32.keybd_event(virtual_key, 0, 0, None)
    user32.keybd_event(virtual_key, 0, KEYEVENTF_KEYUP, None)


def cycle_fast(session, profile: dict) -> Counter:
    """How many times each client was asked to minimize while cycling."""
    os.environ[LAG_VARIABLE] = str(CLIENT_LAG_MS)
    try:
        session.use({"hotkeyGroups": [{"name": "Load", "characters": list(NAMES), "forwardKey": f"0x{VK_F13:02X}"}], **profile})
        session.start_clients(*NAMES)
    finally:
        del os.environ[LAG_VARIABLE]
    session.wait_for_thumbnails(set(NAMES))
    # Not a switch to a chosen client: under this lag, that one switch can outlast its wait.
    wait_for("a test client in front", lambda: session.foreground_client() is not None)
    flush_log(session)
    first_line = len(session.log_text().splitlines())
    for _ in range(PRESS_COUNT):
        press_mid_switch(session, VK_F13)
        time.sleep(PRESS_INTERVAL_S)
    # Long enough for every late activation the lag holds back to land.
    time.sleep(2.0)
    flush_log(session)
    lines = session.log_text().splitlines()[first_line:]
    cycles = sum(1 for line in lines if CYCLE.search(line))
    minimizes = Counter(match.group(1) for line in lines if (match := MINIMIZED.search(line)))
    print(f"    {cycles} cycles, bounces: {bounces(lines)}, minimize requests: {dict(sorted(minimizes.items()))}")
    check(cycles > PRESS_COUNT // 2, f"only {cycles} of {PRESS_COUNT} presses cycled; log: {session.log_lines('hotkey', 'focus')[-12:]}")
    return minimizes


def test_a_lagging_client_is_asked_to_minimize_about_once_a_second_not_every_tick(session):
    minimizes = cycle_fast(session, {"autoMinimize": {"enabled": True, "delayMs": 1000}})
    check(bool(minimizes) and max(minimizes.values()) <= MAX_MINIMIZE_REQUESTS, f"minimize requests per client: {dict(minimizes)}")


LONG_RUN_CYCLES = 1000
# Unbound, so the hook passes it to the client in front, like a hotkey pressed in the game.
GAME_KEY = 0x70
# Half the clients lag more than the others, as clients in busier systems do.
LONG_RUN_LAGS_MS = (100, 400, 100, 400, 100, 400)


def returns_before_landing(log_lines: list[str]) -> list[str]:
    """Each switch after which the client just left took focus back before the new one took it."""
    found = []
    focused, previous, target = None, None, None
    for line in log_lines:
        if cycle := CYCLE.search(line):
            previous, target = focused, cycle.group(1)
            continue
        if not (focus := FOCUSED.search(line)):
            continue
        name = focus.group(1)
        if target is not None and name == previous and name != target:
            found.append(f"{previous} -> {target} -> {previous}")
            target = None
        elif name == target:
            target = None
        focused = name
    return found


def test_a_long_cycling_run_with_game_keys_counts_switch_backs(session):
    session.use({"hotkeyGroups": [{"name": "Load", "characters": list(NAMES), "forwardKey": f"0x{VK_F13:02X}"}],
                 "interaction": {"blockFocusStealing": True}})
    try:
        for name, lag_ms in zip(NAMES, LONG_RUN_LAGS_MS):
            os.environ[LAG_VARIABLE] = str(lag_ms)
            session.start_client(name)
    finally:
        del os.environ[LAG_VARIABLE]
    session.wait_for_thumbnails(set(NAMES))
    wait_for("a test client in front", lambda: session.foreground_client() is not None)
    flush_log(session)
    first_line = len(session.log_text().splitlines())
    rng = random.Random(3)
    for _ in range(LONG_RUN_CYCLES):
        press_mid_switch(session, VK_F13)
        time.sleep(rng.uniform(0.08, 0.2))
        press_mid_switch(session, GAME_KEY)
        time.sleep(rng.uniform(0.08, 0.2))
    time.sleep(2.0)
    flush_log(session)
    lines = session.log_text().splitlines()[first_line:]
    cycles = sum(1 for line in lines if CYCLE.search(line))
    early = returns_before_landing(lines)
    late = bounces(lines)
    print(f"    {cycles} cycles: {len(early)} switch-backs before the new client took focus, {len(late)} after it")
    for found in (early + late)[:20]:
        print(f"        {found}")
    check(cycles > LONG_RUN_CYCLES // 2, f"only {cycles} of {LONG_RUN_CYCLES} presses cycled")
