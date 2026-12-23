#!/usr/bin/env bash
# build/wine12-h1.sh -- rebuild the wine build this project is verified on.
#
#   ./build/wine12-h1.sh                 fetch, patch, compile, install (~30-60 min, 1.7 GB installed)
#   ./build/wine12-h1.sh --check         everything except compiling: fetch, verify, patch, configure
#   ./build/wine12-h1.sh --name NAME     install as ~/Games/runners/NAME (default wine-12.0rc1-h5)
#   MABI_RUNNERS=/path ./build/wine12-h1.sh    a different runner folder (same one the scripts read)
#   ./build/wine12-h1.sh --build-prefix PATH  the prefix to bake into the binaries (default: where it is
#                                            installed). Before publishing a tarball, use a neutral PATH
#                                            like /opt/mabinogi-runner: the baked string otherwise carries
#                                            the building machine's home folder, username and all.
#   MABI_BUILD_JOBS=N MABI_BUILD_NICE=N       compile load; build while the game is running with 6/19
#
# Why this has to be compiled rather than downloaded: the pairing that plays Mabinogi on this box is
# wine-12.0-rc1 with build/wine-12.0rc1-identity.patch, build/wine-12.0rc1-smbios.patch,
# build/wine-12.0rc1-env.patch and build/wine-12.0rc1-lfh.patch applied. h4 pairs with
# GE-Proton11-16's DXVK v3.2-11; h5 pairs with GE-Proton11-17's v3.2-24 -- see "The configuration
# verified working on this box" in core/README.md. The first three patches change what the Windows
# API says about the machine:
# GetSystemFirmwareTable (SMBIOS), the storage-device identity behind IOCTL_STORAGE_QUERY_PROPERTY,
# adapter names/MACs from iphlpapi, volume serials, the computer name and the version keys -- the
# values an anti-cheat client folds into a machine fingerprint. notes/STATUS.md carries the
# measurements.
#
# The fourth patch (h5) is the LFH heap fix from GE-Proton11-12 / Wine bug 60589 / MR 12472: a
# partially used group whose other blocks are freed stayed unlinked while one block lived, so the
# heap could grow without bound. It is internal ntdll allocator behaviour, matches Windows, and adds
# no module, export or environment surface. It is not compiled into h4.
#
# The compiler flags are part of the result, not cosmetics: -g0 -fno-ident
# -ffile-prefix-map=<src>=. and -Wl,--build-id=none keep the compiler banner and an ELF build-id out of what
# gets shipped. They do not scrub everything: measured on the first build of this recipe, the shipped PE DLLs
# still carried the *build root* in their .rdata - 12 copies of
# /home/dundell/Games/build/wine-12.0-rc1/dlls/imm32/imm.c inside imm32.dll, 23 inside ntoskrnl.exe - so
# MABI_BUILDDIR has to be neutral too when the tree is going to be published (build in /var/tmp/... rather
# than under a home folder). --enable-archs=i386,x86_64 is not optional either: the Mabinogi client is
# 32-bit, so it needs the i386 tree (wow64 on wine 12).
#
# Two builds of one recipe are not byte-identical, so do not try to prove provenance by md5: i386 ntdll.dll
# came out at the same size both times (3,736,030 bytes) with 1,643,850 bytes differing, and after
# `strip --strip-debug` both were 1,056,812 bytes and still differed. What identifies a build is the record
# written into .mabi-build: upstream tarball sha512, patch md5, the flags, the toolchain.
#
# --prefix is baked as an absolute path into bin/wine, bin/wineserver and the unix-side libraries, so a build
# installed under a home folder publishes that username in the shipped bytes. It is a fallback, not a lookup:
# measured with strace, a copy at ~/Games/reloc-test/w opened only its own .../w/files/bin/../lib/wine/... and
# zero files under the baked path, then built a prefix and ran 32-bit cmd.exe there. So --build-prefix changes
# nothing about how the runner runs; it only decides what the binary says about where it was built.
#
# Needs (Debian-family): curl, tar, xz, patch, make, gcc, bison, flex, pkg-config and the -dev packages
# wine links against; the script lists the apt command and checks the ones that break the build outright.
set -uo pipefail

HERE=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
HOME_DIR=${HOME:-/home/$(id -un)}

WINE_VERSION=12.0-rc1
UPSTREAM=https://dl.winehq.org/wine/source/12.0/wine-$WINE_VERSION.tar.xz
# pinned from the download this box was built from; `sha512sum` of the tarball
UPSTREAM_SHA512=11b392765c1baccc1cd904f9fa5857bb25557c781ee23e51ef38a6022c7ad843f0609418dbc03fc5fee0b15185bd9b5913ac3eb84e82e352f1a71df22e01fde8
PATCH=$HERE/wine-12.0rc1-identity.patch
PATCH2=$HERE/wine-12.0rc1-smbios.patch
PATCH3=$HERE/wine-12.0rc1-env.patch
PATCH4=$HERE/wine-12.0rc1-lfh.patch

RUNNERS=${MABI_RUNNERS:-$HOME_DIR/Games/runners}
# MABI_BUILDDIR also picks *where* the tree lives, and that matters for publishing: the source path is
# baked into builtin DLLs by bundled sub-builds (libs/ffmpeg inside resampledmo.dll) that do not take the
# -ffile-prefix-map below, and build/runner-tarball.sh refuses an asset that names this machine. Build a
# shippable runner with MABI_BUILDDIR=/var/tmp/mabi-winebuild, or any path with no user name in it.
BUILDROOT=${MABI_BUILDDIR:-$HOME_DIR/Games/build}
CACHE=$BUILDROOT/cache
NAME=wine-12.0rc1-h5
MODE=build

die() { printf 'wine12-h1.sh: %s\n' "$*" >&2; exit 1; }
note() { printf '  %-6s %s\n' "$1" "$2"; }

while [ $# -gt 0 ]; do
  case $1 in
    --check)      MODE=check; shift ;;
    --name)       [ $# -ge 2 ] || die "--name needs a folder name"; NAME=$2; RUNNER_GIVEN=1; shift 2 ;;
    -h|--help)    sed -n '2,36p' "$0"; exit 0 ;;
    --build-prefix) [ $# -ge 2 ] || die "--build-prefix needs a path"; MABI_BUILD_PREFIX=$2; shift 2 ;;
    *)            die "unknown argument: $1 (--check, --name NAME, --build-prefix PATH)" ;;
  esac
done

[ -f "$PATCH" ] || die "missing $PATCH - the patch lives in the repository next to this script"
[ -f "$PATCH4" ] || die "missing $PATCH4 - the patch lives in the repository next to this script"
command -v curl >/dev/null || die "curl missing"
command -v tar   >/dev/null || die "tar missing"
command -v patch >/dev/null || die "patch missing (sudo apt-get install -y patch)"
command -v i686-w64-mingw32-gcc >/dev/null || die "i686-w64-mingw32-gcc missing (sudo apt-get install -y gcc-mingw-w64-i686 gcc-mingw-w64-x86-64) -- Wine 12 --enable-archs=i386,x86_64 needs the i386 PE compiler"
command -v x86_64-w64-mingw32-gcc >/dev/null || die "x86_64-w64-mingw32-gcc missing (sudo apt-get install -y gcc-mingw-w64-i686 gcc-mingw-w64-x86-64) -- Wine 12 --enable-archs=i386,x86_64 needs the x86_64 PE compiler"

# Which libraries to insist on is a measured question, not a guess: the list below is every pkg-config
# module that was present on the box this runner was built on. The second list was absent there and the
# build still succeeded (Wine's configure turns those features off), so they are reported and tolerated.
# xcomposite is not optional for this runner: without libxcomposite-dev, configure disables
# XComposite in winex11.so and the Nexon/Electron D3D11 windows paint solid black on
# KWin/XWayland (h5 build, 2026-12-20). Keep it required so a missing dev package fails loudly.
hard="vulkan x11 xcb xcursor xi xrandr xcomposite gl gnutls gstreamer-1.0 gstreamer-video-1.0"
soft="xinerama cups libdbus-1 openssl asound wayland pcap"
missing='' optional=''
for pkg in $hard; do pkg-config --exists "$pkg" 2>/dev/null || missing="$missing $pkg"; done
for pkg in $soft; do pkg-config --exists "$pkg" 2>/dev/null || optional="$optional $pkg"; done
[ -n "$optional" ] && printf '  note   optional modules absent (their Wine features get disabled):%s\n' "$optional"
if [ -n "$missing" ]; then
  printf '  missing required modules:%s\n' "$missing"
  die "install them and re-run:
    sudo apt-get install -y build-essential bison flex pkg-config curl patch xz-utils \
      gcc-mingw-w64-i686 gcc-mingw-w64-x86-64 \
      libvulkan-dev libgl-dev libgnutls28-dev libgstreamer1.0-dev \
      libgstreamer-plugins-base1.0-dev libx11-dev libxcursor-dev libxi-dev libxrandr-dev \
      libxcomposite-dev libpulse-dev libudev-dev libfreetype-dev libfontconfig1-dev libxkbcommon-dev
    and the optional ones if you want the extra features:
      libxinerama-dev libcups2-dev libdbus-1-dev libssl-dev libasound2-dev libwayland-dev libpcap-dev"
fi
# No 32-bit host toolchain is needed, and this box has none: on wine 12 the 32-bit Windows side is built as
# PE (dlls/wow64, dlls/wow64cpu, dlls/wow64win) and runs on the 64-bit ntdll, which is why the installed tree
# has files/lib/wine/i386-windows and no i386 ELF library anywhere. The 32-bit proof is the post-install check
# below, not a compile probe -- the Mabinogi client is a 32-bit PE.
note ok "host has what wine 12 needs (32-bit is PE-only through wow64, no -m32 toolchain)"

mkdir -p "$CACHE" "$BUILDROOT"
# A wine build with both arch trees is ~7 GiB of objects plus a 1.7 GiB install, and finding the disk full
# at the end of it is the worst time to learn.
free=$(df -Pk "$BUILDROOT" 2>/dev/null | awk 'NR==2{print $4}')
[ "${free:-0}" -ge 12582912 ] ||
  die "not enough room to build: $(awk -v k="${free:-0}" 'BEGIN{printf "%.1f", k/1048576}') GiB free under $BUILDROOT, and a build needs about 12 GiB"
TARBALL=$CACHE/$(basename "$UPSTREAM")
if [ ! -f "$TARBALL" ]; then
  printf '  ..     fetching %s (~45 MB)\n' "$(basename "$UPSTREAM")"
  curl -fsSL --retry 3 -o "$TARBALL.part" "$UPSTREAM" || { rm -f "$TARBALL.part"; die "download failed: $UPSTREAM"; }
  mv "$TARBALL.part" "$TARBALL"
fi
have=$(sha512sum "$TARBALL" | awk '{print $1}')
[ "$have" = "$UPSTREAM_SHA512" ] ||
  die "checksum mismatch for $TARBALL
    expected $UPSTREAM_SHA512
    got      $have
  Replace UPSTREAM_SHA512 in this script only if you meant to build a different tarball."
note ok "tarball sha512 matches the pinned value"

SRC=$BUILDROOT/wine-$WINE_VERSION
OBJ=$BUILDROOT/${NAME}
DEST=$RUNNERS/$NAME
# What configure bakes, which is not necessarily where the tree lands (see the --build-prefix note above).
BAKE=${MABI_BUILD_PREFIX:-$DEST}
if [ ! -d "$SRC" ]; then
  printf '  ..     extracting to %s\n' "$SRC"
  tmp=$(mktemp -d "$BUILDROOT/extract.XXXXXX") || die "cannot make a scratch folder in $BUILDROOT"
  tar -xf "$TARBALL" -C "$tmp" || { rm -rf "$tmp"; die "extract failed"; }
  mv "$tmp/wine-$WINE_VERSION" "$SRC" || { rm -rf "$tmp"; die "unexpected tarball layout"; }
  rm -rf "$tmp"
fi

# The patch is what makes this build the one that was tested. Apply it to a clean tree, and refuse to
# build a tree it does not apply to: a silently unpatched runner looks identical to a patched one from
# outside, which is the failure mode worth the extra minute of checking.
cd "$SRC" || die "cannot enter $SRC"
if patch -p1 --dry-run --forward --silent < "$PATCH" >/dev/null 2>&1; then
  patch -p1 --forward --silent < "$PATCH" >/dev/null || die "patch failed to apply"
  note ok "identity patch applied (18 files)"
elif patch -p1 --dry-run --reverse --silent < "$PATCH" >/dev/null 2>&1; then
  note ok "identity patch already applied to $SRC"
else
  die "$SRC does not accept build/wine-12.0rc1-identity.patch - it is not a pristine wine-$WINE_VERSION tree.
  Move it aside and re-run; do not build a runner you cannot prove is patched."
fi

# The second patch is the SMBIOS half of the same job: create_smbios_data() in ntdll reads
# /sys/class/dmi/id/*, which names the physical machine, and it has to answer out of the same
# HKLM\Software\Wine\Identity\SMBIOS key that programs/wineboot/wineboot.c feeds into
# HKLM\HARDWARE\DESCRIPTION\System\BIOS. Without it a prefix reports one machine to the registry and
# another to GetSystemFirmwareTable, which is a sharper signal than telling the truth. It is a delta
# over the identity patch, so the order below matters and the same proof applies to it.
if patch -p1 --dry-run --forward --silent < "$PATCH2" >/dev/null 2>&1; then
  patch -p1 --forward --silent < "$PATCH2" >/dev/null || die "smbios patch failed to apply"
  note ok "smbios patch applied (ntdll/unix/system.c, 4 hunks)"
elif patch -p1 --dry-run --reverse --silent < "$PATCH2" >/dev/null 2>&1; then
  note ok "smbios patch already applied to $SRC"
else
  die "$SRC does not accept build/wine-12.0rc1-smbios.patch - it needs the identity patch applied first."
fi

# The third patch is the environment half. Measured with a probe inside a Windows process on this box
# (GetEnvironmentStringsW, tools/winesysprobe.c), the environment block a process is handed held 155
# variables: Wine's own names plus the invoking shell's whole set - HOME, PATH, PWD under WINE_HOST_,
# USER, LOGNAME, DISPLAY, XAUTHORITY, DBUS_SESSION_BUS_ADDRESS, SSH_AUTH_SOCK, TERM, LANG, the desktop
# session's keys. The patch stops importing the Unix environment at all; the Windows shape of the block
# is synthesized from the registry, so the count drops to 45 with no host path, no username beyond the
# prefix's own, and no DXVK_/VK_/__NV_ names in it. It is not just tidiness: an anti-cheat client that
# enumerates its own environment reads all of that. What stays are Wine's channel variables
# (WINEDATADIR, WINEHOMEDIR, WINECONFIGDIR, WINELOADER, WINEDLLDIR0, WINEUSERNAME, WINEUSERLOCALE) - they
# have Windows-side consumers, and gating them out kills prefix creation outright (kernel32 not found).
# WINE_HIDE_ENV=0 restores the upstream import for a comparison run.
if patch -p1 --dry-run --forward --silent < "$PATCH3" >/dev/null 2>&1; then
  patch -p1 --forward --silent < "$PATCH3" >/dev/null || die "env patch failed to apply"
  note ok "env patch applied (ntdll/unix/env.c: no Unix environment imported into the app block)"
elif patch -p1 --dry-run --reverse --silent < "$PATCH3" >/dev/null 2>&1; then
  note ok "env patch already applied to $SRC"
else
  die "$SRC does not accept build/wine-12.0rc1-env.patch - it is not a pristine wine-$WINE_VERSION tree."
fi

# The fourth patch is the LFH allocator fix from GE-Proton11-12 / Wine bug 60589 (MR 12472),
# rebased onto Wine 12.0-rc1's heap.c. It only changes ntdll's free-block reuse; it does not touch
# identity, SMBIOS, the environment block, or any exported API.
if patch -p1 --dry-run --forward --silent < "$PATCH4" >/dev/null 2>&1; then
  patch -p1 --forward --silent < "$PATCH4" >/dev/null || die "lfh patch failed to apply"
  note ok "lfh patch applied (ntdll/heap.c: partially used LFH groups return to their bin on first free)"
elif patch -p1 --dry-run --reverse --silent < "$PATCH4" >/dev/null 2>&1; then
  note ok "lfh patch already applied to $SRC"
else
  die "$SRC does not accept build/wine-12.0rc1-lfh.patch - it needs a pristine wine-$WINE_VERSION tree."
fi

FLAGS=(CC=gcc
  "CFLAGS=-O2 -g0 -fno-ident -ffile-prefix-map=$SRC=. -ffile-prefix-map=$OBJ=."
  "CXXFLAGS=-O2 -g0 -fno-ident -ffile-prefix-map=$SRC=. -ffile-prefix-map=$OBJ=."
  LDFLAGS=-Wl,--build-id=none)
CFG=(--prefix="$BAKE/files" --enable-archs=i386,x86_64 "${FLAGS[@]}")

if [ "$MODE" = check ]; then
  TRY=$(mktemp -d "$BUILDROOT/wine12-check.XXXXXX")
  printf '  ..     configuring a scratch build (--check does not compile)\n'
  ( cd "$TRY" && "$SRC/configure" "${CFG[@]}" ) >"$TRY/configure.out" 2>&1
  rc=$?
  grep -iE '^configure: (error|.*not found)' "$TRY/configure.out" | head -8 | sed 's/^/    /'
  rm -rf "$TRY"
  [ $rc -eq 0 ] || die "configure failed (rc $rc) - the -dev packages above are incomplete"
  note ok "configure succeeded with the verified flags; source tree is patched"
  echo
  echo "ready to compile: $0"
  exit 0
fi

mkdir -p "$OBJ"
printf '  ..     configuring in %s\n' "$OBJ"
( cd "$OBJ" && "$SRC/configure" "${CFG[@]}" ) >"$OBJ/configure.out" 2>&1 ||
  { grep -iE '^configure: (error|.*not found)' "$OBJ/configure.out" | head -8 | sed 's/^/    /'; die "configure failed, see $OBJ/configure.out"; }
note ok "configured"

NPROC=${MABI_BUILD_JOBS:-$(nproc 2>/dev/null || echo 4)}
NICE=${MABI_BUILD_NICE:-0}
printf '  ..     compiling with -j%s nice -n%s (this is the slow part; log: %s/make.log)\n' "$NPROC" "$NICE" "$OBJ"
( cd "$OBJ" && nice -n"$NICE" make -j"$NPROC" ) >"$OBJ/make.log" 2>&1 ||
  { tail -12 "$OBJ/make.log" | sed 's/^/    /'; die "make failed, full log: $OBJ/make.log"; }
# autoconf installs into $(DESTDIR)$(prefix). When the baked prefix is not where the tree lands (the
# --build-prefix route), that prefix belongs to the system, so stage the install under the build folder and
# move the files/ tree into place. Measured: with a baked /opt/mabinogi-runner, a plain `make install` died at
# `error: mkdir /opt/mabinogi-runner : Permission denied` at the very end of a 34-minute compile.
if [ "$BAKE" = "$DEST" ]; then
  ( cd "$OBJ" && make install ) >"$OBJ/install.log" 2>&1 ||
    { tail -12 "$OBJ/install.log" | sed 's/^/    /'; die "make install failed"; }
else
  STAGED=$OBJ/destdir
  rm -rf "$STAGED"; mkdir -p "$STAGED"
  printf '  ..     installing into %s, then moving it into place (the baked prefix %s is not this folder)\n' "$STAGED" "$BAKE"
  ( cd "$OBJ" && make install DESTDIR="$STAGED" ) >"$OBJ/install.log" 2>&1 ||
    { tail -12 "$OBJ/install.log" | sed 's/^/    /'; die "make install DESTDIR=$STAGED failed"; }
  mkdir -p "$DEST/files" || die "cannot create $DEST/files"
  cp -a "$STAGED$BAKE/files/." "$DEST/files/" || die "could not move the staged install into $DEST/files"
  rm -rf "$STAGED"
fi

[ -x "$DEST/files/bin/wine" ] || die "installed but $DEST/files/bin/wine is missing"
[ -d "$DEST/files/lib/wine/i386-windows" ] || die "installed without the i386 tree: the 32-bit client will not run"
printf '%s\n' "built $(date -Is) from $(basename "$UPSTREAM") sha512 $UPSTREAM_SHA512" \
              "patch $(basename "$PATCH") md5 $(md5sum "$PATCH" | cut -d' ' -f1)" \
              "patch $(basename "$PATCH2") md5 $(md5sum "$PATCH2" | cut -d' ' -f1)" \
              "patch $(basename "$PATCH3") md5 $(md5sum "$PATCH3" | cut -d' ' -f1)" \
              "patch $(basename "$PATCH4") md5 $(md5sum "$PATCH4" | cut -d' ' -f1)" \
              "flags ${FLAGS[*]//$SRC/.} --enable-archs=i386,x86_64" \
              "baked_prefix $BAKE/files (a fallback only: wine loads from its own location, verified by strace)" \
              "toolchain $(gcc -dumpversion) $(uname -srm)" > "$DEST/.mabi-build"

echo
"$DEST/files/bin/wine" --version 2>/dev/null | sed 's/^/  wine    /'
du -sh "$DEST" 2>/dev/null | sed 's/^/  size    /'
echo "  record  $DEST/.mabi-build"
echo
echo "make it the runner for the existing prefix:"
echo "  core/start_mabi.sh stop && core/start_mabi.sh runner $NAME && core/start_mabi.sh play"
echo "or install a fresh prefix with it:"
echo "  core/install_mabi_debian.sh --runner $NAME"
