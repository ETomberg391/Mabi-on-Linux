#!/usr/bin/env bash
# start_mabi.sh -- one command for Mabinogi on this box.
#
#   ./start_mabi.sh                       start (Nexon launcher route, the verified path)
#   ./start_mabi.sh stop                  shut the game/launcher down cleanly
#   ./start_mabi.sh status                runner, prefix, install size, GPU, current toggles
#   ./start_mabi.sh dxvk KEY VALUE      set one DXVK/dxgi option (bare `dxvk` lists what this build reads)
#   ./start_mabi.sh cap 144|0|auto|N     DXVK frame cap (auto = the panel's refresh, 0 = uncapped)
#   ./start_mabi.sh options [show|cheap|lowgpu|native|K=V..] the game's own graphics/entity options (game side)
#   ./start_mabi.sh load [SECS] [HUDFPS]  how loaded the engine's single logic thread is
#   ./start_mabi.sh wine CMD...           wine command in this prefix (winecfg, regedit, cmd...)
#   ./start_mabi.sh winetricks VERB...    winetricks verb in this prefix (vcrun2015, d3dx9, ...)
#   ./start_mabi.sh probe                 key=value state for the web interface (one per line)
#   ./start_mabi.sh diagnose            blank-window report: ok / fix / note per thing that can stop the page painting
#   ./start_mabi.sh kick [SECONDS]      reconstruct a finished session: Nexon kick vs GPU device-lost vs clean exit
#   ./start_mabi.sh bundle              reports + logs + versions into logs/mabi-report-*.tar.gz to attach to a bug report
#   ./start_mabi.sh update [--force]    is a newer launcher AppImage / published runner out there (GitHub, cached a day)
#   ./start_mabi.sh directx [--check|--revert|--only n]  Microsoft's DirectX runtime, from Microsoft's package
#   ./start_mabi.sh prereq [show|--revert|--force]  the launcher's own DirectX/VC++ dependency gate
#   ./start_mabi.sh watch [EVERY [UNTIL]] sample this prefix until the session ends (session-end census)
#   ./start_mabi.sh ngs [status|start|stop|run|keep|chain|dbg|install|stub|real] the Nexon Game Security Service
#   ./start_mabi.sh runner [NAME]      list the wine builds on this box, or pick one (re-pins the dlls)
#   ./start_mabi.sh gpu show|hide|default  what GPU DXVK reports to the game (GPU-reporting A/B)
#   ./start_mabi.sh gpucheck [SECS]  what GPU DXVK will report in this prefix, without playing
#   ./start_mabi.sh display [probe|--low]  what the monitor is set to (--low = the small-card clamp), host and prefix
#   ./start_mabi.sh gpupin [NAME|default|follow]  which build supplies the pinned d3d/vkd3d/nvapi dlls
#   ./start_mabi.sh identity [show|list|use NAME|new NAME|reset|apply|win10|win11|verify]
#                       the machine this prefix answers as: hostname, disk, volume, firmware table and the
#                       Windows version surface. `identity list` shows the machines to choose from
#                       (core/identities/ plus $GAMEDIR/identities/), `identity use NAME` applies one,
#                       `identity new NAME` saves this prefix's as an editable profile of your own.
#   ./start_mabi.sh scrub              rewrite registry values that name this host's filesystem
#   ./start_mabi.sh registry          import core/registry/ fixups (the fix for a blank login page)
#   MABI_DLLOVERRIDES='kerberos=;msv1_0='  extra WINEDLLOVERRIDES entries -- the dll-mapping A/B
#                                          (report §12). `status` prints the whole set and `watch` counts
#                                          the mappings, so a run proves the mapping changed rather than
#                                          assuming it did. An empty value (`dll=`) disables a Wine builtin.
#   MABI_IDENTITY=NAME  machine profile to draw for a fresh prefix (core/identities/NAME.env); once a
#                       folder has an identity.env, its PROFILE line is what applies, so two game folders
#                       can answer as two different machines on one box.
#
# No Python anywhere, at install time or at play time: the runner build's wine is called directly against the
# prefix -- no umu-launcher, no Proton wrapper, no container. What each Proton compatibility step becomes here
# (dxvk linking, d3d8, xalia, winetricks) is written up in notes/script-rationale.md.

set -uo pipefail

# Where the game lives and which wine build runs it are one setting, saved at
# ~/.config/mabinogi-launcher/config by the launcher's folder control (`dir`), and read the same way by
# the interface's CGI and by install_mabi_debian.sh. Precedence: explicit environment (what the launcher
# exports when it calls this script, and what install_mabi_debian.sh uses to drive a prefix under test),
# then the saved choice, then the default -- so running this file from a terminal cannot end up driving a
# different prefix from the one the window is showing.
SETTINGF=${XDG_CONFIG_HOME:-$HOME/.config}/mabinogi-launcher/config
setting_get() { [[ -r $SETTINGF ]] && sed -n "s/^$1=//p" "$SETTINGF" | tail -1; }
setting_set() { # setting_set KEY VALUE -- rewrite one key, keep the rest, never write a blank
    local key=$1 val=$2
    [[ -n $val ]] || return 1
    mkdir -p "${SETTINGF%/*}" 2>/dev/null || return 1
    { grep -v "^$key=" "$SETTINGF" 2>/dev/null; printf '%s=%s\n' "$key" "$val"; } >"$SETTINGF.tmp" &&
        mv "$SETTINGF.tmp" "$SETTINGF"
}
GAMEDIR=${MABI_GAMEDIR:-$(setting_get GAMEDIR)}; GAMEDIR=${GAMEDIR:-$HOME/Games/mabinogi}
PREFIX="$GAMEDIR/pfx"
INSTALL="$PREFIX/drive_c/Nexon/Library/mabinogi"
# The client only starts from the launcher: the /P: token it hands Mabinogi.exe lives ~3600 s, so
# `wine Mabinogi.exe /P:...` straight out of the client folder just exits.
# Runner precedence: explicit $MABI_RUNNER (a one-off), then the build this prefix records as its own
# ($PREFIX/.mabi-runner, written by the installer and by `runner NAME`), then the box-wide saved choice, then
# RUNNER_DEFAULT. The prefix record outranks the saved line because that line is one value for the whole box
# while $MABI_GAMEDIR can point at a different folder. `runner NAME` moves wine and re-pins that prefix's d3d
# and VC++ dlls to it on the spot (`play` re-checks on every launch), so a switch is complete, not half-applied.
# The session lengths behind these defaults, and the precedence bug that set this order: notes/script-rationale.md.
RUNNER_DEFAULT=wine-12.0rc1-h5
# The wine build to fall back to when RUNNER_DEFAULT is not installed, and the build whose DXVK / vkd3d-proton /
# nvapi / ICU copies go into a prefix whose own wine build ships no DXVK.
GPU_DEFAULT=GE-Proton11-17-x86_64
# The runners folder -- the same one core/install_mabi_debian.sh downloads into, and MABI_RUNNERS overrides both.
# The two scripts have to agree, or a prefix made by one gets its builtin dll links pointed at a build the other
# never downloaded.
RUNNERS=${MABI_RUNNERS:-$HOME/Games/runners}
RUNNER_MARKER=$(cat "$PREFIX/.mabi-runner" 2>/dev/null)
RUNNER_SETTING=$(setting_get RUNNER)
RUNNER=${MABI_RUNNER:-${RUNNER_MARKER:-${RUNNER_SETTING:-$RUNNERS/$RUNNER_DEFAULT}}}
if [[ -z ${MABI_RUNNER:-} && -n $RUNNER_SETTING && -n $RUNNER_MARKER && $RUNNER_SETTING != "$RUNNER_MARKER" ]]; then
    echo "note  : this prefix records $(basename "$RUNNER_MARKER"), so wine is that build -- not the box-wide" \
         "RUNNER=$(basename "$RUNNER_SETTING"), which belongs to whichever folder last ran \`runner\`." \
         "Switch this prefix with: ${0##*/} runner $(basename "$RUNNER_SETTING")" >&2
fi
if [[ ! -x $RUNNER/files/bin/wine && $RUNNER == "$RUNNERS/$RUNNER_DEFAULT" ]] &&
   [[ -x $RUNNERS/$GPU_DEFAULT/files/bin/wine ]]; then
    # Only the *default* falls back: a build someone chose and did not install must stay an error, not
    # quietly become a different wine.
    echo "note: $RUNNER_DEFAULT is not installed -- wine falls back to $GPU_DEFAULT; get the default with core/install_mabi_debian.sh --runner $RUNNER_DEFAULT" >&2
    RUNNER=$RUNNERS/$GPU_DEFAULT
fi
# A bare build name (what --runner and the web picker speak) resolves under the runners folder; a path is
# taken as given.
[[ $RUNNER == /* ]] || RUNNER="$RUNNERS/$RUNNER"
# Which build supplies the GPU side (d3d9/dxgi/d3d11/d3d8/d3d12, vkd3d, nvapi, icu) is separable from which
# wine build runs the game, and it has to be: dwproton-10.0-26 ships DXVK v2.7.1 while the GPU side that has
# run this client on this box is GE-Proton11-16's v3.2-11. Without the split, a wine A/B moves two things at
# once. `gpupin NAME` freezes the GPU side; `runner NAME` deliberately does not touch it. Resolution:
# $MABI_GPU, then this prefix's own record ($PREFIX/.mabi-gpu, written by gpupin and by the installer), then
# the saved GPUBUILD setting, then GPU_DEFAULT; a build that ships no DXVK falls back to the wine build
# itself, which is what `gpupin follow` asks for. The prefix record outranks the global setting because the
# pairing belongs to one prefix while the setting is one line for the whole box: installing a second game
# folder, or pointing an install at a scratch runners folder to test the published asset, rewrote the first
# folder's GPUBUILD and moved DXVK under it (measured 2026-12-07). The web api already reads the prefix's
# .mabi-runner ahead of the setting for the same reason.
GPU_BUILD=${MABI_GPU:-$(cat "$PREFIX/.mabi-gpu" 2>/dev/null)}
[[ -n $GPU_BUILD ]] || GPU_BUILD=$(setting_get GPUBUILD)
case $GPU_BUILD in
    '') # Nothing recorded anywhere. A published runner carries its own DXVK / vkd3d / nvapi / ICU set, and
        # the installer pins the prefix to exactly that build, so following the wine build is the default;
        # GPU_DEFAULT only partners a build that ships none of its own. Measured 2026-12-13: h4's
        # files/lib/wine/dxvk copies are byte-identical to GE-Proton11-16's (both `dxvk v3.2-11-ga541938e3`,
        # i386 d3d9 md5 865336d2e74250eb3c311f617195618a), so a prefix that had been pinned to GE re-pinned to
        # h4 with not one file in system32/syswow64 changing.
        [[ -d $RUNNER/files/lib/wine/dxvk ]] && GPU_BUILD=$RUNNER || GPU_BUILD=$RUNNERS/$GPU_DEFAULT ;;
    /*) ;;
    *)  GPU_BUILD="$RUNNERS/$GPU_BUILD" ;;
esac
case $GPU_BUILD in ''|"$RUNNER") GPU_BUILD=$RUNNER ;; *) [[ -d $GPU_BUILD/files/lib/wine/dxvk ]] || GPU_BUILD=$RUNNER ;; esac
WINE="$RUNNER/files/bin/wine"
WINESERVER="$RUNNER/files/bin/wineserver"

# The runner holds x86_64 and i386 binaries only. Name the architecture wall here, because the symptom it
# produces - the launcher's frame plus a DXVK HUD crawling at ~0.2 fps, the page body never arriving -
# is otherwise indistinguishable from a prefix or d3d pin problem.
if [[ $(uname -m) != x86_64 ]]; then
  printf 'note  : this runner is x86_64-only and this kernel reports %s. If a translated session (binfmt,\n' "$(uname -m)"
  printf '        Box64) started it anyway, expect exactly this: window frame and HUD paint, the page never\n'
  printf '        loads. Nothing in the prefix changes that -- see README (Requirements).\n' >&2
fi
WT="$RUNNER/protonfixes/winetricks"
EXE="$PREFIX/drive_c/Program Files (x86)/Nexon/Nexon Launcher/nexon_launcher.exe"
# The set below is exactly what the installs verified working on this box run the launcher with
# (GE-Proton11-16, both arch trees pinned to that build's DXVK copies). Three switches are known-bad
# and must not come back:
#   --in-process-gpu  kills the Electron coreapp ~10 s in:
#                       wine: Unhandled exception 0x80000003 ... nexon_client+0x4980099: int3
#   --disable-gpu     the login page loads (did-finish-load in nexon_runtime_debug.log) and the window
#                     maps, but the frame never presents correctly: white with black bands.
#   --enable-logging=stderr (with --v=1)  nexon_runtime talks ZeroMQ over stdio (nrt.log: "zmq mode :
#                     stdio"), so Chromium's log lines corrupt the launcher's IPC and the tree dies ~20 s in.
# Nothing below has been shown to be individually necessary; these are the switches the installs that
# render correctly were started with.
ARGS=(${MABI_ARGS:---no-sandbox --disable-gpu-sandbox --disable-features=CalculateNativeWinOcclusion --disable-backgrounding-occluded-windows --disable-renderer-backgrounding --disable-background-timer-throttling})
# The launcher UI is now Nexon's Electron coreapp (bin/nexon_client/nexon_client.exe), not the old
# CEF page. Its GPU child can die on start ("GPU process exited unexpectedly: exit_code=1", retried
# three times) -- the shape that reproduces is a SysWOW64 left on Wine's builtin i386 d3d9/dxgi, which
# the pinning below replaces. --disable-gpu-sandbox is forwarded by the bootstrap to the client and is
# kept because the verified setup carries it: the measurement here that credited it alone with stopping
# the crash loop was taken on a prefix with that file pair wrong, so it is inherited, not re-verified.
# --in-process-gpu, the flag the old CEF launcher needed, must stay away: it moves the GPU code into
# the client process itself, where it dies on an int3 (wine: Unhandled exception 0x80000003 in
# Chrome_InProcGpuThread) and the launcher window vanishes seconds after "Loading Nexon Launcher".
ENVF="$GAMEDIR/mabi.env"
LOG="$GAMEDIR/logs/session.log"   # one log per game folder: two prefixes on one box must not overwrite each other's session
# Steam Deck model from DMI (Jupiter = LCD, Galileo = OLED). Used for unified-memory labels, the sysfs
# display fallback (the panel's DRM mode is portrait 800x1280 rotated to 1280x800) and Deck-specific hints.
DECK_MODEL=''
case "$(cat /sys/class/dmi/id/product_name 2>/dev/null)" in
    Jupiter) DECK_MODEL='Steam Deck LCD' ;;
    Galileo) DECK_MODEL='Steam Deck OLED' ;;
esac
# A freeze or a GPU fault is diagnosed out of this file, and `play` truncates it: on the GM107M box the first
# failure's DXVK block (`Failed to create built-in graphics pipeline: -13`) was gone before the second attempt
# even started, so only the second fault survived to be read at all. Keep the last three attempts.
rotate_log() { # rotate_log - $LOG -> $LOG.1 -> .2 -> .3, newest first, before a session overwrites it
    local i n=3
    [[ -f $LOG && -s $LOG ]] || return 0
    rm -f "$LOG.$n"
    for ((i = n - 1; i >= 1; i--)); do [[ -f $LOG.$i ]] && mv -f "$LOG.$i" "$LOG.$((i + 1))"; done
    mv -f "$LOG" "$LOG.1"
}
# `export MABI_GAMEDIR=... MABI_RUNNER=...` is how an A/B is driven, but an export left behind in an
# interactive shell silently moves every later run to another prefix and another wine build: the saved
# config keeps saying one pair while the session is another. Name what is inherited, so a run can never
# be quiet about what it actually was.
env_oneoff() { # env_oneoff - the MABI_* one-offs sitting in the environment, nothing if none
    local k out=''
    for k in MABI_GAMEDIR MABI_RUNNER MABI_GPU MABI_DLLOVERRIDES MABI_ARGS MABI_NO_PIN MABI_NO_IDENTITY MABI_NGS MABI_IDENTITY; do
        # AppRun exports MABI_GAMEDIR as the normal path, so under the launcher it is not an A/B accident; the
        # warning meant for hand-set one-offs fired on every `status` call from the window (machine-B report,
        # notes/HANDOFF-v1.0.11.md defect 5).
        [[ $k == MABI_GAMEDIR && -n ${MABI_FROM_LAUNCHER:-} ]] && continue
        [[ -n ${!k-} ]] && out+="${out:+ }$k=${!k}"
    done
    printf '%s' "$out"
}
# The game client is appdata\client.exe -- lowercase, and a different exe from the launcher's own
# bin\nexon_client\nexon_client.exe. Measured from the launcher's breadcrumb store
# (`Launch command:  C:\Nexon\Library\mabinogi\appdata\client.exe code:1622 verstr:248 ver:248
# locale:USA env:Regular setting:file://data/features.xml log…`). The old pattern had `Client\.exe`
# with a capital C, which matched neither, so the game was invisible to play's running-check, to
# `status`, and to `stop` -- a playing client was only ever cleared by the wineserver kill. GAME_ROLE
# tells the game from the launcher by demanding a path separator, so nexon_client.exe never reads as it.
# \.aes is in the pattern because BlackCipher's helper images are separate processes in a healthy session
# (CyderBits: BlackXchg.aes at +7.5 s, BlackCipher64.aes at +9.9 s, both alive for 20 min of play), and Nexon's
# own troubleshooting says a leftover BlackCipher breaks the next NGS init -- so they belong to 'stop' too.
# nexon_agent.exe / dxwsetup.exe / cmd.exe are the launcher's runtime-redist step: after the client
# downloads, the launcher runs `nexon_agent.exe install` -> `cmd.exe /c …\redist\directx\dxwesetup.exe`, and on
# a box that cannot reach Microsoft from inside the prefix that process parks in ntsync_schedule with three
# sockets open for 48 minutes (notes/dev_notes.md, 2026-12-09, second box). With none of these names in the pattern,
# `stop` on exactly that state printed "nothing running" and exit 0. cmd.exe is here on purpose: a cmd started
# in this prefix is this prefix's process, and game_pids still demands WINEPREFIX=$PREFIX in its environment.
GAME_PAT='nexon_launcher\.exe|nexon_runtime\.exe|nexon_client\.exe|xalia\.exe|[Cc]lient\.exe|Mabinogi\.exe|DwarfAxe\.exe|NGService\.exe|\.aes|nexon_agent\.exe|dxwsetup\.exe|dsetup32\.exe|cmd\.exe'
GAME_ROLE='[\\/]client\.exe|Mabinogi\.exe|DwarfAxe\.exe'
LAUNCHER_ROLE='nexon_(launcher|runtime|client)\.exe'
# The dll set the prefix carries, in the layout Proton's own setup_dll_files produced: DXVK's
# d3d11/d3d10core/d3d9/dxgi/d3d8 (pinned "native" in dll_overrides), vkd3d-proton's d3d12 pair and
# the libvkd3d-* libraries Wine's wined3d imports (copied, never pinned), plus dxvk-nvapi and ICU.
# Two measured facts fix this shape:
#  - with no pins Wine answers with its builtin dxgi: the launcher runs on the iGPU (0 MiB on the
#    RTX 2070), and a prefix without the libvkd3d trio dies at once
#    (err:module:import_dll Library wined3d.dll ... not found).
#  - the d3d12 pair is copied in but left *unpinned*: a fresh GE-Proton prefix built on this box reaches
#    the launcher UI on Wine's builtin d3d12, and Mabinogi's client is D3D9, so a native D3D12 buys
#    nothing here. Lutris pins it native and works as well; the older note here ("pinning it kills the
#    launcher's GPU process in every prefix") came from the pre-Electron launcher and does not reproduce.
DXVK_DLLS='d3d9 d3d11 d3d10core dxgi d3d8'
VKD3D_DLLS='d3d12 d3d12core'
VKD3D_LIBS='libvkd3d-1 libvkd3d-shader-1 libvkd3d-utils-1'
EXTRA_DLLS='nvapi64 nvofapi64 openvr_api_dxvk icuin68 icuuc68 icudt68'

# Which names gpupin / link_dxvk place, from GPUBUILD rather than from RUNNER (the lists above, without the
# .dll). A prefix whose GPU dlls are pinned to another build -- which is how this project runs DXVK at all --
# must not have them pulled back to the wine build's copies just because the wine build changed.
GPU_OWNED="$DXVK_DLLS $VKD3D_DLLS $VKD3D_LIBS $EXTRA_DLLS"

# And the names the client ships for itself, which must be answered by the client's own file and never by
# Wine's builtin. Same reason as the GPU set, opposite direction: leaving them to `link_runner_dlls` puts a
# builtin link back where a real Windows image belongs. Why this one matters: `game_dll_src` below.
GAME_OWNED='d3dx9_43'

# A prefix picks which Wine implementation a builtin DLL *is* by the links its creator left in
# drive_c/windows/system32 (x86_64) and syswow64 (i386): every one of the ~600 links points inside that
# runner's files/lib/wine/<arch>-windows, and changing the runner afterwards leaves them behind. Measured
# on this box: a prefix built by GE-Proton11-16, run with the patched wine-12.0rc1, still loaded
# GE-Proton's i386 iphlpapi.dll, so a patched builtin never reached 32-bit processes -- which is exactly
# the architecture Nexon's launcher (and its anti-cheat) runs as. Only links, and copies of Wine-built
# images (they carry a `Wine builtin DLL` marker), are repointed: a real Windows dll that winetricks or an
# installer put there is left alone, and dlls that are simply absent are left for Wine to create itself.
# The GPU set is the exception inside the exception -- see GPU_OWNED below.
link_runner_dlls() { # link_runner_dlls - repoint builtin dll links that belong to another runner
    local pair dir arch src src_r dst f target n total=0 name link
    for pair in 'system32 x86_64' 'syswow64 i386'; do
        dir=${pair% *}; arch=${pair#* }
        src=$RUNNER/files/lib/wine/$arch-windows
        [[ -d $src ]] || continue
        src_r=$(readlink -f "$src")
        dir=$PREFIX/drive_c/windows/$dir
        [[ -d $dir ]] || continue
        # One find over the directory instead of one readlink per link. Measured 2026-12-13: the per-link form
        # forked 1321 readlinks inside every command -- probe and play included -- and that pass alone was 2 s of
        # the 3 s each 5 s page poll cost. %l prints the link's stored target, which settles the overwhelmingly
        # common case (the link already points at this runner) without resolving anything. Only a link that fails
        # that test pays the readlink -f, and on a prefix that is already correct there are none.
        local -A stored=()
        while IFS=$'\t' read -r name link; do stored[$name]=$link; done \
            < <(find "$dir" -maxdepth 1 -type l -printf '%f\t%l\n' 2>/dev/null)
        n=0
        for f in "$src"/*; do
            [[ $f == *.dll || $f == *.sys || $f == *.exe ]] || continue
            name=${f##*/}
            dst=$dir/$name
            if [[ -n ${stored[$name]+set} ]]; then
                case ${stored[$name]} in
                    "$src"/*|"$src_r"/*|"$RUNNER"/*) continue ;;
                esac
                target=$(readlink -f "$dst")
                [[ $target == "$src_r"/* ]] && continue
                # Proton's DXVK/vkd3d images carry the builtin marker too (measured: GE-Proton11-16's
                # dxgi.dll contains `Wine builtin DLL`), so the marker cannot tell a GPU pin from a
                # leftover of the old runner. Those names are GPUBUILD's to place, not RUNNER's.
                case " $GPU_OWNED $GAME_OWNED " in *" ${name%.dll} "*) continue ;; esac
                grep -qF 'Wine builtin DLL' "$target" 2>/dev/null || continue
            elif [[ -f $dst ]]; then
                case " $GPU_OWNED $GAME_OWNED " in *" ${name%.dll} "*) continue ;; esac
                grep -qF 'Wine builtin DLL' "$dst" 2>/dev/null || continue
            else
                continue
            fi
            ln -sf "$f" "$dst" && (( n++ ))
        done
        # stderr, not stdout: this runs at the top of every command, including `probe` (the web interface parses
        # key=value lines) and `display --raw` (the installer reads `OUTPUT RES HZ`), where a fresh prefix's
        # relink notice was being read as part of the panel mode.
        (( n )) && printf 'relinked %d builtin dlls in %s to %s\n' "$n" "$dir" "$RUNNER" >&2
        total=$(( total + n ))
    done
    return 0
}

# --- the game's own options -------------------------------------------------------------
# Client.exe keeps its graphics and social-display settings as REG_SZ values under
# HKCU\Software\Nexon\Mabinogi and rewrites the whole set when it exits, so they can only be
# changed while the game is stopped. Frame rate in a crowd on this engine is main-thread work per
# visible player -- measured on this box: 70 fps alone in a field, 8.9 fps with ~15 players on
# screen while the GPU sat at 36 % and 360 MHz -- so these game-side values, not Wine or DXVK, are
# the ones that buy it back.
OPT_KEY='HKCU\Software\Nexon\Mabinogi'
OPT_KEYS='NoEffectOption UseWholeEffect OthersErgEffect OthersItemEnhanceEffect UseGlowEffect
    UseFootStepEffect Shadow ReflectionDetail MonsterNameShow OthersGuildNameShow PetAndPartnerNameShow
    WindowMode Width Height FSAA FSAAQuality SelfErgEffect SelfItemEnhanceEffect UseMyEffect'
# The last eight are listed so a person can SEE them in `options show` before changing them by hand: the
# GM107M box's fault turned on Width/Height being the deciding value (its 2026-12-12 report, section 2), and
# `options cheap` used to print a restore command that could not put that session back, because those keys
# were not tracked here. WindowMode is tracked but no preset touches it: every working and every faulted
# session on that box ran WindowMode=0, so windowed mode is untested and stays the user's choice.
# everything on that list at its cheapest: no effects at all, no shadows, no reflections, no
# nameplate text for other players' guilds or pets (all done on the main thread, per player).
OPT_CHEAP=(NoEffectOption=1 UseWholeEffect=0 OthersErgEffect=0 OthersItemEnhanceEffect=0
    UseGlowEffect=0 UseFootStepEffect=0 Shadow=0 ReflectionDetail=0 MonsterNameShow=0
    OthersGuildNameShow=0 PetAndPartnerNameShow=0)
# The small-card preset. Box 3 (GM107M GTX 860M, 2048 MiB, driver 580.196.07, DXVK v3.2-11-ga541938e3-GE)
# is the case this exists for: at its panel's 1920x1080 the client faulted five times in nine minutes with
# `NVRM: Xid 13 ... Class 0000b097 ... Offset 000034a8` on a compute channel plus a VK_ERROR_DEVICE_LOST
# loop, and with this set at a clamped pixel count it played two full sessions with 0 device-lost and
# 898/2048 MiB used. Adapter identity is NOT part of it: the same report re-ran the fault with both
# hideNvidiaGpu keys False and faulted identically, so this preset changes pixel count, effects and
# nameplates and says nothing about the GPU ids the game is told.
OPT_LOW=(NoEffectOption=1 UseWholeEffect=0 OthersErgEffect=0 OthersItemEnhanceEffect=0 UseGlowEffect=0
    UseFootStepEffect=0 Shadow=0 ReflectionDetail=0 MonsterNameShow=0 OthersGuildNameShow=0
    PetAndPartnerNameShow=0 SelfErgEffect=0 SelfItemEnhanceEffect=0 UseMyEffect=0 FSAA=0 FSAAQuality=0)
LOWGPU_PX=${MABI_LOWGPU_PX:-1000000}   # the pixel ceiling the resolution half clamps to
opt_get() { # opt_get KEY -> the value the game last wrote, empty if it never wrote one
    # Wine's reg query answers with CRLF lines, so the last field of the value line carries a trailing \r; that
    # \r lands inside `options show` and inside the "old -> new" line, where the terminal renders it as a break.
    regq "$OPT_KEY" /v "$1" |
        awk -v k="$1" '$1 == k { sub(/\r$/, "", $3); print $3 }'
}
opt_set() { # opt_set KEY VALUE
    wine_env "$WINE" reg add "$OPT_KEY" /v "$1" /t REG_SZ /d "$2" /f >/dev/null 2>&1
}

opt_apply() { # opt_apply KEY=VALUE... - write each value and print the old one next to it
    local kv k v old
    for kv in "$@"; do
        k=${kv%%=*}; v=${kv##*=}; old=$(opt_get "$k")
        opt_set "$k" "$v"; printf '  %-24s %s -> %s\n' "$k" "${old:-<unset>}" "$v"
    done
}

opt_snapshot() { # opt_snapshot -> reg-export the whole option key into logs/ and print its path
    # The whole key, not just the values a command touches: resolution and window mode live in the same key,
    # and a restore that cannot put them back is what made the box's A/B one-way.
    # `absent` when the key is not there, nothing when the export itself failed. A fresh prefix has no option
    # key at all and reg export fails exactly as an error does, which is the every-time case for the preset the
    # installer queues on a new install -- so the two are told apart instead of reported as one failure.
    local snap="$GAMEDIR/logs/options-$(date +%Y%m%d-%H%M%S).reg"
    if ! regq "$OPT_KEY" >/dev/null; then printf 'absent'; return 0; fi
    if wine_env "$WINE" reg export "$OPT_KEY" 'C:\windows\tmp\mabi-options.reg' /y >/dev/null 2>&1 &&
       [[ -s "$PREFIX/drive_c/windows/tmp/mabi-options.reg" ]]; then
        cp -f "$PREFIX/drive_c/windows/tmp/mabi-options.reg" "$snap"
        rm -f "$PREFIX/drive_c/windows/tmp/mabi-options.reg"
        printf '%s' "$snap"
    fi
}

self_cmd() { # self_cmd -> a command a person can still paste later.
    # Under the AppImage this script lives in /tmp/appimage_extracted_*, which the runtime deletes when the
    # launcher closes, so every "run this" line the interface showed quoted a path that was gone by the next
    # session (measured 2026-12-13: the `options restore` line, the identity repair lines, the low-gpu note).
    # build/AppRun exports the .AppImage path as MABI_APPIMAGE; a checkout has none and keeps its own $0.
    [[ -n ${MABI_APPIMAGE:-} ]] && { printf '"%s" cli' "$MABI_APPIMAGE"; return; }
    printf '%s' "$0"
}

snap_names() { # snap_names FILE -> the value names a `reg export` file holds, one per line.
    # Wine writes these snapshots the way Windows does: UTF-16LE with a BOM. Grepping them as text finds
    # nothing, which is how a restore decided every value was missing. iconv is glibc, so no new package.
    if [[ $(od -An -tx1 -N2 "$1" 2>/dev/null | tr -d ' \n') == fffe ]]; then
        iconv -f UTF-16LE -t UTF-8 "$1" 2>/dev/null
    else
        cat "$1"
    fi | tr -d '\r' | sed -n 's/^"\([^"]*\)"=.*/\1/p'
}

opt_undo() { # opt_undo SNAP [INDENT] -> how to get back, for each way a snapshot can end
    local snap=$1 ind=${2:-}
    case $snap in
        absent) printf '%sno option key yet, so nothing to snapshot -- the values above are what the game starts from\n' "$ind" ;;
        '')     printf '%ssnapshot failed (reg export answered nothing) -- undo value by value with the lines above\n' "$ind" ;;
        *)      printf '%sback to what it was: %s options restore %s\n' "$ind" "$(self_cmd)" "$snap" ;;
    esac
}

panel_px() { # panel_px -> "W H" of the mode this box is displaying; host first, the prefix's D3D9 answer if not
    local out res hz
    read -r out res hz < <(host_mode) || true
    [[ -n $res ]] || read -r res hz < <(probe_mode 32) || true
    [[ $res =~ ^([0-9]+)x([0-9]+)$ ]] && printf '%s %s' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    return 0
}

low_mode() { # low_mode -> the panel mode clamped to LOWGPU_PX, aspect kept, both sides a multiple of 8
    local pw ph
    read -r pw ph < <(panel_px) || true
    [[ $pw =~ ^[0-9]+$ && $ph =~ ^[0-9]+$ ]] || return 1
    awk -v w="$pw" -v h="$ph" -v t="$LOWGPU_PX" 'BEGIN{
        if (w*h <= t) { nw=w; nh=h } else { k=sqrt(t/(w*h)); nw=int(w*k/8)*8; nh=int(h*k/8)*8 }
        if (nw < 640) { nw=640; nh=int(640*h/w/8)*8 }
        printf "%dx%d\n", nw, nh }'
}

lowgpu_pairs() { # lowgpu_pairs -> the KEY=VALUE list the small-card preset writes, resolution first
    local wh
    if [[ ${1:-} != nores ]] && wh=$(low_mode); then
        printf 'Width=%s\nHeight=%s\n' "${wh%x*}" "${wh#*x}"
    fi
    printf '%s\n' "${OPT_LOW[@]}"
}

wedged_summary() { # wedged_summary -> "pid state MiB" per game pid, for the panel's running line
    local p st rss out=''
    for p in $(game_pids); do
        [[ -r /proc/$p/stat ]] || continue
        st=$(awk '{print $3}' "/proc/$p/stat" 2>/dev/null)
        rss=$(awk '/VmRSS/{print $2}' "/proc/$p/status" 2>/dev/null)
        out+="${p} ${st:-?} $(( ${rss:-0} / 1024 ))M "
    done
    printf '%s' "${out% }"
}

watch_limit() { # watch_limit VALUE -> sets WATCH_LIMIT to seconds; bare number = seconds, s/m/h allowed.
    # A value bash cannot use in arithmetic ($((SECONDS + 2h))) errors at run time, inside the sampling
    # loop, and leaves a census that writes a header line and nothing else -- which is how two 2026-12-07
    # monitoring runs recorded nothing at all. Parse it here, and say so before any file is opened. The
    # result goes out through a global: a helper called in $( ) cannot exit the script, and a first version
    # of this one printed its error and let the caller carry on with an empty limit.
    local v=$1 n u
    [[ $v =~ ^([0-9]+)([smh]?)$ ]] || die "watch UNTIL takes seconds or an s/m/h suffix (900, 15m, 2h), not '$v'"
    n=${BASH_REMATCH[1]}; u=${BASH_REMATCH[2]}
    case $u in m) n=$(( n * 60 )) ;; h) n=$(( n * 3600 )) ;; esac
    (( n > 0 )) || die "watch UNTIL must be at least 1 second"
    WATCH_LIMIT=$n
}

# --- machine identity ---------------------------------------------------------------
# A short list of machine identifiers survives deleting and recreating a prefix, and every item on it comes
# out of the host kernel rather than out of the prefix: the burned-in
# MAC of each interface, the disk's serial number, and the distribution hostname. (MachineGuid is generated
# per prefix and the fake C:\ volume serial is the same for every Wine install on earth, so neither of those
# says anything about this box.) The patched build -- ~/Games/build/wine-12.0rc1, patch saved as
# build/wine-12.0rc1-identity.patch -- answers those out of the registry instead:
#     HKLM\Software\Wine\Identity                             StorageVendor StorageProduct StorageRevision
#                                                           StorageSerial StorageBusType
#     HKLM\Software\Wine\Identity\Adapter\<unix interface>    Description FriendlyName MacAddress
#     HKLM\Software\Wine\Identity\SMBIOS\<value name>         board / system / BIOS strings
#     ...\CurrentControlSet\Control\ComputerName\ComputerName the name wineboot mirrors into
#                                                           ActiveComputerName and Tcpip\Parameters\Hostname
# Model strings stay with the real hardware on purpose: the adapter name, the disk model, the board and the
# CPU are shared by every machine of this model, so they identify nothing, and swapping them for a random
# ASUS/Intel mix would leave a machine no driver set could describe consistently. Only what is unique to
# this box changes per prefix -- MAC, disk serial, hostname, C:\ volume serial. Against an unpatched wine
# the registry keys are inert; the volume serial is not a patch, it is a file mountmgr already understands.
IDENTF="$GAMEDIR/identity.env"   # data, not code, and copyable: one identity per game folder
IDENT_DEFAULT_PROFILE=aero15-2019     # the machine every verified prefix has always answered with
ident_profile() { # ident_profile -> the machine profile this game folder uses; MABI_IDENTITY wins for a
    # fresh prefix, the PROFILE line in identity.env wins once one has been drawn, so `identity use` is
    # per game folder and two game folders can answer as two different computers.
    local p=${MABI_IDENTITY:-}
    [[ -n $p ]] || p=$(ident_get PROFILE)
    printf '%s' "${p:-$(ident_default)}"; }
# The shipped default used to be one fixed machine -- the 2019 Coffee Lake-H laptop every verified session here
# has run on -- which on a 2014 Haswell laptop puts a 2019 GIGABYTE BIOS next to `Family 6 Model 60`. That is the
# exact contradiction `identity use` refuses when a person chooses it, drawn automatically by the default: read on
# the GM107M box 2026-12-11 as `cpu match : MISMATCH`. A fresh prefix now draws the shipped profile whose
# MATCH_CPU agrees with the CPU it sees, and keeps aero15-2019 when nothing fits, so an unknown CPU still gets a
# complete table from a real machine rather than none. Existing prefixes are untouched: their PROFILE line is
# already written, and `identity use` still overrules both.
ident_default() { # ident_default -> the shipped profile that fits the CPU this prefix reports
    local cpu f n m
    [[ -z ${MABI_IDENTITY:-} ]] || { printf '%s' "$MABI_IDENTITY"; return 0; }
    [[ -f $PREFIX/system.reg ]] || { printf '%s' "$IDENT_DEFAULT_PROFILE"; return 0; }
    cpu=$(identity_cpu_string)
    if [[ -n $cpu ]]; then
        for f in "${0%/*}"/identities/*.env; do
            [[ -f $f ]] || continue
            m=$(sed -n 's/^MATCH_CPU=//p' "$f" | head -1)
            [[ -n $m ]] && grep -Eq "$m" <<<"$cpu" && { n=${f##*/}; printf '%s' "${n%.env}"; return 0; }
        done
    fi
    printf '%s' "$IDENT_DEFAULT_PROFILE"; }
profile_file() { # profile_file NAME -> the file behind a profile, the game folder's own first. Names are
    # filtered to [A-Za-z0-9._-] because they come from a UI dropdown as well as a terminal.
    local d n=${1//[^A-Za-z0-9._-]/}
    [[ -n $n ]] || return 1
    for d in "$GAMEDIR/identities" "${0%/*}/identities"; do
        [[ -f $d/$n.env ]] && { printf '%s' "$d/$n.env"; return 0; }
    done
    return 1; }
profile_names() { # profile_names -> every profile name once, shipped and user-made
    local d f
    for d in "${0%/*}/identities" "$GAMEDIR/identities"; do
        [[ -d $d ]] || continue
        local f; for f in "$d"/*.env; do [[ -f $f ]] || continue; f=${f##*/}; printf '%s\n' "${f%.env}"; done
    done | sort -u; }
machine_lines() { # machine_lines NAME -> the SMBIOS_* lines of one profile. The per-unit half (UUID,
    # serials, hostname, volume serial, MACs) stays generated: two prefixes sharing a profile must never
    # answer with the same UUID. An unknown name says so and falls back to the default rather than leaving
    # a prefix with no SMBIOS block at all.
    local f
    if f=$(profile_file "$1"); then
        grep -E '^SMBIOS_' "$f"
    else
        echo "identity    : no profile '$1' (looked in ${0%/*}/identities and $GAMEDIR/identities) -- using $IDENT_DEFAULT_PROFILE" >&2
        machine_lines "$IDENT_DEFAULT_PROFILE"
    fi; }
identity_cpu_string() { # identity_cpu_string -> the CPU identifier this prefix answers with. Read live,
    # because HKLM\HARDWARE is built at boot and never lands in system.reg.
    regq 'HKLM\HARDWARE\DESCRIPTION\System\CentralProcessor\0' /v Identifier |
        tr -d '\r' | sed -n 's/.*REG_SZ[[:space:]]*//p' | head -1; }
identity_cpu_ok() { # identity_cpu_ok NAME -> 0 when the profile's MATCH_CPU agrees with that CPU. A 2019
    # Intel laptop board reported next to a Ryzen identifier is a louder mismatch than Wine's own default table,
    # so a disagreement is refused until the user overrides it.
    local f m cpu
    f=$(profile_file "$1") || return 0
    m=$(sed -n 's/^MATCH_CPU=//p' "$f" | head -1)
    [[ -n $m ]] || return 0
    cpu=$(identity_cpu_string)
    [[ -n $cpu ]] || return 0
    grep -Eq "$m" <<<"$cpu"; }
identity_list() { # identity_list - the profiles this folder can use, and which one it is using
    local n f m cur; cur=$(ident_profile)
    echo "identity    : machine profiles (this folder uses '$cur')"
    while read -r n; do
        f=$(profile_file "$n"); m=$(sed -n 's/^MATCH_CPU=//p' "$f" | head -1)
        printf '  %-24s %s%s\n' "$n" "${f#"$GAMEDIR"/}" "${m:+   [cpu: $m]}"
    done < <(profile_names)
    echo "            : '$(self_cmd) identity use NAME' applies one to this prefix; '$(self_cmd) identity new NAME'"
    echo "            : saves the one this prefix answers with as an editable profile of your own"; }
identity_use() { # identity_use NAME - rewrite this folder's identity with one profile's SMBIOS block
    [[ -f $PREFIX/system.reg ]] || die "no prefix at $PREFIX -- run core/install_mabi_debian.sh"
    local name=${1:-} tmp
    [[ -n $name ]] || { echo "identity    : use takes a profile name -- '$(self_cmd) identity list' shows them" >&2; return 1; }
    profile_file "$name" >/dev/null || { echo "identity    : no profile '$name'" >&2; identity_list; return 1; }
    if ! identity_cpu_ok "$name"; then
        [[ ${MABI_IDENTITY_FORCE:-} = 1 ]] || {
            echo "identity    : '$name' does not match the CPU this prefix answers with: $(identity_cpu_string)" >&2
            echo "            : an unmatched board/BIOS pair is inconsistent by itself; set MABI_IDENTITY_FORCE=1 to apply it anyway" >&2
            return 1; }
    fi
    # The per-unit half of the table survives a profile swap: a profile names a machine model, never this
    # prefix's UUID or serials. Dropping them would send the prefix back to the UUID Wine builds out of
    # /var/lib/dbus/machine-id, which is the marker this whole identity exists to remove.
    local uu=$(ident_get SMBIOS_UUID) sys_ser=$(ident_get SMBIOS_SystemSerial) chs_ser=$(ident_get SMBIOS_ChassisSerial)
    tmp=$(mktemp)
    grep -v '^SMBIOS_\|^PROFILE=\|^MATCH_CPU=' "$IDENTF" >"$tmp" || true
    printf 'PROFILE=%s\n' "$name" >>"$tmp"
    machine_lines "$name" >>"$tmp"
    if [[ -z $uu ]]; then
        uu=$(rand_str 32 '0-9a-f'); uu="${uu:0:8}-${uu:8:4}-4${uu:13:3}-$(rand_str 1 '89ab')${uu:17:3}-${uu:20:12}"
        sys_ser=$(rand_str 12 '0-9A-Z'); chs_ser=$sys_ser
    fi
    printf 'SMBIOS_UUID=%s\nSMBIOS_SystemSerial=%s\nSMBIOS_ChassisSerial=%s\n' "$uu" "$sys_ser" "$chs_ser" >>"$tmp"
    mv "$tmp" "$IDENTF"
    rm -f "$PREFIX/.mabi-identity"     # the applied marker is keyed on the file's md5
    echo "identity    : profile '$name' from $(profile_file "$name")"
    identity_write
    identity_show; }
identity_new() { # identity_new NAME - keep what this prefix answers with as an editable profile
    local name=${1//[^A-Za-z0-9._-]/} f
    [[ -n $name ]] || { echo "identity    : new takes a name (letters, digits, dot, dash, underscore)" >&2; return 1; }
    [[ -f $IDENTF ]] || identity_gen
    profile_file "$name" >/dev/null && { echo "identity    : a profile named '$name' already exists" >&2; return 1; }
    mkdir -p "$GAMEDIR/identities" || { echo "identity    : cannot create $GAMEDIR/identities" >&2; return 1; }
    f="$GAMEDIR/identities/$name.env"
    { printf '# A machine profile of your own, saved from the identity this prefix answered with on %s.\n' "$(date +%F)"
      printf '# Keep the board, the BIOS vendor and the BIOS date as one machine, and keep MATCH_CPU in step\n'
      printf '# with the CPU this prefix reports (`%s identity show`). UUID and serials are never stored here.\n' "$0"
      printf 'MATCH_CPU=.*\n'
      grep -E '^SMBIOS_' "$IDENTF"; } >"$f" || { echo "identity    : cannot write $f" >&2; return 1; }
    echo "identity    : wrote $f"; };

ident_get() { # ident_get KEY -> value from $IDENTF, empty when absent
    sed -n "s/^$1=//p" "$IDENTF" 2>/dev/null | tail -1; }

rand_str() { # rand_str N [charset] -> N random characters; head closes urandom early, so ignore the signal
    local n=$1 set=${2:-'A-Z0-9'}
    LC_ALL=C tr -dc "$set" </dev/urandom 2>/dev/null | head -c "$n" || true; }

identity_patched() { # identity_patched -> 0 when $RUNNER's iphlpapi reads the Identity keys (UTF-16 literal)
    grep -qaP 'W\0i\0n\0e\0\\\0I\0d\0e\0n\0t\0i\0t\0y' \
         "$RUNNER/files/lib/wine/x86_64-windows/iphlpapi.dll" 2>/dev/null; }

identity_gen() { # identity_gen - draw a fresh $IDENTF: real hardware models, unique numbers of this box
    local src dev='' model='' bus=sata ifi cur drv desc friendly mac uu sys_ser
    src=$(findmnt -no SOURCE --target "$GAMEDIR" 2>/dev/null | head -1)
    case $src in
        /dev/nvme*)   dev=${src#/dev/}; dev=${dev%p*}; bus=nvme ;;
        /dev/mmcblk*) dev=${src#/dev/}; dev=${dev%p*}; bus=ata   ;;
        /dev/sd*)     dev=${src#/dev/}; dev=${dev%%[0-9]*}; bus=sata ;;
    esac
    [[ -n $dev ]] && model=$(sed 's/^ *//;s/ *$//' "/sys/block/$dev/device/model" 2>/dev/null)
    {
        printf '# One identity per game folder -- data, not code. Delete it and the next `play` draws a\n'
        printf '# new one; copy the file into another game folder to answer with this identity there too.\n'
        printf 'COMPUTERNAME=DESKTOP-%s\n' "$(rand_str 7)"
        printf 'STORAGE_BUS=%s\n' "$bus"
        [[ -n $model ]] && printf 'STORAGE_PRODUCT=%s\n' "$model"
        [[ $bus = nvme ]] && printf 'STORAGE_VENDOR=NVMe\n'      # what a real nvme disk reports
        printf 'STORAGE_SERIAL=%s\n' "$(rand_str 16)"
        # Wine answers 0x43000000 for every C:\ it ever mounts, on every install on the box and every box in
        # the world; draw one like a real formatted volume instead.
        while :; do vol=$(rand_str 8 '0-9A-F'); [[ $vol != 00000000 && $vol != 43000000 ]] && break; done
        printf 'VOLUME_SERIAL=%s\n' "$vol"
        # The same argument as the volume serial: this is a constant of the build, not of a machine.
        printf 'CX_SUPPORT_ID=%s\n' "$(rand_str 32 '0-9a-f')"
        printf 'PROFILE=%s\n' "$(ident_profile)"
        # Wine answers SMBIOS from a table it builds into itself -- SystemManufacturer "Intel(R) Client
        # Systems", product and board LAPQC71B, BIOS QCCFL357.0140.2021.0812.1143 -- byte-identical on every
        # Wine install on the planet, so it is a marker rather than a machine. The patched wineboot lets a
        # prefix answer with a machine of its own out of HKLM\Software\Wine\Identity\SMBIOS (inert on an
        # unpatched runner), and core/identities/ is the list of machines to pick from: board, BIOS vendor and
        # BIOS date as one machine, real model names only, MATCH_CPU in step with the CPU this prefix reports.
        # The default profile is the 2019 Coffee Lake-H laptop every verified session here has run on, so an
        # unset profile changes nothing that has not been played. (`gpu hide` breaks the agreement
        # deliberately -- an AMD desktop card in a laptop -- as the A/B switch for the GPU-reporting
        # hypothesis, not the shipped configuration.) Model names are never invented: a model is shared by
        # every unit that shipped with it, and an invented combination is inconsistent by itself.
        machine_lines "$(ident_profile)"
        # The per-unit half of this table, drawn here and never stored in a profile: unpatched Wine builds the
        # type-1 UUID out of /var/lib/dbus/machine-id and leaves the serials as the vendor placeholders
        # ("System Serial Number"), so a client reading GetSystemFirmwareTable("RSMD") gets this install's
        # machine-id inside a table that claims a 2019 AERO 15 X9 -- measured on h2 with build/probe/
        # smbscan32.exe, which also showed the whole type-0/1/2/3 string set as this host's. wine-12.0rc1-h3's
        # ntdll reads these names from the same key, and they reach a 32-bit caller because identity_write
        # writes the tree into the WOW6432Node view too. The board serial stays UUID-derived, the way upstream
        # builds it. One serial for system and chassis, the way laptops ship.
        uu=$(rand_str 32 '0-9a-f')
        uu="${uu:0:8}-${uu:8:4}-4${uu:13:3}-$(rand_str 1 '89ab')${uu:17:3}-${uu:20:12}"
        sys_ser=$(rand_str 12 '0-9A-Z')
        printf 'SMBIOS_UUID=%s\n' "$uu"
        printf 'SMBIOS_SystemSerial=%s\n' "$sys_ser"
        printf 'SMBIOS_ChassisSerial=%s\n' "$sys_ser"
        # The Windows version this prefix claims. The default is the 19045 / 22H2 surface because that is what
        # wine.inf writes into a fresh prefix itself, and every long in-game session so far has run on it -- a
        # drawn identity that agrees with the prefix's own defaults moves nothing that has not been tested.
        # `identity win11` swaps in 22631 / 23H2, which is what a retail Windows 11 install really carries: the
        # major and minor numbers stay 10.0, CurrentVersion stays "6.3" and ProductName stays "Windows 10 Pro";
        # only the build number, the display version and the lab strings move, and they have to move together or
        # the hive reads as a hand edit. MABI_WINDOWS=win11 makes that the default for a fresh prefix.
        windows_lines "${MABI_WINDOWS:-win10}"
        for ifi in /sys/class/net/*; do
            ifi=${ifi##*/}
            cur=$(cat "/sys/class/net/$ifi/address" 2>/dev/null) || continue
            [[ -n $cur ]] || continue
            drv=$(basename "$(readlink -f "/sys/class/net/$ifi/device/driver" 2>/dev/null)" 2>/dev/null)
            case $drv in
                iwlwifi|iwlmld) desc='Intel(R) Wi-Fi 6 AX201 160MHz';          friendly='Wi-Fi'     ;;
                e1000e)         desc='Intel(R) Ethernet Connection (7) I219-V'; friendly='Ethernet' ;;
                igc)            desc='Intel(R) Ethernet Controller I225-V';     friendly='Ethernet' ;;
                igb)            desc='Intel(R) Ethernet Connection I210';       friendly='Ethernet' ;;
                r8169)          desc='Realtek PCIe GbE Family Controller';      friendly='Ethernet' ;;
                *)  if [[ $ifi == lo ]]; then desc='Generic Software Loopback Interface 127.0.0.1'; friendly=''
                    elif [[ $ifi == wl* ]]; then desc='Realtek 8822CE Wireless LAN 802.11ac PCI-E NIC'; friendly='Wi-Fi'
                    else desc='Realtek PCIe GbE Family Controller'; friendly='Ethernet'; fi ;;
            esac
            printf 'ADAPTER=%s\n' "$ifi"
            printf 'ADAPTER_%s_DESC=%s\n' "$ifi" "$desc"
            [[ -n $friendly ]] && printf 'ADAPTER_%s_FRIENDLY=%s\n' "$ifi" "$friendly"
            if [[ $cur != '00:00:00:00:00:00' ]]; then
                # the OUI (first three octets) stays: it is the vendor, and the vendor has to agree with the
                # adapter name above. Only the part that is unique to this card is redrawn.
                mac=$(printf '%s-%s-%s-%s-%s-%s' "${cur:0:2}" "${cur:3:2}" "${cur:6:2}" \
                      "$(rand_str 2 '0-9a-f')" "$(rand_str 2 '0-9a-f')" "$(rand_str 2 '0-9a-f')")
                printf 'ADAPTER_%s_MAC=%s\n' "$ifi" "${mac^^}"
            fi
        done
    } >"$IDENTF"
}

wow64_view() { # wow64_view -> 0 when the 32-bit view of the Identity tree answers with *this* identity.
    # Two reasons this asks for a value instead of for the key to exist. The hive on disk only catches up when
    # wineserver goes idle, so a file grep right after an import reads a stale system.reg; and the key probe is
    # not reliable either -- measured on wine-12.0rc1-h4t, a query of
    # HKLM\Software\WOW6432Node\Wine\Identity succeeded in a prefix whose system.reg holds no such key at all.
    # The drawn disk serial has to come back, from the view a 32-bit caller would read.
    local want; want=$(ident_get STORAGE_SERIAL)
    [[ -n $want ]] || return 1
    regq 'HKLM\Software\WOW6432Node\Wine\Identity' /v StorageSerial |
        tr -d '\r' | grep -qE "REG_SZ[[:space:]]+$want"
}

identity_reg_tree() { # identity_reg_tree <hklm view> - the whole Identity tree under one HKLM view.
    # A 32-bit caller gets WOW6432Node when it opens HKLM\Software\X: wineserver redirects the open by
    # the caller's bitness (server/registry.c is_wow6432node), and the +reg trace still prints the
    # unredirected path, so the failure is invisible in the log. Measured on wine-12.0rc1-h3: with the
    # tree written once, GetSystemFirmwareTable answered the drawn values to a 64-bit caller and the
    # host's real BIOS/board/UUID to a 32-bit one. The client is 32-bit, so this tree goes in twice.
    local root=$1 ifi v smbios=0
    printf '[%s\\Wine\\Identity]\n' "$root"
    [[ -n $(ident_get STORAGE_VENDOR) ]]  && printf '"StorageVendor"="%s"\n'  "$(ident_get STORAGE_VENDOR)"
    [[ -n $(ident_get STORAGE_PRODUCT) ]] && printf '"StorageProduct"="%s"\n' "$(ident_get STORAGE_PRODUCT)"
    [[ -n $(ident_get STORAGE_REVISION) ]] && printf '"StorageRevision"="%s"\n' "$(ident_get STORAGE_REVISION)"
    [[ -n $(ident_get STORAGE_SERIAL) ]]  && printf '"StorageSerial"="%s"\n'  "$(ident_get STORAGE_SERIAL)"
    [[ -n $(ident_get STORAGE_BUS) ]]     && printf '"StorageBusType"="%s"\n' "$(ident_get STORAGE_BUS)"
    for ifi in $(sed -n 's/^ADAPTER=//p' "$IDENTF"); do
        printf '\n[%s\\Wine\\Identity\\Adapter\\%s]\n' "$root" "$ifi"
        [[ -n $(ident_get "ADAPTER_${ifi}_DESC") ]] &&
            printf '"Description"="%s"\n' "$(ident_get "ADAPTER_${ifi}_DESC")"
        [[ -n $(ident_get "ADAPTER_${ifi}_FRIENDLY") ]] &&
            printf '"FriendlyName"="%s"\n' "$(ident_get "ADAPTER_${ifi}_FRIENDLY")"
        [[ -n $(ident_get "ADAPTER_${ifi}_MAC") ]] &&
            printf '"MacAddress"="%s"\n' "$(ident_get "ADAPTER_${ifi}_MAC")"
    done
    while IFS='=' read -r ifi v; do
        [[ $ifi == SMBIOS_* ]] || continue
        (( smbios = 1 ))
    done <"$IDENTF"
    if (( smbios )); then
        printf '\n[%s\\Wine\\Identity\\SMBIOS]\n' "$root"
        while IFS='=' read -r ifi v; do
            [[ $ifi == SMBIOS_* ]] && printf '"%s"="%s"\n' "${ifi#SMBIOS_}" "$v"
        done <"$IDENTF"
    fi
    printf '\n'
}
windows_lines() { # windows_lines win10|win11 - the WIN_* lines of one profile, in identity.env form.
    # One table, used both when an identity is drawn and when it is switched, so the two can not drift.
    local b dv lab ubr labex profile
    case ${1:-win11} in
        win11|11) b=22631; dv=23H2; lab=22621.ni_release.220506-1250; ubr=4317; profile=win11 ;;
        win10|10) b=19045; dv=22H2; lab=19041.vb_release.191209-1206; ubr=5796; profile=win10 ;;
        *) die "windows profile takes win10 or win11" ;;
    esac
    # BuildLabEx is "<build>.<update>.amd64fre.<branch>", the branch part shared with BuildLab.
    labex="$b.$ubr.amd64fre.${lab#*.}"
    printf 'WIN_PROFILE=%s\n'               "$profile"
    printf 'WIN_BUILD=%s\n'                 "$b"
    printf 'WIN_DISPLAY_VERSION=%s\n'       "$dv"
    printf 'WIN_BUILDLAB=%s\n'              "$lab"
    printf 'WIN_BUILDLAB_EX=%s\n'           "$labex"
    printf 'WIN_UBR=%s\n'                   "$ubr"
    printf 'WIN_RELEASE_ID=2009\n'
    printf 'WIN_EDITION_ID=Professional\n'
    printf 'WIN_PRODUCT_NAME=Windows 10 Pro\n'
    printf 'WIN_PRODUCT_ID=00331-OEM-0034852-02715\n'
}

windows_set() { # windows_set win10|win11 - swap the version surface of an existing identity in place
    [[ -f $IDENTF ]] || identity_gen
    [[ -f $IDENTF ]] || { echo "identity    : cannot write $IDENTF" >&2; return 1; }
    local tmp; tmp=$(mktemp)
    grep -v '^WIN_' "$IDENTF" >"$tmp" && windows_lines "$1" >>"$tmp" && mv "$tmp" "$IDENTF" ||
        { rm -f "$tmp"; echo "identity    : could not rewrite $IDENTF" >&2; return 1; }
    # The import below is keyed on the md5 of the file, so the file itself is enough; the extra removal
    # makes the intent explicit and survives someone editing identity.env by hand.
    rm -f "$PREFIX/.mabi-identity"
}

windows_reg_tree() { # windows_reg_tree - claim that version surface in the hive, in both views.
    # Both views, because a 32-bit caller is redirected, and wine.inf lays a copy of this key down in each one
    # at prefix creation. Measured on wine-12.0rc1-h4t with a 32-bit probe: 64-bit view at 22631, the
    # WOW6432Node copy still wine.inf's 19045, and the PEB reported build 19045; writing the 32-bit view as well
    # moved the PEB to 22631 with no code change at all. ntdll's version_init() feeds the PEB from
    # get_nt_registry_version(), which reads this key -- so the version surface needs the hive, not a patch.
    local b mid
    b=$(ident_get WIN_BUILD)
    [[ -n $b ]] || return 0
    for mid in '' 'WOW6432Node\'; do
        printf '[HKEY_LOCAL_MACHINE\\SOFTWARE\\%sMicrosoft\\Windows NT\\CurrentVersion]\n' "$mid"
        printf '"CurrentBuild"="%s"\n'          "$b"
        printf '"CurrentBuildNumber"="%s"\n'    "$b"
        printf '"DisplayVersion"="%s"\n'        "$(ident_get WIN_DISPLAY_VERSION)"
        printf '"BuildLab"="%s"\n'              "$(ident_get WIN_BUILDLAB)"
        printf '"BuildLabEx"="%s"\n'            "$(ident_get WIN_BUILDLAB_EX)"
        printf '"UBR"=dword:%08x\n'             "$(( 10#$(ident_get WIN_UBR) ))"
        printf '"ReleaseId"="%s"\n'             "$(ident_get WIN_RELEASE_ID)"
        printf '"EditionId"="%s"\n'             "$(ident_get WIN_EDITION_ID)"
        printf '"ProductName"="%s"\n'           "$(ident_get WIN_PRODUCT_NAME)"
        printf '"ProductId"="%s"\n'             "$(ident_get WIN_PRODUCT_ID)"
        printf '"CurrentVersion"="6.3"\n'
        printf '"CurrentMajorVersionNumber"=dword:0000000a\n'
        printf '"CurrentMinorVersionNumber"=dword:00000000\n'
        printf '"InstallationType"="Client"\n'
        printf '"CurrentType"="Multiprocessor Free"\n'
        printf '\n'
    done
}

windows_live_claim() { # windows_live_claim [wow64] - what the registry answers for the build, right now.
    # Asked live, not off system.reg, and that is measured rather than assumed: after 'identity win11' on mabi-z,
    # reg query answered 22631 in both views while system.reg still said 19045 and did not contain 22631
    # anywhere -- even after 'wineserver -w'. A dirty hive is not written out on a wineserver idle, only when it
    # exits, so anything that reads the file can report values no process has ever seen. The hive also spells the
    # 32-bit copy 'Wow6432Node', so a case-sensitive grep of it finds nothing.
    local view='HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    [[ ${1:-} = wow64 ]] && view='HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows NT\CurrentVersion'
    regq "$view" /v CurrentBuild |
        tr -d '\r' | sed -n 's/.*REG_SZ[[:space:]]*//p' | head -1
}

identity_verified() { # identity_verified - both views answer with the drawn disk serial.
    # identity_write deletes the tree before it re-imports it, so an import that fails silently leaves a prefix
    # with no identity at all. Nothing is recorded as applied until this reads the values back.
    local want view
    want=$(ident_get STORAGE_SERIAL)
    [[ -n $want ]] || return 0
    for view in 'HKLM\Software\Wine\Identity' 'HKLM\Software\WOW6432Node\Wine\Identity'; do
        regq "$view" /v StorageSerial |
            tr -d '\r' | grep -qE "REG_SZ[[:space:]]+$want" || return 1
    done
    return 0
}

identity_write() { # identity_write - one reg import + one wineboot, then record what was written
    local reg="$GAMEDIR/logs/identity.reg" sum vol
    # `identity.env`'s own header promises "delete it and the next play draws a new one", and `identity
    # apply|reset` honour that -- `play` called this with no file at all: md5sum failed on the missing path,
    # sum came out empty, and the "already applied" test below then matched two empty strings, so the identity
    # was never written and nothing said so. Draw the file here, where every caller gets it.
    [[ -f $IDENTF ]] || { identity_gen && echo "identity    : drew a fresh identity into $IDENTF"; }
    [[ -f $IDENTF ]] || { echo "identity    : cannot write $IDENTF -- leaving this prefix's identity alone" >&2; return 1; }
    sum=$(md5sum "$IDENTF" | cut -c1-32)
    # mountmgr.sys reads the volume serial of a filesystem with no superblock to take it from -- which is what
    # a dos-device mount of a plain directory is -- out of a `.windows-serial` file at the root of the mount
    # (dlls/mountmgr.sys/device.c get_filesystem_serial). No patch involved, so this half of the identity works
    # on an unpatched runner too. Written every time rather than only on a change: it costs one small file and
    # it self-heals if the prefix is partly rebuilt. mountmgr caches it at mount time, so a running session
    # keeps the old answer until it exits.
    vol=$(ident_get VOLUME_SERIAL)
    [[ -n $vol ]] && printf '%s\n' "$vol" >"$PREFIX/drive_c/.windows-serial"
    # Re-write when the identity.env changed *or* when the WoW64 view of the tree is missing: prefixes
    # written before the 32-bit fix carry only the 64-bit view, and the client is 32-bit.
    [[ -n $sum && $(cat "$PREFIX/.mabi-identity" 2>/dev/null) == "$sum" ]] && wow64_view && return 0
    {
        printf 'Windows Registry Editor Version 5.00\n\n'
        identity_reg_tree 'HKEY_LOCAL_MACHINE\Software'
        identity_reg_tree 'HKEY_LOCAL_MACHINE\Software\WOW6432Node'
        windows_reg_tree
        # CxSupportId ships as one fixed 16-byte blob in Wine's default prefix, so every prefix this build
        # creates answers the same 16 bytes; Windows machines each have their own. Written into the view that
        # already carries it -- this default prefix has no WOW6432Node\Microsoft\Windows\CurrentVersion, and
        # creating one would move every 32-bit reader of CurrentVersion onto a new path for one value.
        if [[ -n $(ident_get CX_SUPPORT_ID) ]]; then
            printf '[HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion]\n'
            printf '"CxSupportId"=hex:%s\n' "$(ident_get CX_SUPPORT_ID | sed 's/../&,/g; s/,$//')"
            printf '\n'
        fi
        printf '\n[HKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Control\\ComputerName\\ComputerName]\n'
        printf '"ComputerName"="%s"\n' "$(ident_get COMPUTERNAME)"
    } | sed 's/$/\r/' | { printf '\377\376'; iconv -f utf-8 -t utf-16le; } >"$reg" || return 1
    # reg import reads UTF-16 only with the BOM, and says nothing at all when the file does not parse, so
    # the failure has to be looked for in its output rather than in its exit status.
    local out
    # Start from an empty Identity tree: a value left over from an earlier identity.env (a disk revision
    # this file no longer sets, an adapter the host stopped having) is a stale answer, not a fallback.
    wine_env "$WINE" reg delete 'HKLM\Software\Wine\Identity' /f >/dev/null 2>&1
    wine_env "$WINE" reg delete 'HKLM\Software\WOW6432Node\Wine\Identity' /f >/dev/null 2>&1
    # reg.exe can only open a path the prefix can see, and Z: is unmounted in these prefixes on purpose. The
    # Z:\ path used to be the way in; on a prefix without that drive the import answered "The file ... was not
    # found" -- a message the check below never looked for -- while the deletes above had already emptied the
    # tree. Measured on mabi-z with wine-12.0rc1-h4t: 5 identity keys in system.reg before the run, 0 after.
    # Stage the file inside the prefix and hand reg a C:\ path; a good import prints nothing at all, so any
    # output at all is a failure.
    cp "$reg" "$PREFIX/drive_c/windows/tmp/mabi-identity.reg" ||
        { echo "identity    : cannot stage the reg file inside $PREFIX" >&2; return 1; }
    out=$(wine_env "$WINE" reg import 'C:\windows\tmp\mabi-identity.reg' 2>&1)
    [[ -z $out ]] || { echo "identity    : reg import failed -- $out" >&2; return 1; }
    # wineboot is what copies ComputerName into ActiveComputerName and Hostname, and what re-reads the
    # SMBIOS overrides into the volatile HARDWARE hive; both are rebuilt at every boot. Neither one is
    # allowed to decide the outcome: wineserver -w exits non-zero when the prefix was already idle.
    wine_env "$WINE" wineboot -u >/dev/null 2>&1
    # wineboot -u runs wine.inf, and wine.inf re-asserts the build it was compiled with (loader/wine.inf.in
    # writes CurrentBuild, DisplayVersion, ProductName), so a version surface written before the boot can be
    # gone again by the time the boot finishes. This block goes in a second time, after it.
    if [[ -n $(ident_get WIN_BUILD) ]]; then
        { printf 'Windows Registry Editor Version 5.00\n\n'; windows_reg_tree; } |
            sed 's/$/\r/' | { printf '\377\376'; iconv -f utf-8 -t utf-16le; } \
            >"$PREFIX/drive_c/windows/tmp/mabi-windows.reg" ||
            { echo "identity    : cannot stage the version block" >&2; return 1; }
        out=$(wine_env "$WINE" reg import 'C:\windows\tmp\mabi-windows.reg' 2>&1)
        [[ -z $out ]] || { echo "identity    : version import failed -- $out" >&2; return 1; }
    fi
    wine_env "$WINE" wineserver -w >/dev/null 2>&1
    identity_verified || { echo "identity    : wrote the tree but cannot read it back -- not marking it applied" >&2
                           return 1; }
    printf '%s' "$sum" >"$PREFIX/.mabi-identity"
    echo "identity    : $(ident_get COMPUTERNAME) -- written into $PREFIX"
}

identity_show() { # identity_show - what this prefix answers, and whether the runner is listening
    local ifi vol
    [[ -f $IDENTF ]] || { echo "identity    : none yet -- '$(self_cmd) play' draws one into $IDENTF"; return 0; }
    echo "identity    : $(ident_get COMPUTERNAME)  profile $(ident_profile)  [$IDENTF]"
    # A profile that disagrees with the CPU this prefix reports is a tell on its own, so say whether it fits.
    if identity_cpu_ok "$(ident_profile)"; then
        echo "  cpu match : $(identity_cpu_string) -- fits profile $(ident_profile)"
    else
        echo "  cpu match : MISMATCH $(identity_cpu_string) vs profile $(ident_profile) -- '$(self_cmd) identity list'"
    fi
    echo "  runner    : $(identity_patched && echo "$RUNNER reads the Identity keys" || echo "$RUNNER is unpatched -- these keys stay unused")"
    local view32
    wow64_view && view32=present ||
        view32="MISSING (a 32-bit client falls back to the values of this host; run: $(self_cmd) identity apply)"
    echo "  32-bit view: $view32"
    echo "  disk      : $(ident_get STORAGE_VENDOR) $(ident_get STORAGE_PRODUCT) rev $(ident_get STORAGE_REVISION) serial $(ident_get STORAGE_SERIAL) bus $(ident_get STORAGE_BUS)"
    vol=$(tr -dc '0-9A-Fa-f' <"$PREFIX/drive_c/.windows-serial" 2>/dev/null)
    echo "  C:\\ serial : ${vol:-none (Wine answers 0x43000000)} -- from $PREFIX/drive_c/.windows-serial"
    [[ -n $(ident_get CX_SUPPORT_ID) ]] &&
        echo "  CxSupportId: $(ident_get CX_SUPPORT_ID) (drawn)" ||
        echo "  CxSupportId: Wine's shipped constant -- this identity predates the per-prefix value"
    local h64 h32; h64=$(windows_live_claim); h32=$(windows_live_claim wow64)
    echo "  windows   : $(ident_get WIN_PROFILE) build $(ident_get WIN_BUILD) $(ident_get WIN_DISPLAY_VERSION)" \
         "-- the registry answers 64-bit ${h64:-none} / 32-bit ${h32:-none}"
    [[ $h64 == $(ident_get WIN_BUILD) && $h32 == $(ident_get WIN_BUILD) ]] ||
        echo "              (a view does not match identity.env -- run: $(self_cmd) identity apply)"
    for ifi in $(sed -n 's/^ADAPTER=//p' "$IDENTF"); do
        printf '  %-9s : %s\n' "$ifi" "$(ident_get "ADAPTER_${ifi}_DESC") (mac $(ident_get "ADAPTER_${ifi}_MAC"))"
    done
}

identity_verify() { # identity_verify - ask a Windows process what the firmware table actually says.
    # The registry half of an identity can read perfectly well while ntdll still answers
    # GetSystemFirmwareTable("RSMB") out of this host's DMI data: build/probe/smbscan.c shows what a client
    # sees, so the comparison has to be made there and not in the hive. Every claimed string has to appear in
    # the table, and every real value of this machine has to be absent from it.
    #
    # The probes ship prebuilt under core/probe/ (i386 and x86_64, ~45 KB each). They used to be compiled on
    # the machine that ran this command, which left the AppImage's actual audience - a fresh box with no mingw -
    # able to read only "no smbscan64.exe and no mingw to build it" (GM107M box, 2026-12-11), so the SMBIOS half
    # of the identity story was unverifiable exactly where it mattered. Building from source stays as the
    # checkout route, and MABI_PROBE=/path/to/exe still overrides everything.
    #
    # Both arches are checked when both are present: the game client is 32-bit, so the i386 answer is the one
    # BlackCipher reads, and WOW6432Node is a separate view of the hive.
    local root src probe p64='' p32=''
    root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
    src=$root/build/probe/smbscan.c
    # one probe per arch, first candidate wins: the same probe usually exists in three places (the prefix's
    # logs/, the payload's core/probe/, a checkout's build/probe/), and checking it twice says nothing new.
    for probe in "${MABI_PROBE:-}" "${0%/*}/probe/smbscan64.exe" "$root/build/probe/smbscan64.exe" \
                 "$GAMEDIR/logs/smbscan64.exe" "${0%/*}/probe/smbscan32.exe" \
                 "$root/build/probe/smbscan32.exe" "$GAMEDIR/logs/smbscan32.exe"; do
        [[ -x $probe ]] || continue
        case $probe in *32.exe) [[ -n $p32 ]] || p32=$probe;; *) [[ -n $p64 ]] || p64=$probe;; esac
    done
    if [[ -z $p64$p32 ]]; then
        [[ -f $src ]] ||
            { echo "  probe   : no smbscan exe and no source at $src -- run from a checkout, or set MABI_PROBE=/path/to/smbscan64.exe"; return 1; }
        command -v x86_64-w64-mingw32-gcc >/dev/null ||
            { echo "  probe   : no smbscan exe and no mingw to build it -- sudo apt-get install -y gcc-mingw-w64-x86-64, or set MABI_PROBE=/path/to/smbscan64.exe"; return 1; }
        x86_64-w64-mingw32-gcc -O2 -s -Wno-multichar -o "$GAMEDIR/logs/smbscan64.exe" "$src" ||
            { echo "  probe   : build failed"; return 1; }
        p64=$GAMEDIR/logs/smbscan64.exe
        echo "  probe   : built $p64"
    fi
    local bad=0
    for probe in $p64 $p32; do
        [[ -n $probe ]] && { identity_verify_one "$probe" || bad=$((bad + 1)); }
    done
    ((bad)) && return 1; return 0
}
identity_verify_one() { # identity_verify_one <exe> - one arch's answer, checked against the claimed table
    local exe=$1 out want host f bad=0 gone=0 n=0 arch
    out=$(wine_env "$WINE" "$exe" 2>/dev/null | tr -d '\r')
    [[ -n $out ]] || { echo "  probe   : $exe answered nothing"; return 1; }
    case $exe in *32.exe) arch='i386 (what the 32-bit client sees)';; *) arch='x86_64';; esac
    while IFS= read -r want; do
        [[ -n $want ]] || continue
        n=$((n + 1))
        if grep -qF -- "$want" <<<"$out"; then gone=$((gone + 1))
        else echo "  MISSING : claimed SMBIOS value not in the table: $want"; bad=$((bad + 1)); fi
    done < <(sed -n 's/^SMBIOS_BIOSVendor=//p; s/^SMBIOS_BIOSVersion=//p; s/^SMBIOS_BIOSReleaseDate=//p;
                 s/^SMBIOS_SystemProductName=//p; s/^SMBIOS_BaseBoardProduct=//p; s/^SMBIOS_SystemSerial=//p' "$IDENTF" 2>/dev/null)
    for f in /sys/class/dmi/id/board_name /sys/class/dmi/id/product_name /sys/class/dmi/id/sys_vendor; do
        host=$(cat "$f" 2>/dev/null) || continue
        [[ -n $host && $host != *'not specified'* && $host != *'Not available'* ]] || continue
        grep -qF -- "$host" <<<"$out" &&
            { echo "  LEAK    : the table still carries this host's ${f##*/} = \"$host\""; bad=$((bad + 1)); }
    done
    printf 'firmware    : %s of %s claimed SMBIOS strings in GetSystemFirmwareTable("RSMB") via %s%s\n' \
        "$gone" "$n" "$arch" "$( ((bad)) && echo '  -- PROBLEM, see above' || echo '  (and no host DMI value in it)')"
    ((bad)) && return 1; return 0
}

die() { printf 'start_mabi: %s\n' "$*" >&2; exit 1; }

[[ -x $WINE ]]       || die "no wine in $RUNNER (run install_mabi_debian.sh)"
mkdir -p "$GAMEDIR/logs"          # session.log lives here; created before anything writes to it
# MABI_NO_PIN=1 holds these still too: an A/B that means to move only the wine *version* has to keep the
# builtin implementations fixed as well, or two things move at once.
[[ ${MABI_NO_PIN:-0} = 1 ]] || link_runner_dlls

# Only the Windows side counts as "the game", and only this prefix's. pgrep -f also matches whoever
# put an exe path on a command line, so the host-side names are filtered out; and the process has to
# carry WINEPREFIX=$PREFIX in its environment, which every wine process started here does through
# wine_env. Without that second test a second prefix on the box -- a scratch install, a second game --
# would be listed by play and killed by stop.
# Two independent tests, because one of them alone was measured to be wrong.
#  - comm denylist: not enough. A watch script run under `timeout`, or a perl/awk wrapper, has a comm that
#    HOST_WRAP never listed, and its command line contained an exe name while its environment carried an
#    exported WINEPREFIX -- measured twice on the second box (notes/dev_notes.md gotcha 10), where `play` then
#    printed "use 'stop' first if you want a clean restart" and launched nothing.
#  - the positive test, which is what actually decides it: a Windows process under Wine has Wine's loader as
#    its executable image (`wine-preloader` / `wine64-preloader`, or the loader itself). A host script never
#    does, whatever its argv says. Ancestors of this shell are also skipped, so a wrapper cannot match itself.
HOST_WRAP='^(python3?|perl|awk|sed|grep|xargs|timeout|nohup|watch|wine|wine64|wine-preloader|start\.exe|explorer\.exe|sh|bash|env)$'
game_pids() { # game_pids [PATTERN] - this prefix's Windows processes; PATTERN narrows to one role
    local pat=${1:-$GAME_PAT} pid comm st out='' anc=$$ p=$$
    while p=$(awk '{print $4}' "/proc/$p/stat" 2>/dev/null) && [[ $p =~ ^[0-9]+$ ]] && (( p > 1 )); do
        anc+="|$p"
    done
    for pid in $(pgrep -f "$pat" 2>/dev/null); do
        [[ "|$anc|" == *"|$pid|"* ]] && continue
        comm=$(cat "/proc/$pid/comm" 2>/dev/null) || continue
        [[ $comm =~ $HOST_WRAP ]] && continue
        st=$(ps -o stat= -p "$pid" 2>/dev/null); [[ $st == Z* ]] && continue
        case $(readlink -f "/proc/$pid/exe" 2>/dev/null) in
            */wine-preloader|*/wine64-preloader|*/wine|*/wine64) ;;
            *) continue ;;
        esac
        [[ $(cat "/proc/$pid/environ" 2>/dev/null | tr '\0' '\n' | grep -cxF "WINEPREFIX=$PREFIX") == 1 ]] || continue
        out+=$pid$'\n'
    done
    printf '%s' "${out%$'\n'}"
}
game_ps() { ps -o pid=,comm= -p "$(game_pids | paste -sd,)" 2>/dev/null | head -6; }

# launcher_window -> 0 as soon as this prefix owns a mapped window big enough to be the launcher's UI.
# The proof has to come from the X server: the launcher's UI today is Nexon's Electron/CEF coreapp, which
# renders through OpenGL, so DXVK never logs a frame for it. Measured on a fresh prefix: its window was up
# at 1432x776 (owner pid = the prefix's own process) while session.log held nothing but two "ntsync"
# lines -- the DXVK-only test below called that healthy launcher dead and restarted it. Wine publishes the
# owning process in _NET_WM_PID, which is how the window is tied to *this* prefix and not the other one.
# Do not match on the window *title*: it is only set once the page has loaded. Measured on the blank and
# the painting prefix side by side: the painting one is "Nexon Global Launcher", the blank one maps the
# same 1432x776 window with no name at all -- an empty title is a symptom, never a matcher.
launcher_window() {
    local line wid geo w h pids pid
    [[ -n ${DISPLAY:-} ]] || return 1
    command -v xwininfo >/dev/null && command -v xprop >/dev/null || return 1
    pids=$(game_pids)
    [[ -n $pids ]] || return 1
    while IFS= read -r line; do
        line=${line#"${line%%[![:space:]]*}"}          # xwininfo indents one level per child window
        wid=${line%% *}
        geo=$(printf '%s\n' "$line" | grep -oE '[0-9]+x[0-9]+\+[0-9-]+\+[0-9-]+' | head -1)
        [[ -n $geo ]] || continue
        geo=${geo%%+*}                                   # 1432x776+4+30 -> 1432x776
        w=${geo%x*}; h=${geo#*x}
        (( w >= 200 && h >= 150 )) || continue           # skip 1x1 IME/utility windows
        owner=$(xprop -id "$wid" _NET_WM_PID 2>/dev/null)      # "_NET_WM_PID(CARDINAL) = 12345"
        owner=${owner##* }
        if [[ ! $owner =~ ^[0-9]+$ ]]; then
            # No usable pid to compare against. A sandboxed runner hides it: Lutris runs wine inside the
            # flatpak, in its own pid namespace, so X never learns a host pid and _NET_WM_PID comes back
            # "not found". Measured 2026-12-10: that session paints, and matching on the pid alone called
            # it dead. Fall back to the window class, which Wine sets from the guest executable name.
            # Only a second-best proof: a second prefix on the same box would match too.
            case $line in
                *'"nexon_client.exe"'*|*'"nexon_launcher.exe"'*|*'"Mabinogi.exe"'*) return 0 ;;
            esac
            continue
        fi
        for pid in $pids; do [[ $owner == "$pid" ]] && return 0; done
    done < <(xwininfo -root -tree 2>/dev/null | grep -E '\("[a-z_0-9]+\.exe"')
    return 1
}
# wait_rendered <seconds> -> 0 on either proof: a window of ours on screen, or DXVK drawing a frame.
# The second is what Mabinogi.exe (D3D9 through DXVK) produces, and the only one available when there is
# no X display to ask -- headless serve, or a box without x11-utils.
wait_rendered() {
    local end=$((SECONDS + $1))
    while (( SECONDS < end )); do
        sleep 2
        if launcher_window || grep -q 'Presenter: Changing present mode' "$LOG"; then return 0; fi
    done
    return 1
}

# The same game running from a *different* prefix on this box. Two launcher sessions do coexist (measured:
# two prefixes up side by side for 13+ minutes, each with its own window), so this is a caution and not a
# veto -- but they share Nexon's download servers, the game folder if it is the same one, and a box that
# has already seen a second launcher die within seconds while another session was up. One line per prefix.
other_sessions() {
    local pid comm wp st seen='' out=''
    for pid in $(pgrep -f "$GAME_PAT" 2>/dev/null); do
        comm=$(cat "/proc/$pid/comm" 2>/dev/null) || continue
        [[ $comm =~ $HOST_WRAP ]] && continue
        st=$(ps -o stat= -p "$pid" 2>/dev/null); [[ $st == Z* ]] && continue
        wp=$(cat "/proc/$pid/environ" 2>/dev/null | tr '\0' '\n' | sed -n 's/^WINEPREFIX=//p' | head -1)
        [[ -n $wp && $wp != "$PREFIX" && $seen != *"|$wp|"* ]] || continue
        seen+="|$wp|"
        out+="${out:+; }pid $pid in $wp"
    done
    printf '%s' "$out"
}

client_dir() { # client_dir - the folder that holds the client: the launcher's own default inside
    # the prefix, or the folder it was pointed at (the installer's --client lands outside drive_c,
    # as a Z:\... path), found by the appdata/Client.exe that sits in it.
    local d
    for d in "$GAMEDIR/client" "$INSTALL"; do
        [[ -f $d/appdata/Client.exe ]] && { printf '%s' "$d"; return 0; }
    done
    printf '%s' "$INSTALL"
}

# mabi.env is data, not code: only these keys are read, never sourced.
# The D3D9 latency cap is d3d9.maxFrameLatency; dxgi.maxFrameLatency is DXGI-only (the Electron
# launcher), so a config carrying only the dxgi spelling left Client.exe's D3D9 swapchain queue
# uncapped (Image count: 4 in the 2026-12-19 60-cap session). numCompilerThreads defaulted to
# hardware_concurrency() (8 on the Deck's 4c/8t APU), so pop-in loads fanned shader compilation
# across all logical CPUs beside the single-thread client. Keep both as defaults, but never
# overwrite an explicit value a user already set with `start_mabi.sh dxvk`.
dxvk_default_latency() { # dxvk_default_latency CFG -> existing dxgi/d3d9 latency or 2
    local v
    v=$(printf '%s\n' "$1" | tr ';' '\n' |
        sed -n 's/^[[:space:]]*\(dxgi\|d3d9\)\.maxFrameLatency[[:space:]]*=[[:space:]]*\([0-9][0-9]*\).*/\2/p' | head -1)
    [[ -n $v && $v -gt 0 ]] && printf '%s' "$v" || printf '2'
}
migrate_env() {
    [[ -f $ENVF ]] || return 0
    local hud cap cfg line changed=0 lat
    if ! grep -q '^DXVK_CONFIG=' "$ENVF"; then
        # DXVK 3.1.1 ignores DXVK_HUD/DXVK_FRAME_RATE-style frame capping, so an old env file
        # becomes the one config line the client reads rather than a silent no-op.
        hud=$(sed -n 's/^DXVK_HUD=//p' "$ENVF" | head -1)
        cap=$(sed -n 's/^DXVK_FRAME_RATE=//p' "$ENVF" | head -1)
        [[ -n $hud ]] && cfg="dxvk.hud = $hud"
        [[ -n $cap && $cap != 0 ]] && cfg+="${cfg:+; }dxvk.maxFrameRate = $cap"
        [[ -z $cfg ]] && return 0
        # grep -v exits 1 when nothing is left, which is the usual case here (the file held only the
        # two old keys), so its status must not gate the rewrite.
        grep -v '^DXVK_HUD=\|^DXVK_FRAME_RATE=' "$ENVF" >"$ENVF.tmp" || true
        printf 'DXVK_CONFIG=%s\n' "$cfg" >>"$ENVF.tmp" && mv "$ENVF.tmp" "$ENVF"
        echo "migrated $ENVF: DXVK_HUD/DXVK_FRAME_RATE -> DXVK_CONFIG ($cfg)"
    fi
    cfg=$(read_cfg)
    [[ -n $cfg ]] || return 0
    line=$cfg
    if ! grep -qE '(^|;)[[:space:]]*d3d9\.maxFrameLatency[[:space:]]*=' <<<"$line"; then
        lat=$(dxvk_default_latency "$line")
        line+="${line:+; }d3d9.maxFrameLatency = $lat"
        changed=1
    fi
    if ! grep -qE '(^|;)[[:space:]]*dxvk\.numCompilerThreads[[:space:]]*=' <<<"$line"; then
        line+="${line:+; }dxvk.numCompilerThreads = 2"
        changed=1
    fi
    if [[ $changed = 1 ]]; then
        grep -v '^DXVK_CONFIG=' "$ENVF" >"$ENVF.tmp" || true
        printf 'DXVK_CONFIG=%s\n' "$line" >>"$ENVF.tmp" && mv "$ENVF.tmp" "$ENVF"
        echo "updated $ENVF: DXVK_CONFIG=$line"
    fi
}
export_toggles() {
    migrate_env
    [[ -f $ENVF ]] || printf 'DXVK_CONFIG=dxvk.hud = fps; dxvk.maxFrameRate = 144; d3d9.maxFrameLatency = 2; dxvk.numCompilerThreads = 2\n' >"$ENVF"
    # Any Proton/Lutris settings a shell happens to export leak into every session started from it, and this
    # box's shell carries a whole set that nothing in this project wrote: DXVK_CONFIG with the non-existent
    # key `dxgi.hideNvidiaGpuInfo`, DXVK_ENABLE_NVAPI=1, DXVK_LOG_LEVEL=error, PROTON_DXVK_D3D8=1,
    # WINEESYNC=1, WINEDEBUG, WINEDLLOVERRIDES, WINEPREFIX, PROTON=... . Those are not cosmetic:
    # DXVK_ENABLE_NVAPI flips DXVK's Auto rule for reporting an NVIDIA GPU, WINEESYNC=1 asks Wine for esync on
    # a box that has ntsync, and DXVK_LOG_LEVEL=error silences exactly the "Hiding actual GPU" lines the GPU
    # A/B has to read back. So the child's environment starts from this project's own values only: scrub the
    # inherited GPU/Wine namespaces, then export what the env file actually holds. wine_env sets the rest
    # (WINEPREFIX, WINEDEBUG, WINEDLLOVERRIDES, VK_LOADER_*, PRIME offload) per command, so nothing is lost.
    local k dbg=${WINEDEBUG:-}  # WINEDEBUG=+... typed on the command line stays an escape hatch
    while read -r k; do unset "$k"; done < <(compgen -e | grep -E '^(DXVK|PROTON|WINE|VK_|__VK_|__GLX|__NV_)')
    [[ -n $dbg ]] && export WINEDEBUG=$dbg
    local k v
    while IFS='=' read -r k v; do
        case $k in DXVK_*|PROTON_*) export "$k=$v" ;; esac
    done <"$ENVF"
    CFG=$(read_cfg)
    write_dxvk_conf
}

# DXVK takes its configuration from the environment (DXVK_CONFIG) or from a file: `dxvk.conf` in the
# working directory of the process, or wherever DXVK_CONFIG_FILE points. The patched runner scrubs inherited
# `DXVK_*` / `PROTON_*` / `WINE*` variables before launch - a stale Proton environment left over from a shell
# silently changes what a session does and voided a measured pass criterion (notes/ngs_status_report §8) - so
# the same config has to reach DXVK through the file instead. It is written next to each executable
# that starts with its own folder as cwd (the launcher's GPU process, the game client), which is where
# the relative lookup lands. Both routes are kept: an unpatched runner still reads the env var, and the
# file is what a patched one reads.
#
# The HUD token is deliberately left out of the launcher's copy. The Electron patcher repaints its own
# window constantly, so an FPS counter or frametime graph over it is unreadable and looks like a fault:
# measured 2026-12-12, the overlay "goes haywire" the moment the game starts and is normal again once the
# patcher window is closed. The cap and the latency have to apply to the launcher as well, so the two
# copies of the file differ by exactly that one line.
write_dxvk_conf() {
    local cfg=${CFG:-} d wrote='' all='' nonhud=''
    [[ -z $cfg ]] && return 0
    all=$(printf '%s\n' "$cfg" | tr ';' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -v '^[[:space:]]*$')
    nonhud=$(printf '%s\n' "$all" | grep -v '^dxvk\.hud[[:space:]]*=')
    local -a game=() lch=()
    for d in "$(client_dir)" "$(client_dir)/appdata"; do [[ -d $d ]] && game+=("$d"); done
    for d in "${EXE%/*}" "${EXE%/*}/bin/nexon_client"; do [[ -d $d ]] && lch+=("$d"); done
    for d in "${game[@]}"; do
        [[ $(cat "$d/dxvk.conf" 2>/dev/null) == "$all" ]] ||
            { printf '%s\n' "$all" >"$d/dxvk.conf"; wrote+="${wrote:+, }game/$(basename "$d")"; }
    done
    for d in "${lch[@]}"; do
        [[ $(cat "$d/dxvk.conf" 2>/dev/null) == "$nonhud" ]] ||
            { printf '%s\n' "$nonhud" >"$d/dxvk.conf"; wrote+="${wrote:+, }launcher/$(basename "$d")"; }
    done
    [[ -n $wrote ]] && echo "dxvk.conf written: $wrote (the file route; the env route needs the unhidden environment)"
    return 0
}

set_toggle() { # set_toggle KEY VALUE; VALUE=__unset__ removes the key
    local key=$1 value=$2 tmp
    tmp=$(mktemp)
    grep -v "^$key=" "$ENVF" 2>/dev/null >"$tmp" || true
    [[ $value == __unset__ ]] || printf '%s=%s\n' "$key" "$value" >>"$tmp"
    mv "$tmp" "$ENVF"
    echo "$key=${value/__unset__/<unset>} (applies on the next start)"
}

# DXVK 3.1.1 has no DXVK_FRAME_RATE any more -- strings over the runner's own d3d9.dll/dxgi.dll show
# only dxvk.maxFrameRate, d3d9.maxFrameRate, dxgi.maxFrameRate and dxvk.hud -- so both toggles live
# in one DXVK_CONFIG line, which is what the game client actually reads. Leaving the old variable
# behind is silently ignored: the client ran at 1400 fps with DXVK_FRAME_RATE=144 set.
read_cfg()  { [[ -f $ENVF ]] && sed -n 's/^DXVK_CONFIG=//p' "$ENVF" | head -1; }
write_cfg() { # write_cfg - an empty config means "no DXVK overrides": drop the key entirely
    [[ -z $1 ]] && set_toggle DXVK_CONFIG "__unset__" || set_toggle DXVK_CONFIG "$1"
}
cfg_set() { # cfg_set KEY VALUE; VALUE=__unset__ drops the key from the config line
    local key=$1 value=$2 line out=''
    while IFS= read -r line; do
        line=${line#"${line%%[![:space:]]*}"}                 # trim leading blanks
        [[ -z $line || ${line%%[ =]*} == $key ]] || out+="${out:+; }$line"
    done < <(tr ';' '\n' <<<"${CFG:-}")
    [[ $value == __unset__ ]] || out+="${out:+; }$key = $value"
    CFG=$out
}

# The panel decides what a sane frame cap is: capping at 144 on a 60 Hz laptop just moves tearing around, and
# capping below the panel adds frame-pacing jitter. Two host sources and one in-guest source:
#   xrandr        - the current mode with its exact refresh (this box reads 143.88 on a 144 Hz eDP panel)
#   /sys/class/drm - the preferred mode of each connected connector; resolution only, no refresh
#   d3d9info      - core/probe/d3d9info32.exe asks the D3D9 path Client.exe itself reads, which is the only
#                   source that also works on Wayland, and costs a wine start (~15 s), so it is the fallback.
host_mode() { # host_mode -> "OUTPUT WxH HZ"; HZ is empty when the source in use cannot name a refresh
    local xr line d m b
    if command -v xrandr >/dev/null 2>&1; then
        xr=$(DISPLAY=${DISPLAY:-:0} xrandr --current 2>/dev/null)
        # Xwayland on a rotated panel reports the CRTC geometry on the connected line (`1280x800+0+0 right`)
        # and the unrotated mode name on the mode line (`800x1280 59.93*`), which is what a Steam Deck
        # exposes. Prefer the geometry; fall back to the mode name only when the connected line has none.
        line=$(awk '
          /^[A-Za-z0-9_.-]+ connected/ {
              out=$1
              for (i=1;i<=NF;i++) if ($i ~ /^[0-9]+x[0-9]+\+[0-9]+\+[0-9]+$/) { geom=$i; sub(/\+.*/, "", geom) }
          }
          /^[ \t]+[0-9]+x[0-9]+/ {
              for (i=1;i<=NF;i++) if ($i ~ /\*/) {
                  split($i,a,"*"); res=(geom != "" ? geom : $1); print out, res, a[1]; exit
              }
          }
        ' <<<"$xr")
        [[ -n $line ]] && { printf '%s\n' "$line"; return 0; }
    fi
    for d in /sys/class/drm/*/; do
        [[ $(cat "$d/status" 2>/dev/null) == connected ]] || continue
        m=$(head -1 "$d/modes" 2>/dev/null)
        [[ -n $m ]] || continue
        b=${d%/}
        # Steam Deck panels are natively portrait (800x1280) and rotated to landscape by the compositor.
        if [[ -n $DECK_MODEL && $m =~ ^([0-9]+)x([0-9]+)$ && ${BASH_REMATCH[1]} -lt ${BASH_REMATCH[2]} ]]; then
            m="${BASH_REMATCH[2]}x${BASH_REMATCH[1]}"
        fi
        printf '%s %s\n' "${b##*/}" "$m"; return 0
    done
    return 1
}

# ---------------------------------------------------------------- host telemetry
# NVIDIA numbers come from nvidia-smi; AMD and Intel numbers from sysfs (amdgpu exposes gpu_busy_percent,
# mem_info_*, pp_dpm_sclk and hwmon; no root needed, no nvidia-smi on a Steam Deck). The watch census and
# status both read this so a SteamOS/RADV session has the same memory/clock columns an NVIDIA box does.
gpu_metrics() { # -> "util sclk_mhz vram_used_mb vram_total_mb gtt_used_mb gtt_total_mb temp_c power_w"
    local u=0 sc=0 vu=0 vt=0 gu=0 gt=0 tc=0 pw=0 out line d f val
    if command -v nvidia-smi >/dev/null 2>&1; then
        out=$(nvidia-smi --query-gpu=utilization.gpu,clocks.sm,memory.used,memory.total,temperature.gpu,power.draw \
              --format=csv,noheader,nounits 2>/dev/null | head -1 | tr -d ' ')
        if [[ -n $out ]]; then
            IFS=, read -r u sc vu vt tc pw <<<"$out"
            printf '%s %s %s %s 0 0 %s %s\n' "${u%.*}" "${sc%.*}" "${vu%.*}" "${vt%.*}" "${tc%.*}" "${pw%.*}"
            return 0
        fi
    fi
    for d in /sys/class/drm/card[0-9]*/device; do
        [ -r "$d/gpu_busy_percent" ] || continue
        read -r u < "$d/gpu_busy_percent" 2>/dev/null || u=0
        read -r val < "$d/mem_info_vram_used" 2>/dev/null && vu=$(( val / 1048576 )) || vu=0
        read -r val < "$d/mem_info_vram_total" 2>/dev/null && vt=$(( val / 1048576 )) || vt=0
        read -r val < "$d/mem_info_gtt_used" 2>/dev/null && gu=$(( val / 1048576 )) || gu=0
        read -r val < "$d/mem_info_gtt_total" 2>/dev/null && gt=$(( val / 1048576 )) || gt=0
        if [ -r "$d/pp_dpm_sclk" ]; then
            while IFS= read -r line; do
                if [[ $line == *'*'* && $line =~ ([0-9]+)Mhz ]]; then sc=${BASH_REMATCH[1]}; break; fi
            done < "$d/pp_dpm_sclk"
        fi
        for f in "$d"/hwmon/hwmon*/temp1_input; do
            [ -r "$f" ] || continue
            read -r val < "$f" 2>/dev/null && { tc=$(( val / 1000 )); break; }
        done
        for f in "$d"/hwmon/hwmon*/power1_average; do
            [ -r "$f" ] || continue
            read -r val < "$f" 2>/dev/null && { pw=$(( val / 1000000 )); break; }
        done
        printf '%s %s %s %s %s %s %s %s\n' "${u:-0}" "${sc:-0}" "${vu:-0}" "${vt:-0}" "${gu:-0}" "${gt:-0}" "${tc:-0}" "${pw:-0}"
        return 0
    done
    printf '0 0 0 0 0 0 0 0\n'
}
mem_avail_mb() { awk '/^MemAvailable:/{print int($2/1024)}' /proc/meminfo 2>/dev/null; }
mem_total_mb() { awk '/^MemTotal:/{print int($2/1024)}' /proc/meminfo 2>/dev/null; }
swap_used_mb() { awk '/^SwapTotal:/{t=$2}/^SwapFree:/{f=$2}END{print int((t-f)/1024)}' /proc/meminfo 2>/dev/null; }
zram_used_mb() {
    local a b v rest
    if read -r a b v rest < /sys/block/zram0/mm_stat 2>/dev/null; then printf '%d' $((v / 1048576)); else printf '0'; fi
}
psi_mem_some() { awk '/^some/{sub(/^avg10=/,"",$2); print $2}' /proc/pressure/memory 2>/dev/null; }
cpu_ghz() { awk '/^cpu MHz/{s+=$4;n++}END{if(n)printf "%.2f",s/n/1000; else print 0}' /proc/cpuinfo; }
cpu_temp_c() {
    local d n v
    for d in /sys/class/hwmon/hwmon*; do
        read -r n < "$d/name" 2>/dev/null || continue
        case $n in
            k10temp|zenpower|coretemp|cpu_thermal)
                read -r v < "$d/temp1_input" 2>/dev/null && { printf '%d' $((v / 1000)); return 0; } ;;
        esac
    done
    printf '0'
}
gpu_status_line() { # human one-liner for status and the bundle
    local u sc vu vt gu gt tc pw name='' extra=''
    read -r u sc vu vt gu gt tc pw < <(gpu_metrics)
    if command -v nvidia-smi >/dev/null 2>&1; then
        name=$(nvidia-smi --query-gpu=name,driver_version --format=csv,noheader 2>/dev/null | head -1)
    fi
    if [ -z "$name" ]; then
        name=$(lspci -D 2>/dev/null | grep -iE 'VGA compatible controller|Display controller|3D controller' |
               head -1 | sed 's/^[^ ]* //')
    fi
    [ "${gt:-0}" -gt 0 ] && extra=", GTT ${gu}/${gt} MiB"
    if [ "${vt:-0}" = 0 ] && [ "${sc:-0}" = 0 ] && [ "${tc:-0}" = 0 ]; then
        printf '%s -- no GPU telemetry (no nvidia-smi and no amdgpu sysfs)' "${name:-GPU}"
        return 0
    fi
    printf '%s -- util %s%%, VRAM %s/%s MiB%s, %s MHz, %s C, %s W' \
        "${name:-GPU}" "${u:-0}" "${vu:-0}" "${vt:-0}" "$extra" "${sc:-0}" "${tc:-0}" "${pw:-0}"
}
gpu_probe_line() { # compact line for the page header
    local u sc vu vt gu gt tc pw
    read -r u sc vu vt gu gt tc pw < <(gpu_metrics)
    if [ "${vt:-0}" = 0 ] && [ "${sc:-0}" = 0 ] && [ "${tc:-0}" = 0 ]; then
        printf 'none reported (no nvidia-smi, no amdgpu sysfs)'
        return 0
    fi
    if [ "${gt:-0}" -gt 0 ]; then
        printf 'util %s%%, VRAM %s/%s MiB, GTT %s/%s MiB, %s MHz, %s C' \
            "${u:-0}" "${vu:-0}" "${vt:-0}" "${gu:-0}" "${gt:-0}" "${sc:-0}" "${tc:-0}"
    else
        printf 'util %s%%, VRAM %s/%s MiB, %s MHz, %s C' "${u:-0}" "${vu:-0}" "${vt:-0}" "${sc:-0}" "${tc:-0}"
    fi
}

probe_mode() { # probe_mode [32|64] -> "WxH HZ" as the prefix's own D3D9 path answers
    local arch=${1:-32} dir=$GAMEDIR/core/probe out
    [[ -f $dir/d3d9info$arch.exe ]] || dir=$GAMEDIR/build/probe
    [[ -f $dir/d3d9info$arch.exe ]] || return 1
    out=$(wine_env env DXVK_LOG_LEVEL=error "$WINE" "$dir/d3d9info$arch.exe" 2>&1 |
          sed -n 's/.*desktop mode \([0-9]*x[0-9]*\) refresh \([0-9]*\) Hz.*/\1 \2/p' | head -1)
    [[ -n $out ]] && { printf '%s\n' "$out"; return 0; }
    return 1
}

round_hz() { printf '%d' "$(awk -v h="${1:-0}" 'BEGIN{printf "%.0f", h+0.5}')"; }
cap_now()  { read_cfg | sed -n 's/.*dxvk.maxFrameRate = \([0-9][0-9]*\).*/\1/p' | head -1; }

# Each arch needs its own copy. nexon_client.exe is PE32: the launcher's GPU process loads d3d9/dxgi from
# SysWOW64, and Wine uses whatever is there instead of the 64-bit dll in system32. Leaving the seeded
# symlink to Wine's builtin i386 dll in place is what keeps the login window from ever appearing.
link_src() { # link_src <dll> <x86_64|i386> -> the build's own copy for that arch, if it ships one
    local dll=$1 arch=$2 dir
    case $arch:$dll in i386:nvapi64) dll=nvapi ;; i386:nvofapi64) return 1 ;; esac
    for dir in "$GPU_BUILD/files/lib/wine/dxvk" "$GPU_BUILD/files/lib/wine/vkd3d-proton" "$GPU_BUILD/files/lib/vkd3d" "$GPU_BUILD/files/lib/wine/nvapi" "$GPU_BUILD/files/lib/wine/icu"; do
        [[ -f $dir/$arch-windows/$dll.dll ]] && { printf '%s/%s-windows/%s.dll' "$dir" "$arch" "$dll"; return 0; }
    done
    return 1
}
d3d_dlls() { # d3d_dlls - the dlls this build can actually supply, prefixed or not
    local dll
    for dll in $DXVK_DLLS $VKD3D_DLLS $VKD3D_LIBS $EXTRA_DLLS; do link_src "$dll" x86_64 >/dev/null && printf '%s ' "$dll"; done
}
dxvk_stale() { # dxvk_stale -> 0 when a pinned d3d dll is missing or is not the runner's build copy
    local pair dll src archdir arch f want
    for pair in system32:x86_64 syswow64:i386; do
        archdir=${pair%%:*}; arch=${pair##*:}
        for dll in $(d3d_dlls); do
            src=$(link_src "$dll" "$arch") || continue
            f="$PREFIX/drive_c/windows/$archdir/$dll.dll"
            [[ -f $f ]] || return 0
            want=$(md5sum "$src" | cut -d' ' -f1)
            [[ $want == $(md5sum "$f" | cut -d' ' -f1) ]] || return 0
        done
    done
    return 1
}
link_dxvk() {
    # Pin both trees: system32 gets the build's x86_64 copies, syswow64 its i386 copies. A runner
    # upgrade, a launcher update or the seed's own symlinks can leave either side pointing at Wine's
    # builtins, and 32-bit and 64-bit then disagree about who implements D3D.
    # --remove-destination: a prefix may hold a symlink into the runner here; plain cp would follow it
    # and rewrite the runner's own file.
    local pair dll src archdir arch
    for pair in system32:x86_64 syswow64:i386; do
        archdir=${pair%%:*}; arch=${pair##*:}
        for dll in $(d3d_dlls); do
            src=$(link_src "$dll" "$arch") || continue
            cp --remove-destination -f "$src" "$PREFIX/drive_c/windows/$archdir/$dll.dll"
        done
    done
}

# The VC++ runtime set the launcher's Electron coreapp loads (through ffi-napi), kept in the two
# arch layouts the runner ships: system32 (x86_64) and syswow64 (i386). Proton re-copies these on
# every launch via its config_info builtin_dll_copy list; winetricks' vcrun verbs put Microsoft's
# copies there instead, and on those the coreapp kills itself during its own startup (4 MiB stack
# overflow, 0xc00000fd, right after the version line in nexon_runtime_debug.log). So they are
# re-pinned here exactly like DXVK's dlls: the fix is "the runner's copy wins", not a flag.
# The older msvcr* names are what Mabinogi.exe's own D3DX9/XAudio side loads; the runner ships them for
# both arches, so they belong in the same "the runner's copy wins" sweep as the 2015+ set.
RUNTIME_DLLS='ucrtbase msvcp140 msvcp140_1 msvcp140_2 msvcp140_codecvt_ids vcruntime140 vcruntime140_1 vccorlib140 concrt140 msvcr80 msvcr90 msvcr100 msvcr110 msvcr120 msvcr120_app'
runtime_src() { # runtime_src <arch> <dll> -> the runner's copy, when this build ships one
    local f="$RUNNER/files/lib/wine/$1-windows/$2.dll"
    [[ -f $f ]] && printf '%s' "$f"
}
runtime_stale() { # runtime_stale -> 0 when a runtime dll is missing or is not the runner's build
    local dll src
    for dll in $RUNTIME_DLLS; do
        src=$(runtime_src x86_64 "$dll") || continue
        [[ -f $PREFIX/drive_c/windows/system32/$dll.dll ]] || return 0
        [[ $(md5sum "$PREFIX/drive_c/windows/system32/$dll.dll" | cut -d' ' -f1) == $(md5sum "$src" | cut -d' ' -f1) ]] || return 0
    done
    return 1
}
link_runtime() {
    local dll src
    for dll in $RUNTIME_DLLS; do
        src=$(runtime_src x86_64 "$dll") && cp --remove-destination -f "$src" "$PREFIX/drive_c/windows/system32/$dll.dll"
        src=$(runtime_src i386 "$dll") && cp --remove-destination -f "$src" "$PREFIX/drive_c/windows/syswow64/$dll.dll"
    done
}

# The login page names Microsoft families: Arial, Times New Roman, Courier New, Georgia, Lucida Console,
# Microsoft Sans Serif, Malgun Gothic, Microsoft YaHei, Gulim, SimSun, Nirmala UI. Measured 2026-12-09 by
# prefix bisection (notes/STATUS.md, 12-09): a prefix that paints goes blank when those 14 names are taken out of
# drive_c/windows/Fonts, and a prefix that has been blank all along paints when they are put back. What the
# blank page is: the page composites its background and draws no glyphs -- 0 bright pixels in the page band,
# frame stuck at its 648 px minimum instead of 698. Font matching reads the family name *inside* the file, so
# aliasing Liberation or Noto under the name arial.ttf does nothing (measured: still blank); the box has to own
# a file whose family really is that name. Our patched runner ships none of the 14 (6 symbol faces, no
# files/share/fonts at all), so they are linked from the GPU build the prefix already points at -- GE-Proton
# carries all 14 -- and never bundled by us.
# Measured split: the first list is what the page needs to paint (arm T in notes/STATUS.md paints with exactly
# these, CJK absent; the clean-room install paints with exactly these from winetricks corefonts). The
# second list is for Korean text -- linked when available, never a reason to call a prefix stale.
MS_FACES='arial.ttf arialbd.ttf cour.ttf courbd.ttf georgia.ttf times.ttf'
CJK_FACES='lucon.ttf micross.ttf malgun.ttf msgothic.ttc msyh.ttf msyhbd.ttf nirmala.ttf simsun.ttc'
# Every folder font_src is allowed to take a face from, in the order it tries them. A named array rather
# than an inline for-list because `diagnose` prints it verbatim: a report that says "nothing on this box
# has arial.ttf" has to say which boxes it looked in, and a second copy of this list would drift.
FONT_DIRS=("$GPU_BUILD/files/share/fonts" "$GPU_BUILD/files/share/fonts/alt"
           "$GPU_BUILD/files/share/wine/fonts" "$RUNNER/files/share/fonts"
           "$RUNNER/files/share/fonts/alt" "$RUNNER/files/share/wine/fonts"
           "$HOME"/Games/runners/*/files/share/fonts
           "$HOME"/Games/build/*/runners/*/files/share/fonts
           "$HOME"/Games/*/pfx/drive_c/windows/Fonts)
font_src() { # font_src <name> -> a copy this box already owns, or nothing
    # The patched runners ship no text faces at all, so the search has to leave the resolved build:
    # any other runner on the box, or any other prefix that already has the face, can supply it.
    local n=$1 d hit
    for d in "${FONT_DIRS[@]}"; do
        [[ -d $d ]] || continue
        hit=$(find "$d" -maxdepth 1 -iname "$n" -printf '%p\n' 2>/dev/null | head -1)
        [[ -n $hit && -s $hit ]] && { printf '%s' "$hit"; return 0; }
    done
    return 1
}
fonts_stale() { # fonts_stale -> 0 when a family the login page needs cannot be answered
    # Only a readable file counts. A symlink is not enough: fonts were historically linked into the
    # GPU build, and re-pinning that build (or moving a runner) leaves the link dangling -- which is
    # how mabi-e2e ended up with 528 font files and still a blank login page.
    local n
    for n in $MS_FACES; do
        [[ -e $PREFIX/drive_c/windows/Fonts/$n ]] || return 0
    done
    return 1
}
link_fonts() { # link_fonts - put the Microsoft-named faces the login page asks for into the prefix
    local n src linked=0 miss=''
    mkdir -p "$PREFIX/drive_c/windows/Fonts"
    for n in $MS_FACES $CJK_FACES; do
        [[ -e $PREFIX/drive_c/windows/Fonts/$n ]] && continue
        if src=$(font_src "$n"); then
            cp -f "$src" "$PREFIX/drive_c/windows/Fonts/$n" && linked=$((linked + 1))
        else
            miss+=" $n"
        fi
    done
    # No MS corefonts in the prefix *is* the blank launcher window: the page names Arial / Times New
    # Roman / Courier New / Georgia and Wine matches the family name stored inside the file, so no
    # glyph is drawn and the frame never grows past its 648 px minimum. Measured 2026-12-09: the same
    # prefix is blank at 0.00 % bright pixels and paints at 17.85 % with exactly these six files.
    # Fetch them from Microsoft on this machine (core/fetch_corefonts.sh); we redistribute nothing.
    if [[ $miss == *arial* && -x ${0%/*}/fetch_corefonts.sh ]]; then
        echo "  ..    no Microsoft corefonts on this box -- fetching them from Microsoft (EULA applies)"
        WINEPREFIX=$PREFIX "${0%/*}/fetch_corefonts.sh" "$RUNNER" >>"$GAMEDIR/logs/fetch-corefonts.log" 2>&1 ||
            echo "  fix   the fetch failed, see $GAMEDIR/logs/fetch-corefonts.log"
        miss=''
        for n in $MS_FACES $CJK_FACES; do
            [[ -e $PREFIX/drive_c/windows/Fonts/$n ]] && continue
            if src=$(font_src "$n"); then
                cp -f "$src" "$PREFIX/drive_c/windows/Fonts/$n" && linked=$((linked + 1))
            else
                miss+=" $n"
            fi
        done
    fi
    fonts_missing=$miss
    (( linked )) && echo "  installed $linked Microsoft-named font faces into the prefix"
    if [[ -n $miss ]]; then
        msmissing=''
        for n in $MS_FACES; do [[ $miss == *" $n "* ]] && msmissing+=" $n"; done
        if [[ -n $msmissing ]]; then
            echo "  fix   : nothing on this box is$msmissing -- the login page names those families and draws no" \
                 "text without them (measured on one prefix: 0.00 % bright without, PAINTED 17.85 % with, same" \
                 "runner both times). Either '${0##*/} gpupin default' onto a build that carries them, or run" \
                 "  WINEPREFIX=$PREFIX '${0%/*}/fetch_corefonts.sh' $RUNNER"
        else
            # CJK faces are a different requirement from the six above, and the two must not share one
            # warning line: only Korean / Japanese / Chinese client text needs them, and the clean-room
            # prefix paints the login page with none of them installed. A free substitute answers neither
            # the name nor the fetch -- winetricks corefonts has no CJK, and fonts-noto-cjk stores the
            # family as "Noto Sans CJK KR", which is not the name the client asks for.
            echo "  note  : no source on this box for the CJK faces$miss -- Korean / Japanese / Chinese client" \
             "text needs them, the login page paints without them, and neither winetricks corefonts nor a" \
             "free font (fonts-noto-cjk) supplies those family names"
        fi
    fi
    return 0
}
# Wine's unix-root drive is a symlink inside the prefix: dosdevices/z: -> /. It is not recreated once
# removed, and with it gone a Windows process cannot walk the host at all: `if exist z:\etc\passwd`
# answers no, the drive list is C: alone, and the prefix's own hives - which hold Wine's registry
# namespace, 47 hits in user.reg - are unreachable from inside. Measured 2026-12-09 on a clone of a
# working prefix: delete the link, start a new process, `HIDDEN` + drives `C:` only. mountmgr still
# recreates the com ports and the raw `d::` disk link; neither is a drive letter. Kept only when a
# prefix carries a .mabi-zdrive marker or MABI_ZDRIVE=1 is set (debugging, or a client folder that has
# to live outside drive_c - the installer maps that to D: instead).
hide_unixroot() { # hide_unixroot - drop the unix-root drive unless this prefix opts out
    [[ -L $PREFIX/dosdevices/z: ]] || return 0
    [[ -f $PREFIX/.mabi-zdrive || ${MABI_ZDRIVE:-0} = 1 ]] && return 0
    rm -f "$PREFIX/dosdevices/z:" && echo "  removed the unix-root drive (dosdevices/z:) from this prefix"
}

# Wine replays HKCU\Volatile Environment into the environment block of every process in a session; it is
# where CLIENTNAME, SESSIONNAME and LOGONSERVER come from. It is per-session state that the hive keeps
# after the session that wrote it, so anything an old launcher run happened to have exported is handed to
# every process forever, patched runner or not. Measured in the live prefix on 2026-12-09: with the
# runner's environment patch in place the block still carried `DXVK_ENABLE_NVAPI=1` from a session weeks
# old - and that one is not merely a name to be read, it flips DXVK's own Auto rule for reporting an
# NVIDIA GPU. Deleting the key is safe: the next logon repopulates it from that session's environment,
# which this script keeps to WINEPREFIX/WINEDEBUG/WINEDLLOVERRIDES, the GPU pins and TEMP/TMP.
clean_volatile_env() { # clean_volatile_env - drop a stale per-session environment key
    local hits
    [[ -f $PREFIX/user.reg ]] || return 0
    hits=$(awk '/^\[Volatile Environment\]/{f=1;next} f && /^\[/{f=0} f' "$PREFIX/user.reg" 2>/dev/null |
           grep -oE '"(DXVK|VK_|PROTON|__NV|__GL|__VK|MESA|WINE)[A-Z_]*"=' | sort -u | tr -d '"' | tr '\n' ' ')
    [[ -z $hits ]] && return 0
    if wine_env "$WINE" reg delete 'HKCU\Volatile Environment' /f >/dev/null 2>&1; then
        echo "  cleared HKCU\\Volatile Environment: $hits(were replayed into every process in this prefix)"
    fi
    return 0
}
# Wine seeds TEMP from the hive's default user (`steamuser`) while USERPROFILE/APPDATA follow the real
# Unix name, so the two disagree in every prefix: a tell of its own, and a folder that may not exist.
ensure_profile_temp() { # ensure_profile_temp - one TEMP, under the profile the other vars name
    local u=${USER:-$(id -un)}
    mkdir -p "$PREFIX/drive_c/users/$u/AppData/Local/Temp" 2>/dev/null || true
}

# `d3dx9_43` is a Wine builtin, and which image answers for it depends on the wine build -- measured
# 2026-12-06 on one prefix: dwproton's wine-10 resolves the client's import to `appdata\D3DX9_43.dll` (the
# game's own Microsoft build, mapped as …/Nexon/Library/mabinogi/appdata/D3DX9_43.dll), wine-12.0rc1 resolves
# it to the builtin, and the builtin brings Wine's second D3D stack into the same process as DXVK's `d3d9`:
# `wined3d`, `opengl32`, `d3dxof`, `d3dcompiler_43`. Every texture, font atlas and sprite the client builds
# through D3DX9 then lives in a device DXVK never presents -- flat grey ground, black band for the sky,
# `Message` dialogs with a title and no body text, frozen on `Logging in…` -- while the geometry and the
# presented image are DXVK's. Pinning the name to the client's own copy (2 401 112 B, PE32+, no builtin
# marker) gives the wine-10 module list back and the world renders. That list is also what the anti-cheat
# sees, but the pin changes nothing about the kick: the cut still came at 21m16s (notes/STATUS.md).
game_dll_src() { # game_dll_src <dll> -> the client's own copy, when the install ships one
    local dll=$1 d hit
    for d in "$(client_dir)/appdata" "$(client_dir)"; do
        [[ -d $d ]] || continue
        hit=$(find "$d" -maxdepth 1 -iname "$dll.dll" -printf '%p\n' 2>/dev/null | head -1)
        [[ -n $hit ]] && { printf '%s' "$hit"; return 0; }
    done
    return 1
}
game_dll_stale() { # game_dll_stale -> 0 when a game-owned name is missing, a symlink, a builtin, or not the client's copy
    local dll src want f
    for dll in $GAME_OWNED; do
        src=$(game_dll_src "$dll") || continue
        f=$PREFIX/drive_c/windows/system32/$dll.dll
        [[ -f $f && ! -L $f ]] || return 0
        grep -qF 'Wine builtin DLL' "$f" && return 0
        want=$(md5sum "$src" | cut -d' ' -f1)
        [[ $want == $(md5sum "$f" | cut -d' ' -f1) ]] || return 0
    done
    return 1
}
link_game_dlls() { # link_game_dlls - put the client's own copies where Wine looks for them
    local dll src
    for dll in $GAME_OWNED; do
        src=$(game_dll_src "$dll") || continue
        cp --remove-destination -f "$src" "$PREFIX/drive_c/windows/system32/$dll.dll" || continue
        printf 'placed %s from %s\n' "$dll" "${src#"$GAMEDIR"/}"
    done
}

# Wine mirrors every font the host has into the registry: a prefix created today carries 2040 values whose
# data is a host path (`Z:\usr\share\fonts\truetype\noto\NotoColorEmoji.ttf` and friends), spread over
# `CurrentVersion\Fonts`, `Windows NT\CurrentVersion\Fonts`, their Wow6432Node mirrors and
# `HKCU\Software\Wine\Fonts\External Fonts`. Windows keeps its font table under C:\windows\Fonts, and any
# process that reads the table -- dwrite does, and any Windows app that walks the font registry -- sees this
# box's directory tree instead. Each file is copied into C:\windows\Fonts (a hard link is attempted
# first, but the host's system fonts are root-owned and `fs.protected_hardlinks` denies the link, so on
# a normal box this costs the size of the font set -- 467 MB here) and the values are rewritten to the
# path they now live at. Windows Installer's records get the same treatment: the folder an MSI came out of
# is kept verbatim -- in this prefix it was winetricks' download cache, and in one that came from
# Proton-GE somebody's build directory (`Z:\mnt\Storage\Projects\Development\proton\build\dist\...`) --
# and that string is not a Windows path. Nothing here is copied, and it is idempotent: a scrubbed prefix
# finds no entries and does nothing.
host_path_entries() { # host_path_entries - registry values whose data names this host's filesystem
    local f root
    for f in "$PREFIX/system.reg" "$PREFIX/user.reg"; do
        [[ -r $f ]] || continue
        [[ $f == *system.reg ]] && root=HKEY_LOCAL_MACHINE || root=HKEY_CURRENT_USER
        awk -v root="$root" '
            /^\[/ { key = substr($0, 2); sub(/\].*/, "", key); gsub(/\\\\/, "\\", key); next }
            {
                line = $0
                if (line !~ /^"/) next
                p = index(line, "=\"")
                if (p == 0 && line ~ /=str\([0-9]+\):"/) p = index(line, ":\"")
                if (p == 0) next
                name = substr(line, 1, index(line, "\"=") - 1)
                gsub(/^"|"$/, "", name)
                val = substr(line, p + 1)
                sub(/^"/, "", val); sub(/"$/, "", val)
                gsub(/\\\\/, "\\", val)
                if (substr(val, 1, 3) != "Z:\\" && substr(val, 1, 9) != "\\??\\unix\\") next
                if (key !~ /[Ff]onts$/ && key !~ /SourceList|InstallProperties|Uninstall/) next
                kind = (key ~ /[Ff]onts$/) ? "font" : "installer"
                printf "%s\t%s\t%s\t%s\t%s\n", root, key, name, kind, val
            }
        ' "$f"
    done
}
host_path_count() { # host_path_count - how many such values are still in the hives.
    # The same fact has two spellings: Wine's dos-device form `Z:\...` and its object-manager form
    # `\??\unix\...`. Matching only the first is what let a prefix hold 683 host-path font entries while
    # every counter here reported zero -- measured 2026-12-10: mabi-v109 blank at 0.00 % with
    # hostpath=683, while every prefix that paints holds 0 of them.
    grep -cF -e '"Z:\\' -e '"\\??\\unix\\' "$PREFIX/system.reg" "$PREFIX/user.reg" 2>/dev/null |
        awk -F: '{ s += $NF } END { print s + 0 }'
}

# --- is this prefix answering as a machine, or as the Linux box underneath it? -----------------
# The hardening this project ships is three patches in three different files, and any one of them can be
# missing on its own. Measured 2026-12-13 on this box's own runner: an install out of the build tree overwrote
# every windows-side dll of wine-12.0rc1-h4 with unpatched copies at 08:33, while ntdll.so kept the SMBIOS and
# environment patches. The computer name, adapter names, MACs and disk serials in every session after that came
# straight off the host, and nothing in the launcher said so -- `identity show` only told anyone when asked
# directly, and the published tarball (the thing users install) was fine the whole time. Reading the binaries is
# the one check that cannot go stale: three greps, works on any build, and it separates h1 from h3 from h4
# without a version table that has to be updated by hand.
runner_level() { # runner_level -> 0 unpatched, 1 identity, 2 + SMBIOS firmware table, 3 + hidden Unix environment
    local w64="$RUNNER/files/lib/wine/x86_64-windows/iphlpapi.dll"
    local w32="$RUNNER/files/lib/wine/i386-windows/iphlpapi.dll"
    local so="$RUNNER/files/lib/wine/x86_64-unix/ntdll.so"
    local lvl=0
    grep -qaP 'W\0i\0n\0e\0\\\0I\0d\0e\0n\0t\0i\0t\0y' "$w64" 2>/dev/null &&
        grep -qaP 'W\0i\0n\0e\0\\\0I\0d\0e\0n\0t\0i\0t\0y' "$w32" 2>/dev/null && lvl=1
    [[ $lvl = 1 ]] && grep -qaP 'S\0M\0B\0I\0O\0S' "$so" 2>/dev/null && lvl=2
    [[ $lvl = 2 ]] && grep -qa 'WINE_HIDE_ENV' "$so" 2>/dev/null && lvl=3
    printf '%s' "$lvl"
}
dxgi_is_builtin() { # dxgi_is_builtin -> 0 while dxgi still resolves to Wine's own builtin (wined3d)
    local tgt; tgt=$(readlink -f "$PREFIX/drive_c/windows/system32/dxgi.dll" 2>/dev/null)
    [[ $tgt == "$RUNNER/files/lib/wine/x86_64-windows/"* ]]
}
# hardening_blockers [light] - one line per reason this environment is not what a real machine would answer,
# each ending with the command that clears it. `light` skips the one check that has to ask Wine a question (the
# 32-bit registry view), because `probe` runs this on a poll every few seconds and one regq costs a second or two.
# Every line is something `play` cannot fix on its own: play re-links DXVK, the VC++ runtime, the game's own dlls
# and the fonts, and it writes the identity into the hive. What it cannot do is compile a patch, or decide to
# change the machine this prefix answers as mid-session.
hardening_blockers() {
    local lvl light=${1:-}; lvl=$(runner_level)
    case $lvl in
        0) echo "wine build ${RUNNER##*/} carries no identity patch: the computer name, adapter names, MACs and disk serials in this session come off this host | fix: '$(self_cmd) runner NAME' picks a hardened build, or core/install_mabi_debian.sh installs one" ;;
        1) echo "${RUNNER##*/} is an identity-only build: GetSystemFirmwareTable still answers with this machine's firmware strings | fix: '$(self_cmd) runner NAME' with wine-12.0rc1-h3 or newer" ;;
        2) echo "${RUNNER##*/} imports the Unix environment into every Windows process (HOME, PATH, DBUS_*, XAUTHORITY and the rest) | fix: '$(self_cmd) runner NAME' with wine-12.0rc1-h5" ;;
    esac
    # The three identity-field checks only mean anything once an identity exists. A prefix that has never been
    # played has no identity.env at all, and listing "CxSupportId is Wine's shipped constant" plus "no claimed
    # Windows version" for it is three fixes for a state that fixes itself -- `play` draws one
    # (identity_write -> identity_gen) and the installer draws one at the end of stage 4. hardening_show's own
    # `identity : none yet -- play draws one` line is the honest statement of that state.
    if identity_patched && [[ -f $IDENTF ]]; then
        [[ $light = light ]] || wow64_view ||
            echo "the 32-bit view of the identity keys is missing, and the client is 32-bit, so it falls back to this host's values | fix: $(self_cmd) identity apply"
        [[ -n $(ident_get CX_SUPPORT_ID) ]] ||
            echo "CxSupportId is Wine's shipped constant -- the same 16 bytes in every prefix this build creates, so it matches no real machine and every other prefix here | fix: $(self_cmd) identity cxsupport"
        [[ -n $(ident_get WIN_BUILD) ]] ||
            echo "no claimed Windows version: the registry answers wine.inf's build number, not one this identity drew | fix: $(self_cmd) identity win11 (or win10)"
    fi
    fonts_stale &&
        echo "a font family the login page asks for cannot be answered from this box -- the window maps and the page stays blank | fix: core/install_mabi_debian.sh --fonts (it fetches the Microsoft core faces once and caches them)"
    dxgi_is_builtin &&
        echo "this prefix's dxgi resolves to Wine's builtin (wined3d) -- the window maps, nothing paints | fix: $(self_cmd) gpupin default"
}
hardening_show() { # hardening_show - the whole compliance picture in one command, for a person or a bug report
    local lvl bad; lvl=$(runner_level)
    case $lvl in
        0) bad='none -- no identity patch at all' ;;
        1) bad='identity only (the h1/h2 level)' ;;
        2) bad='identity + SMBIOS (the h3 level)' ;;
        3) bad='identity + SMBIOS + environment scrubbing (the h4 level, h5 adds the heap fix)' ;;
    esac
    echo "wine build  : ${RUNNER##*/}"
    echo "  patches   : $bad"
    echo "  gpu dlls  : $(cat "$GPU_BUILD/files/lib/wine/dxvk/version" 2>/dev/null || echo 'this build ships no DXVK')$([[ $GPU_BUILD == "$RUNNER" ]] || echo "   (pinned from ${GPU_BUILD##*/})")"
    echo "  dxgi      : $(dxgi_is_builtin && echo 'Wine builtin (wined3d) -- nothing paints' || echo 'DXVK, md5-matched to the pinned build')"
    echo "  fonts     : $(fonts_stale && echo 'a face the login page needs is missing -- blank page' || echo 'every face the login page asks for is answered')"
    echo "  registry  : $(host_path_count) value(s) name this host's filesystem (0 is what every prefix that paints holds)"
    echo "  identity  : $( [[ -f $IDENTF ]] && printf '%s (profile %s)' "$(ident_get COMPUTERNAME)" "$(ident_profile)" || echo 'none yet -- play draws one') in $IDENTF"
    echo "  ntsync    : $([[ -e /dev/ntsync ]] && echo present || echo 'absent -- esync/fsync instead')"
    local blocks; blocks=$(hardening_blockers)
    if [[ -z $blocks ]]; then
        echo "verdict     : hardened -- nothing above names this host"
    else
        echo "verdict     : $(grep -c . <<<"$blocks") open item(s), each with its fix below"
        sed 's/^/  fix       : /' <<<"$blocks" | sed 's/ | fix: /\n               /'
    fi
    echo "  prove it    : $(self_cmd) identity verify (the firmware table, both bitnesses) and tools/envdump (the environment block)"
}
identity_cxsupport() { # identity_cxsupport - give this identity its own CxSupportId blob. Wine ships one fixed
    # value in every default prefix, so all Wine prefixes ever created answer with the same 16 bytes; a real
    # machine's differs. Fresh identities draw one (identity_gen), so this only exists to bring an old identity
    # up to date without redrawing the machine it already answers as.
    [[ -f $IDENTF ]] || identity_gen
    [[ -f $IDENTF ]] || { echo "identity    : cannot write $IDENTF" >&2; return 1; }
    local tmp; tmp=$(mktemp)
    grep -v '^CX_SUPPORT_ID=' "$IDENTF" >"$tmp" &&
        printf 'CX_SUPPORT_ID=%s\n' "$(rand_str 32 '0-9a-f')" >>"$tmp" && mv "$tmp" "$IDENTF" ||
        { rm -f "$tmp"; echo "identity    : could not rewrite $IDENTF" >&2; return 1; }
    rm -f "$PREFIX/.mabi-identity"   # the import below is keyed on the file's md5; this says so explicitly
}
# --- what the GPU actually did, read out of the session log and the kernel ---------------------
# dxvk_device - the adapter DXVK created its device on, not the last one it enumerated. `Found device:` lists
# every adapter and DXVK follows it with `Skipping: Software driver`, so the tail of that list is Mesa's
# llvmpipe on any box that installs lvp_icd. Reading it that way told a healthy NVIDIA box (GM107M, 2026-12-11)
# that its Vulkan ICD was missing, two lines below the log's own `Creating device:` / `NVIDIA GeForce GTX 860M:`
# / `Driver: NVK`, and the player spent the afternoon chasing a prefix that was fine.
dxvk_device() { # dxvk_device -> "adapter (driver)" from $LOG; empty when nothing has run yet
    local name drv
    name=$(sed -n '/Creating device:/{n;s/^info:[[:space:]]*//;s/:[[:space:]]*$//;p}' "$LOG" 2>/dev/null | tail -1)
    drv=$(sed -n '/Creating device:/,$p' "$LOG" 2>/dev/null |
          sed -n 's/^info:[[:space:]]*Driver[[:space:]]*:[[:space:]]*//p' | head -1)
    if [[ -n $name ]]; then printf '%s%s' "$name" "${drv:+ ($drv)}"; return 0; fi
    sed -n 's/^info:[[:space:]]*Found device: //p' "$LOG" 2>/dev/null |
        grep -viE 'llvmpipe|lavapipe|swiftshader|softpipe|virtio|gfxstream' | tail -1
}
# One kernel-journal read per command, not one per counter, and the caller may narrow the window. Measured
# 2026-12-13 on this box: reading this boot's kernel log costs 2.3 s (78 125 lines) while the same query with
# `--since @epoch` costs 0.10 s -- and `probe` asks both GPU counters below on a poll that runs every few
# seconds, so an unbounded pair would spend five seconds of every poll in journalctl. The window is the memo
# key, so two counters asking for the same window read the journal once. KJ_READABLE carries whether
# journalctl could be read at all, which is what the `n/a` below means: an empty window is a real zero, an
# unreadable journal is not.
KJ_KEY=__unset__ KJ_TEXT='' KJ_READABLE=0
kernel_journal() { # kernel_journal [SECONDS] -> this boot's kernel log, narrowed to the last SECONDS if given
    local win=${1:-}
    [[ $KJ_KEY == "$win" ]] && { printf '%s' "$KJ_TEXT"; return; }
    KJ_KEY=$win KJ_TEXT='' KJ_READABLE=0
    command -v journalctl >/dev/null 2>&1 || return
    if [[ -n $win ]]; then
        KJ_TEXT=$(journalctl -k -b --no-pager --since "@$(( $(date +%s) - win ))" 2>/dev/null)
    else
        KJ_TEXT=$(journalctl -k -b --no-pager 2>/dev/null)
    fi
    [[ $? = 0 ]] && KJ_READABLE=1
    printf '%s' "$KJ_TEXT"
}
# gpu_fault_count - "<kernel Xid> <DXVK DEVICE_LOST/CS-thread>". A driver fault and a Nexon kick are identical
# in the process table -- the picture stops, the client disappears minutes later -- and only these two sources
# separate them: the kernel prints Xid lines carrying `pid=… name=client.exe`, DXVK answers with
# VK_ERROR_DEVICE_LOST. `journalctl -k` needs no root on a stock Ubuntu; when the journal is not readable the
# count comes back n/a, and the callers say so rather than claiming zero.
KGPU_FAULT_RE='Xid|Graphics Exception|amdgpu.*(GPU reset|ring [a-z0-9.]+ timeout|VM_L2_PROTECTION_FAULT|page fault|ring [a-z0-9.]+ test failed)'
gpu_fault_count() { # gpu_fault_count [SECONDS] -> "<kernel GPU faults> <DXVK DEVICE_LOST/CS-thread>"; SECONDS narrows the kernel half
    local j x='' d
    j=$(kernel_journal "${1:-}")
    [[ $KJ_READABLE = 1 ]] && x=$(grep -cE "$KGPU_FAULT_RE" <<<"$j")
    d=$(grep -c 'VK_ERROR_DEVICE_LOST\|Exception on CS thread' "$LOG" 2>/dev/null)
    printf '%s %s' "${x:-n/a}" "${d:-0}"
}
# gpu_swap_pressure - "<swapchain recreates> <EDID complaints>". The GM107M fault (2026-12-11) arrived with
# `Presenter: Got VK_SUBOPTIMAL_KHR, recreating swapchain` and `ResetSwapChain` in DXVK's log at the moment the
# kernel logged the shader exception, and the kernel was also printing `Unable to read EDID for display device
# … (HDMI-0)` about every 16 s all day. Recreating a swapchain is where DXVK builds presenter pipelines, so a
# display whose mode negotiation keeps failing is a candidate for the fault itself, not scenery.
gpu_swap_pressure() { # gpu_swap_pressure [SECONDS] -> "<swapchain recreates> <EDID complaints>"; SECONDS narrows the kernel half
    local j s e
    s=$(grep -c 'VK_SUBOPTIMAL_KHR\|ResetSwapChain' "$LOG" 2>/dev/null)
    e=''
    j=$(kernel_journal "${1:-}")
    [[ $KJ_READABLE = 1 ]] && e=$(grep -ciE 'unable to read EDID|EDID .* (fail|invalid)' <<<"$j")
    printf '%s %s' "${s:-0}" "${e:-n/a}"
}
# gpu_identity_answer - what the last session's log says DXGI answered for the adapter: the real card, or
# DXVK's fake pair. Measured here 2026-12-11 with the shipped probe: DXVK's default (Auto) DOES hide on this
# box -- `DXGI: Hiding actual GPU, reporting: vendor ID: 0x1002 / device ID: 0x73df` -- while the adapter
# description stays `NVIDIA GeForce RTX 2070 with Max-Q Design`, so the name and the ids disagree.
gpu_identity_answer() { # -> "hidden <vendor:device>" | "real" | ""
    local v d
    v=$(sed -n '/Hiding actual GPU/{n;s/.*vendor ID: //p}' "$LOG" 2>/dev/null | tail -1)
    d=$(sed -n '/Hiding actual GPU/,/device ID:/{s/.*device ID: //p}' "$LOG" 2>/dev/null | tail -1)
    [[ -n $v && -n $d ]] && { printf 'hidden %s:%s' "$v" "$d"; return 0; }
    grep -q 'Found device' "$LOG" 2>/dev/null && printf 'real'
}
# wedged_note PID... - say what an old process is still holding. A hung client never exits by itself: measured
# 2026-12-11 on the GM107M box, a wedged client.exe (state Ssl, 2.74 GB RSS) plus BlackCipher64.aes sat there
# for about 30 minutes holding roughly 450 MiB of a 2 GiB card, and the old message read as "somebody left a
# session open" when the truth was "a wedged process owns your GPU memory".
wedged_note() {
    local p st rss out
    for p in $1; do
        [[ -r /proc/$p/stat ]] || continue
        st=$(awk '{print $3}' "/proc/$p/stat" 2>/dev/null)
        rss=$(awk '/VmRSS/{print $2}' "/proc/$p/status" 2>/dev/null)
        printf '  pid %s: state %s, %s MiB resident\n' "$p" "$st" "$(( ${rss:-0} / 1024 ))"
        [[ $st == S* ]] &&
            printf '           sleeping with no work pending -- if its window shows no picture, it is wedged\n'
    done
    if command -v nvidia-smi >/dev/null 2>&1; then
        out=$(nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader,nounits 2>/dev/null | head -1)
        [[ -n $out ]] && printf '  GPU memory: %s MiB of %s MiB already taken by the processes above\n' \
            "${out%%,*}" "${out##*,}"
    fi
}
# guest_env_host_paths - the host-path carrier `host paths :` does not look at. The registry is counted and
# scrubbed, but Wine hands every Windows process WINECONFIGDIR / WINEDATADIR / WINEDLLDIR0 / WINEHOMEDIR /
# WINELOADER / WINEPREFIX / WINEUSERNAME with real host paths in them (as `\??\unix\home\<user>\...` once
# dosdevices/z: is unmounted). They cannot simply be dropped the way the Unix import was:
# build/wine-12.0rc1-env.patch records the measurement -- dlls/ntdll/loader.c reads WINESYSTEMDLLPATH back out
# of that same block, and gating the set off leaves a brand-new prefix dead at `could not load kernel32.dll,
# status c0000135`. So report them, and stop `host paths : 0` from reading as full coverage.
guest_env_host_paths() {
    wine_env "$WINE" cmd /c set 2>/dev/null | tr -d '\r' |
        sed -n 's/^\(WINECONFIGDIR\|WINEDATADIR\|WINEDLLDIR0\|WINEHOMEDIR\|WINELOADER\|WINEPREFIX\|WINESYSTEMDLLPATH\|WINEUSERNAME\)=.*/\1/p' |
        sort -u | tr '\n' ' '
}
scrub_host_paths() { # scrub_host_paths - move those values onto C: and hard-link the files they point at
    local regf="$GAMEDIR/logs/host-paths.reg" root key name kind val src base
    local dir="$PREFIX/drive_c/windows/Fonts" n=0 links=0 stale=0 out
    [[ -f $PREFIX/system.reg ]] || return 0
    wine_env "$WINE" wineserver -w >/dev/null 2>&1 # flush the hives before reading them off disk
    printf 'Windows Registry Editor Version 5.00\n\n' >"$regf"
    while IFS=$'\t' read -r root key name kind val; do
        n=$((n + 1))
        [[ ${val:0:4} == '\??\' ]] && val=${val:4}   # object-manager form: \??\unix\... or \??\volume{...}
        printf '[%s\\%s]\n' "$root" "$key" >>"$regf"
        if [[ $kind = installer ]]; then
            pre=''; [[ $val == 'n;1;'* ]] && pre='n;1;'
            printf '"%s"="%sC:\\\\Windows\\\\Installer\\\\"' "$name" "$pre" >>"$regf"
        else
            src=${val#Z:}; [[ $src == unix\\* ]] && src=/${src#unix\\}; src=${src//\\//}; base=${src##*/}
            if [[ ! -f $src ]]; then stale=$((stale + 1)); printf '"%s"=-\n\n' "$name" >>"$regf"; continue; fi
            mkdir -p "$dir"
            [[ -e $dir/$base ]] || { ln "$src" "$dir/$base" 2>/dev/null || cp "$src" "$dir/$base"; links=$((links + 1)); }
            printf '"%s"="C:\\\\windows\\\\Fonts\\\\%s"' "$name" "$base" >>"$regf"
        fi
        printf '\n\n' >>"$regf"
    done < <(host_path_entries)
    (( n )) || { rm -f "$regf"; return 0; }
    # Same path rule as identity_write: Z: is not mounted, so this has to go in from inside drive_c.
    cp "$regf" "$PREFIX/drive_c/windows/tmp/mabi-host-paths.reg" || return 1
    out=$(wine_env "$WINE" reg import 'C:\windows\tmp\mabi-host-paths.reg' 2>&1)
    rm -f "$PREFIX/drive_c/windows/tmp/mabi-host-paths.reg"
    if [[ -n $out ]]; then
        echo "host paths  : import failed -- $out" >&2
        return 1
    fi
    echo "host paths  : $n registry values moved onto C: ($links font files hard-linked into drive_c/windows/Fonts, $stale dead ones dropped). $(host_path_count) values still name the host: scrub's filter is the font tables and the Windows Installer records only, so a remainder is other keys, not a failed move -- the two counters count different sets by design"
    rm -f "$regf"
}

# What a build ships, for the picker and for `runner`. Read from files the builds carry, so answering
# starts nothing: dxvk/version holds "<sha> dxvk (v3.1.1-198-g829e377)", and the wine version line costs
# 3 ms to ask. A build that carries neither version file still lists, with blanks.
dxvk_ver() { # dxvk_ver [BUILD] -> the DXVK version that build pins into a prefix
    local f=${1:-$GPU_BUILD}
    [[ -r $f/files/lib/wine/dxvk/version ]] &&
        sed -n 's/.*dxvk (\(v[^)]*\)).*/\1/p' "$f/files/lib/wine/dxvk/version" | head -1
}
vkd3d_ver() { # vkd3d_ver [BUILD] -> the vkd3d-proton build that build ships, as git describe.
    # Deliberately *not* files/lib/vkd3d/version: that file is upstream vkd3d (GE-Proton11-16 ships
    # vkd3d-2.2-59 there), a different product from the vkd3d-proton behind d3d12.dll -- which is what
    # every session log prints at startup ("vkd3d-proton - build: ... (v3.1-102-g020fc9441-GE-Proton)",
    # commit 020fc9441, i.e. 5788 commits past the vkd3d-1.1 base tag the version file describes from).
    local f=${1:-$GPU_BUILD} d
    for d in "$f/files/lib/wine/vkd3d-proton/version"; do
        [[ -r $d ]] && { sed -n 's/.*(\([^)]*\)).*/\1/p' "$d" | head -1; return 0; }
    done
}
build_names() { # build_names - every build in the runners folder that has a wine, one name per line
    local b
    for b in "$RUNNERS"/*/; do
        b=${b%/}; [[ -x $b/files/bin/wine ]] && printf '%s\n' "${b##*/}"
    done
}
dll_overrides() { # dll_overrides - the names that must be native, plus MABI_DLLOVERRIDES
    local ovr='' vc='' soft='' dll f extra=${MABI_DLLOVERRIDES:-}
    for dll in $DXVK_DLLS; do
        [[ -f $PREFIX/drive_c/windows/system32/$dll.dll ]] && ovr+="${ovr:+,}$dll"
    done
    # A game-owned name goes native only when the prefix really holds a Windows image: a leftover symlink
    # into the runner would be loaded *as* native, which is a builtin wearing a native name.
    # When the client has not been downloaded yet (a fresh install starts the Nexon launcher first, and the
    # launcher's own Play button spawns Client.exe only after login/download), system32 still holds the
    # builtin. Without an override Wine's loader prefers the builtin, and d3dx9_43 then pulls wined3d and
    # opengl32 into the DXVK process (measured on a fresh Steam Deck install, 2026-12-19). native,builtin
    # prefers a native d3dx9_43 the moment the client's appdata copy lands and falls back to the builtin if
    # there is still none, so the launcher-spawned client gets the right stack without another `play`.
    for dll in $GAME_OWNED; do
        f=$PREFIX/drive_c/windows/system32/$dll.dll
        if [[ -f $f && ! -L $f ]] && ! grep -qF 'Wine builtin DLL' "$f"; then
            ovr+="${ovr:+,}$dll"
        else
            soft+="${soft:+,}$dll"
        fi
    done
    # Windows CRT / VC++ parity, measured 2026-12-10 on a machine this project had never touched
    # (notes/HANDOFF-v1.0.11.md §1): a fresh prefix whose table holds only the 8 entries Nexon's own redist step
    # writes gets "An Error has occured while loading imports. Wrong DLL present." from the client's
    # protector, and the client maps once these names are pinned native,builtin -- the 42-entry set the
    # prefixes that play carry. Registry pins, not files: every name here is a dll the runner already
    # copies into both arch trees (`play' does it, RUNTIME_DLLS), and the api-set names are left out on
    # purpose -- the playing prefix holds 0 api-ms-win-crt-* files, so its 7 pins are inert.
    # Env rather than user.reg so that a prefix installed by an older release heals on its next launch,
    # and `status` prints the merged set rather than anyone hoping it landed.
    for dll in $RUNTIME_DLLS atl100 atl110 vcomp140 msvcp100 msvcp110 msvcp120; do
        [[ -f $PREFIX/drive_c/windows/system32/$dll.dll || -f $PREFIX/drive_c/windows/syswow64/$dll.dll ]] &&
            vc+="${vc:+,}$dll"
    done
    # The vendor GPU probes have to be *absent*, not native: `atiadlxx` (AMD ADL) and `nvcuda` (CUDA) are
    # the two names the prefixes that play keep disabled, neither is something the client loads, and both
    # are vendor fingerprints. Isolated on its own yet: see HANDOFF §1.
    printf 'winemenubuilder.exe=d%s%s%s%s%s' "${ovr:+;$ovr=n}" "${soft:+;$soft=n,b}" "${vc:+;$vc=n,b}" \
        ';atiadlxx=;nvcuda=' "${extra:+;$extra}"
}
# One gate, two readers. wine_env applies the pins and `status` reports them; printing a fixed pin list when the
# gate is off is how a nouveau box got told it was running NVIDIA filters (GM107M, 2026-12-11).
gpu_pin_gate() { # gpu_pin_gate -> 0 when this box has an NVIDIA driver: the device node or its loader library,
    # never lspci, so a VM that has the driver installed still reads as NVIDIA
    [[ -e /dev/nvidiactl ]] || ldconfig -p 2>/dev/null | grep -q 'libGLX_nvidia'; }
gpu_pin_list() { # gpu_pin_list -> the pins the gate applies, as one line, for the status report
    printf '%s' "__NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia __VK_LAYER_NV_optimus=NVIDIA_only VK_LOADER_DRIVERS_SELECT='*nvidia*' DXVK_FILTER_DEVICE_NAME=NVIDIA"; }
wine_env() { # wine_env - the environment every Wine process in this prefix gets
    export_toggles
    # No DXVK_STATE_CACHE_PATH: it does nothing in this build. Measured with `DXVK_STATE_CACHE_PATH=$GAMEDIR/GLCache`
    # exported, the client still opened its cache from the prefix (fds 364/365 on
    # C:\users\<user>\AppData\Local\dxvk\f4f89bd7bbc040d2.dxvk.bin, `Cache: 6 shaders (22 kB)`) and GLCache stayed
    # empty, so there is nothing to redirect: the cache is per-process (one hash file for the client, one for the
    # launcher's GPU process) and it persists across sessions untouched -- that file is 22 931 B with the same size
    # as the copy left under the old steamuser profile on 2026-12-04. Only deleting the prefix loses it.
    # Mesa's implicit Vulkan layers (device_select, anti_lag) otherwise map into the game process -- measured
    # in the census detail as libVkLayer_MESA_device_select.so inside Client.exe. On this hybrid box that is
    # both an iGPU-selection hazard and a Linux tell in an address space the anti-cheat walks.
    # Comments stay above the assignment list: a `#` inside a backslash-continued line swallows the rest.
    local -a gpupins=()
    # The PRIME / device-filter pins below are only correct on a box that has an NVIDIA driver: on an AMD- or
    # Intel-only box `DXVK_FILTER_DEVICE_NAME=NVIDIA` hides the one GPU there is, so nothing renders. Detection is
    # the driver's device node or its loader library, not lspci, so a VM with the driver installed still reads as
    # NVIDIA. The AMD/Intel route is still untested by this project; the gate only guarantees no vendor filter runs.
    # Measured 2026-12-11 on the GM107M box, and this corrects what the comment here used to claim. The h-series
    # runners import nothing from the Unix environment into the *guest* block (build/wine-12.0rc1-env.patch,
    # WINE_HIDE_ENV on by default), so `wine cmd /c set` in an h3/h4 prefix never lists VK_LOADER_DRIVERS_SELECT
    # or VK_LOADER_LAYERS_DISABLE. That does not make them dead: libvulkan.so.1 is a host library and reads the
    # inherited Unix environment -- exactly what wine_env sets -- so the implicit-layer disable and the ICD
    # filter ARE live. The audit proved it: 0 VkLayer mappings inside the live client, and the census no longer
    # shows libVkLayer_MESA_device_select.so in it. What has to be guest-visible, because DXVK reads it with
    # GetEnvironmentVariable, is DXVK_FILTER_DEVICE_NAME (and the __NV/__GLX trio), and those stay in the
    # patch's allow-list for exactly that reason.
    if gpu_pin_gate; then
        gpupins=(__NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia
                 __VK_LAYER_NV_optimus=NVIDIA_only VK_LOADER_DRIVERS_SELECT='*nvidia*'
                 DXVK_FILTER_DEVICE_NAME=NVIDIA)
    fi
    env WINEPREFIX="$PREFIX" \
        WINEDEBUG="${WINEDEBUG:--all}" \
        WINEDLLOVERRIDES="$(dll_overrides)" \
        PROTON_USE_XALIA=1 XALIA_SUPPORTED_ONLY=1 \
        VK_LOADER_LAYERS_DISABLE='~implicit~' \
        "${gpupins[@]}" \
        TEMP="C:\\users\\${USER:-$(id -un)}\\AppData\\Local\\Temp" \
        TMP="C:\\users\\${USER:-$(id -un)}\\AppData\\Local\\Temp" \
        "$@"
}

# regq ARGS - a registry read that cannot wedge its caller. These reads are the only Wine calls the status
# and probe paths make, and the launcher page polls probe every few seconds. Measured 2026-12-12 on a prefix
# that recorded the old h3 build: `reg query HKLM\HARDWARE\DESCRIPTION\System\CentralProcessor\0 /v Identifier`
# burned 12 s of CPU, died in `virtual:virtual_setup_exception stack overflow 2944 bytes`, and answered nothing
# (rc 1); h4 answers the same key in 3.9 s. With a poll every few seconds that stacked one hung `wine reg query`
# per poll, the httpd children queued behind them, and the page's "Checking this machine" dialog spun forever.
# So a read gets MABI_REG_TIMEOUT seconds (default 20, generous for a cold wineserver plus a 1.9 MB user.reg)
# and a killed read looks like empty output, which every caller here already treats as "not answered".
# The command list goes through `wine_env` as an argument, not as the wrapped command: /usr/bin/timeout cannot
# exec a shell function, so `timeout ... wine_env wine ...` - the shape this line had from 2026-12-12 16:05 until
# this fix - died with rc 127 and no output, which every caller read as "the key is not there". Measured with a
# script and the system timeout: `timeout: failed to run command 'wine_env': No such file or directory`, rc=127.
# So `status` printed "font table: 0 values", "windows build -- the registry answers 64-bit none / 32-bit none",
# an empty `cpu match`, and `options show` told a prefix that holds the game's settings key that it holds none.
# Passing `timeout` to wine_env instead is the shape `net stop NGS` (line 2251) already uses.
regq() { wine_env timeout -k 5 "${MABI_REG_TIMEOUT:-20}" "$WINE" reg query "$@" 2>/dev/null; }

# ngs_snapshot <stem> - the evidence block written the moment the game client goes away, which is when a
# server-side kick lands. BlackCipher's log *contents* are encrypted, so what the host can prove is sizes
# and mtimes (they jump on the kick), the process list as of the last sample, and the launcher's breadcrumb
# store, whose `Launch command:` line carries the game's command line and whose last entries bracket the
# exit. Read entirely from the host; nothing here runs inside Wine, so the anti-cheat cannot see it.
ngs_snapshot() { # reads w_start / w_game / w_game_end / w_launcher_end / w_lastps from the watch loop
    local stem=$1 acdir sc p cs
    local -a shots cs_dirs
    acdir=$(client_dir)/appdata/BlackCipher
    # The client writes a 98 304-byte character portrait into its Temp dir every time the character-select
    # screen renders: once when it leaves the world, and again every 30 min while that screen stays up (measured
    # over 12 sessions, each one within 0-18 s of the census row where the client died). Its mtime is therefore
    # the *second* the client left the world, which no 15 s row can give; keep the newest three with the dump.
    mapfile -t cs_dirs < <(find "$PREFIX/drive_c/users" -maxdepth 5 -type d -name Temp 2>/dev/null)
    (( ${#cs_dirs[@]} )) &&
        mapfile -t shots < <(find "${cs_dirs[@]}" -maxdepth 1 -type f -size 98304c -name '*.tmp' -printf '%T@\t%p\n' 2>/dev/null |
                             sort -rn | head -3 | cut -f2-)
    local i=0
    for p in "${shots[@]}"; do cp -p "$p" "$stem-cs$((i += 1)).jpg" 2>/dev/null; done
    {
        echo "watch stopped $(date -Iseconds) after ${SECONDS}s"
        [[ -n $w_start ]] &&
            echo "launcher:      $(( ${w_launcher_end:-$(date +%s)} - w_start ))s up, from $(date -d "@$w_start" -Iseconds)"
        if [[ -n $w_game ]]; then
            echo "game client:   $(( ${w_game_end:-$(date +%s)} - w_game ))s up, from $(date -d "@$w_game" -Iseconds) (appdata\\client.exe)"
        else
            echo "the game client never came up while watching"
        fi
        echo; echo "character-select portraits (mtime = the second that screen rendered; 98 304 bytes):"
        (( ${#cs_dirs[@]} )) &&
            find "${cs_dirs[@]}" -maxdepth 1 -type f -size 98304c -name '*.tmp' \
                 -printf '%10s  %TY-%Tm-%Td %TH:%TM:%TS  %p\n' 2>/dev/null | sort -k2,2r -k3,3r | head -6
        echo; echo "anti-cheat files, newest first:"
        find "$acdir" "$PREFIX/drive_c/ProgramData/Nexon/NGS" -type f \
             -printf '%10s  %TY-%Tm-%Td %TH:%TM:%TS  %p\n' 2>/dev/null | sort -k2,2r -k3,3r | head -12
        echo; echo "processes last seen (pid ppid comm elapsed_s):"; printf '%s\n' "$w_lastps"
        sc=$(find "$PREFIX/drive_c/users" -path '*NexonLauncher/sentry/scope_v2.json' -printf '%T@ %p\n' 2>/dev/null |
             sort -n | tail -1 | cut -d' ' -f2-)
        if [[ -n $sc ]]; then
            echo; echo "launcher breadcrumbs: $sc"
            grep -ao 'Launch command:[^"]*' "$sc" | sed 's/^/  /'
        fi
        echo; echo "last 20 lines of $(basename "$LOG"):"; tail -20 "$LOG" 2>/dev/null
        echo; echo "err: lines in $(basename "$LOG"): $(grep -c '^err:' "$LOG" 2>/dev/null)"
        echo; echo "GPU fault or Nexon kick (the two look the same in the process table):"
        read -r sx sd < <(gpu_fault_count)
        echo "  kernel Xid this boot: $sx"
        journalctl -k -b --no-pager 2>/dev/null | grep -o 'pid=[0-9]*, name=[^,]*' |
            sort | uniq -c | sed 's/^/    /'
        echo "  DEVICE_LOST / CS-thread lines in $(basename "$LOG"): $sd"
        grep -o 'Failed to create built-in graphics pipeline: [-0-9]*\|VK_ERROR_DEVICE_LOST' "$LOG" 2>/dev/null |
            sort | uniq -c | sed 's/^/    /'
    } >"$stem.txt"
}

# NGS = the "Nexon Game Security Service" (HKCU/HKLM Services\NGS, ImagePath
# "C:\ProgramData\Nexon\NGS\NGService.exe -service", Type 0x110, Start=3 = demand-start, WOW64 32-bit,
# LocalSystem). It is the user-mode half of BlackCipher: the binary's own strings carry
# Service_BlackCipher::OnServiceRoutine and the build path D:\Work_NGS\NGS_04\... On Windows the launcher
# starts it before the game; under Wine it never does -- measured over every session on this box,
# NGService.log keeps its install-time mtime while BlackCipher inside client.exe logs the whole session.
# Its kernel driver is not on disk at all (no NGS .sys anywhere; Wine cannot load a kernel driver), so the
# shield always has a driver to miss. What the *service* being up changes server-side is untested, which is
# what 'ngs start' exists to find out. Wine's SCM accepts the start ("started successfully") but the host
# then exits within about a second, so read the process table for the truth, never the SCM's answer.
ngs_installed() { # -> 0 when this prefix has the service binary and its registry key
    [[ -f $PREFIX/drive_c/ProgramData/Nexon/NGS/NGService.exe ]] &&
        grep -qa 'Services\\\\NGS\]' "$PREFIX/system.reg"
}
ngs_running() { pgrep -x 'NGService.exe' >/dev/null 2>&1; }   # comm is 15 chars max: "NGService.exe" fits

# redist_state -> what the launcher's own runtime-redist step is doing: none | running <s> | stuck <m>.
# After the client download the launcher runs `nexon_agent.exe install` -> `cmd.exe /c
# ...\redist\directx\dxwesetup.exe`, a web installer that has to reach Microsoft from inside the prefix. On a
# box where that path is blocked it sits in ntsync_schedule with three sockets open -- 48 minutes measured on
# the second box -- and PLAY then stops at the Nexon Security / WinLicense window with "An Error has occured
# while loading imports. Wrong DLL present.", because the runtime the guarded image imports never arrived.
redist_state() {
    local pids ages top
    pids=$(game_pids 'nexon_agent\.exe|dxwsetup\.exe|dsetup32\.exe')
    [[ -n $pids ]] || { printf 'none'; return; }
    ages=$(ps -o etimes= -p "$(echo "$pids" | paste -sd,)" 2>/dev/null | tr -d ' ')
    top=$(echo "$ages" | sort -rn | head -1)
    (( ${top:-0} >= 300 )) && printf 'stuck %dm' $((top / 60)) || printf 'running %ss' "${top:-0}"
}

# The launcher's own dependency gate. After the client download, PLAY runs the launcher's install scripts for
# DirectX End-User Runtime and VC++ 2010: `nexon_agent.exe install` -> `cmd.exe /c "...\redist\directx\dxwesetup.exe /Q"`
# and `...\redist\vc2010\vcredist_{x86,x64}.exe /q /norestart`. Neither can finish under Wine --
# drive_c/windows/logs/DXError.log records `dxwsetup.cpp:76 CDXWSetup::CDXWSetup - Failed API:
# RegisterInstallEngineCallback() (0x80004001)`, an entry point no shipped build exports -- so the modal waits
# forever and the inner process stays up (48 minutes measured on the second box, 2026-12-09).
#
# Whether those scripts run at all is decided by bin/modules/contenttools/installscript.pyc::RegistryScript,
# which carries regkey / key_name / value_name / __has_key: a prerequisite that names a registry key and asks
# for no value_name is skipped when that key already exists. Sealing the keys the scripts name is what made
# PLAY skip both modals on the ARM64 session (mabi-on-arm notes/android-apk-plan.md §8, 2026-12-22): after the
# seal, PLAY went straight to launch and no dxwsetup/vcredist process started. The files behind the promise are
# answered separately and honestly -- the DirectX names from Microsoft's own package (core/fetch_directx.sh),
# the VC++ 2010 names from $RUNNER's copies, which `play` re-pins on every launch. This project still does not
# put Microsoft's VC++ images into a prefix; that is the no-VC++-verbs rule in core/install_mabi_debian.sh.
PREREQ_DIRECTX='HKCU\Software\Nexon Launcher\Prerequisites\directx'
# The two MSI product ids are the swapped-pair form of the VC++ 2010 x86 and x64 product codes
# {1D8E6291-B0D5-35EC-4841-6616F567A0F7} and {F0C3E5D1-1ADE-321E-8167-68EF0DE699A5} -- what an install of those
# redistributables leaves under HKLM\Software\Classes\Installer\Products on Windows, braces dropped. The launcher
# is 32-bit and reads the Wow6432Node view, so both views are written: on device, adding only the 64-bit view
# left the VC++ offer coming back.
PREREQ_MSI=('1926E8D15D0BCE53481466615F760A7F|Microsoft Visual C++ 2010  x86 Redistributable'
            '1D5E3C0FEDA1E123187686FED06E995A|Microsoft Visual C++ 2010   x64 Redistributable')
PREREQ_HIVES=('HKLM\Software\Classes\Installer\Products' 'HKLM\Software\Wow6432Node\Classes\Installer\Products')
PREREQF=.mabi-prereq

prereq_keys() { # prereq_keys -> every registry key the seal owns, one per line
    printf '%s\n' "$PREREQ_DIRECTX"
    local h p
    for h in "${PREREQ_HIVES[@]}"; do for p in "${PREREQ_MSI[@]}"; do printf '%s\\%s\n' "$h" "${p%%|*}"; done; done
}
prereq_present() { # prereq_present -> how many of those keys this prefix answers. By exit code and not by
    # output: Wine's reg writes its own "unable to find the specified registry key" line on stdout, which is
    # non-empty, so a missing key would otherwise count as present.
    local k n=0
    while read -r k; do regq "$k" >/dev/null 2>&1 && n=$((n+1)); done < <(prereq_keys)
    printf '%s' "$n"
}
prereq_mark() { # prereq_mark - record the keys this seal owns, so status and play never pay for a registry pass
    { printf '# written by start_mabi.sh prereq on %s -- the launcher skips an install script whose\n' "$(date -Is)"
      printf '# registry key exists (installscript.pyc RegistryScript.__has_key); delete with: prereq --revert\n'
      while read -r k; do printf 'key=%s\n' "$k"; done < <(prereq_keys); } >"$PREFIX/$PREREQF"
}
prereq_sealed() { # prereq_sealed -> 0 when this prefix was sealed. The marker is the answer on purpose: five
    # reg queries per play/status run is seconds of dead time. `prereq` (show) is the command that reads the
    # hives, and `prereq --force` re-seals a prefix that lost its keys by hand or came from a copy.
    [[ -f $PREFIX/$PREREQF ]] || return 1
    (( $(grep -c '^key=' "$PREFIX/$PREREQF") == $(prereq_keys | wc -l) ))
}
prereq_seal() { # prereq_seal - write the keys, name the two products, record what was written. The exit code is
    # the verdict here too: reg add prints "The operation completed successfully." when it worked.
    local k h p out rc wrote=0 failed=0
    while read -r k; do
        out=$(wine_env "$WINE" reg add "$k" /f 2>&1); rc=$?
        if (( rc != 0 )); then
            printf 'prereq      : reg add %s failed (rc %s) -- %s\n' "$k" "$rc" "$(head -1 <<<"$out" | cut -c1-90)" >&2
            failed=$((failed+1)); continue
        fi
        wrote=$((wrote+1))
    done < <(prereq_keys)
    for h in "${PREREQ_HIVES[@]}"; do for p in "${PREREQ_MSI[@]}"; do
        wine_env "$WINE" reg add "$h\\${p%%|*}" /v ProductName /t REG_MULTI_SZ /d "${p#*|}" /f >/dev/null 2>&1
    done; done
    (( failed == 0 )) && prereq_mark
    printf '%s %s/%s' "$([[ $failed = 0 ]] && echo sealed || echo "FAILED $failed")" "$wrote" "$(prereq_keys | wc -l)"
}
prereq_revert() { # prereq_revert - delete exactly what the marker says was written
    local k n=0
    [[ -f $PREFIX/$PREREQF ]] || { echo 'prereq      : nothing to revert -- no marker in this prefix'; return 1; }
    while read -r k; do
        wine_env "$WINE" reg delete "${k#key=}" /f >/dev/null 2>&1 && n=$((n+1))
    done < <(grep '^key=' "$PREFIX/$PREREQF")
    rm -f "$PREFIX/$PREREQF"
    echo "prereq      : deleted $n key(s); the launcher will offer DirectX / VC++ again on the next PLAY"
}
prereq_ensure() { # prereq_ensure - the form play, the installer and status use. A prefix that already holds the
    # keys (sealed by hand, or by an earlier session) costs one registry pass and gets the marker; after that the
    # marker answers for free.
    local want have
    prereq_sealed && return 0
    want=$(prereq_keys | wc -l); have=$(prereq_present)
    if (( have == want )); then
        prereq_mark; echo "prereq      : already sealed ($have/$want keys, both registry views) -- marker written"
    else
        echo "prereq      : $(prereq_seal) -- PLAY will not open the DirectX / VC++ dependency window"
    fi
}
prereq_show() { # prereq_show - the whole gate in one place, for `prereq` and `status`
    local n want rd; n=$(prereq_present); want=$(prereq_keys | wc -l)
    echo "prereq      : $n/$want launcher dependency keys present$([[ -f $PREFIX/$PREREQF ]] && echo " (marker $PREREQF)")"
    [[ $n = "$want" ]] || echo "              : the missing ones are why PLAY opens 'Installing DirectX End User Runtime...' -- $(self_cmd) prereq seals them"
    while read -r k; do echo "              : $k"; done < <(prereq_keys)
    WINEPREFIX=$PREFIX "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/fetch_directx.sh" "$RUNNER" --check 2>&1 | sed 's/^/              : /'
    rd=$(redist_state); [[ $rd = none ]] || echo "              : redist step is $rd right now -- $(self_cmd) stop, then $(self_cmd) prereq"
}

# tree_drift -> links=N regular=M over system32 and syswow64. A healthy prefix keeps almost every system dll
# as a link into the build that made it; a tree of regular files means dlls were copied in by something that
# followed those links -- winetricks verbs, a prefix copied without -a, or wineboot -u from a different Wine.
# That is the state where the launcher and the client load dll sets from two Wine builds at once: measured on
# a prefix that could never paint the login page it read 1926 regular / 0 links, against 1512 links on the
# prefix that worked.
tree_drift() {
    local l r
    l=$(find "$PREFIX/drive_c/windows/system32" "$PREFIX/drive_c/windows/syswow64" -maxdepth 1 -type l 2>/dev/null | wc -l)
    r=$(find "$PREFIX/drive_c/windows/system32" "$PREFIX/drive_c/windows/syswow64" -maxdepth 1 -type f 2>/dev/null | wc -l)
    printf 'links=%s regular=%s' "$l" "$r"
}

# runner_seal -> fingerprint of the shared build's dll tree. Prefixes link into $RUNNER/files/lib/wine, so a
# copy that follows one of those links edits the build for every prefix on the box at once. Anything that
# installs dlls takes the seal before and after and says what moved.
runner_seal() {
    [[ -d $RUNNER/files/lib/wine ]] || { printf 'none'; return; }
    find "$RUNNER/files/lib/wine" -type f -printf '%s %T@ %p\n' 2>/dev/null | md5sum | cut -d' ' -f1
}
ngs_driver() { # -> how many NGS/BlackCipher kernel drivers the prefix holds (0 everywhere under Wine)
    find "$PREFIX/drive_c/windows/system32/drivers" -iname '*.sys' 2>/dev/null | grep -ciE 'ngs|black|shield'
}
# How the service can and cannot be started here, measured on this prefix: `wine net start NGS` answers
# "started successfully" but the host is gone within a second; `NGService.exe -service` standalone returns
# ERROR_ACCESS_DENIED (rc=5, Wine's StartServiceCtrlDispatcher hand-off); *without* -service it lives 3-10 s,
# writes NGService.log a few hundred bytes at a time, opens no driver and no socket, and exits 0. It needs
# no kernel driver of its own (nothing like \\.\NGS appears under +file tracing), so the missing piece is the
# service host being *present*, not an unreadable driver -- which is what 'ngs keep' exists to sustain.
ngs_scm_start() { wine_env "$WINE" net start NGS 2>&1; }
ngs_run_bg() { # standalone: the only mode in which the host survives more than a second under Wine
    wine_env setsid "$WINE" 'C:\ProgramData\Nexon\NGS\NGService.exe' >>"$GAMEDIR/logs/ngs-run.log" 2>&1 &
}
# The service's real image path, as the launcher installs it, and the stand-in used by 'ngs stub'.
NGS_IMAGE='C:\ProgramData\Nexon\NGS\NGService.exe -service'
NGS_STUB_IMAGE='C:\ProgramData\Nexon\NGS\stub\NGService.exe -service'
NGS_STUB_DIR="$PREFIX/drive_c/ProgramData/Nexon/NGS/stub"
ngs_image() { # the ImagePath this prefix's Services\NGS key holds, backslashes unescaped
    sed -n '/Services\\\\NGS\]/,/^\[/p' "$PREFIX/system.reg" 2>/dev/null |
        sed -n 's/^"ImagePath"=.*"\(.*\)"$/\1/p' | head -1 | sed 's/\\\\/\\/g'
}
ngs_image_set() { # ngs_image_set <image path> -- rewrite Services\NGS ImagePath (do it with no session
    # running: services.exe reads the service table once, so a live session keeps the old image)
    wine_env "$WINE" reg add 'HKLM\System\CurrentControlSet\Services\NGS' /v ImagePath /t REG_SZ /d "$1" /f
    sleep 2
}
# msclassic's discriminator, generalized: a broken chain shows as "no helper process and its log frozen",
# not as "the broker exited" (the broker is supposed to exit after handing off). Snapshot every shield
# process the prefix gains for <seconds>, then report what each module log did meanwhile.
ngs_watch() { # ngs_watch <seconds> <label>
    local secs=$1 label=$2 bcd end seen='' pid f now was
    bcd="$(client_dir)/appdata/BlackCipher"
    local pre=$(for f in "$bcd"/*.log; do printf '%s\t%s\n' "$f" "$(stat -c%s "$f" 2>/dev/null)"; done)
    end=$((SECONDS + secs))
    while (( SECONDS < end )); do
        for pid in $(game_pids 'NGService\.exe|\.aes'); do
            [[ $seen == *" $pid "* ]] && continue
            seen="$seen $pid "
            printf '  [%s] +pid %-8s %-16s ppid %-8s %s\n' "$label" "$pid" "$(cat "/proc/$pid/comm" 2>/dev/null)" \
                "$(awk '/^PPid/{print $2}' "/proc/$pid/status" 2>/dev/null)" \
                "$(tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null | cut -c1-84)"
        done
        sleep 0.2
    done
    [[ -n $seen ]] || echo "  [$label] no shield process at all: not even the broker"
    printf '  [%s] module log bytes:' "$label"
    for f in "$bcd"/*.log; do
        now=$(stat -c%s "$f" 2>/dev/null)
        was=$(printf '%s\n' "$pre" | awk -F'\t' -v k="$f" '$1==k{print $2}')
        [[ ${now:-0} != "${was:-0}" ]] && printf ' %s %s->%s' "$(basename "$f")" "${was:-0}" "${now:-0}"
    done
    printf '\n'
}
ngs_restart() { # stop then start through the SCM; the answer is not evidence, so callers re-check /proc
    wine_env "$WINE" net stop NGS >/dev/null 2>&1
    sleep 1
    wine_env "$WINE" net start NGS >/dev/null 2>&1
    sleep 2
}
# Host-side census of the running client (E3 of notes/ngs_status_report.md). Reading /proc is invisible to the
# game, unlike ptrace or a debugger, which the security layer does look for. Worth knowing: which images the
# client really mapped (the native DXVK/xaudio copies are part of that set), whether any named-pipe handle
# exists at all (Wine's \\.\pipe\* are unix sockets, so they appear as socket:[...]), where its TCP sessions
# go, and what every thread is parked in -- a monitored thread waiting on something that never finishes shows
# up as a thread sitting in the same wchan in every sample, which is the thing to look for around a death.
bc_census() { # bc_census <pid> -- one block on stdout
    local pid=$1 t
    [[ -d /proc/$pid ]] || return 0
    echo "=== $(date -Iseconds) client pid $pid up $(ps -o etimes= -p "$pid" 2>/dev/null | tr -d ' ')s ==="
    echo "-- mapped images outside windows\\system32:"
    grep -oE '/[^ ]*\.(dll|exe|aes|so)' "/proc/$pid/maps" 2>/dev/null | sort -u |
        grep -viE '/windows/(system32|syswow64)/' | sed 's/^/   /'
    echo "-- handles:"
    for t in "/proc/$pid"/fd/*; do readlink "$t" 2>/dev/null; done | sort | uniq -c | sort -rn | sed 's/^/   /'
    echo "-- tcp sessions:"
    ss -tanp 2>/dev/null | grep "pid=$pid," | sed 's/^/   /'
    echo "-- child processes (BlackCipher's helpers are created by the client itself):"
    for t in $(pgrep -P "$pid" 2>/dev/null); do
        printf '   %s %-16s %s\n' "$t" "$(cat "/proc/$t/comm" 2>/dev/null)" \
            "$(tr '\0' ' ' <"/proc/$t/cmdline" 2>/dev/null | cut -c1-96)"
    done
    echo "-- threads (tid comm wchan):"
    for t in "/proc/$pid"/task/*; do
        printf '   %s %s %s\n' "${t##*/}" "$(cat "$t/comm" 2>/dev/null)" "$(cat "$t/wchan" 2>/dev/null)"
    done
    echo
}

# --- three read-only reports: what is wrong now, what happened then, how to send it --------------
# `diagnose` answers the question a player arrives with: the window maps and paints nothing, or nothing
# maps at all. Every cause this project has measured is one line here -- the runner's patch level, dxgi left
# on Wine's builtin, a named font face this box cannot answer, host paths in the font table, a dll tree that
# stopped being links, a wedged client holding GPU memory, a driver fault -- each read off files with no Wine
# launched, and every broken one followed by the command that clears it. `fix` is the only line that decides
# the exit status, so the panel and a bug report can tell "noted" from "broken".
# `kick` answers the question that arrives after a session ends, and `bundle` puts both reports plus the
# artifacts they read into one tarball that carries no hives and no client files.
DIAG_FIXES=0
diag_ok()   { printf '  ok    : %s\n' "$*"; }
diag_fix()  { printf '  fix   : %s\n' "$*"; DIAG_FIXES=$((DIAG_FIXES + 1)); }
diag_note() { printf '  note  : %s\n' "$*"; }
diag_blockers() { # diag_blockers LINES - each hardening_blockers line as a fix, its `| fix:` tail made runnable
    local l
    while IFS= read -r l; do
        [[ -n $l ]] || continue
        diag_fix "${l%%' | fix: '*} -- run: ${l##*' | fix: '}"
    done <<<"$1"
}
diagnose_report() { # diagnose_report - the blank-window report; exit 1 when any fix line was printed
    local lvl hb rest f miss hp rd td links reg pids oth wed xid devlost swap edid hl lines l
    DIAG_FIXES=0
    printf 'blank-window report for %s\n' "$PREFIX"
    printf '  wine build %s   gpu dlls from %s   (read %s)\n' "$RUNNER" "$GPU_BUILD" "$(date '+%F %T')"
    lvl=$(runner_level)
    hb=$(hardening_blockers)
    # Two of the helper's lines are said below in more detail than it can say them -- the runner level with
    # the patch each level adds, the fonts by face name with the folders that were searched -- so its two
    # generic versions are dropped here rather than printed twice.
    rest=$(grep -vF -e 'a font family the login page asks for' -e "dxgi resolves to Wine's builtin" <<<"$hb")
    case $lvl in
        3) diag_ok "runner ${RUNNER##*/} is patch level 3: the identity keys, the SMBIOS firmware table and the hidden Unix environment are all in its binaries" ;;
        *) diag_blockers "$(head -1 <<<"$hb")"
           diag_note 'patch levels: 0 unpatched, 1 identity keys, 2 + SMBIOS firmware table, 3 + hidden Unix environment' ;;
    esac
    diag_blockers "$rest"
    if dxgi_is_builtin; then
        diag_fix "this prefix's dxgi resolves to Wine's own builtin (wined3d): the frame maps and nothing is ever painted -- run: $(self_cmd) gpupin default"
    else
        diag_ok "dxgi is DXVK, not the builtin (system32/dxgi.dll $(stat -c%s "$PREFIX/drive_c/windows/system32/dxgi.dll" 2>/dev/null) bytes 64-bit, syswow64 $(stat -c%s "$PREFIX/drive_c/windows/syswow64/dxgi.dll" 2>/dev/null) bytes 32-bit)"
    fi
    if dxvk_stale; then
        diag_fix "a pinned d3d/dxgi name in system32 or syswow64 is missing or is not ${GPU_BUILD##*/}'s copy -- that build pins dxvk $(dxvk_ver) -- run: $(self_cmd) play, which re-pins both arch trees before launching, or $(self_cmd) gpupin NAME to change which build supplies them"
    else
        diag_ok "the d3d/dxgi pair md5-matches the pinned build ${GPU_BUILD##*/}: dxvk $(dxvk_ver), vkd3d-proton $(vkd3d_ver)"
    fi
    if fonts_stale; then
        miss=''
        for f in $MS_FACES; do [[ -e $PREFIX/drive_c/windows/Fonts/$f ]] || miss+=" $f"; done
        diag_fix "the prefix cannot answer:${miss} -- the login page names those families and draws no glyph without them (measured 2026-12-09: the same prefix reads 0.00 % bright pixels without them and paints at 17.85 % with them, same runner both times)"
        diag_note "searched ${#FONT_DIRS[@]} folders for a copy this box owns: ${FONT_DIRS[*]}"
        diag_note "fetch them from Microsoft once, on this machine: core/install_mabi_debian.sh --fonts, or WINEPREFIX=$PREFIX '${0%/*}/fetch_corefonts.sh' $RUNNER"
    else
        diag_ok "fonts: every family the login page names is answered in the prefix ($MS_FACES)"
    fi
    hp=$(host_path_count)
    if (( hp )); then
        diag_fix "$hp registry values name this host's filesystem -- every prefix that paints holds 0 (measured 2026-12-10: mabi-v109 was blank at 0.00 % bright with hostpath=683) -- run: $(self_cmd) scrub"
    else
        diag_ok "registry: no value names this host's filesystem, which is what every prefix that paints holds (measured 2026-12-10)"
    fi
    if game_dll_stale; then
        diag_fix "$(client_dir)/appdata's own copy of the game-owned name (d3dx9_43) is not what system32 holds -- missing, a symlink, a builtin or a different file -- run: $(self_cmd) play, which places the client's copy before launching"
    else
        diag_ok "the game-owned dll ($(echo $GAME_OWNED | tr ' ' ', ')) in system32 is the client's own copy, pinned native"
    fi
    rd=$(redist_state)
    if [[ $rd = none ]]; then
        diag_ok "the launcher's runtime-redist step is not running"
    else
        diag_fix "the launcher's redist step is $rd -- it cannot finish under Wine (no inseng RegisterInstallEngineCallback), and a prefix left without those runtimes stops at the client's \"Wrong DLL present\" window -- cancel that window, then run: $(self_cmd) stop, $(self_cmd) prereq, $(self_cmd) directx"
    fi
    if prereq_sealed; then
        diag_ok "the launcher's dependency keys are sealed in both registry views, so PLAY skips its DirectX / VC++ install scripts (installscript.pyc RegistryScript skips a prerequisite whose key already exists)"
    elif [[ -d $(client_dir) ]]; then
        diag_fix "the client is installed but the launcher's dependency keys are not -- PLAY then opens 'Installing DirectX End User Runtime...' and the VC++ 2010 script, and neither can finish under Wine -- run: $(self_cmd) prereq"
    fi
    td=$(tree_drift); links=${td#links=}; links=${links%% *}; reg=${td##*regular=}
    if (( links == 0 || reg > links )); then
        diag_fix "dll trees are $td in system32/syswow64: mostly regular files, so something copied dlls while following the links into ${RUNNER##*/} and the launcher and client now load dll sets from two Wine builds at once (the prefix that could never paint the login page measured 1926 regular / 0 links; this box's working one reads $links links / $reg regular, and $reg is what the pinned native copies legitimately account for) -- run: $(self_cmd) runner NAME then $(self_cmd) play, or lay down a fresh prefix with core/install_mabi_debian.sh"
    else
        diag_ok "dll trees are $td in system32/syswow64: the links into ${RUNNER##*/} are intact, and the regular files are the pinned native copies play owns"
    fi
    pids=$(game_pids)
    oth=$(other_sessions)
    [[ -n $oth ]] &&
        diag_note "another prefix on this box has a session up ($oth) -- two sessions do coexist, but a second launcher dying within seconds while another is up has been measured"
    if [[ -n $pids ]]; then
        diag_note "this prefix owns processes now: $(wedged_summary)  (pid state RSS)"
        wed=$(wedged_summary | awk '{for(i=1;i<=NF;i+=3) if (substr($(i+1),1,1)=="S") printf "pid %s (%s, %s); ", $i, $(i+1), $(i+2)}')
        [[ -n $wed ]] &&
            diag_note "$wed sleeping with nothing pending -- if its window shows no picture it is wedged, and a wedged client never exits by itself and keeps its GPU memory (box 3, 2026-12-11: 2.74 GB RSS and about 450 MiB of a 2 GiB card held for half an hour) -- run: $(self_cmd) stop"
    else
        diag_ok "nothing of this prefix is running -- no wedged process holding GPU memory or a compositor fence"
    fi
    # Fill the journal memo in this shell before the two counters below: each of them runs in its own
    # subshell through process substitution, where a read started there cannot be handed to the other, and
    # two whole-boot reads would cost this report 5 s instead of 2.3.
    kernel_journal >/dev/null
    read -r xid devlost < <(gpu_fault_count)
    read -r swap edid < <(gpu_swap_pressure)
    if [[ $xid != 0 || $devlost != 0 ]]; then
        diag_note "GPU fault counters: kernel GPU fault lines (Xid/amdgpu) $xid this boot, VK_ERROR_DEVICE_LOST / CS-thread $devlost in $(basename "$LOG") -- journalctl -k -b 0 | grep -Ei 'Xid|amdgpu' names the pid and the comm, and '$(self_cmd) kick' separates a driver fault from a Nexon kick"
    else
        diag_ok "no GPU fault this boot: 0 kernel GPU fault lines (Xid/amdgpu) and 0 VK_ERROR_DEVICE_LOST / CS-thread lines in $(basename "$LOG")"
    fi
    [[ $swap != 0 || $edid != 0 ]] &&
        diag_note "swapchain churn: $swap VK_SUBOPTIMAL / ResetSwapChain lines in $(basename "$LOG"), $edid EDID complaints in the kernel log this boot -- the 2026-12-11 fault landed inside a swapchain recreate while the kernel was renegotiating a display mode every 16 s"
    if [[ -f $GAMEDIR/logs/gpu-fault ]]; then
        diag_note "logs/gpu-fault is present, written $(date -r "$GAMEDIR/logs/gpu-fault" '+%F %T') -- the last session tripped gpuguard's VK_ERROR_DEVICE_LOST watch; if this one faults at the same place, '$(self_cmd) options lowgpu' clamps pixel count and effects and prints the way back"
    else
        diag_ok "no logs/gpu-fault marker -- no session here has tripped gpuguard's VK_ERROR_DEVICE_LOST watch"
    fi
    hl=$(tail -1 "$GAMEDIR/logs/hardening.log" 2>/dev/null)
    if [[ -z $hl ]]; then
        diag_note "no logs/hardening.log yet -- every 'play' from this version writes one line: patch level, started=hardened|anyway|refused, and the open items"
    elif [[ $hl == *started=hardened* ]]; then
        diag_ok "last start: $hl"
    else
        diag_note "last start: $hl -- that session did not start on a clean environment"
    fi
    lines=$(grep -hE 'DXVK: v|Creating device:|VK_ERROR_DEVICE_LOST|Exception on CS thread|libEGL warning' "$LOG" 2>/dev/null | tail -5)
    if [[ -n $lines ]]; then
        diag_note "last 5 interesting lines of $(basename "$LOG") (written $(date -r "$LOG" '+%F %T')); a Creating device: / Found device: line is DXVK reaching a real Vulkan ICD, and the libEGL warnings are the launcher's own EGL probe -- this box prints them and still paints (measured 2026-12-13, dxgi md5-matched to DXVK), so they are not on their own the blank page:"
        while IFS= read -r l; do printf '            %s\n' "${l:0:150}"; done <<<"$lines"
    else
        diag_note "$(basename "$LOG") holds no DXVK version line, no Creating device:, no device-lost and no libEGL warning -- nothing in this prefix has drawn a frame into the log this command is reading; 'play' rotates it, so logs/session.log.1 may hold the attempt that faulted"
    fi
    if [[ -z ${DISPLAY:-} ]] || ! command -v xwininfo >/dev/null 2>&1 || ! command -v xprop >/dev/null 2>&1; then
        diag_note "the window check is not available here (DISPLAY unset, or xwininfo/xprop missing -- apt install x11-utils). It has to be asked of the X server because the launcher's UI renders through OpenGL and DXVK logs no frame for it, so nothing in a log can answer it"
    elif [[ -z $pids ]]; then
        diag_note "no window check: this prefix owns no process right now, so there is no window to look for"
    elif launcher_window; then
        diag_ok "this prefix owns a mapped window on \$DISPLAY=$DISPLAY -- the frame arrives; if the frame is empty, the lines above are where to look"
    else
        diag_note "the processes are up and none of them owns a mapped window on \$DISPLAY=$DISPLAY -- the frame never arrived. The title is not a matcher: the blank prefix maps the same 1432x776 with no name at all"
    fi
    return $(( DIAG_FIXES > 0 ))
}

# kick [SECONDS] - reconstruct one session out of the artifacts it left, because a Nexon kick, a GPU
# device-lost and a clean exit leave exactly the same process table: nothing. What separates them is
# recorded elsewhere -- the census row where the `game` column falls (the security layer's own timeout takes
# only the client, which exits by itself and leaves the launcher up: measured 2026-12-07 and
# 2026-12-11), VK_ERROR_DEVICE_LOST in the session log, the kernel's Xid lines carrying `pid=… name=…`,
# logs/gpu-fault written by gpuguard at the moment DXVK faulted, and logs/hardening.log recording what the
# session started on. The session log carries no per-line timestamps, so a file's mtime is its timestamp.
# When those sources do not cover the death the answer is `cannot tell` and the missing artifact is named:
# guessing a cause from "the process is gone" is the exact mistake this command exists to stop.
kick_report() {
    local win=${1:-21600} t0 t1 tl='' f e l csv cf drop rows first last x0 x1 d0 d1 pids wed xn=0 xnames='' xl aft
    local gpu_ev='' kick_ev='' verdict='' ev='' miss='' le dl_lines afl aui csage dtcp
    [[ $win =~ ^[0-9]+$ ]] || die "kick takes SECONDS, not '$1'"
    t1=$(date +%s); t0=$((t1 - win))
    add_tl() { tl+="$1 $2 $3"$'\n'; }
    printf 'kick report for %s\n' "$PREFIX"
    printf '  window %s .. %s  (the last %s s; a bigger SECONDS covers more, e.g. %s kick 43200 for a whole evening)\n' \
        "$(date -d "@$t0" '+%F %T')" "$(date -d "@$t1" '+%F %T')" "$win" "$(self_cmd)"
    # What the session started on. `play` writes one line per start, which is the only place a finished
    # session's patch level is recorded at all: measured 2026-12-13, an unpatched dll set sat in this box's
    # runner copy through a whole day of sessions and nothing had written that down.
    if [[ -f $GAMEDIR/logs/hardening.log ]]; then
        while IFS= read -r l; do
            [[ -n $l ]] || continue
            e=$(date -d "${l%% *}" +%s 2>/dev/null) || continue
            (( e >= t0 )) && add_tl "$e" hardening "${l#* }"
        done <"$GAMEDIR/logs/hardening.log"
    fi
    for f in "$LOG" "$LOG.1" "$LOG.2" "$LOG.3"; do
        [[ -f $f ]] || continue
        e=$(stat -c%Y "$f" 2>/dev/null) || continue
        (( e >= t0 )) && add_tl "$e" session "$(basename "$f"): $(wc -l <"$f") lines, $(wc -c <"$f") bytes of wine/DXVK stderr, last written at this time"
    done
    if [[ -f $GAMEDIR/logs/gpu-fault ]]; then
        e=$(stat -c%Y "$GAMEDIR/logs/gpu-fault" 2>/dev/null)
        add_tl "${e:-$t1}" gpu-fault "gpuguard wrote the marker$(sed -n '1p;s/^/ -- /p' "$GAMEDIR/logs/gpu-fault"): VK_ERROR_DEVICE_LOST appeared in $(basename "$LOG") and the client was stopped before it could wedge the desktop"
    fi
    for f in "$GAMEDIR"/logs/ngs-watch-*-[0-9].txt; do
        [[ -f $f ]] || continue
        e=$(stat -c%Y "$f" 2>/dev/null) || continue
        (( e >= t0 )) && add_tl "$e" snapshot "$(basename "$f"): the census snapshot taken at that death -- processes, peers, threads, anti-cheat files, the last log lines"
    done
    # The census. Its header is the contract, and the header has changed: the 2026-12-04/05 files hold 15
    # columns and name the anti-cheat byte count `anticheat_bytes`, the 2026-12-11/12-12 ones hold 27 and
    # name it `bc_bytes`, adding xid, dev_lost, cs_age, g_peers and the swap counters. Every lookup goes
    # through the header, so an old census still answers, and the columns a given census holds are printed
    # because which census covers which session is itself part of the evidence.
    csv=$(ls -1t "$GAMEDIR"/logs/ngs-watch-*.csv 2>/dev/null | head -1)
    cfget() { local k; for k in "${cf[@]}"; do [[ $k == "$1="* ]] && { printf '%s' "${k#*=}"; return 0; }; done; }
    if [[ -n $csv ]]; then
        mapfile -t cf < <(awk -F, '
            NR==1 { for (i=1; i<=NF; i++) c[$i]=i; ncol=NF; next }
            {
              row++; ep=$1
              if (first == "") first = ep
              last = ep
              if (c["xid"])      { if (xid_first == "") xid_first = $(c["xid"]);     xid_last = $(c["xid"]) }
              if (c["dev_lost"]) { if (dev_first == "") dev_first = $(c["dev_lost"]); dev_last = $(c["dev_lost"]) }
              g = (c["game"] ? $(c["game"]) : -1)
              if (drop == "" && pgame >= 1 && g == 0) {
                drop      = ep
                dgametime = (c["game_s"]      ? $(c["game_s"])      : -1)
                dlauncher = (c["launcher"]    ? $(c["launcher"])    : -1)
                dui       = (c["launcher_ui"] ? $(c["launcher_ui"]) : -1)
                daes      = (c["aes_procs"]   ? $(c["aes_procs"])   : -1)
                dbc       = (c["bc_mods"]     ? $(c["bc_mods"])     : -1)
                dngs      = (c["ngs_service"] ? $(c["ngs_service"]) : -1)
                dcs       = (c["cs_age"]      ? $(c["cs_age"])      : -1)
                dtcp      = (c["g_tcp"]       ? $(c["g_tcp"])       : -1)
                dpeers    = (c["g_peers"]     ? $(c["g_peers"])     : "")
              }
              if (drop != "") {
                after++
                if (c["launcher"]    && $(c["launcher"])    > after_launcher) after_launcher = $(c["launcher"])
                if (c["launcher_ui"] && $(c["launcher_ui"]) > after_ui)       after_ui       = $(c["launcher_ui"])
              }
              pgame = g
            }
            END {
              printf "ncol=%s\nrows=%s\nfirst=%s\nlast=%s\ndrop=%s\ndgametime=%s\ndlauncher=%s\ndui=%s\ndaes=%s\ndbc=%s\ndngs=%s\ndcs=%s\ndtcp=%s\ndpeers=%s\nafter=%s\nafter_launcher=%s\nafter_ui=%s\nxid_first=%s\nxid_last=%s\ndev_first=%s\ndev_last=%s\n",
                ncol, row, first, last, drop, dgametime, dlauncher, dui, daes, dbc, dngs, dcs, dtcp, dpeers,
                after, after_launcher, after_ui, xid_first, xid_last, dev_first, dev_last
            }' "$csv")
        rows=$(cfget rows); first=$(cfget first); last=$(cfget last); drop=$(cfget drop)
        if [[ -n $first ]]; then
            add_tl "$first" census "$(basename "$csv"): $rows rows, columns it holds: $(head -1 "$csv" | tr ',' ' ')"
            add_tl "$last" census "$(basename "$csv") ends here, $((t1 - last)) s before now"
            (( last < t0 )) &&
                add_tl "$last" census "this census ended before the window opened, so it speaks for the session it covers and not for the newest one"
        else
            # A census that got no further than its header line is evidence too: the watch loop writes a row
            # only while the prefix owns a process whose environment carries this WINEPREFIX (measured
            # 2026-12-08: six hours of watching, 0 rows, because the session was running in another game dir).
            add_tl "$(stat -c%Y "$csv" 2>/dev/null || echo "$t1")" census "$(basename "$csv") holds only its header line -- $(head -1 "$csv" | tr ',' ' ') -- and no row, so the watch loop never saw one of this prefix's processes"
        fi
        aft=$(cfget after); aft=${aft:-0}
        if [[ -n $drop ]]; then
            add_tl "$drop" census "the game column fell to 0 with the client up for $(cfget dgametime) s: launcher $(cfget dlauncher) process(es), launcher_ui $(cfget dui), in-process shield modules $(cfget dbc), .aes helpers $(cfget daes), ngs_service $(cfget dngs), g_tcp $(cfget dtcp), character-select portrait $(cfget dcs) s old, peers $(cfget dpeers)"
            (( aft > 0 )) &&
                add_tl "$last" census "$aft census row(s) after the client died, launcher up to $(cfget after_launcher) process(es), launcher_ui $(cfget after_ui)"
        elif [[ -n $last ]]; then
            add_tl "$last" census "no row where the game column fell: this census never sampled a death -- the watch loop writes nothing once the prefix owns no process, so the last row is the last interval in which something was up"
        fi
        x0=$(cfget xid_first); x1=$(cfget xid_last); d0=$(cfget dev_first); d1=$(cfget dev_last)
        [[ -n $x0 && -n $d0 ]] &&
            add_tl "${last:-$first}" census "counters over the run: kernel xid $x0 -> $x1, DXVK dev_lost $d0 -> $d1 (both cumulative for the whole log and system, so read the delta, not the value)"
    else
        add_tl "$t1" census "no census CSV under $GAMEDIR/logs: nothing was ever sampled while this prefix ran. Next session: $(self_cmd) watch 10 8h"
    fi
    # Kernel GPU faults in the window, with their own timestamps. Read in short-iso rather than through
    # kernel_journal because the timeline needs the year, and bounded: a box that has been printing Xid 13
    # all day should not bury the session in it.
    while IFS= read -r xl; do
        [[ -n $xl ]] || continue
        e=$(date -d "${xl%% *}" +%s 2>/dev/null) || continue
        add_tl "$e" kernel "${xl#*kernel: }"
        xn=$((xn + 1))
        xnames+=" $(grep -oE 'pid=[0-9]+, name=[^,]*' <<<"$xl")"
    done < <(journalctl -k -b --no-pager -o short-iso --since "@$t0" 2>/dev/null |
              grep -iE "$KGPU_FAULT_RE" | head -12)
    pids=$(game_pids)
    if [[ -n $pids ]]; then
        add_tl "$t1" processes "still up now: $(wedged_summary)  (pid state RSS)"
        wed=$(wedged_summary | awk '{for(i=1;i<=NF;i+=3) if (substr($(i+1),1,1)=="S") printf "%s(%s %s) ", $i, $(i+1), $(i+2)}')
        [[ -n $wed ]] && add_tl "$t1" processes "sleeping with nothing pending: $wed"
    else
        add_tl "$t1" processes "nothing of this prefix is running now"
    fi
    ngs_installed &&
        add_tl "$t1" ngs "installed (NGService.exe and its Services\\NGS key); the host $(ngs_running && echo 'is running now' || echo 'is not running now')" ||
        add_tl "$t1" ngs 'not installed in this prefix (no NGService.exe, or no Services\NGS key)'
    sort -k1,1n <<<"${tl%$'\n'}" | while read -r e l f; do
        printf '  %s  %-9s: %s\n' "$(date -d "@$e" '+%F %T')" "$l" "$f"
    done
    # The gates, in the order the evidence gets stronger. A fault marker, a device-lost line in the log that
    # belongs to this window, Xid lines in the kernel, or a census dev_lost/xid column that moved are direct
    # statements that the driver dropped the context. Only when none of them speaks does the census shape
    # decide: client gone with the launcher still up is BlackCipher's watchdog; a character-select portrait
    # re-rendered seconds before the client vanished, with its peers still open, is the player leaving the
    # world (the 4h49m run of 2026-12-07 ended that way: portrait 6 s old, all five peers still ESTAB).
    dl_lines=$(grep -c 'VK_ERROR_DEVICE_LOST\|Exception on CS thread' "$LOG" 2>/dev/null); dl_lines=${dl_lines:-0}
    le=$(stat -c%Y "$LOG" 2>/dev/null || echo 0)
    [[ $dl_lines != 0 && $le -ge t0 ]] &&
        gpu_ev+=" $(basename "$LOG") holds $dl_lines VK_ERROR_DEVICE_LOST / CS-thread line(s), last written $(date -d "@$le" '+%F %T');"
    [[ -f $GAMEDIR/logs/gpu-fault ]] &&
        gpu_ev+=" logs/gpu-fault, written $(date -r "$GAMEDIR/logs/gpu-fault" '+%F %T') by gpuguard;"
    (( xn )) && gpu_ev+=" $xn kernel Xid / Graphics Exception line(s) in the window, naming:$xnames;"
    [[ -n $(cfget dev_first) && -n $(cfget dev_last) ]] && (( $(cfget dev_last) > $(cfget dev_first) || $(cfget xid_last) > $(cfget xid_first) )) &&
        gpu_ev+=" the census counters moved: dev_lost $(cfget dev_first) -> $(cfget dev_last), xid $(cfget xid_first) -> $(cfget xid_last);"
    afl=$(cfget after_launcher); afl=${afl:-0}; aui=$(cfget after_ui); aui=${aui:-0}
    csage=$(cfget dcs); csage=${csage:--1}; dtcp=$(cfget dtcp); dtcp=${dtcp:--1}
    if [[ -n $pids ]]; then
        verdict='still running'
        ev="this prefix owns $(grep -c . <<<"$pids") process(es) at $(date '+%F %T'): $(wedged_summary)"
    elif [[ -n $gpu_ev ]]; then
        verdict='GPU device-lost'
        ev="${gpu_ev%?}"
    elif [[ -n $drop && ( $afl -ge 1 || $aui -ge 1 ) ]]; then
        verdict='anti-cheat kick'
        ev="census $(basename "$csv"): the game column fell to 0 at $(date -d "@$drop" '+%F %T') after $(cfget dgametime) s of play and $aft later row(s) still show a launcher (up to $afl process(es), launcher_ui $aui), with in-process shield modules $(cfget dbc) and .aes helpers $(cfget daes) in the death row, ngs_service $(cfget dngs), and no device-lost or Xid evidence above"
        kick_ev="the shape only: Nexon's own reason string is in no log this box holds, so this says 'the client alone was taken while the launcher survived', not what the server objected to"
    elif [[ -n $drop && $csage -ge 0 && $csage -le 120 && $dtcp -gt 0 ]]; then
        verdict='clean exit'
        ev="census $(basename "$csv"): at the death row the character-select portrait was $csage s old with $dtcp TCP session(s) still open ($(cfget dpeers)) -- the client re-rendered character select before it left, which is the logout / character-switch shape measured 2026-12-07, and there is no device-lost or Xid evidence above"
    else
        verdict='cannot tell'
        if [[ -z $csv ]]; then
            miss="no census CSV under $GAMEDIR/logs at all -- run '$(self_cmd) watch 10 8h' beside the next session;"
        elif [[ -z $drop ]]; then
            if [[ -z $rows || $rows = 0 ]]; then
                miss="the newest census ($(basename "$csv")) holds no rows at all, so it never sampled a process of this prefix;"
            else
                miss="the newest census ($(basename "$csv")) never sampled a death: $rows rows ending $(date -d "@$last" '+%F %T'), $((t1 - last)) s before now;"
            fi
        fi
        [[ ${dl_lines:-0} = 0 ]] &&
            miss+=" no VK_ERROR_DEVICE_LOST / CS-thread line in $(basename "$LOG") (its mtime $(date -d "@${le:-0}" '+%F %T'));"
        (( xn == 0 )) && miss+=' no kernel Xid / Graphics Exception line inside the window;'
        [[ -z $miss ]] && miss="the sources agree on nothing and contradict each other -- re-read them with '$(self_cmd) watch 10 8h' running through the next session"
        ev="no source that separates a kick from a device-lost from a clean exit covers this death"
    fi
    printf '%-10s: %s\n' verdict "$verdict"
    printf '%-10s: %s\n' evidence "$ev"
    [[ -n $kick_ev ]] && printf '%-10s: %s\n' caveat "$kick_ev"
    [[ -n $miss ]] && printf '%-10s: %s\n' missing "${miss# }"
    printf '%-10s: %s\n' 'send it' "$(self_cmd) bundle"
}

# The host packages install_mabi_debian.sh wants, in the apt names it maps them to: its REQ_MIN requirements
# and the i386 set its multilib stage installs. versions.txt carries the versions because the installer's
# own --check only ever says present / absent, and "it works on my box" is unanswerable without them.
HOST_PKGS='curl ca-certificates tar xz-utils zstd cabextract libvulkan1 mesa-vulkan-drivers vulkan-tools
           libc6:i386 libx11-6:i386 libgl1:i386 libvulkan1:i386 mesa-vulkan-drivers:i386 libasound2t64:i386
           libgnutls30t64:i386 libgcrypt20:i386 libgpg-error0:i386 libosmesa6:i386 libopenal1:i386
           libncurses6:i386'
bundle_versions() {
    local wv p v
    wv=$(sed -n 's/^wine[[:space:]]\{1,\}//p' "$RUNNER/RUNNERMETA" 2>/dev/null | head -1)
    if [[ -n $wv ]]; then
        printf '%-13s: %s (read from RUNNERMETA in %s, so no Wine was launched)\n' wine "$wv" "${RUNNER##*/}"
    else
        printf '%-13s: %s (%s ships no RUNNERMETA, so the version was asked of the runner binary under timeout)\n' \
            wine "$(timeout -k 5 10 "$WINE" --version 2>/dev/null)" "${RUNNER##*/}"
    fi
    printf '%-13s: %s (patch level %s), gpu dlls from %s\n' runner "${RUNNER##*/}" "$(runner_level)" "${GPU_BUILD##*/}"
    printf '%-13s: %s\n' dxvk "$(cat "$GPU_BUILD/files/lib/wine/dxvk/version" 2>/dev/null ||
        echo 'no files/lib/wine/dxvk/version in this build')"
    printf '%-13s: %s\n' vkd3d-proton "$(vkd3d_ver || echo 'no files/lib/wine/vkd3d-proton/version in this build')"
    printf '%-13s: %s\n' 'dxvk device' "$(dxvk_device || echo 'nothing in logs/session.log yet -- no session has reached a device here')"
    printf '%-13s: %s / kernel %s / %s\n' host \
        "$(sed -n 's/^PRETTY_NAME=//p' /usr/lib/os-release 2>/dev/null | tr -d '"')" "$(uname -r)" "$(uname -m)"
    printf '%-13s: %s %s / board %s / BIOS %s\n' dmi \
        "$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null)" "$(cat /sys/class/dmi/id/product_name 2>/dev/null)" \
        "$(cat /sys/class/dmi/id/board_name 2>/dev/null)" "$(cat /sys/class/dmi/id/bios_version 2>/dev/null)"
    printf '%-13s: %s\n' gpu "$(gpu_status_line)"
    printf '%-13s: %s MiB available of %s MiB; swap %s MiB, zram %s MiB; PSI mem some avg10 %s; CPU %s GHz, %s C\n' memory \
        "$(mem_avail_mb)" "$(mem_total_mb)" "$(swap_used_mb)" "$(zram_used_mb)" "$(psi_mem_some)" "$(cpu_ghz)" "$(cpu_temp_c)"
    if command -v vulkaninfo >/dev/null 2>&1; then
        printf '%-13s: %s\n' vulkan "$(vulkaninfo --summary 2>/dev/null |
            sed -n 's/^[[:space:]]*\(deviceName\|driverName\|driverInfo\)[[:space:]]*=[[:space:]]*//p' | paste -sd ';' -)"
    fi
    if command -v dpkg-query >/dev/null 2>&1; then
        for p in $HOST_PKGS; do
            v=$(dpkg-query -W -f '${Package} ${Version}\n' "$p" 2>/dev/null)
            printf '%-13s: %s\n' package "${v:-$p not installed}"
        done
    elif command -v pacman >/dev/null 2>&1; then
        for p in curl ca-certificates tar xz zstd cabextract vulkan-icd-loader vulkan-tools mesa busybox webkit2gtk-4.1 glibc libarchive 7zip; do
            v=$(pacman -Q "$p" 2>/dev/null)
            printf '%-13s: %s\n' package "${v:-$p not installed}"
        done
        command -v steamos-readonly >/dev/null 2>&1 &&
            printf '%-13s: readonly %s\n' steamos "$(steamos-readonly status 2>/dev/null)"
    else
        printf '%-13s: no dpkg-query or pacman; the requirements by name are: %s\n' \
            packages "$(tr '\n' ' ' <<<"$HOST_PKGS")"
    fi
}

# bundle - one tarball a bug report can attach: both reports above, the state commands' output, and the
# artifacts they read. Deliberately absent: the prefix hives (they hold the account's tokens and machine
# answers) and everything under the game client folder (Nexon's files, and several gigabytes). Nothing here
# is redacted, which is why CONTENTS.txt tells the person sending it to look for their own account name.
bundle_write() {
    local stamp out tmp f n d dl files=() newest=()
    stamp=$(date +%Y%m%d-%H%M)
    out="$GAMEDIR/logs/mabi-report-$stamp.tar.gz"
    tmp=$(mktemp -d "$GAMEDIR/logs/.mabi-bundle-XXXXXX") || die "cannot make a scratch folder under $GAMEDIR/logs"
    trap 'rm -rf "$tmp"' RETURN
    diagnose_report >"$tmp/diagnose.txt" 2>&1; dl=$?
    kick_report >"$tmp/kick.txt" 2>&1
    hardening_show >"$tmp/hardening.txt" 2>&1
    identity_show >"$tmp/identity.txt" 2>&1
    bundle_versions >"$tmp/versions.txt"
    if [[ -f $GAMEDIR/logs/hardening.log ]]; then cp "$GAMEDIR/logs/hardening.log" "$tmp/hardening.log"
    else printf 'no logs/hardening.log: this prefix has never been started by a version that records one\n' >"$tmp/hardening.log"; fi
    if [[ -f $LOG ]]; then tail -400 "$LOG" >"$tmp/session-log.tail400.txt"
    else printf 'no logs/session.log: no session has run wine against this prefix since it was created\n' >"$tmp/session-log.tail400.txt"; fi
    [[ -f $GAMEDIR/logs/gpu-fault ]] && cp "$GAMEDIR/logs/gpu-fault" "$tmp/gpu-fault" &&
        printf 'note     : logs/gpu-fault included -- gpuguard recorded a VK_ERROR_DEVICE_LOST here\n'
    [[ -f $GAMEDIR/logs/gpu-fault ]] || printf 'note     : no logs/gpu-fault marker, so nothing is included for it\n'
    [[ -f $ENVF ]] && cp "$ENVF" "$tmp/mabi.env" ||
        printf 'note     : no %s, so the DXVK config is at its defaults\n' "${ENVF##*/}"
    mapfile -t newest < <(ls -1t "$GAMEDIR"/logs/ngs-watch-*.csv 2>/dev/null | head -2)
    for f in "${newest[@]}"; do cp "$f" "$tmp/${f##*/}"; done
    (( ${#newest[@]} )) || printf 'note     : no logs/ngs-watch-*.csv census to include -- run %s watch 10 8h in the next session\n' "$(self_cmd)"
    mapfile -t files < <(find "$tmp" -maxdepth 1 -type f -printf '%f\n' | sort)
    {
        printf 'Mabinogi on Linux -- diagnostic bundle, %s\n' "$(date -Is)"
        printf 'prefix: %s\nwine:   %s\ngpu:    %s\n\n' "$PREFIX" "$RUNNER" "$GPU_BUILD"
        printf '%-26s %s\n' FILE WHAT_IT_IS
        for n in "${files[@]}"; do
            case $n in
                diagnose.txt)             d='the blank-window report: one line per thing that can stop the page painting, with the command that clears it' ;;
                kick.txt)                 d='what happened to the last session: timeline, verdict, the evidence the verdict used' ;;
                hardening.txt)            d='`hardening` output: patch level read out of the runner binaries, dxgi, fonts, host paths, identity, verdict' ;;
                identity.txt)             d='`identity show` output: the machine this prefix answers as (name, disk, volume, MACs, Windows version surface)' ;;
                hardening.log)            d='one line per session start: patch level, started=hardened|anyway|refused, and the open items' ;;
                session-log.tail400.txt)  d='the last 400 lines of logs/session.log: DXVK version, the device it found, any device-lost or CS-thread fault' ;;
                gpu-fault)                d='gpuguard marker, written at the moment VK_ERROR_DEVICE_LOST appeared in the session log' ;;
                mabi.env)                 d='the DXVK config line and toggles in force for this prefix' ;;
                versions.txt)             d='wine / DXVK / vkd3d-proton builds, the adapter DXVK reached, and the host package versions the installer needs' ;;
                ngs-watch-*.csv)          d='the anti-cheat census: one row per interval while the prefix owned processes, columns named in the header line' ;;
                *)                        d='(no description -- included as found)' ;;
            esac
            printf '%-26s %s\n' "$n" "$d"
        done
        printf '\nNothing from the prefix hives (system.reg, user.reg, the drives) or from the game client\n'
        printf 'folder is in here. Before sending this, look for yourself in it: grep the unpacked files for\n'
        printf 'your own account name, character name and e-mail address (grep -ri "your-account-name" over the\n'
        printf 'unpacked folder) and delete anything that is yours -- the launcher writes its own log lines and\n'
        printf 'this command redacts nothing.\n'
    } >"$tmp/CONTENTS.txt"
    files+=(CONTENTS.txt)
    tar -czf "$out" -C "$tmp" -- "${files[@]}" || die "tar could not write $out"
    printf '%-10s: %s\n' bundle "$out"
    printf '%-10s: %s\n' size "$(du -h "$out" | cut -f1)  ($(printf '%s\n' "${files[@]}" | grep -c .) files; diagnose exited $dl)"
}

# Is this the current build? One question, asked before someone files a bug against an old AppImage or an old
# runner. Nothing else in the project needs the answer, so it is the only place in the whole toolchain that talks
# to GitHub: one request per check, 12 s cap, and the answer cached a day in $GAMEDIR/logs/update-check -- the web
# page can be opened many times an hour and GitHub's unauthenticated releases API stops answering past 60 requests
# an hour per address. A box with no outbound web gets "could not reach GitHub", never a hang and never a guess.
update_check() { # update_check [--force]
    local here ver='' tag='' rtag='' body='' now cache age name
    here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
    ver=${MABI_VERSION:-}
    [[ -n $ver ]] || ver=$(cat "$here/../version" 2>/dev/null || true)
    cache=$GAMEDIR/logs/update-check
    now=$(date +%s)
    if [[ ${1:-} != --force && -f $cache ]] && (( now - $(stat -c %Y "$cache") < 86400 )); then
        tag=$(sed -n 's/^launcher=//p' "$cache" | head -1)
        rtag=$(sed -n 's/^runner=//p' "$cache" | head -1)
    else
        body=$(curl -fs -m 12 'https://api.github.com/repos/ETomberg391/Mabi-on-Linux/releases?per_page=100' 2>/dev/null || true)
        if [[ -n $body ]]; then
            # The releases API answers newest first, so the first v tag is the current AppImage and the first
            # runner-* tag is the current runner (build/runner-tarball.sh publishes that pin tag). The JSON is
            # pretty printed -- `"tag_name": "v1.0.23"` with a space -- so the pattern allows for it.
            local tags
            tags=$(printf '%s\n' "$body" | grep -oE '"tag_name"[[:space:]]*:[[:space:]]*"[^"]+"' | cut -d'"' -f4)
            tag=$(printf '%s\n' "$tags" | grep -E '^v[0-9]' | head -1)
            rtag=$(printf '%s\n' "$tags" | grep -E '^runner-' | head -1)
        else
            # Rate limited, blocked, or offline: a HEAD on releases/latest still names the newest tag in its
            # redirect, which covers the launcher half. The runner half has no answer and says so.
            tag=$(curl -s -o /dev/null -m 12 -L -w '%{url_effective}' \
                   'https://github.com/ETomberg391/Mabi-on-Linux/releases/latest' 2>/dev/null || true)
            tag=${tag##*/}
            case $tag in ''|latest) tag='' ;; esac
        fi
        [[ -n $tag || -n $rtag ]] && printf 'launcher=%s\nrunner=%s\n' "$tag" "$rtag" >"$cache"
    fi

    printf '%-10s: %s\n' launcher "${ver:-not recorded -- this is a checkout, not an AppImage}"
    if [[ -z $tag ]]; then
        printf '%-10s: %s\n' '' 'could not reach GitHub (api.github.com and the releases/latest redirect both failed)'
    elif [[ -z $ver || $ver == development ]]; then
        printf '%-10s: %s\n' '' "newest published release is $tag -- https://github.com/ETomberg391/Mabi-on-Linux/releases/latest"
    else
        ver_cmp "$ver" "$tag"
        case $? in
          0) printf '%-10s: %s\n' '' "$tag is the newest published release" ;;
          1) printf '%-10s: %s\n' '' "this build sits in front of the newest published release ($tag) -- nothing to fetch until the next release is cut" ;;
          *) printf '%-10s: %s\n' '' "newer published release: $tag -- https://github.com/ETomberg391/Mabi-on-Linux/releases/latest" ;;
        esac
    fi
    printf '%-10s: %s\n' runner "${RUNNER##*/}"
    if [[ -z $rtag ]]; then
        printf '%-10s: %s\n' '' 'no runner-* release tag was found -- the runner may ride on a v release, which install_mabi_debian.sh probes by asset name'
    else
        name=${rtag#runner-}
        if [[ $name == "${RUNNER##*/}" ]]; then
            printf '%-10s: %s\n' '' "runner-$name is the published runner and this prefix is on it"
        elif [[ ${RUNNER##*/} == "${name%-h*}-h"[0-9]* && $name == *-h[0-9]* ]]; then
            if (( ${name##*-h} > ${RUNNER##*-h} )); then
                printf '%-10s: %s\n' '' "newer published runner: $name -- fix: core/install_mabi_debian.sh --runner $name (a new prefix, or re-pin an existing one with 'runner $name')"
            else
                printf '%-10s: %s\n' '' "the newest published runner tag ($name) sits behind the one here -- nothing to fetch"
            fi
        else
            printf '%-10s: %s\n' '' "published runner is $name, this prefix uses ${RUNNER##*/} -- different builds; 'runner' lists what is on this box"
        fi
    fi
    return 0
}

# `v1.0.30` against `v1.0.23` is not a string question: a tree sitting in front of the newest published release has
# to be told so, not invited to download an older AppImage. sort -V does the ordering; the equal case is checked first
# because two equal strings can still differ by the leading v.
ver_cmp() { # ver_cmp A B -> 0 equal, 1 A ahead of B, 2 B ahead of A
    local a=${1#v} b=${2#v}
    [[ $a == "$b" ]] && return 0
    [[ $(printf '%s\n%s\n' "$a" "$b" | sort -V | head -1) == "$b" ]] && return 1
    return 2
}

cmd=${1:-play}
case $cmd in
    play)
        pids=$(game_pids)
        if [[ -n $pids ]]; then
            game_ps | sed 's/^/  /'
            wedged_note "$pids"
            echo "use '$0 stop' first if you want a clean restart"
            exit 0
        fi
        [[ -f $PREFIX/system.reg ]] || die "no prefix at $PREFIX -- run core/install_mabi_debian.sh"
        [[ -f $EXE ]] || die "no launcher at $EXE -- run core/install_mabi_debian.sh"
        # NSIS only lays down the bootstrap (nexon_launcher.exe + Uninstall.exe); bin/ with the
        # launcher runtime and nexon_client is fetched by the launcher's own first run, so a missing
        # bin/ is a first run, not a broken install.
        [[ -f ${EXE%/*}/bin/nexon_client/nexon_client.exe ]] ||
            echo "  note: bootstrap only -- bin/ (the launcher runtime, ~250 MB) is fetched on this first run," \
                 "inside Nexon's own updater window, minutes after this script returns. Count it with: $0 status"
        # MABI_NO_PIN=1 leaves the prefix's own dlls exactly as they are. Self-healing is right for a
        # player and wrong for a comparison: the good Lutris prefix came out of a play run with a
        # different DXVK build than Lutris had linked into it, which silently changes what the two
        # routes are being asked to do.
        if [[ ${MABI_NO_PIN:-0} = 1 ]]; then
            echo "  note: MABI_NO_PIN=1 -- leaving this prefix's DXVK, VC++ and builtin dll links untouched"
        else
            if dxvk_stale; then link_dxvk; echo "re-linked DXVK into the prefix ($(cat "$RUNNER/files/lib/wine/dxvk/version" 2>/dev/null))"; fi
            if runtime_stale; then link_runtime; echo "re-pinned the VC++ runtime dlls to $RUNNER's copies (that is what Proton keeps in a prefix)"; fi
            if fonts_stale; then link_fonts; fi
            if game_dll_stale; then link_game_dlls; fi
            # And when *nothing* on the box supplies the d3d set for this pairing -- `gpupin follow` onto a wine
            # build with no DXVK, or a pinned build that has since been uninstalled -- dxvk_stale has no copies
            # to compare against, the prefix keeps the builtin link the runner relink left behind, and the
            # launcher runs on wined3d. Measured here: the window maps, wined3d's GL path answers "libEGL
            # warning: ... driver (null)" and the login page never paints. Better said than launched into.
            if [[ -z $(d3d_dlls) ]]; then
                tgt=$(readlink -f "$PREFIX/drive_c/windows/system32/dxgi.dll" 2>/dev/null)
                [[ $tgt == "$RUNNER/files/lib/wine/x86_64-windows/"* ]] && {
                    echo "  warning: this prefix's dxgi is Wine's builtin (wined3d) -- the launcher window maps but"
                    echo "           the login page does not paint on it here; '${0##*/} gpupin default' fixes it"
                }
            fi
        fi
        hide_unixroot
        clean_volatile_env
        ensure_profile_temp
        # A recreated prefix is not a new machine to the anti-cheat client until the answers below change:
        # MAC, disk serial and hostname all come from this host unless the patched wine build answers them
        # out of the registry. Idempotent -- the write only happens when identity.env changed.
        if [[ ${MABI_NO_IDENTITY:-0} = 1 ]]; then
            echo "  note: MABI_NO_IDENTITY=1 -- leaving this prefix's machine identity alone"
        elif identity_patched; then
            identity_write
        else
            echo "  note: $RUNNER is not the patched wine build -- the identity in $IDENTF stays unused (see '$0 identity')"
        fi
        # The registry this prefix hands out must not name this host: Wine's font mirror and Windows
        # Installer's source records both do, in a fresh prefix as much as an old one.
        if [[ ${MABI_NO_SCRUB:-0} = 1 ]]; then
            echo "  note: MABI_NO_SCRUB=1 -- leaving the host paths Wine wrote into the registry alone"
        else
            scrub_host_paths
        fi
        # The launcher's dependency gate. Sealing the keys its install scripts check is what stops PLAY opening
        # the 'Installing DirectX End User Runtime...' and VC++ 2010 windows: both steps run dxwsetup.exe /
        # vcredist_*.exe, which cannot finish here, and the modal waits forever over a process that never exits.
        # Only meaningful once the client is on disk, and free after the first run: the marker answers it without
        # a registry round trip.
        if [[ ${MABI_NO_PREREQ:-0} = 1 ]]; then
            echo "  note: MABI_NO_PREREQ=1 -- leaving the launcher's dependency keys alone"
        elif [[ -d $(client_dir) ]]; then
            prereq_ensure
        fi
        # Nothing patched means nothing this prefix says about the machine belongs to this prefix: the launcher
        # and the client hand the security client this host's name, MACs, serials, firmware table and, below the
        # h4 level, the Unix environment as well. play re-links dlls and writes the identity, but it cannot
        # compile a patch or change the machine mid-session, so the remaining gaps are said out loud and the run
        # is asked for rather than assumed. The verdict also goes into logs/hardening.log with the patch level, so
        # a later kick or crash report can say what the session actually ran on: on 2026-12-13 an unpatched set of
        # dlls sat in this box's runner copy for a whole day of sessions and nothing had written that down.
        hardblocks=$(hardening_blockers)
        hardstart=hardened
        [[ -n $hardblocks ]] && hardstart=refused
        [[ -n $hardblocks && ${MABI_PLAY_ANYWAY:-0} = 1 ]] && hardstart=anyway
        mkdir -p "$GAMEDIR/logs" 2>/dev/null
        printf '%s lvl=%s started=%s items=%s%s\n' "$(date -Is)" "$(runner_level)" "$hardstart" \
            "$(grep -c . <<<"$hardblocks")" \
            "${hardblocks:+  :: $(tr '\n' ';' <<<"$hardblocks" | sed -E 's/ \| fix: [^;]*//g')}" \
            >>"$GAMEDIR/logs/hardening.log" 2>/dev/null || true
        if [[ -z $hardblocks ]]; then
            echo "  hardening : the build carries every patch, the identity keys answer in both views, and nothing in the hives names this host"
        else
            echo "  hardening : $(grep -c . <<<"$hardblocks") open item(s) -- this session answers partly as the host underneath it"
            sed 's/^/              /' <<<"$hardblocks"
            if [[ ${MABI_PLAY_ANYWAY:-0} != 1 ]]; then
                echo "fix"
                echo "     run it anyway : MABI_PLAY_ANYWAY=1 $(self_cmd) play"
                echo "     full report   : $(self_cmd) hardening"
                exit 1
            fi
            echo "  note: MABI_PLAY_ANYWAY=1 -- starting on this environment anyway"
        fi
        # A client that entered DXVK's device-lost loop does not exit: box 3 measured one holding 2.7 GB RSS and
        # ~450 MiB of a 2 GiB card for half an hour, and the compositor's fence path then took the whole desktop
        # down. So the fault is recorded when it happens (gpuguard writes the marker) and named here, where the
        # user is about to start another session, with the preset that fixed it one command away.
        if [[ -f $GAMEDIR/logs/gpu-fault ]]; then
            echo "  note: the last session logged VK_ERROR_DEVICE_LOST (logs/gpu-fault) -- if this one faults at the"
            echo "        same place, '$(self_cmd) options lowgpu' clamps pixel count and effects and prints the way back"
        fi
        # An install that found a small card leaves the decision pending rather than writing it now: Client.exe
        # rewrites this whole key when it exits, so a value written before session one can be lost before it is
        # ever read (box 3, 2026-12-12 section 10.4).
        if [[ -f $GAMEDIR/.mabi-lowgpu-pending ]]; then
            # The marker says how far to go: `full` (small card driving a big panel) clamps the pixel count too,
            # `fx` (small card on a small panel) only takes the effects and nameplates off, which the box's report
            # calls safe for any ≤2 GiB card regardless of panel size (notes-to-dev 2026-12-12, §10 refinement 2).
            kind=$(<"$GAMEDIR/.mabi-lowgpu-pending"); kind=${kind:-full}
            snap=$(opt_snapshot)
            if [[ $kind == fx ]]; then
                echo "  low-gpu   : install found a small card -- turning effects and nameplates off before the first session"
                opt_apply $(lowgpu_pairs nores)
            else
                echo "  low-gpu   : install found a small card -- applying the preset before the first session"
                opt_apply $(lowgpu_pairs)
            fi
            rm -f "$GAMEDIR/.mabi-lowgpu-pending"; : >"$GAMEDIR/.mabi-lowgpu-applied"
            opt_undo "$snap" '            : '
        # A first session with no option key at all is not reproducible: across two installs one box saw the
        # client pick 1024x768 once and 1920x1080 once, with no input from the panel (notes-to-dev 2026-12-12 §5).
        # Write the panel's own size once, when the game has not chosen anything yet; after the client has run it
        # owns the key and this never fires again. WindowMode stays alone -- every session measured there, working
        # and faulted, ran WindowMode=0, so windowed mode is untested as a default.
        elif ! regq "$OPT_KEY" >/dev/null; then
            read -r sw sh < <(panel_px) || true
            if [[ $sw =~ ^[0-9]+$ && $sh =~ ^[0-9]+$ ]]; then
                echo "  seed      : the game has no option key yet -- writing its render size from the panel (${sw}x${sh})"
                opt_apply "Width=$sw" "Height=$sh"
            else
                echo "  seed      : no option key and no panel mode to seed it from -- the game picks its own first size"
            fi
        fi
        other=$(other_sessions)
        [[ -z $other ]] ||
            echo "warning: another launcher session is up ($other) -- the two can coexist, but run '$0 stop' in that folder first if this one dies early or its download stalls"
        # Windows parity: the Nexon Game Security Service is present while the game runs. Our launcher never
        # starts it, and that absence is the strongest local candidate for the 10-25 min server drops.
        # MABI_NGS=1 (default) tries Wine's SCM once; MABI_NGS=keep also runs a keeper that relaunches the
        # host whenever it dies -- the only way it stays present under Wine at all; MABI_NGS=0 starts
        # nothing, which is the baseline for an A/B.
        if [[ ${MABI_NGS:-1} = 0 ]]; then
            echo "  note: MABI_NGS=0 -- not starting the Nexon Game Security Service"
        elif ngs_installed; then
            if ngs_running; then
                echo "  NGS service already running (pid $(pgrep -x NGService.exe | tr '\n' ' '))"
            else
                ngs_scm_start | sed 's/^/  /'
                sleep 2
                if ngs_running; then
                    echo "  NGS service up (pid $(pgrep -x NGService.exe | tr '\n' ' '))"
                else
                    echo "  NGS service: the SCM accepted it, but the host exited (Wine's SCM hand-off fails)"
                fi
            fi
            if [[ ${MABI_NGS:-1} = keep ]] && ! pgrep -f "$0 ngs keep" >/dev/null 2>&1; then
                setsid "$0" ngs keep "${MABI_NGS_KEEP:-3600}" >>"$GAMEDIR/logs/ngs-keep.log" 2>&1 &
                echo "  NGS keep: relaunching the shield host for ${MABI_NGS_KEEP:-3600}s (it exits on its own in 3-10 s here)"
            fi
        fi
        if [[ -n $DECK_MODEL ]]; then
            echo "  $DECK_MODEL: shared UMA memory -- close other apps and the launcher browser tab to keep RAM free; '$(self_cmd) watch 15 8h' records client RSS, GTT and PSI for a performance report"
        fi
        avail=$(mem_avail_mb)
        if [[ ${avail:-99999} =~ ^[0-9]+$ ]] && (( avail < 2048 )); then
            echo "  warning   : only ${avail} MiB RAM available -- the client and the GPU share this pool; close other apps before playing"
        fi
        echo "launching $EXE"
        echo "  wine $WINE ($("$WINE" --version 2>/dev/null))"
        o=$(env_oneoff); [[ -n $o ]] && echo "  one-off from the environment, nothing saved: $o"
        rotate_log
        wine_env setsid "$WINE" "$EXE" "${ARGS[@]}" >"$LOG" 2>&1 </dev/null &
        # A live nexon_client.exe proves nothing: the Chromium children outlive a dead browser process,
        # and a windowless launcher sits there for minutes looking alive. What proves the launcher came up
        # is its window on screen (launcher_window), or DXVK drawing a frame for the game. Startup is
        # erratic as well: the same install drew its window at 10 s and refused at 20 s in repeated runs,
        # so a miss restarts the launcher once before calling it broken.
        rendered=''
        for attempt in 1 2; do
            if [[ $attempt -eq 2 ]]; then
                echo "  no window after 90 s -- Nexon's launcher starts erratically, restarting it once" >&2
                "$0" stop >/dev/null 2>&1
                wine_env setsid "$WINE" "$EXE" "${ARGS[@]}" >>"$LOG" 2>&1 </dev/null &
            fi
            wait_rendered 90 && { rendered=1; break; }
        done
        if [[ -n $rendered ]]; then
            echo "up (pid $(game_pids | tr '\n' ' ')); click Play in the launcher to enter the game"
            grep -E '^(DXVK_|PROTON_)' "$ENVF" | sed 's/^/  /'
            grep -q 'err:virtual:virtual_setup_exception' "$LOG" &&
                echo "note: a helper thread faulted (see $LOG) -- the launcher itself is up"
            # Started here rather than at launch: play restarts the launcher once when its window misses (that
            # stop would otherwise kill the guard too), and a client is not up until the launcher is.
            if [[ ${MABI_GPU_GUARD:-1} != 0 ]] && ! pgrep -f "$0 gpuguard" >/dev/null 2>&1; then
                setsid "$0" gpuguard >>"$GAMEDIR/logs/gpu-guard.log" 2>&1 &
                echo "  guard: watching $LOG for VK_ERROR_DEVICE_LOST while the session lives (MABI_GPU_GUARD=0 to skip)"
            fi
            exit 0        # that grep is a note, not a verdict: without this a good start exits 1
        else
            echo "the launcher's processes are up but nothing was ever drawn -- last lines of $LOG:" >&2
            tail -12 "$LOG" >&2
            exit 1
        fi
        ;;

    scrub)
        scrub_host_paths
        echo "            $(host_path_count) host-path values left in the hives"
        ;;

    registry)
        # The login-page gate, measured 2026-12-10: HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts --
        # the Windows font table -- is what the launcher's page needs before it paints anything. A from-nothing
        # prefix draws 0.00% of the client area and never titles its window; import the table and the same
        # prefix draws 16.84% (tools/paint_check.py, six samples each way, one runner build and one launcher
        # payload held fixed). FontLink on its own, the other font keys, HKLM\Software\Classes and Microsoft's
        # DirectX dlls each came back negative. install_mabi_debian.sh imports core/registry/*.reg into every
        # prefix it builds; this command applies them to a prefix that already exists and is already blank.
        dir=${0%/*}/registry
        [[ -d $dir ]] || { echo "registry      : no $dir -- nothing to import" >&2; exit 1; }
        wine_env "$WINE" wineserver -w >/dev/null 2>&1
        n=0
        for f in "$dir"/*.reg; do
            [[ -f $f ]] || continue
            mkdir -p "$PREFIX/drive_c/windows/tmp"
            cp "$f" "$PREFIX/drive_c/windows/tmp/mabi-registry.reg" ||
                { echo "registry      : cannot stage $f" >&2; exit 1; }
            out=$(wine_env "$WINE" reg import 'C:\windows\tmp\mabi-registry.reg' 2>&1)
            rm -f "$PREFIX/drive_c/windows/tmp/mabi-registry.reg"
            # reg import prints nothing at all when it parses, so any output here is the failure.
            [[ -z $out ]] || { echo "registry      : $(basename "$f") did not import -- $out" >&2; exit 1; }
            n=$((n + 1)); echo "registry      : imported $(basename "$f")"
        done
        wine_env "$WINE" wineserver -w >/dev/null 2>&1
        echo "registry      : $n fixup file(s) applied to $PREFIX"
        echo "            $(regq 'HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts' | grep -c 'REG_') font entries in the table now"
        ;;

    stop)
        pids=$(game_pids)
        if [[ -z $pids ]]; then
            # "nothing running" is not "nothing to do". The teardown below has to run in every case, and this
            # early exit used to skip it: with only nexon_agent.exe + dxwsetup.exe + cmd.exe alive (the wedged
            # redist step) game_pids was empty, stop said "nothing running" and left a live wineserver holding
            # system.reg, which is the same state the comment below was written about.
            echo "nothing running"
            [[ -x $WINESERVER ]] && { wine_env "$WINESERVER" -k >/dev/null 2>&1; sleep 1; }
            echo "stopped"
            exit 0
        fi
        echo "stopping: $(echo "$pids" | tr '\n' ' ')"
        for pid in $pids; do kill -TERM "$pid" 2>/dev/null; done
        sleep 3
        pids=$(game_pids)
        if [[ -n $pids ]]; then
            echo "still up, forcing: $(echo "$pids" | tr '\n' ' ')"
            for pid in $pids; do kill -KILL "$pid" 2>/dev/null; done
        fi
        # Always take the wineserver down, even when every game process answered SIGTERM: wine keeps
        # services.exe/winedevice.exe/xalia registered afterwards, and the next start then opens a
        # *second* wineserver for the same prefix (measured: two live wineservers, one per prefix
        # inode, both holding their own copy of system.reg). Measured on this prefix: 'stop' printed
        # "stopped" and left 1 wineserver + 2 winedevice.exe behind every time.
        if [[ -x $WINESERVER ]]; then
            wine_env "$WINESERVER" -k >/dev/null 2>&1
            sleep 1
        fi
        [[ -z $(game_pids) ]] && echo "stopped" || { echo "warning: some processes remain"; game_ps | sed 's/^/  /'; }
        ;;

    ngs)
        # ngs [status|start|stop|run|keep] - the Nexon Game Security Service, the user-mode shield that
        # BlackCipher expects beside the game. The SCM's answer is not evidence (it says "started
        # successfully" and the host then dies), so every branch re-reads the process table.
        action=${2:-status}
        ngs_installed || { echo "NGS is not installed in this prefix (no ProgramData/Nexon/NGS/NGService.exe)"; exit 1; }
        case $action in
            status)
                if ngs_running; then
                    echo "NGS service : running (pid $(pgrep -x NGService.exe | tr '\n' ' '))"
                else
                    echo "NGS service : not running -- NGService.log last written $(
                        date -d "@$(stat -c %Y "$PREFIX/drive_c/ProgramData/Nexon/NGS/NGService.log" 2>/dev/null || echo 0)" '+%Y-%m-%d %H:%M')"
                fi
                echo "NGS image   : $(ngs_image)"
                echo "NGS helper  : $(game_pids '\.aes' | tr '\n' ' ') -- CyderBits/msclassic: a BlackCipher or"
                echo "                GRAP .aes helper must exist for the whole session; none is normal only"
                echo "                when the game is not running"
                echo "NGS driver  : $(ngs_driver) .sys in system32\\drivers (Wine cannot load a kernel driver, so this is always 0)"
                ;;
            start)
                wine_env "$WINE" net start NGS 2>&1 | sed 's/^/  /'
                sleep 2
                if ngs_running; then
                    echo "running (pid $(pgrep -x NGService.exe | tr '\n' ' '))"
                else
                    echo "the SCM accepted it, but the service host exited again -- it does not survive under Wine"
                fi
                ;;
            stop)
                wine_env "$WINE" net stop NGS 2>&1 | sed 's/^/  /'
                ngs_running && echo "still running (pid $(pgrep -x NGService.exe | tr '\n' ' '))" || echo "stopped"
                ;;
            run)
                ngs_run_bg; sleep 3
                if ngs_running; then
                    echo "running standalone (pid $(pgrep -x NGService.exe | tr '\n' ' ')); it exits by itself in 3-10 s"
                else
                    echo "the host exited at once -- see logs/ngs-run.log"
                fi
                ;;
            keep)
                # Sustain the shield host for a whole session: relaunch every 5 s. It ends by itself once
                # this prefix owns no processes for a minute, so 'stop' does not have to know it exists.
                limit=${3:-3600} idle=0
                echo "keeping the shield service up: relaunch every 5s, until ${limit}s or the session ends"
                while (( SECONDS < limit )); do
                    ngs_running || ngs_run_bg
                    sleep 5
                    if [[ -z $(game_pids) ]]; then idle=$((idle + 1)); (( idle >= 12 )) && break; else idle=0; fi
                done
                pkill -x 'NGService.exe' 2>/dev/null
                echo "keeper ended"
                ;;
            chain)
                # Watch the vendor chain, not the broker's exit. A healthy run is: the SCM starts the broker
                # -> the broker creates the helper .aes process, which stays alive for the whole session ->
                # the named-pipe session. CyderBits (CrossOver, MapleStory V280, BlackCipher) measured
                # BlackXchg.aes "100" at +7.5 s and BlackCipher64.aes <...> <game pid> at +9.9 s, both alive
                # through 20 minutes of play; msclassic's break was exactly "helper absent, its log not
                # updating" while the broker exited after handing off. So: a broker that exits quickly is
                # normal, a helper that never appears is the failure. Both ways of starting the broker are
                # tried, and the game's own BlackCipher folder is the cwd (CyderBits: cwd is a hard
                # precondition). Nothing is invented here -- no fake per-session arguments, no fake registry
                # keys -- because msclassic's lesson is that the vendor workflow has to be the one that runs.
                bcd="$(client_dir)/appdata/BlackCipher"
                [[ -d $bcd ]] || die "no $bcd -- the client is not installed"
                echo "-- 1. broker through Wine's service control manager (what BlackCall64 asks for)"
                # the broker is alive for 1-2 s under the SCM, so the watcher has to be running before the
                # start, not after it; both SCM calls are guarded because a bad ImagePath leaves the service
                # stuck in START_PENDING and 'net start' then blocks.
                ngs_watch 14 scm & wpid=$!
                sleep 0.5
                wine_env timeout 20 "$WINE" net stop NGS >/dev/null 2>&1
                sleep 1
                wine_env timeout 20 "$WINE" net start NGS >/dev/null 2>&1
                wait "$wpid"
                echo "-- 2. broker started directly, cwd = the game's BlackCipher folder"
                img=$(ngs_image); img="${img% -service}"   # start the image the service is registered with
                # NGS talks about itself through OutputDebugString ("[NGS][00036] [SERVICE] Service start",
                # "... StartServiceRoutine : 0 (1063)"), and Wine surfaces the debug channel on its +seh
                # channel, so the broker's own words are readable. That channel must NEVER be turned on for
                # the game: the debug channel is a debugger-facing facility and BlackCipher watches for
                # exactly that (msclassic measured native ptrace breaking Wine's GetThreadContext). The game
                # stays on -all and is watched through /proc instead, by watch's bc_census.
                ( cd "$bcd" && wine_env setsid "$WINE" "$img" -service
                      >>"$GAMEDIR/logs/ngs-chain.log" 2>&1 ) &
                ngs_watch 15 direct
                pkill -x 'NGService.exe' 2>/dev/null
                echo "broker output: logs/ngs-chain.log ($(grep -c '^err:' "$GAMEDIR/logs/ngs-chain.log" 2>/dev/null) err: lines)"
                ;;
            dbg)
                # NGS narrates itself through OutputDebugString: "[NGS][00036] [SERVICE] Command : ...",
                # "[SERVICE] Service start", "[SERVICE] StartServiceRoutine : 0 (1063)". 1063 is
                # ERROR_FAILED_SERVICE_CONTROLLER_CONNECT, which is the whole explanation for the broker
                # exiting at once (rc 5) when it is started outside the SCM -- that exit is not a Wine
                # failure. Wine surfaces the debug channel on its +seh channel: launching the broker itself
                # with WINEDEBUG=-all,+seh prints the [NGS] lines on both dwproton-10.0-26 and
                # dwproton-11.0-17 (measured 2026-12-05), but only from the process that owns the channel,
                # which is why `chain`'s backgrounded attempt shows none of them. Never enable the
                # debug channel while the game runs: it is a debugger-facing facility and BlackCipher looks
                # for exactly that (msclassic measured native ptrace breaking Wine's GetThreadContext). The
                # game stays on -all and is watched through /proc instead, by watch's bc_census.
                img=$(ngs_image); img="${img% -service}"
                log="$GAMEDIR/logs/ngs-dbg.log"
                ( cd "$(client_dir)/appdata/BlackCipher" 2>/dev/null || cd "$GAMEDIR"
                  WINEDEBUG='-all,+seh' wine_env timeout 25 "$WINE" "$img" -service >"$log" 2>&1 )
                if grep -q '\[NGS\]' "$log" 2>/dev/null; then
                    grep -o '\[NGS\][^"]*' "$log" | sed 's/\\r.*//;s/^/  /' | sort -u | head -20
                else
                    echo "no [NGS] payload on the debug channel with $(basename "$RUNNER")"
                    echo "  access violations it took: $(grep -c 'dispatch_exception code=c0000005' "$log")"
                    echo "  non-canonical fault addresses: $(grep -o 'rip=ffff[a-f0-9]*' "$log" | sort -u | tr '\n' ' ')"
                    echo "  (the payload shows only from the process that owns the debug channel; the same"
                    echo "   run also counts faults: wine 11 takes access violations inside NGS, wine 10 none)"
                fi
                ;;
            install)
                # Nexon's own registration step. msclassic: "the exact game-shipped NGService.exe -install
                # command returned zero", Wine registered NGS and the 4,299,144-byte broker landed in
                # ProgramData\Nexon\NGS -- and that repair is what made their chain reach a live map. It may
                # rewrite the Services\NGS key and that folder; the launcher's own repair re-installs NGS if
                # it ever needs undoing.
                echo "running NGService.exe -install (Nexon's switch, not ours)"
                wine_env "$WINE" 'C:\ProgramData\Nexon\NGS\NGService.exe' -install 2>&1 | sed 's/^/  /'
                echo "ImagePath now : $(ngs_image)"
                echo "broker        : $(ls -la "$PREFIX/drive_c/ProgramData/Nexon/NGS/NGService.exe" 2>/dev/null |
                    awk '{print $5" bytes, "$6" "$7" "$8}')"
                echo "drivers       : $(ngs_driver) .sys matching ngs|black|shield"
                ;;
            stub)
                # BlackCall64 supervises the service through the SCM -- its own strings carry OpenServiceW,
                # StartService, QueryServiceStatus, QueryServiceConfigW, DeleteService -- and polls it over a
                # named pipe (PeekNamedPipe). Nexon's host cannot survive here: 2-12 s, then
                # EXCEPTION_ACCESS_VIOLATION at a garbage rip (ffffefffff6a8fce) right after Wine answers
                # IOCTL_MOUNTMGR_QUERY_POINTS with fixme:mountmgr:harddisk_ioctl. So make the gate read green
                # instead of trying to fix the unfixable: Services\NGS ImagePath -> a copy of Wine's own
                # driver host, named NGService.exe. Measured here: Wine's SCM does pass the ImagePath
                # argument (the cmdline came up as "...NGService.exe -service"), winedevice.exe stays alive as
                # a service image where Nexon's host dies, and the process name is the one BlackCall looks
                # for. The stand-in cannot answer the pipe, so a session with this in place says how much of
                # NGS's check is "is the service running" and how much is the handshake. 'ngs real' undoes it.
                src="$RUNNER/files/lib/wine/x86_64-windows/winedevice.exe"
                [[ -f $src ]] || die "no winedevice.exe in $RUNNER/files/lib/wine -- cannot stub"
                [[ -z $(game_pids) ]] || echo "note: a session is running; services.exe has the old image until it is restarted"
                cur=$(ngs_image)
                if [[ -n $cur && $cur != "$NGS_IMAGE" && ! -f $GAMEDIR/logs/ngs-imagepath.orig ]]; then
                    printf '%s\n' "$cur" >"$GAMEDIR/logs/ngs-imagepath.orig"
                fi
                mkdir -p "$NGS_STUB_DIR"
                cp -f "$src" "$NGS_STUB_DIR/NGService.exe"
                ngs_image_set "$NGS_STUB_IMAGE"
                ngs_restart
                echo "NGS ImagePath now : $(ngs_image)"
                if ngs_running; then
                    echo "a process named NGService.exe is up (pid $(pgrep -x NGService.exe | tr '\n' ' '))"
                    echo "it is Wine's driver host, not Nexon's shield: the SCM gate reads RUNNING, the pipe stays unanswered"
                else
                    echo "the stand-in exited too; Wine's SCM still answers RUNNING for a dead host, so trust the process table"
                fi
                ;;
            real)
                # put Nexon's own image back (the path installed by the launcher, or the one 'ngs stub' saved)
                img=$(cat "$GAMEDIR/logs/ngs-imagepath.orig" 2>/dev/null); img=${img:-$NGS_IMAGE}
                ngs_image_set "$img"
                rm -rf "$NGS_STUB_DIR"
                ngs_restart
                echo "NGS ImagePath back to: $(ngs_image)"
                if ngs_running; then echo "Nexon's host is up (it will not stay: 2-12 s here)"; else echo "Nexon's host is not up, as usual"; fi
                ;;
            *) die "ngs takes status|start|stop|run|keep|chain|stub|real" ;;
        esac
        ;;

    watch)
        # Correlate an NGS/BlackCipher kick with what was actually running when it landed. One CSV row per
        # interval while this prefix owns processes; the row where `game` falls to 0 is the kick, and the
        # launcher usually stays up afterwards, so the end of the CSV is not the end of the session.
        # `g_peers` names every endpoint the client holds open (`local>peer`), so the row where a connection
        # dies says *which* one: the game server, the chat server, a CDN or a Nexon reporting endpoint.
        interval=${2:-10}
        [[ $interval =~ ^[0-9]+([.][0-9]+)?$ ]] || die "watch EVERY takes seconds, not '$interval'"
        watch_limit "${3:-21600}"; limit=$WATCH_LIMIT
        # 6 h default; seconds or 15m/1h/2h -- 'watch 10 3600' is a one-hour probe
        cd "$GAMEDIR/logs" || die "no $GAMEDIR/logs"
        out=ngs-watch-$(date +%Y%m%d-%H%M%S)
        printf 'epoch,launcher_s,game_s,procs,launcher_ui,game,launcher,bc_bytes,ngs_service,other_prefix,bc_mods,g_threads,g_tcp,g_sockets,aes_procs,g_peers,g_surfaces,cs_age,sw_subopt,d3d_reset,gpu_mhz,gpu_util,majflt,swap_mb,cpu_cores,xid,dev_lost,client_rss_mb,client_swap_mb,mem_avail_mb,zram_mb,gpu_vram_mb,gpu_gtt_mb,gpu_temp_c,cpu_ghz,psi_mem_some\n' >"$out.csv"
        echo "watching $(basename "$PREFIX") every ${interval}s -> logs/$out.csv (+ $out-sockets.txt at 2s) (${limit}s, or until everything exits, or Ctrl-C)"
        w_start='' w_game='' w_game_end='' w_launcher_end='' w_lastps='' gprev=0 snaps=0 w_played=0
        w_t0=$(date +%s) w_warned=''
        pticks=''; hz=$(getconf CLK_TCK)
        mapfile -t cs_dirs < <(find "$PREFIX/drive_c/users" -maxdepth 5 -type d -name Temp 2>/dev/null)
        # A snapshot taken once the client is gone reads a vanished /proc and comes out empty; the census the
        # loop appends every interval is the record of what was actually mapped and connected.
        last_census() { [[ -s $out-detail.txt ]] && tail -c 40000 "$out-detail.txt" >"$1-census.txt" 2>/dev/null; }
        # The 15s rows say a connection count changed; this file says exactly when, to which peer, and in which
        # TCP state - CLOSE-WAIT/FIN states live far shorter than one watch interval, and which endpoint dies
        # (game server vs chat vs a Nexon reporting endpoint) is the difference between a revocation and a drop.
        ( while :; do
              ts=$(date +%s)
              ss -tanp 2>/dev/null | awk -v t="$ts" 'NR > 1 && $1 != "LISTEN" &&
                      $0 ~ /client\.exe|nexon_client|nexon_runtime|CrBrowserMain|CrUtilityMain|xalia\.exe|BlackCall|BlackXchg|NGClient/ {
                          print t, $1, $4, $5, $6 }' >>"$out-sockets.txt"
              sleep 2
          done ) &
        sockpid=$!
        # Kernel GPU faults on the census timeline. Xid lines naming `name=client.exe` say the driver dropped
        # the client's context, which no other column here can see: on the GM107M box the census read a clean
        # session right up to the freeze while the kernel logged three Xid 13 shader exceptions and DXVK logged
        # 19 VK_ERROR_DEVICE_LOST lines. Read-only, host side, invisible to the game.
        ( journalctl -k -f --no-pager 2>/dev/null | grep --line-buffered -E "$KGPU_FAULT_RE" \
              >>"$out-xid.txt" ) &
        xidpid=$!
        end=$((SECONDS + limit))
        while (( SECONDS < end )); do
            sleep "$interval"
            pids=$(game_pids)
            if [[ -z $pids ]]; then
                # Warn once, early. The census follows exactly one prefix, and `play` follows the prefix's
                # own .mabi-runner record, so a stale MABI_GAMEDIR spends the whole limit waiting on a prefix
                # nobody is using: measured 2026-12-08, 6 h, 0 rows, session in another game dir.
                if [[ -z $w_warned ]] && (( $(date +%s) - w_t0 >= 60 )); then
                    w_warned=1
                    other=$(other_sessions)
                    if [[ -n $other ]]; then
                        echo " note: nothing belongs to $(basename "$PREFIX"), but $other -- follow that session with MABI_GAMEDIR=<its game dir>"
                    else
                        echo " note: nothing belongs to $(basename "$PREFIX") yet; rows begin when one of its processes starts"
                    fi
                fi
                [[ -n $w_start ]] || continue           # nothing started yet: keep waiting
                w_launcher_end=$(date +%s)
                if (( w_played )) && (( ! snaps )); then   # the whole prefix went away, client included:
                    w_game_end=${w_game_end:-$(date +%s)}; snaps=$((snaps + 1)); ngs_snapshot "$out-$snaps"
                    last_census "$out-$snaps"
                    echo "everything this prefix owned exited at $(date +%H:%M:%S), client included -> logs/$out-$snaps.txt"
                    echo "  a kick that takes the launcher down with the client is not the security layer's own"
                    echo "  timeout: that one leaves the launcher alone and only the client exits"
                else
                    (( snaps )) || { ngs_snapshot "$out-0"; echo "launcher-only session, no game client came up: logs/$out-0.txt"; }
                fi
                break
            fi
            w_start=${w_start:-$(date +%s)}
            w_lastps=$(ps -o pid=,ppid=,comm=,etimes= -p "$(printf '%s\n' $pids | paste -sd,)" 2>/dev/null)
            g=$(game_pids "$GAME_ROLE" | grep -c .)
            (( g > 0 )) && { w_played=1; [[ -n $w_game ]] || w_game=$(date +%s); w_game_end=''; }
            acbytes=$(find "$(client_dir)/appdata/BlackCipher" -name '*.log' -printf '%s\n' 2>/dev/null |
                      awk '{s+=$1} END{print s+0}')
            gpid=$(game_pids "$GAME_ROLE" | head -1)
            if [[ -n $gpid ]]; then
                bcmods=$(grep -oE '/[^ ]+' "/proc/$gpid/maps" 2>/dev/null | sort -u |
                         grep -ciE 'blackcipher|blackcall|blackxchg|ngclient|\.aes$')
                # Fingerprint counter, not a lever: wine 11 maps cryptbase / kerberos / msv1_0 / cfgmgr32 /
                # winealsa inside every process it runs -- plain launcher Electron included, with no anti-cheat
                # anywhere in the tree -- while wine 10 maps none of them, so the number tracks the wine build
                # rather than anything the game chose to load (report §12). What it is for is the *delta*: if the
                # anti-cheat pulls something new into the client the moment the verdict lands, this jumps.
                gsurf=$(grep -oE '/[^ ]+' "/proc/$gpid/maps" 2>/dev/null | sort -u |
                        grep -ciE 'kerberos|msv1_0|cryptbase|cfgmgr32|winealsa|libasound')
                gthreads=$(ls "/proc/$gpid/task" 2>/dev/null | wc -l)
                gtcp_raw=$(ss -tanp 2>/dev/null | grep "pid=$gpid,")
                gtcp=$(printf '%s\n' "$gtcp_raw" | grep -c .)
                gpeers=$(printf '%s\n' "$gtcp_raw" | awk 'NF>4{print $4">"$5}' | sort -u | paste -sd'\;')
                gsocks=0
                for fd in "/proc/$gpid"/fd/*; do
                    [[ $(readlink "$fd" 2>/dev/null) == socket:*\[* ]] && gsocks=$((gsocks + 1))
                done
                bc_census "$gpid" >>"$out-detail.txt"
            else bcmods=0 gthreads=0 gtcp=0 gsocks=0 gpeers='' gsurf=0; fi
            # Client resident/swap size: on a 16 GiB Steam Deck the GPU and the game share one RAM pool,
            # so a leak or a swap-out shows here before it shows as a frame-time spike.
            client_rss=0 client_swap=0
            if [[ -n $gpid ]]; then
                while read -r k v _; do
                    case $k in
                        VmRSS:)  client_rss=$(( ${v:-0} / 1024 )) ;;
                        VmSwap:) client_swap=$(( ${v:-0} / 1024 )) ;;
                    esac
                done < "/proc/$gpid/status" 2>/dev/null
            fi
            # helper processes, not in-process modules: their absence is the chain breaking (msclassic's
            # "helper absent, its log frozen"), their presence alongside a dying client is a different failure
            aes=$(game_pids '\.aes' | grep -c .)
            # cs_age: seconds since the client last rendered the character-select portrait. A fresh portrait
            # while g_peers still holds the game endpoint means the client left the world on its own (logout,
            # character switch) - the case a revocation must not be mistaken for, and the one that ended the
            # 4h49m run of 2026-12-07 (portrait 00:51:54 with all five peers still ESTAB, process gone by 00:52:10).
            cs=''
            (( ${#cs_dirs[@]} )) &&
                cs=$(find "${cs_dirs[@]}" -maxdepth 1 -type f -size 98304c -name '*.tmp' -printf '%T@\n' 2>/dev/null |
                     sort -rn | head -1 | cut -d. -f1)
            csage=-1; [[ -n $cs ]] && csage=$(( $(date +%s) - cs ))
            # The spike counters. DXVK rebuilds the whole 1920x1080x3 swapchain every time the presentation
            # surface turns VK_SUBOPTIMAL, and each rebuild is a visible hitch: the 2026-12-07 session logged 57
            # of them in its first 30 min, one per ~30 s, each followed by a D3D9DeviceEx::ResetSwapChain. The
            # session.log is append-per-game-folder, so both counts are cumulative for the file: read the delta
            # between rows, not the value. gpu_mhz/gpu_util beside them separates a presentation stall from an
            # idle-clock ramp (measured 405-915 MHz of a 2100 MHz ceiling while capped at 60 fps).
            subopt=$(grep -c 'VK_SUBOPTIMAL_KHR, recreating swapchain' "$LOG" 2>/dev/null)
            dreset=$(grep -c 'D3D9DeviceEx::ResetSwapChain' "$LOG" 2>/dev/null)
            read -r gutil gmhz gvram gvramt ggtt ggttt gtemp gpower < <(gpu_metrics)
            subopt=${subopt:-0} dreset=${dreset:-0} gmhz=${gmhz:-0} gutil=${gutil:-0}
            gvram=${gvram:-0} ggtt=${ggtt:-0} gtemp=${gtemp:-0}
            # Swap side of the same question: Pop's zram is this box's primary swap (20 G, priority 1000, zstd)
            # and cold program pages get compressed into RAM rather than dropped, so they only come back on
            # demand -- pgmajflt counts those demand faults, swap_mb how much is parked. Both are
            # cumulative/system-wide, so read row deltas, and swappiness is whatever the running host has (it has
            # measured 180 from an earlier tune and 10 from the boot default; the game is not what fills it --
            # client.exe held 0 MB swapped while cosmic-comp held 159 MB and Xwayland 77 MB, and majflt moved 0
            # over 5 min of play, so parked pages are not by themselves a stall source).
            majflt=$(awk '/^pgmajfault/{print $2}' /proc/vmstat 2>/dev/null)
            swap_mb=$(awk '/^SwapTotal/{t=$2}/^SwapFree/{f=$2}END{print int((t-f)/1024)}' /proc/meminfo 2>/dev/null)
            majflt=${majflt:-0} swap_mb=${swap_mb:-0}
            # Memory/clock columns for the Deck question: available RAM, zram compressed size, client RSS and
            # swap, GPU VRAM/GTT, GPU temperature, average CPU GHz, and the kernel's memory-pressure stall
            # share (PSI avg10). All read-only and cheap; PSI is cumulative only in "total", avg10 is live.
            memavail=$(mem_avail_mb); memavail=${memavail:-0}
            zrammb=$(zram_used_mb); zrammb=${zrammb:-0}
            cghz=$(cpu_ghz); cghz=${cghz:-0}
            psis=$(psi_mem_some); psis=${psis:-0}
            # GPU fault counters, same cumulative caveat as the swap counters: read the delta between rows.
            xidn=$(wc -l <"$out-xid.txt" 2>/dev/null); xidn=${xidn:-0}
            dlost=$(grep -c 'VK_ERROR_DEVICE_LOST\|Exception on CS thread' "$LOG" 2>/dev/null); dlost=${dlost:-0}
            # CPU as cores busy over the interval, not as accumulated ticks. The question a launcher frozen at
            # 0.2 fps asks is "still working, or stuck", and a sum of per-process utime+stime cannot answer it:
            # that number is dominated by processes that were already old when the sample began (wineserver
            # alone carries the whole session). The delta over the interval divided by the interval is what top
            # calls CPU%, and a stuck process pair reads 0.00 while a compiling or spinning one reads >1.
            ticks=$(for p in $pids; do awk '{s+=$14+$15} END{print s+0}' "/proc/$p/stat" 2>/dev/null; done |
                    awk '{s+=$1} END{print s+0}')
            if [[ -n $pticks ]]; then
                dt=$(( ${ticks:-0} - pticks )); (( dt < 0 )) && dt=0   # pids turning over shed their whole lifetime
                cores=$(awk -v d="$dt" -v i="$interval" -v hz="$hz" 'BEGIN{printf "%.2f", d/(i*hz)}')
            else cores=0; fi
            pticks=${ticks:-0}
            printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' "$(date +%s)" "$(( $(date +%s) - w_start ))" \
                "$([[ -n $w_game ]] && echo "$(( $(date +%s) - w_game ))" || echo -1)" \
                "$(printf '%s\n' $pids | wc -l)" "$(launcher_window && echo 1 || echo 0)" \
                "$g" "$(game_pids "$LAUNCHER_ROLE" | grep -c .)" \
                "$acbytes" "$(ngs_running && echo 1 || echo 0)" \
                "$([[ -n $(other_sessions) ]] && echo 1 || echo 0)" \
                "$bcmods" "$gthreads" "$gtcp" "$gsocks" "$aes" "$gpeers" "$gsurf" "$csage" \
                "$subopt" "$dreset" "$gmhz" "$gutil" "$majflt" "$swap_mb" "$cores" "$xidn" "$dlost" \
                "$client_rss" "$client_swap" "$memavail" "$zrammb" "$gvram" "$ggtt" "$gtemp" "$cghz" "$psis" >>"$out.csv"
            if (( gprev > 0 && g == 0 )); then          # the game client just died: that is the kick
                w_game_end=$(date +%s); snaps=$((snaps + 1))
                ngs_snapshot "$out-$snaps"
                last_census "$out-$snaps"
                echo "game client gone at $(date +%H:%M:%S) after $(( w_game_end - w_game ))s of play -> logs/$out-$snaps.txt"
                echo "  launcher still up ($(game_pids "$LAUNCHER_ROLE" | grep -c .) processes): keep watching for a re-entry"
                w_game=''
            fi
            gprev=$g
        done
        # Say out loud when the census recorded nothing, the same reason.
        rows=$(wc -l < "$out.csv" 2>/dev/null); rows=$(( ${rows:-1} - 1 ))
        if (( rows == 0 )); then
            echo " note: 0 rows in $(( $(date +%s) - w_t0 ))s -- nothing ever had WINEPREFIX=$PREFIX."
            echo "  $out-sockets.txt is machine-wide, so it does hold whatever session ran; point the next"
            echo "  census at that game dir with MABI_GAMEDIR=<dir>."
        else
            echo "  $rows rows in $(( $(date +%s) - w_t0 ))s"
        fi
        kill "$sockpid" "$xidpid" 2>/dev/null
        echo "ended: $(ls "$out.csv" "$out"-*.txt 2>/dev/null | tr '\n' ' ')"
        ;;

    probe)
        # Machine-readable state, for main/ui/cgi-bin/mabi-api.sh. The web interface must not
        # re-derive any of this (that is how a UI and a CLI end up disagreeing), so the numbers come
        # from here, next to the human report. Tab separates a path from its size.
        # One probe at a time. The page polls every few seconds, so a probe that is slow adds a second full
        # set of Wine clients on top of the first, and they queue behind each other. A poll that finds the
        # lock already held answers `probe=busy` and exits: the page keeps the numbers it already painted
        # instead of stacking processes or blanking the panel.
        exec 8>"$PREFIX/.mabi-probe.lock" 2>/dev/null
        flock -n 8 || { echo 'probe=busy'; exit 0; }
        ld=${EXE%/*}
        gi=$(client_dir)
        st=missing
        [[ -f $EXE ]] && st=bootstrap
        [[ -f $ld/bin/nexon_client/nexon_client.exe ]] && st=launcher
        [[ -f $gi/appdata/Client.exe ]] && st=ready
        printf 'state=%s\n' "$st"
        printf 'prefix=%s\t%s\n' "$PREFIX" "$(du -sh "$PREFIX" 2>/dev/null | cut -f1)"
        printf 'launcher=%s\t%s files\n' "$ld" "$(find "$ld" -type f 2>/dev/null | wc -l)"
        read -r p_out p_res p_hz < <(host_mode) || true
        printf 'display=%s %s @ %s Hz\n' "${p_out:-output}" "${p_res:-unknown}" "${p_hz:-?}"
        # The page's resolution control needs the two numbers it can write; `display` above spells the same thing
        # out in a sentence for a person reading the terminal.
        [[ -n $p_res ]] && printf 'panelwh=%s\nlowwh=%s\n' "$p_res" "$(low_mode 2>/dev/null)"
        printf 'client=%s\t%s\n' "$gi" "$(du -sh "$gi" 2>/dev/null | cut -f1)"
        printf 'wine=%s\n' "$("$WINE" --version 2>/dev/null)"
        printf 'winebuild=%s\n' "${RUNNER##*/}"
        printf 'gpupin=%s\n' "$([[ $GPU_BUILD == "$RUNNER" ]] && echo same-as-wine || echo "${GPU_BUILD##*/}")"
        printf 'dxvk=%s\n' "$(sed -n 's/.* dxvk (\(.*\))/\1/p' "$GPU_BUILD/files/lib/wine/dxvk/version" 2>/dev/null)"
        printf 'ntsync=%s\n' "$([[ -e /dev/ntsync ]] && echo present || echo absent)"
        printf 'pids=%s\n' "$(game_pids | tr '\n' ' ')"
        printf 'pidsnote=%s\n' "$(wedged_summary)"
        rd=$(redist_state); printf 'redist=%s\n' "$rd"
        printf 'trees=%s\n' "$(tree_drift)"
        printf 'other=%s\n' "$(other_sessions)"
        ngs_installed && printf 'ngs=%s\n' "$(ngs_running && echo running || echo stopped)" || printf 'ngs=none\n'
        printf 'gpu=%s\n' "$(gpu_probe_line)"
        # GPU fault state in three keys. The window is one hour, not the whole boot: a whole-boot kernel read
        # costs 2.3 s on this box (78 125 kernel lines, measured 2026-12-13) and the page polls every few
        # seconds, while the same query narrowed to an hour costs 0.10 s -- and both counters below share one
        # memoized read. `status` and `diagnose` keep the whole-boot figure. gpuguard writes the marker file
        # empty, so faultmark= is usually empty even when the marker exists: the file's existence is the fact,
        # and `diagnose` prints its mtime.
        printf 'gpufaults=%s\n' "$(gpu_fault_count 3600)"
        printf 'gpuswap=%s\n' "$(gpu_swap_pressure 3600)"
        printf 'faultmark=%s\n' "$(sed -n '1p' "$GAMEDIR/logs/gpu-fault" 2>/dev/null)"
        printf 'd3d9=%s\n' "$(dxvk_stale && echo 'not the pinned build' || echo 'pinned DXVK, md5 match')"
        printf 'd3dx9=%s\n' "$(game_dll_stale && echo 'not the client copy' || echo 'client copy, native')"
        printf 'hostpaths=%s\n' "$(host_path_count)"
        # The machine this prefix answers as, and the machines the page can offer instead. The list comes from
        # core so the dropdown cannot drift from what `identity use` actually accepts.
        printf 'identity=%s\n' "$(ident_get COMPUTERNAME)"
        printf 'identprofile=%s\n' "$(ident_profile)"
        printf 'identities=%s\n' "$(profile_names | tr '\n' ' ')"
        # The compliance state as three cheap facts: what the runner's binaries carry, how many items are open,
        # and what they are. `light` because this answers on the page's poll every few seconds -- the check that
        # has to ask Wine a question stays in `hardening` and in the pre-launch gate, where one regq is nothing.
        printf 'hardlvl=%s\n' "$(runner_level)"
        hb=$(hardening_blockers light)
        printf 'hardblocks=%s\n' "$(grep -c . <<<"$hb")"
        [[ -n $hb ]] && printf 'hardwhy=%s\n' "$(sed 's/ | fix: .*//' <<<"$hb" | tr '\n' ';')"
        printf 'hardlast=%s\n' "$(tail -1 "$GAMEDIR/logs/hardening.log" 2>/dev/null)"
        export_toggles >/dev/null
        printf 'cap=%s\n' "$(read_cfg | sed -n 's/.*dxvk.maxFrameRate = \([0-9]*\).*/\1/p')"
        # probe answers in the vocabulary the toggles take, not the raw DXVK string: the page's FPS-overlay
        # dropdown holds on|graph|full|off, so mapping `dxvk.hud` back to the token that wrote it is what makes
        # the dropdown show the current choice instead of an empty one (no key at all = off). `status` still
        # prints the whole env line, so the raw string stays visible there.
        hudtok=$(read_cfg)
        case $hudtok in
          *'dxvk.hud = '*devinfo*)   hudtok=full ;;
          *'dxvk.hud = '*frametimes*) hudtok=graph ;;
          *'dxvk.hud = '*)           hudtok=on ;;
          *)                         hudtok=off ;;
        esac
        printf 'hud=%s\n' "$hudtok"
        # ...and the GPU-identity switch in the token its own subcommand takes, read back from the two config
        # keys it writes: absent means DXVK's Auto, which is what `default` chose.
        gpumode=$(read_cfg)
        case $gpumode in
          *'hideNvidiaGpu = True'*)  gpumode=hide ;;
          *'hideNvidiaGpu = False'*) gpumode=show ;;
          *)                         gpumode=default ;;
        esac
        printf 'gpumode=%s\n' "$gpumode"
        printf 'dlloverrides=%s\n' "${MABI_DLLOVERRIDES:-}"
        printf 'oneoff=%s\n' "$(env_oneoff)"
        ;;

    hardening)
        # Everything the compliance question needs in one place: the patch level read out of the binaries, what
        # this prefix answers for the machine, and a fix line per open item (2026-12-13: an unpatched dll slipped
        # into this box's runner copy and only `identity show` ever noticed, so the fact now has its own command).
        hardening_show
        ;;
    diagnose)
        # The blank-login / won't-paint report. Read-only: nothing here starts Wine, and the kernel-journal
        # counters run unbounded because this is a person reading a report, not the panel polling.
        [[ -f $PREFIX/system.reg ]] || die "no prefix at $PREFIX -- run core/install_mabi_debian.sh"
        diagnose_report
        exit $?
        ;;
    kick)
        # Reconstruct a finished session from its artifacts; SECONDS is how far back to look.
        kick_report "${2:-}"
        ;;
    bundle)
        # diagnose + kick + state + logs + versions into logs/mabi-report-*.tar.gz, hives and client files
        # excluded -- the thing to attach when someone asks "what does my box say".
        [[ -f $PREFIX/system.reg ]] || die "no prefix at $PREFIX -- run core/install_mabi_debian.sh"
        bundle_write
        ;;
    update)
        # "Am I on the current build?" -- cached, so the page's button and a terminal both answer without
        # spending a GitHub request every time. --force re-asks.
        update_check "${2:-}"
        ;;
    status)
        echo "wine        : $WINE"
        echo "  version   : $("$WINE" --version 2>/dev/null)"
        echo "  dxvk      : $(cat "$GPU_BUILD/files/lib/wine/dxvk/version" 2>/dev/null)$([[ $GPU_BUILD == "$RUNNER" ]] || echo "  (pinned from ${GPU_BUILD##*/})")"
        echo "  ntsync    : $([[ -e /dev/ntsync ]] && echo '/dev/ntsync present' || echo 'absent -- Wine falls back to esync/fsync')"
        if [[ -x $WT ]]; then echo "  winetricks: ${WT} ($("$WT" --version 2>/dev/null | head -1))"
        else echo "  winetricks: $RUNNER has none (vanilla builds carry no protonfixes/); the VC++ dlls come from the build itself, and core/fetch_directx.sh fetches an upstream winetricks when a verb is needed"
        fi
        if prereq_sealed; then
            echo "prereq      : sealed (both registry views) -- PLAY skips the launcher's DirectX / VC++ install scripts, which cannot finish under Wine"
        elif [[ -d $(client_dir) ]]; then
            echo "prereq      : $(prereq_present)/$(prereq_keys | wc -l) dependency keys -- PLAY opens 'Installing DirectX End User Runtime...' and the VC++ 2010 script; '$(self_cmd) prereq' seals them"
        fi
        rd=$(redist_state)
        [[ $rd = none ]] || echo "redist      : launcher redist step $rd -- cancel that window in the launcher; it cannot finish under Wine (no inseng RegisterInstallEngineCallback). 'prereq' closes the gate, 'directx --check' shows what this prefix holds, 'directx' places it from Microsoft's own package"
        echo "dll trees   : $(tree_drift) in system32/syswow64 -- a healthy prefix is mostly links into $RUNNER"
        echo "prefix      : $PREFIX ($(du -sh "$PREFIX" 2>/dev/null | cut -f1))"
        o=$(env_oneoff); [[ -n $o ]] && echo "one-off     : $o (from the environment, nothing saved)"
        gi=$(client_dir)
        echo "game install: $gi ($(du -sh "$gi" 2>/dev/null | cut -f1))"
        ld=${EXE%/*}
        if [[ -f $ld/bin/nexon_client/nexon_client.exe ]]; then
            echo "launcher    : $ld ($(find "$ld" -type f 2>/dev/null | wc -l) files, $(du -sh "$ld" 2>/dev/null | cut -f1))"
        elif [[ -f $EXE ]]; then
            # NSIS lays down nexon_launcher.exe + Uninstall.exe and nothing else; the launcher fetches
            # its own bin/ (runtime, nexon_client, ~250 MB) the first time it runs.
            echo "launcher    : bootstrap in $ld ($(find "$ld" -type f 2>/dev/null | wc -l) files) -- first run downloads bin/ inside Nexon's own updater window; the verified prefix ends at 308 files / 267 MB"
        else
            echo "launcher    : not installed"
        fi
        echo "game procs  : $(game_pids | tr '\n' ' ')"
        echo "NGS service : $(ngs_installed && (ngs_running && echo "running (pid $(pgrep -x NGService.exe | tr '\n' ' '))" || echo "not running (BlackCipher runs without it)") || echo 'not installed -- Nexon own installer registers it when the game installs, nothing here ships or owes it')"
        other=$(other_sessions)
        [[ -z $other ]] || echo "other prefix: $other"
        echo "gpu         : $(gpu_status_line)"
        echo "memory      : $(mem_avail_mb) MiB available of $(mem_total_mb) MiB; swap $(swap_used_mb) MiB, zram $(zram_used_mb) MiB; PSI mem some avg10 $(psi_mem_some)${DECK_MODEL:+  ($DECK_MODEL unified memory)}"
        # Which adapter DXVK actually built its device on, and what the GPU did about it. Both lines carry a
        # verdict, so both have to name their evidence: the adapter comes from DXVK's `Creating device:` and not
        # from the tail of `Found device:` (that misread called a working GTX 860M "CPU-rendered, the game will
        # not run"), and the fault line is the kernel's Xid count against DXVK's own DEVICE_LOST reaction --
        # which is how a driver fault stops being mistaken for a Nexon kick.
        dev=$(dxvk_device)
        if [[ -n $dev ]]; then
          echo "dxvk device : $dev"
          if [[ $dev == *llvmpipe* || $dev == *lavapipe* || $dev == *swiftshader* || $dev == *softpipe* ]]; then
            echo "            : CPU-rendered - the GPU's own Vulkan ICD is missing or was skipped; expect this to be unplayable"
          fi
        else
          echo "dxvk device : nothing in $(basename "$LOG") yet -- play once, or read the live list with vulkaninfo --summary"
        fi
        read -r xid devlost < <(gpu_fault_count)
        if [[ $xid != 0 || $devlost != 0 ]]; then
            echo "gpu faults  : kernel GPU fault lines (Xid/amdgpu) $xid this boot, DEVICE_LOST/CS-thread $devlost in $(basename "$LOG")"
            echo "            : a GPU fault is a driver problem, not Nexon -- journalctl -k -b 0 | grep -Ei 'Xid|amdgpu' names the pid and the comm"
        else
            echo "gpu faults  : none this boot (0 kernel GPU fault lines, 0 DEVICE_LOST in $(basename "$LOG"))"
        fi
        # What DXGI actually answered for the adapter, and how much swapchain churn the session went through.
        # Measured 2026-12-11 with core/probe/dxgiinfo*.exe: DXVK's default hides the NVIDIA ids here
        # (0x1002:0x73df) while the adapter *name* still reads `NVIDIA GeForce RTX 2070 with Max-Q Design`, so
        # the two lines below can contradict each other on purpose -- that is what the box answers, not what it
        # should. Probe it without playing with 'gpucheck'.
        id=$(gpu_identity_answer)
        case $id in
          hidden*) echo "gpu identity: DXGI answered $id for the adapter, while the name in $(basename "$LOG") still names the real card" ;;
          real)    echo "gpu identity: DXGI answered with the real card, nothing hidden" ;;
          *)       echo "gpu identity: nothing in $(basename "$LOG") yet -- play once, or '${0##*/} gpucheck' without playing" ;;
        esac
        read -r swap edid < <(gpu_swap_pressure)
        if [[ $swap != 0 || $edid != 0 ]]; then
            echo "gpu churn   : swapchain recreate + ResetSwapChain $swap in $(basename "$LOG"), EDID complaints $edid this boot"
            echo "            : a display that keeps renegotiating its mode recreates the swapchain, which is where the 2026-12-11 shader fault appeared -- journalctl -k -b 0 | grep -i edid"
        fi
        read -r dout dres dhz < <(host_mode) || true
        if [[ -n $dres ]]; then
            capv=$(cap_now)
            echo "display   : ${dout:-output} $dres @ ${dhz:-refresh unknown} Hz; frame cap is ${capv:-uncapped}"
            if [[ -n $dhz ]]; then
                want=$(round_hz "$dhz")
                [[ $(cap_now) == "$want" ]] ||
                    echo "          : the panel runs $dhz Hz and the cap is not $want -- '${0##*/} cap auto' matches it"
            fi
        else
            echo "display   : no connected output with a mode in xrandr or /sys/class/drm -- '${0##*/} display probe' asks inside the prefix"
        fi
        # The engine runs its logic on one thread, so the clock that core gets is part of the
        # setup, not a detail: the stalls measured here were main-thread work overrunning the
        # frame budget, and EPP moves that clock (+6% single-core measured on this box).
        # amd-pstate and some laptop drivers expose cpufreq under policy0/ instead of cpu0/, and a VM or a
        # container exposes it nowhere: an empty field there reads like a broken setup instead of an unknown one.
        gov=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null ||
              cat /sys/devices/system/cpu/cpufreq/policy0/scaling_governor 2>/dev/null)
        epp=$(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference 2>/dev/null ||
              cat /sys/devices/system/cpu/cpufreq/policy0/energy_performance_preference 2>/dev/null)
        cmax=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq 2>/dev/null ||
              cat /sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq 2>/dev/null)
        echo "cpu         : ${gov:-no cpufreq sysfs on this box} governor, EPP ${epp:-n/a}, max $(awk -v m="${cmax:-0}" 'BEGIN{printf "%.2f GHz", m/1e6}'), now $(cpu_ghz) GHz, $(cpu_temp_c) C"
        if [[ -x /usr/bin/system76-power && $epp != performance ]]; then
            echo "cpu boost   : $(/usr/bin/system76-power profile 2>/dev/null | head -1) -- this daemon reverts sysfs EPP writes; 'sudo system76-power profile performance' is the persistent way to raise the clock"
        fi
        if [[ $GPU_BUILD == "$RUNNER" ]]; then
            echo "gpu dlls from: $GPU_BUILD (the wine build itself)"
        else
            echo "gpu dlls from: $GPU_BUILD -- pinned; wine runs $RUNNER  (gpupin follow puts them back on the wine build)"
        fi
        if dxvk_stale; then
            echo "d3d9 in use : NOT $GPU_BUILD's DXVK build in both arch trees -- '$0 play' re-pins system32 and syswow64 before launching"
        else
            echo "d3d9 in use : DXVK $(stat -c%s "$PREFIX/drive_c/windows/system32/d3d9.dll") bytes 64-bit / $(stat -c%s "$PREFIX/drive_c/windows/syswow64/d3d9.dll") bytes 32-bit, md5-matches $GPU_BUILD (pinned native: $DXVK_DLLS)"
        fi
        if game_dll_stale; then
            echo "d3dx9_43    : NOT the client's own copy in system32 -- '$0 play' places it and pins it native"
        else
            echo "d3dx9_43    : $(stat -c%s "$PREFIX/drive_c/windows/system32/d3dx9_43.dll") bytes, the client's own Windows copy, pinned native (Wine's builtin would drag wined3d into the game)"
        fi
        echo "dll overrides: $(dll_overrides)"
        [[ -z ${MABI_DLLOVERRIDES:-} ]] ||
            echo "dll overrides+: $MABI_DLLOVERRIDES   (merged into the line above)"
        if runtime_stale; then
            echo "ucrtbase    : NOT $RUNNER's copy -- '$0 play' re-pins it, the way Proton keeps a prefix"
        else
            echo "ucrtbase    : $RUNNER's copy, md5-matches (re-pinned after any winetricks vcrun*)"
        fi
        echo "prefix fonts: $(ls "$PREFIX/drive_c/windows/Fonts" 2>/dev/null | wc -l) entries in drive_c/windows/Fonts"
        ftab=$(regq 'HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts')
        echo "font table  : $(grep -c 'REG_' <<<"$ftab") values under HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts, $(grep -cF '??\unix\' <<<"$ftab") of them naming this host's font files (the page paints only when they name C:\windows\Fonts)"
        echo "host paths  : $(host_path_count) registry values name this host's filesystem; $(host_path_entries | wc -l) of those are the font-table and Windows Installer entries that '$0 scrub' (or play) moves onto C:, the rest are other keys that scrub leaves alone on purpose"
        geph=$(guest_env_host_paths)
        echo "guest env   : ${geph:-none} -- Wine puts these in every process's environment with host paths in them, and they are not removable (loader.c reads WINESYSTEMDLLPATH back out of that block); the line above counts registry values only"
        export_toggles >/dev/null
        env | grep -E '^(DXVK|PROTON)_' | sort | sed 's/^/  /'
        if gpu_pin_gate; then
            echo "  gpu pin   : applied on this box -> $(gpu_pin_list)"
        else
            echo "  gpu pin   : not applied here (no /dev/nvidiactl, no libGLX_nvidia) -- no vendor filter set, Vulkan answers for the GPU directly"
        fi
        echo "            : VK_LOADER_LAYERS_DISABLE='~implicit~' and VK_LOADER_DRIVERS_SELECT go on the Wine process itself: the Vulkan loader reads the inherited Unix environment, not the guest block, so they are live even though 'wine cmd /c set' never lists them"
        echo "  toggles   : $([[ -f $ENVF ]] && tr '\n' ' ' <"$ENVF" || echo '(none yet -- hud/cap write them)')"
        identity_show
        ;;

    runner)
        # Listing shows every build on the box with the DXVK/vkd3d each one would pin; picking one saves
        # the choice and re-pins this prefix to that build's copies in the same step. `--list` answers in
        # tab-separated fields for the web picker, so the window and the terminal list the same set.
        built=$(cat "$PREFIX/.mabi-runner" 2>/dev/null)
        if [[ ${2:-} == --default ]]; then
            printf '%s\n' "$RUNNER_DEFAULT"
            exit 0
        fi
        if [[ ${2:-} == --list ]]; then
            for name in $(build_names); do
                b="$RUNNERS/$name"
                printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$("$b/files/bin/wine" --version 2>/dev/null)" \
                    "$(dxvk_ver "$b")" "$(vkd3d_ver "$b")" \
                    "$([[ $name == "${RUNNER##*/}" ]] && echo 1 || echo 0)" \
                    "$([[ $name == "${built##*/}" ]] && echo 1 || echo 0)"
            done
            exit 0
        fi
        if [[ -z ${2:-} ]]; then
            echo "in use    : $RUNNER ($("$WINE" --version 2>/dev/null))"
            echo "            DXVK $(dxvk_ver "$RUNNER") / vkd3d-proton $(vkd3d_ver "$RUNNER") are what this build would pin"
            echo "gpu dlls  : $GPU_BUILD$([[ $GPU_BUILD == "$RUNNER" ]] || echo '  (pinned here; gpupin follow re-unifies)')"
            echo "saved     : runner=$(setting_get RUNNER)  gpu=$(setting_get GPUBUILD)"
            echo "built by  : ${built:-nothing recorded for this prefix}"
            echo "installed under $RUNNERS:"
            for name in $(build_names); do
                b="$RUNNERS/$name"; dx=$(dxvk_ver "$b"); vk=$(vkd3d_ver "$b")
                printf '  %-28s %-24s DXVK %-22s vkd3d-proton %-26s%s%s\n' "$name" \
                    "$("$b/files/bin/wine" --version 2>/dev/null)" "${dx:-?}" "${vk:-?}" \
                    "$([[ $name == "${RUNNER##*/}" ]] && printf '  <= in use')" \
                    "$([[ $name == "${built##*/}" ]] && printf '  (built this prefix)')"
            done
            echo "pick one  : ${0##*/} runner NAME|PATH   (bare NAME resolves under $RUNNERS)"
            echo "one-off   : MABI_RUNNER=NAME ${0##*/} play  (nothing saved -- the A/B route)"
            exit 0
        fi
        want=${2/#\~/"$HOME"}; [[ $want == /* ]] || want="$RUNNERS/$want"
        [[ -x $want/files/bin/wine ]] ||
            die "no wine build at $want -- installed: $(build_names | tr '\n' ' ')"
        # Overwriting a d3d dll a running process has already mapped is how a session dies of a segfault
        # instead of of the anti-cheat, so a switch needs the session down first. game_pids covers the
        # launcher, the client, XaliA, the NGS broker and the .aes helpers.
        pids=$(game_pids)
        [[ -z $pids ]] ||
            die "this prefix has a session up (pid $(tr '\n' ' ' <<<"$pids")) -- '${0##*/} stop' before switching builds"
        setting_set RUNNER "$want" || die "cannot write $SETTINGF"
        # The prefix's own record moves with the choice too: it is what the web api reads and what the next
        # install inherits, so leaving it naming the old build would let a repair undo this switch.
        [[ -f $PREFIX/system.reg ]] && printf '%s\n' "$want" >"$PREFIX/.mabi-runner"
        RUNNER=$want; WINE="$RUNNER/files/bin/wine"; WINESERVER="$RUNNER/files/bin/wineserver"
        WT="$RUNNER/protonfixes/winetricks"
        echo "saved RUNNER=$want in $SETTINGF  ($("$WINE" --version 2>/dev/null))"
        if [[ ! -f $PREFIX/system.reg ]]; then
            echo "no prefix at $PREFIX yet -- nothing to re-pin; install_mabi_debian.sh will use this build"
        elif [[ -z $(d3d_dlls) ]]; then
            # A bare wine build can drive the prefix, but then the d3d set stays the *previous* build's
            # copies, and a prefix left on Wine's builtin d3d9/dxgi never paints a launcher window
            # (core/README.md, d3d pins). Saying so beats reporting a switch that did not happen.
            echo "warning: ${want##*/} ships no DXVK d3d dlls -- the prefix keeps the previous build's copies"
            echo "         (a prefix on Wine's builtins is a known launcher-window killer); pick a Proton"
            echo "         build, or put a DXVK set in this one yourself"
        else
            link_dxvk; link_runtime
            echo "re-pinned $PREFIX to ${want##*/}: DXVK's d3d set (both arch trees) + the VC++ runtime set"
        fi
        dv=$(dxvk_ver); vv=$(vkd3d_ver)
        echo "it pins   : DXVK ${dv:-none} / vkd3d-proton ${vv:-none}"
        echo "next '${0##*/} play' runs ${want##*/}"
        ;;

    gpuguard)
        # Containment for a GPU fault, without root: the box's own guard was
        # `timeout 1500 journalctl -b 0 -k -f | grep --line-buffered -m1 'NVRM: Xid' && start_mabi.sh stop`, and
        # what it was waiting for was a wedged client holding VRAM until the desktop died. The session log
        # carries DXVK's `Command submission failed: VK_ERROR_DEVICE_LOST` for the same event, so watching that
        # gives the same stop with no privileges. Exits when the last game process is gone.
        # One signature deliberately NOT matched here: `[drm:nv_drm_semsurf_fence_wait_ioctl] *ERROR* Attempt to
        # wait on invalid sync FD: -24` and its `Failed to create sync file from fence` companion. The box logged
        # both with no Xid and no VK_ERROR_DEVICE_LOST in a session that kept playing and kept its desktop up, so
        # they are correlated with a fault, not proof of one. Matching them would stop good sessions.
        log="$GAMEDIR/logs/session.log"
        off=0
        while :; do
            if [[ -f $log ]]; then
                size=$(stat -c '%s' "$log" 2>/dev/null || echo 0)
                (( size < off )) && off=0                    # rotated or truncated between polls
                if (( size > off )); then
                    # Only bytes written since the last poll: re-grepping the whole file every 2 s grows with
                    # session length, which is avoidable CPU on a Steam Deck's four cores.
                    seg=$(tail -c "+$((off + 1))" "$log" 2>/dev/null | head -c "$((size - off))")
                    off=$size
                    case $seg in
                        *VK_ERROR_DEVICE_LOST*)
                            printf '%s VK_ERROR_DEVICE_LOST in %s -- stopping the client before it wedges the desktop\n' \
                                "$(date '+%F %T')" "$log"
                            wedged_note "$(game_pids | tr '\n' ' ')"
                            : >"$GAMEDIR/logs/gpu-fault"
                            "$0" stop
                            exit 0 ;;
                    esac
                fi
            fi
            [[ -n $(game_pids) ]] || exit 0
            sleep 2
        done
        ;;

    gpu)
        # The GPU-identity hypothesis stays as a switch because it is one config line, but it is measured now.
        # Both boxes that ran the probe disagree with the older note here, and agree with each other: with the
        # environment scrubbed, DXVK's **Auto does hide** the NVIDIA ids. This box (RTX 2070 MaxQ,
        # wine-12.0rc1-h3, DXVK v3.2-11-ga541938e3-GE, DXVK_CONFIG carrying only hud / maxFrameRate /
        # maxFrameLatency) prints `DXGI: Hiding actual GPU, reporting: vendor ID: 0x1002 / device ID: 0x73df`,
        # and the GM107M box logged the same with no hideNvidiaGpu key anywhere in ~/Games. The 2026-12-03 note
        # that Auto does not hide came from a state with no config line in force at all. What the fake does NOT
        # change is the adapter description (still the real card's name) or the memory figures: the probe answers
        # dedicated video 8160 MiB in the 64-bit view and 3072 MiB in the 32-bit view, both this card's numbers,
        # so no game is being told it has DXVK's fake card's 24 GiB. Read the answer back with
        # '${0##*/} gpucheck [SECS]'; it needs DXVK's info log level, and an inherited DXVK_LOG_LEVEL=error
        # silences those lines entirely.
        # That agreement across two different chips (TU106 and GM107M) is the point: whether the Auto rule hides
        # is a property of the DXVK build and driver in force, not of the card, so what a user sees in
        # `Found device:` and what the game is told cannot be predicted from the GPU model alone.
        CFG=$(read_cfg)
        case ${2:-show} in
            show)    cfg_set dxgi.hideNvidiaGpu "False"; cfg_set d3d9.hideNvidiaGpu "False" ;;
            hide)    cfg_set dxgi.hideNvidiaGpu "True";  cfg_set d3d9.hideNvidiaGpu "True"  ;;
            default) cfg_set dxgi.hideNvidiaGpu "__unset__"; cfg_set d3d9.hideNvidiaGpu "__unset__" ;;
            *)       die "gpu takes show|hide|default" ;;
        esac
        write_cfg "$CFG"
        echo "DXVK_CONFIG now: $(read_cfg)"
        echo "verify it with: ${0##*/} gpucheck"
        ;;

    gpucheck)
        # Answer the gpu A/B, and the memory question sitting next to it, without spending a game session on it.
        # Two probes per bitness: core/probe/dxgiinfo{64,32}.exe asks DXGI -- the path the launcher's own Chromium
        # GPU process uses -- and core/probe/d3d9info{64,32}.exe asks Direct3D 9, the path Client.exe uses. The
        # 32-bit pair is the one that matters, because Client.exe is PE32, and hideNvidiaGpu is live at both
        # levels -- DXVK's Auto default hides only at the DXGI level, while gpu hide sets both. xalia.exe used to
        # be the probe, which needed a wine build shipping one (the
        # published wine-12.0rc1-h3/h4 builds do not) and could only ever show DXVK's own header lines, never the
        # answer the application is handed. Nothing here writes to the prefix.
        pids=$(game_pids)
        [[ -z $pids ]] ||
            die "this prefix has a session up (pid $(tr '\n' ' ' <<<"$pids")) -- '${0##*/} stop' before probing"
        dir=${0%/*}/probe
        [[ -f $dir/dxgiinfo64.exe ]] || dir=$GAMEDIR/build/probe
        [[ -f $dir/dxgiinfo64.exe ]] ||
            die "no dxgiinfo64.exe under $dir -- build it with build/build-probes.sh (apt install gcc-mingw-w64-x86-64 gcc-mingw-w64-i686)"
        # Stopping has to go through the wineserver: `timeout wine` kills only the loader while the guest
        # process keeps running under the wineserver with its stderr buffer unflushed, which is how an earlier
        # version of this probe reported "no DXGI answer" for 45 s while it was enumerating adapters.
        for arch in 64 32; do
            for probe_name in dxgiinfo d3d9info; do
                exe=$dir/$probe_name$arch.exe
                [[ -f $exe ]] || continue
                out="$GAMEDIR/logs/gpucheck-$probe_name-$arch.log"
                wine_env env DXVK_LOG_LEVEL=info "$WINE" "$exe" >"$out" 2>&1 &
                probe=$!
                for (( t = 0; t < ${2:-30}; t++ )); do
                    grep -qE 'adapter [0-9]+:|adapters reported by D3D9|CreateDXGIFactory1 failed' "$out" 2>/dev/null && break
                    sleep 1
                done
                sleep 1
                kill "$probe" 2>/dev/null || true
                "$WINESERVER" -k >/dev/null 2>&1 || true
                wait "$probe" 2>/dev/null || true
                echo "== $arch-bit $probe_name -- config in force: $(read_cfg)"
                grep -E 'DXVK: v|Found device|Hiding actual GPU|vendor ID:|device ID:|adapter [0-9]+:|adapters reported|vendor 0x|dedicated video|desktop mode|@[0-9]+ |CreateDXGIFactory1 failed' \
                    "$out" | sed 's/^/  /'
                # Judged on the ids the probe was handed, not on whether DXVK logged a hide line: those header
                # lines can appear in either log, while what the application received is what the A/B is about.
                if ! gpu_pin_gate && grep -qE 'vendor (ID: )?0x(1002|8086)' "$out" && ! grep -qE 'vendor (ID: )?0x10de' "$out"; then
                    echo "  -> $probe_name answered with this box's own AMD/Intel adapter (no NVIDIA driver here, so there is no GPU id to hide)."
                elif grep -qE 'vendor (ID: )?0x(1002|8086)' "$out" && ! grep -qE 'vendor (ID: )?0x10de' "$out"; then
                    echo "  -> $probe_name was handed fake AMD/Intel ids at this level. The dedicated/shared figures"
                    echo "     above are still this card's real memory: the swap changes ids, not what a game sizes by."
                elif grep -qE 'adapter 0:|adapters reported by D3D9: [1-9]' "$out"; then
                    echo "  -> $probe_name answered with this box's own adapter; nothing hidden at this level"
                else
                    echo "  -> no adapter answer within ${2:-30}s (full log: logs/gpucheck-$probe_name-$arch.log)"
                fi
            done
        done
        # Measured 2026-12-11 in three states: the D3D9 answer Client.exe reads keeps this box's own ids
        # (0x10de:0x1f10, driver module nvd3dum.dll, real desktop mode) under DXVK's default and under gpu show,
        # and goes fake only when gpu hide also sets d3d9.hideNvidiaGpu = True. Say so when the two layers
        # disagree, instead of letting a reader conclude the game was told about another card.
        d9=$(sed -n 's/.*@1064  *vendor 0x\(....\) device 0x\(....\).*/\1:\2/p' "$GAMEDIR/logs/gpucheck-d3d9info-32.log" 2>/dev/null | head -1)
        dx=$(sed -n 's/.*vendor 0x\(....\)  *device 0x\(....\).*/\1:\2/p' "$GAMEDIR/logs/gpucheck-dxgiinfo-32.log" 2>/dev/null | head -1)
        if [[ -n $d9 && -n $dx && $d9 != $dx ]]; then
            echo "  note: the two API layers disagree -- DXGI answers $dx, the D3D9 path Client.exe reads answers $d9."
            echo "        gpu hide/show is DXGI-level here: it does not change the game's own adapter query."
        fi
        grep -q 'Hiding actual GPU' "$GAMEDIR/logs/gpucheck-dxgiinfo-32.log" 2>/dev/null && {
            echo "  note: the adapter NAME still names the real card while the DXGI ids are the fake pair. If you"
            echo "        want name and ids to agree at that level, '${0##*/} gpu show' is the coherent side of it."
        }
        ;;

    gpupin)
        # Freeze the GPU side (DXVK / vkd3d-proton / nvapi / icu) at one build while the wine build changes
        # underneath it. Without this, `runner dwproton-10.0-26-x86_64` silently downgrades the prefix to that
        # build's DXVK v2.7.1, and the wine-10 A/B then measures two things at once (report §6, §8).
        pids=$(game_pids)
        [[ -z $pids ]] ||
            die "this prefix has a session up (pid $(tr '\n' ' ' <<<"$pids")) -- '${0##*/} stop' before re-pinning"
        case ${2:-} in
            '')
                echo "gpu dlls from: $GPU_BUILD$([[ $GPU_BUILD == "$RUNNER" ]] && echo ' (the wine build itself)')"
                echo "             : a fresh install takes the d3d set from the wine build itself when it ships a DXVK" \
                     "(this project's published runner does); $GPU_DEFAULT only partners a build that ships none"
                echo "             : 'gpupin NAME' pins another build, 'gpupin default' that fresh-install choice, 'gpupin follow' the wine build"
                exit 0
                ;;
            default)
                # "default" is what a fresh install pins. The published runner carries its own DXVK / vkd3d /
                # nvapi / ICU set (install_mabi_debian.sh resolves the same way), so the wine build is the
                # answer whenever it ships one; GPU_DEFAULT only applies to a build that ships none.
                if [[ -d $RUNNER/files/lib/wine/dxvk ]]; then
                    setting_set GPUBUILD "$RUNNER"; GPU_BUILD=$RUNNER
                    echo "gpu dlls pinned to the wine build itself, which is what a fresh install gets: $GPU_BUILD"
                else
                    [[ -d $RUNNERS/$GPU_DEFAULT/files/lib/wine/dxvk ]] ||
                        die "$GPU_DEFAULT is not installed with a DXVK -- core/install_mabi_debian.sh --runner $GPU_DEFAULT, or pin another build with 'gpupin NAME'"
                    setting_set GPUBUILD "$RUNNERS/$GPU_DEFAULT"; GPU_BUILD=$RUNNERS/$GPU_DEFAULT
                    echo "gpu dlls pinned to $GPU_BUILD -- ${RUNNER##*/} ships no DXVK of its own"
                fi
                ;;
            follow)
                # A wine build with no DXVK of its own cannot "follow" itself: link_src finds nothing, so
                # d3d_dlls comes out empty, dxvk_stale has nothing to compare, and the prefix keeps whatever
                # is already in system32 -- which after a runner relink is Wine's builtin dxgi (wined3d).
                # Measured on the patched wine-12.0rc1, 2026-12-05: the launcher's window maps (1024x720),
                # wined3d's GL path answers "libEGL warning: pci id ... 10de:1f10, driver (null)" and "egl:
                # failed to create dri2 screen" over and over, and the login page never renders.
                [[ -d $RUNNER/files/lib/wine/dxvk ]] ||
                    die "$RUNNER ships no DXVK (no files/lib/wine/dxvk): following it leaves the prefix on Wine's builtin d3d, which does not render this launcher here. 'gpupin default' pairs it with $GPU_DEFAULT's DXVK."
                setting_set GPUBUILD "$RUNNER"
                GPU_BUILD=$RUNNER
                echo "gpu dlls come from the wine build again: $GPU_BUILD"
                ;;
            *)
                want=${2/#\~/"$HOME"}; [[ $want == /* ]] || want="$RUNNERS/$want"
                [[ -d $want/files/lib/wine/dxvk ]] ||
                    die "no DXVK under $want/files/lib/wine/dxvk -- a pin needs a build that ships one"
                setting_set GPUBUILD "$want"
                GPU_BUILD=$want
                echo "gpu dlls pinned to: $GPU_BUILD   (wine stays $RUNNER)"
                ;;
        esac
        [[ -f $PREFIX/system.reg ]] || { echo "no prefix at $PREFIX yet -- recorded for the next install"; exit 0; }
        # Same rule as RUNNER: the pairing is recorded on the prefix it applies to, not only in the box-wide
        # setting that another installation can overwrite.
        printf '%s\n' "$GPU_BUILD" >"$PREFIX/.mabi-gpu" 2>/dev/null
        link_dxvk
        echo "re-pinned : $(d3d_dlls)from $GPU_BUILD -- DXVK $(dxvk_ver) / vkd3d-proton $(vkd3d_ver)"
        echo "check     : '${0##*/} status' must now report the d3d set as a match for $GPU_BUILD"
        ;;

    hud)
        # DXVK 3.1.1 reads only scale= and opacity= for the HUD: the position is fixed
        # to the top-left, and frametimes draws its graph in the bottom-left.
        CFG=$(read_cfg)
        case ${2:-on} in
            on)    cfg_set dxvk.hud "fps" ;;
            graph) cfg_set dxvk.hud "fps,frametimes" ;;
            full)  cfg_set dxvk.hud "fps,frametimes,devinfo,api,latency,scale=1" ;;
            off)   cfg_set dxvk.hud "__unset__" ;;
            *)     die "hud takes on|graph|full|off" ;;
        esac
        write_cfg "$CFG"
        ;;

    cap)
        value=${2:-60}
        if [[ $value == auto ]]; then
            read -r out res hz < <(host_mode) || true
            src=host
            if [[ -z $hz ]]; then
                read -r res hz < <(probe_mode 32) || true
                src="the prefix's own D3D9 answer"
            fi
            [[ -n $hz ]] || die "no refresh rate found -- '${0##*/} display probe' shows both sources, or pass a number"
            value=$(round_hz "$hz")
            echo "cap auto  : $res @ $hz Hz ($src) -> capping at $value"
        fi
        [[ $value =~ ^[0-9]+$ ]] || die "cap takes a number, 0 for uncapped, or auto"
        CFG=$(read_cfg)
        if [[ $value == 0 ]]; then cfg_set dxvk.maxFrameRate "__unset__";
        else cfg_set dxvk.maxFrameRate "$value"; fi
        write_cfg "$CFG"
        ;;

    display)
        # `display --raw` is the machine-readable form the installer reads for its frame-cap default:
        # OUTPUT WxH HZ, with HZ empty when only a sysfs preferred mode is known.
        [[ ${2:-} == --raw ]] && { host_mode; exit $?; }
        # `display --low` is the clamped mode the small-card preset would write, for the installer and the page.
        [[ ${2:-} == --low ]] && { low_mode || { echo "no panel mode to clamp" >&2; exit 1; }; exit 0; }
        # Both sides of the same question: what the compositor is driving, and what the game is told.
        # `display probe` pays the wine start to ask the prefix itself, which is the only way on Wayland
        # and the answer that matters if a second monitor runs at another rate.
        read -r out res hz < <(host_mode) || true
        if [[ -n $res ]]; then
            echo "display   : $out $res @ ${hz:-refresh unknown} Hz"
            [[ -n $hz ]] || echo "          : from /sys/class/drm preferred modes; no refresh there -- 'display probe' for the exact rate"
        else
            echo "display   : nothing connected with a mode in xrandr or /sys/class/drm"
        fi
        if [[ ${2:-} == probe ]]; then
            pids=$(game_pids)
            [[ -z $pids ]] || die "this prefix has a session up (pid $(tr '\n' ' ' <<<"$pids")) -- '${0##*/} stop' before probing"
            if read -r pres phz < <(probe_mode "${3:-32}"); then
                echo "inside    : D3D9 desktop mode $pres @ $phz Hz -- what Client.exe is told (core/probe/d3d9info${3:-32}.exe)"
                echo "          : cap would be $(round_hz "$phz"); dxvk.maxFrameRate is $(cap_now)"
            else
                echo "inside    : the D3D9 probe answered nothing -- logs of a plain run, or build it with build/build-probes.sh"
            fi
        fi
        echo "cap       : dxvk.maxFrameRate $(cap_now) -- '${0##*/} cap auto' sets the panel's rate"
        ;;

    options)
        # Only a known word is an action. `options WindowMode=1 Width=1024 Height=768` used to take the first
        # pair as the action word, apply only the rest, and print nothing about it (box 3, 2026-12-12 section 3);
        # the comment above OPT_CHEAP then recorded a WindowMode that was never written.
        act=${2:-show}; [[ $act == *=* ]] && act=set
        gp=$(game_pids | tr '\n' ' ')
        if [[ $act != show && $act != restore && -n $gp ]]; then
            echo "the game is up -- Client.exe writes every option back when it exits, so a change here is lost:"
            wedged_note "$gp"
            die "'${0##*/} stop' first. A client that hung on a GPU fault never exits by itself; it keeps its memory"
        fi
        # reg.exe only sees paths the prefix can see, and Z: is unmounted in these prefixes on purpose, so the
        # file goes through C:\windows\tmp exactly like the identity import does (line 751 records why).
        TMPWIN='C:\windows\tmp\mabi-options.reg'
        TMPHOST="$PREFIX/drive_c/windows/tmp/mabi-options.reg"
        case $act in
            show)
                # Client.exe writes this whole key itself, when it exits cleanly. A prefix whose client was always
                # killed (launcher stop, a GPU fault) holds no key at all, and nineteen blank columns read exactly
                # like "the setting I changed is not taking" - so name that, and mark each value. One read for the
                # whole key: the old loop paid a separate `wine reg query` per value, about 0.3 s each.
                ovals=$(regq "$OPT_KEY"); orc=$?
                (( orc )) &&
                    echo '  nothing to read yet: Client.exe writes HKCU\Software\Nexon\Mabinogi when it exits' \
                         'cleanly, and a read that runs past MABI_REG_TIMEOUT looks the same from here.'
                ovals=${ovals//$'\r'/}
                for k in $OPT_KEYS; do
                    v=$(awk -v k="$k" '$1 == k && $2 ~ /^REG_/ { print $3; exit }' <<<"$ovals")
                    printf '  %-24s %s\n' "$k" "${v:-<unset>}"
                done
                echo "'options cheap' puts the effect set at its cheapest; 'options lowgpu' also clamps the pixel"
                echo "count to ~1 Mpx for a small card and 'options native' puts the panel's own size back. Both"
                echo "take a snapshot of this whole key first, and 'options restore FILE' puts that key back,"
                echo "WindowMode / Width / Height / FSAA included. 'options K=V ...' sets single values with reg"
                echo "add, the route the game itself uses."
                ;;
            cheap)
                snap=$(opt_snapshot)
                opt_apply "${OPT_CHEAP[@]}"
                echo "back out value by value: $(self_cmd) options ${OPT_CHEAP[*]}"
                printf 'or the whole key back (resolution and window mode included): '
                opt_undo "$snap"
                ;;
            lowgpu)
                # Pixel count and effects only; GPU ids left alone, because the box proved adapter identity makes
                # no difference to this fault. The resolution is derived from the panel and clamped, never
                # hardcoded: a 1366x768 panel needs nothing lowered, a 2560x1440 panel needs a lot.
                snap=$(opt_snapshot)
                echo "low-gpu   : panel $(panel_px | awk '{print $1"x"$2}') -> $(low_mode 2>/dev/null || echo 'unknown, leaving Width/Height alone')"
                opt_apply $(lowgpu_pairs)
                : >"$GAMEDIR/.mabi-lowgpu-applied"; rm -f "$GAMEDIR/.mabi-lowgpu-pending"
                opt_undo "$snap" '          : '
                ;;
            native)
                # The other half of the preset: put the panel's own mode back. Effects stay as the user left them.
                read -r pw ph < <(panel_px) || true
                [[ $pw =~ ^[0-9]+$ ]] || die "no panel mode to write -- '$(self_cmd) display' shows both sources"
                snap=$(opt_snapshot)
                opt_apply "Width=$pw" "Height=$ph"
                rm -f "$GAMEDIR/.mabi-lowgpu-pending" "$GAMEDIR/.mabi-lowgpu-applied"
                echo "native    : ${pw}x${ph} -- effects untouched, GPU ids untouched"
                opt_undo "$snap" '          : '
                ;;
            restore)
                [[ -f ${3:-} ]] || die "usage: ${0##*/} options restore FILE  (a logs/options-*.reg from 'options cheap' or 'lowgpu')"
                cp -f "$3" "$TMPHOST" || die "cannot stage $3 inside the prefix"
                out=$(wine_env "$WINE" reg import "$TMPWIN" 2>&1)
                rm -f "$TMPHOST"
                [[ -z $out ]] || die "reg import: $out"
                # reg import only adds and overwrites: a value the snapshot never had stays behind. Measured
                # through the page on 2026-12-13 - `options cheap` over a key that held nothing, then restore -
                # left Shadow=0 and eleven more effect values in a key that had none, printed right after the
                # report promised "back to what it was". Delete exactly the tracked names the snapshot lacks;
                # anything else the game keeps in that key (and any subkey) stays exactly as it was.
                have=$(snap_names "$3")
                gone=()
                for k in $OPT_KEYS; do grep -qix -- "$k" <<<"$have" || gone+=("$k"); done
                deleted=()
                for k in "${gone[@]}"; do
                    wine_env "$WINE" reg delete "$OPT_KEY" /v "$k" /f >/dev/null 2>&1 && deleted+=("$k")
                done
                # name only the ones actually taken out: `reg delete` answers non-zero for a value that was
                # never there, and a report that counts those says the restore did work it did not do.
                if (( ${#deleted[@]} )); then
                    printf 'removed %d value(s) the snapshot never had: %s\n' "${#deleted[@]}" "${deleted[*]}"
                fi
                echo "restored $(basename "$3") into $OPT_KEY"
                for k in $OPT_KEYS; do v=$(opt_get "$k"); printf '  %-24s %s\n' "$k" "${v:-<unset>}"; done
                ;;
            *)
                [[ -n ${2:-} ]] || die "usage: ${0##*/} options [show|cheap|lowgpu|native|restore FILE|KEY=VALUE ...]"
                # Snapshot first, like the presets: the page's render-size and window-mode controls write single
                # values through this branch, and a hand-picked Width with nothing behind it is exactly how the
                # box's own A/B became one-way (notes-to-dev 2026-12-12 §3).
                snap=$(opt_snapshot)
                opt_apply "${@:2}"
                opt_undo "$snap"
                ;;
        esac
        ;;

    load)
        # What a hitch actually is on this engine: the one thread that runs the whole simulation fills a
        # whole sampling window, and DXVK, the GPU and the network are idle at that moment -- measured
        # 8.9 fps in a 15-player crowd at 102 % of one core, 115 ms of logic work per frame, dGPU at 25 %
        # on 360 MHz. So the useful instrument is that thread's saturation, not DXVK's frame limiter
        # (which only wakes when the game reaches dxvk.maxFrameRate: below the cap it sleeps, so its
        # timeslice count says nothing about frames).
        secs=${2:-30}
        fps=${3:-}
        gpid=$(game_pids "$GAME_ROLE" | head -1)
        [[ -n $gpid ]] || die "no game client running -- '${0##*/} play', walk into the scene, then measure"
        [[ -r /proc/$gpid/task/$gpid/schedstat ]] || die "no main thread for pid $gpid"
        echo "sampling pid $gpid's main thread for ${secs}s (its own CPU time, not the whole process)"
        echo "pass your on-screen HUD fps as the third argument to get ms of logic work per frame."
        read -r rp _ < "/proc/$gpid/task/$gpid/schedstat"
        t0=$(date +%s%N); tp=$t0; rep=$rp; rt=$t0; n=0; sat=0; tot=0
        end=$(( $(date +%s) + secs ))
        while (( $(date +%s) < end )); do
            sleep 0.2
            read -r r _ < "/proc/$gpid/task/$gpid/schedstat" || { echo "  the game exited mid-sample"; break; }
            t=$(date +%s%N); el=$(( t - tp )); dr=$(( r - rp ))
            n=$(( n + 1 )); tot=$(( tot + dr ))
            (( dr * 20 >= el * 19 )) && sat=$(( sat + 1 ))     # >= 95 % of the window
            rp=$r; tp=$t
            if (( t - rt >= 5000000000 )); then
                p=$(( (r - rep) * 1000 / (t - rt) ))
                printf '  %3ds   %3d.%d %% of a core   saturated windows %d of %d\n' \
                    "$(( (t - t0) / 1000000000 ))" $(( p / 10 )) $(( p % 10 )) "$sat" "$n"
                rep=$r; rt=$t
            fi
        done
        el=$(( tp - t0 )); (( el > 0 )) || die "sampled nothing"
        P=$(( tot * 1000 / el )); S=$(( n ? sat * 1000 / n : 0 ))
        printf '  over %.0f s: %d.%d %% of one core, %d.%d %% of windows saturated (%d of %d)\n' \
            "$(( el / 100000000 ))e-1" $(( P / 10 )) $(( P % 10 )) $(( S / 10 )) $(( S % 10 )) "$sat" "$n"
        [[ $fps =~ ^[0-9]+([.][0-9]+)?$ ]] &&
            awk -v tot="$tot" -v el="$el" -v fps="$fps" 'BEGIN{
                cost = tot/1e6/(fps*el/1e9); budget = 1000/fps
                printf "  at %.1f fps that is %.0f ms of logic work per frame (budget %.0f ms; headroom %.0f ms)\n", fps, cost, budget, budget-cost }'
        ;;

    dxvk)
        # One DXVK option per command, so a rendering change stays one variable per session and `status`
        # still prints the whole effective line. The name is checked against the d3d9 image actually linked
        # into the prefix: DXVK accepts the keys its own build carries and quietly ignores the rest (only a
        # warn line), which is how a typo turns into a silent no-op.
        CFG=$(read_cfg)
        img=$(readlink -f "$PREFIX/drive_c/windows/system32/d3d9.dll" 2>/dev/null)
        key=${2:-}; value=${3:-}
        if [[ -z $key ]]; then
            echo "current : ${CFG:-(nothing set)}"
            [[ -f $img ]] && { echo "accepted: $(strings -a "$img" | grep -oE '\b(dxvk|dxgi|d3d9)\.[A-Za-z]+' | sort -u | tr '\n' ' ')"; }
            exit 0
        fi
        [[ $key =~ ^(dxvk|dxgi|d3d9)\.[A-Za-z]+$ ]] || die "usage: ${0##*/} dxvk <dxvk.name|dxgi.name|d3d9.name> <value>  (no value clears it)"
        [[ -f $img && $(strings -a "$img" | grep -cxF "$key") == 0 ]] &&
            die "$key is not an option $img reads -- list them with '${0##*/} dxvk'"
        if [[ -n $value ]]; then cfg_set "$key" "$value"; else cfg_set "$key" __unset__; fi
        write_cfg "$CFG"
        ;;

    wine)
        shift
        wine_env "$WINE" "$@"
        ;;

    winetricks)
        shift
        [[ -x $WT ]] || die "no winetricks in $RUNNER -- core/fetch_directx.sh fetches an upstream winetricks when a verb is genuinely needed"
        # winetricks installs dlls with plain `cp -f`, which follows this prefix's links and writes into the
        # shared build. Nothing here stops it, so the seal proves whether it happened and says what to undo.
        seal=$(runner_seal); rc=0; wine_env "$WT" "$@" || rc=$?
        now=$(runner_seal)
        if [[ $seal != "$now" ]]; then
            echo "  WARNING: this verb replaced files inside $RUNNER/files/lib/wine ($seal -> $now)."
            echo "           every prefix that links this build now loads the replaced dll; restore the build from a pristine copy."
        else
            echo "  runner build unchanged: $RUNNER"
        fi
        exit $rc
        ;;

    directx)
        # directx [--check|--revert|--only name[,...]] -- Microsoft's DirectX runtime unpacked from
        # Microsoft's own redistributable into this prefix. PLAY stops at the WinLicense window "Wrong DLL
        # present" when the launcher's redist step never finished; core/fetch_directx.sh explains the shape.
        shift
        here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
        WINEPREFIX=$PREFIX "$here/fetch_directx.sh" "$RUNNER" "$@"
        ;;

    redist)
        # one line on the launcher's own runtime-redist step: none | running 45s | stuck 48m. It is the step
        # that has to reach microsoft.com from inside the prefix, and a wedge there is what leaves PLAY at the
        # WinLicense window "An Error has occured while loading imports. Wrong DLL present."
        [[ -f $PREFIX/system.reg ]] || die "no prefix at $PREFIX -- run core/install_mabi_debian.sh"
        st=$(redist_state)
        echo "redist : $st"
        [[ $st == none ]] ||
            echo "  procs  : $(game_pids 'nexon_agent\.exe|dxwsetup\.exe|dsetup32\.exe' | paste -sd' ')"
        [[ $st == stuck* ]] && {
            echo "  fix    : cancel the launcher's DirectX / VC++ window (it cannot finish under Wine), then"
            echo "           core/start_mabi.sh stop, core/start_mabi.sh directx --check, then directx"
            echo "           -- 2026-12-10 on the second box, a from-nothing install went in-game first attempt"
            echo "             with that window cancelled, and froze when it was allowed"
        }
        # Nexon's own DirectX installer writes why it failed into drive_c/windows/logs/DXError.log, and no user
        # ever finds that file. The line that matters on a box where the step is wedged:
        #   dxwsetup.cpp:76 CDXWSetup::CDXWSetup - Failed API: RegisterInstallEngineCallback() (0x80004001)
        # that entry point is exported by neither setupapi.dll nor inseng.dll in the shipped builds, so the step
        # cannot succeed under Wine -- `directx` is the way, not retrying the launcher's step.
        dxe=$PREFIX/drive_c/windows/logs/DXError.log
        [[ -f $dxe ]] &&
            echo "  DXError  : $(grep 'Failed API' "$dxe" 2>/dev/null | tail -1 | cut -c1-160)  ($dxe)"
        ;;

    prereq)
        # prereq [show|--revert|--force] -- the launcher's dependency gate, in one command. Its install scripts
        # (installscript.pyc RegistryScript) skip a prerequisite that names a registry key and asks for no value
        # once that key exists, so writing the keys is what stops PLAY from launching dxwsetup.exe /
        # vcredist_*.exe, neither of which can finish under Wine. play and the installer seal it on their own;
        # this command is for looking at it, for re-sealing a prefix copied from elsewhere, and for undoing it.
        [[ -f $PREFIX/system.reg ]] || die "no prefix at $PREFIX -- run core/install_mabi_debian.sh"
        case ${2:-show} in
            --revert) prereq_revert ;;
            --force)  rm -f "$PREFIX/$PREREQF"; echo "prereq      : $(prereq_seal)" ;;
            *)        prereq_show
                      echo "            : undo with '$(self_cmd) prereq --revert'; play re-seals on the next start" ;;
        esac
        ;;

    identity)
        # list and new work without a prefix; everything else answers through one.
        [[ -f $PREFIX/system.reg || ${2:-show} = list || ${2:-show} = new ]] ||
            die "no prefix at $PREFIX -- run core/install_mabi_debian.sh"
        # The SMBIOS overrides are read at boot, and identity_write boots the prefix to push them into the
        # volatile HARDWARE hive; booting under a running session re-runs wine.inf over a live services.exe
        # and changes nothing the running client can see. Same rule as switching the wine build.
        case ${2:-show} in
            apply|reset|use|win10|win11|cxsupport)
                pids=$(game_pids)
                [[ -z $pids ]] ||
                    die "this prefix has a session up (pid $(tr '\n' ' ' <<<"$pids")) -- '${0##*/} stop' before changing the machine it answers as" ;;
        esac
        case ${2:-show} in
            show)   identity_show ;;
            verify) identity_verify ;;
            apply) identity_patched || die "$RUNNER is unpatched -- the keys would be inert; see the header of this file"
                   [[ -f $IDENTF ]] || identity_gen
                   identity_write ;;
            reset) rm -f "$IDENTF" "$PREFIX/.mabi-identity"
                   identity_gen
                   if identity_patched; then identity_write
                   else echo "identity    : drew a new $IDENTF ($RUNNER is unpatched, so nothing was written)"
                   fi ;;
            win10|win11) identity_patched || echo "note: $RUNNER is unpatched; the version keys below are read by Wine itself"
                   windows_set "${2/win/}"
                   identity_write
                   echo "windows     : $(ident_get WIN_PROFILE) build $(ident_get WIN_BUILD)" \
                        "$(ident_get WIN_DISPLAY_VERSION) -- takes effect on the next '$0 play'" ;;
            cxsupport) identity_patched || echo "note: $RUNNER is unpatched; the key below stays unread there"
                   identity_cxsupport
                   identity_write
                   echo "CxSupportId : $(ident_get CX_SUPPORT_ID) -- drawn for this prefix, takes effect on the next '$0 play'" ;;
            list)   identity_list ;;
            use)    identity_use "${3:-}" ;;
            new)    identity_new "${3:-}" ;;
            *)     die "identity takes show|list|use NAME|new NAME|reset|apply|cxsupport|win10|win11" ;;
        esac
        ;;

    *)
        awk 'NR>1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$0" >&2
        exit 1
        ;;
esac
