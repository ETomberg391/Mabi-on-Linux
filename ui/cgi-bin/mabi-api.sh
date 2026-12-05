#!/usr/bin/env bash
# mabi-api.sh -- the HTTP side of the launcher UI.
#
# busybox httpd serves main/ui as its document root and runs this for every /cgi-bin/mabi-api.sh/<action>
# request. No framework and no python: the transport is busybox httpd, the state comes from
# `core/start_mabi.sh probe`, and every button calls the same core script the CLI calls, so the two
# interfaces cannot disagree about what is installed or what is running.
#
# It listens on 127.0.0.1 only. A token cookie is issued on the first request and required by the
# actions that change something; SameSite=Lax means a page on another origin cannot send it.
set -uo pipefail

HERE=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)      # .../main/ui/cgi-bin
UI=${HERE%/*}                                                      # .../main/ui
CORE=${MABI_CORE:-"${UI%/*}/core"}                                # .../main/core
# The game folder and the wine build are a *setting* the page can change, resolved here the same way
# mabi-launcher.sh resolves them: real environment, then ~/.config/mabinogi-launcher/config, then the
# default. Nothing else in the interface gets to pick a prefix.
CFGDIR=${XDG_CONFIG_HOME:-$HOME/.config}/mabinogi-launcher
CFGF=$CFGDIR/config
cfg_get() { [[ -r $CFGF ]] && sed -n "s/^$1=//p" "$CFGF" | tail -1; }
cfg_set() { # cfg_set KEY VALUE -- one key rewritten, the others kept, and never a blank
  local key=$1 val=$2
  [[ -n $val ]] || return 1
  mkdir -p "$CFGDIR" 2>/dev/null || return 1
  { grep -v "^$key=" "$CFGF" 2>/dev/null; printf '%s=%s\n' "$key" "$val"; } >"$CFGF.tmp" &&
    mv "$CFGF.tmp" "$CFGF"
}
GAMEDIR=${MABI_GAMEDIR:-$(cfg_get GAMEDIR)}; GAMEDIR=${GAMEDIR:-"$HOME/Games/mabinogi"}
# The saved choice (this page's picker, `core/start_mabi.sh runner NAME`, `mabi-launcher.sh cli runner`)
# outranks the installer's record $pfx/.mabi-runner, and the record is only the default. It used to be the
# other way round, which made the picker silently lose to the build that first created the prefix: the page
# could say one build was in use while the terminal ran another. Switching is safe because picking a build
# re-pins the prefix's d3d and VC++ dlls to that build's copies in the same request, which is what `play`
# re-checks on every launch anyway. $MABI_RUNNER still wins for a one-off A/B. Same order as
# core/start_mabi.sh, mabi-launcher.sh and install_mabi_debian.sh, so page and terminal agree.
RUNNER=${MABI_RUNNER:-$(cfg_get RUNNER)}
RUNNER=${RUNNER:-$(cat "$GAMEDIR/pfx/.mabi-runner" 2>/dev/null)}
RUNNER=${RUNNER:-"$HOME/Games/runners/dwproton-10.0-26-x86_64"}
# Only the built-in default falls back; a build the page or MABI_RUNNER named and that is not installed
# stays an error rather than quietly running the game on another wine. Same rule as core/start_mabi.sh.
[[ -x $RUNNER/files/bin/wine ]] ||
  [[ ! -x "$HOME/Games/runners/GE-Proton11-16-x86_64/files/bin/wine" ]] ||
  RUNNER="$HOME/Games/runners/GE-Proton11-16-x86_64"
# A bare build name resolves under ~/Games/runners; a path is taken as given (same as setrunner).
[[ $RUNNER == /* ]] || RUNNER="$HOME/Games/runners/$RUNNER"
# The GPU side (the DXVK / vkd3d-proton / nvapi / ICU copies the prefix holds) is a separate build, so the
# page can change wine without moving DXVK underneath it. core/start_mabi.sh gpupin writes the setting.
GPU=${MABI_GPU:-$(cfg_get GPUBUILD)}
GPU=${GPU:-"$HOME/Games/runners/GE-Proton11-16-x86_64"}
[[ $GPU == /* ]] || GPU="$HOME/Games/runners/$GPU"
[[ -d $GPU/files/lib/wine/dxvk ]] || GPU=$RUNNER
START_SH="$CORE/start_mabi.sh"
INSTALL_SH="$CORE/install_mabi_debian.sh"

WEB=$CFGDIR/web                    # token, httpd log, install job log/pid: the interface's own state
SESSION_LOG="$GAMEDIR/logs/session.log"
TOKF=$WEB/token
ENVF=$WEB/env
JOBPID=$WEB/jobpid
JOBEXIT=$WEB/jobexit
JOBLOG=$WEB/install.log

# ------------------------------------------------------------------ plumbing
json() {
    local hdr='Cache-Control: no-store'
    [[ -n ${COOKIE:-} ]] && hdr="$COOKIE"$'\r\n'"$hdr"
    printf 'Content-Type: application/json; charset=utf-8\r\n%s\r\n\r\n%s\n' "$hdr" "$1"
}
jesc()    { local s=${1-}; s=${s//\\/\\\\}; s=${s//\"/\\\"}; s=${s//$'\n'/\\n}; s=${s//$'\t'/\\t};
           s=${s//[[:cntrl:]]/}; printf '%s' "$s"; }
kv_json() { # kv_json <key=value lines> -> "k":"v",... (tab-separated path+size values are kept whole)
    local line k v out=''
    while IFS= read -r line; do
        [[ $line == *=* ]] || continue
        k=${line%%=*}; v=${line#*=}
        out+="${out:+,}\"$(jesc "$k")\":\"$(jesc "$v")\""
    done
    printf '{%s}' "$out"
}
urldec()  { local s=${1-}; s=${s//+/ }; s=${s//%/\\x}; printf '%b' "$s"; }   # a folder may hold a space

# --check text in, JSON out. The report is exactly what the CLI prints: "== N/6 stage" headers and
# results prefixed "  ok    ", "  FAIL  ", "  ..    ", plus "  fix   " naming the command that would
# clear a failure. Turning those lines into rows is what lets the window answer with a verdict and a
# copyable fix instead of a wall of monospace the user has to read themselves.
check_json() { # check_json < ansi-stripped --check output
    awk '
      function esc(s) { gsub(/\\/,"\\\\\\\\",s); gsub(/"/,"\\\"",s); gsub(/[\001-\037]/," ",s); return s }
      function row(kind,text) {
        rows = rows sprintf("%s{\"s\":\"%s\",\"stage\":\"%s\",\"t\":\"%s\"}", (n++ ? "," : ""), kind, esc(stage), esc(text))
        if (kind=="bad") bad++; if (kind=="note") notes++
      }
      /^== [0-9]+\/[0-9]+/ { stage = substr($0,4); gsub(/^ +| +$/,"",stage); next }
      /^  ok    /   { row("ok",   substr($0,9)); next }
      /^  FAIL  /   { row("bad",  substr($0,9)); next }
      /^  \.\.    / { row("note", substr($0,9)); next }
      /^  fix   /   { fix = fix sprintf("%s%s", (nf++ ? "\\n" : ""), esc(substr($0,9))); next }
      /^ERROR: /    { row("bad", substr($0,8)); next }
      END { printf "\"problems\":%d,\"notes\":%d,\"stage\":\"%s\",\"rows\":[%s],\"fix\":\"%s\"", bad+0, notes+0, esc(stage), rows, fix }
    '
}

# busybox httpd gives a CGI a bare environment: no DISPLAY, no Wayland socket, no dbus address.
# The launcher writes those to $ENVF when it starts, and only these keys are read back (the file is
# data, never sourced). Without this `Run` would start wine on a headless session and the window
# would never appear.
load_session_env() {
    [[ -r $ENVF ]] || return 0
    local k v
    while IFS='=' read -r k v; do
        case $k in
          DISPLAY|WAYLAND_DISPLAY|XDG_SESSION_TYPE|XDG_RUNTIME_DIR|XDG_SEAT|XDG_VTNR|\
          DBUS_SESSION_BUS_ADDRESS|XAUTHORITY|GDK_BACKEND|QT_QPA_PLATFORM|LANG|LC_ALL|PATH|\
          MABI_CORE|MABI_VERSION) export "$k=$v" ;;
        esac
    done <"$ENVF"
}

# token: issued once per game dir, required by anything that changes state
COOKIE=''
tok_ok() { [[ ${HTTP_COOKIE:-} == *"mabitok=${1}"* ]]; }
new_token() {
    local t
    t=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
    printf '%s\n' "$t" >"$TOKF" && printf '%s' "$t"
}
init_token() {
    mkdir -p "$WEB" || { json '{"error":"cannot write '"$(jesc "$WEB")"'"}'; return 1; }
    local t
    if [[ -r $TOKF ]]; then t=$(head -1 "$TOKF"); else t=$(new_token); fi
    [[ -n $t ]] || { t=$(new_token); }
    COOKIE="Set-Cookie: mabitok=$t; Path=/; SameSite=Lax"
    TOK=$t
}

action=$(sed -e 's#^/cgi-bin/[^/]*##' -e 's#/\+$##' <<<"${PATH_INFO:-}")
action=${action#/}

run_core() { # run_core <script> <args...> -> JSON {ok,out}
    local out rc
    out=$("$@" 2>&1); rc=$?
    json "{\"ok\":$([ $rc -eq 0 ] && echo true || echo false),\"rc\":$rc,\"out\":\"$(jesc "$out")\"}"
}

need_token_or() { # need_token_or -> answers the request itself when the cookie is missing/wrong
    if tok_ok "$TOK"; then return 0; fi
    json '{"ok":false,"error":"not authorised: reload the launcher page"}'
    return 1
}

load_session_env
# The core scripts take the folder and the build from the environment: export what was resolved above so
# play/stop/probe all act on the folder the page is showing.
export MABI_GAMEDIR="$GAMEDIR" MABI_RUNNER="$RUNNER" MABI_GPU="$GPU"
init_token || exit 0

case $action in
  ''|hello)
    json "{\"version\":\"$(jesc "${MABI_VERSION:-dev}")\",\"gamedir\":\"$(jesc "$GAMEDIR")\",\"runner\":\"$(jesc "${RUNNER##*/}")\",\"core\":\"$(jesc "$CORE")\"}"
    ;;

  state)
    probe=$("$START_SH" probe 2>&1)
    body=$(kv_json <<<"$probe")
    running_job=no
    [[ -r $JOBPID ]] && kill -0 "$(head -1 "$JOBPID")" 2>/dev/null && running_job=yes
    json "${body%\}},\"job\":\"$running_job\",\"jobexit\":\"$([[ -r $JOBEXIT ]] && head -1 "$JOBEXIT" || echo -)\",\"version\":\"$(jesc "${MABI_VERSION:-development}")\",\"gamedir\":\"$(jesc "$GAMEDIR")\"}"
    ;;

  check)
    out=$("$INSTALL_SH" --check --dir "$GAMEDIR" 2>&1 | sed -e 's/\x1b\[[0-9;]*m//g'); rc=${PIPESTATUS[0]}
    json "{\"ok\":true,\"rc\":$rc,$(check_json <<<"$out"),\"out\":\"$(jesc "$out")\"}"
    ;;

  run)  need_token_or || exit 0; run_core "$START_SH" play ;;
  stop) need_token_or || exit 0; run_core "$START_SH" stop ;;

  cap)
    need_token_or || exit 0
    n=${QUERY_STRING#n=}
    [[ $n =~ ^[0-9]+$ ]] || { json '{"ok":false,"out":"frame cap must be a number"}'; exit 0; }
    run_core "$START_SH" cap "$n"
    ;;

  hud)
    need_token_or || exit 0
    v=${QUERY_STRING#v=}
    case $v in on|graph|full|off) run_core "$START_SH" hud "$v" ;; *) json '{"ok":false,"out":"hud takes on|graph|full|off"}' ;; esac
    ;;

  gpu)
    need_token_or || exit 0
    v=${QUERY_STRING#v=}
    case $v in show|hide|default) run_core "$START_SH" gpu "$v" ;; *) json '{"ok":false,"out":"gpu takes show|hide|default"}' ;; esac
    ;;
  dir)
    free=$(df -Pk "$GAMEDIR" 2>/dev/null | awk 'NR==2{printf "%.1f GiB", $4/1048576}')
    json "{\"ok\":true,\"gamedir\":\"$(jesc "$GAMEDIR")\",\"free\":\"${free:-unknown}\",\"cfg\":\"$(jesc "$CFGF")\",\"saved\":\"$([ -r "$CFGF" ] && grep -q '^GAMEDIR=' "$CFGF" && echo yes || echo no)\"}"
    ;;

  setdir)
    need_token_or || exit 0
    d=$(urldec "${QUERY_STRING#dir=}")
    d=${d/#\~/"$HOME"}
    d=${d%/}
    if [[ $d != /* || -z $d || $d == / ]]; then
      json '{"ok":false,"out":"give an absolute path, or one starting with ~/. A new folder is a new install, not a move."}'; exit 0
    fi
    mkdir -p "$d" 2>/dev/null || { json "{\"ok\":false,\"out\":\"cannot create $(jesc "$d")\"}"; exit 0; }
    mkdir -p "$CFGDIR" 2>/dev/null || { json '{"ok":false,"out":"cannot write the settings folder"}'; exit 0; }
    cfg_set GAMEDIR "$d" || { json '{"ok":false,"out":"cannot write the settings file"}'; exit 0; }
    GAMEDIR=$d; export MABI_GAMEDIR
    free=$(df -Pk "$d" 2>/dev/null | awk 'NR==2{printf "%.1f GiB", $4/1048576}')
    json "{\"ok\":true,\"gamedir\":\"$(jesc "$d")\",\"free\":\"${free:-unknown}\",\"out\":\"saved in $(jesc "$CFGF"). Install / repair and Run now act on it; nothing was moved, so an empty folder is installed from nothing.\"}"
    ;;

  runners)
    # The list is core/start_mabi.sh's own answer, so the page can never offer a build the terminal does
    # not see. Fields: name, wine version, DXVK, vkd3d-proton, in-use, built-this-prefix.
    tsv=$("$START_SH" runner --list 2>&1)
    rows=$(awk -F'\t' '{for (i=1; i<=6; i++) { gsub(/\\/,"\\\\\\\\",$i); gsub(/"/,"\\\"",$i) }
            printf "%s{\"name\":\"%s\",\"wine\":\"%s\",\"dxvk\":\"%s\",\"vkd3d\":\"%s\",\"inuse\":\"%s\",\"built\":\"%s\"}",
                   (NR>1 ? "," : ""), $1, $2, $3, $4, $5, $6 }' <<<"$tsv")
    json "{\"ok\":true,\"runners\":[${rows}],\"saved\":\"$(jesc "$(cfg_get RUNNER)")\",\"built_by\":\"$(jesc "$(cat "$GAMEDIR/pfx/.mabi-runner" 2>/dev/null)")\",\"wine\":\"$(jesc "${RUNNER##*/}")\",\"gpu\":\"$(jesc "${GPU##*/}")\",\"gpu_saved\":\"$(jesc "$(cfg_get GPUBUILD)")\"}"
    ;;

  runner)
    json "{\"ok\":true,\"runner\":\"$(jesc "$RUNNER")\",\"built_by\":\"$(jesc "$(cat "$GAMEDIR/pfx/.mabi-runner" 2>/dev/null)")\",\"saved\":\"$(jesc "$(cfg_get RUNNER)")\"}"
    ;;

  setrunner)
    need_token_or || exit 0
    r=$(urldec "${QUERY_STRING#runner=}")
    r=${r/#\~/"$HOME"}
    [[ $r == /* ]] || r="$HOME/Games/runners/$r"
    if [[ ! -x $r/files/bin/wine ]]; then
      json "{\"ok\":false,\"out\":\"no wine build at $(jesc "$r") -- install it first (core/install_mabi_debian.sh --runner $(jesc "${r##*/}"))\"}"; exit 0
    fi
    # the core script does the saving and the re-pin, so the window cannot half-apply a switch
    run_core "$START_SH" runner "$r"
    ;;

  setgpupin)
    need_token_or || exit 0
    g=$(urldec "${QUERY_STRING#gpu=}")
    g=${g/#\~/"$HOME"}
    # `default` = this release's pairing, `follow` = the wine build's own DXVK, anything else a build name
    # under ~/Games/runners or a path. core/start_mabi.sh does the saving and the re-pin of both arch
    # trees, and refuses while a session is up, so the page cannot half-apply a switch.
    case $g in
      default|follow) run_core "$START_SH" gpupin "$g" ;;
      *)
        [[ $g == /* ]] || g="$HOME/Games/runners/$g"
        [[ -d $g/files/lib/wine/dxvk ]] ||
          { json "{\"ok\":false,\"out\":\"no DXVK under $(jesc "$g")/files/lib/wine/dxvk -- pick a build that ships one\"}"; exit 0; }
        run_core "$START_SH" gpupin "$g"
        ;;
    esac
    ;;

  log)
    if [[ -r $SESSION_LOG ]]; then
      json "{\"ok\":true,\"path\":\"$(jesc "$SESSION_LOG")\",\"out\":\"$(jesc "$(tail -n 200 "$SESSION_LOG")")\"}"
    else
      json "{\"ok\":true,\"path\":\"$(jesc "$SESSION_LOG")\",\"out\":\"\"}"
    fi
    ;;

  report)
    out=$("$START_SH" status 2>&1)
    json "{\"ok\":true,\"out\":\"$(jesc "$out")\"}"
    ;;

  install)
    need_token_or || exit 0
    if [[ -r $JOBPID ]] && kill -0 "$(head -1 "$JOBPID")" 2>/dev/null; then
      json '{"ok":false,"error":"an install is already running","job":"yes"}'; exit 0
    fi
    mkdir -p "$WEB" && rm -f "$JOBEXIT" && : >"$JOBLOG"
    setsid env MABI_CORE="$CORE" MABI_GAMEDIR="$GAMEDIR" MABI_RUNNER="$RUNNER" MABI_GPU="$GPU" \
      bash -c '"$0" --dir "$1" --no-run >"$2" 2>&1; printf "%s\n" "$?" >"$3"' \
      "$INSTALL_SH" "$GAMEDIR" "$JOBLOG" "$JOBEXIT" </dev/null >/dev/null 2>&1 &
    printf '%s\n' $! >"$JOBPID"
    json '{"ok":true,"out":"install started"}'
    ;;

  job)
    running=no
    [[ -r $JOBPID ]] && kill -0 "$(head -1 "$JOBPID")" 2>/dev/null && running=yes
    jl=$(sed -e 's/\x1b\[[0-9;]*m//g' "$JOBLOG" 2>/dev/null)
    stages=$(awk '/^== [0-9]+\/[0-9]+/ { stage=substr($0,4); gsub(/^ +| +$/,"",stage);
              printf "%s\"%s\"", (c++ ? "," : ""), stage }' <<<"$jl")
    fixes=$(awk '/^  fix   / { s=substr($0,9); gsub(/\\/,"\\\\\\\\",s); gsub(/"/,"\\\"",s);
              printf "%s%s", (c++ ? "\\n" : ""), s }' <<<"$jl")
    fails=$(grep -c '^  FAIL' <<<"$jl")
    perm=no
    grep -q 'administrator password\|no password given\|no terminal, no passwordless sudo' <<<"$jl" && perm=yes
    json "{\"running\":\"$running\",\"exit\":\"$([[ -r $JOBEXIT ]] && head -1 "$JOBEXIT" || echo -)\",\"stages\":[${stages}],\"fails\":${fails:-0},\"perm\":\"$perm\",\"fixes\":\"${fixes}\",\"out\":\"$(jesc "$(tail -n 200 "$JOBLOG" 2>/dev/null)")\"}"
    ;;

  shutdown)
    p=$(cat "$WEB/httpd.pid" 2>/dev/null)
    [[ -n $p ]] && kill -TERM "$p" 2>/dev/null
    json '{"ok":true,"out":"launcher closed"}'
    ;;

  *)
    printf 'Status: 404 Not Found\r\n'; json '{"ok":false,"error":"no such action"}'
    ;;
esac
