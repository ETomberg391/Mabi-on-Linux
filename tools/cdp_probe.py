#!/usr/bin/env python3
"""cdp_probe.py -- read what Electron's renderers actually contain, over the DevTools
protocol, with no third-party modules.

    cdp_probe.py [--port 9223] [--match login] [--shot PATH] [--eval EXPR]

Why this exists: `nxa_debug.log` stops at `did-finish-load`, and a screenshot of the
desktop cannot tell "the renderer drew nothing" from "the window never composited
anything". CDP answers it directly: Page.captureScreenshot returns the renderer's own
pixels, and Runtime.evaluate returns the DOM's real shape. A blank PNG with a full DOM
means the GPU/window path; an empty DOM means the page's own scripts bailed.
"""
import base64, json, os, socket, struct, sys, time, urllib.request

def ws_url(port, match):
    with urllib.request.urlopen('http://127.0.0.1:%d/json/list' % port, timeout=5) as r:
        targets = json.load(r)
    for t in targets:
        if t.get('type') == 'page' and match in (t.get('url', '') + t.get('title', '')):
            return t['webSocketDebuggerUrl'], t
    return None, None

class WS:
    def __init__(self, url):
        scheme, rest = url.split('://', 1)
        hostport, path = rest.split('/', 1)
        path = '/' + path
        host, port = hostport.split(':')
        self.s = socket.create_connection((host, int(port)), timeout=10)
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall(('GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\n'
                        'Connection: Upgrade\r\nSec-WebSocket-Key: %s\r\n'
                        'Sec-WebSocket-Version: 13\r\n\r\n' % (path, hostport, key)).encode())
        buf = b''
        while b'\r\n\r\n' not in buf:
            buf += self.s.recv(4096)
        if b'101' not in buf.split(b'\r\n')[0]:
            raise SystemExit('CDP handshake failed: %r' % buf.split(b'\r\n')[0])
        self.buf = buf.split(b'\r\n\r\n', 1)[1]
        self.nid = 0

    def send(self, method, params=None):
        self.nid += 1
        payload = json.dumps({'id': self.nid, 'method': method, 'params': params or {}}).encode()
        mask = os.urandom(4)
        n = len(payload)
        if n < 126:
            hdr = struct.pack('!BB', 0x81, 0x80 | n)
        elif n < 65536:
            hdr = struct.pack('!BBH', 0x81, 0x80 | 126, n)
        else:
            hdr = struct.pack('!BBQ', 0x81, 0x80 | 127, n)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        self.s.sendall(hdr + mask + masked)
        return self.nid

    def _fill(self, k):
        while len(self.buf) < k:
            d = self.s.recv(65536)
            if not d:
                raise SystemExit('CDP socket closed')
            self.buf += d

    def recv(self):
        self._fill(2)
        b0, b1 = self.buf[0], self.buf[1]
        ln, off = b1 & 0x7F, 2
        if ln == 126:
            self._fill(4); ln = struct.unpack('!H', self.buf[2:4])[0]; off = 4
        elif ln == 127:
            self._fill(10); ln = struct.unpack('!Q', self.buf[2:10])[0]; off = 10
        self._fill(off + ln)
        data = self.buf[off:off + ln]
        self.buf = self.buf[off + ln:]
        return json.loads(data.decode('utf8', 'replace')) if (b0 & 0x0F) == 1 else None

    def call(self, method, params=None, timeout=15):
        want = self.send(method, params)
        end = time.time() + timeout
        while time.time() < end:
            m = self.recv()
            if m and m.get('id') == want:
                if 'error' in m:
                    return {'__error__': m['error']}
                return m.get('result', {})
        return {'__timeout__': method}

def main():
    argv = sys.argv[1:]
    port, match, shot, expr = 9223, 'login', None, None
    i = 0
    while i < len(argv):
        if argv[i] == '--port': port = int(argv[i + 1]); i += 2
        elif argv[i] == '--match': match = argv[i + 1]; i += 2
        elif argv[i] == '--shot': shot = argv[i + 1]; i += 2
        elif argv[i] == '--eval': expr = argv[i + 1]; i += 2
        else: i += 1
    url, t = ws_url(port, match)
    if not url:
        print('no page target matching %r' % match); return 1
    print('target  %s\n  url   %s\n  title %s' % (match, t.get('url', '')[:110], t.get('title', '')))
    w = WS(url)
    w.call('Page.enable'); w.call('Runtime.enable')
    probe = r"""(() => {
  const cs = e => e ? getComputedStyle(e) : null;
  const b = document.body, s = b ? cs(b) : null;
  const vis = b ? [...b.querySelectorAll('*')].filter(e => { const r = e.getBoundingClientRect();
      return r.width > 0 && r.height > 0 && cs(e).visibility !== 'hidden' && cs(e).display !== 'none'
        && cs(e).opacity !== '0'; }).length : -1;
  const imgs = [...document.querySelectorAll('img')];
  return JSON.stringify({
    readyState: document.readyState, url: location.href,
    htmlChars: document.documentElement ? document.documentElement.outerHTML.length : 0,
    bodyChars: b ? b.innerHTML.length : -1,
    bodyChildren: b ? b.children.length : -1,
    textChars: b ? (b.innerText || '').length : -1,
    visibleEls: vis,
    bodyBg: s ? s.backgroundColor : null, bodyOpacity: s ? s.opacity : null,
    bodySize: s ? [s.width, s.height] : null,
    canvases: document.querySelectorAll('canvas').length,
    iframes: [...document.querySelectorAll('iframe')].map(f => (f.src || '').slice(0, 60)),
    imgs: imgs.length, imgsLoaded: imgs.filter(x => x.complete && x.naturalWidth > 0).length,
    win: [innerWidth, innerHeight, devicePixelRatio],
    scripts: document.scripts.length,
    links: document.querySelectorAll('link').length,
    styleSheets: document.styleSheets.length,
    styleSheetsLoaded: [...document.styleSheets].filter(x => { try { return !!x.cssRules.length } catch(e) { return null } }).length,
  }, null, 1) })()"""
    r = w.call('Runtime.evaluate', {'expression': probe, 'returnByValue': True, 'awaitPromise': True}, 25)
    if 'result' in r:
        v = r['result'].get('value')
        try: print('dom     ' + json.dumps(json.loads(v), indent=2).replace('\n', '\n        '))
        except Exception: print('dom     %r' % v)
    else:
        print('dom     %s' % json.dumps(r)[:200])
    if expr:
        r = w.call('Runtime.evaluate', {'expression': expr, 'returnByValue': True, 'awaitPromise': True}, 25)
        print('eval    %s' % json.dumps(r.get('result', r))[:400])
    if shot:
        r = w.call('Page.captureScreenshot', {'format': 'png'}, 40)
        data = r.get('data')
        if data:
            with open(shot, 'wb') as f:
                f.write(base64.b64decode(data))
            print('shot    %s (%d B)' % (shot, os.path.getsize(shot)))
        else:
            print('shot    failed: %s' % json.dumps(r)[:200])
    return 0

sys.exit(main())
