# -*- coding: utf-8 -*-
"""Windowless replacement for .cmd wrappers that redirected output to a log.

Usage: pythonw run_with_log.py <log_path> <script.py> [args...]

Why this exists: a scheduled task that runs ``.cmd`` (or ``python.exe``)
shows a black console window on the desktop. Running the script with
``pythonw.exe`` hides the window, but then ``>> log.txt`` redirection
in a .cmd file is gone. This script keeps the log: it launches the
target script with CREATE_NO_WINDOW and appends its stdout/stderr
to the log file.

Do NOT use this (or pythonw) for a long-running HTTP / MCP server:
pythonw has no stdout/stderr, and servers like uvicorn can die
silently in that environment. For servers, use the wscript + .vbs
chain described in the README instead.
"""
import os
import subprocess
import sys

CREATE_NO_WINDOW = 0x08000000


def find_pythonw():
    """pythonw.exe sitting next to the interpreter running this file."""
    exe = sys.executable
    if exe.lower().endswith("python.exe"):
        candidate = exe[: -len("python.exe")] + "pythonw.exe"
        if os.path.exists(candidate):
            return candidate
    # Fall back to the same interpreter; CREATE_NO_WINDOW still hides it.
    return exe


def main():
    if len(sys.argv) < 3:
        print("Usage: pythonw run_with_log.py <log_path> <script.py> [args...]",
              file=sys.stderr)
        return 2
    log_path, script, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
    os.makedirs(os.path.dirname(os.path.abspath(log_path)), exist_ok=True)
    with open(log_path, "a", encoding="utf-8", errors="replace") as log:
        subprocess.run([find_pythonw(), script] + rest, stdout=log,
                       stderr=subprocess.STDOUT,
                       creationflags=CREATE_NO_WINDOW)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
