#!/usr/bin/env bash
# build/runner-tarball.sh -- turn the runner this project is verified on into the file the installer downloads.
#
#   ./build/runner-tarball.sh                      package ~/Games/runners/wine-12.0rc1-h1, folding in
#                                                  GE-Proton11-16's DXVK copies; asset lands in dist/
#   ./build/runner-tarball.sh --runner NAME        which installed runner to package
#   ./build/runner-tarball.sh --gpu NAME|PATH      whose files/lib/wine/{dxvk,vkd3d-proton,nvapi,icu} and
#                                                  files/lib/vkd3d to fold in -- a name under $MABI_RUNNERS or
#                                                  an absolute path ("none" = wine alone, and then
#                                                  core/install_mabi_debian.sh still downloads a GPU build)
#   ./build/runner-tarball.sh --out DIR            where the .tar.xz lands (default: the repo's dist/)
#   ./build/runner-tarball.sh --no-strip           keep debug sections (they are most of the download)
#   ./build/runner-tarball.sh --keep-dev           keep files/include, *.a, pkgconfig and the build tools
#   ./build/runner-tarball.sh --keep-gecko         keep the Mono and Gecko cabinets
#   ./build/runner-tarball.sh --keep-stage         leave the staging copy for inspection
#   MABI_RUNNERS=/path ./build/runner-tarball.sh   a different runners folder (same one the scripts read)
#
# The asset has to be three things at once:
#
#  1. Patched. The identity patch is the reason this runner exists at all, so the script proves the marker is
#     in BOTH arch trees' iphlpapi.dll (same grep the installer uses) before and after packaging. A published
#     runner that silently lacks it is indistinguishable from the real one from the outside.
#  2. Minimal. Measured on this box: `strip --strip-debug` takes i386-windows/icu.dll from 55,011,213 to
#     8,051,074 bytes, and the two *-windows trees hold 1.58 GB of the 1.7 GB install, so debug sections are
#     most of the download. PE .debug_* sections are never loaded, so removing them cannot change what the
#     game sees -- the smoke test at the end still has to build a prefix and run 32-bit cmd.exe, because
#     "cannot change" is a claim about the loader, not about binutils.
#     Dropped by default: files/include (70 MB of headers), *.a import libraries, pkgconfig/cmake, the
#     widl/wrc/wmc/winegcc/winemaker/winebuild/mc toolchain, and files/share/wine/{mono,gecko}. Nothing here
#     is read at run time by this game: the launcher is Electron (it carries its own runtime) and the client
#     is native D3D9, so Wine would only print a " Gecko is not installed" notice for a browser it never opens.
#     Folded in: the GPU copies (dxvk, vkd3d-proton, libvkd3d, nvapi, icu = 130 MB from GE-Proton11-16) so one
#     download covers wine and graphics, which is what start_mabi.sh's `link_src` looks for under
#     $RUNNER/files/lib/wine/dxvk when the runner is also the GPU build.
#  3. Quiet about its origin. --prefix is baked into bin/wine, bin/wineserver and the unix-side libraries, so
#     a runner installed under a home folder publishes that username in the shipped bytes. Build it with
#     `--build-prefix /opt/mabinogi-runner` (build/wine12-h1.sh) and scan here for a match; the scan also
#     refuses any Nexon / Mabinogi / BlackCipher material, which has no business being in a Wine build.
#
# Reproducibility: the tarball carries BUILD/ with this script, build/wine12-h1.sh, the identity patch and the
# build record, plus RUNNERMETA naming the upstream tarball and its sha512. Anyone can rebuild it and compare.
set -uo pipefail

HERE=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
HOME_DIR=${HOME:-/home/$(id -un)}

RUNNERS=${MABI_RUNNERS:-$HOME_DIR/Games/runners}
RUNNER=wine-12.0rc1-h2
GPU=GE-Proton11-16-x86_64
OUT=$ROOT/dist
STRIP=1 KEEP_DEV=0 KEEP_GECKO=0 KEEP_STAGE=0
EXPECTED_DXVK=v3.2-11            # the version the sessions in notes/STATUS.md were measured with

die() { printf '  !!   %s\n' "$*" >&2; exit 1; }
note() { printf '  %-6s %s\n' "$1" "$2"; }

while [ $# -gt 0 ]; do
  case $1 in
    --runner)      [ $# -ge 2 ] || die "--runner needs a folder name"; RUNNER=$2; shift 2 ;;
    --gpu)         [ $# -ge 2 ] || die "--gpu needs a folder name or none"; GPU=$2; shift 2 ;;
    --out)         [ $# -ge 2 ] || die "--out needs a folder"; OUT=$2; shift 2 ;;
    --no-strip)    STRIP=0; shift ;;
    --keep-dev)    KEEP_DEV=1; shift ;;
    --keep-gecko)  KEEP_GECKO=1; shift ;;
    --keep-stage)  KEEP_STAGE=1; shift ;;
    -h|--help)     sed -n '2,44p' "$0"; exit 0 ;;
    *)             die "unknown argument: $1 (--help lists them)" ;;
  esac
done

SRC=$RUNNERS/$RUNNER
[ -x "$SRC/files/bin/wine" ] || die "no runner at $SRC (build one with build/wine12-h1.sh)"
# Resolve a linked runner before anything copies it. Measured with wine-12.0rc1-h4 linked from
# ~/Games/runners into ~/Games/ship-runners: `cp -a` copied the *link*, so the stage was a symlink,
# `du -sm` read 0 MB ("staged size 0 MB -> 0 MB"), tar wrote a 216-byte asset, and every later check still
# passed -- the extracted link pointed back at the real tree on this machine, so wine --version, wineboot and
# the 32-bit cmd.exe smoke test all ran from the source the asset does not contain. A publish off that run
# would have handed users a 216-byte download.
if [ -L "$SRC" ]; then
  real=$(readlink -f "$SRC")
  [ -d "$real" ] || die "$SRC is a dangling symlink"
  printf '  ..     resolving symlinked runner %s -> %s\n' "$SRC" "$real"
  SRC=$real
fi
GPU_DIR=$([ "${GPU:0:1}" = / ] && printf '%s' "$GPU" || printf '%s/%s' "$RUNNERS" "$GPU")
if [ "$GPU" != none ]; then
  [ -f "$GPU_DIR/files/lib/wine/dxvk/version" ] ||
    die "--gpu $GPU has no files/lib/wine/dxvk; pass --gpu none to ship wine alone"
fi

# ---- 1. the patch has to be in the binaries, in both arches ------------------
# The installer's own test, run here before publishing: the marker is a UTF-16 key name inside iphlpapi.
for arch in x86_64 i386; do
  f=$SRC/files/lib/wine/$arch-windows/iphlpapi.dll
  [ -f "$f" ] || die "$arch-windows/iphlpapi.dll missing: not a both-arch build (the client is 32-bit)"
  grep -qaP 'W\0i\0n\0e\0\\\0I\0d\0e\0n\0t\0i\0t\0y' "$f" ||
    die "$arch-windows/iphlpapi.dll has no Wine\\Identity marker: $RUNNER is not the patched build.
  Do not publish it: an unpatched runner looks identical from the outside and the client then sees this
  box's real hostname, MACs, disks and SMBIOS (notes/STATUS.md measures the difference)."
  note ok "identity patch present: $arch-windows/iphlpapi.dll"
done
[ -d "$SRC/files/lib/wine/i386-windows" ] || die "no i386 tree: the 32-bit client will not run"

# ---- 2. stage a copy; never touch the runner a session may be using ---------
STAGE=$(mktemp -d "$HOME_DIR/Games/build/runner-tarball.XXXXXX") ||
  die "cannot make a staging folder in $HOME_DIR/Games/build"
trap '[ "$KEEP_STAGE" = 1 ] || rm -rf "$STAGE"' EXIT
printf '  ..     staging %s\n' "$SRC"
cp -a "$SRC" "$STAGE/$RUNNER" || die "staging copy failed"
TREE=$STAGE/$RUNNER
before=$(du -sm "$TREE" | cut -f1)
# The stage has to be a real tree, in files and in bytes, before anything is folded in, stripped or packed.
# Measured shapes for one both-arch build: the stripped h4 install is 536 MB / 1818 files (1510 of them ELF or
# PE images); the same build before stripping is ~1.7 GB in the same file count, because the two *-windows
# trees are mostly PE debug sections. So the file count is the stable bound and the byte count is only a
# floor. A symlinked stage shows up as ~0 MB in ~0 files.
# Why the symlink case is not just a bad asset: with TREE a symlink, `find "$TREE/files"` descends into the
# *source*, so the strip step edited the runner in place. Measured on wine-12.0rc1-h4: the live tree went
# 1.7 GB -> 536 MB across a run whose stage was a symlink, while "1510 images stripped" looked normal.
staged=$(find "$TREE" -type f | wc -l)
[ "$staged" -gt 1000 ] && [ "$before" -ge 300 ] ||
  die "staged tree is $before MB in $staged files -- a both-arch wine build is 1818 files / 536 MB stripped, ~1.7 GB unstripped. A symlinked, empty or half-copied source looks like this, and past this point the strip step would follow the link and rewrite the runner this prefix is verified on."
note ok "staged $staged files, $before MB"

# ---- 3. fold in the GPU copies so one download is enough -------------------
if [ "$GPU" != none ]; then
  for d in files/lib/wine/dxvk files/lib/wine/vkd3d-proton files/lib/vkd3d files/lib/wine/nvapi files/lib/wine/icu; do
    [ -d "$GPU_DIR/$d" ] && cp -a "$GPU_DIR/$d" "$TREE/$d" || true
  done
  ver=$(sed -n 's/.*dxvk (\(v[^)]*\)).*/\1/p' "$TREE/files/lib/wine/dxvk/version" | head -1)
  [ -n "$ver" ] || die "folded in DXVK but its version marker is unreadable"
  case $ver in "$EXPECTED_DXVK"*) note ok "DXVK $ver folded in from $GPU" ;;
    *) note note "DXVK $ver folded in; the verified sessions used $EXPECTED_DXVK" ;; esac
fi

# ---- 4. strip symbol tables and debug sections ---------------------------
# --strip-all rather than --strip-debug: --strip-debug alone takes i386 icu.dll from 55,011,213 to 8,051,074
# bytes but leaves the COFF symbol tables, and on this build those tables carry the build root's path (12
# copies of .../wine-12.0-rc1/dlls/imm32/imm.c inside imm32.dll). --strip-all removes them too: imm32.dll
# 657,066 -> 131,086 bytes. Wine's loader reads PE section headers, not COFF symbols, so this is invisible at
# run time -- and the smoke test at the end of this script is what has to show that, not this comment.
if [ "$STRIP" = 1 ]; then
  printf '  ..     stripping symbol tables and debug sections (most of the download)\n'
  nstrip=$(find "$TREE/files" -type f \( -name '*.dll' -o -name '*.exe' -o -name '*.sys' -o -name '*.so' \) | wc -l)
  find "$TREE/files" -type f \( -name '*.dll' -o -name '*.exe' -o -name '*.sys' -o -name '*.so' \) -print0 |
    xargs -0 -P"$(nproc 2>/dev/null || echo 4)" -I{} sh -c 'strip --strip-all "$1" 2>/dev/null || true' _ {}
  note ok "$nstrip images stripped"
fi

# ---- 5. trim what the game never reads ------------------------------------
if [ "$KEEP_DEV" = 0 ]; then
  rm -rf "$TREE/files/include" "$TREE/files/lib/pkgconfig" "$TREE/files/lib/cmake"
  find "$TREE/files/lib" -name '*.a' -delete 2>/dev/null
  for t in widl wrc wmc winegcc wineg++ winecpp winemaker winebuild mc wineheap undine; do rm -f "$TREE/files/bin/$t"; done
  note ok "dropped include/, *.a, pkgconfig/cmake and the widl/wrc/winegcc toolchain"
fi
if [ "$KEEP_GECKO" = 0 ]; then
  rm -rf "$TREE/files/share/wine/mono" "$TREE/files/share/wine/gecko"
  note ok "dropped the Mono and Gecko cabinets (this launcher is Electron, the client is D3D9)"
fi
after=$(du -sm "$TREE" | cut -f1)
note ok "staged size ${before} MB -> ${after} MB"

user=$(id -un)
# ---- 6. BUILD/ provenance inside the asset, plus RUNNERMETA ---------------
mkdir -p "$TREE/BUILD"
cp "$HERE/wine12-h1.sh" "$HERE/runner-tarball.sh" "$TREE/BUILD/" 2>/dev/null
[ -f "$SRC/.mabi-build" ] && cp "$SRC/.mabi-build" "$TREE/BUILD/mabi-build"
# Every patch the build record names has to be inside the asset, at the hash the record claims. The record is
# the provenance: a build that names a patch nobody shipped is a build no one can reproduce, and a patch whose
# bytes differ from the record is not the patch that was compiled.
missing=''; mism=''
if [ -f "$SRC/.mabi-build" ]; then
  while read -r kind name rest; do
    [ "$kind" = patch ] || continue
    if [ ! -f "$HERE/$name" ]; then missing+=" $name"; continue; fi
    cp "$HERE/$name" "$TREE/BUILD/"
    have=$(md5sum "$TREE/BUILD/$name" | cut -d' ' -f1)
    want=${rest#md5 }; want=${want%% *}
    [ -z "$want" ] || [ "$have" = "$want" ] || mism+=" $name(record=$want here=$have)"
  done < "$SRC/.mabi-build"
fi
[ -z "$missing" ] || die "$RUNNER's build record names patches that are not in build/:$missing -- the asset could not be rebuilt from what ships in it"
[ -z "$mism" ] || die "patch bytes differ from the build record:$mism"
# What the compiled binaries actually prove, by marker. Note that the SMBIOS half has no printable marker in
# ntdll.so (the key name is a wide literal that a strings scan misses), so it is verified by behaviour on a
# running prefix -- core/start_mabi.sh identity verify -- and this file says so instead of claiming it.
idmark=$(grep -qaP 'W\0i\0n\0e\0\\\0I\0d\0e\0n\0t\0i\0t\0y' "$TREE/files/lib/wine/x86_64-windows/iphlpapi.dll" 2>/dev/null && echo yes || echo NO)
idmark32=$(grep -qaP 'W\0i\0n\0e\0\\\0I\0d\0e\0n\0t\0i\0t\0y' "$TREE/files/lib/wine/i386-windows/iphlpapi.dll" 2>/dev/null && echo yes || echo NO)
envmark=$(grep -ca WINE_HIDE_ENV "$TREE/files/lib/wine/x86_64-unix/ntdll.so" 2>/dev/null || echo 0)
# The scripts we ship inside the archive are ours, and ours quote local paths - the measurement recorded in
# wine12-h1.sh names the build root that was found baked into a PE's .rdata, and this script's own failure
# message does the same. In the copies only, rewrite those two spellings to "$HOME", which is what the scripts
# mean at run time; the binaries are what they are, and the scan below is what keeps them honest.
sed -i "s#$HOME_DIR#\$HOME#g; s#/home/$user#\$HOME#g" "$TREE/BUILD/"*.sh 2>/dev/null
{
  printf 'runner        %s\n' "$RUNNER"
  printf 'wine          %s\n' "$("$TREE/files/bin/wine" --version 2>/dev/null)"
  printf 'packaged      %s by %s\n' "$(date -Is)" "$(uname -srm)"
  printf 'dxvk          %s\n' "$(cat "$TREE/files/lib/wine/dxvk/version" 2>/dev/null || echo none)"
  printf 'identity      iphlpapi reads HKLM\\Software\\Wine\\Identity: x86_64=%s i386=%s\n' "$idmark" "$idmark32"
  printf 'environment   ntdll hides the Unix environment (WINE_HIDE_ENV marker): %s\n' "$([ "${envmark:-0}" -gt 0 ] && echo present || echo absent)"
  printf 'smbios        the firmware table follows the same key; prove it on a prefix with\n'
  printf '              core/start_mabi.sh identity verify (6 of 6 claimed strings, no host DMI value)\n'
  printf 'strip         %s\n' "$([ "$STRIP" = 1 ] && echo "--strip-all on every dll/exe/sys/so" || echo kept)"
  printf 'trimmed       %s\n' "$([ "$KEEP_DEV" = 0 ] && echo "include/, *.a, pkgconfig, cmake, widl/wrc/wmc/winegcc/winemaker/winebuild/mc" || echo nothing); $([ "$KEEP_GECKO" = 0 ] && echo "share/wine/mono, share/wine/gecko" || echo "")"
  printf 'build recipe  BUILD/wine12-h1.sh (upstream tarball + sha512 pinned inside) and BUILD/*.patch, one per\n'
  printf '              patch line in BUILD/mabi-build, each at the md5 that record states\n'
  printf 'source        Wine is LGPL 2.1; the upstream tarball is named in BUILD/mabi-build and every patch that\n'
  printf '              record lists is included here, so this binary can be rebuilt from these files.\n'
  printf 'what it adds  the registry-driven machine identity (SMBIOS via GetSystemFirmwareTable, storage\n'
  printf '              serials, adapter names/MACs, computer name, version keys). Nothing else: no game,\n'
  printf '              launcher or anti-cheat file is part of this build.\n'
  printf 'copies        BUILD/*.sh are path-normalized copies: where the packaging machine wrote its own home\n'
  printf '              folder, the shipped copy says $HOME. Binaries are not edited by hand, ever.\n'
} > "$TREE/RUNNERMETA"
cat > "$TREE/MABI_RUNNER_README.txt" <<TXT
Wine build for the Mabinogi Linux setup, packaged by build/runner-tarball.sh.

Install it as <runners>/$RUNNER with files/ inside, which is the layout
core/start_mabi.sh and core/install_mabi_debian.sh expect (they call
\$RUNNERS/\$RUNNER/files/bin/wine  --  i.e. under the runners folder your setup scripts use.

Run RUNNERMETA for what is in here and how to rebuild it. The patch it carries
makes Wine answer machine-identity questions from the prefix registry instead of
from the host; the reason and the measurements live in notes/STATUS.md in the
repository (https://github.com/ETomberg391/Mabi-on-Linux), which also holds the
scripts that build this tree.

This archive contains no Nexon, Mabinogi, launcher or anti-cheat material.
TXT

# ---- 7. refuse to publish a build that talks about this machine or this game
hits=$(grep -rl -e "$HOME_DIR" -e "/home/$user" -e "/home/$user/" "$TREE" 2>/dev/null | head -6)
if [ -n "$hits" ]; then
  die "the staged tree still contains this machine's paths:
$(printf '%s\n' "$hits" | sed 's/^/    /')
  Rebuild with: build/wine12-h1.sh --build-prefix /opt/mabinogi-runner (the baked prefix is only a
  fallback -- a strace run showed a moved copy opens only its own ../lib/wine path)."
fi
# Case-sensitive on purpose: a case-insensitive pass matches stock Wine text (mshtml.h carries 12 `ngClient`
# substrings, bdaiface.h 35 `ngService` ones) and would stop an honest build.
game=$(find "$TREE" -iname '*nexon*' -o -iname '*mabinogi*' -o -iname '*blackcipher*' -o -iname '*client.exe*' | head -6)
hits=$(grep -rlE 'Nexon|Mabinogi|BlackCipher|BlackCall|BlackXchg|NGClient|NGService|GameGuard' "$TREE" 2>/dev/null |
       grep -v -e '/BUILD/' -e 'RUNNERMETA' -e 'MABI_RUNNER_README' | head -6)
if [ -n "$game$hits" ]; then
  die "the staged tree contains game / anti-cheat material:
$(printf '%s\n' $game $hits | sed 's/^/    /')"
fi
note ok "no machine paths, no game material in the tree"

# ---- 8. pack --------------------------------------------------------------
mkdir -p "$OUT"
asset=$OUT/$RUNNER.tar.xz
printf '  ..     packing %s\n' "$asset"
XZ_OPT=-T0 tar -cJf "$asset" -C "$STAGE" "$RUNNER" || die "tar failed"
(cd "$OUT" && sha512sum "$(basename "$asset")" > "$(basename "$asset").sha512sum") || die "sha512 failed"
note ok "$(du -h "$asset" | cut -f1) asset, $(cat "$asset.sha512sum" | cut -c1-32)…"

# ---- 9. smoke test the packed tree in a path the build never knew about ----
V=$STAGE/verify
mkdir -p "$V"
tar -xJf "$asset" -C "$V" || die "the asset does not extract"
VW=$V/$RUNNER/files/bin
VP=$STAGE/verify-pfx
[ -x "$VW/wine" ] || die "extracted asset has no files/bin/wine"
# The archive itself has to hold the tree. This is the check that would have caught the 216-byte h4 asset:
# everything after it (wine --version, wineboot, 32-bit cmd.exe, the strace relocatability probe) follows the
# extracted symlink back to the runner on this machine, so a symlink-packed asset is green all the way down.
xfiles=$(find "$V" -type f | wc -l)
# Measured shape: 1818 staged files plus the ~35 GPU files folded in, so ~1850; the bound is 1000, far above
# what a symlink-packed archive extracts (1 file).
[ "$xfiles" -gt 1000 ] ||
  die "the extracted asset holds only $xfiles files at $(du -h "$asset" | cut -f1): the archive does not contain the tree (a real one extracts ~1850 files at ~128 MB). Every later check would still pass here, because the extracted entry points at the runner on this machine."
note ok "extracted asset holds $xfiles files"
vver=$("$VW/wine" --version 2>&1 | tail -1)
WINEPREFIX=$VP WINEDEBUG=-all "$VW/wineboot" -i -u >/dev/null 2>&1 || die "extracted runner cannot build a prefix (wineboot)"
v1=$(WINEPREFIX=$VP WINEDEBUG=-all "$VW/wine" cmd /c ver 2>/dev/null | tr -d '\r' | tail -1)
v2=$(WINEPREFIX=$VP WINEDEBUG=-all "$VW/wine" 'C:\windows\syswow64\cmd.exe' /c 'echo %PROCESSOR_ARCHITEW6432%' 2>/dev/null | tr -d '\r')
grep -qaP 'W\0i\0n\0e\0\\\0I\0d\0e\0n\0t\0i\0t\0y' "$V/$RUNNER/files/lib/wine/i386-windows/iphlpapi.dll" ||
  die "after stripping, the 32-bit iphlpapi.dll lost the identity marker"
baked=$(sed -n 's/^baked_prefix //p' "$TREE/BUILD/mabi-build" 2>/dev/null | head -1)
strace_opens=''
if command -v strace >/dev/null && [ -n "$baked" ]; then
  strace_opens=$(strace -f -e trace=openat -qq env WINEPREFIX=$VP WINEDEBUG=-all "$VW/wine" cmd /c ver 2>&1 >/dev/null |
                 grep -c "$baked" || true)
fi
WINEPREFIX=$VP "$VW/wineserver" -w >/dev/null 2>&1
note ok "extracted: $vver | wineboot ok | $v1 | wow64 $v2 | identity marker intact"
[ -n "$strace_opens" ] && note ok "strace: $strace_opens opens under the baked prefix $baked (0 = fully relocatable)"

echo
echo "asset   $asset  ($(du -h "$asset" | cut -f1))"
echo "sha512  $(cut -d' ' -f1 "$asset.sha512sum")"
echo "sidecar $asset.sha512sum   (core/install_mabi_debian.sh fetches \$url.sha512sum and verifies it)"
echo
echo "publish it as a release asset with this exact file name, then the installer's"
echo "wine-12.0rc1-h* branch finds it:"
echo "  https://github.com/ETomberg391/Mabi-on-Linux/releases/download/runner-$RUNNER/$RUNNER.tar.xz"
echo "  web UI: create the tag runner-$RUNNER, attach $RUNNER.tar.xz and $RUNNER.tar.xz.sha512sum"
echo "  or:  gh release create runner-$RUNNER --title 'runner $RUNNER' '$asset' '$asset.sha512sum'"
echo "never commit the archive itself: it is a release asset, not repository content."
