# Status — 2026-12-06 → 12-13

Working notes for the AppImage / GUI work — handoff detail lives here, user docs in `README.md`
and `core/README.md`.
Release state while writing: the newest tag on GitHub is **v1.0.23**; this checkout carries the commits through
**v1.0.30** and the release is cut by hand. The paragraph below is that round's summary and is kept as written.
Released: **v1.0.18** — the small-card preset box 3 asked for (`options lowgpu` / `options native`, the install
that queues it on a ≤ 2 GiB card, `display --low`, the `gpuguard` log watcher, render-size and window-mode
dropdowns, dark dropdown popups), on top of v1.0.17 (the frame cap follows the panel, `options K=V`, the
game-option report pane), v1.0.16 (a GPU fault now reports as one: `gpu faults :` in `status`, `xid`/`dev_lost`
in the census, a block in every `ngs_snapshot`, `session.log` rotated instead of wiped), a fresh prefix draws the
identity profile
that fits its CPU, and `identity verify` runs anywhere because the probes ship in the AppImage (v1.0.15: cancel the
launcher's DirectX/VC++ offer; v1.0.14: `identity list|use|new`, the Settings dropdown, the CPU guard). Headline
numbers: **~13 h in game with no kick** on the second machine (user-reported, from-nothing prefix, h4 runner) and
the longest **measured** run now **5h04m06s** — the third box (GTX 860M) after `options cheap`, 836 census rows,
zero socket teardowns, zero kernel faults. `notes_to_devs.md` is that box's shareable write-up, answered item by
item at its end, and so is its 2026-12-12 follow-up `new_notes_to_dev.md`. Release:
https://github.com/ETomberg391/Mabi-on-Linux/releases/tag/v1.0.18 (AppImage, `tar.gz`, both `.sha512sum`); the local
backup of every release plus a repo clone sits at `~/Documents/Mabi_hold`, current through v1.0.18.
That same box has since played two full sessions with the §8 small-card preset from `new_notes_to_dev.md`
(1024x768-class pixel count, effects off, HUD left on): 0 `VK_ERROR_DEVICE_LOST` in the last two session logs,
898/2048 MiB used, 17 % GPU utilisation, and no NGS action. Its five earlier `Xid 13` faults all predate the
change.

## 2026-12-10 — blank login page on a from-nothing prefix: the Windows font *table*

Every arm below is the same prefix (a copy of the `default_pfx`+wineboot+scrub skeleton), the same h3 runner, the
same launcher download, the same `--disable-gpu` marker, measured by `tools/paint_check.py` (fraction of the client
area that is not the background colour). The baseline is the persistent 0 %: the window maps **unnamed** at
1432x776, `localdb` is its last log line, and nothing in it ever changes.

| arm | result |
|---|---|
| baseline, as the installer builds it | **0.00 %**, unnamed window |
| + `HKLM\Software\Microsoft\Windows NT` (whole subtree, 700 KB) | **16.84 %** — 6/6 samples |
| + `HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts` alone (the font table, 60 KB text) | **16.84 %** — 6/6 samples |
| + `...\CurrentVersion\FontLink` alone (83 KB) | no window at all |
| + the four font hives from the 12-09 probe (`FontCache`, `FontProviders`, `FontLink`, `Fonts`) | 0.00 % — that `Fonts` export was 1105 B, i.e. `reg export` wrote an almost-empty file, so the arm never tested the table |
| + `HKLM\Software\Classes`, `HKLM\Software\Wine`, `HKLM\Software\Wine\Identity`, `HKCU\Software\Wine` | 0.00 % |
| + 254 Microsoft DirectX dlls (`m3dsetup`/`dsetup32`) pinned native in both arch trees | 0.00 % — that package is not this box's DirectX, and it is not the gate either |
| + `dosdevices/z:` restored in the blank baseline (`.mabi-zdrive` so `play` leaves it alone, confirmed present after the run) | **0.00 %** -- the mirror paths are not made usable by giving the prefix its unix device back |

The font *files* were only half of it, and the entry count is not the variable either: both prefixes carry ~690
table entries. The gate is the **path form** those entries use.

| prefix | `HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts` | paint |
|---|---|---|
| `mabi-v112`, the from-nothing baseline | **682** entries point at `\??\unix\usr\share\fonts\...`, 0 at `C:\windows\Fonts` | **0.00 %** |
| `mabi-e3`, built by `install_mabi_debian.sh` with the fixup imported | **0** host paths, **683** entries at `C:\windows\Fonts\*.ttf` | **16.84 %**, 6/6 samples |

What the entries point at is what matters. A fresh prefix inherits Wine's mirror of the **host's** fonts: 682
values naming `\??\unix\usr\share\fonts\...`. None of those families resolve for the launcher's page -- giving the
prefix its `unix` (Z:) device back does not help, measured above -- while 683 entries naming `C:\windows\Fonts\*.ttf`
paint. So the requirement is a font table whose entries name files inside the prefix's own Windows font directory.
`[INFERENCE]` only at the level of *why* Chromium then draws nothing rather than drawing the page without text: the
counts, the two paint numbers and the Z: control are measured.

What ships:

- `core/registry/software_microsoft_windows_nt_currentversion_fonts.reg` (60147 B, no Nexon content: name to
  `C:\Windows\Fonts\*.ttf` mappings). Regenerate with
  `core/golden_prefix.sh export-registry <working-gamedir> 'HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts'`.
- `core/install_mabi_debian.sh` imports every `core/registry/*.reg` into any prefix it builds from nothing, before
  the host-path scrub, and prints `ok registry fixups imported: 1 (...)`.
- `core/start_mabi.sh registry` re-applies them to an existing prefix (it also prints the entry count afterwards), so
  an installed blank prefix is repaired rather than reinstalled.
- `--skeleton` (677 MB prefix image) stays as the fast path, but it is no longer what makes the page paint.

Verified end to end 2026-12-10 11:05: `install_mabi_debian.sh --runner wine-12.0rc1-h3 --client ... --no-run` into an
empty folder (`~/Games/mabi-e3`) printed `ok registry fixups imported: 1 (...)`, and the launcher then painted at
**16.84 %** for 15 consecutive samples. `--check` now says `ok font table registered against C:\windows\Fonts (0
host-path entries)` on a good prefix and a `fix core/start_mabi.sh registry` line on a broken one (measured on the
main prefix), and the install path re-imports the table into any prefix whose values still name host paths, so an
already-installed prefix heals on the next installer run.

Precise about which arm is which: `mabi-e3` unpacked the **local** `dist/pfx-skeleton.tar.zst` (it is on disk here,
so step 4 used it; its log says "clearing what the skeleton left"). The from-nothing proof is the arm table above
(`mabi-v112`/`v118`/`v119`) and, decisively, a second machine -- below.

**Confirmed on a second machine 2026-12-10 (i5-7500 + GTX 1080, repo assets only, no skeleton anywhere on it).**
Its report: `runner-wine-12.0rc1-h4` fetched from the pinned `runner-*` tag, sha512 verified, 134 MB -> 663 MB; no
`default_pfx` inside the tarball, so the prefix is plain wineboot; identity + SMBIOS + environment patches present
in the hives; font table imported; core fonts fetched from Microsoft; 582 font entries; d3d pinned in both arch
trees; DXVK v3.2-11; 0 host-path values left in the hives; launcher bootstrap 4 files, first run pulled `bin/`
(321 files / 259 MB). Result: 1824x720 window, **16.70 % bright in the content band -- painted**. dGPU idle at
2496 MiB on the GTX 1080, DXVK md5-matching the published copies in both bitnesses, no wined3d.

**The one real bug that run exposed, fixed here.** The installer still carried the pre-font-table skeleton gate:
`bad no prefix skeleton ... a from-nothing prefix starts the launcher but its login page never paints`, and
`bad this prefix is not expected to paint its login page; re-run with --skeleton`. Both fired on every fresh
install, both are false now, and `--check` exited **1** ("1 problem(s) found") on a prefix that paints -- which is
exactly what the launcher window's health check reads, so a working install reported itself broken. Both claims and
the `fetch_skeleton` download path are gone (a skeleton is never published anyway). Measured after the change:
`--check` exits 0 with `ok font table registered against C:\windows\Fonts (0 host-path entries)`, and
`mabi-launcher.sh cli deps` exits 0 with "nothing is missing".

**Pin reference, the comparison the second box asked for.** Nothing in `core/` writes
`HKCU\Software\Wine\DllOverrides`; the values a prefix ends up with are what ran on it.

| prefix | route | `DllOverrides` |
|---|---|---|
| main `pfx` (plays; longest clean session 4h49m) | old installer: winetricks `vcrun2010/2012/2013/2015`, `d3dcompiler_43`, `d3dx9` | **34**: 7 `api-ms-win-crt-*`, `atl100/110/120/140`, `concrt140`, `msvcp100/110/120/140` + `_1`/`_2`/`_atomic_wait`/`_codecvt_ids`, `msvcr100/110/120`, `ucrtbase`, `vccorlib140`, `vcomp100-140`, `vcruntime140` + `_1` -- all `native,builtin`; plus `atiadlxx` and `nvcuda` **disabled** |
| `mabi-e3` | skeleton unpacked, no winetricks | 34 (same set, inherited with the skeleton) |
| `mabi-h4e2e` | from nothing, published h4, `--vc-verbs` | 42 |
| second box | from nothing, published h4, no winetricks | **8**: `d3dcompiler_43 d3dcsx_43 d3dx10_43 d3dx11_43 d3dx9_43 d3dxoml_1 xapo1_5 xaudio1_7` = `native,builtin` -- the DirectX set, written by Nexon's own redist step during first run |

So the 8 on the fresh box is not a missing step in our installer: it runs no winetricks verbs by default and writes
no overrides at all. What the scripts guarantee is file placement, not registry pins -- `RUNTIME_DLLS`
(`ucrtbase msvcp140 msvcp140_1 msvcp140_2 msvcp140_codecvt_ids vcruntime140 vcruntime140_1 vccorlib140 concrt140
msvcr80 msvcr90 msvcr100 msvcr110 msvcr120 msvcr120_app`) is copied into **both** `system32` and `syswow64` on
every play, and `GAME_OWNED='d3dx9_43'` puts the client's own copy where Wine would otherwise supply its builtin.
Whether the extra VC/CRT *pins* matter to NGS is untested; the axis to pull is `install_mabi_debian.sh --vc-verbs`,
and `atiadlxx`/`nvcuda` being `disabled` on this box is historical, not shipped.

## Where things stand

| Area | State |
|---|---|
| `core/install_mabi_debian.sh` (0 → launcher bootstrap) | works; `--check` exits 0 with no findings on a machine that has no prefix skeleton (it used to fail two false skeleton gates there — see above) |
| `core/start_mabi.sh` (play / stop / status / hud / cap / runner / gpupin / watch / probe) | works against a live prefix |
| `mabi-launcher.sh` + `ui/` (own window, health check, install job, settings, log, folder setting) | verified in a real browser at `http://127.0.0.1:41788/` |
| AppImage `dist/Mabinogi-Launcher-x86_64.AppImage` | **published: v1.0.11** (tag `v1.0.11`, `releases/latest`) — 2,169,336 B AppImage, 1,296,605 B `.tar.gz` + `.sha512sum`, built by `./build/appimage.sh v1.0.11` (the version argument is mandatory). v1.0.10 carried `core/registry/*.reg` (the registry font table that makes the login page paint on a prefix built from nothing) and the `registry` repair command; v1.0.11 removes the skeleton gates that made a *working* fresh install report itself broken (`--check` and `cli deps` exited 1 on the second machine), and drops the never-published skeleton download. Runners live on their own tags: `runner-wine-12.0rc1-h4` / `-h3` / `-h1` |
| Nexon launcher login window | **solved, on a prefix built from nothing.** Three causes, all script state: (1) 2026-12-04 — Wine's builtin i386 `d3d9.dll`/`dxgi.dll` in `SysWOW64`; both scripts had pinned only `system32`, `play` now re-pins both arch trees. (2) 2026-12-09 — the page asks for Arial / Times New Roman / Courier New / **Georgia by family name**, and Wine matches the family name stored inside the font file, so a prefix without those *files* paints the frame, footer and FPS HUD and no page; the installer fills `drive_c/windows/Fonts` from any Proton build on the box, else from Microsoft's own packages through `core/fetch_corefonts.sh`. (3) 2026-12-10 — the same names also have to be **registered** in `HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts`, and registered against the prefix's own `C:\windows\Fonts\*.ttf`: a fresh prefix carries Wine's mirror of the host's fonts (682 values naming `\??\unix\...`), which draws 0.00 %; the shipped table (683 values, `core/registry/*.reg`) draws 16.84 %, and restoring `dosdevices/z:` changes nothing. `install_mabi_debian.sh` imports it, `--check` reports it, `start_mabi.sh registry` repairs an existing prefix |
| 16 GB game client in the default folder | downloaded: `pfx/drive_c/Nexon/Library/mabinogi` (16 GB), launcher up and rendering on `GE-Proton11-16` |
| 3D world once inside the game | **textured on `wine-12.0rc1` as well, 2026-12-06 01:09** — the untextured world is Wine's *builtin* `d3dx9_43` pulling `wined3d` into the client beside DXVK. The fix is **script state now** (`GAME_OWNED` + `link_game_dlls`, landed ~09:00): `status` reports `d3dx9_43 : 2401112 bytes, the client's own Windows copy, pinned native` and every route gets it |
| wine build in use, today | the **main** prefix records `wine-12.0rc1-h3` (`~/Games/runners`); the from-scratch e2e prefix records `wine-12.0rc1-h4` (`~/Games/ship-runners`: identity + SMBIOS + the Unix environment hidden — 43 environment variables against h3's 155). An existing prefix keeps its recorded build; only a fresh install follows the new default. `identity verify` proves the firmware-table half behaviourally: **6 of 6** claimed SMBIOS strings in `GetSystemFirmwareTable("RSMB")`, no host DMI value, on both builds |
| the launcher's runtime-redist step | reportable now: `probe` prints `redist=none|running 45s|stuck 48m`, `status` prints `dll trees` plus a `redist` line whenever that step is up, and `core/start_mabi.sh redist` answers on its own. `core/start_mabi.sh directx [--check|--only n|--revert]` places Microsoft's own DirectX runtime into a prefix. `nexon_agent.exe` / `dxwsetup.exe` / `cmd.exe` are in `GAME_PAT`, so `stop` can clear a wedged one, which it previously could not |
| wine build history | h1 (`identity` only) → h2 → h3 (identity + SMBIOS) → h4 (also hides the Unix environment), each built by `build/wine12-h1.sh` + `build/runner-tarball.sh` from a neutral build root and published as a `runner-*` release tag. The h1-era audit notes are in `ngs_status_report.md` §17 |

## 2026-12-09 (later) — the launcher's DirectX step, one write-through bug in the shared runner, drift made visible

The second box's fresh install (full report in `dev_notes.md`) stopped in two places: the launcher's own
redist step (`nexon_agent.exe install` → `cmd.exe /c …\redist\directx\dxwesetup.exe`) parked for 48 minutes in
`ntsync_schedule`, and PLAY then answered the WinLicense window *"An Error has occured while loading imports.
Wrong DLL present."* Both are handled in the tree now, and everything below was run, not reasoned about.

* **`core/fetch_directx.sh` + `start_mabi.sh directx`** — unpacks Microsoft's June-2010 redist (URL and sha256
  taken from winetricks master, `directx_Jun2010_redist.exe` 100,275,120 B verified) into both arch trees,
  checks every file's PE arch with `file`, pins `native,builtin`, and records every change so `--revert`
  restores the previous links and files. Measured: `--check` → 8 names placed (`d3dcsx_43` 1,907,552 /
  1,868,128) → `--revert` → `--check` byte-identical to the starting state.
* **A write-through bug, found in my own first draft of that script.** `cp -f` onto a prefix entry that is a
  symlink into the runner writes *into the shared build*: `wine-12.0rc1-h4`'s
  `files/lib/wine/x86_64-windows/d3dx10_43.dll` went 2,187,605 → 511,328 bytes, so every prefix linking h4
  changed at once. h4 has been restored from h4t (md5-identical to h3 on all six affected files). The script
  now uses `cp --remove-destination`, classifies a dll by **content** rather than by "is a symlink", and seals
  `$RUNNER/files/lib/wine` before and after each run (`runner tree: unchanged`, or it fails). `winetricks`
  verbs do the same class of thing (`w_cp` is a bare `cp -f`), which is the best candidate explanation for the
  1926-regular-file / 0-link prefix drift seen on 2026-12-03; `start_mabi.sh winetricks` now prints that seal.
* **Process matching fixed.** `game_pids` now requires the positive test — `/proc/PID/exe` must be Wine's
  loader — and skips the caller's ancestors, so a watcher whose argv contains `nexon_client.exe` and which
  exports `WINEPREFIX` can no longer make `play` refuse to start (measured both ways: a real `wine cmd` is
  still found, the fake wrapper is invisible). `GAME_PAT` gained the redist names, and `stop` no longer returns
  before the `wineserver -k` teardown when it finds nothing to kill.
* **Drift and the redist step are reportable:** `probe` gained `redist=` and `trees=links=N regular=M`; `status`
  prints `dll trees`, and a `redist` line whenever that step is up (silent when it is not, to keep the report
  clean); `start_mabi.sh redist` answers alone; `install_mabi_debian.sh --check` reports the DirectX names as
  information (`7 DirectX runtime name(s) absent here…`) without failing the install and without downloading 100 MB.
* **`build/runner-tarball.sh` provenance:** the published h4 record names three patches but only the identity
  patch shipped in `BUILD/`. Now every patch named by `.mabi-build` must be present at its recorded md5 or the
  asset build dies, and `RUNNERMETA` states marker evidence (`iphlpapi` identity marker per arch,
  `WINE_HIDE_ENV` in `ntdll.so`) and points at `identity verify` for the SMBIOS half — which a `strings` scan
  does **not** find, and which the behaviour probe confirms is live.
* **The h4 runner asset has been republished** so it holds what its own metadata claims: `BUILD/` now carries
  `runner-tarball.sh`, `wine12-h1.sh`, `.mabi-build` and **all three** patches at their recorded md5s. Measured
  on the new asset: 134,073,476 B (the old one 134,066,420 B — the difference is the two extra patch files),
  1855 entries extracted, 663 MB installed, `sha512 ce75888f…`, and its own smoke test green (`wineboot` ok,
  `cmd /c ver` → `Microsoft Windows 10.0.19045`, wow64 `AMD64`, identity marker intact, `strace` 0 opens under the
  baked `/opt/mabinogi-runner`). No checksum is hardcoded in the scripts: the sidecar beside the asset is fetched
  and verified at run time, so republishing cannot leave a stale value in the tree.
* **Every size claim the second box caught was corrected against measurement**, not rounded: the runner download
  is **134 MB** (was 105 MB in README ×4, `core/README.md`, and in the installer's own `size_hint`), the extracted
  runner is **663 MB / 1855 entries** (the installer said "~1.6 GB"), and the default runner in
  `README.md` / `core/README.md` now names h4 where it still named h3.

Still open, unchanged by this: session length against NGS (h1 samples 22m44s / ~30m / 1h55m / 2h36m / 4h49m28s;
the h4 e2e prefix ran ~38 min, one sample), and the second box's `d3dcsx_43` bisect — this box's client does
not need that file, so the seven-name bisect belongs on the box that shows the WinLicense window.

## 2026-12-09 — the version surface needs no patch, two import bugs that could ship a prefix with no identity, and `h4`

**The Windows version a process reports comes from the hive, not from a patch.** `ntdll`'s
`version_init()` → `get_nt_registry_version()` reads
`HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion` and writes `OSMajorVersion` / `OSBuildNumber` into the
PEB, so the registry is the single source of truth — but `wine.inf` seeds that key in **both WoW64 views**,
and the 32-bit copy is what a 32-bit caller reads. Measured on `mabi-z` with a 32-bit probe: after writing
only the 64-bit view to 22631 the PEB still said `OS 10.0 build 19045`; writing the WOW6432Node copy moved
it to 22631; `identity win10` moved it back to 19045. No h5 build is needed for this axis. `start_mabi.sh`
now has `identity win10|win11` (22631/23H2 vs 19045/22H2, all of `CurrentBuild`, `CurrentBuildNumber`,
`DisplayVersion`, `BuildLab`, `BuildLabEx`, `UBR`, `ReleaseId`, `EditionId`, `ProductName`, `ProductId`,
plus the 10.0 major/minor pair), writes both views, and `MABI_WINDOWS=` picks what a fresh prefix draws.
**The default stays win10**, because 19045 is what `wine.inf` writes itself and what every session in the
run log ran at — the switch is available, not assumed.

**`identity_write` could wipe a prefix's identity in silence.** It imported its `.reg` through a `Z:\`
path, and in a prefix whose `dosdevices/z:` is gone `reg.exe` answers `The file … was not found` — a
message the `*Unable to import*` check never matched — *after* the same function had deleted both views of
the Identity tree. Measured on `mabi-z`: 5 identity keys in `system.reg` before the run, 0 after, live query
`Unable to find the registry key`; the drawn disk serial was gone from what a client would read.
`~/Games/mabinogi/pfx` and `mabi-z` have no `z:` (`~/Games/mabi-e2e` does), so this was waiting for the
prefix layout a shipped install produces. Both `identity_write` and `scrub_host_paths` now stage the file
inside `drive_c` and import a `C:\` path, treat any output at all as failure, and `identity_verified()`
queries both views for the drawn disk serial before `.mabi-identity` is recorded — an identity that cannot
be read back is reported and never marked applied.

**A hive file is not a mirror.** After `identity win11` and `wineserver -w`, the live key answered 22631 in
both views while `system.reg` still said 19045 and did not contain `22631` anywhere: Wine writes a dirty
hive when wineserver *exits*, not when it goes idle. Any check that greps `system.reg` for a registry value
can therefore report a value no process ever saw. `windows_hive_claim()` became `windows_live_claim()` and
asks the registry; `identity show` prints `windows : win11 build 22631 23H2 -- the registry answers 64-bit
22631 / 32-bit 22631`. Two smaller traps recorded with it: the hive spells the 32-bit copy `Wow6432Node`
(mixed case, so a case-sensitive grep finds nothing), and under `set -uo pipefail` an optional-argument
function that reads bare `$1` dies inside a `2>/dev/null` pipeline and looks like an empty result — that is
why both views first read as `none`.

**`wine-12.0rc1-h4` built clean** (`~/Games/ship-runners/wine-12.0rc1-h4`, 1.7 G, `build/wine12-h1.sh`,
record lists all three patches: identity + smbios + env). Against the scratch `h4t`: same `ntdll.so` md5
(`94462d7c…`), and `smbscan32` plus a 32-bit `cpuinfo` diff to nothing but free-RAM. What the env patch is
worth, measured with `tools/envdump.c` (32-bit) in the same prefix: the app's own environment block holds
**158 variables** under `h3` (`DISPLAY`, `DBUS_SESSION_BUS_ADDRESS`, `GDK_BACKEND`, `GTK_MODULES`,
`DRI_PRIME`, `CI`, `CARGO_*`, `CLAUDECODE`, the whole `COSMIC_PANEL_*` set) and **44** under `h4`, all
Windows-shaped. `~/Games/runners/wine-12.0rc1-h3/.mabi-build` — the runner the main prefix still uses —
records only `identity.patch` although the tree that built it carried the smbios work too; `h4`'s record is
the accurate one. Not flipped into `RUNNER_DEFAULT` yet: that needs a login window and an in-world session
on `h4` first.

## 2026-12-08 18:5x-19:0x - launcher v1.0.6: two things that would break a new user's box, both measured

The question was whether a fresh machine could install and play from the AppImage. It could not, for two
reasons, and both are closed in v1.0.6.

**1. The AppImage cannot mount on this box.** The payload mounts through **fuse2**:

    $ ./dist/Mabinogi-Launcher-x86_64.AppImage --appimage-extract
    /usr/bin/fusermount: mount failed: Operation not permitted
    fuse: failed to exec fusermount: Operation not permitted
    Cannot mount AppImage, please check how to mount them.

`/usr/bin/fusermount` is a **symlink to `fusermount3`** (fuse3's package owns that name; `fuse` is not
installed and shows no candidate on 24.04), `libfuse2t64` is installed and supplies only `libfuse.so.2`, there
is no SUID fuse2 helper anywhere, no `dpkg-divert` entry, and no fuse line in today's apt history - so the
stock answer "install libfuse2" does not fix it here. `/dev/fuse` exists and the AppImage is a static-pie
ELF, so the missing piece is the helper. The runtime is healthy: `--appimage-version` prints
`runtime version: https://github.com/AppImage/type2-runtime/commit/fedfad5` and exits 0.

Verified working on this box, no root and no mount, all three paths:
- `./AppImage --appimage-extract-and-run cli stats` - prints the whole status page
- `APPIMAGE_EXTRACT_AND_RUN=1 ./AppImage cli deps` - the 6-stage check runs
- `./AppImage --appimage-extract` then `squashfs-root/AppRun serve 41790` - the CGI answered

So the payload is not the problem, the mount is. Containers, SSH sessions and CI have no FUSE at all, and
Ubuntu 22.04+/Debian 12+ are this shape.

**2. The interface needed a package Ubuntu does not ship.** `mabi-launcher.sh` served the page with **system
busybox** and died with "sudo apt-get install -y busybox" when it was absent; this box only happened to have
it, and `dpkg -S /usr/bin/busybox` says it comes from **`busybox-static`**.

What v1.0.6 changed (`build/appimage.sh`, `build/AppRun`, `core/install_mabi_debian.sh`):
- the AppDir carries `usr/bin/busybox` and `AppRun` puts `$APPDIR/usr/bin` first on PATH;
- new asset `Mabinogi-Launcher-x86_64.tar.gz` (+ `.sha512sum`): the same AppDir with no runtime and no
  mount - `tar xzf`, then `./AppRun`. That is the recommended path on Ubuntu 22.04+, Debian, and anything
  without FUSE;
- `install_mabi_debian.sh` checks busybox by **command, not package name**: my first attempt added `busybox`
  to `PKGS_MIN` and `cli deps` then reported `missing: busybox` on a box that had it under another package
  name. It is a capability check now, and never fatal - `play` needs no httpd.

Verified after the rebuild: extracted the tarball, planted a marker `busybox` *earlier in PATH*, and
`./AppRun serve 18099` served `<title>Mabinogi Launcher` from the bundled copy without ever touching the
marker; inside the AppImage `cli deps` prints `ok busybox answers the launcher interface
(/tmp/appimage_extracted_…/usr/bin/busybox)`. `bash -n` clean on all four touched files. Sizes: AppImage
2.1 MB (was 1.07 MB), tarball 1.2 MB.

Tag layout, because GitHub uses one namespace per tag and the installer resolves assets **by tag**:
`v1.0.6` launcher (latest) - `v1.0.4` previous launcher - `pfx-skeleton` the prefix skeleton
(`pfx-skeleton.tar.zst` + its `.manifest`) - `runner-wine-12.0rc1-h3` and `-h1` the wine runners. Probed just
now: `releases/download/v1.0.5/pfx-skeleton.tar.zst` is **404** - no such tag - while
`releases/download/pfx-skeleton/pfx-skeleton.tar.zst`, its `.manifest`,
`releases/download/runner-wine-12.0rc1-h3/wine-12.0rc1-h3.tar.xz` and its `.sha512sum` all answer 200. The
installer never relies on `latest` for those: `fetch_skeleton` probes `…/download/pfx-skeleton/…` and
`fetch_runner` probes `…/download/runner-<name>/…`, each with a `MABI_SKELETON_URL` / `MABI_RUNNER_URL`
override, and the downloaded tarball is sha-verified before it is unpacked. So a user holding only the
AppImage gets runner + skeleton + Nexon's own installer over the network - the payload carries
`core/golden_prefix.sh` for the restore step.

### 19:3x - why the 6 h census recorded nothing, and what that session actually was

`ngswatch` exited on its own at its 21600 s cap (13:32:17 → 19:32); nothing killed it.
`logs/ngs-watch-20261208-133217.csv` holds **the header and nothing else**: `watch` writes a row only for
processes whose `/proc/PID/environ` carries `WINEPREFIX=$PREFIX`, the prefix it was pointed at had no
processes for the whole window, and the loop's `[[ -n $w_start ]] || continue` branch waits silently - it does
not even reach the "launcher-only session" snapshot, because that path requires `w_start` to have been set.

The 2 s socket stream is machine-wide, so it captured what actually ran: `client.exe` pid 177199
(wineserver 176568) first appears at **16:35:10** and last at **18:09:22** - **1h34m12s** of play - with the
game endpoint (`54.214.176.167:8002`) and chat (`35.160.179.201:11021`) both `ESTAB` in that final sample, and
**zero** `FIN_WAIT`/`CLOSE_WAIT`/`LAST_ACK` lines for `client.exe` across 110 773 lines. All of the client's
sockets (game, chat, two `443`, and NGS `35.165.11.5:8913`) stop together in one 2 s step. That is the shape of
the process dying; the measured 08:29 kick is the opposite shape - `8002` and `11021` vanish while `443` and
`8913` stay up. So this window ended with the client process going away whole, and the distinction is only
recoverable from the socket stream, because no census row exists.

The prefix it happened in is **`~/Games/mabi-shipped`**: its `appdata/BlackCipher/BlackCipher64.log` - the
heartbeat file, see 00:10 above - is the only BlackCipher log on the box with a late-today mtime (**18:08**),
which matches the socket stream's last sample at 18:09:22. `~/Games/mabi-c2` is a *launcher-only* session
(18:33 onwards, `CrBrowserMain`/`nexon_runtime`, no `client.exe`).

So for the h2/h3 question that census was supposed to answer, the usable data is: one 1h34m session on the
shipped configuration, cut with a process-wide death rather than the server-side two-socket revocation. Two
more samples with the watcher pointed at the right game dir are what is actually needed.

`watch` now says the mismatch out loud: one note after 60 s of an empty prefix, naming whichever other prefix
owns processes (`other_sessions`), and a closing summary line - `$rows rows in Ns`, or `0 rows … nothing ever
had WINEPREFIX=…` with the socket-stream pointer. `bash -n` clean; run live against `~/Games/mabinogi` while
`mabi-c2` held the launcher.

Hazard from the same post-mortem: the census' last output lines are
`start_mabi.sh: line 1933: syntax error near unexpected token ')'` quoting a fragment that is not at line 1933
today. Another writer had `core/start_mabi.sh` open mid-rewrite at 19:32 and the census' own subprocess parsed
the half-written file. The current file parses and equals HEAD, but a long-running loop that re-invokes
`start_mabi.sh` is broken by an in-place edit - keep the temp-file + `mv` discipline noted at 00:10.

### 19:5x - the runner is complete, the skeleton is a second layer, and its dll links were box-local

Asked whether `wine-12.0rc1-h3` was supposed to carry everything. Audited it rather than remembered it:

| what h3 carries (measured) | evidence |
|---|---|
| the NGS-compliance masking | `.mabi-build` records `patch wine-12.0rc1-identity.patch md5 f36f6323…`, the upstream tarball sha512, and the hardened flags (`-fno-ident -g0 --build-id=none -ffile-prefix-map`); `ntdll.so` answers 8 hits for the identity/SMBIOS/`VolumeInformation` strings; `iphlpapi.dll` patched in both arch trees |
| both arch trees of Wine | `i386-windows` 1088 files / 761 M, `x86_64-windows` 997 files / 780 M |
| the GPU layer | DXVK `d3d9` `dxgi` `d3d11` `d3d10core` in both trees (i386 `d3d9` 1 749 435 B is Wine's builtin, not DXVK's - that number is the tell for a broken pin) |
| the CRT and D3X9 set the game wants | `msvcr70/71` (i386), `vcruntime140`, `d3dx9_24/31/42/43`, `xaudio2_8`, `x3daudio1_7`, `xactengine3_7`, `d3dcompiler_43` - all present. Absent by design: `kerberos`, `nvcuda`, `opencv_*` (no CUDA on this stack) |

What a runner cannot carry is the **prefix** layer, and that is the whole reason the blank page stayed open
for so long. The login page is gated by bytes inside the prefix, not by the runner:
`syswow64/d3d9.dll` 7 483 392 B and `syswow64/dxgi.dll` 5 566 464 B (DXVK i386, real files),
`system32/d3d9.dll` 6 615 040 / `dxgi.dll` 4 911 104, and `system32/d3dx9_43.dll` 2 401 112 B (the client's
own Windows copy). Those ship in `pfx-skeleton.tar.zst`, together with the hives that carry the state a
from-nothing prefix never produces - the six failed transplant arms that proved it are above.

The defect that hid in that design: the skeleton stores 1531 of its system dlls as **absolute symlinks into
the runner that exported it** - `/home/dundell/Games/runners/wine-12.0rc1-h3/files/lib/wine/…`, and two into
`dwproton-10.0-26-x86_64`, which no published runner ships. `restore` only rebuilt the `dosdevices` links, so
on a box with a different path, home or runner name every one of those targets is missing: Wine either dies on
`kernel32` (`c0000135`) or falls back to its own builtins - i386 `d3d9` 1 749 435 B instead of 7 483 392 B -
which is precisely "frame + title bar + FPS HUD paint, `create_window => main`, no `did-finish-load main`".

Fixed: `restore` now takes `GOLDEN_RUNNER` (the installer passes `$RUNNER`) and re-points every link by
basename and arch tree (`system32`→`x86_64-windows`, `syswow64`→`i386-windows`), dropping the names the local
runner cannot serve instead of leaving them dangling. A/B on this box, with the runner relocated to
`/tmp/gt/runners/wine-12.0rc1-h3-moved`:

| | no `GOLDEN_RUNNER` (what v1.0.6 does) | with `GOLDEN_RUNNER` |
|---|---|---|
| links pointing at the exporting box | 1531 of 1531 | 0 |
| dangling after restore | 22 (this box's path happened to match; on another path it is all 1531) | **0** (1428 links, 103 unsupported names dropped) |
| the four gate files | untouched real bytes | untouched real bytes - 6 615 040 / 7 483 392 / 5 566 464 / 2 401 112 |
| `wine cmd /c ver` on the relocated runner | answers (path matched) | answers, `exit=0` |

For a new box, the three numbers that decide whether it is the prefix layer or the GPU layer:
`stat -Lc '%s %n' pfx/drive_c/windows/syswow64/{d3d9,dxgi}.dll` (7 483 392 / 5 566 464 = correct, 1 749 435 =
Wine builtin = the blank page), `find pfx/drive_c/windows/{system32,syswow64} -xtype l | wc -l` (0 = links
fine), and `uname -m` + a Vulkan probe: the published runner is **x86_64 only**, so on aarch64 the launcher's
GPU process has nothing to render with, and the same symptom shows up no matter what the prefix holds.

## A *fresh* prefix still paints only the launcher frame — measured 2026-12-07 21:40→22:00

A from-nothing install (`install_mabi_debian.sh --client …` into `~/Games/mabi-e2e`, runner drawn from the
published `runner-wine-12.0rc1-h1` tarball, extracted to `~/Games/build/ftest/runners/`) downloads its
`bin/` and maps `Nexon Global Launcher` at `1024x698`, and paints the frame: NEXON title bar, window
buttons, the `©2026 NEXON America Inc.` footer, the language link, and the DXVK FPS HUD ticking
(19.7, 23.4 fps). The whole middle where the login form / game tiles go stays empty. In the same minute
`~/Games/mabinogi/pfx` renders the full page (GAMES / BUY NX / SUPPORT, `PLAY`, tiles, `Dundell#6296`)
with the *same* scripts, same runner, same GPU pins — so the difference is the prefix, not the build.

Ruled out by measurement, both prefixes:

| compared | result |
|---|---|
| runner + args | identical: `wine-12.0rc1-h1`, `ARGS` = `--no-sandbox --disable-gpu-sandbox --disable-features=CalculateNativeWinOcclusion …`, no `--in-process-gpu` (line 144 of `start_mabi.sh` keeps it out) |
| `bin/` | 309 files / 247 MB fresh vs 308 / 247 MB live, `diff` of the file lists shows the live set is a subset — nothing missing |
| d3d pins | byte-identical: `SysWOW64 d3d9 7483392 865336d2e742`, `SysWOW64 dxgi 5566464 0f02b7ef53d8`, `system32 d3d9 6615040 e1ecbe817e1e`, `system32 dxgi 4911104 96f156da6976`. The runner's *builtin* i386 pair is `425642` / `685395` B, so the cause named at `core/README.md:250` (Wine builtin `d3d9`/`dxgi` in `SysWOW64`) is **not** present in the failing prefix |
| `HKCU\Software\Nexon Launcher` | identical: `Install Directory`, `Region = 1`, `User Data = {}` |
| Electron userData | `users/dundell/AppData/Roaming/NexonLauncher` exists in both (12 entries fresh, 14 live); every level is `775:dundell` in both |
| the launcher's own logs | same content: `nexon_launcher_debug.log` 148 B (one `patch\10000.manifest.hash` warning), `nexon_runtime_debug.log` 0 B, `nrt.log` 0 B |

What only the live prefix has (the whole remaining delta):

| path | live | fresh |
|---|---|---|
| `ProgramData/Nexon/Common`, `ProgramData/Nexon/NGS/{NGService.exe,NGService.log,temp/}`, `ProgramData/mntemp` | present | absent — `ProgramData` holds 1 file |
| `users/dundell/AppData/Local/{Temp,dxvk}` — `*.tmp.node/.dll/.ico` (asar-unpacked native addons, extracted at run time) and DXVK's cache | 300 files | absent |
| `users/steamuser` and its `ProfileList` entry | present (Proton-era profile) | absent — `ProfileList` has only `C:\users\dundell` |
| `users/dundell/Temp` | present | absent |

`core/README.md:250` describes exactly this symptom set — "the window maps at the right geometry … the
screen is blank (white, later white with black bands)", "`ProgramData/Nexon/Common` absent", no
`nexon_agent_*` logs — but attributes it to the builtin-i386-d3d pair, which this run does not have. That
row therefore covers at least two causes; the fresh prefix reproduces its symptoms with correct dlls.

**Closed 2026-12-10 without running that arm.** Nothing in the table above is needed for the page to paint: the
installer run into an empty folder (`~/Games/mabi-e3`) painted at **16.84 %** with `ProgramData` still holding its
one file, no `AppData/Local/{Temp,dxvk}`, no `users/steamuser`, no copied profile state. The difference was the
registry font table -- 682 entries naming `\??\unix\usr\share\fonts\...` against 683 naming
`C:\windows\Fonts\*.ttf`, `dosdevices/z:` making no difference either way (see the section at the top of this
file). Those rows are consequences of a session having run, not causes, and Nexon's per-machine single-instance
lock no longer blocks any experiment here.

**Method trap worth keeping.** Two of my earlier "identical profile / identical bin" claims came from
`find | wc -l` and `diff -rq` pointed at `users/steamuser/AppData` *inside the fresh prefix*, a path that
does not exist there: those commands fail, and with `2>/dev/null` a failure reads as "no differences".
The Windows profile name is not stable across prefixes — Proton-seeded prefixes carry `steamuser`, a plain
`wineboot` prefix carries the Unix user name (`dundell`). Any check that names a profile path must resolve
it (`ls pfx/drive_c/users`, or `wine cmd /c echo %USERPROFILE%`) before it can be trusted as a negative.
No script in `core/` hardcodes `steamuser` (only a 2026-12-04 comment does).

### 2026-12-07 22:1x→22:47 — six more exclusions, and the blank page is not a loading failure

The `ProgramData/Nexon` / `AppData/Local` arm is still untested (blocked by Nexon's per-machine single-instance
lock, and by not wanting to kill the live prefix mid-session). Everything else that could be tested without the
game has now been tested:

| arm | test | result |
|---|---|---|
| registry skeleton + Proton profile | copied GE-Proton11-16's `default_pfx` hives (`system.reg` 3 946 583 B and the other five) **and** `users/steamuser` into the fresh prefix | still only `create_window => main`, no `did-finish-load main` → **excluded** |
| authentication state | moved `Network/`, `Local Storage`, `Session Storage`, `WebStorage`, `databases`, `window-state.json` out of the *working* prefix (backed up, restored after) | the working prefix logs `Session file not found` → `open_window => main login` → **`did-finish-load main` at +2.8 s** and paints the whole SSO form (`LOG IN`, `CREATE AN ACCOUNT`, e-mail field, Google / Facebook / Apple / X, reCAPTCHA notice, Region + `RELAUNCH`). So an anonymous login page is not the hard case — **excluded** |
| launch line | `/proc/<pid>/cmdline` of the main process in both prefixes | identical: `…nexon_client.exe C:\…\bin\front_end --remote-debugging-port=9777 --no-sandbox --disable-gpu-sandbox --disable-features=CalculateNativeWinOcclusion …` |
| loaded modules | `WINEDEBUG=+loaddll`, unique `C:` paths | 159 in each; the only deltas are the per-run `AppData\Local\Temp\<uuid>.tmp.node` name and `wineopenxr.dll` vs `concrt140.dll` — both prefixes unpack and load a native addon |
| proxy / WPAD | `Internet Settings` + `ZoneMap` in both `user.reg` | identical, `ProxyEnable=0` → the `jsproxy`/WPAD hang idea is dead |
| fonts | `find drive_c/windows/Fonts` | 522 files in **both** (the installer's font stage covers a fresh prefix) |
| network | `--log-net-log=C:\…\<name>.netlog --net-log-capture-mode=IncludeCapabilitiesAndSockets` in both, same flags | fresh 5 221 events / 100 `URL_REQUEST_START_JOB` / 94 `NETWORK_DELEGATE_HEADERS_RECEIVED`; live 12 941 / 331 / 324. The fresh prefix resolves and fetches the same page hosts (`nxl.nxfs.nexon.com`, `www.nexon.com`, `recaptcha.net`, `cdn.jsdelivr.net`, `googletagmanager`, `cookielaw.org`, `g.nexonstatic.com`). **Nothing is stuck in the network stack, and the page's own scripts do run** — which also retires the "renderer main thread blocked on a subresource" story that the CDP timeout seemed to support |

Two method traps from this round, both expensive to rediscover:

- **Netlog v3 parsing.** Event types are numbers resolved by `constants.logEventTypes` (513 names), phases are
  `phase:1`/`2`, not `ph:B`/`E`; this capture mode emits no `URL_REQUEST` wrapper events, only the per-stage
  ones (`URL_REQUEST_START_JOB`, `NETWORK_DELEGATE_HEADERS_RECEIVED`, …); and `start_mabi.sh stop` hard-kills
  the browser, so the file's tail is missing — parse tolerantly or stop the launcher with `wineboot --exit`.
- **A pixel probe of these windows is worthless.** `ffmpeg -f x11grab` of the launcher's own window rectangle
  returns one colour (black, 100 % of pixels) for the prefix that *is* rendering correctly: the window is
  GL-backed and its contents don't come back through a root-window grab. Don't try to automate "is it blank"
  that way; the reliable signals are `did-finish-load main` in `nexon_runtime_debug.log` and the user's eyes.

**The published skeleton asset, exactly as served** (probed 2026-12-08 23:20 at
`releases/download/pfx-skeleton/`): `pfx-skeleton.tar.zst` 627 275 761 bytes, `.manifest` 209 bytes -
`created 2026-12-08T18:29:23-05:00`, `source ~/Games/mabi-shipped/pfx`, `entries 6619`, `wine unknown`,
`arch #arch=win64`, sha256 `1ef5f4d01af3dc06bb771be15670fbb1ed29dd08dd300b61e7ef1a3d2ce236d6`. Two hunts
end there: the 599 119 788 figure quoted elsewhere in this file is the h1 *runner* tarball and not this
asset, so a skeleton measuring 627 275 761 matches its own manifest rather than being corrupt; and
`wine unknown` means the source prefix holds no `.mabi-runner` record, which is why the cross-build
warning in `--check` cannot fire for a skeleton-built prefix. The runner releases are `.tar.xz`
(h3 109 492 708, h1 109 518 572) and the launcher AppImages are ~2.1 MB, so a fresh box downloads both.

**What the skeleton deliberately does not carry** (`core/golden_prefix.sh` - the exclusions settled in
§15 arm 2 as "not the gate" for the *login page*): `system.reg`, `user.reg`, the whole `syswow64` tree,
`Program Files (x86)/Common Files/Microsoft`, `drive_c/ProgramData/Nexon`, and
`users/*/AppData/Local/{Temp,dxvk}`. Measured against the two prefixes that have held NGS open: both hold
`drive_c/ProgramData/Nexon/NGS/NGService.exe` (+ log, `temp/`, `stub/`) and both hold
`AppData/Local/dxvk`; the published skeleton holds `ProgramData/Nexon/Common` only. That exclusion was
tested as a *paint* question and never as a *kick* question - and `AppData/Local/dxvk` is precisely the
pipeline cache the "Shader compile stalls" section wants pre-warmed, which is why a fresh box spends its
first minutes compiling at 2.3 fps.

So the delta is now narrowed to state a first run never creates and that the page may read: the run-time
extracted native addons under `AppData/Local/Temp`, DXVK's own cache under `AppData/Local/dxvk`, and
`ProgramData/Nexon/{Common,NGS}` (with `NGService.exe`, which the NSIS `/S` pass is credited with registering
but does not leave behind).

## First `Client.exe` session with the identity written — started 20:02, census running

Logged in on the launcher this session's `play` left up, now in game. Everything below is measured from
`/proc` at 20:17; nothing inside the prefix was touched while the client is up (no relink, no `scrub`, no
`reg`/probe exe — each would start a process in a prefix NGS is watching).

| item | measured |
|---|---|
| game process | `1780115` = `C:\Nexon\Library\mabinogi\appdata\client.exe code:1622 verstr:248 ver:248 locale:USA env:Regular`, up 888 s at 20:17:14 (started **20:02:26**) |
| loader / builtins | mapped out of `runners/wine-12.0rc1-h1/…` — the patched hardened build, so this is the **first client session where the `HKLM\Software\Wine\Identity` keys and `drive_c/.windows-serial` are the answers on offer**; every session before it ran `MABI_NO_IDENTITY=1` |
| identity in effect | `DESKTOP-RMVTA4H`, disk `INTEL SSDPEKNU020TZ` serial `<drawn>`, volume `3ADF3380`, MACs `B0-25-AA-…` / `5C-80-B6-…` (drawn host octets), board `GIGABYTE AERO 15 X9` rev `1.0`, BIOS `FB11C` 07/15/2019 |
| render stack | the client's own `appdata/D3DX9_43.dll` is mapped and there are **zero** `wined3d`/`opengl32` mappings — the native pin is in force, and the world renders (the user is playing) |
| census | `watch 15 7200`, pid 1783189, `logs/ngs-watch-20261206-201715.csv`; first rows `game=1 bc_mods=2 g_threads=67 g_tcp=4`, peers `…:11021` (game) and `…:8002` (chat) |

What it can and cannot decide: one sample of whether an NGS session survives now that hostname, MACs,
disk/volume serials and the board strings are per-prefix rather than this box's. It cannot separate that from
the runner swap (`wine-12.0rc1-h1` replaced `wine-12.0rc1` in the same launch) — both changed together, so a
clean run or a kick is evidence about the pair, not either half. And `GetSystemFirmwareTable` still answers
with the host's real DMI plus this install's dbus machine-id (see "What `GetSystemFirmwareTable` answers"
below): a client that parses the firmware table sees `LAPQC71B` while the registry says GIGABYTE AERO 15 X9.

### Same session at 23:56 — 3h54m, still no revocation

`client.exe` pid 1780115 up 14 050 s. Successor census (`watch 15 14400`, pids 2632738/2632751, started 23:40,
`logs/ngs-watch-20261206-234009.csv`) row 23:56:18: `game=1 bc_mods=2 threads=67 tcp=5 socks=12`, chat
`35.160.179.201:11021` and game `54.214.176.167:8002` still held. The first census (20:17, cap 7200 s) ended at
22:17 with the same picture. 3h54m is 2.5× the best anything else on this box has managed (95m30s on wine-10)
and ~10× the wine-11 median.

New observable: `appdata/BlackCipher/BlackCipher64.log` is written **during** play (mtime 23:56, 339 160 B),
while `BlackXchg.log` 31 756 B / `BlackCall64.log` 313 388 B / `NGClient64.log` 80 340 B are launch-time files.
Copied to `logs/bc-20261206-2002-alive/` as a live reference set — correlate that log's write times with the
census rows to see whether a scan actually ran, and diff block-wise against a kick-time dump.

Why this run may differ from the 08:06 wine-12 run (cut at 21m16s) — the bundle that changed, ranked:

1. **volume serial** (`GetVolumeInformationW`, an API `nmconew64`/`bdcap64` name): was `0x43000000` = the ASCII
   `C\0`, identical on every Wine install on the planet; now drawn `3ADF3380` via `drive_c/.windows-serial` and
   the patched mountmgr. A detection channel, not just attribution.
2. **ntdll tells** (h1 only): `wine_get_version`/`wine_get_build_id`/`wine_get_host_version` renamed to
   `nt_get_*`, and `SystemWineVersionInformation` answers `10.0.19045` / `19045.1.amd64fre.vb_release.191209-1206`
   / `Windows NT` instead of the Wine release plus this host's kernel `7.2.6-76070206-generic`.
3. `VK_LOADER_LAYERS_DISABLE=~implicit~`: `libVkLayer_MESA_device_select.so` is no longer mapped in the game.
4. identity strings (hostname, MACs, disk serial, SMBIOS registry): linking/attribution, not classification.
5. `scrub`: 2041 registry values whose data was `Z:\usr\share\fonts\…` → 0.
6. hardening flags: not effective as shipped (402 build paths, 8 debug sections in `ntdll.dll`) — probably nothing.
7. `d3dx9_43=n` pin: identical in both runs, so not the variable.

Null hypothesis to respect: the same configs produced 27m58s, 43m21s and 95m30s on wine-10, so "no revocation
this time" explains the result on its own. The per-variable A/B for 2026-12-07 is
`12-6-2026_testing_checklist.md` (one variable per session, census plus `.log` dump each time).

Code state at the end of 2026-12-06: the ntdll SMBIOS hook (`get_identity_smbios_string`,
`get_machine_string`, drawn UUID before the machine-id fallback) is **written in
`~/Games/build/wine-12.0rc1/dlls/ntdll/unix/system.c` and not compiled** — the last `make` failed on the
`Rtl*AnsiString` helpers and the rewrite is unbuilt. `identity_gen` does not draw `SMBIOS_UUID` yet
(`core/start_mabi.sh` must not be edited while a census has it open). Sequence for tomorrow: draw the UUID,
`make`, `cp -al runners/wine-12.0rc1-h1 runners/wine-12.0rc1-h2`, replace only
`files/lib/wine/x86_64-unix/ntdll.so` in the copy, verify with `build/probe/smbscan64.exe` against
`~/Games/scratch/smbpfx`, then `runner wine-12.0rc1-h2` with nothing live. Independent of that: strip the
shipped `*-windows` images (4 755 096 → 745 486 B, 402 → 19 build paths) and get `-ffile-prefix-map` into the
Windows-side compile.

### 00:10 - same session 4h08m old, and `wine-12.0rc1-h2` is built and measured

This supersedes the `Code state at the end of 2026-12-06` paragraph above: the hook is compiled, the UUID is
drawn, and `h2` exists.

`client.exe` pid 1780115 up 14 857 s (4h07m37s) with `game=1` in all 91 rows of
`logs/ngs-watch-20261206-234009.csv`. `BlackCipher64.log` is a heartbeat, not a close-time file: 339 160 B at
23:56 -> 340 680 B at 00:10 (mtime 00:10:03), while `BlackCall64.log` 313 388 B (20:04), `BlackXchg.log`
31 756 B and `NGClient64.log` 80 340 B (both 20:02:37) stay at launch. Second live dump:
`logs/bc-20261206-2002-alive2/`.

`~/Games/runners/wine-12.0rc1-h2` = `cp -al` of `h1` with only `files/lib/wine/x86_64-unix/ntdll.so` replaced
(`6acbfd02…` -> `b7a8e6ba…`); the shipped `x86_64-windows/ntdll.dll` is byte-identical (4 755 096 B), so the
runner switch is one variable. `build/probe/smbscan64.exe` in `~/Games/scratch/smbpfx`, h1 vs h2: BIOS
`Intel Corp./QCCFL357.0140.2021.0812.1143/08-12-2021` -> `GIGABYTE/FB11C/07-15-2019`; type-1 UUID
`d7:79:65:…:2e` (this install's machine-id, host part masked here) -> the drawn UUID; system `Intel(R) Client
Systems / LAPQC71B / K63036-304 / "System Serial Number"` -> `GIGABYTE / AERO 15 X9 / O.E.M. / drawn serial`;
chassis `Intel Corporation / "Chassis Serial Number"` -> `GIGABYTE / drawn serial`; board `Intel Corporation /
LAPQC71B / K54900-303 / <this board's real serial, masked>` -> `GIGABYTE / AERO 15 X9 / 1.0 / UUID-derived`.
Type-4 processor (`Socket #0`, `GenuineIntel`, `i7-9750H`) stays host-derived from `/proc/cpuinfo` - it already
agrees with `CentralProcessor\0`.

Wine builds that table itself (`create_smbios_data`), it does not copy a sysfs blob, so patching the string
sources is enough. `get_system_serial`, `get_chassis_serial` and `get_board_serial` still read
`/sys/class/dmi/id/*` before the identity - on this box those four files are root-only, so the answer fell back
to the vendor placeholders ("System Serial Number", "Chassis Serial Number") and to the machine-id-derived board
serial; they now try `HKLM\Software\Wine\Identity\SMBIOS` first and keep the upstream fallbacks, so an
identity-less prefix behaves exactly as upstream.

`identity_gen` draws the per-unit half it was missing (`SMBIOS_UUID` v4, equal `SMBIOS_SystemSerial` /
`SMBIOS_ChassisSerial`, chassis maker/version/asset tag, board asset tag). The live `identity.env` was
**appended**, not redrawn - `identity reset` would change the hostname, MACs, disk serial and volume serial this
account has been seen with for 4h. New values: UUID `02d580f8-72f9-4801-bc60-dbff2dd53a01`, serial
`SY0YDBT4K2VI`; old file kept as `identity.env.pre-smbios`. That flips the `identity.env` md5 gate, so the next
`play` deletes and re-imports the tree and re-runs `wineboot -u`; on h1 those seven values are inert, which is
what keeps R01-R03 comparable with this baseline. `core/start_mabi.sh` was edited as
`core/.start_mabi.sh.edit` + `mv`, so the running census kept the inode it was started from (1714 -> 1729 lines,
`bash -n` clean).

Not switched, deliberately: `runner wine-12.0rc1-h2` relinks the prefix, so it waits for the session and the
census to end, and R01-R03 of `12-6-2026_testing_checklist.md` are meant to run on h1 first. Strip +
`-ffile-prefix-map` go into a third runner (`h3`), not into `h2`.

### 00:50 - why the frame rate spikes when new content appears (measured, nothing changed)

Sampled the live session (pid 1780115, 4h12m in) for 240 s at 2 s intervals, per-thread CPU keyed by TID
(`comm` is `client.exe` for every Wine thread, so joining on it is meaningless - DXVK names its threads and
they only show up per TID: `dxvk-frame`, `dxvk-cs`, `dxvk-submit`, `dxvk-queue`, `dxvk-descriptor`).

* Game main thread (tid == pid): **239.30 s of the 240 s window** - the frame loop is pinned at ~100 % of one
  core. Whole process: 290.0 s of thread CPU = **1.21 cores**. Nonvoluntary context switches of that thread
  1-46/s, `Cpus_allowed_list: 0-11` (nothing pinned it), 10 of 12 cores otherwise free, so it is not being
  displaced: it is simply at its ceiling.
* Competitors, measured: `BlackCipher64.aes` is its **own process**, 21.4 % CPU, 16 threads (not inside the
  client); `cosmic-comp` 9.1 % (the COSMIC compositor, i.e. the iGPU-side copy of every frame); `CrGpuMain`
  1.9 %; `cosmic-term` 17 %, `omp` 8.5 %, `bpytop` 4.2 %, `remmina` 2.1 %.
* **The GPU is starved and oscillating between clock states**: utilisation 0-44 % (mean ~27 %), `pstate` P8 at
  375 MHz in one sample and P0 at 1 050-1 260 MHz in the next, power 17-46 W against an **80 W** limit, GPU
  70-73 °C, package (`x86_pkg_temp`, `acpitz`) 82 °C, and the only throttle bit set the whole time was
  `0x1 = GpuIdle`. The RTX 2070 drives no panel on this box (`DRI_PRIME=pci-0000_00_02_0`, Wayland/COSMIC on
  the iGPU), so between frames it parks to P8; a frame submitted into a parked GPU renders at roughly a third
  of the clock. That is the spike.
* CPU frequency: `intel_pstate` active, governor `powersave`, cores sitting at ~3.40 GHz of a 4.50 GHz
  `cpuinfo_max_freq`, `no_turbo=0`. Single-core headroom is what this frame loop is buying, and 82 °C is
  paying for it.
* Not the cause: VRAM 719 MiB of a 7.58 GiB budget (`nvidia-smi --query-compute-apps`), `majflt` **3 739**
  across 4h12m, `VmSwap 0`, NVMe reads <=1.5 MB per 3 s - no paging, no eviction, no asset I/O stall.
  Shader compilation is not the steady-state cost either: over the 240 s the DXVK threads used 11.3 s
  (`dxvk-frame`), 11.3 s (`dxvk-cs`), 5.4 s (`dxvk-submit`), 2.8 s (`dxvk-queue`), 1.6 s
  (`dxvk-descriptor`) and **no compiler thread appeared at all**; the `Cache: 6 shaders` figure is a
  first-run cost, not this symptom.
* Swapchain churn is episodic, not a loop: 606 `VK_SUBOPTIMAL_KHR` recreates, 97 `ResetSwapChain` and 53
  `Setting display mode: 1920x1080@0` over the session, clustered in login and resolution changes - but one
  2 s window (00:37) took **13** `ResetSwapChain` calls (1920x1080 windowed, swap effect 1) in a row, and the
  following 60 s took none. Each `Reset` destroys and rebuilds the back buffer, depth-stencil and swapchain.

Standing explanation, ranked: (1) a frame submitted while the dGPU is parked in P8 renders at ~1/3 clock;
(2) new content is extra work inside a thread that is already at 100 %, so its frame time grows before the
GPU ever sees it; (3) presentation goes IMMEDIATE + DXVK's 144 limiter, through COSMIC compositing on the
iGPU, with no `VK_EXT_full_screen_exclusive` on NVIDIA, so nothing smooths either of the first two.
Levers, not applied: pin the dGPU out of P8, get the scanout onto the dGPU (or run the session on X11),
and trade IMMEDIATE+limiter for FIFO vsync so the GPU never idles between frames.

**Follow-up at 01:05 - the ceiling is single-core clock, and the thread is migrating.**

* The client is **64-bit**, so the 32-bit/4 GB framing is not the constraint: `VmSize 18.1 GB`,
  `VmPeak 18.17 GB`, `VmData 4.1 GB` - impossible in a 32-bit address space. No address-space pressure.
* Frequency under load: cores at **2.80-2.90 GHz** (3.40 GHz earlier in the same session) against
  `cpuinfo_max_freq` 4.50 GHz, `intel_pstate` `status=active`, `turbo_pct=50`, RAPL **PL1 65 W / PL2 100 W**,
  package `x86_pkg_temp` 82 °C. The frame loop runs at ~62 % of the chip's single-core ceiling - so the
  headroom for this workload is frequency, not core count.
* Preemption is not the problem: 1-46 nonvoluntary switches/s with 10 of 12 logical CPUs mostly free.
  But the main thread **migrates across physical cores** - observed at 2 s intervals: cpu1 (core1) → cpu5
  (core5) → cpu9 (core3) → cpu10 (core4). Each hop drops a 256 KB private L2, and the load balancer keeps
  moving it because other threads are runnable.
* `BlackCipher64.aes` thread 1780185 alone has used **355 521 ticks = 3 555 s of CPU** in the 4h12m session
  (~25 % of a core continuously), on cpu0, separate from the client.
* `energy_uj` counters are root-only, so package watts were not readable without sudo.

What that means for the "spread one thread over four cores" idea: no such layer exists for native x86
(Box64/FEX-style multithreaded translation is cross-arch only; speculative single-thread parallelisation is
research software), and anything that injected into `Client.exe` to attempt it would be visible to
`nps64`/`bdcap64`. The real equivalents on this box are the two the measurements point at: **raise that core's
frequency** (fewer busy cores, and the frequency policy directly — `min_perf_pct=17` today, RAPL PL1 65 W, both
root-writable; `gigabyte-wmi` does not bind this board, `board_name=LAPQC71B`, so there is no Linux fan/EC lever),
and **do less work per second** (`dxvk.maxFrameRate` 144 -> 60 divides the
loop's per-second work by 2.4, which both creates headroom for the spikes and lowers the power draw that is
capping the clock). Pinning or renicing the client from outside is the one change I would *not* make against a
BlackCipher-protected process.

## The kick with the D3DX9 pin in place — 2026-12-06: game+chat connections cut at **08:29:01** (21m16s in), client closed by the user at 08:30:04

Config, measured as it ran: `wine-12.0rc1` (prefix fully relinked to it: 651 `system32` + 668 `syswow64`
links), GPU build `GE-Proton11-16` (DXVK `v3.2-11`), `WINEDLLOVERRIDES=…;d3dx9_43=n`, native
`system32/d3dx9_43.dll` (2 401 112 B, PE32+), `MABI_NO_IDENTITY=1` so no fingerprint was written,
`/dev/ntsync` live, `dxvk.maxFrameRate = 144; dxvk.hud = fps`. The client's own module list at t+30 s:
`appdata/D3DX9_43.dll` + `system32/d3d9.dll` + `system32/dxgi.dll`, and **zero** `wined3d`/`opengl32`/
builtin `d3dx*`/`d3dcompiler_43` — i.e. the render fix was in force for the whole session, and the session
rendered and played.

Census (`logs/ngs-watch-20261206-080652.csv`, 15 s rows, `watch 10 7200` started with `MABI_NO_PIN=1`):

```
96 08:29:57 game_s=1330 procs=9 game=1 bc_mods=2 threads=67 tcp=4 socks=11 aes=1
97 08:30:09 game_s=1342 procs=7 game=0 bc_mods=0 threads=0  tcp=0 socks=0  aes=0
98 08:30:20 game_s=-1  …
```

2-second socket sampling (`-sockets.txt`, 2710 lines naming `client.exe`):

- **The cut, named.** Two of the client's connections vanish in the same 2 s sample, `08:28:58 → 08:29:01`:
  `35.160.179.201:11021` (chat) and `54.214.176.167:8002` (game). Both were `ESTAB` in the previous sample,
  neither ever appears in a closing state (`FIN_WAIT*`/`CLOSE_WAIT` appear nowhere in 2710 lines for any
  process), and the client kept every other connection — `35.165.11.5:8913` (fd 181) stayed `ESTAB` right
  through to the last sample that saw the process. Census agrees: row 93 `08:29:13 tcp 4→3 socks 11→10`.
  Two server endpoints going away at once, from the peer side, while the process lives on for another 63 s:
  that is a **server-side revocation**, which is what `core/README.md` has said all along. My earlier reading
  of a "local kill" was wrong — it was built on the client's exit at 08:30:04, which was the user closing it
  after the kick dialog. Uptime *at the cut*: **21m16s**.
- After the cut, while the dialog was up, the client opens two new TLS channels: `3.15.105.135:443` at
  08:29:50 and `52.192.97.213:443` (AWS ap-northeast-1) at 08:29:58. With `bdcap64.dll` (screen capture) and
  `NexonAnalytics64.dll` mapped in that process, a report/screenshot upload after a kick is plausible —
  **inference, not proven**.
- `appdata/BlackCipher/` writes: `BlackXchg.log` 29 896 B at **08:07:48** (handshake at client start), then
  `BlackCall64.log` 301 164 B and `NGClient64.log` 76 744 B at **08:30:03**, `BlackCipher64.log` 301 836 B at
  **08:30:06** — i.e. at the user's close, not at the cut: nothing was written to that folder *at* 08:29:01.
  The four `.aes` files beside them are stale (mtime `03-17 00:51`, from the install; never written by any
  session here), so those `.log` files are the only live anti-cheat artifacts.
- No dump anywhere under the prefix, nothing new in `Documents/Mabinogi/Bug Report`, zero `err:` lines in
  `session.log` after the launch-time EDID pair, DXVK's last lines are ordinary
  `Present mode / Buffer size 1912x936 / Image count 3`. No game-side save file was touched in the last 4
  minutes — unlike the 2026-12-05 kicks, where the client wrote its minimap/settings ~12 s before dying.
- The launcher lived through it (`CrBrowserMain` 943022 at 1445 s), `bc_mods` 2→0 and the AES helper
  (`aes`) 1→0 in the same row as the client.

**What this says about the render fix.** Time from client start to the connection cut, one account, GPU dlls
`GE-Proton11-16` throughout:

| wine build | time to the cut |
|---|---|
| wine 11 (GE-Proton11-16) | 5m56s, 10m41s, 12m29s, 24m58s |
| wine 10 (dwproton-10.0-26) | 27m58s, 43m21s, 95m30s |
| wine 12.0rc1 + `d3dx9_43=n`, identity off | **21m16s** |

The wine-12 session had exactly the clean client module list the wine-10 pair always had and was still cut, in
the wine-11 band. The `wined3d`/builtin-D3DX9 deviation is not the kick signal (n=1, never alternated). The
pin stays because it is what makes wine-12 render at all; it buys nothing on the anti-cheat side so far.
Note that the earlier numbers are times to the *client disappearing* (those sessions ended at the cut), while
this one is a measured cut — the two are only comparable because the 2026-12-05 kicks also had no teardown.

**Still open on the anti-cheat side.** The `.log` bytes are encrypted but not uniformly: `strings` repeats the
same short sequences (`e*"r?gNqc` four times inside twelve lines), so identical plaintext blocks give identical
ciphertext — fixed key, no chaining across those blocks. A kick-time dump and a clean-exit dump can therefore
be compared **block-wise without decrypting either**: count repeated blocks, find the one that only the kick
dump has. Next measurement: alternate wine-10 and wine-12 in a known order, one `watch 10` census per session,
and copy the three `.log` files out at every exit, kick or clean. And see the audit below: the address-space
surface that is actually different from a Windows client is enormous, and none of it is D3D-related.

## Auditing `Client.exe` against a Windows client — the compliance surface, 2026-12-06

Measured from the census detail (`logs/ngs-watch-20261206-080652-detail.txt`, 92 samples over the session):
**179 mapped images outside `windows\system32` in `Client.exe` at t+8 s**, classified:

| what is mapped | count | on a Windows client |
|---|---|---|
| ELF `.so` images — `ntdll.so`, `winex11.so`, `winevulkan.so`, `winealsa.so`, `winepulse.so`, `ws2_32.so`, `ld-linux-x86-64.so`, libc, libX11…, **`libVkLayer_MESA_device_select.so`**, `libGLX_nvidia.so` | **101** | 0 |
| Wine builtin DLLs containing the literal string `Wine builtin DLL`: `ntdll`, `kernel32`, `kernelbase`, `gdi32`, `ole32`, `rpcrt4`, `advapi32`, `crypt32`, `iphlpapi`, `dinput8`, `dsound`, `imm32`, `dbghelp`, `bcrypt`, `ncrypt`, `psapi`, `comctl32`, `jsproxy`, … | **60 of the 75** mapped `.dll` | Microsoft images, no marker |
| the game's own native files, including NGS's own pieces: `nps64.dll`, `nmcogame64.dll`, `nmconew64.dll`, `bdcap64.dll`, `NxOverlay_x64.dll`, `NexonAnalytics64.dll`, `CrashReporter.dll`, `BlackXchg.aes`, `NGClient64.aes` | 17 | the same files |
| DXVK `d3d9`/`dxgi`/`d3d11` (live in `system32`, excluded from that count) | 3 | none |

Three new facts from that audit, each verified on this box:

1. **Our build path is inside the images the game loads.** `strings wine-12.0rc1/files/lib/wine/x86_64-windows/ntdll.dll`
   prints `/home/<user>/Games/build/wine-12.0rc1` four times — a memory scan over any loaded builtin reads the
   local build tree and the string `wine-12.0rc1`. Fix at build time: `-ffile-prefix-map`, no `-g`, strip the
   shipped images. No runtime cost, removes a whole string class.
2. `ntdll.dll` still carries its self-identifying exports: `wine_get_version`, `wine_get_build_id`,
   `wine_get_host_version` (3 occurrences of each name in the PE image; `__wine_get_version` is absent from both
   the image and the `.so`'s dynamic symbols in this build). `GetProcAddress("wine_get_version")` is the
   cheapest check a scanner can make, and it belongs in the patch series beside identity.
3. Mesa's **implicit** Vulkan layer is mapped into an NVIDIA-only game process
   (`/usr/share/vulkan/implicit_layer.d/VkLayer_MESA_device_select.json`, alongside `VkLayer_MESA_anti_lag.json`
   and `nvidia_layers.json`). `VK_LOADER_LAYERS_DISABLE=~implicit~` removes both a Linux tell and the
   iGPU-selection hazard on this hybrid box.

### The mirror list, by how much it costs to close

| cost | item | state |
|---|---|---|
| one env var | `VK_LOADER_LAYERS_DISABLE=~implicit~` | **landed** in `wine_env` (verified: `vulkaninfo` instance layers drop `MESA_device_select`/`anti_lag`) |
| script, no rebuild | land the `d3dx9_43` native pin + placement (`GAME_OWNED`, `dll_overrides`, out of the relink sweep, reported by `status`/`probe`) | **landed**, checks below |
| registry, no rebuild | the EDID gap the client itself reports — `err: readMonitorEdidFromKey: Failed to get EDID reg key size` and `warn: DXGI: Failed to parse display metadata + colorimetry info, using blank`: it asks, gets nothing, falls back to blank; Windows has a real EDID block in the monitor/device class keys | measured, not acted on |
| registry, no rebuild | `HKLM\Software\Wine` (5 keys in `pfx/system.reg`; 531 lines in that hive mention wine) | measured, not acted on |
| patch + rebuild | ntdll's self-identifying exports: **landed in `wine-12.0rc1-h1`** (`wine_get_version` / `wine_get_build_id` / `wine_get_host_version` renamed to `nt_get_*`, count 0 in the shipped images). Still open: the `Wine builtin DLL` version-resource description in every builtin (one `GetFileVersionInfo`+`VerQueryValue` away — and `nmcogame64`/`nmconew64` call `GetFileVersionInfoA`), and the embedded build path (**not closed**, see the image-hardening section) | partial |
| patch + apply | the identity series (`build/wine-12.0rc1-identity.patch`) — MachineGuid, ComputerName, volume serial, SMBIOS | **live since 2026-12-06 10:15**; first exercised by a `Client.exe` session at 20:02 (top of this file) |
| not fixable from inside the process | the 101 ELF mappings, `/proc/self/maps`, X11 client libraries and the window list on the X server, and the NGS kernel driver — `ngs status`: `0 .sys in system32\drivers`, Wine cannot load one, so that check can never pass | accept, or keep the shield's own host alive |
### Landed for the wine-12-only work — 2026-12-06 ~09:00, checks run after the last edit

`d3dx9_43` moved from one-off env/prefix state into `core/start_mabi.sh`: `GAME_OWNED` at :183,
`game_dll_src`/`game_dll_stale`/`link_game_dlls` at :631-659, `dll_overrides` at :685, both `link_runner_dlls`
skip sites at :213 and :216, self-heal call at :882, `status` at :1344-1348, `probe` key `d3dx9=` at :1281,
`VK_LOADER_LAYERS_DISABLE='~implicit~'` at :716.

```
bash -n core/start_mabi.sh              -> ok
status  d3dx9_43 : 2401112 bytes, the client's own Windows copy, pinned native (…)
status  whole set passed to wine: winemenubuilder.exe=d;d3d9,d3d11,d3d10core,dxgi,d3d8,d3dx9_43=n
probe   d3dx9=client copy, native
host environ of a wine child: VK_LOADER_LAYERS_DISABLE=~implicit~ + that same WINEDLLOVERRIDES line
vulkaninfo layers  without: VK_LAYER_MESA_anti_lag device_select overlay screenshot
                       with: VK_LAYER_MESA_overlay VK_LAYER_MESA_screenshot     (device_select 1 -> 0)
scratch prefix mabi-wine12  -> "d3dx9_43 : NOT the client's own copy in system32…"
                               (its entry is a symlink into wine-12.0rc1): the staleness test and the
                               client-copy search both behave there, without writing anything
```

Two traps for the next person in here:

- Wine keeps `VK_LOADER_*` out of the **Windows** environment block (the Vulkan loader that consumes them is
  Unix-side, inside `winevulkan`), so `%VK_LOADER_LAYERS_DISABLE%` inside `cmd` prints nothing while the
  variable is plainly present in the child's host `environ`. Check the host environ or `vulkaninfo`, not `set`
  inside Wine.
- A running `watch` census is a bash process reading this very script, and editing a script under a running
  bash can make it execute garbage from a byte offset. The census was therefore stopped (pids 943171/943181);
  start a fresh `watch 10` per session.
### What the registry still gives away — audited 2026-12-06 ~09:20; the host-path half closed at ~09:50

`pfx/system.reg` + `pfx/user.reg` grepped after un-doubling the `\\` key separators, then the same keys read
back through Wine (`start_mabi.sh wine reg query`, `MABI_NO_PIN=1` so nothing relinked under me).

| surface | value in this prefix today | why it reads as non-Windows | how it closes |
|---|---|---|---|
| `Control\ComputerName\ComputerName`, `ActiveComputerName`, `Tcpip\Parameters\Hostname` | **`DESKTOP-RMVTA4H`** in all three, and `%COMPUTERNAME%` agrees | was `POP-OS` — the distribution's hostname, served to the game and to `gethostname()`-equivalents | **closed 2026-12-06 ~10:15**: `identity` writes the hive value and the patched wineboot reads *that* instead of `gethostname()`, then mirrors it into the other two |
| `HARDWARE\DESCRIPTION\System` | `Identifier = "AT compatible"`, `SystemBiosDate = 07/15/2019`, `SystemBiosVersion = "GIGABYTE - 20190715"` | `Identifier = "AT compatible"` is what real Windows writes here — the audit row that called it a 1980s identifier was **wrong**; the tell was only the epoch BIOS date next to a 2021 BIOS | **closed**: the SMBIOS override now feeds these two values as well as the `...\BIOS` ones |
| `HARDWARE\DESCRIPTION\System\BIOS` | `SystemManufacturer = GIGABYTE`, `SystemProductName = AERO 15 X9`, `BaseBoardProduct = AERO 15 X9`, `BIOSVersion = FB11C`, `BIOSReleaseDate = 07/15/2019` | before the override this read `Intel(R) Client Systems` / LAPQC71B / QCCFL357.0140... — which this file called Wine's canned table. It is not canned: on Linux Wine reads **this host's** `/sys/class/dmi/id/*` (measured 2026-12-06 20:40, see below), so it was the box, not a marker | **closed** for the registry half: `identity` draws a retail Coffee Lake-H laptop into `Software\Wine\Identity\SMBIOS` (agreeing with the CPU this prefix reports: `Intel64 Family 6 Model 158 Stepping 10`, i7-9750H) and the patched wineboot takes it at every boot. The `GetSystemFirmwareTable` half is still open |
| `SYSTEM\MountedDevices` | `\??\Volume{0000-…-0043}` → `REG_BINARY 8033DF3A` = little-endian 0x3ADF3380, the drawn `VOLUME_SERIAL`; `vol c:` answers `3adf-3380` | was `2E2E2F64726976655F63` = the ASCII `../drive_c`: the Unix mount path stored as a volume signature | **closed**: mountmgr now uses the volume's 4-byte serial as the mount id, which is what Windows stores |
| `Software\Wine` | 5 keys in `system.reg` (`Drives`, `HostImportedCertificates`, `LicenseInformation`, `Ports`, `Time Zones`), 47 in `user.reg` | a key literally named Wine, read by Wine itself | not removable from the registry: Wine writes it at boot; would have to be a Wine patch |
| `Software\Microsoft\Windows NT\CurrentVersion` | `ProductName = "Windows 10 Pro"`, `CurrentBuild = 19045`, `DisplayVersion = 21H1`, `UBR = 0x16a4` (5796), `EditionId = Professional`, `InstallationType = Client` — but `InstallDate = 0x4be5019a` (**2009-11-07**), `ProductId = "12345-oem-0000001-54321"`, `DigitalProductId` all zero, **no `BuildLab`/`BuildLabEx`** | a 21H1 install dated 2009, an obviously fake product id, and no build label — three self-contradictions, not three missing keys | plain registry writes; identity-neutral, low risk |
| `Enum\PCI` 25 entries but `Enum\USB` and `Enum\IDE` absent | partial device tree | Windows enumerates all three | optional; only matters if a check walks them |
| `Software\Microsoft\Cryptography` | `MachineGuid = <this prefix's value, kept stable>` **present** ✓ | — | already fine; keep it stable, changing it is the risky part |
| `CurrentControlSet\Services` | `NGS` present (the earlier "`NGService` absent" was my wrong key name), plus `MountMgr`, `PlugPlay`, `TermService`, `Schedule`, `Spooler`, `StiSvc`, `SharedGpuResources` | — | already fine |

So the registry half of the mirror was **three named leaks** (host name, `../drive_c`, `Software\Wine`), **three
inconsistencies** (epoch BIOS date, 2009 install date, fake product id), and **one canned machine** (Intel SMBIOS
that does not match the GPU) — plus a fourth this audit had not counted: 2041 values whose *data* is a path on
this host's filesystem, closed the same morning (below). All of the first six are registry/wineboot-level: no Wine
rebuild needed. The `Software\Wine` key and the 60 marker-bearing builtin images are the only registry/image
tells that need a patch.

#### Closed: this host's filesystem written into the prefix (2026-12-06 ~09:50)

`start_mabi.sh scrub` (new, also run by `install_mabi_debian.sh` at the end of setup, and reported by `status`
and `probe` as `hostpaths=`). Two families, both found by grepping the hives for `"Z:\\`:

- Wine mirrors every font the host has into four keys — `CurrentVersion\Fonts`, `Windows NT\CurrentVersion\Fonts`,
  their Wow6432Node mirrors, `HKCU\Software\Wine\Fonts\External Fonts` — 680 values in each of the three the audit
  read, 2038 in all, whose data is `Z:\usr\share\fonts\truetype\noto\NotoColorEmoji.ttf` and friends. dwrite reads
  that table, so any process drawing text is handed this box's directory tree.
- Windows Installer's records: `HKLM\SOFTWARE\Classes\Installer\Products\<guid>\SourceList\Net\1` held
  `Z:\mnt\Storage\Projects\Development\proton\build\dist\...\wine-mono-11.3.0-x86.msi` (the folder the mono MSI came
  out of, in a prefix seeded from somebody's Proton-GE build directory) and `...\Uninstall\<guid>\LastUsedSource`
  held winetricks' host download cache. `PackageName` was left alone: the msi filename is Windows-plausible.

The files land in `C:\windows\Fonts` (522 distinct faces, 467 MB) and every value is rewritten to the C: path it
now lives at. A hard link is attempted first and fails for the host's system fonts: they are root-owned mode 644
and `fs.protected_hardlinks=1` denies a link to a file the caller cannot write, so `ln` returns EPERM and the copy
path runs — measured, not assumed. MSI records point at `C:\Windows\Installer\` (the cache that really holds the
packages) with `LastUsedSource`'s `n;1;` prefix preserved.

```
scrub, first run  -> 2041 registry values moved onto C: (0 hard-linked / 519 copied, 0 dead ones dropped)
Wine's own view   -> per key, Z: values 680 -> 0; C:\windows\Fonts values 522 distinct, 0 of them missing on disk
SourceList\Net\1  -> C:\Windows\Installer\ ; LastUsedSource -> n;1;C:\Windows\Installer\ ; PackageName kept
scrub again       -> 0 host-path values left in the hives, exit 0, nothing imported   (idempotent)
probe / status    -> hostpaths=0
```

Three things that cost time and are easy to get wrong:

- `reg import` **silently does nothing** if the generated file has no `Windows Registry Editor Version 5.00`
  header: `reg` reports success, the count afterwards is unchanged. Always read the value back through
  `wine reg query`, never trust the exit status.
- The hives on disk lag the running wineserver. `scrub` starts with `wine wineserver -w` so it reads flushed
  data; without it a fresh install's scrub can race the installer's last `wine` call and be overwritten when the
  server exits.
- The font table is **not** re-derived from the host at boot: a hand-written `reg add` under
  `Windows NT\CurrentVersion\Fonts` survived a fresh wine process and a `wineboot -u`, so a scrub is not undone by
  the next session.


#### The identity series is live — landed 2026-12-06 ~10:15, checks run after the last edit

The saved runner is the source build (`wine-12.0rc1-h1`), so `identity_patched` is true and `play` calls
`identity_write` on its own (silent when `identity.env` is unchanged: the `.mabi-identity` md5 gate).
`identity reset` drew a fresh set and wrote it. Two hunks added on top of yesterday's patch, then rebuilt
incrementally (`make -j12 && make install`, 4 s) into the runner:

- `dlls/mountmgr.sys/device.c` — a volume's mount id becomes its 4-byte serial instead of the Unix mount
  path, so `MountedDevices` carries a signature and the mount-manager ioctls stop carrying `../drive_c`.
- `programs/wineboot/wineboot.c` — one helper (`get_configured_smbios_value`) now feeds the
  `Software\Wine\Identity\SMBIOS` override to `SystemBiosDate`/`SystemBiosVersion` under
  `HARDWARE\DESCRIPTION\System` as well as to the `...\BIOS` values, so the two keys cannot disagree;
  `set_value_from_smbios_string` calls the same helper.
- `core/start_mabi.sh` `identity_gen` — draws the machine: GIGABYTE AERO 15 X9, board `AERO 15 X9` rev `1.0`,
  BIOS `FB11C` dated 07/15/2019, `SystemBiosVersion = "GIGABYTE - 20190715"`, SKU/Version/Family left as the
  vendor's `To be filled by O.E.M.`. It is a **Coffee Lake-H laptop** because that is what the CPU surface
  this prefix already publishes (`Intel64 Family 6 Model 158 Stepping 10`, `Intel(R) Core(TM) i7-9750H`,
  GenuineIntel, 2592 MHz) demands: an AM4 board next to that string is a contradiction, and the first draw
  today was exactly that. Model names are deliberately not randomised — the hostname, disk serial, volume
  serial and per-adapter MAC are what differ between prefixes. `gpu hide` (an AMD RX 7600 in a laptop) does
  break the agreement, on purpose: it is the GPU-fingerprint A/B switch, not the pairing this is drawn for.

Measured after `identity reset`, a clean remount (`stop`, `wineserver -k`) and `wineboot -u`:

```
identity        DESKTOP-RMVTA4H, disk "NVMe INTEL SSDPEKNU020TZ" serial <drawn>, C:\ 3ADF3380
ipconfig /all   enp61s0 B0-25-AA-XX-XX-XX   wlp62s0 5C-80-B6-XX-XX-XX   (identity.env agrees exactly)
host truth      enp61s0 b0:25:aa:xx:xx:xx   wlp62s0 5c:80:b6:xx:xx:xx   -> the answers are the drawn ones
computer name   ComputerName / ActiveComputerName / Tcpip\Parameters\Hostname / %COMPUTERNAME% all
                DESKTOP-RMVTA4H, where all four read POP-OS an hour earlier
System\BIOS     GIGABYTE / AERO 15 X9 / AERO 15 X9 / FB11C / 07/15/2019 / SKU "To be filled by O.E.M."
System          SystemBiosDate 07/15/2019; SystemBiosVersion "GIGABYTE - 20190715" (one-element multi-sz)
MountedDevices  \??\Volume{…0043} = 8033DF3A  = LE bytes of 3ADF3380;  vol c: -> 3adf-3380
play            up (pid 1631660 1631718) -- launcher window rendered on the patched build
CPU (unchanged) CentralProcessor\0: Intel64 Family 6 Model 158 Stepping 10, i7-9750H, GenuineIntel, 0xa20 MHz
```

Not closed by any of this, as written then: `GetSystemFirmwareTable` does not consult the override key. That
has since been measured and a fix is in the source tree — see "What `GetSystemFirmwareTable` answers" below.
Nothing here has run inside a `Client.exe` session yet — the launcher is the deepest thing exercised, until
the 20:02 session above.

## What `GetSystemFirmwareTable("RSMB")` answers — measured 2026-12-06 20:40, plus the ntdll hunk for it

`build/probe/smbscan.c` (+ `smbscan64.exe`, `smbscan32.exe`) asks for the table and decodes it; run in a
throwaway prefix (`~/Games/scratch/smbpfx` — the live prefix was not touched, a wine process started there
while NGS runs is not a cleared-safe action). Wine builds the answer itself: an 8-byte prologue
(`calling_method, major, minor, revision, DWORD length`) then the structures, no `_SM_` entry area, 489 bytes,
`EnumSystemFirmwareTables` reports 4; identical bytes from i386 and x64.

| structure | what it answers today |
|---|---|
| 0 BIOS | `Intel Corp.` / `QCCFL357.0140.2021.0812.1143` / 08/12/2021 |
| 1 SYSTEM | `Intel(R) Client Systems` / `LAPQC71B` / `K63036-304` / "System Serial Number" / SKU `BQC71BUBU6000` / family `QC`; UUID `d7:79:65:…:2e` (this install's machine-id, host part masked here) |
| 2 BOARD | `Intel Corporation` / `LAPQC71B` / `K54900-303` / serial `<this board's real serial, masked>` |
| 3 CHASSIS | `Intel Corporation` / `1.0` / "Chassis Serial Number" |
| 4 CPU | `Socket #0` / `GenuineIntel` / `Intel(R) Core(TM) i7-9750H CPU @ 2.60GHz` |

Every earlier note in this file calling that "Wine's built-in table, byte-identical on every Wine install in
the world" is **wrong**. In `dlls/ntdll/unix/system.c` the Linux branch of `create_smbios_data()` (:2313) reads
this host's `/sys/class/dmi/id/*` through `get_smbios_string()`; the static-constant `#else` branch an earlier
hunk edited (:2503) is dead code on Linux, so that hunk bought nothing. `get_system_uuid()` (:2247) reads
`/var/lib/dbus/machine-id` — here `<this install machine-id, masked>`, this install's machine id, stable across
reboots — and `get_board_serial()` renders those same bytes uppercase as the board serial because
`/sys/class/dmi/id/board_serial` is root-only. So the firmware table leaks the box model, the BIOS revision
and the machine id twice, next to a registry that says GIGABYTE AERO 15 X9.

Hunk landed in the source tree (`dlls/ntdll/unix/system.c`, ~90 lines): `get_identity_smbios_string()` opens
`\REGISTRY\MACHINE\Software\Wine\Identity\SMBIOS` with `NtOpenKey`/`NtQueryValueKey` (the unixlib links no
`RtlInitAnsiString`/`RtlAnsiStringToUnicodeString`/`RtlUnicodeToUTF8N`, so names are widened with a local
`asciiW()` and the `REG_SZ` data re-encoded by `utf16_to_utf8()`); `get_machine_string()` prefers the key over
the sysfs read for the 11 BIOS / system / board / chassis strings; `get_system_uuid()` takes a drawn `UUID`
value before it will fall back to machine-id, and `get_board_serial()` then follows it automatically.
Not yet built: the last `make` failed on the ANSI helpers, the rewrite has not been compiled. Still to do:
`identity_gen` has to draw `SMBIOS_UUID` (deferred — `core/start_mabi.sh` cannot be edited while a `watch`
census has it open), then build, `cp -al` the runner to `wine-12.0rc1-h2` with only `x86_64-unix/ntdll.so`
replaced, verify with `smbscan64` in the scratch prefix, and switch the saved runner when no session is live.

## The shipped PE images are not as hardened as recorded — measured 2026-12-06 20:45

`strings` on the images `Client.exe` maps (prefix `system32/*.dll` are symlinks into `wine-12.0rc1-h1`):

| image | `/home/<user>…` paths | self-identifying text |
|---|---|---|
| `x86_64-windows/ntdll.dll` | **402** (11 inside the mapped `.rdata`) | version resource description `Wine builtin DLL`; `wine_get_version` 0 ✓ (renamed) |
| `system32/kernel32.dll`, `kernelbase.dll` | 167 / 139 | `Wine builtin DLL` |
| `system32/dxgi.dll`, `d3d9.dll`, `d3d11.dll` | — | 453 / 717 / 1010 `dxvk` strings, `DxvkContext`, `DxvkInstance`, tag `v3.2-11-…` |

`objdump -h` still lists **8 `.debug_*` sections in the shipped PE** despite `-g0`: `strip`ing a copy takes
`ntdll.dll` from 4 755 096 B to 745 486 B and the paths from 402 to 19. The 19 that survive are runtime
strings, not debug info: Wine names its shared-memory sections from `__FILE__` (`dlls/ntdll/heap.c: heap.cs`,
`exception.c: vectored_handlers_section`), so `-ffile-prefix-map` is not reaching the Windows-side
(`x86_64-windows`) compile. Two build-recipe steps close most of it, no source change: strip the shipped
`*-windows` images, and pass the prefix map to that compile too.

## What NGS's own visible modules name — read off the files, 2026-12-06 20:45

`Client.exe` is packed (`.Mycode` section; 38 import entries, none resolvable) and the BlackCipher engine
lives in encrypted blobs (`appdata/BlackCipher/BlackCall64.aes`, `BlackCipher64.aes`, `BlackXchg.aes`,
`NGClient64.aes`, `config.bc`; the `.log` files are ciphertext with repeated blocks). The unencrypted pieces
that map into `Client.exe` name these:

| module | APIs it names |
|---|---|
| `nps64.dll` — the shield image the census sizes (739 044 B this session) | `GetLocaleInfoEx/W`, `GetTickCount64`, `QueryPerformanceCounter` |
| `nmcogame64.dll` | `GetFileVersionInfoA`/`SizeA`, `GetLocalTime`, `GetLocaleInfoEx`, `GetTickCount*`, `QueryPerformanceCounter`, `VirtualQuery` |
| `nmconew64.dll` | `GetAdaptersInfo` (adapters/MAC), `GetVolumeInformationW` (volume serial), `GlobalMemoryStatus`/`Ex` (RAM), `CreateToolhelp32Snapshot` + `Process32FirstW/NextW` (process list), `GetFileVersionInfoA`, `VirtualQuery`, locale/time |
| `bdcap64.dll` (screen capture, 15.8 MB, Intel IPP sections) | `GetVolumeInformationA`, `DwmIsCompositionEnabled`, `VirtualQuery`, `QueryPerformance*`, and CUDA: `cuDeviceGetCount/GetName/GetAttribute/ComputeCapability` |

None of those four contains `GetSystemFirmwareTable`, `SetupDi*`, WMI or any Linux path string — so the
firmware-table read, if it happens, is inside the encrypted engine. It is still worth closing: the answer is
currently this box.

## The last client session — 2026-12-06 01:09→01:20 (findings recorded, nothing landed)

Recorded only: no script, config or prefix change was made after this session, and the `watch` census
started for it is still running (pids 814925 / 814935, ends at 7200 s or when the last process exits).

**The stack that was actually running**, read off the live processes and `session.log`, not off the command
line I typed:

| piece | value |
|---|---|
| wine build | `~/Games/runners/wine-12.0rc1` — `wine-12.0-rc1`; proof: `client.exe`'s loader was `wine-12.0rc1/files/lib/wine/x86_64-unix/wine-preloader`, `wineserver` from the same build, `MABI_RUNNER=` in the client's own environment |
| GPU build | `~/Games/runners/GE-Proton11-16-x86_64` (saved `GPUBUILD`). `wine-12.0rc1` ships no `files/lib/wine/dxvk` at all, so every D3D/Vulkan dll in the prefix comes from the GPU build |
| prefix | `~/Games/mabinogi/pfx` (`#arch=win64`), the verified 16 GB install |
| DXVK for `Client.exe` | `v3.2-11-ga541938e36e0587-GE-Proton(dirty)`; prefix `d3d9.dll` 6 615 040 B md5 `e1ecbe817e1e…` — md5-identical to GE-Proton11-16's copy (`dwproton-11`'s is `d23faaf77df7…`, `dwproton-10`'s `e7ea51d93ec7…`) |
| swapchain | `1912x936`, 3 images (`session.log` lines 1183+; final `Game: Client.exe` block) |
| pins | `WINEDLLOVERRIDES=winemenubuilder.exe=d;d3d9,d3d11,d3d10core,dxgi,d3d8=n;d3dx9_43=n` — the last entry is new, carried by `MABI_DLLOVERRIDES` |
| `system32/d3dx9_43.dll` | the client's own `appdata/D3DX9_43.dll`: 2 401 112 B, PE32+ (DLL) x86-64, no `Wine builtin DLL` marker, so `link_runner_dlls` skips it and it survives a runner switch |
| rest of the library set | `DXVK_DLLS` (5, pinned) + `VKD3D_DLLS` (2, copied unpinned) + `libvkd3d-*` + `nvapi64 nvofapi64 openvr_api_dxvk` + ICU 68, the 15 `RUNTIME_DLLS` re-pinned to the runner's copies, xalia (`PROTON_USE_XALIA=1 XALIA_SUPPORTED_ONLY=1`), `/dev/ntsync` live, `DXVK_CONFIG=dxvk.maxFrameRate = 144; dxvk.hud = fps` |
| GPU reporting | **not** hidden: no `DXGI: Hiding actual GPU` line in this run's block (`mabi.env` has no `dxgi.hideNvidiaGpuInfo`), unlike the known-good Lutris config — still an open variable |
| machine identity | never applied: no `pfx/.mabi-identity`, no `identity.env`. The identity patch series is inactive, so this result is independent of it |

**The cause of the untextured world.** `d3dx9_43` is a Wine builtin, and which copy answers for it differs by
wine build: dwproton's wine-10 resolves the client's import to the app-directory copy, wine-12.0rc1 resolves
it to the builtin — and the builtin drags Wine's whole second D3D stack into the same process.

| the client's mapped images | wine-12, builtin reachable (broken) | wine-12 with `d3dx9_43=n` (this session) |
|---|---|---|
| D3DX9 | `system32/d3dx9_43.dll` → the runner's builtin | `…/Nexon/Library/mabinogi/appdata/D3DX9_43.dll` (native) |
| brought in with it | `d3dcompiler_43`, `d3dxof`, **`wined3d`**, **`opengl32`** | none — count 0 for that whole family |
| D3D9 device | `system32/d3d9.dll` + `dxgi.dll` (DXVK) | identical |

That is two D3D9 stacks in one process: the device, the scene and the presented image are DXVK's, while every
texture, font atlas and sprite the client builds through D3DX9 lives in a wined3d device DXVK never shows —
flat grey ground, black band for the sky, a `Message` dialog with a title and no body text, a double-drawn
membership line, then frozen on `Logging in…`. With the name pinned native and a real Windows copy in place:
zero `wined3d`/`opengl32` images, no `pending losable resources` line in the log at all, in-world with
textures and the DXVK fps HUD holding the 144 cap (user screenshot), ≥167 s of uptime at 3.85 GiB RSS.
`bash -n` clean; no rebuild of Wine was involved — the same `wine-12.0rc1` binary, prefix and DXVK.

**What the section below got wrong.** The two stray `export`s explain *why wine-12 was in use*, not why the
world had no textures. `dxvk.numCompilerThreads = 1` is not the cause: the identical symptom reproduced on
this prefix, whose `mabi.env` holds only the frame cap and the HUD. The scratch-prefix and mixed-builtin
observations there stand; the render diagnosis does not.

**The session as the census recorded it.** Files: `logs/ngs-watch-20261206-011340.{csv,detail.txt}`,
`logs/ngs-watch-20261206-011619.{csv,detail.txt,-sockets.txt}` (362 KB of 2 s TCP samples).

```
01:15:43  launcher_s=3   game_s=3   procs=10 game=1 shield=638524 bc_mods=2 threads=69 tcp=5 socks=12 aes=1 surfaces=6
01:18:22  launcher_s=3   game_s=2   procs=10 game=1 shield=638604 bc_mods=2 threads=68 tcp=5 socks=12 aes=1 surfaces=6
01:20:24  launcher_s=125 game_s=124 procs=8  game=0 shield=659060 bc_mods=0 threads=0  tcp=0 socks=0  aes=0 surfaces=0
01:22:25  launcher_s=246 game_s=-1  procs=8  game=0 …
```

- An in-world client is 10 prefix processes (1 launcher UI, 1 game, 8 launcher-family), with NGS's shield
  image at 638 KB, **2 BlackCipher mods**, 68–69 game threads, 5 TCP / 12 sockets, and peers
  `3.15.105.135:443`, `3.17.54.216:443`, `35.165.11.5:8913`, `35.160.179.201:11021`, `54.214.176.167:8002`.
- The client seen at 01:18:22 was gone by 01:20:24, with the launcher alive and the shield image *grown* to
  659 060 B while its mods went to 0 — the shape the census was written to catch. The user was closing the
  session at that moment, so **kick vs. clean exit is not established**: no crash-dump or `session.log`
  exit-status check was run, and the two rows sample the client only at 2 s and (absent) 124 s.
- Only one row per 120 s: a client that lives under two minutes can be missed entirely. For the next
  measurement use `watch 10` (the script's own default), not 120.

**Drift I introduced during that session, and the rule it teaches.** At 01:13:40 I started a census with the
plain saved config; `link_runner_dlls` runs for *every* subcommand, so it relinked 619 `system32` builtins to
`dwproton-10.0-26` while the wine-12 session was live. Ownership in the prefix now reads

```
system32: 673 dwproton-10.0-26 · 35 GE-Proton11-16 · 32 wine-12.0rc1
syswow64: 667 dwproton-10.0-26 · 45 GE-Proton11-16 · 30 wine-12.0rc1
```

Already-mapped modules are unaffected, but Wine resolves a builtin by path *at load time*, so the clients that
started at 01:15:40 and 01:18:22 — spawned by a launcher still running wine-12's preloader — were loading
dwproton-10's builtins. Their rows are not clean comparisons; the maps dump quoted above (client pid 805122,
01:11) **is**, taken inside the clean window 01:09:30→01:13:40. Rule: while a session is live, drive the
script with `MABI_NO_PIN=1` (plus the matching `MABI_RUNNER=`) so nothing repoints the prefix under it.

**Open at the time; item 1 landed later the same day (see "Landed for the wine-12-only work").**

1. ~~Put `d3dx9_43` in the pinned-native set and place the client's own copy, keeping the name out of
   `link_runner_dlls`' relink sweep.~~ Done: `GAME_OWNED` + `game_dll_src`/`game_dll_stale`/`link_game_dlls`,
   both relink sites, `dll_overrides`, `status`, `probe`.
2. Decide whether wine-12.0rc1 replaces the saved pair, and re-run the identity question separately — this
   render fix says nothing about NGS tolerance.
3. Re-measure the in-world session at `watch 10`, and establish whether the ≤124 s exit was the user or NGS.
4. `identity_write`'s silent no-op was fixed earlier in this session (`:305-313,322`, `bash -n` only): its
   behavioural proof is still the missing `identity : drew a fresh identity into …` line, i.e. no launch has
   exercised it since.

## The rendering failure of 2026-12-05 — resolved 2026-12-06
**The render question below is superseded** by the section above: the same untextured client reproduces on
this prefix with this wine-12.0rc1 and this DXVK, and the cause is Wine's builtin `d3dx9_43` bringing
`wined3d` + `opengl32` into the process. The prefix/target drift recorded below is real and still worth
reading; `dxvk.numCompilerThreads = 1` is not the cause.

**Cause: two `export`s left in an interactive shell, not a missing runtime.** The client came up and painted
only *untextured* geometry — flat grey ground plane, a black band where the sky goes, a `Message` dialog with
its title but no body text — then sat frozen on `Logging in…`. Measured against the working prefix on the same
box, nothing was absent: the eight pinned D3D/Vulkan dlls are md5-identical in both prefixes, the VC++/UCRT set
is the same 15 files, the client is 16 GB / 2891 files / `10200.manifest.hash` in both, and `Client.exe`'s own
DXVK logged only `Found device: NVIDIA GeForce RTX 2070`. What differed was the *target*: those runs drove the
scratch prefix `~/Games/mabi-wine12` (created by `wine-12.0rc1`, still holding 19 of its 740 `system32` links
inside that build) with `wine-12.0rc1`, and the A/B with GE-Proton's wine-11 — never the saved pair — against
that folder's `mabi.env`, which carries `dxvk.numCompilerThreads = 1`, one shader-compile thread.
`MABI_GAMEDIR` and `MABI_RUNNER`, exported for the wine-12 experiment, outrank
`~/.config/mabinogi-launcher/config` for every later command in that shell, so the drift was invisible: the
config went on naming `dwproton-10.0-26` + `GE-Proton11-16`. Unset and re-run and it renders: `wine-10.0
(CachyOS)` with DXVK 3.2-11 pinned on `~/Games/mabinogi/pfx`, textured world, no stall, HUD and 144 cap as
configured (user-confirmed).

Measured on the way, worth keeping:

- `WINEDLLOVERRIDES` carrying `NxOverlay_x64=;NxOverlay=` is a dead end. The launcher comes up, login works,
  and clicking Play spawns *no client*: census row `game_s=-1 procs=7 launcher=7 game=0 bc_mods=0`, nothing in
  `AppData/Local/CrashDumps`, `session.log` never logs `Game: Client.exe`. Put those two entries back and the
  next click launched it. Nexon's overlay is not removable that way, so it is not a way to shrink the
  anti-cheat surface either.
- The scratch prefix's log carries `D3D9DeviceEx::Reset: Device reset failed due to pending losable resources.
  Remaining resources: 1` ×4 plus endless `Presenter: Got VK_SUBOPTIMAL_KHR, recreating swapchain` at 1912x936
  while the mapped window is 1568x799. Not reproduced on the verified pair; still open (see Known below).
- There is no objective black-screen detector through X11 here: `XGetImage` on the root window fails under
  Xwayland, so a pixel-sampling watchdog dies at once. The presenter lines in `session.log` are the signal.

**Fixed:** `env_oneoff` (`core/start_mabi.sh:139-145`) names every inherited `MABI_*`; `play` prints it in the
launch banner (:873), `status` prints it under the prefix line (:1252), and `probe` answers `oneoff=` (:1243)
for the web interface. Verified with `bash -n`, and with `status` twice under `env -i`: a clean environment
resolves `dwproton-10.0-26` + `~/Games/mabinogi/pfx` and prints no such line; re-exporting
`MABI_GAMEDIR`/`MABI_RUNNER` prints `one-off     : MABI_GAMEDIR=… MABI_RUNNER=… (from the environment, nothing
saved)`.

## The problem that was open on 2026-12-03 — resolved 2026-12-04

**Cause: Wine's builtin i386 `d3d9.dll`/`dxgi.dll` sitting in `SysWOW64`.** `nexon_client.exe` is PE32, so
it loads the 32-bit dll, and on a builtin Chromium's GPU process never starts — the login `BrowserWindow`
is created hidden and shown on first paint, so no window ever appears. Both the prefix seed
(`files/share/default_pfx`) and a plain `wineboot` leave that pair there, and until today
`install_mabi_debian.sh` and `start_mabi.sh` pinned `system32` only, on the assumption that Wine ≥ 9 serves
32-bit apps from the 64-bit dlls — it does not when a `SysWOW64` dll of that name exists. `dxvk_stale` and
`--check` only looked at `system32` too, so both interfaces reported everything clean. The pre-revamp
installs worked because Proton's own `proton` tool copies DXVK into both arch trees; replacing it with
hand-seeding dropped that half. Measured: copying the builtins back reproduces the windowless run and
`--check` fails with `prefix d3d dlls are not <runner>'s copies: d3d9/syswow64 dxgi/syswow64`;
`start_mabi.sh play` re-pins and `Nexon Global Launcher` 1024×650 maps `IsViewable` with a
`--type=gpu-process` child, still up at 120 s. The record below and the hypotheses after it are kept —
every one of them is wrong, but each test is reusable.

Symptom in the fresh default prefix (`~/Games/mabinogi`, launcher 322 files, `bin/` 271 MB):

1. `nexon_launcher.exe` (frozen-Python bootstrap) starts, maps a 360×152 window **"Nexon Updater"**,
   then exits with `return code : 0` (`nexon_launcher_report.txt`).
2. `nexon_client.exe` — Electron 22 coreapp, **PE32 (32-bit)** — does start (confirmed by running it
   directly through `start_mabi.sh wine`). Its own log (`enable_debug` marker turns DEBUG on) stops at

     ```
     \main.js:84 - app start 4.7.15
     __conf\config.js:177 - Nexon Launcher version: nxl-hotfix-26.11.27-814-9f9210d-coreapp-4.7.15 sessionId: ...
     __utils\localdb.js:38 - Session file not found: C:\users\steamuser\AppData\Roaming\NexonLauncher\nxa_session.db
     ```

   and never reaches `localization\localization.js:19`, which the working prefix prints next.
   Depending on the run, a `nexon_client.exe` window is mapped at t≈3 s and then disappears, or the
   process sits there mapped and never paints. Wine reports **no** unhandled exception and no
   crashpad dump is written, so nothing dies noisily.
3. `nexon_runtime.exe` (`nrt.log`: `zmq mode : stdio`, `==> started pubsub server`,
   `==> forward_lines start`) and the Chromium `CrGpuMain` / `CrUtilityMain` children survive, so
   `status` / `probe` keep saying "running" after the UI is gone.

The same coreapp in `~/Games/mabi-t5` reaches, today, with these very scripts:

```
localization\localization.js:19 - locales_by_regions : {...}
mclient\main.js:21 - "User Data" in Windows Registry: {}
\main\windows-handler.js:218 - open_window => main login
\main\windows-handler.js:121 - create_window => main https://nxl.nxfs.nexon.com/nxl/login?index_tag=live
```

So the divergence is between `localdb.js:38` and `localization.js:19` — inside
`app.on('ready')` → `initConfig()` → `runModules()` (`main/m-loader.js`) in `main.js`.

### Ruled out, each by a direct A/B

| Suspect | How it was excluded |
|---|---|
| Wine build | GE-Proton 11-16 and dwproton 11.0-17 in the *same* prefix stop at the same log line |
| VC++ runtime dlls | every copy in the prefix (`system32` and `syswow64`) md5-matches the runner's own; `mabi-t5` holds symlinks into dwproton and works |
| winetricks verbs | this prefix had `vcrun2010/2012/2013/2015 d3dcompiler_43 d3dx9`; dlls re-pinned afterwards, still stops |
| Chromium launch args | the full Lutris set (`--no-sandbox --disable-gpu-sandbox --disable-features=CalculateNativeWinOcclusion --disable-backgrounding-occluded-windows --disable-renderer-backgrounding --disable-background-timer-throttling`) changes nothing |
| Launcher install files | the two launcher folder trees are identical; `app.asar` md5 `4ad39e341b0ec74c1152d3c3f569f609` in both |
| `bin/config.json`, `bin/modules`, `bin/nexon_client/bin`, registry `Install Directory` / `User Data="{}"` | identical in both prefixes |
| GPU sandbox | `--disable-gpu-sandbox` is set; the old `GPU process exited unexpectedly` loop is gone |

### The ranked hypotheses — all of them wrong, kept because each test is reusable

1. **The `disable-gpu` marker file.** `main.js:74` turns `...\Nexon Launcher\disable-gpu` into
   `app.commandLine.appendSwitch('disable-gpu')`. That marker exists in the failing prefix and *not*
   in `mabi-t5` — it is my own leftover from an earlier GPU experiment, and a never-painting window is
   exactly what a disabled GPU path in Electron looks like.
   Test: `rm` that marker (and the other stray file `bin/nexon_client/resources/app.asar.orig`) in
   `~/Games/mabinogi/pfx/.../Nexon Launcher/`, then `./core/start_mabi.sh play`.
2. **Stdio IPC to `nexon_runtime.exe`.** `play` starts Wine with `</dev/null`
   (`core/start_mabi.sh`, play case: `wine_env setsid "$WINE" "$EXE" "${ARGS[@]}" >"$LOG" 2>&1 </dev/null &`),
   while `nexon_runtime.exe` runs a ZeroMQ pubsub in **stdio** mode and `main/m-loader.js`
   `require`s `nrt-api/nrt`. An EOF-on-stdin pubsub could leave the coreapp blocked.
   Test: `/tmp/stdin-test.sh` runs the launcher with a stdin that stays open
   (`sleep 70 | … start_mabi.sh wine nexon_launcher.exe --disable-gpu-sandbox`) and samples.
3. **Electron profile state.** The only profile difference found: `mabi-t5` has
   `WebStorage/` and `databases/`, the failing prefix does not.
   Test: rename `AppData/Roaming/NexonLauncher` (fresh profile), and separately copy the
   `mabi-t5` one in, and re-run each.
4. **Stale single-instance lock / orphans.** A previous session's `Cr*` children and Wine
   `SingletonLock` in the profile can make the next coreapp exit at once.
   Test: `stop`, delete `Singleton*` in the profile, relaunch.
5. **The regions fetch feeds the missing step.** `localization.js:19` prints `locales_by_regions`, and
   the direct `--enable-logging=stderr --v=1` run shows the app fetching
   `https://nxl.nxfs.nexon.com/launcher/regions/1/config.json` and
   `https://pre-nxl.nxfs.nexon.com/launcher/preview_mode_default_products.txt` (TLS finished) — but in
   another run that fetch never happened, so ordering is racy and worth pinning down with `--v=2`.
6. **Still no crash signature.** Get one with `winedbg --command "run; bt; quit" …nexon_client.exe`,
   or `WINEDEBUG=+seh,+loaddll` with crashpad's handler parked, and check whether crashpad's database
   directory exists in the profile at all (no dump has ever been written).

## Known-good references on this box

- `~/Games/lutris-test/pfx` — 17 GB, complete and verified in the original project: the client is
  there (`drive_c/Nexon/Library/mabinogi`, 16 GB, `appdata/Client.exe` 107 MB). Its working
  configuration is `~/.var/app/net.lutris.Lutris/config/lutris/games/mabinogi-lutris-test.yml`:
  custom wine `GE-Proton11-16-x86_64/files/bin/wine`, `ntsync: true`, `esync: true`,
  `DXVK_CONFIG: dxvk.hud = fps; dxvk.maxFrameRate = 144; dxgi.hideNvidiaGpuInfo = True`,
  and the `launch_args` list quoted above. Original script:
  `~/Desktop/apps/mabi/start_mabi-2026-11-30-original.sh`; guide:
  `~/Desktop/apps/mabi/Mabinogi-Linux-2026.md` ("Login + client download (~16 GB into
  `C:\Nexon\Library`) | verified").
- `~/Games/mabi-t5/pfx` — reaches `open_window => main login` today with the current scripts
  (dwproton), launcher tree identical to the failing prefix.
- `~/Games/mabinogi/ab-umu/pfx` — 17 GB, client present from an old umu A/B.

## Files involved

Our side:

- `core/start_mabi.sh` — `ARGS` (line 45, `MABI_ARGS` override), the play case (the
  `</dev/null` + `>"$LOG" 2>&1` redirection and the restart-once monitor), `launcher_window()`
  (xwininfo + `_NET_WM_PID` matching), `game_pids` / `other_sessions` (why orphans read as "running"),
  `link_dxvk` / `RUNTIME_DLLS` pinning.
- `core/install_mabi_debian.sh` — verbs, dll pinning, `--check`.
- `mabi-launcher.sh`, `ui/cgi-bin/mabi-api.sh`, `ui/index.html`, `mabi-webview` — the interface.

Launcher side (inside the prefix, under `drive_c/Program Files (x86)/Nexon/Nexon Launcher/`):

- `nexon_launcher.exe` (bootstrap; `python37.dll`, `bin/python37.zip`, `bin/modules/*.pyc`)
- `nexon_runtime.exe`, `nrt.log`, `nexon_launcher_debug.log`, `nexon_launcher_report.txt`
- markers read by the coreapp: `enable_debug` (DEBUG logging, `main.js:69`), `disable-gpu`
  (`appendSwitch('disable-gpu')`, `main.js:74`)
- `bin/nexon_client/nexon_client.exe` + `bin/nexon_client/resources/app.asar`, whose code paths are:
  `/main.js:65-150`, `/main/m-loader.js` (requires `nrt-api/nrt`, `__utils/windows-api`),
  `/main/modules/__utils/localdb.js:38` (last line printed),
  `/main/modules/localization/localization.js:19` (first line missing),
  `/main/windows-handler.js:218 / :121 / :214`
- profile: `drive_c/users/steamuser/AppData/Roaming/NexonLauncher/` — `nxa_session.db`,
  `apps-settings.db`, `installed-apps.db`, `Preferences`, `Local State`, `window-state.json`,
  and in the working prefix also `WebStorage/`, `databases/`

## Fixed 2026-12-04

- **Both arch trees pinned.** `link_src <dll> <arch>` in both scripts; the pin loop and the md5 check walk
  `system32:x86_64` and `syswow64:i386` (`nvapi64`→`nvapi` for i386, `nvofapi64` skipped — the build ships
  no 32-bit copy). `status` prints both sizes, `--check` names the dll and the tree that disagrees.
- **Prefix creation is python-free.** The runner's `proton` wrapper route, `--no-proton-prefix` and the
  "not made by a Proton tool" `FAIL` are gone: seeding `default_pfx` is the only path.
- **`core/README.md` corrected**: the "prefix origin" config row and the windowless-run troubleshooting row
  replaced by the measured cause, the "`SysWOW64` deliberately gets no d3d dlls" sentence reversed, and
  `--disable-gpu-sandbox` downgraded from "measured necessary" to inherited (that measurement was taken on
  a prefix with this same file pair wrong).

## Fixed 2026-12-03

- **Health check lied about WebKitGTK.** `ldconfig -p | grep -q …` under `set -o pipefail` reports
  failure *on success*: `grep -q` exits at the first match and the producer dies of SIGPIPE. The box
  has `libwebkit2gtk-4.1-0` 2.52.6 and was told to install it. Same class fixed at every
  `cmd | grep -q` in the core scripts (`dpkg-query`, `dpkg --print-foreign-architectures`,
  `ps -o stat=`, `xprop _NET_WM_PID`): match a captured value, not a pipe. `mabi-webview --check`
  passes, so the launcher does open its own window.
- **One game-folder setting, honoured everywhere.** `~/.config/mabinogi-launcher/config`
  (`GAMEDIR=`, `RUNNER=`), precedence env → saved → default, resolved identically by
  `core/start_mabi.sh`, `core/install_mabi_debian.sh`, `mabi-launcher.sh`, `ui/cgi-bin/mabi-api.sh`.
  New: `mabi-launcher.sh cli dir [PATH]`, CGI `dir` / `setdir` (token-gated), and a "Where the game
  lives" card with free space. Verified: token gate, a path with a space (`urldecode`), env override,
  and the AppImage bundle driving the same setting.

## Known, not yet acted on

- Orphan `Cr*` / `nexon_runtime.exe` processes make `status` report "running" when the UI is gone;
  `stop` clears them. Reporting is not the bug, but it should distinguish "launcher UI up" from
  "leftovers".
- `probe` prints a `client=` path that does not exist when the client was never installed; the health
  check reports the same fact as an explicit FAIL.
- `busybox` exists as `/usr/bin/busybox` but is not dpkg-owned (`dpkg-query` says not-installed); the
  interface needs it and works.
- The window-geometry `Reset` failure (`pending losable resources` ×4, `VK_SUBOPTIMAL_KHR` swapchain churn at
  1912x936 against a 1568x799 window) was measured on the wine-12 runs whose client had `d3dx9_43` going to the
  builtin; the fixed session logged **no** such line at all (`session.log`, count 0) at the same 1912x936. It
  tracks the broken-D3DX9 state, not the wine build.
- **Both prefixes are mixed-builtin.** `~/Games/mabinogi/pfx` after the last wine-12 launch: 651 `system32` and
  668 `syswow64` links into `wine-12.0rc1`, 35/45 still into `GE-Proton11-16`, 54/29 into `dwproton-10.0-26`
  (leftovers are names that build does not ship). `~/Games/mabi-wine12/pfx`: 721 into `GE-Proton11-16`, 19 into
  `wine-12.0rc1`. Every subcommand relinks unless `MABI_NO_PIN=1` (`core/start_mabi.sh:389`); a run in the
  scratch prefix can never be compared against the main one.
- The web interface has no display for the new `oneoff=` probe key, so the drift it now reports is invisible in
  `ui/` while visible in the terminal.
- The `d3dx9_43` native pin is now **script state** (landed 2026-12-06, `GAME_OWNED`/`dll_overrides`), so every
  route that goes through `core/start_mabi.sh` — terminal, web UI, AppImage — gets it. `install_mabi_debian.sh`
  has no equivalent step (the client's own copy does not exist at install time; the `play` self-heal places it
  on the first launch after the client is downloaded) and its `--check` does not look at that name yet.
- `watch` defaults to 10 s but I ran 120 s, so a client that lives ~2 minutes is sampled once. The last
  session's exit (client gone between the 2 s and 124 s rows, launcher alive, shield image 638 604→659 060 B,
  BlackCipher mods 2→0) is **unattributed**: kick vs. user closing it, no crash-dump or exit-status check ran.
- `watch` is still running for this prefix (pids 814925 / 814935, `watch 120 7200`, started 01:16): it ends on
  its own at 7200 s or when the prefix owns no processes.
- The identity patch series (`build/wine-12.0rc1-identity.patch`, regenerated 2026-12-06: 18 files / 971 lines —
  the saved copy listed only 3 and was stale) is exercised at the launcher level and every answer was verified
  (section above), but **never against a live `Client.exe` session**, and `GetSystemFirmwareTable` still serves
  ntdll's own SMBIOS blob rather than the override, so a client that parses the table sees the Intel NUC.
- `README.md:229` and `core/README.md:80` quote uptimes as "at the kick"; they are times to the *client
  disappearing*. The 2026-12-06 session measured the cut itself (08:29:01, `11021` and `8002` in the same
  sample, 21m16s in) and the client outlived it by 63 s because the user closed it. Docs not updated.

## **4h49m with no revocation** — the run that ended at 00:52, 2026-12-07: the longest yet, and it closed on the client's own terms

`Client.exe` pid 1780115 ran **20:02:26 → 00:52:0x**, 4h49m; census `logs/ngs-watch-20261206-234009.csv`
(15 s rows, cap 4 h) with a 2 s socket sampler and a `GAME_GONE`/`CLIENT_EXIT` watcher. That is 3× the longest
cut ever measured here (95m30s, wine-10) and ~11× the median. **Nothing cut it**: the client left the world on its
own terms. **Confirmed 2026-12-07: the user logged out with the in-game exit**, so R00-baseline is a clean
4h49m28s in world with no revocation, no cut and no crash — three times the longest survival measured on this box.
The second-precise ordering from the 2 s sampler:

| time | event |
|---|---|
| 00:51:52 | chat `52.41.162.90:11023` still ESTAB (fd 489); game `54.214.176.167:8002` still ESTAB |
| 00:51:52→54 | chat connection closes (fd 489 gone from the 00:51:54 sample) |
| **00:51:54.341** | the client writes its **character-select portrait** (`Temp\381E.tmp`, 98 304 B) — the screen it shows when it is out of the world |
| 00:51:54→56 | game `:8002` closes (last ESTAB row 00:51:54) |
| 00:51:56 | the client is still working: **new** connection fd 424 → `34.208.111.89:80`, and `52.192.97.213:443` re-established on a fresh fd (496, replacing 504) |
| 00:51:58→00:52:00 | its remaining HTTPS connections (`3.17.54.216:443` ×2) close one by one; 3 sockets left, then fewer |
| 00:52:02.636 | last write to `BlackCipher64.log` (+12 580 B for the run, `BlackCall64` +10 672, `NGClient64` +2 536) — the anti-cheat flushing its own records |
| 00:52:10 | census sample: no game process. Watcher: `CLIENT_EXIT 00:52:19`. Launcher still up (7 processes) |

Contrast with the measured revocation of 08:29:01 the same day (`logs/ngs-watch-20261206-080652-sockets.txt`):
`35.160.179.201:11021` and `54.214.176.167:8002` were ESTAB at 08:28:59 and **every** `client.exe`-owned socket
was gone in the very next 2 s sample — **0 owned lines for the 63 s the client then lived**, sitting at character
select (portrait `CF8F.tmp` 08:29:01.669). A revocation takes the whole socket set at once and leaves a
socket-less client; this run closed sockets progressively over 8 s while still making new connections, which is a
client-side shutdown, not a kick. `BlackXchg.log` (the NGS exchange log) stayed at 31 756 B across all three
dumps of the run — no re-handshake, no renegotiated session.

Zero `FIN_WAIT`/`CLOSE_WAIT`/`LAST_ACK` in the 47 777 socket lines is **not** evidence of an RST: the sampler runs
every 2 s and those states last 1-2 s, so it can step straight over them. The ordering above is the signal.

### The character-select portrait: a second-precise "left the world" marker (new instrument)

`pfx/drive_c/users/steamuser/AppData/Local/Temp/####.tmp` — always exactly **98 304 bytes**, a 128×256 JPEG of the
selected character, one per session end, all 12 hashes distinct (so real renders, not cached art). Written whenever
the character-select screen renders: on leaving the world, and **again every 30 min while that screen stays up** —
`2a77.tmp` 12-05 19:59:07.544 and `e0.tmp` 20:29:07.506 are 30 min apart to the 100 ms, which is what proves the
client was still alive and at character select 30 min after that session's connection died.

Two consequences for the record:

1. **The 4h49m run never left the world.** One portrait in the whole of 2026-12-06-afternoon/12-07-early-morning,
   at 00:51:54, i.e. at the end. A revocation throws the client back to character select (the 08:29 case), so the
   absence of a portrait during the run covers the 22:17-23:40 gap where no census was running.
2. **Process death is not the kick.** Census `ngs-watch-20261205-193232.csv` has `game=1` in 231 of 240 rows,
   continuously 19:32:49 → 20:45:55, while its `g_tcp` fell 6 → 2 — the client lived 47 min past its
   19:59:07 world-exit. So the *time to the cut* table earlier in this file (wine-11 / wine-10 / wine-12 rows) gives
   upper bounds on the connection, not the cut. From now on `watch` reports `cs_age` (seconds since the newest
   portrait, `-1` if none) in every row, and `ngs_snapshot` copies the newest three portraits next to the
   anti-cheat dump.

### The `.log` ciphertext, measured block-wise (checklist item now closed)

16-byte block census of `logs/bc-20261206-2002-event/` vs the live dump at 00:10 (`-alive2`):

| file | size | blocks | blocks inside a repeat | top repeat | blocks absent from the live dump |
|---|---|---|---|---|---|
| `BlackCall64.log` | 324 060 | 20 253 | 6 326 (31.2 %) | ×14 | 496 |
| `BlackCipher64.log` | 353 260 | 22 078 | 4 396 (19.9 %) | ×8 | 700 |
| `BlackXchg.log` | 31 756 | 1 984 | 264 (13.3 %) | ×3 | 0 |
| `NGClient64.log` | 82 876 | 5 179 | 452 (8.7 %) | ×3 | 144 |

Byte-level autocorrelation on the last 32 KiB of each file shows **fixed record sizes**: the strongest lags are
40 (39.8 % of bytes equal to the byte 40 later) for `BlackCipher64`, 48/208 for `BlackXchg`, 112/116/224 for
`BlackCall64`, 156/312/104 for `NGClient64`. So these are constant-length encrypted records, deterministic: the
same plaintext record gives byte-identical ciphertext, which is why block-wise differencing works.

The **repeating-XOR-key hypothesis is dead**: entropy is 7.94–7.95 bits/byte, the maximum per-column byte frequency
at the best period is 0.027–0.089 (a repeating pad over ASCII would give ≫0.3), and `c[i]^c[i+L]` is printable only
24.6–39.8 % of the time — the same as random. So it is not a repeating pad over text; crib-dragging has no handle.
What is usable is the structure: record size, repeated-record count, and the set of blocks unique to one dump —
plus `BlackXchg.log` as a free tripwire, since it only moves when NGS re-handshakes.

## The display path, measured 2026-12-07 01:35 — and `build/probe/dxvkcfg64.exe`

Session stack: `cosmic-session` (2015) → `cosmic-comp` (2096, 8.5 % CPU idle, 350 MB) → **`Xwayland :1 -rootless`**
(2127). So this is a Wayland session and `DISPLAY=:1` is Xwayland: every game frame is drawn by the dGPU, then
composited by `cosmic-comp`, then scanned out by the iGPU.

DRM topology, read from `/sys/class/drm`:

| card | driver / PCI id | connectors |
|---|---|---|
| `card0` | `nvidia`, `10DE:1F10` (RTX 2070 Max-Q) | `DP-1`, `DP-2`, `HDMI-A-1` — all **disconnected** |
| `card1` | `i915`, `8086:3E9B` (UHD 630) | **`eDP-1` connected**, `intel_backlight` present |

That is why the 4h49m run logged 61 `i915 … Atomic update failure on pipe A`: the panel hangs off the iGPU, so each
frame crosses devices (2070 renders → copy → i915 scanout) and the i915 scanout deadline is what slips. The dGPU has
three physical outputs sitting unused — an external monitor on `card0` removes the copy, the compositor hop and the
i915 path in one move. Nothing was changed; the cable work is the user's.

`build/probe/dxvkcfg64.exe` (source `dxvkcfg.c`, `x86_64-w64-mingw32-gcc -O2 -s -o dxvkcfg64.exe dxvkcfg.c -ld3d9`,
run `MABI_NO_PIN=1 core/start_mabi.sh wine build/probe/dxvkcfg64.exe`) closes the loop between "I set a DXVK option"
and "the renderer used it": it loads `d3d9.dll` and prints DXVK's own two blocks. Measured with the staged config,
`Found config env` and `Effective configuration` both carry all three keys (`dxvk.maxFrameRate = 60`,
`dxvk.hud = fps,frametimes`, `dxgi.maxFrameLatency = 2`) — live, not typos. It also reports what a Windows process
is told about the GPU, the same surface `NxOverlay_x64` / `NexonAnalytics64` can read:

* **adapter count 1** — the iGPU is not visible to D3D9 at all (a Windows hybrid client normally sees two).
* adapter 0 = `NVIDIA GeForce RTX 2070 with Max-Q Design`, vendor `0x10de` device `0x1f10`: **not hidden**, unlike the
  old `-pcos` build, which logged `DXGI: Hiding actual GPU, reporting 0x1002 / 0x73df`.
* `GetAdapterIdentifier` driver version **32767.65535.65535.65535** — DXVK's placeholder. No Windows driver reports
  that, and this is a field the game's own telemetry reads.
* desktop mode 1920x1080 @ 144 Hz.

Negative result, recorded so nobody re-tests it: `__NV_PRIME_RENDER_OFFLOAD=1` and `__GLX_VENDOR_LIBRARY_NAME=nvidia`
are already in `wine_env`; repeating them on the command line changes nothing — the
`libEGL warning: pci id for fd 33: 10de:1f10, driver (null)` / `egl: failed to create dri2 screen` lines are Mesa's
EGL probing the NVIDIA PCI device, 5 occurrences in both runs, and no live Wine process maps `swrast`/`swl_dri`, so
nothing is falling back to software GL.

Preflight after all of it: `core/install_mabi_debian.sh --check` → **nothing is missing**; `wine-12.0rc1-h1`,
`gpu dlls GE-Proton11-16 (v3.2-11)`, client 16 G, toggles line exactly as staged.

## The idle hitch, measured inside a live session (2026-12-07 08:0x)

The HUD during a quiet standstill read `min: 3.8 ms  max: 101.2 ms` with a flat baseline: one long frame, then a
catch-up burst (the 3.8 ms). The frametime graph spans only a couple of seconds, so that picture is a single stall,
not sustained lag. Sampling the live client (pid 3341054, 67 threads, `nice -6`, ~0.75 core busy standing still):

| measured | value | what it rules out |
|---|---|---|
| involuntary context switches over 10 s | **0** (voluntary 67, utime +755 jiffies) | the scheduler is not preempting the game; the desktop load is not stealing its core |
| `scaling_cur_freq`, all cores, two samples | **3.50–3.87 GHz** with `powersave` + `min_perf_pct=17` | the pstate floor is **not** the hitch cause — the cores are already at boost; `min_perf_pct` stays a general stability measure, not a fix for this |
| `i915 … Atomic update failure` in the kernel since 07:55 | **0** (last session: 61) | the PRIME scanout path is not stalling frames tonight |
| DXVK `**skew:**` lines in `session.log` | **0** (last session: 381) | the queue-depth change (`dxgi.maxFrameLatency = 2`) took away the systemic jitter |
| per-thread CPU, 6 s | `dxvk-frame` **≈40 %** of a core continuously, `dxvk-cs` 3 %, submit 2 % | the frame limiter spins; ~0.3 core goes to DXVK's pacing at cap 60, which is the price of the cap, not a fault |

What is left as the cause is inside the client's own frame — asset/animation work on content that appears while the
character does not move (other players, effects, weather). No host knob explains a 101 ms frame that happens with
no preemption, at boost clocks, with an empty kernel error log.

Shader cache, settled with the file descriptors rather than guesses: `DXVK_STATE_CACHE_PATH=$GAMEDIR/GLCache` in
`wine_env` does nothing (removed), because DXVK opens its cache inside the prefix anyway and the client holds those
fds for the whole session — `/proc/3341054/fd` shows `f4f89bd7bbc040d2.dxvk.bin` + `.lut` open since 07:55, and
session.log prints `Cache: 6 shaders (22 kB)` for it. The launcher's Chromium GPU process (pid 3340686) holds the
other file, `345fce18d61ce295.dxvk.bin`, 64 shaders / 78 157 B.

**So the cache is kept.** The client's file has been 22 931 B since 2026-12-04 (an identical-size copy sits in the
abandoned `steamuser` profile), which is why its mtime never moves: the game's D3D9 fixed-function pipeline compiles
about six shader combinations, all of them within the first seconds of a session, and afterwards there is nothing
dirty to flush. Neither `stop` nor a crash can lose anything that matters, and neither tonight's new
`dxgi.maxFrameLatency = 2` nor the cap change produced a new hash file, so those keys are not part of the hash.

Corollary, and it retires a hypothesis: shader compilation is **not** the source of the 101 ms idle spike — every
shader the game uses is loaded at startup. `build/probe/dxvkcfg64.exe`, extended to hold a device open for 2000
drawn frames over 60 s, also never wrote a cache of its own, which is what pointed here instead.

## The spike generator found: the window extent does not match what the game asks for

Read live at 08:35, with `session.log` time-stamped by a `tail` into `logs/session-ts.log`:

```
xwininfo:  0xe600004 "Mabinogi": ("client.exe" "client.exe")  1912x1058+0+0  +4+68
DXVK:      Requested Presentation Parameters  - Width: 1920  - Height: 1080     (41 of these)
DXVK:      Buffer size: 1912x1058                                              (95 of these, 14 requests matched)
08:35:26 info:  Presenter: Got VK_SUBOPTIMAL_KHR, recreating swapchain
08:35:35 info:  Presenter: Got VK_SUBOPTIMAL_KHR, recreating swapchain
08:35:42 info:  Presenter: Got VK_SUBOPTIMAL_KHR, recreating swapchain
```

The compositor tiles the window to 1920−8 × 1080−22 and the game keeps asking for 1920×1080, so the presentation
surface is reconfigured roughly **every 7-9 seconds**, and each `VK_SUBOPTIMAL_KHR` makes DXVK destroy and rebuild
three 1920×1080 images plus its frame limiter (`Setting timer interval to 1000 us`, `Changing present mode:
VK_PRESENT_MODE_FIFO_KHR`). That is a 100 ms-class stall on a schedule, and it is the same event the 4h49m log
counted as `97 D3D9DeviceEx::ResetSwapChain`. The counts split: 90 `VK_SUBOPTIMAL_KHR` recreations against 55
`ResetSwapChain` calls carrying the game's own parameters, so DXVK's suboptimal path and the game's own resets are
both in play, with the mismatched extent as the trigger for both.

The census now carries `sw_subopt`, `d3d_reset`, `gpu_mhz`, `gpu_util` per row, so every future session times the
churn against everything else. Secondary measurement while capped at 60 fps: `clocks.sm` sits at **405-915 MHz of a
2100 MHz ceiling** at 17-36 % utilisation with `clocks_throttle_reasons.active = 0x…01` (GPU idle) — a candidate
second cause of the same spikes, and the reason `gpu_mhz` is in the row.

## Fullscreen at 08:40: churn gone — and the 4.5 GB of swap explained

After the game was put into fullscreen the window is `1920x1080+0+0` and the churn stopped dead:
`VK_SUBOPTIMAL` +0 per 20 s (132 frozen), `ResetSwapChain` frozen at 95, `Setting display mode` frozen at 32, all of
them at 08:41. The `max: 438.8 ms` frame in the HUD belongs to the mode transition (40 device resets and 32
display-mode sets inside 08:40-08:41), not to steady state — checklist item 11 is confirmed as the fix for the
every-8-seconds spike.

What the remaining stalls were blamed on first: **Pop's swap policy** — **superseded by the 08:55 measurement two
sections down**, kept as the audit trail. `pop-default-settings-zram.service` creates a 16 G **zstd zram at priority
1000**, ahead of the 4 G encrypted disk swap, and Pop sets **`vm.swappiness=180`**. So
`pgsteal_anon` says 26 GB was pushed there since boot, and nothing brings it back on its own (`SwapCached 0.0 GB`,
`pgsteal_proactive 0`). The game holds **0 MB** of swap; `omp` (1.6 GB), `cosmic-comp` (159 MB), `cosmic-files`
(150 MB), `python3` (114 MB) and `Xwayland` (77 MB) hold the rest, and the compositor faulting a zstd page back in
is a stall inside the frame path. Evidence it is real: PSI `io some avg10=29.49 full avg10=23.42` — 4.2 s of every
15 s spent stalled on IO — while `nvme0n1`/`nvme1n1` moved 0 MB/s and `zram0` took one request in that window. The
census now carries `majflt` and `swap_mb` per row to time it against the HUD.

GPU side, same pass: `clocks.sm` 660-915 MHz at 15-42 % utilisation, **P5**, and `nvidia-smi -q -d PERFORMANCE`
reports `Idle: Active` — the dGPU is parked between capped frames, which is why `sudo nvidia-smi -lgc 1200,2100`
stays on the list as the next live A/B.

## Applied at 08:55: the host changes, and the theories they killed

`vm.swappiness` 180 → **10**, persisted in `/etc/sysctl.d/99-mabi.conf`; `swapoff` + `swapon` drained zram
**4.5 GB → 0 B**, which put `cosmic-comp`'s 163 MB and `Xwayland`'s 79 MB of swapped pages back in RAM
(RSS 356→516 MB and 96→175 MB; available RAM 18 → 15 GiB). One trap: a plain `swapon /dev/zram0` puts the device
back at priority **−1**, so it needs `swapon -p 1000` to restore Pop's ordering.

The measurement that kills the swap theory: **`pgmajfault +1` and `pswpin +1 page` per 15 s**, before *and* after
the change, and `client.exe` held **0 MB** of swap to start with. Nothing was faulting pages in, so zstd
decompression was never inside a game frame. Drain the swap if you want the RAM back; it is not a stall fix.

Item 12 also measured dead: `sudo nvidia-smi -lgc 1200,2100` prints `All done.` and then does nothing — `clocks.sm`
stays **885 MHz** and `-q -d CLOCK` answers `Applications Clocks … Requested functionality has been deprecated`
(driver 595.104.2 on a Max-Q 2070). Reverted with `-rgc`; clocks unchanged. And at a capped 60 fps the dGPU runs
15-42 % utilisation, so it has headroom.

What the ~30 % `PSI io` stall actually is, from a 20 s D-state sampler: `kworker/u49:2+i915_flip` (the iGPU
page-flip worker waiting on vblank — normal blocking that PSI accounts as io) and **`tccd`, the Tuxedo Control
Center daemon** (pid 915, `systemd` unit active), whose main thread sits in D state polling EC sensors. Neither is
NGS or the game; the kernel log holds zero i915/DRM errors in the window.

Steady state after the fullscreen change, read straight from the census: `sw_subopt 132` frozen, `d3d_reset 95`
frozen, `swap 28 MB`, `majflt +0` per row, gpu 885 MHz at 14-34 % utilisation. The one measurement still missing is
the HUD's own steady-state min/max (idle, then in a fight) with `hud full` — everything the shell can see is quiet.

## Session B, 09:06: stopped, relaunched, and the fix held

`stop` was clean (0 prefix processes, `anticheat` inactive, 0 sockets) and the fresh session came up in the same
mode: `xwininfo -root -tree` shows `"Mabinogi" ("client.exe") 1920x1080+0+0`, `Map State: IsViewable`,
`_NET_WM_WINDOW_TYPE_NORMAL`, `_NET_WM_STATE` empty — **borderless**, not exclusive fullscreen, so the compositor
still owns the surface. The mode is stored in the registry (`[Software\Nexon\Mabinogi]`: `WindowMode=1`,
`Width=1920`, `Height=1080`), which is why a restart does not undo it.

Startup churn for the new session: 39 `ResetSwapChain` and 78 `Setting display mode: 1920x1080@0` inside
09:07-09:08 (loads and character select), then nothing — `VK_SUBOPTIMAL` total **1**, `+0` per 30 s while playing.
Session A's steady state at the same point was +4 subopt / +1 reset per 8 s, so the relaunch did not bring the
spike generator back.

Two things to keep honest about this comparison: (a) the relaunch also changed **DXVK** — A logged
`v3.1.1-198-…-pcos`, B logs `v3.2-11-…-GE-Proton(dirty)` and the prefix's `d3d9` md5 now matches
`GE-Proton11-16-x86_64`, so DXVK is a second variable that moved; (b) present mode was `IMMEDIATE` in **both**
sessions (54 of 59 swapchains across the day), so `dxvk.maxFrameRate = 60` is the only thing capping frames — the
compositor is not gating, and `dxgi.syncInterval` is still worth its own test.

Host side stayed quiet through it: swap 28 MB, `client.exe` 0 MB swapped / 3.7 GB RSS, GPU 420-675 MHz at
P8/P5 and 22-34 %, `PSI io some` ~33 % (the iGPU flip worker and `tccd`, already accounted for).

## 09:2x: the spikes are not the network, and the panel turns out to be 144 Hz

Ruling the network out with the game running, from the live socket and the radio:

```
game socket 35.160.179.201:11021   rtt 101-126 ms   rttvar 4.6 ms   minrtt 87.7 ms
chat socket 54.214.176.167:8002    rtt 143 ms       rttvar 18 ms    minrtt 99.5 ms
TcpRetransSegs delta over 60 s     0                (no loss, no timeouts on that path)
90 s per-second socket sampling    no delivery gap; rcv_rtt 361 ms = the server's burst cadence
Wi-Fi (only uplink; enp61s0 has no carrier)  −46 dBm, quality 64, discarded 0, 6 missed beacons
CPU: client.exe 1.08 of 12 cores (dxvk-frame 40 %, main 36 %), BlackCipher64 26 %, loadavg 2.5-3.3,
     run-queue wait 0 ms, read_bytes 38 MB for the whole session
```

So the ~100-143 ms to AWS us-west-2 is a constant input delay, never a spike, and nothing local is starving: the
render path is still quiet (`VK_SUBOPTIMAL 1`, `ResetSwapChain 39`, both frozen).

What is wrong instead is **pacing**. `/sys/kernel/debug/dri/1/i915_display_info` shows the eDP (BOE
NV156FHM-N4G) scanning `"1920x1080": 144 342050 1920 2028 2076 2080 1080 1090 1100 1142` — 342.05 MHz /
2080 / 1142 = **144.00 Hz**, matching the EDID. The game runs capped at **60** with **IMMEDIATE** presents (it asks
for no vsync), so cosmic-comp holds each game frame for 2 or 3 refreshes — 13.9 ms vs 20.8 ms — which reads as a
perfectly good average frametime with uneven motion and an occasional slip, exactly the reported shape. Staged for
the next launch: **`cap 72`** (72 × 2 = 144 exactly). If that does not remove it, the next single variable is
`dxvk dxgi.syncInterval 1` so presents queue on vblank rather than being self-timed sleeps.

## 09:4x: caught the spike objectively — it is the game's main thread, not the render path

Session C (cap 72, IMMEDIATE, `1920x1080`). Sampling `dxvk-frame`'s `schedstat` every 200 ms for 120 s: whenever
that thread takes **zero timeslices**, no frame is being produced. Twelve such windows, in clusters:

```
09:44:24.96 0.2 s   09:44:26.52 0.2 s   09:44:28.08 0.2 s   09:44:29.66 0.2 s
09:45:28.88 0.2 s   09:45:30.89 0.6 s   09:45:32.45 0.2 s   09:45:34.04 0.2 s   09:45:35.61 0.4 s
```

Clusters ~60 s apart, and inside one a frame-production blackout every ~1.5 s — which is what "every 5-10 seconds"
feels like. An earlier 60 s run caught 72 of 600 windows (12 %) inside a heavier cluster, so the rate depends on
what the character is doing.

Per-thread CPU *during* those windows vs outside them:

```
thread            during freezes   whole capture
client.exe (main)      2666 ms        112755 ms      ← the only thing running
dxvk-frame                0 ms         36309 ms      ← idle: no frame is produced
dxvk-cs                   1 ms          5272 ms
dxvk-submit               0 ms          2329 ms
dxvk-queue                0 ms          1215 ms
process total           2.87 s (1.20 cores) vs 165.14 s outside (1.40 cores)
```

So while the picture freezes, the game's main thread has ~1 core pinned and is **computing**, not waiting; DXVK's
whole thread family is idle because there is nothing to render. That puts the blackout in the game's own logic
(combat/entity/scene/UI work, or injected anti-cheat code running on that thread) and out of DXVK, the GPU,
cosmic-comp and the network — all of which were already measured quiet. Stack sampling (gdb/perf) is deliberately
not used: attaching to an NGS-protected process is what BlackCipher looks for.

Next variables, cheapest first: what the player is doing when a cluster hits; the game's own effect options
(`NoEffectOption`, `DummyCharRenderMode`); and the runner A/B (`MABI_RUNNER=GE-Proton11-16-x86_64`) to see whether
wine-12.0rc1-h1 makes the blackout worse — the project's main question either way.

## 10:2x: the crowd is the ceiling — and a correction to the numbers above

The sampler's arithmetic was wrong in two places, so read the section above with this table instead.
`/proc/<pid>/task/<tid>/schedstat` is `<run_ns> <wait_ns> <timeslices>`; the first parser took
`wait_ns` for timeslices, and a per-window busy percentage was scaled twice. Re-measured with the real
fields and the real window length (208-210 ms, the sampler's own cost):

| capture | length | main thread | `dxvk-frame` | zero-frame windows |
|---|---|---|---|---|
| 09:43:50 (Session C, cap 72) | 126 s | 89.5 % of a core | 28.8 % | 12 (2.00 %) |
| 09:50-09:53 (the EPP A/B) | 63 s ×2 | 97.8 % | **0.1 % — nothing was being presented** | 0, and that count is void: no frames the whole time |
| 09:53:42-10:04:07 | 630 s | 48.2 % | 43.7 % | 3 (0.10 %) — 0.2 s at 10:00:25, 0.4 s at 10:08:45 |

What the frame thread really is turned out to be **DXVK's frame-rate limiter**: it wakes (and burns CPU) only when the
game actually reaches `dxvk.maxFrameRate` and has to wait. Alone in a field at ~70 fps against a cap of 72 it used
43.7 % of a core; in the same crowd at 8.9 fps against the same cap it used 0.0 %. So **zero timeslices means
"below the cap", not "no frame was produced"**, and every stall count in this file for below-cap crowd play is
invalid, including the 2.00 % figure above. The metric that survives is main-thread saturation.

Then the measurement that settles the question, read off the DXVK HUD by the player on one character:

| scene | fps | main-thread cost per frame |
|---|---|---|
| alone in a field | **70** (cap 72 is reachable) | ~14 ms |
| city, 15 players visible, camera zoomed out | **8.9** | — |
| instrument in the city, 10:24:32, 19 s | 14.8 frames/s | **67.9 ms** at 100.8 % of one core |

So the ceiling is Mabinogi's engine: its single main thread does per-visible-player work (entity update
plus UI text), and at 15 players it costs ~68 ms per frame against a 13.9 ms budget — a 5-10× overload,
while DXVK's threads are idle and the dGPU sits at 36 % on 360 MHz clocks. Wine, DXVK, cosmic-comp and
the network are not in the way. That also retires two ideas: a frame cap cannot help below the cap, and
CPU pinning cannot recover a 10× overload (the main thread does migrate a lot — affinity `fff`, 82
migrations in 15 s on a single-die 9750H — but the pin A/B was dropped as unmeasurable against this).

Host notes measured on the way:

- `EPP` moves the clock the main thread rides on: single-core busy loop pinned to cpu3 reached
  **3504 MHz at `performance`, 3300 MHz at `balance_performance` (+6 %)**. But
  `com.system76.PowerDaemon` (profile `Balanced`) owns it: sysfs writes revert within 5 s, and even
  `sudo system76-power profile performance` (which does set "CPU: 17 % - 100%, Turbo") leaves EPP back at
  `balance_performance`. `thermald` and TUXEDO's `tccd` are also active. Not worth fighting for 6 % when
  the crowd costs 5-10×.
- The stall-heavy capture ran at 85 °C package, the clean ones at 53-57 °C, so boost behaviour is part of
  why the 2 % stall rate fell to 0.1 %; the player's activity is the other part and is not separated here.

New subcommand, because this is a game-side knob set: `./core/start_mabi.sh options` reads the values
`Client.exe` itself uses (`HKCU\Software\Nexon\Mabinogi`, `REG_SZ`; the game rewrites the whole set when
it exits, so mutations refuse while it is running), `options cheap` puts this batch at their cheapest and
prints the exact command that puts them back — `NoEffectOption`, `UseWholeEffect`, `OthersErgEffect`,
`OthersItemEnhanceEffect`, `UseGlowEffect`, `UseFootStepEffect`, `Shadow`, `ReflectionDetail`,
`MonsterNameShow`, `OthersGuildNameShow`, `PetAndPartnerNameShow`. `status` now also prints governor, EPP
and max clock with the command that would raise it, and the `dxvk` subcommand accepts the `d3d9.*` option
namespace this build carries (75 option strings, `d3d9.maxFrameLatency` among them) instead of rejecting it.

Measured A/B, same spot, ~15 players, one variable (`options cheap` off vs on):

| | HUD fps | main thread | main-thread work per frame |
|---|---|---|---|
| before (cap 72) | 8.9 | 102.1 % of one core | **115 ms** |
| `options cheap` (cap 48) | 23 | 70.2 % of one core | **31 ms** |

Per-player work got ~3.7x cheaper and the frame rate went 2.6x, with the dGPU still at ~25 % on 360-525 MHz. Spikes
remain: 216 of 299 windows still had the logic thread filling the window, and during those windows it is **100 %
busy (210 ms of the 210 ms window)**, not blocked -- no other thread takes the CPU. Focus is not a factor: main
thread 100.7 % with the game focused vs 98.3 % with a terminal in front.

But `options` writes are only partly honoured: after a session that started with all 11 cheap values, the game
restored `NoEffectOption`, `UseWholeEffect`, `OthersErgEffect`, `OthersItemEnhanceEffect`, `MonsterNameShow` and
`OthersGuildNameShow` to their original values at exit, wrote its own levels for `Shadow` (0 -> 1),
`ReflectionDetail` (0 -> 1) and `UseFootStepEffect` (0 -> 1), and kept only `UseGlowEffect=0`. Which subset was
actually honoured during the run is untested, so the durable route is the in-game Options dialog -- values written
there are values the game itself stores. Verification of the tooling: `bash -n`, `options` printing the 11 values,
and `options cheap` refusing while `client.exe` was up.

## 15:2x: measuring the one-core ceiling directly — `start_mabi.sh load [SECONDS] [FPS]`

`load` samples only the game's logic thread (`comm=client.exe` and `etimes>=60`: the engine re-execs
`client.exe` into the protected process after `.aes`, so plain name matching also picks up the loader) and
reports the mean CPU per sample and how many 200 ms windows that thread fills. With the HUD fps passed it also
prints ms of logic work per frame against the frame budget. The whole engine is that one thread: every other
client thread measured 0.0-0.3 %.

| reading | HUD fps | % of one core | windows saturated |
|---|---|---|---|
| game's own option set, standing still (15:2x) | 19 | 91.9 % | 32.7 % |
| `options cheap` crowd session (10:2x) | 23 | 66.6 % | 21.5 % |
| same crowd session, per-frame | 23 | — | 31 ms of logic per frame vs 20.8 ms budget |

`taskset -c 0` on the client, the launcher and the GeForce NOW helper (the launcher is Electron, so its own
threads were already spreading over the other cores) took the logic thread to 93.5 % with **zero idle windows**
in 40 s of an 8-player area -- and the HUD still read 19 fps, with DXVK's frametime bars never above one
16.6 ms frame and the dGPU at 25-37 % on 360-525 MHz. Idle time and work time are not the constraint; the
engine's per-object single-threaded cost is. Reading a spike with the HUD's "ms" number is arithmetic, not
observation: at 100 ms/frame a 100 % saturated thread is expected, so ms-of-logic-per-frame against the budget
is the number that separates "logic-bound" from "waiting".

## 15:2x: swap, and the monitoring run that recorded nothing

The box had 5.65 GB parked in Pop's zram (20 GB, priority 1000, runtime `vm.swappiness=180` -- the boot default
in `/etc/sysctl.d/10-pop-default-settings.conf` and `/etc/sysctl.d/99-mabi.conf` is 10). It is not the game:
`PswapEntire` for `client.exe` is 0 kB, while `cosmic-comp` holds 159 MB and `Xwayland` 77 MB. During play the
census' `majflt` column moved 0 over 5 min and 22 while clicking through menus, so those parked pages cost
nothing measurable in this session -- the swap story is a dead end for the held frames, not a fix.
`swappiness` is now 64 and `min_free_kbytes` 256 MiB at runtime (`sudo sysctl -w vm.swappiness=64
vm.min_free_kbytes=262144`); no boot-time override was written, and revert is `sudo sysctl -w
vm.swappiness=180`. The census comment that asserted 180 now says what it is for instead of pinning the value.

Bug found in `watch`: `UNTIL` went straight into `$((SECONDS + 2h))`, bash failed at run time ("value too
great for base"), the sampling loop never ran, and the run wrote a header line and nothing else. Two censuses
today (10:38, 15:19) were therefore blind while the user was playing. `UNTIL` is now parsed -- plain seconds or
an s/m/h suffix -- `EVERY` is validated too, and both fail before any file is opened. Verified: `watch 15
bogus`, `watch 15 0` and `watch x 2h` each print one error and create no CSV; `watch 15 2h` writes its first row
after one interval. A census built from the old text must be restarted after editing this script: bash resumes a
running script at a byte offset, and inserting text earlier in the file moves it.

## 16:0x: the portrait discriminator fires on a live session

The 15:31 session (census `ngs-watch-20261207-153110.csv`) ran 30 min of play and then the client died at
row 103 with the launcher up. It was **not** the watchdog: `cs_age` fell from 19102 to 3 at row 102 and
`Temp/1C68.tmp` (98304 bytes, the character-select portrait) was written at 16:01:28, 5 s before the client
disappeared -- the client left the world, drew character select, then exited, with all four peers still
ESTAB. That is the same shape as the 4h49m run's ending, not a BlackCipher revocation.

A re-entry at 16:02:18 died 22-47 s later (row 107: threads 84 -> 0, 3 peers, `cs_age` climbing 52/70/86 with
no new portrait) and produced no dump, no `Dwarf`/`CrashReportClient` output, and no launcher-side record. So
that second death has neither the logout marker nor a crash artifact: an early-exit during world entry, cause
unresolved. Watch for it recurring on entry -- a death before any portrait is written and before `threads`
reaches its steady ~67 is a different failure from a mid-play revocation.

## 17:20 - packaged: the patched build is the default runner, AppImage rebuilt, docs rewritten

What went in, and the checks that ran after the last edit.

| change | file | check |
|---|---|---|
| default `RUNNER=` is now `wine-12.0rc1-h1` (the compiled, patched build) instead of `dwproton-10.0-26-x86_64`; step 3 offers `build/wine12-h1.sh` when it is absent, prints the command, and only downloads a Proton build on request; step 4 skips winetricks for a vanilla build (it ships none) and says so | `core/install_mabi_debian.sh` | `bash -n`; from-nothing install into `~/Games/scratch/pkgcheck` with `--skip-launcher --no-run --client ...` -> exit 0, prefix seeded, 40 dlls pinned into both arch trees, `relinked 666 + 684` builtin symlinks into the patched runner, identity applied, `0 host-path values left in the hives`, scratch then deleted |
| `--check` no longer creates a prefix or writes into one: it reports a missing prefix as a problem with the install command as its `fix` line, and it no longer false-fails on a vanilla runner that has no `winetricks` | `core/install_mabi_debian.sh:585-587,545-549` | `--check` against that scratch prefix -> 7 stages ok, exactly 1 problem (`no launcher at ...`, correct, it was skipped), exit 1; nothing in the prefix changed |
| `start_mabi.sh load [SECS] [HUDFPS]` — samples the engine's one logic thread from `/proc/PID/task/PID/schedstat` (that thread's own run time, not the process total), printing % of one core, the share of 0.2 s windows it filled at >=95 %, and with the on-screen HUD fps as the third argument the ms of logic work per frame against the frame budget. The instrument replaced DXVK-frame-counter guessing: DXVK's limiter only wakes at `dxvk.maxFrameRate`, so below the cap its timeslice count says nothing about frames | `core/start_mabi.sh:1823-1862` | `cli load 3` on the live session: 43.2 % of one core, 0 of 14 windows saturated — an idle-area reading, no saturation. The crowd numbers quoted in the code comment (8.9 fps at 102 % of a core, 115 ms per frame, dGPU 25 % at 360 MHz) came from the earlier `top -b -H` sampler and need re-measuring with this one before they are quoted again |
| `watch`'s `UNTIL` takes `s`/`m`/`h` through `watch_limit` (`watch 10 8h`); the 25-column census — `launcher_s,game_s,procs,launcher_ui,game,launcher,shield,anticheat_bytes,other_prefix,bc_mods,g_threads,g_tcp,g_sockets,aes_procs,g_peers,g_surfaces,cs_age,sw_subopt,d3d_reset,gpu_mhz,gpu_util,majflt,swap_mb` — is what separates a `NGSRevocation` cut from the client leaving the world on its own: `anticheat_bytes`/`bc_mods` flat with `cs_age` falling and the portrait file freshly written means logout, `anticheat_bytes` jumping with both peers dying inside ~3 s means revocation | `core/start_mabi.sh:1348-1360` | header read back out of `logs/ngs-watch-20261207-153110.csv` and `-160401.csv` (both 30 min of live sampling); the 15:31 file is what §16:0x read |
| the builder verifies the source tarball against upstream's `sha512sums` before unpacking, and ends with the `winesysprobe32`/`winesysprobe64` acceptance gate instead of a bare `--version` | `build/wine12-h1.sh` | the h1 install in `~/Games/runners/wine-12.0rc1-h1` is what that gate accepted: `computer=[DESKTOP-...] mac=[...] vendor=[NVMe] product=[...] serial=[...] bus=17`, identical on both architectures |
| probe sources into the repo so the findings are reproducible: `winesysprobe.c` (identity surfaces, compiled 32- and 64-bit), `dxvkcfg.c` (what GPU DXVK reports), `smbscan.c` | `build/probe/` | compiled into the scratch prefix run above |
| README and `core/README.md` now describe the verified pair (h1 + GE-Proton11-16 GPU dlls), the honest anti-cheat numbers (h1 at 4h49m28s with no revocation line, unpatched wine-12 at 21m16s, wine 10 at 27m58s/43m21s/95m30s, wine 11 at 5m56s-24m58s - two samples, a correlation, not a cause), the compiled-runner-onboarding consequence for the AppImage, the one-core frame-rate finding, and the corrected `session.log` claim (`Game: Client.exe` does appear there now); the stale XaliA claim is fixed - `PROTON_USE_XALIA` is a Proton extension, so an h1 session has no `xalia.exe` (`grep -c xalia logs/session.log` = 0) | `README.md`, `core/README.md` | read back through the diff; every number traced to `ngs_status_report.md` / the censuses named beside it |
| AppImage rebuilt from this tree | `dist/Mabinogi-Launcher-x86_64.AppImage` | `./build/appimage.sh` exit 0, 1,055,224 bytes, `build/AppDir/version` = `20261207` |
| the page and the terminal reach all of it: `mabi-launcher.sh cli options|load|watch` pass through to core; the CGI gained `options`, `load`, `watch`, `watchstop`, `watchjob` with a `qparam` helper and per-prefix census state (`logs/watch.pid|.pgid|.log`, census procs scoped by `/proc/PID/cwd`, stop = group kill, page-started only — a census started in a terminal is reported and left alone); a new Diagnostics tab carries them on the existing card/pill/`pre` patterns. Two real defects fixed on the way: `#runnerOut` did not exist while both switch handlers wrote to it, so "Use this build"/"Pin these dlls" printed nothing at all (not even core's refusal to switch mid-session), and the CGI's runner fallback resolved *any* unresolvable build to `GE-Proton11-16` where core errors on a chosen-but-uninstalled build — the page could report a healthy GE state the CLI never had. The picker now sources selection, the GPU pin and built-by from `probe` (`winebuild=`/`gpupin=`) and the list's `built` column | `mabi-launcher.sh`, `ui/cgi-bin/mabi-api.sh`, `ui/index.html` | `bash -n` clean after the last edit; driven over a real `busybox httpd -f -p 127.0.0.1:4199x -h ui`: `/options` returned the 11 values verbatim, `/options?apply=cheap` was refused by core because the game is up (nothing written), unauthorised without the cookie; `/load?s=3&f=60` → 43.0 % of one core, 0 of 14 windows saturated, 7 ms of logic work per frame against a 17 ms budget; `/load?s=30x` and `until=2x` hit core's own numeric/units guards; the census lifecycle (start, refuse a second, report, stop, sockets recorder stops growing) ran in throwaway `MABI_GAMEDIR` folders only. `probe pids=` identical before and after — no wine process touched, no `play|stop`, no AppImage build by that agent |
| this box's unique identifiers masked in the docs: the real NIC MACs (`b0:25:aa:…`, `5c:80:b6:…`), this install's machine-id (which Wine publishes as the SMBIOS type-1 UUID *and* the board serial — the real board serial `MRQC…` never appeared in the docs, so the earlier row here that called the masked string "this board's SMBIOS serial" was wrong), and the prefix `MachineGuid` are now `…`/`<masked>` in `STATUS.md`, `core/README.md` and the checklist. Drawn identity values stay quoted (they are fabrications and the evidence needs them); the disk serials quoted everywhere (`JPR5IL9YSJ3N9CT7`, `VQRRTKA6A8HHEO81`) are drawn too — the real ones are `BTKA…` / `2208…` and appear nowhere | `STATUS.md`, `core/README.md`, `12-6-2026_testing_checklist.md` | `grep -rnoE "([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}|[0-9A-F]{16,32}"` over the docs returns only masked forms and drawn values; `/P:` still reads `<REDACTED-login-token>` |
| `git merge -X ours origin/main`: the box's `origin/main` had **7 commits this branch never had** (`Set the configuration verified working on this box`, `Fix runner resolution…`, `build/appimage.sh: mkdir build/tools…`, `Name the real cause of the windowless launcher: prefix origin`, `Pin DXVK in both arch trees…`, the 2026-12-03 investigation archive, and its deletion) — pushed from the Dec-5 checkpoint, so local and remote had diverged for two days. The merge applied only one hunk cleanly, and it was a trap: it re-added `dir`, `setdir`, `runner` and `setrunner` next to the newer copies, and `case` takes the **first** match, so the old `runner` (fields `runner`/`built_by`/`saved`) shadowed the picker's `runner` (`choice`/`gpu_choice`) and the old `setrunner` — which writes the settings file by hand — shadowed the one that calls `core/start_mabi.sh runner` and re-pins both arch trees. The duplicated block is deleted; one arm per endpoint remains. | `ui/cgi-bin/mabi-api.sh` | `grep -c "^  (dir|setdir|runner|setrunner))"` → 4 (one each); `bash -n` clean; read-only endpoints driven over a real `busybox httpd -f -p 127.0.0.1:41995 -h ui`: `/runners` lists all builds with `inuse`/`built`, `/dir` reports 1515.6 GiB free, `/options` the 11 values, `/watchjob` reports the user's own terminal census (pid 360751, 316 rows) without touching it, `/state` reports `winebuild=wine-12.0rc1-h1`, `gpupin=GE-Proton11-16-x86_64`, prefix 18G, client 16G. AppImage rebuilt after the fix: `dist/Mabinogi-Launcher-x86_64.AppImage` sha256 `2f5310e3d5435077513c5c61aa106620ff908eb8eb52cf973882ceb6f1783f59` |
| **Masking HEAD is not enough: history is what a push publishes.** Scanning the 28 outgoing commits (`git log -p origin/main..main`) found the real values still present in intermediate commits — the two NIC MACs, this install's machine-id in both forms, and `/P:NP12:us:0:76482433:` (the Nexon account number, next to a `<token>` placeholder) — plus 17 doc paths naming this box's user. Rewrote the **local-only** range (`git filter-branch --tree-filter … --msg-filter … origin/main..main`, text files only: `*.md *.sh *.c *.patch *.html *.svg AppRun .gitignore`, so the committed `mabi-webview` binary was never touched) with one substitution rule set: MACs to `…:xx:xx:xx`, machine-id and `MachineGuid` to placeholders, `NP12:us:0:76482433:` to `NP12:us:0:<account-id>:`, `dundell` to `<user>`. Because none of those 28 commits ever reached `origin`, the rewrite needs **no force-push**: the remote still fast-forwards from `ba6edee`. Old tip kept as branch `pre-scrub-main` (delete it, and `refs/original/`, once the push is confirmed) | whole range | `git log -p origin/main..main \| grep -cE "b0:25:aa:35:05:c0\|5c:80:b6:14:86:9c\|D77965B92ACE…\|d77965b92ace…\|d7:79:65:b9:2a:ce\|NP12:us:0:76482433\|2e6340f2-eef2-435d\|dc8cefc0-2142\|MRQC950005C6\|BTKA311101T42P0C\|2208E60E4440"` → **0**, and `grep -c dundell` → **0**; `git log --format="%s%n%b"` scan → 0; `git diff pre-scrub-main main --stat` → 5 files, 12 changed lines, all substitutions (one of them a comment in `core/start_mabi.sh`); `bash -n` clean on all six scripts. AppImage rebuilt from the rewritten tree: sha256 `530a4f5bf934153bb6cf97ddb7da3d510751d756747ffbcaf57e2b1b7990ab1d`, and `APPIMAGE_EXTRACT_AND_RUN=1 … cli stats` reports `wine-12.0rc1-h1`, the GE-Proton11-16 pin, the 16 GB client and the ten live session pids |

Not verified by any of this: that h1 is why the 4h49m28s session survived. The identity series and the build
hardening (`-ffile-prefix-map`, no build-id, renamed ntdll version exports) still move together, and the
alternating A/B in the checklist has not been run on the *packaged* configuration yet. From `dist/` the AppImage
has been smoke-tested without mounting — `APPIMAGE_EXTRACT_AND_RUN=1 ./dist/Mabinogi-Launcher-x86_64.AppImage
cli deps` answers `nothing is missing: …/pfx is ready to play` with the right build, pin and 16 GB client — but
nobody has opened its window from the AppImage since the Diagnostics tab landed: that is the last look before
this goes out as a release.

## 18:0x - the census ran out, not the session: 1h55m of play with no revocation marker

`mabi-census` (the `watch 10 2h` started at 16:04) exited at 18:04 on its own time limit with the game **still
playing** - a normal end, not a death, and the census process was not the thing being measured.

| measurement | value |
|---|---|
| client | pid 374723, `appdata\client.exe code:1622 verstr:248`, started **16:10:38**, still up at 18:05 → **1h55m** of continuous play |
| census | `logs/ngs-watch-20261207-160401.csv`, 401 data rows of 10 s; last row `launcher_s=7196 game_s=6802 procs=10 launcher_ui=1 game=1 launcher=8 bc_mods=2 g_threads=67 g_tcp=4 g_sockets=11` |
| anti-cheat state | `bc_mods=2` (both BlackCipher in-process mods intact) and **no `Revocation` string in any of today's BlackCipher logs** - `BlackCipher64.log` was still growing at 18:04 (486 KB), `BlackCall64.log` 441 KB, `NGClient64.log` 116 KB. Compare the kicked runs, which gain a `NGSRevocation` line and then lose both sockets inside ~3 s |
| peers held all session | `35.165.11.5:8913`, `52.41.162.90:11023` (game), `3.15.105.135:443`, `54.214.176.167:8002` (chat) - four, unchanging across the last 20 rows |
| GPU | `gpu_mhz` 360-420, `gpu_util` 37-38 % across the whole tail - the dGPU half-idle while the engine's one thread drives the world, the same shape `load` measured (43 % of one core, 0 of 14 windows saturated in that area) at this session's `dxvk.maxFrameRate = 48` |
| no swapchain churn, no host stall | `sw_subopt` constant at 726 and `d3d_reset` constant at 79 for the last 20 rows (the counters §3a09a88's fullscreen fix stopped), `majflt` constant at 28251 and `swap_mb` at 0 - so nothing in the host paging path is contributing to the fps ceiling |
| anti-cheat byte counters | the census's `shield` column sits at 1,088,272 while `anticheat_bytes` is 0 on this prefix: BlackCipher's bytes land in `shield` in this layout, and `anticheat_bytes` stays 0 because no `anticheat.log` is written here - the file sizes in the anti-cheat row above are the byte evidence, not that column |

That is the **third** h1 session past the hour (4h49m28s with no marker, the 30-minute one that ended at
character select on its own, and this one at 1h55m and counting), and the second with no `Revocation` line at
all. Census continued: `watch 10 4h` from 18:05:38 → `logs/ngs-watch-20261207-180538.csv` (pid 1338035). The
runner is unchanged from the packaged configuration: `wine-12.0rc1-h1` with `GE-Proton11-16`'s DXVK v3.2-11
pinned in both arch trees, `/dev/ntsync`, NVIDIA PRIME pins, and this session's toggles
`dxvk.hud = fps,frametimes; dxgi.maxFrameLatency = 2; dxvk.maxFrameRate = 48`.

Two follow-ups from reading those rows back. First, the census header was **mislabelled in the two columns that
matter most**: the printf emits `$acbytes` (BlackCipher log bytes) into the field named `shield` and the
`ngs_running` flag into the field named `anticheat_bytes`, so every pre-18:08 CSV reads `shield=1088272
anticheat_bytes=0` when the truth is `bc_bytes=1088272 ngs_service=0`. Fixed in `core/start_mabi.sh:1360` and
documented in `core/README.md`; older files keep the old header and need the swap when read. Second, that
`ngs_service=0` across a 1h55m session with no revocation is itself a datum: the Nexon shield host was not
running for the session that survived, which argues against the "missing service is the tell" reading (§15, §12).

The fix required stopping the census first — `watch` *is* this script, and it reads it as it runs, so editing it
under a live census is how a watcher starts executing garbage from a shifted byte offset. Census pid 1338035 was
stopped (SIGTERM, exit 143; its CSV had 10 clean 24-field rows, no corruption), then restarted: pid 1363453,
`watch 10 4h` → `logs/ngs-watch-20261207-180801.csv`, first row `bc_bytes=1088752 ngs_service=0 other_prefix=0
bc_mods=2` with `bash -n` clean.

## 18:47 - 2h36m with no marker: the longest session on record, and it exited through character select

The user ended the session at 18:47. Numbers from `logs/ngs-watch-20261207-180801.csv` (182 rows, restarted census
pid 1363453) and its death snapshot `logs/ngs-watch-20261207-180801-1.txt`:

| | |
|---|---|
| client | pid 374723, started **16:10:38**, last BlackCipher log write **18:47:13**, so **2 h 36 m** of one continuous session - past the 4h49m outlier's *first* hour and the longest *confirmed-clean* run here |
| census view | that census began at 18:08, so its rows measure a 2347 s window (`game_s` 2346 at the last live row, `procs` 10 -> 8, `bc_mods` 2 -> 0 within one row) - the census's own numbers are window-relative, the 2h36m comes from the client's start time |
| how it ended | a character-select portrait buffer (`AppData/Local/Temp/3FEC.tmp`, 98304 bytes) was written at **18:47:04** - that screen rendered just before the client went away, and the launcher processes went away too (nothing from this prefix is running now). A kick leaves the launcher up and kills only the client; this looks like a logout through character select and a closed launcher |
| marker | none: no `Revocation` string in any of today's BlackCipher logs (`BlackCipher64.log` 498,640 B, `BlackCall64.log` 451,736 B, `NGClient64.log` 118,936 B, all flushed at 18:47:10-13, `BlackXchg.log` untouched since 16:10:46) |

Fourth h1 session past the hour (4h49m28s, ~30m ending at character select, 1h55m, 2h36m), and still nothing in
the anti-cheat logs to correlate. `ngs_service=0` through the whole thing again.

## 19:0x - publishing the runner instead of making every user compile it

The setup gap: the AppImage ships scripts and UI (1.06 MB), and the verified runner `wine-12.0rc1-h1` was a
download nothing - `install_mabi_debian.sh` could only *offer to compile it* (30-60 min) or fall back to a vendor
runner, and the vendor runners are the ones measured getting cut at 5m56s-95m. Three changes, all still local:

- **`build/wine12-h1.sh` gains `--build-prefix PATH` plus `MABI_BUILD_JOBS` / `MABI_BUILD_NICE`.** Why: `--prefix`
  is baked into `bin/wine`, `bin/wineserver` and the unix-side libraries, so the current runner's bytes contain
  `/home/dundell/Games/runners/wine-12.0rc1-h1/files/{bin,lib}` - a published asset would ship our username. It is
  only a fallback: `strace` on a copy at `~/Games/reloc-test/w` opened `.../w/files/bin/../lib/wine/x86_64-unix/ntdll.so`
  and **zero** paths under the baked prefix, then `wineboot -i -u` built a prefix and `syswow64\cmd.exe` answered
  `%PROCESSOR_ARCHITEW6432%` = AMD64. So baking `/opt/mabinogi-runner` changes no behaviour and removes the leak.
  A neutral-prefix build of the same recipe (upstream sha512, same patch, `-O2 -g0 -fno-ident
  -ffile-prefix-map`, `-Wl,--build-id=none`, `--enable-archs=i386,x86_64`) is compiling now into
  `~/Games/runners-pub/wine-12.0rc1-h1` at `-j10 nice -n5`.
- **New `build/runner-tarball.sh`** packages an installed runner into the release asset. It proves the identity
  marker is in *both* arch trees' `iphlpapi.dll` before and after packaging (the installer's own grep), folds
  GE-Proton11-16's `files/lib/wine/{dxvk,vkd3d-proton,nvapi,icu}` + `files/lib/vkd3d` (~130 MB) inside so one
  download covers wine *and* graphics - `start_mabi.sh:link_src` looks under `$RUNNER/files/lib/wine/dxvk` for
  exactly that - strips debug sections from every dll/exe/sys/so, drops `files/include` (70 MB), `*.a`,
  pkgconfig/cmake, the `widl/wrc/wmc/winegcc/winemaker/winebuild/mc` toolchain and the Mono/Gecko cabinets,
  embeds `BUILD/` (the build script, the patch, this script, `.mabi-build`) and `RUNNERMETA`, refuses to publish
  if any machine path or game string survives, and finishes by extracting the asset into a fresh path and running
  the prefix/32-bit/identity/strace checks on the *stripped* tree. Measured savings driving it: `icu.dll`
  (i386) 55,011,213 -> 8,051,074 bytes, and the two `*-windows` trees hold 1.58 GB of the 1.7 GB install.
  The game-string scan is deliberately **case-sensitive**: a case-insensitive pass matches stock Wine text -
  `mshtml.h` holds 12 `ngClient` and `bdaiface.h` 35 `ngService` substrings - and would block an honest build.
- **`core/install_mabi_debian.sh` now downloads that asset first.** The `wine-12.0rc1-h*)` branch probes
  `https://github.com/ETomberg391/Mabi-on-Linux/releases/download/runner-<name>/<name>.tar.xz` (`MABI_RUNNER_URL`
  overrides it) and only offers the source build when that 404s; the source build now passes
  `--build-prefix /opt/mabinogi-runner` too. After fetching, if the runner ships its own `files/lib/wine/dxvk/version`
  and `--gpu-build` was not given, the GPU build resolves to the runner itself, so the install stops being two
  downloads (~340 MB GE-Proton + the runner) and becomes one. The existing `fetch_runner` verification path
  (`$url.sha512sum` sidecar, then `$RUNNERS/*.sha512`) is reused unchanged, so the packaging script writes
  `<asset>.sha512sum` in the dwproton format.

Nothing is published yet: the asset does not exist upstream, `bash -n` is clean on all three scripts, and the
end-to-end fetch test has to run against the finished asset (serve `dist/` over http and point `MABI_RUNNER_URL`
at it) before the release exists. Not verified by any of this: that stripping debug sections is invisible to
BlackCipher - the PE `.debug_*` sections are not loaded, and the smoke test proves the prefix and the 32-bit path
still work, but the anti-cheat's own view of module bytes is unmeasured, so the published runner has to earn its
session length in play like every other build did.

## 20:0x - the asset exists, the fetch path is measured, and one install was moving another's DXVK

**The asset.** `dist/wine-12.0rc1-h1.tar.xz` - **105 MB** (109,518,572 bytes), sha512 `549866269fd2…d4e4af1`, sidecar written in the dwproton format. Staged tree 1729 MB → **542 MB** with `strip --strip-all` on 1527 images plus the dev-file and Mono/Gecko trims. Its own checks pass on the *stripped* tree: `wineboot -i -u` rc=0, `cmd /c ver` → `Microsoft Windows 10.0.19045`, `syswow64\cmd.exe` → `wow64=AMD64`, the `Identity` marker in both arch trees' `iphlpapi.dll`, and `strace` showing **0** opens under the baked `/opt/mabinogi-runner`.

**The leak `-ffile-prefix-map` does not catch.** The first neutral-prefix build still carried `/home/dundell/Games/build/wine-12.0-rc1/dlls/imm32/imm.c` in PE `.rdata` - 12 copies in `imm32.dll`, 23 in `ntoskrnl.exe`. `strip --strip-debug` leaves the COFF symbol tables that hold it; `--strip-all` removes them (`imm32.dll` 657,066 → 131,086). The real fix is the build root: `MABI_BUILDDIR=/var/tmp/mabinogi-build` gives `/home` hits 0 (12/23 `/var/tmp` copies remain, which name no user). Worth recording plainly: the *installed local* runner carries the same hits (12 / 23 / 1 in `bin/wine`), so this was never about the published copy being special.

**Two of the packager's own files tripped its machine-path scan**: the generated `MABI_RUNNER_README.txt` (it interpolated `$RUNNERS`) and the `BUILD/*.sh` provenance copies (this repository's own comments and die messages quote local paths). The archive now escapes `$RUNNERS` in the README, normalizes those two spellings to `$HOME` **in the copies only**, and says so in `RUNNERMETA`; the scan no longer hardcodes `/home/dundell` (it derives `/home/$user`, which is the same test without embedding it). Binaries are never edited by hand.

**A build-script edit while the build runs cost 35 minutes.** Bash re-reads a running script from its byte offset, so inserting ten comment lines in `build/wine12-h1.sh` mid-compile made it parse garbage at the next command: `syntax error near unexpected token '('` at line 212, after 2117 s of compiling. Objects survived; the re-run installed in 145 s. Same hazard as `watch`. Rule: never edit a script that is executing.

**The fetch test was invalid the first time, and that found a real bug.** Run 1 (`MABI_RUNNERS=<scratch> MABI_RUNNER_URL=http://127.0.0.1:8099/…`) downloaded and verified the asset, but the prefix it created was bootstrapped by the *installed* runner, because `~/.config/mabinogi-launcher/config`'s box-wide `RUNNER=` line outranked everything - and step 4 then **rewrote that same box-wide `GPUBUILD=` line** to the scratch path, moving DXVK under the live installation. `status` on the live prefix confirmed it: `gpu dlls from: ~/Games/build/ftest/runners/… -- pinned`, `d3d9 in use : NOT …`.

**Fix, one rule everywhere: a prefix's own records outrank the box-wide setting.** Precedence in installer, `start_mabi.sh`, and the CGI: `MABI_*` env → `--runner`/`--gpu-build` → `$PREFIX/.mabi-runner` / **new** `$PREFIX/.mabi-gpu` → the saved `RUNNER=`/`GPUBUILD=` lines → default. `runner NAME` now rewrites `.mabi-runner` (it used to write only the setting, so the prefix kept naming the build that first created it and a repair would undo the choice), `gpupin` writes `.mabi-gpu` alongside the setting, and a recorded build that is not on disk falls through to the default with a note instead of dying inside step 4. `MABI_RUNNERS` is honoured by all three entry points now - measured before the fix: the scratch install left `pfx/drive_c/windows/*/…` links pointing at `~/Games/runners/…`, a build it never downloaded.

**Live box repaired and re-recorded:** `gpupin default` (GE-Proton11-16: DXVK v3.2-11-ga541938e3, vkd3d-1.1-5788-g020fc9441), then `runner wine-12.0rc1-h1`; `pfx/.mabi-runner` = wine-12.0rc1-h1, `pfx/.mabi-gpu` = GE-Proton11-16, `d3d9` md5-matches GE in both trees (6,615,040 64-bit / 7,483,392 32-bit), config back to sane values. Note the locally built runner has **no** `files/lib/wine/dxvk` - `gpupin follow` refuses it, correctly - while the packaged asset ships DXVK inside, so a fresh install from the asset is one download with the pairing self-contained.

**Fetch test, valid run** (private `XDG_CONFIG_HOME`, scratch `MABI_RUNNERS`, `--skip-launcher --no-run`): 40 s total - `published asset` → `sha512 verified against the release asset` → extract → `the wine build ships its own DXVK (v3.2-11-ga541938e3): no second download` → `identity: … patched build` → `prefix up: #arch=win64, wine-12.0-rc1` → d3d set pinned into both trees → `VC++ runtime dlls already this build's copies`. The scratch prefix's records name the scratch tree and `syswow64\kernelbase.dll` symlinks into it; the live config came out untouched.

**Still open before this is a release:** publish the two files (`gh release create runner-wine-12.0rc1-h1 … dist/wine-12.0rc1-h1.tar.xz{,.sha512sum}` - never commit the archive, `dist/` is gitignored), then run one from-nothing install against the real GitHub URL in a clean folder. The caveat from the last section stands: stripping `.debug_*` from the modules is unmeasured against BlackCipher's view of module bytes, so this runner has to earn its session length in play like every other build.

## 21:0x - published, and a from-nothing install over the network works

**What went live.** The push landed (`origin/main` = `2e57089`, 32 commits, 17 text files, 650 KB). Two releases now carry the runner: `v1.0.3` (AppImage + runner together, which is how they ship) and a dedicated tag **`runner-wine-12.0rc1-h1`** with the same two files. The published sidecar is byte-identical to the local one (`549866269fd2…d4e4af1`), and the archive answers `content-length: 109518572` ✓ our build exactly.

**`VS Code Sync` nearly cost an afternoon.** Sync ran `pull --rebase`, which drops merge commits; our history contains `73b0d5e Merge remote-tracking branch 'origin/main'`, so replaying the 31 non-merge commits onto `ba6edee` re-created the old pre-merge line on top of the merged result and conflicted in 7 files on its very first pick. `git rebase --abort` restored `2e57089`; `origin/main` was already an ancestor, so a plain Push was a fast-forward with nothing to pull. `git config pull.rebase false` is set in this repo so a future pull merges instead of linearizing. Rule for this repository: **Push, never Sync**, while the history carries that merge.

**Two installer bugs, found by running it.** (1) `[ -n "$MABI_RUNNER_URL" ]` under `set -u` killed the install with `MABI_RUNNER_URL: unbound variable` at the probe - the variable is optional, so it needs `${MABI_RUNNER_URL:-}`. (2) The new "recorded build is not installed here" note fired when the *default* was simply missing, printing the same path on both sides of the arrow; it now fires only when a recorded or saved build differs from the default, because a missing default is what step 3 is about to download.

**Where the asset is looked for.** The `wine-12.0rc1-h*` branch probes in order and reports which answered: `$MABI_RUNNER_URL` → `releases/download/runner-<name>/<name>.tar.xz` → `releases/latest/download/<name>.tar.xz`. Measured after the tag was created: `ok published asset: https://github.com/ETomberg391/Mabi-on-Linux/releases/download/runner-wine-12.0rc1-h1/wine-12.0rc1-h1.tar.xz`, then `sha512 verified against the release asset`.

**From-nothing install over the real network** (`--dir ~/Games/mabi-e2e`, private `XDG_CONFIG_HOME`, scratch `MABI_RUNNERS`, launcher bootstrap included): **53 s**. 105 MB download → `sha512sum -c` **OK** → `prefix up: #arch=win64, wine-12.0-rc1` → 6 fonts linked → d3d/vkd3d/nvapi/ICU pinned into `system32` **and** `syswow64` from the build's bundled DXVK (`syswow64\d3d9.dll` a regular 7,483,392-byte file) → `VC++ runtime dlls already this build's copies` → `NexonLauncherSetup.exe` 7,880,968 bytes from `download.nxfs.nexon.com` → bootstrap 4 files → `relinked 666 + 684 builtin dlls … to <the downloaded tree>` (`syswow64\kernelbase.dll` → `…/ftest/runners/wine-12.0rc1-h1/files/lib/wine/i386-windows/kernelbase.dll`) → `2071 registry values moved onto C:`, `0 host-path values left`. `.mabi-runner` and `.mabi-gpu` both name the downloaded tree. A second run over the same folder (repair path) exits 0 without re-downloading and without changing the outcome.

**Not measured yet:** the launcher's first run out of that new prefix - `bin/` (~250 MB) download and the login window - so the published *stripped* build has still never shown a login page, only a working prefix, a 32-bit process and the identity marker. That is the next thing to test, and the `.debug_*` strip stays unmeasured against BlackCipher either way.

## 12:5x (12-08) - solved: a fresh prefix now paints the login page, by shipping a verified prefix skeleton

**Supersedes "A *fresh* prefix still paints only the launcher frame" (12-07 21:40).** The from-scratch install now reaches the login page, and it is reproducible from a script. Not because the cause is understood - it is not - but because the state that carries it can be captured and unpacked.

**The discriminator, which is what made this debuggable.** The launcher logs one line that decides everything, `windows-handler.js:161 - did-finish-load main`. A working prefix fires it ~1.3-3.4 s after `did-finish-load tooltip`; a fresh prefix never fires it, while `create_window => main <login URL>` and the local `nxl://file/template/electron-tooltip.html` page both complete. Chromium's network service is fine in the broken prefix (100 request jobs, 94 `HEADERS_RECEIVED`, QUIC carrying packets, the same page hosts fetched, the page's own tag-manager scripts running), so the main frame's load event is what never completes; the coreapp then exits with code 0 per `nexon_launcher_report.txt`. No crash, no dump.

**What was excluded, each by a transplant run of ~60 s on a scratch prefix:**

| arm | brought into the fresh prefix | result |
|---|---|---|
| 1 | GE-Proton's `default_pfx` hives | blank |
| 2 | `ProgramData/Nexon` (incl. `NGS/NGService.exe`) + `AppData/Local/{Temp,dxvk}` | blank |
| 3 | `Common Files/Microsoft Shared/VC` (`msdia100.dll` 799,568 B) + `redist/` | blank |
| 4 | `Roaming/NexonLauncher` - cookies, `Local Storage`, 18 MB Electron profile | blank |
| 5 | `patch/9f9210d2…` blob + MSI/DirectX residue + openxr/vrclient | blank |
| 6 | the whole 16 GB client tree, by symlink | blank |
| 7 | `C:\windows\NGService.exe` (4,299,144 B) + `[System\ControlSet001\Services\NGS]` | blank |

Arm 7 was worth killing properly, because the service *looks* like the gate: `Start=3` (manual), `nexon_client.exe` is the only payload file containing `OpenSCManager`/`StartService`/`NGService`, and Nexon's own NSIS setup exe cannot create it - its entire payload is 4 files (`nexon_launcher.exe`, `logo.ico`, the legal docx, `uninstall.exe`), so the service arrives with the *game install*, which needs a login: chicken-and-egg. It is still **`STATE: 1 STOPPED`** in the prefix that logs in, and `pgrep NGService` is 0 there. Dead.

**Payload equality, checked properly this time.** `bin/` in all three prefixes: 309 files, 247 MB, **zero md5 differences**. So the `patch/` blob that exists only in the live prefix is inert, and every "different launcher build" idea is gone.

**The fix, and its honest status.** `core/golden_prefix.sh` captures the working prefix (`export`) and unpacks it elsewhere (`restore`). What ships is Windows state only - 602 MB compressed, 6,658 entries - with the game content (`drive_c/Nexon`, 15.8 GB), the whole launcher install, the login session (`Roaming/NexonLauncher`), run-time `Temp`, shader cache, `ProgramData/Nexon` and every log/dump stripped. Nexon's installer and the launcher's first run then supply all of their own bytes, so the tarball holds no game and no launcher payload. **The cause is still unidentified**: the necessity of that state is proven only by the fact that nothing else reproduces the page.

**Two traps worth remembering.** (1) `tar -T list` **recurses into directories listed**, so pruning with `find` is not enough - the first export came out **16 GB with 52,984 entries** because `./drive_c` dragged the client tree back in. `--no-recursion` makes the list authoritative. (2) A captured skeleton carries the exporting machine's `MachineGuid` (`2e6340f2-…`); `restore` now rotates it (plus `HwProfileGuid`) in the text hives, with no wineserver live. MAC, disk serial, hostname and the C:\ volume serial do not need rotating - `start_mabi.sh` rewrites them from a per-folder `identity.env` on every launch, and the new install drew its own (`DESKTOP-SYY0PDV`, GUID `f046fc54-…`).

**Installer changes.** `--skeleton FILE`, default `dist/pfx-skeleton.tar.zst` when present, now the preferred prefix source; `--no-skeleton` keeps the wineboot path for A/B. The stage-4 comment records the seven negative arms so nobody re-runs them. Fixed a real trap found by running it: `--launcher-setup cache/NexonLauncherSetup.exe` (relative) reached wine as `Z:cache\NexonLauncherSetup.exe` and stage 5 died with an empty launcher dir; the path is `realpath`-ed now.

**End-to-end proof, one command chain, 12:57.** `export` → `install_mabi_debian.sh --dir ~/Games/mabi-shipped --launcher-setup … --runner wine-12.0rc1-h2 --gpu-build GE-Proton11-16-x86_64` (`restoring … from the verified prefix skeleton`, `rotated 1 identity GUID(s)`, `prefix up: #arch=win64, wine-12.0-rc1`, `launcher bootstrap installed: 315 files, 258M`) → `play` → `create_window => main` 12:57:10.736 → `did-finish-load tooltip` 12:57:11.240 → **`did-finish-load main` 12:57:14.388**, and the user confirmed the login page on screen. An earlier manual variant (`~/Games/mabi-golden`) reached the same line at 12:50:40.171.

**Ship-side, done the same hour.** The skeleton is *fetched*, not bundled: `fetch_skeleton()` in
`install_mabi_debian.sh` probes `$MABI_SKELETON_URL` → `releases/download/pfx-skeleton/…` →
`releases/latest/download/…`, pulls the `.manifest` beside it, and `golden_prefix.sh restore` sha256-checks every
member against it. When nothing answers, the installer states the consequence out loud ("built from nothing —
measured seven times NOT to paint the login page") instead of letting the launcher open an empty frame; that
fallback was exercised end to end (probe → warning → wineboot prefix → NSIS bootstrap → relink 658+675), and
`bash -n` is clean on both scripts. `export` additionally strips `NGService.exe`, every `Mabinogi.lnk` and the
`Nexon`/`Mabinogi` start-menu and Documents directories: re-exported at **599 MB / 6,617 entries**, `verify`
reports 0 client and 0 session entries, and the only Nexon-named member left is one empty directory.
`./build/appimage.sh 2026.12.08` (1,067,512 B) ships `core/golden_prefix.sh`; `cli deps` runs from the extracted
image, and the 599 MB asset is deliberately outside it so the download path is what executes there.
**One arm still owed:** the *trimmed* skeleton's restore has not been launched (the user's launcher was up), so
the login re-check after stripping is pending. Arm 7 shows the NGS service is `STATE 1 STOPPED` in the prefix
that works, which is why stripping `NGService.exe` is expected to be safe — inference, not measurement.
Scratch prefixes `~/Games/mabi-{shipped,golden,nxonly,e2e,fallback}` total 6.5 GB and can go.

## 13:4x (12-08) - correction: the firmware-table patch is NOT in the runner in use, and a session ended in a page fault

A user session on the skeleton prefix (`~/Games/mabi-shipped`, runner `wine-12.0rc1-h2`, `MABI_GPU=GE-Proton11-16-x86_64`)
was measured with both probes **inside that prefix**, with no Wine process live. `runners/wine-12.0rc1-h2` is the
only h-build left besides `h1`; `h3` and `h4` no longer exist, and the Wine source tree is gone from
`~/Games/build` (only `cache`, `ftest` remain), so no h-build can be rebuilt without re-fetching 12.0-rc1.
`h2/files/lib/wine/x86_64-unix/ntdll.so` is `fd45a6e8`, mtime 2026-12-07 23:52 - **not** the `b7a8e6ba` recorded
at 23:53 in the 12-07 note, so that note's claim that h2 carries the `GetSystemFirmwareTable` patch is wrong:
the file that carries it is not on this box.

**What the game actually sees in this configuration (drawn = per-folder `identity.env`, applied through
`HKLM\Software\Wine\Identity`, 19 keys present in `system.reg`):**

| vector | answer seen by a 32-bit probe | status |
|---|---|---|
| storage (`IOCTL_STORAGE_QUERY_PROPERTY`) | `NVMe / INTEL SSDPEKNU020TZ / serial UOT1SZORD9ZTBJBH / bus 17` | drawn |
| volume serial | `C:\ = 0x16346F66` | drawn |
| computer name | `DESKTOP-SYY0PDV` | drawn |
| NIC MAC + descriptions | `B0:25:AA:E4:AC:14` (Realtek PCIe GbE), `5C:80:B6:5F:FA:81` (AX201) | drawn, matches `identity.env` |
| `HKLM\HARDWARE\DESCRIPTION\System\BIOS` | `GIGABYTE / AERO 15 X9 / 1.0` | drawn |
| `RtlGetVersion` | `10.0 build 19045 sp0 producttype=1` | Windows 10 22H2 |
| **raw SMBIOS (`GetSystemFirmwareTable`)** | BIOS `Intel Corp. / QCCFL357.0140.2021.0812.1143 / 08-12-2021`; SYSTEM `Intel(R) Client Systems / LAPQC71B / K63036-304 / "System Serial Number" / BQC71BUBU6000`; CHASSIS `Intel Corporation`; **UUID `d7:79:65:b9:…:2e`** (this host's machine-id) | **REAL - not rotated** |

The two BIOS sources now **disagree with each other**: the registry key says `GIGABYTE / AERO 15 X9`, the raw
firmware table says `Intel Corp. / LAPQC71B` with a Lenovo-derived UUID. A real PC cannot do that, so this is a
stronger signal than reporting the true table alone - if anything cross-checks the two it is a direct mismatch.
Either the registry key must stop being rewritten, or the firmware table must be patched to agree. `identity_patched()`
in `start_mabi.sh` gates the registry import on the runner reading those keys, which is why the gate should also
check firmware-table agreement before letting the two diverge.

**Session end was a crash, not a clean NGS close.** `mabi-shipped/logs/session.log` line 1547, at 13:29:52
(client started 13:20:24 per `BlackXchg.log`/`NGClient64.log`, so **~9m28s** of play):

```
wine: Unhandled page fault on execute access to 000000000001BD88 at address 000000000001BD88 (thread 037c), starting debugger...
0b04:fixme:dbghelp:elf_search_auxv can't find symbol in module
```

One fault in the whole log, no `.dmp` written, and it lands immediately after DXVK logs a new swapchain
(`1920x1080 X8R8G8B8`, auto depth-stencil `D24X8`, windowed, swap effect 1). An execute fault at a tiny address is
a bad function-pointer call, and ~9.5 min sits inside the wine-11 cut window (5m56s / 10m41s / 12m29s), so NGS
terminating the process through a hook is the leading reading - inference, not established: no stack, no dump,
no Wine exception record. To pin it next session: run with `WINEDEBUG=+timestamp,+seh,+pid` and keep the
`winedbg` backtrace (`SET WINEDEBUG` without the debugger suppression), and diff `BlackCipher64.log` size at the
fault (it was 18 528 B at 13:29:52, `BlackCall64.log` 12 224 B at 13:25:18).

**Census missed this session, for two reasons.** It was started at 13:32:17 - 2m25s *after* the fault at 13:29:52 -
and `watch` deliberately emits rows only while the prefix owns processes, so
`logs/ngs-watch-20261208-133217.csv` holds just its header (`game=1` rows: 0). The process itself is fine and is
now registered as the supervised service `ngswatch` (`o2ctl services add ngswatch <pid>`), so it will fill in on
the next launch; start it **before** `play`, not after.

**Trimmed skeleton proven, 13:44.** `rm -rf ~/Games/mabi-trim` → `install_mabi_debian.sh --dir ~/Games/mabi-trim
--launcher-setup … --runner wine-12.0rc1-h2 --gpu-build GE-Proton11-16-x86_64` (`restoring … from the verified
prefix skeleton`, `rotated 1 identity GUID(s) in system.reg`, `prefix up: #arch=win64, wine-12.0-rc1`, `launcher
bootstrap installed: 4 files, 11M`) → `bin/` staged from the shipped prefix → `play` → `open_window => main login`
13:44:12.711 → `create_window => main` 13:44:12.720 → **`did-finish-load main` 13:44:15.840** (+3.12 s), and the
user saw the login page. So stripping `NGService.exe`, the start-menu shortcuts and the game droppings changes
nothing - as arm 7 predicted. Second independent confirmation of the skeleton path (`mabi-shipped` 12:57,
`mabi-trim` 13:44), the second one running the **post-strip** archive.

**Still not measured: the download path.** Both confirmations used the local `dist/pfx-skeleton.tar.zst`. For a new
machine the asset must answer at `releases/download/pfx-skeleton/pfx-skeleton.tar.zst` (or `releases/latest`), and
it is not published - measured 13:4x: `no published prefix skeleton at: <both URLs>`. Until it is uploaded, a
fresh install falls back to the from-nothing prefix and paints a blank page, so the repository is pushable but not
yet shippable to a new user. Upload needs `dist/pfx-skeleton.manifest` renamed to `pfx-skeleton.tar.zst.manifest`.

## 14:1x (12-08) - the firmware-table half of the identity patch; the download path verified

**Answer to "can we fully mask the laptop": yes, but the last vector needed Wine code, not registry
entries.** Six vectors were already answered from `HKLM\Software\Wine\Identity` (hostname, both MACs,
disk vendor/product/serial/bus, volume serial, `MachineGuid`, and the `HKLM\HARDWARE\DESCRIPTION\System\BIOS`
key). The seventh, `GetSystemFirmwareTable('RSMD')`, is built by Wine straight from sysfs: the probe in
`mabi-shipped` returned `Intel Corp. / QCCFL357.0140.2021.0812.1143 / 08-12-2021`,
`Intel(R) Client Systems / LAPQC71B / K63036-304 / BQC71BUBU6000` and UUID
`d7:79:65:b9:…:2e`, and `cat /sys/class/dmi/id/{sys_vendor,product_name,bios_vendor,bios_version,bios_date}`
returns exactly those strings. So the table was never touched, and it contradicted the GIGABYTE identity the
registry half of the same prefix claims.

**New patch: `build/wine-12.0rc1-smbios.patch`** (4 hunks, 8.3 KB, only `dlls/ntdll/unix/system.c`), a delta
over the identity patch. It adds `get_identity_string()` (opens
`HKLM\Software\Wine\Identity\SMBIOS` with `NtOpenKey`, reads with the file's existing `reg_query_value`),
`identity_or_sysfs()`, and `hex_digit`/`read_hex`/`parse_guid` for the printed-UUID form. Every field of
SMBIOS types 0/1/2/3 is routed through it - `BIOSVendor`, `BIOSVersion`, `BIOSReleaseDate`,
`SystemManufacturer`, `SystemProductName`, `SystemVersion`, `SystemSKU`, `SystemFamily`, `SystemSerial`,
`ChassisManufacturer`, `ChassisVersion`, `ChassisSerial`, `ChassisAssetTag`, `BaseBoardManufacturer`,
`BaseBoardProduct`, `BaseBoardVersion`, `BaseBoardAssetTag`, `BaseBoardSerial`, `UUID` - and falls back to
`/sys/class/dmi/id/*` for anything the prefix does not name, which is upstream behaviour.
`build/wine12-h1.sh` now applies both patches, in order, each with proof-or-refuse (forward dry-run, else
reverse dry-run, else die), because a silently unpatched runner looks identical from outside.

**Two compile errors, both mine, both worth remembering.** (1) `L"…"` does not compile in this Wine: `WCHAR`
is 16-bit and `wchar_t` is 32, so the literals must be C11 `u"…"` - the error is
`cannot initialize array of 'short unsigned int' from ...`. (2) `NtOpenKey` wants `PHANDLE`; declaring the key
as `HKEY` gives `struct HKEY__ **` vs `void **`. `HANDLE key;` is the fix, and `reg_query_value` accepts it
since `HANDLE` is `void *`.

**Never edit a script while it is running.** After a header edit to `build/wine12-h1.sh` mid-build, bash
re-read the file at a stale byte offset and reported
`line 223: syntax error near unexpected token '('` on a line that parses fine - `bash -n` on the same file is
clean. The second run was launched after the edit and configured normally.

**The skeleton download path is now measured, not assumed.** Served `dist/` over `python3 -m http.server 8099`
and ran the installer with `MABI_SKELETON_URL=http://127.0.0.1:8099/pfx-skeleton.tar.zst` and
`--skeleton /tmp/skeltest/pfx-skeleton.tar.zst` (absent, so it had to fetch):
`published asset:` → `downloading … (602 MB)` → **`sha256 verified against the release manifest`** →
`restoring … from the verified prefix skeleton` → `sha256 matches the manifest` → `rotated 1 identity GUID(s)`
→ `prefix up: #arch=win64, wine-12.0-rc1` → `launcher bootstrap installed`. The downloaded file's sha256 is
identical to `dist/`'s (`5cc5d9fb…`). Naming rule this pinned down: the fetch asks for `<url>.manifest` and
stores it as `<tarball minus .tar.zst>.manifest`, so the **release asset must be
`pfx-skeleton.tar.zst.manifest`** even though `golden_prefix.sh export` writes `pfx-skeleton.manifest`
(that file is also kept beside it, which is what `restore` reads locally).

**Runner state while writing:** `wine-12.0rc1-h3` is compiling in `~/Games/build/wine-12.0rc1-h3`
(`--build-prefix /opt/mabinogi-runner`, matching h2's neutral baked path: 0 `/home/dundell` strings in h2,
3 `/opt/mabinogi-runner`). `dlls/ntdll/ntdll.so` compiles clean with the patch. Not yet measured against the
probe, and not yet run in the game - h2 stays the default until h3 is measured.

## 15:00 (12-08) - SMBIOS masking measured end to end, and why the client never saw it

`dlls/ntdll/unix/system.c create_smbios_data()` is what answers `GetSystemFirmwareTable('RSMD')`; nothing in
identity.patch touched it, so the firmware table was still this machine's. Measured with
`build/probe/smbscan{32,64}.exe` on `mabi-shipped` under h2: BIOS `Intel Corp. / QCCFL357… / 08-12-2021`,
system `Intel(R) Client Systems / LAPQC71B`, chassis/board `Intel Corporation`, type-1 UUID
`d7:79:65:b9:…` = this host's `/var/lib/dbus/machine-id`. h3 (`build/wine-12.0rc1-smbios.patch`, now applied
by `build/wine12-h1.sh` after identity.patch) reads the same `HKLM\Software\Wine\Identity\SMBIOS` key the
iphlpapi half uses and answers the drawn machine: `GIGABYTE / FB11C / 07/15/2019`,
`GIGABYTE / AERO 15 X9`, serial `MEQ33XS3YZBO`, UUID `74:bb:e7:b5:…` = the drawn
`b5e7bb74-f55f-4526-afe7-c2f35654cf2f` in SMBIOS byte order, board serial `74BBE7B55FF52645AFE7C2F35654CF2F`
(UUID-derived, the way upstream derives it). The `/sys/class/dmi/id/*` read stays as the fallback: a prefix
with no identity keys (`~/Games/mabi-fallback`) still answers the real table, both bitnesses.

**Two bugs between "patch written" and "patch working", both silent.** (1) `parse_guid`'s tail: a GUID's
printed form is 8-4-4-**4**-12, so a fourth dash sits in the middle of the tail; reading 16 continuous hex
returns FALSE, and the effect was that every *string* was masked while only the UUID stayed the machine-id.
Unit-tested the three helpers standalone (`/tmp/pg2.c`, prints the byte order the probe expects) before
spending another compile on it. (2) The 32-bit caller saw nothing at all: wineserver redirects
`HKLM\Software\X` to `WOW6432Node` for a wow64 client (`server/registry.c` `is_wow6432node`, `OBJ_KEY_WOW64`)
and `WINEDEBUG=+reg` prints the *unredirected* path, so the trace looked like the key was being read fine.
With the tree written once, a 64-bit caller got the drawn values and a 32-bit caller got the host's. The
client is 32-bit, so under h1/h2 the whole firmware-table identity was invisible to the process that matters.
`identity_write` now emits the tree twice (`identity_reg_tree` called for both views), deletes both on rebuild,
and the "already applied" short-circuit re-runs when the second view is missing, so existing prefixes heal on
the next `play`. `identity show` gained a `32-bit view: present|MISSING` line, asked through `wow64_view()`
(`reg query HKLM\Software\WOW6432Node\Wine\Identity`) rather than by grepping `system.reg`, which only catches
up when wineserver goes idle.

**32-bit caller, measured after the fix (`build/probe/winesysprobe32.exe` in `mabi-shipped` under h3):**

| what a 32-bit process asks | answer | drawn? |
|---|---|---|
| SMBIOS type 0/1/2/3 strings, type-1 UUID | `GIGABYTE / FB11C`, `AERO 15 X9`, `MEQ33XS3YZBO`, `74:bb:e7:b5:…` | yes |
| `IOCTL_STORAGE_QUERY_PROPERTY` vendor/product/serial | `NVMe / INTEL SSDPEKNU020TZ / UOT1SZORD9ZTBJBH` | yes |
| `GetVolumeInformationW("C:\\")` | `0x16346F66` | yes |
| `GetAdaptersInfo` MAC + description | `B0:25:AA:E4:AC:14` Realtek, `5C:80:B6:5F:FA:81` AX201 | yes |
| `d3d9 GetAdapterIdentifier` | `NVIDIA GeForce RTX 2070 with Max-Q Design` `0x10DE:0x1F10` | no (the GPU is this box's; a Windows install reports the same) |
| `RtlGetVersion` | 10.0 build 19045, `Windows 10 Pro`, `ProductId 00331-OEM-0034852-02715` | yes |

**Publishing h3 hit the hygiene check, and it caught something real.** `build/runner-tarball.sh` refuses a
staged tree containing `/home/$user`; h3's staging tripped it on `imm32.dll`, `ntoskrnl.exe`,
`resampledmo.dll`, `d3dx10_33.dll`, `msv1_0.dll`, `xactengine2_4.dll`. The strings are source paths baked by
sub-builds that do not inherit the configure CFLAGS — `resampledmo.dll` carries
`/home/dundell/Games/build/wine-12.0-rc1/libs/ffmpeg/libavutil/buffer.c` and friends. h2's published asset is
clean (`imm32.dll` in `dist/wine-12.0rc1-h2.tar.xz`: 0 matches), so the leak is a property of how this tree was
compiled, not of the patches. Fix, in `build/wine12-h1.sh`: `-ffile-prefix-map` now covers `$OBJ` as well as
`$SRC`, and `MABI_BUILDDIR` is documented as the way to keep a user name out of the paths that survive anyway.
h3 is being rebuilt in `/var/tmp/mabi-winebuild` for the asset.

**Defaults moved to h3** (`core/start_mabi.sh RUNNER_DEFAULT`, `core/install_mabi_debian.sh RUNNER_NAME`);
h2 and h1 stay installed as fallbacks. Still open before this is shippable again: package the rebuilt h3 and
publish it as `runner-wine-12.0rc1-h3`, run a fresh-prefix install against it, and get h3's first long in-game
session next to the h1/h2 timing table — nothing here claims the SMBIOS half changes kick behaviour.


## 16:00-17:15 (12-08) - h3 packaged, and a runner-selection bug that was moving prefixes under test

**h3 is built and packaged.** `~/Games/runners/wine-12.0rc1-h3` (1.7 G), asset `dist/wine-12.0rc1-h3.tar.xz`
105 M, sha512 `c5a6f7de1883…78fbab85`, sidecar written by the same run. The path-hygiene check that refused
the earlier build now passes ("no machine paths, no game material in the tree"), which is the proof that
`-ffile-prefix-map=$OBJ` was the missing half. Smoke test on the extracted asset: wineboot ok,
`Microsoft Windows 10.0.19045`, wow64 AMD64, identity marker intact, 0 opens under the baked
`/opt/mabinogi-runner` path.

**Masking measured on the installed runner** with `build/probe/smbscan{32,64}.exe` against `mabi-shipped`:
both bitnesses answer the same 497-byte table — BIOS `GIGABYTE / FB11C / 07/15/2019`, system
`GIGABYTE / AERO 15 X9`, UUID `74:bb:e7:b5:5f:f5:26:45:af:e7:c2:f3:56:54:cf:2f` (the drawn identity's, printed
form). Type 4 (CPU) is left real on purpose: it agrees with the `CentralProcessor\0` the prefix already
publishes.

**A bug the fresh install caught, and it invalidates some past A/Bs.** `start_mabi.sh` resolved wine as
`$MABI_RUNNER` → the box-wide `RUNNER=` line in `~/.config/mabinogi-launcher/config` → `$pfx/.mabi-runner`. A
prefix the installer had *just* built with h3 was launched with h2 because of an old
`runner wine-12.0rc1-h2` line, and `play` then relinked that prefix's 658+675 builtin dll links onto h2 — the
install under test stopped being the install the installer made, and a wine A/B stopped being one variable.
Order is now `$MABI_RUNNER` → `$pfx/.mabi-runner` → saved setting → default, and the disagreement prints a note
telling you how to switch on purpose. `ui/cgi-bin/mabi-api.sh` already resolved it in the fixed order (its
comment gives the same reason); this file was the outlier. `runner NAME` writes marker and setting, so
deliberate switches still land. Verified: `bash -n` clean, and the relaunch prints the note, links back to h3
(658+675) and runs h3's wine.

**Two report fixes in the installer.** Step 3's verdict lines named `$RUNNER_NAME` (the default) while probing
`$RUNNER` (what the prefix recorded), so `--check` printed an h3 label over an h2 measurement; `RUNNER_NAME` is
now taken from the resolved path. Step 3 also checks the *second* patch marker in `x86_64-unix/ntdll.so` —
absent on h2, present on h3 — so `--check` now states whether a build masks the firmware table at all. Both
verified across three prefixes.

**New capability probe** (`build/probe/tlsprobe.c`, built 32- and 64-bit) for the surfaces Wine is weakest on:
- SSP packages: h3 lists 4 (Schannel + Unified Security Protocol Provider, Negotiate, NTLM), GE-Proton11-16
  lists 5 (adds Kerberos). A Windows client lists more again (Kerberos, WDigest, CredSSP, NEGOEX, .NET Digest),
  so this is partial on every Wine build; both binaries carry the Kerberos strings, so it looks runtime-gated
  rather than compile-gated. Left open, low priority.
- winhttp HTTPS end to end: **HTTP 200** on h3 and on GE, with default proxy and with no proxy. The
  "optional module absent: openssl" note from the configure log is not costing TLS in practice.
- WMI: `CoCreateInstance(WbemLocator)` → `0x80040154` on both builds. Wine has no WMI at all, so this surface
  answers "no such component" where Windows answers with data. The largest remaining "this is not Windows"
  surface, and far bigger than the registry work.
- PE-side name resolution is fine. An earlier `getaddrinfo` → 11001 / winhttp → 12007 pair was an honest
  answer: the host I probed, `launcherauth.nexon.com`, does not exist. The launcher's real hosts
  (`www.nexon.com`, `www.nexon.net`, `support.nexon.net`, `download2.nexon.net`) all resolve and answer.
  Recorded so nobody chases a phantom.

**The blank-login arms, closed one at a time on a from-nothing prefix** (`~/Games/mabi-e2a`, built by
`install_mabi_debian.sh --no-skeleton` with the h3 asset pulled from a local HTTP mirror and sha512-verified):
- launcher download — `bin/` 247 M, identical to the working prefix. Not it.
- launch args — identical (`ARGS` default, same script, both routes). Not it.
- Electron profile — fresh 6.4 M vs working 9.7 M; the working one's extras (`WebStorage`, `databases`,
  `window-state.json`, `DevToolsActivePort`) are the results of use, not prerequisites. Not it.
- `ProgramData/Nexon` and `ProgramData/mntemp` — present in the working prefix, absent in the fresh one, and
  they hold **no files**: empty directories the launcher creates itself. This closes the "copy
  ProgramData/Nexon plus AppData/Local/{Temp,dxvk}" arm the handoff list still carried.
- registry hives — the variable left; swap test running now.

`--vc-verbs` cannot be exercised on our runner at all: a vanilla build ships no `protonfixes/winetricks`. The
installer already fails that combination loudly instead of half-applying it (measured on `mabi-e2b`).

**Which prefixes are on h3:** e2a, e2b and, from 16:34, **`mabi-shipped`** — moved with
`core/start_mabi.sh runner wine-12.0rc1-h3`, which writes the marker and re-pins in the same step (`play` then
relinked 651 + 667 builtin dll links onto the h3 tree; later calls relink a handful more, idempotent for the same
build). `mabinogi` still records h2.

**Published 2026-12-08 16:53:** release **`runner-wine-12.0rc1-h3`** carries `wine-12.0rc1-h3.tar.xz`
(109 492 708 B) and its `.sha512sum`. Fetched without credentials the URL answers 200 with that content-length, the
published hash is byte-equal to the local file, and `install_mabi_debian.sh`'s first fetch candidate
(`<repo>/releases/download/runner-<name>/<name>.tar.xz`, `core/install_mabi_debian.sh:540`) is exactly that URL.
`main` is pushed to `e1450f3`. Still open: the skeleton question — `dist/pfx-skeleton.tar.zst` is 599 M and carries
Nexon's downloaded 247 M launcher runtime, so it is not a public release asset; the from-nothing blank login; and
h3's first long in-game session (running now, section below).

## 16:35→ (12-08) — first in-game session on h3, and what h3 actually changes in the tree

**h3 is h2 plus one functional file, measured.** `diff` over `files/lib` + `bin` of the two installed trees
(2370 files each) leaves one behaviour difference:

| file | h2 | h3 | note |
|---|---|---|---|
| `wine/x86_64-unix/ntdll.so` | 669 592 | 669 696 | the SMBIOS override; the wow64 path executes the 64-bit `ntdll`, so this one file covers both bitnesses |

The other 340 size deltas are all exactly ±4096 (`colorcnv.dll` went *down* a page): h2 was compiled in
`/var/tmp/mabi-build/…`, h3 in `/var/tmp/mabi-winebuild/…`, and the longer build path pushes debug sections over a
page boundary. The 1068 `files/include` diffs are only the widl banner (`Autogenerated by WIDL 12.0-rc1 from …`).
Same tarball sha512, same flags, same identity-patch md5 — so an h1 → h3 or h2 → h3 upgrade cannot break anything
that h2 did not already do.

**The mask answers in a live h3 prefix, in both bitnesses** (`build/probe/smbscan32.exe` / `smbscan64.exe` against
`mabi-shipped`, identity env from `start_mabi.sh`, byte-identical output for 32 and 64 bit):

```
EnumSystemFirmwareTables(RSMB): 4 table(s)
GetSystemFirmwareTable(RSMB, 0) -> 497 bytes: calling_method 0, SMBIOS v3.0 rev 0, structure area 489 B
  type 0 BIOS      GIGABYTE / FB11C / 07/15/2019
  type 1 SYSTEM    GIGABYTE / AERO 15 X9 / UUID 74:bb:e7:b5:5f:f5:26:45:af:e7:c2:f3:56:54:cf:2f / MEQ33XS3YZBO
  type 2 BOARD     GIGABYTE / AERO 15 X9 / 1.0 / 74BBE7B55FF52645AFE7C2F35654CF2F
  type 3 CHASSIS   GIGABYTE / 1.0 / MEQ33XS3YZBO
```

Every field matches the drawn `identity.env` block, so the gap §20 opened is closed: the firmware table and the
registry now tell the same story.

**The session:** started 16:35:06 — `client.exe` pid 4023389
(`C:\Nexon\Library\mabinogi\appdata\client.exe code:1622 verstr:248 ver:248 locale:USA env:Regular …`) with
`BlackCipher64.aes` pid 4023553 beside it. Its duration is stamped by `/var/tmp/mabi-winebuild/watch_h3.sh` into
`/var/tmp/mabi-winebuild/h3-watch.log` (read-only, never kills; it matches only a path separator in front of
`client.exe`, so the launcher's `nexon_client.exe` can never count as the game).

**Recorded, unresolved: the EGL noise tracks the blank page but is not proven to cause it.**

| run | `libEGL warning: pci id … driver (null)` / `egl: failed to create dri2 screen` | `--type=renderer` procs | page |
|---|---|---|---|
| `mabi-e2a` (from nothing, h3) 16:18–16:25 | 10 | 2 | frame only |
| `mabinogi` 12:41 | 10 | — | blank/white |
| `mabi-shipped` 16:28 (h2) and 16:34 (h3) | 0 | 3 | full login |

Ruled out for that difference, by measurement: `mabi.env` is the same one line in all four game dirs; `wine_env`
always exports the same PRIME/Vulkan pins, so the process env is not the variable; `HKCU\Software\Wine\DllOverrides`
is field-for-field identical between `mabi-shipped` and `mabi-e2a` and the `HKLM` key exists in neither; e2a's DXVK
did come up (361 `info:` lines, D3D11 device at `D3D_FEATURE_LEVEL_11_1`), so the Mesa EGL attempt is a side path
and not a dead GPU. Do not treat "0 EGL warnings" as the fix: mabi-shipped's log also carries the 16 GB client's
own D3D9 traffic, so the counts have to be re-measured launcher-only on both sides before this earns a change.

**The session ended at 17:32:45, 57 m 39 s after the client started.** The census caught the ordering: the chat
endpoint `52.41.162.90:11023` disappeared between the 17:32:21 and 17:32:24 samples, the game endpoint
`54.214.176.167:8002` by 17:32:26, both while `client.exe` was still running; it then opened `34.208.111.89:80` and
an extra `:443` (the reporting burst seen in every cut so far) and exited at 17:32:45, while the launcher's seven
processes stayed up. `bc_bytes` in the census grew 73 332 → 93 620 across that window and `BlackCipher64.log`,
`BlackCall64.log` and `NGClient64.log` were all written at 17:32:29-31 — copies are in
`logs/bc-20261208-1732-cut/` (the `.log` files are still encrypted, as always; no plaintext reason). That is the
revocation signature, not the logout signature of R00, where the client kept opening new connections as they closed.
57 m 39 s sits inside the h1/h2 spread (22m44s … 4h49m28s), so one h3 sample says the firmware mask changed nothing
about the timing.

## 18:05→ (12-08) — the login-paint arms, closed with an objective probe; the skeleton published

**New measurement, no eyes required.** `apt-get install imagemagick x11-utils` (the box had neither). A launcher that
paints shows two `IsViewable` windows with `_NET_WM_NAME = "Nexon Global Launcher"` within ~10 s of the main process
starting; one that does not creates a 1432x776 window that stays `IsUnMapped` with an empty title, for minutes. DXVK
says the same thing from its side: runs that paint log `DXGI: MakeWindowAssociation: Ignoring flags` and
`D3D11Texture2D::QueryInterface`; runs that do not never reach `MakeWindowAssociation`. So Chromium creates the window
and never composites into it — Electron's `ready-to-show` never fires, which is why the symptom is "nothing at all"
rather than a white box.

| arm (all on `wine-12.0rc1-h3`, same script, same `mabi.env`/`identity.env`) | result |
|---|---|
| `mabi-h3t`: `install_mabi_debian.sh --dir … --client … --no-run` on the skeleton, private `XDG_CONFIG_HOME`, `exit=0`, 651+667 builtin links relinked, then `play` | `viewable=1` t=10 s, `viewable=2` t=25 s, held — **the designed install path paints** |
| `mabi-h3t` again with `AppData/Roaming/NexonLauncher` deleted | `viewable=1` from t=5 s — the Electron profile is not a prerequisite |
| `mabi-hiveB`: the working `mabi-shipped` prefix minus `pfx/drive_c/Nexon` (the 16 GB client) and `client/` (rsync 12 s, 1.8 GB) | `viewable=2` from t=5 s, and it painted while a second launcher was still up — **a brand-new user with no client installed is fine** |
| `mabi-e2a` (`--no-skeleton`, built 15:59) | `IsUnMapped`, empty title, 60 s |
| `mabi-hiveA` = clone of e2a + shipped `system.reg`+`user.reg` | unmapped |
| + the other four hives (`userdef`, `userlocalservice`, `userlocalsystem`, `usernetworkservice`) | unmapped |
| + the whole `AppData/Roaming/NexonLauncher` profile (134 files, `window-state.json` included) | unmapped |
| + the launcher's root runtime (55 files: `VCRUNTIME140.dll`, ~50 `api-ms-win-*`, `10100.dll`) and `Common Files/Microsoft Shared/VC` | unmapped |
| + every shipped-only file in `system32` and `syswow64` (88 + 39: `mfc100u`, `msvcp100`, `d3dx10`, `ddraw`, `nvapi`, `x3daudio1_*`, `wineopenxr.json`) | unmapped |

Static facts that retire the remaining guesses: `system.reg` and `user.reg` have **identical key-path sets** (0 entries
unique to either prefix); the launcher's `bin/` tree is **byte-identical** (309/309 md5 equal, `nexon_client.exe`
`21bf97bc16…` in both, `bin/config.json` `ca385301…`); `dosdevices` and the `Install Directory` / `User Data` /
`Region` values match; `d3d11.dll` and `dxgi.dll` md5s match between the two prefixes (both the GE-Proton DXVK that
`--gpu-build` defaults to) and differ from the h3 runner's own copies in both. With seven earlier arms plus these three,
ten transplants are negative: no single hive, profile, dll tree or Nexon payload is the gate. It is the accumulated
Windows state as a whole — which is exactly what `golden_prefix.sh`'s header argues and what the skeleton ships. Stop
bisecting by transplant.

**The publish gap, closed.** `dist/pfx-skeleton.tar.zst` (627 MB, 13:03 capture of `~/Games/mabinogi/pfx`) existed only
on this box: both candidate URLs — `releases/download/pfx-skeleton/…` and `releases/latest/download/…` — answered 404
and there was no `pfx-skeleton` tag, so a new user was silently pushed onto the wineboot path, the failing one. The
skeleton is now re-exported from **`mabi-shipped`** (the h3 prefix with a full login and 57 m 39 s of play behind it):
599 MB, 6619 entries, `sha256 1ef5f4d01af3dc06bb771be15670fbb1ed29dd08dd300b61e7ef1a3d2ce236d6`, leftover
`NexonLauncher` entries 0, and published under the tag **`pfx-skeleton`** as a pre-release so that
`releases/latest/download/Mabinogi-Launcher-x86_64.AppImage` still resolves to v1.0.4.

**One real bug in `golden_prefix.sh`.** `export` wrote only `dist/pfx-skeleton.manifest`; the asset
`install_mabi_debian.sh`'s `fetch_skeleton` downloads is named `pfx-skeleton.tar.zst.manifest`, and a stale copy of it
sitting beside a new tarball makes every fresh install print `skeleton sha256 mismatch -- removing it` and fall back to
the wineboot prefix. `export` now refreshes both forms from the same run.

**End-to-end proof from the published asset (18:4x).** With `dist/pfx-skeleton.tar.zst` and both manifests moved out of
the repo, private `XDG_CONFIG_HOME`, and one command: `install_mabi_debian.sh --dir ~/Games/mabi-c2 --client … --no-run`
→ `published asset: …/releases/download/pfx-skeleton/pfx-skeleton.tar.zst` → `sha256 verified against the release
manifest` → restore → Nexon's own `NexonLauncherSetup.exe` → `exit=0`. Then `play`: one `IsViewable` window titled
`"Nexon Global Launcher"` (1024x698) from t=10 s through t=50 s, and `import -window 0x1400007` captures a **fully
painted login page** — `LOG IN / CREATE AN ACCOUNT`, the email field, `CONTINUE`, Google/Facebook/Apple/X, the
`© 2026 NEXON America` footer, with the DXVK FPS HUD live (`logs/c2-login.png`). A brand-new folder on this box now
reaches the login screen with no manual step; `--no-skeleton` stays the only broken path, and the installer says out
loud when it falls back to it. `import -window root` still fails on this desktop (`Resource temporarily unavailable`),
so capture per-window ids, not the root.

## 12-09 — the A/B was invalid all along; the control is `mabi-c2`

**The control that settles it.** `~/Games/mabi-c2` (the folder whose painted login page was captured at 12-08
18:34, `logs/c2-login.png`) has not been run since. Started today it **paints the login page** — confirmed by the
user's eyes. `mabi-e2e`, `mabi-scratch`, `mabi-shipped` all show the blank shell. So the box, the runner and the
page are fine; the difference lives in the prefixes, and every earlier A/B compared **two prefixes that had both
already been through failing runs**, which is exactly why each of those comparisons came back identical.

**Instruments added** (all read-only, no repackaging):
- `tools/cdp_probe.py` — page-level DevTools: DOM shape + `Page.captureScreenshot` for one target.
- `tools/cdp_browser.py` — browser endpoint with flat sessions: per-target `Runtime.evaluate`, `Page.getFrameTree`,
  `--reload`. Distinguishes "renderer parked" from "renderer wedged".
- `tools/node_probe.py` — Electron's **Node main process** over `--inspect=9229`: `process._getActiveRequests()`,
  `_getActiveHandles()`, and `Debugger.pause` for the stack.
- `tools/paint_check.py` — one number for "did it paint": bright pixels in the form band of a per-window
  `import -window <id>` capture. Reference points on this box: 22032 B fully blank, 43664 B shell+footer-text
  (footer images missing, no form), 83089 B login painted. Blank ≈ 0.1 % bright, painted > 1 %.

**Measured in the frozen state** (e2e / scratch, both broken):
- DevTools: the login target exists in `Target.getTargets` with the right URL, but `Runtime.evaluate` and
  `Page.getFrameTree` for it **never answer**; the tooltip and tray-menu renderers answer in milliseconds. That is
  a wedged renderer main thread, and it is why the window takes no input — Chromium routes clicks through it.
- Main process is alive and **idle**: `activeRequests: []`, handles = 2 `Server` + 3 `Socket fd-1`, argv as
  expected, Electron 22.3.27 / Node 16.17.1 / `arch ia32`. No login fetch is outstanding.
- The page's own scripts contain **no synchronous XHR** (`open(...,false)` = 0 hits in `arena-sid.js`,
  `bundle.js`, `main.4fdf3eb4.chunk.js`, `19.8855d26b.chunk.js`). `arena-sid.js` is a UUID + `/api/nxlog/no-auth/web`
  beacon. The launcher does use 13 `ipcRenderer.sendSync` sites (`winMethodSync` isDestroyed/isFocused/isVisible…,
  `getGlobal`, `webContentsMethodSync`) with 5 `event.returnValue` handlers — a live deadlock candidate, but the
  main process answers instantly, so it is not currently stuck there.
- Netlogs of the two broken prefixes are the same: 23 vs 24 resolver jobs, the only errors being 4 × `wpad` with
  `net_error -137 / os_error 11003` (`WSANO_RECOVERY`) — WPAD noise. `public.api.nexon.com` (the IAS auth API the
  bundle references) is never contacted in a frozen capture.
- The page did **not** change: `main.4fdf3eb4.chunk.js` is what the server serves today and it is already in the
  caches of the prefixes that painted yesterday.
- DXVK is identical everywhere: `DXVK v3.2-11-ga541938e36e0587-GE-Proton(dirty)` in `syswow64`, `DXVK v3.H` in
  `system32`, same md5 in c2 and e2e. No registry `DllOverrides` in any prefix, `mabi.env` identical, no
  `.mabi-runner` pin files.
- The DirectComposition theory from WineHQ 58921 / 59370 (Chromium uses DComp when Wine reports ≥ 8.1; vanilla
  Wine answers `E_NOTIMPL`; staging's dcomp patchset fixes it) is **not evidenced**: the `+fixme` capture produced a
  byte-identical log to the untraced run, so `WINEDEBUG` never reached the process and that test was invalid. Redo
  it by checking the log actually contains `fixme:` lines before believing the result.

**Strongest lead so far.** Comparing the painting prefix against the blank ones, `d3d9.dll`, `d3d11.dll`, `dxgi.dll`
are byte-identical, but **`winevulkan.dll` and `dwrite.dll` differ in both `syswow64` and `system32`**:

| file | `mabi-c2` (paints) | `mabi-e2e` (blank) |
|---|---|---|
| `syswow64/winevulkan.dll` | `ad4a365bfc3d` | `bea2d47bc172` |
| `system32/winevulkan.dll` | `28ba9a3a9025` | `d0bead98115e` |
| `syswow64/dwrite.dll` | `b365b9830ae5` | `c84034f9c8e2` |
| `system32/dwrite.dll` | `f4eb8f1e2df5` | `b775c2aa1d30` |

`winevulkan.dll` is the bridge DXVK uses for Vulkan — `logs/session.log` prints `Vulkan: Found vkGetInstanceProcAddr
in winevulkan.dll` — and Chromium 108's ANGLE renders through D3D11 → DXVK → Vulkan. A Vulkan bridge from a
different Wine build is exactly the kind of difference that kills the compositor while leaving the game's own
d3d9 path working. Test in flight: copy `mabi-c2`'s `winevulkan.dll` + `dwrite.dll` (both arches) into
`mabi-scratch` and re-measure with `tools/paint_check.py`.

**Bisection from the good side** (`tools/paint_bisect.sh`: reflink-clone `mabi-c2`, apply one suspect, launch,
capture, score with `tools/paint_check.py`). Painted measures 16-18 % bright pixels in the form band; blank ~0.1 %.

| arm | what was changed on the clone | verdict |
|---|---|---|
| A | nothing (clone only) | PAINTED 16.85 % — cloning a folder is safe, path and identity GUID don't matter |
| B | clone + the broken prefix's entire launcher profile (18.7 MB: `Network/Cookies`, `Local State`, `Session Storage`, `Cache`, both `.db`s) | PAINTED 17.83 % — profile state is not causal |
| C | clone + all 651 builtin links re-pointed to the **old h1** build, and `MABI_RUNNER` = h1 for the run | PAINTED 16.85 % — runner build h1/h2/h3 is not causal |
| D | clone + the broken prefix's whole `Program Files (x86)/Nexon` payload (326 files, 289 MB) | PAINTED 16.85 % — launcher payload not causal |
| E | clone + the broken prefix's `user.reg` / `system.reg` | PAINTED 16.85 % (all four frames) — hives not causal |
| H | `c2` folder + the broken prefix's **entire `pfx`** | **blank 0.00 %**, window 1024x648 |
| G | `e2e` folder + `c2`'s **entire `pfx`** | **PAINTED 16.85 %**, window 1024x698 |

So a clone of the working prefix painted with the broken prefix's profile, with the broken build of Wine, and with
the broken prefix's launcher payload. The difference between `mabi-c2` and `mabi-e2e` is not in any of: profile,
hives, launcher payload, runner build, DXVK copies, caches, cookies.

Arms G and H cut the search in one: the *folder* is irrelevant (`e2e`'s folder paints as soon as `c2`'s prefix is
put in it; `c2`'s folder goes blank as soon as `e2e`'s prefix is put in it). Everything causal is inside `pfx`, and
it travels with a file-level copy — so it is state on disk, not a lock, not a path, not the GPU pins, not `mabi.env`,
not the marker. The blank window is also 50 px shorter (648 vs 698): the coreapp creates the frame at its minimum
height and never grows it, which is what a page that never finishes loading looks like.

Next arms swap one `pfx` subtree at a time onto the good prefix: `drive_c/windows` (system tree, distinct from the
hives), `drive_c/users` (every profile, not just the launcher's), `drive_c/ProgramData`.

**Ship audit (what a user actually downloads).**
- Published releases (`v1.0.3`, `v1.0.4`, `v1.0.6`, `v1.0.7`, `runner-wine-12.0rc1-h1`, `runner-wine-12.0rc1-h3`)
  carry only the AppImage (31 entries — the only Nexon-named files are `mabinogi.desktop`/`.svg`, ours) and the
  runner tarballs (1887 entries, all Wine's own; the three grep hits are `bcp47langs.dll` and `webdings.ttf`).
  **No Nexon bytes are published today.**
- `h3`'s hardening is compiled in: `files/lib/wine/x86_64-unix/ntdll.so` carries `smbios_data`, `smbios_keyW`,
  `smbios_processor`, `FIRMWARE_TABLE`.
- `dist/pfx-skeleton.tar.zst` (677 MB, 6403 entries) is **not published and must never be**: it contains
  `users/dundell/AppData/Roaming/NexonLauncher.orig-1224/` with `Network/Cookies`, `Local State`, `Session Storage`,
  `Cache/Cache_Data`, `sentry/scope_v2.json`, a `.trash` copy of the same, and `INetCookies/index.dat`. That is
  Nexon's payload plus our session cookies. The skeleton has to be built on the user's machine
  (`tools/golden_prefix.sh export` after their own first run) or the from-scratch path has to work without it.
- Config hygiene: `~/.config/mabinogi-launcher/config` still pins `RUNNER=…/wine-12.0rc1-h2` while
  `RUNNER_DEFAULT=wine-12.0rc1-h3`; per-prefix markers live at `$GAMEDIR/pfx/.mabi-runner` (not `$GAMEDIR/`).

**`pfx/drive_c/windows` compared, painting (`c2`) vs blank (`e2e`).** Same Wine build on both, so this is state, not
version. 6322 entries vs 6001; **368 only in the painting prefix, 47 only in the blank one.**

| only in the painting prefix (`c2`) | count | what it is |
|---|---|---|
| `ServiceProfiles/{LocalService,NetworkService}` | 83 | service account profiles, made when a service was installed/started |
| `system32/config`, `syswow64/config` | 42 + 42 | hive/registry support files under the system tree |
| `Microsoft.NET/.../assembly` | 21 | .NET GAC content |
| `system32/DriverStore`, `syswow64/DriverStore`, `driverstore` | 20 | PnP driver store |
| **`Fonts`** | **14** | `arial arialbd times cour courbd georgia lucon micross malgun msyh msyhbd nirmala msgothic.ttc simsun.ttc` |
| `system32/drivers` | 7 | `.sys` files |
| `system32/discord`, `resources`, `inf`, `winhlp32.exe`, `winscard.dll`, `wuauserv.exe`, `xactengine2_*.dll` | 12 | misc install residue |

| only in the blank prefix (`e2e`) | count | what it is |
|---|---|---|
| `system32/dll####.tmp` | 43 | orphaned installer temp DLLs |
| `Microsoft.NET/Framework*/wminet_utils.dll` | 4 | .NET setup residue |
| `Installer/{4fbe,5d8a}.msi`, `DirectX.log`, `driverstore/filerepository/wine{bth,bus}.inf_1` | 6 | failed-run residue |

The blank window scores `mean 29-30, peak 255, 0 bright pixels in the content band` — a page that composites a dark
background and draws **no glyphs**. That points at the 14 missing font faces first: Nexon's login page is text, and
`malgun`/`msyh`/`arial` are the families its CSS asks for.

| arm | one subtree swapped onto the good prefix | verdict |
|---|---|---|
| I | whole `drive_c/windows` | **blank 0.00 %** — the carrier is in this tree |
| M | `windows/Fonts` only (14 font links removed, the 522 identical font files untouched) | **blank 0.00 %** |
| J | `drive_c/users` (every profile, 658 files) | PAINTED 17.83 % |
| K | `drive_c/ProgramData` (19 files) | **blank 0.00 %** — a second carrier |
| N | `system32/config` + `syswow64/config` | pending |
| O | the 47 blank-side extra files added (installer junk) | pending |

**The font carrier, exactly.** `c2` (paints) and `e2e` (blank) hold the *same* 522 regular files in
`drive_c/windows/Fonts`. `c2` additionally holds 20 symlinks, `e2e` only 6. The 14 extra names are
`arial arialbd cour courbd georgia lucon malgun micross msgothic.ttc msyh msyhbd nirmala simsun.ttc times`.
Where they point is the whole story:

```
c2 : arial.ttf  -> runners/GE-Proton11-16-x86_64/files/share/wine/fonts/arial.ttf   (present, 134 KB)
e2e: (no arial.ttf at all)   its 6 links point at build/ftest/runners/wine-12.0rc1-h1/.../share/wine/fonts/
```

Our own runner ships **6 TTFs only** (`marlett symbol tahoma tahomabd webdings wingding`) and **no `share/fonts`
directory**. So every prefix built by our installer is missing `Arial`, `Times New Roman`, `Courier New`,
`Malgun Gothic`, `Microsoft YaHei`, `Georgia`, `Microsoft Sans Serif`, `Lucida Console`. Nexon's login page asks for
those families; with nothing matching, the page composites a dark background and draws no glyphs
(`mean 29-30, peak 255, 0 bright pixels`), and the frame never grows past its minimum height (648 vs 698 px).

Licence split of the 14 (decides what may go in the runner tarball):

| face | what it actually is in GE-Proton | ship it? |
|---|---|---|
| `arial.ttf` `times.ttf` `cour.ttf` | **Liberation** (Red Hat, "Ascender - Liberation Sans") | yes, free |
| `arialbd arialbi courbd georgia lucon micross malgun msyh msyhbd msgothic.ttc simsun.ttc nirmala` | genuine Microsoft (`malgun.ttf` 16 MB, `msyh.ttf` 4.5 MB) | no — link only, never bundle |

The licence-clean fix, on fonts the box already has (`fonts-liberation`, `fonts-noto-cjk`, `fonts-noto-core`):

| MS name the page asks for | host face `fc-match` gives | package |
|---|---|---|
| Arial | `/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf` | fonts-liberation |
| Times New Roman | `.../liberation/LiberationSerif-Regular.ttf` | fonts-liberation |
| Courier New | `.../liberation/LiberationMono-Regular.ttf` | fonts-liberation |
| Malgun Gothic / Microsoft YaHei / Gulim | `/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc` | fonts-noto-cjk |
| Georgia | `.../noto/NotoSerif-Regular.ttf` | fonts-noto-core |
| Tahoma / Lucida Console / Microsoft Sans Serif | `.../noto/NotoSans-Regular.ttf` | fonts-noto-core |

Confirm tests queued (blank prefix as the base, adding instead of removing): **P** = the 14 links from
GE-Proton; **Q** = only free host-backed aliases (Liberation + Noto), which is what the installer will ship;
**R** = `c2`'s `ProgramData` instead, to isolate the arm K carrier.

**Additive arms (base = the blank `e2e` prefix, `MABI_NO_PIN=1` for the later ones so the new self-heal
cannot mask the variable).**

| arm | added | verdict |
|---|---|---|
| P | the 14 font links as `c2` has them | **PAINTED 17.83 %** |
| S | only `malgun msgothic simsun msyh msyhbd nirmala` | **PAINTED 17.84 %** |
| T | only `arial arialbd cour courbd georgia lucon micross times` | **PAINTED 17.82 %** |
| Q | free Liberation/Noto files renamed to the MS file names | blank 0.00 % |
| U | free faces + `FontSubstitutes`, but the values were wrong (`fc-match` on a path answers the box default, so everything became "Noto Sans") | blank 0.00 % — invalid, rerun as U3 |
| R | the good prefix's `ProgramData` | blank 0.00 % (arm K's blankness was a knock-on, not a second carrier) |

Either half of the 14 is enough on its own. Free faces under the MS *file names* are not: matching reads the
family name inside the font file. So the prefix must own a file whose family really is `Arial`, `Malgun Gothic`,
and so on.

**Clean-room install (published assets only).** `tools/ship_test.sh` builds `~/Games/mabi-ship` with a fresh
runners folder, downloading `runner-wine-12.0rc1-h3/wine-12.0rc1-h3.tar.xz` from our own release (sha512
verified), no skeleton. It installs cleanly and then names its own defect:

```
  ok    linked 6 fonts into drive_c/windows/Fonts
  FAIL  still no face for: arial.ttf arialbd.ttf cour.ttf courbd.ttf georgia.ttf lucon.ttf malgun.ttf
        micross.ttf msgothic.ttc msyh.ttf msyhbd.ttf nirmala.ttf simsun.ttc times.ttf
```

and the login page scores `0 bright pixels` at 20/40/60/90 s. Because `h3` ships its own DXVK
(`v3.2-11-ga541938e3`), the installer skips the GE-Proton download — and GE-Proton was the only thing on this
box carrying the 14 faces. That is exactly why every prefix our installer has ever built was blank and every
prefix that came from GE painted.

**Code now in place.**
- `core/install_mabi_debian.sh`: the font step searches the wine build **and** the GPU build's
  `files/share/{fonts,fonts/alt,wine/fonts}`; new `MS_FACES` list and `missing_faces()`; both the install path
  and `--check` now `FAIL` with a `fix` line when the prefix cannot satisfy those families.
- `core/start_mabi.sh`: `fonts_stale` / `link_fonts` / `font_src` — self-healing on every `play`, same shape as
  the DXVK and VC++ self-heal, so an already-installed blank prefix fixes itself on the next launch. Skipped by
  `MABI_NO_PIN=1`, which is what the font arms above now run under.
- New tools: `tools/ship_test.sh` (as-shipped install + pixel verdict), `tools/prep_fonts.sh`
  (`cjk|latin|free|free+reg`), `tools/prep_corefonts.sh` (the winetricks route).
- `~/.config/mabinogi-launcher/config` no longer pins the retired `wine-12.0rc1-h2`; it points at `h3`.
- Nothing bundles Microsoft's fonts: the links point into a build the user downloaded.

**Two routes that actually fix a blank prefix, both measured on the blank `e2e` base.**

| arm | route | result |
|---|---|---|
| U3 | free faces + `FontSubstitutes` with each file's real internal family (`Arial -> Liberation Sans`, `Malgun Gothic -> Noto Sans CJK JP`) | **blank 0.00 %** — Wine's DirectWrite path ignores that key |
| V3 | `winetricks corefonts` (Microsoft's own download, on the user's machine, under their EULA) | **PAINTED 17.85 %** |

What V3 put in the prefix — files whose internal family really is the name the page asks for:

```
arial.ttf   275 572 B  family=Arial           georgia.ttf  142 964 B  family=Georgia
arialbd.ttf 286 620 B  family=Arial           verdana.ttf  139 640 B  family=Verdana
times.ttf   330 412 B  family=Times New Roman cour.ttf     302 688 B  family=Courier New
```

So there are exactly two shippable answers, and the installer now does both by itself, in this order:

1. **Link a build the box already owns.** `link_font_tree` takes the faces from the wine build, then the GPU
   build; if the prefix still cannot answer `MS_FACES` (our runner has DXVK folded in, so it ships none of
   them), any build sitting in `~/Games/runners` that carries `arial.ttf` is scanned and linked from. Nothing
   is *downloaded* for fonts at this stage — the earlier idea of pulling GE-Proton onto the box purely for its
   fonts was dropped in favour of the second route, because it costs 100 MB of download and a second build in
   the runners folder to solve a font problem.
2. **`core/fetch_corefonts.sh`** — winetricks' `corefonts` verb, which downloads Microsoft's own packages and
   installs them into `C:\windows\Fonts` on the user's machine, under Microsoft's EULA. The verb set that
   lands here was `{arial,arialbd,arialbi,ariali,cour,courbd,courbi,couri,georgia,georgiab,times,timesbd}`;
   `timesbd`/`arialbi`/`ariali` etc. are what the page bolds and italics.

`MS_FACES` is therefore the measured minimum — `arial arialbd cour courbd georgia times` — and the CJK/Korean
faces (`lucon micross malgun msgothic msyh msyhbd nirmala simsun`) are a `note`, not a failure: arm T painted
without them and the clean-room install paints without them.

**Clean-room verdict, twice on 2026-12-09 (`tools/ship_test.sh wine-12.0rc1-h3`):** an empty
`~/Games/mabi-ship`, an empty `~/Games/ship-runners`, the AppImage's own config, no skeleton anywhere. The
installer downloaded the published 105 MB runner, built the prefix from nothing with `wineboot -u` (link counts
0 / 0, as always), pinned the graphics dlls, found no font anywhere on the box, ran the Microsoft fetch, and
reported `ok`. First launch: **1024×698, 70 862 / 420 096 pixels brighter than 150 (16.88 %) — PAINTED** at
t=20 s, and still painting at 40 s (16.87 %), 60 s (16.87 %) and 90 s (16.88 %). What reached disk was 4 files
of the Nexon bootstrap and 1887 entries of our runner: no Microsoft font, no skeleton, no login session. That
is the answer to the question the box in the other room kept asking: a brand-new machine can now install from
the published assets alone and see the login page.

Neither route puts a Microsoft font file into anything this repository publishes.

## 12-09 (later) — the environment block was the loudest tell, and it is now off

`tools/winesysprobe.c` now dumps the whole block a Windows process is handed
(`GetEnvironmentStringsW`), not just the names we thought to ask for. The answer was worse than the
Wine variables: **156 variables** in the live prefix, because `get_initial_environment()` in
`dlls/ntdll/unix/env.c` imports the *invoking shell's entire environment*. What a client could read,
verbatim from that prefix: `WINE_HOST_PATH` naming `/home/dundell/.local/bin:...`, `WINE_HOST_HOME`,
`WINE_HOST_PWD`, `WINE_HOST_XDG_SESSION_TYPE=wayland`, `USER`, `LOGNAME`, `DISPLAY=:1`, `XAUTHORITY`,
`DBUS_SESSION_BUS_ADDRESS`, `SSH_AUTH_SOCK`, `TERM`, `LANG`, `LD_LIBRARY_PATH`, the COSMIC desktop's
session keys, and (for a session started from this tool's shell) `PI_*`, `OMP_*`, `CLAUDECODE=1`.
Plus Wine's own: `WINEPREFIX`, `WINEDLLOVERRIDES`, `WINEDLLDIR0`, `WINEDATADIR`, `WINECONFIGDIR`.

**Patch:** `build/wine-12.0rc1-env.patch` (md5 `ae6d26028b1a9b815b163d3271f9bef0`), one file,
`dlls/ntdll/unix/env.c`: `get_initial_environment()` returns an empty block instead of importing, so
the Windows shape comes only from `add_registry_environment()` and the dynamic additions. Proven to
apply to a pristine `wine-12.0-rc1` tarball (`patch -p1 --dry-run` on a file extracted straight from
the tarball). Wired into `build/wine12-h1.sh` as `PATCH3`, and its md5 now lands in `.mabi-build`
alongside the other two patches, which until now recorded only `PATCH` — the smbios patch md5 was
never recorded at all. `WINE_HIDE_ENV=0` restores the upstream import for a comparison run, and that
variable is itself invisible to the application.

| measurement | same prefix, same day |
|---|---|
| `wine-12.0rc1-h3` (installed, unpatched env) | **156** variables, host paths and desktop session in them |
| `wine-12.0rc1-h4t` (h3 + this patch) | **46** variables, no host path at all |
| same, after `HKCU\Volatile Environment` cleared | **35** variables |
| 32-bit probe (`nexon_client.exe`'s arch) vs 64-bit | identical sets apart from `PROCESSOR_ARCHITEW6432` |
| fresh prefix, control vs patched | control ok, patched ok (`wineboot` both, `kernel32.dll` 401 422 B both) |
| login page, patched runner | `mabi-z` 1024×698 16.88 % PAINTED; `mabinogi` 802×526 31.04 % PAINTED |

**What may not be removed, measured the hard way.** An earlier version of this patch also gated the
dynamic `WINE*` additions out. That is not cosmetic: a brand-new prefix then died at once with
`wine: could not load kernel32.dll, status c0000135`, because `dlls/ntdll/loader.c:4507` reads
`WINESYSTEMDLLPATH` back *out of this same block* (`get_env_var`, the Windows-side reader) to find the
builtin dlls. The rest have Windows-side consumers too — `WINEHOMEDIR` (shell32 `shellpath.c`,
`recyclebin.c`), `WINEUSERNAME` (`advapi32/security.c`, `kernelbase/sync.c`), `WINEUNIXCP`
(`kernelbase/locale.c`), `WINEUSERLOCALE` (`ntdll/locale.c`), the `WINEDLLDIR` series (`dbghelp/path.c`,
`setupapi/fakedll.c`, `winecfg`). Gating them is therefore a separate experiment with its own A/B, not a
line in this patch.

**What the block still carries** (the next step, documented rather than half-done):
`WINEDATADIR`, `WINEHOMEDIR`, `WINECONFIGDIR`, `WINELOADER`, `WINEDLLDIR0`, `WINEUSERNAME`,
`WINEUSERLOCALE`. With `Z:` unmounted their values read `\??\unix\home\<user>\...` rather than
`Z:\home\...` — the drive removal changes the *shape* of the value, it does not drop the name; only
`WINESYSTEMDLLPATH` falls away (its conversion needs an openable path, and an initialized prefix loads
builtins from `C:\windows\system32` anyway). `HKLM\SOFTWARE\Wine` and `HKCU\SOFTWARE\Wine` are still
there as registry keys (the namespace rename is the untouched idea). `VKD3D_DEBUG`/`VKD3D_SHADER_DEBUG`
appear at runtime: a plain `cmd.exe` in a fresh prefix does not have them, so vkd3d sets them in-process.

**`HKCU\Volatile Environment` is a second, sneakier channel.** Wine replays that key into every
process's block — it is where `CLIENTNAME`, `SESSIONNAME` and `LOGONSERVER` come from — and the hive
keeps it after the session that wrote it. This box had `DXVK_ENABLE_NVAPI=1` sitting there from an old
session, so the variable reached every process *even with the import patch in place*, and it is not only
a name to read: it flips DXVK's own Auto rule for reporting an NVIDIA GPU. `start_mabi.sh play` now
clears the key (`clean_volatile_env`, measured: `cleared HKCU\Volatile Environment:
DXVK_ENABLE_NVAPI=`), and `--check` reports it as a FAIL with the manual command. Re-running a probe in
the clone afterwards shows no repopulation of our own exports: `DXVK_CONFIG`, `VK_LOADER_*` and the PRIME
pins stay out of the block.

**The HUD moves to the file route.** DXVK reads its configuration from the environment *of the Windows
process* (`strings` on the shipped `dxvk.dll`: `DXVK_CONFIG`, `DXVK_CONFIG_FILE`, `dxvk.conf`,
`Found config env:`, `Found config file:`), and `DXVK_CONFIG` is exactly the kind of name this patch
removes. So `start_mabi.sh` now also writes `dxvk.conf` — one line per `;`-separated entry — into the
client folder, the client's `appdata`, the launcher folder and `bin/nexon_client`, which is where the
relative lookup lands for each process that starts with its own folder as cwd. Verified written (75 B in
`pfx/drive_c/Nexon/Library/mabinogi/{,appdata/}dxvk.conf`) with the fps HUD and the 144 cap restored from
the 48 cap the lag experiment left behind.

**Live state at the time of writing:** the main prefix is running on
`~/Games/ship-runners/wine-12.0rc1-h4t` (the published `wine-12.0rc1-h3` tree with the rebuilt
`x86_64-unix/ntdll.so` swapped in, recorded in its `.mabi-build`), builtins re-linked to it (651 system32
/ 667 syswow64), `dosdevices/z:` gone, login page painting. To go back:
`core/start_mabi.sh runner wine-12.0rc1-h3` after a stop. Two cautions found while working here, both
real traps: a `MABI_GAMEDIR` left exported in the shell silently pointed `play` at the *clone* prefix,
and running any subcommand (`hud`, `cap`, `wine`) without the runner override re-resolved the runner from
the saved setting and re-linked 1318 builtins onto a *different* build while a session was live — the
i386 `ntdll.dll` of those two builds does not match (`a18707bb…` vs `d1b3991c…`), which is the version
skew we have been avoiding. Pin the runner in the setting before experimenting on a live prefix.

## 12-09 (later) — what the raw SMBIOS table actually answers, structure by structure

`tools/smbios_dump.c` (32-bit, the client's bitness) reads `GetSystemFirmwareTable('RSMB')` and decodes
it. First, a correction to anything that claimed this call returns nothing: it does answer, and the
`0 bytes` reading was **my own probe's bug** — `tools/winesysprobe.c` built the provider signature with
`memcpy(&sig, "RSMB", 4)`, which on a little-endian machine is `0x424d5352`, while the SDK spells it
`'RSMB'` = `0x52534D42` (first character in the high octet). Wine's `get_firmware_info()` switches on
`case RSMB:` with `#define RSMB 0x52534D42` (`dlls/ntdll/unix/system.c:305`), so the reversed value fell
into the `default: FIXME / STATUS_NOT_IMPLEMENTED` arm. Fixed with a real fourcc.

Measured, h4t, both bitness paths:

| prefix | answer | contents |
|---|---|---|
| `mabi-z` (identity key present) | 497 B, 7 structures | type 0 BIOS `GIGABYTE` / `FB11C` / `07/15/2019`; type 1 system `GIGABYTE` / `AERO 15 X9` / serial `BDQV66QOKDWT` / UUID `0092d9e1-91ab-4a4f-98b4-c539bb350adf`; type 3 chassis; type 2 baseboard (serial = the UUID in hex, by the patch's own `get_board_serial`); type 4 processor; type 32; type 127 |
| `/tmp/fwt` (no identity key) | 489 B, 7 structures | the **host's real** DMI: `Intel Corp.` / `QCCFL357.0140.2021.0812.1143`, `Intel(R) Client Systems` / `LAPQC71B` / `K63036-304` |

Both rows are consistent with their own hive, which is the important part: `get_system_uuid()` reads
`HKLM\Software\Wine\Identity\SMBIOS\UUID` first and only then `/var/lib/dbus/machine-id`, and
`get_system_serial()` / `get_chassis_serial()` go through `identity_or_sysfs()`. The serial and UUID in
the table match the values in that prefix's `system.reg` byte for byte, so the registry consumers
(`HKLM\HARDWARE\DESCRIPTION\System\BIOS`, WMI-style readers) and the raw table cannot disagree inside one
prefix. A prefix with no key falls back to `/sys/class/dmi/id/*`, which is world-readable for everything
except the serials — that is the row that names the host.

What is still wrong, measured rather than assumed, in the order I would fix it:

1. **Type 4 processor contradicts the CPU the same process is told about elsewhere**: socket `Socket #0`,
   `type 255`, **2 cores**, **0 MHz**, while its own string area says `Intel(R) Core(TM) i7-9750H CPU @
   2.60GHz` (6 cores / 12 threads / 2600 MHz) and the registry CPU keys report the full name. `create_smbios_processors()`
   fills almost nothing; this is the cheapest inconsistency to close.
2. **Only 7 structures, no memory devices at all.** No type 16/17 (physical memory), no type 7 (cache),
   no type 8/9/10/11 (ports, slots), no type 13, no type 41. A real laptop of any of the claimed models
   reports 40-60 structures; the count alone is a fingerprint, and the *absence* of type 16/17 is
   something a firmware parser notices first.
3. **The buffer is not shaped like Windows'.** Wine returns its own 8-byte prologue (`calling_method`,
   `major`, `minor`, `revision`, `DWORD length`) followed by the structures. Windows hands back the
   31-byte `_SM_` entry point area (and the 15-byte `_DMI_` intermediate anchor in the 32-bit case). A
   caller that looks for `_SM_` at offset 0 sees `00 03 00 00 …`. Fixing this means changing the shape
   `wineboot`'s own consumer parses too, so it needs its own A/B, not a bolt-on.
4. **`GetSystemFirmwareTable('ACPI')`, `'RSDS'`, `'FACS'` → 0 bytes** (`STATUS_NOT_IMPLEMENTED`,
   `system.c:2659 FIXME`): Wine implements only the `RSMB` provider. On Windows those give the RSDT/XSDT
   and friends, which is exactly where firmware strings naming a hypervisor would appear, so an empty
   answer is an answer. Synthesizing a checksummed ACPI set consistent with the identity is real work
   (`/sys/firmware/acpi/tables` is root-only, so it cannot be mirrored from the host); flag it for the
   coworker rather than half-doing it.

`EnumSystemFirmwareTables('RSMB')` answers 4 tables (`0, 1, 2, 3`) — consistent with the provider, and
also empty for ACPI. Nothing here claims any of this changes kick timing: the h1/h2 sessions that ran
hours without a kick already carry this same table shape.

## 12-09 (later) — CPU shape is self-consistent; SMBIOS type 4 is the only outlier

New tool `tools/cpuinfo.c` (32- and 64-bit) prints every API that describes the machine, from one
process, so a disagreement is visible in one screen. Measured on `mabi-z` with h4t, both bitnesses:

| read | answer |
|---|---|
| `GetSystemInfo` / `GetNativeSystemInfo` | 12 logical; arch 0 (`INTEL`) for the 32-bit process, 9 (`AMD64`) for the 64-bit one — correct WoW64 answers |
| `GetActiveProcessorGroupCount` / `Count(ALL)` | 1 / 12 |
| `GetLogicalProcessorInformation` | 27 entries: 1 package, **6 cores** whose masks pair as `0x41`, `0x82`, `0x104`, `0x208`, `0x410`, `0x820` (hyperthread pairs CPU0+6, 1+7, …), 4 cache entries per core + 1 shared, 1 NUMA node |
| `GlobalMemoryStatusEx` | 31 931 MB total, 52 411 MB page-file total |
| PEB (`NtCurrentTeb()->ProcessEnvironmentBlock`) | `BeingDebugged 0`, `NtGlobalFlag 00000000`, `NumberOfProcessors 12`, `OS 10.0 build 19045 platform 2` |
| host for reference | `i7-9750H`, 6 cores / 12 threads, 1 socket, 1 NUMA node |

So the Win32/PEB story agrees with the host and with the registry CPU keys, and the debug flags are
clean. The one number that disagrees with all of it is the SMBIOS **type 4** structure measured above:
2 cores, 0 MHz, type 255. That is the cheapest thing to fix in the next runner revision, because a
client that reads firmware and then `GetLogicalProcessorInformation` gets 2 and 6 for the same socket.

Tool bugs found while measuring, recorded so nobody reads old output as findings:

- `tools/winesysprobe.c` built the firmware provider with `memcpy` → reversed fourcc → the false
  "RSMB returns 0 bytes". Fixed; its SMBIOS walk (which assumed a Windows `_SM_` layout) is replaced by
  a 16-byte dump plus a pointer to `tools/smbios_dump.c`, which decodes Wine's own prologue correctly.
- `tools/cpuinfo.c` hand-rolled `NtQuerySystemInformation` through a cast function pointer and got
  `STATUS_INVALID_INFO_CLASS (c0000004)` for **every** class, including class 0, which the identical call
  in `tools/winesysprobe.c` answers successfully. The calls are removed from that tool rather than
  debugged: ntdll's own switch implements `SystemBasicInformation`,
  `SystemLogicalProcessorInformation(Ex)` and `SystemFirmwareTableInformation`
  (`grep 'case System' dlls/ntdll/unix/system.c`), so nothing in the project depends on the broken path.
- Reading `KUSER_SHARED_DATA` at 0x7ffe0000 with PEB offsets (0x064, 0x0b8) printed zeros and looked like
  a Wine gap; those offsets belong to the **PEB**, not the shared page (there `NumberOfPhysicalPages` is
  0x2e8, `SystemCall` 0x308). The tool now reads the PEB through `NtCurrentTeb()`, which is both correct
  and the field a guard actually inspects.

## 12-09 (afternoon) — a from-scratch install paints the login page; the client drive letter was broken

The open question from every "blank login" report was whether a brand-new prefix, built by
`core/install_mabi_debian.sh` with nothing copied from a working one, reaches a *painted* login page.
It does, on `wine-12.0rc1-h4`:

```
MABI_RUNNERS=$HOME/Games/ship-runners ./core/install_mabi_debian.sh \
    --dir $HOME/Games/mabi-h4e2e --runner wine-12.0rc1-h4 \
    --client $HOME/Games/mabi-h4e2e/client --no-run
MABI_GAMEDIR=$HOME/Games/mabi-h4e2e MABI_RUNNERS=$HOME/Games/ship-runners ./core/start_mabi.sh play
  window: 0x1400007
  fresh-h4.png  1024x698  mean=45.4 peak=255  bright-in-content=70862 (16.88%)  -> PAINTED
```

16.88% is well past the painted reference (the login form measures >1%; a blank page measures ~0.1%,
`tools/paint_check.py`). The launcher's first run pulled `bin/` (247 MB) by itself, and
`identity show` on that prefix reports `DESKTOP-OMEZ4SJ`, a drawn `CxSupportId`, win10 build 19045 in
both registry views, and the real host disk/NIC identities — i.e. the hardening is not something the
copy-from-a-working-prefix route was supplying.

One confound had to be removed first, and it is the one the notes have warned about for weeks: a
launcher session from `~/Games/mabinogi/pfx` (`pid 809323`) was still up. The first fresh run
downloaded `bin/`, rendered for ~30 s and exited with no app-side log lines. `stop` in that prefix,
then the fresh prefix alone, gives the PAINTED measurement above.

### The real bug the fresh run exposed: a client folder outside `drive_c` never got a drive letter

`map_client_drive` linked `dosdevices/d:` and the installer printed the path as `D:\`, but the drive
did not exist:

```
  link before: /home/dundell/Games/mabi-h4e2e/client
  link after a wine run: GONE
  first run: D-MISSING
```

Cause: the verified skeleton prefix carries a cdrom device entry `d::` -> `/dev/sda`, and mountmgr keeps
one mapping per letter — `dlls/mountmgr.sys/device.c:create_drive_devices()` walks `a:`/`a::`, skips the
letter when neither symlink resolves, and lets the existing device entry win. wineserver deleted the
fresh `d:` at startup. Fix (`core/install_mabi_debian.sh:194`) removes both forms before linking:

```
  dosdevices: c: d: e::
  D-EXISTS
  wrote: -rw-r--r-- 1 dundell dundell 8 .../mabi-h4e2e/client/probe.txt
  dosdevices after a wine run: c: d: e::
```

Two things learned on the way that contradict assumptions in the older notes:

- `HKLM\Software\Wine\Drives` does **not** define a drive. Writing `"D:"="/home/.../client"` there left
  `D-MISSING` and the symlink still deleted; in the source that key is read only to choose a
  `drive_type` (floppy/harddisk/cdrom) for a letter that already has a `dosdevices` symlink. The symlink
  is the supported mechanism, so `start_mabi.sh`'s removal of `dosdevices/z:` is the right lever for the
  unix root too.
- A prefix cannot be sealed against host block devices from the inside. The install step now deletes
  inherited `?:` device links, but Wine re-mounts what it can see: after `d::` was deleted an `e::` ->
  `/dev/sda` appeared on the next wineserver start, and `\\.\E:` is openable from a Windows process. The
  install message says "inherited links removed … Wine re-mounts a block device it can see" instead of
  claiming the prefix is closed; if that exposure ever matters it is a sandbox question (mount namespace),
  not a prefix-setting one.

Side effect worth knowing: `start_mabi.sh stop` re-links the prefix's builtin DLLs to the *box-wide*
`RUNNER=` line, so stopping the main prefix rewired 667 `syswow64` files to
`~/Games/runners/wine-12.0rc1-h3`. Harmless while each prefix records its own build (the next `play`
re-links to the recorded one, as it did here: "relinked 42 … to wine-12.0rc1-h4"), but it means `stop` is
not a read-only command.

Still open for the from-scratch path: the client download through the patcher (in progress on this
prefix while the game is played for kick timing), and whether the 16 GB client on `D:` behaves the same
as one under `C:\Nexon\Library\mabinogi`, which is what the long h1/h2/h3 sessions used.

### Two observations from playing on the fresh prefix, recorded not fixed

**The "FPS counter going haywire" is the patcher's own HUD, not the game's.** `write_dxvk_conf`
(`core/start_mabi.sh:813`) drops a `dxvk.conf` with `dxvk.hud = fps` next to *every* DXVK-using
executable in the prefix — measured on `mabi-h4e2e`:

```
pfx/drive_c/Program Files (x86)/Nexon/Nexon Launcher/dxvk.conf
pfx/drive_c/Program Files (x86)/Nexon/Nexon Launcher/bin/nexon_client/dxvk.conf
pfx/drive_c/Nexon/Library/mabinogi/dxvk.conf
pfx/drive_c/Nexon/Library/mabinogi/appdata/dxvk.conf
```

The patcher page draws only when it changes, so its HUD sits around 0.2 FPS; when the game is launched
and the patcher minimized, that stale counter floats over the top-left of the screen and reads as a bug.
Close the patcher and the only HUD left is the client's, which counts correctly (the in-game readings in
the h1/h2/h3 sections are from that state). If the double HUD ever wants removing, the knob is to keep
`dxvk.hud = fps` in the two client directories and write only `dxvk.maxFrameRate = 144` in the launcher
directories — DXVK reads `dxvk.conf` from the executable's own directory, so it is per-app by
construction. Not changed: the current behaviour matches what the fps-overshoot sessions were measured
with, and one conf line is what `hud on|off` and `cap N` already manage.

**The patcher installs to its own default regardless of the mapped drive.** The installer mapped the
requested client folder as `D:` (verified `D-EXISTS`, write-through confirmed) and the summary printed
`set the install path to D:`, but the download went to `C:\Nexon\Library\mabinogi` — 16 GB under
`appdata/`, `patchdata/` created at 10:49 — and `~/Games/mabi-h4e2e/client` stayed at 4.0K. That is the
launcher honouring its default, and it is the layout every long h1/h2/h3 session used, so nothing is
wrong; it just means `--client DIR` is an *offer* the user has to type into the patcher, not something
the scripts enforce. The `d::` fix still matters for anyone who does type it.

### 12-09 11:34 — first timed h4 session on a from-scratch prefix: 38 min, no kick

`client.exe` 1275183 + `BlackCipher64.*` 1275306 ran from **10:56:25** until the user closed the patcher
at ~11:34:30 (`session.log` last write 11:34:30, `start_mabi.sh stop` found nothing 23 s later):
**~38 min**, longer than h1's shortest cut (22 m 44 s) and the closest match to h1's ~30 m sample.
Nothing was killed: the process set never changed while the watcher was live, no AC string appeared in
any file, and the exit was the user's own. That is the first h4 session on a prefix built entirely by
`core/install_mabi_debian.sh` (identity `DESKTOP-OMEZ4SJ`, client under `C:\Nexon\Library\mabinogi`), so
the from-scratch path now has both a painted login page and a non-trivial no-kick runtime.

Fixes to the instrumentation itself, because the first two watchers were wrong in ways that would have
been read as evidence:

- `pgrep -f 'Client.exe'` **never matches the game**: Wine reports it lowercase as
  `C:\Nexon\Library\mabinogi\appdata\client.exe`. The watcher printed `PROCS ... none` at 10:57:02 while
  the client and BlackCipher were both alive. Patterns must be case-insensitive
  (`pgrep -if 'client\.exe|blackcipher|nexon_client|CrUtilityMain|xalia'`).
- There is nothing for a log-grep to read: `appdata/` and `patchdata/` hold **no `*.log` files**. The only
  text file is `appdata/errorlog.txt`, and its 180 bytes date to **2020-06-15** with three
  `terminate process - __default_crash_handler` lines — shipped content, not this session. So a kick shows
  up as `client.exe` disappearing, and a *crash* would show up as `errorlog.txt` growing. Watchers now
  watch both.
- The old notes said `gh` was unauthenticated. It isn't: `gh auth status` answers
  `Logged in to github.com account ETomberg391`, so `build/publish_runner.sh` can make the runner release
  without hand-off.

## 12-09 11:40 — h4 packaged and published, and the packaging script had a hole worth the story

`build/runner-tarball.sh --runner wine-12.0rc1-h4` was run against `~/Games/runners/wine-12.0rc1-h4`, which
I had just made a symlink into `~/Games/ship-runners`. Output:

```
    ok     1510 images stripped
    ok     staged size 0 MB -> 0 MB
    ok     no machine paths, no game material in the tree
    ok     4.0K asset, 93d2d397a485b75c8a37ab325be06743…
    ok     extracted: wine-12.0-rc1 | wineboot ok | Microsoft Windows 10.0.19045 | wow64 AMD64 | identity marker intact
```

Every check green, and the asset was **216 bytes**. `cp -a` of a symlinked source copies the *link*, so the
staging dir held a symlink; tar archived that link; and the smoke test then followed it back to the real
runner on this machine, so `wine --version`, `wineboot -i -u`, 32-bit `cmd.exe` and the identity-marker grep
all tested the tree the archive does not contain. Publishing that would have handed every user a 216-byte
download that "verified".

The worse part: with `TREE` a symlink, `find "$TREE/files"` descends into the **source**, so
`strip --strip-all` ran against the live runner. Measured on the same path, before and after that run:

```
  live du -sh (audit, 11:2x):   1.7G   /home/dundell/Games/ship-runners/wine-12.0rc1-h4
  live du -sh (after, 11:4x):    536M  … same path, 1818 files, 1510 of them ELF/PE images
```

So the h4 tree this project is verified on had its debug sections removed by a packaging run. That is the same
operation the script already performs on staged copies, and PE `.debug_*` sections are never loaded (and the
38-minute session above ran on a tree that had already gone through it), but h4 is no longer byte-identical to
the h1/h2/h3 trees, and nothing in the run output said so.

Three guards added, all on measured numbers rather than guesses (my first thresholds were guesses and fired
wrong twice: I wrote ">3000 files" for a tree that is 1818 files):

- `SRC=$(readlink -f …)` when the runner is a symlink, printed as `resolving symlinked runner …`.
- after staging: `staged > 1000 files` **and** `before >= 300 MB`, with the shapes recorded — 536 MB / 1818
  files stripped, ~1.7 GB unstripped, same file count.
- after extracting the archive in the smoke test: `xfiles > 1000` (~1850 real). This is the one that catches a
  symlink-packed archive, because everything downstream of it follows the link and passes.

Repacked clean: `dist/wine-12.0rc1-h4.tar.xz` **134 066 420 bytes** (128 MB), sha512 `e7fbea5a…`,
`extracted asset holds 1853 files`, wineboot ok, `cmd /c ver` = Microsoft Windows 10.0.19045, 32-bit wow64
`cmd.exe` ok, identity marker intact after stripping, 0 opens under the baked prefix (fully relocatable).
Published through `build/publish_runner.sh`: tag [`runner-wine-12.0rc1-h4`](https://github.com/ETomberg391/Mabi-on-Linux/releases/tag/runner-wine-12.0rc1-h4),
and the installer's own two-fetch pattern was verified against it — the URL answers 200 with
`content-length: 134066420`, and the published `.sha512sum` is byte-identical to the local sidecar.
`RUNNER_NAME` in `core/install_mabi_debian.sh` is now `wine-12.0rc1-h4`.

## 12-09 11:45 — the env patch works, and h4 still tells the client it is Wine

`tools/envdump.c` built 32-bit (probe mtime 10:17), one run per prefix, same box:

| prefix | wine | variables in the block | what is in it |
|---|---|---|---|
| `mabinogi` | h3 | **155** | `DISPLAY`, `DBUS_SESSION_BUS_ADDRESS`, `LD_LIBRARY_PATH`, `SSH_AUTH_SOCK`, `XAUTHORITY`, `USER`, `LOGNAME`, `HOME`/`PATH`/`PWD` as `WINE_HOST_*` — the invoking shell replayed into a Windows process |
| `mabi-h4e2e` | h4 | **43** | no Unix environment imported at all |

So `wine-12.0rc1-env.patch` does what it claims. But the 43 are not clean: 11 of them are Wine's own names,
and their values name the layer, the prefix and the host account outright —

```
WINELOADER=\??\unix\home\dundell\Games\ship-runners\wine-12.0rc1-h4\files\lib\wine\x86_64-unix\wine
WINECONFIGDIR=\??\unix\home\dundell\Games\mabi-h4e2e\pfx
WINEDATADIR=\??\unix\home\dundell\Games\ship-runners\wine-12.0rc1-h4\files\share\wine
WINEDLLDIR0=\??\unix\home\dundell\Games\ship-runners\wine-12.0rc1-h4\files\lib\wine
WINEHOMEDIR=\??\unix\home\dundell
WINEUSERNAME=dundell     WINEUSERLOCALE=C
```

These are put in the block by ntdll itself (`dlls/ntdll/unix/env.c`), not imported from the Unix environment,
which is why the env patch left them. A guard does not need SMBIOS or firmware tables to identify this
environment: `GetEnvironmentVariableW(L"WINEHOMEDIR")` answers a unix path containing the username, and
`GetEnvironmentVariableW(L"WINELOADER")` names the compatibility layer. Nothing else in the block of a real
Windows 10.0.19045 machine looks like that. This is the next runner revision's work (h5): stop publishing the
`WINE*` names into the application's environment block, the same way the env patch stopped importing the Unix
one — a real Windows process never sees them, and Wine's own internals read them from the Unix side, so the
change is removing them from the block, not faking values.

Also standing: `--check` on the main prefix now reports `FAIL prefix d3d dlls are not wine-12.0rc1-h3's copies`
for the vkd3d set. That is churn from today's stop/relink runs on a prefix that records h3 while its GPU dlls
came from `wine-12.0rc1-h4t`; the next `play` re-links them, so it is self-healing rather than a shipping
problem.

---

## 2026-12-09 17:40 -- blank login page: the stall is inside Chromium's network service

Probing instrumented the launcher instead of guessing at it: the same 32-bit coreapp was
run with `--inspect=127.0.0.1:9229` (Node inspector on the browser process, reachable from
the host because Wine's loopback is the host's) and `--remote-debugging-port` for the
renderers. `tools/cdp_eval.py` drives either endpoint.

What the launcher's own state says in a stalled run (`mabi-e2e`, prefix records
`wine-12.0rc1-h1`):

| check | result |
|---|---|
| `global.application.params` | populated: `environment=live`, `region=1`, `device_id=de5ea217…` -- `initConfig()` finished |
| `global.windows` | `main` + `tooltip`, both created, `main` visible, 1024x648 |
| `getGlobal` / `winProp` / `winMethodSync` handlers | registered; emitting them by hand returns values |
| login `webContents` | `loading=true`, `crashed=false`, URL is the real login page |
| `webContents.executeJavaScript('1+1')` | **never resolves** -- the renderer main thread is parked |
| `session.cookies.get({})` | **never returns** -- the network service's cookie sequence is parked |
| `net.request('https://nxl.nxfs.nexon.com/nxl/login…')` | **status=200, 5551 bytes** -- sockets, TLS, DNS all fine |
| `capturePage()` | returns a 1024x648 PNG -- the compositor is alive |

So: everything that does *not* touch the cookie store works (Node-side `electron-fetch`,
which is what the region/product fetches use, and Electron's `net` module, which does not
attach session cookies). Everything that does touch it -- the login document request, the
analytics POSTs, `cookies.get` -- never completes, `loading` stays true, the renderer sits
waiting, and the window stays blank. That is why the same prefix and runner sometimes paint
the login and sometimes do not: it is a race in the network service, not a missing file.

Exonerated by direct measurement in the same prefix (standalone 32/64-bit probes, run
outside the protected game process):

- **GDI fonts**: `tools/font_enum.c` enumerates 2505 families and creates every registered
  face; largest inter-call gap `0.0 ms`. The earlier "it is the fonts" reading compared file
  counts, not behaviour, and is retracted.
- **Name resolution**: `tools/dns_probe.c` -- `nxl.nxfs.nexon.com` 6.7 ms,
  `nxl.log.nexon.io` 10 ms, `www.google.com` 12 ms. Not DNS.
- **Proxy/PAC**: prefix has `ProxyEnable REG_DWORD 0x0`, no `AutoConfigURL`/`AutoDetect`;
  `--no-proxy-server` changes nothing.
- **Corrupt cookie DB**: host-side `sqlite3` reads `Network/Cookies` fine (6 rows,
  `integrity ok`, `journal_mode=delete`); moving `AppData/Roaming/NexonLauncher/Network`
  aside so the store is rebuilt changes nothing.
- **The launcher's own preload**: a replicated preload writing each step to
  `C:\temp\pre.log` finishes every step -- `@sentry/electron` init, the native
  `nexon-cryptography` addon, `nxl-api`, `electron-promise-ipc`, and both
  `sendSync('getGlobal', …)` replies. Not the preload, not the native addons.
- **Prefix content**: a brand-new `BrowserWindow` in the same session loading the same URL
  completes (`loading=false`, title `Nexon Global Launcher`), and the page's own JS runs --
  it just renders an empty shell because that window has no preload, which is the same
  reason native Chrome shows the `o.params` TypeError.

The one difference found between the shipping runners and everything that has ever worked
is the synchronisation backend:

```
wine-12.0rc1      ntsync=5 esync=0 fsync=0     (plain 2026-12-05 build)
wine-12.0rc1-h1..h4  ntsync=0 esync=0 fsync=0  (the hardened runners we ship)
GE-Proton11-16, dwproton-11.0-17               fsync=2 (Proton's own)
```

The h-builds were configured without any fast-sync path, so every event/semaphore wait
round-trips through `wineserver`. A parked network service with all threads idle at ~0 % CPU
and no outbound socket is the signature this produces. Cell A/B of that axis (same prefix,
`MABI_RUNNER=wine-12.0rc1` versus `-h4`) is recorded below as it lands.

Product-side, whatever the A/B says: `start_mabi.sh` should carry a `--check` that reports
the sync backend of the resolved runner (the string counts above), and a `repair` action
that clears `AppData/Roaming/NexonLauncher/{Network,Session Storage,Local Storage}` plus
`lockfile` -- that is the reset a user needs after a hard `stop`, and it is safe (it only
costs the launcher's login cookies).

## 2026-12-09 17:55 -- the blank launcher window is the Microsoft corefonts, and it masquerades as a network wedge

`mabi-e2e` was the one prefix on this box that painted nothing, and it is the one prefix that
had **none of the six Microsoft text faces** (`arial.ttf arialbd.ttf cour.ttf courbd.ttf
georgia.ttf times.ttf`) in `drive_c/windows/Fonts`, while every prefix that works has exactly
those six (528 or 558 other files in the same directory are irrelevant). Copying the six in and
relaunching the same prefix with the same runner:

```
before  ft-25.png  1024x648  bright-in-content=     0 (0.00%)  -> blank
after   ft-25.png  1024x648  bright-in-content= 74932 (17.85%) -> PAINTED
```

Why an hour went into the wrong subsystem: a prefix that cannot answer those family names does
not fail visibly. Through the Node inspector the login `webContents` looks like a stalled
network stack -- `loading=true` forever, `executeJavaScript('1+1')` never resolving,
`session.cookies.get()` never returning, `capturePage()` coming back with 0 bright pixels --
while `net.request` of the same URL returns `status=200, 5551 bytes`. So every network-shaped
symptom is present, and the pages that paint (`nxl://` tooltip, `menu.html`) are exactly the
pages that do not need those families. Ruled out by measurement in the same prefix, all of them
negative: GDI enumeration (2505 families, largest gap 0.0 ms), DNS (6.7-12 ms), proxy/PAC
(`ProxyEnable=0`, `--no-sandbox`/`--no-proxy-server` no change), ntsync masked away in a mount
namespace, the plain `-h1` vs `wine-12.0rc1` sync builds, cookie DB integrity, stale
wineservers, the launcher's own preload and native addons (traced step by step), GPU
compositing, the `app.asar` build (two builds differ by 2 lines), and stock Electron 22.3.27
under the h4 runner, which passes `cookies.set`/`cookies.get`/`did-finish-load`/`net.request`
in 881 ms -- so Electron-under-Wine is fine and the launcher was never broken.

Instrument worth keeping: `tools/font_enum.c` (enumerates what is *installed*, which is why it
first looked innocent -- the failure is a *missing* family, so the probe has to ask for the
name the page requests), `tools/dns_probe.c`, `tools/paint_check.py`, `tools/cdp_eval.py`, and
the stock-Electron harness at `C:\temp\electron22` + `C:\temp\miniapp` inside a prefix, which
separates Wine/Electron faults from launcher faults in one run.

Script changes made from this (core/start_mabi.sh):

- `fonts_stale` and `link_fonts` no longer accept a symlink as "present": only `-e` counts. A
  font linked into a GPU build goes dangling the moment the build is re-pinned, and the old
  `-L` test called that healthy.
- `link_fonts` installs by copy instead of symlink, and when a Microsoft face is still missing
  it runs `core/fetch_corefonts.sh` (winetricks' `corefonts` verb, downloaded from Microsoft on
  the user's machine, EULA accepted there) and retries -- because a fontless prefix is the blank
  window, and a warning line was not enough: `mabi-e2e` had been warning on every launch.
- `font_src` also searches the other runner builds and the other prefixes on this box, since the
  hardened runners carry no text faces at all.

Still open on `mabi-e2e` specifically, from `status` / `directx --check`: `d3dcsx_43` is absent
in both views, its 32-bit `d3dx9_43` is Wine's builtin rather than the client's own copy, and
the Nexon Game Security Service is not installed (`start_mabi.sh ngs install`). None of those
stop the login page; they matter for the game client and for anti-cheat.

## 2026-12-10 09:10 -- the second box's eight findings: verified here, six of them real
Report from the other machine (Ryzen 5 5600 / GTX 1080, running the published v1.0.9 AppImage) checked
item by item on this box.

| # | their finding | verdict here | evidence |
|---|---|---|---|
| 1 | the v1.0.9 payload is two commits behind | **true** | payload `core/start_mabi.sh` mtime `2026-12-09 15:45`; `a30a4de` 16:00, `7143080` 16:10, `48631b9` 12-10 08:22. The published asset therefore lacks both the GPUBUILD install fix and the `play`-time corefonts self-heal |
| 2 | `identity verify` cannot run on a fresh box | **true, and fixed** | `identity_verify` compiles `$root/build/probe/smbscan.c`, and `build/appimage.sh` never staged `build/`. Now staged (`$APPDIR/build/probe/*.c`), and the two failure messages name the missing thing separately (source vs compiler) and offer `MABI_PROBE=`. Here: `probe : built .../logs/smbscan64.exe` then `firmware : 6 of 6 claimed SMBIOS strings present in GetSystemFirmwareTable("RSMB") (and no host DMI value in it)` |
| 3 | README's "bare AppImage needs fuse2" does not reproduce | **true, doc was wrong** | their box has no `libfuse.so.2` and no `/usr/bin/fusermount` (only `fusermount3`) and the bare AppImage mounted and ran, exit 0. This box has both and also runs it. README rewritten: FUSE3 is fine with the current appimagetool runtime, take the tarball when there is no FUSE at all |
| 4 | host-path counters contradict (28 moved / 16 left / status 0) | **real reporting gap, fixed** | `scrub_host_paths` counts only the font tables + Windows Installer records (`host_path_entries` filter), while `host_path_count` greps *every* value whose data starts `Z:\`. Both lines now state their own scope. Not reproducible on this box: every prefix here is scrubbed (all three counters read 0) |
| 5 | the ~250 MB first-run download is invisible to `play` | **true** | the "wait until the file count stops moving" loop exists only in the installer (`install_mabi_debian.sh:1179`); `play` printed a note and returned. `play`'s note and `status`'s bootstrap row now name Nexon's own updater window and the verified end state (308 files / 267 MB) |
| 6 | `status` prints empty CPU fields | **real, fixed** | here it prints fine (`powersave governor, EPP balance_performance, max 4.50 GHz`), because `cpu0/cpufreq` exists. amd-pstate exposes `cpufreq/policy0/` instead and a VM/container exposes neither, and the old line had no fallback: an empty field read as a broken setup. Now falls back to `policy0/` and prints `no cpufreq sysfs on this box` |
| 7 | CJK faces are only noted, never fetched | **true, and it matters less than it reads** | `fetch_corefonts.sh` has no CJK and a free font cannot answer the name (`fonts-noto-cjk` stores `Noto Sans CJK KR`, not `Malgun Gothic`). The clean-room prefix paints the login page with the six MS faces alone, so CJK is a KR/JP/CN client-text requirement, not a login blocker. `link_fonts` now splits the two messages: `fix` for the MS six, `note` for CJK |
| 8 | `NGS service : not installed` after the launcher install, against the README claim | **true; the doc claim was wrong, the behaviour is right** | checked `system.reg` in every prefix on this box: `Services\NGS` + `NGService` present in each prefix that holds an installed game client (mabinogi, mabi-c2, mabi-golden, mabi-wine12, mabi-h4e2e, mabi-shipped, lutris-test, most bisects), absent in every bootstrap-only one (mabi-ship, mabi-e2e, mabi-v109, mabi-scratch, mabi-z, bisect-E/H/P-U3, V/V2/V3). The silent NSIS run never registers it; the game install does. `status`, the installer note, `core/README.md` step 5 and a new troubleshooting row all say so now |

**New open case found while verifying #7.** `mabi-v109` -- the prefix the published v1.0.9 AppImage built on
*this* box -- has the six MS faces present (the v1.0.9 installer's font step put them there, along with the
CJK set: 20 files in `drive_c/windows/Fonts`), its launcher maps `0x1a00007 "Nexon Global Launcher"
1024x698`, DXVK reaches `Presenter: Changing present mode`, and the capture is
`bright-in-content= 0 (0.00%) -> blank`. So a blank login with the fonts already in place is still reachable:
the font cause is sufficient for the e2e shape, not necessary for every shape. Confound not yet separated:
v109 runs `wine-12.0rc1-h4` while the prefix that paints (`mabi-e2e`) runs `wine-12.0rc1-h1`.

**Tooling note for paint checks.** `xdotool` and `wmctrl` are gone from this box mid-session (`command -v`
now says MISSING; the paint checks that ran earlier today used them). Use `xwininfo -root -tree` to find the
window id and `import -window <id>` for the capture; `tools/paint_check.py` is unchanged.

## 2026-12-10 09:40 -- the remaining blank-login shape lives in the registry hives, not in fonts or the runner
Chased on `mabi-v109`, the prefix the published v1.0.9 installer built **on this box**, which is blank while
`mabi-e2e` paints on the same box at the same moment. Every arm measured, each with a paint capture
(`xwininfo -root -tree` for the id, `import -window <id>`, `tools/paint_check.py`):

| arm | result |
|---|---|
| v109 as installed (h4 runner) | window maps `"Nexon Global Launcher" 1024x698`, `Presenter: Changing present mode`, `bright-in-content= 0 (0.00%)` blank |
| the six MS faces + the CJK set | **already present** in v109 (20 files in `drive_c/windows/Fonts`, put there by the v1.0.9 installer's font step) -- fonts are not this shape |
| v109 re-pinned to `wine-12.0rc1-h1` | `0 (0.00%)` blank |
| `mabi-e2e` (the prefix that paints) re-pinned to `wine-12.0rc1-h4` | `74794 (17.81%)` **PAINTED** -- so neither runner build is the cause, in either direction |
| launcher payload | byte-identical: `nexon_client.exe` md5 `21bf97bc16ce` in both, `nexon_launcher.exe` `58a7c006c908`, 310 files / 247-248 MB each |
| copy `ProgramData/Nexon` (4 files) + `AppData/Local/Temp` (193 files, the unpacked `.node` addons) from e2e into v109 | `0 (0.00%)` blank |
| **replace v109's `system.reg` + `user.reg` with e2e's, everything else untouched** | `70717 (16.84%)` **PAINTED** |

So the difference is registry state. Hive shape: e2e `18294` keys, v109 `18067` keys. Only in the painting
hive: ~227 keys of COM/CLSID registrations (`Software\Classes\CLSID\{...}\InprocServer32`,
`\Implemented Categories\`, `\Instance\{...}` -- the DirectShow/`dxdiag`-era set winetricks' verbs register).
Only in the blank hive: `Software\Classes\nxl\shell\open`, MSI `Installer\Products\{...}`, `UpgradeCodes`,
`Image File Execution Options`, `SystemCertificates\CA\Certificates`.

Not yet isolated: which of those keys (or which value inside a shared key) the launcher needs. `winetricks
d3dx9` could not be run to test the COM arm: the hardened runners carry no `protonfixes/winetricks`, and
`start_mabi.sh winetricks` says so and points at `core/fetch_directx.sh`, which fetches upstream winetricks
on demand. That arm is still open.

**Consequence for shipping, stated plainly:** the core-fonts fix removes one cause of the blank login, and it
is necessary (0.00 % -> 17.85 % on `mabi-e2e`), but a prefix built from nothing by the current installer can
still come up blank through a second, hive-borne cause. Until that is isolated, "fresh box paints first try"
is not verified -- `mabi-v109` is a counterexample produced by this project's own installer on this box.

## 2026-12-10 10:05 -- scrub was blind to Wine's `\??\unix\` font entries (fixed), and that was not the blank cause
The value-level hive diff between the blank `mabi-v109` and the painting prefixes named one concrete, real
defect: Wine writes its font mirror as `"@AR PL UKai CN (TrueType)"="\\??\\unix\\usr\\share\\fonts\\..."`, and
`host_path_entries` skipped anything that did not start with `Z:\` while `host_path_count` grepped only
`"Z:\\`. So a hardened prefix (whose `z:` unix-root drive the installer deletes on purpose) keeps 683
font-table entries -- 2049 counting the mirrors -- that point into a filesystem it cannot reach, and every
counter here said 0. That is exactly the contradiction the second box reported as "28 moved / 16 left /
status 0".

Fixed: the filter accepts both spellings, the mapping turns `\??\unix\...` into the host path, and
`host_path_count` counts both. Measured on `mabi-v109`:

    host paths : 2049 registry values moved onto C: (522 font files hard-linked into drive_c/windows/Fonts,
                 0 dead ones dropped). 0 values still name the host
    NT font table: hostpath=0 C=689        (the painting prefixes measure C=683..687, hostpath=0)
    faces in the prefix: 542

The prefix now matches the working ones on the font table and on disk, and the launcher still captures at
`bright-in-content= 0 (0.00%) -> blank`. So the host-path font table is a fingerprint/hygiene bug worth
fixing, not the blank-login cause. Remaining known hive differences against e2e (which paints when its hives
are dropped in): MSI `Installer\Products`/`SourceList`, `Classes\nxl` handler, `Image File Execution
Options`, `SystemCertificates` + `Software\Wine\HostImportedCertificates` (150 values), `MMDevices` audio
GUIDs, `WINEBUS`/`wineusb` enums, speech-voice tokens, and `DisplayVersion` 22H2 vs 21H1.

Method note: the earlier `reg export`/`reg import` of `HKLM\Software\Classes` was a **no-op** here (key count
18067 before and after), so it proved nothing; subtree bisection has to be redone with an import that is
verified to change the key count. Also: after `reg import` the on-disk hives lag until `wineserver -w`, so
count hives only after a flush -- reading them immediately showed 683 host paths that were already gone.

## §9.17  2026-12-10 — the client's map gate on a fresh prefix: the DllOverrides table, not the files

A second machine (Ryzen 5 5600 + GTX 1080) reached a working login but its client never got past its own
protector: `An Error has occured while loading imports. Wrong DLL present.`, and in a later attempt
`client.exe mapped memory 40366080 bytes` (client build `240824`, whose image is ~193 MB) and stopped. The
machine's own notes blamed the VC++ runtime files.

Same prefix, same files, two states:

| `HKCU\Software\Wine\DllOverrides` | client |
|---|---|
| 8 entries (what Nexon's own redist step writes) | maps 40366080, stuck |
| ~42 entries (the set the prefixes that play carry) | **maps 202324480**, no client error |

Narrowed on this box against a fresh `~/Games/mabi-e3` prefix — environment only (`WINEDLLOVERRIDES`), files
untouched, `wineserver -k` between arms:

- the 12 VC/CRT names pinned `native,builtin` are enough on their own: still 202324480;
- the `api-ms-win-crt-*` pins are inert — this box's playing prefix holds 42 override entries and **0**
  matching **files** in `system32`/`syswow64`, so it has been playing for weeks without them;
- the full 42-entry table does not reintroduce the DLL-import error, so "errors on a DLL" and "maps but never
  starts" are separate states, not one bug;
- the two `disabled` names (`atiadlxx`, `nvcuda`) ship because the prefixes that play carry them; that arm has
  not been isolated.

Shipped in `core/start_mabi.sh` `dll_overrides()`: the d3d set, the VC/CRT set (each name gated on the file
existing in `system32` or `syswow64`), `atiadlxx=`/`nvcuda=`, with `MABI_DLLOVERRIDES` layered last. Env rather
than the hive so a prefix installed by an older release heals on its next launch. `status` now prints the
**merged** override string — it used to print only `MABI_DLLOVERRIDES`, which made "is my pin live?"
unanswerable — and the font table with units, e.g. `font table : 709 values under HKLM\Software\Microsoft\
Windows NT\CurrentVersion\Fonts, 0 of them naming this host's font files`.

Four defects from that machine's run are fixed in the same release: an install that printed FAIL lines still
exited 0 (`bad()` now sets a flag, install mode exits 1, `--check` re-run is the pointer); `reg import` failures
now print wine's own message instead of being discarded; `--check` reports the i386 architecture and the two
core i386 packages as `ok` rows instead of staying silent; the 40 GiB free-space check moved out of the
interactive-only branch so the launcher window's Install path warns too; and `build/appimage.sh` writes a
`.sha512sum` for the AppImage itself, not just the tarball.

## 2026-12-10 — machine profiles: `identity list|use|new`, seven real machines, CPU-guarded

Asked for: a dropdown in the launcher's settings that picks which machine the prefix answers as, a custom name
for people who want their own, and several identities so two game folders on one box can look like two boxes.

`core/identities/*.env` is the shipped list — a board, BIOS vendor, BIOS version and BIOS date that shipped
together, plus `MATCH_CPU=`. `aero15-2019` stays the default: it is the machine every verified long session in
this repository has answered as, so nobody's prefix changes by upgrading.

| profile | machine | fits the CPU |
|---|---|---|
| `aero15-2019` (default) | GIGABYTE AERO 15 X9, BIOS `FB11C` 07/15/2019 | i7-8750H/9750H (Family 6 Model 158) |
| `dell-xps-15-9570` | Dell XPS 15 9570, BIOS `1.14.0` 09/28/2021 | same Coffee Lake-H mobile part |
| `hp-omen-15-dc1` | HP OMEN 15-dc1xxx, board `8587`, BIOS `F.26 Rev A` 05/20/2021 | same |
| `msi-gs65-8rd` | MSI GS65 8RD, BIOS `E17.014` 09/26/2019 | same |
| `asus-tuf-a15-zen2` | ASUS TUF Gaming A15 FA506IV | Zen 2 mobile (Family 23 Model 3x) |
| `asrock-b550m-zen3` | ASRock B550M Pro4 | Zen 3 desktop (Family 25 Model 3x) — the second test box |
| (user `identity new NAME`) | whatever this prefix answered with, saved editable | `MATCH_CPU=.*` |

Mechanism:

- `ident_profile` = `MABI_IDENTITY` (for a prefix that has not drawn one) else the `PROFILE=` line inside
  `$GAMEDIR/identity.env` else the default. Per game folder, not per box, which is what makes two folders
  two machines. `machine_lines` feeds `identity_gen`, so `play`, `identity apply` and `identity use` all draw
  from the same file.
- `identity use NAME` refuses when `MATCH_CPU` does not match the `CentralProcessor\0` string this prefix
  already publishes (nothing here changes the CPU, so an AM4 board answering next to an Intel mobile chip is a
  tell by itself); `MABI_IDENTITY_FORCE=1` overrides. `identity show` now prints that agreement every time.
- A profile names a **model**, never a unit: `identity use` carries `SMBIOS_UUID`, `SMBIOS_SystemSerial` and
  `SMBIOS_ChassisSerial` over from the old `identity.env`, drawing fresh ones if the file predates them. Without
  that carry-over the first profile switch would have silently dropped the UUID line and put the prefix back on
  the type-1 UUID Wine builds out of `/var/lib/dbus/machine-id` — the exact marker h3's SMBIOS patch exists to
  remove. Profiles deliberately contain no UUID and no serial.
- Changing it while a session is up is refused (`game_pids`), same rule as switching the wine build: the SMBIOS
  overrides are read at boot, so `identity_write` boots the prefix, and booting over a live `services.exe`
  changes nothing the running client can read.
- Page side: probe keys `identity`, `identprofile`, `identities`; cgi action `identity` (`?v=NAME` apply,
  `?new=NAME` save a copy, bare = `identity show`, name pattern-checked in both the CGI and core); a
  *Machine identity* card on the Settings tab whose dropdown is built from probe, so it can never offer a name
  core would reject.

Verified today (scratch prefix `~/Games/mabi-e3`, runner `wine-12.0rc1-h3`, session idle):

- `identity use asrock-b550m-zen3` → refused: `'asrock-b550m-zen3' does not match the CPU this prefix answers
  with: Intel64 Family 6 Model 158 Stepping 10`.
- `identity use hp-omen-15-dc1` then the 32-bit `build/probe/smbscan32.exe` in that prefix: type 0 `HP` /
  `F.26 Rev A` / `05/20/2021`; type 1 `HP` / `OMEN by HP Laptop 15-dc1xxx` / SKU `2CG4AVB_AB_0843` / serial
  `V602WVIYHP2J`; type 2 board `HP` / `8587`; type 3 chassis `Chassis Version 01`; UUID bytes equal the
  `SMBIOS_UUID` in `identity.env`; type 4 still the real `Intel(R) Core(TM) i7-9750H`, which the profile's
  `MATCH_CPU` expects. `identity verify`: *6 of 6 claimed SMBIOS strings present in
  `GetSystemFirmwareTable("RSMB")` and no host DMI value*.
- Switching `hp-omen-15-dc1` → `aero15-2019` → `dell-xps-15-9570` kept the same `SMBIOS_UUID`,
  `SMBIOS_SystemSerial`, `SMBIOS_ChassisSerial` in `identity.env` across all three.
- Guard: with a `cmd /c ping` session held up in that prefix, `identity use` died with
  `this prefix has a session up (pid 912242) -- 'start_mabi.sh stop' before changing the machine it answers as`.
- Page: `./mabi-launcher.sh serve 41788` + headless Chromium — the card renders, the dropdown lists all seven,
  current one pre-selected, pill reads `dell-xps-15-9570 — DESKTOP-Y4RBFZ6`, and clicking *Use this machine*
  wrote the prefix (core's own words came back in the card, then `identity show` confirmed
  `profile dell-xps-15-9570 … cpu match … fits`). The scratch prefix was put back on `aero15-2019`.
- `bash -n` clean on `core/start_mabi.sh` and `ui/cgi-bin/mabi-api.sh`.

Nothing Nexon-shaped ships: `core/identities/` is board/BIOS strings for third-party retail machines only, and
`build/appimage.sh` picks the folder up through its existing `cp -a "$ROOT/core"`.

Built as **v1.0.14** (`build/appimage.sh v1.0.14` → `dist/Mabinogi-Launcher-x86_64.AppImage` 2.1 MB plus its
`.sha512sum`). Proof it is inside the package, not just in the checkout:
`MABI_GAMEDIR=/tmp/no-such-folder APPIMAGE_EXTRACT_AND_RUN=1 dist/Mabinogi-Launcher-x86_64.AppImage cli identity list`
answered with the six shipped profiles resolved out of `…/appimage_extracted_…/core/identities/` — and `list`
needs no prefix, so that works on a box that has never installed anything.

## 2026-12-10 — second box from nothing on v1.0.14: in game first attempt; the launcher's DirectX offer is the trap

User-reported run on the second machine (Ryzen 5 5600 desktop): every mabi folder removed, then one file — the
v1.0.14 AppImage, right-click → *Allow Executing*, run — the window's Install path (runner download + fresh
prefix), and the game came up on the **first** attempt. First end-to-end pass of the
"one AppImage → install → play" route on a box that had nothing of the project on it; the earlier second-box
passes began from a checkout or a copied prefix.

The one thing that went wrong is Nexon's step, not ours: after the client download the launcher offers to
install DirectX and the Visual C++ runtimes. **Allowing it froze the launcher; cancelling it went straight
through.** Cancelling is safe because the prefix already answers those names — the VC++/UCRT copies come from
the wine build, `d3dx9`/`d3dcsx` from `fetch_directx.sh`, and most of the eight resolve to Wine builtins that
this project has run in game for hours. Read on the main prefix a minute later:

```
d3dx9_43   system32:MS 2401112B   syswow64:link<builtin>
d3dcsx_43  system32:MS 1907552B   syswow64:MS 1868128B
d3dcompiler_43 / d3dx10_43 / d3dx11_43 / xaudio2_7 / xactengine3_7 / xapofx1_5   link<builtin> both trees
```

Root cause is already on record above: `dxwsetup.exe`'s first call is inseng's `RegisterInstallEngineCallback`,
exported by neither `setupapi.dll` nor `inseng.dll` in any build we ship, so the step parks (48 min in
`ntsync_schedule`, three sockets) rather than failing. What was missing was that the *user* had to discover the
Cancel button, so it is now said out loud:

- `install_mabi_debian.sh` closes the DirectX check with `when the launcher offers to install DirectX / VC++
  after the download: cancel that window, do not install`, and a line saying whether this prefix already answers
  every name the client imports.
- `status`'s `redist` line, and the `redist` subcommand's `fix` block, say to cancel that window and name the
  missing export instead of implying a network problem.
- `README.md` has a named subsection (*The launcher's own DirectX / VC++ offer: press Cancel*) and
  `core/README.md` has a troubleshooting row beside the WinLicense one.

Verified after the edits: `bash -n` clean on `core/start_mabi.sh` and `core/install_mabi_debian.sh`;
`install_mabi_debian.sh --check --dir ~/Games/mabi-e3` prints `7 DirectX runtime name(s) absent here, or
answered by a Wine builtin` followed by the new cancel lines; `start_mabi.sh redist` on an idle prefix still
answers `none`; `directx --check` output above is the main prefix unchanged.

Still open on that box, unchanged: no long in-game timer yet (the 22m44s…4h49m28s samples are all the main box,
main account, mouse with two macros), and its GPU is a GTX 1080 with no NVIDIA-specific testing beyond it
working.

## 2026-12-11 — **13 h in game, no kick**, on the second box, from a from-nothing v1.0.15 install

User-reported, checked this morning: the second machine (Ryzen 5 5600 desktop, GTX 1080) with every mabi folder
removed took one file (the v1.0.15 AppImage, right-click → *Allow Executing*), used the window's Install path
(runner download + fresh prefix), logged in, **cancelled** the launcher's DirectX / VC++ window, went in game,
sat there overnight and was **still in game after ~13 hours**. Main account.

That replaces **4h49m28s** (main box, `wine-12.0rc1-h1`, 2026-12-06 20:02:26 → 2026-12-07 00:51:54) as the
longest clean session this project has seen, and it is the first long sample that is: on a **second machine**,
on a prefix **built from nothing by the shipped installer**, and on the **shipped h4 runner** (the earlier
long runs were h1/h2 builds on the main box).

Not controlled, stated plainly:

- ~13 h is remembered, not measured: no `start_mabi.sh watch` census was running on that box, so there is no
  `ngs-watch-*.csv`, no BlackCipher log cut and no verdict-burst check. Next sample there should start the
  watcher (`./Mabinogi-Launcher.AppImage cli watch 5`) so the number is a file, not a memory.
- Idle-ish: the character was left sitting. The 4h49m run was also largely idle, so the comparison is fair, but
  it says nothing about active play.
- Account: main, as in every long sample. Mouse macros on that box: unknown (the macros live in the mouse on the
  main box; whether the second box used the same mouse was not recorded).
- The prefix is h4-built, so this is also the first long sample of the `h4` hardening set (identity + SMBIOS +
  withheld Unix environment) rather than h1/h2.

One thing that fell out of it, worth recording because it contradicts our own guard: that fresh prefix answers
the **default profile** `aero15-2019` — GIGABYTE AERO 15 X9, BIOS `FB11C`, a 2019 Coffee Lake-H laptop board —
while its own `CentralProcessor\0` publishes an **AMD Ryzen 5 5600** (Family 25 Model 33). That is exactly the
board/CPU disagreement `identity use` refuses when a *person* picks a profile, drawn automatically by the
default, and 13 hours of game produced nothing from it. So: no evidence that SMBIOS/CPU agreement affects kick
timing in either direction, and no reason to think the mismatch was harmless either.

Recommendation for that box, without touching the running sample: if it gets restarted, `identity list` there
will name `asrock-b550m-zen3` as the matching machine, and `identity use asrock-b550m-zen3` makes the answer
self-consistent before the next timed run. Keep the current session untouched: it is the best sample we have.

## 2026-12-11 — third box (i7-4785T / **GTX 860M**, Ubuntu 26.04): two render faults, one game-side fix, **5h04m measured**

`notes_to_devs.md` came back from that box with the full write-up; the project-relevant facts:

- Install path worked from one v1.0.15 AppImage on a brand-new Ubuntu 26.04 (Wayland/GNOME, no repo checkout):
  runner + prefix fetched, login painted, download completed, DirectX/VC++ window cancelled as documented.
  No blank-login problem at all — the font-table fix from 2026-12-10 carried.
- `client.exe` then **froze at Start game**. Two separate faults, one per GPU stack, neither of them the prefix:
  NVK (Mesa 26.2.4, nouveau) died inside DXVK's own built-in pipeline creation
  (`Failed to create built-in graphics pipeline: -13`, `Exception on CS thread!` → the CS thread is gone, so every
  later D3D9 call blocks and nothing ever crashes); after switching to NVIDIA **580.196.07** (the last driver
  branch that supports Maxwell), the kernel logged `Xid 13` shader exceptions against `pid=… name=client.exe`
  50 s in and DXVK answered `VK_ERROR_DEVICE_LOST` x19. `vkcube` runs clean, the launcher's D3D11 GPU process runs
  clean, and the client's own DXVK shader cache was 0 bytes — so the fault is in this game's shaders on GM107, not
  in the card, not in our dll pins and not in the prefix.
- **The fix is game-side and touched no renderer, prefix or identity:** `stop`, `start_mabi.sh options cheap`,
  `Run`. That is `HKCU\Software\Nexon\Mabinogi`: `NoEffectOption 0→1`, `UseGlowEffect 1→0`, `Shadow 2→0`,
  `UseWholeEffect 1→0`, `UseFootStepEffect 1→0`, `ReflectionDetail 2→0`, the two `Others*Effect`, and three
  `*NameShow` keys. In world, HUD painting, 34 % GPU util at 789 MiB of 2 GiB, and the box is CPU-bound
  (`load 10`: 94 % of one core) at 2.2 GHz, which matches our own single-thread finding.
- **Longest instrumented session on the project: 5h04m06s, no kick, no GPU fault** — `client.exe` pid 457927,
  836 census rows with `game=1` in every one, the game/chat/reporting endpoints present in 836/836 rows, **zero**
  `CLOSE_WAIT`/`FIN_WAIT`/`LAST_ACK` in 184 528 socket samples, VRAM flat at ~1.04 GiB, `majflt` +70 over 5 h.
  Read honestly, it is an *idle* session (`majflt` proves it), so it is a floor for a played one. Ordering against
  our other samples: **~13 h** (second box, user-reported, no census) > **5h04m** (this box, fully instrumented,
  so the longest *measured* run) > **4h49m28s** (main box, h1, measured).
- Its own hardening audit, re-run after the driver install flipped the PRIME pin gate on: guest block 38 variables
  with none of the Unix names, 0 `wined3d`/`opengl32` mappings in the client, 0 `VkLayer` mappings, `DXGI: Hiding
  actual GPU` active, 0 registry host paths, disk serial drawn rather than host (`lsblk` disagrees with `status`),
  unix-root hidden. Two gaps it found and what is now done about them: the guest block still carries
  `WINECONFIGDIR/WINEDATADIR/WINEDLLDIR0/WINEHOMEDIR/WINELOADER` + `WINEUSERNAME` with real host paths
  (unremovable — see the next section), and `identity verify` could not run there at all.
- Anti-cheat delta for that box: only the option keys moved. Runner, DXVK pins (md5-matched), dll overrides,
  identity profile and GPU dlls were unchanged, so its kick timer stays comparable to ours. Two deltas were never
  exercised by an idle 5 h: the `aero15-2019`-next-to-Haswell contradiction (now fixed by default) and the missing
  `/dev/ntsync`.

## 2026-12-11 — the six tooling defects that report raised, and what changed

All of them are in `core/start_mabi.sh`; each was checked by running the command on this box.

1. **`status` invented a "no GPU" verdict.** `dxvk device` took `tail -1` of DXVK's `Found device:` list — the last
   adapter *enumerated*, which is Mesa's llvmpipe on any box that installs `lvp_icd`. A healthy GTX 860M read
   `CPU-rendered - the Vulkan ICD for your GPU is missing; the game will not run` two lines under its own
   `Creating device:` block, and that is what sent the player down a dead end. It now reads the adapter under
   `Creating device:` plus its `Driver:` line (`dxvk_device`), falling back to the last *hardware* `Found device:`.
   Verified here: `dxvk device : NVIDIA GeForce RTX 2070 with Max-Q Design (NVIDIA 595.104.2)`.
2. **`gpu pin` printed a static lie.** It named the PRIME/ICD pins even on a box where the gate was off, and even
   though two of them never reach the guest block. `wine_env` and `status` now share one gate (`gpu_pin_gate`), and
   status prints `applied on this box -> <resolved list>` or `not applied here (no /dev/nvidiactl, no
   libGLX_nvidia)`.
3. **`dGPU :` was blank without `nvidia-smi`**, which reads as broken on a nouveau box. It now names the reason and
   points at `vulkaninfo --summary`.
4. **Nothing anywhere captured a GPU fault,** so a driver fault was indistinguishable from a Nexon kick. Added:
   `gpu_fault_count` (kernel `Xid` count from `journalctl -k -b`, `VK_ERROR_DEVICE_LOST` / `Exception on CS thread`
   count from the session log) into `status` (`gpu faults :` line), into `ngs_snapshot` (a named block, with the
   pids the kernel blamed), and two new `watch` columns `xid`/`dev_lost` fed by a `journalctl -k -f` sidecar
   (`*-xid.txt`). Verified: header has 27 columns, sidecar created, `gpu faults : none this boot (0 kernel Xid, 0
   DEVICE_LOST in session.log)` on this box.
5. **`session.log` was truncated on every `play`,** which is how the first fault's evidence disappeared. `rotate_log`
   keeps `session.log`, `.1`, `.2`, `.3`.
6. **The identity default contradicted that CPU** (a 2019 GIGABYTE BIOS next to `Family 6 Model 60`, `status`
   printing `cpu match : MISMATCH`), and no shipped profile fitted Haswell. Added
   `core/identities/dell-precision-m4800.env` (Dell Inc. / Precision M4800 / BIOS A17) and made a fresh prefix draw
   the *shipped* profile whose `MATCH_CPU` agrees with the CPU it reports (`ident_default`), with `aero15-2019`
   still the fallback. Matrix checked by hand: Model 60 and `i7-4700HQ` → `dell-precision-m4800`; Model 158 and
   `i7-9750H` → `aero15-2019` (verified boxes unchanged); Ryzen 5 5600 → `asrock-b550m-zen3`, which also clears the
   second box's contradiction; Model 142 → fallback.
7. **Guest-environment host paths** (`WINECONFIGDIR … WINELOADER`, `WINEUSERNAME`): *not* strippable the way the
   report suggested — `build/wine-12.0rc1-env.patch` already records the measurement that gating that set off kills
   a brand-new prefix at `could not load kernel32.dll, status c0000135`, because `loader.c` reads
   `WINESYSTEMDLLPATH` back out of the same block. So instead of pretending coverage, `status` gained a `guest env`
   line naming the seven carriers next to the registry count. Verified: `guest env   : WINECONFIGDIR WINEDATADIR
   WINEDLLDIR0 WINEHOMEDIR WINELOADER WINEPREFIX WINEUSERNAME`.
8. **`identity verify` could not run on an AppImage box** (no mingw), leaving the SMBIOS half of the story
   unverifiable exactly where it mattered. The probes are now **built and shipped**: `core/probe/smbscan64.exe`
   (PE32+) and `core/probe/smbscan32.exe` (PE32), tracked in git, carried by the AppImage through `cp -a core`, and
   `identity verify` prefers them over any local copy, checks **one probe per arch** (the i386 one is what the
   32-bit client sees), and still falls back to building from `build/probe/smbscan.c` in a checkout. Verified:
   `6 of 6 claimed SMBIOS strings … via x86_64` and `… via i386 (what the 32-bit client sees)`, both with no host
   DMI value in the table.
9. **Its documentation correction of *us*, accepted:** the comment claiming `VK_LOADER_LAYERS_DISABLE` and
   `VK_LOADER_DRIVERS_SELECT` "have never been live" was wrong. They never reach the *guest* block, but
   `libvulkan.so.1` is a host library reading the inherited Unix environment, which is what `wine_env` sets — and
   the box's own audit (0 `VkLayer` mappings inside the live client) proves it. The comment in `wine_env` now says
   that, and the guest-visible trio (`DXVK_FILTER_DEVICE_NAME`, `__NV_*`, `__GLX_*`) stays in the patch allow-list
   for the reason that actually holds.

Not changed, deliberately: `MABI_DLLOVERRIDES='d3d9=b'` stays a diagnostic route and is documented as unsuitable
for a kick-timing baseline (it maps `wined3d` + `opengl32` into the client); `USERNAME` / `C:\users\<unix name>`
stays the host's Unix login on every prefix, which the report itself calls an accepted baseline rather than a
regression.

## 2026-12-11 — v1.0.16 published, payload verified

`build/appimage.sh v1.0.16` → `dist/Mabinogi-Launcher-x86_64.AppImage` (2 226 680 B, sha256
`648889c5…667eb`) and the `.tar.gz` (1 360 123 B, `254cb051…b0ea`), plus `.sha512sum` sidecars, released as
`v1.0.16`. Checked out of the built file, not the checkout:

- `--appimage-extract` then `ls core/probe` → `smbscan32.exe`, `smbscan64.exe`; `ls core/identities` includes
  `dell-precision-m4800.env`; `cat version` → `v1.0.16`; 14 hits for the new helper names
  (`gpu_pin_gate dxvk_device gpu_fault_count ident_default rotate_log`).
- the payload's own `core/start_mabi.sh identity verify` against this box's prefix, with a `logs/` copy of the
  probes also present: it used the payload probe (no `probe: building` line) in 3.65 s and printed
  `6 of 6 claimed SMBIOS strings … via x86_64` and `… via i386 (what the 32-bit client sees)`, no host DMI value.
- offline backup `~/Documents/Mabi_hold` refreshed: repo cloned at the new HEAD, `releases/v1.0.16/` holds both
  assets + both `.sha512sum` sidecars (`sha512sum -c` → `OK` for both) and `NOTES.md`; 699 MB total.

## 2026-12-11 — the GM107M box's second report (`notes-mabi-gpu-xid13.md`): four gaps fixed, one of its inferences disproved

That box got past the fault on its own: `gpu show` + HUD off + `options cheap` + `WindowMode=1 Width=1024
Height=768` + a cleared `~/.cache/nvidia` → character select, `VK_ERROR_DEVICE_LOST` count **0**, no new Xid,
888 MiB of 2048 VRAM used, `client.exe` RSS 3.28 GB. Four variables moved at once, so which one carried the fix
is still open; the report's own §7 listed four tool defects, and all four are now fixed.

**A probe that answers DXGI instead of borrowing xalia.** `gpucheck` used to run `xalia.exe` and read DXVK's
header out of its stderr, which needed a wine build shipping one — the published `wine-12.0rc1-h3/-h4` assets do
not — and could only ever show the vendor/device pair. `build/probe/dxgiinfo.c` (COM through the vtbl: mingw-w64
ships the CINTERFACE structs and IIDs but not the `IDXGIfactory1_Foo` helper macros) is now built for both
bitnesses and shipped in `core/probe/`, and `gpucheck` runs it twice. Measured here in ~8 s:

```
adapter 0: NVIDIA GeForce RTX 2070 with Max-Q Design
            vendor 0x1002  device 0x73df            dedicated video 8160 MiB  shared system 23948 MiB   (64)
            vendor 0x1002  device 0x73df            dedicated video 3072 MiB  shared system  3072 MiB   (32)
info:  DXGI: Hiding actual GPU, reporting: vendor ID: 0x1002  device ID: 0x73df
```

Two conclusions, both of which change what we tell users:

1. **§5 is right and our `gpu)` comment was wrong**: DXVK's *Auto* hides the ids here too, with no
   `hideNvidiaGpu` key in force. The 2026-12-03 measurement that said otherwise came from a state with no config
   line at all. Comment rewritten.
2. **§6's inference is not supported.** The fake swaps *ids* only: the adapter description still reads the real
   card, and the memory is the real card's — 8160 MiB for a 64-bit process, **3072 MiB for a 32-bit one**
   (`Client.exe` is 32-bit, so it plans against a 3 GiB clamp on an 8 GiB card). Nothing is being told it has the
   fake card's 24 GiB, so "the client allocated like a flagship on a 2 GiB laptop" is out. Asked that box to run
   `gpucheck` and confirm ~2048 MiB with the same fake ids, which closes the branch.

**The other three gaps.** (a) `gpu` / `gpucheck` were unreachable from the launcher CLI although the help text
told people to run them — `act_gpu` / `act_gpucheck` now dispatch, and the header's action list names them.
(b) A wedged client was reported as "the game is up": `play` and `options` now print each pid's state, its RSS,
the "sleeping with no work pending — if its window shows no picture, it is wedged" line, and
`GPU memory: N MiB of M MiB already taken by the processes above` when `nvidia-smi` exists — their hung client
held ~450 MiB of a 2 GiB card for half an hour. (c) `options cheap`'s restore line could not undo a hand-set
resolution: `WindowMode Width Height FSAA FSAAQuality SelfErgEffect SelfItemEnhanceEffect UseMyEffect` joined
`OPT_KEYS`, and `cheap` now exports the whole key through `C:\windows\tmp` (Z: is unmounted in these prefixes) to
`logs/options-<time>.reg` and prints `options restore FILE`. Round trip verified here: **219 values** byte-identical
before/after (`diff` of the full `reg query` for `HKCU\Software\Nexon\Mabinogi`).

**New status lines.** `gpu identity : DXGI answered hidden 0x1002:0x73df for the adapter, while the name in
session.log still names the real card` — the name/id split is a real Wine-vs-Windows difference and now it is
reported instead of assumed — and `gpu churn : swapchain recreate + ResetSwapChain N …, EDID complaints N this
boot`. Our own healthy log carries 14 recreates with zero faults, so churn is an amplifier, not the cause; it is
counted because their fault landed inside a `VK_SUBOPTIMAL_KHR` recreate while the kernel failed to read the HDMI
EDID every ~16 s.

**Unresolved on purpose:** whether `Class 0000b097` is the Maxwell 3D or compute pipe. Our earlier README row said
3D, their write-up says compute; the logs only prove the class/offset/data/ESR tuple is identical in all four
events across two boots. It decides whether to file this against DXVK (meta / presenter / SWVP) or against the
game's shaders, so the note tells them to timestamp the Xid against `ResetSwapChain`. Probe binaries were rebuilt
with `build/build-probes.sh` (new, one command for all four probes with their real link libs); `identity verify`
after the rebuild still prints 6 of 6 claimed SMBIOS strings via x86_64 and via i386.

## 2026-12-11 — GPU identity measured at both API levels, and the frame cap now follows the panel

Answering "was the GPU type the problem, and does exposing the real card matter?" needed a measurement at the API
the game actually uses, not the one we had been probing. `build/probe/d3d9info.c` (added; built for both bitnesses
by `build/build-probes.sh`) asks D3D9 through `GetAdapterIdentifier`, fills a 2 KiB scratch block and dumps every
printable run with its offset, and finds the id DWORDs by searching rather than by trusting one struct layout
(mingw's and Wine's `d3d9types.h` put the ids at `@1064`, the MS SDK's `DriverLL`/`DriverLH` would put them at
`@1080`). At both bitnesses, and with the config this project ships, the D3D9 path answered:

```
@0     "nvd3dum.dll"
@512   "NVIDIA GeForce RTX 2070 with Max-Q Design"
@1024  "\\.\DISPLAY1"
@1064  vendor 0x10de device 0x1f10 subsys 0x00000000 revision 0x00000000
desktop mode 1920x1080 refresh 144 Hz  format 22
```

The answer depends on the config, and all three states were measured — `gpucheck` now runs both probes at both
bitnesses and prints a verdict for each:

| config | DXGI, the launcher's Chromium GPU process | D3D9, what `Client.exe` asks |
|---|---|---|
| DXVK default, no key set — what this project ships | fake `0x1002:0x73df` | **real `0x10de:0x1f10`** |
| `gpu show` (`hideNvidiaGpu = False` at both levels) | real | real |
| `gpu hide` (`hideNvidiaGpu = True` at both levels) | fake | **fake `0x1002:0x73df`** |

`hideNvidiaGpu` is therefore live at both levels; my first reading that it was "a DXGI-level option" was wrong and
came from comparing only the default state against `gpu show`. DXVK's `Auto` hides at DXGI and not at D3D9, so the
shipped default never spoofs the game's own adapter query — but `gpu hide` does reach it, which is exactly the axis
the GM107M box moved in its fix. What does not change in any of the three states: the driver module string stays
`nvd3dum.dll`, the description stays the real card, the desktop mode stays the real one, and no host-side string
(Mesa, Vulkan, a synthetic INF name) reaches the D3D9 path. `ui/index.html`'s GPU dropdown label claimed the
default "answers with the real card here", and our own `gpu)` comment treated the DXGI answer as what the game
sees; both now state the measured split.

Per vendor, from DXVK's own option semantics plus these measurements: `hideNvidiaGpu` fires only for vendor
`0x10de`, so AMD GPUs/APUs and Intel GPUs are told their own ids; the exception worth flagging is
`d3d9.hideIntelGpu`, default **True**, and this client is D3D9 — an Intel box would be reported as a known AMD card
through the game's own query, and we have never measured an Intel box. Driver branch, not the GPU model, is what
decides whether this runner renders at all: DXVK 3.x states 575.51.02 as its Linux NVIDIA minimum and sends Kepler
to DXVK 1.10.3, while NVIDIA ends 470.* at GKxxx and 580.* at Maxwell/Pascal/Volta. `install` now reads
`/proc/driver/nvidia/version` and says which side the box is on — measured: `ok NVIDIA driver 595.104.02 (NVIDIA
GeForce RTX 2070 with Max-Q Design) - within DXVK 3.x's stated minimum`, with a `bad … the 470 branch means Kepler`
path for the other side.

**Frame cap follows the panel.** New `display` command (`display`, `display probe`, `display --raw`), `cap auto`,
and `install`'s stage 6 default. Sources in cost order: `xrandr --current` (exact refresh — this panel reads
`1920x1080 143.88*+`), then `/sys/class/drm/<conn>/modes` preferred mode (resolution, no refresh), then the D3D9
probe inside the prefix, which is the only source on Wayland. `round_hz` is nearest-integer on purpose. Verified
end to end on this box: `display` → `eDP-1 1920x1080 @ 143.88 Hz`; `display probe` → `inside : D3D9 desktop mode
1920x1080 @ 144 Hz`; `status` → the same line plus a mismatch hint when `cap 60` was set against the 143.88 Hz
panel; `cap auto` → `capping at 144` with `mabi.env` byte-identical to before; `install --check` → `ok panel …
the frame cap defaults to 144`. Through the real page (busybox httpd + headless Chromium): the strip reads
`panel: eDP-1 1920x1080 @ 143.88 Hz`, the Settings pill shows it, and *Cap to the panel* posts `auto` — the api's
`cap` guard now accepts `auto` — answering `capped to the panel on the next start`.

Three bugs the real runs caught, all now fixed and worth remembering: `xrandr` mode tokens end in `*+`, so matching
`\*$` found no current mode and every host read fell through to sysfs; `${d%/##*/}` is one bad expansion rather
than basename-after-strip; and a helper whose output has no trailing newline makes `read` return non-zero (the
`if read …` branch then reports "answered nothing" even though the variables were assigned).

## 2026-12-11 (late) — three more dated sessions, and v1.0.17 published

`watch` on the main account, no options changes (hud on, `dxvk.maxFrameRate=144`, `dxgi.maxFrameLatency=2`,
in-process GPU, xalia on, ntsync on), identity profile **S5** as recorded in the session log:

| started | uptime |
|---|---|
| 12-10 21:53 | **13 h 32 m** |
| 12-11 11:53 | **5 h 47 m** — user-initiated exit, not a kick |
| 12-11 15:32 | **19 h 44 m 06 s**, no NGS line of any kind |

Kick timestamps in `logs/session.log*`: `12-10 10:17:00`, `15:28:35`, `16:10:51`, `17:31:59`, `17:51:33`,
`19:30:14`, `20:08:14`, `21:52:58`. Nothing after `21:52:58` but `watch: alive` lines, latest `12-11 11:16:57` =
19 h 44 m 06 s.

**What the runner actually was on this box**, checked rather than assumed, because the docs had drifted:
`status` resolves `wine = ~/Games/runners/wine-12.0rc1-h3/files/bin/wine` and `gpu dlls from:
~/Games/runners/GE-Proton11-16-x86_64 -- pinned`, and `session.log`/`session.log.1` both print
`DXVK: v3.2-11-ga541938e36e0587-GE-Proton(dirty)`. So all three long sessions above ran **h3** with the GE-Proton
DXVK set — h4 is the published runner asset that the second and third boxes installed, not what this box is on.
There is also no `dxvk.conf` anywhere inside h3 or h4, and the four in-prefix `dxvk.conf` files hold only
`dxvk.maxFrameRate = 144` plus the HUD line: no `hideNvidiaGpu` key is set by anything we ship. The string exists in
those trees only inside the DXVK DLLs themselves, as the parsed option name. So the shipped state is DXVK's own
default, which is the measured row: DXGI answers the fake pair, D3D9 answers the real card.

**Timing is not a binary.** h1's samples run 22 m 44 s to 4 h 49 m; these run 5 h 47 m to 19 h 44 m, and two 12-09
rows were 55 m and 4 h 50 m. Only h1's *short* samples cluster near an hour. That fits a periodic check whose
outcome depends on what else is being observed, not on a fixed timer, and it reinforces the 13 h h3 sample already
recorded rather than contradicting it. No further Wine change is warranted on this evidence: the axes never varied
here are the mouse macros (this box's mouse has two macro buttons, enabled throughout) and a second account.

**v1.0.17 published** — <https://github.com/ETomberg391/Mabi-on-Linux/releases/tag/v1.0.17> — tag on `ade7b71`
(`90ee170` the code and probes, `a9b123c` the Maxwell box report kept verbatim, `ade7b71` the answers to it).

| asset | bytes | sha256 |
|---|---|---|
| `Mabinogi-Launcher-x86_64.AppImage` | 3 197 432 | `0a7bad37107d82b2508d64132afb4d4a6263189752b5228337999bdfe90c4152` |
| `Mabinogi-Launcher-x86_64.tar.gz` | 2 414 011 | `7c21290c8065efc00b0cd05336481273b9bc15e3e0d2c9bf71cfc7c7efe33dcc` |

Payload verified after extraction: `version` = `v1.0.17`; `core/probe/` holds all ten PE probes including the four new
adapter ones; `ui/index.html` carries the corrected GPU dropdown label; and the payload's own
`start_mabi.sh display --raw` answers `eDP-1 1920x1080 143.88` with no prefix in sight, which proves the new panel
read works from the shipped artifact and not just from the working tree.

One process note, because it cost work: this section had been written earlier in the day and was lost. Another
session committed a `STATUS.md` rewrite (`def8de2`) while this text sat uncommitted in the worktree, and the
replay dropped it. Anyone appending here should commit the append before moving on.

Open next, in value order:

1. **The Maxwell box's single-variable A/B**, in their order: `gpu hide` alone, then `WindowMode=0` alone. They now
   have `cli gpucheck`, so the first number worth having back is the D3D9 line on the 860M: if it answers their real
   `0x10de:0x1392`, the fake pair lived only in the launcher's GPU process and their `gpu show` fix acted on the
   client through the in-prefix `dxvk.conf` that `gpu show` wrote.
2. **The two axes still never varied here**: mouse macros off, and a second account. Everything else has now been
   held constant across a clean 19 h 44 m run.
3. **Nouveau fallback.** Decided, not implemented: detect `nouveau` via `lsmod`/`lspci -k` → install DXVK **2.1.2**
   beside 3.2 in the runner → point `GPUBUILD` at the 2.x set. The runtime switch already exists (`gpupin`,
   `GPUBUILD`); nothing on the Kepler path has been built or tested, and it needs a Kepler box.
4. **A Windows-looking `ComputerName`**, deferred on purpose: six hex chars reads synthetic to a human and to an
   auditor. Prefer a `MABI-`/`DESKTOP-`-style pattern that does not imply a copied name. Cosmetic for NGS on current
   evidence.

## 2026-12-12 — the third box's Xid 13 report answered; the small-card preset shipped

`new_notes_to_dev.md` is box 3's second write-up (GM107M GTX 860M, 2048 MiB, driver 580.196.07, launcher
v1.0.17 on a fresh prefix). It closes the single-variable A/B that the 2026-12-11 open-next list asked for:
the variable that decides whether that card survives is the **render size**, and adapter identity makes no
difference — the fault reproduced identically with the real ids (§1, §2). Item by item, what it asked and what
went in:

| report § | ask | shipped | how it was checked today |
|---|---|---|---|
| §3 | `options K=V …` silently dropped the first pair, and had recorded a `WindowMode=1` in a comment that was never written | the action word is only an action word when it carries no `=`; one `opt_apply` writes the rest | `options WindowMode=1 Width=1024 Height=768` printed and wrote all three, with read-back on the next `show` |
| §8, §10 | one low-GPU control: a ≤ 1 Mpx clamp *derived from the seat*, effects off, GPU ids untouched, snapshot plus one-command undo, offered at install | `options lowgpu` / `options native`; `LOWGPU_PX=1000000` with `low_mode` keeping the aspect; `OPT_LOW` covers the six keys `OPT_CHEAP` left out and `FSAA*`; `display --low` prints the size | `options lowgpu` → `panel 1920x1080 -> 1328x744`, 19 values written; `options restore <snap>` returned 1024x768 exactly |
| §10.1 | threshold ≤ 2048 MiB, not < 2 GB; name nothing about an unidentifiable card | `[ "$vram_mib" -le 2048 ]`, read from `nvidia-smi` then amdgpu `mem_info_vram_total`; unknown → one note, no change | `--check` on this box: `card 8192 MiB driving a 1920x1080 panel -- not a small card, …` |
| §10.2 | gate on VRAM **and** panel; the effect keys alone are safe at any panel size | the pending marker holds `full` or `fx`: small card + > 1 Mpx queues the clamp too, small card + small panel queues effects only | both branches written against the three card/panel shapes; `fx` path runs the same `opt_apply` with `lowgpu_pairs nores` |
| §10.3 | announce it, keep the one-command undo, never a silent preset | install prints card, panel, megapixels, the chosen size and two ways back; the first `play` prints every `key old -> new` | the `--check` line above, plus the play run below |
| §10.4 | an install-time write can be lost, because `Client.exe` rewrites the whole key on exit | nothing is written at install: the installer leaves `.mabi-lowgpu-pending`, `play` applies it once and stamps `.mabi-lowgpu-applied` so it never re-applies after the user edits their own settings | marker set in `~/Games/mabi-e2e`, `play` printed the preset lines and wrote `1328/744`, marker flipped, values read back from the registry |
| §12 | keep the box's guard inside the launcher: on `VK_ERROR_DEVICE_LOST`, stop the wedged client, no root | `start_mabi.sh gpuguard`, started by `play` unless `MABI_GPU_GUARD=0`: watches `logs/session.log`, prints `wedged_note` (pid state, RSS, GPU memory used/total), writes `logs/gpu-fault`, stops the session; the next `play` names the fault and the preset one command away | guard exits 0 when no session is up; `wedged_note` and the refusal path were exercised through `options` while a session was up |
| §11 | the `nv_drm_semsurf_fence_*` kernel errors are correlated with a fault, not proof of one | recorded in the `gpuguard` comment as deliberately not matched, so good sessions are not stopped | static |
| §6 | the `running:` read-out should say state and memory, not just pids — a 2.7 GB `Ssl` client looked like a live game | `probe` adds `pidsnote=` (`pid state MiB` per game pid); the header pill and the Health card print it | `probe` verified against a stopped prefix (empty) and against `mabi-e2e` while its launcher was up |
| §9 | every dropdown opened white-on-white, because WebKitGTK paints the popup list from the system palette | `color-scheme:dark` on `:root`, plus `select option` / `option:checked` rules | served page screenshotted in Chromium: dark-on-dark. The WebKitGTK popup itself is not exercised here; `color-scheme` is the documented lever for it |
| §4, §5 | a windowed / resolution control in the panel, seeded from the panel; and the first session should not guess a size | `probe` adds `panelwh=` / `lowwh=`; Settings grows **Render size**, **Window mode** and **Apply to the game** (token-gated through the same `options` route); when the option key does not exist, `play` seeds `Width`/`Height` from the seat once | end to end against the throwaway prefix: list seeded with `1920x1080 (this panel)` and `1328x744 (small-card clamp)`; apply wrote `1280/720/WindowMode=1` and printed the whole-key snapshot's restore line |
| §5 note | keep `dxvk.hud = fps` as the install default | unchanged — no preset touches the HUD, and `OPT_LOW` holds no HUD key | grep of `OPT_LOW` / `lowgpu_pairs` |

Two latent bugs that testing turned up, both fixed — each of them was already affecting real output:

* `link_builtins` printed `relinked 655 builtin dlls …` on **stdout**, and it runs at the top of every command.
  A prefix that needed re-linking therefore pushed that sentence into `probe` (the page parses `key=value`
  lines) and into the installer's `display --raw` read, where it landed inside the *panel mode*: `--check`
  printed `panel relinked 655 @ builtin dlls … Hz` and then took the "no panel mode read" branch. Moved to
  stderr; `display --raw` now answers `eDP-1 1920x1080 143.88` with nothing else, and `probe` emits only
  `key=value` lines.
* `opt_get` handed back Wine's CRLF value with its trailing `\r`, so every `options show` line and every
  `old -> new` line carried an invisible CR that terminals rendered as a line break (it looked like a
  two-line write). Stripped in the awk.

The page wiring is proven at the HTTP layer, not just by reading the markup: `qparam` url-decodes
`apply=Width%3D1280%20Height%3D720%20WindowMode%3D1` into exactly three argv words, and the browser drove
the served page (`MABI_GAMEDIR` pointed at `~/Games/mabi-e2e`) through select → Apply → report.

Known issue, user-reported 2026-12-12, no code change: with the launcher/patcher window still open after the
game client starts, the DXVK FPS overlay sometimes reports nonsense; closing the patcher window fixes it and
the client's own frame rate is unaffected. One HUD counting two windows' swapchains, not a client fault.

Still open from that report: nothing the box asked for is left unimplemented except the Kepler/Nouveau path
(unchanged, needs that hardware) and whether a 4 GiB card also wants the clamp, for which there is no data
yet. `mabi-e2e` was left with its option key deleted and no preset markers, so the next run there starts from
the "no key" state again.

## 2026-12-12 — the installer stops being apt-only: Arch, Fedora and Bazzite hosts judged by what they answer

A Bazzite user asked whether this runs there. It did not: stage 1 read `/etc/os-release` and died with *"is not
Debian-family; this script only handles apt systems"*. Note the premise correction first — **Bazzite is not an Arch
derivative**, it is a Fedora Atomic (Universal Blue) image: ostree deployment, read-only `/usr`, `rpm-ostree`
layering that its own docs warn against, software expected as Flatpak/AppImage/`distrobox`.

Before writing any code, the actual host contract was measured off the shipped runner rather than guessed:

- `objdump -p` across every ELF in `wine-12.0rc1-h4/files`: the host owes `libc`/`libm`/`libgcc_s`, `libX11` +
  `libXext` (`winex11.so`), and `libvulkan.so.1` (dlopened by `win32u.so`/`winex11.so`). Everything else in the
  list — `libpulse`, `libasound`, gstreamer, gphoto2, sane, pcap, udev — is one optional nservice each. Wine,
  DXVK, VC++, the fonts and the prefix layout all come from the download, which is why a read-only image needs
  **nothing** layered.
- **glibc floor 2.38** for every build this project names (`h3`, `h4`, GE-Proton11-16, dwproton-11.0-17 — all four
  identical by highest imported versioned symbol). Stage 1 now says it before the download; the floor means
  Ubuntu 23.10+, Debian 13+, Fedora 39+, Arch 2024-on, and rules out Debian 12 / Ubuntu 22.04.
- **32-bit host libraries are a property of the wine build.** `h3`/`h4` ship `i386-windows` + `x86_64-unix` and no
  `i386-unix`: PE32 images run on the 64-bit host through WoW64, proven live
  (`syswow64\reg.exe query HKLM\Software\Wine\Drivers` → `Audio REG_SZ winepulse.drv`). GE-Proton and dwproton ship
  `i386-unix`, whose `crypt32.so` links `/lib/i386-linux-gnu/libc.so.6`. So the ~14 i386/multilib installs the old
  stage forced were never needed by the published runner — and on Arch that whole `[multilib]` argument is gone.

What changed: stage 1 maps a package family (`apt`/`dnf`/`pacman`/`rpm-ostree`/`unknown`) and never refuses an
unknown one; `/run/ostree-booted` marks rpm-ostree images, where the installer installs nothing and only prints
`rpm-ostree install …`. Stage 2 probes the requirement (command, loader-cache soname, CA bundle path, any
`icd.d/*.json`) and maps to names per family through `pkg_words` / `install_words` / `install_line`;
`multilib_check` decides the 32-bit question from the build's layout, from stage 2 or stage 3. Found and fixed on
the way: the Vulkan-driver probe `ls a/*.json b/*.json` exits non-zero if **one** directory is absent, which made
this box read as having no Vulkan driver; `mabi-launcher.sh`'s busybox message was apt-only and its `cli` action
list still said `options [show|cheap]`; `core/fetch_directx.sh` told every family to run `apt-get`.

Docs: **`NON_DEBIAN.md`** (the user-facing version: the measured contract table, the 32-bit layout table, the
rpm-ostree/SELinux/ntsync/Wayland notes, per-family copy-paste commands, and the walls no packaging fixes —
arm64, glibc &lt; 2.38, drivers older than DXVK 3.x's minimum); a `core/README.md` section for the script detail;
two README rows.

Verified 2026-12-12, `--check` only, nothing mutated: the apt path against a pre-change capture — same verdicts,
exit 0, plus the glibc line, and the three i386 lines replaced by one WoW64 line; Fedora 43 `os-release` → dnf
wording, all `ok`; Bazzite `os-release` + the ostree mark → the read-only-image branch; Arch `os-release` +
`MABI_PKG=pacman` → pacman wording, and with `MABI_RUNNER=GE-Proton11-16-x86_64` exactly one FAIL
(*"needs the [multilib] repository"*), exit 1. `bash -n` clean on both scripts.

**Not verified:** a real install-and-play on Arch, Fedora or Bazzite hardware — the branches are exercised, the
machine is not. From whoever tries it, the useful artifacts are `…/Mabinogi-Launcher-x86_64.AppImage cli deps`
output and which lines printed `FAIL`. Also still untested project-wide: AMD/Intel GPUs (every session measured
here is NVIDIA) and a Wayland-only session (the runner ships `winex11.so` only, so it runs through XWayland).

## 2026-12-12 — "Checking this machine" spun forever: one h3 registry read, and a relink pass that never settled

Pressing Check in the v1.0.19 launcher never came back. The installer was never at fault — no
`install_mabi_debian.sh` process existed at all. Two independent bugs in the *status* path:

1. `start_mabi.sh probe` reads the registry through Wine with no bound, and the page polls it every 5 s. On the
   prefix that still recorded **h3**, `reg query HKLM\HARDWARE\DESCRIPTION\System\CentralProcessor\0 /v Identifier`
   burned 12.5 s of CPU, died in `virtual:virtual_setup_exception stack overflow 2944 bytes`, and answered nothing
   (rc 1); the same key answers in 3.9 s under h4. Six polls meant six hung `wine reg query` clients (all parked
   in `ntsync_schedule`, 0 % CPU) with the httpd children queued behind them. **h3 is superseded — it cannot read
   the CPU identity key; the shipped runner stays h4.** This prefix now runs h4 (`runner wine-12.0rc1-h4`,
   sampled links verified inside h4, `.mabi-runner` = h4).
2. `link_runner_dlls` compared `readlink -f "$dst"` against the *unresolved* `$src`, and `~/Games/runners` is
   itself a symlink (→ `~/Games/ship-runners`), so the containment test never matched and every command re-linked
   all 1318 builtin links: 7.4 s of system time per poll, against a prefix that was already correct.
3. A third, independent one in the report itself: stage 3 resolved the GPU build by "a published runner ships
   its own DXVK", ignoring `$PREFIX/.mabi-gpu`, so this h4 prefix pinned to GE-Proton11-16 read as
   *"prefix d3d dlls are not wine-12.0rc1-h4's copies"* for all six vkd3d entries while core's own probe said
   `gpupin=GE-Proton11-16-x86_64` and re-pinned from GE. Both builds carry `vkd3d-2.2-59-g323e5888c` with
   different bytes, which is why the md5s disagreed. The check now reads the prefix record first (an explicit
   `--gpu-build` still wins): `--check` exits 0 with *"the prefix pins its d3d set to
   GE-Proton11-16-x86_64"*, a record-less folder still prints *"ships its own DXVK"*, and the explicit
   `--gpu-build GE-…` run is unchanged.

Fixes, each measured: `regq()` wraps every registry read in `timeout -k 5 ${MABI_REG_TIMEOUT:-20}` (harness with a
never-answering Wine: cut at 3 s, rc 124); `probe` takes `flock -n` and answers `probe=busy` instead of stacking;
the web api bounds the call at 45 s and replays `web/probe-cache` for a busy or cut-short reading so the panel
keeps its numbers — the busy answer is never cached, and with nothing cached yet the reply is `{"busy":true}`,
which the page ignores instead of painting dashes; the page skips a tick while a poll is in flight. The relink
pass compares resolved paths —
warm probe 10.5 s → **3.4 s** with no relink line, while a deliberately planted GE-Proton `syswow64/kernel32.dll`
link is still repaired (`relinked 1`) and silent the next time. `bash -n` clean both scripts; two concurrent
`state` requests through the cgi both answered full state JSON, the second from the cache. Shipped as v1.0.20.

## 2026-12-12 (later) — the FPS overlay "snapped back": a control was repainted from a reading taken before it

On the Settings page, choosing *on* in the FPS overlay dropdown put it back to *graph* a second later, which
reads as "the settings do not stick". The writes were never the problem: `start_mabi.sh hud on` writes
`dxvk.hud = fps` into `mabi.env` and probe answers `hud=on`. What happened is the replay cache from the block
above - the handler calls `state()` the moment it gets its reply, that request met core's `probe=busy` guard,
and the cgi answered with the **pre-change** reading, so `renderState` set the select back to `graph`.

Fix: the cgi drops `web/probe-cache` after any action that is not a pure read (`''`, `hello`, `state`, `check`,
`runners`, `log`, `report`, `job`, `watchjob`, `dir` are the reads), so a fresh control can never be measured
against a stale picture; and a `{"busy":true}` reply now retries twice at 1.2 s in the page, so the new value is
confirmed within a second or two rather than on the next 5 s tick. Measured on the live interface: after
`hud?v=on` the cache file is gone and the very next `state` answers `hud=on`; `cap?n=120` → `cap=120`;
`gpu?hide` → the poll answers `busy` and the retry confirms; `cap?n=auto` resolves `1920x1080 @ 143.88 Hz
(host) -> capping at 144`. Restored afterwards: `hud=graph cap=144 gpumode=default`, no `WINEDLLOVERRIDES` line.
Shipped as v1.0.21.

## 2026-12-12 (later still) — every registry read had been failing since the timeout wrapper: `/usr/bin/timeout` cannot exec a shell function

`regq()` was `timeout -k 5 20 wine_env "$WINE" reg query "$@"`. `wine_env` is a bash function, and the system
`timeout` can only exec programs, so every call died at rc 127 with no output. Reproduced with a script:
`timeout: failed to run command 'wine_env': No such file or directory`, `rc=127`. Every caller here treats empty
output as "not answered", so nothing surfaced the failure:

| consumer | printed with the bug | prints now |
|---|---|---|
| `status` font table (line 2143) | `0 values under HKLM\...\Fonts` | `709 values` |
| `status` windows build (786/797) | `the registry answers 64-bit none / 32-bit none` | `64-bit 19045 / 32-bit 19045` |
| `status` cpu match (507) | blank | `Intel64 Family 6 Model 158 Stepping 10 -- fits profile aero15-2019` |
| `options show` on `mabi-e2a` | "no game options in this prefix yet" | the game's own values (`Shadow 1`, `UseGlowEffect 0`, …) |
| play's seed branch (2046) | fired on **every** start | fires only when the key is really absent |
| `opt_snapshot` (365) | `absent`, so no backup was taken | exports the key |

Two of those are behaviour, not reporting. The seed branch asks "has the game written its option key yet?" to
decide whether to write the panel's render size once; with the read always failing it rewrote `Width`/`Height` at
**every** launch — the mechanism behind box 3's §5 note that the client "picked 1024x768 once and 1920x1080 once,
with no input from the panel". And `opt_snapshot` printed `absent` instead of backing the key up, which is the same
report's complaint that a restore could not put a session back.

Fix: hand `timeout` to `wine_env` as the command, the shape `net stop NGS` (2251) already used —
`wine_env timeout -k 5 "${MABI_REG_TIMEOUT:-20}" "$WINE" reg query "$@" 2>/dev/null`. The guard is still live: with
`MABI_REG_TIMEOUT=0.05` the 709-value font query is killed and answers 0 while the small keys answer inside the
budget. Warm probe is 2.0 s with the reads doing real work.

`options show` also reads the key **once** instead of once per value (19 Wine calls → 1, 2.7 s) and marks gaps:
this prefix after the seed prints `Width 1920` / `Height 1080` with `<unset>` for the rest, `mabi-e2a` prints the
game's values, `mabi-ship` says there is nothing to read yet. Shipped as v1.0.22 — box 2 and box 3 want it, because
their v1.0.21 `status` / `--check` counts were under-reported by the same failure.

## 2026-12-12 (evening) — the FPS overlay dropdown still flipped back: the poll repaints the control, and the write was never the problem

On v1.0.22 the user picked *on* in Settings → FPS overlay and about a second later the select read *graph* again.
The v1.0.21 cache fix covered neither half of this:

- The overlay is only written when **Save** is pressed, and the 5 s state poll repaints the control
  (`if(s.hud) $('#hud').value=s.hud`). The poll that lands between picking and saving overwrites the pick — before
  any request has been sent at all. That is what is seen; it needs no server fault whatsoever.
- After a Save, a poll whose reading **started** before the write answers with pre-change numbers. From the page
  that is indistinguishable from a fresh reading, so the control jumps back once more.

Fix, both in the page plus a stamp from the cgi:

- `paintSelect(el,val)` with a `dirty` set: a control the user changed is left alone until the prefix agrees with
  it, and a refused write drops the mark so the next poll restores the truth. Bound at load for `cap`, `hud`, `gpu`.
- The cgi stamps every reading in ms — `probeAt` in the state JSON, and `probeAt=<ms>` as the first line of
  `web/probe-cache`, so a replayed reading is judged by when it was **read**, not when it was served. The page
  records `lastWriteAt` whenever it sends something outside the `READS` set (the cgi's read-only list, mirrored) and
  discards any reply stamped earlier, retrying through the same bounded path as `probe=busy`.

Measured. The cgi race, reproduced with a poll in flight and a write 200 ms later: the in-flight reply came back
`hud=graph probeAt=1797116688205` while the write was sent at `…693169` and the next state answered
`hud=on probeAt=…695158` — the older stamp is exactly what the page now rejects. Two concurrent `state` calls both
answer full JSON with one numeric `probeAt` each, no duplicated key from the cache line. In the page:
`paintSelect` holds `graph` against a poll reporting `on`; after `dirty.clear()` the same call paints `on`, so the
check is sensitive; picking a value that agrees with the state clears the mark. Through the real window — Settings
tab, FPS overlay, press Save — core answered `graph`, `full`, `graph`, `on` for four successive choices and the
select still read `on` after 12 s of polls. `bash -n` clean; the page script parses, since its own
`paintSelect`/`dirty` bindings were callable from the loaded page. Shipped as v1.0.23.

Housekeeping: three older launcher windows were still listening (127.0.0.1:41777 with a deleted extraction dir, so
an empty `hello`; :41781 and :8123 from the copies in `~/Downloads`) while I restarted builds. They are closed; one
v1.0.23 window remains on :41778. `pkill -f Mabinogi-Launcher` does not reach them, because the listener is the
`busybox httpd` child, not the AppImage parent.

## 2026-12-13 (evening) — every control in the page clicked through, v1.0.24 → v1.0.28

The built AppImage was driven for real — a browser tab on `http://127.0.0.1:41777`, clicks and selects, with
screenshots of each step in `logs/gui-audit/NN-*.png` (31 of them). Ten things the walkthrough caught, each one
re-measured on the shipped artifact afterwards.

| what the walkthrough showed | what it does now |
|---|---|
| Build / GPU / identity dropdowns were painted once at startup. A cold wineserver (or opening the page while a session starts) answers the first `state` without the prefix fields, so all three stayed empty for the rest of the session and the pills read "no builds installed" while a game was running. | `renderState` repaints them on the first reading that is worth painting. After a relaunch: 8 runners, 5 GPU sources, 7 identities, 7 sizes. |
| Pressing Install over an installed folder asked nothing. It re-links the prefix's wine builtins and re-pins the saved build's VC++ and DXVK copies — minutes of work against a prefix that can be running a game nobody looked at. | A window names the prefix and what re-running does, and offers Cancel / Install-anyway. Cancel started no job (`job:""`, pill `-`). |
| `options restore` left values behind: `reg import` only adds and overwrites, so restoring a 2-value snapshot (`Width`, `Height`) over a key that `options cheap` had filled kept `Shadow=0` and eleven more, right after the report promised "back to what it was". | The tracked names the snapshot never had are `reg delete`d, and only ones actually removed are counted: `removed 11 value(s) the snapshot never had: NoEffectOption … PetAndPartnerNameShow`. `options show` agrees afterwards. |
| Every "run this" line the interface printed was already unpasteable: under the AppImage `$0` is `/tmp/appimage_extracted_*`, which the runtime deletes when the launcher closes. That hit the `options restore` line, the identity repair lines and the low-gpu note. | `build/AppRun` exports `MABI_APPIMAGE` (also passed down `web_env`), and core's `self_cmd` prints `"<this .AppImage>" cli options restore …`. |
| The same restore also believed every value was missing, because it grepped the `reg export` snapshots as text: wine writes them UTF-16LE with a BOM. | `snap_names` sniffs the BOM and pipes through `iconv` (glibc, no new package). |
| Status pills outlived their news: `wrote Width=1366 Height=768` still hung there a minute after a frame-cap Save, and the preset pills stayed at "… applied" over the next action's state. | `idlePill`/`expirePill` fall back to the text the pill had *before* the click (each handler samples it first). Measured: "cheapest applied" → resting text after 9 s. |
| Pressing Save printed the config line twice, the two copies differing only in token order, because `cap` and `hud` each echo the whole `DXVK_CONFIG=…` line. | `mergeCfg` keeps the prose and the last config line — the state after both writes. |
| The render-size ladder put box 3's derived clamp `1328x744` directly after the panel `1920x1080`, where it read as the second-largest choice. | Panel, then 1600x900 / 1366x768 / 1280x720 / 1024x768, then the clamp last. |
| "Save a copy of what is live now" reported a name the dropdown did not hold until the page was reloaded — the list is cached in the last probe. | The cached list is dropped and the prefix re-read: the new profile was selectable at once. |
| `Stop the game` announced "stopped" when nothing was running, and an unrecorded GPU pin landed the dropdown silently on the first build with a pill claiming nothing is installed. | The stop toast carries core's own first line (`nothing running`, `stopping: 3683133 …`); an unrecorded pin gets a disabled `— not recorded —` option and a warn pill naming the build, with the "created by" line unchanged underneath. |

The stale sentence in the Wine build note ("this release pairs wine `dwproton-10.0-26` with
`GE-Proton11-16`'s DXVK") is gone: the two pills and the "created by" line already say which build does which job.

One defect was mine, and worth recording: re-arming the install window's "Try again" button, the edit dropped the
trailing `return; }` that closed the `if` — the whole page script stopped parsing, so *nothing* in the interface
would have worked. Caught before launch by extracting the `<script>` block and compiling it region by region with
`Bun.Transpiler`, which named `doInstall` as the region that failed. That parse now runs before a build ships; the
first version of my own line-scanner produced a wall of false positives and was thrown away.

Checks after the last edit, all on the shipped v1.0.28: the page script transpiles (31 KB out); `bash -n` clean on
`core/start_mabi.sh`, `core/install_mabi_debian.sh`, `build/AppRun`, `mabi-launcher.sh`; pickers 8/5/7/7 with the
GPU pill reading `GE-Proton11-16-x86_64`; Home → Run the game gives 8 live pids, hero "The game is running", the
Stop button, GPU at 146 MiB; Stop gives toast `stopping: <pids>`, hero "Ready to play", Stop hidden, session card
"nothing running"; Stop with nothing up says "nothing running"; Diagnostics → Measure with no client refuses with
`start_mabi: no game client running -- 'start_mabi.sh play', walk into the scene, then measure`; the anti-cheat
census Start → `running: pid 3578736 (this page)` with Start disabled and the CSV named, Stop → `not running` with
the buttons swapped back; the `options cheap` → `options restore` round trip left the key exactly as found
(`Width 1920 Height 1080`, the eleven effect values `<unset>`).

Housekeeping: the test identity `identities/audit2.env` is deleted, and `.mabi-lowgpu-pending` /
`.mabi-lowgpu-applied` are now gitignored — they are this box's game-option state, not source. One v1.0.28 window
is left open on :41777.

## 2026-12-13 (later) — what the launcher costs to run, measured and cut

The behaviour walkthrough said nothing about cost, so the launcher was measured next: what one status read costs,
how often the page asks for one, and what that adds up to while a game is playing.

Before, on this box (session stopped):

| measurement | value |
|---|---|
| `start_mabi.sh probe` | 2.6-3.2 s real, ~1.2 s CPU, **1680 `execve`s** |
| where they came from | **1321 `readlink`**, all inside `link_runner_dlls`: one `readlink -f` per builtin dll, per arch, on *every* command |
| | 64 `md5sum` + 66 `cut` (the d3d pin comparison) |
| `/cgi-bin/mabi-api.sh/state` | 2.0-3.9 s per call |
| page poll | fixed `setInterval(state,5000)` -- 12 reads a minute forever, ~24 % of one core, including while the window sat minimised behind the game |

Two changes:

1. **`link_runner_dlls` now walks the directory once.** `find "$dir" -maxdepth 1 -type l -printf '%f\t%l\n'` gives
   each link's stored target in one process; a link already pointing under `$src`, `$src_r` or `$RUNNER` is settled
   with no fork at all. Only a link that fails that test pays the old `readlink -f` + builtin-marker check, and a
   correct prefix has none. `~/Games/runners` is itself a symlink (→ `ship-runners`), which is why the unresolved
   `$RUNNER` prefix is accepted alongside the resolved one -- that is the bug the 2026-12-12 comment describes.
2. **The page's poll reschedules itself and idles.** `pollTick` → `state().finally(schedulePoll(pollDelay()))`
   instead of a fixed interval, so a slow probe can never stack; `pollDelay()` is 5 s focused, 60 s while
   `document.hidden` or unfocused (`focus`/`blur` listeners), and the log/diagnostics tab timers stop while idle.
   Becoming visible-and-focused again reads immediately.

After (same box):

| measurement | value |
|---|---|
| `probe`, prefix idle | 0.20-1.03 s real, **0.13 s CPU**, 376 `execve`s |
| `probe`, with a session running | 1.00-1.07 s real, ~1.08 s CPU |
| `state` endpoint | 0.35-1.2 s |
| page poll | 5 reads in 30 s focused; **1 read in 90 s** blurred (counted by wrapping `api()` in the loaded page) |

So an unfocused launcher went from ~14 s of CPU a minute beside the game to ~1 s, and a focused one from ~24 % of a
core to ~18 %. The functional test for the rewritten pass was done on the live prefix: `iphlpapi.dll` in
`syswow64` was pointed at GE-Proton11-16's copy, and the next probe answered `relinked 1 builtin dlls in …/
syswow64 to …/wine-12.0rc1-h4` with the link back where it belongs; the probe after that said nothing. Probe stdout
is unchanged (30 key=value lines).

Left alone, on purpose: `install_mabi_debian.sh --check` is 16.2 s (7.3 s CPU, 593 execs, 7 wine spawns) but it is
a one-off behind its own job window and never blocks the page; the pin comparison still forks 64 `md5sum` + 66
`cut`, about 0.1 s of the now-0.2 s idle probe.

Shipped as v1.0.29: page script transpiles (31.9 KB, and every top-level region compiles on its own), `bash -n` clean
on core and the installer, and the running v1.0.29 window reported `pollDelay()` = 60000 with `pageFocused` = 0 after
a synthetic blur, 5000 again on focus.

---

## 2026-12-13 (night) — the improvement list: ten ideas in, the rest answered

The user asked what else the launcher should do for everyone. Eighteen ideas were listed and triaged together; each
row says what the code does now, so nobody has to re-derive it from a chat log.

| # | idea | answer | where |
|---|---|---|---|
| 1 | the runner dropdown should not offer unhardened builds | in — it lists this project's hardened builds; other extracts in `~/Games/runners` stay reachable by name under a details row, and a path outside that folder can be typed | `ui/index.html` `hardened()` / `applyRunner()` |
| 2 | the GPU dlls should come from our own runner, not a second download | in — the wine build *is* the GPU build when it ships `files/lib/wine/dxvk`; a named build is still honoured, and `GE-Proton11-16-x86_64` is now only the fallback for a build that ships none | `core/start_mabi.sh` `GPU_BUILD` resolution, `--gpu-build` |
| 3 | `play` should check the environment is hardened before launching | in — the run button asks core for `hardening`; an open item opens a dialog that ends in **Play anyway** | `ui/index.html` `api('harden')`, `doRun(1)` |
| 5 | stop offering the DirectX / VC++ steps when they are already there | in — every winetricks verb is gated on what the prefix and the resolved runner already answer; a verb that would place nothing is skipped | `core/install_mabi_debian.sh` stage 4 |
| 6 | cache the fetched core fonts instead of refetching | in — the cabs live in `<game dir>/cache/fonts`, a repair reuses them, `--fonts` refetches on purpose | `core/install_mabi_debian.sh` |
| 8 | a Diagnose button for the blank login page | in — core's read-only report in one output pane | `start_mabi.sh diagnose`, CGI `diagnose` |
| 9 | a kick / session report | in — one finished session rebuilt as *anti-cheat kick* vs *GPU device-lost* vs *clean exit*, or *cannot tell* naming what is missing | `start_mabi.sh kick [SECONDS]` |
| 10 | a GPU-fault card | in — a `kernel Xid n · DEVICE_LOST n` pill on the card, with a note naming the `options lowgpu` command when a fault marker exists | `renderState()` `#faultPill` |
| 11 | everything in one file to send us | in — `diagnose` + `kick` + state + logs + versions in one `logs/mabi-report-*.tar.gz`, registry hives and client files excluded | `start_mabi.sh bundle` |
| 12 | the FPS overlay belongs to the game, not to the patcher window | in — below | `write_dxvk_conf` |
| 16 | check for a newer launcher and a newer runner | in — below | `start_mabi.sh update` |
| 17 | installing dependencies on non-Debian hosts | shipped as v1.0.19 already: the installer judges a box by what it answers, not by `/etc/os-release` (`NON_DEBIAN.md`) |  |
| 18 | the loopback port should not collide | in — below | `mabi-launcher.sh` `act_serve` |
| 13 | two instances on one box, invisible to each other | declined for now — multiclienting is against Nexon's terms. The isolation half already exists (`MABI_GAMEDIR` per folder, a per-folder identity profile, per-prefix process scoping), so it is a policy question, not a missing feature |  |
| 14 | fear that Nexon starts blocking values that look too real | declined — nothing to test against, and what the prefix answers are real hardware values, not invented ones. A block of true values would break real Windows clients too |  |
| 15 | a start-over button | deferred — installing into a second `--dir` does it today, and a button whose job is to delete 18 GB needs its own confirmation design |  |

#4 and #7 did not survive the triage.

### the overlay on the game only

`write_dxvk_conf` had written one identical `dxvk.conf` into four folders: the client's two and the launcher's two. The
launcher window therefore also got the FPS overlay, and the Electron patcher repaints its window continuously, so the
numbers flickered — the report from 2026-12-12 was exactly that: start the game, the counter goes haywire; close the
patcher window and the counter is normal again. The config line is now split on its way to disk: everything except
`dxvk.hud` goes to the launcher's folders, the whole line to the client's.

Measured after the change, in a real launcher session: `logs/session.log` for `nexon_client.exe` prints
`Found config file: dxvk.conf` and an `Effective configuration:` of `dxvk.maxFrameRate = 130` and
`dxgi.maxFrameLatency = 2` with **no** `dxvk.hud` line, while `pfx/drive_c/Nexon/Library/mabinogi/dxvk.conf` and its
`appdata/` copy still carry `dxvk.hud = fps` for the game client. The `DXVK_CONFIG` environment line still names the
hud token, and it is not what decides: the hardened runner hides that namespace from the application, which is why the
file route exists at all (the comment above `write_dxvk_conf` records the reason).

### "am I on the current build?"

`start_mabi.sh update [--force]` is the only place in the toolchain that talks to GitHub: one releases request per day,
cached in `$GAMEDIR/logs/update-check`, 12 s cap, and a box with no outbound web answers `could not reach GitHub`
instead of hanging — proved by running the same command through `https_proxy=http://127.0.0.1:1`. The first scrape
returned nothing for an honest reason: GitHub pretty prints its JSON (`"tag_name": "v1.0.23"`, with a space), so the
pattern now allows it. Answered here:

```
launcher  : not recorded -- this is a checkout, not an AppImage
          : newest published release is v1.0.23 -- https://github.com/ETomberg391/Mabi-on-Linux/releases/latest
runner    : wine-12.0rc1-h4
          : runner-wine-12.0rc1-h4 is the published runner and this prefix is on it
```

The page paints the same four lines from its fourth diagnostics button. `probe` deliberately does *not* carry it: the
page polls `state` every few seconds and no poll should ever cost a network request.

### the loopback port stopped colliding

Three httpds from earlier runs were still listening on 41777-41780, one of them serving an extraction folder that had
already been deleted, so the next launcher silently took 41778 and nothing on screen said which window belonged to
which prefix. `act_serve` starts from a random port in 20000-31999 now (+1…+3 as before); `MABI_PORT` still pins one
for a terminal. Cold start answered `interface on http://127.0.0.1:23055/`.

### two documentation defaults had drifted

`README.md` and `core/README.md` still described the pairing this box used before the runner asset folded GE's DXVK set
in: `--gpu-build` was documented as defaulting to `GE-Proton11-16-x86_64`, and the wine build as `wine-12.0rc1-h3`. Both
now state what the code resolves — `wine-12.0rc1-h4`, with the GPU dlls from inside the same archive — and the fallback
row says what it is for. The measurement tables that name h1, h3 and GE-Proton were left as they are: those are records
of a run, not statements about the default.

Shipped as **v1.0.30** — every check below ran after the last edit, and the last two ran against the built AppImage
rather than the checkout:

- `bash -n` clean on `core/start_mabi.sh`, `core/install_mabi_debian.sh`, `mabi-launcher.sh`, `ui/cgi-bin/mabi-api.sh`.
- `update` answered all four comparison branches off the day-old cache in 1.3 s: no version → *newest published release
  is v1.0.23*; `v1.0.15` → *newer published release*; `v1.0.23` → *is the newest published release*; `v1.0.30` → *this
  build sits in front of the newest published release*. That last branch is the reason `ver_cmp` exists: the first
  version of the code compared strings and told a build that is **ahead** of the release to go download an older
  AppImage.
- The same command run through `https_proxy=http://127.0.0.1:1` printed *could not reach GitHub* and wrote no cache
  file, so an offline box gets an answer rather than a hang or a stale "you are current".
- The packaged page was driven in a real tab (`http://127.0.0.1:30149/`, `APPIMAGE_EXTRACT_AND_RUN=1`): **Check for
  updates** → the four lines painted in the Diagnostics pane, toast *update check finished*.
  `build/appimage.sh v1.0.30` → `dist/Mabinogi-Launcher-x86_64.AppImage` 3.1 MB.
- The **v1.0.30 release is cut**: tag `v1.0.30` pushed, and the release carries four assets whose sizes match `dist/`
  exactly — `Mabinogi-Launcher-x86_64.AppImage` 3,242,488 B + its `.sha512sum`, and the `.tar.gz` 2,462,593 B + its
  sidecar. `update --force` then answered *newest published release is v1.0.30*: the new command checking the release it
  was written for.
- The published runner is now proven byte-for-byte, with no 134 MB download needed: `dist/wine-12.0rc1-h4.tar.xz`
  verifies against its own sidecar and the sidecar published under the `runner-wine-12.0rc1-h4` tag carries the same
  `sha512 ce75888f…5df769db` (134,073,476 B). The archive boxes 2 and 3 installed is this tree.
- `~/Documents/Mabi_hold` refreshed: the clone is at `ea205d4`, `launcher/` holds the v1.0.30 AppImage + `.tar.gz` +
  sidecar (copy verified against the sidecar), and `artifacts/wine-12.0rc1-h4.tar.xz` + sidecar was added (verified).
- #12 proved on the live prefix: `play`, then `logs/session.log` for `nexon_client.exe` — `Found config file:
  dxvk.conf`, effective configuration without the hud token — then `stop`.
- `serve` cold-started on 23055 from the checkout and 30149 from the AppImage; the stale httpds that had been squatting
  41777-41780 are gone.

Left alone, cosmetic: the census card still prints the 2026-12-12 `watch` command line under a `not running` pill. The
pill is what the panel decides on, and the line is a record of what was last started.
