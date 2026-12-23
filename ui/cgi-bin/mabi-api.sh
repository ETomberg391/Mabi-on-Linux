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
# A wine build is core's to resolve. The page passes on only a choice someone actually made -- an
# environment one-off (a terminal A/B), the saved `runner NAME` (this page's picker, `mabi-launcher.sh cli
# runner`), or the marker the installer left in $pfx/.mabi-runner -- and never picks a default of its own.
# Re-implementing core's precedence here is what let the two disagree: this file fell back to
# GE-Proton11-16-x86_64 for *any* unresolvable choice, while core keeps a chosen-but-uninstalled build an
# error and falls back only for its own built-in default. So MABI_RUNNER is exported only where a choice
# exists, and which build is actually driving the prefix comes back from core -- probe's winebuild= line
# and `runner --list`'s in-use column -- instead of being re-derived on this side of the boundary.
RUNNERS=${MABI_RUNNERS:-$HOME/Games/runners}
RUNNER=${MABI_RUNNER:-$(cat "$GAMEDIR/pfx/.mabi-runner" 2>/dev/null)}
RUNNER=${RUNNER:-$(cfg_get RUNNER)}
# A bare build name resolves under the runners folder; a path is taken as given (same as setrunner). The
# prefix's record comes first, as in core: the record names the build this prefix was laid down with, while
# the saved line is one value for the whole box and a second installation overwrites it.
[[ -z $RUNNER || $RUNNER == /* ]] || RUNNER="$RUNNERS/$RUNNER"
# The GPU side (the DXVK / vkd3d-proton / nvapi / ICU copies the prefix holds) is a separate build, so the
# page can change wine without moving DXVK underneath it. Same rule: pass on the saved GPUBUILD and leave
# core's own default -- and its "this build ships no DXVK, so follow the wine build" fallback -- to core,
# which reports the result as probe's gpupin= line. core/start_mabi.sh gpupin writes both the setting and
# the prefix's .mabi-gpu record; the record wins here for the same reason as .mabi-runner above.
GPU=${MABI_GPU:-$(cat "$GAMEDIR/pfx/.mabi-gpu" 2>/dev/null)}
[[ -n $GPU ]] || GPU=$(cfg_get GPUBUILD)
[[ -z $GPU || $GPU == /* ]] || GPU="$RUNNERS/$GPU"
START_SH="$CORE/start_mabi.sh"
INSTALL_SH="$CORE/install_mabi_debian.sh"

WEB=$CFGDIR/web                    # token, httpd log, install job log/pid: the interface's own state
SESSION_LOG="$GAMEDIR/logs/session.log"
TOKF=$WEB/token
ENVF=$WEB/env
JOBPID=$WEB/jobpid
JOBEXIT=$WEB/jobexit
JOBLOG=$WEB/install.log
PROBE_CACHE=$WEB/probe-cache   # the last complete `probe` output, replayed while core is still reading
# The census a page started for *this* prefix: a pidfile and the log of what the loop printed (it names its
# own CSV, its snapshots and why it ended). Both sit beside the CSVs the census writes, the way session.log
# does, because two prefixes on one box each get their own census -- one shared pidfile here would make the
# second folder report the first one's sampler as its own.
WATCHPID=$GAMEDIR/logs/watch.pid        # the census started from this page for this prefix
WATCHPGID=$GAMEDIR/logs/watch.pgid      # its process group: what Stop kills, what liveness is asked of
WATCHLOG=$GAMEDIR/logs/watch.log        # what the census loop printed (it names its own CSV and snapshots)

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
qparam() { # qparam KEY -> that value from busybox's QUERY_STRING, url-decoded; empty when absent
    local k v out=''
    while IFS='=' read -r k v; do [[ $k == "$1" ]] && out=$v; done < <(tr '&' '\n' <<<"${QUERY_STRING-}")
    urldec "$out"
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
          MABI_CORE|MABI_VERSION) export "$k=$v" ;;
        esac
    done <"$ENVF"
}

# The anti-cheat census (`core/start_mabi.sh watch [EVERY [UNTIL]]`) is a long-running loop, so it is
# tracked the way the install job is: pid/group files in the game folder for the census this page started,
# plus a search for one the terminal started. Both have to be known, or the page reports a census stopped
# while `status` keeps sampling into another CSV. The loop and the 2-second socket recorder it forks share
# one command line, so the loop is the match whose parent is not another match.
# A census belongs to the game folder whose logs it writes into: core does `cd "$GAMEDIR/logs"` before it
# starts sampling, so /proc/PID/cwd says which prefix each match is watching. Without that, a census run
# against another folder would be reported -- and obeyed -- as this prefix's.
watch_pids() {
    local p cwd
    for p in $(pgrep -f 'start_mabi\.sh watch' 2>/dev/null); do
        cwd=$(readlink -f "/proc/$p/cwd" 2>/dev/null)
        [[ $cwd == "$GAMEDIR/logs" ]] && printf '%s\n' "$p"
    done
}
watch_main_pid() { # watch_main_pid -> the census loop; nothing when no census runs
    local pids='' p pp
    for p in $(watch_pids); do pids+="$p "; done
    for p in $pids; do
        pp=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d '[:space:]')
        [[ " $pids " == *" $pp "* ]] || { printf '%s' "$p"; return 0; }
    done
    return 1
}
watch_info() { # watch_info -> "page PID" or "terminal PID"; nothing when nothing is sampling
    local pg p
    # setsid gives the page's census a session of its own, and the word that survives is the group: the
    # pid recorded at start can belong to the wrapper that execs into the script, so liveness is asked of
    # every process still holding that group.
    if [[ -r $WATCHPGID ]] && pg=$(head -1 "$WATCHPGID") && [[ -n $pg ]] && pgrep -g "$pg" >/dev/null 2>&1; then
        p=$(watch_main_pid); printf 'page %s' "${p:-$pg}"; return 0
    fi
    p=$(watch_main_pid) || return 1
    printf 'terminal %s' "$p"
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
# Pass the folder through, and a wine/GPU build only where someone actually chose one: core resolves
# everything else, so play/stop/probe all act on the folder the page is showing without a second copy of
# the build rules living here. `envpins` is the same set the detached jobs get.
envpins=(MABI_CORE="$CORE" MABI_GAMEDIR="$GAMEDIR")
[[ -n $RUNNER ]] && envpins+=(MABI_RUNNER="$RUNNER")
[[ -n $GPU ]] && envpins+=(MABI_GPU="$GPU")
export "${envpins[@]}"
init_token || exit 0

case $action in
  ''|hello)
    json "{\"version\":\"$(jesc "${MABI_VERSION:-dev}")\",\"gamedir\":\"$(jesc "$GAMEDIR")\",\"choice\":\"$(jesc "${RUNNER##*/}")\",\"core\":\"$(jesc "$CORE")\"}"
    ;;

  state)
    # `probe` reads the prefix through Wine, so this call is time-bounded and served one at a time. Measured
    # 2026-12-12 on a prefix that recorded the old h3 build: one registry read burned 12 s of CPU and died in
    # a stack overflow, each 5 s poll added another probe process, the httpd children queued behind them, and
    # the page's "Checking this machine" dialog spun forever. A probe that is already running (core answers
    # `probe=busy`) or one cut short by the timeout is served from the last complete output, so the panel
    # keeps the numbers it has; only a refusal core actually produced (a build that is no longer installed)
    # reaches the page as an error.
    # When this reading was taken, in ms. The page discards any state reply stamped before a change it just sent:
    # the 5 s poll already in flight when a control is moved answers with the pre-change numbers, and that reply -
    # not the cache - is what put the FPS overlay back on "graph" a second after "on" was chosen (measured 1.0.22).
    pat=$(( $(date +%s%N) / 1000000 ))
    probe=$(timeout -k 5 45 "$START_SH" probe 2>&1); rc=$?
    if [ $rc -eq 124 ] || [ "$probe" = probe=busy ]; then
      # Nothing was read this tick: core's one-at-a-time guard answered `probe=busy`, or the timeout cut a
      # wedged read. Replay the last complete reading. A busy answer never goes into the cache, and one found
      # there is ignored - the first version of this block cached it, which is how a tick could paint dashes.
      cached=$(cat "$PROBE_CACHE" 2>/dev/null || true)
      if [ -n "$cached" ] && [ "$cached" != probe=busy ]; then
        # A replayed reading carries its own stamp, so a cached reply is judged by when it was read, not by when it
        # was served. A cache written by v1.0.20/21 has no stamp line: fall back to this tick's.
        stamp=$(sed -n '1s/^probeAt=\([0-9]*\)$/\1/p' <<<"$cached")
        probe=$(sed '1{/^probeAt=/d}' <<<"$cached")
        [ -n "$stamp" ] && pat=$stamp
        rc=0
      fi
    elif [ $rc -eq 0 ] && [ -n "$probe" ]; then
      printf 'probeAt=%s\n%s\n' "$pat" "$probe" >"$PROBE_CACHE.tmp" 2>/dev/null && mv "$PROBE_CACHE.tmp" "$PROBE_CACHE"
    fi
    if [ "$probe" = probe=busy ]; then
      # Nothing to replay either. Say so plainly: the page keeps the numbers it already shows instead of
      # rendering an object with one key, which looks like a prefix whose sizes all went missing.
      json "{\"busy\":true,\"gamedir\":\"$(jesc "$GAMEDIR")\"}"; exit 0
    fi
    if [ $rc -ne 0 ] || [ -z "$probe" ]; then
      # Every number the page paints comes out of `probe`, so when core refuses to answer -- a saved
      # build that is no longer installed, for example -- that refusal *is* the state. Saying so beats a
      # grid of dashes that looks like a quiet, healthy prefix, and it is the same sentence a terminal
      # prints, which is the whole point of reading the state from core.
      json "{\"ok\":false,\"rc\":$rc,\"out\":\"$(jesc "$probe")\",\"gamedir\":\"$(jesc "$GAMEDIR")\"}"
      exit 0
    fi
    body=$(kv_json <<<"$probe")
    running_job=no
    [[ -r $JOBPID ]] && kill -0 "$(head -1 "$JOBPID")" 2>/dev/null && running_job=yes
    json "${body%\}},\"job\":\"$running_job\",\"jobexit\":\"$([[ -r $JOBEXIT ]] && head -1 "$JOBEXIT" || echo -)\",\"probeAt\":$pat,\"version\":\"$(jesc "${MABI_VERSION:-development}")\",\"gamedir\":\"$(jesc "$GAMEDIR")\"}"
    ;;

  check)
    out=$("$INSTALL_SH" --check --dir "$GAMEDIR" 2>&1 | sed -e 's/\x1b\[[0-9;]*m//g'); rc=${PIPESTATUS[0]}
    json "{\"ok\":true,\"rc\":$rc,$(check_json <<<"$out"),\"out\":\"$(jesc "$out")\"}"
    ;;

  harden)
    # core's own compliance report, verbatim: patch level read out of the runner's binaries, what this prefix
    # answers for the machine, and a fix line per open item. No re-deriving any of it on this side.
    run_core "$START_SH" hardening ;;

  run)  need_token_or || exit 0
        # core checks the environment before it launches and refuses when the prefix answers partly as the host
        # underneath it. The page shows that answer and only comes back here with force=1 after a click on
        # "Play anyway"; core writes the verdict into logs/hardening.log whether or not that click happens.
        [[ $(qparam force) = 1 ]] && export MABI_PLAY_ANYWAY=1
        run_core "$START_SH" play ;;
  stop) need_token_or || exit 0; run_core "$START_SH" stop ;;

  # The three read-the-logs verbs (core/start_mabi.sh diagnose|kick|bundle). Nothing here interprets their
  # output: the page shows core's lines, `ok`/`fix`/`note` and the verdict verbatim. `bundle` writes a file
  # inside the game folder, so it asks for the token like anything else that changes state.
  diagnose) run_core "$START_SH" diagnose ;;
  kick)     run_core "$START_SH" kick ;;
  bundle)   need_token_or || exit 0; run_core "$START_SH" bundle ;;
  update)
    # "Am I on the current build?" -- core caches the answer a day, so the button costs one GitHub request per
    # day per box no matter how often the page is opened.
    need_token_or || exit 0; run_core "$START_SH" update ;;

  cap)
    need_token_or || exit 0
    n=${QUERY_STRING#n=}
    [[ $n =~ ^([0-9]+|auto)$ ]] || { json '{"ok":false,"out":"frame cap takes a number, 0 for uncapped, or auto"}'; exit 0; }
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
  identity)
    # The machine this prefix answers as. The bare form reads it; ?v=NAME applies one of core's profiles;
    # ?new=NAME keeps what this prefix answers with as an editable profile of the user's own. The name is
    # checked here as well as in core because it goes onto a command line.
    q=$(qparam new)
    if [[ -n $q ]]; then
      need_token_or || exit 0
      [[ $q =~ ^[A-Za-z0-9._-]{1,48}$ ]] ||
        { json '{"ok":false,"out":"a name takes letters, digits, dot, dash or underscore"}'; exit 0; }
      run_core "$START_SH" identity new "$q"; exit 0
    fi
    v=$(qparam v)
    [[ -n $v ]] || { run_core "$START_SH" identity show; exit 0; }
    need_token_or || exit 0
    [[ $v =~ ^[A-Za-z0-9._-]{1,48}$ ]] || { json '{"ok":false,"out":"no such machine"}'; exit 0; }
    run_core "$START_SH" identity use "$v"
    ;;

  options)
    # The game's own graphics options: the 11 values Client.exe keeps in its registry key. The bare form is
    # a read, so it needs no token; anything that writes does. `cheap` puts them all at their cheapest and
    # prints the command that puts them back. core refuses while client.exe is up, because Client.exe
    # writes every option back when it exits -- that refusal is the real answer to the click, so it goes
    # back as the CLI wrote it instead of being hidden behind a button that looked like it worked.
    q=$(qparam apply)
    if [[ -z $q ]]; then run_core "$START_SH" options show; exit 0; fi
    need_token_or || exit 0
    read -ra oargv <<<"$q"
    run_core "$START_SH" options ${oargv[@]+"${oargv[@]}"}
    ;;

  load)
    # One sample of the client's one logic thread: percent of a core, the share of sampling windows it
    # filled completely, and ms of logic work per frame when the on-screen HUD fps is given. It reads
    # /proc only, but it runs for SECONDS and it refuses when no client is up -- both answers are core's.
    # The two arguments are checked as numbers first because core puts them straight into arithmetic.
    s=$(qparam s); f=$(qparam f)
    [[ -z $s ]] && s=30
    [[ $s =~ ^[0-9]+$ ]] ||
      { json "{\"ok\":false,\"out\":\"load SECONDS takes a number of seconds, not $(jesc "$s")\"}"; exit 0; }
    [[ -z $f || $f =~ ^[0-9]+([.][0-9]+)?$ ]] ||
      { json "{\"ok\":false,\"out\":\"load FPS takes the on-screen HUD fps, not $(jesc "$f")\"}"; exit 0; }
    if [[ -z $f ]]; then run_core "$START_SH" load "$s"; else run_core "$START_SH" load "$s" "$f"; fi
    ;;

  watch)
    # The long-running anti-cheat census: one CSV row per interval in logs/ngs-watch-*.csv plus a 2-second
    # record of every socket the client holds. Started detached with a pidfile, exactly like the install
    # job, so the page can report and stop it long after the request that started it is gone. EVERY and
    # UNTIL reach core exactly as typed: core parses 900 / 15m / 2h and refuses anything else, because a
    # limit bash cannot do arithmetic with leaves a census that wrote a header line and nothing else -- a
    # second format rule here could only contradict core's own message.
    need_token_or || exit 0
    read -r wsrc wpid < <(watch_info)
    if [[ -n ${wpid:-} ]]; then
      json "{\"ok\":false,\"out\":\"a census is already running (pid $wpid, started by ${wsrc}) -- stop it first, or the CSVs interleave\"}"; exit 0
    fi
    e=$(qparam every); u=$(qparam until)
    mkdir -p "${WATCHLOG%/*}" || { json '{"ok":false,"out":"no '"$(jesc "${WATCHLOG%/*}")"' to write into"}'; exit 0; }
    : >"$WATCHLOG"
    # $0-$3 are the script, EVERY, UNTIL and the log: a fourth "$4" would expand to nothing inside `bash -c`
    # (only four words follow it), and the census would die on the empty redirect before it wrote a line.
    setsid env "${envpins[@]}" bash -c '"$0" watch "$1" "$2" >"$3" 2>&1' \
      "$START_SH" "$e" "$u" "$WATCHLOG" </dev/null >/dev/null 2>&1 &
    wpid=$!
    printf '%s\n' "$wpid" >"$WATCHPID"
    ps -o pgid= -p "$wpid" 2>/dev/null | tr -d '[:space:]' >"$WATCHPGID"
    json "{\"ok\":true,\"out\":\"census started (pid $wpid, group $(head -1 "$WATCHPGID" 2>/dev/null)), sampling every ${e:-10} until ${u:-21600} exactly as typed -- core reads them: $(jesc "$GAMEDIR")/logs/ngs-watch-*.csv\"}"
    ;;

  watchstop)
    # Ctrl-C, but only for a census this page started. The census is the sampling loop *plus* the socket
    # recorder it forks, and that recorder loops forever, so the whole group goes -- exactly what Ctrl-C
    # does in the terminal that started one. A census started in a terminal stays that terminal's to stop:
    # reaching across and cutting a 2-hour run someone is watching is not this page's call to make, so it
    # says where the census came from instead.
    need_token_or || exit 0
    pg=$(head -1 "$WATCHPGID" 2>/dev/null)
    if [[ -z $pg ]] || ! pgrep -g "$pg" >/dev/null 2>&1; then
      if tpid=$(watch_main_pid); then
        json "{\"ok\":false,\"out\":\"the census sampling this prefix was started in a terminal (pid $tpid) -- stop it there with Ctrl-C\"}"
      else
        json '{"ok":false,"out":"no census is running"}'
      fi
      exit 0
    fi
    cpid=$(watch_main_pid); [[ -n $cpid ]] || cpid=$pg
    kill -TERM -- "-$pg" 2>/dev/null
    rm -f "$WATCHPID" "$WATCHPGID"
    json "{\"ok\":true,\"out\":\"stopped the census (pid $cpid, group $pg): the sampling loop and its socket recorder\"}"
    ;;

  watchjob)
    # What the census is doing now: whether one runs, who started it, the newest CSV and how many rows it
    # holds, and the tail of what the loop printed -- it names its own CSV, the snapshots it took and why
    # it ended. The page polls this while the Diagnostics tab is open.
    read -r wsrc wpid < <(watch_info)
    [[ -n ${wpid:-} ]] || { wsrc=none; wpid=''; }
    csv=$(ls -t "$GAMEDIR"/logs/ngs-watch-*.csv 2>/dev/null | head -1)
    rows=0; [[ -n ${csv:-} && -r $csv ]] && rows=$(( $(wc -l <"$csv") - 1 ))
    json "{\"ok\":true,\"running\":\"$([[ $wsrc == none ]] && echo no || echo yes)\",\"src\":\"$wsrc\",\"pid\":\"$wpid\",\"csv\":\"$(jesc "${csv:-}")\",\"rows\":$rows,\"out\":\"$(jesc "$(tail -n 40 "$WATCHLOG" 2>/dev/null)")\"}"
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
    # not see. Fields: name, wine version, DXVK, vkd3d-proton, in-use, built-this-prefix. `default` is
    # core's published default runner; the page offers it as a download-on-Use row when not installed.
    # stderr carries the one-time "relinked N builtin dlls" notices after a build switch; those lines are
    # not rows and used to become bogus dropdown entries when 2>&1 was folded into the table.
    tsv=$("$START_SH" runner --list 2>/dev/null)
    rows=$(awk -F'\t' 'NF==6 {for (i=1; i<=6; i++) { gsub(/\\/,"\\\\\\\\",$i); gsub(/"/,"\\\"",$i) }
            printf "%s{\"name\":\"%s\",\"wine\":\"%s\",\"dxvk\":\"%s\",\"vkd3d\":\"%s\",\"inuse\":\"%s\",\"built\":\"%s\"}",
                   (n++ ? "," : ""), $1, $2, $3, $4, $5, $6 }' <<<"$tsv")
    def=$("$START_SH" runner --default 2>/dev/null | head -1)
    json "{\"ok\":true,\"runners\":[${rows}],\"default\":\"$(jesc "$def")\",\"saved\":\"$(jesc "$(cfg_get RUNNER)")\",\"choice\":\"$(jesc "${RUNNER##*/}")\",\"gpu_saved\":\"$(jesc "$(cfg_get GPUBUILD)")\",\"gpu_choice\":\"$(jesc "${GPU##*/}")\"}"
    ;;

  runner)
    json "{\"ok\":true,\"choice\":\"$(jesc "${RUNNER##*/}")\",\"gpu_choice\":\"$(jesc "${GPU##*/}")\",\"saved\":\"$(jesc "$(cfg_get RUNNER)")\",\"gpu_saved\":\"$(jesc "$(cfg_get GPUBUILD)")\"}"
    ;;

  setrunner)
    need_token_or || exit 0
    r=$(urldec "${QUERY_STRING#runner=}")
    r=${r/#\~/"$HOME"}
    [[ $r == /* ]] || r="$RUNNERS/$r"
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
        [[ $g == /* ]] || g="$RUNNERS/$g"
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
    setsid env "${envpins[@]}" \
      bash -c '"$0" --dir "$1" --no-run >"$2" 2>&1; printf "%s\n" "$?" >"$3"' \
      "$INSTALL_SH" "$GAMEDIR" "$JOBLOG" "$JOBEXIT" </dev/null >/dev/null 2>&1 &
    printf '%s\n' $! >"$JOBPID"
    json '{"ok":true,"out":"install started"}'
    ;;

  installrunner)
    need_token_or || exit 0
    name=$(urldec "${QUERY_STRING#runner=}")
    [[ $name =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] ||
      { json '{"ok":false,"error":"invalid wine build name"}'; exit 0; }
    if [[ -r $JOBPID ]] && kill -0 "$(head -1 "$JOBPID")" 2>/dev/null; then
      json '{"ok":false,"error":"an install is already running","job":"yes"}'; exit 0
    fi
    mkdir -p "$WEB" && rm -f "$JOBEXIT" && : >"$JOBLOG"
    # envpins carries the current runner/GPU, which would outrank the fresh --runner/--gpu-build
    # arguments inside the installer; keep the prefix/core pins and drop those two.
    envargs=()
    for e in "${envpins[@]}"; do
      case $e in MABI_RUNNER=*|MABI_GPU=*) ;; *) envargs+=("$e") ;; esac
    done
    # envpins was exported above, and env inherits the parent environment even when a variable is
    # omitted from its arguments; unset both here or the inherited h4 pins outrank --runner h5 and
    # the job silently repairs h4 (the r3 "h5 installed" report with an h4 log).
    unset MABI_RUNNER MABI_GPU
    setsid env "${envargs[@]}" \
      bash -c '"$0" --dir "$1" --runner "$4" --gpu-build "$4" --no-run >"$2" 2>&1; printf "%s\n" "$?" >"$3"' \
      "$INSTALL_SH" "$GAMEDIR" "$JOBLOG" "$JOBEXIT" "$name" </dev/null >/dev/null 2>&1 &
    printf '%s\n' $! >"$JOBPID"
    json "{\"ok\":true,\"out\":\"runner install started\",\"runner\":\"$(jesc "$name")\"}"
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
# Any action that can change what `probe` answers drops the replay cache, so a control the user just moved is
# never repainted from a reading taken before the change. Measured 2026-12-12: Save wrote `dxvk.hud = fps`, the
# state() its handler calls right away found the page's own poll already in flight, and the cached pre-change
# reading put the dropdown back on "graph" - which reads as "the settings do not stick".
case $action in ''|hello|state|check|runners|log|report|job|watchjob|dir) ;; *) rm -f "$PROBE_CACHE" ;; esac
