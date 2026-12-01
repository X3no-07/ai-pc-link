"""WinRemote MCP server launcher (no console window).

Reads nothing secret from the command line: the auth key lives in
winremote.toml next to this file ([server] auth_key) and the server is
started with --config, so the key never shows up in the process list.
If port 8091 is already listening, exits quietly so a second copy
never starts.
"""
import os
import socket
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PORT = 8091


def port_open():
    s = socket.socket()
    s.settimeout(2)
    try:
        s.connect(("127.0.0.1", PORT))
        return True
    except OSError:
        return False
    finally:
        s.close()


if port_open():
    sys.exit(0)

exe = os.path.join(HERE, "venv", "Scripts", "winremote-mcp.exe")
cfg = os.path.join(HERE, "winremote.toml")
log = open(os.path.join(HERE, "server.log"), "ab")
try:
    subprocess.run(
        [exe, "--transport", "streamable-http",
         "--config", cfg],
        stdout=log, stderr=subprocess.STDOUT,
        creationflags=subprocess.CREATE_NO_WINDOW,
    )
finally:
    log.close()
