#!/usr/bin/env bash
# cabextract.sh -- source this to make a `cabextract` command available. Used by fetch_corefonts.sh and
# fetch_directx.sh (the installer only asks whether one exists).
#
# Why: both scripts unpack Microsoft's .cab / self-extracting .exe packages, and winetricks' corefonts
# verb requires a `cabextract` binary. Arch and SteamOS do not install cabextract by default, and SteamOS
# keeps /usr read-only. Two fallbacks cover that host:
#   1. Steam's own compatibility tools carry a real cabextract on most Decks
#      (~/.local/share/Steam/compatibilitytools.d/*/.../cabextract); GE-Proton10+ links only glibc.
#   2. bsdtar (libarchive) reads Microsoft CAB and SFX-CAB files, so a tiny shim supplies the subset of
#      cabextract's flags these scripts and winetricks use (-v, -l, -d, -F; -q and -L are no-ops).
# The shim lives in a temp directory (MABI_CAB_SHIM_DIR) that the sourcing script removes on EXIT.
set -uo pipefail

mabi_cabextract_find() { # -> path to a working cabextract, 0 when one is found
    local c home=${HOME:-/home}
    if command -v cabextract >/dev/null 2>&1 && cabextract -v >/dev/null 2>&1; then
        command -v cabextract
        return 0
    fi
    for c in "$home"/.local/share/Steam/compatibilitytools.d/*/protonfixes/files/bin/cabextract \
             "$home"/.local/share/Steam/compatibilitytools.d/*/files/bin/cabextract \
             "$home"/.local/share/Steam/compatibilitytools.d/*/protonfixes/cabextract \
             "$home"/.steam/root/compatibilitytools.d/*/protonfixes/files/bin/cabextract \
             "$home"/.steam/root/compatibilitytools.d/*/files/bin/cabextract \
             "$home"/.steam/root/compatibilitytools.d/*/protonfixes/cabextract; do
        [[ -x $c ]] && "$c" -v >/dev/null 2>&1 && { printf '%s\n' "$c"; return 0; }
    done
    return 1
}

mabi_cabextract_shim() { # -> path to a bsdtar-backed cabextract shim, 0 when written
    local d=${MABI_CAB_SHIM_DIR:?set MABI_CAB_SHIM_DIR first}
    mkdir -p "$d" || return 1
    cat > "$d/cabextract" <<'SHIM'
#!/bin/sh
# cabextract shim over bsdtar (libarchive): CAB and SFX-CAB, flags used by this project's scripts.
dir=.; filter=''; list=0; version=0
while [ $# -gt 0 ]; do
  case $1 in
    -v) version=1 ;;
    -l) list=1 ;;
    -d) shift; dir=${1:-.} ;;
    --directory=*) dir=${1#--directory=} ;;
    -F) shift; filter=${1:-} ;;
    --filter=*) filter=${1#--filter=} ;;
    -q|-L|--) ;;
    -*) ;;
    *) break ;;
  esac
  shift
done
[ "$version" = 1 ] && { echo "cabextract version 1.11 (bsdtar shim)"; exit 0; }
[ $# -ge 1 ] || exit 1
file=$1
if [ "$list" = 1 ]; then
  if [ -n "$filter" ]; then bsdtar -tf "$file" | grep -i -- "$filter"; else bsdtar -tf "$file"; fi
  exit $?
fi
mkdir -p "$dir" || exit 1
if [ -n "$filter" ]; then
  bsdtar -xf "$file" -C "$dir" --include "$filter"
else
  bsdtar -xf "$file" -C "$dir"
fi
SHIM
    chmod +x "$d/cabextract" || return 1
    printf '%s\n' "$d/cabextract"
}

mabi_cabextract_ensure() { # ensure `cabextract` resolves; sets MABI_CABEXTRACT (call it directly, not in $(...))
    local c
    if c=$(mabi_cabextract_find); then
        MABI_CABEXTRACT=$c
        command -v cabextract >/dev/null 2>&1 || { PATH="${c%/*}:$PATH"; export PATH; }
        return 0
    fi
    if command -v bsdtar >/dev/null 2>&1; then
        MABI_CAB_SHIM_DIR=${MABI_CAB_SHIM_DIR:-$(mktemp -d /tmp/mabi-cabextract.XXXXXX)} || return 1
        c=$(mabi_cabextract_shim) || return 1
        MABI_CABEXTRACT=$c
        PATH="${c%/*}:$PATH"; export PATH
        return 0
    fi
    return 1
}

mabi_cabextract_cleanup() {
    [[ -n ${MABI_CAB_SHIM_DIR:-} && -d $MABI_CAB_SHIM_DIR ]] && rm -rf "$MABI_CAB_SHIM_DIR"
    MABI_CAB_SHIM_DIR=''
}
