# Mabinogi on Linux — unofficial Wine setup and launcher
<img width="1127" height="658" alt="image" src="https://github.com/user-attachments/assets/83e6e1d1-a386-44dc-85b7-050e722480fe" />

Mabinogi has no Linux build. This repository is a reproducible, script-only way to run the 32-bit Nexon
launcher and the D3D9 client on Debian-family desktops (Debian, Ubuntu, Pop!_OS): a pinned wine build for the
process tree (`dwproton-10.0-26-x86_64`) with a separate pinned build for the GPU dlls
(`GE-Proton11-16-x86_64`'s DXVK, vkd3d-proton, dxvk-nvapi and ICU), DXVK's five `d3d*` dlls `native` in the
prefix and checked by md5 in both arch trees, the VC++ runtime taken from the wine build rather than from
winetricks, NVIDIA PRIME pins for hybrid laptops — and one launcher window that drives all of it: dependency
check, install, wine-environment stats, frame cap and HUD toggles, GPU/GPU-driver reporting, and Run.

Nothing here is affiliated with Nexon. The launcher and the game client are downloaded from Nexon's own CDN
(`download.nxfs.nexon.com`) on your machine, and the NGS anti-cheat that ships with that launcher runs inside
your prefix exactly as it does on Windows.

## Why it is scripted

The verified prefix is easy to break and hard to rebuild by hand:

- **dll drift.** `play` re-links DXVK when a launcher update or a wine upgrade overwrites `d3d9.dll` with
  wine's builtin stub — that is the "launcher window paints for 15 seconds and vanishes" failure, and it is
  invisible until you compare md5s against the runner's own build.
- **32-bit is not optional.** `NexonLauncherSetup.exe`, `nexon_launcher.exe`, `nexon_client.exe` and
  `Mabinogi.exe` are all PE32, and the wine build's `i386-unix` host libraries link the *system* i386 `libc`.
- **hybrid laptops.** The eDP panel sits on the iGPU, so without `DXVK_FILTER_DEVICE_NAME` / 
  `VK_LOADER_DRIVERS_SELECT` the game renders on the UHD graphics and nobody notices until the framerate does.
- **the launcher bootstraps itself.** NSIS lays down 4 files; the launcher's own runtime and its client
  downloader (~267 MB) arrive on first run, so "installed" is a moving target — the installer waits for the
  file count to stop moving rather than for `setup.exe` to exit.

So every step is a script that re-checks the whole chain (`status`, `probe`, `--check`) instead of trusting a
one-time manual recipe. There is no python anywhere: the logic is bash, the interface is HTML/CSS/JS, the
server is `busybox httpd`, which is what lets the whole thing ship as one ~960 KB AppImage onto a stock box.

## How it is put together

| layer | path | what it is |
|---|---|---|
| the application | `mabi-launcher.sh`, `mabi-webview`, `webview.c`, `ui/` | the window, the page, its CGI, and every action |
| the engine | `core/install_mabi_debian.sh`, `core/start_mabi.sh` | build a working setup from nothing; then play, stop, status, cap, HUD, raw wine/winetricks against that prefix. Deep reference: [`core/README.md`](core/README.md) |
| packaging | `build/appimage.sh`, `build/AppRun`, `build/mabinogi.desktop`, `build/mabinogi.svg` | this repository → one AppImage |

One action is one function. The page's buttons call the functions, `cli` calls the same functions, and the
functions call the same two core scripts, so the window and the terminal can never disagree about what is
installed or running. The numbers the page shows come from `core/start_mabi.sh probe`.

## Get it

**Releases** — download `Mabinogi-Launcher-x86_64.AppImage`, then:

```bash
chmod +x Mabinogi-Launcher-x86_64.AppImage
./Mabinogi-Launcher-x86_64.AppImage          # the window: Check everything, then Install, then Run
```

**From a checkout** — `./mabi-launcher.sh` (the window), or `./mabi-launcher.sh cli deps` first.

Either way the first run opens Nexon's own launcher window: log in there, and *Play* downloads the ~16 GB
client. The AppImage contains the scripts, the page and the window host — **not** the wine build (~1.6 GB,
downloaded into `~/Games/runners` on first use), not the client, and not your prefix. Everything the install
creates lives in `~/Games/mabinogi`, so replacing the AppImage never touches an installed game.

## Requirements

| needed for | package | if it is missing |
|---|---|---|
| the window | `libwebkit2gtk-4.1-0`, `libgtk-3-0` (already present on most desktops) | falls back, see *The window* |
| the page's server | `busybox` | the launcher says so and points at `cli`; the rest still works |
| the game | the installer's own list — `curl xz-utils zstd cabextract libvulkan1 mesa-vulkan-drivers vulkan-tools`, i386 multiarch with `libc6:i386`/`libx11-6:i386`, NVIDIA 32-bit multilib on hybrid boxes, optional `/dev/ntsync` | `cli deps`, or *Check everything*, names exactly what is missing |
| building the AppImage | `curl`, `squashfs-tools`; `gcc` optional | `appimagetool` is fetched into `build/tools/`; without `gcc` the committed `mabi-webview` is used as-is |

Where a package is missing the installer needs the administrator password: in a terminal that is the normal
`sudo` prompt, and when it was started from the window or the AppImage — where there is no terminal at all —
a **password window opens on your desktop**. It is asked only when something is actually missing, validated
once, kept in memory and piped to `sudo -S`, and cleared when the installer exits. Only `apt-get`/`dpkg`
calls are ever elevated, so the prefix and every game file stay yours. If neither a terminal nor a window is
possible, the installer prints the exact `sudo apt-get install …` line and stops rather than guessing.

## The launcher

```bash
./Mabinogi-Launcher-x86_64.AppImage            # the window
./Mabinogi-Launcher-x86_64.AppImage cli stats  # the same action in a terminal
./Mabinogi-Launcher-x86_64.AppImage serve 41880  # serve the page, open nothing (ssh, no display)
APPIMAGE_EXTRACT_AND_RUN=1 ./Mabinogi-Launcher-x86_64.AppImage cli deps   # no FUSE needed
./Mabinogi-Launcher-x86_64.AppImage --appimage-extract                    # look inside
```

Installed as a menu entry it behaves like an application: `StartupWMClass=mabinogi-launcher` matches the WM
class `mabi-webview` sets, so the window and its taskbar icon belong to one entry.

| action | what it runs | the page |
|---|---|---|
| `deps` | `core/install_mabi_debian.sh --check --dir $GAMEDIR` | *Check everything* → its own report window |
| `install` | the installer with `--no-run`, output mirrored to `$GAMEDIR/logs/web/install.log` | *Install / repair* → its own progress window |
| `stats` | `core/start_mabi.sh status` | the Home cards and the strip under them |
| `run` / `stop` | `core/start_mabi.sh play` / `stop` | Run the game / Stop |
| `log` | last 150 lines of `$GAMEDIR/logs/session.log` | Session log tab |
| `cap N` / `hud on\|graph\|full\|off` | rewrite the one `DXVK_CONFIG` line in `$GAMEDIR/mabi.env` | Settings tab |
| `runner` / `setrunner` | `core/start_mabi.sh runner [NAME]` — lists the builds under `~/Games/runners`, and picking one saves it **and** re-pins this prefix's d3d and VC++ dlls to that build's copies | Settings tab, *Wine build* |

## The window

The page opens in **its own window**: title bar, nothing else — no tabs, no address bar, no browser profile.
`mabi-webview` (from `webview.c`) is a GTK 3 window holding a WebKit view: title `Mabinogi Launcher`, WM class
`mabinogi-launcher`, icon, 1120x780, `#14161A` painted before the first frame so it never flashes white.

GTK and WebKitGTK are `dlopen()`ed at run time and never linked — `ldd mabi-webview` shows only `libc` — so the
same 17 KB binary runs on any x86_64 glibc box; `libwebkit2gtk-4.1.so.0` is tried first, then `4.0`. It asks the
kernel for `PR_SET_PDEATHSIG`, so a killed launcher takes its window with it instead of leaving a page that can
no longer reach its CGI.

The host is chosen in this order, and only moves down when the one above refuses to run:

1. `./mabi-webview --check` — loads both libraries and says so; the normal path.
2. WebKit's own `MiniBrowser` (`/usr/lib/x86_64-linux-gnu/webkit2gtk-4.1/MiniBrowser` and friends) — the same
   page in a window that still has an address bar above it.
3. `xdg-open` — a browser tab. A compromise, so it is the only case that prints a line about it.

Tear-down goes both ways: closing the window stops the server, and the page's `Close` button
(`ui/cgi-bin/mabi-api.sh/shutdown`) closes the window. A poll on both pids means nothing keeps running behind a
dead page, and `$GAMEDIR/logs/web/httpd.pid` is removed either way.

## The page and the API

`busybox httpd -f -p 127.0.0.1:PORT -h ui`, `PORT` from `MABI_PORT` (default 41777, then +1…+3). Loopback only:
nothing here is reachable from another machine. The CGI answers `ui/cgi-bin/mabi-api.sh/<action>` — `state`,
`check`, `run`, `stop`, `cap`, `hud`, `log`, `report`, `install`, `job`, `shutdown`.

- **Token.** The first response sets a `mabitok` cookie; everything that changes something (`run`, `stop`,
  `cap`, `hud`, `install`, `shutdown`) requires it. `SameSite=Lax` means a page on another origin cannot send
  it, so a random tab in your browser cannot press Run.
- **Long jobs.** `install` starts the installer detached, writes its pid to `$GAMEDIR/logs/web/jobpid` and its
  output to `…/web/install.log`; the page polls `job` and streams the log, so the window stays responsive
  through a 20-minute install and the exit status lands in `jobexit`.
- **Two windows of their own.** *Check everything* and *Install / repair* do not write into the page; each opens
  its own modal. The report window answers with a verdict (nothing missing / N notes / N problems), the findings
  grouped by the installer's six stages, and, when something has to be done by hand, the exact command behind a
  copy button. The install window follows the job: six stage pills, the live log, and on either end a verdict that
  says what happened — exit code and the stage that failed, or what to do next. *Hide while it runs* leaves the job
  running and turns the Home button into *Show install progress*, which re-attaches to it; closing the window never
  stops the install.

  Neither window keeps its own idea of what is wrong: `check` returns the installer's report lines already parsed
  (`problems`, `notes`, `rows`, `fix`) and `job` returns `running`, `exit`, `stages`, `fails`, `perm`, `fixes` —
  both derived from the same text `cli deps` and the install print, so the page cannot disagree with the terminal.
- **The environment handoff.** busybox httpd hands a CGI a bare environment — no `DISPLAY`, no Wayland socket,
  no session bus. Before serving, the launcher writes the desktop-session keys it has to
  `$GAMEDIR/logs/web/env`, and the CGI reads them back **by name** (the file is data, never sourced). Without
  it, `Run` from the page would start wine headless and the game's window would never appear.

## Files it writes

| path | what |
|---|---|
| `$GAMEDIR/logs/web/env` | desktop-session keys for the CGI |
| `$GAMEDIR/logs/web/token` | the issued API token |
| `$GAMEDIR/logs/web/httpd.pid`, `httpd.log` | the server's pid and its own complaints |
| `$GAMEDIR/logs/web/jobpid`, `jobexit`, `install.log` | the running install job |
| `$GAMEDIR/logs/session.log` | the game session, written by `core/start_mabi.sh` |
| `$GAMEDIR/mabi.env` | the toggles: one `DXVK_CONFIG` line (frame cap, HUD) |

## Environment overrides

| variable | default | meaning |
|---|---|---|
| `MABI_CORE` | `<launcher dir>/core` (the AppImage sets it to the `core/` inside itself) | where the two core scripts live |
| `MABI_GAMEDIR` | `~/Games/mabinogi` | the game folder: prefix, logs, toggles |
| `MABI_RUNNER` | the saved `RUNNER=` setting, else `$GAMEDIR/pfx/.mabi-runner`, else `~/Games/runners/dwproton-10.0-26-x86_64` | the wine build, for one command only — `start_mabi.sh runner NAME` or the Settings tab *saves* the choice |
| `MABI_GPU` | the saved `GPUBUILD=` setting, else `~/Games/runners/GE-Proton11-16-x86_64` | which build's DXVK / vkd3d-proton / nvapi / ICU copies get pinned into the prefix; `start_mabi.sh gpupin NAME|default|follow` saves it |
| `MABI_PORT` | `41777` | first port to try (+1…+3 after it) |
| `MABI_VERSION` | `$PWD/version`, else `development` | header pill; `build/appimage.sh` writes that file |

An `export MABI_GAMEDIR=… MABI_RUNNER=…` outranks the saved config for **every later command in that shell**,
not only for the A/B it was typed for: measured 2026-12-06, two such exports pointed a whole session at a
different prefix and wine build while the config went on naming the verified pair, and a working install
looked broken (row in `core/README.md` → Troubleshooting). `play` now prints `one-off from the environment,
nothing saved: …`, `status` prints `one-off     : …`, and `probe` answers `oneoff=` whenever any `MABI_*` is
inherited. A variable prefix on one call — `MABI_RUNNER=name ./core/start_mabi.sh play` — remains the way to
set an override that cannot outlive the command.

## When the window is not there

| symptom | cause and fix |
|---|---|
| `mabi-webview: no WebKitGTK (…)` | `sudo apt-get install -y --no-install-recommends libwebkit2gtk-4.1-0`, or accept the MiniBrowser / browser fallback |
| a browser tab opens instead | `--check` failed (above) or `MiniBrowser` is missing too; the launcher prints one line about it |
| it exits at once, no window and no tab | both `open_window` and `xdg-open` failed: run `./mabi-launcher.sh serve` and open the printed address yourself |
| `the interface needs busybox` | `sudo apt-get install -y busybox`, or use `cli` |
| the page says *launcher not answering* | the server already went down with the window or the Close button; start it again |
| `Run` starts wine and nothing paints | the session-keys handoff did not happen (launcher started from a headless session, e.g. ssh): check that `$GAMEDIR/logs/web/env` has `DISPLAY` or `WAYLAND_DISPLAY` |

## Repository layout

```
mabi-launcher.sh        the application: actions, the server, the window choice
mabi-webview            compiled window host - committed so a box without gcc still gets a window
webview.c               that host's source (17 KB, recompiled by build/appimage.sh)
ui/index.html           the page: HTML/CSS/JS, no framework, no build step
ui/cgi-bin/mabi-api.sh  the API: bash, one endpoint per button
ui/icon.svg             window and taskbar icon
core/                   the installer and the play command - and the deep reference (core/README.md)
build/                  appimage.sh, AppRun, mabinogi.desktop, mabinogi.svg
```

The AppImage payload mirrors this tree, with `AppRun` as its entry point. The AppImage itself is a **release
artifact**: `dist/` (along with `build/AppDir`, `build/tools`, the wine prefix, the logs and `mabi.env`) is
git-ignored — `.gitignore` keeps a live install out of the repository, since this folder is also a game folder
on the box it was developed on.

## Building the AppImage

```bash
./build/appimage.sh            # dist/Mabinogi-Launcher-x86_64.AppImage, version = UTC date
./build/appimage.sh 1.0.0      # explicit version, into the header pill and the `version` file
```

It stages the tree above into `build/AppDir`, compiles `webview.c` → `mabi-webview` there, writes `version`,
and packs it with `appimagetool` under `APPIMAGE_EXTRACT_AND_RUN=1` (no FUSE or kernel module needed). Output is
~960 KB; attach it to a GitHub release rather than committing it.

## Status

Working end to end on the development box (Pop!_OS 24.04, RTX 2070 + UHD 630 hybrid, wine
`dwproton-10.0-26-x86_64` with `GE-Proton11-16-x86_64`'s DXVK pinned): dependency check, install (packages,
runner download and checksum, prefix, the wine build's own VC++ set, Nexon launcher bootstrap), `status` and
`probe` reporting the real prefix, the launcher and the game running on the dGPU with DXVK's `d3d9`
md5-matching the GPU build in **both** arch trees, frame cap and HUD toggles, and clean stop. The anti-cheat
still ends the session. Client uptime at the kick, one account, GPU dlls pinned to GE-Proton11-16 throughout:
wine 11 at **5m56s, 10m41s, 12m29s, 24m58s** against wine 10 at **27m58s, 43m21s and 95m30s** — the sets do not
overlap, which is why wine 10 is the default, but seven sessions on one account inside a day is a tie-breaker
and not an explanation (`ngs_status_report.md` §11-§14).
`core/README.md` holds the installer's step-by-step detail, the dll-pinning rationale and the failure table.

## Roadmap

Offline runner option for installs behind slow links (the ~340 MB wine tarball is the long pole), versioned
AppImage releases with checksums, and a render-test of the window on a clean Debian box — Debian 13 ships
WebKitGTK under a different soname (`webkitgtk-6.0`), so the `--check`/fallback chain has to be seen to work
there rather than assumed.
