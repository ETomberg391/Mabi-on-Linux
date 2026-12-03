# `core/` — the installer and the play command

The reference for the two scripts that actually build and run the setup: `install_mabi_debian.sh` (host
packages, wine build, prefix, runtime verbs, Nexon launcher) and `start_mabi.sh` (play, stop, status,
probe, frame cap, HUD, raw `wine`/`winetricks` against that prefix). What the project is, why it is
scripted, where the AppImage is, and how the launcher window, the page and its CGI work — that is the
repository's own [`README.md`](../README.md). This file is the detail: the installer's options and six
steps, the dll-pinning rationale, the game folder, diagnostics and the failure table.

The game runs on a **dwproton** build (`dwproton-11.0-17`, wine-11.0 + DXVK 3.1.1-198 + XaliA) that is downloaded, checksum-verified and kept in `~/Games/runners/`. That build's own `files/bin/wine` is called **directly** against the prefix, for setup as well as for play: one wine build, one prefix, nothing wrapping the process tree in between, and **no Python anywhere** — not for install, not for play, not for the launcher. (The tarball does contain a Proton/UMU compatibility tool next to the wine build; it is a Python program and nothing here calls it.) XaliA, the anti-cheat client, still starts, because `PROTON_USE_XALIA` / `XALIA_SUPPORTED_ONLY` are read by wine in that build.

Not affiliated with or endorsed by Nexon. Mabinogi, the Nexon Launcher and the NGS service are their owners' property, and the game client is always fetched from Nexon's own CDN — this repository ships no game files.

Measured on Pop!_OS 24.04, Intel/AMD iGPU + RTX 2070 Max-Q (hybrid, laptop panel wired to the iGPU), `/dev/ntsync` present: a from-nothing install into an empty folder takes **3m49s** when the wine tarball is already in `~/Games/runners` and the winetricks download cache is warm (the tarball itself is ~340 MB down, ~1.6 GB unpacked). That covers the prefix, the runner's DXVK/vkd3d/dxvk-nvapi/ICU dlls, the six runtime verbs and the Nexon launcher bootstrap; the launcher's own ~250 MB `bin/` and the ~16 GB client are downloaded by the launcher after login.

## Installer options

| flag | meaning |
|---|---|
| `--dir DIR` | where the prefix and the game live (default `~/Games/mabinogi`) |
| `--runner NAME` | wine build, `dwproton-*` (default `dwproton-11.0-17-x86_64`); other names must be placed in `~/Games/runners/` yourself |
| `--launcher-setup FILE` | use a local `NexonLauncherSetup.exe` instead of fetching it |
| `--skip-launcher` | build the prefix only; install the launcher by hand |
| `--client DIR` | where the ~16 GB client lives; asked interactively if not given |
| `--check` | report what is missing, change nothing, exit non-zero; every finding carries the machine-readable prefix the launcher window parses |
| `--no-run` | set everything up but do not launch at the end |

## What the installer does

1. **platform** — Debian-family check, normal user, how the administrator password will be obtained (terminal `sudo`, passwordless `sudo`, or a zenity password window when the launcher/AppImage started this with no terminal), hybrid-GPU detection. The window is opened lazily — only when something is actually missing — and the password is checked once there, so a typo costs one window rather than one failure per package; it is held in memory, piped to `sudo -S` for each privileged call, and cleared by an EXIT trap. Nothing in the install runs as root: only `apt-get`, `dpkg --add-architecture` and friends are elevated, so the prefix keeps belonging to you.
2. **host packages** — `curl xz zstd cabextract libvulkan1 mesa-vulkan-drivers vulkan-tools`, then i386 multiarch with `libc6:i386`/`libx11-6:i386` as hard requirements and a list of optional 32-bit libraries as notes, the NVIDIA 32-bit multilib when the driver looks 64-bit only, `/dev/ntsync` and a `vulkaninfo` device check. Anything it cannot install itself prints a `fix` line with the exact `apt-get` command.
3. **runner** — `dwproton` release tarball from the dawn-winery mirror plus its upstream `.sha512sum` asset (verified when reachable).
4. **prefix** — bootstrapped by the build's own wine, then the DXVK / vkd3d-proton / dxvk-nvapi / ICU dlls are placed in `system32` and pinned `native` through `WINEDLLOVERRIDES` on every wine call. Then the runtime verbs the verified prefix needed: `vcrun2010 vcrun2012 vcrun2013 vcrun2015 d3dcompiler_43 d3dx9` (the runner's own `/bin/sh` winetricks at `protonfixes/winetricks`, not apt's — apt's `winetricks` would drag a second wine onto the box). It runs with winetricks' `-q`, which is what makes the redistributor bundles expand their `/q`: without it `vcrun*` opens eight installer windows on your desktop and waits for clicks. A verb already listed in `pfx/winetricks.log` is skipped, so re-running costs nothing.
5. **launcher** — `NexonLauncherSetup.exe` from Nexon's own CDN (`download.nxfs.nexon.com`, NSIS self-extractor, 7.9 MB), installed silently with `/S`; that also registers the NGS anti-cheat service. NSIS lays down only the **bootstrap** — `nexon_launcher.exe`, `Uninstall.exe`, `logo.ico`, the legal notice: 4 files, 11 MB, measured. Its `bin/` (the launcher's own runtime and `nexon_client`, 308 files / 267 MB) is downloaded by `nexon_launcher.exe` on its **first run**, so the installer waits for the file count to stop moving (the copy outlives `setup.exe`) and then calls the bootstrap installed — waiting for `bin/` here would wait forever, and a `wineserver -k` fired mid-copy is what used to leave a 4-file husk that looked like a finished install.
6. **config** — writes `mabi.env` defaults, then settles the client folder (see *Client* below).

### The report lines

Both interfaces read the same text. `say` opens a stage (`== N/6 name`), and each finding is one line
with a fixed eight-character prefix: `  ok    `, `  FAIL  ` (a fault, counted in the exit code),
`  ..    ` (a state that is not a fault — no client downloaded yet, an optional 32-bit library that
this game never loads) and `  fix   `, the exact command that clears the failure above it. Colour is
only emitted on a terminal, so the launcher window and `install.log` get the same report without
escape codes. `ui/cgi-bin/mabi-api.sh` turns those lines into the health-check window's rows and the
install window's stage list, and hands `  fix   ` lines to the copy button — which is why a failure
that the window cannot fix itself (no terminal, no way to ask for the password) still ends with
something you can paste into a terminal.

A missing game client is a `..` note, never a `FAIL`: fetching ~16 GB is the Nexon launcher's job after
login. It is only a fault when `--client DIR` named a folder that exists and holds no client.

## Running

```
./core/start_mabi.sh                       start the launcher (the verified route)
./core/start_mabi.sh stop                  shut this prefix's session down
./core/start_mabi.sh status                runner, prefix, launcher, client, procs, dGPU, toggles
./core/start_mabi.sh hud on|graph|full|off DXVK fps (+frametime) overlay
./core/start_mabi.sh cap 144|0|N           DXVK frame cap (0 = uncapped)
./core/start_mabi.sh wine CMD...           wine in this prefix (winecfg, regedit, cmd, installer...)
./core/start_mabi.sh winetricks VERB...    winetricks verb in this prefix
```

`play` re-links the d3d dlls if they drift (self-healing) and launches `nexon_launcher.exe --in-process-gpu` detached, logging to `$GAMEDIR/logs/session.log` — one log per game folder, so two prefixes on one box cannot overwrite each other's session. Everything is scoped to one prefix: processes are only counted when they carry `WINEPREFIX=$PREFIX` in their environment, so `stop` is a `wineserver -k` plus kills for *this* prefix and can never take down a second install. `play` warns when another prefix already has a launcher session up. An unknown subcommand prints the script's own header as usage and exits 1; `hud`/`cap` only rewrite `mabi.env`, so they do nothing to a running game.

## Tuning: `mabi.env`

`mabi.env` is data, never sourced; only `DXVK_*` and `PROTON_*` keys are exported. It holds one DXVK config line:

```
DXVK_CONFIG=dxvk.maxFrameRate = 144; dxvk.hud = fps
```

The gotcha: **DXVK 3.1.x has no `DXVK_FRAME_RATE` any more**, and setting it is silently ignored — the client ran at ~1400 fps with `DXVK_FRAME_RATE=144` exported. `strings` over the build's own `d3d9.dll`/`dxgi.dll` shows the only relevant keys are `dxvk.maxFrameRate`, `d3d9.maxFrameRate`, `dxgi.maxFrameRate` (HUD is `dxvk.hud`). `start_mabi.sh` migrates an old file on the first run.

GPU selection is pinned for the hybrid case (the laptop panel sits on the iGPU, so leaving it alone puts the game on the wrong GPU): `__NV_PRIME_RENDER_OFFLOAD=1`, `__GLX_VENDOR_LIBRARY_NAME=nvidia`, `__VK_LAYER_NV_optimus=NVIDIA_only`, `VK_LOADER_DRIVERS_SELECT='*nvidia*'`, `DXVK_FILTER_DEVICE_NAME=NVIDIA`, and `DXVK_STATE_CACHE_PATH=$GAMEDIR/GLCache`.

## Why the prefix needs the dll pins

Copying DXVK's files into the prefix is not enough — Wine has builtins for those entry points and answers with them unless they are pinned `native` in `WINEDLLOVERRIDES`. And *existence* proves nothing either: wine's own prefix creation drops builtin stub files named `d3d9.dll`, `dxgi.dll`, `d3d12.dll`… into `system32`, so the check is md5 against the runner's copy. Measured on this box:

| setup | result |
|---|---|
| files copied, no pins | launcher runs, **0 MiB** on the dGPU; a prefix without the `libvkd3d-*` trio dies at once: `err:module:import_dll Library wined3d.dll ... not found` |
| wine's own stubs, never replaced | same shape: launcher starts, its CEF process never appears, session gone in ~15 s |
| `d3d9,d3d11,d3d10core,dxgi,d3d8 = n` + all 16 runner copies by md5 | 8 processes up (`nexon_runtime`, `CrBrowserMain`, 3 renderers, 2× `xalia`), **114-127 MiB** on the RTX 2070 |
| that plus `d3d12,d3d12core = n` | regression: the launcher's CEF GPU process dies ~12 s in (Sentry breadcrumbs: three consecutive `app.gpu-process-crashed`) |

So the pinned set is exactly DXVK's five. `d3d12`/`d3d12core` and `libvkd3d-*` are copied unpinned (Mabinogi's client is D3D9, so a native D3D12 buys nothing), and `nvapi64`, `nvofapi64`, `openvr_api_dxvk` and the ICU set are copied too. `SysWOW64` deliberately gets no d3d dlls: wine >= 9 serves 32-bit apps from the 64-bit host dlls, which is how the verified prefix is laid out and its 32-bit client still renders on the dGPU.

The only pieces a Proton-tool-built prefix holds beyond these are `nvngx.dll` and `_nvngx.dll` — NVIDIA's DLSS pair, downloaded on demand, which nothing in a D3D9 client loads.

## Client

Mabinogi's client (~16 GB) comes off Nexon's CDN through the launcher's own downloader, so the installer cannot fetch it — what it settles is *where* it goes, and it asks:

- already installed → detected by `appdata/Client.exe` and reported with its size;
- `--client DIR` → the folder is created and the exact path to type into the launcher's install dialog is printed, spelled the way wine sees it (`Z:` is the host root), e.g. `./core/install_mabi_debian.sh --client ~/Games/mabinogi/client` → `Z:\home\you\Games\mabinogi\client`;
- interactive → asks whether the client is already there (then validates the folder you name) or which folder to download into (default `$GAMEDIR/client`);
- no terminal → the launcher's own default, `C:\Nexon\Library\mabinogi`, inside the prefix.

The launcher verifies and patches the client on `Play`, so a partially downloaded folder is not lost.

## The game folder and the runner

```
~/Games/mabinogi/      the game folder (the launcher's default)
  pfx/                 the wine prefix (launcher and game inside it by default)
  mabi.env             DXVK toggles, one DXVK_CONFIG line
  logs/                pfx-create, launcher-setup, winetricks-<verb>, session.log (the game session)
  GLCache/             DXVK state cache (DXVK_STATE_CACHE_PATH)
  cache/               downloaded NexonLauncherSetup.exe
~/Games/runners/dwproton-11.0-17-x86_64/    the wine build
$GAMEDIR/logs/web/install.log   the last install run, which the install window reads
```

## Diagnostics

- `./core/start_mabi.sh status` — wine build and version, DXVK version, `/dev/ntsync`, winetricks path, prefix size, client folder and size, launcher state (its folder with a file count once `bin/` is there, or `bootstrap … first run downloads bin/` before that, or `not installed`), live processes of this prefix, other prefixes with a session up, dGPU utilisation, whether the prefix's `d3d9.dll` md5-matches the runner's build (and which dlls are pinned native), and the exported toggles.
- `$GAMEDIR/logs/session.log` — the session's wine/DXVK output; DXVK prints the adapter it found, which is how a wrong-GPU problem shows up.
- `./core/install_mabi_debian.sh --check` — the same questions in one pass, changing nothing, exit non-zero when something is missing. A prefix whose launcher has never run is not treated as broken: the missing `bin/` and the missing client are reported as notes, because only the launcher itself can download them.

## Troubleshooting

| symptom | cause / fix |
|---|---|
| unlocked frame rate despite `DXVK_FRAME_RATE` | DXVK 3.1.x ignores that variable; use `cap N` / `dxvk.maxFrameRate` |
| launcher window never paints, gone in ~15 s, no CEF processes | the prefix's `d3d9.dll` is wine's builtin stub, not DXVK's: `status` says `NOT the runner's DXVK build` and `play` re-links it |
| launcher starts and exits while another install is running | Nexon's launcher is single-instance per machine; `status` prints `other prefix: pid … in …`, close that session first |
| launcher up but 0 MiB on the dGPU | the five DXVK pins are missing, so wine's builtin `dxgi` answers |
| launcher dies in ~12 s, `app.gpu-process-crashed` | `d3d12`/`d3d12core` pinned native — they must stay unpinned |
| `status` says `launcher : bootstrap … first run downloads bin/` | normal on a fresh install: NSIS only lays down the 4-file bootstrap, and `nexon_launcher.exe` fetches its own runtime and client (~250 MB) the first time you log in |
| 32-bit pieces fail to start | i386 multiarch or `libc6:i386` missing (`--check` calls it out) |
| 32-bit GL/Vulkan missing on NVIDIA | install `libnvidia-gl-<ver>:i386` |
| launcher wants the interactive wizard | `./core/start_mabi.sh wine 'Z:\path\NexonLauncherSetup.exe'` |

