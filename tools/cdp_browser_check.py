#!/usr/bin/env python3
"""cdp_browser_check.py -- say which Chromium process stops answering: the browser or the renderer.

    tools/cdp_browser_check.py [--port 9777] [--timeout 6]

Why: `tools/cdp_probe.py` attached to the launcher's login page and got *nothing* back --
no request events, no exception, no `Runtime.evaluate` reply. That is either a wedged
renderer main thread or a wedged **browser-process UI thread** (the `/json` HTTP endpoints
are served by the IO thread, so they answer even when the UI thread is stuck, and every
CDP command is dispatched *from* the UI thread). This script separates the two with three
commands that need nothing but the browser process:

    Browser.getVersion   browser-process UI thread
    Target.getTargets    browser-process UI thread
    Storage.reportCookieMetrics?  (not used)
and then, for the page target, `Runtime.evaluate` with a short deadline.

Reading it:
    browser answers, page does not  -> the renderer for that view is idle/unresponsive
    browser does not answer         -> the coreapp's main process is stuck, which is the
                                      shape every blank-login capture shows (frozen window,
                                      unclickable, dxvk HUD FPS 0.0)
"""
import argparse
import json
import sys
import urllib.request

try:
    import websocket
except ImportError:
    sys.exit("no websocket client: use ~/Games/mabinogi/.venv-cdp/bin/python")


def call(ws, method, timeout, **params):
    ws.settimeout(timeout)
    ws.send(json.dumps({"id": 1, "method": method, "params": params}))
    while True:
        msg = json.loads(ws.recv())
        if msg.get("id") == 1:
            if "error" in msg:
                return f"error {msg['error'].get('code')} {msg['error'].get('message')}"
            return "ok " + json.dumps(msg.get("result", {}))[:120]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=9777)
    ap.add_argument("--timeout", type=int, default=6)
    a = ap.parse_args()

    with urllib.request.urlopen(f"http://127.0.0.1:{a.port}/json/version", timeout=5) as r:
        info = json.load(r)
    bws = info["webSocketDebuggerUrl"]
    print(f"  browser   {info.get('Browser')}  ws {bws}")
    with urllib.request.urlopen(f"http://127.0.0.1:{a.port}/json/list", timeout=5) as r:
        ts = json.load(r)
    for t in ts:
        print(f"  target    {t.get('type'):7} {(t.get('url') or '')[:70]}")

    ws = websocket.create_connection(bws, timeout=a.timeout + 4, suppress_origin=True)
    for m in ("Browser.getVersion", "Target.getTargets"):
        try:
            print(f"  {m:20} {call(ws, m, a.timeout)}")
        except Exception as e:
            print(f"  {m:20} NO ANSWER ({type(e).__name__}) -- browser-process UI thread stuck")
    ws.close()

    page = next((t for t in ts if t.get("type") == "page" and "login" in t.get("url", "")),
                next((t for t in ts if t.get("type") == "page"), None))
    if not page:
        sys.exit("  no page target")
    print(f"  page      {page['url'][:70]}")
    pws = websocket.create_connection(page["webSocketDebuggerUrl"], timeout=a.timeout + 4,
                                      suppress_origin=True)
    for m, kw in (("Runtime.evaluate", dict(expression="1+1", returnByValue=True)),
                  ("Page.getNavigationHistory", {}),
                  ("Page.captureScreenshot", dict(format="jpeg"))):
        try:
            print(f"  {m:26} {call(pws, m, a.timeout, **kw)}")
        except Exception as e:
            print(f"  {m:26} NO ANSWER ({type(e).__name__}) -- that renderer is not servicing CDP")
    pws.close()


if __name__ == "__main__":
    main()
