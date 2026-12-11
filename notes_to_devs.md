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
