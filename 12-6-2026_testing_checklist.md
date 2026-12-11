# wine-12 × NGS — per-variable test checklist (written 2026-12-06, to run 2026-12-07)

## Summary

**~13 h in game with no kick** is the current best, reported 2026-12-11: second machine (Ryzen 5 5600 desktop,
GTX 1080), a prefix built from nothing by the **v1.0.15** installer on the **h4** runner, main account, the
launcher's DirectX window cancelled, character left sitting. No watcher ran on that box, so it is a remembered
number and **not** a new measured baseline — but it is the first long session on a second machine and the first
on a from-scratch shipped install, which is what the release path has to be able to do.

The best **measured** run survived **4h49m28s in world with no revocation** (2026-12-06 20:02:26 →
2026-12-07 00:51:54, pid 1780115, census `logs/ngs-watch-20261206-201715.csv` +
`logs/ngs-watch-20261206-234009.csv`). It ended when the **client** closed its own connections, not when the
server cut them (see the ordering test in step 6).
Every previous wine-12/wine-11 session was cut in the 5–25 min band (measured cut 21m16s, both game `:8002` and chat `:11021`
endpoints disappearing in the same 2 s socket sample, no local crash). Between the 08:06 cut run and this one,
**seven things changed**, so the survival is unattributed. This file turns those seven into one-variable-per-
session tests. Judge each session against the reference numbers: cut at **21m16s**, band **5–25 min**,
all-time best before that run **95m30s** (wine-10, unhardened), baseline now **4h49m28s**. A session cut under
~25 min by revocation means the variable you flipped matters; a session that survives ≥60 min means no effect
was detected for that variable — both are results, record both.

## How the `Breaks NGS:` field works

Leave each field empty until that variable has been tested as **the only difference** from the surviving
baseline; then write one line per session in this exact shape:

```
Breaks NGS: yes | no | unclear — uptime to cut HhMMm, cut HH:MM:SS, both endpoints (or which one) gone in the
same 2 s sample [yes/no], user closed it [yes/no], census logs/ngs-watch-<stamp>.csv, dump logs/bc-<runid>-*/
```

Rules: write a line even when nothing breaks (`no — 1h12m survived, user closed, …`) — a negative result is
the data we are missing. `unclear` only with a reason (network drop, launcher crash, user alt-f4, census gap).
Keep measurements only in that field: no theories, no verdicts — a verdict needs ≥2 sessions with the same flip,
and goes in the item's own `Verdict:` line, then in `STATUS.md`. If a session gets cut, copy the BlackCipher
logs out **first** (they are written live, see protocol step 4) before reading anything else. Do not edit
`core/start_mabi.sh` while a census is running: a running census is a bash process reading that file.

## Protocol, every session, in this order

1. Preflight, nothing live: `core/install_mabi_debian.sh --check` then `MABI_NO_PIN=1 core/start_mabi.sh status`
   — expect `nothing is missing`, `hostpaths=0`, `d3dx9_43 : … pinned native`, and the runner you intend to test.
   Then confirm the GPU stack is the one the last session ran with, or a variable changed silently:
   `grep -m1 'DXVK: v' logs/session.log` (what the last client loaded) against `status`'s `dxvk : … (vX)` line
   (what is linked now). Measured 2026-12-07 01:25: both are `v3.2-11-ga541938e36e0587-GE-Proton(dirty)`, so
   R00-baseline ran on that build — no drift. Note the deliberate split in the saved config: `RUNNER` is
   `wine-12.0rc1-h1` while `GPUBUILD` is `GE-Proton11-16-x86_64`, which is why `status` prints "gpu dlls from
   GE-Proton11-16 … wine runs wine-12.0rc1-h1". Write the DXVK version into each run-log row.
2. Set the one variable for this run (sections below). Note the exact command you used in the run log.
3. `./core/start_mabi.sh play`, write down the client start time (`pgrep -af 'client.exe code'` gives the
   cmdline; `/proc/<pid>` mtime gives the start).
4. Census immediately: `MABI_NO_PIN=1 nohup setsid core/start_mabi.sh watch 15 7200 >/dev/null 2>&1 </dev/null &`
   (`MABI_NO_PIN=1` always — an unpinned subcommand relinks 651+668 dlls under a live client).
5. Mid-session, while still alive: `P=$(pgrep -f 'client.exe code' | head -1)`, then record
   `grep -c wined3d /proc/$P/maps`, `grep -c VkLayer_MESA /proc/$P/maps`, `grep -cE 'BlackCall|BlackXchg' /proc/$P/maps`,
   and copy the anti-cheat logs: `BC="pfx/drive_c/Nexon/Library/mabinogi/appdata/BlackCipher"; D="logs/bc-<runid>-alive";
   mkdir -p "$D"; cp -p "$BC"/*.log "$D"/` — also `stat -c '%y %s %n' "$BC"/*.log` (BlackCipher64.log is live-written;
   its write times are our only clue about whether a scan ran). For the frame-spike question also sample the DXVK
   shader caches: `stat -c '%10s %y %n' pfx/drive_c/users/*/AppData/Local/dxvk/*.dxvk.bin`. They did **not** change
   across the 4h49m run (78 157 B and 22 931 B, last written 12-06 01:00 / 01:18), which is why live pipeline
   compilation stays a candidate for the spikes — watch whether they grow while playing.
6. At the end (kick or clean): `cp -p "$BC"/*.log "logs/bc-<runid>-kick/"`, note uptime and what the census shows
   (`awk -F, '$6==0' <csv>` = first row where `game` goes 0). Then decide *how* it ended from the 2 s socket file,
   by **ordering**, not by TCP states (`FIN_WAIT`/`CLOSE_WAIT` last 1-2 s and a 2 s sampler steps over them):
   `awk '$1>=<cut-6> && $1<=<cut+20> && /client\.exe/' logs/ngs-watch-<stamp>-sockets.txt`.
   Revocation = every `client.exe`-owned socket gone in one sample and the client then living **socket-less**
   (08:29:01 run: 0 owned lines for the 63 s it stayed up). Client-side exit = sockets closing one by one over
   several seconds while the client still opens new ones (00:51:54 run: chat `:11023` first, game `:8002` 2 s
   later, two HTTPS peers re-established, then the rest closed over 8 s).
   Second-precise world-exit marker: the client's **character-select portrait**, a 98 304-byte JPEG in
   `pfx/drive_c/users/steamuser/AppData/Local/Temp/####.tmp` — `stat -c '%y %s' …/Temp/*.tmp`. Its mtime is the
   second that screen rendered, and it re-appears every 30 min while the screen stays up (proof the client was
   alive at char select). `watch` now emits `cs_age` (seconds since the newest one) in every row and
   `ngs_snapshot` copies the newest three next to the anti-cheat dump.
7. Block-wise comparison of the dumps — **done for the 00:52 dump, result in `STATUS.md`** ("The `.log`
   ciphertext" section): the logs are constant-length encrypted records (40 / 48 / 112 / 156 B), deterministic,
   entropy 7.94-7.95 bits/B, and the repeating-XOR-key idea is falsified (`c[i]^c[i+L]` printable only 25-40 %).
   What still works is the diff: 16-byte blocks unique to the death dump = 496 `BlackCall64`, 700
   `BlackCipher64`, 144 `NGClient64`, and `BlackXchg.log` (the NGS exchange log) never moved across three dumps
   of a surviving run — a free tripwire for "NGS re-handshook".
   `for f in logs/bc-<runid>-kick/*.log; do split -b 16 "$f" "$f.b"; done`,
   repeated blocks: `md5sum logs/bc-<runid>-kick/*.log.b* | awk '{print $1}' | sort | uniq -cd | sort -rn | head`,
   blocks only in the kick dump: `comm -23 <(md5sum …-kick/*.log.b* | awk '{print $1}' | sort -u) <(md5sum …-alive/*.log.b* | awk '{print $1}' | sort -u) | wc -l`
   (split the `-alive` set the same way first).

Run ids: `R<nn>-<variable>` e.g. `R01-volserial`, and use them in the census note and the dump folders.

## 1. Volume serial — `GetVolumeInformationW`

**What it is.** Wine reports the same 4-byte serial for every `C:\` on every install on the planet:
`0x43000000` — the ASCII `C` + NUL. Our mountmgr hunk reads a 4-byte serial from `pfx/drive_c/.windows-serial`
and uses it as the volume signature, so `MountedDevices` and `vol c:` carry a real-looking value (`3ADF3380`).

**Why it matters.** `nmconew64.dll` names `GetVolumeInformationW` and `bdcap64.dll` names
`GetVolumeInformationA`. Before this run, the answer NGS could read was the Wine constant — that is a
classification tell, not just a fingerprint, which is why this is the top candidate for why 08:06 died at
21m16s and this run did not.

**Flip off (back to Wine's constant):** with nothing live, `mv pfx/drive_c/.windows-serial ~/volserial-keep`,
`core/start_mabi.sh stop`, `MABI_NO_PIN=1 core/start_mabi.sh wine wineserver -k`.
**Flip on:** `mv ~/volserial-keep pfx/drive_c/.windows-serial`.
**Prove the answer changed:** `cat pfx/drive_c/.windows-serial` (expect `3ADF3380`) and
`MABI_NO_PIN=1 core/start_mabi.sh wine vol c:` → `3adf-3380`, or `4300-0000` when flipped off.

Breaks NGS:
-
-

Verdict:

## 2. ntdll self-identifying exports and the version blob

**What it is.** `wine-12.0rc1-h1` renamed the ntdll exports `wine_get_version` / `wine_get_build_id` /
`wine_get_host_version` to `nt_get_*`, and `NtQuerySystemInformation(SystemWineVersionInformation)` now returns
`10.0.19045` / `19045.1.amd64fre.vb_release.191209-1206` / `Windows NT` instead of the Wine release plus this
host's kernel release `7.2.6-76070206-generic`.

**Why it matters.** `GetProcAddress("wine_get_version")` is the cheapest "is this Wine" probe that exists, and
the version class is a Wine-only information class whose payload named our Linux kernel. The 08:06 run used the
un-renamed `wine-12.0rc1` build, so both tells were live then and are gone now.

**Flip off:** `core/start_mabi.sh runner wine-12.0rc1` (relinks the prefix — nothing live, and it costs a
re-pin back afterwards). **Flip on:** `core/start_mabi.sh runner wine-12.0rc1-h1`.
**Prove it:** `strings -a "$(readlink -f pfx/drive_c/windows/system32/ntdll.dll)" | grep -c wine_get_version`
→ 0 on h1, non-zero on `wine-12.0rc1`.

Breaks NGS:
-
-

Verdict:

## 3. Mesa's implicit Vulkan layer in the game process

**What it is.** `VK_LOADER_LAYERS_DISABLE='~implicit~'` in `wine_env()` keeps
`libVkLayer_MESA_device_select.so` (and `anti_lag`) from mapping into an NVIDIA-only game process.

**Why it matters.** It puts a Linux-named library inside the address space that `nmconew64`/`nmcogame64`
walk with `VirtualQuery`, and on this hybrid box it is also an iGPU-selection hazard. Landed between the 08:06
cut run and this one.

**Flip off:** with all censuses stopped, comment out the `VK_LOADER_LAYERS_DISABLE='~implicit~'` line inside
`wine_env()` in `core/start_mabi.sh`, then `bash -n core/start_mabi.sh`. **Flip on:** uncomment it.
**Prove it (live, read-only):** `P=$(pgrep -f 'client.exe code' | head -1); grep -c VkLayer_MESA /proc/$P/maps`
→ 0 with the guard, ≥1 without.

Breaks NGS:
-
-

Verdict:

## 4. The identity set — hostname, MACs, disk serial, volume serial

**What it is.** `identity` draws a per-prefix machine (`DESKTOP-RMVTA4H`, MACs, disk model/serial, volume
serial, GIGABYTE AERO 15 X9 / `FB11C` / 07/15/2019) into `identity.env` and the patched wineboot / iphlpapi /
mountmgr answer from it.

**Why it matters.** These are the values an anti-cheat hashes to link sessions and accounts. They change
*attribution* far more than classification — except the volume serial inside this set, which is item 1 and
should be tested separately so the two do not blur.

**Flip off (real revert, not just skipping):** with nothing live, delete `identity.env` and `pfx/.mabi-identity`,
then `MABI_NO_PIN=1 core/start_mabi.sh wine reg delete 'HKLM\Software\Wine\Identity' /f` and
`MABI_NO_PIN=1 core/start_mabi.sh wine wineboot -u`. Note that `MABI_NO_IDENTITY=1` alone only *skips writing* —
values already in the hives keep being served, so it is not a clean off-switch.
**Flip on:** `core/start_mabi.sh identity` (or `identity reset` for a fresh machine).
**Prove it:** `grep -o 'POP-OS\|DESKTOP-[A-Z0-9]*' pfx/system.reg | sort -u` and
`MABI_NO_PIN=1 core/start_mabi.sh wine ipconfig /all | grep -iE 'physical|enp61s0'` — compare with
`ip link` on the host.

Breaks NGS:
-
-

Verdict:

## 5. The registry scrub (this host's filesystem in the hives)

**What it is.** `scrub` rewrites 2041 values whose data was `Z:\usr\share\fonts\…` or a host MSI cache path
onto `C:\windows\Fonts` / `C:\Windows\Installer`; dwrite reads that font table, so any process drawing text was
handed this box's directory tree.

**Why it matters.** It is a cheap, persistent host tell, but no NGS module we can read names the font table —
so it is insurance, not a prime suspect. Recommend **not** A/B-ing it (undoing it means re-poisoning the
prefix); measure it instead.

**Measure:** `MABI_NO_PIN=1 core/start_mabi.sh probe | grep hostpaths` (expect `hostpaths=0`) and
`grep -c '"Z:\\\\' pfx/system.reg pfx/user.reg`.

Breaks NGS:
- not A/B-ing: insurance kept on (state the reason if this changes)

Verdict:

## 6. Build hardening (strip + `-ffile-prefix-map`)

**What it is.** The `-h1` build used `-O2 -g0 -fno-ident -ffile-prefix-map -Wl,--build-id=none`. Measured
2026-12-06: it **did not** take effect on the shipped Windows images — `x86_64-windows/ntdll.dll` carries 402
absolute build paths and 8 `.debug_*` sections; `strip` takes it to 745 486 B and 19 paths (the survivors are
Wine's `__FILE__`-derived shm names like `dlls/ntdll/heap.c: heap.cs`, in mapped `.rdata`).

**Why it matters.** A memory scan over any loaded builtin reads `/home/<user>/Games/build/wine-12.0rc1/...`
and `wine-12.0rc1`. Because both the 08:06 cut run and this run had these strings, this cannot explain the
difference — it is a fix to land, not a variable to A/B. Test it as part of the `h2` build (below) with the
other build-level changes.

**Land it:** build recipe changes only, no session A/B: strip the shipped `*-windows` images, pass the prefix
map to the Windows-side compile, then rebuild the identity patch file.
**Prove it:** `strings -a "$(readlink -f pfx/drive_c/windows/system32/ntdll.dll)" | grep -c /home/<user>`
→ 402 today, expect 19 after strip, 0 if the prefix map reaches that compile.

Breaks NGS:
-
-

Verdict:

## 7. The `d3dx9_43 = native` pin (control)

**What it is.** `GAME_OWNED` + `dll_overrides` put the client's own `appdata/D3DX9_43.dll` in `system32` pinned
native, which is what stops Wine's builtin dragging `wined3d` + `opengl32` into the client.

**Why it matters.** It was **identical** in the 08:06 cut run and this run, so it cannot be the discriminator.
Keep it as a control row: flipping it is expected to break the *rendering* (flat grey world, frozen
"Logging in…"), not NGS — and a visibly broken render is itself evidence a human reviewer can see, since
`bdcap64.dll` (screen capture) is mapped and two fresh 443 channels opened after the last cut.

**Flip (only if bored, expect rendering to die):** move `pfx/drive_c/windows/system32/d3dx9_43.dll` aside and
run; restore it immediately after.
**Prove it:** `P=$(pgrep -f 'client.exe code' | head -1); grep -c wined3d /proc/$P/maps` → 0 pinned, ≥1 flipped.

Breaks NGS:
-
-

Verdict:

## 8. The SMBIOS firmware table — the gap `h2` still has, closed in `h3` (measured 2026-12-08 15:2x)

**What it is.** Wine does not read a firmware blob: `create_smbios_data()` in `dlls/ntdll/unix/system.c` builds
the `GetSystemFirmwareTable("RSMD")` table out of `/sys/class/dmi/id/*`, and derives the type-1 UUID and the
board serial from `/var/lib/dbus/machine-id` — so the table is a property of the install, not of the machine.

**What closes it.**
`wine-12.0rc1-h3` is h2's recipe plus `build/wine-12.0rc1-smbios.patch`, built by `build/wine12-h1.sh` (which
applies identity.patch then smbios.patch, each proof-or-refuse). Its `x86_64-unix/ntdll.so` is the only
difference that matters here (`8d34eed8…` patched, vs h2's `fd45a6e8…` unpatched). Do not compare md5s between a
published tarball and an installed runner: `runner-tarball.sh` strips binaries, and the h2 asset's ntdll strips
to `f0a9caab…`. Compare behaviour, with the probe below.

**Measured** (h3, `build/probe/smbscan{32,64}.exe` against `~/Games/mabi-shipped`; the 2026-12-07 00:05 table
below was taken against a scratch-built `h2` that was never installed or published, so read it as a design
sketch — the installed and published h2 answers the host's table, measured 2026-12-08 15:2x in both bitnesses):

| field | host (what h1 and h2 answer today) | h3 (drawn) |
|---|---|---|
| BIOS | Intel Corp. / QCCFL357.0140.2021.0812.1143 / 08/12/2021 | GIGABYTE / FB11C / 07/15/2019 |
| type-1 UUID | `d7:79:65:…:2e` = this install's machine-id (host part masked here) | the drawn UUID |
| system | Intel(R) Client Systems / LAPQC71B / K63036-304 / “System Serial Number” | GIGABYTE / AERO 15 X9 / O.E.M. / drawn serial |
| chassis | Intel Corporation / “Chassis Serial Number” | GIGABYTE / drawn serial |
| board | Intel Corporation / LAPQC71B / K54900-303 / `<this board's real serial, masked>` | GIGABYTE / AERO 15 X9 / 1.0 / UUID-derived |
| processor | Socket #0 / GenuineIntel / i7-9750H | unchanged, from `/proc/cpuinfo` — it agrees with `CentralProcessor\0`, leave it |

**Flip on:** with no session and no census, `core/start_mabi.sh runner wine-12.0rc1-h3`, then `play`. The first
`play` also re-imports the identity tree, because the tree now has to exist in the 32-bit view as well (item 9) —
those values are inert on h1/h2, live on h3. **Flip off:** `core/start_mabi.sh runner wine-12.0rc1-h2`.

**Prove it (no NGS involved):**
`env MABI_GAMEDIR=~/Games/mabi-shipped MABI_RUNNER=wine-12.0rc1-h3 core/start_mabi.sh wine Z:\<repo>\build\probe\smbscan64.exe | grep -E 'str\[|UUID'`
→ GIGABYTE / AERO 15 X9 / drawn UUID; the same call with `MABI_RUNNER=wine-12.0rc1-h2` → Intel / LAPQC71B /
`d7:79:65:…`, and with `MABI_GAMEDIR=~/Games/mabi-fallback` (a prefix with no identity keys) the h3 runner also
returns the host's table — that is the sysfs fallback, and it must stay.

**Values the live prefix will answer** — hand-appended to `identity.env` at 00:09 (previous file:
`identity.env.pre-smbios`); `identity reset` was deliberately **not** used, it would redraw the hostname, MACs,
disk serial and volume serial this account has been seen with for 4 h: UUID
`02d580f8-72f9-4801-bc60-dbff2dd53a01`, system+chassis serial `SY0YDBT4K2VI`, chassis `GIGABYTE` / `1.0` /
`To be filled by O.E.M.`, board asset tag `To be filled by O.E.M.`.

**Superseded 2026-12-08 16:35:** those 00:09 values are no longer what the live prefix answers.
`mabi-shipped/identity.env` now holds UUID `b5e7bb74-f55f-4526-afe7-c2f35654cf2f`, system+chassis serial
`MEQ33XS3YZBO`, BIOS `GIGABYTE / FB11C / 07/15/2019`, board `AERO 15 X9 / 1.0`, and the probe on the running h3
prefix returns exactly those in both bitnesses.

Breaks NGS:
- R07 — uptime **57m39s**, cut 17:32:22→26 (chat `:11023` first, game `:8002` ~4 s later, process alive ~20 s more,
  launcher survived), user closed it [unconfirmed], census `logs/ngs-watch-20261208-172227.csv` + `-sockets.txt`,
  BlackCipher copies `logs/bc-20261208-1732-cut/`. 57m39s is inside the h1/h2 spread (22m44s … 4h49m28s), so the
  firmware mask showed no effect in this sample.
-

Verdict:

## 9. The 32-bit (WOW6432Node) view of the Identity tree — registry level, no runner change

**What it is.** A 32-bit process that opens `HKLM\Software\X` is answered from
`HKLM\Software\WOW6432Node\X` when that key exists: wineserver decides this by the caller's bitness
(`server/registry.c`, `is_wow6432node` / `OBJ_KEY_WOW64`), and `WINEDEBUG=+reg` prints the *unredirected* path
in the trace, so a redirected miss looks like a successful read. The client and the launcher are 32-bit, so an
Identity tree written only under `HKLM\Software\Wine\Identity` is invisible to the process NGS inspects.

**Why it matters.** Measured on `mabi-shipped` with the h3 runner: with the tree written once, a 64-bit caller
got the drawn machine (`GIGABYTE / AERO 15 X9`, drawn UUID) and a 32-bit caller got this host's
(`Intel Corp. / QCCFL357…`, `d7:79:65:b9:…` = the machine-id). `core/start_mabi.sh` now writes the tree twice
(`identity_reg_tree` for both views), deletes both on rebuild, re-runs when the second view is missing, and
`identity show` prints `32-bit view: present|MISSING`.

**Flip on:** `core/start_mabi.sh identity apply` (it re-writes when `wow64_view()` fails), then
`core/start_mabi.sh identity show` → `32-bit view: present`. **Flip off:** there is no supported off; to test
the off state, `wine reg delete HKLM\Software\WOW6432Node\Wine\Identity /f` in a scratch prefix and re-probe.

**Prove it:** `env MABI_GAMEDIR=~/Games/mabi-shipped MABI_RUNNER=wine-12.0rc1-h3 core/start_mabi.sh wine
Z:\<repo>\build\probe\smbscan32.exe | grep -E 'UUID|str\[1\]'` → drawn; delete the WOW6432Node tree in a scratch
prefix and the same command returns the host's values while `smbscan64.exe` still returns drawn ones.

**Also in this change, no extra axis to run:** `CX_SUPPORT_ID` is drawn per identity, because `CxSupportId` ships
as one fixed 16-byte blob in Wine's default prefix — `mabi-shipped` and `mabinogi` answered the same
`d1,04,cc,34,…` bytes, which no real fleet of Windows machines does. Existing prefixes keep the shipped value
(their `identity.env` has no `CX_SUPPORT_ID`, and identity writing never re-draws a live identity); a fresh
prefix draws its own, measured in `/tmp/idtest`: `CE7758012248469180A5FA4541754806`.

Breaks NGS:
-
-

Verdict:


## 10. The capability surfaces: SSP package list, TLS, WMI - measured, not A/B-ed yet

**What it is.** Three questions a client can ask without touching the game: which security packages the LSA
exposes (`EnumerateSecurityPackagesW`), whether the TLS stack completes a real HTTPS request
(`WinHttpOpen`/`SendRequest`), and whether the WMI repository answers (`CoCreateInstance(CLSID_WbemLocator)`).
`build/probe/tlsprobe.c`, built 32- and 64-bit, prints all three. A Windows client answers: several packages,
HTTP 200, and a populated repository.

**Measured 2026-12-08.** h3: 4 packages (Schannel + Unified Security Protocol Provider, Negotiate, NTLM),
HTTP 200 through winhttp with and without a proxy, WMI `0x80040154`. GE-Proton11-16: 5 packages (adds
Kerberos), HTTP 200, same WMI answer. So TLS and DNS are **not** gaps — an apparent `getaddrinfo` failure was
an honest NXDOMAIN for a host that does not exist (`launcherauth.nexon.com`; the launcher's real hosts are
`www.nexon.com`, `www.nexon.net`, `support.nexon.net`, `download2.nexon.net`, all answering 30x). WMI is the
one surface where Wine reports "no such component" rather than wrong data, and closing it means the WBEM object
model, not a registry key: not scheduled.

**The one axis here worth a session** is the package list, if a client reads it: h3 has no `Kerberos`,
GE-Proton's wine does, and both binaries carry the Kerberos strings - so it looks gated at run time, not at
compile time. Flip: run the probe under each runner in a scratch prefix and diff; a fix would be the provider
list under `HKLM\System\CurrentControlSet\Control\Lsa`, which `identity` could own like the other values.

Breaks NGS:
-
-

Verdict:

## 11. The Windows version surface — registry only, no runner change (measured 2026-12-09)

**What it is.** The build a client reads from `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion`
(`CurrentBuild`, `CurrentBuildNumber`, `DisplayVersion`, `BuildLab`, `BuildLabEx`, `UBR`,
`CurrentMajorVersionNumber`) and from the PEB (`OSMajorVersion` / `OSBuildNumber`). ntdll's
`version_init()` calls `get_nt_registry_version()` and feeds the PEB from that key
(`dlls/ntdll/version.c`, the `got_win_ver` path into `NtCurrentTeb()->Peb->OSBuildNumber`), so the hive -
not a patch - decides what a process reports. `wine.inf` writes this key into **both views** at prefix
creation, and the hive file spells the 32-bit copy `Wow6432Node` (mixed case), which is why a
case-sensitive grep of `system.reg` for it finds nothing.

**Why it matters.** Everything logged so far answers 10.0 / build 19045 (Windows 10 22H2): a real,
self-consistent surface. `identity win11` moves it to 22631 / 23H2, spelled the way a retail Windows 11
install spells it - major and minor stay 10.0, `CurrentVersion` stays "6.3", `ProductName` stays
"Windows 10 Pro", and only the build, display version and lab strings move. For NGS the risk is not the
number, it is disagreement: a caller that reads the build from the registry and from the PEB has to get
the same value, and it has to agree with `ReleaseId` / `DisplayVersion` / `BuildLabEx`.

**Measured 2026-12-09 on `mabi-z` (h4t runner, 32-bit probe).** With only the 64-bit view written to
22631, the PEB still answered `OS 10.0 build 19045` - a 32-bit caller reads the WOW6432Node copy, and
`wine.inf` had left 19045 there. Writing the 32-bit copy moved the PEB to 22631; `identity win10` moved
it back to 19045. So this axis needs both views written and nothing else. `identity show` now prints
`windows : win11 build 22631 23H2 -- the registry answers 64-bit 22631 / 32-bit 22631`, and
`windows_reg_tree` emits both views.

**Flip on:** `MABI_GAMEDIR=~/Games/<dir> core/start_mabi.sh identity win11` (~25 s; it redraws no
serials, only the version keys, then re-imports the identity). **Flip off:** `identity win10` - that is
`wine.inf`'s own surface, and every session in the run log above ran at 19045, so win10 is both the
default (`MABI_WINDOWS=` controls what a fresh prefix draws) and the control.

**Also landed with this, no extra axis to run.** Two import bugs, found while measuring it, both capable
of shipping a prefix that quietly has no machine identity:

1. `identity_write` and `scrub_host_paths` imported their `.reg` through a `Z:\` path. A prefix whose
   `dosdevices/z:` is gone answers `The file … was not found`, a message neither check looked for, and
   `identity_write` **deletes the Identity tree before importing** - so the failed import left the prefix
   with no identity at all. Measured on `mabi-z`: 5 identity keys in `system.reg` before the run, 0 after,
   and a live `reg query HKLM\Software\Wine\Identity` said `Unable to find the registry key`. `~/Games/mabinogi/pfx`
   and `~/Games/mabi-z` have no `z:`; `~/Games/mabi-e2e` does - which is why these imports used to work.
   Both now stage the file inside `drive_c` and import a `C:\` path, treat *any* output as failure, and
   `identity_verified()` refuses to record `.mabi-identity` until both views read back the drawn disk serial.
2. `system.reg` is not a mirror of live state. After `identity win11` and a `wineserver -w`, the live key
   answered 22631 in both views while `system.reg` still said 19045 and did not contain `22631` anywhere:
   a dirty hive is written out when wineserver *exits*, not when it goes idle. So any `--check` that greps
   the hive for a registry value can report a value no process ever saw - `windows_hive_claim()` became
   `windows_live_claim()` and asks the registry.

**New runner, and what the environment patch is worth.** `wine-12.0rc1-h4` (in `~/Games/ship-runners`,
built by `build/wine12-h1.sh`, all three patches recorded: identity + smbios + env). Behaviour is
identical to the scratch `h4t`: `smbscan32` and a 32-bit `cpuinfo` diff to nothing but free-RAM, and
`ntdll.so` md5 matches (`94462d7c…`). Measured with `tools/envdump.c` (32-bit) in `mabi-z`: under `h3`
the app's own environment block holds **158 variables** - `DISPLAY`, `DBUS_SESSION_BUS_ADDRESS`,
`GDK_BACKEND`, `GTK_MODULES`, `DRI_PRIME`, `CLAUDECODE`, `CI`, `CARGO_*`, the whole `COSMIC_PANEL_*` set -
under `h4` it holds **44**, all Windows-shaped. No Windows desktop session has a D-Bus address or a
Cosmic panel in its process environment, so this is the cheapest tell removed so far. Note also that
`~/Games/runners/wine-12.0rc1-h3/.mabi-build` lists only `identity.patch` while the tree that built it
carried the smbios work too: `h4`'s record is the accurate one.

Breaks NGS:
-
-

Verdict:

## Run log

| run | date | start | variable flipped (command) | uptime | cut / exit | endpoints gone | census csv | dump folder | notes |
|---|---|---|---|---|---|---|---|---|---|
| R00-baseline | 2026-12-06 | 20:02:26 | none (h1 + identity + scrub + VK guard) | **4h49m28s in world**, process gone 00:52:10 | **no revocation** — the **user logged out** (confirmed 12-07): chat `:11023` 00:51:52→54, game `:8002` 00:51:54→56, client still opening connections at 00:51:56, all closed over 8 s; portrait 00:51:54.341 | none gone by the server | `…-201715.csv`, `…-234009.csv` | `logs/bc-20261206-2002-alive/`, `-alive2/`, `-event/` | first identity-on client session; survived every band that ever cut it |
| R01-volserial | | | | | | | | | |
| R02-ntdll-tells | | | | | | | | | |
| R03-vk-layer | | | | | | | | | |
| R04-identity | | | | | | | | | |
| R05-control-d3dx9 | | | | | | | | | |
| R06-h2 | 2026-12-07 | 23:56 | `h1` → `h2` (rebuilt from a neutral path, same identity patch) | 21m | ended by us, no revocation | none | — | — | the build's clean record ends here: h1 had five sessions, this was h2's first and it was cut short by hand, so it is not a cut — see `ngs_status_report.md` §18 |
| R07-h3 | 2026-12-08 | 16:35:06 | `start_mabi.sh runner wine-12.0rc1-h3` (SMBIOS table masked for both bitnesses) | **57m39s in world**, client gone 17:32:45 | chat `52.41.162.90:11023` gone between the 17:32:21 and 17:32:24 samples; game `54.214.176.167:8002` gone by 17:32:26; the client lived ~20 s, opened `34.208.111.89:80` and an extra `:443` in that window, then exited; the launcher stayed up | **both, ~4 s apart, while the process was still alive** | `ngs-watch-20261208-172227.csv` + `-sockets.txt` | `logs/bc-20261208-1732-cut/` | first h3 session. Only one functional file moved vs h2: `wine/x86_64-unix/ntdll.so` 669592 → 669696 |

| R08-win11ver | 2026-12-09 | | `identity win11` then `identity win10` on `mabi-z` (registry only, both views) | n/a (launcher + probes, not in world) | PEB `OS 10.0 build 19045` → `22631` → `19045`, matching the hive in both views | n/a | n/a | n/a | mechanism proven; no in-world session yet, and the h3 runner the main prefix uses still answers 19045 |
## Suggested order and the build work that runs alongside it

Priority: 1 → 2 → 3 on the **h1** baseline, then 8 (`h1` → `h2`) as its own session, then 4 if 1–3 survived;
5 and 6 are not A/B-ed, 7 is control only.

Item 8's build work is finished: `runners/wine-12.0rc1-h2` exists and is verified above, `identity_gen` draws
`SMBIOS_UUID` + system/chassis serials + chassis and asset-tag strings, and `get_system_serial`,
`get_chassis_serial`, `get_board_serial` now consult `HKLM\Software\Wine\Identity\SMBIOS` before
`/sys/class/dmi/id/*` (upstream fallbacks kept, so an identity-less prefix behaves exactly as before). Left on
the build side: strip the shipped `*-windows` images and get `-ffile-prefix-map` into the Windows-side compile —
that goes into a **third** runner (`h3`), never into `h2`, so the `h1`→`h2` session stays single-variable.
Hard rules: `MABI_NO_PIN=1` on every inspection subcommand, and never `runner …`, `identity apply/reset` or
`wine …` against the prefix while a session or a census is live.

## Performance, one variable at a time (nothing here adds an NGS surface)

All of it is DXVK config plus host-side frequency policy: no injection, no affinity, no renicing of the protected
process. `core/start_mabi.sh dxvk <key> <value>` writes one key at a time and refuses a name the linked
`d3d9.dll` does not carry; bare `dxvk` lists the ~45 this build reads; `status` prints the effective line.

Staged now (all config only): `dxvk.maxFrameRate = 60`, `dxvk.hud = fps,frametimes` (the graph is the instrument),
and `dxgi.maxFrameLatency = 2`. The last one is **new versus R00-baseline**, so the next session is R00b, not a
repeat; if the graph looks worse, `core/start_mabi.sh dxvk dxgi.maxFrameLatency` clears it in one command.

Measured starting point (4h49m run): the frame loop owns one core at ~99.7 %, the chip runs at 2.80-2.90 GHz of a
4.50 GHz ceiling, `min_perf_pct=17`, `max_perf_pct=100`, `no_turbo=0`, `hwp_dynamic_boost=1`, RAPL PL1 65 W /
PL2 100 W (root-only), 8-12 DXVK compiler threads, swapchain `Image count: 3`, present mode
`IMMEDIATE (dynamic: yes)`, 97 `ResetSwapChain` + 53 `Setting display mode` in the DXVK log, and 61
`i915 … Atomic update failure on pipe A` in the kernel log.

Try in this order, one per session, judged by the frametime graph:

1. *(staged)* `dxgi.maxFrameLatency = 2` — the queue ran 3 images deep; a shallower queue removes the
   run-ahead-then-stall pattern and cuts input lag.
2. `core/start_mabi.sh dxvk dxgi.syncInterval 1` — FIFO pacing instead of IMMEDIATE plus a sleep limiter, so the
   dGPU is never left idle between frames (the P8-parking hypothesis).
3. Root, host-side, nothing inside the prefix: `echo 50 | sudo tee /sys/devices/system/cpu/intel_pstate/min_perf_pct`
   (today 17 %, so the frame-loop core starts each frame from an idle clock) and optionally
   `echo 100000000 | sudo tee /sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uj` to lift PL1 to PL2.
   `gigabyte-wmi` does **not** bind this board (`/sys/class/dmi/id/board_name` = `LAPQC71B`, no matching alias), so
   there is no EC/fan-control route from Linux — frequency policy and power limit are the whole lever.
4. Free, no config: close the desktop load (last session: `cosmic-term` 17 %, `omp` 8.5 %, `bpytop` 4.2 %,
   `remmina` 2.1 % of a core each — the balancer was migrating the game thread across four physical cores), and
   do not resize or fullscreen-toggle the game window mid-play: each toggle is one of those 97 device Resets.
5. Hardware, biggest single change to the frame path: the panel is on the **iGPU** (`/sys/class/drm/card1-eDP-1`
   connected, `card1` driver `i915`), while `card0` is the 2070 with **DP-1/DP-2/HDMI-A-1 disconnected**. Today every
   frame goes 2070 → copy → i915 scanout through `cosmic-comp` under Xwayland, and that path is what produced the 61
   `i915 … Atomic update failure on pipe A`. A monitor plugged into the 2070 removes the cross-device copy, the
   compositor hop and the i915 deadline misses at once.
6. Untested variable, still open: the session is Wayland (`cosmic-comp` + `Xwayland :1 -rootless`, 8.5 % and 0.7 %
   CPU at idle), not X11 — a native X11 session is a different display path and has never been measured here.
7. Before blaming the game for a toggle that did nothing, confirm DXVK took it:
   `MABI_NO_PIN=1 core/start_mabi.sh wine build/probe/dxvkcfg64.exe` — DXVK prints `Found config env` and then
   `Effective configuration`; a key that appears only in the first block is being ignored.
8. Closed, do not re-open: the DXVK shader cache **is** kept. `/proc/<client>/fd` holds
   `pfx/drive_c/users/<user>/AppData/Local/dxvk/f4f89bd7bbc040d2.dxvk.bin` for the whole session and the game loads
   `Cache: 6 shaders (22 kB)` from it; the launcher's GPU process holds `345fce18d61ce295.dxvk.bin` (64 shaders).
   The client's file has been 22 931 B since 2026-12-04, so nothing new is ever written and `stop`/crashes lose
   nothing. Consequence: shader compiles are not a hitch source here — they all happen at startup.
9. `cap 72` instead of 60: the panel is 144 Hz (`GetAdapterDisplayMode` reports refresh 144), so a 60 fps cadence
   lands on 2 or 3 vsyncs alternately (13.9 / 20.8 ms). 144/2 = 72 is an exact two-vsync cadence. One session, HUD
   frametime graph compared; revert to 60 if the GPU load matters more than the smoothness.
10. Do **not** spend a session on `min_perf_pct` as an anti-hitch measure: measured during a live hitch-prone
    standstill, cores were at 3.50–3.87 GHz and the client took **0 involuntary context switches in 10 s**. It stays
    on the list only as a general load-response measure, and tonight's log already shows the pacing change removed
    the `**skew:**` (381 → 0) and i915 scanout failures (61 → 0).
11. **Now the first thing to try, ahead of every DXVK key: the window extent mismatch.** Live at 08:35, the X
    server reports `"Mabinogi" ("client.exe") 1912x1058+0+0` (the compositor's tile minus 8 px width and 22 px of
    decoration) while the game asks for `Width: 1920 / Height: 1080` — 41 requests for 1920x1080 against 14 that
    ended up 1912x1058, and the swap chain is rebuilt at 1912x1058 **95 times**, one `VK_SUBOPTIMAL_KHR, recreating
    swapchain` every 7-9 s (08:35:26, :35, :42). Every rebuild frees and reallocates three 1080p images, which is
    the 101 ms class of spike, and it is the same thing the old log counted as `97 ResetSwapChain`. Fix it outside
    the game: give that window the whole screen — the game's own **fullscreen / borderless** option, or a COSMIC
    window rule for class `client.exe` (title `Mabinogi`) set floating with decorations off, so the geometry becomes
    1920x1080+0+0. Verify with `grep -c VK_SUBOPTIMAL logs/session-ts.log` — the number must stop climbing while you
    are still playing; it is timestamped by a `tail` alongside the census.
    **Applied at 08:40 and it works.** The window is now `1920x1080+0+0`; `VK_SUBOPTIMAL` went to **+0 per 20 s**
    (frozen at 132 in the census), `ResetSwapChain` stopped at 95 and `Setting display mode` at 32, all three at
    08:41 with nothing logged after. The `max: 438.8 ms` HUD frame belongs to the transition itself — 24 + 16
    `ResetSwapChain` and 32 display-mode sets inside 08:40-08:41 — not to steady state.
    **It survives a full stop + relaunch (Session B, 09:06).** The mode lives in the registry, not in a file:
    `[Software\Nexon\Mabinogi]` holds `"WindowMode"="1"`, `"Width"="1920"`, `"Height"="1080"` (215 values under that
    key — the game's whole option store), so it can also be set from outside with `reg add`. Session B came up at
    `1920x1080+0+0` again and logged **1** `VK_SUBOPTIMAL` in its whole life (the startup one), `+0` per 30 s after.
    Note the window is *borderless*, not exclusive: `_NET_WM_STATE` has no `FULLSCREEN` atom and it is not
    override-redirect, so the compositor still composites it — the PRIME copy of checklist items 5/6 is unchanged.
12. Second suspect, host-side and root-only: the dGPU **idles between frames**. Measured during capped 60 fps play:
    `clocks.sm` 405-915 MHz against a 2100 MHz ceiling, 17-36 % utilisation, 26-41 W,
    `clocks_throttle_reasons.active = 0x…01` (GPU idle). `sudo nvidia-smi -lgc 1200,2100` keeps it out of the idle
    p-state (revert: `sudo nvidia-smi -rgc`), and the census now records `gpu_mhz`/`gpu_util` every row so the A/B is
    readable afterwards. Do this only after item 11, because swapchain churn also idles the GPU.

13. Swap policy, changeable live with no relaunch and nothing inside the prefix. Pop's
    `pop-default-settings-zram.service` (enabled) puts a **16 G zstd zram at priority 1000 ahead of** the 4 G
    encrypted disk swap, and Pop ships **`vm.swappiness=180`**, so cold program memory is compressed into RAM and
    only comes back on demand — the kernel never promotes it back (`SwapCached 0.0 GB`, `pgsteal_proactive 0`).
    Since boot `pgsteal_anon` = 6.86 M pages (**26 GB of program memory pushed to swap**); right now 4.2 GB of data
    is parked in 1.2 GB of RAM. `client.exe` has **0 MB swapped**, but `omp` (1.6 GB), `cosmic-comp` (159 MB),
    `cosmic-files` (150 MB), `python3` (114 MB) and `Xwayland` (77 MB) do — a demand fault on a zstd page inside the
    compositor is a held game frame. The measurement that points here: PSI `io some` ~28 % of wall time while both
    NVMe devices moved **0 MB/s** and zram0 took +1 request — the stall is zram, not disk. At an idle moment:
    `sudo sysctl vm.swappiness=10`, then `sudo swapoff /dev/zram0` (18.3 GB available, safe; it takes a few seconds
    and can itself stall the box), then optionally `sudo swapon /dev/zram0`. Persist with
    `echo vm.swappiness=10 | sudo tee /etc/sysctl.d/99-mabi.conf`.
    **Applied 08:55 — measured, and it is hygiene, not a frame fix.** `vm.swappiness` 180 → 10 (persisted in
    `/etc/sysctl.d/99-mabi.conf`), zram drained 4.5 GB → 0 B, `cosmic-comp` 163 MB and `Xwayland` 79 MB of swapped
    pages back in RAM. But `pgmajfault +1` and `pswpin +1 page` per 15 s, before *and* after: nothing was faulting
    in at all, and `client.exe` held 0 MB of swap — so zstd decompression was never inside a game frame.

14. Two dead ends, measured 08:55, so they are not retried. (a) **`nvidia-smi -lgc` does not work on this
    driver/GPU**: as root it prints `All done.` and `clocks.sm` stays at 885 MHz, while `-q -d CLOCK` answers
    `Applications Clocks … Requested functionality has been deprecated` (driver 595.104.2, Max-Q 2070). Reverted
    with `-rgc`; and at a capped 60 fps the dGPU sits at 15-42 % utilisation with headroom, so it was never a
    convincing bottleneck. (b) **The `PSI io` ~30 % is not the game**: a 20 s D-state sampler shows exactly two
    sources — `kworker/u49:2+i915_flip`, the iGPU page-flip worker waiting on vblank (normal blocking that PSI
    accounts as io), and `tccd`, the Tuxedo Control Center daemon (pid 915) polling EC sensors. Zero i915/DRM
    messages in the kernel log for the window. `sudo systemctl disable --now tccd` is free if you never use the
    Tuxedo UI.
15. The relaunch moved a second variable, so do not read Session B as a clean restart test. Session A's
    `session.log` logged `DXVK: v3.1.1-198-g829e377d2d5cf4b-pcos`; Session B logged
    `DXVK: v3.2-11-ga541938e36e0587-GE-Proton(dirty)`, and the prefix's `d3d9/dxgi/d3d11` are now **real files**
    whose md5 matches `GE-Proton11-16-x86_64` (`start_mabi.sh status`: `gpu pin : pinned; wine runs
    wine-12.0rc1-h1`). If B behaves better than A, DXVK 3.2-11 is a candidate alongside the restart.
16. **The panel is 144 Hz; the game is capped at 60 — that is a 2.4× hold pattern.** `i915_display_info`
    reports the eDP (BOE NV156FHM-N4G) scanout as `"1920x1080": 144 342050 1920 2080 1080 1142` — 342.05 MHz
    over 2080×1142 = 144.00 Hz, EDID matches. With `dxvk.maxFrameRate = 60` and present mode **IMMEDIATE** (the game
    asks for no vsync), cosmic-comp must hold each game frame for 2 or 3 refreshes (13.9 / 20.8 ms), so the mean
    frametime looks perfect while the display cadence is uneven, and an IMMEDIATE present can land mid-refresh.
    **Staged for the next launch: `cap 72`** (72 × 2 = 144 exactly → every frame held for exactly 2 refreshes).
    If hitches survive that, the next single variable is `dxvk dxgi.syncInterval 1` (FIFO: presents queue on vblank
    instead of self-timed sleeps). Revert with `cap 60`.
17. **The network is not it — measured, not assumed.** On the live game socket
    (`client.exe` → 35.160.179.201:11021): `rtt 101-126 ms` with `rttvar 4.6 ms`, `minrtt 87.7 ms`, chat socket
    143/18 ms, `TcpRetransSegs` delta **0** over 60 s, and 90 s of per-second sampling never showed a delivery gap
    (`rcv_rtt 361 ms` = the server's own burst cadence, ~10 data segments/s, 1.4 MB in ten minutes). Wi-Fi is the
    only uplink (`enp61s0` NO-CARRIER): signal −46 dBm, quality 64, `discarded 0`, 6 missed beacons total. So
    ~100-143 ms is the permanent input delay to AWS us-west-2; it does not spike, and nothing about it is periodic.
    Local CPU is not the cause either: `client.exe` 1.08 cores of 12 (`dxvk-frame` 40 %, main thread 36 %),
    `BlackCipher64` 26 %, loadavg 2.5-3.3, run-queue wait 0 ms across 90 s, and `read_bytes` for the whole session
    only 38 MB (no asset streaming).
18. **The freeze is the game's own main thread — 120 s of 200 ms per-thread CPU sampling, Session C (cap 72).**
    Instrument: `dxvk-frame`'s `schedstat` timeslice count per window; a window with zero timeslices means the
    renderer produced nothing at all. Runs found: `09:44:24.96/26.52/28.08/29.66` (0.2 s each, ~1.5 s apart) and
    `09:45:28.88 (0.2 s), 30.89 (0.6 s), 32.45, 34.04, 35.61 (0.4 s)` — clusters about 60 s apart, and inside a
    cluster a blackout every ~1.5 s. `12` of `600` windows idle (2 %). An earlier 60 s window caught `72` of `600`
    (12 %) inside a heavier cluster.
    Attribution during those windows: **every DXVK thread does nothing** (`dxvk-frame 0 ms`, `dxvk-cs 1 ms`,
    `dxvk-submit 0`, `dxvk-queue 0`, `dxvk-descriptor 0`), while `client.exe`'s main thread (tid = pid) alone burns
    **2.67 s of the 2.87 s total process CPU** — about one core pegged, and it is *computing*, not blocked. Process
    CPU rate: 1.40 cores outside the freezes, 1.20 cores inside. So the render path, GPU, compositor and network are
    all bystanders; the game's logic thread stops feeding frames because it is busy with something of its own.
    Not testable by stack sampling here: `gdb`/`perf` attach = ptrace on an NGS-protected process, which is exactly
    what the anti-cheat watches for. Test it through game behaviour and build choice instead.
19. Candidate variables for the main-thread blackout, in the order worth trying: (a) **what the player is doing**
    when the cluster hits — effects/combat, area change, warehouse-inventory, or UI (each points at a different
    subsystem); (b) **game-side scene/effect cost**: `[Software\Nexon\Mabinogi]` has `"NoEffectOption"="0"`,
    `"DummyCharRenderMode"="0"`, `"UseWideMode"="1"` and 210 other option values — flipping effects off is a real
    Mabinogi option and is free to try; (c) **runner A/B**: launch with `MABI_RUNNER=$HOME/Games/runners/GE-Proton11-16-x86_64`
    and re-run the same sampler — if the clusters are larger or more frequent on wine-12.0rc1-h1, the blackout has a
    Wine-side contributor, which is the project's central question anyway.

New census columns (2026-12-07): `sw_subopt` (cumulative `VK_SUBOPTIMAL_KHR, recreating swapchain` in
`session.log`), `d3d_reset` (cumulative `D3D9DeviceEx::ResetSwapChain`), `gpu_mhz`, `gpu_util`, `majflt` (system
`pgmajfault`), `swap_mb` (swap in use). All cumulative — read the delta between rows, not the value.
