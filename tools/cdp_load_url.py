#!/usr/bin/env python3
"""cdp_load_url.py -- load one URL in any Chrome/Electron that has a remote-debugging port and report what the page becomes.

    tools/cdp_load_url.py --port 9333 --url URL [--wait 8]

Why: the launcher's own Chromium (Electron 22 / Chrome 108) leaves `#root` empty on
`https://nxl.nxfs.nexon.com/nxl/login`, and `--dump-dom` in a modern headless Chrome is not
a control (it prints the served HTML, which always contains the noscript line
"You need to enable JavaScript to run this app."). Driving the page over CDP and reading
the DOM after `Page.loadEventFired` is the only way to compare "what the page renders in
browser X" between the launcher's 108 and a current Chrome, which is what separates
"Nexon changed the page" from "this Chromium-under-Wine never painted it".
"""
import argparse
import json
import sys
import time
import urllib.request

try:
    import websocket
except ImportError:
    sys.exit("use ~/Games/mabinogi/.venv-cdp/bin/python")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, required=True)
    ap.add_argument("--url", required=True)
    ap.add_argument("--wait", type=int, default=8)
    ap.add_argument("--ua", default="", help="user agent to send, e.g. the launcher's own")
    a = ap.parse_args()

    with urllib.request.urlopen(f"http://127.0.0.1:{a.port}/json/version", timeout=5) as r:
        info = json.load(r)
    ws = websocket.create_connection(info["webSocketDebuggerUrl"], timeout=a.wait + 25,
                                     suppress_origin=True)
    nid = 0
    sid = None

    def send(method, **params):
        nonlocal nid
        msg = {"id": nid, "method": method, "params": params}
        if sid:
            msg["sessionId"] = sid
        ws.send(json.dumps(msg))
        return nid

    reqs = {}
    fails, bad, cons, excs = [], [], [], []
    loaded = {"v": False}
    # createTarget needs no session
    ws.send(json.dumps({"id": 1, "method": "Target.createTarget", "params": {"url": a.url}}))
    target = None
    while True:
        m = json.loads(ws.recv())
        if m.get("id") == 1:
            target = m.get("result", {}).get("targetId")
            break
    if not target:
        sys.exit(f"createTarget failed: {m}")
    ws.send(json.dumps({"id": 2, "method": "Target.attachToTarget",
                        "params": {"targetId": target, "flatten": True}}))
    while True:
        m = json.loads(ws.recv())
        if m.get("id") == 2:
            sid = m.get("result", {}).get("sessionId")
            break
    if a.ua:
        send("Network.setUserAgentOverride", userAgent=a.ua)
    for dm in ("Page.enable", "Runtime.enable", "Network.enable", "Log.enable"):
        send(dm)

    ws.settimeout(a.wait + 15)
    t_end = time.time() + a.wait
    while time.time() < t_end or not loaded["v"]:
        try:
            m = json.loads(ws.recv())
        except Exception:
            break
        p, mm = m.get("params", {}), m.get("method", "")
        if mm == "Page.loadEventFired":
            loaded["v"] = True
            t_end = max(t_end, time.time() + 3)
        elif mm == "Network.requestWillBeSent":
            reqs[p["requestId"]] = p["request"]["url"]
        elif mm == "Network.responseReceived":
            r = p["response"]
            if r.get("status", 0) >= 400:
                bad.append((r["status"], reqs.get(p["requestId"], "?")[:120]))
        elif mm == "Network.loadingFailed":
            if not p.get("canceled"):
                fails.append((p.get("errorText", ""), reqs.get(p["requestId"], "?")[:120]))
        elif mm == "Runtime.exceptionThrown":
            d = p["exceptionDetails"]
            excs.append((d.get("text", ""), str(d.get("exception", {}).get("description", ""))[:200],
                         d.get("url", "")[:100]))
        elif mm == "Runtime.consoleAPICalled" and p.get("type") in ("error", "warning"):
            cons.append((p["type"], " ".join(str(x.get("value", x.get("description", "")))
                                             for x in p.get("args", []))[:200]))
        elif mm == "Log.entryAdded" and p["entry"].get("level") == "error":
            cons.append(("log", p["entry"].get("text", "")[:200]))
        if loaded["v"] and time.time() > t_end:
            break

    def ev(expr):
        i = send("Runtime.evaluate", expression=expr, returnByValue=True, awaitPromise=True)
        ws.settimeout(10)
        while True:
            m = json.loads(ws.recv())
            if m.get("id") == i:
                return (m.get("result", {}).get("result", {}).get("value")
                        or m.get("result", {}).get("exceptionDetails", {}).get("text"))

    print(f"  loaded        {loaded['v']}")
    print(f"  requests      {len(reqs)}  failed {len(fails)}  >=400 {len(bad)}")
    for e, u in fails[:8]:
        print(f"    FAIL {e} {u}")
    for s, u in bad[:8]:
        print(f"    {s} {u}")
    print(f"  exceptions    {len(excs)}")
    for x in excs[:8]:
        print(f"    {x}")
    print(f"  console       {len(cons)}")
    for ty, t in cons[:8]:
        print(f"    {ty}: {t}")
    print("  page now")
    for label, expr in (
        ("url", "document.URL"),
        ("readyState", "document.readyState"),
        ("elements", "document.querySelectorAll('*').length"),
        ("#root children", "document.getElementById('root') ? document.getElementById('root').children.length : 'NO #root'"),
        ("inputs", "document.querySelectorAll('input').length"),
        ("buttons", "document.querySelectorAll('button').length"),
        ("text", "(document.body.innerText||'').replace(/\\s+/g,' ').slice(0,200)"),
        ("fonts", "document.fonts ? document.fonts.status : 'n/a'"),
    ):
        print(f"    {label:16} {ev(expr)}")
    send("Target.closeTarget", targetId=target)
    ws.close()


if __name__ == "__main__":
    main()
