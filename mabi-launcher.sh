#!/usr/bin/env bash
# mabi-launcher.sh -- the launcher: dependency check, install, wine-environment stats and
# settings, and the Run button. This file is the application: it sits at the top of the repository and
# inside the AppImage, with core/ (the installer and the play command) and ui/ (the page and its CGI)
# beside it.
#
#   ./mabi-launcher.sh                  the interface, in a window of its own (mabi-webview)
#   ./mabi-launcher.sh serve [PORT]     the same page without opening a window
#   ./mabi-launcher.sh cli ACTION ...   the same actions in a terminal, no interface:
#       deps | install | stats | run | stop | log | cap N | hud on|graph|full|off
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
GAMEDIR=${MABI_GAMEDIR:-$HOME/Games/mabinogi}
RUNNER=${MABI_RUNNER:-$HOME/Games/runners/dwproton-11.0-17-x86_64}
INSTALL_SH="$CORE/install_mabi_debian.sh"
START_SH="$CORE/start_mabi.sh"
SESSION_LOG="$GAMEDIR/logs/session.log"   # core/start_mabi.sh writes it there, one per game folder
INSTALL_LOG=/tmp/mabi-install.log         # what the installer printed, mirrored for the page
WEB="$GAMEDIR/logs/web"
VERSION=${MABI_VERSION:-$(cat "$HERE/version" 2>/dev/null || echo development)}

# core/start_mabi.sh reads these two, so one place decides which prefix everything talks to.
export MABI_GAMEDIR="$GAMEDIR" MABI_RUNNER="$RUNNER" MABI_CORE="$CORE" MABI_VERSION="$VERSION"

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
act_hud()    { "$START_SH" hud "$@"; }
act_log() {
  [[ -r $SESSION_LOG ]] || { echo "no session log yet ($SESSION_LOG)"; return 0; }
  tail -n 150 "$SESSION_LOG"
}

# ------------------------------------------------------------------ interface
need_httpd() {
  command -v busybox >/dev/null 2>&1 && return 0
  die "the interface needs busybox (its httpd serves the page):
    sudo apt-get install -y busybox
or run the same actions in a terminal:
    $0 cli deps | install | stats | run | stop | log | cap N | hud on|graph|full|off"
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
           MABI_CORE MABI_GAMEDIR MABI_RUNNER MABI_VERSION; do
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
  local mb
  if [[ -x $HERE/mabi-webview ]] && "$HERE/mabi-webview" --check >/dev/null 2>&1; then
    "$HERE/mabi-webview" --title 'Mabinogi Launcher' --class mabinogi-launcher --icon "$HERE/ui/icon.svg" \
      --size 1120x780 "$1" >/dev/null 2>&1 & WINPID=$!
    return 0
  fi
  if mb=$(mini_browser); then
    "$mb" --dark-mode "$1" >/dev/null 2>&1 & WINPID=$!
    return 0
  fi
  return 1
}

# serve [browser:1|0]: bind 127.0.0.1, prove the CGI answers, then hold the foreground so Ctrl-C (or
# the page's Close button) takes the server down with the launcher.
act_serve() {
  local browser=${1:-0} port=${2:-}
  port=${port:-${MABI_PORT:-41777}}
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
      elif [ "$browser" = 1 ] && command -v xdg-open >/dev/null 2>&1; then
        note "no window available here: opened the interface in your browser"
        xdg-open "$url" >/dev/null 2>&1
        wait "$SRVPID"
      else
        note "interface on $url"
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
    mode=${1:-}; [ -n "$mode" ] || die "cli needs an action: deps|install|stats|run|stop|log|cap|hud|serve"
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
