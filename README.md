# Mabinogi on Linux — unofficial Wine setup and launcher
<img width="1127" height="658" alt="image" src="https://github.com/user-attachments/assets/83e6e1d1-a386-44dc-85b7-050e722480fe" />

Mabinogi has no Linux build. This repository is a reproducible, script-only way to run the 32-bit Nexon
launcher and the D3D9 client on Debian-family desktops (Debian, Ubuntu, Pop!_OS): a wine build compiled from
upstream 12.0-rc1 with this repository's two identity patches (`build/wine12-h1.sh` → `wine-12.0rc1-h4`) for
the process tree; the GPU dlls come from that same download (`build/runner-tarball.sh` folds GE-Proton11-16's DXVK,
vkd3d-proton, dxvk-nvapi and ICU copies into the runner archive), DXVK's five `d3d*` dlls `native` in the prefix and
checked by md5 in both arch trees; the
VC++ runtime taken from the wine build rather than from winetricks; a machine identity that the prefix answers
with instead of the host's — hostname, MACs and adapter names, disk and volume serials, and the SMBIOS firmware
table (`GetSystemFirmwareTable`) down to the type-1 UUID, written into both the 64-bit and the WoW64 registry
view so the 32-bit client reads it too; NVIDIA PRIME pins for hybrid
laptops — and one launcher window that drives all of it: dependency check, install, wine-environment stats,
frame cap and HUD toggles, GPU/GPU-driver reporting, and Run.

Nothing here is affiliated with Nexon. The launcher and the game client are downloaded from Nexon's own CDN
(`download.nxfs.nexon.com`) on your machine, and the NGS anti-cheat that ships with that launcher runs inside
your prefix exactly as it does on Windows.

## Why it is scripted

The verified prefix is easy to break and hard to rebuild by hand:

- **dll drift.** `play` re-links DXVK when a launcher update or a wine upgrade overwrites `d3d9.dll` with
  wine's builtin stub — that is the "launcher window paints for 15 seconds and vanishes" failure, and it is
  invisible until you compare md5s against the runner's own build.
- **32-bit is not optional.** `NexonLauncherSetup.exe`, `nexon_launcher.exe`, `Mabinogi.exe` and the game's
  `client.exe` are all PE32. Wine 12 runs them through its own wow64 layer, so the patched build holds no i386
  ELF code at all (`files/lib/wine/i386-windows` only); a Proton-based build instead ships `i386-unix` host
  libraries that link the *system* i386 `libc`, which is why the installer still enables i386 multiarch.
- **hybrid laptops.** The eDP panel sits on the iGPU, so without `DXVK_FILTER_DEVICE_NAME` / 
  `VK_LOADER_DRIVERS_SELECT` the game renders on the UHD graphics and nobody notices until the framerate does.
- **the launcher bootstraps itself.** NSIS lays down 4 files; the launcher's own runtime and its client
  downloader (~267 MB) arrive on first run, so "installed" is a moving target — the installer waits for the
  file count to stop moving rather than for `setup.exe` to exit.

So every step is a script that re-checks the whole chain (`status`, `probe`, `--check`) instead of trusting a
one-time manual recipe. There is no python anywhere: the logic is bash, the interface is HTML/CSS/JS, the
server is `busybox httpd`, which is what lets the whole thing ship as one ~2 MB AppImage onto a stock box.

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

**Releases** — the same payload in two forms. The tarball needs no mount at all; the AppImage mounts itself.

```bash
# tarball: no AppImage runtime, no mount, no root (any x86_64 Linux, ssh, containers)
tar xzf Mabinogi-Launcher-x86_64.tar.gz -C mabi && cd mabi && ./AppRun

# AppImage, extracting instead of mounting
chmod +x Mabinogi-Launcher-x86_64.AppImage
./Mabinogi-Launcher-x86_64.AppImage --appimage-extract-and-run
```

A bare `./Mabinogi-Launcher-x86_64.AppImage` works on a FUSE3-only box: measured 2026-12-10 on a machine with
no `libfuse.so.2` and no `/usr/bin/fusermount`, only `fusermount3`, the unmodified AppImage mounted and ran
(exit 0). The current appimagetool runtime speaks FUSE3, so the old "needs fuse2" caveat no longer applies.
Take the tarball when there is no FUSE in reach at all (containers, some ssh and CI setups) or when the FUSE
mount is slow: it is byte-for-byte the same payload with no runtime in front of it. Where mounting is refused
outright the failure reads as a success — `fusermount: mount failed: Operation not permitted` on stderr and
nothing written (a test box hit exactly that on 2026-12-12) — so inside a container or sandbox use the tarball
or `--appimage-extract-and-run`, and check the output rather than the exit status.

**From a checkout** — `./mabi-launcher.sh` (the window), or `./mabi-launcher.sh cli deps` first.

Either way the first run opens Nexon's own launcher window: log in there, and *Play* downloads the ~16 GB
client. The AppImage contains the scripts, the page and the window host — **not** the wine build, not the
client, and not your prefix. The wine build it wants, `wine-12.0rc1-h4` (upstream Wine 12.0-rc1 with this
repository's identity, SMBIOS and environment patches, DXVK/vkd3d-proton/dxvk-nvapi folded in), is a **134 MB**
download from this repository's releases into `~/Games/runners`, verified against the published `sha512sum`; if
that asset is not
reachable it offers to compile the same recipe locally instead of doing it silently. Everything the install
creates lives in `~/Games/mabinogi`, so replacing the AppImage never touches an installed game.

## Requirements

| needed for | package | if it is missing |
|---|---|---|
| the window | `libwebkit2gtk-4.1-0`, `libgtk-3-0` (already present on most desktops) | falls back, see *The window* |
| the page's server | `busybox` — the AppImage and the tarball **carry their own** and put it first on `PATH` | the launcher says so and points at `cli`; the game and every terminal action still work without it |
| the game | four things the host must answer: the **Vulkan loader** (`libvulkan1` / `vulkan-loader` / `vulkan-icd-loader`), a **Vulkan driver for the GPU**, `curl`/`tar`/`xz`/`zstd`, and **glibc 2.38+**. `cabextract` and `vulkan-tools` are for the checks and the optional DirectX step only. 32-bit host libraries (`libc6:i386`, `glibc.i686`, `lib32-*`) are needed **only** by a wine build that ships an `i386-unix` side — the published `wine-12.0rc1-h4` does not, and the installer now reads the build's own layout to decide | `cli deps`, or *Check everything*, names exactly what is missing, in this distribution family's package names |
| which distributions | Debian family (`apt`), Fedora family (`dnf`), **rpm-ostree images** — Bazzite, Aurora, Silverblue — and the Arch family (`pacman`). Anything else is checked and left alone rather than refused. Details, per-family commands and the known walls (arm64, glibc < 2.38, drivers older than DXVK 3.x): [`NON_DEBIAN.md`](NON_DEBIAN.md) | the installer never runs a package transaction it has not named first, and on a read-only image it installs nothing at all |
| building the AppImage | `curl`, `squashfs-tools`; `gcc` optional | `appimagetool` is fetched into `build/tools/`; without `gcc` the committed `mabi-webview` is used as-is |

Where a package is missing the installer needs the administrator password: in a terminal that is the normal
`sudo` prompt, and when it was started from the window or the AppImage — where there is no terminal at all —
a **password window opens on your desktop**. It is asked only when something is actually missing, validated
once, kept in memory and piped to `sudo -S`, and cleared when the installer exits. Only the package
transaction for this box's family is ever elevated (`apt-get`, `dnf`, `pacman`), so the prefix and every game
file stay yours. If neither a terminal nor a window is possible, the installer prints that exact line —
`sudo apt-get install …`, `sudo dnf -y install …`, `sudo pacman -S …` — and stops rather than guessing.

## The launcher

```bash
./AppRun                                       # the window (tarball form)
./Mabinogi-Launcher-x86_64.AppImage cli stats  # the same action in a terminal
./Mabinogi-Launcher-x86_64.AppImage serve 41880  # serve the page, open nothing (ssh, no display)
./Mabinogi-Launcher-x86_64.AppImage --appimage-extract-and-run   # the window, when the mount will not work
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
| `cap N` / `cap auto` / `hud on\|graph\|full\|off` | rewrite the one `DXVK_CONFIG` line in `$GAMEDIR/mabi.env`; `auto` takes the panel's refresh rate | Settings tab, *Frame cap* and *Cap to the panel* |
| `display [probe]` | what the monitor is set to: the host's current mode, and with `probe` what the prefix's own D3D9 path is told | the strip under the Home cards, and the *panel* pill on Settings |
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

`busybox httpd -f -p 127.0.0.1:PORT -h ui`, `PORT` from `MABI_PORT` (default: a random port in 20000-31999, then
+1…+3 — a fixed default collides between two game folders, or with an httpd left listening by a run whose window was
killed). Loopback only: nothing here is reachable from another machine. The CGI answers
`ui/cgi-bin/mabi-api.sh/<action>` — `state`, `check`, `run`, `stop`, `cap`, `hud`, `gpu`, `options`, `load`, `dir`,
`setdir`, `runner`, `runners`, `setrunner`, `setgpupin`, `identity`, `harden`, `diagnose`, `kick`, `bundle`, `watch`,
`watchjob`, `watchstop`, `log`, `report`, `install`, `job`, `shutdown`.

- **Token.** The first response sets a `mabitok` cookie; everything that changes something (`run`, `stop`,
  `cap`, `hud`, `install`, `shutdown`) requires it. `SameSite=Lax` means a page on another origin cannot send
  it, so a random tab in your browser cannot press Run.
- **Long jobs.** `install` starts the installer detached, writes its pid to `$GAMEDIR/logs/web/jobpid` and its
  output to `…/web/install.log`; the page polls `job` and streams the log, so the window stays responsive
  through a 20-minute install and the exit status lands in `jobexit`.
- **Refresh.** The panel's numbers all come from one `start_mabi.sh probe`, and a probe reads the prefix through
  Wine. The page asks for one about every 6 s while its window is focused, and once a minute while it is minimised
  or behind another window -- an unfocused launcher deliberately does not spend that CPU next to a running game.
  Clicking the window reads again at once, and every button re-reads after itself.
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
- **Machine identity.** The Settings tab's *Machine identity* card offers the machines this prefix can answer
  as — the board, BIOS vendor and BIOS date of one real machine, moving together — plus a field that saves the
  current one as an editable profile in `$GAMEDIR/identities/`. The list, the current choice and the hostname
  come from `probe` (`identities`, `identprofile`, `identity`), and the button calls the same
  `core/start_mabi.sh identity use NAME` the terminal calls, so a machine the CPU of this prefix contradicts is
  refused in the page for the same reason it is refused in a terminal. See *Machine identity* in
  `core/README.md`.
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
| `$GAMEDIR/identity.env` | the machine this prefix answers as: hostname, serials, MACs, firmware strings, Windows version (data, never sourced) |
| `$GAMEDIR/identities/` | machine profiles of your own, from `identity new NAME`; `core/identities/` holds the shipped ones |

## Environment overrides

| variable | default | meaning |
|---|---|---|
| `MABI_CORE` | `<launcher dir>/core` (the AppImage sets it to the `core/` inside itself) | where the two core scripts live |
| `MABI_GAMEDIR` | `~/Games/mabinogi` | the game folder: prefix, logs, toggles |
| `MABI_RUNNER` | `$GAMEDIR/pfx/.mabi-runner`, else the saved `RUNNER=` setting, else `~/Games/runners/wine-12.0rc1-h4` | the wine build, for one command only — the prefix's own marker wins, so a prefix is never driven by a build it was not created with; `start_mabi.sh runner NAME` or the Settings tab *saves* the choice |
| `MABI_GPU` | the saved `GPUBUILD=` setting, else the wine build itself when it ships a DXVK (the build this project publishes does), else `~/Games/runners/GE-Proton11-16-x86_64` | which build's DXVK / vkd3d-proton / nvapi / ICU copies get pinned into the prefix; `start_mabi.sh gpupin NAME|default|follow` saves it |
| `MABI_IDENTITY` | the `PROFILE=` line in `$GAMEDIR/identity.env`, else `aero15-2019` | which machine profile a prefix draws — see *Machine identity* in `core/README.md`; for a one-off comparison only |
| `MABI_PORT` | a random port in 20000-31999 | first port to try (+1…+3 after it); pinned only for a terminal |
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
| the window maps, the HUD paints, but the page body stays empty and nothing in it is clickable | the prefix has no font whose **family** is `Arial` / `Times New Roman` / `Courier New` / `Georgia`. `install` fetches them from Microsoft (`core/fetch_corefonts.sh`, on your machine, under Microsoft's EULA) and `play` prints the exact command; renaming Liberation or Noto files to those names does **not** fix it, because matching reads the family inside the file |
### The launcher's own DirectX / VC++ offer: press Cancel

After the client finishes downloading, the launcher pops a window offering to install DirectX and the Visual C++
runtimes. **Cancel it.** That step is `dxwsetup.exe`, and it cannot finish under Wine: its first call is inseng's
`RegisterInstallEngineCallback`, which no Wine build exports, so the window just sits there — 48 minutes in one
measured run, three sockets open, no progress — and clicking Play later lands on a Nexon Security window saying
*"An Error has occured while loading imports. Wrong DLL present."*

Cancelling loses nothing, because this project places the runtime itself: the VC++/UCRT copies come from the wine
build, the `d3dx9` / `d3dcsx` set from `core/fetch_directx.sh`, and every name the client imports is answered by a
Microsoft copy or by a Wine builtin. `core/start_mabi.sh directx --check` prints which is which, and
`core/start_mabi.sh directx` is the command to run if Play really does report *Wrong DLL present*. Measured
2026-12-10 on a second box (Ryzen 5 5600, a from-nothing v1.0.14 install off one AppImage): allowing that window
froze it, cancelling it went in-game on the first attempt.

### The game freezes the moment it starts, on an older GeForce

Symptom: login, download and Play all work, the client window appears, and then nothing renders — the window is
frozen, nothing in it is clickable, and the process just sits there. This is a GPU fault, not a Nexon kick, and
the tools now say which one it was:

```
start_mabi.sh status                         # gpu faults  : kernel Xid 3 this boot, DEVICE_LOST/CS-thread 19 …
journalctl -k -b 0 | grep Xid                # names the pid and comm: pid=… name=client.exe
```

Measured 2026-12-11 on a third box (i7-4785T laptop, **GTX 860M** — first-generation Maxwell, 2 GiB): under
Mesa's open-source NVK driver DXVK died creating one of its own pipelines, and under NVIDIA's 580 driver the
kernel logged shader exceptions against `client.exe` 50 s into the run. What fixed it changed **nothing** in the
renderer, the prefix or the identity — it set the game's own graphics options to their cheapest values:

```
start_mabi.sh stop
start_mabi.sh options cheap      # takes a snapshot first, and prints the command that puts everything back
start_mabi.sh Run
```

That went in world and ran **5 h 04 m** with no new kernel fault and no anti-cheat action. The cheapest settings
are shadows, reflections, glow, whole-screen effects and other-player effects; if you would rather keep some of
them, `start_mabi.sh options show` lists every value and `options KEY=VALUE` sets one at a time. Older GeForce
cards also lose driver support early — NVIDIA's 580 series is the last that supports Maxwell — so if Vulkan
comes back missing on such a box, that is the first thing to check (`vulkaninfo --summary`).

The same box later stopped the fault a second time with a different combination — `gpu show` (stop hiding the
NVIDIA ids), the HUD off, cheapest options, and the game at 1024x768 — reaching character select with
`VK_ERROR_DEVICE_LOST` count 0. That box has since separated the four (its 2026-12-12 write-up,
`new_notes_to_dev.md` §1-2): what decides it is the **pixel count**, and adapter identity does nothing either
way — the fault reproduced identically with the real ids handed out. Settled: not the card, not driver 580,
not this project's prefix or identity, and not the GPU ids DXVK hands out. Two commands do the useful half:

```
start_mabi.sh stop
start_mabi.sh options lowgpu    # clamps the render size to about a megapixel for this seat's panel, effects off
start_mabi.sh options native    # puts the panel's own size back
```

Both snapshot the whole option key first and print the `options restore <file>` line that undoes resolution,
window mode and effects together, and both refuse while the game is up because `Client.exe` owns that key and
rewrites it when it exits. `options cheap` stays for the effects alone. The installer makes the same call for
you: a card of 2048 MiB or less driving more than a megapixel queues the preset for the first start, prints
what it chose and how to undo it, and a small card on a small panel gets the effects-only version instead.
`start_mabi.sh display --low` prints the size it would pick, and the Settings page carries the same choice as
**Small-card preset** / **Panel size**, next to render-size and window-mode dropdowns seeded from your panel.
The first session no longer guesses a size either: with no option key yet, the first `play` writes the panel's
own mode once, and after that the game's Options dialog is the authority.

### The frame cap follows the panel

`install` reads the mode the compositor is actually driving (`xrandr`'s current mode, or the preferred mode under
`/sys/class/drm`) and writes that refresh into `dxvk.maxFrameRate`: on this box it reads `eDP-1 1920x1080 @
143.88 Hz` and defaults the cap to 144. A cap nowhere near the panel is its own kind of broken — 144 on a 60 Hz
laptop only moves the tearing around. To check or change it:

```
start_mabi.sh display          # what the host is driving, plus the cap now set
start_mabi.sh display probe    # also ask the prefix's own D3D9 path (~8 s; the only source that works on Wayland)
start_mabi.sh cap auto         # set the cap to the panel. `cap 60` and `cap 0` (uncapped) still work
```

`status` prints `display : eDP-1 1920x1080 @ 143.88 Hz; frame cap is 144`, and adds a line when the two disagree.

### What the game is told about your GPU

```
start_mabi.sh gpucheck           # no game session needed: adapter, ids and memory, 32-bit and 64-bit
start_mabi.sh gpu show           # stop DXVK handing out fake AMD ids (gpu hide / gpu default to undo)
```

Measured on the main box, `gpucheck` shows DXVK's default already hides the ids (`vendor 0x1002 device 0x73df`)
while the adapter *name* stays the real card, and the memory the client is given is the real card's — 8160 MiB in
the 64-bit view, 3072 MiB in the 32-bit view that `Client.exe` uses. So a 2 GiB laptop is not being told it has a
24 GiB card; what the hide switch does change is that a client reading the adapter name and a check reading the
ids get different hardware. `status` reports the same thing between sessions: `gpu identity` and
`gpu churn : swapchain recreate + ResetSwapChain N …, EDID complaints N this boot` — a display that keeps
renegotiating its mode (a flaky HDMI EDID does exactly that) recreates the swapchain, which is where the fault
above appeared.

That answer is per API, and the split is the part worth knowing. `core/probe/d3d9info{32,64}.exe` runs in the same
`gpucheck`, and asks the **Direct3D 9** path — the one `Client.exe` itself uses — printing the strings it was
handed:

```
adapter 0:  @0     "nvd3dum.dll"
            @512   "NVIDIA GeForce RTX 2070 with Max-Q Design"
            @1024  "\\.\DISPLAY1"
            @1064  vendor 0x10de device 0x1f10 subsys 0x00000000 revision 0x00000000
            desktop mode 1920x1080 refresh 144 Hz  format 22
```

The answer depends on which config is in force, and all three states were measured — `gpucheck` now runs both
probes at both bitnesses and prints a verdict for each:

| config | DXGI, the launcher's own Chromium GPU process | D3D9, `Client.exe`'s own query |
|---|---|---|
| DXVK default, no key set — what this project ships | fake `0x1002:0x73df` | **this box's real `0x10de:0x1f10`** |
| `gpu show` (`hideNvidiaGpu = False` at both levels) | real | real |
| `gpu hide` (`hideNvidiaGpu = True` at both levels) | fake | fake |

So with the shipped default the game's own adapter query is **not** spoofed, only the launcher's is; `gpu hide` does
reach the game. In every state the strings stay Windows-shaped — `nvd3dum.dll`, the real card name, the real
desktop mode — and no Mesa or Vulkan string appears anywhere in the answer.

What each vendor is given, with this project's settings:

| card | what the game is told |
|---|---|
| NVIDIA, any architecture | its own ids, its own name, its own memory — measured above, at both bitnesses |
| AMD GPU or APU (RADV) | its own ids: DXVK's `hideNvidiaGpu` only fires for vendor `0x10de`, and `dxgi.hideAmdGpu` defaults off |
| Intel GPU or iGPU (ANV) | its own ids at DXGI, but `d3d9.hideIntelGpu` defaults to **True** and this client is D3D9 — never measured on Intel hardware here, and the one switch an Intel box hits silently |
| NVIDIA Kepler (GKxxx, driver 470 branch) | this runner ships DXVK 3.x, which states 575.51.02 as its Linux NVIDIA minimum; Kepler belongs on DXVK 1.10.3, so `install` now fails such a box with that reason instead of leaving a black window |

NVIDIA's own support table is the other half: 580.* is the last branch for Maxwell / Pascal / Volta, and 470.* the
last for Kepler. `install` reads `/proc/driver/nvidia/version` and reports which side of that line the box is on
(`ok NVIDIA driver 595.104.02 (NVIDIA GeForce RTX 2070 with Max-Q Design) - within DXVK 3.x's stated minimum`).

## Repository layout

```
mabi-launcher.sh        the application: actions, the server, the window choice
mabi-webview            compiled window host - committed so a box without gcc still gets a window
webview.c               that host's source (17 KB, recompiled by build/appimage.sh)
ui/index.html           the page: HTML/CSS/JS, no framework, no build step
ui/cgi-bin/mabi-api.sh  the API: bash, one endpoint per button
ui/icon.svg             window and taskbar icon
core/                   the installer and the play command - and the deep reference (core/README.md)
core/fetch_corefonts.sh the Microsoft core fonts, fetched on your machine - what makes the login page paint
build/appimage.sh       this tree → one AppImage; also AppRun, mabinogi.desktop, mabinogi.svg
build/wine12-h1.sh      compiles the wine build the project is verified on (upstream 12.0-rc1 + the patch)
build/wine-12.0rc1-identity.patch   18 files: what the Windows API reports about the machine
build/probe/            winesysprobe.c, dxvkcfg.c, smbscan.c - the stand-alone probes the findings came from
tools/                  the measurement harness: paint_check.py (pixels, not eyes), paint_bisect.sh (one
                        suspect per run, on reflink clones), ship_test.sh (install from published assets only),
                        prep_fonts.sh, prep_corefonts.sh, cdp_probe.py, node_probe.py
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
~1 MB; attach it to a GitHub release rather than committing it.

The AppImage deliberately carries no wine build: the wine build is a download, not a payload. The first install
fetches `wine-12.0rc1-h4.tar.xz` (134 MB, checked against the published `sha512sum`) from this repository's
releases into `~/Games/runners` — from the dedicated `runner-wine-12.0rc1-h4` tag, a pin that never moves; the
launcher releases carry the launcher only. If that asset is unreachable the installer offers to run
`build/wine12-h1.sh` itself (30-60
minutes, ~12 GB of scratch, 1.7 GB installed) instead of doing it silently, and `--runner dwproton-10.0-26-x86_64`
/ `GE-Proton11-16-x86_64` download a vendor Proton build instead — which works, but carries no identity patch.
`--check` only reports which is present; it downloads and builds nothing.

## Status

`wine-12.0rc1-h4` — upstream 12.0-rc1 plus this repository's identity, SMBIOS and environment patches — with its own
DXVK v3.2-11 set (GE-Proton11-16's copies, folded into the archive by `build/runner-tarball.sh`) pinned in both arch
trees. Verified end to end: dependency check, install (packages, the
wine build's own VC++ set, Nexon launcher bootstrap, host-path scrub), `status`/`probe` reporting the real
prefix, login, character select, the world rendering textured with zero `wined3d` mappings, `watch` censuses,
and clean stop. `build/runner-tarball.sh` produces the archive the installer fetches and refuses to ship a tree
that fails its own checks: 1.7 GB unstripped → 663 MB staged (debug sections stripped, GE's DXVK set folded in) →
**134 MB** `tar.xz`, no machine paths, no game material, extracted and run (32-bit included) before it is published.

**A from-scratch install paints the login page (2026-12-09).** The blank page was a font, found by prefix
bisection (`tools/paint_bisect.sh` scores the launcher window in pixels instead of by eye): the login page names
`Arial`, `Times New Roman`, `Courier New` and `Georgia`, Wine matches on the family name *stored inside* the font
file, and a prefix that cannot answer them composites a dark background with no glyphs — 0 bright pixels in the
page band, frame stuck at its minimum height (648 px where a painted page measures 698). Delete those faces from
a prefix that paints and it goes blank; put them back into a prefix that has been blank for a week and it paints
again. The installer therefore (1) links the faces from any Proton build already on the box, and (2) otherwise
fetches them from Microsoft through `core/fetch_corefonts.sh` (winetricks' `corefonts` verb, on your machine,
under Microsoft's EULA). Published assets stay clean either way: the runner tarball is 1855 entries of Wine's own
files, the launcher tarball 33 entries of ours, and no Microsoft font or Nexon file is in either.

**...and its second half (2026-12-10, released in v1.0.10).** Font files are not enough on their own: the family
names also have to be **registered**, in `HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts`, and registered
against the prefix's own `C:\windows\Fonts`. A prefix built from nothing inherits Wine's mirror of your desktop's
fonts — 682 entries pointing at `\??\unix\usr\share\fonts\...` — and while every entry in that table is
unresolvable the page never paints: 0.00 % of the page band, against 16.84 % once the Windows table is imported
(same prefix, same runner, same launcher, six samples each way). The installer now ships that table as
`core/registry/software_microsoft_windows_nt_currentversion_fonts.reg` — 60 KB of text, family name to file
mappings, no Nexon and no Microsoft binaries — and imports it into every prefix it builds. If your prefix was
installed before this, `core/start_mabi.sh registry` repairs it in place; `install_mabi_debian.sh --check` tells
you which state you are in.

`core/golden_prefix.sh` remains for local work — export a prefix that works, restore it into another folder — but
a skeleton is **not published**: the one this box produced carries the launcher payload and a login session.

What the anti-cheat does is an open question. `NGS` cuts sessions on every build tried here — client uptime at
the cut, one account, the same GPU pin throughout: wine 11 (GE-Proton11-16) at **5m56s, 10m41s, 12m29s,
24m58s**; wine 10 (dwproton-10.0-26) at **27m58s, 43m21s, 95m30s**; unpatched wine-12.0-rc1 at **21m16s**;
`wine-12.0rc1-h1` / `-h2` at **22m44s, ~30m, 1h55m, 2h36m, 4h49m28s with no cut at all** (the census shows the
client leaving the world on its own: character-select portrait written, sockets closing progressively over 8 s
while it made new connections). Those long sessions are why h1/h2 are the only builds here with a measured
record past an hour; **h3 is the default because it closes the firmware-table gap** (h1/h2 answered this box's
real BIOS, board and machine-id UUID to a 32-bit caller), not because it has a longer session behind it. Two
sessions is a correlation, not a cause, and nothing in this repository claims the kick is solved. Measurements,
the fingerprint inventory and the failed hypotheses are in `STATUS.md` and `ngs_status_report.md`.

Frame rate is a separate, understood problem: the engine's simulation is one thread, and in a crowded area that
thread saturates a core while the GPU sits near idle. `core/start_mabi.sh load [SECONDS] [HUDFPS]` samples that
thread's own CPU time from `/proc/<pid>/task/<pid>/schedstat` and prints the share of one core it used, the
share of 0.2-second windows it filled outright, and — with the on-screen HUD fps as the third argument — the
milliseconds of logic work per frame against the frame budget. One 15-player crowd measured 8.9 fps at 102 % of
a core and 115 ms per frame with the dGPU at 25 %; the game's own graphics options (`options cheap`, or the
in-game dialog) moved that area to 23 fps with no Wine change.

`core/README.md` holds the installer's step-by-step detail, the dll-pinning rationale, the machine-identity
design and the failure table.

## Roadmap

`wine-12.0rc1-h4` is published as its own release, **`runner-wine-12.0rc1-h4`** (134 MB plus its `.sha512sum`); the
app releases carry the launcher only. The installer's first download candidate is that release URL, and `--check`
verifies the hash. Publish a newer build the same way with `./build/publish_runner.sh <build>` — it
checks the `sha512sum` first, uses a logged-in `gh` or
`$GITHUB_TOKEN`, tags the release `runner-<build>`, and `--print` shows the calls without making them. Rebuilding
from source is `build/wine12-h1.sh` + `build/runner-tarball.sh`, 30-60 minutes on a box that cannot fetch the asset.
The from-scratch install against the published asset is measured (`tools/ship_test.sh`, 2026-12-09): it downloads
`wine-12.0rc1-h3`, builds the prefix from nothing, fetches the core fonts, and paints at 16.9 % bright pixels in
the page band. The h3 long session is timed in `STATUS.md`. The AppImage is out as **v1.0.8** (2026-12-09,
`releases/latest` points at it); what is left is a render-test of the window on a clean Debian box — Debian 13 ships
WebKitGTK under a different
soname (`webkitgtk-6.0`), so the `--check`/fallback chain has to be seen to work there rather than assumed. On
the anti-cheat side the next measurements are in `12-6-2026_testing_checklist.md`: alternate the patched and
unpatched runners in a known order with one census each, and separate the identity series from the build
hardening (`-ffile-prefix-map`, no build-id, renamed ntdll version exports), which changed together.
