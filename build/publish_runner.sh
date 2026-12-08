#!/usr/bin/env bash
# publish_runner.sh -- make dist/<build>.tar.xz a GitHub release asset, so a fresh install can fetch it.
#
#   ./build/publish_runner.sh wine-12.0rc1-h3              # publish (gh if present, else $GITHUB_TOKEN)
#   ./build/publish_runner.sh wine-12.0rc1-h3 --print     # show the exact calls, change nothing
#   ./build/publish_runner.sh wine-12.0rc1-h3 --notes 'what changed'
#
# The tag is `runner-<build>` -- the form core/install_mabi_debian.sh builds its download URL from, so the
# release it makes here is the release the installer can find.
#
# No secret is stored in this file or in the repository: the credential is either an already-logged-in `gh`
# or the environment variable GITHUB_TOKEN holding a fine-grained token scoped to this repository with
# contents:write. Nothing else in the project needs one.
set -euo pipefail

BUILD=${1:-}
[[ $BUILD ]] || { echo "usage: $0 <build-name> [--print] [--notes TEXT]" >&2; exit 2; }
shift
PRINT=0 NOTES=
while (($#)); do
  case $1 in
    --print) PRINT=1; shift ;;
    --notes) NOTES=${2:-}; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
REPO=$(git -C "$here" remote get-url origin | sed -E 's#.*github\.com[:/]##; s#\.git$##')
[[ $REPO == */* ]] || { echo "cannot read owner/name from the origin remote" >&2; exit 1; }

TAR=$here/dist/$BUILD.tar.xz
SUM=$TAR.sha512sum
ASSET=$(basename "$TAR")
TAG=runner-$BUILD
URL=https://github.com/$REPO/releases/download/$TAG/$ASSET
VER=${BUILD#wine-}; VER=${VER%%-h*}; VER=${VER/rc/-rc}   # wine-12.0rc1-h3 -> 12.0-rc1
[[ -f $TAR ]] || { echo "no tarball at $TAR -- build/runner-tarball.sh makes it" >&2; exit 1; }
[[ -f $SUM ]] || { echo "no $SUM next to the tarball -- the installer checks against it, so it has to ship" >&2; exit 1; }
( cd "$here/dist" && sha512sum -c "$(basename "$SUM")" )

# The release text is what a user reads before trusting a binary: what it is, how it was made, what is not in it.
if [[ -z $NOTES ]]; then
  NOTES=$(printf '%s\n' \
    "Prebuilt Wine runner \`$BUILD\`: upstream Wine \`$VER\` plus this repository's identity patches" \
    '(\`build/wine-12.0rc1-identity.patch\` and \`build/wine-12.0rc1-smbios.patch\`), so one prefix answers with' \
    'one machine identity across the registry, the WMI-shaped strings and the SMBIOS firmware table.' \
    '' \
    'Built by `build/wine12-h1.sh` with `-O2 -g0 -fno-ident -ffile-prefix-map`, no build-id, i386 + x86_64,' \
    'then packaged by `build/runner-tarball.sh`. The tree carries the GPU dll copies (DXVK / vkd3d-proton / nvapi /' \
    'ICU) the prefix pins, and **no game content of any kind**.' \
    '' \
    'Verify: `sha512sum -c '"$ASSET"'.sha512sum`' \
    'Install: run `core/install_mabi_debian.sh` -- it fetches this asset and checks the hash.')
fi

say() { printf '  %s\n' "$*"; }
say "repo    $REPO"
say "tag     $TAG"
say "asset   $ASSET ($(du -h "$TAR" | cut -f1)) + $ASSET.sha512sum"
say "url     $URL"

run() { if [[ $PRINT == 1 ]]; then printf '  + %s\n' "$*"; else "$@"; fi; }

if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
  say "auth    gh (already logged in)"
  if [[ $PRINT == 0 ]] && gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    say "release $TAG already exists -> uploading the asset into it"
    run gh release upload "$TAG" "$TAR" "$SUM" --clobber --repo "$REPO"
  else
    run gh release create "$TAG" "$TAR" "$SUM" --repo "$REPO" \
        --title "wine runner $BUILD" --notes "$NOTES"
  fi
  say "done    $URL"
  exit 0
fi

TOK=${GITHUB_TOKEN:-}
if [[ -z $TOK ]]; then
  say "auth    none: no logged-in gh and no GITHUB_TOKEN in the environment"
  say ""
  say "Either install gh and run 'gh auth login', or hand this to whoever holds the repository:"
  say "  export GITHUB_TOKEN=<fine-grained token, contents:write on $REPO>"
  say "  $(basename "$0") $BUILD"
  say ""
  say "Or do it in the web UI: create a release tagged $TAG and upload both files:"
  say "  $TAR"
  say "  $SUM"
  exit 3
fi

api() { curl -fsS -H "Authorization: Bearer $TOK" -H "Accept: application/vnd.github+json" "$@"; }
say "auth    GITHUB_TOKEN"
if [[ $PRINT == 1 ]]; then
  say "print mode: these are the calls the token path would make (the release id comes back from the first)"
  printf '  + curl -X POST https://api.github.com/repos/%s/releases -d {"tag_name":"%s","target_commitish":"main",...}\n' "$REPO" "$TAG"
  printf '  + curl -T %s  https://uploads.github.com/repos/%s/releases/<id>/assets?name=%s\n' "$TAR" "$REPO" "$ASSET"
  printf '  + curl -T %s  https://uploads.github.com/repos/%s/releases/<id>/assets?name=%s\n' "$SUM" "$REPO" "$(basename "$SUM")"
  exit 0
fi

# Create the release, or take the id of the one that already exists (the API answers 422 for a taken tag).
REL=$(api -X POST "https://api.github.com/repos/$REPO/releases" \
        -d "{\"tag_name\":\"$TAG\",\"target_commitish\":\"main\",\"name\":\"wine runner $BUILD\",\"body\":$(printf '%s' "$NOTES" | sed 's/\\/\\\\/g; s/"/\\"/g; s/^/"/; s/$/"/')}") || {
  REL=$(api "https://api.github.com/repos/$REPO/releases/tags/$TAG")
  say "release $TAG already exists -> uploading into it"
}
ID=$(printf '%s' "$REL" | sed -n 's/.*"id":[[:space:]]*\([0-9]*\).*/\1/p' | head -1)
[[ $ID ]] || { say "could not read a release id from the API answer"; printf '%s\n' "$REL" | head -5 | sed 's/^/    /'; exit 1; }
say "release id $ID"

for f in "$TAR" "$SUM"; do
  say "uploading $(basename "$f")"
  if [[ $PRINT == 1 ]]; then
    printf '  + curl -T %s https://uploads.github.com/repos/%s/releases/%s/assets?name=%s\n' \
      "$f" "$REPO" "$ID" "$(basename "$f")"
    continue
  fi
  curl -fsS --upload-file "$f" -H "Authorization: Bearer $TOK" -H "Content-Type: application/octet-stream" \
    "https://uploads.github.com/repos/$REPO/releases/$ID/assets?name=$(basename "$f")" >/dev/null
done
say "done    $URL"
