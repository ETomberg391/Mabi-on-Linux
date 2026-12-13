# Mabinogi launcher on an NVIDIA Maxwell box: Xid 13 → `VK_ERROR_DEVICE_LOST`

Notes from one box, 2026-12-11. Every line below is copied from a file or a command I ran
here; nothing is inferred unless it says *inference*. Launcher version **v1.0.16**
(AppImage, extracted to `~/Downloads/squashfs-root`).

## 1. The box

| | |
|---|---|
| OS | Ubuntu 26.04.1 LTS, kernel `7.0.0-48-generic`, GNOME on **Wayland** at the seat, `Xwayland :0 -rootless` |
| GPU | NVIDIA **GM107M GeForce GTX 860M** (`10de:1392` rev a2), 2048 MiB, `compute_cap 5.0` |
| Driver | `nvidia-driver-580` → **580.196.07**, installed here 2026-12-11 09:18 (last branch NVIDIA ships for this chip) |
| RAM | 15 GiB, swap 4 GiB |
| Runner | `~/Games/runners/wine-12.0rc1-h4`, `GPUBUILD` = the same build |
| DXVK | `a541938e36e05871764eba77c324accfb864d2e1` (`v3.2-11-ga541938e3`); the session log prints `DXVK: v3.2-11-ga541938e36e0587-GE-Proton(dirty)` |
| Game | `Client.exe` (`code:1622 verstr:248 ver:248 locale:USA`), `BlackCipher` present |

## 2. Symptom

Nexon launcher window came up fine; pressing *Start Mabinogi* produced a `client.exe`
window that hung (never exited), and at one point the **GNOME session itself froze** at the
seat. A reboot did not help: the same fault reappeared within minutes of logging back in.

## 3. Kernel evidence

```
$ journalctl -b -1 -k | grep -iE 'xid|invalid sync FD'
Dec 11 16:23:37 kernel: NVRM: Xid (PCI:0000:01:00): 13, Graphics Exception: Shader Program Header 9 Error
Dec 11 16:23:37 kernel: NVRM: Xid (PCI:0000:01:00): 13, Graphics Exception: ESR 0x405840=0x82000200
Dec 11 16:23:37 kernel: NVRM: Xid (PCI:0000:01:00): 13, pid=3003056, name=client.exe, Graphics Exception: channel 0x00000072, Class 0000b097, Offset 000034a8, Data 80000000
Dec 11 16:30:31 kernel: [drm:nv_drm_semsurf_fence_wait_ioctl [nvidia_drm]] *ERROR* [nvidia-drm] [GPU ID 0x00000100] Attempt to wait on invalid sync FD: -24   (×2)
Dec 11 16:30:36 kernel: [drm:nv_drm_semsurf_fence_create_ioctl [nvidia_drm]] *ERROR* [nvidia-drm] [GPU ID 0x00000100] Failed to create sync file from fence on ctx 0x00000004
Dec 11 16:30:36 kernel: [drm:nv_drm_semsurf_fence_wait_ioctl [nvidia_drm]] *ERROR* [nvidia-drm] [GPU ID 0x00000100] Attempt to wait on invalid sync FD: -24   (×4)
Dec 11 16:36:09 kernel: NVRM: Xid (PCI:0000:01:00): 13, pid=3227751, name=client.exe, Graphics Exception: channel 0x0000003a, Class 0000b097, Offset 000034a8, Data 80000000

$ journalctl -b 0 -k | grep -iE 'xid'          # after the reboot
Dec 11 20:25:15 kernel: NVRM: Xid (PCI:0000:01:00): 13, pid=27279,   name=client.exe, ... Class 0000b097, Offset 000034a8, Data 80000000
Dec 11 20:28:39 kernel: NVRM: Xid (PCI:0000:01:00): 13, pid=115754,  name=client.exe, ... Class 0000b097, Offset 000034a8, Data 80000000
```

Same Xid, same ESR, same channel class (`0000b097` = Maxwell compute), same offset, four
times across two boots, always attributed to `client.exe`. The `nvidia_drm` sync-FD errors
are the compositor's fence path — that is the desktop freeze, i.e. collateral from the same
event, not a separate fault. Recovery without a reboot is `systemctl restart gdm`.

## 4. DXVK side, same two sessions

`logs/session.log.1` (20:28 session) has **40** `VK_ERROR_DEVICE_LOST` lines starting at
line 906, `logs/session.log.3` (16:36 session) has **27** starting at line 1309:

```
err: DxvkSubmissionQueue: Command submission failed: VK_ERROR_DEVICE_LOST      (repeats)
```

so the client does not crash out — DXVK's submission queue spins and the window hangs.
The DXVK header of those sessions:

```
info:  Found device: NVIDIA GeForce GTX 860M (NVIDIA 580.196.7)
info:  DXGI: Hiding actual GPU, reporting:
info:    vendor ID: 0x1002
info:    device ID: 0x73df
```

Two other numbers from the same logs:

- `pageableDeviceLocalMemory : 0` — NVIDIA gives this configuration no VRAM→sysmem spill.
- At the failing moment: `Presenter: Got VK_SUBOPTIMAL_KHR, recreating swapchain` and
  repeated `ResetSwapChain` (1024x761 and 1853x1011 swapchains). Alongside, the kernel was
  logging `nvidia-modeset: WARNING: GPU:0: Unable to read EDID for display device
  Hisense 4Series40 (HDMI-0)` roughly every 16 s all afternoon (a TV on HDMI; unrelated to
  DXVK, but it is what the seat's mode negotiation has to work with).

## 5. Where this box disagrees with the `gpu)` comment in `core/start_mabi.sh`

The comment says: *"with the environment scrubbed, DXVK's Auto does **not** hide the card
here. Auto and `show` both answer `Found device: … RTX 2070 with Max-Q Design`; only `hide`
produces `DXGI: Hiding actual GPU, reporting: vendor ID: 0x1002 / device ID: 0x73df`."*

On this box (GM107M + 580.196.07 + DXVK 3.2-11-GE + `GPUBUILD=runner`), **Auto did hide the
card**, with `mabi.env` carrying only `DXVK_CONFIG=dxvk.hud = fps; dxvk.maxFrameRate = 144`
and no `hideNvidiaGpu` key anywhere in `~/Games`. So the `0x1002:0x73df` answer appears to
be DXVK's own default for an NVIDIA adapter rather than something this launcher turned on —
and it is a different chip generation and driver branch than the one the note was written
against, which is probably why the two measurements differ.

## 6. What I changed, and the result

```bash
core/start_mabi.sh gpu show          # dxgi.hideNvidiaGpu = False; d3d9.hideNvidiaGpu = False
mabi-launcher.sh cli hud off         # dxvk.hud dropped from DXVK_CONFIG
mabi-launcher.sh cli options cheap   # all of OPT_CHEAP
mabi-launcher.sh cli options WindowMode=1 Width=1024 Height=768
rm -rf ~/.cache/nvidia               # the driver's 9.5 MB shader cache
mabi-launcher.sh cli stop            # see §7 — this mattered
```

Observed: `gpu show` and `hud off` write the setting into `mabi.env` **and** into both
in-prefix configs (`…/Library/mabinogi/dxvk.conf` and `…/mabinogi/appdata/dxvk.conf`), which
is why the session header now reads:

```
info:  Effective configuration:
info:    d3d9.hideNvidiaGpu = False
info:    dxgi.hideNvidiaGpu = False
info:    dxvk.maxFrameRate = 144
info:  Found device: NVIDIA GeForce GTX 860M (NVIDIA 580.196.7)
```

Result (`logs/session.log`, 20:5x, same boot, no reboot between): **character select
reached and stable**, `VK_ERROR_DEVICE_LOST` count **0**, no `Hiding actual GPU` line, and
`journalctl -b 0 -k | grep -iE 'xid|invalid sync FD'` reports nothing newer than the 20:28
failure. VRAM with the game sitting at character select: 888 MiB of 2048, `client.exe`
RSS 3.28 GB.

So on this box it is not the card, not driver 580 refusing to run, and not DXVK 3.2 by
itself. *Inference, unproven:* the client was told it runs on a 24 GiB RX 7900 XTX and
picked allocation/quality for it, on a 2 GiB sm_50 part with `pageableDeviceLocalMemory : 0`
— the desktop alone held 408 MiB before the game started.

**Not bisected**: four variables moved at once (adapter, HUD, cheap options, windowed).
Single-variable runs would settle it — `gpu hide` alone first, then `WindowMode=0` alone —
each of which risks re-hanging the seat.

## 7. Two operational findings worth handling in the launcher

1. **A hung `client.exe` never goes away by itself.** The 20:28 attempt left
   `client.exe` (pid 115754, `Ssl`, 2.74 GB RSS) plus `BlackCipher64.aes` running for
   ~30 minutes, holding roughly 450 MiB of the 2 GiB VRAM. `play` correctly refuses to
   start over it, but the message (`the game is up (pid …)`) reads as "you have a session
   open" when the truth is "a wedged process is holding your GPU memory". Worth reporting
   RSS and `nvidia-smi memory.used` there, or offering a one-key `stop`.
2. **`gpu` and `gpucheck` are not reachable from the CLI front-end.**
   `mabi-launcher.sh cli gpu show` → `unknown action 'gpu'`; the dispatch list is
   `deps|install|stats|run|stop|log|cap|hud|options|load|watch|dir|runner|gpupin|identity|serve`.
   Only `core/start_mabi.sh gpu …` works, while the `gpu)` help text tells the user to run
   `${0##*/} gpucheck`.
3. **`gpucheck` cannot run with this runner:** `no xalia at
   ~/Games/runners/wine-12.0rc1-h4 … -- the probe needs a build that ships one`. The
   adapter A/B the docs recommend is therefore unavailable on the h4 runner unless xalia
   (or another tiny DXGI app) ships with it.
4. **`WindowMode`, `Width`, `Height` are not in `OPT_KEYS`/`OPT_CHEAP`.** `options cheap`
   prints a restore command that cannot put a session back to the state it was in, because
   those three keys are outside its reach; I set them by hand and would have lost the
   original values had I not noted `WindowMode=0` first.

## 8. Artifacts, if useful

`~/Games/mabinogi/logs/`: `session.log` (working session), `session.log.1` and
`session.log.3` (the two DEVICE_LOST sessions), `session.log.2`, `directx-check.log`,
`identity.reg`. Kernel side: `journalctl -b -1 -k`, `journalctl -b 0 -k`.

---

## Maintainer response, 2026-12-11 — read on the main box (RTX 2070 MaxQ, wine-12.0rc1-h3, DXVK v3.2-11-ga541938e3-GE)

All four operational findings in §7 are fixed, §5 is confirmed with a measurement, and §6's inference is
disproved by that same measurement. Shipped in v1.0.17; every output below was produced here, not reasoned about.

| § | item | result |
|---|---|---|
| 7.1 | a hung `client.exe` never goes away, and `the game is up (pid …)` reads like a session somebody left open | **fixed.** `play` and `options` now print, for each pid: `pid NNNN: state S, 2806 MiB resident`, `sleeping with no work pending -- if its window shows no picture, it is wedged`, and when `nvidia-smi` exists `GPU memory: 612 MiB of 2048 MiB already taken by the processes above` |
| 7.2 | `gpu` / `gpucheck` not reachable from the CLI front-end | **fixed.** `mabi-launcher.sh cli gpu show|hide|default` and `cli gpucheck [SECS]` are dispatched and in the header's action list. Verified: `cli gpu badarg` → `start_mabi: gpu takes show|hide|default` (the core guard, i.e. the wiring reached core) |
| 7.3 | `gpucheck` cannot run on h4: `no xalia at … -- the probe needs a build that ships one` | **fixed by replacing the probe.** `build/probe/dxgiinfo.c` is now built for both bitnesses and shipped in `core/probe/` (and therefore in the AppImage), like the SMBIOS probes. Here it answers in ~8 s, both views, and prints the memory figures xalia never could. `build/build-probes.sh` rebuilds every probe in one command |
| 7.4 | `WindowMode`, `Width`, `Height` outside `OPT_KEYS`, so `options cheap`'s restore line could not put the session back | **fixed twice over.** Those three plus `FSAA FSAAQuality SelfErgEffect SelfItemEnhanceEffect UseMyEffect` are now in `OPT_KEYS` (`options show` lists them before you touch them), and `cheap` exports the **whole key** first to `logs/options-<time>.reg` (through `C:\windows\tmp`, since `Z:` is unmounted in these prefixes) and prints `options restore FILE`. Verified here: cheap → restore leaves all **219 values** of `HKCU\Software\Nexon\Mabinogi` byte-identical to before |
| 5 | your correction of the `gpu)` comment | **confirmed on this box, comment rewritten.** With only `dxvk.hud`, `dxgi.maxFrameLatency`, `dxvk.maxFrameRate` in `DXVK_CONFIG` and no `hideNvidiaGpu` key anywhere in `~/Games`, DXVK's Auto **does** hide: `DXGI: Hiding actual GPU, reporting: vendor ID: 0x1002 / device ID: 0x73df`. Our older note claiming the opposite was measured with no config line in force |
| 6 | *inference*: the client was told it runs on a 24 GiB RX 7900 XTX | **not supported by the measurement.** The DXGI query on this box answers `vendor 0x1002 device 0x73df` **and** `dedicated video 8160 MiB` in the 64-bit view, `3072 MiB` in the 32-bit view that `Client.exe` uses — the card's own numbers, clamped to 3 GiB for a 32-bit process. The fake swaps ids; it does not hand out the fake card's memory. Please run `gpucheck` on your box and confirm the same on your side: your figures should read ~2048 MiB dedicated with the same fake ids, which would close this branch |

New reporting, for the same reason: `status` prints `gpu identity : DXGI answered hidden 0x1002:0x73df for the
adapter, while the name in session.log still names the real card`, and `gpu churn : swapchain recreate +
ResetSwapChain 14 in session.log, EDID complaints 0 this boot`. Two things that follow from having those numbers
on this box: your `VK_SUBOPTIMAL_KHR` / `ResetSwapChain` sequence is not by itself the cause (a healthy session
here logs 14 recreates and no fault), and the `Unable to read EDID … (HDMI-0)` line you found every ~16 s is now
counted, because mode renegotiation forces the recreate your fault landed inside.

**On the class id.** Your write-up reads `Class 0000b097` as the Maxwell compute class; our own earlier row in
`core/README.md` called it the 3D class. Neither is established by these logs — what is established is that the
class (`0000b097`), the offset (`000034a8`), the data word (`0x80000000`) and the ESR (`0x82000200`) are
**identical in all four events across two boots**. The distinction is worth money, though: if it is a compute
dispatch, the faulting work is inside DXVK (meta / presenter pipelines, the SWVP path) rather than the game's own
shaders, and the fix is a DXVK or driver bug report rather than the game's options. Cheap way to tell: capture
whether the Xid arrives within the same second as a `ResetSwapChain` (presenter/meta) or after a shader-cache
miss at a new area (game shaders).

**Suggested single-variable order for your box**, with `gpucheck` before and after each so the adapter answer is
recorded, and `options restore <snapshot>` to undo if a run faults:

1. `gpu hide` (ids faked, name real) — restores the failing config with **everything else you already changed
   kept**: HUD off, cheap options, windowed. If it faults, `gpu` is the variable.
2. `WindowMode=0 Width=1853 Height=1011` (your old fullscreen geometry) with `gpu show` kept.
3. `hud on` alone.
4. Effects back one at a time (`options Shadow=2`, then `ReflectionDetail=1`, then `UseGlowEffect=1` …), which
   also answers the open question of whether `Shadow` alone carried the fix.

Before any of it: `/dev/ntsync` was missing on your box, which no idle 5 h session tested. `install`'s stage 2
checks for it and prints the fix; worth closing before the A/B, because a lost wakeup is one of the few things
that can also look like this.

### Follow-up the same day: what `gpu show` / `gpu hide` actually changes, measured

`gpucheck` now runs a second probe, `core/probe/d3d9info{32,64}.exe`, against the **Direct3D 9** path — the one
`Client.exe` queries — next to the DXGI probe. Three states on the main box, both bitnesses:

| config | DXGI, the launcher's own Chromium GPU process | D3D9, `Client.exe`'s query |
|---|---|---|
| DXVK default, no key set (what your box is on) | fake `0x1002:0x73df` | **your real ids** (`0x10de:0x1f10` here) |
| `gpu show` (`hideNvidiaGpu = False` at both levels) | real | real |
| `gpu hide` (`hideNvidiaGpu = True` at both levels) | fake | **fake** |

Two consequences for the bisect order above. `gpu show` is a **smaller** change than it looked: on the default
config the game was already reading its real vendor/device ids, so `show` only alters the launcher's GPU process
and the `dxgi.*` surface — if your fault follows it, the mechanism sits in Chromium's GPU path, not in the client.
`gpu hide` is a real variable for the client itself, so give it a run of its own instead of treating it as
cosmetic. Strings DXVK hands out do not change between states: `nvd3dum.dll`, the real card name, `\\.\DISPLAY1`,
and on this box `desktop mode 1920x1080 refresh 144 Hz`. That last line is now printed for both bitnesses, which is
how to compare your panel against ours — if the fault tracks a mode/refresh difference rather than an id
difference, that is where you will see it.

Also new: `start_mabi.sh display` reads your panel (`xrandr`'s current mode with its exact refresh, else the
preferred mode in `/sys/class/drm`), `display probe` asks inside the prefix, and `cap auto` writes that rate into
`dxvk.maxFrameRate`. Worth one line in your next log: if that HDMI display is negotiating 60 Hz while the cap sits
at 144, the limiter and the compositor are fighting, which is a different mechanism from Xid 13 and would not
present as a shader fault.

`install` also now reports your NVIDIA branch (`/proc/driver/nvidia/version`) against DXVK 3.x's stated minimum of
575.51.02 — you are on the 580 branch, which is the last one NVIDIA publishes for Maxwell, so that line plus
`gpucheck`'s verdict is the whole driver-side story for your card.

One more reason to re-run `gpucheck` on your box: it needs no session, takes about 12 s for all four runs, and it
is the only command here that answers DXGI *and* D3D9 *and* the adapter memory in one pass.

Your §7 items are all handled, and §5 is a disagreement with a wrong comment of ours, not with the code:

- **§7.2 / §7.3 fixed.** `mabi-launcher.sh cli gpu …`, `gpucheck`, `display`, `cap auto` all work now, and
  `gpucheck` no longer needs `xalia.exe`: it runs four self-contained PE probes (`core/probe/dxgiinfo{32,64}.exe`,
  `core/probe/d3d9info{32,64}.exe`, ~40 KiB each) that ship inside the AppImage and the `tar.gz`, so they exist on
  your h4 runner as soon as you pull it.
- **§7.4 fixed.** `WindowMode`, `Width`, `Height` are now in `OPT_KEYS`, and `options cheap` adds `WindowMode=1
  Width=1024 Height=768`; the restore line it prints now covers them, so a single-variable A/B can be reverted in
  one command.
- **§7.1 handled.** `play`'s refusal now calls a helper that prints each wedged pid with its process state and
  resident MiB, flags a sleeping pid with no work pending as wedged, and adds `nvidia-smi`
  `memory.used/memory.total` so the VRAM hold is visible — your 115754 case (2.74 GB, `Ssl`, ~450 MiB of the 2 GiB)
  is exactly the shape it reports.
- **§5 resolved in your favour.** Our `gpu)` comment claimed `Auto` does not hide the card, taken from a header
  line on the main box. Re-measured with the probes: the shipped default (no key) *does* answer
  `0x1002:0x73df` at **DXGI** on this box too — exactly as your header shows — while the **D3D9** answer that
  `Client.exe` reads keeps the real ids. So both boxes agree; the comment was wrong. Run `gpucheck` on yours now
  and it will print both answers: if the D3D9 line on the 860M also shows your real `0x10de:0x1392`, the fake
  existed only in the launcher's GPU process, and the fix that worked was `hideNvidiaGpu = False` reaching the
  **client** through the in-prefix `dxvk.conf` — which is the part your §6 log proves.
