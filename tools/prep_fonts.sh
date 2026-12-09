#!/usr/bin/env bash
# prep_fonts.sh -- one font hypothesis per bisection arm, against a base that does NOT paint.
#
#   D=<clone-folder> tools/prep_fonts.sh cjk | latin | free | free+reg
#
# The prefix in question is $D/pfx. `cjk` links only the Korean/CJK faces, `latin` only the Latin ones,
# `free` aliases MS file names onto free host faces (measured NOT to work: Windows matches the family
# name stored inside the font, not the file name), `free+reg` does that plus HKLM
# FontSubstitutes entries that map the MS family names onto the free faces' real internal names.
set -uo pipefail
mode=${1:?cjk|latin|free|free+reg}
G=${MABI_RUNNERS:-$HOME/Games/runners}
GE=$G/GE-Proton11-16-x86_64/files/share
F=$D/pfx/drive_c/windows/Fonts
CORE=$HOME/Games/mabinogi/core
mkdir -p "$F"

link_from_ge() { # link_from_ge <name...> - the first GE copy of that face, by exact name
    local n p
    for n in "$@"; do
        [[ -e $F/$n || -L $F/$n ]] && continue
        for d in "$GE/wine/fonts" "$GE/fonts" "$GE/fonts/alt"; do
            [[ -f $d/$n ]] && { ln -s "$d/$n" "$F/$n"; printf '  %-14s -> GE/%s\n' "$n" "${d#*share/}"; break; }
        done
    done
}

case $mode in
  cjk)   link_from_ge malgun.ttf msgothic.ttc simsun.ttc msyh.ttf msyhbd.ttf nirmala.ttf ;;
  latin) link_from_ge arial.ttf arialbd.ttf cour.ttf courbd.ttf georgia.ttf lucon.ttf micross.ttf times.ttf ;;
  free|free+reg)
    L=/usr/share/fonts/truetype/liberation; N=/usr/share/fonts/truetype/noto
    C=/usr/share/fonts/opentype/noto
    SUBS='HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\FontSubstitutes'
    # MS family name | prefix file name | free source
    for pair in \
        "Arial|arial.ttf|$L/LiberationSans-Regular.ttf" \
        "Arial|arialbd.ttf|$L/LiberationSans-Bold.ttf" \
        "Courier New|cour.ttf|$L/LiberationMono-Regular.ttf" \
        "Times New Roman|times.ttf|$L/LiberationSerif-Regular.ttf" \
        "Georgia|georgia.ttf|$N/NotoSerif-Regular.ttf" \
        "Tahoma|tahoma.ttf|$N/NotoSans-Regular.ttf" \
        "Microsoft Sans Serif|micross.ttf|$N/NotoSans-Regular.ttf" \
        "Malgun Gothic|malgun.ttf|$C/NotoSansCJK-Regular.ttc" \
        "Microsoft YaHei|msyh.ttf|$C/NotoSansCJK-Regular.ttc" \
        "Gulim|msgothic.ttc|$C/NotoSansCJK-Regular.ttc" \
        "SimSun|simsun.ttc|$C/NotoSansCJK-Regular.ttc"; do
        ms=${pair%%|*}; rest=${pair#*|}; name=${rest%%|*}; src=${rest#*|}
        [[ -f $src ]] || { printf '  no source for %s (%s)\n' "$name" "$src"; continue; }
        ln -sfn "$src" "$F/$name"
        if [[ $mode == free+reg ]]; then
            # The family name has to come from the file itself: `fc-match` given a path treats it as a
            # pattern and answers with the box default, which is what made the first run of this arm map
            # every substitute to "Noto Sans".
            fam=$(fc-scan --format '%{family}\n' "$src" 2>/dev/null | head -1)
            [[ -n $fam ]] && MABI_GAMEDIR=$D "$CORE/start_mabi.sh" wine reg add "$SUBS" \
                /v "$ms" /d "$fam" /f >/dev/null 2>&1
            printf '  %-19s -> %-24s (%s <- %s)\n' "$ms" "$fam" "$name" "${src##*/}"
        fi
    done
    [[ $mode == free+reg ]] && MABI_GAMEDIR=$D "$CORE/start_mabi.sh" wine reg query "$SUBS" 2>/dev/null |
        grep -cE 'Arial|Malgun|YaHei|Gulim|SimSun|Georgia|Tahoma|Courier|Times' | sed 's/^/  substitutes present: /'
    ;;
  *) echo "unknown mode"; exit 2 ;;
esac
printf '  font links in the prefix: %s (arial: %s)\n' "$(find "$F" -maxdepth 1 -type l | wc -l)" "$(readlink "$F/arial.ttf" 2>/dev/null || echo none)"
