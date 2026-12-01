"""Safe full-screen screenshot via winremote-mcp (run on the PC).

Plain Snapshot with defaults (native resolution, quality 75) can exceed
the MCP streamable-http client's 1 MB single-event cap, and the call
then fails outright. This wrapper always caps the width (default 1920)
and quality (default 75), saves the JPEG next to this script, and
prints only timing + byte counts, never image data.

Usage (on the PC, from the winremote install dir):
    venv\\Scripts\\python.exe winremote_snapshot.py [--max-width 1920] [--quality 75] [--out snapshot.jpg]
"""
import argparse
import asyncio
import base64
import json
import pathlib
import time

BASE = pathlib.Path(__file__).resolve().parent


async def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--max-width", type=int, default=1920)
    ap.add_argument("--quality", type=int, default=75)
    ap.add_argument("--out", default="snapshot.jpg")
    args = ap.parse_args()

    from mcp import ClientSession
    from mcp.client.streamable_http import streamable_http_client as streamablehttp_client
    import httpx2 as httpx

    key = (BASE / "auth_key.txt").read_text(encoding="utf-8").strip()
    http_client = httpx.AsyncClient(headers={"Authorization": "Bearer " + key})
    async with streamablehttp_client("http://127.0.0.1:8091/mcp", http_client=http_client) as (read, write):
        async with ClientSession(read, write) as session:
            await session.initialize()
            t0 = time.monotonic()
            r = await session.call_tool("Snapshot", {"max_width": args.max_width, "quality": args.quality})
            dt = round((time.monotonic() - t0) * 1000, 1)
            saved = 0
            for c in r.content:
                data = getattr(c, "data", None)
                if data:
                    raw = base64.b64decode(data)
                    (BASE / args.out).write_bytes(raw)
                    saved = len(raw)
            print(json.dumps({"ms": dt, "jpeg_bytes": saved, "out": args.out,
                              "is_error": getattr(r, "is_error", False)}, ensure_ascii=False))


asyncio.run(main())
