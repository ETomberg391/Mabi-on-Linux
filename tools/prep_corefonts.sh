#!/usr/bin/env bash
# prep_corefonts.sh -- let winetricks fetch the Microsoft core fonts into this prefix.
#
#   D=<clone-folder> tools/prep_corefonts.sh
#
# Bisection showed the login page needs files whose family name really is Arial / Times New Roman /
# Georgia / Lucida Console (notes/STATUS.md 12-09): linking free faces under those names does nothing. A
# winetricks verb is how every other Wine user gets them -- the download comes from Microsoft, under
# Microsoft's EULA, on the user's machine, so nothing is redistributed by this project.
set -uo pipefail
CORE=$HOME/Games/mabinogi/core
WT=$(ls "$HOME"/Games/runners/*/protonfixes/winetricks 2>/dev/null | head -1)
RUNNER=$(cat "$D/pfx/.mabi-runner" 2>/dev/null)
[[ -x $WT ]]     || { echo "  no winetricks on this box"; exit 1; }
[[ -x $RUNNER/files/bin/wine ]] || { echo "  no runner recorded for $D"; exit 1; }
echo "  winetricks: $WT   wine: $RUNNER"
# Proton's bundled winetricks rejects `--prefix` in both forms, so the prefix is passed the way every
# winetricks version honours it: WINEPREFIX in the environment. Its own wine must be first on PATH, or
# winetricks drives the box's wine against a prefix that build never created.
PATH="$RUNNER/files/bin:$PATH" WINETRICKS_DOWNLOADS=/tmp/wt-downloads \
    WINEPREFIX="$D/pfx" bash "$WT" corefonts 2>&1 |
    grep -viE '^[[:space:]]*$|waiting for wineserver' | tail -12 | sed 's/^/    /'
F=$D/pfx/drive_c/windows/Fonts
for n in arial.ttf arialbd.ttf times.ttf timesbd.ttf cour.ttf courbd.ttf georgia.ttf verdana.ttf lucon.ttf; do
    if [[ -e $F/$n || -L $F/$n ]]; then
        printf '  %-13s %8s B  family=%s\n' "$n" "$(stat -Lc %s "$F/$n" 2>/dev/null)" \
            "$(fc-scan --format '%{family}\n' "$F/$n" 2>/dev/null | head -1)"
    else
        printf '  %-13s MISSING\n' "$n"
    fi
done
