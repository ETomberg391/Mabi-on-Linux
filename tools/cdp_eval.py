#!/usr/bin/env python3
"""cdp_eval.py -- run JavaScript in whatever has a remote-debugging port: a page, or Electron's main process.

    tools/cdp_eval.py --port 9229 --expr 'JS' [--expr ...] [--match SUBSTR] [--await] [--timeout 8]

Why two endpoints matter:
  * `--inspect=127.0.0.1:9229` on `nexon_client.exe` gives the **Node/main-process** inspector.
    There `require('electron')` works, so the launcher's own state is readable:
    `global.application.params`, `global.windows['main'].webContents.getURL()`, and -- the part
    CDP cannot reach when a page target is unresponsive --
    `global.windows['main'].webContents.executeJavaScript('...')`, which runs inside the page
    from the browser process and answers even when the DevTools page target is stale.
  * `--remote-debugging-port=9777` (which the launcher itself turns on when `enable_debug`
    exists in its folder) gives the page targets.

`--match` picks the target whose url/description/type contains it; without it the first target
is used. Node's inspector lists its target with an empty `url`, so `--match ''` or no match
picks it on the inspect port.
"""
import argparse
import json
import sys
import urllib.request

try:
    import websocket
except ImportError:
    sys.exit("use ~/Games/mabinogi/.venv-cdp/bin/python")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, required=True)
    ap.add_argument("--expr", action="append", default=[])
    ap.add_argument("--match", default=None)
    ap.add_argument("--await", dest="awaits", action="store_true")
    ap.add_argument("--timeout", type=int, default=8)
    a = ap.parse_args()

    ts = json.load(urllib.request.urlopen(f"http://127.0.0.1:{a.port}/json/list", timeout=5))
    if not ts:
        sys.exit("no targets")
    t = None
    if a.match:
        t = next((x for x in ts if a.match in (x.get("url", "") + x.get("description", "")
                                               + x.get("type", ""))), None)
    if t is None:
        t = ts[0]
    print(f"  target {t.get('type')} {t.get('url') or t.get('description') or ''}")
    ws = websocket.create_connection(t["webSocketDebuggerUrl"], timeout=a.timeout + 6,
                                     suppress_origin=True)
    nid = 0
    for expr in a.exprs:
        nid += 1
        ws.send(json.dumps({"id": nid, "method": "Runtime.evaluate",
                            "params": {"expression": expr, "returnByValue": True,
                                       "awaitPromise": a.awaits,
                                       "timeout": a.timeout * 1000}}))
        ws.settimeout(a.timeout + 4)
        got = False
        while not got:
            try:
                m = json.loads(ws.recv())
            except Exception as e:
                print(f"  NO ANSWER for {expr[:60]!r} ({type(e).__name__})")
                break
            if m.get("id") == nid:
                got = True
                r = m.get("result", {})
                if "exceptionDetails" in r:
                    print(f"  {expr[:70]!r}\n      EXC {r['exceptionDetails'].get('text')} "
                          f"{(r['exceptionDetails'].get('exception') or {}).get('description','')[:200]}")
                else:
                    v = r.get("result", {}).get("value")
                    if isinstance(v, (dict, list)):
                        v = json.dumps(v)[:600]
                    print(f"  {expr[:70]!r}\n      = {v}")
    ws.close()


if __name__ == "__main__":
    main()
