#!/usr/bin/env bash
# build/appimage.sh -- pack this repository into one AppImage (Debian, Fedora, Arch and SteamOS hosts).
#
#   ./build/appimage.sh [version]      ->  dist/Mabinogi-Launcher-x86_64.AppImage
#
# What goes in: the launcher itself (mabi-launcher.sh, mabi-webview, webview.c, ui/) at the top, core/
# (the installer and the play command) beside it, then AppRun, the .desktop file, the icon and README.md
# -- the payload mirrors the repository. What stays out: the wine build (~1.6 GB) and the game itself --
# the launcher downloads the wine build into ~/Games/runners on first use, and the ~16 GB client comes
# from Nexon's own launcher. The prefix lives in ~/Games/mabinogi, so replacing the AppImage never
# touches an installed game.
#
# Needs: curl, and squashfs-tools (mksquashfs). appimagetool is fetched into build/tools/ when the
# box has none; APPIMAGE_EXTRACT_AND_RUN means no FUSE/kernel module is required.
set -uo pipefail
# appimagetool refuses (and in future versions will refuse harder) to pack an AppDir whose files are not
# world-readable, and a staging tree inherits whatever umask the calling shell happens to have - a umask 077
# in the session that runs this script produces a 0600 README.md and a 0700 AppRun. Pin it instead of trusting it.
umask 022

HERE=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
APP=mabinogi
ARCH=x86_64
# The version has to be given, not defaulted. It is written to $APPDIR/version (line 76), which mabi-launcher.sh
# reads into MABI_VERSION (line 47) and the launcher UI prints in its header and probe output. With a date
# default, a build someone forgot to label shipped an About line saying 20261209 next to a release tagged v1.0.8.
VERSION=${1:?usage: build/appimage.sh v1.0.9}
APPDIR=$HERE/AppDir
DIST=$ROOT/dist
TOOL=$HERE/tools/appimagetool.AppImage

die() { printf 'appimage.sh: %s\n' "$*" >&2; exit 1; }
command -v mksquashfs >/dev/null || die "mksquashfs missing: sudo apt-get install -y squashfs-tools"
command -v curl >/dev/null || die "curl missing"
[[ -x $ROOT/core/install_mabi_debian.sh && -x $ROOT/mabi-launcher.sh && -d $ROOT/ui/cgi-bin ]] ||
  die "run this from a checkout that has mabi-launcher.sh, core/ and ui/"

if [ ! -x "$TOOL" ]; then
  mkdir -p "$HERE/tools"
  printf 'fetching appimagetool (one time, ~11 MB)\n'
  curl -fsSL --retry 3 -o "$TOOL.part" \
    "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-$ARCH.AppImage" &&
    mv "$TOOL.part" "$TOOL" && chmod +x "$TOOL" ||
    { rm -f "$TOOL.part"; die "could not fetch appimagetool - install it yourself and re-run"; }
fi

printf 'staging %s (version %s)\n' "$APPDIR" "$VERSION"
rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/share/applications" "$APPDIR/usr/share/icons/hicolor/scalable/apps"

# The launcher's window host is compiled here, so the AppImage always carries one built for the machine
# class it is being made for; with no compiler the checked-in binary ships as it stands.
if command -v gcc >/dev/null 2>&1; then
  gcc -O2 -o "$ROOT/mabi-webview" "$ROOT/webview.c" -ldl || die "could not compile webview.c"
fi
cp -a "$ROOT/core" "$APPDIR/core"
# `identity verify` asks a Windows process what GetSystemFirmwareTable really says, so the payload has to carry a
# probe. Both arches ship prebuilt under core/probe/ (they arrive with the `cp -a core` above and are tracked in
# git): a fresh box has no mingw, and until now the command could only answer "no smbscan64.exe and no mingw to
# build it" there, which left the SMBIOS half of the identity story unverifiable on exactly the machines the
# AppImage is for. The .c goes in as well so a checkout can still rebuild it; build/probe/*.exe stays ignored.
if ls "$ROOT"/build/probe/*.c >/dev/null 2>&1; then
  mkdir -p "$APPDIR/build/probe" && cp "$ROOT"/build/probe/*.c "$APPDIR/build/probe/"
else
  printf 'note: no build/probe/*.c in this checkout - identity verify will run only the prebuilt core/probe copies\n'
fi
if [ ! -x "$APPDIR/core/probe/smbscan64.exe" ]; then
  printf 'note: core/probe/smbscan64.exe missing - identity verify will have to build its probe on the target box\n'
fi
# core/ collects scratch logs while it is being developed; they are not part of the product.
rm -f "$APPDIR/core/nexon_updater_stdout.log" "$APPDIR/core/nexon_updater_stderr.log"
cp -a "$ROOT/ui" "$APPDIR/ui"
cp "$ROOT/mabi-launcher.sh" "$ROOT/mabi-webview" "$ROOT/webview.c" "$ROOT/README.md" "$APPDIR/"
# The interface's http server is busybox, and neither a stock Ubuntu/Debian desktop nor SteamOS ships one:
# an AppImage that answered "sudo pacman -S busybox" at the first screen was not usable for new users.
# Carry our own copy; AppRun puts $APPDIR/usr/bin first on PATH, so it wins wherever the AppImage runs.
# A build host with no busybox (Arch, SteamOS) gets a pinned static one fetched into build/tools/ once.
BUSYBOX=''
if command -v busybox >/dev/null 2>&1; then
  BUSYBOX=$(command -v busybox)
elif [ -x "$HERE/tools/busybox" ]; then
  BUSYBOX=$HERE/tools/busybox
else
  mkdir -p "$HERE/tools"
  printf 'fetching static busybox (one time, ~1.1 MB)\n'
  if curl -fsSL --retry 3 -o "$HERE/tools/busybox.part" \
       'https://busybox.net/downloads/binaries/1.35.0-x86_64-linux-musl/busybox'; then
    if printf '%s  %s\n' 6e123e7f3202a8c1e9b1f94d8941580a25135382b99e8d3e34fb858bba311348 "$HERE/tools/busybox.part" | sha256sum -c - >/dev/null 2>&1; then
      mv "$HERE/tools/busybox.part" "$HERE/tools/busybox" && chmod +x "$HERE/tools/busybox"
      BUSYBOX=$HERE/tools/busybox
    else
      rm -f "$HERE/tools/busybox.part"
      printf 'warning: fetched busybox failed its sha256 check - not bundled\n'
    fi
  else
    rm -f "$HERE/tools/busybox.part"
    printf 'warning: could not fetch busybox - the AppImage will need a system busybox\n'
  fi
fi
if [ -n "$BUSYBOX" ]; then
  mkdir -p "$APPDIR/usr/bin" && cp -L "$BUSYBOX" "$APPDIR/usr/bin/busybox"
  printf 'busybox: %s\n' "$BUSYBOX"
else
  printf 'note: no busybox on this build box - the AppImage will fall back to the system one\n'
fi
cp "$HERE/AppRun" "$APPDIR/AppRun"
chmod +x "$APPDIR/AppRun" "$APPDIR/mabi-launcher.sh" "$APPDIR/mabi-webview" \
         "$APPDIR/core/"*.sh "$APPDIR/ui/cgi-bin/"*.sh
cp "$HERE/$APP.desktop" "$APPDIR/$APP.desktop"
cp "$HERE/$APP.desktop" "$APPDIR/usr/share/applications/$APP.desktop"
cp "$HERE/$APP.svg" "$APPDIR/$APP.svg"
cp "$HERE/$APP.svg" "$APPDIR/usr/share/icons/hicolor/scalable/apps/$APP.svg"
# .DirIcon is what a file manager shows for the AppImage itself; appimagetool errors without it.
cp "$HERE/$APP.svg" "$APPDIR/.DirIcon"
printf '%s\n' "$VERSION" > "$APPDIR/version"

# appimagetool insists the desktop file's Exec matches the AppImage basename.
command -v desktop-file-validate >/dev/null && desktop-file-validate "$APPDIR/$APP.desktop"

mkdir -p "$DIST"
out=$DIST/Mabinogi-Launcher-$ARCH.AppImage
# Write to a sibling and rename: appimagetool opens the destination for writing, which fails with
# "Text file busy" when the previous AppImage is still running (the normal state while developing or
# testing a live session). rename(2) over a busy executable is allowed and running mounts keep the old inode.
tmpout=$DIST/Mabinogi-Launcher-$ARCH.new.AppImage
rm -f "$tmpout"
APPIMAGE_EXTRACT_AND_RUN=1 ARCH=$ARCH "$TOOL" "$APPDIR" "$tmpout" ||
  die "appimagetool failed"
chmod +x "$tmpout"
mv -f "$tmpout" "$out"
# sha512 for the AppImage as well as the tarball: the release page lists both assets, and only one of them had a
# checksum file, so `gh release upload` shipped an unchecksummed binary (measured 2026-12-10,
# notes/HANDOFF-v1.0.11.md defect 4).
( cd "$DIST" && sha512sum "$(basename "$out")" > "$(basename "$out").sha512sum" )
# A second asset for the same payload: the AppImage runtime needs FUSE to mount, and Ubuntu 22.04+ ships
# fuse3 while this runtime mounts through fuse2 (measured on Pop!_OS 24.04: /usr/bin/fusermount is a symlink
# to fusermount3 and the mount fails with "Operation not permitted" even with libfuse2t64 installed). The
# tarball is the same 484 KB AppDir with no mount, no runtime and no root at all: tar xzf, ./AppRun.
tarball=$DIST/Mabinogi-Launcher-$ARCH.tar.gz
rm -f "$tarball" "$tarball.sha512sum"
( cd "$APPDIR" && tar czf "$tarball" . ) || die "could not write $tarball"
chmod 0755 "$tarball"
( cd "$DIST" && sha512sum "$(basename "$tarball")" > "$(basename "$tarball").sha512sum" )
printf '%s (%s)\n' "$tarball" "$(du -h "$tarball" | cut -f1)"
printf '\n%s (%s)\n' "$out" "$(du -h "$out" | cut -f1)"
printf 'no FUSE on the box? APPIMAGE_EXTRACT_AND_RUN=1 "%s" cli deps   (or use the .tar.gz asset)\n' "$out"
