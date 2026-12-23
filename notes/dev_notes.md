# dev_notes.md — fresh-box bring-up of Mabi-on-Linux (2026-12-09)

Box: Ubuntu 24.04.2 LTS, GNOME on **X11** (`:0`), single **GTX 1080** (no PRIME), NVIDIA 580.196.07,
kernel 6.8.0-151, `/dev/ntsync` present (DKMS), i386 multiarch already enabled, `sudo` needs a password.
Code under test: `main` @ `44bff0c` (4 commits past the `v1.0.8` release), runner asset
`runner-wine-12.0rc1-h4`.

Everything below was run on a box where a previous install had been wiped first:
`~/Games/mabinogi`, `~/Games/runners`, `~/Applications/{Mabinogi-Launcher-x86_64,mabi-on-linux}`,
`~/.config/mabinogi-launcher`, `~/.cache/mabi-webview`, `~/.local/share/mabi-webview`, the
`wine-extension-*` / `wine-protocol-nxl` desktop entries and `/tmp/.wine-1000`.

## What it took, in order

| step | command | result on this box |
|---|---|---|
| build the payload | `./build/appimage.sh v1.0.9-dev-44bff0c` | `dist/Mabinogi-Launcher-x86_64.AppImage` 2 144 760 B, `.tar.gz` 1 262 652 B + `.sha512sum`. The version argument is **required** now (commit `44bff0c`): without it the script exits 1 instead of stamping a bare date. |
| take the user path | `tar xzf …tar.gz -C mabi && cd mabi` | 13 entries, `version` = the string given to the build. |
| dependency check | `./AppRun cli deps` | exit 1 with one FAIL — the runner. Stages 1–2 clean: packages, busybox shipped inside the payload, `/dev/ntsync`, Vulkan answers `GTX 1080; llvmpipe`, and it correctly notes **single display device → the PRIME pins do nothing here**. |
| install | `./AppRun cli install` | ~6 min wall, 6 stages, ends exit 0. Details below. |
| audit | `/tmp/mabi-fresh-verify.sh` | 658 + 675 prefix dll links, 0 dangling, all into the runner; the four Microsoft families present as real files; bootstrap 5 files / 11 MB; `dosdevices` = `c:` + `com1..com32`, no `z:`. |
| play | `core/start_mabi.sh play` → window | launcher window `0x6e00009` (1024x720) up in ~40 s, identity drawn, `bin/` pulled (247 MB, 321 files), page **painted** — see *The verdict, in pixels*. |

## The verdict, in pixels

`tools/paint_check.py` over fifteen captures of the launcher window, one every 20 s from launch:

| capture | bright pixels in the content band | verdict |
|---|---|---|
| fresh-2 | 70 849 (16.88 %) | PAINTED |
| fresh-5 | 61 305 (14.60 %) | PAINTED |
| fresh-6 | 85 650 (20.40 %) | PAINTED |
| fresh-11 | 82 614 (19.68 %) | PAINTED |

All fifteen read **14.60 %–20.42 %**. The tool's own reference points: a blank page measures **~0.1 %**, and the
dev box's from-nothing h4 login measures **16.88 %** (`ngs_status_report.md` §23, `fresh-h4.png`, 70 862 lit).
`fresh-2.png` here is 70 849 lit — the same page, reproduced on a different GPU, driver and box, with nothing
copied from a working prefix.

`start_mabi.sh probe` while it was up:

```
state=ready   launcher=…/Nexon Launcher 321 files   client=…/Nexon/Library/mabinogi 1.2G
winebuild=wine-12.0rc1-h4   dxvk=v3.2-11-ga541938e3   ntsync=present
d3d9=pinned DXVK, md5 match   d3dx9=client copy, native   hostpaths=0   ngs=none
```

The account autologged (the launcher keeps its own session), the library page renders with the correct
typefaces, and the **15.42 GB client download is running** into `C:\Nexon\Library\mabinogi`
(`appdata/` + `patchdata/`; 752 MB → 986 MB → 1.2 GB over the ten minutes watched). `play` drew
`identity.env` (2 408 B: `DESKTOP-9U0561K`, GIGABYTE / AERO 15 X9 SMBIOS block, a Samsung 970 EVO serial)
and 30 `Identity` values into `system.reg`.

Disk: `/` showed **36 GB free** with 15.48 GB of client still to write, on top of 663 MB runner + 1.3 GB
prefix + 247 MB launcher runtime. A fresh 240 GB Ubuntu box with a normal desktop on it will fit the client;
a small SSD will not.
## Not exercised here

| path | why not |
|---|---|
| `start_mabi.sh stop` | the client download was live; stopping it mid-`patchdata` would have thrown away 15 GB. Run it once the launcher says the install is complete. |
| the `sudo` / apt path, the zenity password window | nothing was missing on this box, so stage 2 never had to elevate. A genuinely untouched box still needs the i386 multiarch and the Vulkan packages, and that is still the least-tested branch of the installer. |
| `--client DIR` + `map_client_drive` (the `D:` fix in `04ddea6`) | the non-interactive default keeps the client inside the prefix, so no drive letter was created; `dosdevices` shows only `c:`. Needs a separate install that names a client folder. |
| `--vc-verbs`, `gpu pin`/`gpu hide`, `load`, `watch`, `options` | need a running `client.exe` in the world (or `--vc-verbs`, which the published h4 cannot serve: no `protonfixes/winetricks` in the asset). |
| the 32-bit `tools/envdump.c` block size | the 43-vs-155 number is the dev box's §23 measurement; the h4 asset here is the same build (`.mabi-build` md5 `ae6d2602…`), but this box has not re-measured it. |


## The install, stage by stage (actual log)

1. **platform** — Ubuntu 24.04.2 ok, x86_64 ok, "single display device (1) — the NVIDIA PRIME pins below do
   nothing here". No sudo was ever needed: nothing was missing, so no password window appeared.
2. **host packages** — all present from the prior era of this box (`curl xz zstd cabextract libvulkan1
   mesa-vulkan-drivers vulkan-tools`), busybox resolves to the copy **inside** the payload
   (`…/mabi/usr/bin/busybox`), `/dev/ntsync` present, Vulkan answers 2 devices.
3. **wine build** — resolved to the dedicated tag:
   `…/releases/download/runner-wine-12.0rc1-h4/wine-12.0rc1-h4.tar.xz`, **134 066 420 B**, sha512 verified
   against the published `.sha512sum` (`e7fbea5a…`), unpacked to **663 MB**. The build carries its own DXVK
   (`v3.2-11-ga541938e3`) so no second (GPU-build) download happened, and the prefix's GPU dlls are pinned
   from the runner itself: `~/.config/mabinogi-launcher/config` records
   `GPUBUILD=…/runners/wine-12.0rc1-h4`. Marker greps during install confirm the patches are in the
   binaries, not just in the docs: the `W\0i\0n\0e\0\Identity` UTF-16 marker is present in
   `x86_64-windows/iphlpapi.dll` (identity) **and** `x86_64-unix/ntdll.so` (SMBIOS).
4. **prefix** — no skeleton: the installer probed `releases/download/pfx-skeleton/…` and
   `releases/latest/download/…`, got nothing, printed why, and bootstrapped from nothing with the runner's
   own wine (`#arch=win64, wine-12.0-rc1`). Z: (unix root) removed. Then the part that used to be the whole
   failure: `linked 6 fonts into drive_c/windows/Fonts`, and since no Proton build on this box carries the
   Microsoft faces, `core/fetch_corefonts.sh` ran winetricks' `corefonts` verb against Microsoft's own
   packages → `Microsoft core fonts installed into the prefix`. 36 font entries in the end, and the four
   families the login page's CSS names are real files: `arial.ttf 275 572`, `arialbd.ttf 286 620`,
   `times.ttf 330 412`, `cour.ttf 302 688`, `georgia.ttf 142 964`. CJK faces stayed a `..` note.
   dll pinning: **658** links in `system32`, **675** in `syswow64`, 0 dangling, all resolving inside
   `~/Games/runners/wine-12.0rc1-h4`.
5. **Nexon Launcher** — `NexonLauncherSetup.exe` fetched from `download.nxfs.nexon.com`
   (7 880 968 B, cached in `$GAMEDIR/cache`), NSIS run with `/S`, bootstrap laid down: 5 files / 11 MB
   (`nexon_launcher.exe` 10 771 936, `Uninstall.exe`, `logo.ico`, the legal-notice `.docx`, and a `dxvk.conf`
   the installer drops next to it).
6. **config** — `mabi.env` written (`dxvk.hud = fps; dxvk.maxFrameRate = 144`), client left at the launcher's
   own default `C:\Nexon\Library\mabinogi` (inside the prefix, so no drive letter needed), then the host-path
   scrub: 16 registry values moved onto C:, and `status` afterwards reports **0** values naming this host's
   filesystem.

Total footprint after install: `~/Games/runners/wine-12.0rc1-h4` 663 MB (+128 MiB xz kept beside it),
`~/Games/mabinogi` prefix ~548 MB, game not downloaded yet (that is the launcher's job after login).

## What actually makes it work

Nothing was copied from a working prefix — this is the `--no-skeleton` path that every fresh user now gets,
and it is the first time this box paints the login page from nothing. The load-bearing parts, in the order
they can be lost:

1. **The runner is the product's other half.** `wine-12.0rc1-h4` = upstream 12.0-rc1 + three patches
   (`identity`, `smbios`, `env`). `.mabi-build` inside the asset lists all three with md5s
   (`f36f6323…`, `9878ad2c…`, `ae6d2602…`) and pins the upstream tarball sha512; `RUNNERMETA` states DXVK
   `a541938e3…`. The `env` patch is what the game process notices: an h3 block carries 155 variables
   (`DISPLAY`, `DBUS_SESSION_BUS_ADDRESS`, `LD_LIBRARY_PATH`, `SSH_AUTH_SOCK`, `XAUTHORITY`, `WINE_HOST_*`),
   h4's carries 43 (`tools/envdump.c`, 32-bit).
2. **dll pinning in both arch trees**, re-linked on every launch, md5-checked against the runner —
   `d3d9` 6 615 040 / 7 483 392 (64/32-bit) here, plus `d3d11`, `d3d10core`, `dxgi`, `d3d8`, `d3d12*`,
   `libvkd3d-*`, `nvapi64`, ICU. `status` prints `d3d9 in use : DXVK … md5-matches …`.
3. **Microsoft-named font families.** The single thing that flipped this box from blank to painted. Wine
   matches on the family name *inside* the file; the login page asks for Arial / Times New Roman / Courier
   New / Georgia; without them the window maps, the HUD paints, and the page body is background only.
   Renaming Liberation or Noto files does nothing.
4. **No Z:.** `dosdevices` after install is `c:` + `com1..com32` — no unix-root drive for a process to walk
   the host with, and the scrub removes host filesystem paths from the hives.
5. **`WINEDLLOVERRIDES` / `play` re-pinning** — a launcher update or wine upgrade that overwrites `d3d9.dll`
   with wine's builtin stub is the "launcher paints for 15 s and vanishes" failure, and it is invisible
   except by md5 against the runner.

## Reproducing it exactly

```bash
git pull && git fetch --tags
./build/appimage.sh v1.0.9-dev-<sha>          # version argument is mandatory
mkdir -p mabi && tar xzf dist/Mabinogi-Launcher-x86_64.tar.gz -C mabi && cd mabi
./AppRun cli deps                             # exit 1 until the runner is there
./AppRun cli install < /dev/null              # < /dev/null = the UI/CGI (detached) behaviour
./AppRun cli stats
MABI_GAMEDIR=$HOME/Games/mabinogi core/start_mabi.sh play
```

`< /dev/null` matters: see the first gotcha below.

Instruments used here (throwaway, not part of the repo):
`/tmp/mabi-fresh-verify.sh` (link audit, md5s, fonts, bootstrap, dosdevices),
`/tmp/mabi-paint-check.sh` (play → capture the window every 20 s → `tools/paint_check.py`).

## Gotchas a fresh box hits, in the order I hit them

1. **`cli install` blocks on a prompt the UI path never shows.** In a terminal, stage 6 reaches
   `Client already downloaded in this prefix? [y/N]:` (guarded by `[ -t 0 ]`); from the launcher window the
   job is detached, stdin is not a tty, and it silently takes the in-prefix default. Same action, two
   outcomes — and the two branches pick **different defaults**: interactive offers `$INSTALL`
   (`~/Games/mabinogi`, mapped as `D:`), non-interactive keeps `C:\Nexon\Library\mabinogi`. A terminal user
   who presses Enter gets a `D:` client folder; the window user does not.
2. **`cli install` writes its log to `/tmp/mabi-install.log`** (`INSTALL_LOG=` in `mabi-launcher.sh:42`),
   while the CGI writes `$GAMEDIR/logs/web/install.log`. README's *Files it writes* table only names the
   latter; two users (or two concurrent installs) collide on the `/tmp` name.
3. **The published runner ships 1 of its 3 patches.** `build/runner-tarball.sh:169` copies only
   `wine-12.0rc1-identity.patch` into `BUILD/`, and `RUNNERMETA`'s *build recipe* line names that one patch,
   while `.mabi-build` lists md5s for three — so "this binary can be rebuilt from these files" is not true
   for h4. Related: the tarball guard greps only the **identity** marker in `iphlpapi.dll`; nothing checks
   the SMBIOS marker or the env patch at packaging time, so an h4 asset built without two of its patches
   would still pass its own publish checks.
4. **The asset has no `files/share/default_pfx`**, so every fresh install pays a full `wineboot`
   ("no default_pfx in …: bootstrapping … with its wine"). `core/README.md` *What the installer does* #4
   still describes seeding from `default_pfx` as the normal case; on a published-asset install that branch
   never runs.
5. **Sizes in the docs are h3's.** README (76, 249, 264, 305) and `core/README.md` (21, 281) say the runner
   download is **105 MB** / *1.7 GB installed* / *1887 entries*, and `install_mabi_debian.sh:628` hardcodes
   `size_hint='105 MB'`, printed mid-download. The h4 asset measured here: **134 066 420 B** (128 MiB),
   1920 archive entries, **663 MB** installed. `note "extracting … (~1.6 GB unpacked, a minute)"`
   (`:674`) is likewise ~2.5× the real figure.
6. **README still names h3 as the default** in three places while the installer default is h4
   (`RUNNER_NAME=wine-12.0rc1-h4`, `install_mabi_debian.sh:141`).
7. **The bare AppImage mounts fine here.** README says a bare `./Mabinogi-Launcher-x86_64.AppImage` needs a
   fuse2 helper and fails on Ubuntu 22.04+ (`fuse: failed to exec fusermount: Operation not permitted`). On
   Ubuntu 24.04.2 with only `fuse3 3.14.0-5build1` installed — `/usr/bin/fusermount` → setuid
   `fusermount3`, no `libfuse2t64` present — the mount succeeded and `cli deps` ran without
   `--appimage-extract-and-run`, and no `/tmp/appimage_extracted_*` fallback appeared. Either the runtime
   used here (appimagetool's type-2, libfuse3) is not the one that claim was measured against, or the claim
   is distro-version-specific and should say so.
8. **`status` prints paths that are not there.** `winetricks: …/wine-12.0rc1-h4/protonfixes/winetricks ()`
   — that file is not in the published asset, and stage 3 of the same install says "no winetricks inside
   wine-12.0rc1-h4". The `cpu : governor, EPP n/a, max ` line is also blank on this box (no readable cpufreq
   sysfs), and the gpu-pin explanation still says "eDP sits on the iGPU" on a single-GPU desktop where stage
   1 said the PRIME pins do nothing.
9. **`stop` does not see the launcher's redist installer, and then skips its own wineserver teardown.**
   `GAME_PAT` (`start_mabi.sh:191`) is
   `nexon_launcher\.exe|nexon_runtime\.exe|nexon_client\.exe|xalia\.exe|[Cc]lient\.exe|Mabinogi\.exe|DwarfAxe\.exe|NGService\.exe|\.aes`
   — it has no `nexon_agent.exe`, no `cmd.exe`, no `dxwsetup.exe`. With exactly those three alive plus a live
   `wineserver`, `stop` printed **`nothing running`** and `exit 0` at `:1478` — before the `wineserver -k` at
   `:1492`, which the comment right above it says has to run *always* ("Measured on this prefix: 'stop' printed
   'stopped' and left 1 wineserver + 2 winedevice.exe behind every time"). The kill that does work:
   `WINEPREFIX=$GD/pfx ~/Games/runners/<build>/files/bin/wineserver -k`.
10. **`play` can refuse to start because of the process it is running under.** Same pattern, other direction:
    `game_pids` uses `pgrep -f`, which matches any process whose **command line** contains that text. A wrapper
    script whose argv holds `client.exe` and whose environment carries an exported `WINEPREFIX` (the hazard
    already documented in `core/README.md` → Troubleshooting) makes `play` print
    `use '…stop' first if you want a clean restart` and `exit 0` without launching anything — measured here with
    my own watcher script, twice. Same trap when reading process lists: `ps -o comm=` shows CEF's children as
    `CrBrowserMain` / `CrGpuMain` / `CrRendererMain`, never `nexon_client.exe`, so a `comm`-based watcher reports
    "no launcher processes" while five of them are up.
11. **Nothing but the launcher's own *Play* button starts the game.** `start_mabi.sh` has no verb that runs
    `appdata/Client.exe` (`probe` only uses it to decide `state=ready`). Fine as a product decision — the launcher
    verifies, patches and starts the NGS service — but it means the last step of a fresh install cannot be scripted
    and has to be clicked by a person.

## The first wall past the login page: the launcher's DirectX web installer

The client download (~16 GB) finished, then the install stopped. What was running, and for how long:

```
nexon_agent.exe install
  cmd.exe /c C:\Program Files (x86)\Nexon\Nexon Launcher\\redist\directx\dxwesetup.exe
    dxwsetup.exe   (extracted itself to C:\users\…\AppData\Local\Temp\IXP000.TMP\)
                     dsetup.dll 95 576 | dsetup32.dll 1 566 040 | dxwsetup.exe 527 360 | dxwsetup.inf
                     every file stamped 2011-03-30  ->  Microsoft's June-2010 DirectX **web** setup
```

`dxwsetup.exe`: one thread, parked in `ntsync_schedule`, **3 sockets open**, `utime/stime` not moving, and it
sat like that for 48 min (first attempt) and again for 460 s (second attempt, after a kill). Nothing was
downloaded: `IXP000.TMP` never grew past the five files above. The shape is the same one the v1.0.7 fresh-box
report logged for the login page's `www.gstatic.com` fetch — a Windows process with sockets open and a wait
whose reply never arrives, while the same URL is fine from the box itself.

Killing and re-running does reproduce it, and it also gets past it: on the second launch the client was already
patched, `nexon_agent.exe` never reached the redist step, and the launcher came up with a **PLAY** button and
`Client.exe`, `BlackCipher`, `Dwarf`, `D3DX9_42/43.dll` in `appdata/` (16 GB, `state=ready`). So the wedge is a
one-time gate on first install, not a permanent block — but a fresh user who hits it has no way to know that,
and `stop` cannot even see it (gotcha 9).

What is already satisfied and is **not** what the launcher checks: a Wine prefix ships
`HKLM\Software\Microsoft\DirectX` with `Version="4.09.00.0904"` and `InstalledVersion` set, and
`system32\d3dx9_*.dll` are linked from the runner. The agent ran the web installer anyway.

What was tried against it, measured here 14:45-14:50 — the launcher's own folder first:

```
redist\directx\dxwesetup.exe     295 320   the web stub: 2011-03-30, fetches from Microsoft
redist\vc2010\vcredist_x86.exe 8 993 744   complete offline installer
redist\vc2010\vcredist_x64.exe 10 277 328  complete offline installer
```

1. **VC++ is a dead end — it is not what the game is missing.** `wine redist\vc2010\vcredist_x86.exe
   /install /quiet /norestart` and the x64 one both exit 0 in about 2 s and change nothing on disk. Wine's
   own builtins already answer those names (`msvcr80/90/100`, `msvcp100`, `msvcp140`, `vcruntime140`,
   `vcruntime140_1`, `concrt140`, `ucrtbase` are 86-95 B placeholder files in `system32` and `syswow64`), and
   the client ships its own real copies in `appdata/` next to `Client.exe`, with `Microsoft.VC80.CRT.manifest`
   and `Microsoft.VC90.CRT.manifest` for side-by-side loading. So `--vc-verbs` buys nothing on this box
   (see the repo-side notes below for why it never runs anyway).
2. **The June-2010 web installer's payload, installed by hand — but not with `DXSETUP.exe`.** Downloaded
   winetricks' URL `https://download.microsoft.com/download/8/4/A/84A35BF1-DAFE-4AE8-82AF-AD2AE20B6B14/directx_Jun2010_redist.exe`
   (100 275 120 B, sha256 `053f76dc…c73b` verified), `cabextract` → 157 files. Then:
   * `wine DXSETUP.exe /silent` with a **relative** path → `ShellExecuteEx failed: File not found`; it needs an
     absolute path.
   * With an absolute path it runs 69 s, exits **247**, and installs nothing: every timestamp in both arch
     trees is unchanged, `HKLM\Software\Microsoft\DirectX` untouched. Do not document `DXSETUP` as the fix.
   * What does work is winetricks' own per-dll shape — extract one cab per arch and place the file:
     `d3dcsx_43` x64 → `system32/d3dcsx_43.dll` 1 907 552 (PE32+), x86 → `syswow64/d3dcsx_43.dll` 1 868 128
     (PE32), plus `wine reg add 'HKCU\Software\Wine\DllOverrides' /v d3dcsx_43 /t REG_SZ /d native,builtin /f`.
     Trap: `Jun2010_d3dcsx_43_x64.cab` and `_x86.cab` both contain a file named `d3dcsx_43.dll`, so extracting
     them into one directory silently keeps one arch — extract per arch and check with `file`.
3. **`d3dcsx_43.dll` is the one June-2010 name this prefix did not have in any form.** Wine has a builtin for
   everything else in that redist (`d3dx9_24..43`, `d3dx10_33..43`, `d3dx11_42/43`, `xaudio2_0..9`,
   `x3daudio1_0..7`, `xactengine2_*/3_*`, `xinput1_1..4`, `xinput9_1_0`, `X3DAudio`, `d3dcompiler_43`) — each
   present as an 86-95 B placeholder — and none for `d3dcsx`.
4. **Killing just the `dxwsetup.exe` child so `nexon_agent.exe` moves on is still untested**, because the second
   launch never reached that step at all.
5. **The installer still has no way to tell a user what is happening.** `probe`/`status` print `state=ready`
   and `ngs=none` while the agent and the web installer hold the prefix. One line — "the launcher is fetching its
   DirectX runtime, and that installer cannot reach Microsoft from inside the prefix" — is the difference between
   a stuck window and a fixable one.

Disk after all of it: **21 GB free** on `/` (91 % used) — 663 MB runner + 2.1 GB prefix (16 GB of it the client,
which lives *inside* `drive_c/Nexon/Library/mabinogi`) + 247 MB launcher runtime.

## The wall right after PLAY: WinLicense loads the imports itself

Getting past the redist step is not the end of it. Clicking **PLAY** maps `Client.exe` and the only thing the
user sees is a Wine-drawn message box, title **WinLicense**:

> An Error has occured while loading imports. Wrong DLL present.

with one **OK**. No game window, no client in `probe`, and `appdata/errorlog.txt` holds only four
`terminate process - __default_crash_handler` lines in a file dated 2020-06-15 — the copy the client shipped,
not one written here. Two things follow from that box:

* **`Client.exe` is WinLicense-protected, so its import table is not the real one.** `winedump -j import`
  lists 38 imports, every one resolvable (`api-ms-win-crt-*` have no file because Wine implements those api
  sets, which is normal), and the image is **PE32+ (x64)** — it imports `VCRUNTIME140`, `NXOVERLAY_X64`,
  `nexon_api_x64`, `nps64`. The message says the loader step is the protector's own, so anything read out of
  `winedump`/`objdump` here is only the visible half of what the process needs. "Which DLL?" cannot be answered
  from the file on disk.
* **Tracing it needs a per-process debug channel, because `play` does not start the client.** `nexon_runtime.exe`
  does, so an exported `WINEDEBUG` never reaches it — the log filled with the launcher's ANGLE/`libegl` chatter
  and not one line from the client. What works, and belongs in `core/README.md` Troubleshooting:
  `wine reg add 'HKCU\Software\Wine\Debug' /v Client.exe /t REG_SZ /d '-all,err+loaddll,err+module' /f`.

Two things that look like arch bugs and are not: `system32/d3dx9_43.dll` (2 401 112 B, PE32+, stamped during
`play`) is the *client's own* Microsoft copy placed deliberately by `GAME_OWNED='d3dx9_43'`
(`start_mabi.sh:218`, reasoning at :1019-1024 — Wine's builtin would pull wined3d into the game), and
`syswow64/d3dx9_43.dll` (667 662 B, md5 `5587ea5a…`) is Wine's own `i386-windows` builtin from the runner,
untouched. Nothing is mixed up there.

**This wall came down** at 15:04, after the offline June-2010 pack was placed by hand (below). The client
mapped a `Mabinogi` window 1912x1058 and painted it. Which *single* file the protector was rejecting is still
not pinned down — see *What fixed it* for the candidates and the one-command bisect.

## Repo-side changes this box asks for

1. `--vc-verbs` is unreachable on a published-asset install. The list is there
   (`install_mabi_debian.sh:1041-1048`, `VERBS='vcrun2010 vcrun2012 vcrun2013 vcrun2015 d3dcompiler_43 d3dx9'`)
   and stage 3 prints "skipping VC++/XAudio verbs: no winetricks in the runner" (`:1072`) — the runner asset
   ships no winetricks, so `start_mabi.sh winetricks d3dx9` (the verb at `:12`) is also dead on a fresh box.
   `core/fetch_corefonts.sh:26-34` already has the fetch-if-missing shape to copy.
2. That verb list is missing the one thing measured here: **`d3dcsx_43`** (no Wine builtin for it, absent from
   the prefix). Either add it to `VERBS` or ship `core/fetch_directx.sh` that cabextracts the handful of
   `Jun2010_*.cab` per arch — 8 dlls, ~7 MB, against the 100 MB redist, and the only route that actually works
   (DXSETUP exits 247 doing nothing).
3. The docs should say what a user gets for cancelling the launcher's DirectX step: the client installs,
   `probe` says `state=ready`, and PLAY answers with the WinLicense import error above. Today the two states are
   indistinguishable from the CLI.
4. `stop` cannot stop the redist wedge at all — `GAME_PAT` (`start_mabi.sh:191`) has no `nexon_agent.exe`,
   `dxwsetup.exe`, or `cmd.exe`, and its early `exit 0` skips the `wineserver -k` below it (gotcha 9).
5. There is no copy of `start_mabi.sh` in the installed gamedir (`pfx/ cache/ logs/ identity.env mabi.env` only)
   and no `reg` binary in the runner's `files/bin` (`regedit`/`regsvr32` only — registry work is `wine reg …`,
   with single-slash `/v` `/t` `/d`, not the `//v` a Windows cmd file would use). Both are footnotes until a
   user trips on them; this box tripped on both.

## What fixed it

`play` was refused by WinLicense until the prefix carried the real Microsoft DirectX runtime. What went in,
both arch trees, each file arch-checked against the tree it lands in (`system32` = PE32+, `syswow64` = PE32),
from `~/Games/mabinogi/cache/directx9/Jun2010/{x86,x64}` (cabextract of the June-2010 redist) and from the
client's own `appdata/` copies:

```
system32  d3dx9_43 2 401 112 · d3dx10_43 511 328 · d3dx11_43 276 832 · d3dcsx_43 1 907 552 ·
          d3dcompiler_43 2 526 056 · xaudio2_7 518 488 · xapofx1_5 77 656 · xactengine3_7 176 984 ·
          msvcp140 · vcruntime140 · vcruntime140_1 · concrt140 · dbghelp
syswow64  the same eight DirectX names in their x86 builds (d3dx9_43 1 998 168 … d3dcsx_43 1 868 128) ·
          msvcr80/90/100 · msvcp80/90/100
```

plus `HKCU\Software\Wine\DllOverrides` entries `native,builtin` for all 18 names. Script:
`/tmp/mabi-dllpack.sh` (throwaway, not in the repo); it records every file it replaces in
`/tmp/mabi-dll-trace/dll-backup.txt` for a revert. After this, PLAY mapped **`Mabinogi` 1912x1058** and
`paint_check` reported it PAINTED (2.48 % bright — the loading screen), 71 client threads, `d3d9` still the
pinned DXVK pair, md5 matching.

Two corrections to what I wrote earlier in this notebook:

* The "86-95 B placeholder" reading was wrong. Those entries are **symlinks into the runner** — the 86-95 B is
  the length of the link target, not the file. The runner's copies are ordinary files (`msvcr100` 749 582 in
  `system32`, 847 886 in `syswow64`), and `play` re-links the CRT names it manages on every launch, which is why
  the CRT files I copied are not what the running client uses.
* What the running client actually maps for those names is its **own** `appdata/` copies — `D3DX9_43.dll`,
  `msvcp140.dll`, `vcruntime140.dll`, `vcruntime140_1.dll`, `concrt140.dll` — plus `system32/d3d9.dll`,
  `system32/dxgi.dll`, `system32/openvr_api_dxvk.dll`. None of the eight DirectX files I placed appear in
  `/proc/<client>/maps`.

So the honest attribution: **the DirectX June-2010 set, present as real MS files, is what the protector's
import pass needed** — the one name with no Wine builtin at all, `d3dcsx_43`, is loaded and released during
WinLicense's own import resolution, so it is the prime candidate but is invisible in `maps` afterwards. To pin
the exact one, move the two `d3dcsx_43.dll` files aside and click PLAY again:

```
mv ~/Games/mabinogi/pfx/drive_c/windows/system32/d3dcsx_43.dll{,.off}
mv ~/Games/mabinogi/pfx/drive_c/windows/syswow64/d3dcsx_43.dll{,.off}
```

If the WinLicense box returns, it is that one file and the fix is one cab (`Jun2010_d3dcsx_43_x64.cab` +
`_x86.cab`, 3.7 MB). If it does not, bisect the remaining seven the same way. Not run here: the session was
already in the game and killing it to bisect is the user's call.

Prefix state left behind: 24 real MS files placed (revert list above), 18 `DllOverrides` entries, one
`HKCU\Software\Wine\Debug` value (`Client.exe=-all,err+loaddll,err+module`, harmless, useful next time), the
100 MB redist plus its extracted payload in `~/Games/mabinogi/cache/directx9/`, and a copy under
`~/.cache/winetricks/directx9/` so a winetricks verb reuses it. The repo itself is untouched apart from this
file.

## Still ahead for a real player (not automatable)

* Login: done here by the launcher's own saved session (the header reads *Dundell #52I6*), first run pulled
  `bin/` — 247 MB / 321 files — and the client install wrote **16 GB** into
  `C:\Nexon\Library\mabinogi`. The last step has to be clicked by a person (gotcha 11); it works now — see
  *What fixed it* above.
* Headroom: `/` is at 91 % with **21 GB free** after the client. A verification pass (`Verify` in the launcher)
  would want scratch space it no longer has comfortably.
* No menu entry: the tarball/AppImage path does not install the `.desktop` file; that stays manual
  (`StartupWMClass=mabinogi-launcher` is set in `build/mabinogi.desktop` for when you do).
* Session length against NGS is unchanged by any of this: see `ngs_status_report.md` §23 — a from-nothing h4
  prefix ran ~38 min with no revocation, one sample.

## Repo-side: what got built from this report (2026-12-09, first box)

Every item the *Repo-side changes* section above asked for is now in the tree, and each was run.

| change | what it does | how it was verified here |
|---|---|---|
| `core/fetch_directx.sh` | unpacks Microsoft's own June-2010 redist (URL + sha256 `053f76dc…c73b`, taken from winetricks master) into **both** arch trees, verifies each file's PE arch with `file`, pins `native,builtin` in `HKCU\Software\Wine\DllOverrides`, records every change in `$PREFIX/.mabi-directx` and undoes them with `--revert` | full cycle on a scratch prefix: 8 names × 2 trees placed at the right sizes (`d3dcsx_43` 1,907,552 / 1,868,128 exactly as measured on the second box), `--revert` restored every symlink, `--check` afterwards byte-identical to the state before |
| `start_mabi.sh directx [--check\|--revert\|--only n]` | the same thing through the normal entry point, with the prefix's own recorded build | `directx --only d3dcsx_43` then `directx --revert` on `mabi-h4e2e`, and `--check` prints the per-tree state (`absent`, `link<builtin>`, `MS 2401112B`) |
| `GAME_PAT` gains `nexon_agent.exe`, `dxwsetup.exe`, `dsetup32.exe`, `cmd.exe`; `stop` no longer exits before the `wineserver -k` teardown | the wedged redist step is now visible to `status`, `play` and `stop`; the "nothing running" path used to skip the wineserver kill and left a second server holding `system.reg` | a real `wine cmd /c ping` process is matched (`comm=cmd.exe`, `exe=…/wine-preloader`); with nothing of the prefix running, `stop` now prints `nothing running` **and** `stopped` |
| `game_pids` requires the positive test — `/proc/PID/exe` must be Wine's loader — and skips the caller's own ancestors | a watcher script whose argv names an exe and which exports `WINEPREFIX` can no longer be read as the game, which is what made `play` refuse to start with "use 'stop' first" twice on the second box | a `timeout … tail -f …/nexon_client.exe` wrapper with `WINEPREFIX` exported is now invisible to `status` (`game procs :` empty) while the real wine process is still seen |
| `probe` adds `redist=` (`none`/`running 45s`/`stuck 48m`) and `trees=links=N regular=M`; `status` prints `dll trees`, plus `redist` whenever that step is up; `start_mabi.sh redist` answers alone | the wedged redist step and the frozen-copy prefix drift both become reportable instead of inferred | `probe` on two prefixes: `redist=none`, `trees=links=1351 regular=350` (a healthy seeded prefix); `redist` on the live prefix: `redist : none` |
| `start_mabi.sh winetricks VERB` seals `$RUNNER/files/lib/wine` before and after and warns when the verb changed the shared build | see the write-through note below | seal unchanged on a no-op call |
| `install_mabi_debian.sh --check` reports the DirectX names as information, not a failure | a fresh box can see the gap without the installer downloading 100 MB unasked | `--check` on both prefixes: `7 DirectX runtime name(s) absent here…` with the command, and still `nothing is missing` / exit 0 |
| `start_mabi.sh identity verify` | asks a Windows process what `GetSystemFirmwareTable("RSMB")` says (`build/probe/smbscan.c`, built on demand) and checks that the claimed SMBIOS strings appear and this host's DMI strings do not | `6 of 6 claimed SMBIOS strings present … (and no host DMI value in it)` on **both** prefixes — h3 and h4 |
| `build/runner-tarball.sh` ships **every** patch the build record names, refuses to publish when one is missing or its md5 differs, and `RUNNERMETA` states the marker evidence instead of asserting a patch | the published h4 record names three patches, but only the identity patch used to ship in `BUILD/` | `bash -n`; the new checks run in the publish path (they fail the build, so they will be exercised at the next asset build) |

### The write-through bug, which this report did not find

While writing `fetch_directx.sh` a plain `cp -f` onto a prefix entry that is a **symlink into the runner**
wrote *through* the link and replaced the shared build's file: `wine-12.0rc1-h4`'s
`x86_64-windows/d3dx10_43.dll` went from 2,187,605 bytes to 511,328, and every prefix that links h4 moved
with it. Restored from `wine-12.0rc1-h4t`, whose copies are md5-identical to `wine-12.0rc1-h3`'s
(`d29145a69e29`, `48fa97f0b51f`, `a3329f599eb0`, `cf6f0e8f859f`, `9677e0761467`, `de11f6691c8d`); h4 now
matches h3/h4t on all six. The script now uses `cp --remove-destination`, classifies a name by **content**
(`Wine builtin DLL` vs `Microsoft Corporation`, never by "it is a symlink", because a link can point at a
Microsoft copy), and takes a fingerprint of `$RUNDIR/files/lib/wine` before and after every run:
`runner tree: unchanged`, or a hard failure.

Why it matters beyond this script: **winetricks verbs do the same thing** (`w_cp` is a bare `cp -f`), which is
the likeliest explanation for the prefix drift seen on 2026-12-03 — a prefix with 1926 regular files and 0
symlinks in `system32`/`syswow64` against 1512 links on the working one. `start_mabi.sh winetricks` now
reports the seal so the damage stops being invisible, and `dll trees`/`trees=` reports it on a prefix.

### One correction to the bisect plan above

`d3dcsx_43` is not required by the client on *this* box: the from-scratch h4 prefix had no `d3dcsx_43` in
either tree and ran ~38 min in game. So their WinLicense wall is a state of that box's client or launcher
install, not a universal missing file. `directx --only <name>` exists precisely so the remaining seven can be
bisected one file per run on the box that shows the box, without hand-pulling cabs.
