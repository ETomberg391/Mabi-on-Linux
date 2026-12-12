#!/usr/bin/env bash
# build/build-probes.sh - rebuild the little Windows probes this project ships in core/probe/.
#
#   ./build/build-probes.sh      ->  build/probe/*{32,64}.exe and the same files in core/probe/
#
# They are committed on purpose: an AppImage user has no mingw, and `identity verify` and `gpucheck` are the two
# commands that tell a person whether their firmware and adapter answers are what they think they are. Cross-built
# for both bitnesses because Client.exe is 32-bit and reads the WOW64 registry view and the syswow64 dll side.
#
# Needs: gcc-mingw-w64-x86-64 gcc-mingw-w64-i686 (apt). Nothing else.
set -euo pipefail
umask 022

HERE=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)

for cc in x86_64-w64-mingw32-gcc i686-w64-mingw32-gcc; do
    command -v "$cc" >/dev/null || {
        echo "build-probes.sh: $cc missing - sudo apt-get install -y gcc-mingw-w64-x86-64 gcc-mingw-w64-i686" >&2
        exit 1
    }
done

build() { # build <src base> <extra libs...>
    local src=$1 pair cc out srcdir
    shift
    local libs=("$@")
    # most probes live beside this script; winesysprobe.c has lived in tools/ since the report §4 work
    srcdir=$HERE/probe
    [[ -f $srcdir/$src.c ]] || srcdir=$ROOT/tools
    [[ -f $srcdir/$src.c ]] || { echo "build-probes.sh: no $src.c under build/probe or tools" >&2; exit 1; }
    for pair in '64 x86_64' '32 i686'; do
        set -- $pair                       # $1 = bitness suffix, $2 = mingw triple prefix
        cc=$2-w64-mingw32-gcc
        out="$HERE/probe/$src$1.exe"
        # -static: no mingw runtime dll next to the exe, so it runs wherever it is copied.
        "$cc" -O2 -static -o "$out" "$srcdir/$src.c" "${libs[@]}"
        cp -f "$out" "$ROOT/core/probe/$src$1.exe"
        printf '  %-18s %8s bytes  %s\n' "$src$1.exe" "$(stat -c %s "$out")" "$(file -b "$out" | cut -c1-40)"
    done
}

mkdir -p "$ROOT/core/probe"
build smbscan
build tlsprobe -lwinhttp -lws2_32 -lcrypt32 -lsecur32 -lole32 -loleaut32 -luuid
build winesysprobe -ladvapi32 -lversion -liphlpapi -lole32 -loleaut32 -luuid
build dxgiinfo -lole32 -luuid -ldxgi
build d3d9info -ld3d9
echo "-> core/probe/ holds the copies the launcher and the AppImage ship"
