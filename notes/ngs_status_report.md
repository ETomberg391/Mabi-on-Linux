# NGS / BlackCipher status report — Mabinogi on Wine

Written 2026-12-05, updated 00:40 local. Box: Pop!_OS 24.04, kernel 7.2.6-76070206-generic,
RTX 2070 Max-Q, prefix `~/Games/mabinogi/pfx`, client `pfx/drive_c/Nexon/Library/mabinogi`,
runner `dwproton-11.0-17` (wine-11.0 CachyOS); also present: `GE-Proton11-16` (wine-11.0 Staging),
`dwproton-10.0-26` (wine-10.0).

Symptom: the client enters the world, then dies **10–25 min later** — no Wine crash dialog, no
Windows error window, game settings saved ~12 s before death. Measured facts are marked with the
time they were taken; anything inferred is marked *(inference)*.

---

## 1. What the anti-cheat is, in our own files

| component | where | role (from its own strings/symbols) |
|---|---|---|
| `BlackCall64.aes` | `appdata/BlackCipher/` (45.6 MB, DLL, loaded into `client.exe`) | `OpenServiceW`, `StartService` ×2, `QueryServiceStatus`, `QueryServiceConfigW`, `DeleteService`, `CloseServiceHandle`, `CreateNamedPipe`, `ConnectNamedPipe`, `PeekNamedPipe`, `DeviceIoControl`, `CreateToolhelp32Snapshot`, `QueryPerformanceCounter`, `GetTickCount` ×3, `NGService` ×2; PDBs `D:\Work_NGS\NGS_04\_Build\NGService\x86\…`, `NGS-REL562-NB\_Build\BlackCall\x64\BlackCall64.pdb` → **it supervises the `NGS` service and polls it over a named pipe** |
| `BlackCipher64.aes` / `BlackCipher.aes` | same folder (53 MB / 42.9 MB, **PE executables**) | the shield body; rebecca's notes run the same file type as a tool (`start blackcipher.aes /showinstance`) |
| `BlackXchg.aes`, `BlackCall.aes`, `NGClient64.aes`, `NGGate.bin` | same folder / `appdata/` | exchange/prepare stage, 32-bit caller, in-process client module |
| `config.bc` | same folder, 17 448 B | hex-encoded ciphertext; no readable strings |
| `NGService.exe` (4 299 144 B) | `C:\ProgramData\Nexon\NGS\`, self-copy in `NGS\temp\` | the service broker |
| registry `Services\NGS` | `pfx/system.reg` | `Type 0x110`, `Start=3`, `WOW64=1`, `ObjectName=LocalSystem`, **`ImagePath`** (see §3) |
| kernel driver | **absent** (`find pfx -iname '*.sys' \| grep -iE 'ngs\|black\|shield'` → 0) | Wine cannot load a kernel driver; nothing to load |

All four `appdata/BlackCipher/*.log` files and `NGS/NGService.log` are ciphertext. `BlackXchg.log`
and `NGClient64.log` share the keystream run `3f6c b100 5365 3c45 ba02 9455` at different offsets →
one key/keystream across modules; not decryptable cheaply.

Rebecca (`tmp/rebecca`, cloned 2026-12-04 23:5x) supplies the shape of the checks:
- `files/config.xml` (BlackCipher2 config): **`<protected_files>`** with `name/size/version/date`
  per DLL (file integrity), `<fingerprint>` (machine blob),
  `<connection><random>true</random><retry>10</retry></connection>` (random pipe names),
  `<servers>…/blackcipher2/patchset</servers>`, `<development>false</development>`.
- `src/libyara/modules/pe.c` + `pe_utils.c` + Poco XML → **YARA rules with the PE module over PE
  images**: the module list of the game process is a scan target.
- `notes/crc.c`: CRC loops over its own module and four over the client (`module 1 crc`,
  `client crc 1..4`, `BlackCall.aes+32C39`); `notes/strings.c` marks a "code integ unmatched
  location — will see error on tamper detection" and `restart - %userappdata%\RestartApp.exe`
  (no `RestartApp.exe` anywhere in our prefix).
- `src/NGS/BlackCipher/IocpPipeConnection.cpp`: pipe+IOCP class with
  `WaitForSingleObject(handle, 5000)` and a failure path whose string, decoded from the byte-wise
  build, is `"[+] Process is terminated because Thread [%x] is running (id: %d, object: %x)"`
  followed by **`ExitProcess(0xE0300000)`** → a watchdog that kills the process when a monitored
  thread has not finished. That is a quiet death with exit handlers running, which is exactly what
  our "settings saved 12 s before death" looks like. *(inference)*

## 2. What the service does here (all 2026-12-04 23:5x → 2026-12-05 00:3x)

| time | probe | result |
|---|---|---|
| 00:08 | `wine sc start NGS` + fast `/proc` poll | **Wine's SCM does pass the ImagePath argument**: `cmdline=[C:\ProgramData\Nexon\NGS\NGService.exe -service]`, ppid=wineserver. `sc query` immediately: `STATE 4 RUNNING / WIN32_EXIT_CODE 0`; ~2 s later: `STATE 1 STOPPED / WIN32_EXIT_CODE 1077`. Trust `/proc`, never the SCM. |
| 00:07 | direct `NGService.exe -service` / no args / `temp\` copy | exits **rc=9 in 4 s** / **rc=0 in 7 s** / **rc=5 in 12 s** |
| 00:27 | `ngs chain` (watcher running *before* the start) | SCM path: broker **does** appear (`C:\windows\NGService.exe -service`, ppid 1). Direct path: broker appears. **No `.aes` helper process is ever created and no BlackCipher/NGClient log grows.** |
| 00:27 | `ngs install` = Nexon's own `NGService.exe -install` | the broker **copied itself to `C:\windows\NGService.exe` and repointed `Services\NGS!ImagePath` to `C:\windows\NGService.exe -service`**; `NGService.log` grew 964→1 976 B; drivers still 0 |
| 00:30 | `ngs status` | service not running, image `C:\windows\NGService.exe -service`, helper list empty, driver count 0 |

From `logs/ngs-run2.log` (8 166 lines, `+file +seh`, service run standalone):
- tid `004c` faults twice at the **same** `rip=ffffefffff6a8fce` (non-canonical → corrupted
  function pointer). NGS's own VEH at `00006FFFFF6AB7E0` returns `ffffffff` and **the process
  continues** → the fault is caught by Nexon's handler, not fatal by itself.
- The last calls before each fault are the two queries Wine does not answer:
  `NtCreateFile …\drivers\mountmgr.sys` + `NtFsControlFile(…, 0x0009009c)` =
  `IOCTL_MOUNTMGR_QUERY_POINTS`, answered by `fixme:mountmgr:harddisk_ioctl` (×2) /
  `fixme:mountmgr:query_property`; and `NtCreateFile "\??\Nsi"` → **`c00000cb`
  (STATUS_NOT_SUPPORTED)** yet `CreateFileW` still returns handle `0x54`, followed by
  `DeviceIoControl(0x54, 0x121000, in=56 B, out=122 628 B)` — the iphlpapi/NSI idiom (56-byte input)
  used to verify that IP Helper's own code is unmodified, i.e. part of the machine fingerprint.
- Another thread reads raw disks through Wine's mapping — `CreateFileW "\\?\unix/dev/nvme0n1p1"`,
  `dm-0`, `nvme0n1p2`, `sda` — all `c0000022` (ACCESS_DENIED: `<user>` is not in group `disk`,
  `brw-rw---- root disk`). *(inference)* this is the same fingerprint routine re-entered from a
  different path.
- Only Wine gaps on this path: `mountmgr`, `ver:GetCurrentPackageId`,
  `process:WTSGetActiveConsoleSessionId`, oleacc/uiautomation noise. `iphlpapi.dll.so` in all three
  runners contains **no NSI symbols**.

## 3. The chain, and where ours stops (sourced 2026-12-05 00:2x)

A healthy run is not "the service is running"; it is **broker → helper `.aes` process that stays
alive for the session → named-pipe session**:

- `dspp779/CyderBits`, *MapleStory V280 (BlackCipher64.aes) under CrossOver 25*, updated 2026-07-20:
  the game itself creates `BlackXchg.aes "100"` at **+7.5 s** and `BlackCipher64.aes … <game pid>`
  at **+9.9 s**, and *both stay alive through 20 minutes of play*; `NGClient64.aes`/`nps64.dll` are
  in-process instead. Hard preconditions they list: correct **cwd**, code page set **at prefix
  creation**, one consistent Wine engine generation. Nexon's own support docs treat launcher +
  game + BlackCipher as one process tree and say a **leftover/stuck BlackCipher breaks the next NGS
  init** (NGS Initialization Error 0xe1600301).
- `CW-B-W/msclassic-linux` (GRAP/NGS-X, MapleStory Classic, patched wine 11.10-staging), 2026-08-27:
  their break was recorded as **helper absent and its log frozen** (`grap-core64.aes` missing,
  `grap-core64.log` unchanged) plus `Failed to open RpcSs service`; root cause = a prefix whose
  `Services` key held only `MountMgr` + `Tcpip` (no `RpcSs`/`PlugPlay`/`NGS`) from a `wineboot -u`
  that timed out. Repair = a fully initialized prefix, then the **vendor's own
  `NGService.exe -install`** (rc 0), after which `NGService.exe` "spawned at 21:07:00 and **exited
  after handing off**" and `grap-core64.aes` stayed alive into a live map. Chain they document:
  `game → grap64.dll → Wine SCM → NGService.exe → WinVerifyTrust(grap-updater.aes, grap-core64.aes)
  → CreateProcess(…) → \\.\pipe\grap-core64\2982`. Their explicit rejections: **no fake NGS registry
  entries**, no invented per-session arguments, no patching the security module, one variable per
  trial. They also carry `patches/wine-11.10-ntdll-frame-walk-page-fault-guard.patch`, which wraps
  `RtlVirtualUnwind2` inside `RtlWalkFrameChain` in `__EXCEPT_PAGE_FAULT`, because an unwinder page
  fault otherwise escaped as a crash next to the security module.
- **Our prefix does not have their root cause**: `pfx/system.reg` holds **42** service keys
  including `RpcSs`, `PlugPlay`, `MountMgr`, `MSTCP`, `NDIS`, `nsiproxy`, `Winmgmt`, `Eventlog`.
  So the RPC/SCM baseline is present; `NGService.exe -install` has also been run (00:27).
- What we cannot yet prove either way: whether `client.exe` creates `BlackXchg.aes` /
  `BlackCipher64.aes` **processes** during play. `BlackXchg.log` (9 444 B) was written at the
  23:18 session start, so at least that stage ran; the 23:18→23:29 watcher only sampled 11 s and
  its pattern did not include `.aes`, so this was invisible at the time. `ngs status`, `watch`
  (new `aes_procs` column + `bc_census` children block) and `stop` now cover `.aes` processes.

## 4. Community data for this exact symptom (ProtonDB app 212200, accessed 2026-12-05)

- Polyox (~2026-10): "the game kicks you out after 15-20 minutes after logging into the game for
  security… since the **September 24 maintenance**".
- Hike (~2026-10, DW-Proton): "Anti-Cheat Software keeps flagging me after about 20-30min… after
  nearly 2 months of stability".
- BuckPrivate (~2026-05, Proton 10.0-3 + Lutris): "After the April QOL patch, you will only be able
  to play for a short while before NGS kicks you".
- Fae (~2026-05): "Works Great using DWProton… on GE Proton it crashes after a few minutes due to
  NGS — however I have not had that issue while launching through DWProton".
- Alice (~2026-09): works on Proton-CachyOS 11 with a **standard** kernel, but "under the **LTS
  kernel**, Nexon game security would kick me".
- AegisCat_ (~2026-07): 3 months clean on Lutris + Nexon Launcher; "the korean devs recently added
  DXVK as an official rendering option… they will not ban for this compatibility layer".
- GamingOnLinux NGS vendor table (2025-07-04): Blue Archive = works with Proton; MapleStory =
  broken. AreWeAntiCheatYet: The First Descendant (NGS+EAC) = Running. Sudden Attack Zero Point:
  BlackCipher **kernel driver** fails to initialise (0xC00001001) — the kernel half is a dead end
  under Wine for every report found.

Reading: the 15–30 min NGS kick is a **2026-wide, Linux-side NGS regression window** (April and
September 2026 changes), reported both on GE-Proton and DW-Proton, with kernel choice and runner
choice reported as variables. Our box is inside that window; nothing in our prefix is broken that
the reports do not also describe. *(inference)*

## 5. Hypotheses, ranked by what the evidence supports

> Superseded for hypothesis 1 by §10 (2026-12-05 14:59): the helper stage *did* complete and stayed alive for
> 12m29s, and the session was dropped anyway. The ranking below is from before that measurement.

1. **The BlackCipher helper stage does not complete (or does not stay alive) in our sessions**, so
   the shield reports an incomplete state to Nexon and the account/session is dropped at the next
   periodic check (10–25 min). Supports: CyderBits/msclassic define the helper process as the
   session-critical piece; our own `BlackCipher64.log` cannot be tied to the 23:18 session while
   `BlackXchg.log` and `BlackCall64.log`/`NGClient64.log` can; and rebecca's watchdog gives the
   mechanism for a quiet local kill (`ExitProcess 0xE0300000`).
2. **Wine's unanswered fingerprint/integrity queries (`\\.\Nsi` → `c00000cb`,
   `IOCTL_MOUNTMGR_QUERY_POINTS` → fixme, raw-disk opens → ACCESS_DENIED) push NGS's own
   obfuscated code through a bad pointer** — proven to happen here twice in one run, though caught
   by NGS's own handler. Whether the same happens inside `client.exe` later in a session is
   unmeasured; the same fault inside the client would look exactly like our death.
3. A runner-version variable (GE-Proton vs DW-Proton vs wine 10 vs a 11.10+ build carrying the
   ntdll frame-walk guard). Reports disagree; cheap to A/B.
4. Host-side variables reported by others: kernel flavour (standard vs LTS), group `disk` access for
   the fingerprint path, leftover BlackCipher from a previous session breaking the next init
   (`stop` now kills `.aes` processes for that reason).
5. **Ruled out for now**: msclassic's incomplete-service-baseline cause (we have 42 keys incl.
   `RpcSs`/`PlugPlay`); file integrity of the client (2 912/2 912 files matched Nexon's manifest in
   an earlier check); `RestartApp.exe` restarts (absent).

## 6. Tooling in `core/start_mabi.sh` now

- `runner [NAME|--list]` (added 2026-12-05) — lists every build under `~/Games/runners` with the wine/DXVK/vkd3d
  each ships, and picking one **saves it and re-pins this prefix's d3d + VC++ dlls in the same step**. It refuses
  while the prefix owns processes (overwriting a mapped d3d dll turns the session into a segfault that would then
  be blamed on the anti-cheat), and it warns rather than claiming success for a build that ships no DXVK.
  `--list` answers tab-separated for the page's Settings → *Wine build* dropdown.
- Resolution order, now identical in `start_mabi.sh`, `mabi-api.sh`, `mabi-launcher.sh` and
  `install_mabi_debian.sh`: `$MABI_RUNNER` → the saved `RUNNER=` setting → the prefix's `.mabi-runner` record →
  built-in default. Two defects had made the picker decorative: the marker outranked the saved choice, and
  `mabi-launcher.sh` exported `MABI_RUNNER` into the long-lived `busybox httpd`, so every page request re-used the
  build the window had booted with (measured: the picker wrote wine 10, the next request reported wine 11).
  `MABI_GAMEDIR` had the same staleness and is no longer exported either.
- `gpu show|hide|default` (added 2026-12-05) — writes `dxgi.hideNvidiaGpu` / `d3d9.hideNvidiaGpu` into the one
  DXVK config line, mirrored as a Settings dropdown. §8 says why that switch exists.
- `ngs [status|start|stop|run|keep|chain|dbg|install|stub|real]`
  - `status` — service state from `/proc` **and** `sc`, the registered `ImagePath`, the list of
    `.aes` helper processes, driver count.
  - `chain` — the §3 experiment: start the broker through the SCM *and* directly (cwd = the game's
    `BlackCipher` folder), watching every process this prefix gains at 0.2 s resolution, then print
    each module log's byte delta. A helper that never appears = the chain is broken.
  - `install` — Nexon's own `NGService.exe -install` (this is what fixed msclassic's chain; here it
    re-registered the service as `C:\windows\NGService.exe -service`).
  - `keep` — relaunch the broker every 5 s for a whole session (diagnostic only: msclassic shows the
    broker is *meant* to exit after handing off, and `stub`-style tricks are exactly what they reject).
  - `stub`/`real` — point `Services\NGS!ImagePath` at a copy of Wine's `winedevice.exe` named
    `NGService.exe`, or restore it. **Probe, not fix**: the real chain needs
    `WinVerifyTrust`+`CreateProcess` of the vendor helper, which a stand-in cannot do. Note the
    broker (`winedevice.exe`) does not stay alive either when started this way.
- `watch [EVERY [UNTIL]]` → `logs/ngs-watch-*.csv` (15 columns: epoch, launcher_s, game_s, procs,
  launcher_ui, game, launcher, shield, anticheat_bytes, other_prefix, **bc_mods** (anti-cheat images
  mapped in the client), **g_threads**, **g_tcp**, **g_sockets**, **aes_procs** (`.aes` helper
  processes)) **plus `logs/ngs-watch-*-detail.txt`**: one `bc_census` block per sample — the client's
  mapped non-system images, its handle inventory, its TCP sessions, its **child processes** (where
  the `.aes` helpers would appear), and every thread's `wchan`. All of it is `/proc` reading:
  invisible to the anti-cheat, unlike ptrace or a debugger (msclassic measured that native Linux
  ptrace breaks Wine's `GetThreadContext`; a Windows debugger inside the same Wine server was fine).
- `.aes` is now part of `GAME_PAT` matching, so `play`'s running-check, `status` and **`stop`**
  include the helper processes (Nexon: a leftover BlackCipher breaks the next NGS init).
- Verified after the last edits: `bash -n` clean; watcher with a fake client + fake
  `BlackCipher64.aes` child → 15 CSV fields, `aes_procs=1`, children block lists the helper;
  `ngs chain`/`install`/`status` runs above.

### Broker A/B across wine builds (measured 2026-12-05, `logs/ngs-seh-*.log`)

The only variable was the runner (`MABI_RUNNER=...`); the command was the registered image
`C:\windows\NGService.exe -service`, cwd the client's `appdata/BlackCipher`, `WINEDEBUG=-all,+seh`,
`timeout 25`. Lifetime was the same everywhere because the run ends on its own.

| wine build | runs | AV records (`code=c0000005`) | faults with non-canonical `rip` | other exceptions | lifetime |
|---|---|---|---|---|---|
| dwproton-11.0-17 (wine 11.0) | 3 | 8, 9, 9 | same as AV count | 5 (3×`40010006`, `4001000a`, `6ba`) | 14 s |
| GE-Proton11-16 (wine 11.0 GE) | 1 | 7 | 7 | 5 (same set) | 15 s |
| dwproton-10.0-26 (wine 10.0) | 3 | 0, 0, 0 | 0 | 5 (same set) | 13 s |

What it says: wine 10 reaches the *same* checkpoint (identical set of non-AV exceptions, same
lifetime) and never takes an access violation inside NGS; both wine 11 builds do, 3 of 3 and 1 of 1
reproduced. Every wine-11 AV reports a non-canonical `rip` (`ffff…`), so the context Wine hands to
NGS's own VEH is not a valid guest address — consistent with msclassic's observation that these AVs
are caught by NGS and the service continues, and inconsistent with a plain bad dereference. Either
way the fault is build-specific and the cheapest remaining variable that could touch the in-game
kick. `[INFERENCE]` that the in-game faults are the same ones — not measured in the client process.

Also measured: `NGService.exe` narrates itself through `OutputDebugString`, and Wine surfaces the
debug channel on its `+seh` channel, so `core/start_mabi.sh ngs dbg` prints it — the whole standalone
story is three lines:
`[NGS][00036] [SERVICE] Command : ...`, `[SERVICE] Service start`,
`[SERVICE] StartServiceRoutine : 0 (1063)`. 1063 is `ERROR_FAILED_SERVICE_CONTROLLER_CONNECT`:
started outside the SCM the dispatcher fails at once, which is the complete explanation for the
broker always exiting immediately (rc 5) in the direct-mode probes — that exit is *not* a Wine bug.
The debug channel must never be enabled while the game runs (debugger-facing; BlackCipher looks for
that class of thing, and msclassic measured native ptrace breaking Wine's `GetThreadContext`).

## 7. Next experiments (cheapest first)

0. **In progress, 2026-12-05 14:13** — baseline build (GE-Proton11-16, DXVK v3.2-11) with
   `dxgi.hideNvidiaGpu = False; d3d9.hideNvidiaGpu = False` (§8). Pass criterion for the config itself: no
   `Hiding actual GPU` line in `logs/session.log`. The question that matters: does the 10-25 min drop still
   happen? Recording to `logs/ngs-watch-20261205-141320.csv`.
1. **One real session with `watch` running** (it costs nothing during play) → the CSV answers
   hypothesis 1 directly: `aes_procs` for the whole session, `bc_mods`, and the death-minute
   `detail.txt` block (children, threads/wchan, sockets, BC log bytes freezing).
   `./start_mabi.sh watch 10 7200 & ./start_mabi.sh play`
2. `NGService.exe -uninstall` then `-install` from a clean state and compare which `ImagePath` the
   launcher's own repair leaves, then play with each (one variable per trial).
3. DONE (see the A/B table in §6): the broker's access violations are wine-11-only, and the runner
   choice is the live variable. **Next: A/B *play*, one variable — `core/start_mabi.sh runner
   dwproton-10.0-26-x86_64` (or Settings → *Wine build* in the launcher window; both save the choice and
   re-pin the prefix's d3d/VC++ dlls in the same step), then `./start_mabi.sh watch 10 7200 &
   ./start_mabi.sh play`, and compare CSV
   `game_s`/`aes_procs` against the dwproton-11.0-17 session. This also matches the ProtonDB reports
   where the runner choice alone changed NGS behaviour (GE-Proton kicked, DWProton did not).
4. Grant real disk access for the fingerprint path, then re-run `ngs chain` and look for
   `\\?\unix/dev/...` succeeding: `sudo usermod -aG disk <user>` (needs re-login), or per boot
   `sudo setfacl -m u:<user>:rw /dev/nvme0n1 /dev/nvme0n1p1 /dev/nvme0n1p2`. Also possible per the
   Raven device-passthrough notes: a `pfx/dosdevices/physicaldrive0 -> /dev/nvme0n1` symlink makes
   `\\.\PhysicalDrive0` open the real block device. Security trade-off; A/B only.
5. Kernel variable: this box runs a standard (non-LTS) 7.2.6 kernel already, matching the one
   report where LTS broke NGS — nothing to change, but note it when comparing reports.
6. If a helper *does* appear and still dies: compare our mapped image list against a known-good
   CrossOver list (CyderBits' `+loaddll` phase) to see which foreign modules (DXVK native d3d9/dxgi,
   nvofapi64, xalia) are in our scan target set.

## 8. 2026-12-05 daytime — DXVK answers with a different GPU than NVAPI

Raised while answering "which DXVK is best if we stay on wine 11": the version is the lesser variable, the
GPU identity is the bigger one.

- Every DXVK on this box (v3.2-11-ga541938e3, v3.1.1-198-g829e377, v2.7.1-564-ge3d3f69) carries the
  `Hiding actual GPU, reporting:` string **and `d3d9.hideNvidiaGpu` in `d3d9.dll` as well as `dxgi.dll`** —
  and the game client is D3D9, so the client itself can be on the receiving end.
- Upstream default is `Auto`; DXVK's own config reference says for DXGI it hides NVIDIA "unless NVAPI support
  is explicitly enabled through Proton", and on the D3D8/9 side only for games known to misbehave on NVIDIA.
Measured at 15:2x with `gpucheck` instead of reasoning about it — the build's own `xalia.exe` under
`DXVK_LOG_LEVEL=info` with the prefix idle (wine 10 + DXVK v3.2-11 pinned), each arm ~6 s:

| `DXVK_CONFIG` | what DXGI answers |
|---|---|
| `Auto` (hud + maxFrameRate only) | `Found device: NVIDIA GeForce RTX 2070 with Max-Q Design (NVIDIA 595.104.2)` — no hiding |
| `dxgi.hideNvidiaGpu = False; d3d9.hideNvidiaGpu = False` | identical to `Auto` |
| both `= True` (positive control) | `DXGI: Hiding actual GPU, reporting: vendor ID: 0x1002 / device ID: 0x73df` |

So with the environment scrubbed (`export_toggles` drops inherited `DXVK_*`/`PROTON_*`/`WINE*` before exporting
this project's own values), **`Auto` does not hide the GPU here**; the spoof appears only when something asks
for it. The 2026-12-03 sessions really did log `0x1002 / 0x73df` with no `dxvk.conf` anywhere, and the difference
between then and now is the inherited shell environment — `DXVK_ENABLE_NVAPI=1`, `DXVK_LOG_LEVEL=error`, and a
`DXVK_CONFIG` carrying the non-existent key `dxgi.hideNvidiaGpuInfo` — none of which is inherited any more.
`[INFERENCE]`: which of those caused the old hiding is not established, and it no longer matters.

The hypothesis itself is what matters, and it is closed: the full-chain session that got kicked at 12m29s had
`hideNvidiaGpu = False` read back out of its own `/proc/1676270/environ`, and `Auto` measures as no-hiding too,
so in every session that was kicked DXGI, D3D9 and NVAPI agreed on the real RTX 2070 Max-Q. There was no
two-identity mismatch to detect. `gpu show|hide` stays in the script as a control, `gpu default` is the
configured state.
- No `dxgi.hideNvidiaGpuInfo` string exists in any of those dlls (0 hits), so that key in the Lutris test
  config (`~/.var/app/net.lutris.Lutris/config/lutris/games/mabinogi-lutris-test.yml`) was a silent no-op:
  the experiment it looks like it configured never changed anything.
- Tooling: `core/start_mabi.sh gpu show|hide|default` and the Settings dropdown. Pass criterion after a
  session: `grep -c 'Hiding actual GPU' logs/session.log` — 0 with `show`, ≥1 with `hide`.
- First A/B run: 14:13:20, baseline GE-Proton11-16 with `gpu show`, recorder `logs/ngs-watch-20261205-141320.csv`.

The wine-10 play attempt this morning was lost to a contaminated run: my launcher tree came up at 14:04:56
(pid 1575350…) and a **second** launcher tree at 14:05:38 (pid 1591283…) in the same prefix, so two sessions
overlapped — the multi-instance pattern NGS itself reads. The client died at 67 s and nothing is provable from
it. Two things are salvageable from those 109 s (`logs/ngs-watch-20261205-140518{.csv,-1.txt,-detail.txt}`):

- `aes_procs=1` while the first tree's `appdata\client.exe` was up — the first `.aes` helper process ever seen
  on this box (CyderBits' healthy-session signature, §4). Never yet observed across a whole session.
- `appdata\client.exe` can appear about 1 s after the launcher with no click at all, which is how one `play`
  produced a client that fast; two trees therefore mean two clients.

### Which DXVK, if we stay on wine 11

| build | wine | DXVK (`files/lib/wine/dxvk`) | vkd3d-proton (answers `d3d12.dll`) | upstream vkd3d | note |
|---|---|---|---|---|---|
| GE-Proton11-16-x86_64 — default; what the prefix pins hold | 11.0 Staging | v3.2-11-ga541938e3 | vkd3d-1.1-5788-g020fc9441 (the session log prints `v3.1-102-g020fc9441-GE-Proton`, same commit) | vkd3d-2.2-59 | newest on this box; renders the launcher, has held 10-25 min sessions |
| dwproton-11.0-17-x86_64 | 11.0 CachyOS | v3.1.1-198-g829e377 | vkd3d-1.1-5718-gdb5628e | vkd3d-2.1-225 | one branch behind |
| dwproton-10.0-26-x86_64 | 10.0 CachyOS | v2.7.1-564-ge3d3f69 | vkd3d-1.1-5180-g7373c84 | vkd3d-1.19-139 | two majors older, pre-3.0 D3D9 work; why a wine-10 A/B is not single-variable |

Two corrections that table forced out of the tooling: `runner` used to print the **upstream** vkd3d number
under a vkd3d-proton label (`files/lib/vkd3d/version`), now `vkd3d_ver()` reads
`files/lib/wine/vkd3d-proton/version` and both call sites say `vkd3d-proton`. And the 14:13 session's pins were
checked rather than assumed: `play` re-pinned `d3d9`, `dxgi`, `d3d11` in **both** arch trees byte-identical to
GE-Proton11-16's files (mtime 14:13:27, `cmp` clean on all six), so the GPU A/B really is single-variable.
Caveat on the pass criterion: `logs/session.log` only carries GPU-layer output for processes whose stderr this
script owns, and this launcher tree logged vkd3d-proton init but no DXVK lines at all — so a clean
`grep -c 'Hiding actual GPU'` proves the setting reached the processes we capture, not that the client agreed.
The client's own GPU string still needs an in-game read (DXVK HUD `devinfo`) or its log location.

Read: keep **v3.2-11 (GE-Proton11-16)** — newest GPU side verified here, and the community Lutris config pins
the same build (`dxvk_version: ge-proton11-16`). Don't chase older DXVK releases for the NGS problem: no
version change has ever moved the kick, and if a wine-10 session ever wins, de-confound by hand-pinning v3.2's
d3d dlls into that prefix rather than accepting 2.7.1.

### The launcher is not crashing: it is sitting on a rejected auto-login

- Its own Electron breadcrumbs (`pfx/drive_c/users/steamuser/AppData/Roaming/NexonLauncher/sentry/scope_v2.json`)
  end with `POST https://www.nexon.com/api/account/v1/login/launcher/autologin` → **HTTP 400** at 14:13:41, then
  `app.browser-window-focus`, then one more `app.gpu-info-update` at 14:15:40 — and nothing else for 15 minutes
  while the watcher held `launcher=8`, `game=-1`. Sentry logged no exception and no `render-process-gone`: this is
  a login wall, not a crash. Read that file first whenever "the launcher comes up and then nothing happens"; it
  separates "Nexon said no" from "the renderer died" with no debugger involved.
- The window side agrees: `Nexon Global Launcher` is `IsViewable` at 1024x648 and focused, and the 800x300
  `NexonLauncher` splash is unmapped, i.e. start-up finished. (A root-window `x11grab` of this desktop came back
  pure black with no panel in it — Mutter composites and the root pixmap is stale, so that capture proves
  nothing. Don't chase it.)

### The shell leaks a whole Proton environment into every session

`printenv` in the terminal these sessions get started from holds variables nothing in this project wrote:
`DXVK_CONFIG` (carrying `dxgi.hideNvidiaGpuInfo`, a key that does not exist), `DXVK_ENABLE_NVAPI=1`,
`DXVK_LOG_LEVEL=error`, `PROTON_DXVK_D3D8=1`, `WINEESYNC=1`, `WINEDEBUG=-all`, `WINEDLLOVERRIDES`,
`WINEPREFIX`, `PROTON=…`. Three real consequences: `DXVK_ENABLE_NVAPI` is exactly the switch DXVK's `Auto`
GPU-spoof rule keys on, `WINEESYNC=1` asks Wine for esync on a box that has ntsync, and `DXVK_LOG_LEVEL=error`
is why `Hiding actual GPU` stopped appearing in `logs/session.log` — which silently voided the log-based pass
criterion. `export_toggles` now scrubs `DXVK_ PROTON_ WINE_ VK_ __VK_ __GLX_ __NV_` from the inherited
environment before exporting this project's own values, and keeps a `WINEDEBUG=+…` typed on the command line as
an escape hatch. New `gpucheck` answers the spoofing question directly instead of hoping a session log shows it:
it runs the runner's `xalia.exe` (the process whose DXVK header every readable session log has carried, and which
maps `system32/dxgi.dll`) under `DXVK_LOG_LEVEL=info`, and refuses while a session is up — verified, it listed the
9 live pids and stopped.
- Column check on the §8 `aes_procs` claim, because the CSV has 15 fields and it is the last one: the 14:05 run
  holds `aes_procs=1` **and** `bc_mods=2` for the whole life of `appdata\client.exe` (rows at 1, 14, 27, 42, 56 s)
  and drops both to 0 when it dies at 67 s. The live launcher-only session has `aes_procs=0` in all 49 rows, as
  expected with no client. So the `.aes` helper and two BlackCipher-mapped modules appear exactly while a client
  exists — the closest thing to CyderBits' healthy signature this box has produced.

## 9. Unknowns that decide the endgame

- Whether the server needs a *signed handshake* from the shield (kernel-driver-backed) or only the
  user-mode helper's report. If the former, no Wine-side arrangement can work and the answer is a
  Windows host/VM with the driver — every "kernel driver fails to initialize" report points there.
- The exact BlackCipher pipe name/session for Mabinogi (rebecca: `<random>true</random>`, so names
  are per-session; the `detail.txt` handle/`ss` inventory is how we catch it).
- Whether `client.exe` ever exits with `0xE0300000` (rebecca's watchdog status). Not observable from
  the host without ptrace; the closest proxies are the BC log byte freeze at the death second, the
  launcher surviving while the client dies, and the thread `wchan` blocks in the last sample.

## 10. 2026-12-05 14:47-14:59 — the first session with the whole chain up, and it was still kicked

The GPU A/B session: baseline GE-Proton11-16 (DXVK v3.2-11) with `dxgi.hideNvidiaGpu = False` and
`d3d9.hideNvidiaGpu = False`. Not assumed: both keys were read back from the **client's own**
`/proc/1676270/environ`, and that process maps the pinned `system32/d3d9.dll` + `dxgi.dll`.

| time | event | source |
|---|---|---|
| 14:13:41 | launcher `autologin` → HTTP 400, sat on the login wall for 33 min | `sentry/scope_v2.json` breadcrumbs |
| 14:46:59 | `ui.click div.ownedBt > button.mainBt.playBt` | same |
| 14:47:00 | `POST /api/passport/v2/passport` 200, then `Launch command: C:\Nexon\Library\mabinogi\appdata\client.exe code:1622 verstr:248 ver:248 locale:USA env:Regular … logip:35.162.171.43 logport:11000 chatip:54.214.176.167 chatport:8002 -NXAL /P:<REDACTED-login-token><token> -bgloader`, `app launched: 10200` | same |
| 14:47:10 | `BlackXchg.log` written (the handshake) and never touched again after that | BC dir mtimes |
| 14:47→14:59 | watcher steady: `aes_procs=1` (`BlackCipher64.aes`, pid 1677136, alive the whole 12m19s), `bc_mods=2`, `g_threads=68`, `g_tcp=5`; chat socket to `54.214.176.167:8002` `ESTAB` in every sample | `ngs-watch-20261205-141320.csv`, `-detail.txt` |
| 14:59:22.77 | `BlackCall64.log` and `NGClient64.log` both written | `…-145104-1.txt` |
| 14:59:24.98 | `BlackCipher64.log` written | same |
| 14:59:31 | client gone after **753 s** of play; launcher and xalia survive; sockets still `ESTAB` in the last sample; no `.dmp` anywhere on the prefix | watcher, `find -iname '*.dmp'` |
| 14:59:53 | launcher reports the ended session to `nxl.log.nexon.io` and `api/nxlog` | breadcrumbs |
| on screen | `Server cannot be reached.` / `You have been kicked by Nexon Game Security for suspicious game or client behavior.` over the client's own login window, which it fell back to | user screenshot |

What that kills:

- **§5 hypothesis 1 — the helper stage does not complete — is false.** For the first time on this box the
  `.aes` helper lived for the entire session with two BlackCipher-mapped modules in the client, and the drop
  still landed. The healthy-looking chain is not sufficient.
- **The GPU-identity mismatch is not the trigger.** With both hide keys explicitly `False`, verified inside the
  client, the drop came at 12m29s — the same band as the default/Auto sessions (10m41s and 24m58s).
  `gpu show|hide` stays as a control, but it is not the variable.
- **It was not a dropped connection.** The chat socket was still `ESTAB` in the final sample, no CrashReporter
  dump exists, and the client returned to its own login UI with the NGS text: it was told, then exited itself,
  ~9 s after the BC logs were last written.

Kick clock: 10m41s, 12m29s, 24m58s — no fixed interval, so a periodic check whose *content* decides, not its timing.

Still different from a reported-working session, best-supported first:

1. **No NGS service and no kernel driver, in every session** (`NGS service: not running`; the SCM hand-off makes
   the host exit, §3). Tonight proves the user-mode helper alone does not substitute for it.
2. **What the fingerprint stage cannot open.** Tonight's `detail.txt` shows Wine's `\\?\unix/...` module paths and
   `/dev/nvidia*`, but nothing that proves a *failed* open. Answer it without ptrace — attaching strace to a
   BC-protected process is itself a debugger signature and could cause the kick:
   `WINEDEBUG=-all,+file ./start_mabi.sh play`, then grep for failed opens of `\\.\PhysicalDrive*`, other `\\.\`
   devices, and service pipes.
3. Foreign-module scan hits (`x86_64-unix/ntdll.so`, `win32u.so`, `winex11.so`, `winepulse`/`winealsa`, DXVK's
   `d3d9`/`dxgi`) — CrossOver sessions carry the same set, so this only matters as part of a composite.

Dead end, so nobody re-tries it: the BC logs are not single-byte or fixed-period XOR — sweeping all single bytes
and key lengths 1-16 over the last 20 KB of `BlackCipher64.log`, `BlackCall64.log`, `NGClient64.log` and
`BlackXchg.log` produced no ASCII candidate. What the client reported has to come from the client-side channel or
the server's answer, not these files.

Method note: this run still carried the leaked `DXVK_ENABLE_NVAPI=1` / `DXVK_LOG_LEVEL=error` (the launcher was
started before `export_toggles` began scrubbing). The next run is the first with a fully owned environment:
`gpucheck` both ways first, then one controlled play.

## 11. 2026-12-05 15:23-17:00 — wine 10 with the GPU side pinned: four times the fuse, same kick

`gpupin` (§8) is what made this A/B possible: the wine build changed and the GPU side did not. Same prefix,
same launcher install, same 16 GB client, same account, same launcher switches, same `DXVK_CONFIG` (hud fps +
144 cap, GPU reporting left at DXVK's own Auto).

| | this run | the §10 run kicked at 12m29s |
|---|---|---|
| wine | `dwproton-10.0-26-x86_64` (wine-10.0 CachyOS) — `WINELOADER=` read out of the client's own `/proc/1950761/environ` | GE-Proton11-16 (wine-11.0 Staging) |
| GPU dlls | `system32/d3d9.dll` + `dxgi.dll` mapped by the client, md5 `e1ecbe81…`, identical to GE-Proton11-16's DXVK v3.2-11 (`gpupin`) | same build, same md5 |
| VC++ | dwproton-10's own copies, `ucrtbase` md5-matched in `status` | GE's copies |
| inherited environment | scrubbed: no `DXVK_ENABLE_NVAPI`, no `WINEESYNC`, no `DXVK_LOG_LEVEL`, no stale `DXVK_CONFIG` in the client's environ | all three leaked (§10 method note) |
| NGS service | not running (SCM hand-off, §3) | not running |
| BC chain | `aes_procs=1` (`BlackCipher64.aes`), `bc_mods=2`, client threads 66-67 — the same in all 258 samples | same signature |

| time | event | source |
|---|---|---|
| 15:23:33 | watcher starts, 10 s period | `ngs-watch-20261205-152333.csv` |
| 15:24:3x | `client.exe` pid 1950761, `code:1622 verstr:248 ver:248 locale:USA env:Regular` | watcher, launcher cmdline |
| 16:04:53 | `BlackCipher64.log` written — BC's periodic reporting still running 40 min in, no consequence | BC dir mtimes |
| 16:22:48 | `BlackCipher64.log` written again, 58 min in | same |
| 17:00:03→17:00:22 | the game socket (`35.160.179.201:11021`) and the chat socket (`54.214.176.167:8002`) both gone; `g_tcp` 3 → 2, client threads 66 → 65 | `ngs-watch-20261205-162410.csv` |
| ~17:00:4x | the same two dialogs as §10 on the client's own login window: "Server cannot be reached." / "You have been kicked by Nexon Game Security for suspicious game or client behavior." | user screenshot |
| 17:01:05 | `BlackCipher64.log` written ~45 s *after* the sockets died | BC dir mtimes |
| 17:01:39 | client process still alive at that modal (pid 1950761, 5810 s, RSS 5.6 GB), `aes=1`, `bc_mods=2`; two sockets left (443 and the log endpoint `35.166.21.177:8913`); no `.dmp` | watcher, `ps`, `ss`, `find` |

Kick at **95m30s** of client uptime (client started 15:24:48, session dropped between 17:00:03 and 17:00:22).
Every kick on this box is now 10m41s, 12m29s, 24m58s (wine 11) and 95m30s (wine 10): wine 10 did **not**
remove the kick, it pushed it out roughly four times. Right up to the drop the chain looked exactly like §10's
— `aes=1`, `bc_mods=2`, 65-66 client threads, no helper loss, no dump — and it again began with the game and
chat sockets vanishing. Two differences from §10 worth recording: BC wrote *after* the event rather than
freezing ~9 s before it, and the client stayed alive at the modal instead of exiting.

What this changes:

1. **No fix, a longer fuse.** Wine 10 with the GPU side pinned survives every previously recorded kick point
   and then receives the same one. `dwproton-10.0-26` + `gpupin GE-Proton11-16` stays the shipped default as
   the configuration with the longest measured sessions, and every place that implied it got past the kick
   now says kicked at 95m30s (README, `core/README.md`, both script headers).
2. **Two variables moved between §10 and §11**, so the 4× was not yet attributable to the wine build: §10 also
   carried the leaked `WINEESYNC=1` / `DXVK_ENABLE_NVAPI=1` / `DXVK_LOG_LEVEL=error` / stale `DXVK_CONFIG`. §12
   settles it: with the environment scrubbed, wine 11 was kicked **sooner**, not later.
3. The kick is still best described as *server-side revocation*: sockets cut first, chain otherwise intact,
   no crash artifact, BC reporting afterwards. Nothing local died.
4. Whether the in-client exception records (`WINEDEBUG=-all,+seh`) match the non-canonical-rip access
   violations the standalone broker takes on wine 11 (§6): tested in §12. They do not.

Closing detail at 17:08:32, 7½ min after the kick: the whole tree went down in one sample — launcher, runtime,
utility, `xalia.exe`, `BlackCall64.aes` and both BC module mods all zero, `thr=0`, `tcp=0` — with
`BlackCipher64.log` written at 17:08:25 as BC's teardown report and still no `.dmp` and no
`CrashReporter.ini`. On wine 10 the kick therefore leaves a *living* client sitting at the modal until the user
closes it (process lifetime 1h43m28s, playable session 95m30s), where §10's wine-11 client closed itself ~9 s
after its BC logs froze. Recorder note for the next run: the watcher's `-1.txt` snapshot is header-only,
because by the time it fires the client's `/proc` maps are already gone; the module map is in the
`-detail.txt` written at the previous interval.

## 12. 2026-12-05 17:18-18:31 — the control: wine 11 with the environment scrubbed, kicked *sooner*

One variable moved from §11: `runner GE-Proton11-16-x86_64` puts wine 11 (GE-Proton11-16 Staging) back in
charge, the GPU side staying md5-pinned to that same build's copies, and this time the environment came from a
clean shell. Read off the launched process rather than assumed (`/proc/<pid>/environ`):
`DXVK_CONFIG=dxvk.maxFrameRate = 144; dxvk.hud = fps`, `DXVK_FILTER_DEVICE_NAME=NVIDIA`,
`DXVK_STATE_CACHE_PATH=…/GLCache`, `PROTON_USE_XALIA=1`, PRIME offload to the dGPU, `WINEDEBUG=-all,+seh` —
and **no** `WINEESYNC`, **no** `DXVK_ENABLE_NVAPI`, **no** `DXVK_LOG_LEVEL`, **no** `dxgi.hideNvidiaGpu`. That
last one matters on its own: when it was set (from the Lutris profile, §7/§10) DXVK reported
`vendor ID 0x1002 / device ID 0x73df` — an AMD identity on an NVIDIA card, with NVAPI and the driver still
saying NVIDIA. It is now out of every launch path, and `grep 'Hiding actual GPU' logs/session.log` is 0 hits
for every run since. Account: a spare character (`sashjin`), not the §10/§11 one.

| time | event | source |
|---|---|---|
| 17:18:41 | `play` under wine 11 | session start |
| 17:20:53 | `client.exe` pid 2925397 | watcher, `ps -o lstart` |
| 17:23:07 | world entered: game `35.160.179.201:11021` (fd 735) and chat `54.214.176.167:8002` (fd 621) established — the same two endpoints as §11 | 2 s endpoint log |
| 17:29:02 | both endpoints still `ESTAB` | endpoint log |
| **17:29:05** | game fd 735 gone; chat fd 621 gone in the next sample | endpoint log |
| 17:29:17 / 17:30:16 | watcher `g_tcp` 4 → 3 → 2, with `aes=1`, `bc_mods=2`, 67 threads before, during and after | CSV |
| 18:31:11-13 | BC's three logs written at teardown, when the tree was closed; no `.dmp`, no `CrashReporter.ini` | mtimes, `find` |

**Kick: 5m56s of play (17:23:07 → 17:29:05), 8m10s of client uptime.** All recorded kicks now:

| wine | environment | play time to the kick |
|---|---|---|
| 11 (GE-Proton11-16) | leaked Lutris env (`WINEESYNC=1`, nvapi, `hideNvidiaGpu`) | 10m41s |
| 11 | leaked Lutris env, full chain | 12m29s |
| 11 | leaked Lutris env | 24m58s |
| 11 | **scrubbed** | **5m56s** |
| 10 (dwproton-10.0-26) | scrubbed | **95m30s** |

What that decides:

1. **The wine build is the variable, not the environment.** Scrubbing made wine 11 *worse* (5m56s against a
   10-25 min band), so `WINEESYNC=1` next to ntsync was never saving anything, and wine 10's 95m30s is not an
   environment artifact. One sample per row, but the spread is 16× and the direction is consistent.
2. Wine 11 clusters in 6-25 min however it is configured; wine 10 has not been kicked in under an hour. Two
   runs still owed: wine 10 on the *same spare account* (rules out the account), and wine 11 without `+seh`
   (removes tonight's tracing confound).
3. **§6's access-violation link is dead for the client.** 40.5 MB of `+seh` trace over the session, `err:seh`
   count **0** — no unhandled exception in the client at all, and the kick landed anyway. The non-canonical-rip
   violations remain what §6 measured: an artefact of the standalone `NGService.exe` broker probe.
4. The same signature a fourth time: game and chat sockets cut within ~3 s of each other, chain intact before
   and after, no local process dying, BC writing only at teardown. The client again sat at the modal (17:29 →
   closed at 18:31) rather than exiting by itself.
5. Measurement note: `+seh` is not a free observer. The trace is front-loaded (30 MB in the first four minutes,
   mostly startup unwinding, 40.5 MB for the whole 73-minute session), and unwinding every exception costs CPU
   in a session whose length is the quantity being measured. Leave it off for kick-timing experiments.

Recorder upgrades that came out of this run, now inside `start_mabi.sh watch`: a `g_peers` column naming every
endpoint as `local>peer`, and a 2 s endpoint log in the same stem (`$out-sockets.txt`) — that is what pinned
this drop to 3 s instead of §11's 19 s window. `$out-$snaps-census.txt` now keeps the last live
module/endpoint census, because a snapshot fired after `client.exe` is gone reads an empty `/proc`.

The wine 10 vs 11 difference was chased to a mechanism, and the mechanism turned out to be a **build
fingerprint rather than a lever**. Three probes, the first two needing no login:

1. **Inside `client.exe`** — the watcher's own censuses (`bc_census` maps only the client):

| mapped only in the wine-11 client | mapped only in the wine-10 client |
|---|---|
| `kerberos.so/.dll`, `msv1_0.so/.dll`, `cryptbase.dll`, `cfgmgr32.dll`, `winealsa.so`, `libasound.so` | `mlang.dll`, `oleacc.dll`, `wineopenxr.dll` |

   Every wine-11 extra is mapped **9 s after the client starts**; across the whole 95-minute wine-10 session
   they are **never** mapped. Identical on both sides: `BlackCall64.aes`, `NGClient64.aes`, `dbghelp`, `ntdll`,
   `secur32`, `ws2_32`, `winhttp`.
2. **Inside Nexon's own anti-cheat host** — `NGService.exe -service`, the §6 probe: under GE-Proton11-16 it maps
   `cfgmgr32.dll` and `cryptbase.dll`; under dwproton-10.0-26 the same host maps **neither**. That looked like the
   anti-cheat taking a different code path.
3. **Inside ordinary Electron, anti-cheat absent** — the decisive control: launch the launcher only, no login, and
   read the eight launcher processes (`CrBrowserMain`, `CrGpuMain`, `CrUtilityMain`, four `CrRendererMain`,
   `nexon_runtime.e`). Under wine 11 **every one** of them maps `cryptbase.dll`, `kerberos`, `msv1_0` and
   `cfgmgr32` (`CrBrowserMain` also `winealsa`/`libasound`); under wine 10 **all eight map none of them**. Plain
   Chromium, no Nexon anti-cheat code involved.

So the delta is Wine's own internals, not the anti-cheat choosing to look: wine 11 satisfies
`advapi32!SystemFunction036` from a separate `cryptbase.dll` (wine 10 has it inside `advapi32`), pulls
`msv1_0`/`kerberos` into every process that touches SSPI `Negotiate`, pulls `cfgmgr32` everywhere, and defaults
to the `winealsa` audio backend. Those mappings are what BlackCipher sees, which is a plausible reason the two
builds get different verdicts — but they are **not manipulable**:

- `MABI_DLLOVERRIDES='cryptbase='` does not emulate wine 10. It aborts the anti-cheat host outright:
  `wine: Call from 00006FFFFFF5DC80 to unimplemented function advapi32.dll.SystemFunction036, aborting`,
  repeated (809 such lines before it was killed). A crashed AC host is the worst thing to hand a session.
- Laying `cryptbase.dll` into a wine-10 prefix changes nothing, because wine 10 never looks for it: the symbol
  is inside `advapi32` there. The inverse test is inert, so the two-sided causal test cannot be run this way.

What survived at the time was a correlation: wine 10 ≈ 95 min, wine 11 ≈ 6-25 min, four runs, one build
difference. **§13 falsified it 28 minutes later** — wine 10 with the fingerprint still absent kicked at 27m58s,
inside wine 11's band. The fingerprint column and the `HKLM\Software\Wine\Drivers\Audio = winepulse.drv` setting
(the value was absent, so each build chose its own backend) both stay: the first as an early-warning counter, the
second because it removes a host-visible difference configuration can actually control. What no longer stands is
the claim that the build moves the clock.

## 13. 2026-12-05 19:32-20:01 — wine 10 kicked at 27m58s: the build hypothesis loses its margin

The first run intended to break the account confound went to the same account again (`Sashjin@mabius6`: the
session wrote `Cache/Sashjin@mabius6.tmp` and `Settings/custom.minimap.mabius6.Sashjin`), so what it did instead
was break the build story.

Shipped pairing, nothing hand-tweaked: `dwproton-10.0-26` (wine-10.0 CachyOS) with the GPU dlls md5-pinned to
`GE-Proton11-16`, environment scrubbed by `export_toggles`, `cap 144`, `hud on`, GPU reporting at DXVK default,
`Audio = winepulse.drv` in the registry. Recorder: `watch 15 7200`, 89 samples, plus the 2 s endpoint log
(12 042 samples) and the census at the moment the client disappears.

- **Client uptime at the kick: 1678 s = 27m58s** (launcher up 19:32:47, client gone 20:00:45). The launcher
  survived with 7-8 processes; a client-only exit, as in every previous kick.
- Anti-cheat files jumped at the kick exactly as before: `BlackCipher64.log` 219 060 B at 20:00:41.89,
  `BlackCall64.log` 208 268 B and `NGClient64.log` 51 784 B at 20:00:39.85, `BlackXchg.log` untouched since
  19:32:24. Nothing else in the prefix was written at that second.
- **`g_surfaces` = 0 in all 89 samples, no spike.** The wine-10 fingerprint (no `cryptbase`, no
  `kerberos`/`msv1_0`, no `cfgmgr32`, no `winealsa`) held for the whole session — the same mapping state as the
  95m30s run — and the session still ended in a third of the time. The anti-cheat also loaded nothing new at
  the verdict.

| wine build (GPU dlls pinned to GE-Proton11-16 throughout) | client uptime at the kick |
|---|---|
| wine 11 (GE-Proton11-16) | 5m56s, 10m41s, 12m29s, 24m58s |
| wine 10 (dwproton-10.0-26) | **27m58s**, 95m30s |

24m58s and 27m58s are neighbours. With n=4 and n=2, all six sessions on one account, the two ranges overlap and
there is no effect left to attribute to the build: the pairing is now a tie-breaker, not a finding, and the
script headers and both READMEs have been corrected to say so.

What has still never been varied: **the account** (one account, six sessions, several of them on the same day)
and **behaviour inside the session** (macros on throughout). The escalating-per-account idea floated above is
**refuted by §14**: re-entering 112 s after the first kick gave a *longer* session, not a shorter one. Ranked
next experiments: a second account, either build, as the single cleanest axis; macros off on the same account;
and more wine-10 samples, because n=2 has never supported anything.

Unrelated but recorded: the client's census at the kick showed seven `dxvk-shader-*` threads still compiling,
and `GLCache` is empty after every session — a client killed by the kick never flushes DXVK's pipeline cache, so
each session starts cold. That is the best explanation for the micro-stutter noticed on this run, and it is
separate from the kick.

## 14. 2026-12-05 20:02-20:46 — re-entry on the same launcher: 43m21s, and the two builds separate again

Same launcher process (up 4405 s across both), re-entered 112 s after the first kick, so the only thing that
changed between the two sessions was the login itself — same prefix, same pairing, same toggles, same account
(`Sashjin@mabius6`), same day.

- **Client 20:02:51 → 20:46:12 = 2601 s = 43m21s.** `BlackXchg.log` written at 20:02:48 (the fresh handshake),
  then `BlackCipher64.log` 242 508 B at 20:46:10.36, `BlackCall64.log` 230 912 B and `NGClient64.log` 57 284 B
  at 20:46:08.64 — the same three logs, both kicks.
- Launcher survived again; client-only exit; no dump. `g_surfaces` = 0 in **all 233 game-up samples** (240 in
  the run) of the recorder, so neither verdict coincided with anything new being mapped.

All seven logged kicks, GPU dlls pinned to GE-Proton11-16 in every one:

| wine build | client uptime at the kick |
|---|---|
| wine 11 (GE-Proton11-16) | 5m56s, 10m41s, 12m29s, 24m58s |
| wine 10 (dwproton-10.0-26) | 27m58s, **43m21s**, 95m30s |

The two sets no longer touch: wine 10's shortest (27m58s) is 3m29s longer than wine 11's longest (24m58s). A
perfectly separated Mann-Whitney U on 3 vs 4 samples is U=0, one-sided exact p = 1/35 ≈ 0.03 — weak, and worth
far less than it looks because all seven runs are one account, several on the same day, and the builds have
never been alternated in a controlled order. It is enough to keep `dwproton-10.0-26` as the default pairing and
not enough to call the wine build an explanation. Both shipped claims are now stated that way.

What the two sessions do say, together: session length is not monotonically shrinking on one account (27m58s
then 43m21s), so "the account gets watched harder each login" is not supported by these two points; and the
`g_surfaces` fingerprint stays flat across two verdicts, so whatever decides the verdict is not reading a
module list that changes mid-session.

Next, in order of what would actually move the inference: (1) one session on a **different account** with the
same build, (2) **macros off** on this account, (3) alternate builds across days so the build axis has
independent samples rather than a same-evening cluster.

## 15. 2026-12-05 20:5x — what this box actually reports as a "Windows machine"

Prompted by Nexon's standing "we will not support Linux or VMs": read the machine facts an anti-cheat would
collect, registry and tool level, with no game session running.

**Real hardware — no VM tell anywhere.** `HKLM\HARDWARE\DESCRIPTION\System\BIOS` (Wine fills it from sysfs DMI)
reports `SystemManufacturer = Intel(R) Client Systems`, `SystemProductName = LAPQC71B`,
`SystemSKU = BQC71BUBU6000`, `BIOSVersion = QCCFL357.0140.2021.0812.1143`, `BaseBoardProduct = LAPQC71B`;
`CentralProcessor\0` reports the actual `i7-9750H` under `GenuineIntel`; `Windows NT\CurrentVersion` says
`Windows 10 Pro`, `CurrentBuild 19045`, `DisplayVersion 21H1`, `ProductId 00330-50000-00000-AAOEM` (Microsoft's
stock OEM-image key). Nothing here reads as QEMU, VirtualBox or Hyper-V.

**The tells are Wine tells, not VM tells:**

- `HKLM\SOFTWARE\Wine` and `HKCU\SOFTWARE\Wine` exist and **must** exist — `Drivers\Audio = winepulse.drv` lives
  in the first. No registry edit hides Wine from anything that can enumerate `HKLM`.
- The WMI/CIM stack is absent (`wmic bios get serialnumber` → command not recognized), `fsutil` is a stub that
  answers only `hardlink`, `getmac` is absent. A real 19045 install has all three, and nothing in Wine
  implements them.
- `vol c:` → volume serial `4300-0000`, no label: Wine's synthetic msdos device serial, where a real install has
  a random one.
- `RegisteredOwner` blank, and `InstallDate` was `0x4be5019a` — **2009-12-05 on a build-19045 image**, a
  17-year-old install of a 4-year-old build. That is an internal inconsistency, not a Linux tell.

**Changed, values only (no hooks, no patched dlls, nothing the anti-cheat executes):** `InstallDate` →
`0x6b132e61` (2026-12-04 16:19, the prefix's real creation time), and
`HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\OEMInformation` `Manufacturer = Intel(R) Client Systems` /
`Model = LAPQC71B`, matching the strings the firmware already reports. `InstallTime` was tried as REG_QWORD and
Wine's `reg` cannot store that type (it read back `(null)`), so the value was deleted instead of left as a new
anomaly. This is one named variable for the next session, not a scattering of tweaks.

**Deliberately untouched:** the `Wine` keys, and every code-level answer the anti-cheat asks —
`GetSystemFirmwareTable('RSMD')`, `NtQuerySystemInformation(SystemFirmwareInformation)`,
`IOCTL_STORAGE_QUERY_PROPERTY`. Measuring what Wine returns for those needs a Windows-side probe binary, which
needs `gcc-mingw-w64-x86-64` (one apt line, needs sudo). *Writing* answers for them means shipping our own
responses to the anti-cheat's system queries — a different signal class from running under Wine, and the one
most likely to turn a kick into an account decision rather than a session ending.

What the shape of the data already says about the "it detects Linux/VMs" theory: the handshake succeeds every
time (`BlackXchg.log` written at each entry) and play begins, so the platform gate is not what ends the session.
The verdict arrives minutes later and moves by an hour between sessions on one build. Machine-identity spoofing
can only matter if the *delay itself* is scored from host facts — which is exactly the question a probe binary
answers, before any of it is spoofed.

## 16. 2026-12-07 22:47-23:12 — h1 kicked at 22m44s: the build's clean record ends

`core/start_mabi.sh play` on `~/Games/mabinogi` at 22:47, `client.exe` (pid 2592388) up at **22:49:31**, gone at
**23:12:15** = **1364 s = 22m44s**. Measured by a read-only watcher (`pgrep -x client.exe` every 5 s) that never
signalled the game; nothing in the prefix was touched during the session.

Config, read off the live process rather than from the scripts:

- `readlink /proc/<client>/exe` → `runners/wine-12.0rc1-h1/files/lib/wine/x86_64-unix/wine-preloader`
- `WINEDLLOVERRIDES=winemenubuilder.exe=d;d3d9,d3d11,d3d10core,dxgi,d3d8,d3dx9_43=n`, `DXVK_FILTER_DEVICE_NAME=NVIDIA`
- `mabi.env`: `dxvk.hud = fps,frametimes; dxgi.maxFrameLatency = 2; dxvk.maxFrameRate = 48`
- no `MABI_NO_IDENTITY` in the environment, so the generated identity (see §15) was active; no `xalia.exe` (h1
  carries no Proton extensions)

Kick signature, same as §13/§14 — client-only exit, no dump, and the three anti-cheat logs written inside the
last five seconds:

| file | size | mtime |
|---|---|---|
| `appdata/BlackCipher/BlackXchg.log` | 54 076 | 22:48:57 (the entry handshake) |
| `appdata/BlackCipher/BlackCall64.log` | 532 576 | 23:12:10 |
| `appdata/BlackCipher/NGClient64.log` | 141 996 | 23:12:10 |
| `appdata/BlackCipher/BlackCipher64.log` | 563 712 | 23:12:12 |

The launcher process tree (bootstrap, main, gpu-process, network service, renderer) was still up in the next
sample after the client vanished, and no `.dmp` appeared under `appdata/`. Also note for future forensics: this
prefix keeps the anti-cheat logs at `pfx/drive_c/Nexon/Library/mabinogi/appdata/BlackCipher/` — the
`client/patch/NGS.log` path used in the earlier sections belongs to the old `mabi-t5` / lutris layout and does
not exist here.

All h1 sessions, so far: **22m44s (kicked, verdict burst)**, ~30m (ended at character select), 1h55m, 2h36m,
4h49m28s (no verdict burst). Against wine 10 (27m58s, 43m21s, 95m30s) and wine 11 (5m56s, 10m41s, 12m29s,
24m58s), h1's shortest now sits in the middle of the wine 11 cluster. The build separation recorded in §14 is
gone: five h1 samples on one account with macros on span 22 minutes to 4h49m, and the account and the behaviour
inside the session have still never been varied. The honest claim is "session length varies enormously on this
account", not "h1 avoids the verdict".

## 17. 2026-12-07 23:1x — auditing the runner we are about to publish

The question was whether the installed runner is the one the repository now defines. It is not, and the reason
is provenance, not correctness:

- **It is a patched build.** The UTF-16 `Identity` marker that `core/install_mabi_debian.sh` and
  `build/runner-tarball.sh` test for is present in `iphlpapi.dll` in **both** arch trees
  (`strings -el` count 1 in `x86_64-windows` and in `i386-windows`). A wrong grep (`MABI` instead of the
  UTF-16 key) reported zero first, which is the trap this test exists to avoid.
- **The identity hunks are compiled in.** `strings -a ntdll.so` of the installed tree reports `smbios` x4,
  `VolumeInformation` x8, `machine-id` x1 — consistent with the `dlls/ntdll/unix/system.c` and
  `dlls/mountmgr.sys/device.c` hunks.
- **But the record file is missing**: `~/Games/runners/wine-12.0rc1-h1/.mabi-build` does not exist, so the
  tarball sha512 / patch md5 / flags / toolchain that identify *which* patched build this are unrecorded.
- **And it predates the current patch.** `files/bin/wine` is dated **2026-12-06 10:11**, while
  `build/wine-12.0rc1-identity.patch` was last committed **2026-12-07 07:42** in `39791c7`, with a clean working
  tree. So the installed binaries are one patch revision behind what a fresh `build/wine12-h1.sh` run would
  produce. The patch currently spans: `appwiz.cpl/addons.c`, `dbghelp/minidump.c`, `iphlpapi/iphlpapi_main.c`,
  `mountmgr.sys/device.c`, `ntdll/ntdll.spec`, `ntdll/unix/system.c`, `ntdll/version.c`, `shell32/recyclebin.c`,
  `shell32/shell32_main.c`, `user32/nonclient.c`, `wined3d/adapter_vk.c`, `loader/wine.inf.in`,
  `programs/wineboot/wineboot.c`, `winecfg/about.c`, `winedbg/info.c`, `winetest/main.c`, `winver/winver.c`,
  `wscript/main.c`.
- **No game material in the runner.** `find` for `*nexon*`, `*mabinogi*`, `*blackcipher*`, `*NGS*`, `*.aes` under
  the runner returns only substring false positives (`webdings.ttf`, `specstrings.h`, `bcp47langs.dll`). The
  prefix, the launcher and the client all live outside the runner tree, where they belong.
- **WMI claim, unresolved:** the prefix holds `wbemprox.dll`, `wbemdisp.dll`, `wmiutils.dll`, `wmic.exe`,
  `mofcomp.exe` but **no repository** (no `wbem/FR/*.mdb`). Whatever "WMI repository + winmgmts bridge" was
  recorded earlier is not present as files here; treat it as unverified until `wmic` is exercised in a session.

Action taken: rebuilt from the committed recipe as a **new** runner so the playable h1 stays available as a
fallback — `MABI_BUILDDIR=/var/tmp/mabi-build MABI_BUILD_PREFIX=/opt/mabinogi-runner build/wine12-h1.sh --name
wine-12.0rc1-h2`. Both choices are for publishing, not for running: the build root and the baked `--prefix` must
not carry this machine's home folder or username into the shipped bytes (measured in the recipe's notes:
the build root survives into `.rdata` of `imm32.dll` and `ntoskrnl.exe` even with `-ffile-prefix-map`).

Result, 2026-12-07 23:52: the build finished in 2239 s — `identity patch applied (18 files)`, configured,
compiled `-j12 nice -n5`, staged under the build folder and moved into place because the baked prefix is not
the install folder. `~/Games/runners/wine-12.0rc1-h2/.mabi-build` now reads:

```
built 2026-12-07T23:52:17-05:00 from wine-12.0-rc1.tar.xz sha512 11b39276…1fde8
patch wine-12.0rc1-identity.patch md5 f36f6323ee045a7779f3677c91027c76
flags CC=gcc CFLAGS=-O2 -g0 -fno-ident -ffile-prefix-map=.=. … LDFLAGS=-Wl,--build-id=none --enable-archs=i386,x86_64
baked_prefix /opt/mabinogi-runner/files (a fallback only: wine loads from its own location, verified by strace)
toolchain 13 Linux 7.2.6-76070206-generic x86_64
```

Marker check on the new tree: `strings -el …/iphlpapi.dll` reports `Software\Wine\Identity\Adapter\` in
`x86_64-windows` **and** `i386-windows`, same as h1. (Second instance of the same trap as above: a hand-rolled
grep for the UTF-16 key silently returns 0 because of backslash escaping. The scripts' own
`grep -qaP 'W\0i\0n\0e\0\\\0I…'` is the version to trust, and `build/runner-tarball.sh` refuses to publish
without it.)

`wine-12.0rc1-h1` is left installed and saved as the pairing, so h2 can be tried against the existing prefix
and rolled back without rebuilding anything.

## 18. 2026-12-08 23:56 → 00:17 — first in-game session on h2: 21 minutes, ended by us, no verdict

`play` on the h2 pairing at 23:56, login page `did-finish-load main` at +1.7 s, into the world from
`client.exe` (32-bit PE, RSS 3.65 GiB, 67 threads) and left running. `core/start_mabi.sh stop` at **00:17:58**,
client up **21m03s** (`ps -o etime`). No kick: the anti-cheat logs show a single entry handshake and no verdict
burst, and no `.dmp` appeared.

| file | last write | size |
|---|---|---|
| `BlackXchg.log` | 23:56:23 | 55 932 (the entry handshake) |
| `NGClient64.log` | 23:56:23 | 145 752 |
| `BlackCall64.log` | 23:57:55 | 544 796 |
| `BlackCipher64.log` | 00:16:57 | 577 252 (periodic checkin, 61 s before our stop) |

**Measurement trap in my own watcher.** The passive timer printed `client started 00:02:18`, but `etime` at the
stop says the client began **23:56:55** — the watcher was only started at 00:02, so its first sample saw an
already-running client and stamped the *observer's* start time, understating the session by 5m40s. Two rules
for the next session: seed the timer from the entry handshake (`BlackXchg.log` mtime) or from
`ps -o lstart= -p $(pgrep -x client.exe)`, never from the moment the watcher starts; and treat one empty
`pgrep` sample as noise, not as an exit — require two consecutive misses.

Also measured here, separate from the kick question: DXVK's pipeline cache is written **during** the session
(a `f4f89bd7bbc040d2.dxvk.bin` pair stamped 01:18:34 in the previous run, 22 931 B against the 121 126 B pair
from an earlier session), but it is small, so first-appearance shader compiles — the "spike when a new object
loads" the user reports — are still expected on h2. Nothing about this session changes the §16 conclusion:
h2's in-game record is one 21-minute session we ended ourselves, against h1's 22m44s / ~30m / 1h55m / 2h36m /
4h49m28s.

## 19. 2026-12-08 09:05-09:08 — what the lag spikes are: the client is CPU-bound, and DXVK is compiling on 12 threads

Read-only census during an h2 session (no restart, no config change, nothing written to the prefix).

90 samples at 1 Hz (`nvidia-smi` + `ps` + `ss`), client pid from `pgrep -x client.exe`:

| metric | value |
|---|---|
| GPU utilization | **avg 26 %**, **44 of 90 samples under 25 %**, 486 MiB used |
| client CPU | **avg 186 %**, **peak 250 %** (of 12 threads on an i7-9750H) |
| client threads | moved **89 → 74** across the worst GPU samples |
| sockets | 4-5 steady (game + chat + launcher) |

Server lag would idle *both* CPU and GPU. Here the CPU stays pinned while the GPU goes idle, which is a
client-side stall. The thread census names it: `ps -T` shows DXVK's program-compile pool steady at
`dxvk-shader-h` x5, `dxvk-shader-n` x4, `dxvk-shader-l` x3 = **12 compiler threads**, and the 89 vs 74 delta
is that pool coming and going. Twelve compile threads on a 12-thread box, competing with a 32-bit client that
already wants ~2.5 cores, is what "spike when a new object appears" looks like from outside.

Supporting: the DXVK pipeline cache is tiny — `AppData/Local/dxvk` holds only two program-cache pairs
(121 126 B and 22 931 B), so every session starts cold and re-compiles. The cache does survive across
sessions, so the earlier "a kicked client never flushes the cache" note is only partly right: files from both
previous sessions are on disk.

Knob, for the **next** launch (deliberately not applied to a live session, and DXVK-only — the same
`DXVK_CONFIG` mechanism the HUD and frame cap already use): `strings` on this DXVK build
(GE-Proton11-16, `v3.2-11-ga541938e3`) lists `dxvk.numCompilerThreads`, `dxvk.maxFrameRate`,
`dxvk.tearFree`, `dxvk.enableNvLowLatency`, `dxvk.hideIntegratedGraphics`, `dxgi.maxFrameLatency`. Candidate:
`dxvk.numCompilerThreads = 4` alongside the existing `dxvk.maxFrameRate = 48; dxgi.maxFrameLatency = 2`, to
leave cores for the game thread instead of outlaying them on compiles. GPU has headroom (26 % at a 48 fps
cap), so raising the cap is not the fix and would likely deepen the dips.

## 20. 2026-12-08 14:40-15:30 — the firmware table was still this machine's, and the client could not see the fix

`§15` listed what this box reports as a "Windows machine". Two things from that list were still open, and both
are closed here. Neither one is a claim about kick timing.

**1. `GetSystemFirmwareTable('RSMD')` answered this host's firmware, both bitnesses.** The identity patch covered
`iphlpapi` (adapters, MACs), `mountmgr` (disk, volume serial) and `wineboot` (computer name, `HARDWARE\DESCRIPTION`),
but the table itself is built by `create_smbios_data()` in `dlls/ntdll/unix/system.c` from `/sys/class/dmi/id/*`,
which nothing touched. Measured with the new probes `build/probe/smbscan32.exe` / `smbscan64.exe` in
`~/Games/mabi-shipped`:

| runner | BIOS string | system string | type-1 UUID as a 32-bit caller reads it |
|---|---|---|---|
| h1 / h2 | `Intel Corp. / QCCFL357.0140.2021.0812.1143 / 08-12-2021` | `Intel(R) Client Systems / LAPQC71B` | `d7:79:65:b9:2a:ce:47:55:6a:f1:31:35:6a:d6:5c:2e` — this install's machine-id |
| h3 (`build/wine-12.0rc1-smbios.patch`) | `GIGABYTE / FB11C / 07/15/2019` | `GIGABYTE / AERO 15 X9`, serial `MEQ33XS3YZBO` | `74:bb:e7:b5:…` = the drawn `b5e7bb74-f55f-4526-afe7-c2f35654cf2f` |

The board serial follows the UUID (`74BBE7B55FF52645AFE7C2F35654CF2F`), the way upstream derives it, and
`HARDWARE\DESCRIPTION\System\SystemBiosDate` answers `07/15/2019` — the volatile hive and the firmware table agree.
The type-4 processor strings stay `/proc/cpuinfo`-derived (`GenuineIntel / i7-9750H`), which happens to be the CPU
the drawn board model really ships with. The sysfs path remains the fallback: a prefix with no identity keys
(`~/Games/mabi-fallback`) answers the host's real table on h3 too, in both bitnesses.

**2. A 32-bit caller could not see *any* of the Identity tree until now.** wineserver answers a wow64 client that
opens `HKLM\Software\X` from `HKLM\Software\WOW6432Node\X` if that key exists (`server/registry.c`
`is_wow6432node`, `OBJ_KEY_WOW64`), and `WINEDEBUG=+reg` prints the **unredirected** path, so the trace looked
healthy while the read missed. Until this change the tree was written once, under the 64-bit view — so the MAC,
disk, hostname and SMBIOS identity reached a 64-bit process and silently did not reach the 32-bit launcher or
client. `identity_write` now emits `identity_reg_tree` for both views and deletes both before importing; the
"identity already applied" short-circuit re-runs when the second view is missing, so an existing prefix heals on
the next `play` without redrawing its identity. `identity show` gained a `32-bit view: present|MISSING` line,
answered by `wow64_view()` (a `reg query`) rather than by grepping `system.reg`, which lags a live wineserver.

Re-measured with `build/probe/winesysprobe32.exe` in `mabi-shipped` on h3 — a 32-bit caller now gets drawn values
for SMBIOS, `IOCTL_STORAGE_QUERY_PROPERTY` (`NVMe / INTEL SSDPEKNU020TZ / UOT1SZORD9ZTBJBH`), the C:\ serial
(`0x16346F66`), adapter MACs (`B0:25:AA:E4:AC:14`, `5C:80:B6:5F:FA:81`) and `RtlGetVersion` (10.0 build 19045,
`Windows 10 Pro`, `ProductId 00331-OEM-0034852-02715`). One value is still this box's: `d3d9 GetAdapterIdentifier`
reports `NVIDIA GeForce RTX 2070 with Max-Q Design` (`0x10DE:0x1F10`) — a Windows install of the same laptop
reports the same thing, so it is left alone.

**3. `CxSupportId` was one constant across every prefix this build creates.** `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\CxSupportId`
ships in Wine's default prefix as a fixed 16-byte blob: `mabi-shipped` and `mabinogi` answered the same
`d1,04,cc,34,96,8c,cb,4c,87,62,37,26,a3,e7,3b,d6`, and `mabi-fallback` has no value at all. That is not a leak of
this host, it is a shared marker across installs — no real fleet of Windows machines shares one. `identity_gen`
now draws `CX_SUPPORT_ID` and `identity_write` imports it as `REG_BINARY` into the view that already carries it
(creating a `WOW6432Node\Microsoft\Windows\CurrentVersion` key just for one value would move every 32-bit reader
of `CurrentVersion` onto a new path, so that is deliberately not done). Live prefixes keep the shipped value:
their `identity.env` has no `CX_SUPPORT_ID`, and nothing about this rotates an identity an account is already
known by. Measured on a scratch prefix (`/tmp/idtest`, wineboot from h3, `identity apply`): the registry answers
`CE7758012248469180A5FA4541754806`, `identity show` says `32-bit view: present`, and `smbscan32/64` both answer
the drawn UUID `86:64:75:cf:…` — that is the from-nothing path, without a skeleton or a launcher in sight.

**Two bugs in the patch itself, both silent, both worth recording.** (a) GUID strings are 8-4-4-**4**-12: a fourth
dash sits inside the tail, so a parser reading 16 continuous hex fails, and the symptom was that every string was
masked while the UUID stayed the machine-id. (b) `strings -a | grep -c 'Identity'` proves nothing about a patch
that passes UTF-16 key names to `NtOpenKey`; the honest checks are the probe's output and the registry itself.

**Publishing consequence.** `build/runner-tarball.sh` refuses a staged tree containing `/home/$user`, and h3
tripped it: builtin DLLs carry source paths baked by sub-builds that do not inherit the configure flags
(`resampledmo.dll` → `…/wine-12.0-rc1/libs/ffmpeg/libavutil/buffer.c`). h2's published asset is clean, so this is
a property of the tree, not of the patches. `build/wine12-h1.sh` now maps `$OBJ` as well as `$SRC` with
`-ffile-prefix-map`, and `MABI_BUILDDIR` is documented as the way to keep a user name out of the paths that
survive anyway; h3 is being rebuilt under `/var/tmp/mabi-winebuild` for the asset. Until that asset exists, a
fresh install fetching h3 will fall back to compiling it locally.

**Still unaccounted for, unchanged by this section:** no NGS kernel driver in the prefix and `NGService` not
running as a service; whether the client uploads the firmware table at all; the two axes never varied (a second
account, and the mouse macros off); and h3's first long session.

Breaks NGS: unknown — the change is measured at the probe, not at the server. The first h3 session is the test.


## 21. 2026-12-08 16:00-17:15 - the capability surfaces measured per runner, and the sessions so far ran h2

`build/probe/tlsprobe.c` (built 32- and 64-bit) measures three things a client can ask, instead of inferring
them from a configure log:

| surface | wine-12.0rc1-h3 | GE-Proton11-16 | a real Windows 10/11 client |
|---|---|---|---|
| SSP packages | 4: Schannel + Unified Security Protocol Provider, Negotiate, NTLM | 5, adds Kerberos | more again: Kerberos, WDigest, CredSSP, NEGOEX, .NET Digest |
| winhttp HTTPS (`https://example.com`) | HTTP 200, default proxy and no proxy | HTTP 200 | HTTP 200 |
| WMI repository | `CoCreateInstance(WbemLocator)` → `0x80040154` | same | answers |

What that says. TLS is not a gap in practice: the build log's "optional module absent: … openssl" note does not
stop winhttp from completing a real handshake, so there is nothing to fix there. PE-side name resolution works;
an apparent failure was an honest NXDOMAIN for a host that does not exist (`launcherauth.nexon.com` — the
launcher's actual hosts are `www.nexon.com`, `www.nexon.net`, `support.nexon.net`, `download2.nexon.net`). The
one surface where Wine answers "I have no such component" is **WMI**, and unlike the registry work that is not
a few hundred lines: it is the WBEM object model. It is recorded here because it is the largest remaining
shape a Windows machine does not make, not because there is a fix to run.

**The h3 fix was not in any session measured so far.** `mabinogi` and `mabi-shipped` both record
`wine-12.0rc1-h2` in `pfx/.mabi-runner`, so the 4 h 49 m 28 s census session and the ones before it ran with
`GetSystemFirmwareTable('RSMD')` answering this laptop's BIOS (`QCCFL357.0140.2021.0812.1143`), board
(`LAPQC71B`) and type-1 UUID (this install's machine-id) while the registry claimed a GIGABYTE AERO 15 X9.
Move a prefix onto h3 with `core/start_mabi.sh runner wine-12.0rc1-h3` — it re-pins the GPU and runtime dlls in
the same step — before the next timed session, so the timing table gets h3 rows.

**A/B caveat for the older table.** `start_mabi.sh` let the box-wide `RUNNER=` setting outrank the prefix's own
`.mabi-runner` marker, so a prefix could be launched with a build other than the one that created it, and
`play` would then relink its ~1300 builtin dll links onto that build. Cells started with `runner NAME` wrote
both lines and are unaffected; a prefix launched later, after some other folder's `runner` line was written,
could have been run on a different wine than its cell claimed. The order is fixed (marker before setting) and
the disagreement is printed, so a future table can be trusted. Nothing in the wine-10 vs wine-11 vs wine-12
timing spread needs re-running unless a decision rests on it.

Breaks NGS: unknown for the capability measurements (they are observations, no change was made to the game or
the runner). The h3 switch is the change that could matter, and it has no session behind it yet.


## 22. 2026-12-08 16:34→ — the first in-game session on h3

`mabi-shipped` was moved onto `wine-12.0rc1-h3` before the session (`runner wine-12.0rc1-h3`: marker written, 651 +
667 builtin dll links relinked onto the h3 tree). Client started 16:35:06, pid 4023389, with `BlackCipher64.aes`
(pid 4023553) running next to it. Duration is being stamped by a read-only watcher
(`/var/tmp/mabi-winebuild/h3-watch.log`).

**What the change actually is, measured rather than assumed.** Of 2370 runtime files the two builds share, exactly
one differs in behaviour: `wine/x86_64-unix/ntdll.so`, 669 592 → 669 696 bytes — the SMBIOS override. The rest of
the 340 size deltas are ±4096 page-alignment noise from the build directory name changing length, and the 1068
header diffs are the widl banner line. Same source tarball sha512, same flags, same identity patch.

**What the game now sees** (`smbscan32` and `smbscan64`, identical output in both bitnesses, against the live
prefix): four RSMB tables, BIOS `GIGABYTE / FB11C / 07/15/2019`, system `AERO 15 X9` with UUID
`74:bb:e7:b5:…:cf:2f`, board serial `74BBE7B55FF52645AFE7C2F35654CF2F` — every field equal to the drawn
`identity.env`. Section 20's mismatch between the firmware table and the registry is gone.

**What this session decides.** If h3 sessions land inside the h2 spread (22 m 44 s … 4 h 49 m 28 s) the firmware
mask is neutral and the remaining hunt stays outside the runner. If they clear the top of that spread, or the kick
changes shape, the firmware table was worth masking and the other firmware-shaped gaps (WMI, storage descriptors)
move up the list.

Breaks NGS: unknown until the duration lands; the run is being timed rather than guessed.

**Result (17:32:45).** 57 m 39 s in world. Chat `:11023` died between the 17:32:21 and 17:32:24 socket samples, the
game `:8002` by 17:32:26, ~4 s apart, with `client.exe` alive for another ~20 s during which it opened
`34.208.111.89:80` plus an extra `:443`; the process exited at 17:32:45 and the launcher's processes stayed up.
`bc_bytes` grew 73 332 → 93 620 across the window and the three BlackCipher logs were written at 17:32:29-31
(copies in `logs/bc-20261208-1732-cut/`; still ciphertext). So: a cut, with the same shape as the h1/h2 cuts, and an
uptime inside their spread — the firmware-table mask is **neutral** in this single sample.

## 23. 2026-12-09 10:43-11:34 — a prefix built from nothing, on h4: login paints, 38 minutes, no revocation

The question this section closes is the one every "blank login screen" report left open: does a prefix produced
only by `core/install_mabi_debian.sh`, with nothing copied from a working prefix, reach a *painted* login page
and a playable session on the hardened build?

```
MABI_RUNNERS=$HOME/Games/ship-runners ./core/install_mabi_debian.sh \
    --dir $HOME/Games/mabi-h4e2e --runner wine-12.0rc1-h4 --client $HOME/Games/mabi-h4e2e/client --no-run
… play …
  window: 0x1400007
  fresh-h4.png  1024x698  mean=45.4 peak=255  bright-in-content=70862 (16.88%)  -> PAINTED
```

`tools/paint_check.py` measures the content band: a blank page is ~0.1%, the painted form is >1%. First run pulled
`bin/` (247 MB) by itself, then `client.exe` 1275183 + `BlackCipher64.*` 1275306 ran **10:56:25 → ~11:34:30**
(the user closed the patcher), **~38 min** with no revocation, no process-set change, no anti-cheat string in any
file. h1's shortest cut is 22 m 44 s, so this sits inside the h1/h2/h3 spread, at its lower end — one sample, and
it changes no conclusion in §17-§22.

**What this prefix gives a guard that a Windows process would not get, measured rather than assumed**
(`tools/envdump.c`, built 32-bit, one run per prefix, same box):

| prefix | wine | variables in the block | contents |
|---|---|---|---|
| `mabinogi` | h3 | **155** | `DISPLAY`, `DBUS_SESSION_BUS_ADDRESS`, `LD_LIBRARY_PATH`, `SSH_AUTH_SOCK`, `XAUTHORITY`, `USER`, `LOGNAME`, `HOME`/`PATH`/`PWD` as `WINE_HOST_*` |
| `mabi-h4e2e` | h4 | **43** | `WINELOADER`, `WINECONFIGDIR`, `WINEDATADIR`, `WINEDLLDIR0`, `WINEHOMEDIR`, `WINEUSERNAME`, `WINEUSERLOCALE` + 36 ordinary Windows names |

`wine-12.0rc1-env.patch` therefore does what it claims (155 → 43, no Unix environment imported). What remains is
worse per-variable than what it removed: `GetEnvironmentVariableW(L"WINEHOMEDIR")` answers
`\??\unix\home\dundell`, and `GetEnvironmentVariableW(L"WINELOADER")` answers
`\??\unix\home\dundell\Games\ship-runners\wine-12.0rc1-h4\files\lib\wine\x86_64-unix\wine`. Those names are put
into the block by ntdll itself (`dlls/ntdll/unix/env.c`), not imported, so the patch never touched them. No real
Windows 10.0.19045 block contains a string like that, and spotting one needs one API call — cheaper for a guard
than the SMBIOS/firmware/storage surfaces this report has spent days on.

Breaks NGS: unknown. Nothing here has been tested against kick timing; the 38-minute sample is a *runtime*
result. The claim being made is only that the `WINE*` names are visible to the client today, which is measurable
from a 32-bit probe, and that removing them is the same category of change as the env patch (delete names that a
Windows process never has) rather than inventing values.

Instrumentation corrections from the same session, so nobody reads a `none` line as a kick: Wine reports the game
as lowercase `client.exe`, so `pgrep -f 'Client.exe'` printed "none" while the client and BlackCipher were alive;
and this client writes **no `*.log` file** at all — the only text file is `appdata/errorlog.txt`, whose 180 bytes
date to 2020-06-15. A kick is therefore a process disappearance, a crash is `errorlog.txt` growing, and the
watchers now watch exactly those two things.

## 24. 2026-12-11 — ~13 h in game on the second box, from-nothing v1.0.15 install, no kick

Reported by the user on 2026-12-11 morning; measured nothing on our side (see the caveat). Second machine:
Ryzen 5 5600 desktop, GTX 1080. Every mabi folder had been deleted first. One file was used: the **v1.0.15**
AppImage (right-click → *Allow Executing*, run). The window's Install path fetched the h4 runner and built the
prefix; login worked; the launcher's DirectX / VC++ window was **cancelled** rather than allowed; the game came
up and was **still in game ~13 hours later**, main account.

| session | build | box | prefix origin | length | verdict |
|---|---|---|---|---|---|
| this one | h4 (v1.0.15 scripts) | second (Ryzen 5 5600 / GTX 1080) | from nothing, shipped installer | **~13 h** | still in, no kick reported |
| R00-baseline | h1 | main (i7-9750H / RTX 2070) | main `pfx` | 4h49m28s | ended on the client's own terms, no revocation |
| h2 spread | h2 | main | main `pfx` | 22m44s / ~30m / 1h55m / 2h36m / 4h49m28s | one verdict-burst kick at 22m44s |
| wine 10 / 11 | unhardened | main | — | 27m58s / 43m21s / 95m30s; 5m56s … 12m29s | shorter, unhardened |

Caveats, in order of how much they matter:

1. **Remembered, not recorded.** No `start_mabi.sh watch` census ran on that box, so there is no
   `logs/ngs-watch-*.csv`, no BlackCipher log cut, and no check for the `verdict` burst that marked the 22m44s
   kick. The next run on that box should start `cli watch 5` first so the number is a file.
2. **Idle-ish**, character left sitting — the same shape as the 4h49m run, so the two are comparable, but
   neither speaks to active play.
3. **Account: main**, as in every long sample. **Mouse macros on that box: not recorded.** The macro axis is
   still only varied on the main box (the macros live in the mouse there).
4. **First long sample of h4**, and the first on a prefix the shipped installer built from nothing — the two
   variables that matter most for shipping, and both now have a long session behind them.

Side finding, and it cuts against our own guard: that prefix answers the default machine profile
`aero15-2019` (GIGABYTE AERO 15 X9, BIOS `FB11C`, a 2019 Coffee Lake-H laptop board) while its CPU string is an
**AMD Ryzen 5 5600** (Family 25 Model 33). `identity use` refuses that pairing when a person picks it, and the
default draws it anyway. 13 hours came of it with nothing, so there is still **no evidence either way** that
SMBIOS/CPU agreement moves kick timing. On a restart there, `identity use asrock-b550m-zen3` makes the answer
self-consistent; the running session is left alone because it is the best sample we have.

Breaks NGS: unknown — this section changes no configuration. It records an outcome.
