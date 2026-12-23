#!/usr/bin/env bash
# fetch_directx.sh -- put Microsoft's DirectX runtime dlls into a *prefix*, unpacked from Microsoft's own
# redistributable, for both arches, and pin them native.
#
#   WINEPREFIX=/path/to/pfx core/fetch_directx.sh [wine-build-dir] [options]
#
#   --check          report what each name is in each tree; write nothing
#   --only a,b,c     restrict to these base names (also how to bisect: one name per run)
#   --force          replace a name that already holds a real Microsoft dll
#   --no-pin         place the files but leave HKCU\...\DllOverrides alone
#   --revert         undo exactly what this script wrote, from the manifest it left in the prefix
#
# Why this exists. Measured 2026-12-09 on the second box (notes/dev_notes.md, "the redist step"): the launcher
# finishes the client download and then runs its own runtime step --
#     nexon_agent.exe install  ->  cmd.exe /c "...\redist\directx\dxwesetup.exe"
# That web installer never finished there: it sat in ntsync_schedule with three sockets open for 48 minutes.
# Clicking PLAY then stopped at the Nexon Security / WinLicense window with
#     "An Error has occured while loading imports. Wrong DLL present."
# which is the protector saying an import of a guarded image did not resolve -- what a prefix that has no
# answer for a DirectX import looks like. Unpacking the runtime here gets the same files with no network
# round trip from inside Wine.
#
# Why not DXSETUP.exe: under Wine it exits 247 on an unquoted-path error; winetricks skips it for that
# reason, and its directx* verbs unpack the cabs out of the same package and override the names themselves.
# That shape is copied here (helper_directx_Jun2010 + helper_d3dx9_xx in winetricks master gave the URL, the
# hash and the x86/x64 cabinet convention).
#
# Why the pins matter: the guarded image imports these by name, and Wine answers some of those names with a
# builtin -- measured: a 667 KB i386 d3dx9_43 where Microsoft's is 2.0 MB. So every name placed here also
# goes into HKCU\Software\Wine\DllOverrides as native,builtin.
#
# THE ONE RULE THAT MATTERS: the prefix tree here is full of symlinks into the shared runner build, and a
# plain `cp -f` writes *through* those links and edits the runner for every prefix on the box. Measured the
# hard way while writing this script: h4's x86_64-windows/d3dx10_43.dll went from 2187605 bytes to 511328
# because of a `cp -f` onto a symlink, and every prefix linked to h4 changed with it. So nothing here ever
# writes to a symlink: the link is removed first, the file is written into the prefix, and the link text is
# recorded in $PREFIX/.mabi-directx so --revert can put it back.
set -uo pipefail

PREFIX_DIR=${WINEPREFIX:?set WINEPREFIX=/path/to/pfx}
RUNDIR=${1:-}
shift || true
ONLY=() FORCE=0 PIN=1 CHECK=0 REVERT=0
while (($#)); do
    case $1 in
        --check)  CHECK=1 ;;
        --only)   shift; IFS=', ' read -r -a ONLY <<<"${1:-}" ;;
        --force)  FORCE=1 ;;
        --no-pin) PIN=0 ;;
        --revert) REVERT=1 ;;
        *) echo "  unknown option: $1"; exit 2 ;;
    esac
    shift
done

# The names the client's guarded images import, plus the ones the earlier working installs happened to pull
# (winetricks d3dx9 fetches the same package). Every one is a name Wine either has no answer for at all or
# answers with a builtin.
ALL=(d3dx9_43 d3dx10_43 d3dx11_43 d3dcsx_43 d3dcompiler_43 xaudio2_7 xactengine3_7 xapofx1_5)
((${#ONLY[@]})) || ONLY=("${ALL[@]}")

WINDD=$PREFIX_DIR/drive_c/windows
MANIFEST=$PREFIX_DIR/.mabi-directx
BACKUP=$PREFIX_DIR/.mabi-directx-backup
URL=https://download.microsoft.com/download/8/4/A/84A35BF1-DAFE-4AE8-82AF-AD2AE20B6B14/directx_Jun2010_redist.exe
SHA256=053f76dcbb28802e23341b6a787e3b0791c0fa5c8d4d011b1044172dbf89c73b   # winetricks master, helper_directx_Jun2010
PKG=directx_Jun2010_redist.exe
CACHE=${WINETRICKS_DOWNLOADS:-$PREFIX_DIR/../cache/winetricks}

# Classification is by content, never by "is it a symlink": a symlink into the runner can point at a
# Microsoft dll (our builds ship several) or at a Wine builtin, and the two need opposite handling. Wine's
# own PE builtins carry the string "Wine builtin DLL"; Microsoft's carry "Microsoft Corporation".
is_wine_builtin() { LC_ALL=C grep -qa 'Wine builtin DLL' "$1" 2>/dev/null; }
is_microsoft()    { LC_ALL=C grep -qa 'Microsoft Corporation' "$1" 2>/dev/null; }
describe() {
    local f=$1 k=other
    [[ -e $f ]] || { printf 'absent'; return; }
    is_wine_builtin "$f" && k=builtin
    is_microsoft "$f" && k=MS
    # A link is classified by what it points at, and marked, because a link into the runner and a file in the
    # prefix can hold the same bytes and still need opposite handling.
    if [[ -L $f ]]; then printf 'link<%s>' "$k"
    elif [[ $k = MS ]]; then printf 'MS %sB' "$(stat -c '%s' "$f")"
    else printf '%s' "$k"; fi
}

if ((CHECK)); then
    printf 'prefix %s\n' "$PREFIX_DIR"
    for n in "${ONLY[@]}"; do
        printf '  %-15s system32:%-19s syswow64:%-19s\n' "$n" \
            "$(describe "$WINDD/system32/$n.dll")" "$(describe "$WINDD/syswow64/$n.dll")"
    done
    [[ -f $MANIFEST ]] && printf '  manifest: %s (%s change(s) recorded, revert with --revert)\n' \
        "$MANIFEST" "$(wc -l <"$MANIFEST")"
    exit 0
fi

if ((REVERT)); then
    [[ -f $MANIFEST ]] || { echo "  nothing to revert: no $MANIFEST"; exit 1; }
    while IFS=$'\t' read -r kind target saved; do
        case $kind in
            link) rm -f "$target"; ln -s "$(cat "$saved")" "$target" && rm -f "$saved" && echo "  re-linked $target" ;;
            file) rm -f "$target"; cp --remove-destination "$saved" "$target" && rm -f "$saved" && echo "  restored  $target" ;;
            gone) rm -f "$target" && echo "  removed   $target (was absent before)" ;;
        esac
    done < "$MANIFEST"
    rm -rf "$BACKUP" "$MANIFEST"
    echo "  reverted. DllOverrides entries added here are left alone: 'reg delete' them individually if needed."
    exit 0
fi

# cabextract, or the Steam compatibility-tools copy / bsdtar shim from core/cabextract.sh: SteamOS has no
# cabextract package installed and keeps /usr read-only.
# shellcheck source=cabextract.sh
. "$(dirname -- "$(readlink -f -- "$0")")/cabextract.sh"
if mabi_cabextract_ensure; then
    trap 'mabi_cabextract_cleanup' EXIT
    echo "  cabextract: $MABI_CABEXTRACT"
else
    echo "  FAIL cabextract is missing and no Steam copy or bsdtar is here (apt: sudo apt-get install -y cabextract | dnf: sudo dnf -y install cabextract | pacman: sudo pacman -S cabextract)"; exit 1
fi
command -v file >/dev/null || { echo "  FAIL file(1) is missing (apt: sudo apt-get install -y file | dnf: sudo dnf -y install file | pacman: sudo pacman -S file)"; exit 1; }

pkg=""
for c in "$CACHE/directx9/$PKG" "$HOME/.cache/winetricks/directx9/$PKG"; do
    [[ -f $c ]] && { pkg=$c; break; }
done
if [[ -z $pkg ]]; then
    mkdir -p "$CACHE/directx9"; pkg=$CACHE/directx9/$PKG
    echo "  downloading $PKG (~100 MB) from download.microsoft.com"
    curl -fsSL --retry 3 -m 1800 -o "$pkg" "$URL" || { echo "  FAIL download"; rm -f "$pkg"; exit 1; }
fi
got=$(sha256sum "$pkg" | cut -d' ' -f1)
[[ $got = "$SHA256" ]] || { echo "  FAIL sha256 $got (want $SHA256) -- delete $pkg and re-run"; exit 1; }
echo "  package: $pkg ($(stat -c '%s' "$pkg") bytes, sha256 verified)"

WINEBIN=${WINE:-}
[[ -x ${RUNDIR:-}/files/bin/wine ]] && WINEBIN=$RUNDIR/files/bin/wine
[[ -z $WINEBIN ]] && WINEBIN=$(command -v wine)
[[ -n $WINEBIN ]] || { echo "  FAIL no wine to write DllOverrides with"; exit 1; }

# Snapshot the shared runner before anything is written, and re-check it at the end: the point of the
# remove-destination rule is that this must not change the build every prefix links into, and that is only
# provable by comparing the runner with itself across the run.
RUNSEAL=""
if [[ -n ${RUNDIR:-} && -d $RUNDIR/files/lib/wine ]]; then
    RUNSEAL=$(find "$RUNDIR/files/lib/wine" -type f -printf '%s %T@ %p\n' 2>/dev/null | md5sum | cut -d' ' -f1)
fi
tmp=$(mktemp -d /tmp/directx.XXXXXX); trap 'rm -rf "$tmp"; mabi_cabextract_cleanup' EXIT
mkdir -p "$tmp/cab" "$tmp/out" "$BACKUP"
# Stage 1: the inner cabinets. Their names say the arch (…_x86.cab / …_x64.cab); the file inside says more,
# and `file` decides (a dll in the wrong tree gives the same "Wrong DLL present" this script exists to clear).
cabextract -q -d "$tmp/cab" "$pkg" 2>/dev/null || { echo "  FAIL cabextract on $pkg"; exit 1; }
echo "  inner cabinets: $(find "$tmp/cab" -maxdepth 1 -iname '*.cab' | wc -l)"

place() { # place <name> <x86|x64> <tree> <pe-word>
    local n=$1 suf=$2 tree=$3 pe=$4 cab ent hit dst prev archdir
    local found=0
    while IFS= read -r cab; do
        rm -f "$tmp/out"/*.dll 2>/dev/null
        # the cab's own file entry, matched case-insensitively: the package spells some of them
        # D3DCompiler_43.dll and some d3dcsx_43.dll, and cabextract's -F pattern is case-sensitive.
        ent=$(cabextract -q -l "$cab" 2>/dev/null | awk -v want="$n.dll" '
                tolower($NF) == tolower(want) { print $NF; exit }')
        [[ -n $ent ]] || continue
        cabextract -q -F "$ent" -d "$tmp/out" "$cab" 2>/dev/null || continue
        hit=$tmp/out/$ent; [[ -f $hit ]] || continue
        file "$hit" | grep -q "$pe" || { echo "    skip  $n: $(basename "$cab") holds a $(file -b "$hit" | cut -d, -f1) file"; continue; }
        found=1; break
    done < <(find "$tmp/cab" -maxdepth 1 -iname "*_${suf}.cab" | sort)
    ((found)) || { echo "    MISS  $n: no *_${suf}.cab in the package holds it"; return 1; }

    dst=$WINDD/$tree/$n.dll
    if [[ -L $dst ]]; then
        printf 'link\t%s\t%s\n' "$dst" "$BACKUP/$(basename "$dst").$tree.link" >>"$MANIFEST.tmp"
        readlink "$dst" >"$BACKUP/$(basename "$dst").$tree.link"
    elif [[ -e $dst ]]; then
        if is_microsoft "$dst" && (( ! FORCE )); then
            echo "    keep  $n ($tree already holds a Microsoft dll; --force replaces it)"
            printf '%s\n' "$n" >>"$tmp/names"   # still pin it: the import wants the native answer
            return 0
        fi
        printf 'file\t%s\t%s\n' "$dst" "$BACKUP/$n.$tree" >>"$MANIFEST.tmp"
        cp -f "$dst" "$BACKUP/$n.$tree"
    else
        printf 'gone\t%s\t-\n' "$dst" >>"$MANIFEST.tmp"
    fi
    # remove-destination, not -f: -f follows a symlink and rewrites the shared runner instead of the prefix.
    cp --remove-destination -f "$hit" "$dst" && chmod 644 "$dst"
    # verify the prefix's own bytes, not the cab's: size + md5 + arch, read back through the destination.
    local want got2
    want=$(md5sum "$hit" | cut -d' ' -f1); got2=$(md5sum "$dst" | cut -d' ' -f1)
    [[ $want = "$got2" ]] || { echo "    FAIL  $dst md5 $got2 != $want"; return 1; }
    file "$dst" | grep -q "$pe" || { echo "    FAIL  $dst is a $(file -b "$dst" | cut -d, -f1) file"; return 1; }
    echo "    ok    $n -> $tree ($(stat -c '%s' "$dst") bytes, $(file -b "$dst" | cut -d, -f1))"
    printf '%s\n' "$n" >>"$tmp/names"
}

rm -f "$MANIFEST.tmp"   # a leftover from an interrupted run must not be merged into this one
for n in "${ONLY[@]}"; do
    place "$n" x86 syswow64 'PE32 executable'
    place "$n" x64 system32 'PE32+'
done
if [[ -f $MANIFEST.tmp ]]; then mv -f "$MANIFEST.tmp" "$MANIFEST"; else rm -rf "$BACKUP"; fi

if ((PIN)) && [[ -f $tmp/names ]]; then
    while read -r n; do
        "$WINEBIN" reg add 'HKCU\Software\Wine\DllOverrides' /v "$n" /t REG_SZ /d 'native,builtin' /f >/dev/null 2>&1 \
            && echo "    pin   $n native,builtin" || echo "    FAIL  reg add for $n"
    done < <(sort -u "$tmp/names")
fi

# The runner has to look untouched afterwards. Say so, or fail loudly: a changed seal means a write went
# through a symlink, which is the one thing this script is designed not to do.
if [[ -n $RUNSEAL ]]; then
    now=$(find "$RUNDIR/files/lib/wine" -type f -printf '%s %T@ %p\n' 2>/dev/null | md5sum | cut -d' ' -f1)
    if [[ $now != "$RUNSEAL" ]]; then
        echo "  FAIL the runner tree changed during this run ($RUNSEAL -> $now): a write went through a symlink"
        echo "       $RUNDIR/files/lib/wine -- restore it from a pristine copy before running anything else"
        exit 1
    fi
    echo "  runner tree: unchanged"
fi
echo "  now: start_mabi.sh status, then PLAY. Undo: WINEPREFIX=$PREFIX_DIR $0 --revert"
