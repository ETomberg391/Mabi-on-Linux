#!/usr/bin/env python3
"""paint_check.py -- say in one number whether the launcher window actually painted.

    paint_check.py PNG [PNG...]

Why: the failure looks like "blank login page" to an eye, and every file-level probe
(hives, caches, DLLs, netlog) stayed silent. The window pixels do discriminate, and they
can be measured without a human looking. Reference points measured on this box:

    22032 B  fully blank: window chrome only, not even the footer's own images
    43664 B  page shell + footer text, footer images/icons missing, no login form
    83089 B  login painted: LOG IN / CREATE AN ACCOUNT, email field, CONTINUE, Google/
             Facebook/Apple/X, footer (logs/c2-login.png, 12-08 18:34)

The content-band metric below counts pixels brighter than the page background in the
area the form occupies (y 60..470 of a 1024x648 window). Blank measures ~0.1%, painted
measures >1%, because the form is the only bright artwork in that region.

Capture with:
    DISPLAY=:1 XAUTHORITY=$HOME/.Xauthority import -window <id> out.png
    <id> = xwininfo -root -tree | grep -i 'Nexon Global Launcher'
(`import -window root` fails on this desktop: Resource temporarily unavailable.)
"""
import re, subprocess, sys

def stats(path):
    out = subprocess.run(['convert', path, '-colorspace', 'Gray', '-depth', '8', 'txt:-'],
                         capture_output=True, text=True).stdout.splitlines()
    if len(out) < 3:
        return None
    dim = subprocess.run(['identify', '-format', '%w %h', path],
                         capture_output=True, text=True).stdout.split()
    if len(dim) != 2:
        return None
    w, h = int(dim[0]), int(dim[1])
    px = []
    for line in out:
        m = re.match(r'\s*\d+,\d+:\s*\(\s*(\d+)', line)
        if m:
            px.append(int(m.group(1)))
    if not px:
        return None
    band = [p for i, p in enumerate(px) if 60 * w <= i < 470 * w]
    lit = sum(1 for p in band if p > 90)
    return dict(w=w, h=h, n=len(px), lit=lit, band=len(band), peak=max(px),
                mean=sum(px)/len(px), pct=100.0*lit/max(1, len(band)))

def main():
    if len(sys.argv) < 2:
        print(__doc__); return 2
    for path in sys.argv[1:]:
        s = stats(path)
        if not s:
            print('%-42s unreadable' % path); continue
        verdict = ('PAINTED' if s['pct'] > 1.0 else 'blank')
        print('%-42s %4dx%-4d mean=%5.1f peak=%3d  bright-in-content=%6d (%.2f%%)  -> %s'
              % (path.split('/')[-1], s['w'], s['h'], s['mean'], s['peak'], s['lit'], s['pct'], verdict))
    return 0

sys.exit(main())
