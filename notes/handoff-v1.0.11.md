# Mabi-on-Linux — fresh-box handoff, v1.0.11 (`fa902a0`)

Tested 2026-12-10 on a machine this project had never touched (previous install wiped: `~/Games/mabinogi`,
`~/Games/runners`, `~/.config/mabinogi-launcher`, `~/.cache/{wine,winetricks}`). Published assets only —
`v1.0.11` tarball + `.sha512sum`, runner from the pinned `runner-wine-12.0rc1-h4` tag. No skeleton anywhere on
the box. Ubuntu 24.04.2 LTS, X11/GNOME, single GTX 1080 (driver 580.196.07), i386 multiarch and the NVIDIA
32-bit multilib already present, `/dev/ntsync` present, passwordless sudo absent, FUSE3 only.

**Result: the fresh box enters the world.** `Wrong DLL present` was registry state, not files.

| measured | value |
|---|---|
| install, no terminal, no display | `cli install` exit 0 in **102.6 s**; runner 134 MB sha512-verified → 663 MB; `wine build ships its own DXVK (v3.2-11-ga541938e3)`, no second download |
| login page | `1024x720 … bright-in-content=70112 (**16.70 %**) -> PAINTED` |
| client | `C:\Nexon\Library\mabinogi` 16 G |
| **world window** | `"Mabinogi"` from `client.exe` **1912x1058** (dev box geometry), frame **91.92 %** bright → PAINTED |
| engine load in world | **80.7 % of one core, 0 of 36 sample windows saturated** |
| GPU | 2338 MiB live, `dxvk device : NVIDIA GeForce GTX 1080 (NVIDIA 580.196.7)`, DXVK md5-matching both bitnesses, no `wined3d`, `d3dx9_43 : 2401112 bytes, the client's own Windows copy, pinned native` |

## 1. The thing that gates entry: `DllOverrides`, and a fresh install writes none

Without any override beyond what the runner and Nexon's own redist step set, `Client.exe` maps and WinLicense
answers `An Error has occured while loading imports. Wrong DLL present.` (379x121, 98.30 % painted). This prefix's
complete table was **8 entries** — the DirectX set, written by Nexon's own redist step during first run.

This got it in, env-only, no prefix mutation (`/tmp/mabi-fresh/ov-string.txt`):

```
MABI_DLLOVERRIDES='atiadlxx=;nvcuda=;ucrtbase=native,builtin;msvcp140=native,builtin;msvcp140_1=native,builtin;msvcp140_2=native,builtin;msvcp140_codecvt_ids=native,builtin;vcruntime140=native,builtin;vcruntime140_1=native,builtin;vccorlib140=native,builtin;concrt140=native,builtin;msvcr80=native,builtin;msvcr90=native,builtin;msvcr100=native,builtin;msvcr110=native,builtin;msvcr120=native,builtin;msvcr120_app=native,builtin;atl100=native,builtin;atl110=native,builtin;vcomp140=native,builtin;msvcp100=native,builtin;msvcp110=native,builtin;msvcp120=native,builtin'
```

`status` proved the surface rather than assuming it (`dll overrides+` prints the whole merged set), and the
client's own `/proc/<pid>/environ` carried **42 `native,builtin` entries** plus the two disables — the same 42
`STATUS.md` now records for `mabi-h4e2e` (*from nothing, published h4, `--vc-verbs`*). Every pinned name except
`atl120`/`atl140` is a **file the runner already copies** into both arch trees (`RUNTIME_DLLS`, every play). So the
gap is purely registry: `--vc-verbs` works on GE-Proton11-16 because it leaves those pins behind, and a vanilla
runner is refused the verbs (`install_mabi_debian.sh:748-749`) and gets nothing.

Where to fix it — `install_mabi_debian.sh` writes **zero** `HKCU\Software\Wine\DllOverrides` values, and nothing in
`core/` does. Two shapes, pick one:

* install-time: write the table into the prefix (`user.reg` → `[Software\\Wine\\DllOverrides]`) for the
  `RUNTIME_DLLS` names that exist on disk, plus `atiadlxx=` and `nvcuda=`;
* launch-time: add them to the set `start_mabi.sh` already merges into `WINEDLLOVERRIDES`. Self-healing for
  prefixes installed by older releases, and `watch` already counts the mappings so a run proves it.

**Not yet isolated, and it matters.** Two runs find the smallest honest set: (a) `atiadlxx=;nvcuda=` alone;
(b) the 21 pins alone. If (a) suffices the story is that the ADL/CUDA fingerprint probes must be **absent**, not
native — a one-line default instead of twenty-one, and it changes what you tell users with other GPUs.

## 2. NGS is a consequence, not a cause — the docs have the arrow backwards

`ngs status` here: "not installed (no ProgramData/Nexon/NGS/NGService.exe)", so the runner's own `ngs install`
verb — which runs `ProgramData\Nexon\NGS\NGService.exe -install` — **cannot fire**, the broker it invokes does not
exist yet. The instant the client ran successfully, Nexon registered its own service:

```
ProgramData/Nexon/NGS/NGService.exe   4,299,144 bytes   2026-12-10 16:21
NGS image : C:\ProgramData\Nexon\NGS\NGService.exe -service
```

byte-for-byte the broker size `STATUS.md` attributes to msclassic's prefix. So: run-first. `core/README.md`'s
"NGS registers when the game installs" is right only if "installs" means "starts". Also worth documenting
`appdata/ngmsetupus.exe` (PE32, 3,489,792 B) — Nexon's own setup, sitting in the client tree, which is the
circle-breaker if a client ever needs NGS without a successful run.

## 3. Claims in the docs that did not reproduce, with evidence

* **The June-2010 DirectX pack is not, on its own, what clears WinLicense.** `directx` placed all eight dlls
  (100,275,120 B package sha256-verified, 154 cabinets, both arch trees, pinned `native,builtin`, sizes matching
  the dev box, e.g. `d3dcsx_43` 1,907,552 x64 / 1,868,128 x86) and the wall stayed up until the pins went in.
* **The client's import graph is not the problem.** Recursive walk of the client's closure: **12 modules,
  0 problems** — no missing import, no 32-bit file in a 64-bit load.
* **`api-ms-win-crt-*` is a red herring, and unfixable here anyway.** `Client.exe` imports exactly 12 of them;
  Wine's api-set resolution serves them. `vc_redist.x64.exe` (25,635,768 B) and `vc_redist.x86.exe`
  (13,953,392 B) from `aka.ms/vs/17/release` were unpacked and contain **none** — Windows 10+ redists don't ship
  them. No prefix on this box (including Steam `compatdata` and the GE test prefixes) has a single api-set file;
  the only copies here are 14 **32-bit** ones in the launcher's own `bin/`. So the playing prefix's 7 api-set pins
  are either inert or came from an unrecorded source: `ls <dev-prefix>/drive_c/windows/system32/api-ms-win-crt-*`
  settles which, and it is the one install input this box could not reproduce.
* **The `dev_notes.md` loader-trace recipe captures nothing for the client.** `HKCU\Software\Wine\Debug` →
  `Client.exe` = `-all,err+loaddll,err+module` sets fine and is verified in the hive, but `session.log` got **0**
  `LoAddDll` lines (only four DXVK banners, all `Game: nexon_client.exe`). Cause in the process table:
  `nexon_runtime.exe 740 stdio` owns that stdio for ZeroMQ IPC. The per-app key is necessary, not sufficient.
  And the recipe's own warning holds — the debug channel must stay off for the game; it was never used here.
* **Font counts are not comparable across boxes.** This prefix: **502 files** in `drive_c/windows/Fonts`,
  **843 values** under `HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts`. The new note says "582 font
  entries" for the second box, which is neither. Publish the unit.

## 4. Defects

**Fixed by `fa902a0`, verified on this box.** The skeleton gate is gone; on the same prefix that v1.0.10 called
broken:

```
$ ./core/install_mabi_debian.sh --check --runner wine-12.0rc1-h4 --client .../Nexon/Library/mabinogi
  nothing is missing: /home/dundellsdxl/Games/mabinogi/pfx is ready to play
  exit=0        # v1.0.10, same prefix: exit 1, "1 problem(s) found"
```

**Still open:**

1. `PROBLEMS` is read only under `--check` (`:1381` area), so an **install** that prints two `FAIL`s exits 0 — the
   install window shows a success verdict next to two failures.
2. `--check` prints **no row** for i386 multiarch / `libc6:i386` / `libx11-6:i386` when they are fine
   (`:539-553`, failure-only), so a green report says nothing about the one non-optional dependency.
3. The 40 GiB free-space warning (`:259-267`) sits inside the interactive *where should Mabinogi live* branch, so
   the no-terminal path — exactly what the window's *Install / repair* button runs — skips it. This box was at
   **39 GiB**, warned nothing, and is at 22 GiB now.
4. No `Mabinogi-Launcher-x86_64.AppImage.sha512sum`, so an AppImage-only user cannot verify the download.
5. `status` prints `one-off : MABI_GAMEDIR=… (from the environment, nothing saved)` on **every** call under the
   tarball/AppImage path, because `AppRun` exports `MABI_GAMEDIR` itself. The warning meant for A/B accidents
   fires for the normal path.

**Nexon's DirectX redist step is dead under Wine, and a fresh install walks into it.** `DXError.log`, six identical
entries: `dxwsetup.cpp:76 CDXWSetup::CDXWSetup — Failed API: RegisterInstallEngineCallback() (0x80004001) Not
implemented` → `dxupdate.cpp:435 DownloadDXUpdate()` → `psheets.cpp:304/680` → the "internal system error" box.
That API is exported by **neither** `setupapi.dll` **nor** `inseng.dll` in h4 (`objdump -p` export tables, both arch
trees) and is absent from upstream `dlls/inseng/inseng.spec`; the stub's error path then faults
(`calll *0x2c(%ecx)`). Not the hardened prefix — no `Z:`/identity/scrub value appears in the chain. Nexon ships no
offline DirectX (only full offline `vcredist_x86/x64`). Suggestions: run `directx` during install or offer it, and
print that `DXError.log` line from `redist` — no user finds that file themselves.

**Confirmed for `dev_notes.md` §268** (listed there as untested): killing only the `dxwsetup.exe` child lets
`nexon_agent.exe install` finish and exit on its own, no re-spawn; `probe` then reads `redist=none`,
`state=ready`. The crash dialog's **Close** is a genuine escape hatch — say so in the docs.

## 5. Harness note, so the next tester doesn't lose two runs

`cli run` refuses to double-start a live session (`use '… start_mabi.sh stop' first`) — correct behaviour, easy to
miss. Both wasted attempts looked like "the pins didn't work"; they were an unattended launcher. PLAY needs a human
at the window, and a watcher that greps for the game window fires every sample while it exists — narrow its notify
pattern.

## 6. Pending on this box

Session left running ~1 h for the survival number: `start_mabi.sh watch 30 3300` (`/proc` census only, no debug
channel). **`wine-12.0rc1-h4` + `DllOverrides` parity, from nothing, no skeleton: uptime = ______** (bar: wine 11
5m56s–24m58s, wine 10 27m–95m, `wine-12.0-rc1` unpatched 21m16s). The two culprit-isolation runs in §1 follow it.

Nothing was written into the prefix: the pin set is env-only. Unsetting `MABI_DLLOVERRIDES` restores the 8-entry
behaviour exactly.

---

## 7. Resolved on the dev box, 2026-12-10 23:58 — shipped as **v1.0.12**

Your §1 answer: **the pins alone are the gate; the two `disabled` names are not.** On a fresh prefix here,
`WINEDLLOVERRIDES` with only the VC/CRT names (`ucrtbase,msvcp140…,vcruntime140_1,atl100,atl110,vcomp140`
pinned `native,builtin`, no `atiadlxx=`/`nvcuda=`) gives `client.exe mapped memory 202324480` — your
"enters the world" number — where the same prefix with no pins maps 40366080 and stops. World entry itself was
not re-verified on that arm, only the map size and the absence of the WinLicense error.

Shipped in `core/start_mabi.sh` `dll_overrides()`, launch-time (your second shape) so prefixes from older
releases heal on their next run: the d3d set `=n`, then

```
ucrtbase,msvcp140,msvcp140_1,msvcp140_2,msvcp140_codecvt_ids,vcruntime140,vcruntime140_1,vccorlib140,
concrt140,msvcr80,msvcr90,msvcr100,msvcr110,msvcr120,msvcr120_app,atl100,atl110,vcomp140,
msvcp100,msvcp110,msvcp120 =native,builtin
```

plus `atiadlxx=;nvcuda=` kept (the prefixes that play carry them; isolated only as *not necessary*), each name
gated on the file existing in `system32` or `syswow64`, `MABI_DLLOVERRIDES` still last. Your three
`msvcp100/110/120` are included — they are files this box already ships in both arch trees.

Your five open defects: **1** fixed (`bad()` sets a flag; install mode exits 1 and points at `--check`),
**2** fixed (`ok` rows for the i386 architecture and `libc6:i386`/`libx11-6:i386`), **3** fixed (the 40 GiB check
left the interactive branch; the no-terminal path now prints the free space and points at `--dir`), **4** fixed
(`build/appimage.sh` writes `Mabinogi-Launcher-x86_64.AppImage.sha512sum`), **5** fixed (`AppRun` exports
`MABI_FROM_LAUNCHER=1`, and the one-off line no longer fires under the launcher).

Two of your §3/§4 items also went in: `reg import` failures now print wine's own message instead of being
discarded (both call sites), and `core/start_mabi.sh redist` prints the last `Failed API:` line from
`drive_c/windows/logs/DXError.log` — here that is `UnregisterInstallEngineCallback()`, your
`RegisterInstallEngineCallback()` sibling, so the dead-step finding reproduces on this box too. Your
`dev_notes.md` §268 confirmation and the `ngmsetupus.exe` note are recorded in `STATUS.md` §9.17 and
`HANDOFF-v1.0.12.md` §2.

Still open on both boxes: your §6 uptime number (`wine-12.0rc1-h4` + pins, from nothing, no skeleton), and a
second account / macro-free mouse for the kick spread.
