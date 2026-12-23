#!/usr/bin/env bash
# fetch_corefonts.sh -- put the Microsoft core fonts into a prefix, fetched from Microsoft.
#
#   WINEPREFIX=/path/to/pfx core/fetch_corefonts.sh [wine-build-dir]
#
# Why this exists. The launcher's login page asks for Arial / Times New Roman / Courier New / Georgia by
# family name, and Wine's DirectWrite path matches on the family name *stored inside* the font file: a
# free face renamed to arial.ttf is not enough (measured 2026-12-09 -- still 0 bright pixels, frame stuck
# at its 648 px minimum), while the same prefix given the real faces paints again at 17.8 %. A prefix
# without them is what a "blank launcher window" is.
#
# Nothing here redistributes a font: winetricks downloads Microsoft's own packages on this machine, and
# the EULA is accepted by whoever runs it. No published asset of this project contains a Microsoft font.
set -uo pipefail
PREFIX_DIR=${WINEPREFIX:?set WINEPREFIX=/path/to/pfx}
RUNDIR=${1:-}
F=$PREFIX_DIR/drive_c/windows/Fonts

wt=${WINETRICKS:-}
[[ -z $wt ]] && wt=$(command -v winetricks 2>/dev/null)
if [[ -z $wt ]]; then
    for c in "$RUNDIR"/protonfixes/winetricks "$HOME"/Games/runners/*/protonfixes/winetricks \
             "$HOME"/.local/share/Steam/compatibilitytools.d/*/protonfixes/winetricks \
             "$HOME"/.steam/root/compatibilitytools.d/*/protonfixes/winetricks; do
        [[ -x $c ]] && { wt=$c; break; }
    done
fi
if [[ -z $wt ]]; then
    wt=$(mktemp /tmp/winetricks.XXXXXX)
    if curl -fsSL --retry 3 -m 120 -o "$wt" \
        https://raw.githubusercontent.com/Winetricks/winetricks/master/src/winetricks; then
        chmod +x "$wt"; echo "  winetricks fetched from upstream: $wt"
    else
        echo "  FAIL could not fetch winetricks, and none is installed"; exit 1
    fi
fi

# winetricks' corefonts verb calls cabextract. SteamOS ships none and keeps /usr read-only, so resolve one
# from the system, Steam's compatibility tools, or a bsdtar shim (core/cabextract.sh) before running it.
# shellcheck source=cabextract.sh
. "$(dirname -- "$(readlink -f -- "$0")")/cabextract.sh"
trap 'mabi_cabextract_cleanup' EXIT
if mabi_cabextract_ensure; then
    echo "  cabextract: $MABI_CABEXTRACT"
else
    echo "  note: no cabextract, no Steam compatibility tool copy, and no bsdtar -- winetricks corefonts will fail"
fi

# The prefix's own build has to answer, or winetricks drives the box's wine against a prefix that build
# never created.
[[ -x $RUNDIR/files/bin/wine ]] && PATH="$RUNDIR/files/bin:$PATH"
echo "  winetricks: $wt"
# Older winetricks (the copy inside Proton builds) reads W_CACHE, newer ones WINETRICKS_DOWNLOADS: set both
# so the cabinets land under the game folder and not in the user's ~/.cache (and survive a re-install).
wcab=${WINETRICKS_DOWNLOADS:-$PREFIX_DIR/../cache/winetricks}
WINEPREFIX=$PREFIX_DIR WINETRICKS_DOWNLOADS=$wcab W_CACHE=$wcab \
    bash "$wt" corefonts

# Verify by the family name inside the file, not by file name -- that is what the launcher matches on.
landed=0
for n in arial.ttf arialbd.ttf times.ttf timesbd.ttf cour.ttf courbd.ttf georgia.ttf; do
    [[ -e $F/$n ]] || continue
    printf '  %-12s family=%s\n' "$n" "$(fc-scan --format '%{family}' "$F/$n" 2>/dev/null | head -1)"
    landed=$((landed + 1))
done
if (( landed >= 4 )); then
    printf '  ok: %s core faces in the prefix (%s entries total)\n' "$landed" "$(ls "$F" | wc -l)"
    exit 0
fi
echo "  FAIL only $landed core faces landed"
exit 1
