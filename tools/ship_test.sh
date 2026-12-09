#!/usr/bin/env bash
# ship_test.sh -- does a first-time install, using only published assets, paint the login page?
#
#   tools/ship_test.sh [runner-name]        default wine-12.0rc1-h3
#
# Nothing here touches the working prefixes: the runner goes into a separate runners folder
# ($HOME/Games/ship-runners, via MABI_RUNNERS, which both core scripts honour) and the install
# into $HOME/Games/mabi-ship. --no-skeleton is deliberate: the skeleton in dist/ holds Nexon's
# payload and our session cookies and must never be published, so a real user's install has to
# work without it. The verdict is pixels (tools/paint_check.py), not eyes.
set -uo pipefail
REPO=$HOME/Games/mabinogi
RUNNER_NAME=${1:-wine-12.0rc1-h3}
RR=$HOME/Games/ship-runners
GD=$HOME/Games/mabi-ship
export DISPLAY=${DISPLAY:-:1} XAUTHORITY=${XAUTHORITY:-$HOME/.Xauthority}

MABI_GAMEDIR=$GD "$REPO/core/start_mabi.sh" stop >/dev/null 2>&1
rm -rf "$RR" "$GD"
echo "== 1/4  install with published assets only (runner $RUNNER_NAME, no skeleton)"
MABI_RUNNERS=$RR MABI_GAMEDIR=$GD "$REPO/core/install_mabi_debian.sh" \
    --dir "$GD" --runner "$RUNNER_NAME" --no-skeleton --no-run
rc=$?
[[ $rc -ne 0 ]] && { echo "install failed (rc $rc)"; exit $rc; }

echo "== 2/4  what landed on disk"
printf '  runner      : %s\n' "$(ls -d "$RR"/* 2>/dev/null | tr '\n' ' ')"
printf '  wine        : %s\n' "$("$RR/$RUNNER_NAME/files/bin/wine" --version 2>&1 | head -1)"
printf '  hardening   : ntdll strings %s\n' "$(strings -a "$RR/$RUNNER_NAME/files/lib/wine/x86_64-unix/ntdll.so" 2>/dev/null | grep -cE 'smbios_data|smbios_keyW|FIRMWARE_TABLE')"
printf '  prefix links: system32 %s syswow64 %s (symlinks)\n' \
    "$(find "$GD/pfx/drive_c/windows/system32" -maxdepth 1 -type l 2>/dev/null | wc -l)" \
    "$(find "$GD/pfx/drive_c/windows/syswow64" -maxdepth 1 -type l 2>/dev/null | wc -l)"
printf '  marker      : %s\n' "$(cat "$GD/pfx/.mabi-runner" 2>/dev/null || echo none)"
printf '  nexon bytes : %s files under Program Files (x86)/Nexon\n' \
    "$(find "$GD/pfx/drive_c/Program Files (x86)/Nexon" -type f 2>/dev/null | wc -l)"

echo "== 3/4  launch and measure"
MABI_RUNNERS=$RR MABI_GAMEDIR=$GD "$REPO/core/start_mabi.sh" play >/dev/null 2>&1
for t in 20 40 60 90; do
    sleep 20
    W=$(xwininfo -root -tree 2>/dev/null | grep -i 'Nexon Global Launcher' | head -1 |
        sed -n 's/^ *\(0x[0-9a-f]*\).*/\1/p')
    [[ -n $W ]] && import -window "$W" "/tmp/ship-$t.png" 2>/dev/null
done
echo "== 4/4  verdict"
"$REPO/tools/paint_check.py" /tmp/ship-*.png 2>/dev/null | sed 's/^/  /'
MABI_GAMEDIR=$GD "$REPO/core/start_mabi.sh" stop >/dev/null 2>&1
