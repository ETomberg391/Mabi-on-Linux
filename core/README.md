# `core/` — the installer and the play command

The reference for the two scripts that actually build and run the setup: `install_mabi_debian.sh` (host
packages, wine build, prefix, runtime verbs, Nexon launcher) and `start_mabi.sh` (play, stop, status,
probe, frame cap, HUD, raw `wine`/`winetricks` against that prefix). What the project is, why it is
scripted, where the AppImage is, and how the launcher window, the page and its CGI work — that is the
repository's own [`README.md`](../README.md). This file is the detail: the installer's options and six
steps, the dll-pinning rationale, the game folder, diagnostics and the failure table.

The game runs on **GE-Proton11-16** (`GE-Proton11-16-x86_64`: wine-11.0 Staging + DXVK 3.2-11 + vkd3d-proton 1.1-5788 + XaliA) — the build that, on this box, gets the launcher past its login page, installs the client and runs the game with BlackCipher loaded. `dwproton-11.0-17` (wine-11.0 + DXVK 3.1.1-198) remains available through `--runner` and is downloaded the same way. Either build's own `files/bin/wine` is called **directly** against the prefix, for setup as well as for play: one wine build, one prefix, nothing wrapping the process tree in between, and **no Python anywhere** — not for install, not for play, not for the launcher. (The tarball does contain a Proton/UMU compatibility tool next to the wine build; it is a Python program and nothing here calls it. Prefixes are seeded from that build's own `files/share/default_pfx` instead, which is what its Proton tool does.) XaliA, the anti-cheat client, still starts (`xalia.exe` was measured up in a fresh GE-Proton prefix), because `PROTON_USE_XALIA` / `XALIA_SUPPORTED_ONLY` are read by wine in these builds.

Not affiliated with or endorsed by Nexon. Mabinogi, the Nexon Launcher and the NGS service are their owners' property, and the game client is always fetched from Nexon's own CDN — this repository ships no game files.

Measured on Pop!_OS 24.04, Intel/AMD iGPU + RTX 2070 Max-Q (hybrid, laptop panel wired to the iGPU), `/dev/ntsync` present: a from-nothing install into an empty folder takes **25 s** when the wine tarball is already in `~/Games/runners` (measured with the GE-Proton default and no runtime verbs: seed the prefix, place the DXVK/vkd3d/dxvk-nvapi/ICU dlls, install the launcher bootstrap). That is the whole offline part of the job; the launcher's own ~250 MB `bin/` and the ~16 GB client are downloaded by the launcher after login. Adding the runtime verbs with `--vc-verbs` costs several minutes — and is not what the working prefixes use.

## Installer options

| flag | meaning |
|---|---|
| `--dir DIR` | where the prefix and the game live (default `~/Games/mabinogi`) |
| `--runner NAME` | wine build: `GE-Proton*` (default `GE-Proton11-16-x86_64`, downloaded from `GloriousEggroll/proton-ge-custom`) or `dwproton-*` (the dawn-winery mirror); any other build must be placed in `~/Games/runners/` yourself. Step 4 records the chosen build in `$PREFIX/.mabi-runner`, and that marker is what `start_mabi.sh play` and a later repair use, so a prefix is always driven by the build whose dll copies it holds; `--runner` (or `MABI_RUNNER`) overrides it |
| `--launcher-setup FILE` | use a local `NexonLauncherSetup.exe` instead of fetching it |
| `--skip-launcher` | build the prefix only; install the launcher by hand |
| `--client DIR` | where the ~16 GB client lives; asked interactively if not given |
| `--check` | report what is missing, change nothing, exit non-zero; every finding carries the machine-readable prefix the launcher window parses |
| `--no-run` | set everything up but do not launch at the end |
| `--no-proton-prefix` | lay the prefix down by seeding `files/share/default_pfx` instead of running the build's own proton tool. The tool is a python program; use this where python3 must not be installed. **Not the verified shape**: that prefix installs, updates and downloads correctly, yet its launcher never shows a window (see troubleshooting; the installer prints a `FAIL` line when it takes this route) |

## What the installer does

1. **platform** — Debian-family check, normal user, how the administrator password will be obtained (terminal `sudo`, passwordless `sudo`, or a zenity password window when the launcher/AppImage started this with no terminal), hybrid-GPU detection. The window is opened lazily — only when something is actually missing — and the password is checked once there, so a typo costs one window rather than one failure per package; it is held in memory, piped to `sudo -S` for each privileged call, and cleared by an EXIT trap. Nothing in the install runs as root: only `apt-get`, `dpkg --add-architecture` and friends are elevated, so the prefix keeps belonging to you.
2. **host packages** — `curl xz zstd cabextract libvulkan1 mesa-vulkan-drivers vulkan-tools`, then i386 multiarch with `libc6:i386`/`libx11-6:i386` as hard requirements and a list of optional 32-bit libraries as notes, the NVIDIA 32-bit multilib when the driver looks 64-bit only, `/dev/ntsync` and a `vulkaninfo` device check. Anything it cannot install itself prints a `fix` line with the exact `apt-get` command.
3. **runner** — the release tarball of the chosen build (GE-Proton from `GloriousEggroll/proton-ge-custom`, dwproton from the dawn-winery mirror), checksum-verified: the dwproton release publishes a `.sha512sum` asset next to the archive, GE-Proton publishes none, so a `*.sha512` kept beside the archives in `~/Games/runners/` is the local record checked instead when the asset is unreachable. GE-Proton's archive is named for its release tag and unpacks to `<tag>-x86_64`.
4. **prefix** — created by the runner build's own `proton` tool (`proton run cmd /c ver` with `STEAM_COMPAT_DATA_PATH=$GAMEDIR`, which puts the prefix exactly at `$GAMEDIR/pfx`); that is the origin whose launcher renders. `--no-proton-prefix`, or a build with no `proton` script or no `python3` on the host, falls back to seeding `files/share/default_pfx` (hives, the winsxs manifests and the VC++ runtime included, its relative symlinks rewritten to absolute paths inside the runner) and booting that by the build's wine; a build with no `default_pfx` is bootstrapped by wine alone. Either way the DXVK / vkd3d-proton / dxvk-nvapi / ICU dlls are then placed in `system32` and pinned `native` through `WINEDLLOVERRIDES` on every wine call, the build's bundled fonts are linked into `drive_c/windows/Fonts` the way Proton's own tool does it (a `default_pfx` seed leaves that directory empty), and the VC++ set is verified to be the build's own copies — `start_mabi.sh` re-pins them on every launch, because winetricks' `vcrun*` verbs drop Microsoft's copies there and every prefix carrying them dies the same way (4 MiB stack overflow in the launcher's Electron coreapp, `0xc00000fd`, right after its version line). That is why `--vc-verbs` (`vcrun2010 vcrun2012 vcrun2013 vcrun2015 d3dcompiler_43 d3dx9`) is **off by default**; when it is asked for, the runner's own `/bin/sh` winetricks at `protonfixes/winetricks` is used (apt's `winetricks` would drag a second wine onto the box), with `-q` so the redistributor bundles expand their own `/q` instead of opening eight installer windows, and a verb already in `pfx/winetricks.log` is skipped.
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

`play` re-links the d3d dlls if they drift (self-healing) and launches `nexon_launcher.exe` with the switch set in the table below, detached, logging to `$GAMEDIR/logs/session.log` — one log per game folder, so two prefixes on one box cannot overwrite each other's session. `MABI_ARGS` overrides the whole set. Everything is scoped to one prefix: processes are only counted when they carry `WINEPREFIX=$PREFIX` in their environment, so `stop` is a `wineserver -k` plus kills for *this* prefix and can never take down a second install. `play` warns when another prefix already has a launcher session up. An unknown subcommand prints the script's own header as usage and exits 1; `hud`/`cap` only rewrite `mabi.env`, so they do nothing to a running game.

### The configuration verified working on this box

| item | value |
|---|---|
| runner | `GE-Proton11-16-x86_64` (wine-11.0 Staging + DXVK 3.2-11 + vkd3d-proton 1.1). The prefix's own `.mabi-runner` marker decides which installed build drives it; `--runner` / `MABI_RUNNER` override it |
| prefix origin | **the runner build's own `proton` tool must create it** (the Lutris route: `version: custom` with `custom_wine_path` → `files/bin/wine`; here `install_mabi_debian.sh` runs `proton run cmd /c ver` with `STEAM_COMPAT_DATA_PATH=$GAMEDIR`). Reproduced 2026-12-04: a fresh install on that route showed `Nexon Global Launcher` 1024×650 and a `--type=gpu-process` child within 10 s of the first run, with the pristine launcher payload; a prefix seeded from `files/share/default_pfx` stays windowless with everything else identical. Read it without starting anything: a Proton-created prefix holds `$PREFIX/creation_sync_guard`, `drive_c/vrclient/bin/vrclient_x64.dll` and `drive_c/openxr/wineopenxr64.json`, none of which the seed route creates — `start_mabi.sh status` prints the origin |
| launcher switches | `--no-sandbox --disable-gpu-sandbox --disable-features=CalculateNativeWinOcclusion --disable-backgrounding-occluded-windows --disable-renderer-backgrounding --disable-background-timer-throttling` |
| never pass | `--in-process-gpu` (coreapp `int3` crash ~10 s in), `--disable-gpu` (page loads, nothing presents), `--enable-logging=stderr` / `--v=1` (corrupts `nexon_runtime`'s ZeroMQ-over-stdio IPC; the launcher quits ~20 s in) |
| HUD, frame cap | `DXVK_CONFIG` as an environment variable: `dxvk.hud = fps; dxvk.maxFrameRate = 144; dxgi.hideNvidiaGpuInfo = True`. Under Lutris that belongs in `system: env:` — Lutris 0.5.23 has no `dxvk_configuration` option and silently drops one written into the game config. `dxgi.hideNvidiaGpuInfo` is what the working Lutris config carries; it has no bearing on the windowless-prefix problem (A/B through `mabi.env`: 90 s, no GPU child either way) |
| sync | `/dev/ntsync` present and used; the working Lutris config additionally sets esync, which is harmless next to it |
| hybrid GPU | `__NV_PRIME_RENDER_OFFLOAD=1`, `__GLX_VENDOR_LIBRARY_NAME=nvidia`, `DXVK_FILTER_DEVICE_NAME=NVIDIA` — without them the launcher sits at 0 MiB on the dGPU. The loader filter (`VK_LOADER_DRIVERS_SELECT`) and the device filter have no bearing on the blank-page problem above: the same filters render fine in a working prefix |
| client | `pfx/drive_c/Nexon/Library/mabinogi` is the launcher's own default location; `appdata/Client.exe` inside a folder is what tells `start_mabi.sh` a client lives there |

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

Beyond the dlls, a Proton-tool-built prefix holds two more things the runner's `default_pfx` does not: NVIDIA's DLSS pair `nvngx.dll`/`_nvngx.dll` (downloaded on demand, and nothing in a D3D9 client loads them), and **`drive_c/windows/Fonts`**, which Proton's `create_fonts_symlinks` fills with symlinks into the build's `files/share/fonts` and `files/share/wine/fonts` - a seeded prefix has an empty `Fonts` directory (measured: 0 entries versus 20). `install_mabi_debian.sh` makes those links itself; `status` reports the count.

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
~/Games/runners/GE-Proton11-16-x86_64/       the wine build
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
| launcher window never paints, gone in ~15 s, no `nexon_client.exe` | the prefix's `d3d9.dll` is wine's builtin stub, not DXVK's: `status` says `NOT the runner's DXVK build` and `play` re-links it |
| launcher starts and exits while another install is running | Nexon's launcher is single-instance per machine; `status` prints `other prefix: pid … in …`, close that session first |
| launcher up but 0 MiB on the dGPU | the five DXVK pins are missing, so wine's builtin `dxgi` answers |
| launcher dies in ~12 s, `app.gpu-process-crashed` | `d3d12`/`d3d12core` pinned native — they must stay unpinned |
| launcher starts, `logs/session.log` reaches `D3D11InternalCreateDevice`, then stops: no window, no error | **another launcher instance holds the single-instance lock** — it is per machine, not per prefix, so a launcher left running in a *different* prefix (or an old prefix you moved aside) makes this one initialise and then give up drawing. `start_mabi.sh stop` only clears this prefix's processes; check the other one (`pgrep -af nexon_client`) and stop it there. This was for a while the project's whole explanation for windowless runs, and it is not complete: see the next row |
| no `Nexon Global Launcher` window at all — every launcher window stays `IsUnMapped`, no `--type=gpu-process` child exists, `--remote-debugging-port=9777` never listens in 60 s and the launcher dir never gains `nexon_agent_*` logs (`ProgramData/Nexon/Common` absent); or, in the same shape on other days, the window maps at the right geometry, `nexon_runtime_debug.log` logs `did-finish-load main https://nxl.nxfs.nexon.com/nxl/login`, and the screen is blank (white, later white with black bands) | **the prefix's origin**: Chromium's GPU path never starts in a prefix seeded from `files/share/default_pfx` or bootstrapped by wine alone, so the login `BrowserWindow` — created hidden, shown on first paint — is never shown. Confirmed by reproduction rather than inference: `install_mabi_debian.sh` on its proton-tool default gave a prefix in which the same scripts, the same environment and the pristine payload (`app.asar` md5 `4ad39e341b0ec74c1152d3c3f569f609`) spawned a GPU child and mapped `Nexon Global Launcher` 1024×650 in 10 s, while the seeded prefix stayed windowless. Everything else was ruled out by direct swap or by running both prefixes side by side: launch args (the same set reaches `nexon_client.exe` in both), the dll set (636 vs 634 files; `ucrtbase`, `ntdll`, `vulkan-1`, `xinput1_3` md5-identical), `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion` (19045 / 21H1 in both), `bin/config.json`, fonts (20 entries in both), the `enable_debug` marker, `window-state.json`, the `NGS` keys, the client folder, the prefix path, `dxgi.hideNvidiaGpuInfo = True`, and our patched `app.asar` — which only adds `main/trace-shim.js` plus `T()` trace calls in `main.js`, `main/m-loader.js`, `main/modules/__conf/config.js` and `main/modules/__utils/windows-api.js`, i.e. diagnostics, never a fix. **No Chromium switch fixes it**: `--in-process-gpu` crashes the coreapp (`0x80000003 … nexon_client+0x4980099: int3`) and `--disable-gpu` gives the white-with-black-bands picture. Fix = rebuild the prefix on the proton-tool route with `core/install_mabi_debian.sh`; the mechanism behind the difference is still unexplained, so do not re-litigate it with switches |
| `GPU process exited unexpectedly: exit_code=1` (×3), or the splash appears for a few seconds and closes | the shape seen while the single-instance fight above was in progress, and while the prefix's DXVK dlls were not the runner's copies. `play` still passes `--disable-gpu-sandbox`; the runs that first "proved" it necessary were confounded, so treat it as inherited from the verified setup rather than re-verified |
| `err:virtual:virtual_setup_exception stack overflow` (`0xc00000fd`, 4 MiB guest stack) at the end of `logs/session.log` | a helper thread, not the browser process, and it only ever showed up in the windowless runs described two rows above: every run that reached `Presenter: Changing present mode` logged zero faults. The earlier explanation in this table (winetricks' UCRT/MSVCP copies making the coreapp recurse) was **wrong** — measured: re-pinning the runner's `ucrtbase`/`msvcp140*`/`vcruntime140*` changes nothing, and the same prefix renders fine on either dll set, with either prefix's registry hives, with either launcher payload, and with or without the `enable_debug` marker. `link_runtime` stays because it is what Proton keeps in a prefix, not because it fixes anything |
| `status` says `launcher : bootstrap … first run downloads bin/` | normal on a fresh install: NSIS only lays down the 4-file bootstrap, and `nexon_launcher.exe` fetches its own runtime and client (~250 MB) the first time you log in |
| 32-bit pieces fail to start | i386 multiarch or `libc6:i386` missing (`--check` calls it out) |
| 32-bit GL/Vulkan missing on NVIDIA | install `libnvidia-gl-<ver>:i386` |
| launcher wants the interactive wizard | `./core/start_mabi.sh wine 'Z:\path\NexonLauncherSetup.exe'` |

