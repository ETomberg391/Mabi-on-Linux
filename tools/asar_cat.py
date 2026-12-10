#!/usr/bin/env python3
"""asar_cat.py -- read files out of an Electron asar without node.

    tools/asar_cat.py ARCHIVE [ENTRY ...] [--grep PATTERN] [--list]

Entry names are asar paths (`main/config.js`, `renderer/preload.js`). `--grep` scans every
JS/JSON entry's text and prints the entry names plus matching lines, which is how
`getGlobal`'s handler was found in Nexon's 24 MB bundle without unpacking it.

Header layout, and the reason an earlier attempt was two bytes off: the archive starts with
8 bytes of pickle framing, then a u32le header-object length at offset 4, then a u32le
*pickle* length, then the JSON, and the content begins at `8 + u32le(4..7)` -- that value
already includes the JSON and its NUL and space padding to a 4-byte boundary. Deriving the
base from the JSON length instead lands 2 bytes early, which silently shifts every entry.
Each extracted slice is checked against the entry's own `integrity.hash` (SHA-256), so an
offset error is reported rather than shipped. Entries with `"unpacked": true` have no
`offset`: their bytes are in `ARCHIVE.unpacked/`.
"""
import argparse
import base64
import hashlib
import json
import os
import struct
import sys


def load(path):
    with open(path, "rb") as f:
        blob = f.read()
    # Four u32 fields precede the JSON: 4, the header pickle's size, its payload size and the
    # JSON's own length. The content starts at `8 + u32@4`, which already covers the JSON, its
    # NUL and the padding to a 4-byte boundary; deriving the base from the JSON length instead
    # lands 2 bytes early and shifts every entry.
    base = 8 + struct.unpack_from("<I", blob, 4)[0]
    start = blob.index(b"{", 8)
    header, _ = json.JSONDecoder().raw_decode(blob[start:start + base - start].decode("utf-8"))
    return blob, base, header


def walk(node, prefix=""):
    for name, meta in node.get("files", {}).items():
        p = f"{prefix}/{name}" if prefix else name
        if "files" in meta:
            yield from walk(meta, p)
        else:
            yield p, meta


def content(blob, base, meta, path, unpacked_dir=None):
    if meta.get("unpacked"):
        p = os.path.join(unpacked_dir or "", path)
        with open(p, "rb") as f:
            data = f.read()
    elif "offset" in meta:
        off = int(meta["offset"])
        data = blob[base + off: base + off + int(meta["size"])]
    else:
        return b""
    integ = meta.get("integrity")
    if integ:
        want = integ.get("hash")
        if want:
            got = hashlib.sha256(data).hexdigest()
            if got != want:
                raise SystemExit(f"integrity mismatch for {path}: {got[:16]} != {want[:16]}")
    return data


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("archive")
    ap.add_argument("entries", nargs="*")
    ap.add_argument("--grep", default="")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--ext", default=".js,.json,.html,.css")
    a = ap.parse_args()

    blob, base, header = load(a.archive)
    unpacked = a.archive + ".unpacked"
    entries = list(walk(header["header"] if "header" in header else header))
    if a.list:
        for p, m in entries:
            print(f"{int(m.get('size', 0)):10} {'u' if m.get('unpacked') else ' '} {p}")
        return
    for p in a.entries:
        meta = next((m for q, m in entries if q == p), None)
        if meta is None:
            print(f"no such entry: {p}")
            continue
        sys.stdout.write(content(blob, base, meta, p, unpacked).decode("utf-8", "replace"))
    if a.grep:
        exts = tuple(a.ext.split(","))
        for p, m in entries:
            if not p.endswith(exts):
                continue
            try:
                text = content(blob, base, meta_ := m, p, unpacked).decode("utf-8", "replace")
            except SystemExit:
                raise
            for i, line in enumerate(text.splitlines(), 1):
                if a.grep in line:
                    print(f"{p}:{i}: {line.strip()[:220]}")


if __name__ == "__main__":
    main()
