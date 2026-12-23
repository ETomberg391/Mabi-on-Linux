#!/usr/bin/env bash
# install_mabi_debian.sh -- build a working Mabinogi setup from nothing on a Debian-family box.
#
#   ./install_mabi_debian.sh                 ask where to put it (default ~/Games/mabinogi), install, launch
#   ./install_mabi_debian.sh --dir DIR       the folder, without asking
#   ./install_mabi_debian.sh --runner NAME   wine build to use (default wine-12.0rc1-h5, the build this project is
#                                            verified on: fetched as a release asset when one is published,
#                                            otherwise compiled from upstream by build/wine12-h1.sh.
#                                            dwproton-10.0-26-x86_64 and GE-Proton11-16-x86_64 are the vendor
#                                            fallbacks, which carry no hardening patch)
#   ./install_mabi_debian.sh --gpu-build NAME
#                                            whose DXVK/vkd3d/nvapi/ICU copies go into the prefix. Default: the
#                                            wine build's own, when it ships a DXVK (wine-12.0rc1-h5 does, so a
#                                            fresh install is one download); GE-Proton11-16-x86_64 is the fallback
#                                            for a build that ships none (dwproton-10.0-26 carries v2.7.1)
#   ./install_mabi_debian.sh --launcher-setup FILE
#                                            use a local NexonLauncherSetup.exe instead of fetching it
#   ./install_mabi_debian.sh --skip-launcher build the prefix only (launcher installed by hand)
#   ./install_mabi_debian.sh --client DIR    where the ~16 GB client lives (asked if not given)
#   ./install_mabi_debian.sh --check         report what is missing, change nothing, exit non-zero
#   ./install_mabi_debian.sh --no-run        set everything up but do not launch
#   ./install_mabi_debian.sh --vc-verbs    apply the VC++/XAudio winetricks verbs (off by default; even when
#                                            asked, a verb is skipped when the prefix or the resolved runner
#                                            already answers every name it would place, and any verb that does
#                                            run is bounded by timeout)
#   ./install_mabi_debian.sh --fonts       re-download the Microsoft font faces from Microsoft and refresh
#                                            both <game dir>/cache/fonts and the prefix from them
#   ./install_mabi_debian.sh --skeleton FILE
#                                            build the prefix by unpacking this verified prefix
#                                            skeleton (default: dist/pfx-skeleton.tar.zst, used when
#                                            present) instead of bootstrapping Windows from nothing
#                                            MABI_SKELETON_URL overrides where it is downloaded from
#   ./install_mabi_debian.sh --no-skeleton   force the from-nothing prefix (A/B only: see below)
#
# The prefix is seeded from the wine build's own files/share/default_pfx and booted with that build's wine. The
# d3d/vkd3d/nvapi dlls that seed inherits are Wine's builtins, so they are replaced by hand in both arch trees --
# the same linking start_mabi.sh re-applies on every launch. apt's winetricks is avoided (it Depends: wine, which
# drops a second Wine on the box); the runner ships a /bin/sh winetricks at protonfixes/winetricks instead.
#
# Why wine-12.0rc1-h5 is the default, what each runner patch closes, the no-VC++-verbs rule and the
# kick-length measurements behind all of it: notes/script-rationale.md, notes/STATUS.md,
# notes/ngs_status_report.md. Two facts that shape the build itself:
#  - build requirements: --build-prefix /opt/mabinogi-runner (the baked prefix) and a build root with no user
#    name in it (MABI_BUILDDIR=/var/tmp/mabi-winebuild). Bundled sub-builds like libs/ffmpeg bake the source
#    path into builtin dlls, and build/runner-tarball.sh refuses to publish an asset that names this box.
#  - h4 was verified on a prefix this script built from nothing: the login page paints, the client ran 38 minutes
#    with no revocation, and the published asset extracts and smoke-tests clean. h5 is that build plus the LFH
#    heap fix and DXVK v3.2-24, measured on Steam Deck LCD in an 84-minute monitored session (notes/1.0.30.1r*).
#
# Steps:
#   1 platform        Debian/Ubuntu/Pop, normal user, sudo where needed
#   2 host packages   curl/xz/zstd/cabextract, Vulkan + i386 multiarch (the launcher is a 32-bit
#                     PE), NVIDIA 32-bit multilib when a 64-bit driver is present, /dev/ntsync note
#   3 builds          wine build + GPU build, release tarballs + upstream .sha512sum assets, extracted
#                     to ~/Games/runners/<name>
#   4 prefix          seeded from the build's own files/share/default_pfx (the skeleton its Proton
#                     tool would start from) and booted with that build's wine -- no python needed.
#                     Then the DXVK/vkd3d/nvapi/ICU dlls are copied into system32 AND syswow64 and
#                     pinned native through WINEDLLOVERRIDES on every wine call.
#                     No winetricks verb runs unless --vc-verbs asks for it: the login page renders without any,
#                     and every verb that does run is gated on what the prefix and the resolved runner already
#                     answer (cancelling the launcher's own runtime offer costs nothing).
#   5 launcher        NexonLauncherSetup.exe from Nexon's own CDN, installed silently (this also
#                     registers the NGS anti-cheat service inside the prefix)
#   6 finish          mabi.env defaults, then the client folder: the launcher downloads ~16 GB from
#                     Nexon's CDN, so what is asked here is only *where* it goes (its own default is
#                     C:\Nexon\Library\mabinogi, inside the prefix). start_mabi.sh is the play command.

set -uo pipefail

HOME_DIR=${HOME:-/home}
HERE=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)   # core/
REPO=$(cd "$HERE/.." && pwd)                                    # the checkout: build/, ui/
# shellcheck source=cabextract.sh
. "$HERE/cabextract.sh"                                         # find cabextract or a Steam copy (no shim needed here)
# The saved choice from the launcher's folder control, then the default; an explicit MABI_GAMEDIR (what
# the launcher exports) still wins. Same precedence and same file as core/start_mabi.sh, so a terminal run
# of either script drives the prefix the window is showing.
SETTINGF=${XDG_CONFIG_HOME:-$HOME/.config}/mabinogi-launcher/config
setting_get() { [[ -r $SETTINGF ]] && sed -n "s/^$1=//p" "$SETTINGF" | tail -1; }
setting_set() { # setting_set KEY VALUE -- rewrite one key, keep the rest, never write a blank
  local key=$1 val=$2 tmp
  [ -n "$val" ] || return 1
  mkdir -p "${SETTINGF%/*}" 2>/dev/null || return 1
  tmp=$SETTINGF.tmp
  { grep -v "^$key=" "$SETTINGF" 2>/dev/null; printf '%s=%s\n' "$key" "$val"; } >"$tmp" && mv "$tmp" "$SETTINGF"
}
GAMEDIR=${MABI_GAMEDIR:-$(setting_get GAMEDIR)}; GAMEDIR=${GAMEDIR:-$HOME_DIR/Games/mabinogi}
# The same MABI_RUNNERS the build scripts read, so the fetch/extract/verify path can be run against a scratch
# folder instead of the runner a live session is using.
RUNNERS=${MABI_RUNNERS:-$HOME_DIR/Games/runners}
# The build this project is verified on: a release asset when one is published, otherwise compiled by
# build/wine12-h1.sh. --runner dwproton-10.0-26-x86_64 / GE-Proton11-16-x86_64 take the vendor route instead,
# which has no identity patch (see the measurement notes above).
# The h5 asset is published (runner-wine-12.0rc1-h5), so a fresh box downloads a both-arch patched build with
# LFH heap reuse, XComposite-enabled winex11 and GE-Proton11-17's DXVK v3.2-24 folded in rather than compiling
# for 40 minutes. No checksum is baked into this script on purpose: the `.sha512sum` published beside the asset
# is fetched and verified at run time, so republishing the runner cannot leave this file lying.
# h4 stays installed on this box as the control: the verified build before the LFH patch and DXVK v3.2-24.
RUNNER_NAME=wine-12.0rc1-h5
RUNNER_GIVEN=0
# The build whose DXVK / vkd3d-proton / dxvk-nvapi / ICU copies are placed in the prefix. It is a separate
# name because the *source* build of wine-12.0rc1-h5 carries no DXVK at all, and the copies this client
# renders with here are GE-Proton11-17's v3.2-24; keeping them apart is what makes the wine A/B one variable.
# The published asset of the same build folds those copies inside itself, and then this resolves to the wine
# build (see the "ships its own DXVK" step after fetch_runner), which makes the install one download.
GPU_NAME=GE-Proton11-17-x86_64
GPU_GIVEN=0
SETUP_FILE=''
SKIP_LAUNCHER=0
RUN_AT_END=1
CHECK_ONLY=0
VC_VERBS=0
FONT_FORCE=0
CLIENT_DIR=''
DIR_GIVEN=0

# The report's line protocol, read by both interfaces: say() opens a stage with "== N/6 name", then
# every finding is one line with a fixed eight-character prefix -- "  ok    ", "  FAIL  ", "  ..    "
# (a note that is a state, not a fault) and "  fix   " naming the exact command that clears a failure.
# ui/cgi-bin/mabi-api.sh parses those lines into the launcher window's health-check and install
# windows, so the page and the terminal show the same report. Colour is only used on a terminal: a log
# file or a window reading these lines gets clean text.
say()  { if [ -t 1 ]; then printf '\n\033[1m== %s\033[0m\n' "$*"; else printf '\n== %s\n' "$*"; fi; }
ok()   { printf '  ok    %s\n' "$*"; }
bad()  { printf '  FAIL  %s\n' "$*"; ANY_BAD=1; }
note() { printf '  ..    %s\n' "$*"; }
fix()  { printf '  fix   %s\n' "$*"; }
die()  { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

ask() { # ask <prompt> <default> - the question and the echoed answer go to **stderr**, stdout
# carries only the reply, so $(ask …) stays parseable. The default is shown in brackets with $HOME
# collapsed to ~, and empty input takes it.
  local reply hint="" d
  if [ -n "$2" ]; then d=$2; [ "${d#"$HOME"}" != "$d" ] && d="~${d#"$HOME"}"; hint=" [$d]"; fi
  printf '  %s%s: ' "$1" "$hint" >&2
  IFS= read -r reply || reply=""
  [ -n "$reply" ] || reply=$2
  printf '%s\n' "$reply" >&2
  printf '%s' "$reply"
}
ask_yn() { # ask_yn <question> <default y|n> - the capital is the default; anything but y/n re-asks
  local hint d=${2:-y} reply
  case $d in y) hint='Y/n' ;; *) hint='y/N' ;; esac
  while :; do
    printf '  %s [%s]: ' "$1" "$hint" >&2
    IFS= read -r reply || reply=""
    case ${reply,,} in
      y|yes) reply=y; break ;;
      n|no)  reply=n; break ;;
      '')    reply=$d; break ;;
      *)     printf '  ?? "%s" is not y or n\n' "$reply" >&2 ;;
    esac
  done
  printf '%s\n' "$reply" >&2
  printf '%s' "$reply"
}
winpath() { # winpath <host-path> - how a Windows process in this prefix addresses this folder
  local p=$1 q
  case $p in
    "$PREFIX/drive_c"/*) q=${p#"$PREFIX/drive_c"}; printf 'C:%s' "${q//\//\\}"; return ;;
  esac
  if [ -L "$PREFIX/dosdevices/d:" ] && [ "$(readlink -f "$PREFIX/dosdevices/d:")" = "$p" ]; then
    printf 'D:'; return
  fi
  printf 'Z:%s' "${p//\//\\}"
}
map_client_drive() { # map_client_drive <host-dir> - a client folder outside drive_c needs a drive letter
  # of its own: with the unix root gone there is no Z:\home\... to spell it with, and a data drive on D:
  # is an ordinary thing for a Windows machine to have.
  local d=$1
  case $d in "$PREFIX/drive_c"/*) return 0 ;; esac
  [ "${ZDRIVE:-0}" = 1 ] && return 0
  mkdir -p "$PREFIX/dosdevices"
  # Both forms have to go. The verified skeleton carries a cdrom entry `d::` -> /dev/sda, and mountmgr reads
  # one mapping per letter: with `d::` in place a fresh `d:` symlink is deleted at the next wineserver start and
  # D: never appears (measured on mabi-h4e2e: the link vanished after `wine cmd /c ver`, and `if exist D:\`
  # answered MISSING; with `d::` removed the same link survived, D: answered EXISTS, and a file written to D:\
  # landed in the client folder). Deleting the entry also stops Wine auto-mounting this box's disk under another
  # letter, which it did: after the delete a new `e::` -> /dev/sda showed up on its own.
  rm -f "$PREFIX/dosdevices/d:" "$PREFIX/dosdevices/d::"
  ln -s "$d" "$PREFIX/dosdevices/d:" || { bad "could not map $d as D:"; return 1; }
}

# ------------------------------------------------------------------ arguments
while [ $# -gt 0 ]; do
  case "$1" in
    --dir)            GAMEDIR=$2; DIR_GIVEN=1; shift 2 ;;
    --runner)         RUNNER_NAME=$2; RUNNER_GIVEN=1; shift 2 ;;
    --gpu-build)      GPU_NAME=$2; GPU_GIVEN=1; shift 2 ;;
    --launcher-setup) SETUP_FILE=$2; shift 2 ;;
    --client)         CLIENT_DIR=$2; shift 2 ;;
    --skip-launcher)  SKIP_LAUNCHER=1; shift ;;
    --skeleton)       SKELETON=$2; shift 2 ;;
    --no-skeleton)    NO_SKELETON=1; shift ;;
    --zdrive)         ZDRIVE=1; shift ;;
    --check)          CHECK_ONLY=1; RUN_AT_END=0; shift ;;
    --no-run)         RUN_AT_END=0; shift ;;
    --vc-verbs)       VC_VERBS=1; shift ;;
    --fonts)          FONT_FORCE=1; shift ;;
    -h|--help)        awk 'NR>1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$0"; exit 0 ;;
    *)                die "unknown option $1 (try --help)" ;;
  esac
done

# Where the game lives, asked before anything is created -- and only in a terminal that was not given
# --dir: the launcher window names the folder itself through MABI_GAMEDIR, and --check changes nothing.
# Taking the default is what keeps "run core/start_mabi.sh afterwards" enough, because that script falls
# back to exactly this path when MABI_GAMEDIR is unset.
if [ "$CHECK_ONLY" != 1 ] && [ "$DIR_GIVEN" = 0 ] && [ -t 0 ]; then
  chosen=$(ask "Where should Mabinogi live (prefix, logs, toggles)" "$GAMEDIR")
  chosen=${chosen/#\~/"$HOME_DIR"}
  case $chosen in /*) ;; *) die "I need an absolute path (or one starting with ~/), not: $chosen" ;; esac
  GAMEDIR=${chosen%/}
  mkdir -p "$GAMEDIR" || die "cannot create $GAMEDIR"
  ok "game dir $GAMEDIR"
fi
# ~16 GB of client, ~1.6 GB of wine build, and Nexon's own installer unpacking more on top: a filesystem under
# 40 GiB free runs dry mid-download, and nothing here can undo that afterwards. This sits outside the interactive
# branch on purpose: the launcher window's Install button takes the no-terminal path, and a box starting at 39 GiB
# was warned nothing at all (measured 2026-12-10, notes/HANDOFF-v1.0.11.md defect 3).
free_kb=$(df -Pk "$GAMEDIR" 2>/dev/null | awk 'NR==2 {print $4}')
if [ -n "$free_kb" ] && [ "$free_kb" -lt 41943040 ]; then
  printf '  ..    %s free on the filesystem holding %s -- the client alone is ~16 GB\n' \
    "$(awk -v k="$free_kb" 'BEGIN{printf "%.1f GiB", k/1048576}')" "$GAMEDIR"
  if [ -f "$GAMEDIR/pfx/system.reg" ]; then
    note "an install already lives there, so this is a repair and not a first install"
  elif [ "$CHECK_ONLY" != 1 ] && [ -t 0 ] && [ "$(ask_yn "Install there anyway?" n)" = n ]; then
    die "pick somewhere else: ./install_mabi_debian.sh --dir DIR"
  else
    fix "make room first, or install somewhere fuller: ./install_mabi_debian.sh --dir DIR"
  fi
fi
PREFIX=$GAMEDIR/pfx
INSTALL=$PREFIX/drive_c/Nexon/Library/mabinogi
LAUNCHER=$PREFIX/drive_c/'Program Files (x86)'/Nexon/'Nexon Launcher'/nexon_launcher.exe
LAUNCH_DIR=${LAUNCHER%/*}
# NSIS lays down only the bootstrap: nexon_launcher.exe, Uninstall.exe, logo.ico and the legal notice
# -- 4 files, 11 MB, measured on a clean prefix left untouched for 300 s afterwards. bin/ holds the
# launcher's own runtime and nexon_client (308 files, 267 MB in the verified prefix) and the launcher
# downloads it on its first run, so bin/ says the launcher has been run, not that the install ended.
BIN_DIR=$LAUNCH_DIR/bin
# A prefix records the build that created it ($PREFIX/.mabi-runner) and the GPU pairing it was pinned with
# ($PREFIX/.mabi-gpu); start_mabi.sh writes both on a switch and this script rewrites them in step 4, so they
# name what this prefix was last laid down with. Order: explicit $MABI_RUNNER or --runner, then the prefix's
# own record, then the box-wide saved setting, then the release default. The record outranks the setting
# because the setting is one line for the whole box while a prefix belongs to one installation: an install
# pointed at a scratch runners folder rewrote the live folder's RUNNER/GPUBUILD and would have driven its
# prefix with a build nothing had downloaded for it (measured 2026-12-07). The web api has read the prefix
# record ahead of the setting for the same reason.
# The quotes on -n are load-bearing: [ -n $RUNNER ] expands to [ -n ] for an empty variable, which is
# true, so every fallback below it was dead code and $WINE came out as runners//files/bin/wine.
RUNNER=${MABI_RUNNER:-}
[ -n "$RUNNER" ] || [ $RUNNER_GIVEN = 0 ] || RUNNER=$RUNNERS/$RUNNER_NAME
[ -n "$RUNNER" ] || RUNNER=$(cat "$PREFIX/.mabi-runner" 2>/dev/null)
[ -n "$RUNNER" ] || RUNNER=$(setting_get RUNNER)
[ -n "$RUNNER" ] || RUNNER=$RUNNERS/$RUNNER_NAME
# $MABI_RUNNER, the record and the saved setting take a full path or a bare build name under $RUNNERS:
# --runner and the web picker both speak in bare names, and a bare name here used to turn $WINE into a
# relative path that died deep inside step 4 with "No such file or directory".
[[ $RUNNER == /* ]] || RUNNER="$RUNNERS/$RUNNER"
# A build named by the prefix's record or the saved setting that is not on this box any more (uninstalled, or
# named by a run against a different runners folder) must not decide what this install does: say so and take
# the release default, instead of dying deep inside step 4 over a path nothing downloaded. When the default
# itself is missing that is not a mismatch - step 3 is about to download it - so stay quiet about it.
if [ ! -x "$RUNNER/files/bin/wine" ] && [ "$RUNNER" != "$RUNNERS/$RUNNER_NAME" ]; then
  note "recorded build $RUNNER is not installed here -- this prefix gets $RUNNERS/$RUNNER_NAME"
  RUNNER=$RUNNERS/$RUNNER_NAME
fi
# Every step-3 message names $RUNNER_NAME, so it has to be the build that was actually resolved. --check on an
# existing prefix probes the build that prefix recorded in .mabi-runner, and printing the default's name next
# to a verdict about a different build turns an accurate measurement into a false one: measured 2026-12-08,
# --check printed "identity/smbios: wine-12.0rc1-h3 ..." while $RUNNER was h2 (the smbios verdict is true of h2
# and false of h3). --runner still wins above, and an uninstalled recorded build is redirected above too, so
# what lands here is what the install will use.
RUNNER_NAME=${RUNNER##*/}
# The GPU side resolves the same way, with --gpu-build none meaning "put the wine build's own DXVK copies
# in" (what installs before the split did). start_mabi.sh reads the same GPUBUILD setting step 4 records.
GPU=${MABI_GPU:-}
if [ "$GPU_NAME" = none ]; then
  GPU=$RUNNER
else
  [ -n "$GPU" ] || [ $GPU_GIVEN = 0 ] || GPU=$RUNNERS/$GPU_NAME
  [ -n "$GPU" ] || GPU=$(cat "$PREFIX/.mabi-gpu" 2>/dev/null)
  [ -n "$GPU" ] || GPU=$(setting_get GPUBUILD)
  [ -n "$GPU" ] || GPU=$RUNNERS/$GPU_NAME
fi
[[ $GPU == /* ]] || GPU="$RUNNERS/$GPU"
# Two saved values can name a GPU build nothing is able to supply: an experiment build, or a path in a scratch
# runners folder. Measured 2026-12-09: `GPUBUILD=…/ship-runners/wine-12.0rc1-h4t` (present on disk, never
# published) sent a fresh install's step 3 looking for a `runner-wine-12.0rc1-h4t` asset that does not exist, and
# the install died there on a box that needed no second download at all. The GPU build only has to provide dll
# copies, so a saved name outside $RUNNERS, or one that carries no DXVK, is dropped: the first for the release's
# own pairing, the second for the wine build. Only --gpu-build / $MABI_GPU named explicitly is honoured as given.
if [[ $GPU != "$RUNNERS"/* ]] && [ $GPU_GIVEN = 0 ] && [ -z "${MABI_GPU:-}" ]; then
  note "saved GPU build ${GPU##*/} is outside $RUNNERS -- this install uses $GPU_NAME's copies"
  GPU=$RUNNERS/$GPU_NAME
fi
[ -d "$GPU/files/lib/wine/dxvk" ] || GPU=$RUNNER
WINE=$RUNNER/files/bin/wine
WINESERVER=$RUNNER/files/bin/wineserver
WINETRICKS=$RUNNER/protonfixes/winetricks
ENVF=$GAMEDIR/mabi.env
LOGS=$GAMEDIR/logs
PROBLEMS=0

# The dll set the prefix has to carry, in the layout Proton's own setup_dll_files produced:
# DXVK's d3d11/d3d10core/d3d9/dxgi/d3d8 (pinned "native" below), vkd3d-proton's d3d12 pair and the
# libvkd3d-* libraries Wine's wined3d imports (copied, never pinned), plus dxvk-nvapi and the ICU
# files. Two measured facts fix this shape:
#  - with no pins Wine answers with its builtin dxgi: the launcher runs on the iGPU (0 MiB on the
#    RTX 2070), and a prefix without the libvkd3d trio dies at once
#    (err:module:import_dll Library wined3d.dll ... not found).
#  - with d3d12/d3d12core pinned native the launcher's CEF GPU process dies ~12 s in, in every
#    prefix; unpinned it stays up with 129 MiB on the dGPU. Mabinogi's client is D3D9, so nothing
#    here needs a native D3D12.
DXVK_DLLS='d3d9 d3d11 d3d10core dxgi d3d8'
VKD3D_DLLS='d3d12 d3d12core'
VKD3D_LIBS='libvkd3d-1 libvkd3d-shader-1 libvkd3d-utils-1'
EXTRA_DLLS='nvapi64 nvofapi64 openvr_api_dxvk icuin68 icuuc68 icudt68'
link_src() { # link_src <dll> <x86_64|i386> -> the build's own copy for that arch, if it ships one
  local dll=$1 arch=$2 dir src
  case $arch:$dll in i386:nvapi64) dll=nvapi ;; i386:nvofapi64) return 1 ;; esac
  for dir in "$GPU/files/lib/wine/dxvk" "$GPU/files/lib/wine/vkd3d-proton" "$GPU/files/lib/vkd3d" "$GPU/files/lib/wine/nvapi" "$GPU/files/lib/wine/icu"; do
    src=$dir/$arch-windows/$dll.dll
    [ -f "$src" ] && { printf '%s' "$src"; return 0; }
  done
  return 1
}
dll_overrides() { # dll_overrides - DXVK's five only, and only for dlls the prefix really holds
  # (the first wineboot has none of them yet and has to run on Wine's builtins).
  local ovr='' dll
  for dll in $DXVK_DLLS; do
    [ -f "$PREFIX/drive_c/windows/system32/$dll.dll" ] && ovr="${ovr:+$ovr,}$dll"
  done
  printf 'winemenubuilder.exe=d%s' "${ovr:+;$ovr=n}"
}

# The prefix is bootstrapped by wine and the d3d dlls are placed by the loop in step 4, then pinned
# native through WINEDLLOVERRIDES on every wine call (dll_overrides below). Compared file by file with
# a prefix the tarball's Proton tool had created, this reproduces every DXVK/vkd3d/dxvk-nvapi/ICU
# file. The only things that prefix held beyond these are nvngx.dll and _nvngx.dll: NVIDIA's DLSS
# pair, which the Proton tool downloads on demand and which nothing in a D3D9 client ever loads.

# Prefix-scoped Wine calls: the same environment start_mabi.sh uses, kept in one place so a
# verb run here and a game launch there cannot drift apart.
wine_run() { # wine_run <args...> - output readable
  mkdir -p "$PREFIX"
  WINEPREFIX="$PREFIX" WINEDEBUG=-all WINEDLLOVERRIDES="$(dll_overrides)" \
    PROTON_USE_XALIA=0 XALIA_SUPPORTED_ONLY='' \
    VK_LOADER_DRIVERS_SELECT='*nvidia*' DXVK_FILTER_DEVICE_NAME=NVIDIA \
    __NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia __VK_LAYER_NV_optimus=NVIDIA_only \
    "$WINE" "$@"
}
WT_TIMEOUT=${MABI_WT_TIMEOUT:-600}
wt_run() { # wt_run <verbs...> - winetricks, unattended, and bounded
  # -q is not cosmetic: it sets W_OPT_UNATTENDED, which is what makes the vcrun verbs expand their
  # ${W_OPT_UNATTENDED:+/q} - without it msiexec and the redistributor bundles run interactively and
  # put eight "installing Visual C++ ..." windows on the desktop, where they sit until someone clicks.
  # W_CACHE puts winetricks' downloads inside the prefix. msiexec records the folder an MSI came out of
  # as that package's InstallSource/LastUsedSource, so the host default leaves
  # `Z:\home\<user>\.cache\winetricks\vcrun2015\` in the registry for anything reading the machine;
  # inside the prefix the same record reads `C:\windows\temp\wt\vcrun2015\`.
  # The timeout is not a nicety either: a verb that stops answering never starts answering again, and the
  # field shape of a stuck runtime installer is the launcher's own dxwsetup step -- 48 minutes parked in
  # ntsync_schedule with three sockets open, PLAY frozen behind it (box 2, 2026-12-10; notes/dev_notes.md,
  # "the redist step"). 600 s is generous for a legitimate verb (vcrun2015 runs two msiexec installs; the
  # corefonts cabs are a couple of MB) and still cannot hold an install hostage. -k 30 leaves winetricks
  # 30 s to clean up after SIGTERM; MABI_WT_TIMEOUT overrides the bound for a box behind a proxy.
  WINEPREFIX="$PREFIX" WINE="$WINE" WINETRICKS_SUPER_QUIET=1 WINEDEBUG=-all \
    W_CACHE="$PREFIX/drive_c/windows/temp/wt" timeout -k 30 "$WT_TIMEOUT" "$WINETRICKS" -q "$@"
}

pfx_settle() { # pfx_settle - wineserver writes the registries when its clients let it go, so a
  # file check right after `wine ...` can race a prefix that is being created. -w waits for the
  # wineserver that owns exactly this prefix.
  WINEPREFIX="$PREFIX" "$WINESERVER" -w >/dev/null 2>&1
  for _ in 1 2 3 4 5; do [ -f "$PREFIX/system.reg" ] && return 0; sleep 1; done
  return 0
}

# ------------------------------------------------------------------ 1 platform
say "1/6  platform"
[ "$(id -u)" != 0 ] || die "run as your normal user (sudo is used where needed)"
OSR=${MABI_OS_RELEASE:-/etc/os-release}
[ -r "$OSR" ] || die "$OSR missing - this script cannot read the distribution"
. "$OSR"
# The package backend, read from os-release and then confirmed against what is on the box. Every privileged
# transaction and every "fix" line this script prints goes through PKG, so supporting another family is one
# case line plus one row in pkg_words -- not a rewrite of stage 2.
# PKG is the package family this box gets judged by. MABI_PKG overrides the map for a distribution this
# script misreads (and is what the map is tested with); MABI_OSTREE_MARK points at the file that marks a
# read-only rpm-ostree image, which is /run/ostree-booted on every real one.
PKG=${MABI_PKG:-}
case $PKG in apt|dnf|pacman|rpm-ostree|unknown) ;; *) PKG='' ;; esac
if [ -z "$PKG" ]; then
case " ${ID:-} ${ID_LIKE:-} " in
  *debian*|*ubuntu*|*pop*)                                  PKG=apt ;;
  *fedora*|*rhel*|*centos*|*coreos*|*silverblue*|*kinoite*|*bazzite*|*aurora*) PKG=dnf ;;
  *arch*|*cachyos*|*garuda*|*endeavouros*|*manjaro*)         PKG=pacman ;;
esac
# An rpm-ostree image (Bazzite, Aurora, Silverblue, Kosmik): /usr is the deployed image and is read-only, and
# the distro's own docs warn that layering packages can block updates. This installer never layers by itself.
[ -e "${MABI_OSTREE_MARK:-/run/ostree-booted}" ] && PKG=rpm-ostree
case $PKG in
  apt)    command -v apt-get >/dev/null 2>&1 || PKG=unknown ;;
  dnf)    if command -v dnf >/dev/null 2>&1; then PKG=dnf; elif command -v rpm-ostree >/dev/null 2>&1; then PKG=rpm-ostree; else PKG=unknown; fi ;;
  pacman) command -v pacman >/dev/null 2>&1 || PKG=unknown ;;
esac
fi
# SteamOS is Arch-based but ships /usr read-only (steamos-readonly enabled) and keeps its pacman db in
# /usr/lib/holo/pacmandb. A `pacman -Sy` here fails on the read-only filesystem, so treat it like the
# rpm-ostree images: judge the host and print the command instead of starting a transaction that cannot run.
STEAMOS_RO=0
if [ "$PKG" = pacman ] && command -v steamos-readonly >/dev/null 2>&1 &&
   steamos-readonly status 2>/dev/null | grep -qx 'enabled'; then
  STEAMOS_RO=1
fi
# Steam Deck model (Jupiter = LCD, Galileo = OLED): used only to explain the shared-memory GPU and to pick
# the panel refresh when xrandr cannot answer (Game Mode has no X display).
DECK_MODEL=''
case "$(cat /sys/class/dmi/id/product_name 2>/dev/null)" in
  Jupiter) DECK_MODEL='Steam Deck LCD' ;;
  Galileo) DECK_MODEL='Steam Deck OLED' ;;
esac
case $PKG in
  apt)    ok "${PRETTY_NAME:-Debian}" ;;
  dnf)    ok "${PRETTY_NAME:-Fedora} -- dnf; the package names this stage prints are the ones this family uses" ;;
  pacman)
    if [ "$STEAMOS_RO" = 1 ]; then
      ok "${PRETTY_NAME:-SteamOS} -- SteamOS read-only root (steamos-readonly enabled); this installer judges the host and installs nothing"
      note "  for a missing package: sudo steamos-readonly disable && sudo pacman -S --noconfirm --needed <pkg>, then sudo steamos-readonly enable"
      note "  (SteamOS image updates reset /usr, so a package installed that way can disappear on an update)"
    else
      ok "${PRETTY_NAME:-Arch} -- pacman; the package names this stage prints are the ones this family uses"
    fi
    ;;
  rpm-ostree)
    ok "${PRETTY_NAME:-an rpm-ostree image} -- read-only system image, so this installer installs nothing"
    note "  the kernel driver, the Vulkan loader and the GPU's Vulkan ICD are already in the image, which is all"
    note "  the game needs from the host: the wine build carries its own wine, DXVK, VC++ and font files. Stage 2"
    note "  checks the host instead of writing to it and prints the rpm-ostree line for anything genuinely absent."
    ;;
  *)
    ok "${PRETTY_NAME:-unknown distro} -- no package backend this script knows: it checks the host and changes nothing"
    note "  what the host has to supply: the Vulkan loader (libvulkan.so.1) and a Vulkan driver for the GPU,"
    note "  x86_64 glibc 2.38+, libX11, and curl/xz/zstd (cabextract only for --vc-verbs). Everything else,"
    note "  including wine itself, comes from the runner this installer downloads."
    ;;
esac
# The published runner is an x86_64 build: files/lib/wine carries x86_64-unix .so files and
# x86_64-windows / i386-windows PE images, nothing for arm64 or armhf. On such a kernel wine cannot
# start at all, and if binfmt/Box64 gets a session up anyway, the launcher paints its own window frame
# and never the page - the same symptom the prefix layer is blamed for, from a wall no prefix can fix.
case $(uname -m) in
  x86_64) ok "x86_64 - the architecture the published runner is built for" ;;
  *)
    bad "$(uname -m): the published runner (wine-12.0rc1-h5) is x86_64-only"
    fix "run this on an x86_64 install; a translated session (Box64/FEX) is not covered by these scripts"
    [ "$CHECK_ONLY" = 1 ] && PROBLEMS=$((PROBLEMS+1)) || die "wrong architecture for the published runner"
    ;;
esac
# The published runner is one x86_64 build compiled against one glibc, and this box's copies of all four
# builds we name measure the same floor: the highest versioned symbol any of their ELF files imports is
# GLIBC_2.38. An older host does not run wine at all, and the symptom is a session that dies before anything
# is drawn -- so say it here, before a 340 MB download and a prefix build.
GLIBCV=$( { ldd --version 2>/dev/null || echo; } | head -1 | grep -oE '[0-9]+\.[0-9]+' | head -1 )
if [ -n "$GLIBCV" ]; then
  if printf '%s\n2.38\n' "$GLIBCV" | sort -V | head -1 | grep -qx 2.38; then
    ok "glibc $GLIBCV -- every runner this project names needs GLIBC_2.38 at most (Ubuntu 24.04+, Debian 13+, Fedora 40+, Arch since 2023-12)"
  else
    bad "glibc $GLIBCV: every runner this project names needs 2.38 or newer, and this host cannot run them"
    fix "a newer system, or a wine build compiled against this release's glibc (build/wine12-h1.sh documents the build)"
    [ "$CHECK_ONLY" = 1 ] && PROBLEMS=$((PROBLEMS+1)) || die "this release's glibc is too old for the published runner"
  fi
fi
# Fedora-family boxes run SELinux enforcing, including the rpm-ostree images. Nothing this project installs
# needs a policy change, but the AppImage has to mount its payload, and that is the one step SELinux and
# containers are known to refuse: the tarball next to it needs no mount at all.
if command -v getenforce >/dev/null 2>&1 && [ "$(getenforce 2>/dev/null)" = Enforcing ]; then
  note "SELinux is enforcing on this box: if the AppImage is refused instead of starting, run the tarball form or"
  note "  the AppImage with --appimage-extract-and-run; neither mounts anything, and both are the same launcher"
fi
# Three ways to get the administrator password, in this order. Everything privileged goes through
# as_root, so this is the one place that decides how.
#   terminal            started from a terminal: sudo prompts there, as always
#   passwordless sudo   the box allows it (CI, some setups): nothing to ask
#   a password window   the desktop case - how the launcher and the AppImage start this script, with no
#                       terminal anywhere. zenity asks for the sudo password; it is held in memory for
#                       the run and handed to `sudo -S` over a pipe, never written to a file, and every
#                       privileged call stays explicit so the prefix keeps belonging to the user. The
#                       window needs a display, which is why the launcher hands DISPLAY, WAYLAND_DISPLAY,
#                       XDG_RUNTIME_DIR and DBUS_SESSION_BUS_ADDRESS to the CGI that runs this job.
# With none of the three, the installer prints the apt-get line to run by hand and stops.
SUDO_MODE='' SUDO_PW=''
if [ -t 0 ] || sudo -n true 2>/dev/null; then SUDO_MODE=sudo
elif command -v zenity >/dev/null 2>&1 && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then SUDO_MODE=password
else
  note "no terminal, no passwordless sudo and no display for a password window: anything missing must be installed by hand"
fi
trap 'SUDO_PW=' EXIT          # the password is gone from the process environment as soon as we exit
ask_password() {              # asked lazily: only when something is actually missing
  local try
  for try in 1 2; do
    note "a password window is open on your desktop - the installer waits for it"
    SUDO_PW=$(zenity --title 'Mabinogi installer - administrator password' \
                     --text 'Packages have to be installed for Mabinogi to run.
Enter your password for sudo.' --password 2>/dev/null)
    [[ -n $SUDO_PW ]] || { note "no password given: install by hand with sudo apt-get install -y …"; return 1; }
    # checked once here, so a typo costs one window and not one failure per package
    if printf '%s\n' "$SUDO_PW" | sudo -k -S -p '' true 2>/dev/null; then return 0; fi
    SUDO_PW=''; note "that password was not accepted"
  done
  note "no working password: install by hand with sudo apt-get install -y …"
  return 1
}
as_root() {                   # as_root <command...>
  case $SUDO_MODE in
    sudo)     sudo "$@" ;;
    password) [[ -n $SUDO_PW ]] || ask_password || return 1
              printf '%s\n' "$SUDO_PW" | sudo -S -p '' "$@" ;;
    *)        return 1 ;;
  esac
}
# What the run script exports depends on the driver that is actually installed, not on how many display devices
# lspci sees: an Intel/AMD + NVIDIA laptop needs the PRIME pins, a single-NVIDIA desktop takes them as a no-op
# safety, and an AMD- or Intel-only box must not get a `*nvidia*` ICD filter at all - that filters away every
# Vulkan device and nothing renders. Same test as wine_env in core/start_mabi.sh: the driver's device node or its
# loader library, so a VM with the driver installed still reads as NVIDIA.
GPU_VMS=$(lspci -D 2>/dev/null | grep -cE 'VGA|3D controller')
if [ -e /dev/nvidiactl ] || ldconfig -p 2>/dev/null | grep -q libGLX_nvidia; then
  NV_DRIVER=1
  ok "NVIDIA driver present ($GPU_VMS display device(s)) - core/start_mabi.sh pins the NVIDIA Vulkan/GLX path"
else
  NV_DRIVER=0
  note "no NVIDIA driver here - core/start_mabi.sh applies no vendor filter, DXVK uses whatever ICD answers"
  note "AMD/Intel: SteamOS/RADV install, DXVK device, Nexon launcher and the game client were verified on"
  note "Steam Deck LCD for 1.0.30.1r1 (84-minute monitored session, no GPU fault/kick; SteamOS auto-suspend"
  note "exits the Wine client, not a runtime fault). If a game starts with nothing drawn, start_mabi.sh dxvk"
  note "prints which device DXVK resolved, and 'gpucheck' shows the adapter without playing"
fi

# Which NVIDIA branch is installed decides whether this runner can render at all, so it is settled here and
# not after a download. The runners ship DXVK 3.x; the DXVK project states 575.51.02 as its Linux NVIDIA
# minimum and sends Kepler cards to DXVK 1.10.3, while NVIDIA's own support table ends the 470.* branch at
# GKxxx ("Kepler") and the 580.* branch at GMxxx/GPxxx/GVxxx (Maxwell/Pascal/Volta). A box still on 470
# therefore needs a different DXVK than this runner carries, and a black game window is how that shows up.
if [ "$NV_DRIVER" = 1 ]; then
  nv_ver=$(sed -n 's/^NVRM version:.*Kernel Module  *\([0-9.][0-9.]*\).*/\1/p' /proc/driver/nvidia/version 2>/dev/null | head -1)
  [ -n "$nv_ver" ] || nv_ver=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -1)
  nv_model=$(sed -n 's/^Model:[ \t]*//p' /proc/driver/nvidia/gpus/*/information 2>/dev/null | head -1)
  if [ -n "$nv_ver" ]; then
    nv_branch=${nv_ver%%.*}
    if [ "$nv_branch" -le 470 ] 2>/dev/null; then
      bad  "NVIDIA driver $nv_ver (${nv_model:-this card}) - the 470 branch means Kepler, and DXVK 3.x wants 575.51.02 or newer: this runner's DXVK will not render on it"
      note "that card wants DXVK 1.10.3 instead (github.com/doitsujin/dxvk/wiki/Driver-support) - the prefix and the runner are otherwise the same files"
    elif [ "$nv_branch" -lt 550 ] 2>/dev/null; then
      note "NVIDIA driver $nv_ver (${nv_model:-this card}) predates the 575.51.02 DXVK 3.x asks for - nothing rendering is the first thing to check there"
    else
      ok   "NVIDIA driver $nv_ver (${nv_model:-this card}) - within DXVK 3.x's stated minimum (575.51.02)"
    fi
  fi
fi

# ------------------------------------------------------------------ 2 host packages
say "2/6  host packages"
# Requirement first, package name second. Each probe below asks for the thing the runner actually calls -- a
# command, a library in the loader cache, a registered Vulkan ICD -- and only then maps the requirement to a
# package name for this box's family, so a Fedora/Arch/Bazzite box is judged on what it has rather than on
# Debian spellings. The list is what the shipped runner's ELF headers ask the host for: libc, libm and
# libgcc_s come from the host's glibc (checked in step 1), libX11/libXext come with any desktop, and
# libvulkan.so.1 is dlopened by winevulkan/win32u. Audio (libpulse / libasound) is dlopened as well and is in
# every desktop image, so it is not a requirement here.
req_have() {                        # req_have <requirement> -> 0 when this host already answers it
  case $1 in
    curl)          command -v curl >/dev/null 2>&1 ;;
    ca-certs)      [ -e /etc/ssl/certs/ca-certificates.crt ] || [ -e /etc/pki/tls/certs/ca-bundle.crt ] ;;
    tar)           command -v tar  >/dev/null 2>&1 ;;
    xz)            command -v xz   >/dev/null 2>&1 ;;
    zstd)          command -v zstd >/dev/null 2>&1 ;;
    cabextract)    mabi_cabextract_find >/dev/null 2>&1 || command -v bsdtar >/dev/null 2>&1 || command -v 7z >/dev/null 2>&1 ;;
    vulkan-loader) grep -q 'libvulkan\.so\.1' <<<"$(ldconfig -p 2>/dev/null)" ;;
    vulkan-tools)  command -v vulkaninfo >/dev/null 2>&1 ;;
    mesa-vulkan)   # any registered Vulkan ICD counts: Mesa puts its json in /usr/share, the NVIDIA driver
                   # in /etc, a hand-installed driver in /usr/local. One absent directory is normal, so each
                   # is tested on its own -- `ls a/*.json b/*.json` exits non-zero when b does not exist, and
                   # that made this box (Intel json present, no /etc/vulkan/icd.d) read as having no driver.
                   for d in /usr/share/vulkan/icd.d /etc/vulkan/icd.d /usr/local/share/vulkan/icd.d; do
                     ls "$d"/*.json >/dev/null 2>&1 && return 0
                   done
                   return 1 ;;
    busybox)       command -v busybox >/dev/null 2>&1 ;;
    webkit)        grep -q 'libwebkit2gtk-4\.[01]\.so' <<<"$(ldconfig -p 2>/dev/null)" ;;
    *)             return 1 ;;
  esac
}
pkg_words() {                       # pkg_words <requirement> -> this family's package name(s)
  local r=$1
  case $PKG in
    apt)  case $r in curl) echo curl;; ca-certs) echo ca-certificates;; tar) echo tar;; xz) echo xz-utils;;
                zstd) echo zstd;; cabextract) echo cabextract;; vulkan-loader) echo libvulkan1;;
                vulkan-tools) echo vulkan-tools;; mesa-vulkan) echo mesa-vulkan-drivers;;
                busybox) echo busybox;; webkit) echo libwebkit2gtk-4.1-0;; esac ;;
    dnf|rpm-ostree)
          case $r in curl) echo curl;; ca-certs) echo ca-certificates;; tar) echo tar;; xz) echo xz;;
                zstd) echo zstd;; cabextract) echo cabextract;; vulkan-loader) echo vulkan-loader;;
                vulkan-tools) echo vulkan-tools;; mesa-vulkan) echo mesa-vulkan-drivers;;
                busybox) echo busybox;; webkit) echo webkit2gtk4.1;; esac ;;
    pacman)
          case $r in curl) echo curl;; ca-certs) echo ca-certificates;; tar) echo tar;; xz) echo xz;;
                zstd) echo zstd;; cabextract) echo cabextract;; vulkan-loader) echo vulkan-icd-loader;;
                vulkan-tools) echo vulkan-tools;; mesa-vulkan) echo mesa;;
                busybox) echo busybox;; webkit) echo webkit2gtk-4.1;; esac ;;
  esac
  return 0
}
install_words() {                   # install_words <pkg...> - the family's install transaction
  case $PKG in
    apt)    as_root apt-get update -qq && as_root apt-get install -y --no-install-recommends "$@" ;;
    dnf)    as_root dnf -y install "$@" ;;
    pacman) [ "$STEAMOS_RO" = 1 ] && return 1
            # --needed avoids re-installing packages that arrived as dependencies. Only fall back to -Sy
            # when the box has no usable sync db (a fresh Arch install); -Sy <pkg> alone risks a partial
            # upgrade on a rolling release.
            as_root pacman -S --noconfirm --needed "$@" ||
              { as_root pacman -Sy --noconfirm && as_root pacman -S --noconfirm --needed "$@"; } ;;
    *)      return 1 ;;
  esac
}
install_line() {                    # install_line <pkg...> - that transaction as one line to paste
  case $PKG in
    apt)        printf 'sudo apt-get install -y --no-install-recommends %s' "$*" ;;
    dnf)        printf 'sudo dnf -y install %s' "$*" ;;
    pacman)
      if [ "$STEAMOS_RO" = 1 ]; then
        printf 'sudo steamos-readonly disable && sudo pacman -S --noconfirm --needed %s' "$*"
      else
        printf 'sudo pacman -S --noconfirm --needed %s' "$*"
      fi ;;
    rpm-ostree) printf 'rpm-ostree install %s   (then reboot, or add --apply-live)' "$*" ;;
    *)          printf 'the host needs: %s' "$*" ;;
  esac
}
REQ_MIN=(curl ca-certs tar xz zstd cabextract vulkan-loader mesa-vulkan vulkan-tools)
MISSING=(); WORDS=()
for r in "${REQ_MIN[@]}"; do
  req_have "$r" || { MISSING+=("$r"); w=$(pkg_words "$r"); [ -n "$w" ] && WORDS+=("$w"); }
done
if [ ${#MISSING[@]} -eq 0 ]; then
  ok "curl, CA trust, tar, xz, zstd, a cabinet extractor (cabextract/Steam/bsdtar/7z), the Vulkan loader, a registered Vulkan driver, vulkan-tools"
else
  if [ "$CHECK_ONLY" = 1 ]; then bad "missing: ${MISSING[*]}"; fix "$(install_line "${WORDS[@]}")"; PROBLEMS=$((PROBLEMS+1))
  elif [ "$PKG" = rpm-ostree ]; then
    note "read-only image: installing nothing. ${MISSING[*]} would need a layered package:"
    fix "$(install_line "${WORDS[@]}")"
    note "  the image normally already carries the Vulkan loader and the GPU driver, so check whether that line"
    note "  is really needed before layering anything -- core/start_mabi.sh runs the game without the extras"
  elif [ "$STEAMOS_RO" = 1 ]; then
    note "SteamOS read-only root: installing nothing. ${MISSING[*]} would need:"
    fix "$(install_line "${WORDS[@]}")"
    note "  then re-enable the read-only root: sudo steamos-readonly enable"
    die "missing host packages: ${MISSING[*]}"
  elif [ -z "$SUDO_MODE" ]; then
    note "run this yourself, then re-run the installer:"
    fix "$(install_line "${WORDS[@]}")"
    die "missing host packages"
  else
    note "installing: ${WORDS[*]}"
    install_words "${WORDS[@]}" || die "package install failed on a $PKG box"
  fi
fi

# The interface's httpd is busybox. Test the command, not the package name: this box's /usr/bin/busybox
# comes from busybox-static, and Ubuntu offers busybox or busybox-static, so a package-name check calls a
# working box broken. Never fatal: the terminal actions and play need no httpd at all.
if command -v busybox >/dev/null 2>&1; then
  ok "busybox answers the launcher interface ($(command -v busybox))"
elif [ "$CHECK_ONLY" = 1 ]; then bad "busybox missing - the launcher interface needs it"; fix "$(install_line busybox)"; PROBLEMS=$((PROBLEMS+1))
elif [ "$PKG" = rpm-ostree ]; then
  note "the launcher's page is served by busybox httpd, and a read-only image has no busybox to find:"
  fix "$(install_line busybox)"
  note "  or leave it out and use the terminal actions (core/start_mabi.sh play, status, options, ...) -- they need no httpd"
elif [ "$STEAMOS_RO" = 1 ]; then
  note "busybox is not on this SteamOS image; the AppImage and tarball bundle a static one, so only a checkout needs it:"
  fix "$(install_line busybox)"
  note "  or use the terminal actions (core/start_mabi.sh play, status, options, ...) -- they need no httpd"
elif [ -z "$SUDO_MODE" ]; then
  note "the launcher interface needs busybox; the terminal actions work without it. To get the interface:"
  fix "$(install_line busybox)"
else
  note "installing busybox (the interface's httpd)"
  install_words busybox ||
    note "busybox still missing - the interface will not start; core/start_mabi.sh play works regardless"
fi

# The launcher's own window (mabi-webview) opens WebKitGTK at run time. The interface still works
# through WebKit's MiniBrowser or the user's browser when it is absent, so this is a note and never a
# failure - the game does not care what draws the launcher.
# Read into a variable and match that: `cmd | grep -q` under pipefail is a trap, because grep -q leaves
# as soon as it matches and the producer then dies of SIGPIPE -- the pipeline reports failure even though
# the match was there. That is how this box, with libwebkit2gtk-4.1-0 installed, was told it had no
# WebKitGTK and was sent to apt-get for a package it already had.
if ! req_have webkit; then
  note "no WebKitGTK: the launcher will open in a browser window instead of its own"
  # The fix line has to use the family's package name (Arch/SteamOS: webkit2gtk-4.1). Passing the
  # requirement word straight to install_line printed `pacman -S webkit`, which is not a package on
  # either family -- issue #1 on the Steam Deck.
  wp=$(pkg_words webkit)
  fix "$(install_line "${wp:-webkit}")"
  [ "$STEAMOS_RO" = 1 ] && note "  (SteamOS read-only: the AppImage still opens the page in the installed Chromium/Firefox; install webkit2gtk-4.1 only for the dedicated window)"
fi
# 32-bit: does THIS wine build need 32-bit host libraries at all? Two build layouts look identical from the
# outside and only one of them needs the distro's multilib set:
#   {i386-windows, x86_64-unix}         Wine's WoW64 layer: the 32-bit PE images run on the 64-bit unix host,
#       so no i386 libc is ever loaded. wine-12.0rc1-h3/h4 (what this project publishes) are built this way --
#       files/lib/wine holds i386-windows PE images, x86_64-unix .so files and no i386-unix at all, and
#       files/bin holds a single `wine`. Proven in the verified prefix: `wine 'C:\windows\syswow64\reg.exe'
#       query HKLM\Software\Wine\Drivers` answers through a PE32 image on that host today.
#   {i386-unix, i386-windows}           the classic layout: the i386 .so files link the system i386 libc
#       (measured on GE-Proton11-16: i386-unix/crypt32.so -> /lib/i386-linux-gnu/libc.so.6), so multiarch is
#       mandatory. GE-Proton and dwproton carry it, which is why this stage used to assume it unconditionally.
# Called from step 2 when the build is already on disk and again from step 3 right after a download.
MULTILIB_DONE=0
multilib_check() { # multilib_check - the i386 host libraries, only for a build that carries an i386 unix side
  [ $MULTILIB_DONE = 1 ] && return 0
  if [ ! -d "$RUNNER/files/lib/wine" ]; then
    note "32-bit: checked in step 3, once $RUNNER_NAME is on disk"; return 0
  fi
  if [ ! -d "$RUNNER/files/lib/wine/i386-unix" ]; then
    MULTILIB_DONE=1
    ok "no i386 unix libraries in ${RUNNER##*/}: the 32-bit PE code runs on the 64-bit host (Wine's WoW64 layer), so this build needs no multilib"
    return 0
  fi
  MULTILIB_DONE=1
  note "${RUNNER##*/} carries i386-unix host libraries, which link the system's 32-bit libc"
  case $PKG in
    apt)
      if ! grep -qx i386 <<<"$(dpkg --print-foreign-architectures 2>/dev/null)"; then
        if [ "$CHECK_ONLY" = 1 ]; then bad "i386 multiarch not enabled"; fix "sudo dpkg --add-architecture i386 && sudo apt-get update"; PROBLEMS=$((PROBLEMS+1));
        else
          note "enabling i386 multiarch (the launcher and Mabinogi.exe are 32-bit)"
          [ -n "$SUDO_MODE" ] || { fix "sudo dpkg --add-architecture i386 && sudo apt-get update"; die "need the administrator password to add the i386 architecture"; }
          as_root dpkg --add-architecture i386 && as_root apt-get update -qq
        fi
      else ok "i386 multiarch enabled (the build's 32-bit host libraries link the system i386 libc)"
      fi
      CORE32=(libc6:i386 libx11-6:i386)
      EXTRA32=(libgl1:i386 libvulkan1:i386 mesa-vulkan-drivers:i386 libasound2t64:i386
               libgnutls30t64:i386 libgcrypt20:i386 libgpg-error0:i386 libosmesa6:i386
               libopenal1:i386 libncurses6:i386)
      for p in "${CORE32[@]}"; do
        if grep -q 'install ok installed' <<<"$(dpkg-query -W -f='${Status}' "$p" 2>/dev/null)"; then
          [ "$CHECK_ONLY" = 1 ] && ok "$p installed"
          continue
        fi
        if [ "$CHECK_ONLY" = 1 ]; then bad "missing $p (the build's i386 host libraries need it)"; fix "sudo apt-get install -y --no-install-recommends $p"; PROBLEMS=$((PROBLEMS+1)); continue; fi
        [ -n "$SUDO_MODE" ] || { bad "no way to get the administrator password for $p"; fix "sudo apt-get install -y --no-install-recommends $p"; continue; }
        as_root apt-get install -y --no-install-recommends "$p" >/dev/null 2>&1 ||
          die "could not install $p - the wine build's 32-bit side cannot work without it"
        ok "$p"
      done
      for p in "${EXTRA32[@]}"; do
        grep -q 'install ok installed' <<<"$(dpkg-query -W -f='${Status}' "$p" 2>/dev/null)" && continue
        if [ "$CHECK_ONLY" = 1 ]; then note "$p absent (only needed if a 32-bit guest loads it)"; continue; fi
        as_root apt-get install -y --no-install-recommends "$p" >/dev/null 2>&1 ||
          note "$p not installed (package name differs on this release, or no administrator password) - continuing"
      done
      # Ubuntu's nvidia-driver-* meta does not pull the 32-bit multilib set (Pop!_OS's does), so an
      # NVIDIA box can have a working 64-bit driver and nothing for a 32-bit process.
      NV32DIR=/usr/lib/i386-linux-gnu
      NV64=$(dpkg -l 'libnvidia-gl-*' 2>/dev/null | awk '/^ii/{split($2,a,":"); if (a[2]!="i386") {print a[1]; exit}}')
      if [ -n "$NV64" ] && [ ! -e "$NV32DIR/libGLX_nvidia.so.0" ]; then
        if [ -n "$SUDO_MODE" ] && as_root apt-get install -y --no-install-recommends "$NV64:i386" >/dev/null 2>&1; then
          ok "32-bit NVIDIA multilib installed: $NV64:i386"
        else
          note "NVIDIA driver looks 64-bit only"
          fix "sudo apt-get install -y $NV64:i386"
        fi
      fi
      ;;
    dnf|rpm-ostree)
      # Fedora keeps 32-bit libraries in /usr/lib and 64-bit in /usr/lib64, the other way round from Debian.
      for p in glibc.i686 libX11.i686; do
        if rpm -q "$p" >/dev/null 2>&1; then [ "$CHECK_ONLY" = 1 ] && ok "$p installed"; continue; fi
        if [ "$CHECK_ONLY" = 1 ]; then bad "missing $p ($RUNNER_NAME's i386 host libraries need it)"; PROBLEMS=$((PROBLEMS+1)); continue; fi
        if [ "$PKG" = rpm-ostree ]; then note "read-only image: $RUNNER_NAME's 32-bit side would need $p layered"; continue; fi
        [ -n "$SUDO_MODE" ] || { bad "no way to get the administrator password for $p"; fix "$(install_line glibc.i686 libX11.i686)"; continue; }
        as_root dnf -y install "$p" >/dev/null 2>&1 ||
          die "could not install $p - the wine build's 32-bit side cannot work without it"
        ok "$p"
      done
      [ -e /usr/lib/libGLX_nvidia.so.0 ] || [ "$NV_DRIVER" = 0 ] ||
        note "NVIDIA driver looks 64-bit only; a build with an i386 unix side also wants the .i686 driver libraries"
      ;;
    pacman)
      bad "a build with an i386 unix side needs the [multilib] repository: uncomment it in /etc/pacman.conf, sudo pacman -Sy, then install lib32-glibc lib32-libx11"
      [ "$CHECK_ONLY" = 1 ] && PROBLEMS=$((PROBLEMS+1)) || die "enable [multilib] and re-run"
      [ -e /usr/lib32/libGLX_nvidia.so.0 ] || [ "$NV_DRIVER" = 0 ] ||
        note "and lib32-nvidia-utils, for the 32-bit side of the NVIDIA driver"
      ;;
    *) note "no package map for a $PKG box: $RUNNER_NAME's i386 unix side needs a 32-bit libc and libX11" ;;
  esac
}
multilib_check
[ -e /dev/ntsync ] && ok "/dev/ntsync present (Wine uses it directly)" || {
  note "/dev/ntsync absent - Wine falls back to esync/fsync, which every session measured here has played on"
  case $PKG in
    apt)    note "  Debian family: the distribution kernel provides it on Ubuntu 25.04+ and Pop!_OS 24.04 (this box has it); the module has been in Linux itself since 6.14" ;;
    dnf|rpm-ostree)
            note "  Fedora family: the module has been in the kernel since 6.14, and Fedora 44+ pulls it in for Wine and Steam" ;;
    pacman) note "  Arch family: the module has been in linux since 6.14 -- sudo modprobe ntsync, then a line in /etc/modules-load.d/ntsync.conf to keep it" ;;
  esac
}
if command -v vulkaninfo >/dev/null 2>&1; then
  VKDEV=$(vulkaninfo --summary 2>/dev/null | sed -n 's/^[[:space:]]*deviceName[[:space:]]*=[[:space:]]*//p')
  DEV=$(printf '%s\n' "$VKDEV" | grep -c .)
  HWDEV=$(printf '%s\n' "$VKDEV" | grep -vEi 'llvmpipe|lavapipe|swiftshader|softpipe|fastpipe|virgl|gfxstream' | grep -c .)
  if [ "${DEV:-0}" -gt 0 ]; then
    ok "Vulkan answers with $DEV device(s): $(printf '%s\n' "$VKDEV" | paste -sd ';' -)"
    # A software Vulkan device is still a Vulkan device: DXVK loads onto it happily and puts the whole GPU
    # stack on the CPU. Counting devices cannot see that, so the symptom reaches the user with no cause
    # attached - the launcher draws its frame and a DXVK HUD at ~0.2 fps and the login page never arrives.
    if [ "${HWDEV:-0}" -eq 0 ]; then
      bad "no hardware Vulkan device: every device above is CPU-rendered, and DXVK would run the game on the CPU"
      fix "NVIDIA: Debian family nvidia-driver-580 + libnvidia-gl-580 (the 580 branch is where GTX 10-series support ends) | Fedora family RPM Fusion akmod-nvidia, though Bazzite's nvidia image already carries the driver | Arch nvidia-open.   AMD/Intel: the Mesa Vulkan driver ($(pkg_words mesa-vulkan))"
      PROBLEMS=$((PROBLEMS+1))
    fi
  else
    bad "Vulkan libraries present but no device - check the GPU driver"; PROBLEMS=$((PROBLEMS+1))
  fi
else
  note "vulkan-tools missing: the driver is not tested"
fi
if [ $PROBLEMS -gt 0 ] && [ "$CHECK_ONLY" = 1 ]; then
  printf '\n%d problem(s) found; fix them and re-run without --check\n' "$PROBLEMS" >&2
  exit 1
fi

# ------------------------------------------------------------------ 3 builds
say "3/6  wine build"
[ "$CHECK_ONLY" = 1 ] || mkdir -p "$RUNNERS" "$GAMEDIR" "$LOGS"
fetch_runner() { # fetch_runner <name> - release tarball + upstream sha512sum asset
  local name=$1 url target
  if [ -x "$RUNNERS/$name/files/bin/wine" ]; then ok "$name already installed"; return 0; fi
  # --check reports what is present; it must never fetch 340 MB or start a compile.
  if [ "$CHECK_ONLY" = 1 ]; then
    if [ -x "$RUNNERS/$name/files/bin/wine" ]; then ok "$name installed"
    else bad "$name not installed (looked in $RUNNERS/$name)"; PROBLEMS=$((PROBLEMS + 1)); fi
    return 0
  fi
  # Archive names differ per project: dwproton tags the tarball with the full build name, GE-Proton
  # names it after the release tag (GE-Proton11-16.tar.gz) and unpacks it to "<tag>-x86_64".
  size_hint='~340 MB'   # the dwproton route; the other branches correct it, and only the note below reads it
  unpack_hint='~1.6 GB'  # a vendor Proton build; the published-asset branch corrects this to its measured size
  case "$name" in
    dwproton-*)
      url=$(printf 'https://github.com/dawn-winery/dwproton-mirror/releases/download/%s/%s.tar.xz' \
            "${name#dwproton-}" "$name")
      target=$RUNNERS/$name.tar.xz ;;
    GE-Proton*)
      url=$(printf 'https://github.com/GloriousEggroll/proton-ge-custom/releases/download/%s/%s.tar.gz' \
            "${name%-x86_64}" "${name%-x86_64}")
      size_hint='~45 MB'
      target=$RUNNERS/$name.tar.gz ;;
    wine-12.0rc1-h*)
      # The project's own build. build/runner-tarball.sh publishes it as a release asset: the same recipe
      # build/wine12-h1.sh runs, debug sections stripped (they are 1.3 GB of the 1.7 GB install), and
      # GE-Proton11-16's dxvk / vkd3d-proton / libvkd3d / nvapi / icu copies folded in, so this single
      # download covers wine and graphics. Where that asset lives has more than one honest answer, so probe
      # the candidates in order and report which one answered: MABI_RUNNER_URL if it is set, a dedicated
      # runner-<name> tag (a pin that never moves), then this project's newest release - which is how the
      # AppImage and the runner are actually shipped, v1.0.3 carries both. Only when nothing answers is the
      # build compiled here: build/wine12-h1.sh fetches upstream wine-12.0-rc1, checks the sha512 it pins and
      # applies build/wine-12.0rc1-identity.patch, which is 30-60 minutes and ~12 GB of scratch - offered,
      # never run silently inside an install.
      target=$RUNNERS/$name.tar.xz
      size_hint='123 MB'      # measured 128,815,200 B for wine-12.0rc1-h5
      unpack_hint='504 MB'    # the same asset extracted: 1844 files, wine and the folded-in DXVK set
      base=https://github.com/ETomberg391/Mabi-on-Linux/releases
      if [ -n "${MABI_RUNNER_URL:-}" ]; then urls=("$MABI_RUNNER_URL"); else
        urls=("$base/download/runner-$name/$name.tar.xz" "$base/latest/download/$name.tar.xz")
      fi
      url=''
      for probe in "${urls[@]}"; do
        curl -fsIL -m 30 -o /dev/null "$probe" && { url=$probe; break; }
      done
      if [ -n "$url" ]; then
        ok "published asset: $url"
      else
        note "no published $name asset at: ${urls[*]} -- it has to be compiled instead"
        [ -f "$REPO/build/wine12-h1.sh" ] ||
          die "$name is not on disk and $REPO/build/wine12-h1.sh is not in this checkout either -- pass --runner dwproton-10.0-26-x86_64 for a downloadable build"
        if ask_yn "build $name from source now (30-60 min, ~12 GB free, 1.7 GB installed)?" y; then
          MABI_RUNNERS="$RUNNERS" bash "$REPO/build/wine12-h1.sh" --name "$name" --build-prefix /opt/mabinogi-runner ||
            { bad "the build failed; its log is ~/Games/build/$name/make.log"; return 1; }
          ok "$name built"
          return 0
        fi
        die "build declined: run build/wine12-h1.sh yourself, or pass --runner dwproton-10.0-26-x86_64 for a downloadable build"
      fi
      ;;
    *) die "no download known for '$name' - put it in $RUNNERS yourself" ;;
  esac
  if [ -s "$target" ]; then
    note "$name archive already downloaded ($(stat -c %s "$target") bytes)"
  else
    note "downloading $url ($size_hint)"
    curl -fsSL --retry 3 -m 3600 -o "$target.part" "$url" && mv "$target.part" "$target" ||
      { rm -f "$target.part"; bad "download failed: $url"; return 1; }
  fi
  # The dwproton release publishes <tarball>.sha512sum next to the archive; checking it against a value
  # baked into this script would rot on every runner bump. GE-Proton publishes none, so a *.sha512 kept
  # beside the archives in $RUNNERS is the local record of where a tarball came from.
  if curl -fsSL -m 60 -o "$target.sha512" "$url.sha512sum"; then
    (cd "$RUNNERS" && sha512sum -c "$(basename "$target").sha512" >/dev/null) &&
      ok "sha512 verified against the release asset" || { bad "$name checksum mismatch"; return 1; }
  elif grep -qs " $(basename "$target")\$" "$RUNNERS"/*.sha512 2>/dev/null; then
    grep -h " $(basename "$target")\$" "$RUNNERS"/*.sha512 2>/dev/null > "$target.sha512"
    (cd "$RUNNERS" && sha512sum -c "$(basename "$target").sha512" >/dev/null) &&
      ok "sha512 verified against $RUNNERS/*.sha512" || { bad "$name checksum mismatch"; return 1; }
  else
    note "no sha512sum asset reachable; size $(stat -c %s "$target") bytes"
  fi
  note "extracting $name ($unpack_hint unpacked, a minute)"
  tar -xf "$target" -C "$RUNNERS" || return 1
  if [ ! -x "$RUNNERS/$name/files/bin/wine" ] && [ -x "$RUNNERS/${name%-x86_64}/files/bin/wine" ]; then
    mv "$RUNNERS/${name%-x86_64}" "$RUNNERS/$name" || return 1
  fi
  [ -x "$RUNNERS/$name/files/bin/wine" ] || return 1
  ok "$name installed"
}

fetch_runner "$RUNNER_NAME" || die "could not install $RUNNER_NAME"
# A published runner carries its own DXVK copies, which is what makes it one download instead of two. Resolve
# the GPU build to the wine build itself when it ships them -- unless --gpu-build named something else, which
# is how the wine A/B stays one variable.
if [ $GPU_GIVEN = 0 ] && [ "$GPU_NAME" != none ] && [ -f "$RUNNERS/$RUNNER_NAME/files/lib/wine/dxvk/version" ]; then
  # Unless the prefix already records the build that owns its d3d set. `start_mabi.sh` reads
  # $PREFIX/.mabi-gpu first, so resolving somewhere else here measures a working prefix against copies no
  # one is going to put there: measured 2026-12-12, a wine-12.0rc1-h4 prefix pinned to GE-Proton11-16 read as
  # "prefix d3d dlls are not wine-12.0rc1-h4's copies" for all six libvkd3d entries, while core's own probe
  # said gpupin=GE-Proton11-16-x86_64 and re-pinned from GE. Both builds carry vkd3d-2.2-59-g323e5888c and
  # different bytes for it, which is exactly why the md5s disagree.
  rec=$(cat "$PREFIX/.mabi-gpu" 2>/dev/null)
  if [ -n "$rec" ] && [ -f "$rec/files/lib/wine/dxvk/version" ]; then
    GPU=$rec; GPU_NAME=${rec##*/}
    ok "the prefix pins its d3d set to ${GPU_NAME} (.mabi-gpu); that build's copies are the reference here"
  else
    GPU_NAME=$RUNNER_NAME; GPU=$RUNNERS/$RUNNER_NAME
    ok "the wine build ships its own DXVK ($(sed -n 's/.*dxvk (\(v[^)]*\)).*/\1/p' "$GPU/files/lib/wine/dxvk/version" | head -1)): no second download"
  fi
fi
# The GPU build is a second download (~340 MB) only when it is not the wine build; a build someone named
# that is not on disk is a mistake worth naming rather than a step-4 failure on a missing dll source.
if [ "${GPU##*/}" != "${RUNNER##*/}" ]; then
  fetch_runner "${GPU##*/}" || die "could not install the GPU build ${GPU##*/} (or pass --gpu-build none to use $RUNNER_NAME's own DXVK)"
fi
# Only the default build is fetched above; a chosen build that is not on disk is a mistake worth
# naming instead of letting step 4 fail on a missing binary.
[ -x $WINE ] || die "no wine at $WINE -- installed builds: $(ls "$RUNNERS" 2>/dev/null | tr '\n' ' '); pick one with --runner NAME"
WVER=$("$WINE" --version 2>/dev/null)
ok "wine: $WVER"
# The i386 question can only be answered from the build's own file layout, so it is asked again here: step 2
# may have run before this build was downloaded.
multilib_check
# Whether the runner can answer the identity keys at all is a property of the build: an unpatched one makes
# `start_mabi.sh identity` inert, which is worth saying before someone plays a hour and gets cut.
if grep -qaP 'W\0i\0n\0e\0\\\0I\0d\0e\0n\0t\0i\0t\0y' "$RUNNER/files/lib/wine/x86_64-windows/iphlpapi.dll" 2>/dev/null; then
  ok "identity: $RUNNER_NAME reads the HKLM\\Software\\Wine\\Identity keys (patched build)"
else
  note "identity: $RUNNER_NAME has no identity patch, so the client sees this box's real hostname, MACs, disks and SMBIOS"
  fix "build/wine12-h1.sh builds the patched default (wine-12.0rc1-h5); see notes/STATUS.md for why it matters"
fi
# The firmware-table override is a second patch, in a different component: a build can carry one and not the
# other, and from outside the only difference is what a probe answers, so check both markers. Measured: h2 has
# the iphlpapi marker and not the ntdll one, and a client parsing GetSystemFirmwareTable('RSMD') read this
# box's BIOS/board/UUID while the registry said GIGABYTE / AERO 15 X9.
if grep -qaP 'W\0i\0n\0e\0\\\0I\0d\0e\0n\0t\0i\0t\0y' "$RUNNER/files/lib/wine/x86_64-unix/ntdll.so" 2>/dev/null; then
  ok "smbios: $RUNNER_NAME answers GetSystemFirmwareTable from the prefix as well (h3 or newer)"
else
  note "smbios: $RUNNER_NAME builds the firmware table from /sys/class/dmi, so a client that parses the table itself still sees this machine's BIOS, board and type-1 UUID"
fi
# The third patch sits in a component nothing greps: it stops Wine importing this box's Unix environment into
# the application's environment block. The patch removes code, so there is no marker string to look for and the
# only thing checkable from outside is the build's own record; the thing that decides it is tools/envdump.c,
# built 32-bit. Measured in mabi-z with that probe: the h3 block carries **158 variables** (DISPLAY,
# DBUS_SESSION_BUS_ADDRESS, GDK_BACKEND, GTK_MODULES, DRI_PRIME, CI, CARGO_*, the whole COSMIC_PANEL_* set) and
# the h4 block carries **44**, all Windows-shaped. No Windows desktop session has a D-Bus address in a game.
if grep -qs 'env\.patch' "$RUNNER/.mabi-build" 2>/dev/null; then
  ok "env: $RUNNER_NAME's build record lists the environment patch"
elif [ -f "$RUNNER/.mabi-build" ]; then
  note "env: $RUNNER_NAME's build record lists no environment patch -- the game process inherits this box's Unix environment; confirm with build/probe/envdump32.exe (tools/envdump.c) and rebuild with build/wine-12.0rc1-env.patch"
else
  note "env: $RUNNER holds no .mabi-build record, so what it was compiled with cannot be checked from here"
fi
ok "gpu dlls from ${GPU##*/} ($(cat "$GPU/files/lib/wine/dxvk/version" 2>/dev/null))"
if [ -x "$WINETRICKS" ]; then
  ok "winetricks: $WINETRICKS ($("$WINETRICKS" --version 2>/dev/null | head -1))"
elif [ "$VC_VERBS" = 1 ]; then
  bad "--vc-verbs needs winetricks and $RUNNER_NAME has none -- a vanilla build carries no protonfixes/; use --runner GE-Proton11-16-x86_64 for that"
else
  note "no winetricks inside $RUNNER_NAME (vanilla wine builds carry none): the VC++ dlls come from the build itself, which step 4 checks"
fi

# ------------------------------------------------------------------ 4 prefix
say "4/6  prefix"
# A prefix skeleton is optional now: a local speed-up, nothing more. Measured 2026-12-10 with one runner build and
# one launcher payload held fixed, what decides whether the login page paints is the registry font table -- a prefix
# whose HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts names faces inside its own C:\windows\Fonts paints
# (16.84% of the client area), one carrying Wine's mirror of the host's fonts under \??\unix\... does not (0.00%),
# with or without a skeleton and with or without dosdevices/z:. Step 4 imports core/registry/*.reg to supply that
# table and --check reports it, so "no skeleton on disk" is no longer a fault -- it is the published path. A
# skeleton is also never published: the one this box captured held the launcher payload and a login session.
SKELETON=${SKELETON:-$REPO/dist/pfx-skeleton.tar.zst}
if [ -f "$SKELETON" ]; then
  ok "prefix skeleton on disk: ${SKELETON##*/} ($(numfmt --to=iec "$(stat -c %s "$SKELETON")")) -- step 4 will use it"
fi
if [ -f "$PREFIX/system.reg" ]; then
  ok "prefix exists: $PREFIX"
else
  # The usage line promises --check changes nothing, and creating a prefix is the one thing here that
  # cannot be undone by simply not looking at it: it writes two hives, a drive_c tree and a wineserver.
  if [ "$CHECK_ONLY" = 1 ]; then
    bad "no prefix at $PREFIX -- --check creates nothing; run it without --check to build one (~1 min)"
    printf '\n%d problem(s) found; fix them and re-run without --check\n' "$((PROBLEMS + 1))" >&2
    exit 1
  fi
  # Two ways to get a prefix. Both end up painting; the difference is only how much has to be downloaded.
  #
  # A prefix built by wineboot (seeded from the build's default_pfx, then booted) needs one thing that wineboot
  # does not produce: a Windows font table that names files the prefix can open. Without it the launcher boots,
  # maps the login window at the right geometry, finishes its local `nxl://` page, and paints nothing -- 0.00% of
  # the client area, `create_window => main` firing and `did-finish-load main` never doing so, the coreapp then
  # exiting with code 0, no crash and no dump. Every arm that chased that blind came back negative (GE's default
  # hives, ProgramData/Nexon + AppData/Local/{Temp,dxvk}, Common Files/Microsoft Shared/VC + redist/, the Electron
  # profile, the patch blob plus the MSI/DirectX residue, the 16 GB client tree by symlink, Microsoft's DirectX
  # dlls pinned native, restoring dosdevices/z:). The arm that worked was importing
  # HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts (683 values naming C:\windows\Fonts\*.ttf against the
  # 682 the fresh prefix inherits naming \??\unix\usr\share\fonts\...).
  #
  # So: a locally captured skeleton (core/golden_prefix.sh export) is unpacked when one happens to be on disk,
  # because it skips the boot and the downloads; otherwise the prefix is built from nothing and step 4 imports
  # core/registry/*.reg. Both paths were measured painting -- 16.84% on this box, 16.70% on a second machine.
  SKELETON=${SKELETON:-$REPO/dist/pfx-skeleton.tar.zst}
  USE_SKELETON=0
  if [ "${NO_SKELETON:-0}" != 1 ]; then
    [ -f "$SKELETON" ] && USE_SKELETON=1
  fi
  if [ "$USE_SKELETON" = 1 ]; then
    note "restoring $PREFIX from the verified prefix skeleton ${SKELETON##*/}"
    GOLDEN_TARBALL=$SKELETON GOLDEN_RUNNER=$RUNNER "$REPO/core/golden_prefix.sh" restore "$GAMEDIR" || die "skeleton restore failed"
  else
    note "no prefix skeleton on this box, so the prefix is built from nothing -- the published path: the"
    note "default_pfx seed, wineboot, then core/registry/*.reg, which carries the registry font table the login"
    note "page needs. Measured: 16.84% bright on this box, 16.70% on a second machine, no skeleton involved."
    SEED=$RUNNER/files/share/default_pfx
    if [ -d "$SEED" ]; then
      note "seeding $PREFIX from $RUNNER_NAME's default_pfx, then booting it"
      cp -a "$SEED/." "$PREFIX/" || die "could not seed $PREFIX from $SEED"
      # The seed's Wine dlls are *relative* symlinks into the runner tree (../../../../../lib/wine/
      # x86_64-windows/kernel32.dll). Relocated, all 1595 of them dangle and wine dies on kernel32
      # (status c0000135), so rewrite each to the runner's absolute path - which is how the verified
      # prefix stores them (1339 links, none dangling).
      find "$PREFIX" -type l | while read -r link; do
        target=$(readlink "$link")
        case $target in /*) continue ;; esac
        rel=$(printf '%s' "$target" | sed 's|^\(\.\./\)*||')
        if [ -e "$RUNNER/files/$rel" ]; then ln -sfn "$RUNNER/files/$rel" "$link"; else rm -f "$link"; fi
      done
      # default_pfx ships an empty dosdevices/: wine only lays down the drive links when it creates a
      # prefix itself, and a prefix that already has system.reg is left as it is - no C:, no Z:, and
      # every later wine call fails to find its working directory or the file it was given.
      mkdir -p "$PREFIX/dosdevices"
      ln -sfn ../drive_c "$PREFIX/dosdevices/c:"
      ln -sfn / "$PREFIX/dosdevices/z:"
    else
      note "no default_pfx in $RUNNER_NAME: bootstrapping $PREFIX with its wine (~1 min)"
    fi
  fi
  wine_run cmd /c ver >"$LOGS/pfx-create.log" 2>&1 ||
    { tail -12 "$LOGS/pfx-create.log"; die "prefix creation failed"; }
  pfx_settle
  [ -f "$PREFIX/system.reg" ] || { tail -12 "$LOGS/pfx-create.log"; die "wine created no prefix at $PREFIX"; }
  ok "prefix up: $(grep -m1 '#arch=' "$PREFIX/system.reg" 2>/dev/null), $WVER"
  # A prefix wineboot built from nothing does not paint the launcher's page. Measured 2026-12-10 with the
  # runner build and the launcher payload held fixed (tools/paint_check.py): from nothing 0.00% of the client
  # area is drawn and the window never gains a title; with the subtrees in core/registry/ imported the same
  # prefix paints 16.84% (HKLM\Software\Microsoft\Windows NT is the one that turns it on -- the hives on
  # their own, HKLM\Software\Classes, and Microsoft's DirectX dlls each came back negative). Import them here,
  # before the host-path scrub below, so the scrub also normalises any paths these files bring in.
  if compgen -G "$REPO/core/registry/*.reg" >/dev/null; then
    applied=0; names=''; lasterr=''
    for r in "$REPO"/core/registry/*.reg; do
      mkdir -p "$PREFIX/drive_c/windows/tmp"
      cp "$r" "$PREFIX/drive_c/windows/tmp/fixup.reg" || continue
      # The output goes nowhere in the old form, so a box where the import failed showed only "none imported"
      # and the next person had to reproduce it blind (measured 2026-12-10, notes/HANDOFF-v1.0.11.md §1: a second
      # machine reported this FAIL and nothing about why). reg import is silent when it parses, so anything it
      # prints is the reason.
      err=$(wine_run reg import 'C:\windows\tmp\fixup.reg' 2>&1); rc=$?
      if [ $rc -eq 0 ] && [[ ! $err =~ [Ee]rror ]]; then applied=$((applied + 1)); names+="${names:+ }${r##*/}"
      else lasterr="${r##*/} rc=$rc: $(printf '%s' "$err" | tr '\n' ' ' | cut -c1-120)"; fi
      rm -f "$PREFIX/drive_c/windows/tmp/fixup.reg"
    done
    pfx_settle
    if (( applied )); then ok "registry fixups imported: $applied ($names)"
    else bad "core/registry/*.reg present but none imported -- the login page will stay blank${lasterr:+ -- last error: $lasterr}"
    fi
  fi
fi
# Which wine build this prefix belongs to: mabi-launcher.sh and the web interface read this file and
# let it outrank the global setting, because driving a prefix with a different build than built it
# re-pins its d3d and VC++ dlls to the other build's copies. Written on every real run, so a
# --runner switch keeps the record honest; --check reports and changes nothing, so it must not
# rewrite it - a dependency check would otherwise move an existing prefix onto another build.
[ "$CHECK_ONLY" = 1 ] || printf '%s\n' "$RUNNER" >"$PREFIX/.mabi-runner"
# The unix-root drive is the loudest thing about a prefix. While dosdevices/z: -> / exists, a Windows
# process can read `/etc/passwd`, read this prefix's own hives (47 `Software\Wine` entries in user.reg
# alone), and list `C:` and `Z:` as the machine's drives - one `if exist z:\etc\passwd` answers
# "Linux". Deleting the link is enough: mountmgr recreates the com ports and the raw `d::` disk link,
# but not Z: (measured 2026-12-09). `--zdrive` keeps it for debugging or for a client folder that has
# to sit outside drive_c, which is otherwise mapped to D: instead.
if [ "$CHECK_ONLY" = 1 ]; then
  if [ -L "$PREFIX/dosdevices/z:" ]; then
    bad "the unix-root drive is mounted: a process in this prefix can read $PREFIX and the whole host tree"
    fix "rm -f \"$PREFIX/dosdevices/z:\" -- core/start_mabi.sh does this on every play unless the prefix carries .mabi-zdrive"
    PROBLEMS=$((PROBLEMS + 1))
  else
    ok "unix-root drive not mounted (a process here cannot reach the host filesystem)"
  fi
  # HKCU\Volatile Environment is per-session state that the hive keeps, and Wine replays it into the
  # environment block of every process in the prefix. A name left there by an old session - this box has
  # carried DXVK_ENABLE_NVAPI=1 there - is therefore visible to every process forever, and DXVK_ENABLE_NVAPI
  # additionally changes what DXVK reports about the GPU. core/start_mabi.sh clears the key on play.
  stale=$(awk '/^\[Volatile Environment\]/{f=1;next} f && /^\[/{f=0} f' "$PREFIX/user.reg" 2>/dev/null |
          grep -oE '"(DXVK|VK_|PROTON|__NV|__GL|__VK|MESA|WINE)[A-Z_]*"=' | tr -d '"' | sort -u | tr '\n' ' ')
  if [ -n "$stale" ]; then
    bad "HKCU\\Volatile Environment replays compatibility-layer names into every process here: $stale"
    fix "core/start_mabi.sh play clears the key, or: \"$RUNNER/files/bin/wine\" reg delete 'HKCU\\Volatile Environment' /f"
    PROBLEMS=$((PROBLEMS + 1))
  else
    ok "HKCU\\Volatile Environment holds no compatibility-layer names"
  fi
elif [ "${ZDRIVE:-0}" = 1 ]; then
  mkdir -p "$PREFIX/dosdevices"
  [ -e "$PREFIX/dosdevices/z:" ] || ln -s / "$PREFIX/dosdevices/z:"
  : >"$PREFIX/.mabi-zdrive"
  ok "unix-root drive kept (--zdrive)"
else
  rm -f "$PREFIX/dosdevices/z:" "$PREFIX/.mabi-zdrive"
  ok "unix-root drive removed from this prefix (no Z: for a process to walk the host with)"
fi
# A prefix also inherits device links, and Wine mounts any block device it can reach: the verified skeleton
# carries `d::` -> /dev/sda, and after that one was deleted mabi-h4e2e grew an `e::` -> /dev/sda by itself on
# the next wineserver start. A Windows process in the prefix can open those (`\\.\E:`), so this is a fact about
# the machine and a path to the host's raw disk at once. Only `?:`-style device links go; a mapped data drive
# is `d:`, which map_client_drive lays down and winpath reads.
removed=''
for dev in "$PREFIX"/dosdevices/*::; do
  [ -L "$dev" ] || continue
  case $(readlink -f "$dev") in
      /dev/*) rm -f "$dev"; removed="$removed ${dev##*/}" ;;
  esac
done
[ -n "$removed" ] && note "inherited block-device links removed:$removed -- clearing what the skeleton left in the way of D:. Wine re-mounts a block device it can see on its own (measured: an e:: -> /dev/sda came back on the next start), so a prefix is not closed against host devices from here."
# The GPU pairing is a *setting*, not a prefix marker: core/start_mabi.sh and the web interface read the
# GPUBUILD line, so recording it here is what makes this install and the next `play` pin the same dlls.
if [ "$CHECK_ONLY" != 1 ] && ! setting_set GPUBUILD "$GPU"; then
  note "could not record GPUBUILD=$GPU in $SETTINGF -- start_mabi.sh resolves the GPU build on its own"
fi
# ... and the same pairing as a record on the prefix itself, which is the copy start_mabi.sh reads first.
[ "$CHECK_ONLY" = 1 ] || printf '%s\n' "$GPU" >"$PREFIX/.mabi-gpu"

# Proton's tool links its bundled fonts into the prefix (proton's create_fonts_symlinks, and its
# default_pfx carries none), so seeding a prefix is not enough: a fresh prefix here had an empty
# drive_c/windows/Fonts while the verified prefix holds 20 symlinks into the build's
# files/share/{fonts,wine/fonts}. For the launcher that is not cosmetic. Measured 2026-12-09 by
# prefix bisection (notes/STATUS.md, 12-09): delete 14 font links from a prefix whose login page paints and
# it renders nothing (mean 29, peak 255, 0 bright pixels in the page band, frame stuck at its 648 px
# minimum); put exactly those links back and the dead prefix paints again. Two things follow.
# (1) Both builds have to be searched: our patched runner ships 6 TTFs under
# files/share/wine/fonts and no files/share/fonts at all, while the GE-Proton build the GPU side comes
# from carries the Microsoft-named faces the login page asks for. Searching only $RUNNER was the bug.
# (2) The face has to *be* the family the page names - renaming Liberation/Noto files to arial.ttf or
# malgun.ttf does nothing, because matching reads the family name stored inside the font file. So link
# what the box already has, and never bundle Microsoft's fonts ourselves.
# The families the login page must be able to answer, from the measurements: arm T in notes/STATUS.md paints with
# the first list present and the second absent, and the clean-room install paints with exactly the first
# list installed by winetricks corefonts. The second list is what a Korean-locale page would want, so its
# absence is a note and never a failure.
MS_FACES='arial.ttf arialbd.ttf cour.ttf courbd.ttf georgia.ttf times.ttf'
CJK_FACES='lucon.ttf micross.ttf malgun.ttf msgothic.ttc msyh.ttf msyhbd.ttf nirmala.ttf simsun.ttc'
fonts_linked=0
# The durable font cache. What the prefix ends up holding is normally a *link into a runner build*: on this
# box drive_c/windows/Fonts/arial.ttf -> ~/Games/runners/GE-Proton11-16-x86_64/files/share/wine/fonts/arial.ttf
# (measured 2026-12-13, 542 entries, every required face a link). Re-pin or remove that build and the links
# dangle while the file names stay -- core/start_mabi.sh fonts_stale is exactly that record ("528 font files
# and still a blank login page"). And the step that pays for the faces is a winetricks corefonts run against
# Microsoft, so losing them costs a download on every repair run. A real file under the game folder survives
# both. $GAMEDIR/cache/ is already where the cabinets come down (core/fetch_corefonts.sh defaults
# WINETRICKS_DOWNLOADS to $PREFIX/../cache/winetricks), so the faces sit beside the cabs they came out of.
# The gap worth stating instead of papering over: core/start_mabi.sh font_src searches
# $GPU_BUILD/files/share/{fonts,fonts/alt,wine/fonts}, the same three under $RUNNER,
# $HOME/Games/runners/*/files/share/fonts, $HOME/Games/build/*/runners/*/files/share/fonts and
# $HOME/Games/*/pfx/drive_c/windows/Fonts -- it does *not* search */cache/fonts. start_mabi.sh is not this
# script's file to edit, so what a later `play` can find for a *second* prefix is the face this step copies
# into that prefix's own Fonts tree (which the last glob does search), and this cache is what *this* script
# reuses -- its own copy of that search list looks in every ~/Games/*/cache/fonts, as font_cache_src shows.
FONT_CACHE=$GAMEDIR/cache/fonts
face_ok() { # face_ok <path> -> 0 only for a face this box can actually read. -f follows a symlink and -s
  # demands bytes on the far side, so a dangling link fails: treating `-L` as good enough is the mistake
  # core/start_mabi.sh fonts_stale documents.
  [ -f "$1" ] && [ -s "$1" ]
}
font_cache_src() { # font_cache_src <face> -> a copy this box already fetched: this folder's cache first, then
  # any other game folder's, so a second install under ~/Games never pays for the faces twice.
  local d hit
  for d in "$FONT_CACHE" "$HOME_DIR"/Games/*/cache/fonts; do
    hit=$d/$1
    face_ok "$hit" && { printf '%s' "$hit"; return 0; }
  done
  return 1
}
cache_faces() { # cache_faces -> how many faces were written into $FONT_CACHE. cp follows the prefix's link,
  # which is the whole point: the cache stores a real file, not another link into a build that can move.
  local n src dst k=0
  mkdir -p "$FONT_CACHE" 2>/dev/null || { printf '0'; return 0; }
  for n in $MS_FACES $CJK_FACES; do
    src=$PREFIX/drive_c/windows/Fonts/$n
    face_ok "$src" || continue
    dst=$FONT_CACHE/$n
    if [ "$FONT_FORCE" = 1 ] || ! face_ok "$dst"; then
      cp -f --remove-destination "$src" "$dst" 2>/dev/null && k=$((k + 1))
    fi
  done
  printf '%s' "$k"
}
missing_faces() { # missing_faces - the required Microsoft-named families this prefix cannot satisfy.
  # face_ok, not `-e || -L`: a link into a runner build that is gone answers no family at all.
  local f miss=''
  for f in $MS_FACES; do
    face_ok "$PREFIX/drive_c/windows/Fonts/$f" || miss+=" $f"
  done
  printf '%s' "$miss"
}
missing_cjk() { # missing_cjk - the optional CJK/Korean faces, reported but never required
  local f miss=''
  for f in $CJK_FACES; do
    face_ok "$PREFIX/drive_c/windows/Fonts/$f" || miss+=" $f"
  done
  printf '%s' "$miss"
}
if [ "$CHECK_ONLY" = 1 ]; then
  n=$(ls -A "$PREFIX/drive_c/windows/Fonts" 2>/dev/null | wc -l)
  miss=$(missing_faces)
  cjk=$(missing_cjk)
  if [ -n "$miss" ]; then
    bad "no face in the prefix for the families the login page needs:$miss"
    fix "./core/install_mabi_debian.sh --dir $GAMEDIR --fonts fetches them from Microsoft into $FONT_CACHE and the prefix -- a prefix without them opens the login window and draws no text"
    PROBLEMS=$((PROBLEMS + 1))
  elif [ "$n" = 0 ]; then bad "drive_c/windows/Fonts is empty -- --check does not link fonts, run without --check"
       PROBLEMS=$((PROBLEMS + 1))
  elif [ -n "$cjk" ]; then ok "drive_c/windows/Fonts populated ($n entries, required faces present; no CJK face:$cjk)"
  else ok "drive_c/windows/Fonts populated ($n entries, every Microsoft-named face present)"; fi
  # and what the *next* run would have to pay for: a cp out of the cache, or a download from Microsoft.
  cached=0
  for f in $MS_FACES $CJK_FACES; do face_ok "$FONT_CACHE/$f" && cached=$((cached + 1)); done
  if [ "$cached" -gt 0 ]; then
    ok "font cache $FONT_CACHE holds $cached already-fetched face(s) -- a repair or a second prefix copies from there, no download"
  else
    note "no fetched face is cached under $FONT_CACHE yet -- the first download writes it, --fonts re-creates it"
  fi
  # The files are only half of it (2026-12-10): the family names also have to be registered, and Wine registers
  # every face of the host under \??\unix\... paths, which this prefix has no device for (dosdevices/z: is
  # deleted on purpose). Measured: 682 host-path entries and 0 C:\windows\Fonts entries in a prefix that drew
  # 0.00% of the login page, 683 C:\windows\Fonts entries and 0 host-path entries in the same prefix drawing
  # 16.84%. The repair is core/registry/*.reg, applied by `core/start_mabi.sh registry`.
  hostfont=$(wine_run reg query 'HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts' 2>/dev/null |
             grep -cF '??\unix\')
  if [ "${hostfont:-0}" -gt 20 ]; then
    bad "$hostfont font entries point at host paths the prefix cannot open -- the login page stays blank"
    fix "core/start_mabi.sh registry"
    PROBLEMS=$((PROBLEMS + 1))
  else
    ok "font table registered against C:\\windows\\Fonts ($hostfont host-path entries)"
  fi
else
  mkdir -p "$PREFIX/drive_c/windows/Fonts"
  link_font_tree() { # link_font_tree <build-dir> - symlink every face that build ships, never overwriting
    local bdir=$1 f
    local d
    for d in "$bdir/files/share/fonts" "$bdir/files/share/fonts/alt" "$bdir/files/share/wine/fonts"; do
      [ -d "$d" ] || continue
      for f in "$d"/*; do
        case ${f##*.} in ttf|ttc|otf) ;; *) continue ;; esac
        dst="$PREFIX/drive_c/windows/Fonts/${f##*/}"
        face_ok "$dst" && continue
        # -sf: a link whose target is gone is not an answer, and plain ln refuses to replace the name it
        # left behind -- which is how a prefix kept 528 dead links and a blank login page (start_mabi.sh fonts_stale).
        ln -sfn "$f" "$dst" && fonts_linked=$((fonts_linked + 1))
      done
    done
  }
  link_font_tree "$RUNNER"
  if [ -n "${GPU:-}" ] && [ "$GPU" != "$RUNNER" ]; then link_font_tree "$GPU"; fi
  if [ "$fonts_linked" -gt 0 ]; then ok "linked $fonts_linked fonts into drive_c/windows/Fonts"
  elif [ -n "$(ls -A "$PREFIX/drive_c/windows/Fonts" 2>/dev/null)" ]; then
    ok "drive_c/windows/Fonts already populated ($(ls "$PREFIX/drive_c/windows/Fonts" | wc -l) entries)"
  else bad "no fonts linked into the prefix (neither $RUNNER_NAME nor the GPU build ships any)"; PROBLEMS=$((PROBLEMS + 1)); fi
  miss=$(missing_faces)
  # A prefix that cannot answer Arial / Times New Roman / Courier New / Georgia by family name draws a blank
  # login page: 0 bright pixels in the page band, a frame stuck at its minimum height. Put those faces back
  # into the very same prefix and it paints again (measured 2026-12-09, arms M/P/S/T/V3 in notes/STATUS.md). Our
  # runner folds DXVK in, so no second build is normally downloaded here, and our runner ships none of those
  # faces. Recourse, least invasive first: (1) link from any build already sitting in the runners folder
  # that carries them; (2) winetricks' corefonts verb, which downloads Microsoft's own packages on this
  # machine under the user's EULA. No Microsoft font file goes into anything this project publishes.
  if [ -n "$miss" ]; then
    for b in "$RUNNERS"/*/; do
      [ -f "$b/files/share/fonts/arial.ttf" ] || [ -f "$b/files/share/wine/fonts/arial.ttf" ] || continue
      link_font_tree "$b"
    done
    miss=$(missing_faces)
    [ -z "$miss" ] && ok "took the Microsoft-named faces from a build already in $RUNNERS"
  fi
  # The cache before the network: this folder keeps a real copy of every face it has already paid for, so a
  # repair run -- or a prefix whose faces were links into a build that has since moved -- costs a cp and no
  # download. --fonts skips this step on purpose: the flag exists for a cache that is not to be trusted.
  if [ -n "$miss" ] && [ "$FONT_FORCE" = 0 ]; then
    fromcache=''
    for f in $MS_FACES $CJK_FACES; do
      case " $miss " in *" $f "*) continue ;; esac
      src=$(font_cache_src "$f") || continue
      cp -f --remove-destination "$src" "$PREFIX/drive_c/windows/Fonts/$f" && fromcache="${fromcache:+$fromcache }$f"
    done
    if [ -n "$fromcache" ]; then
      ok "took $fromcache from the font cache in $FONT_CACHE -- no download"
      miss=$(missing_faces)
    fi
  fi
  if [ -n "$miss" ] || [ "$FONT_FORCE" = 1 ]; then
    if [ ! -x "$REPO/core/fetch_corefonts.sh" ]; then
      bad "no build on this box carries:$miss and $REPO/core/fetch_corefonts.sh is not here to fetch them"
    else
      if [ "$FONT_FORCE" = 1 ]; then
        note "--fonts -- re-fetching the faces from Microsoft, whether or not this box already has them"
      else
        note "no build on this box carries:$miss -- fetching the core fonts from Microsoft (winetricks corefonts, on this machine, under Microsoft's EULA)"
      fi
      rc=0
      timeout -k 30 "$WT_TIMEOUT" env WINEPREFIX="$PREFIX" "$REPO/core/fetch_corefonts.sh" "$RUNNER" >"$LOGS/corefonts.log" 2>&1 || rc=$?
      case $rc in
        0) ok "Microsoft core fonts installed into the prefix" ;;
        124|137|143)
          bad "the core-font fetch hit the ${WT_TIMEOUT}s bound (rc=$rc) -- $LOGS/corefonts.log ends:"
          tail -4 "$LOGS/corefonts.log" | sed 's/^/    /'
          fix "retry the fetch alone, still bounded: timeout -k 30 $WT_TIMEOUT env WINEPREFIX=$PREFIX $REPO/core/fetch_corefonts.sh $RUNNER   (MABI_WT_TIMEOUT=<s> raises the bound)"
          ;;
        *) bad "the core-font download failed (rc=$rc) -- $LOGS/corefonts.log ends:"
           tail -4 "$LOGS/corefonts.log" | sed 's/^/    /' ;;
      esac
      miss=$(missing_faces)
    fi
  fi
  if [ -n "$miss" ]; then
    bad "still no face for:$miss"
    fix "WINEPREFIX=$PREFIX $REPO/core/fetch_corefonts.sh $RUNNER   -- the login page names those families and draws no text without them"
    PROBLEMS=$((PROBLEMS + 1))
  fi
  # Keep what was paid for: whatever the prefix holds now goes into the durable cache, so the next install in
  # this folder -- or a repair after a runner re-pin broke every font link -- does not go back to Microsoft.
  ncp=$(cache_faces)
  [ "${ncp:-0}" -gt 0 ] && ok "cached $ncp face(s) in $FONT_CACHE -- a repair or a second prefix copies from there instead of downloading"
  cjk=$(missing_cjk)
  [ -n "$cjk" ] && note "no CJK face yet:$cjk -- the page paints without them, but Korean text falls back to them"
  # Same finding, applied rather than reported: if the registry font table still points at host paths, import
  # core/registry/*.reg, which carries the same families under C:\windows\Fonts\. This runs for every prefix,
  # so a prefix installed before the fixup existed repairs itself on the next run of the installer.
  hostfont=$(wine_run reg query 'HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts' 2>/dev/null |
             grep -cF '??\unix\')
  if [ "${hostfont:-0}" -gt 20 ] && compgen -G "$REPO/core/registry/*.reg" >/dev/null; then
    applied=0
    for r in "$REPO"/core/registry/*.reg; do
      mkdir -p "$PREFIX/drive_c/windows/tmp"
      cp "$r" "$PREFIX/drive_c/windows/tmp/fixup.reg" || continue
      err=$(wine_run reg import 'C:\windows\tmp\fixup.reg' 2>&1); rc=$?
      [ $rc -eq 0 ] && [[ ! $err =~ [Ee]rror ]] && applied=$((applied + 1))
      rm -f "$PREFIX/drive_c/windows/tmp/fixup.reg"
    done
    pfx_settle
    left=$(wine_run reg query 'HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts' 2>/dev/null |
           grep -cF '??\unix\')
    if [ "$applied" -gt 0 ]; then
      ok "font table rewritten onto C:\\windows\\Fonts: $hostfont host-path entries -> $left left"
    else
      bad "$hostfont font entries still point at host paths and no core/registry/*.reg imported -- login will stay blank${err:+ -- last error: ${err//$'\n'/ }}"
    fi
  fi
fi
# Wine's own prefix creation drops *builtin* stub files named d3d9/dxgi/d3d11/d3d12... into system32 and
# syswow64 alike, so an existence check proves nothing - the fresh prefix on this box had seven of them
# and none of them were DXVK's. The test is per-dll md5 against the GPU build's copy, per arch tree: a
# 32-bit process loads the SysWOW64 file, and nexon_client.exe (the launcher) is PE32. Left as Wine's
# builtin i386 d3d9/dxgi, its GPU process dies and the login window is never shown - the page loads and
# the renderer runs, nothing composites - which is what a "blank launcher" prefix looks like.
mismatch='' linked=''
for pair in system32:x86_64 syswow64:i386; do
  archdir=${pair%%:*}; arch=${pair##*:}
  for dll in $DXVK_DLLS $VKD3D_DLLS $VKD3D_LIBS $EXTRA_DLLS; do
    src=$(link_src "$dll" "$arch") || continue   # this build ships no 32-bit copy of some (nvofapi64)
    dst="$PREFIX/drive_c/windows/$archdir/$dll.dll"
    if [ -f "$dst" ] && [ "$(md5sum "$dst" | cut -d' ' -f1)" = "$(md5sum "$src" | cut -d' ' -f1)" ]; then
      continue
    fi
    if [ "$CHECK_ONLY" = 1 ]; then mismatch="${mismatch:+$mismatch }$dll/$archdir"; continue; fi
    cp --remove-destination -f "$src" "$dst" && linked="${linked:+$linked }$dll/$archdir"
  done
done
if [ "$CHECK_ONLY" = 1 ]; then
  if [ -n "$mismatch" ]; then
    bad "prefix d3d dlls are not ${GPU##*/}'s copies: $mismatch"; PROBLEMS=$((PROBLEMS+1))
  else
    ok "d3d dlls are ${GPU##*/}'s copies in system32 and syswow64 ($(cat "$GPU/files/lib/wine/dxvk/version" 2>/dev/null))"
  fi
elif [ -n "$linked" ]; then
  ok "pinned into system32/syswow64: $linked"
else
  ok "d3d dlls already ${GPU##*/}'s copies in both arch trees ($(cat "$GPU/files/lib/wine/dxvk/version" 2>/dev/null))"
fi
# The VC++/XAudio verbs are opt-in, and when they are asked for, each verb is gated on what this prefix
# already answers. Two sets of measurements both point the same way -- against running them.
#  - The only prefix on this box that reaches the launcher's login page (built by the tarball's own Proton
#    tool) has no winetricks.log, while every prefix carrying these verbs dies the same way: the launcher's
#    Electron coreapp takes a 4 MiB stack overflow (0xc00000fd) right after its version line. The verbs drop
#    Microsoft's UCRT/MSVCP copies into the prefix, and Proton's config_info forces exactly that family
#    (ucrtbase, msvcp1*, vcruntime1*, vccorlib1*, concrt*, msvcrt*, comctl32, ntdll, vulkan-1,
#    d3dcompiler_*, d3dx*, xinput*) back to *builtin* on every launch instead. Mabinogi.exe itself wants
#    d3dx9/XAudio, so --vc-verbs stays available.
#  - Box 2, 2026-12-12/13 report (notes/dev_notes.md, "the redist step"): the install froze with the DirectX and
#    VC++ runtimes being offered, and cancelling them cost nothing because every name was already answered in
#    the prefix -- there, `wine redist\vc2010\vcredist_x86.exe /install /quiet /norestart` exits 0 in ~2 s and
#    writes nothing at all. Measured on this prefix the same way, 2026-12-13: system32/msvcr100.dll is a link
#    into the runner (files/lib/wine/x86_64-windows/msvcr100.dll, 86 B of Wine builtin) and system32/msvcp100.dll
#    is a real Microsoft copy, 608 080 B, left behind by an older verb run. On a prefix like that the verbs buy
#    a freeze and nothing else.
# So the question asked before each verb is: is there a name this verb would place that nothing here answers?
# A name counts as answered when the prefix holds the resolved runner's own copy (md5 -- the same test the VC++
# re-pin below and start_mabi.sh runtime_stale use), or a real Microsoft copy, or a Wine builtin (classified by
# content, as core/fetch_directx.sh and start_mabi.sh game_dll_stale do: the PE carries "Wine builtin DLL"), or
# when only the prefix lacks it and the runner ships it -- that is what the seed laid down and what every
# `play` re-pins. A name is also answered when only one arch tree carries it and the build ships no file of
# that name for the other arch at all (vcruntime140_1.dll is such a name: measured 2026-12-13, this prefix has
# the runner's x86_64 copy in system32 and no i386 copy exists in wine-12.0rc1-h4 -- no 32-bit import can ask
# for it, so the redist verb would place nothing there either). Anything else -- a name neither arch answers,
# or a file matching none of those descriptions -- is a gap, and only then does the verb run, bounded by
# timeout in wt_run.
VERBS='vcrun2010 vcrun2012 vcrun2013 vcrun2015 d3dcompiler_43 d3dx9'
verb_dlls() { # verb_dlls <verb> -> the dll base names that verb places (winetricks master: vcrun2010 ->
  # msvcr100, vcrun2012 -> msvcr110, vcrun2013 -> msvcr120, vcrun2015 -> the 2014 redist's set,
  # d3dcompiler_43 -> one name, d3dx9 -> the June-2010 d3dx9_24..43 series). msvcp100 rides with vcrun2010
  # because that is the pair the 2010 redistributable installs.
  case $1 in
    vcrun2010)      printf 'msvcr100 msvcp100' ;;
    vcrun2012)      printf 'msvcr110 msvcp110' ;;
    vcrun2013)      printf 'msvcr120 msvcp120' ;;
    vcrun2015)      printf 'ucrtbase vcruntime140 vcruntime140_1 msvcp140 vccorlib140 concrt140' ;;
    d3dcompiler_43) printf 'd3dcompiler_43' ;;
    d3dx9)          printf 'd3dx9_%s ' $(seq 24 43) ;;
    *)              printf '' ;;
  esac
}
dll_state() { # dll_state <archdir> <arch> <dll> -> how this prefix answers one name in one tree:
  # runner | MS | builtin | seed (the build ships it, the prefix does not) | absent | other <bytes>
  local archdir=$1 arch=$2 dll=$3
  local f=$PREFIX/drive_c/windows/$archdir/$dll.dll
  local src=$RUNNER/files/lib/wine/$arch-windows/$dll.dll
  if [ ! -e "$f" ]; then
    [ -f "$src" ] && printf 'seed' || printf 'absent'
    return
  fi
  if [ -f "$src" ] && [ "$(md5sum "$f" 2>/dev/null | cut -d' ' -f1)" = "$(md5sum "$src" | cut -d' ' -f1)" ]; then
    printf 'runner'; return
  fi
  LC_ALL=C grep -qa 'Microsoft Corporation' "$f" 2>/dev/null && { printf 'MS'; return; }
  LC_ALL=C grep -qa 'Wine builtin DLL' "$f" 2>/dev/null && { printf 'builtin'; return; }
  printf 'other %sB' "$(stat -c '%s' "$f" 2>/dev/null)"
}
shorten() { # shorten <name list> - keep one evidence line readable for the 20-name d3dx9 verb
  local arr=($1)
  if [ "${#arr[@]}" -le 5 ]; then printf '%s' "$1"
  else printf '%s %s %s (+%d more)' "${arr[0]}" "${arr[1]}" "${arr[2]}" "$((${#arr[@]} - 3))"; fi
}
verb_gate() { # verb_gate <verb> -> exit 0 with the evidence when every name the verb places is already
  # answered here; exit 1 with the gap (name plus both trees' state) when it is not.
  local verb=$1 dll s32 sw ev='' gap='' g_runner='' g_ms='' g_builtin='' g_seed='' g_mixed='' g_arch=''
  for dll in $(verb_dlls "$verb"); do
    s32=$(dll_state system32 x86_64 "$dll")
    sw=$(dll_state syswow64 i386 "$dll")
    # A file that is neither the build's copy nor a Microsoft copy nor a Wine builtin is a gap wherever it
    # sits: something else wrote there, and replacing it is the one thing the verb is good for.
    case " $s32 $sw " in
      *other*) gap="${gap:+$gap,}$dll(system32=$s32 syswow64=$sw)"; continue ;;
    esac
    # `absent` already means "not in the prefix and not in the resolved build for that arch", so an arch with
    # no such file anywhere on the box is not a hole to fill: the verb cannot place a file it has no copy of
    # either. Only a name both arches come up empty on is a gap.
    case "$s32/$sw" in
      absent/absent) gap="${gap:+$gap,}$dll(system32=absent syswow64=absent)"; continue ;;
      absent/*)      g_arch="${g_arch:+$g_arch,}$dll(system32=absent syswow64=$sw)"; continue ;;
      */absent)      g_arch="${g_arch:+$g_arch,}$dll(system32=$s32 syswow64=absent)"; continue ;;
    esac
    case $s32/$sw in
      runner/runner)   g_runner="${g_runner:+$g_runner }$dll" ;;
      MS/MS)           g_ms="${g_ms:+$g_ms }$dll" ;;
      builtin/builtin) g_builtin="${g_builtin:+$g_builtin }$dll" ;;
      seed/seed)       g_seed="${g_seed:+$g_seed }$dll" ;;
      *)               g_mixed="${g_mixed:+$g_mixed,}$dll(system32=$s32 syswow64=$sw)" ;;
    esac
  done
  if [ -n "$gap" ]; then printf '%s' "$gap"; return 1; fi
  [ -n "$g_runner" ]  && ev="${ev:+$ev; }$(shorten "$g_runner")= $RUNNER_NAME's own copy in system32+syswow64"
  [ -n "$g_ms" ]      && ev="${ev:+$ev; }$(shorten "$g_ms")= a Microsoft copy in both trees"
  [ -n "$g_builtin" ] && ev="${ev:+$ev; }$(shorten "$g_builtin")= Wine builtin answers the import in both trees"
  [ -n "$g_seed" ]    && ev="${ev:+$ev; }$(shorten "$g_seed")= absent from the prefix, but $RUNNER_NAME ships it and the seed plus every play lays it down"
  [ -n "$g_arch" ]    && ev="${ev:+$ev; }$g_arch= a name only one arch has; the other tree ships no such file in $RUNNER_NAME, so nothing there imports it"
  [ -n "$g_mixed" ]   && ev="${ev:+$ev; }answered per tree: $g_mixed"
  printf '%s' "$ev"
  return 0
}
# One more thing not to step on: the launcher's own redist step is fetching these same runtimes.
# `core/start_mabi.sh redist` is read-only (a /proc scan, no Wine) and answers none | running 45s | stuck 48m;
# MABI_GAMEDIR pins the answer to the folder being installed instead of whatever the saved setting points at.
rd=$(MABI_GAMEDIR="$GAMEDIR" timeout 20 "$REPO/core/start_mabi.sh" redist 2>/dev/null | sed -n 's/^redist *: *//p')
case ${rd:-} in
  ''|none) ;;
  *) note "the launcher's own runtime step is $rd in this prefix -- it is fetching these same runtimes. `start_mabi.sh prereq` closes that gate (see below); a winetricks verb layered on a running redist step is how the install froze (2026-12-10, second box)" ;;
esac
# The launcher's dependency gate, sealed before its first run. Its install scripts (bin/modules/contenttools/
# installscript.pyc RegistryScript) skip a prerequisite that names a registry key and asks for no value_name once
# that key exists; the two it runs for Mabinogi are redist\directx\dxwesetup.exe /Q and
# redist\vc2010\vcredist_{x86,x64}.exe /q /norestart, and neither can finish under Wine (RegisterInstallEngineCallback
# is exported by nothing we ship -- DXError.log records it, and the modal waits over a process that never exits).
# start_mabi.sh prereq writes those keys; play re-seals on every start, so a fresh prefix never shows the window.
# Install mode seals first and reports what the seal produced: a fresh prefix starts at 0/5, so a report before
# the seal made every clean install stop there (v1.0.31 as published printed FAIL 0/5 here and then exited on
# ANY_BAD, so the seal at the end of the script never ran). --check stays read-only and still calls the missing
# keys a problem, which is the right answer for a prefix that was never installed.
if [ "$CHECK_ONLY" = 1 ]; then
  pr=$(MABI_GAMEDIR="$GAMEDIR" MABI_RUNNER="$RUNNER" timeout 120 "$REPO/core/start_mabi.sh" prereq 2>/dev/null | sed -n 's/^prereq *: *//p' | head -1)
else
  env MABI_GAMEDIR="$GAMEDIR" MABI_RUNNER="$RUNNER" timeout 180 "$REPO/core/start_mabi.sh" prereq --force >/dev/null 2>&1
  pr=$(MABI_GAMEDIR="$GAMEDIR" MABI_RUNNER="$RUNNER" timeout 120 "$REPO/core/start_mabi.sh" prereq 2>/dev/null | sed -n 's/^prereq *: *//p' | head -1)
fi
case ${pr:-} in
  [0-9]/[0-9]*)
    case $pr in
      5/5*) ok "launcher dependency keys present -- PLAY skips the DirectX / VC++ install scripts that cannot finish here" ;;
      *)    bad "launcher dependency keys incomplete ($pr) -- PLAY opens 'Installing DirectX End User Runtime...' and the VC++ 2010 script"; PROBLEMS=$((PROBLEMS+1))
            fix "core/start_mabi.sh prereq seals both registry views" ;;
    esac ;;
  '') note "could not read the launcher dependency keys from this prefix (start_mabi.sh prereq answers by hand)" ;;
esac
# A prefix nobody has played yet has no machine of its own: the computer name, adapter names and MACs, disk and
# volume serials, the SMBIOS table, CxSupportId and the Windows version surface all come out of
# HKLM\Software\Wine\Identity once an identity has been drawn and imported (an unpatched runner ignores that tree
# and answers from this host instead). `play` already does exactly this on every start -- identity_write draws
# identity.env when it is missing -- so this is the same path one stage earlier, not a second one: the install ends
# with a prefix that already answers as a machine, and the launcher's pre-flight has no identity line to offer a
# person who has not started a session. --check reports the state and writes nothing.
ident_line() { awk -F= '/^COMPUTERNAME=/{c=$2} /^PROFILE=/{p=$2} /^WIN_PROFILE=/{wp=$2} /^WIN_BUILD=/{wb=$2}
  END{printf "%s (profile %s, windows %s build %s)", c, p, wp, wb}' "$GAMEDIR/identity.env"; }
if grep -qaP 'W\0i\0n\0e\0\\\0I\0d\0e\0n\0t\0i\0t\0y' "$RUNNER/files/lib/wine/x86_64-windows/iphlpapi.dll" 2>/dev/null; then
  if [ "$CHECK_ONLY" = 1 ]; then
    if [ -f "$GAMEDIR/identity.env" ]; then ok "machine identity drawn: $(ident_line)"; else
      note "no machine identity drawn yet -- play draws one into $GAMEDIR/identity.env, or core/start_mabi.sh identity apply does it now"; fi
  else
    say "drawing this prefix's machine identity"
    idout=$(env MABI_GAMEDIR="$GAMEDIR" MABI_RUNNER="$RUNNER" timeout 300 "$REPO/core/start_mabi.sh" identity apply 2>&1)
    if [ -f "$GAMEDIR/identity.env" ]; then
      ok "machine identity drawn and imported in both registry views: $(ident_line) (the values are kept in logs/identity.reg)"
    else
      bad "could not draw a machine identity into $GAMEDIR/identity.env"; PROBLEMS=$((PROBLEMS+1))
      printf '%s\n' "$idout" | sed 's/^/        /'
      fix "core/start_mabi.sh identity apply"
    fi
  fi
else
  note "${RUNNER##*/} carries no identity patch, so there is nothing to draw into: hostname / MAC / disk serials answer off this host (build/wine-12.0rc1-identity.patch)"
fi
builtin_hint=0
if [ "$CHECK_ONLY" = 1 ]; then
  # --check asks the run path's question and changes nothing: no verb is started, and the evidence that
  # decided each answer is printed with the answer.
  for verb in $VERBS; do
    if grep -qx "$verb" "$PREFIX/winetricks.log" 2>/dev/null; then
      ok "winetricks $verb already present (recorded in $PREFIX/winetricks.log) -- skipped"
      continue
    fi
    if ev=$(verb_gate "$verb"); then
      ok "winetricks $verb already present ($ev) -- skipped"
      case $ev in *'Wine builtin'*) builtin_hint=1 ;; esac
    else
      note "winetricks $verb would run -- nothing here answers $ev"
      [ "$VC_VERBS" = 1 ] && PROBLEMS=$((PROBLEMS + 1))
    fi
  done
  [ "$VC_VERBS" = 0 ] && note "  --vc-verbs was not given, so an install run would not attempt any of these verbs"
elif [ "$VC_VERBS" = 0 ]; then
  ok "no winetricks verbs (the verified prefix carries none; --vc-verbs adds them)"
elif [ -x "$WINETRICKS" ]; then
  for verb in $VERBS; do
    lf=$LOGS/winetricks-$verb.log
    if grep -qx "$verb" "$PREFIX/winetricks.log" 2>/dev/null; then
      ok "winetricks $verb already present (recorded in $PREFIX/winetricks.log) -- skipped"
      continue
    fi
    if ev=$(verb_gate "$verb"); then
      ok "winetricks $verb already present ($ev) -- skipped"
      case $ev in *'Wine builtin'*) builtin_hint=1 ;; esac
      continue
    fi
    note "winetricks $verb -- nothing here answers $ev; running it, bounded at ${WT_TIMEOUT}s (log: $lf)"
    rc=0
    wt_run "$verb" >"$lf" 2>&1 || rc=$?
    case $rc in
      0)
        if grep -qx "$verb" "$PREFIX/winetricks.log" 2>/dev/null; then ok "winetricks $verb";
        else note "winetricks $verb exited 0 but left no line in $PREFIX/winetricks.log (see $lf)"; fi ;;
      124|137|143)
        bad "winetricks $verb timed out at ${WT_TIMEOUT}s (rc=$rc) -- it was still fetching/installing $ev; $lf ends:"
        tail -4 "$lf" | sed 's/^/    /'
        fix "retry just that verb: timeout -k 30 $WT_TIMEOUT env WINEPREFIX=$PREFIX WINE=$WINE W_CACHE=$PREFIX/drive_c/windows/temp/wt $WINETRICKS -q $verb   (MABI_WT_TIMEOUT=<s> raises the bound; or re-run ./core/install_mabi_debian.sh --dir $GAMEDIR --vc-verbs)"
        ;;
      *) note "winetricks $verb did not finish (rc=$rc, see $lf) - the launcher may still need it" ;;
    esac
  done
else
  note "skipping VC++/XAudio verbs: no winetricks in the runner"
fi
# "Answered by a Wine builtin" is not always enough for the *guarded* client image, which is what
# core/fetch_directx.sh exists for -- it unpacks Microsoft's own June-2010 redist into both arch trees and pins
# native, with no verb and no msiexec anywhere (notes/dev_notes.md 2026-12-10: DXSETUP.exe exits 247 having installed
# nothing, and d3dcsx_43 is the one name in that pack with no Wine builtin at all).
if [ "$builtin_hint" = 1 ]; then
  note "  names answered by a Wine builtin above resolve, but a guarded import can still reject them: if PLAY"
  note "  stops at \"An Error has occured while loading imports. Wrong DLL present.\", run"
  note "  core/start_mabi.sh directx --check, then directx --only <names> -- no winetricks verb involved"
fi
  # The launcher installs its own runtime after the client download (nexon_agent.exe install -> cmd.exe /c
  # "...\redist\directx\dxwesetup.exe"). On a box that cannot reach Microsoft from inside the prefix that web
  # installer parks -- 48 minutes in ntsync_schedule, three sockets, measured on the second box -- and PLAY
  # then stops at the Nexon Security / WinLicense window with "An Error has occured while loading imports.
  # Wrong DLL present.", because the guarded image has no answer for the imports. Report what this prefix can
  # answer now; fetching the runtime is a 100 MB download from Microsoft, so this only names the gap and the
  # command that closes it.
  if [ -x "$REPO/core/fetch_directx.sh" ]; then
    dxl=$LOGS/directx-check.log
    WINEPREFIX=$PREFIX "$REPO/core/fetch_directx.sh" "$RUNNER" --check >"$dxl" 2>&1
    miss=$(grep -cE 'absent|link<builtin>' "$dxl" 2>/dev/null || echo 0)
    if [ "${miss:-0}" -gt 0 ]; then
      note "$miss DirectX runtime name(s) absent here, or answered by a Wine builtin (see $dxl)"
      note "  if PLAY stops at \"Wrong DLL present\": $REPO/core/start_mabi.sh directx --check, then directx"
    else
      ok "every DirectX name the client imports is a real Microsoft copy in this prefix"
    fi
  # What to do when the launcher later offers to install DirectX / VC++ (it does, once the client has
  # downloaded): Cancel, not Install. That step is `dxwsetup.exe`, and it cannot finish under Wine at all --
  # its first call is inseng's RegisterInstallEngineCallback, exported by neither setupapi.dll nor inseng.dll
  # in any build we ship, so it parks (48 min in ntsync_schedule) instead of failing. Measured again
  # 2026-12-10 on the second box: a from-nothing v1.0.14 install (Ryzen 5 5600) went in-game on the first
  # attempt with that window cancelled, and froze when it was allowed.
  note "when the launcher offers to install DirectX / VC++ after the download: cancel that window, do not install"
  note "  that step is dxwsetup.exe and cannot finish under Wine (inseng RegisterInstallEngineCallback is"
  note "  exported by nothing we ship); every name the client imports is answered here already, by a"
  note "  Microsoft copy or by a Wine builtin. 2026-12-10, second box: allowed it and the launcher froze,"
  note "  cancelled it and the game came up on the first attempt"
  fi
# The verbs above put Microsoft's UCRT/MSVCP copies into the prefix, and on those the launcher's
# Electron coreapp dies inside its own startup (4 MiB stack overflow, 0xc00000fd, right after the
# version line in nexon_runtime_debug.log). Proton gets away with it because setup_prefix re-copies
# its own ucrtbase/msvcp140*/vcruntime140*/vccorlib140/concrt140 on every launch (the
# config_info builtin_dll_copy list); this installer replaces Proton, so it does the same here:
# the runner's copy always wins, in both the x86_64 (system32) and i386 (syswow64) trees.
RT_DLLS='ucrtbase msvcp140 msvcp140_1 msvcp140_2 msvcp140_codecvt_ids vcruntime140 vcruntime140_1 vccorlib140 concrt140'
rt_bad='' rt_done=''
for dll in $RT_DLLS; do
  for pair in system32:x86_64 syswow64:i386; do
    src=$RUNNER/files/lib/wine/${pair##*:}-windows/$dll.dll
    [ -f "$src" ] || continue
    dst=$PREFIX/drive_c/windows/${pair%%:*}/$dll.dll
    if [ -f "$dst" ] && [ "$(md5sum "$dst" | cut -d' ' -f1)" = "$(md5sum "$src" | cut -d' ' -f1)" ]; then continue; fi
    if [ "$CHECK_ONLY" = 1 ]; then rt_bad="${rt_bad:+$rt_bad }$dll/${pair%%:*}"; continue; fi
    cp --remove-destination -f "$src" "$dst" && rt_done="${rt_done:+$rt_done }$dll/${pair%%:*}"
  done
done
if [ "$CHECK_ONLY" = 1 ]; then
  if [ -n "$rt_bad" ]; then bad "VC++ runtime dlls are not $RUNNER_NAME's copies: $rt_bad"; PROBLEMS=$((PROBLEMS+1));
  else ok "VC++ runtime dlls are $RUNNER_NAME's copies"; fi
elif [ -n "$rt_done" ]; then ok "re-pinned the runner's VC++ runtime dlls: $rt_done";
else ok "VC++ runtime dlls already this build's copies"; fi

# ------------------------------------------------------------------ 5 Nexon launcher
say "5/6  Nexon Launcher"
if [ "$CHECK_ONLY" = 1 ]; then
  if [ -f "$BIN_DIR/nexon_client/nexon_client.exe" ]; then
    ok "launcher installed: $LAUNCH_DIR ($(find "$LAUNCH_DIR" -type f | wc -l) files, $(du -sh "$LAUNCH_DIR" | cut -f1))"
  elif [ -f "$LAUNCHER" ]; then
    ok "launcher bootstrap installed: $LAUNCH_DIR ($(find "$LAUNCH_DIR" -type f | wc -l) files, $(du -sh "$LAUNCH_DIR" | cut -f1))"
    note "  bin/ (launcher runtime + nexon_client, ~250 MB) arrives on the launcher's first run"
  else
    bad "no launcher at $LAUNCHER"; PROBLEMS=$((PROBLEMS+1))
  fi
elif [ "$SKIP_LAUNCHER" = 1 ]; then
  note "--skip-launcher: install NexonLauncherSetup.exe into the prefix yourself, e.g."
  note "  ./core/start_mabi.sh wine 'C:\\path\\NexonLauncherSetup.exe' /S"
elif [ -f "$LAUNCHER" ]; then
  ok "launcher already installed: $LAUNCHER"
else
  setup=$SETUP_FILE
  if [ -z "$setup" ]; then
    mkdir -p "$GAMEDIR/cache"
    setup=$GAMEDIR/cache/NexonLauncherSetup.exe
    if [ ! -s "$setup" ]; then
      # Nexon's own CDN endpoint behind the "Download Launcher" button; 7,880,968 bytes,
      # PE32 NSIS self-extractor (seen 2026-12-02).
      note "downloading NexonLauncherSetup.exe from download.nxfs.nexon.com"
      curl -fsSL --retry 3 -m 600 -o "$setup.part" \
        'https://download.nxfs.nexon.com/download-launcher?file=NexonLauncherSetup.exe' &&
        mv "$setup.part" "$setup" || { rm -f "$setup.part"; die "launcher download failed - pass --launcher-setup FILE"; }
    fi
  fi
  [ -f "$setup" ] || die "no installer at $setup"
  setup=$(realpath "$setup")
  ok "installer: $setup ($(stat -c %s "$setup") bytes)"
  # A path outside drive_c is only reachable from inside the prefix through a drive letter, and these prefixes
  # have no Z: -- stage 4 removes the unix-root drive on purpose, so nothing the game can run can walk the host.
  # Handed a Z:\ path wine answers "wine: failed to open …", and stage 5 then ends with an empty launcher
  # directory. Same rule as start_mabi.sh's registry imports: hand the Windows process a C:\ path, which means
  # putting the file where C: ends.
  mkdir -p "$PREFIX/drive_c/windows/tmp" || die "cannot create $PREFIX/drive_c/windows/tmp"
  cp "$setup" "$PREFIX/drive_c/windows/tmp/NexonLauncherSetup.exe" ||
      die "cannot stage the installer inside $PREFIX"
  note "running the NSIS installer silently (/S) - it lays down the bootstrap only; the NGS anti-cheat service registers when the game itself installs"
  wine_run 'C:\windows\tmp\NexonLauncherSetup.exe' /S >"$LOGS/launcher-setup.log" 2>&1
  # What NSIS lays down is only the bootstrap: nexon_launcher.exe, Uninstall.exe, logo, notices --
  # 4 files, 11 MB, measured on a clean prefix that was left alone for 300 s afterwards. Everything
  # under bin/ (the launcher's runtime, nexon_client, ~250 MB in the verified prefix) is fetched by
  # nexon_launcher.exe itself on its first run. So there is nothing here to wait for beyond the copy,
  # but the copy is still running when setup.exe returns: watch the file count until it stops moving,
  # then take the session down - a wineserver -k mid-copy is what leaves a 4-file husk behind.
  prev=-1; still=0
  for _ in {1..90}; do
    now=$(find "$LAUNCH_DIR" -type f 2>/dev/null | wc -l)
    if [ "$now" = "$prev" ]; then
      still=$((still + 1)); [ "$still" -ge 3 ] && break
    else
      still=0; prev=$now
    fi
    sleep 2
  done
  WINEPREFIX="$PREFIX" "$WINESERVER" -k >/dev/null 2>&1
  sleep 2
  pfx_settle
  rm -f "$PREFIX/drive_c/windows/tmp/NexonLauncherSetup.exe"   # the staged copy; NSIS is done with it
  if [ -f "$LAUNCHER" ]; then
    ok "launcher bootstrap installed: $LAUNCH_DIR ($(find "$LAUNCH_DIR" -type f | wc -l) files, $(du -sh "$LAUNCH_DIR" | cut -f1))"
    note "core/start_mabi.sh play starts it; the first run downloads bin/ (launcher runtime + client, ~250 MB)"
  else
    tail -12 "$LOGS/launcher-setup.log"
    bad "no launcher at $LAUNCHER after the silent install ($(find "$LAUNCH_DIR" -type f 2>/dev/null | wc -l) file(s) in $LAUNCH_DIR)"
    note "some NSIS builds need the wizard: ./core/start_mabi.sh wine 'C:\\windows\\tmp\\NexonLauncherSetup.exe' (the installer is staged there by this step)"
    die "launcher install failed"
  fi
fi

# ------------------------------------------------------------------ 6 finish
say "6/6  config"
# --check keeps its promise: it reports the toggles file rather than creating it, because a missing
# mabi.env is something the install lays down by itself, not something the user has to act on.
# A frame cap that does not match the panel is its own kind of broken: 144 on a 60 Hz laptop only moves the
# tearing around. Read the mode the compositor is actually driving (xrandr's current mode, or the preferred
# mode in /sys/class/drm) and default the cap to it; `cap auto` and `display probe` remain for the cases
# where neither host source can name a refresh.
panel_cap=144
read -r p_out p_res p_hz < <("$HERE/start_mabi.sh" display --raw 2>/dev/null) || true
if [ -n "$p_hz" ]; then
  panel_cap=$(awk -v h="$p_hz" 'BEGIN{printf "%.0f", h+0.5}')
  ok "panel ${p_out:-output} $p_res @ $p_hz Hz -- the frame cap defaults to $panel_cap"
elif [ -n "$DECK_MODEL" ]; then
  # No X display (Game Mode install) and DRM sysfs carries no refresh. The panel is fixed: 60 Hz LCD, 90 Hz OLED.
  panel_cap=60; [ "$DECK_MODEL" = 'Steam Deck OLED' ] && panel_cap=90
  ok "panel ${p_out:-output} ${p_res:-mode unknown} ($DECK_MODEL) -- no refresh read from xrandr; the frame cap defaults to $panel_cap"
else
  note "no panel mode in xrandr or /sys/class/drm -- cap defaults to $panel_cap; core/start_mabi.sh display probe asks inside the prefix"
fi
if [ "$CHECK_ONLY" = 1 ]; then
  [ -f "$ENVF" ] && ok "$ENVF present" || note "no $ENVF yet -- the install writes DXVK_CONFIG=dxvk.hud = fps; dxvk.maxFrameRate = $panel_cap; d3d9.maxFrameLatency = 2; dxvk.numCompilerThreads = 2 into it"
elif [ -f "$ENVF" ]; then
  ok "$ENVF kept"
else
  printf 'DXVK_CONFIG=dxvk.hud = fps; dxvk.maxFrameRate = %s; d3d9.maxFrameLatency = 2; dxvk.numCompilerThreads = 2\n' "$panel_cap" >"$ENVF" && ok "wrote $ENVF" ||
    bad "could not write $ENVF"
fi

# A 2 GiB card driving a 1080p panel is not hypothetical, it is box 3: five `Xid 13 ... Class 0000b097` faults
# on a compute channel in nine minutes at 1920x1080, and two full playing sessions at a clamped pixel count with
# the same runner, driver and DXVK build (notes/notes-mabi-gpu-xid13.md, 2026-12-12 sections 1, 2 and 12). The preset
# itself is core/start_mabi.sh's `options lowgpu`; all the installer decides is whether it is wanted, because
# this is the one moment a new user has no idea their card is small. The values are written on the first `play`,
# not here: Client.exe rewrites this whole option key when it exits, so an install-time write can be lost before
# session one ever reads it (that report, section 10.4). Threshold is <=2048 MiB, not <2 GB: the card that fails
# reports exactly 2048, and it is gated on the panel too, so a small card driving 1366x768 is left alone.
vram_mib=
if command -v nvidia-smi >/dev/null 2>&1; then
  vram_mib=$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null |
             head -1 | tr -dc '0-9')
fi
if [ -z "$vram_mib" ]; then
  for f in /sys/class/drm/card*/device/mem_info_vram_total; do        # amdgpu exposes it; Intel does not
    [ -r "$f" ] && vram_mib=$(( $(cat "$f") / 1048576 )) && break
  done
fi
# A Steam Deck / APU reports only the fixed VRAM carveout here (1024 MiB on the Deck) while the GPU really
# draws from the 16 GiB shared LPDDR5 (GTT). Treating that carveout as a <=2 GiB card queued the small-card
# preset on every Deck and clamped the panel's own 1280x800. Unified memory is not a small discrete card.
uma=0; gtt_mib=0
mem_mib=$(awk '/^MemTotal:/{print int($2/1024)}' /proc/meminfo 2>/dev/null); mem_mib=${mem_mib:-0}
if [ -n "$DECK_MODEL" ]; then
  uma=1
else
  for f in /sys/class/drm/card*/device/mem_info_gtt_total; do
    [ -r "$f" ] || continue
    gtt_mib=$(( $(cat "$f") / 1048576 ))
    if [ -n "$vram_mib" ] && [ "$vram_mib" -le 2048 ] && [ "$gtt_mib" -ge 4096 ] && [ "$mem_mib" -ge 8192 ]; then
      uma=1
    fi
    break
  done
fi
if [ "$uma" = 1 ]; then
  for f in /sys/class/drm/card*/device/mem_info_gtt_total; do
    [ -r "$f" ] && gtt_mib=$(( $(cat "$f") / 1048576 )) && break
  done
  note "unified-memory GPU${DECK_MODEL:+ ($DECK_MODEL)}: ${mem_mib} MiB system RAM shared with the GPU, sysfs VRAM carveout ${vram_mib:-?} MiB, GTT ${gtt_mib:-?} MiB -- not the <=2 GiB small-card case, so 'options lowgpu' is not queued"
fi
panel_mpx=0
case $p_res in [0-9]*x[0-9]*) panel_mpx=$(( ${p_res%x*} * ${p_res#*x} ));; esac
low_res=$("$HERE/start_mabi.sh" display --low 2>/dev/null)
MARK="${ENVF%/*}"
px=$(awk -v p="$panel_mpx" 'BEGIN{printf "%.1f Mpx", p/1000000}')
if [ "$uma" = 1 ]; then
  # Unified memory: the resolution preset is the user's call, not this heuristic's. The Deck note below
  # names the command that lowers the CPU-side effect work if it is wanted.
  :
elif [ -z "$vram_mib" ]; then
  # An unidentified card is not penalised: say what could not be read and leave the game's own options alone.
  note "card memory unknown (no nvidia-smi, no amdgpu sysfs) -- not touching the game's Width/Height or effects"
elif [ "$panel_mpx" = 0 ]; then
  # The preset's other half. Box 3's second Xid 13 report had no xrandr at all and had to fall back to a sysfs
  # preferred mode, so a missing mode is expected on some boxes: refuse to guess a pixel count, but name the
  # command that clamps anyway.
  note "card ${vram_mib} MiB but no panel mode read -- not guessing a size; core/start_mabi.sh display probe shows both sources, 'options lowgpu' clamps on request"
elif [ "$vram_mib" -le 2048 ] && [ "$panel_mpx" -gt 1000000 ]; then
  if [ "$CHECK_ONLY" = 1 ]; then
    note "card ${vram_mib} MiB driving a ${p_res} panel (${px}) -- 'options lowgpu' would clamp to ${low_res:-?} and turn effects off"
  else
    printf 'full\n' >"$MARK/.mabi-lowgpu-pending" &&
      note "card ${vram_mib} MiB driving a ${p_res} panel (${px}) -- the first 'play' clamps the client to ${low_res:-a smaller size} and turns effects and nameplates off"
    note "don't want it: rm $MARK/.mabi-lowgpu-pending    raise it later: core/start_mabi.sh options native    undo one preset: core/start_mabi.sh options restore logs/options-*.reg"
  fi
elif [ "$vram_mib" -le 2048 ]; then
  # Small card, small panel: the pixel count is already kind to it, so only the effect and nameplate work is
  # queued -- that part is drawn on the engine's single logic thread and the box's report calls it safe to drop
  # for any <=2 GiB card at any panel size (notes-to-dev 2026-12-12, §10 refinement 2). The marker says `fx`,
  # which tells the first `play` not to touch Width/Height.
  if [ "$CHECK_ONLY" = 1 ]; then
    note "card ${vram_mib} MiB driving a ${p_res} panel (${px}) -- at this size the preset would only turn effects and nameplates off"
  else
    printf 'fx\n' >"$MARK/.mabi-lowgpu-pending" &&
      note "card ${vram_mib} MiB driving a ${p_res} panel (${px}) -- the first 'play' turns effects and nameplates off and leaves the panel's own size alone"
    note "don't want it: rm $MARK/.mabi-lowgpu-pending    undo it: core/start_mabi.sh options restore logs/options-*.reg"
  fi
else
  ok "card ${vram_mib} MiB driving a ${p_res} panel -- not a small card, leaving the game's own options at the panel's size"
fi
if [ -f "$MARK/.mabi-lowgpu-pending" ]; then
  note "low-gpu preset pending ($(tr -dc 'a-z' <"$MARK/.mabi-lowgpu-pending" 2>/dev/null || echo full)) -- the next 'play' applies it and leaves .mabi-lowgpu-applied behind"
elif [ -f "$MARK/.mabi-lowgpu-applied" ]; then
  ok "low-gpu preset applied earlier -- 'core/start_mabi.sh options native' puts the panel's own size back"
fi
if [ -n "$DECK_MODEL" ]; then
  note "$DECK_MODEL: the engine is CPU-bound on one thread and the GPU shares memory with the desktop --"
  note "  if skills hitch after a long session, run 'core/start_mabi.sh watch 15 8h' (the census records"
  note "  client RSS, GTT/VRAM, PSI and GPU clocks) and try 'core/start_mabi.sh options cheap' (effects off,"
  note "  prints a restore line); close other apps and the launcher browser tab before playing."
fi

# The client itself comes off Nexon's CDN through the launcher, so there is no archive this script
# could fetch; what it can settle is where the client goes. The launcher's install dialog takes a
# path, spelled Z:\... inside Wine, and its default (C:\Nexon\Library\mabinogi) is inside the prefix.
find_client() { # find_client - print the folder holding appdata/Client.exe, if there is one
  local d
  for d in "$CLIENT_DIR" "$GAMEDIR/client" "$INSTALL"; do
    [ -n "$d" ] && [ -f "$d/appdata/Client.exe" ] && { printf '%s' "$d"; return 0; }
  done
  return 1
}
if [ "$CHECK_ONLY" = 1 ]; then
  if found=$(find_client); then
    client=$found
    ok "client folder: $client ($(du -sh "$client" 2>/dev/null | cut -f1))"
  else
    client=${CLIENT_DIR:-$INSTALL}
    # A missing client is a state, not a fault: the ~16 GB download is the Nexon launcher's job
    # (after login), never this installer's. It is only a failure when the user named a client
    # folder that exists but holds no client -- that contradiction can be acted on.
    if [ -n "$CLIENT_DIR" ] && [ -d "$CLIENT_DIR" ]; then
      bad "no client in the folder you chose: $CLIENT_DIR (expected appdata/Client.exe inside it)"
      PROBLEMS=$((PROBLEMS+1))
    else
      note "no client yet at $client -- start the launcher, log in and press Install there; it writes to $(winpath "$client")"
    fi
  fi
elif [ -n "$CLIENT_DIR" ]; then
  # An explicit --client is the answer to the question, so it wins over what happens to be on disk;
  # a client found somewhere else is reported, never moved.
  client=$CLIENT_DIR
  # A client folder outside drive_c needs a drive letter, and Z: is gone from these prefixes on purpose: this
  # is the branch a non-interactive install (the launcher UI, a script) takes, and without the mapping the
  # instruction printed below names a Z:\ path that no process in the prefix can open. Measured on
  # mabi-h4e2e: it printed `set the install path to Z:\home\dundell\Games\mabi-h4e2e\client` with no d: link in
  # dosdevices at all, while the interactive branch maps the same folder as D:.
  map_client_drive "$client"
  if [ -f "$client/appdata/Client.exe" ]; then
    ok "client folder: $client ($(du -sh "$client" 2>/dev/null | cut -f1)) -- the launcher verifies and patches it on Play"
  else
    mkdir -p "$client" || die "cannot create $client"
    ok "client folder ready: $client -- in the launcher set the install path to $(winpath "$client")"
    if found=$(find_client); then
      note "there is already a client at $found ($(du -sh "$found" 2>/dev/null | cut -f1)) - move it yourself or download again"
    fi
  fi
elif client=$(find_client); then
  ok "client folder: $client ($(du -sh "$client" 2>/dev/null | cut -f1)) -- the launcher verifies and patches it on Play"
elif [ -t 0 ]; then
  if [ "$(ask_yn "Client already downloaded in this prefix?" n)" = y ]; then
    while :; do
      client=$(ask "Which folder holds it (the one with appdata/Client.exe)" "")
      client=${client/#\~/"$HOME"}
      [ -n "$client" ] && [ -f "$client/appdata/Client.exe" ] && break
      bad "'$client' has no appdata/Client.exe"
    done
    ok "client: $client"
  else
    # The launcher's own default (inside the prefix) is the Windows-plausible answer: the folder the
    # client lives in is part of what the client reports about the machine, and
    # `Z:\home\<user>\Games\mabinogi\client` is unmistakably not a Windows path.
    client=$(ask "Download the client into which folder" "$INSTALL")
    client=${client/#\~/"$HOME"}
    mkdir -p "$client" || die "cannot create $client"
    map_client_drive "$client"
    ok "client folder ready: $client"
    note "log in, click Install, and set the launcher's path to $(winpath "$client")"
  fi
else
  client=$INSTALL
  note "no terminal: client stays at the launcher default $(winpath "$INSTALL")"
fi
printf '\n  game dir  %s\n' "$GAMEDIR"
printf '  prefix    %s\n' "$PREFIX"
printf '  wine      %s (%s)\n' "${RUNNER##*/}" "$WVER"
printf '  gpu dlls %s (%s)\n' "${GPU##*/}" "$(cat "$GPU/files/lib/wine/dxvk/version" 2>/dev/null)"
printf '  launcher  %s\n' "$LAUNCHER"
printf '  game      %s (%s)\n' "$client" "$([ -d "$client" ] && du -sh "$client" 2>/dev/null | cut -f1 || echo 'not downloaded yet - the launcher does it after login')"
printf '  toggles   %s\n' "$([ -f "$ENVF" ] && tr '\n' ' ' <"$ENVF" || echo '(no mabi.env: DXVK runs with its own defaults)')"
printf '  logs      %s\n' "$LOGS"
# The machine identifiers a prefix reports -- hostname, adapter MAC and name, disk model and serial, volume
# serial, board and BIOS strings -- come from this host unless Wine is the patched
# build (build/wine-12.0rc1-identity.patch), which reads them out of HKLM\Software\Wine\Identity and
# drive_c/.windows-serial instead. Say which case this runner is, rather than let it be a surprise later:
# core/start_mabi.sh identity draws and writes a per-prefix set.
if grep -qaP 'W\0i\0n\0e\0\\\0I\0d\0e\0n\0t\0i\0t\0y' "$RUNNER/files/lib/wine/x86_64-windows/iphlpapi.dll" 2>/dev/null; then
  printf '  identity  %s answers hostname / MAC / disk, volume and BIOS strings from the prefix\n' "${RUNNER##*/}"
  # Name the machine this prefix now answers as: stage 4 drew it, so a finished install shows what it produced
  # rather than leaving it to `hardening` to reveal on the first run.
  if [ -f "$GAMEDIR/identity.env" ]; then
    printf '            this prefix answers as %s\n' "$(ident_line)"
  else
    printf '            none drawn yet: play draws one into %s\n' "$GAMEDIR/identity.env"
  fi
else
  printf '  identity  %s is unpatched: Wine answers hostname / MAC / disk, volume and BIOS strings from this host (see build/wine-12.0rc1-identity.patch)\n' "${RUNNER##*/}"
fi
if [ "$CHECK_ONLY" = 1 ]; then
  if [ $PROBLEMS -gt 0 ]; then
    printf '\n%d problem(s) found; fix them and re-run without --check\n' "$PROBLEMS" >&2
    exit 1
  fi
  printf '\nnothing is missing: %s is ready to play\n' "$PREFIX"
  printf 'note: --check proves the parts, not that the launcher draws. core/start_mabi.sh play is the\n'
  printf '      test that counts: it waits for the launcher window to appear on screen.\n'
  exit 0
fi
# An install that printed a FAIL line must not report success. The launcher window reads the exit code, and a
# fresh install was showing "installed" next to two FAILs (notes/HANDOFF-v1.0.11.md defect 1): PROBLEMS was only
# honoured under --check. Any FAIL in install mode is now a non-zero exit with a pointer to --check.
if [ "${ANY_BAD:-0}" = 1 ]; then
  printf '\nsetup finished, but something above reported FAIL -- re-run with --check for the list\n' >&2
  exit 1
fi

runner_sh=$(dirname "$(realpath "$0")")/start_mabi.sh
[ -x "$runner_sh" ] ||
  die "setup is done, but start_mabi.sh is not next to this script - it is the file that plays the game"
# A prefix created on this box ends up with this host's filesystem written into its registry: Wine's
# font table (2040 values whose data is `Z:\usr\share\fonts\...`) and the folder Windows Installer
# recorded for every MSI it ran. Neither string is ever a Windows path, and both are readable by
# anything that inspects the machine, so move the files onto C: before the launcher's first run.
say "moving host paths onto C: in the prefix's registry"
env MABI_GAMEDIR="$GAMEDIR" MABI_RUNNER="$RUNNER" "$runner_sh" scrub
if [ "$RUN_AT_END" = 1 ]; then
  say "setup complete - starting $runner_sh"
  exec env MABI_GAMEDIR="$GAMEDIR" MABI_RUNNER="$RUNNER" "$runner_sh"
fi
say "setup complete; run $runner_sh when you want to play (log in, then Play downloads the client)"
