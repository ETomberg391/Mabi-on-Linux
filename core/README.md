# `core/` — the installer and the play command

The reference for the two scripts that actually build and run the setup: `install_mabi_debian.sh` (host
packages, wine build, prefix, runtime verbs, Nexon launcher) and `start_mabi.sh` (play, stop, status,
probe, frame cap, HUD, raw `wine`/`winetricks` against that prefix). What the project is, why it is
scripted, where the AppImage is, and how the launcher window, the page and its CGI work — that is the
repository's own [`README.md`](../README.md). This file is the detail: the installer's options and six
steps, the dll-pinning rationale, the game folder, diagnostics and the failure table.

The game runs on a **pair**: wine comes from **wine-12.0rc1-h4** (`~/Games/runners/wine-12.0rc1-h4` — upstream Wine 12.0-rc1 compiled by `build/wine12-h1.sh` with `build/wine-12.0rc1-identity.patch` and `build/wine-12.0rc1-smbios.patch` applied) while the GPU dlls pinned into the prefix come from **GE-Proton11-16** (`GE-Proton11-16-x86_64`: DXVK 3.2-11 + vkd3d-proton 1.1-5788 + dxvk-nvapi + XaliA). The split is measured, not stylistic: a prefix holds some 1350 symlinks in `system32`/`SysWOW64` pointing at the build that created it, and those files *are* its builtin dlls, so pinning the five `d3d*` dlls by md5 to the GPU build is what keeps a wine A/B one variable instead of two. Measured 2026-12-06 with that pin identical in every case: client uptime at the session end was 5m56s, 10m41s, 12m29s and 24m58s under GE-Proton11-16's wine (11.0 Staging), 27m58s, 43m21s and 95m30s under dwproton-10's wine (10.0 CachyOS), 21m16s under unpatched wine-12.0-rc1, and **4h49m28s with no cut at all** under `wine-12.0rc1-h1` — two sessions of that length is a correlation, which is why h1 is the default and not the answer. `dwproton-10.0-26`, `dwproton-11.0-17` and `GE-Proton11-16` stay selectable as the wine build through `--runner`, downloaded the same way. Every build's own `files/bin/wine` is called **directly** against the prefix, for setup as well as for play: one wine build, one prefix, nothing wrapping the process tree in between, and **no Python anywhere** — not for install, not for play, not for the launcher. (The Proton tarballs do contain a Proton/UMU compatibility tool next to the wine build; it is a Python program and nothing here calls it. Prefixes are seeded from that build's own `files/share/default_pfx` instead, which is what its Proton tool does.) XaliA, Proton's XAudio stand-in, only starts under those builds: `PROTON_USE_XALIA` / `XALIA_SUPPORTED_ONLY` are Proton extensions, and neither the compiled build nor any other vanilla build reads them, so an h1 session has no `xalia.exe` in its process list — measured, `grep -c xalia logs/session.log` = 0 on the current prefix.

Not affiliated with or endorsed by Nexon. Mabinogi, the Nexon Launcher and the NGS service are their owners' property, and the game client is always fetched from Nexon's own CDN — this repository ships no game files.

Measured on Pop!_OS 24.04, Intel/AMD iGPU + RTX 2070 Max-Q (hybrid, laptop panel wired to the iGPU), `/dev/ntsync` present: a from-nothing install into an empty folder takes **25 s** once the wine build is on disk — for the downloadable runners that means the tarballs in `~/Games/runners`, for the default `wine-12.0rc1-h4` it means the published asset was fetched (663 MB) or `build/wine12-h1.sh` has finished (30-60 min of compiling, ~12 GB of scratch, 1.7 GB installed unstripped, `ld` needs ~5 GB of RAM at peak). What the 25 s covers: seed the prefix, place the DXVK/vkd3d/dxvk-nvapi/ICU dlls from the GPU build, install the launcher bootstrap. That is the whole offline part of the job; the launcher's own ~250 MB `bin/` and the ~16 GB client are downloaded by the launcher after login. Adding the runtime verbs with `--vc-verbs` costs several minutes — and is not what the working prefixes use.

## Installer options

| flag | meaning |
|---|---|
| `--dir DIR` | where the prefix and the game live (default `~/Games/mabinogi`) |
| `--runner NAME` | wine build. The default `wine-12.0rc1-h4` **is** downloaded: `build/runner-tarball.sh` publishes it as a GitHub release asset (134 MB, plus a `.sha512sum` sidecar the installer fetches and verifies). The installer probes, in order, `$MABI_RUNNER_URL`, then `…/releases/download/runner-<name>/<name>.tar.xz` (the dedicated tag `runner-wine-12.0rc1-h4`, a pin that never moves), then `…/releases/latest/download/<name>.tar.xz` — and prints which one answered. The dedicated tags are the only runner assets today (`-h4`, `-h3`, `-h1`): the app releases carry the launcher, not the runner, so the last probe is a fallback rather than a live path. If no asset is reachable the installer offers to compile it on the spot with `build/wine12-h1.sh` (30-60 min, ~12 GB scratch) instead of doing that silently, and `--runner dwproton-*` / `GE-Proton*` take the vendor download route. Any other build goes in `~/Games/runners/` by hand; `MABI_RUNNERS` moves that whole folder, which is how the download path gets tested against a scratch tree without touching a running install. Step 4 records the build in `$PREFIX/.mabi-runner`. Every entry point (`start_mabi.sh`, `mabi-launcher.sh`, the page's CGI, this installer) resolves the same way: `MABI_RUNNER` / `--runner`, then the prefix's own `.mabi-runner`, then the saved `RUNNER=` line in `~/.config/mabinogi-launcher/config`, then the built-in default. A recorded build that is not on disk falls through to the default with a note rather than dying inside step 4. Whichever build wins, `play` re-pins the prefix's VC++ runtime to that build's copies and relinks the prefix's builtin-dll symlinks into it; `runner NAME` re-pins on the spot and rewrites the marker |
| `--gpu-build NAME` | which build's DXVK / vkd3d-proton / dxvk-nvapi / ICU copies go into `system32` **and** `SysWOW64`. Unnamed, it is the wine build itself when that build ships a DXVK — the published `wine-12.0rc1-h4` asset carries GE-Proton11-16's set folded in, so one download covers wine and graphics — and `~/Games/runners/GE-Proton11-16-x86_64` is only the fallback for a build that ships none (naming a second build made the installer fetch a second runner just to supply the `d3d*` dlls). `none` = the wine build's own, whatever it ships. The pairing is recorded twice — the box-wide `GPUBUILD=` line and the prefix's own `$PREFIX/.mabi-gpu` — and read in that second order, because one line for the whole box let a second installation move DXVK under the first (measured 2026-12-07). `start_mabi.sh gpupin NAME|default|follow` writes both and the Settings tab shows the result |
| `--launcher-setup FILE` | use a local `NexonLauncherSetup.exe` instead of fetching it |
| `--skip-launcher` | build the prefix only; install the launcher by hand |
| `--client DIR` | where the ~16 GB client lives; asked interactively if not given |
| `--skeleton FILE` | build the prefix by unpacking a **prefix skeleton** made locally by `core/golden_prefix.sh export` (used automatically when `dist/pfx-skeleton.tar.zst` exists). Never downloaded: a captured prefix carries the launcher payload and a login session, so skeletons are not published assets |
| `--no-skeleton` | force the from-nothing prefix — the default path: with the `core/registry/*.reg` fixups imported (see "The registry font table") a from-nothing prefix paints, and the 677 MB skeleton is only a speed-up |
| `--check` | report what is missing, change nothing, exit non-zero; every finding carries the machine-readable prefix the launcher window parses |
| `--no-run` | set everything up but do not launch at the end |

## What the installer does

1. **platform** — Debian-family check, normal user, how the administrator password will be obtained (terminal `sudo`, passwordless `sudo`, or a zenity password window when the launcher/AppImage started this with no terminal), hybrid-GPU detection. The window is opened lazily — only when something is actually missing — and the password is checked once there, so a typo costs one window rather than one failure per package; it is held in memory, piped to `sudo -S` for each privileged call, and cleared by an EXIT trap. Nothing in the install runs as root: only `apt-get`, `dpkg --add-architecture` and friends are elevated, so the prefix keeps belonging to you.
2. **host packages** — `curl xz zstd cabextract libvulkan1 mesa-vulkan-drivers vulkan-tools`, then i386 multiarch with `libc6:i386`/`libx11-6:i386` as hard requirements and a list of optional 32-bit libraries as notes, the NVIDIA 32-bit multilib when the driver looks 64-bit only, `/dev/ntsync` and a `vulkaninfo` device check. Anything it cannot install itself prints a `fix` line with the exact `apt-get` command.
3. **runner** — the release tarball of the chosen build: our own `wine-12.0rc1-h4` asset (see *Publishing the runner* below), GE-Proton from `GloriousEggroll/proton-ge-custom`, dwproton from the dawn-winery mirror. All three are checksum-verified against a `.sha512sum` asset published next to the archive; a `*.sha512` kept beside the archives in `~/Games/runners/` is the local record checked instead when the asset is unreachable. GE-Proton's archive is named for its release tag and unpacks to `<tag>-x86_64`.
4. **prefix** — seeded from the runner build's own `files/share/default_pfx` (hives, the winsxs manifests and the VC++ runtime included, its relative symlinks rewritten to absolute paths inside the runner) and booted by that build's wine; a build with no `default_pfx` is bootstrapped by wine alone. The build's own `proton` tool is a Python program and is never run, so no interpreter is needed anywhere in the install. The DXVK / vkd3d-proton / dxvk-nvapi / ICU dlls are then copied into **both** arch trees — `system32` from the build's `x86_64-windows` files, `SysWOW64` from its `i386-windows` ones — and pinned `native` through `WINEDLLOVERRIDES` on every wine call, the build's bundled fonts are linked into `drive_c/windows/Fonts` the way Proton's own tool does it (a `default_pfx` seed leaves that directory empty), and the VC++ set is verified to be the build's own copies — `start_mabi.sh` re-pins them on every launch, because winetricks' `vcrun*` verbs drop Microsoft's copies there and every prefix carrying them dies the same way (4 MiB stack overflow in the launcher's Electron coreapp, `0xc00000fd`, right after its version line). That is why `--vc-verbs` (`vcrun2010 vcrun2012 vcrun2013 vcrun2015 d3dcompiler_43 d3dx9`) is **off by default**; when it is asked for, the runner's own `/bin/sh` winetricks at `protonfixes/winetricks` is used (apt's `winetricks` would drag a second wine onto the box), with `-q` so the redistributor bundles expand their own `/q` instead of opening eight installer windows, and a verb already in `pfx/winetricks.log` is skipped.
   Step 4 also fills `drive_c/windows/Fonts` with the Microsoft-named faces the login page asks its CSS for
   (`arial`, `arialbd`, `cour`, `courbd`, `georgia`, `times`): a prefix that cannot answer those family names
   composites a page with no glyphs at all. The faces are linked from any Proton build already on the box; if
   none carries them, `core/fetch_corefonts.sh` installs winetricks' `corefonts` verb — Microsoft's packages,
   downloaded and installed on the user's machine under Microsoft's EULA, never shipped in this repository.
5. **launcher** — `NexonLauncherSetup.exe` from Nexon's own CDN (`download.nxfs.nexon.com`, NSIS self-extractor, 7.9 MB), installed silently with `/S`. That silent run lays down only the **bootstrap** — `nexon_launcher.exe`, `Uninstall.exe`, `logo.ico`, the legal notice: 4 files, 11 MB, measured — and it does **not** register the NGS anti-cheat service. Nothing in this project installs or replaces it: checked 2026-12-10 across every prefix on this box, `Services\NGS` and `NGService` are absent from `system.reg` in each bootstrap-only prefix and present in each prefix where the game itself was installed. `status` saying `NGS service : not installed` straight after this step is therefore the expected state, not a failed install. `bin/` (the launcher's own runtime and `nexon_client`, 308 files / 267 MB) is fetched by `nexon_launcher.exe` on its **first run**, inside Nexon's own updater window, minutes after the bootstrap returns; the installer waits for the file count to stop moving (the copy outlives `setup.exe`) and then calls the bootstrap installed — waiting for `bin/` here would wait forever, and a `wineserver -k` fired mid-copy is what used to leave a 4-file husk that looked like a finished install.
6. **config** — writes `mabi.env` defaults, then settles the client folder (see *Client* below). The default
   client folder is the launcher's own, inside the prefix (`C:\Nexon\Library\mabinogi`): the folder the client
   sits in is part of what the client reports about the machine, and `Z:\home\<user>\Games\mabinogi\client` is
   not a Windows path. Last, `start_mabi.sh scrub` runs: a prefix created on this box ends up with 2041 registry
   values whose *data* is a host path — Wine mirrors every font the host has as `Z:\usr\share\fonts\...`, and
   Windows Installer records the folder each MSI came out of — and the scrub moves those files onto C: and
   rewrites the values. winetricks' download cache is pointed inside the prefix (`W_CACHE`) so the second
   family never appears in the first place.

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

## The verified prefix skeleton

A prefix built from `wineboot` starts the launcher, creates the login window at the correct geometry, paints the HUD, and **never paints the page body**: `create_window => main` fires, the local `nxl://file/template/electron-tooltip.html` page finishes, `did-finish-load main` never does, and the coreapp exits with code 0 — no crash, no dump. Everything else measured equal: `bin/` 309 files byte-identical (md5-equal) across prefixes, same argv, same environment, same network (`HEADERS_RECEIVED` for every page host, QUIC carrying packets, the page's own tag-manager scripts running). Seven transplant arms into a fresh prefix all stayed blank: GE's `default_pfx` hives; `ProgramData/Nexon` + `AppData/Local/{Temp,dxvk}`; `Common Files/Microsoft Shared/VC` + `redist/`; the Electron profile with cookies and `Local Storage`; the `patch/` blob plus MSI/DirectX residue; the whole 16 GB client tree by symlink; and `C:\windows\NGService.exe` with the `[System\ControlSet001\Services\NGS]` key (the service is `STATE 1 STOPPED` in the prefix that works, so it is not the gate).

So the state that carries the working page is captured rather than re-derived:

```
./core/golden_prefix.sh export [SOURCE_GAMEDIR]   # -> dist/pfx-skeleton.tar.zst + .manifest
./core/golden_prefix.sh restore DEST_GAMEDIR      # sha256-verified unpack + identity rotation
./core/golden_prefix.sh verify [GAMEDIR]          # what the skeleton guarantees, per prefix
```

`export` runs with no Wine process live (the hives are read as text). It strips the game (`drive_c/Nexon`), the whole launcher install, the login session (`Roaming/NexonLauncher`), run-time `Temp`, the DXVK shader cache, `ProgramData/Nexon`, every `NGService.exe`, start-menu shortcuts, all logs and crash dumps. Measured result: **599 MB, 6,617 entries**, and the only Nexon-named member left is the empty `Program Files (x86)/Nexon/` directory. Nexon's installer and the launcher's own first run supply all of their bytes afterwards, which is also what a user on a fresh machine does.

`restore` rotates `MachineGuid` and `HwProfileGuid` in the text hives, because a captured prefix otherwise hands every install the exporting machine's GUID. MAC, disk serial, hostname and the C:\ volume serial need no rotation: `start_mabi.sh` rewrites those from a per-folder `identity.env` on every launch, so each install already answers differently.

Verified end to end on 2026-12-08 12:57: `export` → `install_mabi_debian.sh --dir ~/Games/mabi-shipped --launcher-setup …` (`restoring … from the verified prefix skeleton`, `rotated 1 identity GUID(s)`, `prefix up: #arch=win64, wine-12.0-rc1`, `launcher bootstrap installed: 315 files, 258M`) → `play` → `did-finish-load main` 3.65 s after `create_window => main`, login page on screen.

**Two traps.** `tar -T list` recurses into every directory it is given, so pruning with `find` is not enough: the first export came out 16 GB with 52,984 entries because `./drive_c` pulled the client tree back in. `--no-recursion` makes the list authoritative. And a skeleton is **never published**: the manifest of the one exported here said no Nexon content while the archive held `Program Files (x86)/Nexon/**`, `Roaming/NexonLauncher/**` (the login session) and 357 `NGService.exe` names. The release that carried it was pulled on 2026-12-09.

**Resolved (2026-12-09): the blank page was a font.** The login page's CSS names `Arial`, `Times New Roman`,
`Courier New` and `Georgia`; `fontsub` matches on the family name *stored inside* the font file, so a prefix whose
`drive_c/windows/Fonts` holds no face with those family names draws its background, its window chrome and the
DXVK HUD, and nothing of the page. Proof both ways, in prefixes on this box: deleting `arial`/`arialbd`/`cour`/
`courbd`/`georgia`/`times` from `mabi-win11-h2b`, which had been painting, made it blank; linking those same six
into `pfx`, blank for a week and unchanged by 15 earlier arms, made it paint. Wine mirrors the host's fonts as
`Z:\…` registry values with no `FontFile` name, and free faces renamed to `arial.ttf` do not answer the family
query — which is why 14 arms found nothing. The 15th arm (`V3`) worked, and it was the first to *fetch* the faces
(winetricks `corefonts`) instead of copying them, which is what the installer now does.

**And its second half (2026-12-10): the registry font table.** Putting the files in `drive_c/windows/Fonts` is not
enough — the family names also have to be *registered*, in
`HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts`, and the entry has to name a file the prefix can open.
Measured 2026-12-10 on the same prefix, same h3 runner, same launcher download, same `--disable-gpu` marker: the
from-nothing baseline registers **682** faces under `\??\unix\usr\share\fonts\...` -- Wine's mirror of the **host's**
fonts -- and draws **0.00 %**; after the fixup it holds **683** entries under `C:\windows\Fonts\*.ttf` and draws
**16.84 %** (6 samples out of 6). There is no `unix` device in these prefixes because the installer deletes
`dosdevices/z:` on purpose (the privacy fix: with it a Windows process can read `/etc/passwd`), so every mirrored
entry points at something unresolvable. Arms that stayed at 0.00 %: the four 12-09 font hives (`FontCache`,
`FontProviders`, `FontLink`, `Fonts` -- that `Fonts` export was 1105 bytes, i.e. `reg export` had written an
almost-empty file, so the table was never actually tested then), `HKLM\Software\Classes`, `HKLM\Software\Wine`,
`HKLM\Software\Wine\Identity`, `HKCU\Software\Wine`, `...\CurrentVersion\FontLink` on its own, and pinning 254 dlls
from Microsoft's `m3dsetup`/`dsetup32` DirectX package native in both arch trees.

So the artifact is 60 KB of text, not a prefix image: `core/registry/software_microsoft_windows_nt_currentversion_fonts.reg`
(the real Windows table, 683 name to `C:\Windows\Fonts\*.ttf` mappings, no Nexon content).

```
core/golden_prefix.sh export-registry <working-gamedir> \
    'HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts'   # regenerates core/registry/*.reg
core/start_mabi.sh registry                                     # applies them to an existing prefix
```

`install_mabi_debian.sh` imports every `core/registry/*.reg` into any prefix it builds from nothing, before the
host-path scrub, and prints `ok registry fixups imported: N (...)`. A prefix installed before this landed is
repaired in place by `start_mabi.sh registry` rather than reinstalled.

Every claim above is measured, not eyeballed: `tools/paint_check.py` counts pixels brighter than 150 inside the
launcher's content rectangle (`xwininfo` + `import -window`). Blank prefixes: 0.00 % bright, frame 1024×**648**
(the page's minimum height — the window cannot size itself to content it never draws). Painted: 16.9 %, frame
1024×**698**. `tools/paint_bisect.sh <arm> [SOURCE]` runs one suspect per launch against a `cp -a --reflink=auto`
clone of `mabi-win11-h2b` (9 s, 682 MB; per-prefix `identity.env` keeps clones from sharing GUID/MAC/hostname);
`tools/ship_test.sh <runner>` runs the whole published-asset path in a clean folder. Arms M (rename a face) and
T (core fonts only) both paint; the clean-room install painted at 16.87-16.88 % twice running on 2026-12-09.
The skeleton is therefore kept as local tooling only.

## Running

```
./core/start_mabi.sh                       start the launcher (the verified route)
./core/start_mabi.sh stop                  shut this prefix's session down
./core/start_mabi.sh status                runner, prefix, launcher, client, procs, dGPU, toggles
./core/start_mabi.sh hud on|graph|full|off DXVK fps (+frametime) overlay
./core/start_mabi.sh cap 144|0|N           DXVK frame cap (0 = uncapped)
./core/start_mabi.sh options [show|cheap|lowgpu|native|restore FILE|K=V]  the game's own graphics/entity/resolution values
                          # lowgpu = the small-card preset: this seat's mode clamped to ~1 Mpx (`MABI_LOWGPU_PX`
                          # moves the ceiling) plus the whole effect/nameplate set off; native = the panel's own
                          # size back. Both snapshot the key first and print the `restore FILE` line that undoes
                          # resolution, window mode and effects together; a single `K=V` snapshot too.
./core/start_mabi.sh load [SECS] [HUDFPS]  how loaded the engine's one logic thread is (spikes = saturation)
./core/start_mabi.sh wine CMD...           wine in this prefix (winecfg, regedit, cmd, installer...)
./core/start_mabi.sh winetricks VERB...    winetricks verb in this prefix
./core/start_mabi.sh watch [EVERY [UNTIL]] record this prefix; snapshots when the game client dies
                          # gpuguard is started by `play`: it stops the session the moment DXVK writes
                          # `VK_ERROR_DEVICE_LOST` into logs/session.log (MABI_GPU_GUARD=0 to skip)
./core/start_mabi.sh runner [NAME]         list the wine builds on this box, or pick one (re-pins the prefix's runtime)
./core/start_mabi.sh gpupin [NAME|default|follow]  which build supplies the pinned d3d/vkd3d/nvapi/ICU dlls: a build name, this release's pairing, or the wine build's own copies
./core/start_mabi.sh gpu show|hide|default what GPU DXVK reports to the game (anti-cheat fingerprint A/B)
./core/start_mabi.sh gpucheck [SECS]       what GPU DXVK will report in this prefix, without playing
./core/start_mabi.sh identity [show|list|use NAME|new NAME|reset|apply|win10|win11|verify] what machine, and which Windows version, this prefix answers with; `list`/`use` pick one of the machines in `core/identities/`, and `verify` runs a Windows probe that asks GetSystemFirmwareTable("RSMB") and checks the claimed strings are in it and this host's are not
./core/start_mabi.sh scrub              move registry values that name this host's filesystem onto C:
./core/start_mabi.sh ngs [status|start|stop|run|keep|chain|dbg|install|stub|real] the Nexon Game Security Service
./core/start_mabi.sh directx [--check|--revert|--only NAME]  place Microsoft's own DirectX runtime dlls in both arch trees (the imports WinLicense loads); records what it changed in $PREFIX/.mabi-directx so --revert undoes it
./core/start_mabi.sh redist            report whether the launcher's own runtime-redist step is running or wedged (`status` prints the same whenever it is up)
./core/start_mabi.sh dxvk KEY VALUE      set one DXVK/dxgi option (`dxvk` alone lists what this build reads)
./core/start_mabi.sh display [probe|--low]  what the monitor is set to, in the host and in the prefix; --low clamps to the small-card size
./core/start_mabi.sh hardening           which patches the runner really carries, what this prefix answers for the machine, one fix line per open item
./core/start_mabi.sh diagnose            the blank-login / stops-painting report; read-only, exit 1 when any fix line printed
./core/start_mabi.sh kick [SECONDS]      rebuild one finished session: anti-cheat kick vs GPU device-lost vs clean exit
./core/start_mabi.sh bundle              diagnose + kick + state + logs + versions into logs/mabi-report-*.tar.gz
./core/start_mabi.sh update [--force]    newest published launcher and runner vs this box — one GitHub request a day, cached in logs/update-check
```

`play` re-links the d3d dlls in both arch trees if they drift (self-healing) and launches `nexon_launcher.exe` with the switch set in the table below, detached, logging to `$GAMEDIR/logs/session.log` — one log per game folder, so two prefixes on one box cannot overwrite each other's session. `MABI_ARGS` overrides the whole set. Everything is scoped to one prefix: processes are only counted when they carry `WINEPREFIX=$PREFIX` in their environment, so `stop` is a `wineserver -k` plus kills for *this* prefix and can never take down a second install. `play` warns when another prefix already has a launcher session up. An unknown subcommand prints the script's own header as usage and exits 1; `hud`/`cap` only rewrite `mabi.env`, so they do nothing to a running game.

### The configuration verified working on this box

| item | value |
|---|---|
| wine build | `wine-12.0rc1-h4` — upstream Wine 12.0-rc1 plus `build/wine-12.0rc1-identity.patch` and `build/wine-12.0rc1-smbios.patch`, compiled by `build/wine12-h1.sh`, which also verifies the source tarball against upstream's `sha512sums` and runs `winesysprobe32`/`winesysprobe64` as an acceptance gate. The saved `RUNNER=` setting decides, else the prefix's `.mabi-runner` marker, else this default. `start_mabi.sh runner` lists what is installed and what each build would pin — measured 2026-12-05: GE-Proton11-16 wine-11.0 Staging / DXVK v3.2-11-ga541938e3 / vkd3d-1.1-5788-g020fc9441, dwproton-11.0-17 wine-11.0 CachyOS / v3.1.1-198-g829e377 / vkd3d-1.1-5718-gdb5628e, dwproton-10.0-26 wine-10.0 CachyOS / v2.7.1-564-ge3d3f69 / vkd3d-1.1-5180-g7373c84 (the version strings come from `files/lib/wine/vkd3d-proton/version`, not `files/lib/vkd3d/version`, which is upstream vkd3d) |
| GPU build | the wine build itself: the `wine-12.0rc1-h4` asset ships with GE-Proton11-16's DXVK v3.2-11 / vkd3d-1.1-5788 / dxvk-nvapi / ICU copies folded in by `build/runner-tarball.sh`, so `system32` and `SysWOW64` pin to files inside the same tree as `wine`. `gpupin NAME` pins a different build's copies (the fallback for a build that ships no DXVK is `GE-Proton11-16-x86_64`, `gpupin default`), `gpupin follow` puts the wine build's own back. md5-checked before every launch. Before the asset folded them in, this box pinned GE's tree separately, which is why the tables in §11-§14 name it |
| why this pair | anti-cheat session ends, measured 2026-12-05/06 with the GPU dlls pinned to GE-Proton11-16 in every case: client uptime at the end was 5m56s, 10m41s, 12m29s and 24m58s under wine 11, 27m58s, 43m21s and 95m30s under wine 10, 21m16s under unpatched wine-12.0-rc1, and **4h49m28s with no `NGSRevocation` line at all** under `wine-12.0rc1-h1` — that census shows the client itself leaving the world (character-select portrait written 3 s before the end, the game and chat sockets closing progressively over 8 s while the process opened six new connections, the launcher posting to `nxl.log.nexon.io` afterwards). A `NGSRevocation` cut looks different: `anticheat.log` gains that line, `GameNexonTs` grows, and both sockets die within ~3 s. Nothing here is fixed — h1 is the default because it is the only build on this box that has run past an hour, on two samples (`STATUS.md`, `ngs_status_report.md` §11-§14) |
| d3d pins | `d3d9,d3d11,d3d10core,dxgi,d3d8 = native` **in both arch trees**: `system32` holds the GPU build's `x86_64-windows` copies, `SysWOW64` its `i386-windows` copies. Reproduced 2026-12-04: with only `system32` pinned and `SysWOW64` left on Wine's builtin i386 `d3d9`/`dxgi` (what the `default_pfx` seed puts there), `nexon_client.exe` — PE32 — never spawns a `--type=gpu-process` child, launcher windows stay `IsUnMapped`, and the session is gone in ~15 s. Re-pinning both trees gave `Nexon Global Launcher` 1024×650 `IsViewable` with a GPU child inside 20 s, still up at 120 s. `status` reports the md5 per tree and `play` re-pins before launching |
| launcher switches | `--no-sandbox --disable-gpu-sandbox --disable-features=CalculateNativeWinOcclusion --disable-backgrounding-occluded-windows --disable-renderer-backgrounding --disable-background-timer-throttling` |
| never pass | `--in-process-gpu` (coreapp `int3` crash ~10 s in), `--disable-gpu` (page loads, nothing presents), `--enable-logging=stderr` / `--v=1` (corrupts `nexon_runtime`'s ZeroMQ-over-stdio IPC; the launcher quits ~20 s in) |
| HUD, frame cap | `DXVK_CONFIG` as one environment variable — `dxvk.hud = fps; dxvk.maxFrameRate = 144` — written by `hud`/`cap`, shown by `status`. Under Lutris it belongs in `system: env:`: Lutris 0.5.23 has no `dxvk_configuration` option and silently drops one written into the game config. The old working Lutris profile also carried `dxgi.hideNvidiaGpuInfo = True`, which is **not a DXVK key at all** (0 hits in this box's `dxgi.dll`/`d3d9.dll`, and `gpucheck` never reacted to it) — a silent no-op. The real switches are `dxgi.hideNvidiaGpu` / `d3d9.hideNvidiaGpu`, and `gpucheck` measured that DXVK's default does not hide the NVIDIA card here |
| sync | `/dev/ntsync` present and used by Wine directly. The Lutris profile's `esync: true` is **not** a free extra: it leaked into every session until `export_toggles` began scrubbing inherited `DXVK_*`/`PROTON_*`/`WINE*` variables, and it is one of the two things the pending wine-11 control still has to separate from the wine version itself (`ngs_status_report.md` §11) |
| hybrid GPU | `__NV_PRIME_RENDER_OFFLOAD=1`, `__GLX_VENDOR_LIBRARY_NAME=nvidia`, `DXVK_FILTER_DEVICE_NAME=NVIDIA` — without them the launcher sits at 0 MiB on the dGPU. The loader filter (`VK_LOADER_DRIVERS_SELECT`) and the device filter have no bearing on the blank-page problem above: the same filters render fine in a working prefix |
| client | `pfx/drive_c/Nexon/Library/mabinogi` is the launcher's own default location; `appdata/Client.exe` inside a folder is what tells `start_mabi.sh` a client lives there |

## Tuning: `mabi.env`

`mabi.env` is data, never sourced; only `DXVK_*` and `PROTON_*` keys are exported. It holds one DXVK config line:

```
DXVK_CONFIG=dxvk.maxFrameRate = 144; dxvk.hud = fps
```

The gotcha: **DXVK 3.1.x has no `DXVK_FRAME_RATE` any more**, and setting it is silently ignored — the client ran at ~1400 fps with `DXVK_FRAME_RATE=144` exported. `strings` over the build's own `d3d9.dll`/`dxgi.dll` shows the only relevant keys are `dxvk.maxFrameRate`, `d3d9.maxFrameRate`, `dxgi.maxFrameRate` (HUD is `dxvk.hud`). `start_mabi.sh` migrates an old file on the first run.

GPU selection is pinned for the hybrid case (the laptop panel sits on the iGPU, so leaving it alone puts the game on the wrong GPU): `__NV_PRIME_RENDER_OFFLOAD=1`, `__GLX_VENDOR_LIBRARY_NAME=nvidia`, `__VK_LAYER_NV_optimus=NVIDIA_only`, `VK_LOADER_DRIVERS_SELECT='*nvidia*'`, `DXVK_FILTER_DEVICE_NAME=NVIDIA`.

Shader cache: **`DXVK_STATE_CACHE_PATH` does nothing in this DXVK build** — measured with it pointing at `GLCache`, the client logged `Found cache file: C:\users\<user>\AppData\Local\dxvk\345fce18d61ce295.dxvk.bin` (`Cache: 64 shaders (76 kB)`) and the `GLCache` dir stayed empty. The cache therefore lives inside the prefix and is rewritten at process exit only, so a killed or `stop`-ed client discards everything the session compiled.

## Why the prefix needs the dll pins

Copying DXVK's files into the prefix is not enough — Wine has builtins for those entry points and answers with them unless they are pinned `native` in `WINEDLLOVERRIDES`. And *existence* proves nothing either: wine's own prefix creation drops builtin files named `d3d9.dll`, `dxgi.dll`, `d3d12.dll`… into `system32` **and** `SysWOW64`, so the check is md5 against the runner's copy, per arch tree. Measured on this box:

| setup | result |
|---|---|
| files copied, no pins | launcher runs, **0 MiB** on the dGPU; a prefix without the `libvkd3d-*` trio dies at once: `err:module:import_dll Library wined3d.dll ... not found` |
| wine's own stubs, never replaced | same shape: launcher starts, its CEF process never appears, session gone in ~15 s |
| `d3d9,d3d11,d3d10core,dxgi,d3d8 = n` + every runner copy in both arch trees by md5 | 8 processes up (`nexon_runtime`, `CrBrowserMain`, 3 renderers, 2× `xalia`), **114-127 MiB** on the RTX 2070 |
| that plus `d3d12,d3d12core = n` | regression: the launcher's CEF GPU process dies ~12 s in (Sentry breadcrumbs: three consecutive `app.gpu-process-crashed`) |
| the runner ships no DXVK and the prefix keeps Wine's builtin `dxgi` (`gpupin follow` onto such a build) | the 800x300 `NexonLauncher` splash maps and stops there: `nexon_client.exe` paints no login page, `nexon_runtime_debug.log` stays 0 bytes, and the log fills with wined3d's GL failures — `libEGL warning: pci id for fd 33: 10de:1f10, driver (null)`, `egl: failed to create dri2 screen`. Re-pinned to GE-Proton11-16 it becomes `"Nexon Global Launcher" 1024x648` and the login works (2026-12-05) |

So the pinned set is exactly DXVK's five. `d3d12`/`d3d12core` and `libvkd3d-*` are copied unpinned (Mabinogi's client is D3D9, so a native D3D12 buys nothing), and `nvapi64`, `nvofapi64`, `openvr_api_dxvk` and the ICU set are copied too. Both arch trees get them, and that is not decoration: a 32-bit process loads the `SysWOW64` file, `nexon_client.exe` is PE32, and Wine does *not* fall back to the 64-bit host dll when a `SysWOW64` dll of that name exists — the seed leaves Wine's builtin i386 `d3d9`/`dxgi` there, so pinning `system32` alone still gives the 32-bit launcher a builtin.

That is also why `gpupin follow` refuses a wine build with no `files/lib/wine/dxvk`: `link_src` finds no copies, so `d3d_dlls` comes out empty, `dxvk_stale` has nothing to compare against, and the prefix quietly keeps the builtin `dxgi` a runner relink left behind — the machinery does not fail, it has nothing to check. `play` now says so when the prefix's `dxgi` resolves inside `$RUNNER/files/lib/wine/x86_64-windows`.

Two things the build's `proton` tool adds to a prefix are missing from a `default_pfx` seed: NVIDIA's DLSS pair `nvngx.dll`/`_nvngx.dll` (Proton downloads them on demand; nothing in a D3D9 client loads them, and the runs that render work without them), and **`drive_c/windows/Fonts`**, which Proton's `create_fonts_symlinks` fills with symlinks into the build's `files/share/fonts` and `files/share/wine/fonts` — a seeded prefix has an empty `Fonts` directory (measured: 0 entries versus 20). `install_mabi_debian.sh` makes those font links itself; `status` reports the count.

## Machine identity

Recreating a prefix does not produce a new machine. These answers come out of the host kernel, not out of the prefix, so a client that hashes them sees the same box every time:

| what a client reads | where plain Wine gets it | unique to this box? |
|---|---|---|
| adapter MAC (`GetAdaptersInfo`, `GetAdaptersAddresses`, `GetIfTable2`) | the host interface (`SIOCGIFHWADDR`) | **yes** |
| adapter description / friendly name | the host interface *name* — `enp61s0` | no, but it spells out the distro |
| disk vendor / model / serial (`IOCTL_STORAGE_QUERY_PROPERTY`) | mountmgr reads the host block device | **serial yes**, model no |
| computer name | `gethostname()` → `pop-os` | no, but it says Linux |
| `MachineGuid` | generated per prefix | no |
| `CxSupportId` (`HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion`) | one fixed blob shipped in Wine's default prefix — every prefix this build creates answers the same 16 bytes | no, but every install shares one |
| `C:\` volume serial (`GetVolumeInformation`) | Wine's constant `0x43000000` | no — every Wine install on earth |
| SMBIOS board/system/BIOS (`HKLM\HARDWARE\DESCRIPTION\System\BIOS`) | the host's SMBIOS table | no (model strings, no serials published) |

The volume serial is the one row that needs no patch. mountmgr already takes the serial of a mount whose filesystem has no superblock to read one from — which is what a dos-device mount of a plain `drive_c` is — out of a `.windows-serial` file at the root of that mount (`dlls/mountmgr.sys/device.c` `get_filesystem_serial`), so `identity` writes `VOLUME_SERIAL=` into `$pfx/drive_c/.windows-serial`, and this half of the identity works on an unpatched runner as well. mountmgr caches it when the volume is mounted, so a session already running keeps the answer it started with. Measured before the file existed: `C:\ serial=0x43000000 fs=[NTFS]`, 32-bit and 64-bit alike.

`build/wine-12.0rc1-identity.patch` (against wine-12.0-rc1; tree in `~/Games/build/wine-12.0rc1`, apply with `git apply`, rebuild the three components) makes Wine answer the four host-derived rows from the registry:

| key | values | read by |
|---|---|---|
| `HKLM\Software\Wine\Identity` | `StorageVendor` `StorageProduct` `StorageRevision` `StorageSerial` `StorageBusType` (`nvme`/`sata`/`ata`) | `dlls/mountmgr.sys` |
| `HKLM\Software\Wine\Identity\Adapter\<unix interface>` | `Description` `FriendlyName` `MacAddress` (`B0-25-XX-XX-XX-XX`: the OUI stays, the host octets are what get drawn) | `dlls/iphlpapi` — all four adapter APIs plus the `NetworkCards` values |
| `HKLM\Software\Wine\Identity\SMBIOS` | one value per registry name it overrides: `SystemManufacturer`, `SystemProductName`, `SystemVersion`, `SystemSKU`, `SystemFamily`, `BaseBoardManufacturer`, `BaseBoardProduct`, `BaseBoardVersion`, `BIOSVendor`, `BIOSVersion`, `BIOSReleaseDate`, `SystemBiosDate`, `SystemBiosVersion` | patched `programs/wineboot`, at every boot: the `HARDWARE` hive is rebuilt each time, so `reg add` alone does not survive |
| `HKLM\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName` | `ComputerName` | `wineboot` mirrors it into `ActiveComputerName` (patched: persistent, was volatile) and `Tcpip\Parameters\Hostname` |
| `pfx/drive_c/.windows-serial` | the drawn `VOLUME_SERIAL`, eight hex digits | patched `mountmgr` reads it from the root of the mount for a filesystem with no superblock (a plain directory mounted as `C:`) and uses it as the volume's 4-byte serial — which is what `MountedDevices` and the mount-manager ioctls then report, instead of Wine's usual `../drive_c` |

**The firmware-table half: `build/wine-12.0rc1-smbios.patch`.** That key fixes what the *registry* says,
and `wineboot` copies it into `HKLM\HARDWARE\DESCRIPTION\System\BIOS`. It says nothing about
`GetSystemFirmwareTable('RSMD')`, which is a second copy of the same facts: Wine's `create_smbios_data()`
(`dlls/ntdll/unix/system.c`) fills SMBIOS types 0/1/2/3 out of `/sys/class/dmi/id/*`, i.e. the physical
machine, so a runner with only the identity patch answers `Intel(R) Client Systems / LAPQC71B / 08-12-2021`
plus a host-derived type-1 UUID next to a prefix that claims `GIGABYTE / AERO 15 X9`. No real PC does both,
so that mismatch is a louder signal than the truth. The patch routes every one of those fields through
`HKLM\Software\Wine\Identity\SMBIOS` first — `BIOSVendor`, `BIOSVersion`, `BIOSReleaseDate`,
`SystemManufacturer`, `SystemProductName`, `SystemVersion`, `SystemSKU`, `SystemFamily`, `SystemSerial`,
`ChassisManufacturer`, `ChassisVersion`, `ChassisSerial`, `ChassisAssetTag`, `BaseBoardManufacturer`,
`BaseBoardProduct`, `BaseBoardVersion`, `BaseBoardAssetTag`, `BaseBoardSerial`, and `UUID` parsed from its
printed form — and falls back to sysfs for anything the prefix does not name, so a prefix without the key
behaves exactly like upstream Wine. `build/wine12-h1.sh` applies both, in that order, and refuses a tree that
accepts either patch neither forward nor in reverse: a silently unpatched runner is indistinguishable from
outside.

Measured 2026-12-05 with `build/probe/winesysprobe32.exe` / `winesysprobe64.exe` against a patched `wine-12.0rc1`: `computer=[DESKTOP-XXXXXXX]`, `mac=B0:25:XX:XX:XX:XX desc=[Realtek PCIe GbE Family Controller]`, `vendor=[NVMe] product=[INTEL SSDPEKNU020TZ] serial=[<16-character drawn serial>] bus=17` — identical on both architectures, and the point of the probe is that a 32-bit caller gets the same answer as a 64-bit one.

Two things that patch had to get right and would fail silently otherwise:

- **`KEY_WOW64_64KEY`** on the lookups. A 32-bit caller of `RegOpenKeyExW` gets the `WOW6432Node` view of `HKLM\Software`, where the key does not live, so the override works for 64-bit processes and misses for 32-bit ones — the architecture `nexon_launcher.exe` and `nexon_client.exe` run as. It was wrong in exactly that shape first: the 64-bit probe reported the override, the 32-bit probe still reported the host MAC.
- **the ntdll layer has no `KEY_WOW64_64KEY` to ask with.** `dlls/ntdll/unix/system.c` opens the key with
  `NtOpenKey`, and redirection there is the *server's* decision by the caller's bitness
  (`server/registry.c` `is_wow6432node`, `OBJ_KEY_WOW64`) — `WINEDEBUG=+reg` prints the unredirected path, so the
  miss is invisible in the trace. So the SMBIOS half is closed by the **tree existing twice**:
  `identity_write` emits `identity_reg_tree` for `HKLM\Software\Wine\Identity` and for
  `HKLM\Software\WOW6432Node\Wine\Identity`, deletes both before importing, and re-runs when the second view is
  missing (`wow64_view()` asks the registry, because `system.reg` only catches up when wineserver goes idle).
  Measured 2026-12-08 with `build/probe/smbscan32.exe`: one copy → 64-bit caller drawn, 32-bit caller the host's
  BIOS/board/UUID; two copies → both drawn.
- the disk strings are appended after the fixed `STORAGE_DEVICE_DESCRIPTOR`, so the length has to account for them **before** the "output buffer too small" branch reports that length back to the caller.

Model strings stay real on purpose: adapter name, disk model, board and CPU are shared by every machine of that model, so they identify nobody, and an invented combination describes a machine no driver set could produce. Only the unique part is redrawn — and the MAC keeps its OUI, because the OUI *is* the vendor and has to agree with the adapter name above it. The same rule decides the board: `CentralProcessor\0` publishes `Intel64 Family 6 Model 158 Stepping 10` / `Intel(R) Core(TM) i7-9750H` and nothing here changes those, so `identity` draws a Coffee Lake-H laptop (GIGABYTE AERO 15 X9, BIOS `FB11C`), never an AM4 board next to an Intel mobile CPU. Wine's own built-in table (`Intel(R) Client Systems`, `LAPQC71B`, `QCCFL357.0140.2021.0812.1143`) is the one thing worth replacing there, because it is byte-identical on every Wine install on the planet.

`identity` owns the values; they live in `$GAMEDIR/identity.env` (data, never sourced, and copyable — one identity per game folder):

```
./core/start_mabi.sh identity              show what this prefix answers, and which profile it uses
./core/start_mabi.sh identity list         the machines to choose from (core/identities/ + $GAMEDIR/identities/)
./core/start_mabi.sh identity use NAME     answer as that machine in this prefix
./core/start_mabi.sh identity new NAME     keep this prefix's machine as an editable profile of your own
./core/start_mabi.sh identity reset        draw a new hostname, host-octet MAC, disk and volume serial, board
./core/start_mabi.sh identity apply        write the existing identity.env into the prefix again
```

`core/identities/*.env` is the shipped list — seven real machines, one file each, and each file is a board,
a BIOS vendor, a BIOS version and a BIOS date that shipped together, never one half of them. `aero15-2019`
(GIGABYTE AERO 15 X9, i7-9750H) is the default and what every long session in this repository has run on, so
a prefix that never chose anything keeps answering as it. The rest cover the CPUs people actually have:
Dell XPS 15 9570, HP OMEN 15-dc1xxx and MSI GS65 8RD (Coffee Lake-H laptops), ASUS TUF A15 (Zen 2), and
ASRock B550M Pro4 (Zen 3 desktop — the second test box's Ryzen 5 5600). Each file carries `MATCH_CPU=`, an
ERE checked against the `CentralProcessor\0` string this prefix already publishes, because nothing here
changes the CPU; a 2019 Intel laptop board answering next to a Ryzen is a tell by itself, so `identity use`
refuses a mismatch and prints which profiles fit. `MABI_IDENTITY_FORCE=1` applies it anyway.

A profile is the *model*; the per-unit half stays this prefix's own. `identity use` keeps `SMBIOS_UUID`,
`SMBIOS_SystemSerial` and `SMBIOS_ChassisSerial` from the existing `identity.env` (drawing fresh ones if the
file predates them) and never reads them from the profile file, so two game folders on two profiles can
share nothing. `MABI_IDENTITY=NAME` picks the profile for a prefix that has not drawn an identity yet;
afterwards the `PROFILE=` line inside `$GAMEDIR/identity.env` is what applies, which is what makes the
choice per game folder rather than per box. The launcher's Settings tab has the same dropdown (probe keys
`identity`, `identprofile`, `identities` over the `identity` cgi action), and changing it while a session is
up is refused: the SMBIOS overrides are read at boot, so `identity_write` boots the prefix to publish them,
and booting under a live session re-runs `wine.inf` over a running `services.exe` to no effect on the client
that is already up.

`play` applies it before launching: the `Identity` key tree is deleted and re-imported in one `reg import` (so a value the file no longer sets cannot linger as a stale answer), then `wineboot -u` fans the computer name and SMBIOS overrides out into the volatile keys, and `$pfx/.mabi-identity` records the md5 of `identity.env` so later launches do nothing. `drive_c/.windows-serial` is rewritten on every launch regardless: one small file, and it self-heals a prefix that was partly rebuilt. `MABI_NO_IDENTITY=1` skips it; against an unpatched runner the keys are inert and `play` says so instead of pretending the identity landed. The firmware table is the other half: `GetSystemFirmwareTable` answers from ntdll's own blob, so on h1/h2 a client that parses it saw the built-in machine (`Intel(R) Client Systems / LAPQC71B`, type-1 UUID = this install's machine-id) next to a prefix that claimed a GIGABYTE AERO 15 X9. `build/wine-12.0rc1-smbios.patch` (h3) routes those fields through the same key, and the tree has to exist in the 32-bit view too, or the client reads the host's values (bullet above).

**Changing runner changes which builtin DLLs are running.** A prefix keeps ~600 symlinks in `system32`/`SysWOW64` pointing inside the build that created it, and those files *are* the builtins. Measured: a GE-Proton11-16 prefix driven with `wine-12.0rc1` still loaded GE-Proton's `iphlpapi.dll` for 32-bit processes — the patch was installed in the runner and never ran. The main prefix's 599+598 links all point into GE-Proton11-16 while `RUNNER=dwproton-10.0-26`. `link_runner_dlls` (every subcommand) repoints links whose target is a Wine builtin at the active runner and leaves everything else — DXVK's `dxgi.dll`, a native dll an installer dropped, absent dlls — exactly where it is, printing what it changed. Worth knowing when reading §11-§14's wine-10 vs wine-11 kick timings: those sessions ran one build's loader on another build's builtins, and from now on `play` stops that.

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
  pfx/…/AppData/Local/dxvk/  DXVK's shader state cache, rewritten on clean exit only
  cache/               downloaded NexonLauncherSetup.exe
~/Games/runners/wine-12.0rc1-h4/          the wine build (and, since its asset folds them in, the GPU dlls too)
~/Games/runners/GE-Proton11-16-x86_64/     the source of the DXVK/vkd3d/nvapi/ICU copies folded into the published runner; a fresh install needs no second build on disk
$GAMEDIR/logs/web/install.log   the last install run, which the install window reads
```

### Publishing the runner

`build/runner-tarball.sh` turns an installed `wine-12.0rc1-h4` into the release asset the installer downloads, and refuses to publish a tree that fails its own checks:

- stages a copy and folds GE-Proton11-16's DXVK / vkd3d-proton / dxvk-nvapi / ICU copies into it, so one download covers wine and graphics. (The locally built runner has no `files/lib/wine/dxvk` — measured 2026-12-07 — which is why `gpupin follow` refuses it and this box pairs it with GE's DXVK.)
- `strip --strip-all` on every dll / exe / .sys / .so: 1527 images, `imm32.dll` 657,066 → 131,086 bytes. `--strip-debug` is not enough: it leaves the COFF symbol tables, and those carry build paths. Wine's loader reads PE section headers, not COFF symbols, and the extract-and-run check below is the evidence, not that claim.
- drops `include/`, `*.a`, pkgconfig/cmake, the `winegcc`/`widl`/`wrc`/`winebuild` toolchain and the Mono and Gecko cabinets. Measured on `wine-12.0rc1-h4` (2026-12-09): staged **663 MB** — 1818 files after GE's DXVK set is folded in, against 1.7 GB for an unstripped both-arch install — and `tar.xz` **134,073,476 B** (128 MiB), 1855 entries when extracted.
- refuses a tree that still names this machine. `-ffile-prefix-map` does not scrub everything: the first neutral-prefix build still had `…/Games/build/wine-12.0-rc1/dlls/imm32/imm.c` 12 times in `imm32.dll`'s `.rdata` (23 times in `ntoskrnl.exe`). The fix is the build root — `MABI_BUILDDIR=/var/tmp/mabinogi-build` — never surgery on the binaries.
- refuses a tree that names the game: no path or string matching `Nexon|Mabinogi|BlackCipher|BlackCall|BlackXchg|NGClient|NGService|GameGuard`, case-sensitive on purpose (a case-insensitive pass matches stock Wine headers: `mshtml.h` holds 12 `ngClient` substrings, `bdaiface.h` 35 `ngService` ones).
- proves the packed tree runs: extract, `wineboot -i -u`, `cmd /c ver` → `Microsoft Windows 10.0.19045`, a 32-bit `syswow64\cmd.exe` → `wow64=AMD64`, the `Identity` marker intact, then `strace` showing **0** opens under the path baked into the binaries (the baked `/opt/mabinogi-runner` is a fallback; wine loads from its own location).

`sha512sum > <asset>.sha512sum`, then both files go on a release whose tag the installer probes — the dedicated
`runner-<name>` tag. The app releases carry the launcher only, so `releases/latest/download/<name>.tar.xz` is a
fallback for a layout where the two were attached together, not a live path:

    gh release create runner-wine-12.0rc1-h4 --title 'runner wine-12.0rc1-h4' \
      dist/wine-12.0rc1-h4.tar.xz dist/wine-12.0rc1-h4.tar.xz.sha512sum

The archive carries `RUNNERMETA` (what is in it and how to rebuild it), `MABI_RUNNER_README.txt`, and the two build scripts under `BUILD/` with their local paths rewritten to `$HOME` in the copies. Two builds of the identical recipe are not byte-reproducible — same flags, i386 `ntdll.dll` same 3,736,030-byte size with 1,643,850 bytes differing — so provenance is the `.mabi-build` record (upstream tarball sha512, patch md5, flags, toolchain), never an md5 match. Wine is LGPL 2.1 and the identity patch ships in the archive, so the binary is rebuildable from what you downloaded.

The download path is testable without touching a live install:

    MABI_RUNNERS=$HOME/Games/build/ftest/runners \
    MABI_RUNNER_URL=http://127.0.0.1:8099/wine-12.0rc1-h4.tar.xz \
    ./core/install_mabi_debian.sh --dir $HOME/Games/build/ftest/game --skip-launcher --no-run

Measured 2026-12-07 in 40 s: asset probe, `sha512 verified against the release asset`, extract, `the wine build ships its own DXVK (v3.2-11-ga541938e3): no second download`, prefix `#arch=win64` booted by that build with the d3d set pinned from it, `syswow64\kernelbase.dll` symlinked into the scratch tree — and the box-wide config untouched.

## Diagnostics

- `./core/start_mabi.sh status` — wine build and version, DXVK version, `/dev/ntsync`, winetricks path, prefix size, client folder and size, launcher state (its folder with a file count once `bin/` is there, or `bootstrap … first run downloads bin/` before that, or `not installed`), live processes of this prefix, other prefixes with a session up, dGPU utilisation, whether `d3d9.dll` md5-matches the runner's build in **both** arch trees (and which dlls are pinned native), and the exported toggles.
- `./core/start_mabi.sh watch` — one CSV row every `EVERY` s (default 10, `UNTIL` defaults to 6 h, and `UNTIL` takes `s`/`m`/`h`) while this prefix owns processes: `launcher_s`/`game_s` (time up, `-1` before the game starts), total `procs`, `launcher_ui` (window mapped), `game` (`appdata\client.exe` / `Mabinogi.exe` / `DwarfAxe.exe`), `launcher` (`nexon_launcher|runtime|client`), `bc_bytes` (total BlackCipher log bytes), `ngs_service` (1 = the Nexon shield host answers right now — measured 0 through a whole 1h55m session that was never revoked, so the service being up is not what kept that session), `other_prefix` (1 = another prefix has a session up, the pattern NGS reads as multi-instance play), then `bc_mods`, `g_threads`, `g_tcp`, `g_sockets`, `aes_procs`, `g_peers` (every endpoint as `local>peer`, which names *which* connection dies), `g_surfaces`, `cs_age`, `sw_subopt`, `d3d_reset`, `gpu_mhz`, `gpu_util`, `majflt`, `swap_mb`. **Header trap for older files:** everything written before 2026-12-07 18:08 labels those two columns `shield` and `anticheat_bytes`, and the values were in the reverse order from those names — in `ngs-watch-20261207-160401.csv` the `shield` column holds the BlackCipher bytes (1,088,272) and the `anticheat_bytes` column holds the service flag (0). **The launcher survives a kick**, so the end of the CSV is not the end of the session: the moment `game` falls to 0 the watcher writes `ngs-watch-<stamp>-<n>.txt` — per game entry one snapshot, with the client's uptime, the anti-cheat files newest-first, the last process list, and the launcher's `Launch command:` line. All of it is read from the host; BlackCipher enumerates the *Windows* process list, so nothing outside Wine is visible to it. And `watch` runs this script: never edit `start_mabi.sh` while a census of this prefix is running (the loop reads the script as it goes) — stop the census, edit, start a new one.
- Process names matter when grepping: the **game** is `C:\Nexon\Library\mabinogi\appdata\client.exe` (lowercase, 107 MB) and the **launcher** is `…\Nexon Launcher\bin\nexon_client\nexon_client.exe`. `pgrep -af nexon_client` alone never shows a playing client, and the old `GAME_PAT` spelled it `Client.exe` with a capital C, which matched neither — so `play`'s running-check, `status` and `stop` were blind to a running client until that was fixed (`stop` only cleared it through the `wineserver -k`).
- `$PREFIX/drive_c/users/<user>/AppData/Roaming/NexonLauncher/sentry/scope_v2.json` — the launcher's own breadcrumb store: electron/XHR/click events with timestamps, including `Launch command:` with the game's full argument line (`code:1622 verstr:248 … logip:… logport:11000 chatip:… chatport:8002 -NXAL /P:<REDACTED-login-token><session token> -bgloader`). It is the only place the game's command line is recorded, and its last entries bracket the exit (measured: game died 23:29:10-12, the launcher posted to `nxl.log.nexon.io` and rewrote the scope at 23:29:41).
- `$GAMEDIR/logs/session.log` — the wine/DXVK output of the whole process tree started from `play`, which now includes the game: `Game: Client.exe` banners and DXVK's per-device lines appear there for the client (measured on the current prefix), so this file is where a wrong-GPU or missing-texture problem shows up. It is still not a game log: the client's own stdout is inherited only as far as DXVK/wine tracing goes, and `NGS.log` / `anticheat.log` next to the client are the anti-cheat's record.
- `./core/install_mabi_debian.sh --check` — the same questions in one pass, changing nothing, exit non-zero when something is missing. A prefix whose launcher has never run is not treated as broken: the missing `bin/` and the missing client are reported as notes, because only the launcher itself can download them.

## Troubleshooting

| symptom | cause / fix |
|---|---|
| unlocked frame rate despite `DXVK_FRAME_RATE` | DXVK 3.1.x ignores that variable; use `cap N` / `dxvk.maxFrameRate` |
| launcher window never paints, gone in ~15 s, no `nexon_client.exe` | the prefix's `d3d9.dll` is Wine's builtin, not DXVK's — in either arch tree: `status` says `NOT the runner's DXVK build in both arch trees` and `play` re-pins `system32` and `SysWOW64` |
| launcher starts and exits while another install is running | Nexon's launcher is single-instance per machine; `status` prints `other prefix: pid … in …`, close that session first |
| launcher up but 0 MiB on the dGPU | the five DXVK pins are missing, so wine's builtin `dxgi` answers |
| launcher dies in ~12 s, `app.gpu-process-crashed` | `d3d12`/`d3d12core` pinned native — they must stay unpinned |
| launcher starts, `logs/session.log` reaches `D3D11InternalCreateDevice`, then stops: no window, no error | **another launcher instance holds the single-instance lock** — it is per machine, not per prefix, so a launcher left running in a *different* prefix (or an old prefix you moved aside) makes this one initialise and then give up drawing. `start_mabi.sh stop` only clears this prefix's processes; check the other one (`pgrep -af nexon_client`) and stop it there. This was for a while the project's whole explanation for windowless runs, and it is not complete: see the next row |
| frame paints, page body never does: `Nexon Global Launcher` maps at `1024x698`, title bar, footer, language link and the DXVK FPS HUD all draw, the middle stays empty | **seen only on a prefix this project created from scratch so far.** Measured 2026-12-07 against a prefix that renders the same page fully: same runner, same args, `bin/` file-for-file the same, `d3d9.dll`/`dxgi.dll` byte-identical in *both* arch trees, so the `SysWOW64` builtin cause two rows down is not this shape; same `HKCU\Software\Nexon Launcher`, same userData layout and permissions, same launcher logs. What only the working prefix has: `ProgramData/Nexon/{Common,NGS}` + `ProgramData/mntemp`, `AppData/Local/{Temp,dxvk}` (the asar-unpacked `.node` addons extract into `Temp`) and a legacy `users/steamuser`. `STATUS.md` — "A *fresh* prefix still paints only the launcher frame" — has the numbers and the bisect plan |
| no `Nexon Global Launcher` window at all — every launcher window stays `IsUnMapped`, no `--type=gpu-process` child exists, `--remote-debugging-port=9777` never listens in 60 s and the launcher dir never gains `nexon_agent_*` logs (`ProgramData/Nexon/Common` absent); or, in the same shape on other days, the window maps at the right geometry, `nexon_runtime_debug.log` logs `did-finish-load main https://nxl.nxfs.nexon.com/nxl/login`, and the screen is blank (white, later white with black bands) | **Wine's builtin i386 `d3d9.dll`/`dxgi.dll` sitting in `SysWOW64`.** The launcher (`bin/nexon_client/nexon_client.exe`) is PE32, so it loads the 32-bit dll, and on a builtin its Chromium GPU process never starts — the login `BrowserWindow` is created hidden and shown on first paint, so no window ever appears. Every seeded/bootstrapped prefix carries that pair (`files/share/default_pfx` symlinks it into `files/lib/wine/i386-windows/`), and until 2026-12-04 both scripts pinned only `system32`, which is why this looked like a property of the prefix's origin. Measured today: copying `$RUNNER/files/lib/wine/i386-windows/{d3d9,dxgi}.dll` back over the DXVK copies reproduced the windowless run and `--check`/`status` flagged it (`FAIL prefix d3d dlls are not <runner>'s copies: d3d9/syswow64 dxgi/syswow64`); `play` re-pinned both trees and `Nexon Global Launcher` 1024×650 mapped `IsViewable` with a `--type=gpu-process` child within 20 s, still up at 120 s. Fix = `core/start_mabi.sh play` (self-healing). The earlier rows and the old "prefix origin" explanation were confounded by this one pair of files |
| `GPU process exited unexpectedly: exit_code=1` (×3), or the splash appears for a few seconds and closes | the shape seen while the single-instance fight above was in progress, and while the prefix's DXVK dlls were not the runner's copies. `play` still passes `--disable-gpu-sandbox`; the runs that first "proved" it necessary were confounded, so treat it as inherited from the verified setup rather than re-verified |
| `err:virtual:virtual_setup_exception stack overflow` (`0xc00000fd`, 4 MiB guest stack) at the end of `logs/session.log` | a helper thread, not the browser process, and it only ever showed up in the windowless runs described two rows above: every run that reached `Presenter: Changing present mode` logged zero faults. The earlier explanation in this table (winetricks' UCRT/MSVCP copies making the coreapp recurse) was **wrong** — measured: re-pinning the runner's `ucrtbase`/`msvcp140*`/`vcruntime140*` changes nothing, and the same prefix renders fine on either dll set, with either prefix's registry hives, with either launcher payload, and with or without the `enable_debug` marker. `link_runtime` stays because it is what Proton keeps in a prefix, not because it fixes anything |
| `status` says `launcher : bootstrap … first run downloads bin/` | normal on a fresh install: NSIS only lays down the 4-file bootstrap, and `nexon_launcher.exe` fetches its own runtime and client (~250 MB) the first time you log in |
| `status` says `NGS service : not installed` right after the launcher install | expected: the silent NSIS bootstrap does not register it, and this project never does. `Services\NGS` + `NGService` appear in `system.reg` once the **game** is installed — checked across every prefix here, present in each one holding an installed client, absent in each bootstrap-only one |
| game plays for 10-25 min and is then dropped by the server for "suspicious activity"; nothing readable in any log | Two measured kicks on this box: 22:34:14→22:59:12 (24 m 58 s) and 23:18:29→23:29:10 (10 m 41 s), both mid-play, both with `client.exe` vanishing while the launcher stayed up and posted to `nxl.log.nexon.io` 30 s later. Not a local crash: no `.dmp` anywhere under the prefix, nothing new in `Documents/Mabinogi/Bug Report`, zero `err:` lines, and the client wrote its minimap/settings/screenshot 12 s before dying (a normal save-on-exit path). There is no local reason to read either — `NGService.log`, `BlackCipher64.log`, `BlackCall64.log`, `NGClient64.log`, `BlackXchg.log` are all encrypted, and `NGService.log` was not even touched during play (NGS's user-mode service did not run; only in-game BlackCipher did). Payload is pristine: `app.asar` md5 `4ad39e34…`, untouched `.aes` blobs, no debug flags. The only lever is what the fingerprint sees: keep **one** Nexon install per machine (BlackCipher token files and `ProgramData/Nexon/Common` state are per-install, so several installs plus two full clients read as tampering), never have launcher sessions up in two prefixes at once, never attach a debugger or `--remote-debugging-port` probe in a session you play in. Repeat flags escalate to account suspension: stop re-entering, check the account, then `start_mabi.sh watch` a short session — its per-entry snapshot is the timeline |
| 32-bit pieces fail to start | i386 multiarch or `libc6:i386` missing (`--check` calls it out) |
| 32-bit GL/Vulkan missing on NVIDIA | install `libnvidia-gl-<ver>:i386` |
| launcher wants the interactive wizard | `./core/start_mabi.sh wine 'Z:\path\NexonLauncherSetup.exe'` |
| client comes up, paints only *untextured* geometry (flat grey ground plane, a black band where the sky should be, dialog windows with their title but no body text) and then sits frozen on `Logging in…`; the log carries `D3D9DeviceEx::Reset: Device reset failed due to pending losable resources. Remaining resources: 1` repeated and `Presenter: Got VK_SUBOPTIMAL_KHR, recreating swapchain` at 1912x936 while the mapped window is 1568x799 | measured 2026-12-06, and **not** a missing dependency: the `d3d9 dxgi d3d11 d3d8 d3d10core d3d12 libvkd3d-1 nvofapi64` files are md5-identical in both prefixes on this box, the VC++/UCRT set is the same 15 files, the client is 16 GB / 2891 files / `10200.manifest.hash` in both, and `Client.exe`'s own DXVK logged only `Found device: NVIDIA GeForce RTX 2070`. What differed: those runs drove the throwaway `mabi-wine12` prefix (721 `system32` links into GE-Proton11-16, **19 left pointing into wine-12.0rc1**) with a wine build that has never rendered this client here, against that folder's `mabi.env`, which carries `dxvk.numCompilerThreads = 1` — one shader-compile thread. The cause was two `export`s left in an interactive shell, `MABI_GAMEDIR` and `MABI_RUNNER`, which outrank the saved config: every run silently changed prefix *and* wine build while `~/.config/mabinogi-launcher/config` went on naming the verified pair. Same box, same account, saved pair (`dwproton-10.0-26` wine + GE-Proton11-16 GPU dlls) on `~/Games/mabinogi/pfx`: the world renders textured and does not stall. `play` and `status` now print an `one-off` line naming every inherited `MABI_*`, and `probe` answers `oneoff=` |
| launcher comes up, login works, clicking Play does nothing — no client at all: census row `game_s=-1 procs=7 launcher=7 game=0 bc_mods=0`, no entry in `AppData/Local/CrashDumps`, `session.log` never logs `Game: Client.exe` | seen 2026-12-06 only in a run whose `WINEDLLOVERRIDES` disabled Nexon's overlay (`NxOverlay_x64=;NxOverlay=`); the same prefix with those two entries back launched the client on the next click. The overlay is *not* removable that way, so it is not a way to shrink the anti-cheat surface either |
| PLAY stops at the **Nexon Security / WinLicense** window with "An Error has occured while loading imports. Wrong DLL present.", some time after the client download finished | the launcher's own runtime-redist step never completed: `nexon_agent.exe install` → `cmd.exe /c …\redist\directx\dxwesetup.exe`, a web installer that has to reach Microsoft from *inside* the prefix. On the second box it parked for 48 minutes in `ntsync_schedule` with three sockets open. `start_mabi.sh redist` names the state (`stuck 48m`), `stop` can now clear it (those process names are in `GAME_PAT`, and the no-process path no longer skips the `wineserver -k`), and `start_mabi.sh directx` puts Microsoft's own runtime into both arch trees from `directx_Jun2010_redist.exe` — measured on a scratch prefix: 8 names placed (`d3dcsx_43` 1,907,552 / 1,868,128), `--revert` restores the prior state exactly, `--check` afterwards byte-identical. Not needed on the first box: a from-scratch prefix with none of those names ran ~38 min in game, so bisect the seven remaining names with `directx --only NAME` on the box that actually shows the window |
| the launcher offers to install **DirectX / VC++** once the client download finishes | cancel it, do not install. `dxwsetup.exe`'s first call is inseng's `RegisterInstallEngineCallback`, exported by neither `setupapi.dll` nor `inseng.dll` in any build we ship, so the window parks rather than failing (48 min in `ntsync_schedule`, three sockets). The prefix already answers the names the client imports — `directx --check` shows which are Microsoft copies and which are Wine builtins, and both work in game. Measured 2026-12-10 on the second box, a from-nothing v1.0.14 install: allowed it and it froze, cancelled it and the game came up on the first attempt |
| a prefix that used to paint the login page stops painting it, and `status` prints `dll trees : links=0 regular=1926` | something copied dlls **onto** the prefix's symlinks into the runner, freezing them as regular files of whatever build did the copying — winetricks verbs (`w_cp` is a bare `cp -f`), `wineboot -u` from a different Wine, or a prefix copied without `-a`. The prefix then loads dlls from two Wine builds at once (1512 links on the prefix that worked, 0 on this one). `start_mabi.sh winetricks` now seals `$RUNNER/files/lib/wine` before and after and says what moved; the repair is relinking the builtins from that build, or a fresh prefix |
| a fresh install stops in stage 3 with `no published wine-12.0rc1-<name> asset … it has to be compiled instead`, for a build that was never published | the box-wide `GPUBUILD=` line names a build nothing can supply — an experiment build, or one that lives under a scratch `MABI_RUNNERS` folder. Measured 2026-12-09 with `GPUBUILD=…/ship-runners/wine-12.0rc1-h4t`: step 3 went looking for a `runner-wine-12.0rc1-h4t` tag that will never exist and died, on a box where the wine asset already carries GE's DXVK set. The installer now drops a saved GPU build that sits outside `$RUNNERS`, or that carries no `files/lib/wine/dxvk`, in favour of the release's own pairing, and prints `saved GPU build X is outside … -- this install uses GE-Proton11-16-x86_64's copies`. A prefix's own `.mabi-gpu` record still wins over the saved line, and `--gpu-build NAME` / `MABI_GPU` are honoured exactly as given |
| client comes up, then **freezes at Start game** — window there, no picture, nothing clickable, process alive and silent — on a first-generation Maxwell card (GM107 / GTX 860M, `10de:1392`) | two different faults, one per driver stack, and neither is the prefix. Under **nouveau/Mesa NVK**: DXVK enumerates the GPU, then dies making one of its own built-in pipelines — `Exception on CS thread!` + `Failed to create built-in graphics pipeline: -13` (`VK_ERROR_INCOMPATIBLE_DRIVER`), which kills the command-stream thread, so every later D3D9 call blocks and the client hangs without crashing. Under the **580.196.07 blob**: ~50 s in, the kernel reports `NVRM: Xid (PCI:…): 13, Graphics Exception … name=client.exe` (class `b097`, the Maxwell 3D class) and DXVK answers `VK_ERROR_DEVICE_LOST` x19 — same frozen window, opposite cause. `vkcube` runs clean on the same driver, so the card is fine; the faulting shaders are inside the game's effect options. **What worked:** `stop`, then `start_mabi.sh options cheap` (registry values only — `Shadow`, `ReflectionDetail`, `UseGlowEffect`, `UseWholeEffect`/`NoEffectOption`, the `Others*Effect` pair, `UseFootStepEffect` — the same keys the game's own graphics menu writes), then `Run`: in world, HUD painting, 5h04m unbroken with zero new Xid and zero `DEVICE_LOST`. Bisect with one value per `Run`, `Shadow` first; keep the three `*NameShow` values fixed while bisecting, they move fps for a different reason (per-entity main-thread work). Fallbacks if cheap is not acceptable: `MABI_DLLOVERRIDES='d3d9=b'` (wined3d → OpenGL, diagnostic only — it maps a GL stack into the client, which is not something to run against the anti-cheat baseline) or `gpupin` to a DXVK 2.7.1 build to separate DXVK's meta shaders from this driver on this chip. Report upstream: DXVK with the Xid block + `v3.2-11-ga541938e3` + `580.196.07` + GM107; Mesa with the `-13` block, since DXVK's own wiki lists NVK as supported from Mesa 25.1 and this is Mesa 26.2.4 |
| the Maxwell row above, but now settled: which of the four variables mattered | the **pixel count**, on this card. Box 3 re-ran the `Xid 13` fault with `gpu show` (real ids) and it reproduced identically, then played two full sessions with `Width`/`Height` at ~1 Mpx, effects off, HUD left on: 0 `VK_ERROR_DEVICE_LOST`, 898/2048 MiB used, 17 % utilisation. `start_mabi.sh options lowgpu` is that state in one command and `options native` undoes it; the installer queues it when it measures ≤ 2048 MiB of card memory driving more than a megapixel, and queues the effects-only form when the panel is already small. `dxvk.hud = fps` and the GPU ids are deliberately not part of it |
| `status` says `dxvk device : llvmpipe … CPU-rendered - the Vulkan ICD for your GPU is missing` on a box whose GPU works | read out of `session.log` before 2026-12-11, and a defect in this script, not in the box: the old code took `tail -1` of DXVK's `Found device:` list, which is the last adapter **enumerated** (Mesa's software rasterizer on any Ubuntu that ships `lvp_icd`), not the device DXVK **chose**. It now reads the adapter under `Creating device:` plus its `Driver:` line, and only calls the session CPU-rendered when the chosen device really is one. `vulkaninfo --summary` is the live answer, and `install`'s `Vulkan answers with N device(s)` line already used the correct list |
| `gpucheck` dies with `no xalia at … -- the probe needs a build that ships one` | it needed a wine build carrying `xalia.exe`, and the published `wine-12.0rc1-h3`/`-h4` assets carry none. `gpucheck` now runs `core/probe/dxgiinfo{64,32}.exe`, which ships in the AppImage like the SMBIOS probes, and it also answers the memory question (see below). Build them with `build/build-probes.sh` |
| `play` / `options` refuse with `use 'stop' first` and it reads like somebody left a session open | the refusal now prints what the old process still holds: `pid NNNN: state S, 2806 MiB resident` and, when `nvidia-smi` exists, `GPU memory: 612 MiB of 2048 MiB already taken by the processes above`, plus `sleeping with no work pending -- if its window shows no picture, it is wedged`. Measured on the GM107M box: after a GPU fault the `client.exe` (state `Ssl`) and `BlackCipher64.aes` sat there ~30 min holding ~450 MiB of a 2 GiB card and never exited by themselves |
| `options cheap` printed a restore command that could not put the session back | it only carried the twelve effect values, so a resolution or window mode set by hand (`WindowMode`, `Width`, `Height`) was outside its reach. **Every** write path now exports the whole `HKCU\Software\Nexon\Mabinogi` key first (`logs/options-<time>.reg`, through `C:\windows\tmp` because `Z:` is unmounted in these prefixes) and prints `options restore FILE` — that covers `cheap`, `lowgpu`, `native`, the page's render-size control and a plain `K=V`. A prefix whose option key does not exist yet answers `no option key yet, so nothing to snapshot` instead of a fake failure. Verified 2026-12-11: cheap → restore leaves all **219 values** of the key byte-identical; verified 2026-12-12: `lowgpu` → `1328x744` + 19 values → `restore` → back to `1024x768` |
| a game session's GPU answer is a mystery: is the card hidden, and what memory is the client told | `gpucheck` prints it for both bitnesses without a session, and `status` prints `gpu identity : DXGI answered hidden 0x1002:0x73df …` plus `gpu churn : swapchain recreate + ResetSwapChain N …, EDID complaints N this boot`. See the next section |
| frame pacing jitters, or the HUD says 144 on a laptop panel that is 60 Hz | `dxvk.maxFrameRate` has nothing to do with the panel. `start_mabi.sh display` reads the panel (`xrandr` current mode, else the preferred mode in `/sys/class/drm`), `cap auto` writes it; `install` already defaults it at stage 6 |
| a black game window on an old NVIDIA card, after everything else checked out | the driver branch, not the prefix: `install` fails a 470-branch (Kepler) box because our DXVK 3.x states 575.51.02 as its minimum, and DXVK sends Kepler cards to 1.10.3. Maxwell/Pascal/Volta end at the 580 branch |

### `session.log`, the census columns and GPU faults (2026-12-11)

`play` rotates instead of truncating: the failed attempt's log becomes `session.log.1`, then `.2`, `.3`. That is
what preserves the one block that explains a freeze — on the GM107M box the first fault's DXVK block was already
gone by the time the second attempt failed, so only the second fault survived to be read.

Three places now separate a GPU fault from a Nexon kick, which look identical in the process table (the picture
stops, the client is gone some minutes later, nothing crashes):

- `status` → `gpu faults  : kernel Xid N this boot, DEVICE_LOST/CS-thread M in session.log`, with the reminder
  that `journalctl -k -b 0 | grep Xid` names the pid and comm.
- `watch` → two new CSV columns, `xid` (26) and `dev_lost` (27), plus an `*-xid.txt` sidecar fed by
  `journalctl -k -f`. Read the delta between rows, like the swap counters.
- `ngs_snapshot` → a `GPU fault or Nexon kick` block in every snapshot, including which pid the kernel blamed.

`status` also stopped lying in two other places: `dGPU` now says `nvidia-smi absent …` instead of printing
nothing on a box without NVIDIA tooling, and `gpu pin` prints the pins the gate actually applied, or
`not applied here (no /dev/nvidiactl, no libGLX_nvidia)`. And `host paths : 0` is no longer the whole story:
the new `guest env` line names the variables Wine hands every Windows process with host paths in them
(`WINECONFIGDIR WINEDATADIR WINEDLLDIR0 WINEHOMEDIR WINELOADER WINEPREFIX WINEUSERNAME`). They cannot be
stripped the way the Unix import was — `loader.c` reads `WINESYSTEMDLLPATH` back out of that same block and a
brand-new prefix dies with `could not load kernel32.dll, status c0000135` — so the product reports them rather
than implying coverage it does not have.

### What the client is told about the GPU (`gpucheck`, 2026-12-11)

`gpucheck` runs `core/probe/dxgiinfo{64,32}.exe` under the prefix and prints DXVK's header next to the adapter
answer the application gets. On this box (RTX 2070 MaxQ, `wine-12.0rc1-h3`, DXVK `v3.2-11-ga541938e3-GE`,
`DXVK_CONFIG` carrying only `dxvk.hud`, `dxgi.maxFrameLatency`, `dxvk.maxFrameRate` — no `hideNvidiaGpu` key
anywhere in `~/Games`):

```
adapter 0: NVIDIA GeForce RTX 2070 with Max-Q Design
            vendor 0x1002  device 0x73df  subsys 0x0000  revision 0x00000000
            dedicated video 8160 MiB   dedicated system 0 MiB   shared system 23948 MiB   (64-bit view)
            dedicated video 3072 MiB   dedicated system 0 MiB   shared system  3072 MiB   (32-bit view)
info:  DXGI: Hiding actual GPU, reporting: vendor ID: 0x1002  device ID: 0x73df
```

Three facts come out of that, and one of them corrects an older comment in `start_mabi.sh`:

- **DXVK's default (`Auto`) does hide the ids on this box**, exactly as it did on the GM107M box. The note here
  claiming Auto does *not* hide was measured in a state with no config line in force; both boxes now agree.
- **The fake changes ids only.** The adapter *description* still reads `NVIDIA GeForce RTX 2070 with Max-Q
  Design`, so a client that reads the name and a check that reads vendor/device are told about different
  hardware. That split is a real Wine-vs-Windows difference, and `gpu show` (real ids, name and ids agree) is
  the coherent side of it — measured on the GM107M box, `gpu show` was one of four things that stopped its fault.
- **The memory figures are the real card's, not the fake card's.** A 32-bit client — which `Client.exe` is —
  sees a view clamped to 3 GiB on this 8 GiB card, so the game never plans against a 24 GiB RX 7900 XTX. That
  kills the inference that hiding the card made a 2 GiB laptop allocate like a desktop flagship.

`gpu churn` is an amplifier, not a cause: this box's healthy session log contains 14 swapchain recreates and no
fault at all. It is reported because the GM107M fault landed inside a `VK_SUBOPTIMAL_KHR` / `ResetSwapChain`
sequence while the kernel was failing to read the HDMI EDID every ~16 s. And the class id in those Xid lines
(`0000b097`, offset `000034a8`, ESR `0x82000200`) is reported **identically in all four events across two boots**
on that box; whether it names the 3D or the compute pipe is not settled by these logs, and it matters — a compute
fault points at DXVK's own meta/presenter pipelines, a 3D fault at the game's shaders.

### The panel, and the cap that should follow it (2026-12-11)

`host_mode` answers from the cheapest source that exists: `xrandr --current` (exact refresh, `eDP-1 … 1920x1080
143.88*+` here, so the * mark means current and + preferred, and the refresh token ends in `*+` — matching only
`\*$` is how an earlier version of this helper silently found nothing), otherwise the first entry of
`/sys/class/drm/<conn>/modes` for a connector whose `status` reads `connected`, which carries a resolution and no
refresh at all. `probe_mode` asks inside the prefix with `core/probe/d3d9info32.exe`, which is the only route on
Wayland; both are one line of `WxH HZ` so callers `read` them — and both must end with a newline, because `read`
returns non-zero at EOF without one while still assigning the variables.

`round_hz` is deliberately nearest-integer, not floor: a 59.94 or 143.98 panel capped to 59/143 introduces the
pacing jitter that the cap was supposed to remove. `cap auto` prefers the host source and falls back to the probe;
`install` reads the machine-readable `display --raw` (the human `display` output is not a contract) and writes the
result as `dxvk.maxFrameRate`, so a fresh install on a 60 Hz panel starts capped to 60.

`display --raw` writes only to stdout and its prefix/runner notes go to stderr, which is what makes the installer's
`read … < <("$HERE/start_mabi.sh" display --raw 2>/dev/null)` safe. Verified here end to end: `probe` prints
`display=eDP-1 1920x1080 @ 143.88 Hz`, the page's pill shows the same, *Cap to the panel* posts `auto` and answers
`cap auto : 1920x1080 @ 143.88 Hz (host) -> capping at 144`, and `install --check` prints
`ok panel eDP-1 1920x1080 @ 143.88 Hz -- the frame cap defaults to 144`.

That stdout-only contract was broken for a while by `link_builtins`, which runs at the top of every command and
printed `relinked 655 builtin dlls …` on **stdout**: on a prefix that needed re-linking the installer read that
sentence as the panel mode (`--check` printed `panel relinked 655 @ builtin dlls … Hz`, then took the "no panel
mode read" branch) and the page's `probe` parsed it as a `key=value` line. It writes to stderr now, and the
line above was re-verified end to end on 2026-12-12 after the change.

### What the D3D9 path answers, and why it differs from DXGI

`d3d9info{32,64}.exe` does not trust one struct definition. mingw-w64 and Wine's own `d3d9types.h` declare
`D3DADAPTER_IDENTIFIER9` as `Driver[512]`, `Description[512]`, `DeviceName[32]`, `DriverVersion`, then the id
DWORDs at `@1064`, `GUID DeviceIdentifier`, `WHQLLevel`; the MS SDK also carries `DriverLL`/`DriverLH`, which moves
the ids to `@1080`, and a game built with MS headers reads there. `d3d9.dll` in these prefixes is DXVK's own, so the
probe fills a 2 KiB scratch block, dumps every printable run with its offset, and *locates* the id block by
searching for the vendor DWORD instead of assuming its offset. Measured on the main box at both bitnesses in three
states: under DXVK's default the D3D9 answer is `vendor 0x10de device 0x1f10` while DXGI answers the fake
`0x1002:0x73df`; `gpu show` makes both real; `gpu hide` makes **both** fake. So `d3d9.hideNvidiaGpu` is a live
switch — the first reading here, that the hide was DXGI-level only, came from comparing the default state alone.
In all three states the strings stay `nvd3dum.dll`, `NVIDIA GeForce RTX 2070 with Max-Q Design`, `\\.\DISPLAY1` and
`desktop mode 1920x1080 refresh 144 Hz`: no host-side string (Mesa, Vulkan, a synthetic INF name) reaches the
application. `gpucheck` prints a verdict per probe and adds a disagreement note when the two layers answer
differently, and it judges on the ids the probe was handed rather than on DXVK's header lines, which can appear in
either log.

### Which distribution family, and what the host really owes (2026-12-12)

Stage 1 used to end the run on anything but Debian. It now resolves a **package family** — `apt`, `dnf`,
`pacman`, `rpm-ostree` or `unknown` — from `ID`/`ID_LIKE`, confirmed against the manager that actually exists,
with `/run/ostree-booted` marking a read-only rpm-ostree image (Bazzite, Aurora, Silverblue). An unknown family
is checked, not refused: the checks are the contract, the package manager is only how a missing piece gets
filled in. `MABI_PKG`, `MABI_OS_RELEASE` and `MABI_OSTREE_MARK` override the three inputs, which is how the other
families were exercised on a Debian box.

Stage 2 stopped reading `dpkg-query` and asks for the thing instead: `command -v` for curl, tar, xz, zstd,
cabextract, vulkaninfo and busybox; the CA bundle path in either spelling; `libvulkan.so.1` in the loader cache;
`libwebkit2gtk-4.1.so` in the loader cache, and *any* `*.json` in `icd.d` for the Vulkan driver. `pkg_words`
maps a requirement to this family's package name, `install_words` runs the family's transaction (`apt-get`,
`dnf -y`, `pacman -Sy --noconfirm`), `install_line` prints that transaction as one line to paste — and on an
rpm-ostree image it is printed only, never run, because those distributions' own docs warn that layering can
block updates.

Two facts the rewrite settled:

- **The runner's glibc floor is 2.38** for every build this project names. Measured by taking the highest
  versioned symbol imported across all ELF files of `wine-12.0rc1-h3`, `-h4`, `GE-Proton11-16` and
  `dwproton-11.0-17`: all four `GLIBC_2.38`. Stage 1 compares `ldd --version` against it, because the alternative
  is downloading 134 MB of runner and building a prefix before wine exits without a word.
- **32-bit host libraries are a property of the build, not of the game.** `multilib_check` reads the build's
  layout: `files/lib/wine/i386-unix` present means the i386 `.so` files link the system i386 libc (measured on
  GE-Proton11-16: `i386-unix/crypt32.so → /lib/i386-linux-gnu/libc.so.6`) and multiarch is mandatory; absent
  means Wine's WoW64 layer runs the PE32 images on the 64-bit host and there is nothing to install. The published
  `h3`/`h4` builds are the second case, proven in the running prefix:
  `wine 'C:\windows\syswow64\reg.exe' query HKLM\Software\Wine\Drivers` answers `Audio REG_SZ winepulse.drv`
  through a PE32 image. It runs from stage 2 when the build is already on disk and again from stage 3 after a
  download, with `MULTILIB_DONE` so it reports once.

One bug fell out of the requirement probes: the Vulkan-driver check was
`ls /usr/share/vulkan/icd.d/*.json /etc/vulkan/icd.d/*.json`, and `ls` exits non-zero when *one* of its arguments
does not exist — so this box, which has Mesa's json and no `/etc/vulkan/icd.d`, was reported as having no Vulkan
driver and `--check` failed a machine that plays. Each directory is tested on its own now.

Verified 2026-12-12 on this box, all `--check` only: the apt path against a capture taken before the change
(identical verdicts, plus the glibc line, and the three i386 lines replaced by the WoW64 line, exit 0); a Fedora
43 `os-release` printing the dnf wording; a Bazzite `os-release` with the ostree mark printing the read-only-image
branch; an Arch `os-release` with `MABI_PKG=pacman` printing the pacman wording; and that last combination with
`MABI_RUNNER=GE-Proton11-16-x86_64` stopping at exactly one named problem — *a build with an i386 unix side needs
the [multilib] repository* — exit 1. No real Arch, Fedora or Bazzite machine has run the full install-and-play yet;
`NON_DEBIAN.md` is the user-facing version of this section and says so.
