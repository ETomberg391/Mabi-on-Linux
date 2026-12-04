#!/usr/bin/env bash
# start_mabi.sh -- one command for Mabinogi on this box.
#
#   ./start_mabi.sh                       start (Nexon launcher route, the verified path)
#   ./start_mabi.sh stop                  shut the game/launcher down cleanly
#   ./start_mabi.sh status                runner, prefix, install size, GPU, current toggles
#   ./start_mabi.sh hud on|graph|full|off DXVK fps (+frametime) overlay
#   ./start_mabi.sh cap 144|0|N           DXVK frame cap (0 = uncapped, for benchmark runs)
#   ./start_mabi.sh wine CMD...           wine command in this prefix (winecfg, regedit, cmd...)
#   ./start_mabi.sh winetricks VERB...    winetricks verb in this prefix (vcrun2015, d3dx9, ...)
#   ./start_mabi.sh probe                 key=value state for the web interface (one per line)
#
# No Python anywhere in this project, at install time or at play time. umu-launcher and Proton's own
# `proton` wrapper (#!/usr/bin/env python3) are both out: the runner build's wine is called directly
# against the prefix, and the prefix is seeded from that build's default_pfx by install_mabi_debian.sh.
# `files/bin/wine cmd /c ver` answers "Microsoft Windows 10.0.22000" in 1.3 s and prints
# "ntsync: up and running", i.e. Wine takes ntsync from the kernel by itself without Proton's env juggling.
#
# What the Proton compatibility tool does, and where each piece happens here:
#   - link DXVK's dlls into the prefix   -> link_dxvk below, self-healing on every launch
#   - PROTON_DXVK_D3D8=1                 -> pointless without the wrapper; d3d8.dll is simply
#                                          linked like the others (the build ships it for both arches)
#   - PROTON_USE_XALIA / XALIA_SUPPORTED_ONLY -> still needed: those two are read by Wine in this
#                                          build, not by the wrapper, and they are what starts xalia.exe
#   - winetricks through protonfixes     -> $RUNNER/protonfixes/winetricks, a plain /bin/sh script
# Nothing wraps the process tree -- no container, no launcher framework -- so `wineserver -k` scoped
# to this prefix is enough to tear the session down.

set -uo pipefail

# Where the game lives and which wine build runs it are one setting, saved at
# ~/.config/mabinogi-launcher/config by the launcher's folder control (`dir`), and read the same way by
# the interface's CGI and by install_mabi_debian.sh. Precedence: explicit environment (what the launcher
# exports when it calls this script, and what install_mabi_debian.sh uses to drive a prefix under test),
# then the saved choice, then the default -- so running this file from a terminal cannot end up driving a
# different prefix from the one the window is showing.
SETTINGF=${XDG_CONFIG_HOME:-$HOME/.config}/mabinogi-launcher/config
setting_get() { [[ -r $SETTINGF ]] && sed -n "s/^$1=//p" "$SETTINGF" | tail -1; }
GAMEDIR=${MABI_GAMEDIR:-$(setting_get GAMEDIR)}; GAMEDIR=${GAMEDIR:-$HOME/Games/mabinogi}
PREFIX="$GAMEDIR/pfx"
INSTALL="$PREFIX/drive_c/Nexon/Library/mabinogi"
# Measured: the client only ever starts from the launcher (the /P: token it hands Mabinogi.exe lives
# ~3600 s, so `wine Mabinogi.exe /P:...` straight out of the client folder just exits).
# Both wine builds on this box play the game once the launcher window paints; the note this replaces
# blamed dwproton-11.0-17 for wedging at "Starting launcher", and that was the window detector, not the
# build. Precedence matches ui/cgi-bin/mabi-api.sh: explicit $MABI_RUNNER, then the build that created
# this prefix ($PREFIX/.mabi-runner, written by install_mabi_debian.sh), then the settings file. The
# marker is what keeps play on the same build whose copies the prefix's d3d and VC++ dlls are pinned to;
# a second build re-pins them and the prefix stops matching its own installer.
RUNNER=${MABI_RUNNER:-$(cat "$PREFIX/.mabi-runner" 2>/dev/null)}
RUNNER=${RUNNER:-$(setting_get RUNNER)}; RUNNER=${RUNNER:-$HOME/Games/runners/GE-Proton11-16-x86_64}
# A bare build name (what --runner and the web picker speak) resolves under ~/Games/runners; a path is
# taken as given.
[[ $RUNNER == /* ]] || RUNNER="$HOME/Games/runners/$RUNNER"
WINE="$RUNNER/files/bin/wine"
WINESERVER="$RUNNER/files/bin/wineserver"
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
GAME_PAT='nexon_launcher\.exe|nexon_runtime\.exe|nexon_client\.exe|xalia\.exe|Mabinogi\.exe|Client\.exe'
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

die() { printf 'start_mabi: %s\n' "$*" >&2; exit 1; }

[[ -x $WINE ]]       || die "no wine in $RUNNER (run install_mabi_debian.sh)"
mkdir -p "$GAMEDIR/logs"          # session.log lives here; created before anything writes to it

# Only the Windows side counts as "the game", and only this prefix's. pgrep -f also matches whoever
# put an exe path on a command line, so the host-side names are filtered out; and the process has to
# carry WINEPREFIX=$PREFIX in its environment, which every wine process started here does through
# wine_env. Without that second test a second prefix on the box -- a scratch install, a second game --
# would be listed by play and killed by stop.
HOST_WRAP='^(python3?|wine|wine64|wine-preloader|start\.exe|explorer\.exe|sh|bash|env)$'
game_pids() { # game_pids [PATTERN] - this prefix's Windows processes; PATTERN narrows to one role
    local pat=${1:-$GAME_PAT} pid comm st out=''
    for pid in $(pgrep -f "$pat" 2>/dev/null); do
        comm=$(cat "/proc/$pid/comm" 2>/dev/null) || continue
        [[ $comm =~ $HOST_WRAP ]] && continue
        st=$(ps -o stat= -p "$pid" 2>/dev/null); [[ $st == Z* ]] && continue
        [[ $(cat "/proc/$pid/environ" 2>/dev/null | tr '\0' '\n' | grep -cxF "WINEPREFIX=$PREFIX") == 1 ]] || continue
        out+=$pid$'\n'
    done
    printf '%s' "${out%$'\n'}"
}
game_ps() { ps -o pid=,comm= -p "$(game_pids | tr '\n' ',')" 2>/dev/null | head -6; }

# launcher_window -> 0 as soon as this prefix owns a mapped window big enough to be the launcher's UI.
# The proof has to come from the X server: the launcher's UI today is Nexon's Electron/CEF coreapp, which
# renders through OpenGL, so DXVK never logs a frame for it. Measured on a fresh prefix: its window was up
# at 1432x776 (owner pid = the prefix's own process) while session.log held nothing but two "ntsync"
# lines -- the DXVK-only test below called that healthy launcher dead and restarted it. Wine publishes the
# owning process in _NET_WM_PID, which is how the window is tied to *this* prefix and not the other one.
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
migrate_env() { # migrate_env - DXVK 3.1.1 ignores DXVK_HUD/DXVK_FRAME_RATE-style frame capping, so
    # an old env file becomes the one config line the client reads rather than a silent no-op.
    [[ -f $ENVF ]] || return 0
    grep -q '^DXVK_CONFIG=' "$ENVF" && return 0
    local hud cap cfg=''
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
}
export_toggles() {
    migrate_env
    [[ -f $ENVF ]] || printf 'DXVK_CONFIG=dxvk.hud = fps; dxvk.maxFrameRate = 144\n' >"$ENVF"
    local k v
    while IFS='=' read -r k v; do
        case $k in DXVK_*|PROTON_*) export "$k=$v" ;; esac
    done <"$ENVF"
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

# Each arch needs its own copy. nexon_client.exe is PE32: the launcher's GPU process loads d3d9/dxgi from
# SysWOW64, and Wine uses whatever is there instead of the 64-bit dll in system32. Leaving the seeded
# symlink to Wine's builtin i386 dll in place is what keeps the login window from ever appearing.
link_src() { # link_src <dll> <x86_64|i386> -> the build's own copy for that arch, if it ships one
    local dll=$1 arch=$2 dir
    case $arch:$dll in i386:nvapi64) dll=nvapi ;; i386:nvofapi64) return 1 ;; esac
    for dir in "$RUNNER/files/lib/wine/dxvk" "$RUNNER/files/lib/wine/vkd3d-proton" "$RUNNER/files/lib/vkd3d" "$RUNNER/files/lib/wine/nvapi" "$RUNNER/files/lib/wine/icu"; do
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
dll_overrides() { # dll_overrides - DXVK's five, and only the ones the prefix really holds
    local ovr='' dll
    for dll in $DXVK_DLLS; do
        [[ -f $PREFIX/drive_c/windows/system32/$dll.dll ]] && ovr+="${ovr:+,}$dll"
    done
    printf 'winemenubuilder.exe=d%s' "${ovr:+;$ovr=n}"
}
wine_env() { # wine_env - the environment every Wine process in this prefix gets
    export_toggles
    # DXVK_STATE_CACHE_PATH below points here, and a game dir this project creates has no GLCache until
    # something writes it; Proton's tool creates it as part of prefix setup, so do the same here.
    mkdir -p "$GAMEDIR/GLCache"
    WINEPREFIX="$PREFIX" \
    WINEDEBUG="${WINEDEBUG:--all}" \
    WINEDLLOVERRIDES="$(dll_overrides)" \
    PROTON_USE_XALIA=1 XALIA_SUPPORTED_ONLY=1 \
    DXVK_STATE_CACHE_PATH="$GAMEDIR/GLCache" \
    __NV_PRIME_RENDER_OFFLOAD=1 \
    __GLX_VENDOR_LIBRARY_NAME=nvidia \
    __VK_LAYER_NV_optimus=NVIDIA_only \
    VK_LOADER_DRIVERS_SELECT='*nvidia*' \
    DXVK_FILTER_DEVICE_NAME=NVIDIA \
    "$@"
}

cmd=${1:-play}
case $cmd in
    play)
        pids=$(game_pids)
        if [[ -n $pids ]]; then
            game_ps | sed 's/^/  /'
            echo "use '$0 stop' first if you want a clean restart"
            exit 0
        fi
        [[ -f $PREFIX/system.reg ]] || die "no prefix at $PREFIX -- run core/install_mabi_debian.sh"
        [[ -f $EXE ]] || die "no launcher at $EXE -- run core/install_mabi_debian.sh"
        # NSIS only lays down the bootstrap (nexon_launcher.exe + Uninstall.exe); bin/ with the
        # launcher runtime and nexon_client is fetched by the launcher's own first run, so a missing
        # bin/ is a first run, not a broken install.
        [[ -f ${EXE%/*}/bin/nexon_client/nexon_client.exe ]] ||
            echo "  note: bootstrap only -- the launcher downloads bin/ (runtime + client, ~250 MB) on this first run"
        # MABI_NO_PIN=1 leaves the prefix's own dlls exactly as they are. Self-healing is right for a
        # player and wrong for a comparison: the good Lutris prefix came out of a play run with a
        # different DXVK build than Lutris had linked into it, which silently changes what the two
        # routes are being asked to do.
        if [[ ${MABI_NO_PIN:-0} = 1 ]]; then
            echo "  note: MABI_NO_PIN=1 -- leaving this prefix's DXVK and VC++ dlls untouched"
        else
            if dxvk_stale; then link_dxvk; echo "re-linked DXVK into the prefix ($(cat "$RUNNER/files/lib/wine/dxvk/version" 2>/dev/null))"; fi
            if runtime_stale; then link_runtime; echo "re-pinned the VC++ runtime dlls to $RUNNER's copies (that is what Proton keeps in a prefix)"; fi
        fi
        other=$(other_sessions)
        [[ -z $other ]] ||
            echo "warning: another launcher session is up ($other) -- the two can coexist, but run '$0 stop' in that folder first if this one dies early or its download stalls"
        echo "launching $EXE"
        echo "  wine $WINE ($("$WINE" --version 2>/dev/null))"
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
            exit 0        # that grep is a note, not a verdict: without this a good start exits 1
        else
            echo "the launcher's processes are up but nothing was ever drawn -- last lines of $LOG:" >&2
            tail -12 "$LOG" >&2
            exit 1
        fi
        ;;

    stop)
        pids=$(game_pids)
        [[ -n $pids ]] || { echo "nothing running"; exit 0; }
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

    probe)
        # Machine-readable state, for main/ui/cgi-bin/mabi-api.sh. The web interface must not
        # re-derive any of this (that is how a UI and a CLI end up disagreeing), so the numbers come
        # from here, next to the human report. Tab separates a path from its size.
        ld=${EXE%/*}
        gi=$(client_dir)
        st=missing
        [[ -f $EXE ]] && st=bootstrap
        [[ -f $ld/bin/nexon_client/nexon_client.exe ]] && st=launcher
        [[ -f $gi/appdata/Client.exe ]] && st=ready
        printf 'state=%s\n' "$st"
        printf 'prefix=%s\t%s\n' "$PREFIX" "$(du -sh "$PREFIX" 2>/dev/null | cut -f1)"
        printf 'launcher=%s\t%s files\n' "$ld" "$(find "$ld" -type f 2>/dev/null | wc -l)"
        printf 'client=%s\t%s\n' "$gi" "$(du -sh "$gi" 2>/dev/null | cut -f1)"
        printf 'wine=%s\n' "$("$WINE" --version 2>/dev/null)"
        printf 'dxvk=%s\n' "$(sed -n 's/.* dxvk (\(.*\))/\1/p' "$RUNNER/files/lib/wine/dxvk/version" 2>/dev/null)"
        printf 'ntsync=%s\n' "$([[ -e /dev/ntsync ]] && echo present || echo absent)"
        printf 'pids=%s\n' "$(game_pids | tr '\n' ' ')"
        printf 'other=%s\n' "$(other_sessions)"
        printf 'gpu=%s\n' "$(nvidia-smi --query-gpu=utilization.gpu,memory.used --format=csv,noheader 2>/dev/null)"
        printf 'd3d9=%s\n' "$(dxvk_stale && echo 'not the runner build' || echo 'runner DXVK, md5 match')"
        export_toggles >/dev/null
        printf 'cap=%s\n' "$(read_cfg | sed -n 's/.*dxvk.maxFrameRate = \([0-9]*\).*/\1/p')"
        printf 'hud=%s\n' "$(read_cfg | sed -n 's/.*dxvk.hud = \([a-z]*\).*/\1/p')"
        ;;

    status)
        echo "wine        : $WINE"
        echo "  version   : $("$WINE" --version 2>/dev/null)"
        echo "  dxvk      : $(cat "$RUNNER/files/lib/wine/dxvk/version" 2>/dev/null)"
        echo "  ntsync    : $([[ -e /dev/ntsync ]] && echo '/dev/ntsync present' || echo 'absent -- Wine falls back to esync/fsync')"
        echo "  winetricks: ${WT} ($("$WT" --version 2>/dev/null | head -1))"
        echo "prefix      : $PREFIX ($(du -sh "$PREFIX" 2>/dev/null | cut -f1))"
        gi=$(client_dir)
        echo "game install: $gi ($(du -sh "$gi" 2>/dev/null | cut -f1))"
        ld=${EXE%/*}
        if [[ -f $ld/bin/nexon_client/nexon_client.exe ]]; then
            echo "launcher    : $ld ($(find "$ld" -type f 2>/dev/null | wc -l) files, $(du -sh "$ld" 2>/dev/null | cut -f1))"
        elif [[ -f $EXE ]]; then
            # NSIS lays down nexon_launcher.exe + Uninstall.exe and nothing else; the launcher fetches
            # its own bin/ (runtime, nexon_client, ~250 MB) the first time it runs.
            echo "launcher    : bootstrap in $ld ($(find "$ld" -type f 2>/dev/null | wc -l) files) -- first run downloads bin/, ~250 MB"
        else
            echo "launcher    : not installed"
        fi
        echo "game procs  : $(game_pids | tr '\n' ' ')"
        other=$(other_sessions)
        [[ -z $other ]] || echo "other prefix: $other"
        echo "dGPU        : $(nvidia-smi --query-gpu=utilization.gpu,memory.used --format=csv,noheader 2>/dev/null)"
        if dxvk_stale; then
            echo "d3d9 in use : NOT the runner's DXVK build in both arch trees -- '$0 play' re-pins system32 and syswow64 before launching"
        else
            echo "d3d9 in use : DXVK $(stat -c%s "$PREFIX/drive_c/windows/system32/d3d9.dll") bytes 64-bit / $(stat -c%s "$PREFIX/drive_c/windows/syswow64/d3d9.dll") bytes 32-bit, md5-matches the runner's build (pinned native: $DXVK_DLLS)"
        fi
        if runtime_stale; then
            echo "ucrtbase    : NOT $RUNNER's copy -- '$0 play' re-pins it, the way Proton keeps a prefix"
        else
            echo "ucrtbase    : $RUNNER's copy, md5-matches (re-pinned after any winetricks vcrun*)"
        fi
        echo "prefix fonts: $(ls "$PREFIX/drive_c/windows/Fonts" 2>/dev/null | wc -l) entries in drive_c/windows/Fonts"
        export_toggles >/dev/null
        env | grep -E '^(DXVK|PROTON)_' | sort | sed 's/^/  /'
        echo "  gpu pin   : VK_LOADER_DRIVERS_SELECT='*nvidia*' DXVK_FILTER_DEVICE_NAME=NVIDIA (eDP sits on the iGPU)"
        echo "  toggles   : $([[ -f $ENVF ]] && tr '\n' ' ' <"$ENVF" || echo '(none yet -- hud/cap write them)')"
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
        [[ $value =~ ^[0-9]+$ ]] || die "cap takes a number (0 = uncapped)"
        CFG=$(read_cfg)
        if [[ $value == 0 ]]; then cfg_set dxvk.maxFrameRate "__unset__";
        else cfg_set dxvk.maxFrameRate "$value"; fi
        write_cfg "$CFG"
        ;;

    wine)
        shift
        wine_env "$WINE" "$@"
        ;;

    winetricks)
        shift
        [[ -x $WT ]] || die "no winetricks in $RUNNER (protonfixes/winetricks)"
        wine_env "$WT" "$@"
        ;;

    *)
        awk 'NR>1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$0" >&2
        exit 1
        ;;
esac
