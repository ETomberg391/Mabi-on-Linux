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
