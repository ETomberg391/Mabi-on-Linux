#!/usr/bin/env python3
"""cdp_browser.py -- attach through the *browser* endpoint with flat sessions, so a
target's responsiveness is measured independently of how the page socket is opened.

    cdp_browser.py [--port 9223] [--expr EXPR] [--reload MATCH]

Answers three separate questions that the page-level socket cannot:
  * does the browser process know about the target at all (Target.getTargets)
  * does attaching a flat session and evaluating produce a reply, or silence
  * what each frame's URL is (Page.getFrameTree), which reveals whether the login
    page's document was replaced by a redirect or an error page
--reload exists for the one intervention worth testing: a reload issued by the
browser process rather than by the launcher's own navigation.
"""
import json, os, socket, struct, sys, time, urllib.request

def browser_ws(port):
    with urllib.request.urlopen('http://127.0.0.1:%d/json/version' % port, timeout=5) as r:
        return json.load(r)['webSocketDebuggerUrl']

class WS:
    def __init__(self, url):
        scheme, rest = url.split('://', 1)
        hostport, path = rest.split('/', 1)
        path = '/' + path
        host, port = hostport.split(':')
        self.s = socket.create_connection((host, int(port)), timeout=12)
        key = __import__('base64').b64encode(os.urandom(16)).decode()
        self.s.sendall(('GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\n'
                        'Connection: Upgrade\r\nSec-WebSocket-Key: %s\r\n'
                        'Sec-WebSocket-Version: 13\r\n\r\n' % (path, hostport, key)).encode())
        buf = b''
        while b'\r\n\r\n' not in buf:
            buf += self.s.recv(4096)
        self.buf = buf.split(b'\r\n\r\n', 1)[1]
        self.nid = 0

    def send(self, method, params=None, session=None):
        self.nid += 1
        m = {'id': self.nid, 'method': method, 'params': params or {}}
        if session:
            m['sessionId'] = session
        p = json.dumps(m).encode()
        mask = os.urandom(4)
        n = len(p)
        hdr = struct.pack('!BB', 0x81, 0x80 | n) if n < 126 else (
              struct.pack('!BBH', 0x81, 0x80 | 126, n) if n < 65536 else
              struct.pack('!BBQ', 0x81, 0x80 | 127, n))
        self.s.sendall(hdr + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(p)))
        return self.nid

    def _fill(self, k):
        while len(self.buf) < k:
            d = self.s.recv(65536)
            if not d:
                raise SystemExit('socket closed')
            self.buf += d

    def recv(self, timeout=12):
        self.s.settimeout(timeout)
        try:
            self._fill(2)
        except socket.timeout:
            return None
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

    def call(self, method, params=None, session=None, timeout=12):
        want = self.send(method, params, session)
        end = time.time() + timeout
        while time.time() < end:
            m = self.recv(timeout=max(0.5, end - time.time()))
            if m is None:
                continue
            if m.get('id') == want:
                return m.get('error') or m.get('result')
        return {'__timeout__': method}

def main():
    argv = sys.argv[1:]
    port, expr, reload = 9223, None, None
    i = 0
    while i < len(argv):
        if argv[i] == '--port': port = int(argv[i + 1]); i += 2
        elif argv[i] == '--expr': expr = argv[i + 1]; i += 2
        elif argv[i] == '--reload': reload = argv[i + 1]; i += 2
        else: i += 1
    try:
        w = WS(browser_ws(port))
    except Exception as e:
        print('browser endpoint unreachable on port %d: %s' % (port, e))
        print('  (the launcher needs --remote-debugging-port=%d in MABI_ARGS)' % port)
        return 1
    t = w.call('Target.getTargets') or {}
    infos = t.get('targetInfos', [])
    print('targets known to the browser process: %d' % len(infos))
    for x in infos:
        print('  %-8s %-7s %s' % (x.get('type'), x.get('attached'), (x.get('url') or '')[:80]))
    expr = expr or ('JSON.stringify({ready:document.readyState,url:location.href,'
                    'title:document.title,bodyChars:document.body?document.body.innerHTML.length:-1,'
                    'textChars:document.body?(document.body.innerText||"").length:-1,'
                    'kids:document.body?document.body.children.length:-1})')
    for x in infos:
        if x.get('type') != 'page':
            continue
        tid = x['targetId']
        a = w.call('Target.attachToTarget', {'targetId': tid, 'flatten': True})
        sid = (a or {}).get('sessionId')
        if not sid:
            print('  attach failed for %s: %s' % ((x.get('url') or '')[:50], json.dumps(a)[:120]))
            continue
        r = w.call('Runtime.evaluate', {'expression': expr, 'returnByValue': True}, sid, timeout=10)
        tag = (x.get('url') or '')[:46]
        if r is None or (isinstance(r, dict) and '__timeout__' in r):
            print('  %-46s NO REPLY (renderer main thread not servicing CDP)' % tag)
        elif 'result' in r:
            print('  %-46s %s' % (tag, str(r['result'].get('value'))[:160]))
        else:
            print('  %-46s %s' % (tag, json.dumps(r)[:160]))
        ft = w.call('Page.enable', None, sid, timeout=6)
        ft = w.call('Page.getFrameTree', None, sid, timeout=8)
        if ft and 'frameTree' in ft:
            def walk(n, d=0):
                f = n['frame']
                print('  %-46s   frame d%d %s' % ('', d, (f.get('url') or '')[:70]))
                for c in n.get('childFrames', []):
                    walk(c, d + 1)
            walk(ft['frameTree'])
        if reload and reload in (x.get('url') or ''):
            print('  reloading %s' % tag)
            print('  reload -> %s' % json.dumps(w.call('Page.reload', {'ignoreCache': True}, sid, timeout=6)))
    return 0

sys.exit(main())
