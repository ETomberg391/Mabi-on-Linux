#!/usr/bin/env bash
# paint_bisect.sh -- one suspect per run, measured by pixels instead of by eye.
#
#   tools/paint_bisect.sh <arm-name> [prep-command] [base-folder]
#
# Each arm: clone the base game folder (default the known-good ~/Games/mabi-c2) with reflinks, run
# the optional prep command with $D pointed at the clone, launch the launcher, wait, capture the
# launcher window, and print paint_check's verdict. Passing a broken folder as the base turns the
# search around: swap the good side's pieces in until it paints.
# Clones keep Nexon's per-machine lock and the profile's singleton locks from leaking between arms,
# which is what made the earlier in-place A/Bs unreadable.
#
# Reference: painted 83089 B / >1 % bright in the form band; blank 22032-43664 B / ~0.1 %.
set -uo pipefail
GROOT=$HOME/Games
SRC=${3:-$GROOT/mabi-c2}
CORE=$GROOT/mabinogi/core
export DISPLAY=${DISPLAY:-:1} XAUTHORITY=${XAUTHORITY:-$HOME/.Xauthority}
arm=${1:?arm name}; prep=${2:-}
D=$GROOT/bisect-$arm
[[ -d $D ]] && { MABI_GAMEDIR=$D $CORE/start_mabi.sh stop >/dev/null 2>&1; rm -rf "$D"; }
cp -a --reflink=auto "$SRC" "$D" || { echo "clone failed"; exit 1; }
if [[ -n $prep ]]; then D=$D bash -c "$prep"; fi
MABI_GAMEDIR=$D $CORE/start_mabi.sh stop >/dev/null 2>&1
MABI_GAMEDIR=$D $CORE/start_mabi.sh play >/dev/null 2>&1
for t in 20 40 60 90; do
    sleep 20
    W=$(xwininfo -root -tree 2>/dev/null | grep -i 'Nexon Global Launcher' | head -1 | sed -n 's/^ *\(0x[0-9a-f]*\).*/\1/p')
    [[ -n $W ]] && import -window "$W" "/tmp/bisect-$arm-$t.png" 2>/dev/null
done
printf 'arm %-22s ' "$arm"
$GROOT/mabinogi/tools/paint_check.py /tmp/bisect-$arm-*.png 2>/dev/null | sed 's/^.*png  //' | tail -1
MABI_GAMEDIR=$D $CORE/start_mabi.sh stop >/dev/null 2>&1
