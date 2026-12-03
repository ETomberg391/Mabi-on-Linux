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
GAMEDIR=${MABI_GAMEDIR:-"$HOME/Games/mabinogi"}
RUNNER=${MABI_RUNNER:-"$HOME/Games/runners/dwproton-11.0-17-x86_64"}
START_SH="$CORE/start_mabi.sh"
INSTALL_SH="$CORE/install_mabi_debian.sh"

WEB="$GAMEDIR/logs/web"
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
          MABI_CORE|MABI_GAMEDIR|MABI_RUNNER|MABI_VERSION) export "$k=$v" ;;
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
    setsid env MABI_CORE="$CORE" MABI_GAMEDIR="$GAMEDIR" MABI_RUNNER="$RUNNER" \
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
