#!/usr/bin/env bash
# install_mabi_debian.sh -- build a working Mabinogi setup from nothing on a Debian-family box.
#
#   ./install_mabi_debian.sh                 install into ~/Games/mabinogi, then launch
#   ./install_mabi_debian.sh --dir DIR       where the prefix and the game live
#   ./install_mabi_debian.sh --runner NAME   wine/Proton build to use (default dwproton-11.0-17-x86_64)
#   ./install_mabi_debian.sh --launcher-setup FILE
#                                            use a local NexonLauncherSetup.exe instead of fetching it
#   ./install_mabi_debian.sh --skip-launcher build the prefix only (launcher installed by hand)
#   ./install_mabi_debian.sh --client DIR    where the ~16 GB client lives (asked if not given)
#   ./install_mabi_debian.sh --check         report what is missing, change nothing, exit non-zero
#   ./install_mabi_debian.sh --no-run        set everything up but do not launch
#
# No Python anywhere: the prefix is bootstrapped by the wine build's own wine and the d3d dlls are
# placed by hand -- the same linking start_mabi.sh re-applies on every launch. The tarball does ship a
# Proton/UMU compatibility tool next to the wine build (a Python 3 program that also reaches out to
# NVIDIA's servers for its DLSS dlls); nothing in this project calls it. apt's winetricks is avoided
# -- it Depends: wine, which drops a second Wine on the box -- and the runner ships a /bin/sh
# winetricks at protonfixes/winetricks instead.
#
# Steps:
#   1 platform        Debian/Ubuntu/Pop, normal user, sudo where needed
#   2 host packages   curl/xz/zstd/cabextract, Vulkan + i386 multiarch (the launcher is a 32-bit
#                     PE), NVIDIA 32-bit multilib when a 64-bit driver is present, /dev/ntsync note
#   3 runner          dwproton release tarball + upstream .sha512sum asset, extracted to
#                     ~/Games/runners/<name>
#   4 prefix          bootstrapped by the build's wine, then the DXVK/vkd3d/nvapi/ICU dlls are copied
#                     into system32 and pinned native through WINEDLLOVERRIDES on every wine call;
#                     then the VC++/XAudio verbs the verified prefix needed (winetricks.log:
#                     vcrun2010/2012/2013/2015, d3dcompiler_43, d3dx9)
#   5 launcher        NexonLauncherSetup.exe from Nexon's own CDN, installed silently (this also
#                     registers the NGS anti-cheat service inside the prefix)
#   6 finish          mabi.env defaults, then the client folder: the launcher downloads ~16 GB from
#                     Nexon's CDN, so what is asked here is only *where* it goes (its own default is
#                     C:\Nexon\Library\mabinogi, inside the prefix). start_mabi.sh is the play command.

set -uo pipefail

HOME_DIR=${HOME:-/home}
GAMEDIR="$HOME_DIR/Games/mabinogi"
RUNNERS="$HOME_DIR/Games/runners"
RUNNER_NAME=dwproton-11.0-17-x86_64
SETUP_FILE=''
SKIP_LAUNCHER=0
RUN_AT_END=1
CHECK_ONLY=0
CLIENT_DIR=''

# The report's line protocol, read by both interfaces: say() opens a stage with "== N/6 name", then
# every finding is one line with a fixed eight-character prefix -- "  ok    ", "  FAIL  ", "  ..    "
# (a note that is a state, not a fault) and "  fix   " naming the exact command that clears a failure.
# ui/cgi-bin/mabi-api.sh parses those lines into the launcher window's health-check and install
# windows, so the page and the terminal show the same report. Colour is only used on a terminal: a log
# file or a window reading these lines gets clean text.
say()  { if [ -t 1 ]; then printf '\n\033[1m== %s\033[0m\n' "$*"; else printf '\n== %s\n' "$*"; fi; }
ok()   { printf '  ok    %s\n' "$*"; }
bad()  { printf '  FAIL  %s\n' "$*"; }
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
winpath() { # winpath <host-path> - the same path as Wine sees it, Z: being the host root
  printf 'Z:%s' "${1//\//\\}"
}

# ------------------------------------------------------------------ arguments
while [ $# -gt 0 ]; do
  case "$1" in
    --dir)            GAMEDIR=$2; shift 2 ;;
    --runner)         RUNNER_NAME=$2; shift 2 ;;
    --launcher-setup) SETUP_FILE=$2; shift 2 ;;
    --client)         CLIENT_DIR=$2; shift 2 ;;
    --skip-launcher)  SKIP_LAUNCHER=1; shift ;;
    --check)          CHECK_ONLY=1; RUN_AT_END=0; shift ;;
    --no-run)         RUN_AT_END=0; shift ;;
    -h|--help)        awk 'NR>1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$0"; exit 0 ;;
    *)                die "unknown option $1 (try --help)" ;;
  esac
done

PREFIX=$GAMEDIR/pfx
INSTALL=$PREFIX/drive_c/Nexon/Library/mabinogi
LAUNCHER=$PREFIX/drive_c/'Program Files (x86)'/Nexon/'Nexon Launcher'/nexon_launcher.exe
LAUNCH_DIR=${LAUNCHER%/*}
# NSIS lays down only the bootstrap: nexon_launcher.exe, Uninstall.exe, logo.ico and the legal notice
# -- 4 files, 11 MB, measured on a clean prefix left untouched for 300 s afterwards. bin/ holds the
# launcher's own runtime and nexon_client (308 files, 267 MB in the verified prefix) and the launcher
# downloads it on its first run, so bin/ says the launcher has been run, not that the install ended.
BIN_DIR=$LAUNCH_DIR/bin
RUNNER=$RUNNERS/$RUNNER_NAME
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
link_src() { # link_src <dll> -> the build's own copy, or nothing when this build has none
  local dll=$1 dir src
  for dir in "$RUNNER/files/lib/wine/dxvk" "$RUNNER/files/lib/wine/vkd3d-proton" "$RUNNER/files/lib/vkd3d" "$RUNNER/files/lib/wine/nvapi" "$RUNNER/files/lib/wine/icu"; do
    src=$dir/x86_64-windows/$dll.dll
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
wt_run() { # wt_run <verbs...> - winetricks, unattended
  # -q is not cosmetic: it sets W_OPT_UNATTENDED, which is what makes the vcrun verbs expand their
  # ${W_OPT_UNATTENDED:+/q} - without it msiexec and the redistributor bundles run interactively and
  # put eight "installing Visual C++ ..." windows on the desktop, where they sit until someone clicks.
  WINEPREFIX="$PREFIX" WINE="$WINE" WINETRICKS_SUPER_QUIET=1 WINEDEBUG=-all "$WINETRICKS" -q "$@"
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
[ -r /etc/os-release ] || die "/etc/os-release missing - not a Debian-family system"
. /etc/os-release
case " ${ID:-} ${ID_LIKE:-} " in
  *debian*|*ubuntu*|*pop*) ok "${PRETTY_NAME:-Debian}" ;;
  *) die "${PRETTY_NAME:-unknown distro} is not Debian-family; this script only handles apt systems" ;;
esac
command -v apt-get >/dev/null || die "apt-get not found"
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
# The NVIDIA PRIME pins below only make sense on an Intel/AMD + NVIDIA box; on anything else
# they are harmless but pointless, so say which case this is.
GPU_VMS=$(lspci -D 2>/dev/null | grep -cE 'VGA|3D controller')
HYBRID=0
[ "${GPU_VMS:-0}" -ge 2 ] && HYBRID=1
if [ $HYBRID = 1 ]; then
  ok "hybrid graphics: $GPU_VMS display devices - the NVIDIA PRIME pins below apply"
else
  note "single display device (${GPU_VMS:-0}) - the NVIDIA PRIME pins below do nothing here"
fi

# ------------------------------------------------------------------ 2 host packages
say "2/6  host packages"
PKGS_MIN=(curl ca-certificates tar xz-utils zstd cabextract libvulkan1 mesa-vulkan-drivers vulkan-tools)
MISSING=()
for p in "${PKGS_MIN[@]}"; do
  dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'install ok installed' || MISSING+=("$p")
done
if [ ${#MISSING[@]} -eq 0 ]; then
  ok "curl, ca-certificates, tar, xz-utils, zstd, cabextract, libvulkan1, mesa-vulkan-drivers, vulkan-tools"
else
  if [ "$CHECK_ONLY" = 1 ]; then bad "missing: ${MISSING[*]}"; fix "sudo apt-get install -y --no-install-recommends ${MISSING[*]}"; PROBLEMS=$((PROBLEMS+1));
  elif [ -z "$SUDO_MODE" ]; then
    note "run this yourself, then re-run the installer:"
    fix "sudo apt-get install -y --no-install-recommends ${MISSING[*]}"
    die "missing host packages"
  else
    note "installing: ${MISSING[*]}"
    as_root apt-get update -qq || die "apt-get update failed"
    as_root apt-get install -y --no-install-recommends "${MISSING[@]}" || die "package install failed"
  fi
fi

# The launcher's own window (mabi-webview) opens WebKitGTK at run time. The interface still works
# through WebKit's MiniBrowser or the user's browser when it is absent, so this is a note and never a
# failure - the game does not care what draws the launcher.
if ! ldconfig -p 2>/dev/null | grep -q 'libwebkit2gtk-4\.[01]\.so'; then
  note "no WebKitGTK: the launcher will open in a browser window instead of its own"
  fix "sudo apt-get install -y --no-install-recommends libwebkit2gtk-4.1-0"
fi
# 32-bit matters here: NexonLauncherSetup.exe, nexon_launcher.exe, nexon_client.exe and
# Mabinogi.exe are all PE32 (only the newer Client.exe is PE32+). The build ships i386 unix-side
# host libraries (files/lib/wine/i386-unix/*.so) and they link the system i386 libc
# (ldd files/lib/wine/i386-unix/crypt32.so -> /lib/i386-linux-gnu/libc.so.6), so multiarch is
# not optional. The rest only matter if a 32-bit guest actually loads them: this box plays with
# no libopenal1:i386 at all, so those are notes rather than failures.
if ! dpkg --print-foreign-architectures | grep -qx i386; then
  if [ "$CHECK_ONLY" = 1 ]; then bad "i386 multiarch not enabled"; fix "sudo dpkg --add-architecture i386 && sudo apt-get update"; PROBLEMS=$((PROBLEMS+1));
  else
    note "enabling i386 multiarch (the launcher and Mabinogi.exe are 32-bit)"
    [ -n "$SUDO_MODE" ] || { fix "sudo dpkg --add-architecture i386 && sudo apt-get update"; die "need the administrator password to add the i386 architecture"; }
    as_root dpkg --add-architecture i386 && as_root apt-get update -qq
  fi
fi
CORE32=(libc6:i386 libx11-6:i386)
EXTRA32=(libgl1:i386 libvulkan1:i386 mesa-vulkan-drivers:i386 libasound2t64:i386
         libgnutls30t64:i386 libgcrypt20:i386 libgpg-error0:i386 libosmesa6:i386
         libopenal1:i386 libncurses6:i386)
for p in "${CORE32[@]}"; do
  dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'install ok installed' && continue
  if [ "$CHECK_ONLY" = 1 ]; then bad "missing $p (the build's i386 host libraries need it)"; fix "sudo apt-get install -y --no-install-recommends $p"; PROBLEMS=$((PROBLEMS+1)); continue; fi
  [ -n "$SUDO_MODE" ] || { bad "no way to get the administrator password for $p"; fix "sudo apt-get install -y --no-install-recommends $p"; continue; }
  as_root apt-get install -y --no-install-recommends "$p" >/dev/null 2>&1 ||
    die "could not install $p - the wine build's 32-bit side cannot work without it"
  ok "$p"
done
for p in "${EXTRA32[@]}"; do
  dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'install ok installed' && continue
  if [ "$CHECK_ONLY" = 1 ]; then note "$p absent (only needed if a 32-bit guest loads it)"; continue; fi
  as_root apt-get install -y --no-install-recommends "$p" >/dev/null 2>&1 ||
    note "$p not installed (package name differs on this release, or no administrator password) - continuing"
done
# Ubuntu's nvidia-driver-* meta does not pull the 32-bit multilib set (Pop!_OS's does), so an
# NVIDIA box can have a working 64-bit driver and nothing for a 32-bit process.
NV64=$(dpkg -l 'libnvidia-gl-*' 2>/dev/null | awk '/^ii/{split($2,a,":"); if (a[2]!="i386") {print a[1]; exit}}')
if [ -n "$NV64" ] && [ ! -e /usr/lib/i386-linux-gnu/libGLX_nvidia.so.0 ]; then
  if [ -n "$SUDO_MODE" ] && as_root apt-get install -y --no-install-recommends "$NV64:i386" >/dev/null 2>&1; then
    ok "32-bit NVIDIA multilib installed: $NV64:i386"
  else
    note "NVIDIA driver looks 64-bit only"
    fix "sudo apt-get install -y $NV64:i386"
  fi
fi
[ -e /dev/ntsync ] && ok "/dev/ntsync present (Wine uses it directly)" ||
  note "/dev/ntsync absent - Wine falls back to esync/fsync (optional; Pop ships it, elsewhere: ntsync-dkms)"
if command -v vulkaninfo >/dev/null 2>&1; then
  DEV=$(vulkaninfo --summary 2>/dev/null | grep -c 'deviceName')
  [ "${DEV:-0}" -gt 0 ] && ok "Vulkan answers with $DEV device(s)" ||
    { bad "Vulkan libraries present but no device - check the GPU driver"; PROBLEMS=$((PROBLEMS+1)); }
else
  note "vulkan-tools missing: the driver is not tested"
fi
if [ $PROBLEMS -gt 0 ] && [ "$CHECK_ONLY" = 1 ]; then
  printf '\n%d problem(s) found; fix them and re-run without --check\n' "$PROBLEMS" >&2
  exit 1
fi

# ------------------------------------------------------------------ 3 runner
say "3/6  wine build"
mkdir -p "$RUNNERS" "$GAMEDIR" "$LOGS"
fetch_runner() { # fetch_runner <name> - release tarball + upstream sha512sum asset
  local name=$1 url target
  if [ -x "$RUNNERS/$name/files/bin/wine" ]; then ok "$name already installed"; return 0; fi
  url=$(printf 'https://github.com/dawn-winery/dwproton-mirror/releases/download/%s/%s.tar.xz' \
        "${name#dwproton-}" "$name")
  case "$name" in dwproton-*) ;; *) die "no download known for '$name' - put it in $RUNNERS yourself" ;; esac
  target=$RUNNERS/$name.tar.xz
  if [ -s "$target" ]; then
    note "$name archive already downloaded ($(stat -c %s "$target") bytes)"
  else
    note "downloading $url (~340 MB)"
    curl -fsSL --retry 3 -m 3600 -o "$target.part" "$url" && mv "$target.part" "$target" ||
      { rm -f "$target.part"; bad "download failed: $url"; return 1; }
  fi
  # The release publishes <tarball>.sha512sum next to the archive; checking it against a value
  # baked into this script would rot on every runner bump.
  if curl -fsSL -m 60 -o "$target.sha512" "$url.sha512sum"; then
    (cd "$RUNNERS" && sha512sum -c "$(basename "$target").sha512" >/dev/null) &&
      ok "sha512 verified against the release asset" || { bad "$name checksum mismatch"; return 1; }
  else
    note "no sha512sum asset reachable; size $(stat -c %s "$target") bytes"
  fi
  note "extracting $name (~1.6 GB unpacked, a minute)"
  tar -xf "$target" -C "$RUNNERS" || return 1
  [ -x "$RUNNERS/$name/files/bin/wine" ] || return 1
  ok "$name installed"
}
fetch_runner "$RUNNER_NAME" || die "could not install $RUNNER_NAME"
WVER=$("$WINE" --version 2>/dev/null)
ok "wine: $WVER"
[ -x "$WINETRICKS" ] && ok "winetricks: $WINETRICKS ($("$WINETRICKS" --version 2>/dev/null | head -1))" ||
  bad "no winetricks inside $RUNNER_NAME - VC++ redist step will be skipped"

# ------------------------------------------------------------------ 4 prefix
say "4/6  prefix"
mkdir -p "$PREFIX"
if [ -f "$PREFIX/system.reg" ]; then
  ok "prefix exists: $PREFIX"
else
  note "bootstrapping $PREFIX with $RUNNER_NAME's wine (~1 min)"
  wine_run cmd /c ver >"$LOGS/pfx-create.log" 2>&1 ||
    { tail -12 "$LOGS/pfx-create.log"; die "prefix creation failed"; }
  pfx_settle
  [ -f "$PREFIX/system.reg" ] || { tail -12 "$LOGS/pfx-create.log"; die "wine created no prefix at $PREFIX"; }
  ok "prefix up: $(grep -m1 '#arch=' "$PREFIX/system.reg" 2>/dev/null), $WVER"
fi
# Wine's own prefix creation drops *builtin* stub files named d3d9/dxgi/d3d11/d3d12... into system32,
# so an existence check proves nothing - the fresh prefix on this box had seven of them and none of
# them were DXVK's. The test is per-dll md5 against the runner's copy. Wine >= 9 serves 32-bit apps
# from the 64-bit host dlls, so system32 alone is enough - that is how the verified prefix is laid out
# (its SysWOW64 has no d3d9.dll and the 32-bit launcher still renders on the dGPU).
mismatch='' linked=''
for dll in $DXVK_DLLS $VKD3D_DLLS $VKD3D_LIBS $EXTRA_DLLS; do
  if ! src=$(link_src "$dll"); then note "$dll not shipped by $RUNNER_NAME - skipped"; continue; fi
  dst="$PREFIX/drive_c/windows/system32/$dll.dll"
  if [ -f "$dst" ] && [ "$(md5sum "$dst" | cut -d' ' -f1)" = "$(md5sum "$src" | cut -d' ' -f1)" ]; then
    continue
  fi
  if [ "$CHECK_ONLY" = 1 ]; then mismatch="${mismatch:+$mismatch }$dll"; continue; fi
  cp -f "$src" "$dst" && linked="${linked:+$linked }$dll"
done
if [ "$CHECK_ONLY" = 1 ]; then
  if [ -n "$mismatch" ]; then
    bad "prefix d3d dlls are not $RUNNER_NAME's copies: $mismatch"; PROBLEMS=$((PROBLEMS+1))
  else
    ok "d3d dlls are $RUNNER_NAME's copies ($(cat "$RUNNER/files/lib/wine/dxvk/version" 2>/dev/null))"
  fi
elif [ -n "$linked" ]; then
  ok "linked into system32: $linked"
else
  ok "d3d dlls already this build's copies ($(cat "$RUNNER/files/lib/wine/dxvk/version" 2>/dev/null))"
fi
# Verbs the verified prefix needed (its winetricks.log): the launcher's CEF page wants the
# VC++ runtimes and d3dcompiler, Mabinogi.exe wants d3dx9/XAudio.
VC_VERBS='vcrun2010 vcrun2012 vcrun2013 vcrun2015 d3dcompiler_43 d3dx9'
if [ "$CHECK_ONLY" = 1 ]; then
  # --check must not download or install anything: the prefix's own winetricks.log says which
  # verbs it already has.
  for verb in $VC_VERBS; do
    if grep -qx "$verb" "$PREFIX/winetricks.log" 2>/dev/null; then ok "winetricks $verb (already applied)";
    else bad "winetricks $verb not applied to $PREFIX"; PROBLEMS=$((PROBLEMS+1)); fi
  done
elif [ -x "$WINETRICKS" ]; then
  for verb in $VC_VERBS; do
    lf=$LOGS/winetricks-$verb.log
    if grep -qx "$verb" "$PREFIX/winetricks.log" 2>/dev/null; then
      ok "winetricks $verb (already applied)"
      continue
    fi
    if wt_run "$verb" >"$lf" 2>&1 && grep -qx "$verb" "$PREFIX/winetricks.log" 2>/dev/null; then
      ok "winetricks $verb"
    else
      note "winetricks $verb did not finish (see $lf) - the launcher may still need it"
    fi
  done
else
  note "skipping VC++/XAudio verbs: no winetricks in the runner"
fi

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
  ok "installer: $setup ($(stat -c %s "$setup") bytes)"
  note "running the NSIS installer silently (/S) - it also registers the NGS anti-cheat service"
  wine_run "$(winpath "$setup")" /S >"$LOGS/launcher-setup.log" 2>&1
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
  if [ -f "$LAUNCHER" ]; then
    ok "launcher bootstrap installed: $LAUNCH_DIR ($(find "$LAUNCH_DIR" -type f | wc -l) files, $(du -sh "$LAUNCH_DIR" | cut -f1))"
    note "core/start_mabi.sh play starts it; the first run downloads bin/ (launcher runtime + client, ~250 MB)"
  else
    tail -12 "$LOGS/launcher-setup.log"
    bad "no launcher at $LAUNCHER after the silent install ($(find "$LAUNCH_DIR" -type f 2>/dev/null | wc -l) file(s) in $LAUNCH_DIR)"
    note "some NSIS builds need the wizard: ./core/start_mabi.sh wine 'Z:\\...\\NexonLauncherSetup.exe'"
    die "launcher install failed"
  fi
fi

# ------------------------------------------------------------------ 6 finish
say "6/6  config"
[ -f "$ENVF" ] || { printf 'DXVK_CONFIG=dxvk.hud = fps; dxvk.maxFrameRate = 144\n' >"$ENVF"; ok "wrote $ENVF"; } ||
  ok "$ENVF kept"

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
    client=$(ask "Download the client into which folder" "$GAMEDIR/client")
    client=${client/#\~/"$HOME"}
    mkdir -p "$client" || die "cannot create $client"
    ok "client folder ready: $client"
    note "log in, click Install, and set the launcher's path to $(winpath "$client")"
  fi
else
  client=$INSTALL
  note "no terminal: client stays at the launcher default $(winpath "$INSTALL")"
fi
printf '\n  game dir  %s\n' "$GAMEDIR"
printf '  prefix    %s\n' "$PREFIX"
printf '  wine      %s (%s)\n' "$RUNNER_NAME" "$WVER"
printf '  launcher  %s\n' "$LAUNCHER"
printf '  game      %s (%s)\n' "$client" "$([ -d "$client" ] && du -sh "$client" 2>/dev/null | cut -f1 || echo 'not downloaded yet - the launcher does it after login')"
printf '  toggles   %s\n' "$(tr '\n' ' ' <"$ENVF")"
printf '  logs      %s\n' "$LOGS"
if [ "$CHECK_ONLY" = 1 ]; then
  if [ $PROBLEMS -gt 0 ]; then
    printf '\n%d problem(s) found; fix them and re-run without --check\n' "$PROBLEMS" >&2
    exit 1
  fi
  printf '\nnothing is missing: %s is ready to play\n' "$PREFIX"
  exit 0
fi

runner_sh=$(dirname "$(realpath "$0")")/start_mabi.sh
[ -x "$runner_sh" ] ||
  die "setup is done, but start_mabi.sh is not next to this script - it is the file that plays the game"
if [ "$RUN_AT_END" = 1 ]; then
  say "setup complete - starting $runner_sh"
  exec env MABI_GAMEDIR="$GAMEDIR" MABI_RUNNER="$RUNNER" "$runner_sh"
fi
say "setup complete; run $runner_sh when you want to play (log in, then Play downloads the client)"
