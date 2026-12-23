#!/usr/bin/env bash
# mabi-launcher.sh -- the launcher: dependency check, install, wine-environment stats and
# settings, and the Run button. This file is the application: it sits at the top of the repository and
# inside the AppImage, with core/ (the installer and the play command) and ui/ (the page and its CGI)
# beside it.
#
#   ./mabi-launcher.sh                  the interface, in a window of its own (mabi-webview)
#   ./mabi-launcher.sh serve [PORT]     the same page without opening a window
#   ./mabi-launcher.sh cli ACTION ...   the same actions in a terminal, no interface:
#       load [SECS] [FPS] | watch [EVERY [UNTIL]] | dir [PATH] | runner [NAME|PATH] | gpupin [NAME]
#       gpu show|hide|default | gpucheck [SECS] | display [probe] | identity [show|list|use NAME|new NAME|reset|apply|win10|win11|verify]
#
# Every action is one function that calls core/install_mabi_debian.sh or core/start_mabi.sh, so the
# page and the terminal cannot drift apart. The interface is busybox httpd serving ui/ with a
# bash CGI (ui/cgi-bin/mabi-api.sh) on 127.0.0.1: it listens on the loopback interface only, and
# the actions that change something require the token cookie the page was issued. No python anywhere:
# the page is HTML/CSS/JS, the server is busybox, the CGI and the logic are bash, and the numbers the
# page shows come from `core/start_mabi.sh probe` -- the same script the CLI runs.
set -uo pipefail

HERE=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
CORE=${MABI_CORE:-"$HERE/core"}
# Where the game lives and which wine build runs it are one setting, stored once:
#   ~/.config/mabinogi-launcher/config   GAMEDIR=... / RUNNER=... / GPUBUILD=...
# An explicit environment value still wins, then the saved choice, then the default. The interface's CGI
# resolves them the same way, so the window and the terminal can never end up driving two prefixes, and
# `dir PATH` from either surface is picked up by everything that follows.
CFGDIR=${XDG_CONFIG_HOME:-$HOME/.config}/mabinogi-launcher
CFGF=$CFGDIR/config
cfg_get() { [[ -r $CFGF ]] && sed -n "s/^$1=//p" "$CFGF" | tail -1; }
cfg_set() { # cfg_set KEY VALUE -- one key rewritten, the others kept, and never a blank
  local key=$1 val=$2
  [[ -n $val ]] || die "refusing to save an empty $key"
  mkdir -p "$CFGDIR" || die "cannot create $CFGDIR"
  { grep -v "^$key=" "$CFGF" 2>/dev/null; printf '%s=%s\n' "$key" "$val"; } >"$CFGF.tmp" &&
    mv "$CFGF.tmp" "$CFGF" || die "cannot write $CFGF"
}
GAMEDIR=${MABI_GAMEDIR:-$(cfg_get GAMEDIR)}; GAMEDIR=${GAMEDIR:-$HOME/Games/mabinogi}
INSTALL_SH="$CORE/install_mabi_debian.sh"
START_SH="$CORE/start_mabi.sh"
SESSION_LOG="$GAMEDIR/logs/session.log"   # core/start_mabi.sh writes it there, one per game folder
INSTALL_LOG=/tmp/mabi-install.log         # what the installer printed, mirrored for the page
# The interface's own state (token cookie, httpd log, the install job's log and pid) is *not* inside the
# game folder: the folder is a setting the page can change while the interface is running, and a token
# that moves with the folder would log the page out mid-change.
WEB=$CFGDIR/web
VERSION=${MABI_VERSION:-$(cat "$HERE/version" 2>/dev/null || echo development)}

# Only the layout is exported. The game folder and the wine build are deliberately NOT pinned here:
# `serve` hands this process's environment to the long-lived busybox httpd, so an exported snapshot froze
# them for every request the page made afterwards -- measured, the Settings build picker wrote the new
# choice and the next request still started the build the window had booted with. core/start_mabi.sh,
# core/install_mabi_debian.sh and ui/cgi-bin/mabi-api.sh each read the same config with the same
# precedence, so resolving per call is what keeps one window, one terminal and one installer in agreement.
export MABI_CORE="$CORE" MABI_VERSION="$VERSION"

die() { printf 'mabi-launcher: %s\n' "$*" >&2; exit 1; }
note() { printf '  ..    %s\n' "$*" >&2; }
[[ -x $INSTALL_SH && -x $START_SH ]] ||
  die "core/install_mabi_debian.sh and core/start_mabi.sh must be next to each other (MABI_CORE=$CORE)"

# ------------------------------------------------------------------ actions
# Each one writes to stdout and keeps the tool's own exit status, which is the answer to the
# question that was asked. The page's CGI runs exactly these.
act_deps()   { "$INSTALL_SH" --check --dir "$GAMEDIR"; }
act_install(){ "$INSTALL_SH" --dir "$GAMEDIR" --no-run 2>&1 | tee "$INSTALL_LOG"; }
act_stats()  { "$START_SH" status; }
act_run()    { "$START_SH" play; }
act_stop()   { "$START_SH" stop; }
act_cap()    { "$START_SH" cap "$@"; }
act_display(){ "$START_SH" display "$@"; }
act_hud()    { "$START_SH" hud "$@"; }
act_dir() { # act_dir [PATH] - report, or save, the folder the game lives in
  local d
  if [ -z "${1:-}" ]; then
    printf '  game dir  %s\n' "$GAMEDIR"
    printf '  free      %s\n' "$(df -Pk "$GAMEDIR" 2>/dev/null | awk 'NR==2{printf "%.1f GiB", $4/1048576}')"
    if [ -r "$CFGF" ] && grep -q '^GAMEDIR=' "$CFGF"; then
      printf '  saved     %s\n' "$CFGF"
    else
      printf '  saved     (nothing: the default, and $MABI_GAMEDIR overrides it for one command)\n'
    fi
    printf '  change    %s cli dir PATH\n' "$0"
    return 0
  fi
  d=${1/#\~/"$HOME"}
  [[ $d == /* ]] || die "give an absolute path, or one starting with ~/, not: $1"
  d=${d%/}
  [[ -n $d && $d != / ]] || die "that leaves no folder to use: $1"
  mkdir -p "$d" || die "cannot create $d"
  cfg_set GAMEDIR "$d"
  printf 'game folder saved: %s (%s free there)\n' "$d" \
    "$(df -Pk "$d" | awk 'NR==2{printf "%.1f GiB", $4/1048576}')"
  printf '  ..    an empty folder is built up from nothing: this starts a new install, it does not move the old one\n'
}

act_runner() { # act_runner [NAME|PATH] -- list the wine builds on this box, or pick one
  local r=${1:-}
  if [ -z "$r" ]; then "$START_SH" runner; return $?; fi
  r=${r/#\~/"$HOME"}
  [[ $r == /* ]] || r=$HOME/Games/runners/$r
  # core/start_mabi.sh runner saves the choice and re-pins this prefix's VC++ runtime to that build's
  # copies, so the page, this CLI and the terminal cannot end up with three ideas about which build runs
  # the game. The GPU dlls (DXVK and friends) are a separate choice: see act_gpupin.
  "$START_SH" runner "$r" || return $?
}
act_gpupin() { # act_gpupin [NAME|default|follow] -- which build's DXVK/vkd3d/nvapi copies the prefix holds
  # No argument reports what is pinned now; `default` is this release's pairing, `follow` the wine build's
  # own copies. core/start_mabi.sh refuses to re-pin while a session is up.
  "$START_SH" gpupin "${1:-}"
}

act_gpu() { # act_gpu [show|hide|default] -- whether DXVK hands out its fake NVIDIA ids at DXGI level.
  # One config line, and gpucheck below reads the answer back; core owns the value.
  "$START_SH" gpu "${1:-show}"
}
act_gpucheck() { # act_gpucheck [SECS] -- what DXGI answers for the adapter and its memory, both bitnesses,
  # without starting a game session. core refuses while a session is up.
  "$START_SH" gpucheck "${1:-30}"
}
act_identity() { # act_identity [show|list|use NAME|new NAME|reset|apply|win10|win11|verify] -- which machine
  # this prefix answers as: hostname, disk and volume serials, MACs, the firmware table, the Windows version.
  # core owns the values, and refuses to change them while a session is up; the page's card calls this too.
  [ $# -eq 0 ] && set -- show
  "$START_SH" identity "$@"
}
act_options() { # act_options [show|cheap|KEY=VALUE..] -- the game's own graphics options (game side).
  # core refuses to change them while client.exe is up, because Client.exe writes every option back when
  # it exits; that refusal is this command's answer, and it is the same one the page shows.
  "$START_SH" options "$@"
}
act_load() { # act_load [SECS] [HUDFPS] -- one sample of the client's single logic thread
  "$START_SH" load "$@"
}
act_watch() { # act_watch [EVERY [UNTIL]] -- the anti-cheat census, in the foreground: Ctrl-C stops it.
  # The page starts the same command detached, so it has a Stop button instead; the terminal does not need
  # one, and a census started here is reported by the page as one started in a terminal.
  "$START_SH" watch "$@"
}
act_log() {
  [[ -r $SESSION_LOG ]] || { echo "no session log yet ($SESSION_LOG)"; return 0; }
  tail -n 150 "$SESSION_LOG"
}

# ------------------------------------------------------------------ interface
need_httpd() {
  command -v busybox >/dev/null 2>&1 && return 0
  die "the interface needs busybox (its httpd serves the page):
    Debian family:  sudo apt-get install -y busybox
    Fedora family:  sudo dnf install busybox        (an rpm-ostree image: rpm-ostree install busybox, then reboot)
    Arch family:    sudo pacman -S --needed busybox      (SteamOS: sudo steamos-readonly disable first)
  (the AppImage and the tarball bundle a static busybox and put it first on PATH; this message means you are
   running the repository scripts from a checkout)
or run the same actions in a terminal:
    $0 cli deps | install | stats | run | stop | log | cap N|auto | hud on|graph|full|off | display [probe|--low] | options [show|cheap|lowgpu|native|restore FILE] | load [SECS] [FPS] | watch [EVERY [UNTIL]] | dir [PATH] | runner [NAME] | gpupin [NAME] | gpu | gpucheck | identity | gpuguard"
}

# A wine session started by the CGI inherits busybox httpd's stripped environment: no display, no
# compositor socket, no session bus -- and a game whose window never appears is not a bug in the game.
# These are the keys a desktop session needs; the CGI reads them back by name (the file is data, and
# is never sourced).
web_env() {
  mkdir -p "$WEB" || return 1
  : >"$WEB/env"
  local k
  for k in DISPLAY WAYLAND_DISPLAY XDG_SESSION_TYPE XDG_RUNTIME_DIR XDG_SEAT XDG_VTNR \
           DBUS_SESSION_BUS_ADDRESS XAUTHORITY GDK_BACKEND QT_QPA_PLATFORM LANG LC_ALL PATH \
           MABI_CORE MABI_VERSION MABI_APPIMAGE; do
    [[ -n ${!k:-} ]] && printf '%s=%s\n' "$k" "${!k}" >>"$WEB/env"
  done
}

# The page in a window of its own, best first:
#   main/mabi-webview   the launcher's own window: WebKitGTK opened at run time (main/webview.c), so the
#                       interface never looks like a browser. build/appimage.sh compiles it; the binary
#                       links nothing but glibc, so it runs wherever WebKitGTK is installed.
#   MiniBrowser         WebKit's own sample browser, shipped by libwebkit2gtk: the same page in a window
#                       that still has an address bar above it.
#   the user's browser  the last resort, and worth saying out loud because it is not what is wanted.
WINPID='' SRVPID=''
mini_browser() {
  local d
  for d in "/usr/lib/$(uname -m)-linux-gnu/webkit2gtk-4.1" "/usr/lib/$(uname -m)-linux-gnu/webkit2gtk-4.0" \
           /usr/lib64/webkit2gtk-4.1 /usr/libexec; do
    [[ -x $d/MiniBrowser ]] && { printf '%s' "$d/MiniBrowser"; return 0; }
  done
  return 1
}
open_window() { # open_window <url> - leaves the window process in WINPID, empty when no window is possible
  local mb why
  if [[ -x $HERE/mabi-webview ]]; then
    if "$HERE/mabi-webview" --check >/dev/null 2>&1; then
      "$HERE/mabi-webview" --title 'Mabinogi Launcher' --class mabinogi-launcher --icon "$HERE/ui/icon.svg" \
        --size 1120x780 "$1" >/dev/null 2>&1 & WINPID=$!
      return 0
    fi
    why=$("$HERE/mabi-webview" --check 2>&1 | head -1)
    note "${why:-mabi-webview --check failed}"
  fi
  if mb=$(mini_browser); then
    "$mb" --dark-mode "$1" >/dev/null 2>&1 & WINPID=$!
    return 0
  fi
  return 1
}

# open_browser <url> - last resort when no WebKitGTK window is possible. xdg-open is tried first; when the
# desktop portal is missing (SteamOS builds have shipped a broken xdg-desktop-portal where xdg-open returns
# an error) or xdg-open is absent, launch a browser directly, including Flatpak exports on PATH (a Deck has
# com.google.Chrome there). The browser is not tied to WINPID: with an existing browser instance the command
# returns as soon as the tab is handed off, and killing it would only close the user's server.
open_browser() {
  local url=$1 b
  # Prefer an app-mode Chromium window (no tabs or address bar) over handing the URL to the desktop's
  # default browser: on a Deck without WebKitGTK the default Firefox opens a normal tab, while
  # `--app=` gives a standalone 1120x780 window until webkit2gtk-4.1 is installed for mabi-webview.
  for b in com.google.Chrome com.microsoft.Edge com.brave.Browser org.chromium.Chromium \
           google-chrome google-chrome-stable chromium chromium-browser microsoft-edge-stable brave-browser; do
    if command -v "$b" >/dev/null 2>&1; then
      "$b" --app="$url" --window-size=1120,780 >/dev/null 2>&1 &
      printf '%s' "$b"; return 0
    fi
  done
  if command -v xdg-open >/dev/null 2>&1 && xdg-open "$url" >/dev/null 2>&1; then
    printf 'xdg-open'
    return 0
  fi
  for b in firefox org.mozilla.firefox; do
    if command -v "$b" >/dev/null 2>&1; then
      "$b" --new-window "$url" >/dev/null 2>&1 &
      printf '%s' "$b"; return 0
    fi
  done
  return 1
}

# serve [browser:1|0] [PORT]: bind 127.0.0.1, prove the CGI answers, then hold the foreground so Ctrl-C (or
# the page's Close button) takes the server down with the launcher.
act_serve() {
  local browser=${1:-0} port=${2:-}
  # A fixed default port makes two launchers on one box collide -- two game folders side by side, or an httpd
  # still listening from a run whose window was killed (STATUS 2026-12-13: three stale launcher servers held
  # 41777-41780, one of them serving an already-deleted extraction folder, so the next launcher silently landed
  # on 41778 and nobody could tell which window belonged to which prefix). Nothing in the game cares about the
  # number: the page opens whichever port answered, the CLI reads the pid file, and the CGI is same-origin. So
  # start from a random port below the ephemeral range and let MABI_PORT pin one for a terminal.
  port=${port:-${MABI_PORT:-$((20000 + RANDOM % 12000))}}
  need_httpd
  [[ -d $HERE/ui/cgi-bin ]] || die "main/ui is missing next to this script ($HERE/ui)"
  web_env || die "cannot write $WEB"

  local n url
  for n in "$port" "$((port + 1))" "$((port + 2))" "$((port + 3))"; do
    busybox httpd -f -p "127.0.0.1:$n" -h "$HERE/ui" >"$WEB/httpd.log" 2>&1 &
    SRVPID=$!        # deliberately not local: the EXIT trap also runs once this function has returned
    sleep 0.5
    if kill -0 "$SRVPID" 2>/dev/null && curl -sf -m 4 "http://127.0.0.1:$n/cgi-bin/mabi-api.sh/hello" >/dev/null 2>&1; then
      printf '%s\n' "$SRVPID" >"$WEB/httpd.pid"
      url="http://127.0.0.1:$n/"
      cleanup() {
        [[ -n $SRVPID ]] && kill "$SRVPID" 2>/dev/null
        [[ -n $WINPID ]] && kill "$WINPID" 2>/dev/null
        rm -f "$WEB/httpd.pid"
      }
      trap cleanup INT TERM EXIT
      if [ "$browser" = 1 ] && open_window "$url"; then
        # Whichever dies first -- the window, or the server behind the page's Close button -- takes the
        # other down with it, so nothing is left running behind a dead page.
        while kill -0 "$WINPID" 2>/dev/null && kill -0 "$SRVPID" 2>/dev/null; do sleep 1; done
      elif [ "$browser" = 1 ] && b=$(open_browser "$url"); then
        note "no WebKitGTK window: opened the interface with $b"
        wait "$SRVPID"
      else
        note "no WebKitGTK window and no browser to open: interface on $url"
        wait "$SRVPID"
      fi
      return 0
    fi
    kill "$SRVPID" 2>/dev/null
  done
  die "could not get a port on 127.0.0.1:$port-$((port + 3)); see $WEB/httpd.log"
}

# ------------------------------------------------------------------ dispatch
case ${1:-gui} in
  cli)
    shift
    mode=${1:-}; [ -n "$mode" ] || die "cli needs an action: deps|install|stats|run|stop|log|cap|hud|display|options|load|watch|dir|runner|gpupin|gpu|gpucheck|identity|serve"
    shift
    case $mode in
      deps)    act_deps ;;
      install) act_install ;;
      stats)   act_stats ;;
      run)     act_run ;;
      stop)    act_stop ;;
      log)     act_log ;;
      cap)     act_cap "$@" ;;
      hud)     act_hud "$@" ;;
      options)   act_options "$@" ;;
      load)      act_load "$@" ;;
      watch)     act_watch "$@" ;;
      dir)     act_dir "$@" ;;
      runner)    act_runner "$@" ;;
      gpupin)    act_gpupin "$@" ;;
      gpu)       act_gpu "$@" ;;
      gpucheck)  act_gpucheck "$@" ;;
      display)   act_display "$@" ;;
      identity)  act_identity "$@" ;;
      serve)   act_serve 0 "${1:-}" ;;
      *)       die "unknown action '$mode'" ;;
    esac
    ;;
  serve) shift; act_serve 0 "${1:-}" ;;
  gui|'')  act_serve 1 ;;
  -h|--help|help)
    sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
    ;;
  *) die "unknown argument '$1' (try: cli deps, serve, or no argument for the interface)" ;;
esac
