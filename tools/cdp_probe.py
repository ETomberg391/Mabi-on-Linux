#!/usr/bin/env python3
"""cdp_probe.py -- ask the launcher's own Chromium why its page is empty.

    tools/cdp_probe.py [--port 9777] [--no-reload] [--wait 25]

Why: the login page is a remote React app (`https://nxl.nxfs.nexon.com/nxl/login`
-> `<div id="root"></div>` plus two chunks). A blank window therefore means either
a request failed, a script threw, or the DOM is there but the compositor never drew
it. Only the renderer itself knows which, and the coreapp already opens Chrome's
remote-debugging port (the prefix writes `AppData/Roaming/NexonLauncher/DevToolsActivePort`,
first line = port), so the answer is one CDP session away.

The probe reloads the frame with Network/Runtime/Log enabled, so every request,
response status, load failure, console line and uncaught exception of one complete
page load is captured, then the DOM state is read back.

Needs the websocket client (`python3 -m venv .venv-cdp && .venv-cdp/bin/pip install
websocket-client`, then run this with that interpreter). Dev-side tool: nothing in
the shipped scripts needs Python.
"""
import argparse
import json
import sys
import urllib.request

try:
    import websocket
except ImportError:
    sys.exit("no websocket client: python3 -m venv .venv-cdp && "
             ".venv-cdp/bin/pip install websocket-client, then rerun with that python")


def targets(port):
    with urllib.request.urlopen(f"http://127.0.0.1:{port}/json/list", timeout=5) as r:
        return json.load(r)


def pick(ts):
    pages = [t for t in ts if t.get("type") == "page"]
    for t in pages:
        if "login" in t.get("url", ""):
            return t
    return pages[0] if pages else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=9777)
    ap.add_argument("--wait", type=int, default=25)
    ap.add_argument("--no-reload", action="store_true")
    a = ap.parse_args()

    ts = targets(a.port)
    t = pick(ts)
    if not t:
        sys.exit(f"no page target on :{a.port}; targets: "
                 f"{[(x.get('type'), x.get('url')[:60]) for x in ts]}")
    print(f"target  {t.get('type')}  {t.get('url')}")
    print(f"title   {t.get('title')!r}")

    ws = websocket.create_connection(t["webSocketDebuggerUrl"], timeout=a.wait + 10,
                                     suppress_origin=True, max_size=64 * 1024 * 1024)
    nid = 0

    def send(method, **params):
        nonlocal nid
        nid += 1
        ws.send(json.dumps({"id": nid, "method": method, "params": params}))
        return nid

    reqs, fails, bad, cons, excs, frames = {}, {}, {}, [], [], []
    ids = {}

    def note(s):
        print(f"  {s}", flush=True)

    for m in ("Network.enable", "Page.enable", "Runtime.enable", "Log.enable"):
        send(m)
    if not a.no_reload:
        send("Page.reload", ignoreCache=True)

    ws.settimeout(a.wait)
    try:
        while True:
            msg = json.loads(ws.recv())
            if "method" not in msg:
                continue
            p, m = msg.get("params", {}), msg["method"]
            if m == "Network.requestWillBeSent":
                reqs[p["requestId"]] = (p["request"]["url"], p["request"]["method"],
                                        p.get("type", ""))
            elif m == "Network.responseReceived":
                u, meth, typ = reqs.get(p["requestId"], ("?", "?", ""))
                r = p["response"]
                if r.get("status", 0) >= 400:
                    bad.append((r["status"], r.get("mimeType", ""), u[:150]))
            elif m == "Network.loadingFailed":
                u, meth, typ = reqs.get(p["requestId"], ("?", "?", ""))
                if not p.get("canceled"):
                    fails.append((p.get("errorText", ""), p.get("blockedReason", ""), u[:150]))
            elif m == "Runtime.exceptionThrown":
                d = p["exceptionDetails"]
                excs.append((d.get("text", ""), (d.get("exception") or {}).get("value")
                             or d.get("exception", {}).get("description", ""),
                             d.get("url", "")[:120], d.get("lineNumber", "")))
            elif m == "Runtime.consoleAPICalled" and p.get("type") in ("error", "warning"):
                cons.append((p["type"], " ".join(str(x.get("value", x.get("description", "")))
                                                 for x in p.get("args", []))[:300]))
            elif m == "Page.frameNavigated" and not p.get("frame", {}).get("parentId"):
                frames.append(p["frame"]["url"])
            elif m == "Log.entryAdded" and p["entry"].get("level") == "error":
                cons.append(("log." + str(p["entry"].get("source", "")),
                             p["entry"].get("text", "")[:300]))
    except Exception:
        pass

    def ev(expr):
        i = send("Runtime.evaluate", expression=expr, returnByValue=True)
        while True:
            msg = json.loads(ws.recv())
            if msg.get("id") == i:
                return (msg.get("result", {}).get("result", {})
                        .get("value", msg.get("result", {}).get("exceptionDetails", {}).get("text")))

    print("\n=== navigation ===")
    for u in frames:
        note(f"frame -> {u}")
    print("\n=== failed requests ===")
    for e, b, u in fails or []:
        note(f"{e} {b} {u}")
    if not fails:
        note("none")
    print("\n=== responses >= 400 ===")
    for s, mt, u in bad or []:
        note(f"{s} {mt} {u}")
    if not bad:
        note("none")
    print("\n=== exceptions ===")
    for x in excs or []:
        note(str(x)[:400])
    if not excs:
        note("none")
    print("\n=== console error/warning ===")
    for ty, txt in cons[:25]:
        note(f"{ty}: {txt}")
    if not cons:
        note("none")
    print("\n=== DOM now ===")
    for label, expr in (
        ("url", "document.URL"),
        ("readyState", "document.readyState"),
        ("elements", "document.querySelectorAll('*').length"),
        ("#root children", "document.getElementById('root') ? document.getElementById('root').children.length : 'NO #root'"),
        ("#root html bytes", "document.getElementById('root') ? document.getElementById('root').innerHTML.length : -1"),
        ("body text", "(document.body.innerText||'').replace(/\\s+/g,' ').slice(0,220)"),
        ("iframe srcs", "[...document.querySelectorAll('iframe')].map(f=>f.src).join(' | ').slice(0,300)"),
        ("visible inputs", "document.querySelectorAll('input,button').length"),
        ("fonts loaded", "document.fonts ? document.fonts.status : 'n/a'"),
    ):
        note(f"{label:16} {ev(expr)}")
    ws.close()


if __name__ == "__main__":
    main()
