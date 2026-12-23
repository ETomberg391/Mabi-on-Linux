# Mabinogi on Linux

Scripts plus a launcher window that install and run the Windows Mabinogi client under Wine on Linux. Install and
play are confirmed on Pop!_OS 24.04, Ubuntu 24.04, Ubuntu 26.04 and Bazzite.

<img width="1130" height="705" alt="Mabinogi Launcher v1.0.30.1r2: ready to play, prefix 18G, client 16G, wine-12.0-rc1 build wine-12.0rc1-h5" src="docs/launcher.png" />

## Features

- AppImage GUI launcher: dependency check, install, Run/Stop, frame cap, HUD, display mode, GPU reporting, machine identity, session log.
- Patched runner `wine-12.0rc1-h5` — upstream Wine 12.0-rc1 with this repository's identity, SMBIOS, environment and LFH heap-reuse patches, with XComposite-enabled `winex11.so`.
- One download carries wine + DXVK: GE-Proton11-17's DXVK v3.2-24, vkd3d-proton, dxvk-nvapi and ICU copies are folded into the runner archive by `build/runner-tarball.sh`; `play` re-links the `d3d*` dlls in both arch trees on every launch.
- Installer `core/install_mabi_debian.sh`: host packages, prefix, Microsoft font faces, Nexon launcher bootstrap, host-path scrub.
- The launcher's own DirectX / VC++ 2010 dependency window is sealed away: `start_mabi.sh prereq` writes the registry keys its install scripts check (those installers cannot finish under Wine), and `play` re-seals on every start. Microsoft's DirectX Jun2010 dlls come from Microsoft's own package (`directx`).
- Diagnostics: `status`, `diagnose`, `gpucheck`, `kick`, `hardening`, `bundle`.
- No Python at install time or at play time: bash, `busybox httpd`, HTML/CSS/JS. The launcher ships as one AppImage.
- Not Debian-only: the installer reads `/etc/os-release`, picks a package family (`apt` / `dnf` / `pacman` /
  `rpm-ostree`) and installs in that family's names. See [`NON_DEBIAN.md`](NON_DEBIAN.md).
- Not affiliated with Nexon. The launcher and client download from Nexon's own CDN (`download.nxfs.nexon.com`) on your machine, and the NGS anti-cheat runs inside your prefix as it does on Windows.

## Requirements

| | |
|---|---|
| Distribution | Install and play confirmed: Pop!_OS 24.04, Ubuntu 24.04, Ubuntu 26.04, and one Bazzite report. SteamOS 3.9.5 on Steam Deck LCD (1.0.30.1r1): installer, prefix, fonts, DXVK on RADV, Nexon launcher and the 16 GiB game client rendered; an 84-minute in-world session was monitored (no issue-#1-style collapse; see `notes/1.0.30.1r1-steamdeck.md`). Arch / Fedora / other rpm-ostree images: [`NON_DEBIAN.md`](NON_DEBIAN.md) |
| Architecture | x86_64. No arm64 build is published |
| 32-bit | Wine 12's WoW64 layer runs the PE32 client, and the published runner ships no `i386-unix` code, so no multiarch is needed. Vendor Proton builds do ship `i386-unix` and need `libc6:i386` / `glibc.i686` / `[multilib]`; the installer reads the build's own layout and names what is missing |
| Graphics | Vulkan loader (`libvulkan1`) and a Vulkan driver for the GPU. DXVK 3.x inside, whose stated NVIDIA minimum is 575.51.02 |
| Display | X11 session, or Wayland through XWayland — the runner ships `winex11.so` only |
| Disk | ~16 GB client plus ~1.6 GB runner; the installer warns when the filesystem has under 40 GiB free |
| glibc | 2.38 or newer |
| Window | `libwebkit2gtk-4.1-0`, `libgtk-3-0`; falls back to WebKit's MiniBrowser, then to a browser tab |
| Page server | `busybox` for `httpd` — the AppImage and the tarball carry a static one and put it first on `PATH`; only a checkout needs the package, or `cli` |

## Quick Start

Release page: one AppImage and one tarball, the same payload.

The player-facing walkthrough — install, the settings worth knowing, the troubleshooting list, distro choice —
lives in [docs/guide.md](docs/guide.md).

```bash
chmod +x Mabinogi-Launcher-x86_64.AppImage
./Mabinogi-Launcher-x86_64.AppImage      # the window: Install, then Run the game
```

Install fetches the runner (`wine-12.0rc1-h5`, 123 MB, from the `runner-wine-12.0rc1-h5` release into
`~/Games/runners`, checked against the published `sha512sum`), builds the prefix, then Nexon's own launcher
window opens: log in there and *Play* downloads the ~16 GB client. The AppImage carries no wine build, no
client and no prefix, so replacing it never touches an installed game. Everything the install creates lives in
the game folder, `~/Games/mabinogi` by default.

Where a host package is missing, the installer names the transaction first and then asks for the password: in
the terminal, or in a desktop window when it was started from the launcher or the AppImage. On a read-only image
(Bazzite, Aurora, Silverblue) it installs nothing at all and prints the command instead.

No FUSE, or a container: use the tarball or extract-and-run. A mount refusal prints
`fusermount: mount failed: Operation not permitted` and writes nothing, so read the output, not the exit code.

```bash
tar xzf Mabinogi-Launcher-x86_64.tar.gz -C mabi && cd mabi && ./AppRun
./Mabinogi-Launcher-x86_64.AppImage --appimage-extract-and-run    # or APPIMAGE_EXTRACT_AND_RUN=1
./Mabinogi-Launcher-x86_64.AppImage cli deps                      # the same actions in a terminal
./Mabinogi-Launcher-x86_64.AppImage serve 41880                   # page only, no window (ssh)
```

From a checkout: `./mabi-launcher.sh` for the window, or the two core scripts directly:

```bash
core/install_mabi_debian.sh --dir ~/Games/mabinogi    # builds packages, prefix, fonts; --check reports only
core/start_mabi.sh                                    # play
```

## Commands

`core/start_mabi.sh` drives one game folder. Prefix it with `MABI_GAMEDIR=<dir>` to aim at another.

| verb | what it does |
|---|---|
| `play` | start the game (Nexon launcher route), re-linking the DXVK dlls first |
| `stop` | shut the game and launcher down cleanly (`wineserver -k`, scoped to this prefix) |
| `status` | runner, prefix, install size, GPU and kernel GPU faults, display mode, current toggles |
| `options [show\|cheap\|lowgpu\|native\|KEY=VALUE]` | the game's own graphics and entity options. `cheap` = effects off, `lowgpu` = render size clamped to about a megapixel, `native` = the panel's own size. Each change snapshots the key and prints the `options restore <file>` line; refused while the game is up |
| `cap 144\|0\|auto\|N` | DXVK frame cap (`auto` = the panel's refresh, `0` = uncapped) |
| `hud on\|graph\|full\|off` | the DXVK overlay: fps, frametime graph, device and api lines |
| `gpucheck [SECS]` | what GPU DXVK will report in this prefix, without playing: DXGI and D3D9, both bitnesses |
| `identity [show\|list\|use NAME\|new NAME\|verify\|reset\|apply\|win10\|win11]` | the machine this prefix answers as |
| `hardening` | patch level read out of the runner binaries, what the prefix answers for the machine, one fix line per open item |
| `diagnose` | blank-login-page report: ok / fix / note per thing that can stop the page painting. Read-only |
| `kick [SECONDS]` | reconstruct a finished session: Nexon kick vs GPU device-lost vs clean exit |
| `bundle` | reports, logs and versions into `logs/mabi-report-*.tar.gz`, for a bug report |
| `update [--force]` | whether a newer launcher AppImage or published runner is out (GitHub, cached a day) |
| `runner [NAME]` | list the wine builds on this box, or pick one and re-pin this prefix's dlls to it |
| `gpupin [NAME\|default\|follow]` | which build supplies the pinned d3d / vkd3d / nvapi dlls |
| `display [probe\|--low]` | what the monitor is set to, on the host and in the prefix (`--low` = the small-card clamp) |
| `wine CMD...` | any wine command in this prefix: `winecfg`, `regedit`, `cmd` |
| `winetricks VERB...` | a winetricks verb in this prefix (the runner's own `/bin/sh` winetricks, not apt's) |

Also in the same script: `dxvk`, `load`, `probe`, `gpu show|hide|default`, `directx`, `redist`, `watch`, `ngs`,
`scrub`, `registry` — the header of `core/start_mabi.sh` describes each.

Installer flags — `--check`, `--dir`, `--runner`, `--gpu-build`, `--client`, `--no-run`, `--fonts`, `--vc-verbs`,
`--skeleton`, `--launcher-setup`, `--skip-launcher` — are the header of `core/install_mabi_debian.sh`.

## Machine identity

- The prefix answers as one machine instead of the host: hostname, MACs and adapter names, disk and volume serials, the SMBIOS firmware table down to the type-1 UUID, and the Windows version surface.
- `$GAMEDIR/identity.env` holds it, and it is data, never sourced. The install draws one at the end of stage 4 and prints which machine the prefix now answers as, so the first `Play` starts on a complete prefix; `MABI_IDENTITY=NAME` picks a profile for a fresh prefix, and once a folder has an `identity.env` its `PROFILE` line wins, so two game folders can answer as two machines on one box.
- `core/identities/*.env` are the shipped profiles (`aero15-2019` is the default); `identity new NAME` saves the current one into `$GAMEDIR/identities/` for editing.
- The tree is written into both the 64-bit and the WoW64 registry view, because the 32-bit client reads the redirected one; `identity show` says whether both are there, `identity verify` checks it.

## Troubleshooting

- Login page stays blank: run `core/start_mabi.sh diagnose`. The usual cause is the Microsoft font families (`Arial`, `Times New Roman`, `Courier New`, `Georgia`) or their registry entries: `core/install_mabi_debian.sh --fonts`, then `core/start_mabi.sh registry`. Renaming Liberation or Noto files does not fix it — matching reads the family name inside the file.
- The patcher or launcher offers to install DirectX and the Visual C++ runtimes: press Cancel. `dxwsetup.exe` cannot finish under Wine and wedges; this project places those runtimes itself. If Play then reports *Wrong DLL present*, run `core/start_mabi.sh directx`.
- Client window appears and freezes on an older GeForce: that is a GPU fault, not an anti-cheat kick. `status` counts kernel Xids, `journalctl -k -b 0 | grep Xid` names the pid. Fix: `stop`, then `options lowgpu`.
- Small card (2048 MiB or less): `options lowgpu`, `options native` to undo. The installer queues the same preset on first start and prints the undo line.
- Launcher window paints for a few seconds and vanishes, or the HUD paints over an empty page: the `d3d9.dll` copies were overwritten by Wine's builtin stub. `play` re-links them; `status` reports whether they match the runner.
- Page says *launcher not answering*, or a port is taken: the server listens on loopback only, on a random port in 20000-31999 (+1…+3 after it). Start the launcher again, or pin a port with `MABI_PORT`.
- `mabi-webview: no WebKitGTK (…)`: install `libwebkit2gtk-4.1-0` (Debian family) or `webkit2gtk-4.1` (Arch/SteamOS; the old `webkit` name is not a package), or accept the MiniBrowser / browser fallback (on Steam Deck the AppImage opens the page in Chrome/Firefox when the portal works, or launches a Flatpak browser directly), or use `cli`.
- `Run` starts Wine and nothing paints: the launcher was started from a headless session. `logs/web/env` has to carry `DISPLAY` or `WAYLAND_DISPLAY`.
- Low framerate in a crowded area: the engine's simulation is one thread. `load [SECS] [HUDFPS]` measures it; `options cheap` moves the number more than any driver change.

## Files

```
~/Games/mabinogi/                     the game folder (MABI_GAMEDIR; saved in ~/.config/mabinogi-launcher/config)
  pfx/                                the Wine prefix. .mabi-runner and .mabi-gpu record which builds drive it
  logs/                               session.log, web/ (httpd pid, token, install job), mabi-report-*.tar.gz
  cache/fonts/                        downloaded Microsoft font faces
  identity.env                        the machine this prefix answers as
  identities/                         your own profiles, from `identity new`
  mabi.env                            the toggles: one DXVK_CONFIG line (frame cap, D3D9 frame latency, compiler threads, HUD)
~/Games/runners/wine-12.0rc1-h5/      the wine build, downloaded and sha512-verified
core/identities/                      the shipped machine profiles
```

`MABI_CORE`, `MABI_GAMEDIR`, `MABI_RUNNER`, `MABI_GPU`, `MABI_IDENTITY`, `MABI_PORT` outrank the saved config.
Prefix one command with them (`MABI_RUNNER=name ./core/start_mabi.sh play`) so the override cannot outlive the
call: an `export` left in a shell points every later command at that prefix, and `play`, `status` and `probe`
then report a one-off.

## Known limits

- The client is 32-bit: `NexonLauncherSetup.exe`, `nexon_launcher.exe`, `Mabinogi.exe` and `client.exe` are PE32; only the newer `Client.exe` is PE32+.
- Nexon's anti-cheat (NGS) ends sessions on every build tried here. The runner carries the identity, SMBIOS and environment patches so a prefix answers as one consistent Windows machine instead of returning the host's own values or nothing at all; nothing here claims that solves the kick and no timeline can be promised. Session timings and the machine-identity inventory are in `notes/STATUS.md` and `notes/ngs_status_report.md`.
- No Wayland-native path is tested: the runner ships `winex11.so` only, so a Wayland desktop runs the game through XWayland.
- Long-session AMD/Intel gameplay is still untested project-wide; everything measured for hours-long sessions here is on NVIDIA. Steam Deck LCD (SteamOS 3.9.5, AMD VanGogh, RADV 26.1.99) was verified for install, prefix, DXVK device (32/64-bit), Nexon launcher and the real game client in 1.0.30.1r1: FPS 33–48 at the 60/48 cap, main thread typically 99% of one core, RSS +~0.8 GB over 81 minutes with no swap/PSI pressure, no GPU faults or kicks; the 84-minute session ended when SteamOS auto-suspended and resumed, not from a client fault. `status`, `watch` and `bundle` record AMD sysfs clocks/VRAM/GTT, temperatures, client RSS/swap, zram and memory PSI. Fresh-install note: `play` passes `d3dx9_43=native,builtin` so the launcher-spawned `Client.exe` loads Microsoft's D3DX9 from `appdata` instead of Wine's builtin (which dragged `wined3d`/`opengl32` into the DXVK process before 1.0.30.1r1).
- No Steam, Proton, Lutris, Heroic or Bottles involvement, and that is deliberate: those launchers run unpatched Wine builds, which is how sessions end up cut. The runner's `wine` is called directly against the prefix.

## More

- `core/README.md` — the reference: installer stages, dll pinning, identity design, the failure table.
- `notes/` — working notes and measurement logs.
- `docs/guide.md` — the player-facing guide (install, settings, troubleshooting, distro choice).
- `docs/linux-list.csv` — the tested and failed configuration list (the data behind the guide's sheet).
