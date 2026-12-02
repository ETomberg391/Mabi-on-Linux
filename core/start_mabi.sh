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
# No Python anywhere in this project. umu-launcher is a Python program and so is Proton's own
# `proton` wrapper (#!/usr/bin/env python3), so both are out: the dwproton build's wine is
# called directly against the prefix, for setup as well as for play. Measured on this prefix:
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

# MABI_GAMEDIR / MABI_RUNNER let install_mabi_debian.sh drive a different prefix during setup;
# play and status on this box need neither.
GAMEDIR=${MABI_GAMEDIR:-$HOME/Games/mabinogi}
PREFIX="$GAMEDIR/pfx"
INSTALL="$PREFIX/drive_c/Nexon/Library/mabinogi"
RUNNER=${MABI_RUNNER:-$HOME/Games/runners/dwproton-11.0-17-x86_64}
WINE="$RUNNER/files/bin/wine"
WINESERVER="$RUNNER/files/bin/wineserver"
WT="$RUNNER/protonfixes/winetricks"
EXE="$PREFIX/drive_c/Program Files (x86)/Nexon/Nexon Launcher/nexon_launcher.exe"
ARGS=(--in-process-gpu)   # the launcher's UI is a CEF page; the flag it was verified with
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
#  - with d3d12/d3d12core pinned native the launcher's CEF GPU process dies ~12 s in, in every
#    prefix; unpinned it stays up with 129 MiB on the dGPU. Mabinogi's client is D3D9, so a native
#    D3D12 buys nothing here.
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
game_pids() {
    local pid comm out=''
    for pid in $(pgrep -f "$GAME_PAT" 2>/dev/null); do
        comm=$(cat "/proc/$pid/comm" 2>/dev/null) || continue
        [[ $comm =~ $HOST_WRAP ]] && continue
        [[ $(tr '\0' '\n' <"/proc/$pid/environ" 2>/dev/null | grep -cxF "WINEPREFIX=$PREFIX") == 1 ]] || continue
        out+=$pid$'\n'
    done
    printf '%s' "${out%$'\n'}"
}
game_ps() { ps -o pid=,comm= -p "$(game_pids | tr '\n' ',')" 2>/dev/null | head -6; }

# The same game running from a *different* prefix on this box. Nexon's launcher is single-instance
# per machine: while another session holds it, a fresh launcher exits a few seconds in without ever
# drawing its window, and nothing in the log says why. One line per other prefix.
other_sessions() {
    local pid wp seen='' out=''
    for pid in $(pgrep -f "$GAME_PAT" 2>/dev/null); do
        wp=$(tr '\0' '\n' <"/proc/$pid/environ" 2>/dev/null | sed -n 's/^WINEPREFIX=//p' | head -1)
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

link_src() { # link_src <dll> -> the build's own copy, or nothing if this build has none
    local dll=$1 dir
    for dir in "$RUNNER/files/lib/wine/dxvk" "$RUNNER/files/lib/wine/vkd3d-proton" "$RUNNER/files/lib/vkd3d" "$RUNNER/files/lib/wine/nvapi" "$RUNNER/files/lib/wine/icu"; do
        [[ -f $dir/x86_64-windows/$dll.dll ]] && { printf '%s/x86_64-windows/%s.dll' "$dir" "$dll"; return 0; }
    done
    return 1
}
d3d_dlls() { # d3d_dlls - the dlls this build can actually supply, prefixed or not
    local dll
    for dll in $DXVK_DLLS $VKD3D_DLLS $VKD3D_LIBS $EXTRA_DLLS; do link_src "$dll" >/dev/null && printf '%s ' "$dll"; done
}
dxvk_stale() { # dxvk_stale -> 0 when a prefix d3d dll is missing or not the runner's build
    local f want
    for dll in $(d3d_dlls); do
        f="$PREFIX/drive_c/windows/system32/$dll.dll"
        [[ -f $f ]] || return 0
        want=$(md5sum "$(link_src "$dll")" | cut -d' ' -f1)
        [[ $want == $(md5sum "$f" | cut -d' ' -f1) ]] || return 0
    done
    return 1
}
link_dxvk() {
    # Wine >= 9 runs 32-bit apps on the 64-bit host dlls (new WoW64), so system32 alone is what
    # the 32-bit launcher and Mabinogi.exe use; that is how the verified prefix is laid out
    # (its SysWOW64 has no d3d9.dll and the 32-bit client still renders on the dGPU).
    local dll
    for dll in $(d3d_dlls); do
        cp -f "$(link_src "$dll")" "$PREFIX/drive_c/windows/system32/$dll.dll"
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
    WINEPREFIX="$PREFIX" \
    WINEDEBUG=-all \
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
        if dxvk_stale; then link_dxvk; echo "re-linked DXVK into the prefix ($(cat "$RUNNER/files/lib/wine/dxvk/version" 2>/dev/null))"; fi
        other=$(other_sessions)
        [[ -z $other ]] ||
            echo "warning: another launcher session is up ($other) -- Nexon's launcher is single-instance per machine, so this start may exit within seconds"
        echo "launching $EXE"
        echo "  wine $WINE ($("$WINE" --version 2>/dev/null))"
        wine_env setsid "$WINE" "$EXE" "${ARGS[@]}" >"$LOG" 2>&1 </dev/null &
        for _ in {1..45}; do
            sleep 1
            pids=$(game_pids)
            [[ -n $pids ]] && break
        done
        if [[ -n $pids ]]; then
            echo "up (pid ${pids//$'\n'/ }); click Play in the launcher to enter the game"
            grep -E '^(DXVK_|PROTON_)' "$ENVF" | sed 's/^/  /'
        else
            echo "did not come up -- last lines of $LOG:" >&2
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
        # No pressure-vessel to chase any more: wineserver owns the session of exactly this
        # prefix, so WINEPREFIX-scoped -k takes the rest of the wine tree with it.
        pids=$(game_pids)
        if [[ -n $pids && -x $WINESERVER ]]; then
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
            echo "d3d9 in use : NOT the runner's DXVK build -- '$0 play' re-links it before launching"
        else
            echo "d3d9 in use : DXVK $(stat -c%s "$PREFIX/drive_c/windows/system32/d3d9.dll") bytes, md5-matches the runner's build (pinned native: $DXVK_DLLS)"
        fi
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
