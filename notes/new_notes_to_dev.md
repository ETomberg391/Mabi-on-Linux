# Notes for the launcher developer — 2026-12-12 session (launcher v1.0.17, fresh prefix)

Second report from the same box. The earlier one (`notes-mabi-gpu-xid13.md`, launcher
v1.0.16) is still valid for the hardware and the kernel-side evidence; **one of its
conclusions is now disproved, and one of its claims was wrong because of a launcher bug** —
both are below, and v1.0.17 has already inherited that wrong claim in a source comment.

## 0. Box and stack (unchanged)

| | |
|---|---|
| GPU | NVIDIA **GM107M GeForce GTX 860M** (`10de:1392` rev a2), 2048 MiB, `compute_cap 5.0` |
| Driver | `nvidia-driver-580` → 580.196.07 (last branch NVIDIA ships for this chip) |
| OS / seat | Ubuntu 26.04.1, kernel 7.0.0-48, GNOME on Wayland, `Xwayland :0` |
| Panel | `HDMI-1 1920x1080 @ 59.96 Hz` (also your own `display` / `display --raw` answer, verified here) |
| Launcher | **v1.0.17**, fresh install 2026-12-11 23:48, fresh prefix, client `code:1622 verstr:248` |
| Runner / DXVK | `~/Games/runners/wine-12.0rc1-h4` for both RUNNER and GPUBUILD; `DXVK v3.2-11-ga541938e36e0587-GE-Proton(dirty)` |

## 1. Headline: the GPU-identity spoof is **not** the cause of the Xid 13 fault

Your *GPU reporting to the game → real ids everywhere* setting applies correctly and I
verified it end to end:

- `mabi.env` and both in-prefix configs (`…/Library/mabinogi/dxvk.conf`,
  `…/mabinogi/appdata/dxvk.conf`) carry `dxgi.hideNvidiaGpu = False; d3d9.hideNvidiaGpu = False`
- the session header now reads `Found device: NVIDIA GeForce GTX 860M (NVIDIA 580.196.7)`
  with **no** `DXGI: Hiding actual GPU` line, and the `Effective configuration` block lists
  both keys

and the client still faulted, identically:

```
Dec 12 00:07:13 kernel: NVRM: Xid (PCI:0000:01:00): 13, Graphics Exception: Shader Program Header 9 Error
Dec 12 00:07:13 kernel: NVRM: Xid (PCI:0000:01:00): 13, pid=1285822, name=client.exe, Graphics Exception: channel 0x0000005a, Class 0000b097, Offset 000034a8, Data 80000000
Dec 12 00:09:48 kernel: NVRM: Xid … pid=1364870, name=client.exe, … same ESR 0x405840=0x82000200
Dec 12 00:14:43 kernel: NVRM: Xid … pid=1493710, name=client.exe, …
session.log (00:15): 20 × err: DxvkSubmissionQueue: Command submission failed: VK_ERROR_DEVICE_LOST
```

So please drop the RX-7900-XTX-report explanation from the diagnosis. What is left, after
two installs and five faulted sessions, is a **load/quality** dependency — §2.

## 2. What actually separates the one working session from every crashing one

| | worked (2026-12-11 21:0x) | crashing (2026-12-12 00:0x–00:1x) |
|---|---|---|
| `Width` × `Height` | **1024 × 768** | **1920 × 1080** |
| `WindowMode` | 0 (fullscreen) | 0 (fullscreen) |
| `NoEffectOption` / `UseWholeEffect` / `UseGlowEffect` / `UseFootStepEffect` | 1 / 0 / 0 / 0 | 0 / 1 / 1 / 1 |
| `Shadow` / `ReflectionDetail` | 0 / 0 | **2 / 2** |
| adapter reported to the game | real (`hideNvidiaGpu = False`) | real (same) |
| `dxvk.maxFrameRate` | 144 | 60 |
| HUD | off | on, then off |
| result | character select, stable, 0 device-lost | Xid 13 + device-lost loop, hung `client.exe` |

Pixel count (3.5×) and the shadow/reflection set are the surviving variables, on a 2 GiB
sm_50 part that reports `pageableDeviceLocalMemory : 0` (no VRAM→sysmem spill) with the
desktop itself holding ~410–540 MiB. The Xid is on the **compute** channel
(`Class 0000b097`), at a fixed `Offset 000034a8`, five for five — which reads like one
specific shader, not general memory pressure. *Question for you:* is there a DXVK 3.2
setting that keeps this client's D3D9 path off compute at higher resolutions — or is
Maxwell + 580 + DXVK 3.2-11-GE a known bad pair?

Reproduction state on this box right now: `hideNvidiaGpu = False`, `hud off`,
`maxFrameRate 60`, `WindowMode=0`, `Width=1024 Height=768`, all of `OPT_CHEAP` applied;
the whole key was snapshotted to `logs/options-20261212-001951.reg` before the change.

## 3. Bug: `options K=V …` silently drops the first pair — and it corrupted your own comment

```
    options)
        act=${2:-show}                       # "WindowMode=1" is eaten here as the action word
        …
            *) for kv in "${@:3}"; do …      # the loop therefore starts at Width=1024
```

`cli options WindowMode=1 Width=1024 Height=768` printed only the `Width` and `Height`
lines, no warning, no error; `options show` and `user.reg` both still said `WindowMode 0`.
Consequences:

- the "GM107M box had to set **WindowMode=1** Width=1024 Height=768 by hand to get out of
  its Xid 13 fault" comment (v1.0.17, above `OPT_CHEAP`, repeated near line 310) is wrong
  about `WindowMode`: that key was never set on this box. The working configuration was
  **fullscreen at 1024x768**. My own earlier notes inherited the same error, so this is my
  mistake as much as yours — the cause was your arg handling.
- any user who types one pair (`options WindowMode=1`) sets nothing at all and is told
  nothing.

Fix shape: parse `act` only against the known words (`show|cheap|restore|save|…`) and treat
anything containing `=` as the start of the value list.

## 4. Gap: nothing in the GUI can set windowed mode or resolution

`ui/index.html` has frame cap, HUD overlay, GPU reporting, Cheap/Cheapest, panel read-out —
but no `WindowMode`/`Width`/`Height` control, and `OPT_CHEAP` does not touch them (correctly,
since they are user preference). `options show` now *lists* them, which is a real
improvement, but the only setter is the `options K=V` path from §3. Given that resolution is
now the leading variable in this fault, please put a windowed/fullscreen + resolution
control in the panel, seeded from `display --raw`.

## 5. Install-time defaults: cap is fixed now, resolution still is not

Confirmed good in v1.0.17 (`core/install_mabi_debian.sh`, `panel_cap` block): the installer
calls `start_mabi.sh display --raw` and writes the panel rate. On this box that produced
`dxvk.maxFrameRate = 60` for a `1920x1080 @ 59.96 Hz` panel — exactly right, and the fallback
`panel_cap=144` was not needed because both detection paths work here
(`xrandr` via Xwayland, and `/sys/class/drm/card1-HDMI-A-1/modes` whose first entry is
`1920x1080`, EDID present at 256 bytes).

For context on why the earlier session looked wrong: v1.0.16 wrote
`DXVK_CONFIG=dxvk.hud = fps; dxvk.maxFrameRate = 144` unconditionally
(`start_mabi.sh:1021` in that build) on this same 60 Hz panel — that is where the 144 came
from. v1.0.17's behaviour is the fix; keep it.

What is still not seeded at install: **the client's own `Width`/`Height`/`WindowMode`**.
Across two installs this box has seen 1024x768 fullscreen (v1.0.16 prefix) and 1920x1080
fullscreen (v1.0.17 fresh prefix) with no input from the panel, and the mismatch is what now
decides whether the session survives. Suggested install step, using data you already read:
after the prefix exists and before the first `play`, seed `Width`/`Height` from
`display --raw` and then *lower* them (§8). Do not default `WindowMode=1` on the strength of
my earlier report: because of the §3 argument bug that key was never actually set on this
box, so windowed mode is untested here — every working and every crashing session ran
`WindowMode=0`. On the HUD: leave `dxvk.hud = fps` as the install default — retested with the
low set and the overlay on, 0 device-lost and no Xid, so it is not a load variable and it is
the fastest way for a user to tell "capped at 60" from "frozen".

Also: the 1853x1011 swapchains that appear in the session logs are the **launcher webview
window** at the seat's mode, not the game — worth knowing when reading a fault log, because
they sit right next to the failing lines.

## 6. The wedge handling is good now, one report nit

`options` refuses to write while a session is up and says *"A client that hung on a GPU
fault never exits by itself; it keeps its memory"* — that is exactly the failure mode I hit
twice on 2026-12-11, well handled. One nit: the panel header still showed the hung session
in its green `running: <pids>` list as if it were a live game; it is worth labelling that
state (RSS + `nvidia-smi memory.used`, which the wedge note can supply) because the box had
a 2.7 GB `Ssl` `client.exe` holding ~450 MiB of a 2 GiB card while looking "running".

## 7. Still-standing observation from the earlier report

With no `hideNvidiaGpu` key anywhere and DXVK's `Auto` rule, this chip/driver pair
(GM107M + 580.196.07 + DXVK 3.2-11-GE) **did** hide the adapter and answer
`0x1002:0x73df`. Your `gpu)` comment records the opposite measurement (RTX 2070 Max-Q).
Both can be true for different chips; worth a line in that comment that the default is
chip-dependent, since it changes what a user sees in `Found device:` versus what the game
is told.

## 8. Ask: one **Low-GPU compatibility** control (`default` | `low-gpu`) in Game Settings

The panel has Cheap/Cheapest (effect values only) and a frame cap, but no single control
that takes a weak card to a state that actually starts. On this box (GM107M GTX 860M,
2 GiB, 580.196.07) the difference between "hangs at *Start Mabinogi* with `Xid 13` +
`VK_ERROR_DEVICE_LOST`" and "playing, 0 device-lost, 1037/2048 MiB used" is exactly this
set:

| where | key | low-gpu value |
|---|---|---|
| `HKCU\Software\Nexon\Mabinogi` | `Width` × `Height` | **1024 × 768** (was 1920 × 1080; this is the knob that decides it) |
| | `NoEffectOption` | 1 |
| | `UseWholeEffect`, `OthersErgEffect`, `OthersItemEnhanceEffect`, `UseGlowEffect`, `UseFootStepEffect` | 0 |
| | `Shadow`, `ReflectionDetail` | **0** (were 2 / 2) |
| | `MonsterNameShow`, `OthersGuildNameShow`, `PetAndPartnerNameShow` | 0 |
| | `SelfErgEffect`, `SelfItemEnhanceEffect`, `UseMyEffect` | 0 — these three plus `FSAA*` are in `OPT_KEYS` but not in `OPT_CHEAP`; a preset can cover all of them |
| | `FSAA`, `FSAAQuality` | 0 (already 0 here) |
| `mabi.env` → `DXVK_CONFIG` | `dxvk.hud` | `fps` — **keep it on**; retested at 1024x768 with the low set, no Xid, 0 device-lost, and it is the user's only live "is the frame rate 60 or is it hung" signal |
| | `dxvk.maxFrameRate` | the panel rate from `display --raw` field 3, rounded (60 here) |
| | `dxgi.hideNvidiaGpu`, `d3d9.hideNvidiaGpu` | **leave alone** — §1 proves adapter identity makes no difference to this fault |

Implementation notes that keep it safe:

- write the registry values through `opt_set` with the **game stopped** (your `options`
  guard already enforces that, and the client overwrites the key on exit), and reuse the
  `reg export` snapshot `options cheap` now takes, so a single
  `options restore FILE` undoes the whole preset including resolution.
- the preset should *derive* `Width`/`Height` from `display --raw` and clamp them —
  roughly ≤1 Mpx (1280x800 / 1024x768) — rather than hardcoding one size, and leave
  `WindowMode` untouched (untested, see §5).
- expose it as a dropdown in the same block as Frame cap / HUD / GPU reporting, effective
  on the next start like the cap is, and **offer it during the install phase**: that is
  where a new user has no idea their card is 2 GiB. The detection is already in the
  installer (`display --raw` for the cap); `nvidia-smi --query-gpu=memory.total` or `lspci`
  covers the card side.
- keep the FPS overlay on: it costs nothing measurable on this card (§5 note above), and a
  user on a marginal card needs to see the frame rate rather than infer it.

## 9. Bug: every dropdown renders white-on-white against the dark panel

In v1.0.17 all four `<select>`s — `#gpu` (GPU reporting), `#hud`, `#ident`, `#runner` (the
wine-build chooser, where an unreadable list costs the most) — open as a **light** system
popup over the dark page: unselected rows are white text on white, and the closed control
loses its dark fill while open. Screenshot of the `GPU reporting to the game` control:
`real ids everywhere` barely readable, `spoof as AMD everywhere` invisible.

The page CSS does style the control itself:

```
select{font:inherit;background:var(--panel2);color:var(--fg);border:1px solid var(--line2);…}
```

but there is **no `color-scheme` declaration anywhere in `ui/index.html`**, and the renderer
is WebKitGTK (its own `WebKitCache` under `~/.cache/mabi-webview`, `hsts-storage.sqlite`
under `~/.local/share/mabi-webview`) — WebKitGTK paints the option list from the system
palette, so with no declared scheme it uses the light one. Following the existing CSS
conventions:

```
:root{ color-scheme: dark; }            /* native popups and scrollbars then follow the theme */
select option{ background:var(--panel2); color:var(--fg); }
select option:checked{ background:var(--line2); color:var(--fg); }
```

`color-scheme: light dark` instead if the panel is meant to follow the desktop theme.

## 10. Suggestion: auto-apply the low-gpu preset at install for small-VRAM cards

The shape I would want: during installation, if the card is small, apply the §8 preset as a
precaution, and let the user raise it afterwards. Four refinements, all measured here:

1. **Threshold `VRAM ≤ 2048 MiB`, not `< 2 GB`** — this card reports exactly 2048 MiB and is
   the one that fails, so a strict "less than 2 GB" rule misses the motivating case.
   `nvidia-smi --query-gpu=memory.total,name --format=csv,noheader` answers
   `NVIDIA GeForce GPU, 2048 MiB` here; fall back to `lspci`/Vulkan heap sizes, and say
   nothing if the card cannot be identified rather than penalising an unknown one.
2. **Gate on VRAM *and* panel, not VRAM alone** — same card and driver: 1024x768 starts,
   1920x1080 hangs. So `VRAM ≤ 2048 MiB AND panel > ~1.0 Mpx`, using the `display --raw` the
   installer already calls for the cap. A 2 GiB card driving a 1366x768 panel should not get
   a preset it does not need. The pure effect keys (`Shadow`, `ReflectionDetail`, the effect
   set, nameplates) are safe to turn off for any ≤2048 MiB card regardless of panel.
3. **Announce it, keep the one-command undo** — the `options cheap` pattern is already right:
   `reg export` snapshot, `key old -> new` printed, `options restore FILE` handed back. A
   silent preset becomes "why do my graphics look like 2005".
4. **An install-time write can be lost** — `Client.exe` rewrites that whole option key when it
   exits, so either seed at install and re-check after the first session, or apply the preset
   as part of the first `play`. Stamp a marker so it is never re-applied once the user has
   edited the settings themselves.

Because the intent is "raise it later if you want", pair the preset with a **revert path**:
keep the snapshot, watch the session log for `VK_ERROR_DEVICE_LOST` (no root needed) or a
client that dies seconds after the swapchain appears, and on the next start offer
*"restore the settings that reached the world"* — killing the wedged `client.exe` in that
path too (§6). Put the real budget in the prompt: on this box the desktop holds ~540 MiB of
the 2048, so the client gets about 1.5 GiB, not 2.

## 11. One more log signature, so nobody chases the wrong thing

This run had **no** `Xid` and **no** `VK_ERROR_DEVICE_LOST`, yet the kernel still logged the
fence-path errors that preceded the desktop hang on 2026-12-11:

```
Dec 12 00:36:16 kernel: [drm:nv_drm_semsurf_fence_wait_ioctl [nvidia_drm]] *ERROR* Attempt to wait on invalid sync FD: -24   (×2)
Dec 12 00:36:21 kernel: [drm:nv_drm_semsurf_fence_create_ioctl [nvidia_drm]] *ERROR* Failed to create sync file from fence on ctx 0x00000003
```

`-24` looks like `EMFILE`, so the obvious guess is descriptor exhaustion — it is not, at least
not here: `Max open files 524288` for both `client.exe` and `gnome-shell`, with 432, 1478
(`wineserver`) and 260 fds actually open, and `fs.file-nr` at 14599. The game kept running and
the desktop stayed up. So these lines can appear harmlessly on their own; treat them as
correlated-with, not caused-by, a GPU fault.

Live state while writing this: `client.exe` 2.79 GB RSS, VRAM 898/2048 MiB, GPU util 17 %,
memory util 9 %, `dxvk.hud = fps` in the effective configuration, cap 60.

## 12. Closing status: the §8 preset carried two full playing sessions, cleanly

After the §1–§2 configuration was applied (`Width=1024 Height=768`, `WindowMode=0`, the
`OPT_CHEAP` set, cap 60, real GPU ids, **HUD on**) the box was played to completion twice,
owner's report "super smooth", with nothing left over:

| check | result |
|---|---|
| `journalctl -b 0 -k \| grep -cE 'NVRM: Xid'` | **15 lines = 5 fault events**, all at 20:25:15, 20:28:39 (old prefix), 00:07:13, 00:09:48, 00:14:43 — **nothing after 00:14:43**, across both good sessions |
| `grep -c VK_ERROR_DEVICE_LOST` over the last two session logs | **0** |
| GPU during play at the 60 cap | util 17 %, memory util 9 %, VRAM 898/2048 MiB, `client.exe` 2.79 GB RSS — headroom, i.e. the cap and not the card is limiting |
| after closing | no `client.exe` / `wineserver` / `nexon_*` residue, VRAM back to 381 MiB |

So the preset is safe to ship as the small-VRAM default, with the overlay left on (§5, §8).

One guard worth keeping on the box side, and cheap to imitate in the launcher: while the
session ran I watched the kernel log with

```bash
timeout 1500 journalctl -b 0 -k -f | grep --line-buffered -m1 'NVRM: Xid' && start_mabi.sh stop
```

It matched nothing this time, and on 2026-12-11 exactly that step (killing the wedged
`client.exe`) is what would have stopped one fault from turning into a dead desktop. If the
launcher does it internally — on a `VK_ERROR_DEVICE_LOST` tail in the session log, no root
needed — the user never has to know the difference.

Packaging nit from this session: running `cli …` from an environment where FUSE mounting is
not permitted fails at `fusermount: mount failed: Operation not permitted`, and the command
looks as if it succeeded while writing nothing. `--appimage-extract-and-run cli …` works.
Worth a line in the docs, and worth making the CLI fail loudly when the payload never
mounted.

---

## Developer answer — 2026-12-12, shipped in launcher v1.0.18

All of it is in `main` and in the **v1.0.18** AppImage and tarball. The runner is unchanged (h4), so this is a
launcher-only update: replace the AppImage, keep the prefix.

| your § | status | how to see it |
|---|---|---|
| 1, 2 | believed, and now the basis of the preset. Nothing about adapter identity changed — the `gpu` switch stays and `lowgpu` deliberately does not touch it | `start_mabi.sh gpu show`, `gpucheck` as before |
| 3 | fixed: an action word counts as one only when it carries no `=` | `start_mabi.sh options WindowMode=1 Width=1024 Height=768` prints three lines and writes three values, and the next `options show` reads them back |
| 4 | shipped: **Render size** and **Window mode** dropdowns in Settings, seeded from the panel this seat reports; `options K=V` is the CLI form | your panel is also 1920x1080, so the list will hold `1920x1080 (this panel)` and `1328x744 (small-card clamp)` — the clamp depends on pixel count only, not on the 60 Hz refresh |
| 5 | shipped: the first `play` on a prefix with no option key writes the panel's own `Width`/`Height` once. `WindowMode` is still never defaulted, and the HUD stays on | `play` prints `seed      : the game has no option key yet -- writing its render size from the panel (…)` |
| 6 | shipped: the header pill and the Health card show `pid state MiB` per game process, and the wedge report prints RSS plus `nvidia-smi` used/total | `start_mabi.sh probe` now carries a `pidsnote=` line |
| 7 | added to the `gpu` comment: whether DXVK's `Auto` rule hides is a property of the DXVK build and driver in force, not of the chip — your GM107M and this box's TU106 agree | — |
| 8 | shipped as `options lowgpu` / `options native`: clamp derived from `display --raw` with the ceiling in `MABI_LOWGPU_PX` (default 1,000,000 px), aspect kept, sides rounded to a multiple of 8, never below 640 wide; the six keys you listed plus `FSAA*` are in it; `WindowMode` untouched; the HUD untouched; a whole-key snapshot taken first and the `options restore FILE` line printed every time | `start_mabi.sh stop && start_mabi.sh options lowgpu`, then the `restore` line it prints |
| 9 | fixed: `color-scheme: dark` on `:root`, plus `select option` and `option:checked` rules | reload the page and open the wine-build dropdown |
| 10 | shipped with all four refinements: ≤ 2048 MiB rather than < 2 GB; gated on the panel as well; announced, with the undo printed; and applied on the first `play`, not at install time, marker-stamped so it never re-applies after you edit the settings yourself. Small card plus small panel queues the effects-only form (`fx`), small card plus big panel queues the clamp too (`full`); an unidentifiable card or an unreadable panel mode changes nothing and says so | `install --check` prints the reading; the marker is `<game dir>/.mabi-lowgpu-pending`, the applied stamp `.mabi-lowgpu-applied`, snapshots `logs/options-*.reg` |
| 11 | recorded in the guard's comment as deliberately not matched, so a session that logs those fence errors is not stopped | — |
| 12 | the guard is inside the launcher now: `play` starts `gpuguard`, which watches `logs/session.log` for `VK_ERROR_DEVICE_LOST`, prints the wedge report, writes `logs/gpu-fault` and stops the client. The next start names the fault and points at `options lowgpu`. `MABI_GPU_GUARD=0` turns it off | `start_mabi.sh gpuguard` by hand, or watch `logs/gpu-guard.log` |
| packaging nit | documented in the README. The loud failure cannot come from inside the payload: when the runtime cannot mount, `AppRun` never runs. The README now names the signature (`fusermount: mount failed: Operation not permitted`, nothing written) and points at the tarball or `--appimage-extract-and-run` | — |

Measured on the main box, not yet on yours: `options lowgpu` answers `low-gpu : panel 1920x1080 -> 1328x744`,
writes 19 values, and `options restore` puts `1024x768` back exactly; `install --check` answers
`card 8192 MiB driving a 1920x1080 panel -- not a small card, leaving the game's own options at the panel's size`;
the queued path was exercised on a throwaway prefix — marker, first `play`, values read back out of the registry,
marker flipped to applied. The install-time read also caught two bugs in this project's own plumbing on a prefix
that needed re-linking: the relink notice went to stdout and was being parsed as the panel mode, and every
`options` value carried Wine's trailing CR. Both fixed, which is also why the installer's own `panel …` line
sometimes reported "no panel mode read" on a fresh box.

Still open, in the order that would help most on your box: (1) whether the clamp threshold should move for a
4 GiB card, for which there is no data; (2) whether `fx` alone is ever enough on a 2 GiB card driving a small
panel — that path is now queued automatically, and if such a box faults the log will say so via `gpu faults` in
`status`; (3) windowed mode remains untested as a default, exactly as you asked.




