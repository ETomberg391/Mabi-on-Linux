# notes_to_devs — GM107M box: two different render faults, one game-side fix

Date 2026-12-11. Box: `ecnro-dev`, Ubuntu 26.04 (resolute), kernel `7.0.0-48-generic`, Wayland/GNOME.
Ran from the published **AppImage v1.0.15** (`~/Downloads/Mabinogi-Launcher-x86_64.AppImage`, sha-checked
install path); no repository checkout on this machine, so `core/start_mabi.sh` line numbers below are read
out of the AppImage payload (`--appimage-extract`).

## TL;DR

- Symptom the player reported: launcher, login, download, DirectX/VC++ all fine; `client.exe` comes up,
  and it **freezes at "start game"** — looks like 3D assets never render.
- Two *distinct* faults, one per GPU stack, and neither is "the prefix cannot see the GPU":
  1. **nouveau + Mesa NVK**: DXVK enumerated and *used* the GPU, then died creating one of its own
     pipelines — `Failed to create built-in graphics pipeline: -13` (`VK_ERROR_INCOMPATIBLE_DRIVER`).
  2. **NVIDIA 580.196.07**: DXVK ran ~50 s, then the kernel reported an Xid 13 shader exception for
     `client.exe` and DXVK went `VK_ERROR_DEVICE_LOST` → the same frozen window.
- What actually got in game: **`core/start_mabi.sh options cheap`** — game-side registry values only,
  nothing in the renderer, the prefix or the identity. In world ≥ 6 min afterwards with **zero new Xid
  and zero `DEVICE_LOST`**.
- The `status` line that reads *"CPU-rendered - the Vulkan ICD for your GPU is missing; the game will not
  run"* was **wrong on this box** and is what pointed the player at "the prefix can't see the GPU".
  Defect 1 below; it is worth fixing before anyone else reads it.

### Everything actionable, in one list

| # | defect | where |
|---|---|---|
| 1 | `status`'s "dxvk device" verdict takes the last **enumerated** adapter, so a healthy GPU box reads `CPU-rendered - the Vulkan ICD for your GPU is missing; the game will not run`. Highest impact of the set: it sends players down a dead end. | `:2255` |
| 2 | The `gpu pin :` line is static text naming variables the gate may not have applied — and which, per your own comment, the h-builds never pass to Wine anyway. | `:2306`, gate `:1437`, comment `:1430-1436` |
| 3 | `dGPU :` prints blank when `nvidia-smi` is missing, which reads as a broken setup on a nouveau box. | `:2252` |
| 4 | Nothing captures kernel `Xid` or `VK_ERROR_DEVICE_LOST`, so a GPU fault is indistinguishable from a Nexon kick in `status`, `watch` and `ngs_snapshot`. | feature |
| 5 | `session.log` is truncated on every `play`, so the log that explains a freeze is gone by the time the next attempt fails. | `:183`, `:1732` |
| 6 | The shipped identity default contradicts this box's CPU (`aero15-2019` BIOS vs Haswell `Family 6 Model 60`); no Haswell-era profile ships. | `core/identities/` |
| 7 | The guest environment block carries five `\??\unix\home\…` paths plus `WINEUSERNAME`, and `host paths : 0` does not count them. | env patch |
| 8 | `identity verify` needs a probe binary no published asset ships and no mingw here to build, so the SMBIOS half of the identity story is unverifiable on a fresh AppImage box. | `identity verify` |
| — | Documentation correction: the comment saying `VK_LOADER_LAYERS_DISABLE` "has never been live" is wrong — the live client maps **zero** Mesa implicit layers, because the loader reads the inherited Unix environment rather than the guest block. Fix the comment, not the code. | `:1433-1435` |

## The box

| item | value |
|---|---|
| GPU | `GM107M [GeForce GTX 860M] [10de:1392]`, 2048 MiB, PCIe, VBIOS `82.07.32.40.78` |
| kernel driver | `nouveau` at first → `nvidia 580.196.07` after `sudo apt install nvidia-driver-580` |
| Vulkan (before) | Mesa `26.2.4` NVK, `apiVersion 1.3.354`, `DRIVER_ID_MESA_NVK` |
| Vulkan (after) | `DRIVER_ID_NVIDIA_PROPRIETARY`, `580.196.7`, `apiVersion 1.4.312` |
| iGPU | **none present** — `lspci` lists only the NVIDIA chip, so the panel sits on the discrete GPU itself and PRIME offload is meaningless here. The pin gate at `:1437` is off under nouveau and engages by itself once the NVIDIA driver is installed, which is what happened on this box mid-session (see the hardening audit) |
| CPU | `i7-4785T` — Haswell, `Intel64 Family 6 Model 60 Stepping 3`, max 3.20 GHz |
| ntsync | `/dev/ntsync` **absent** → Wine falls back to esync/fsync |
| Secure Boot | disabled (no MOK ceremony needed for the driver) |
| driver choice | `ubuntu-drivers list` recommends `nvidia-driver-580` + `linux-modules-nvidia-580-generic-hwe-26.04` (`7.0.0-48.48`), i.e. it matches the running kernel exactly |

Runner and pins throughout: `wine-12.0rc1-h4` with its own folded-in `dxvk (v3.2-11-ga541938e3)`,
`d3d9,d3d11,d3d10core,dxgi,d3d8,d3dx9_43=n`, `GPUBUILD=…/wine-12.0rc1-h4` (no `GE-Proton11-16` on this box).

## Stage 1 — nouveau / NVK

```
session.log:453  info:  Found device: NVIDIA GeForce GTX 860M (NVK 26.2.4)
session.log:455  info:    Skipping: Software driver
session.log:458  info:  Creating device:
session.log:459  info:  NVIDIA GeForce GTX 860M:
session.log:460  info:    Driver   : NVK 26.2.4
session.log:456  info:  D3D9: VK_FORMAT_D16_UNORM_S8_UINT -> VK_FORMAT_D24_UNORM_S8_UINT
session.log:765  info:  Binding model: Descriptor buffer
... 6x D3D9DeviceEx::ResetSwapChain at 1853x1011 ...
session.log:931  err:   Exception on CS thread!
session.log:932  err:   Failed to create built-in graphics pipeline: -13
```

`-13` = `VK_ERROR_INCOMPATIBLE_DRIVER` out of `vkCreateGraphicsPipelines`. Upstream DXVK sites:

- `src/dxvk/dxvk_device.cpp:500` — the throw, inside `DxvkDevice::createBuiltInGraphicsPipeline`
- `src/dxvk/dxvk_cs.cpp:275` — the catch that prints `Exception on CS thread!`; after this the CS thread
  is gone, so every later D3D9 call blocks. **That is the freeze: the client hangs, it never crashes.**
- callers: `dxvk_meta_blit.cpp:444`, `dxvk_meta_copy.cpp:942/978`, `dxvk_meta_resolve.cpp:410`,
  `dxvk_swapchain_blitter.cpp:766/824`, `hud/dxvk_hud_item.cpp:546/1186/1191`,
  `hud/dxvk_hud_renderer.cpp:495`

The HUD text pipeline (last two files) had already succeeded for `nexon_client.exe` in the same prefix on
the same NVK (D3D11 `FL 11_1`, `dxvk.hud = fps`, window painted), which narrows the failure to the
**D3D9 blit / copy / MSAA-resolve / swapchain-blitter** built-ins — the paths a D3D9 client takes when it
starts real rendering. No kernel fault was reported against `client.exe` in that boot; the
`nouveau … gr: TRAP` lines there belong to `ptyxis` and `Xwayland`, i.e. Mesa-on-nouveau's own bug, not
this game and not the hardware.

DXVK's own `Driver support` wiki lists **NVK as supported from Mesa 25.1**, so Mesa 26.2.4 failing here is
an NVK defect for this chip (first-gen Maxwell, SM 5.0) rather than a DXVK expectation. Worth a Mesa report
with the block above.

## Stage 2 — NVIDIA 580.196.07

```
kernel 09:21:47  NVRM: loading NVIDIA UNIX x86_64 Kernel Module  580.196.07
session.log:441  info:  Found device: NVIDIA GeForce GTX 860M (NVIDIA 580.196.7)
session.log:743  info:  Binding model: Legacy            # no descriptor buffer on the blob
session.log:754  info:  Cache: 0 shaders (0 kB)          # client's own cache file is 0 bytes
client.exe pid 31550 started 09:24:02
kernel 09:24:52  NVRM: Xid (PCI:0000:01:00): 13, Graphics Exception: Shader Program Header 9 Error
kernel 09:24:52  NVRM: Xid (PCI:0000:01:00): 13, Graphics Exception: ESR 0x405840=0x82000200
kernel 09:24:52  NVRM: Xid (PCI:0000:01:00): 13, pid=31550, name=client.exe,
                 Graphics Exception: channel 0x0000004a, Class 0000b097, Offset 000034a8, Data 80000000
session.log:956+ err:   DxvkSubmissionQueue: Command submission failed: VK_ERROR_DEVICE_LOST   (x19)
```

Read: the GPU rejected an **uploaded shader program** (`b097` = the Kepler/Maxwell 3D class) 50 s into the
run, the driver killed the context, DXVK saw `DEVICE_LOST` on the submission queue, and the client froze in
exactly the same place as stage 1 by a completely different route.

Evidence that the card is not dying, and that the blob's shader path is fine:

- `vkcube --c 200 --suppress_popups` on the blob: completed, Xid count unchanged.
- Exactly 3 Xid lines in that boot, all tagged `pid=31550 name=client.exe`.
- Launcher Electron + its DXVK/D3D11 GPU process render all session, zero Xid, `Cache: 64 shaders (75 kB)`.
- `nvidia-smi -q -d PERFORMANCE`: P8/idle at the time, 0 µs SW power capping, 0 µs HW thermal slowdown, 45 °C.
- No stale cache vector: `AppData/Local/dxvk/f4f89bd7bbc0d2.dxvk.bin` (the client's) is 0 bytes and the log
  says `Cache: 0 shaders`, so nothing from the NVK run was reused. Only `~/.cache/nvidia/GLCache` exists (GL, not Vulkan).

`winedump -j import appdata/Client.exe` confirms the route: `d3dx9_43.dll`, no D3D11/D3D10 import. So the
D3D9 + D3DX path is the whole story for this client, matching the README.

## The fix as found — game-side options

Order used (`stop` first, because the client rewrites the whole key set when it exits):

```
core/start_mabi.sh stop
core/start_mabi.sh options cheap        # prints the exact revert line
core/start_mabi.sh play
```

Values that moved in `HKCU\Software\Nexon\Mabinogi`:

```
NoEffectOption 0 -> 1     UseGlowEffect      1 -> 0     Shadow            2 -> 0
UseWholeEffect 1 -> 0     UseFootStepEffect  1 -> 0     ReflectionDetail  2 -> 0
OthersErgEffect, OthersItemEnhanceEffect          1 -> 0
MonsterNameShow, OthersGuildNameShow, PetAndPartnerNameShow  1 -> 0
```

Result: in world, HUD reporting frames, GPU active. Health taken 6 min 20 s into that session:

| check | result |
|---|---|
| kernel `Xid` count, whole boot | 3 — all from the *pre-fix* run, none new |
| `^err:` lines in the live `session.log` | 2 — `readMonitorEdidFromKey` and `DXGI: Failed to parse display metadata`, both benign and present in every session here |
| `nvidia-smi` | 34 % util, 789 MiB of 2048, SM 653 MHz, 54 °C |
| `start_mabi.sh load 10` | 94.1 % of one core, 91.3 % of windows saturated — the single-thread logic ceiling from your own notes, i.e. this box is CPU-bound at 2.2 GHz, not GPU-bound |

So the faulting program is inside that option set (shadows / reflections / glow / other-player effects),
**which one is not yet known**. Single-variable ladder for the next box that hits this, one `Run` per step,
cheapest signal first: `Shadow`, then `ReflectionDetail`, then `UseGlowEffect`, then `UseWholeEffect` /
`NoEffectOption`, then the `Others*Effect` pair, then `UseFootStepEffect`. Keep the three `*NameShow`
values constant while bisecting — per your own measurement the per-visible-entity main-thread work is what
buys fps in a crowd, so they move the baseline for a different reason.

Read path used, root-free:

```
core/start_mabi.sh wine reg query 'HKCU\Software\Nexon\Mabinogi'
```

## Tooling defects found in v1.0.15

1. **`status` invents the "no GPU" verdict.** `core/start_mabi.sh:2255`:
   ```bash
   dev=$(sed -n 's/^info:[[:space:]]*Found device: //p' "$LOG" 2>/dev/null | tail -1)
   ```
   `tail -1` is the last *enumerated* adapter, not the one DXVK chose. DXVK prints every adapter and then
   `Skipping: Software driver`, so on any box where Mesa's `lvp_icd` is present the line becomes
   `dxvk device : llvmpipe … CPU-rendered - the Vulkan ICD for your GPU is missing; the game will not run`
   while the session log two lines up says `Creating device: / NVIDIA GeForce GTX 860M: / Driver: NVK`.
   It is what sent this player down the "the prefix cannot see the GPU" path. Fix: filter software adapters
   out of the pick (`| grep -viE 'llvmpipe|lavapipe|swiftshader|softpipe|virtio|gfxstream'`) or take the
   adapter named under `Creating device:` — the same list `install_mabi_debian.sh:595` already uses.
2. **`gpu pin` line is static text.** `:2306` always prints
   `VK_LOADER_DRIVERS_SELECT='*nvidia*' DXVK_FILTER_DEVICE_NAME=NVIDIA …` even on a box where the gate at
   `:1437` is off (no `/dev/nvidiactl`, no `libGLX_nvidia` — this box), and even though the comment at
   `:1430-1436` records that those two names never reach Wine in the h-builds. Print the resolved array, or
   print "not applied here".
3. **`dGPU :` blank without `nvidia-smi`** (`:2252`) reads as a broken setup on a nouveau box. Same class of
   misleading line; say "nvidia-smi absent" instead.
4. **Missing signal: nothing captures `Xid` or `VK_ERROR_DEVICE_LOST`.** `status`, `watch` and
   `ngs_snapshot` census processes and BlackCipher file sizes, so a GPU fault looks identical to a Nexon
   kick or an unexplained freeze. Root-free and cheap on this box:
   ```bash
   journalctl -k -b 0 --no-pager | grep -c Xid
   ```
   A non-zero count whose `pid=/name=` names `client.exe` is a decisive local finding: it says the GPU
   dropped the client's context, not Nexon. Suggest adding it next to `dGPU :` and into `ngs_snapshot`.
5. **`session.log` is truncated on every `play`** (`:183` sets the path, `:1732` uses `>"$LOG"`). The
   failing stage-1 run was therefore lost as soon as the next attempt started; only the stage-2 evidence
   survives. Per-run names (`session-$(date …).log`) or a keep-last-3 would have preserved the one log that
   mattered. `:1743` already appends for the retry, so the truncation is a choice, not an accident — worth
   a `logs/` rotation.
6. **Identity default vs this CPU.** `status` reports
   `identity : profile aero15-2019 … cpu match : MISMATCH Intel64 Family 6 Model 60 Stepping 3` — a 2019
   GIGABYTE AERO 15 X9 BIOS answering next to a Haswell part, which is exactly the contradiction your own
   `identity` docs call a tell. None of the seven shipped profiles is Haswell-era. Suggest either a
   Haswell-era Dell/Alienware profile or a CPU-family-aware default, since the shipped default is what a
   from-nothing install gets on a 2014-era laptop.

## What changed today, in anti-cheat terms

Nothing on the renderer/dll/identity surface: same runner, same `dxvk v3.2-11` pins md5-matched, same
`dll_overrides`, same identity profile, same GPU dlls, `BlackCipher64.aes` + `BlackXchg` mapping as before.
The only delta is `HKCU\Software\Nexon\Mabinogi` values — the same keys the game's own graphics menu writes.
So the kick-timer baseline for this box is directly comparable to your existing runs, and the two
box-specific deltas that are *not* from today remain the identity/CPU contradiction and the missing
`/dev/ntsync`.

Do not mix the `MABI_DLLOVERRIDES='d3d9=b'` route into a kick-timing baseline: it maps `wined3d.dll` +
`opengl32.dll` into the client, which is the module surface `MABI_DLLOVERRIDES` exists to A/B and the
reason `d3dx9_43` is kept native. Diagnostic only.

## Fallbacks if the cheap option set is not acceptable

1. **No Vulkan for the client**: `MABI_DLLOVERRIDES='d3d9=b' core/start_mabi.sh play` → builtin `d3d9` →
   `wined3d` → `opengl32` → NVIDIA GL. Verified available here: `syswow64/wined3d.dll` and
   `syswow64/opengl32.dll` are already builtin links into the runner, and `dll_overrides()` appends
   `MABI_DLLOVERRIDES` *after* the `;d3d9,…=n` clause, so the later entry wins.
2. **Different DXVK**: `core/start_mabi.sh gpupin <build>` to a runner carrying DXVK 2.7.1, to separate
   "DXVK 3.2 built-in/meta shaders" from "this driver on this chip".
3. **Upstream**: DXVK report with the Xid 13 block + `Client.exe` D3D9 + `v3.2-11-ga541938e3-GE` +
   `580.196.07` + GM107; Mesa report with the stage-1 `-13` block. Both are first-gen-Maxwell-specific:
   the same AppImage and prefix go in game on Pascal (GTX 1080) and Turing (RTX 2070 MaxQ).
4. VRAM: 2 GiB card, `789 MiB` used with launcher + one client at 1853x1011 with 4 swapchain images. If a
   busier zone starts stalling, that is the ceiling to test against, not the shader fault;
   `d3d9.maxAvailableMemory` / `dxgi.maxDeviceMemory` are the DXVK knobs, and the game's own texture/streaming
   options are the cheaper ones.

## Repro / evidence commands (all root-free)

```
vulkaninfo --summary
journalctl -k -b 0 --no-pager | grep -i xid
grep -nE '^(err|warn):' ~/Games/mabinogi/logs/session.log
core/start_mabi.sh status
core/start_mabi.sh load 10
core/start_mabi.sh wine reg query 'HKCU\Software\Nexon\Mabinogi'
~/Games/runners/wine-12.0rc1-h4/files/bin/winedump -j import \
  ~/Games/mabinogi/pfx/drive_c/Nexon/Library/mabinogi/appdata/Client.exe

# hardening audit against the live game client
C=$(pgrep -f '[Cc]lient\.exe code:' | head -1)
grep -c 'VkLayer'                /proc/$C/maps   # Mesa implicit Vulkan layers: want 0
grep -cE 'wined3d|opengl32\.dll' /proc/$C/maps   # GL stack inside the client: want 0
tr '\0' '\n' < /proc/$C/environ | wc -l          # host-side env block (124 vars here)
core/start_mabi.sh wine cmd /c set | grep -cE '^[A-Za-z_]+='          # guest block: 38 here
core/start_mabi.sh wine cmd /c set | grep -E 'unix|ecne-master'       # defect 7
core/start_mabi.sh wine cmd /c 'if exist z:\home\ecne-master (echo visible) else (echo hidden)'
lsblk -d -o NAME,MODEL,SERIAL,TRAN               # compare with the `disk` line in status
core/start_mabi.sh identity verify               # defect 8: wants smbscan64.exe
```

## Unattended long-run observation — result: 5 h 04 m unbroken, no kick, no GPU fault

The player left the session running ~5 h to see whether NGS ends it, so the instruments are recorded here.
Baseline at T+14 min of in-world play (`client.exe` pid 457927, started 09:41:37), player screenshot shows
the world, HUD, other players and effect-free ground rendering drawn correctly on the cheap option set:

| item | baseline |
|---|---|
| kernel `Xid` count, whole boot | 3 — all from the 09:24 pre-fix attempt |
| `nvidia-smi` | 31 % util, **1064 MiB / 2048**, SM 640 MHz, 52 °C |
| `^err:` in `session.log` | 2 — the EDID / display-metadata pair only |
| BlackCipher log mtimes | `BlackCipher64.log` 40 704 B, `BlackCall64.log` 49 192 B |

Armed alongside it (host side, nothing inside Wine):

```
core/start_mabi.sh watch 15 20000      # -> logs/ngs-watch-20261211-095750.csv (+ -sockets.txt at 2 s)
journalctl -k -f | grep -E 'Xid|Graphics Exception'
tail -F logs/session.log | grep -E '^err:|DEVICE_LOST'
```

Read it out afterwards with:

```
journalctl -k -b 0 --no-pager | grep -c Xid                      # still 3 => the GPU never faulted again
awk -F, 'NR>1{print $1,$6,$8,$11,$16}' logs/ngs-watch-20261211-095750.csv | tail   # epoch, game, bc_bytes, bc_mods, g_peers
awk -F, 'NR>1 && $6==0 {print NR": "$0; exit}' logs/ngs-watch-20261211-095750.csv  # first row where `game` falls to 0 = the kick
# header: 1 epoch, 3 game_s, 4 procs, 6 game, 8 bc_bytes, 11 bc_mods, 16 g_peers, 21 gpu_mhz, 22 gpu_util
```

### The numbers

`client.exe` pid 457927 was still up and in state `R` when the player came back — 5h04m of the same
process, never restarted. Census: 836 rows, **`game=1` in every one**.

| measure | over the 5 h |
|---|---|
| kernel `Xid` count | **3 — unchanged**: zero GPU exceptions in 5 h of continuous rendering |
| `^err:` in `session.log` | still the 2 benign EDID lines; no `VK_ERROR_DEVICE_LOST`, no `Exception on CS thread!` |
| game socket `52.41.162.90:11023` | present in **836 / 836** rows |
| chat `54.214.176.167:8002`, reporting `35.165.11.5:8913` | 836/836 and 836/836 |
| TCP teardown | **0** `CLOSE_WAIT` / `FIN_WAIT` / `LAST_ACK` across 184 528 socket samples at 2 s |
| VRAM | 1043 MiB of 2048, flat after the first 14 min; `swap_mb` 0 in every row |
| GPU | SM 549–1058 MHz, util avg 36.9 % (max 59 %), 48 °C |
| leaks | `g_threads` constant 59, `g_tcp` avg 4.0, `g_sockets` max 10, `g_surfaces` 6, `d3d_reset` constant 41 |
| memory pressure | `majflt` 15 505 → 15 578 over 5 h — ~70 faults, i.e. the client was idle |

Longest session recorded on this project (previous max 95m30s on wine 10), and NGS did not touch it: the
game, chat and reporting sockets never even entered a teardown state.

Read it honestly: the `majflt` figure says this was an **idle** session, so 5h04m is a lower bound for a
played one, not a substitute for the 5m56s–95m30s played spread. What it does settle is that today's change
made nothing worse on the anti-cheat or socket side, and that this 2 GiB card holds the cheap option set
with about 1 GiB to spare — the VRAM climb I was watching stopped at ~1.04 GiB.

### Still open

- **Which option value carries the fault.** Cheapest ladder, one `Run` each: restore the full set once and
  confirm the `Xid 13` comes back (that alone proves the option set is the variable), then bisect —
  `Shadow`, `ReflectionDetail`, `UseGlowEffect`, `UseWholeEffect`/`NoEffectOption`, the two
  `Others*Effect`, `UseFootStepEffect`. Keep `MonsterNameShow`/`OthersGuildNameShow`/
  `PetAndPartnerNameShow` fixed while bisecting: they move fps for a different reason (per-entity
  main-thread work), so they pollute both the render and the fps signal.
- **Identity and ntsync** stay untested deltas on this box: `aero15-2019` answering next to a Haswell CPU,
  and no `/dev/ntsync`. A 5 h idle session does not exercise either.

## Hardening audit, re-run after the driver change

Because the fix was a driver install, the pin gate at `:1437` (`/dev/nvidiactl` or `libGLX_nvidia`) flipped
from off to on on this box, so the hardened runner's environment hand-off had to be re-checked rather than
assumed. Read-only audit against the live 5 h session (client pid 457927):

| surface | state |
|---|---|
| runner / pins | `wine-12.0rc1-h4`, `dxvk a541938e3 (v3.2-11)`, `d3d9 6615040 / 7483392 B` md5-matching the runner, `d3dx9_43` the client's own copy, `ucrtbase` md5-matching, `dll trees: links=1333 regular=307` |
| unix-root drive | hidden — `cmd /c if exist z:\home\ecne-master` answers hidden (`hide_unixroot` did its job) |
| guest environment block | **38 variables, none of them Unix**: no `HOME`, `DISPLAY`, `WAYLAND_DISPLAY`, `XDG_*`, `PATH` is Windows-only, no `MABI_*`, no `DXVK_*` — the env patch is doing its work even though `/proc/<pid>/environ` on the host side carries the full 124-variable desktop environment |
| Mesa implicit Vulkan layers | **0** `VkLayer` mappings in the live client. So `VK_LOADER_LAYERS_DISABLE='~implicit~'` at `:1446` *is* live — the comment at `:1433-1435` ("never been live") conflates the guest-visible block with the loader's own environment, which is inherited and is what `libvulkan.so.1` actually reads |
| GL stack in the client | `wined3d` / `opengl32` mappings: **0**. Renderer is `winevulkan` + `libvulkan.so.1` + the NVIDIA ICD (`libnvidia-glvkspirv`, `-gpucomp`) only |
| GPU fingerprint | active in the live session: `DXGI: Hiding actual GPU, reporting vendor 0x1002 device 0x73df` |
| registry host paths | 0 values naming this host's filesystem; font table 0 of 752 |
| disk identity | drawn, not host: `status` answers serial `EYC9AJN2AHJG72NQ`, host `lsblk` says `TPBF2209290060500777`. Model string is shared with the host (`TEAM T2531TB`) |

### Two hardening gaps this audit found (new defects 7 and 8)

7. **The environment block leaks host paths that `host paths : 0` never looks at.** `status` counts registry
   keys only, but `wine cmd /c set` answers five values that name the host filesystem outright:
   ```
   WINECONFIGDIR=\??\unix\home\ecne-master\Games\mabinogi\pfx
   WINEDATADIR  =\??\unix\home\ecne-master\Games\runners\wine-12.0rc1-h4\files\share\wine
   WINEDLLDIR0  =\??\unix\home\ecne-master\Games\runners\wine-12.0rc1-h4\files\lib\wine
   WINEHOMEDIR  =\??\unix\home\ecne-master
   WINELOADER   =\??\unix\home\ecne-master\Games\runners\wine-12.0rc1-h4\files\lib\wine\x86_64-unix\wine
   ```
   plus `WINEUSERNAME=ecne-master`. Removing `dosdevices/z:` stops `Z:` resolving, but these five are
   usable paths to the same tree. Either strip them in the env patch the way `WINEPREFIX` is stripped, or
   count them in `status` so the "0 host paths" line stops overstating the coverage.
8. **`identity verify` cannot run from the published AppImage on a fresh box**: it wants
   `logs/smbscan64.exe` and no mingw to build it (`probe : no …/smbscan64.exe and no mingw to build it --
   sudo apt-get install -y gcc-mingw-w64-x86-64, or set MABI_PROBE=…`). The SMBIOS half of the identity
   story — the part v1.0.14's notes are most proud of — is therefore unverifiable on exactly the machines
   the AppImage is aimed at. Ship the probe binary in the release assets (one 64-bit and one 32-bit PE, both
   already written in `build/probe/`) and have `identity verify` fetch it the way the installer fetches the
   runner tarball.

Minor, for consistency: `clean_volatile_env` is doing real work (no `DXVK_*`/`VK_*`/`PROTON_*` names in the
guest block after a session that exported `DXVK_CONFIG`), and `USERNAME` / `C:\users\ecne-master` stay the
host's Unix name on every prefix this project has — same as the boxes that play for hours, so it is an
accepted baseline rather than a regression, but it is the one host-derived string the identity machinery
never redraws.

## Maintainer response, 2026-12-11 — every numbered item, with what shipped and what was refused

Read on the main box (i7-9750H / RTX 2070 MaxQ, `wine-12.0rc1-h4`). Everything below was run here, not reasoned
about; the command and its output are quoted where the claim is checkable.

| # | item | result |
|---|---|---|
| 1 | `status` invented the CPU-rendered verdict | **fixed.** new `dxvk_device()` reads the adapter under `Creating device:` + its `Driver:` line, falling back to the last *hardware* `Found device:`. Here: `dxvk device : NVIDIA GeForce RTX 2070 with Max-Q Design (NVIDIA 595.104.2)` |
| 2 | static `gpu pin` text | **fixed.** one gate (`gpu_pin_gate`) shared by `wine_env` and `status`; status prints the resolved list or `not applied here (no /dev/nvidiactl, no libGLX_nvidia)` |
| 3 | blank `dGPU :` | **fixed.** names the missing tool and points at `vulkaninfo --summary` |
| 4 | no Xid / `DEVICE_LOST` capture | **fixed in all three places.** `status` → `gpu faults : kernel Xid N this boot, DEVICE_LOST/CS-thread M in session.log`; `ngs_snapshot` → a named `GPU fault or Nexon kick` block including the pids the kernel blamed; `watch` → columns `xid` (26) and `dev_lost` (27) fed by a `journalctl -k -f` sidecar `*-xid.txt`. Header verified at 27 fields, sidecar created on an empty run |
| 5 | `session.log` truncated per `play` | **fixed.** `rotate_log` keeps `session.log`, `.1`, `.2`, `.3` (the retry append still appends within one attempt) |
| 6 | default profile contradicted the CPU | **fixed.** new `core/identities/dell-precision-m4800.env` (Dell Inc. / Precision M4800 / BIOS A17, same "plausible BIOS" caveat as every profile here), and a fresh prefix now draws the shipped profile whose `MATCH_CPU` fits the CPU it reports. Matrix run by hand: `Family 6 Model 60` and `i7-4700HQ` → `dell-precision-m4800`; `Model 158`/`i7-9750H` → `aero15-2019` (verified boxes unchanged); Ryzen 5 5600 → `asrock-b550m-zen3`; `Model 142` → fallback. Existing prefixes keep their drawn `PROFILE`, and `identity use` still overrules |
| 7 | env block carries host paths | **fix as proposed refused; reporting added instead.** Gating that set off was already tried and measured: `dlls/ntdll/loader.c` reads `WINESYSTEMDLLPATH` back out of the same block, and a brand-new prefix dies at `wine: could not load kernel32.dll, status c0000135` (recorded in `build/wine-12.0rc1-env.patch`). Your observation that `WINESYSTEMDLLPATH` is the one that falls away when `z:` is unmounted is consistent with that. What shipped is a `guest env :` line naming the seven carriers beside the registry count, verified here: `WINECONFIGDIR WINEDATADIR WINEDLLDIR0 WINEHOMEDIR WINELOADER WINEPREFIX WINEUSERNAME`. A value-rewrite (point them at a non-username path) is still open and needs a rebuild to be worth testing |
| 8 | `identity verify` needs a probe no asset ships | **fixed, shipped binary rather than a download.** `core/probe/smbscan64.exe` (PE32+) and `core/probe/smbscan32.exe` (PE32) are built with mingw, committed, and reach the AppImage through the existing `cp -a core`. `identity verify` prefers the payload copy over any local one, takes **one probe per arch** (the i386 one is what the 32-bit client reads; WOW6432Node is a separate hive view), and still builds from `build/probe/smbscan.c` in a checkout. Here: `6 of 6 claimed SMBIOS strings … via x86_64` and `… via i386 (what the 32-bit client sees)`, no host DMI value in either |
| — | the comment about `VK_LOADER_LAYERS_DISABLE` / `VK_LOADER_DRIVERS_SELECT` | **your correction accepted, comment rewritten.** They never appear in the guest block, and that is not the same as inert: `libvulkan.so.1` is a host library reading the inherited Unix environment. Your 0-`VkLayer` measurement is the proof, so the earlier "never been live" claim in the comment was wrong and is gone |

Two things this report settles for the wider project, independent of that box:

- **The blank-login problem and the frozen-game problem are different failures.** That box painted the login page
  from a from-nothing install on the first attempt (the 2026-12-10 font-table fix carried), then froze at Start game
  on a GPU fault. `status` now distinguishes them instead of pointing at the prefix.
- **A GPU fault and a Nexon kick are identical in the process table**, and only the kernel log and DXVK's own lines
  separate them. That is why the census and the snapshot changed, not just `status`.

Open questions this report leaves, in the order worth spending a session on:

1. **Which option value carries the fault.** Your ladder is right (`Shadow` first, then `ReflectionDetail`,
   `UseGlowEffect`, `UseWholeEffect`/`NoEffectOption`, the `Others*Effect` pair, `UseFootStepEffect`, the three
   `*NameShow` keys held constant). Confirm the fault returns once with the full set before bisecting.
2. **DXVK's built-ins or this driver?** `gpupin` to a DXVK 2.7.1 build separates them; the NVK failure is in
   DXVK's *own* meta/blit pipelines while the blob's is in the game's shaders, and those may or may not be the same
   root. Both are worth an upstream report with the blocks you already captured — DXVK lists NVK as supported from
   Mesa 25.1, and your Mesa is 26.2.4.
3. **`/dev/ntsync` missing on that box.** Not exercised by an idle 5 h session; if it is only the kernel module
   missing, that is one `modprobe` away and worth comparing against the boxes that have it.
4. **Whether the cheapest-option set is needed at all on Maxwell, or whether `Shadow` alone is enough** — that is
   the difference between "documented workaround for old cards" and "one registry value".

Session-length record, for context your write-up did not have: your 5h04m is the longest **measured** session on
this project (836 census rows, zero socket teardowns). The main box has a user-reported **~13 h** on the second box
(v1.0.15, from-nothing prefix, h4 runner) with no watcher running, and a measured **4h49m28s**. Your instrumented
5 h is the better evidence of the two; a played session with the watcher on either box is what moves the
anti-cheat question, not more idle time.
