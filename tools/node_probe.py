#!/usr/bin/env python3
"""node_probe.py -- look inside Electron's Node main process over the V8 inspector.

    node_probe.py [--port 9229] [--expr EXPR] [--pause]

`--inspect=9229` on the launcher exposes the main process as a DevTools target. That
answers questions the renderer's DevTools cannot: is the main process parked, what
async work is outstanding, and what stack is it sitting on.
  * process._getActiveRequests()  -> outstanding async ops (an HTTP request that never
    returns shows up here as ClientRequest / WriteWrap)
  * process._getActiveHandles()   -> live handles (sockets, timers); a socket to the auth
    API that is open but idle is the fingerprint of a hung login fetch
  * Debugger.enable + pause       -> the stack, if the thread is blocked in sync code
"""
import json, os, re, socket, struct, sys, time, urllib.request

def endpoint(port):
    with urllib.request.urlopen('http://127.0.0.1:%d/json/list' % port, timeout=6) as r:
        t = json.load(r)
    for x in t:
        if x.get('webSocketDebuggerUrl'):
            return x['webSocketDebuggerUrl'], x
    return None, None

class WS:
    def __init__(self, url):
        _, rest = url.split('://', 1)
        hostport, path = rest.split('/', 1)
        path = '/' + path
        host, port = hostport.split(':')
        self.s = socket.create_connection((host, int(port)), timeout=12)
        key = __import__('base64').b64encode(os.urandom(16)).decode()
        self.s.sendall(('GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n'
                        'Sec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n' % (path, hostport, key)).encode())
        buf = b''
        while b'\r\n\r\n' not in buf:
            buf += self.s.recv(4096)
        self.buf = buf.split(b'\r\n\r\n', 1)[1]
        self.nid = 0
    def send(self, method, params=None):
        self.nid += 1
        p = json.dumps({'id': self.nid, 'method': method, 'params': params or {}}).encode()
        mask = os.urandom(4); n = len(p)
        hdr = struct.pack('!BB', 0x81, 0x80 | n) if n < 126 else (struct.pack('!BBH', 0x81, 0x80 | 126, n)
              if n < 65536 else struct.pack('!BBQ', 0x81, 0x80 | 127, n))
        self.s.sendall(hdr + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(p)))
        return self.nid
    def _fill(self, k):
        while len(self.buf) < k:
            d = self.s.recv(65536)
            if not d: raise SystemExit('socket closed')
            self.buf += d
    def recv(self, timeout=12):
        self.s.settimeout(timeout)
        try: self._fill(2)
        except socket.timeout: return None
        b0, b1 = self.buf[0], self.buf[1]
        ln, off = b1 & 0x7F, 2
        if ln == 126: self._fill(4); ln = struct.unpack('!H', self.buf[2:4])[0]; off = 4
        elif ln == 127: self._fill(10); ln = struct.unpack('!Q', self.buf[2:10])[0]; off = 10
        data = self.buf[off:off+ln]; self.buf = self.buf[off+ln:]
        return json.loads(data.decode('utf8', 'replace')) if (b0 & 0x0F) == 1 else None
    def call(self, method, params=None, timeout=12):
        want = self.send(method, params)
        end = time.time() + timeout
        while time.time() < end:
            m = self.recv(max(0.5, end - time.time()))
            if m and m.get('id') == want: return m.get('error') or m.get('result')
        return {'__timeout__': method}

def ev(w, label, expr, timeout=15):
    r = w.call('Runtime.evaluate', {'expression': expr, 'returnByValue': True, 'awaitPromise': True}, timeout)
    v = (r or {}).get('result', {}).get('value') if isinstance(r, dict) else None
    print('  %-22s %s' % (label, v if v is not None else json.dumps(r)[:300]))

def main():
    argv = sys.argv[1:]
    port, pause = 9229, False
    i = 0
    while i < len(argv):
        if argv[i] == '--port': port = int(argv[i+1]); i += 2
        elif argv[i] == '--pause': pause = True; i += 1
        else: i += 1
    url, tgt = endpoint(port)
    if not url:
        print('no inspector target on %d -- pass --inspect=%d in MABI_ARGS' % (port, port)); return 1
    print('main-process target: %s' % json.dumps(tgt)[:200])
    w = WS(url)
    w.call('Runtime.enable')
    ev(w, 'identity', 'JSON.stringify({pid:process.pid, ppid:process.ppid, arch:process.arch,'
                      'plat:process.platform, electron:process.versions.electron, node:process.versions.node,'
                      'uptime:Math.round(process.uptime()), argv:process.argv})')
    ev(w, 'activeRequests', "JSON.stringify(process._getActiveRequests().map(r=>r.constructor.name))")
    ev(w, 'activeHandles',  "JSON.stringify(process._getActiveHandles().map(h=>{const n=h.constructor.name;"
                            "const s=(h.socket&&h.socket._handle)?('sock fd'+(h.socket._handle.fd??h._handle?.fd)):"
                            "((h._handle&&h._handle.fd!==undefined)?('fd'+h._handle.fd):'');"
                            "const t=(h._idleTimeout!==undefined)?('idle='+h._idleTimeout):'';"
                            "return n+' '+s+' '+t}).sort())")
    ev(w, 'netSockets',     "JSON.stringify(require('net').Socket? Object.keys(require('net').Socket.prototype).length:'')")
    ev(w, 'openConnections',"(() => { try { const h=process._getActiveHandles(); const s=h.filter(x=>x.constructor.name==='Socket'||x.constructor.name==='ClientRequest');"
                            "return JSON.stringify(s.map(x=>{const r=x._handle&&x._handle.fd; const o=(x._httpMessage&&x._httpMessage.path)||x.path||''; const host=(x._httpMessage&&x._httpMessage.getHeader&&x._httpMessage.getHeader('host'))||x._host||x.host||''; return x.constructor.name+' fd='+r+' '+host+o})) } catch(e){return 'ERR '+e} })()")
    ev(w, 'envKeys',        "JSON.stringify(Object.keys(process.env).filter(k=>/^(WINE|DXVK|PROTON|NODE|ELECTRON|MABI|__|VK_|MESA|LD_)/.test(k)).sort())")
    ev(w, 'windows',        "(() => { try { const e=require('electron'); const ws=e.BrowserWindow.getAllWindows();"
                            "return JSON.stringify(ws.map(w=>({title:w.getTitle(),url:String(w.webContents.getURL()).slice(0,70),"
                            "loadFail:w.webContents.getLastCommitUrl?String(w.webContents.getLastCommitUrl()).slice(0,70):'',"
                            "crashed:w.webContents.isCrashed(),focused:w.isFocused(),vis:w.isVisible(),bounds:w.getContentSize()}))) } catch(e){return 'ERR '+e} })()")
    if pause:
        w.call('Debugger.enable')
        w.send('Debugger.pause')
        got = None
        end = time.time() + 12
        while time.time() < end:
            m = w.recv(max(0.5, end - time.time()))
            if m and m.get('method') == 'Debugger.paused':
                got = m['params']; break
        if not got:
            print('  pause                no Debugger.paused event (thread not in JS, or already running free)')
        else:
            print('  pause reason=%s' % got.get('reason'))
            for f in got.get('callFrames', [])[:14]:
                loc = f.get('location', {})
                print('    %-34s %s:%s' % (f.get('functionName') or '<anon>', (f.get('url') or '')[-60:], loc.get('lineNumber')))
    return 0
sys.exit(main())
