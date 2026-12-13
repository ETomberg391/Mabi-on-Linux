# Why the defaults are what they are

Rationale moved out of the scripts' header comments so the scripts stay readable. Nothing here is a claim that
anything is solved; each entry names what was measured, on what, and when. The session-by-session data lives in
`ngs_status_report.md` and `STATUS.md`.

## No Python anywhere, at install time or at play time

umu-launcher and Proton's own `proton` wrapper (`#!/usr/bin/env python3`) are both out: the runner build's wine is
called directly against the prefix, and the prefix is seeded from that build's `files/share/default_pfx` by
`install_mabi_debian.sh`. `files/bin/wine cmd /c ver` answers `Microsoft Windows 10.0.22000` in 1.3 s and prints
`ntsync: up and running` — Wine takes ntsync from the kernel by itself, without Proton's env juggling.

What a Proton compatibility tool does, and where each piece happens here:

| Proton step | here |
|---|---|
| link DXVK's dlls into the prefix | `link_dxvk` in `start_mabi.sh`, self-healing on every launch |
| `PROTON_DXVK_D3D8=1` | pointless without the wrapper; `d3d8.dll` is linked like the others (the build ships it for both arches) |
| `PROTON_USE_XALIA` / `XALIA_SUPPORTED_ONLY` | still needed: those two are read by Wine in this build, not by a wrapper, and they are what starts `xalia.exe` |
| winetricks through protonfixes | `$RUNNER/protonfixes/winetricks`, a plain `/bin/sh` script |

apt's winetricks is avoided: it `Depends: wine`, which drops a second Wine on the box.

Nothing wraps the process tree — no container, no launcher framework — so `wineserver -k` scoped to one prefix is
enough to tear a session down.

## Which wine build is the default

One account against the NA live server with BlackCipher loaded; each number is client uptime when NGS cut it;
GE-Proton11-16's DXVK v3.2-11 was md5-pinned into the prefix in every case (2026-12-05):

| build | client uptime at the cut |
|---|---|
| wine 11 (GE-Proton11-16, Staging) | 5m56s, 10m41s, 12m29s, 24m58s |
| wine 10 (dwproton-10.0-26, CachyOS) | 27m58s, 43m21s, 95m30s |
| wine-12.0-rc1 unpatched | 21m16s |
| wine-12.0rc1-h1 / -h2 | 22m44s, ~30m (ended at character select), 1h55m, 2h36m, 4h49m28s with no revocation at all |

wine 10's shortest is 3m29s past wine 11's longest, which is why wine 10 was the default before wine 12; the h1/h2
sessions straddle the wine 10 and wine 11 ranges, so the build is a correlation and nothing claims the kick is
solved. All seven early runs are the same account, several on one day, and the builds were never alternated in a set
order. The cut looks the same every time: the same NGS dialog, game and chat sockets cut within ~3 s of each other,
BlackCipher's helper and both in-process module mods intact before and after, no dump.

`h1`'s installed tree predates the patch revision committed and carries no `.mabi-build` record, so h1 cannot be
reproduced from the repository as it stands; h2 is h1's recipe recompiled against the committed patch.

The earlier claim that dwproton-11.0-17 "never got past the login page" was wrong: the window detector was looking
for the old CEF window while the launcher was already running its Electron coreapp. Both wine builds reach the game
and both get cut; what separates them so far is only session length.

## What each patch closes

- **h3 = h2 + `build/wine-12.0rc1-smbios.patch`.** `GetSystemFirmwareTable("RSMB")` is answered by
  `create_smbios_data()` in `dlls/ntdll/unix/system.c`, which in h1/h2 reads `/sys/class/dmi/id/*` unconditionally:
  probed with `build/probe/smbscan{32,64}.exe`, h2 returned this box's real BIOS (Intel Corp. / QCCFL357…), board
  (LAPQC71B) and type-1 UUID (the host machine-id) to both bitnesses — the identity patch never covered that path.
  h3 reads the same `HKLM\Software\Wine\Identity\SMBIOS` keys the iphlpapi half uses and keeps the sysfs read as the
  fallback, so a prefix with no keys still answers the real table. The bitness half is a registry matter, not a code
  one: wineserver redirects `HKLM\Software\X` to `WOW6432Node` for a 32-bit caller (`server/registry.c`) while the
  `+reg` trace prints the unredirected path, so an Identity tree written once is invisible to the 32-bit client.
  `identity_write` in `start_mabi.sh` lays the tree down in both views and `identity show` says whether the 32-bit
  view is there.
- **h4 = h3 + `build/wine-12.0rc1-env.patch`.** Measured with `tools/envdump.c` built 32-bit, one run per prefix, same
  probe, same box (2026-12-09):

  | prefix | wine | variables in the block | what is in them |
  |---|---|---|---|
  | mabinogi | h3 | 155 | `DISPLAY`, `DBUS_SESSION_BUS_ADDRESS`, `LD_LIBRARY_PATH`, `SSH_AUTH_SOCK`, `XAUTHORITY`, `USER`/`LOGNAME`, `HOME`/`PATH`/`PWD` under `WINE_HOST_*` — the invoking shell, replayed |
  | mabi-h4e2e | h4 | 43 | no Unix environment imported at all |

  What h4 still gives the client: the 43 variables are Windows-shaped but 11 of them are Wine's own, and their values
  name the layer, the prefix and the host user outright — `WINELOADER`, `WINECONFIGDIR`, `WINEDATADIR`, `WINEDLLDIR0`,
  `WINEHOMEDIR` (`=\??\unix\home\…`), `WINEUSERNAME`, `WINEUSERLOCALE`. Those are not the imported Unix environment;
  they are names ntdll puts into the block itself, so a guard only has to call
  `GetEnvironmentVariableW(L"WINEHOMEDIR")` to learn what it is running on and whose account it is. The count of 43
  makes the patch look finished, and it is not.

- **Verified for h4** on a prefix built from nothing by the installer (`mabi-h4e2e`, 2026-12-09): the login page paints
  (16.88 % bright in the content band; a blank page measures ~0.1 %), the client ran 38 minutes with no revocation, and
  the published asset extracts and smoke-tests clean (`wineboot`, `cmd /c ver` = `Microsoft Windows 10.0.19045`, 32-bit
  wow64 `cmd.exe`, identity marker intact).

## Build reproducibility requirements

`--build-prefix /opt/mabinogi-runner` (the baked prefix) and a build root with no user name in it
(`MABI_BUILDDIR=/var/tmp/mabi-winebuild`): bundled sub-builds like `libs/ffmpeg` bake the source path into builtin
DLLs, and `build/runner-tarball.sh` refuses to publish an asset that names this box.

## No winetricks VC++ verbs by default

The prefix carries the wine build's own `msvcr80..140` set in both arches (seeded from `files/share/default_pfx`, whose
entries are relative symlinks into the build) and the launcher runs on that. Every prefix where the vcrun verbs put
Microsoft's copies there instead dies the same way — see the note above the verb list in step 4 of the installer. On a
2026-12-12/13 install on a second box the launcher's own runtime step froze; cancelling it cost nothing, because the
dlls were already there.

## Prefix/runner precedence, and the bug that fixed

Precedence is `$MABI_RUNNER` (one-off), then `$PREFIX/.mabi-runner` (written by the installer and by `runner NAME`),
then the box-wide saved `RUNNER=` line, then `RUNNER_DEFAULT`. The prefix record has to outrank the saved line: the
pairing belongs to one prefix, while the saved line is one value for the whole box and `$MABI_GAMEDIR` (the web picker,
the AppImage) points at a different folder than the one that wrote it. Measured 2026-12-08: a prefix the installer had
just built with `wine-12.0rc1-h3` was launched with `wine-12.0rc1-h2` because an older `runner wine-12.0rc1-h2` line in
`~/.config/mabinogi-launcher/config` won, and `play` then relinked that prefix's 1333 builtin dll links onto h2 — the
fresh install was no longer the one the installer built, and a wine A/B stopped being one variable. `runner NAME` writes
both the marker and the setting, so an intentional switch still lands on the right prefix.

`RUNNER_DEFAULT` matches what `build/runner-tarball.sh` publishes and what the installer creates, so an unmarked prefix
gets the build a fresh install would have made. Driving a prefix with another build re-pins its d3d and VC++ dlls to
that build's copies (`runner NAME` on the spot, `play` re-checks with `dxvk_stale` / `runtime_stale`), so a switch is
complete rather than half-applied.

## The client only starts from the launcher

The `/P:` token the launcher hands `Mabinogi.exe` lives about 3600 s, so `wine Mabinogi.exe /P:…` started by hand from
the client folder just exits.
