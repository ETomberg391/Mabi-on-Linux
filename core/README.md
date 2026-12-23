# `core/` — the installer and the play command

`install_mabi_debian.sh` builds a working setup from nothing: host packages, a wine build, a prefix, the Nexon launcher.
`start_mabi.sh` is the play command: play, stop, status, probes, toggles, and raw `wine`/`winetricks` on that prefix.
The AppImage and the launcher window wrap these two scripts; `../README.md` is the front page for the project.

## install_mabi_debian.sh

Run it with no arguments and it asks where to put the game, installs, then launches.

| flag | meaning |
|---|---|
| `--dir DIR` | where the prefix and the game live (default `~/Games/mabinogi`) |
| `--runner NAME` | wine build. Default `wine-12.0rc1-h5`: downloaded as a release asset, or compiled from upstream by `build/wine12-h1.sh` when no asset answers. `GE-Proton11-17-x86_64` and `dwproton-10.0-26-x86_64` are vendor builds that carry no identity patch |
| `--gpu-build NAME` | whose DXVK / vkd3d-proton / dxvk-nvapi / ICU copies go into `system32` **and** `SysWOW64`. The published `wine-12.0rc1-h5` asset carries that set folded in (DXVK v3.2-24), so one download covers wine and graphics; `GE-Proton11-17-x86_64` is only the fallback for a build that ships none. `none` = the wine build's own copies |
| `--launcher-setup FILE` | use a local `NexonLauncherSetup.exe` instead of fetching it |
| `--skip-launcher` | build the prefix only; install the launcher by hand |
| `--client DIR` | where the ~16 GB client lives; asked interactively if not given. The launcher's own default is `C:\Nexon\Library\mabinogi`, inside the prefix |
| `--skeleton FILE` | seed the prefix from a prefix skeleton made locally by `core/golden_prefix.sh export`; `dist/pfx-skeleton.tar.zst` is used when present. Skeletons are never published: one can carry a login session |
| `--no-skeleton` | force the from-nothing prefix — the default path, and the one the `core/registry/*.reg` fixups make work |
| `--fonts` | re-download the Microsoft font faces and refresh `<game dir>/cache/fonts` and the prefix from them |
| `--vc-verbs` | run the VC++/XAudio winetricks verbs. Off by default; a verb is skipped when the prefix or the resolved runner already answers the names it would place, and each verb that runs is bounded by `MABI_WT_TIMEOUT` |
| `--check` | report what is missing, change nothing, exit non-zero |
| `--no-run` | set everything up but do not launch at the end |

The six stages, one line each:

1. **platform** — Debian-family box, a normal user, how the sudo password will be obtained (terminal, passwordless sudo, or a password window when the launcher started this), hybrid-GPU detection, and the runner's glibc floor (2.38).
2. **host packages** — `curl xz zstd cabextract libvulkan1 mesa-vulkan-drivers vulkan-tools`, i386 multiarch only when the wine build ships `files/lib/wine/i386-unix`, the NVIDIA 32-bit multilib when the driver looks 64-bit only, `/dev/ntsync`, one Vulkan device. Anything it cannot install prints a `fix` line with the exact command for this box's package family.
3. **wine build** — fetch the runner tarball (and the GPU build only if the runner ships no DXVK), verify each against the published `.sha512sum`, extract to `~/Games/runners/<name>`.
4. **prefix** — seed from the build's own `files/share/default_pfx` and boot it with that build's wine, copy the GPU dlls into both arch trees and pin them `native` through `WINEDLLOVERRIDES`, import every `core/registry/*.reg`, link the Microsoft-named font faces into `drive_c/windows/Fonts`, and delete `dosdevices/z:` so no process in the prefix can walk the host root.
5. **Nexon Launcher** — `NexonLauncherSetup.exe` from Nexon's own CDN, installed silently with `/S`. That lays down the bootstrap only; the launcher fetches its own `bin/` (~250 MB) on first login. `status` answering `NGS service : not installed` after this step is the expected state: the anti-cheat service appears once the **game** is installed, and nothing here installs it.
6. **config** — write the `mabi.env` defaults (frame cap from the measured panel mode), settle the client folder, then run `start_mabi.sh scrub`.

Every finding is one line with a fixed eight-character prefix: `  ok    `, `  FAIL  ` (counted in the exit code), `  ..    ` (a state, not a fault — a client that is not downloaded yet, an optional 32-bit library), `  fix   ` with the exact command that clears the failure above it. Colour is only emitted on a terminal, and `ui/cgi-bin/mabi-api.sh` parses the same lines into the launcher window's health-check and install rows.

## start_mabi.sh

| verb | what it does |
|---|---|
| `play` (no argument) | start the launcher, the verified route |
| `stop` | shut this prefix's session down |
| `status` | runner, prefix, launcher, client, live processes, GPU, current toggles |
| `probe` | `key=value` state for the web interface, one per line |
| `dxvk KEY VALUE` | set one DXVK/dxgi option; bare `dxvk` lists what this build reads |
| `cap 144\|0\|auto\|N` | DXVK frame cap (`auto` = the panel's refresh, `0` = uncapped) |
| `hud on\|graph\|full\|off` | DXVK fps (and frametime) overlay |
| `options [show\|cheap\|lowgpu\|native\|restore FILE\|K=V]` | the game's own graphics, effect and resolution values; every write prints the `restore FILE` that undoes it |
| `load [SECS] [HUDFPS]` | how loaded the engine's single logic thread is |
| `display [probe\|--low]` | what the monitor is set to, in the host and in the prefix; `--low` clamps to the small-card size |
| `directx [--check\|--revert\|--only NAME]` | place Microsoft's own DirectX runtime dlls in both arch trees; what changed is recorded in `$PREFIX/.mabi-directx` so `--revert` undoes it |
| `prereq [show\|--revert\|--force]` | seal the registry keys the launcher's own install scripts check, so `Play` never opens the DirectX / VC++ dependency window; written keys are recorded in `$PREFIX/.mabi-prereq` so `--revert` undoes them |
| `redist` | whether the launcher's runtime-redist step is running or wedged |
| `runner [NAME]` | list the wine builds on this box, or pick one for this prefix (re-pins its builtin dll links) |
| `gpupin [NAME\|default\|follow]` | which build supplies the pinned d3d/vkd3d/nvapi/ICU dlls |
| `gpu show\|hide\|default` | what GPU DXVK reports to the game |
| `gpucheck [SECS]` | what GPU DXVK will report in this prefix, without playing |
| `identity [show\|list\|use NAME\|new NAME\|reset\|apply\|cxsupport\|win10\|win11\|verify]` | the machine and Windows version this prefix answers with |
| `scrub` | move registry values that name this host's filesystem onto `C:` |
| `registry` | import the `core/registry/*.reg` fixups into an existing prefix (the fix for a blank login page) |
| `ngs [status\|start\|stop\|run\|keep\|chain\|dbg\|install\|stub\|real]` | the Nexon Game Security Service |
| `watch [EVERY [UNTIL]]` | CSV census of this prefix until the session ends (default every 10 s, for 6 h) |
| `hardening` | which patches the runner really carries, what this prefix answers for the machine, one fix line per open item |
| `diagnose` | the blank-login / stops-painting report; read-only, exit 1 when any fix line printed |
| `kick [SECONDS]` | rebuild one finished session: anti-cheat kick vs GPU device-lost vs clean exit |
| `bundle` | diagnose + kick + state + logs + versions into `logs/mabi-report-*.tar.gz` |
| `update [--force]` | newest published launcher and runner vs this box; cached a day in `logs/update-check` |
| `wine CMD...` | wine in this prefix: `winecfg`, `regedit`, `cmd`, an installer |
| `winetricks VERB...` | a winetricks verb in this prefix, using the runner's own `/bin/sh` winetricks, not apt's |

Behaviour that must not be lost:

- One log per game folder: `$GAMEDIR/logs/session.log`, rotated to `.1`, `.2`, `.3` before a launch, so two prefixes cannot overwrite each other's session and a GPU fault is still readable after a retry.
- Processes are scoped to one prefix: a process counts only when its environment carries `WINEPREFIX=$PREFIX`, so `stop` is a `wineserver -k` plus kills for *this* prefix and can never take down a second install. The launcher's single-instance lock is per machine, so `play` warns when another prefix has a session up.
- `play` re-links the prefix's builtin dll links onto the active runner and re-pins the d3d set by md5 in **both** arch trees before launching; that is self-healing after a runner switch or a winetricks verb that copied over a symlink. `MABI_NO_PIN=1` skips the relink, so a wine-version A/B moves one thing.
- The pinned set is DXVK's five (`d3d9 d3d11 d3d10core dxgi d3d8 = native`). `d3d12 d3d12core` and `libvkd3d-*` are copied and left unpinned. `SysWOW64` needs the file too: `nexon_client.exe` is PE32 and Wine does not fall back to the 64-bit dll. A build that ships no `files/lib/wine/dxvk` cannot follow its own copies (`gpupin follow`): the prefix keeps Wine's builtin `dxgi` and the launcher starts no GPU process.
- DXVK settings live as one `DXVK_CONFIG` line in `$GAMEDIR/mabi.env`. The patched runner strips inherited `DXVK_*` from the process environment, so `play` also writes the same options to `dxvk.conf` next to each executable that starts with its own folder as cwd — the game's copy carries the HUD, the launcher's copy does not. The new-user defaults are `dxvk.hud = fps`, the panel-refresh `dxvk.maxFrameRate`, `d3d9.maxFrameLatency = 2` and `dxvk.numCompilerThreads = 2`. D3D9 reads `d3d9.maxFrameLatency`; `dxgi.maxFrameLatency` is DXGI-only (the Electron launcher) and does not cap `Client.exe`. The compiler-thread default is 8 on the Deck's 4c/8t APU when unset; 2 leaves CPU for the single-thread client during pop-in shader/pipeline compilation. `migrate_env` adds the two defaults only when the keys are absent, so an explicit `start_mabi.sh dxvk ...` choice survives. `DXVK_FRAME_RATE` does nothing in this DXVK build.
- `cap`, `hud` and `dxvk` only rewrite `mabi.env`, so they apply on the next start, never to a running game.
- Inherited `DXVK_*`, `PROTON_*`, `WINE*`, `VK_*` and `__GLX/__NV_` variables are cleared before launch and only the keys in `mabi.env` are exported; `WINEDEBUG=+…` typed on the command line stays as an escape hatch.
- `play` starts `gpuguard`, which ends the session the moment DXVK writes `VK_ERROR_DEVICE_LOST` into `session.log` (`MABI_GPU_GUARD=0` skips it). `hardening` prints open items and `play` refuses them unless `MABI_PLAY_ANYWAY=1`.
- No Python anywhere: the runner's wine is called directly against the prefix, the prefix is seeded from that build's `default_pfx`, and `/dev/ntsync` is taken from the kernel by Wine itself. An unknown verb prints the script's own header as usage and exits 1.

## The launcher's dependency gate

- After the client download, `Play` runs the launcher's install scripts for the DirectX End-User Runtime and VC++ 2010: `nexon_agent.exe install` → `cmd.exe /c "…\redist\directx\dxwesetup.exe /Q"` and `…\redist\vc2010\vcredist_{x86,x64}.exe /q /norestart`. Neither can finish under Wine — `drive_c/windows/logs/DXError.log` records `dxwsetup.cpp:76 CDXWSetup::CDXWSetup - Failed API: RegisterInstallEngineCallback() (0x80004001)`, exported by nothing we ship — so the modal waits over a process that never exits (48 minutes measured, 2026-12-09, second box) and a prefix left without those runtimes then stops at the client's `Wrong DLL present` window.
- `installscript.pyc::RegistryScript` (in the installed launcher: `regkey`, `key_name`, `value_name`, `__has_key`) skips a prerequisite that names a key and asks for no value once that key exists. `start_mabi.sh prereq` writes exactly those keys — `HKCU\Software\Nexon Launcher\Prerequisites\directx` and the two VC++ 2010 MSI product ids under `HKLM\Software\Classes\Installer\Products`, in both the 64-bit and the `Wow6432Node` view, because the launcher is 32-bit — which is what made `Play` skip both modals in the ARM64 bring-up (`mabi-on-arm notes/android-apk-plan.md` §8).
- The files behind the promise are separate and come from their real owners: the eight DirectX Jun2010 names from Microsoft's own package (`directx`, `core/fetch_directx.sh`), the VC++ 2010 runtime names from the runner's own copies, which `play` re-pins on every launch. Microsoft's VC++ images are still not put into a prefix — that is the `--vc-verbs` rule in `install_mabi_debian.sh`.
- `play` seals on every start (a marker file answers after the first time, so no registry round trip per launch) and `install_mabi_debian.sh` seals a fresh prefix and reports the state under `--check`. `MABI_NO_PREREQ=1` leaves the gate alone for an A/B run.

## Machine identity

- Recreating a prefix does not make a new machine: the adapter MAC, disk serial, hostname and SMBIOS table come out of the host kernel. `play` rewrites them from `$GAMEDIR/identity.env` before launching — hostname, the host octets of each adapter MAC (the OUI stays, it *is* the vendor), disk vendor/model/serial/bus, the `C:\` volume serial, `CxSupportId`, the SMBIOS type 0-3 strings, and the Windows version surface.
- They are written into `HKLM\Software\Wine\Identity` (`\SMBIOS`, `\Adapter\<unix interface>`) in both the 64-bit and the `WOW6432Node` view, then `wineboot -u` fans them into the volatile `HARDWARE` hive — so `stop` before `identity use|reset|apply`. `$PREFIX/.mabi-identity` records the md5 of `identity.env`, so later launches do nothing.
- `install_mabi_debian.sh` draws `identity.env` and imports it at the end of stage 4 (`start_mabi.sh identity apply`, skipped with a note on an unpatched runner) and the summary names the result: `identity … this prefix answers as DESKTOP-7QK2F1X (profile aero15-2019, windows win10 build 19045)`. `play` performs the same write on every launch, so this is one path used earlier, not a second one: a finished install has a machine to answer as before its first session, and the page's pre-flight has nothing to offer.
- `drive_c/.windows-serial` is rewritten on every launch and is the one half that works on an unpatched runner: mountmgr takes a volume serial from that file for a mounted plain directory.
- Profiles: the shipped `core/identities/*.env` (one real machine per file — board, BIOS vendor, BIOS version and BIOS date as one set, plus a `MATCH_CPU` regex) and `$GAMEDIR/identities/` for your own from `identity new NAME`. `core/identities/README.md` states the rules a profile has to keep.
- Rotate rules: model names are never invented and never disagree with the CPU the prefix already reports; the per-unit half — UUID, system and chassis serial, hostname, disk serial, volume serial, `CxSupportId` — is drawn per game folder and is never stored in a profile, so two prefixes sharing a profile still answer apart. `identity use` refuses a profile whose `MATCH_CPU` disagrees unless `MABI_IDENTITY_FORCE=1`.
- `identity verify` runs a Windows probe that calls `GetSystemFirmwareTable("RSMB")` and checks that the claimed strings are in the answer and this host's are not. `identity win10|win11` moves the build number, display version and lab strings together, or `MABI_WINDOWS=win11` for a fresh prefix.
- `hardening` names an incomplete identity — the 32-bit view missing, `CxSupportId` still Wine's shipped constant, no claimed Windows version — only for a game folder that *has* an `identity.env`. With no file at all it prints `identity : none yet -- play draws one`, because three fix lines for a prefix that has never been played read as three problems and are none.

## Publishing the runner

- `build/runner-tarball.sh` stages a copy of an installed `wine-12.0rc1-h5`, folds GE-Proton11-17's DXVK v3.2-24 / vkd3d-proton / dxvk-nvapi / ICU copies into it, and strips every image with `--strip-all` — `--strip-debug` leaves the COFF symbol tables, and those carry build paths.
- It drops the toolchain, headers, static libraries and the Mono and Gecko cabinets, then refuses to publish a tree that still names this machine or the game. The fix for build paths is a neutral build root (`MABI_BUILDDIR=/buildroot`, `--build-prefix /opt/mabinogi-runner`; any path with no username), never surgery on the binaries.
- It proves the packed tree runs: extract, `wineboot -i -u`, `cmd /c ver` → `Microsoft Windows 10.0.19045`, a 32-bit `syswow64\cmd.exe` → `wow64=AMD64`, the `Identity` marker intact.
- Measured on `wine-12.0rc1-h5` (2026-12-20, XComposite rebuild): 1809 staged files / 504 MB installed, 1844 files when extracted, `dist/wine-12.0rc1-h5.tar.xz` 128,815,200 B.
- The archive is published under the dedicated tag `runner-wine-12.0rc1-h5`, a pin that never moves. The installer probes `$MABI_RUNNER_URL`, then `…/releases/download/runner-<name>/<name>.tar.xz`, then `…/releases/latest/download/<name>.tar.xz`, and prints which answered.
- The `.sha512sum` sidecar next to the asset is fetched and verified at run time; no checksum is baked into the installer, so republishing cannot leave it lying. The current asset is `sha512 5ccced80…210a3fbee2` (see `dist/wine-12.0rc1-h5.tar.xz.sha512sum`).
- `build/wine12-h1.sh` rebuilds it from upstream Wine 12.0-rc1 with `build/wine-12.0rc1-identity.patch`, `-smbios.patch`, `-env.patch` and `-lfh.patch`, checking the source tarball against upstream's pinned `sha512sums`; it requires the mingw-w64 i686/x86_64 PE compilers and `xcomposite` (without XComposite, KWin/XWayland paints the Electron/D3D11 launcher windows black).
- Two builds of the same recipe are not byte-identical, so provenance is the `.mabi-build` record inside the archive (upstream tarball sha512, patch md5, flags, toolchain), plus `RUNNERMETA` and the build scripts under `BUILD/`. Wine is LGPL 2.1 and the patches ship in the archive.

## Why h5

- `wine-12.0rc1-h5` is upstream 12.0-rc1 with the identity, SMBIOS, environment and LFH heap-reuse patches and XComposite-enabled `winex11.so`, paired with DXVK v3.2-24 from GE-Proton11-17. `h4` (the build with the longest unbroken sessions before LFH and DXVK v3.2-24) remains installed as the control.
- The session-length census and the anti-cheat measurements are in `notes/ngs_status_report.md` and `notes/STATUS.md`. Nothing here claims the kick is solved.
- Which build runs one prefix resolves in this order: `$PREFIX/.mabi-runner`, then the saved `RUNNER=` line, then this default. `runner NAME` changes one prefix, never the box.

## Environment variables

| variable | default | meaning |
|---|---|---|
| `MABI_GAMEDIR` | the saved `GAMEDIR=` in `~/.config/mabinogi-launcher/config`, else `~/Games/mabinogi` | the game folder: prefix, logs, toggles, identity |
| `MABI_RUNNER` | `$PREFIX/.mabi-runner`, else the saved `RUNNER=`, else `~/Games/runners/wine-12.0rc1-h5` | the wine build, for one command; the prefix's own marker outranks the saved line |
| `MABI_GPU` | `$PREFIX/.mabi-gpu`, else the saved `GPUBUILD=`, else the wine build when it ships a DXVK, else `~/Games/runners/GE-Proton11-17-x86_64` | which build's GPU dlls get pinned; saved by `gpupin` |
| `MABI_RUNNERS` | `~/Games/runners` | the runners folder; both scripts and the build scripts read it |
| `MABI_RUNNER_URL` | unset | first URL the installer probes for the runner tarball |
| `MABI_PKG` | from `ID`/`ID_LIKE` in `os-release` | package family (`apt`, `dnf`, `pacman`, `rpm-ostree`) for the `fix` lines |
| `MABI_IDENTITY` | the `PROFILE=` line in `$GAMEDIR/identity.env`, else the shipped profile whose `MATCH_CPU` fits, else `aero15-2019` | which machine profile a prefix draws; for a one-off only |
| `MABI_IDENTITY_FORCE` | `0` | apply a profile even when its `MATCH_CPU` disagrees with this prefix's CPU |
| `MABI_ARGS` | the six switches named in the script header | replaces the whole launcher switch set |
| `MABI_DLLOVERRIDES` | unset | extra `WINEDLLOVERRIDES` entries; an empty value (`dll=`) disables a Wine builtin |
| `MABI_NO_PIN`, `MABI_NO_IDENTITY`, `MABI_NO_SCRUB` | `0` | skip the dll relink, the identity write, or the host-path scrub on `play` |
| `MABI_GPU_GUARD`, `MABI_NGS` | `1` | the GPU-fault watchdog, and whether `play` starts the NGS host (`ngs keep` for the keeper) |
| `MABI_LOWGPU_PX` | `1000000` | the pixel ceiling `options lowgpu` clamps to |
| `MABI_WINDOWS` | `win10` | Windows version surface drawn for a fresh prefix |
| `MABI_WT_TIMEOUT` | `600` | the bound on each winetricks verb and font fetch |
| `MABI_PORT` | a random port in 20000-31999 | the launcher window's loopback web server: first port to try, `+1…+3` after it; pin one only for a terminal |

An `export MABI_*=…` outranks the saved config for **every later command in that shell**, not just the one it was typed for; `play`, `status` and `probe` print what was inherited. `MABI_RUNNER=name ./core/start_mabi.sh status` is the form that cannot outlive its command.
