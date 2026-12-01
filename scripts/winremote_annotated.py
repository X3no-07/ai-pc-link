"""Test winremote-mcp AnnotatedSnapshot (run on the PC).

AnnotatedSnapshot is winremote's answer to "click a UI element by name":
it returns the screenshot with numbered boxes over detected elements
plus their coordinates, so a click can follow by x/y. This test proves
it works within the 1 MB event cap (max_width 1920, quality 75) and
records timing + byte counts + how many elements came back.

Usage (on the PC, from the winremote install dir):
    venv\\Scripts\\python.exe winremote_annotated.py
"""
import asyncio
import base64
import json
import pathlib
import time

BASE = pathlib.Path(__file__).resolve().parent


async def main():
    from mcp import ClientSession
    from mcp.client.streamable_http import streamable_http_client as streamablehttp_client
    import httpx2 as httpx

    key = (BASE / "auth_key.txt").read_text(encoding="utf-8").strip()
    http_client = httpx.AsyncClient(headers={"Authorization": "Bearer " + key})
    out = {}
    async with streamablehttp_client("http://127.0.0.1:8091/mcp", http_client=http_client) as (read, write):
        async with ClientSession(read, write) as session:
            await session.initialize()
            t0 = time.monotonic()
            try:
                r = await session.call_tool("AnnotatedSnapshot", {"max_width": 1920, "quality": 75})
                dt = round((time.monotonic() - t0) * 1000, 1)
                texts, jpeg = [], 0
                for c in r.content:
                    if getattr(c, "type", "") == "text" and getattr(c, "text", ""):
                        texts.append(c.text)
                    data = getattr(c, "data", None)
                    if data:
                        raw = base64.b64decode(data)
                        (BASE / "annotated.jpg").write_bytes(raw)
                        jpeg = len(raw)
                out = {"ms": dt, "jpeg_bytes": jpeg, "is_error": getattr(r, "is_error", False),
                       "text_chars": sum(len(t) for t in texts),
                       "elements_text_preview": (texts[0][:600] if texts else "")}
            except Exception as e:  # noqa: BLE001 - report, don't crash
                out = {"ms": round((time.monotonic() - t0) * 1000, 1), "error": str(e)[:300]}
    (BASE / "annotated_result.json").write_text(json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps(out, ensure_ascii=False))


asyncio.run(main())
