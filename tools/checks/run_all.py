"""Runs every checker that gates a push, and prints the output of those that fail.

Usage, from anywhere in the repo:
    python tools/checks/run_all.py

duplicates.py gates only on stale allowlist entries: its matches are for review. The benchmark's tests run too, on Windows. The Linux app is type-checked, as nothing else built on Windows compiles it; --no-build skips that, for CI, whose Linux job builds the app. The exit code is 1 if any checker failed.
"""
import argparse
import os
import subprocess
import sys

from shared import CHECKS, REPO

# Each checker with the arguments it gates with.
GATES = (("style_check",), ("config_docs",), ("dead_code",), ("import_cycles",), ("lang_keys",), ("stale_refs",), ("knots_patches",), ("duplicates", "--stale"))
LINUX_CHECK = ("zig", "build", "check", "-Dtarget=x86_64-linux-gnu")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--no-build", action="store_true", help="skip type-checking the Linux app")
    options = parser.parse_args()
    sys.stdout.reconfigure(errors="replace")
    # Piped, a child would write in the console's code page; findings quote source text, which can be any Unicode.
    environment = {**os.environ, "PYTHONIOENCODING": "utf-8"}
    gates = [(name, [sys.executable, os.path.join(CHECKS, name + ".py"), *arguments], environment) for name, *arguments in GATES]
    if not options.no_build:
        # The check still asks pkg-config about libraries it never links: a missing pkg-config is skipped quietly, a broken one (Strawberry Perl's) prints errors.
        gates.append(("linux_check", LINUX_CHECK, {**environment, "PKG_CONFIG": "pkg-config-absent"}))
    # The benchmark, which runs on Windows alone, deletes logs and settings, so what it must never delete is checked too.
    if sys.platform == "win32":
        gates.append(("benchmark_tests", (sys.executable, "-m", "unittest", "discover", "-s", os.path.join("tools", "benchmark")), environment))
    failed = []
    for name, command, gate_environment in gates:
        result = subprocess.run(command, cwd=REPO, capture_output=True, encoding="utf-8", errors="replace", env=gate_environment)
        if result.returncode == 0:
            print(f"{name}: ok")
            continue
        failed.append(name)
        print(f"{name}: failed")
        print(result.stdout + result.stderr, end="")
    sys.stdout.flush()
    if failed:
        print(f"Failed: {', '.join(failed)}", file=sys.stderr)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
