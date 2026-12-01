"""Rotate the winremote auth key (run on the PC only, key never leaves it).

- New key -> auth_key.txt (test clients read it from here)
- winremote.toml [server] auth_key/host/port (the server reads it via
  --config, so the key never appears on any process command line)
- File ACL: SYSTEM + Administrators full, the current user read-only.
  Only Administrators is NOT enough: a non-elevated process runs with a
  filtered token, and the Administrators SID in it is deny-only, so the
  server itself could not read its own key file. Grant the user explicitly.
"""
import os
import secrets
import subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
key = secrets.token_urlsafe(24)
with open(os.path.join(HERE, "auth_key.txt"), "w", encoding="utf-8") as f:
    f.write(key)
with open(os.path.join(HERE, "winremote.toml"), "w", encoding="utf-8") as f:
    f.write('[server]\nhost = "127.0.0.1"\nport = 8091\n')
    f.write('auth_key = "' + key + '"\n')
user = os.environ.get("USERNAME", "")
for name in ("auth_key.txt", "winremote.toml"):
    p = os.path.join(HERE, name)
    args = ["icacls", p, "/inheritance:r", "/grant:r",
            "BUILTIN\\Administrators:(F)", "NT AUTHORITY\\SYSTEM:(F)"]
    if user:
        args.append(user + ":(R)")
    subprocess.run(args, capture_output=True)
print("rotated; key length:", len(key))
