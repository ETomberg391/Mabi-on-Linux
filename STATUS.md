# Status — 2026-12-04

Working notes for the AppImage / GUI work — handoff detail lives here, user docs in `README.md`
and `core/README.md`.

## Where things stand

| Area | State |
|---|---|
| `core/install_mabi_debian.sh` (0 → launcher bootstrap) | works; `--check` clean except "no client" (needs a login) |
| `core/start_mabi.sh` (play / stop / status / hud / cap / probe) | works against a live prefix |
| `mabi-launcher.sh` + `ui/` (own window, health check, install job, settings, log, folder setting) | verified in a real browser at `http://127.0.0.1:41788/` |
| AppImage `dist/Mabinogi-Launcher-x86_64.AppImage` (980 K) | builds; `cli dir`, `cli deps` verified from the extracted bundle |
| Nexon launcher login window | **solved 2026-12-04**: Wine's builtin i386 `d3d9.dll`/`dxgi.dll` in `SysWOW64` — both scripts pinned only `system32`; `play` re-pins both arch trees |
| 16 GB game client in the default folder | downloaded: `pfx/drive_c/Nexon/Library/mabinogi` (16 GB), launcher up and rendering on `GE-Proton11-16` |

## The problem that was open on 2026-12-03 — resolved 2026-12-04

**Cause: Wine's builtin i386 `d3d9.dll`/`dxgi.dll` sitting in `SysWOW64`.** `nexon_client.exe` is PE32, so
it loads the 32-bit dll, and on a builtin Chromium's GPU process never starts — the login `BrowserWindow`
is created hidden and shown on first paint, so no window ever appears. Both the prefix seed
(`files/share/default_pfx`) and a plain `wineboot` leave that pair there, and until today
`install_mabi_debian.sh` and `start_mabi.sh` pinned `system32` only, on the assumption that Wine ≥ 9 serves
32-bit apps from the 64-bit dlls — it does not when a `SysWOW64` dll of that name exists. `dxvk_stale` and
`--check` only looked at `system32` too, so both interfaces reported everything clean. The pre-revamp
installs worked because Proton's own `proton` tool copies DXVK into both arch trees; replacing it with
hand-seeding dropped that half. Measured: copying the builtins back reproduces the windowless run and
`--check` fails with `prefix d3d dlls are not <runner>'s copies: d3d9/syswow64 dxgi/syswow64`;
`start_mabi.sh play` re-pins and `Nexon Global Launcher` 1024×650 maps `IsViewable` with a
`--type=gpu-process` child, still up at 120 s. The record below and the hypotheses after it are kept —
every one of them is wrong, but each test is reusable.

Symptom in the fresh default prefix (`~/Games/mabinogi`, launcher 322 files, `bin/` 271 MB):

1. `nexon_launcher.exe` (frozen-Python bootstrap) starts, maps a 360×152 window **"Nexon Updater"**,
   then exits with `return code : 0` (`nexon_launcher_report.txt`).
2. `nexon_client.exe` — Electron 22 coreapp, **PE32 (32-bit)** — does start (confirmed by running it
   directly through `start_mabi.sh wine`). Its own log (`enable_debug` marker turns DEBUG on) stops at

     ```
     \main.js:84 - app start 4.7.15
     __conf\config.js:177 - Nexon Launcher version: nxl-hotfix-26.11.27-814-9f9210d-coreapp-4.7.15 sessionId: ...
     __utils\localdb.js:38 - Session file not found: C:\users\steamuser\AppData\Roaming\NexonLauncher\nxa_session.db
     ```

   and never reaches `localization\localization.js:19`, which the working prefix prints next.
   Depending on the run, a `nexon_client.exe` window is mapped at t≈3 s and then disappears, or the
   process sits there mapped and never paints. Wine reports **no** unhandled exception and no
   crashpad dump is written, so nothing dies noisily.
3. `nexon_runtime.exe` (`nrt.log`: `zmq mode : stdio`, `==> started pubsub server`,
   `==> forward_lines start`) and the Chromium `CrGpuMain` / `CrUtilityMain` children survive, so
   `status` / `probe` keep saying "running" after the UI is gone.

The same coreapp in `~/Games/mabi-t5` reaches, today, with these very scripts:

```
localization\localization.js:19 - locales_by_regions : {...}
mclient\main.js:21 - "User Data" in Windows Registry: {}
\main\windows-handler.js:218 - open_window => main login
\main\windows-handler.js:121 - create_window => main https://nxl.nxfs.nexon.com/nxl/login?index_tag=live
```

So the divergence is between `localdb.js:38` and `localization.js:19` — inside
`app.on('ready')` → `initConfig()` → `runModules()` (`main/m-loader.js`) in `main.js`.

### Ruled out, each by a direct A/B

| Suspect | How it was excluded |
|---|---|
| Wine build | GE-Proton 11-16 and dwproton 11.0-17 in the *same* prefix stop at the same log line |
| VC++ runtime dlls | every copy in the prefix (`system32` and `syswow64`) md5-matches the runner's own; `mabi-t5` holds symlinks into dwproton and works |
| winetricks verbs | this prefix had `vcrun2010/2012/2013/2015 d3dcompiler_43 d3dx9`; dlls re-pinned afterwards, still stops |
| Chromium launch args | the full Lutris set (`--no-sandbox --disable-gpu-sandbox --disable-features=CalculateNativeWinOcclusion --disable-backgrounding-occluded-windows --disable-renderer-backgrounding --disable-background-timer-throttling`) changes nothing |
| Launcher install files | the two launcher folder trees are identical; `app.asar` md5 `4ad39e341b0ec74c1152d3c3f569f609` in both |
| `bin/config.json`, `bin/modules`, `bin/nexon_client/bin`, registry `Install Directory` / `User Data="{}"` | identical in both prefixes |
| GPU sandbox | `--disable-gpu-sandbox` is set; the old `GPU process exited unexpectedly` loop is gone |

### The ranked hypotheses — all of them wrong, kept because each test is reusable

1. **The `disable-gpu` marker file.** `main.js:74` turns `...\Nexon Launcher\disable-gpu` into
   `app.commandLine.appendSwitch('disable-gpu')`. That marker exists in the failing prefix and *not*
   in `mabi-t5` — it is my own leftover from an earlier GPU experiment, and a never-painting window is
   exactly what a disabled GPU path in Electron looks like.
   Test: `rm` that marker (and the other stray file `bin/nexon_client/resources/app.asar.orig`) in
   `~/Games/mabinogi/pfx/.../Nexon Launcher/`, then `./core/start_mabi.sh play`.
2. **Stdio IPC to `nexon_runtime.exe`.** `play` starts Wine with `</dev/null`
   (`core/start_mabi.sh`, play case: `wine_env setsid "$WINE" "$EXE" "${ARGS[@]}" >"$LOG" 2>&1 </dev/null &`),
   while `nexon_runtime.exe` runs a ZeroMQ pubsub in **stdio** mode and `main/m-loader.js`
   `require`s `nrt-api/nrt`. An EOF-on-stdin pubsub could leave the coreapp blocked.
   Test: `/tmp/stdin-test.sh` runs the launcher with a stdin that stays open
   (`sleep 70 | … start_mabi.sh wine nexon_launcher.exe --disable-gpu-sandbox`) and samples.
3. **Electron profile state.** The only profile difference found: `mabi-t5` has
   `WebStorage/` and `databases/`, the failing prefix does not.
   Test: rename `AppData/Roaming/NexonLauncher` (fresh profile), and separately copy the
   `mabi-t5` one in, and re-run each.
4. **Stale single-instance lock / orphans.** A previous session's `Cr*` children and Wine
   `SingletonLock` in the profile can make the next coreapp exit at once.
   Test: `stop`, delete `Singleton*` in the profile, relaunch.
5. **The regions fetch feeds the missing step.** `localization.js:19` prints `locales_by_regions`, and
   the direct `--enable-logging=stderr --v=1` run shows the app fetching
   `https://nxl.nxfs.nexon.com/launcher/regions/1/config.json` and
   `https://pre-nxl.nxfs.nexon.com/launcher/preview_mode_default_products.txt` (TLS finished) — but in
   another run that fetch never happened, so ordering is racy and worth pinning down with `--v=2`.
6. **Still no crash signature.** Get one with `winedbg --command "run; bt; quit" …nexon_client.exe`,
   or `WINEDEBUG=+seh,+loaddll` with crashpad's handler parked, and check whether crashpad's database
   directory exists in the profile at all (no dump has ever been written).

## Known-good references on this box

- `~/Games/lutris-test/pfx` — 17 GB, complete and verified in the original project: the client is
  there (`drive_c/Nexon/Library/mabinogi`, 16 GB, `appdata/Client.exe` 107 MB). Its working
  configuration is `~/.var/app/net.lutris.Lutris/config/lutris/games/mabinogi-lutris-test.yml`:
  custom wine `GE-Proton11-16-x86_64/files/bin/wine`, `ntsync: true`, `esync: true`,
  `DXVK_CONFIG: dxvk.hud = fps; dxvk.maxFrameRate = 144; dxgi.hideNvidiaGpuInfo = True`,
  and the `launch_args` list quoted above. Original script:
  `~/Desktop/apps/mabi/start_mabi-2026-11-30-original.sh`; guide:
  `~/Desktop/apps/mabi/Mabinogi-Linux-2026.md` ("Login + client download (~16 GB into
  `C:\Nexon\Library`) | verified").
- `~/Games/mabi-t5/pfx` — reaches `open_window => main login` today with the current scripts
  (dwproton), launcher tree identical to the failing prefix.
- `~/Games/mabinogi/ab-umu/pfx` — 17 GB, client present from an old umu A/B.

## Files involved

Our side:

- `core/start_mabi.sh` — `ARGS` (line 45, `MABI_ARGS` override), the play case (the
  `</dev/null` + `>"$LOG" 2>&1` redirection and the restart-once monitor), `launcher_window()`
  (xwininfo + `_NET_WM_PID` matching), `game_pids` / `other_sessions` (why orphans read as "running"),
  `link_dxvk` / `RUNTIME_DLLS` pinning.
- `core/install_mabi_debian.sh` — verbs, dll pinning, `--check`.
- `mabi-launcher.sh`, `ui/cgi-bin/mabi-api.sh`, `ui/index.html`, `mabi-webview` — the interface.

Launcher side (inside the prefix, under `drive_c/Program Files (x86)/Nexon/Nexon Launcher/`):

- `nexon_launcher.exe` (bootstrap; `python37.dll`, `bin/python37.zip`, `bin/modules/*.pyc`)
- `nexon_runtime.exe`, `nrt.log`, `nexon_launcher_debug.log`, `nexon_launcher_report.txt`
- markers read by the coreapp: `enable_debug` (DEBUG logging, `main.js:69`), `disable-gpu`
  (`appendSwitch('disable-gpu')`, `main.js:74`)
- `bin/nexon_client/nexon_client.exe` + `bin/nexon_client/resources/app.asar`, whose code paths are:
  `/main.js:65-150`, `/main/m-loader.js` (requires `nrt-api/nrt`, `__utils/windows-api`),
  `/main/modules/__utils/localdb.js:38` (last line printed),
  `/main/modules/localization/localization.js:19` (first line missing),
  `/main/windows-handler.js:218 / :121 / :214`
- profile: `drive_c/users/steamuser/AppData/Roaming/NexonLauncher/` — `nxa_session.db`,
  `apps-settings.db`, `installed-apps.db`, `Preferences`, `Local State`, `window-state.json`,
  and in the working prefix also `WebStorage/`, `databases/`

## Fixed 2026-12-04

- **Both arch trees pinned.** `link_src <dll> <arch>` in both scripts; the pin loop and the md5 check walk
  `system32:x86_64` and `syswow64:i386` (`nvapi64`→`nvapi` for i386, `nvofapi64` skipped — the build ships
  no 32-bit copy). `status` prints both sizes, `--check` names the dll and the tree that disagrees.
- **Prefix creation is python-free.** The runner's `proton` wrapper route, `--no-proton-prefix` and the
  "not made by a Proton tool" `FAIL` are gone: seeding `default_pfx` is the only path.
- **`core/README.md` corrected**: the "prefix origin" config row and the windowless-run troubleshooting row
  replaced by the measured cause, the "`SysWOW64` deliberately gets no d3d dlls" sentence reversed, and
  `--disable-gpu-sandbox` downgraded from "measured necessary" to inherited (that measurement was taken on
  a prefix with this same file pair wrong).

## Fixed 2026-12-03

- **Health check lied about WebKitGTK.** `ldconfig -p | grep -q …` under `set -o pipefail` reports
  failure *on success*: `grep -q` exits at the first match and the producer dies of SIGPIPE. The box
  has `libwebkit2gtk-4.1-0` 2.52.6 and was told to install it. Same class fixed at every
  `cmd | grep -q` in the core scripts (`dpkg-query`, `dpkg --print-foreign-architectures`,
  `ps -o stat=`, `xprop _NET_WM_PID`): match a captured value, not a pipe. `mabi-webview --check`
  passes, so the launcher does open its own window.
- **One game-folder setting, honoured everywhere.** `~/.config/mabinogi-launcher/config`
  (`GAMEDIR=`, `RUNNER=`), precedence env → saved → default, resolved identically by
  `core/start_mabi.sh`, `core/install_mabi_debian.sh`, `mabi-launcher.sh`, `ui/cgi-bin/mabi-api.sh`.
  New: `mabi-launcher.sh cli dir [PATH]`, CGI `dir` / `setdir` (token-gated), and a "Where the game
  lives" card with free space. Verified: token gate, a path with a space (`urldecode`), env override,
  and the AppImage bundle driving the same setting.

## Known, not yet acted on

- Orphan `Cr*` / `nexon_runtime.exe` processes make `status` report "running" when the UI is gone;
  `stop` clears them. Reporting is not the bug, but it should distinguish "launcher UI up" from
  "leftovers".
- `probe` prints a `client=` path that does not exist when the client was never installed; the health
  check reports the same fact as an explicit FAIL.
- `busybox` exists as `/usr/bin/busybox` but is not dpkg-owned (`dpkg-query` says not-installed); the
  interface needs it and works.
