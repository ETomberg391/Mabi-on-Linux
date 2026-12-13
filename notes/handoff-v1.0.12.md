# Mabinogi on Linux — v1.0.11 → v1.0.12 handoff

Written 2026-12-10 23:55 on the Pop!_OS box (`~/Games/mabinogi`, the prefix that plays).
This is the shareable document for the second machine's run. Everything under *measured* was run on
one of the two boxes; the two machine-B numbers are quoted from the report that came off that box
and are labelled as such. For the long history: `STATUS.md` §9.13 onward for NGS,
`notes/launch-blank-window-2026-12-06.md` for the blank login page.

## 0. What a user does today

1. Download `Mabinogi-Launcher-x86_64.AppImage` (v1.0.12, 2.1 MB) with its `.sha512sum`, **or** the same
   content as `Mabinogi-Launcher-x86_64.tar.gz` (1.3 MB, extract, `./AppRun`) — the tarball is the path for
   Ubuntu 22.04+ where the AppImage runtime cannot mount without FUSE.
2. Run it. Check (FAIL lines) → Install, or from a terminal `./core/install_mabi_debian.sh`.
3. Log in through the launcher window; `start_mabi.sh play` waits for the launcher window to appear.

Nothing Nexon is shipped: the AppImage is 491K of scripts and web UI; the runner tarball is wine
builds plus DXVK and no game data; the golden prefixes are three registry hives with the font table,
DriveMask and the Wine Identity block — no `drive_c`, no client, no anti-cheat file.

## 1. Measured 2026-12-10: the client's map gate is the registry DllOverrides table

**Symptom (machine B, quoted from the report).** After a working login, the client died with
`An Error has occured while loading imports. Wrong DLL present.` — its own protector, before any
Wine crash. A later attempt on the same box reported `client.exe mapped memory 202324480 bytes,
ImageBase: 0x140000000` (client build `240824`, ~193 MB image), i.e. it mapped and then stalled.

**Two prefixes on that box.**

| | prefix A | what changed |
|---|---|---|
| how it was built | AppImage + runner tarball + `install_mabi_debian.sh`, **no** winetricks verbs | same prefix |
| files | 133 of the client's 160 imported DLLs | identical |
| `HKCU\Software\Wine\DllOverrides` | 8 entries | ~42 entries |
| result | `client.exe mapped memory 40366080 bytes` and stuck | **maps 202324480, no client error** |

The files did not move between the two rows, so the gate is the override table, not the files. The
names that machine B added and that this box's playing prefix carries (42 entries):

```
api-ms-win-crt-{alloc,concurrency,convert,environ,heap,locale,math,stdio,string,
                time,utility}=native,builtin
at*40-140, mfc*, msvcp140*, msvcr80-120(_app), vcomp140, concrt140, vccorlib140,
ucrtbase, vcruntime140(_1), atl100/110/120/140, msvcp140_codecvt_ids          =native,builtin
d3d8/9/10core/11/12(_core), d3dx9_25-43, d3dcompiler_42-47, dxgi, xaudio2*    =native,builtin
winemenubuilder.exe                                                        =disabled
atiadlxx, nvcuda                                                         =disabled
```

**Verified on this box, in order:**

- The playing prefix's table: 42 entries, **0** `api-ms-win-crt-*` **files** in `system32`/`syswow64`
  → the 7 api-set pins there are inert.
- Adding that whole set by environment (`WINEDLLOVERRIDES`, one line) to a **fresh**
  `~/Games/mabi-e3` prefix: the client maps **202324480 bytes**, same as machine B.
- Narrowing to the 12 VC/CRT names alone (`ucrtbase,msvcp140…vcruntime140_1,atl100,atl110,vcomp140`,
  pinned `native,builtin`): still **202324480**, and the api-set names are provably not what carried it.
- The full 42-entry table does **not** bring the original DLL-import error back, so "the client errors"
  and "the client maps but never starts" are different states, not one bug.

**Shipped in v1.0.12** (`core/start_mabi.sh`, `dll_overrides()`):

```
winemenubuilder.exe=d ; d3d9,d3d11,d3d10core,dxgi,d3d8,d3dx9_43=n ;
ucrtbase,msvcp140,msvcp140_1,msvcp140_2,msvcp140_codecvt_ids,vcruntime140,vcruntime140_1,
vccorlib140,concrt140,msvcr80,msvcr90,msvcr100,msvcr110,msvcr120,msvcr120_app,
atl100,atl110,vcomp140 =n,b ; atiadlxx= ; nvcuda=
```

every name gated on the file actually existing in `system32` or `syswow64`, with `MABI_DLLOVERRIDES`
still layered last so an experiment can override it. Env rather than the hive, so a prefix installed
by an older release heals on its next launch. `core/start_mabi.sh status` now prints the **merged**
string (it used to print only `MABI_DLLOVERRIDES`, which made "is my pin live?" unanswerable), plus a
font-table line with units: `font table : 709 values under HKLM\Software\Microsoft\Windows
NT\CurrentVersion\Fonts, 0 of them naming this host's font files`.

**Still open from this thread:** the two `disabled` names (`atiadlxx`, `nvcuda`) have not been
isolated — they are shipped because the prefixes that play have them; machine B's notes suspect they
are vendor GPU probes. A second account on machine B has not been run.

## 2. Four defects machine B's run reported, all fixed

| reported | what it really was | fix |
|---|---|---|
| install "succeeded" while printing `FAIL core/registry/*.reg present but none imported` and a second FAIL about host paths | `PROBLEMS` was only honoured under `--check`; `install` never set an exit code, and `ui/cgi-bin/mabi-api.sh` turns the exit code into "installed" | `bad()` now sets `ANY_BAD`; install mode exits 1 with a pointer to `--check`. `reg import` failures now print wine's own message instead of swallowing it, on both call sites |
| `--check` silent about `libc6:i386`, `libx11-6:i386` and i386 multiarch | those checks were failure-only; the three FAILs in the old report were `libwebkit2gtk-4.1-0`, `libgl1:i386`, `libvulkan1:i386` | `--check` prints `ok` rows for the i386 architecture and the two core i386 packages |
| 39 GiB free, no warning | the 40 GiB free-space check sat inside the interactive-only branch, and the launcher window's Install path has no terminal | the check moved outside that branch: it reports the actual free space and points at `--dir`, and still asks in a terminal |
| release assets: one asset had no checksum | the tarball got a `.sha512sum`, the AppImage did not | `build/appimage.sh` writes `Mabinogi-Launcher-x86_64.AppImage.sha512sum` too |

Two things machine B's report called a workaround are already shipped and do not need user action:
`play` re-runs `core/registry/*.reg` imports whenever the font table still holds host paths, and
`install` scrubs host paths on every run. `core/scrub_host_paths.sh` stays as the manual repair for a
prefix that an install never touched.

## 3. What the blank login page is, as of today

- A fresh prefix built by wine's own `wineboot` draws **0.00 %** of the client area and never titles
  its window. With `core/registry/*.reg` imported (the font-table subtree is what carries it):
  **16.84 %** here, **16.70 %** on machine B, both with the launcher's own payload. Measured by
  `tools/paint_check.py` — it counts non-white client-area pixels, so it answers blank/painted with no
  window manager, no Xvfb and no screenshot.
- Machine B's own correction, recorded in its `dev_notes.md`: "the fix is corefonts and font files,
  not registry form". The two are the same requirement seen twice: the Microsoft-named faces
  (Arial, Times New Roman, Times, Courier New, Georgia, Wingdings, Marlett, …) must be resolvable, and
  they are resolvable either as **C:\windows\Fonts entries plus the face files on C:** (what
  `core/fetch_corefonts.sh` places) or as registry entries naming the real host files
  (`??\unix\…`). A prefix with *neither* is what stays blank. `install` enforces both; `--check`
  reports `drive_c/windows/Fonts populated (542 entries, every Microsoft-named face present)` and
  `font table registered against C:\windows\Fonts (0 host-path entries)`.
- What has *not* been needed since: the CEF-era flags (`--force-renderer-accessibility`,
  `--disable-gpu-sandbox`, `--disable-gpu`), the `disable-gpu` marker file, `LT_` shims, a specific
  window manager, and any font other than the face files above. They stay out of the scripts.

## 4. NGS status, unchanged by this work

- Longest measured clean session: **4 h 49 min 28 s** (2026-12-07 16:40 → 21:29, `dwv-ge-proton11-16`).
  Five samples, no pattern: 22 m 44 s, ~30 m, 1 h 55 m, 2 h 36 m, 4 h 49 m 28 s.
- Wine 12 is not what keeps the kick away: `wine-12.0rc1-hardened` was kicked in 6 m 5 s with full
  SMBIOS spoofing, and 36 m 54 s / 35 m 57 s with the spoofing off.
- Identity stays static per prefix (`core/identity-pool.md`), no re-draw between runs.
- The two axes that have never been varied: a second account, and the mouse's two hardware macro
  buttons. Either would explain the spread better than any further Wine work.

## 5. What to run next, in order

1. On machine B: with v1.0.12's `start_mabi.sh`, does the client get past the map and reach a window?
   The env pin is applied automatically; `status` prints the merged override string to confirm.
2. If it maps and still never shows a window: that is a *different* failure from the map gate. The
   next thing to capture is the launch-time process list and `start_mabi.sh redist` / `watch`, which
   say whether the launcher's redist step (it spawns `cmd.exe /C regedit`) is running or wedged.
3. The two `disabled` names (`atiadlxx`, `nvcuda`) as their own arm: does dropping them from the
   default set reintroduce anything?
4. A second account, and the mouse without its macros, on whichever prefix plays.

## 6. What a from-scratch user still needs, and what is not proven

Proven on two NVIDIA boxes only (RTX 2070 Max-Q hybrid + GTX 1080 desktop, both Ubuntu/Pop!_OS 24.04, X11):

| step | status |
|---|---|
| download runner (pinned release) + AppImage/tarball, sha512-verified | automatic in the installer, 134 MB → 663 MB |
| `--check` green, prefix from nothing, no skeleton | yes, both boxes |
| login page paints | 16.70 % / 16.84 % by `tools/paint_check.py` |
| client passes its protector and maps 202324480 | yes, since the DllOverrides pins (this release) |
| world window, 144 fps cap, DXVK on the real GPU | yes |
| needs `sudo` for host packages (i386 multiarch, NVIDIA 32-bit multilib) | machine B already had both, so the interactive-password branch is untested end-to-end |
| AppImage mount | needs FUSE2; Ubuntu 22.04+/Debian get the `.tar.gz` + `./AppRun` path instead |
| AMD / Intel-only GPU | never played here; the release now withholds the NVIDIA pins there instead of exporting them |
| Wayland | untested, both boxes were X11 |
| anti-cheat session length | not fixed by anything here: 6 min … 4 h 49 m 28 s, no pattern |

One thing that reads as configured but is not, found 2026-12-11: the hardened h-series runners import nothing
from the Unix environment (`build/wine-12.0rc1-env.patch`, `WINE_HIDE_ENV` on by default) and keep only a short
list. Inside an h3/h4 prefix, `wine cmd /c set` shows `DXVK_FILTER_DEVICE_NAME` and the `__NV_*`/`__GLX_*` names
but **no `VK_LOADER_DRIVERS_SELECT` and no `VK_LOADER_LAYERS_DISABLE`** — so the `*nvidia*` ICD filter has never
been live, and neither has the implicit-layer disable. That is why Mesa's `VkLayer_MESA_device_select` still maps
into `Client.exe` in the process census: a Linux library in the address space the anti-cheat walks, and an
iGPU-selection hazard on hybrid boxes. Closing it means adding those two names to the patch's keep list and
shipping a new runner build (h5); the scripts set them today and they simply arrive nowhere.
