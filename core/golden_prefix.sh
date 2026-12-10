#!/usr/bin/env bash
# golden_prefix.sh -- make a from-scratch install reproducible by shipping a VERIFIED prefix skeleton.
#
# Why this exists. A prefix built from wineboot by install_mabi_debian.sh starts the launcher,
# creates the login window and never paints the page (`create_window => main` fires, the local
# `nxl://` tooltip page finishes, `did-finish-load main` never does, the coreapp then exits with
# code 0). The same runner, the same byte-identical launcher payload (309 files, md5-equal) and
# the same argv paint the page in the prefix that has been in service. Six transplant arms came
# back negative -- GE's default hives, ProgramData/Nexon + AppData/Local/{Temp,dxvk}, Common
# Files/Microsoft Shared/VC + redist/, the Electron profile (cookies, Local Storage), the patch
# blob + MSI/DirectX residue, and the whole 16 GB client tree -- and the anti-cheat service is
# STOPPED in the prefix that works, so none of that is the gate. What is left is the accumulated
# Windows state inside the working prefix's own hives and system tree, which wineboot does not
# reproduce. So: capture it once, ship it, unpack it, and let Nexon's installer do the rest.
#
#   ./golden_prefix.sh export [SRC_GAMEDIR]   -> dist/pfx-skeleton.tar.zst + both manifest forms:
#                                                 pfx-skeleton.manifest (restore reads it) and
#                                                 pfx-skeleton.tar.zst.manifest (the release asset
#                                                 install_mabi_debian.sh fetches beside the tarball)
#   ./golden_prefix.sh restore DEST_GAMEDIR   <- that archive, then re-point + re-identify
#   ./golden_prefix.sh verify [GAMEDIR]       -> what the skeleton claims vs what is on disk
#
# The archive deliberately holds NO game content, NO launcher payload, NO account state: the
# exclusions below are stripped on export, so the tarball is Windows skeleton + the launcher's
# bootstrap only. The client (~16 GB), the launcher runtime (bin/, ~247 MB) and the login session
# all come from Nexon at run time, exactly as on any other install.
set -uo pipefail

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
DIST=$REPO/dist
TARBALL=$DIST/pfx-skeleton.tar.zst
MANIFEST=$DIST/pfx-skeleton.manifest

# stripped on export. SUBTREES are find -path patterns (find's * spans '/', which these need);
# NAMES are pruned wherever they appear (logs, crash dumps, scratch).
SUBTREES=(
  './drive_c/Nexon'                                            # the ~16 GB client library
  './drive_c/Program Files (x86)/Nexon/Nexon Launcher'         # bootstrap, runtime, patches: Nexon supplies all of it
  './drive_c/users/*/AppData/Roaming/NexonLauncher'            # login session, cookies, Electron profile
  './drive_c/users/*/AppData/Local/NexonLauncher'
  './drive_c/users/*/AppData/Local/Temp'                       # run-time unpacked addons
  './drive_c/users/*/AppData/Local/dxvk'                       # DXVK shader cache
  './drive_c/users/*/AppData/Local/CrashDumps'
  './drive_c/users/*/Local Settings'
  './drive_c/ProgramData/Nexon'                                # NGS service state (arm 2: not the gate)
  './drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs/Nexon'   # launcher shortcut
  './drive_c/users/*/AppData/Roaming/Microsoft/Windows/Start Menu/Programs/Nexon'
  './drive_c/users/*/AppData/Roaming/Mabinogi'                          # game-install droppings
  './drive_c/users/*/Documents/Mabinogi'
  './drive_c/ProgramData/mntemp'
  './drive_c/windows/Log'
  './drive_c/windows/temp'
  './drive_c/windows/prefetch'
  './drive_c/windows/Debug'
)
# No Nexon binary of any kind ships: NGService.exe is the anti-cheat service binary the game install
# drops into C:\windows, and arm 7 measured it as irrelevant to the login page (it is STATE 1 STOPPED in
# the prefix that works). Mabinogi.lnk is the game's start-menu shortcut.
NAMES=( '*.log' '*.dmp' '*.mdmp' 'Crashpad' '*.tmp' 'NGService.exe' 'Mabinogi.lnk' )

# the find expression that yields exactly the members to keep, NUL-delimited for tar.
keep_list() {
  local p n expr=()
  for p in "${SUBTREES[@]}"; do expr+=( -path "$p" -o ); done
  for n in "${NAMES[@]}"; do expr+=( -name "$n" -o ); done
  unset 'expr[${#expr[@]}-1]'
  find . -mindepth 1 \( "${expr[@]}" \) -prune -o -print0
}

say()  { printf '%s\n' "$*"; }
note() { printf '  ..    %s\n' "$*"; }
ok()   { printf '  ok    %s\n' "$*"; }
bad()  { printf '  fix   %s\n' "$*"; }

case ${1:-} in
# ---------------------------------------------------------------- export ----
export)
  SRC=${2:-$REPO}
  PFX=$SRC/pfx
  [[ -d $PFX && -f $PFX/system.reg ]] || { bad "no prefix at $PFX"; exit 1; }
  if pgrep -f "WINEPREFIX=$PFX" >/dev/null 2>&1 || pgrep -f "$(printf '%q' "$PFX")" >/dev/null 2>&1; then
    bad "a Wine process is still using $PFX -- run core/start_mabi.sh stop for that game folder first"
    exit 1
  fi
  mkdir -p "$DIST"
  say "== exporting the verified prefix skeleton from $PFX"
  # NUL-delimited member list straight into tar: no glob guessing over paths that contain spaces.
  # --no-recursion is load-bearing: the list contains every directory too, and tar would otherwise
  # descend into ./drive_c and archive the 15.8 GB pruned client tree right back in (measured: a first
  # export came out 16 GB with 52,984 entries instead of 6,677). --numeric-owner keeps the archive
  # unpackable by whoever restores it, uid being meaningless across boxes.
  rm -f "$TARBALL.tmp"
  ( cd "$PFX" && keep_list | tar --no-recursion --null -T - --zstd -cf "$TARBALL.tmp" \
      --numeric-owner --transform 's,^\./,pfx/,' ) || { bad "tar failed"; rm -f "$TARBALL.tmp"; exit 1; }
  mv "$TARBALL.tmp" "$TARBALL"
  say "== manifest"
  {
    printf 'created\t%s\n' "$(date -Is)"
    printf 'source\t%s\n' "$PFX"
    printf 'bytes\t%s\n' "$(stat -c %s "$TARBALL")"
    printf 'sha256\t%s\n' "$(sha256sum "$TARBALL" | cut -d' ' -f1)"
    printf 'entries\t%s\n' "$(tar --zstd -tf "$TARBALL" | wc -l)"
    printf 'wine\t%s\n' "$(grep -m1 '^## Warning: this file is generated' "$PFX"/system.reg 2>/dev/null || echo unknown)"
    printf 'arch\t%s\n' "$(grep -m1 '#arch=' "$PFX"/system.reg 2>/dev/null)"
  } | tee "$MANIFEST" | sed 's/^/  /'
  tar --zstd -tf "$TARBALL" | grep -c 'NexonLauncher/' | sed 's/^/  leftover NexonLauncher entries (want 0): /'
  # The manifest travels beside the tarball as <tarball>.manifest, and `restore` reads it from there, so the pair
  # must never disagree: a stale manifest next to a new tarball makes every restore print "skeleton sha256
  # mismatch -- removing it". A skeleton is local tooling and is never published -- the one this box captured
  # carried the launcher payload and a login session -- and an install without one paints all the same, because
  # the login page turns on with core/registry/*.reg (see export-registry below).
  cp -f "$MANIFEST" "$TARBALL.manifest"
  ok "skeleton: $(du -h "$TARBALL" | cut -f1) -> $TARBALL"
  ;;

# ------------------------------------------------------ export-registry ----
export-registry)
  # The whole 677 MB skeleton is not what gates the login page. Measured 2026-12-10 with one runner build and
  # one launcher payload held fixed: a from-nothing prefix paints 0.00% of the client area, the same prefix
  # plus HKLM\\Software\\Microsoft\\Windows NT paints 16.84%, and the other arms came back negative (the four
  # hives on their own: still blank; HKLM\\Software\\Classes: blank; Microsoft's DirectX dlls pinned: blank).
  # So the reproducible artifact is a text registry subtree, not a prefix image. This writes those .reg files
  # into core/registry/, install_mabi_debian.sh imports them into every prefix it builds from nothing, and
  # `start_mabi.sh registry` re-applies them to a prefix that is already installed and blank.
  #
  #   core/golden_prefix.sh export-registry <working-gamedir> 'HKLM\Software\Microsoft\Windows NT' ...
  SRC=${2:?export-registry needs a game folder whose login page paints}; shift 2
  PFX=$SRC/pfx
  [[ -d $PFX && -f $PFX/system.reg ]] || { bad "no prefix at $PFX"; exit 1; }
  (( $# )) || { bad "name at least one subtree, e.g. 'HKLM\\Software\\Microsoft\\Windows NT'"; exit 1; }
  out=$REPO/core/registry
  mkdir -p "$out" "$PFX/drive_c/windows/tmp"
  total=0
  for sub in "$@"; do
    slug=$(printf '%s' "${sub#HKLM\\}" | tr 'A-Z' 'a-z' | sed 's/[^a-z0-9]/_/g; s/__*/_/g; s/^_//; s/_$//')
    rm -f "$PFX/drive_c/windows/tmp/$slug.reg"
    MABI_GAMEDIR=$SRC "$REPO/core/start_mabi.sh" wine reg export "$sub" "C:\\windows\\tmp\\$slug.reg" >/dev/null 2>&1
    srcf=$PFX/drive_c/windows/tmp/$slug.reg
    [[ -s $srcf ]] || { bad "reg export answered nothing for $sub"; continue; }
    # Wine writes UTF-16LE with a BOM. Commit UTF-8 with CRLF: reviewable in a diff, and `wine reg import`
    # only takes the header seriously with DOS line endings (measured: an LF-only file imports as a no-op).
    if [[ $(file -b --mime-encoding "$srcf") == utf-16le ]]; then
      iconv -f UTF-16LE -t UTF-8 "$srcf" | sed '1s/^\xEF\xBB\xBF//' > "$out/$slug.reg"
    else
      cp -f "$srcf" "$out/$slug.reg"
    fi
    rm -f "$srcf"
    grep -q 'Windows Registry Editor Version' "$out/$slug.reg" ||
      { bad "$sub: exported file has no registry header -- skipping"; rm -f "$out/$slug.reg"; continue; }
    printf '  ok    %-56s %9s bytes -> core/registry/%s.reg\n' "$sub" "$(stat -c %s "$out/$slug.reg")" "$slug"
    total=$((total + $(stat -c %s "$out/$slug.reg")))
  done
  ok "registry fixups: $(ls "$out" 2>/dev/null | wc -l) file(s), $total bytes total"
  note "install_mabi_debian.sh imports core/registry/*.reg into any prefix it builds from nothing"
  ;;

# --------------------------------------------------------------- restore ----
restore)
  DEST=${2:?restore needs a destination game folder}
  [[ -f $TARBALL ]] || { bad "no skeleton at $TARBALL -- run: core/golden_prefix.sh export <working-gamedir>"; exit 1; }
  # install_mabi_debian.sh creates the game folder and the (empty) pfx/ directory before calling this,
  # so "already exists" means "has a registry in it" or "holds something", not "the directory exists".
  if [[ -e $DEST/pfx/system.reg ]]; then bad "$DEST/pfx already has a prefix -- remove it first"; exit 1; fi
  if [[ -d $DEST/pfx && -n $(ls -A "$DEST/pfx" 2>/dev/null) ]]; then bad "$DEST/pfx is not empty"; exit 1; fi
  mkdir -p "$DEST"
  note "verifying the archive"
  if [[ -f $MANIFEST ]]; then
    want=$(sed -n 's/^sha256\t//p' "$MANIFEST")
    got=$(sha256sum "$TARBALL" | cut -d' ' -f1)
    [[ $want == "$got" ]] || { bad "skeleton sha256 mismatch (re-download or re-export)"; exit 1; }
    ok "sha256 matches the manifest"
  fi
  note "unpacking into $DEST/pfx"
  tar --zstd -xf "$TARBALL" -C "$DEST" || { bad "unpack failed"; exit 1; }
  PFX=$DEST/pfx
  # dosdevices drive links are relative to the prefix, but the Z: link is absolute per-user state:
  # rebuild them so the new folder owns its own drives.
  mkdir -p "$PFX/dosdevices"
  rm -f "$PFX/dosdevices/y:" "$PFX/dosdevices/y::"
  ln -sfn ../drive_c "$PFX/dosdevices/c:"
  ln -sfn / "$PFX/dosdevices/z:"
  # The captured prefix keeps most system dlls as *absolute* symlinks into the runner that exported it:
  # /home/dundell/Games/runners/wine-12.0rc1-h3/files/lib/wine/x86_64-windows/kernel32.dll. On another box,
  # another home directory or another runner name, every one of those targets is missing. Wine then either
  # dies on kernel32 (c0000135) or falls back to its own builtin - for the d3d pair that means the 1749435 B
  # i386 d3d9 instead of DXVK's 7483392 B, which is the launcher painting frame + HUD and never the page.
  # Re-point each link by basename and arch tree, and drop what this runner cannot serve rather than leaving
  # it dangling: the capture still carries dwproton-10.0-26 leftovers (system32 msvcr70.dll) that no
  # published runner ships. The files that gate the login page - d3d9, dxgi, d3d11 in both trees, and
  # system32/d3dx9_43.dll - are real bytes inside the tarball, so this pass never touches them.
  RUN=${GOLDEN_RUNNER:-}
  [[ -n $RUN || ! -f $DEST/.mabi-runner ]] || RUN=$(<"$DEST/.mabi-runner")
  if [[ -n $RUN && -d $RUN/files/lib/wine ]]; then
    repointed=0 dropped=0 kept=0
    for tree in system32 syswow64; do
      arch=x86_64-windows
      [[ $tree == syswow64 ]] && arch=i386-windows
      src=$RUN/files/lib/wine/$arch
      while IFS= read -r link; do
        name=${link##*/}
        if [[ $(readlink "$link") == "$RUN"/files/* ]]; then kept=$((kept + 1)); continue; fi
        if [[ -f $src/$name ]]; then
          ln -sfn "$src/$name" "$link"; repointed=$((repointed + 1))
        else
          rm -f "$link"; dropped=$((dropped + 1))
        fi
      done < <(find "$PFX/drive_c/windows/$tree" -maxdepth 1 -type l 2>/dev/null)
    done
    ok "system-dll links: $repointed re-pointed at ${RUN##*/}, $kept already correct, $dropped not served by this runner"
    if (( dropped > 0 )); then
      note "dropped names fall back to Wine builtins; the installer's own pinning step re-adds the ones that matter as real files"
    fi
  else
    note "no GOLDEN_RUNNER: the restored prefix keeps the exporting box's absolute dll links (broken on any other path)"
  fi
  # MachineGuid is the one identity value baked into the captured hives: left alone, every restored
  # copy answers with the exporting machine's GUID (measured: the golden restore carried 2e6340f2-…
  # while a wineboot prefix makes its own). MAC, disk serial, hostname and the C:\ volume serial are
  # deliberately not handled here -- start_mabi.sh rewrites those from <gamedir>/identity.env on every
  # launch, so they already differ per install. The hives are plain text and no wineserver is live at
  # this point, so editing them directly is safe.
  gm=$(cat /proc/sys/kernel/random/uuid); gh=$(cat /proc/sys/kernel/random/uuid)
  for hive in system.reg user.reg userdef.reg userlocalsystem.reg; do
    [[ -f "$PFX/$hive" ]] || continue
    before=$(grep -acE '"(MachineGuid|HwProfileGuid)"="[0-9a-fA-F-]{36}"' "$PFX/$hive")
    sed -i -E "s/\"MachineGuid\"=\"[0-9a-fA-F-]{36}\"/\"MachineGuid\"=\"$gm\"/; s/\"HwProfileGuid\"=\"[0-9a-fA-F-]{36}\"/\"HwProfileGuid\"=\"$gh\"/" "$PFX/$hive"
    [[ $before -gt 0 ]] && printf '  ok    rotated %s identity GUID(s) in %s\n' "$before" "$hive"
  done
  ok "unpacked: $(grep -m1 '#arch=' "$PFX"/system.reg 2>/dev/null), $(find "$PFX" -type f | wc -l) files, fresh MachineGuid"
  ;;

# ---------------------------------------------------------------- verify ----
verify)
  G=${2:-$REPO}
  PFX=$G/pfx
  [[ -d $PFX ]] || { bad "no prefix at $PFX"; exit 1; }
  say "== skeleton guarantees in $PFX"
  for p in './drive_c/users/*/AppData/Roaming/NexonLauncher' './drive_c/Nexon/Library'; do
    n=$(find "$PFX" -path "${p#./}" 2>/dev/null | wc -l)
    printf '  %-46s %s entries\n' "$p" "$n"
  done
  printf '  %-46s %s\n' 'C:\windows\NGService.exe present?' "$(ls "$PFX/drive_c/windows/NGService.exe" >/dev/null 2>&1 && echo yes || echo no)"
  printf '  %-46s %s\n' 'launcher bin/ present?' "$([[ -f "$PFX/drive_c/Program Files (x86)/Nexon/Nexon Launcher/bin/nexon_client/nexon_client.exe" ]] && echo yes || echo 'no (first run fetches it)')"
  printf '  %-46s %s\n' 'builtin symlinks in system32' "$(find "$PFX/drive_c/windows/system32" -maxdepth 1 -type l | wc -l)"
  printf '  %-46s %s\n' 'hives' "$(ls -1 "$PFX"/*.reg 2>/dev/null | xargs -n1 basename | tr '\n' ' ')"
  ;;

*)
  sed -n '2,30p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit 1
  ;;
esac
