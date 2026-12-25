#!/usr/bin/env sh
# demo-library — fetches and checks the lift demo library: every exercise
# of TalktoFit 3D Exercises on both of its bodies, with every body, piece of
# equipment and skin picture it needs, as the project lays them out under
# data/, from one pinned commit:
#
#   project  https://github.com/cihataykas/talktofit-3d-exercises
#   commit   f28f0b3bc43bdb826dd366a48aceba1b00261d20
#   archive  https://codeload.github.com/cihataykas/talktofit-3d-exercises/tar.gz/<commit>
#
# The project is MIT licensed, and its gym machines carry a second MIT
# notice, gym3d's; both texts are in assets/demo/, and a package carries
# them beside the library. The library is not in this repository: the window
# reads it from a folder whose path its caller passes, and the app package
# carries the whole folder, so nothing is downloaded while the app runs.
#
# Each file the library holds is pinned by its sha256 in
# tools/demo-library.sha256, so a fetch that yields any other byte fails,
# whatever the archive's own bytes are (a generated archive is not promised to
# keep them). The window cannot read the project's skin pictures, which are
# grayscale JPEGs, so a fetch writes each as a PNG beside it, the same pixels
# without loss; the check holds each PNG to the JPEG's size and, where ffmpeg
# is present, to its decoded pixels.
#
#   sh tools/demo-library.sh fetch <dir>      write the library into <dir>/data, then check it
#   sh tools/demo-library.sh check <dir>      fail unless <dir>/data is the pinned library
#   sh tools/demo-library.sh manifest <dir>   rewrite the manifest from <dir>/data; review the diff
#
# fetch needs curl, tar, ffmpeg and a sha256 tool, and the network; check
# needs a sha256 tool and od. What the check cannot see: a PNG whose pixels
# differ from the JPEG's when ffmpeg is absent.
set -eu
cd "$(dirname "$0")/.."

commit=f28f0b3bc43bdb826dd366a48aceba1b00261d20
manifest=tools/demo-library.sha256
skins="female male"

sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

# a PNG's width and height from its header, big-endian after the signature
png_size() { od -An -tu1 -j16 -N8 "$1" | awk 'NF { printf "%d %d", $1*16777216+$2*65536+$3*256+$4, $5*16777216+$6*65536+$7*256+$8 }'; }
# a JPEG's width and height from its first start-of-frame marker
jpg_size() { od -An -tu1 -v "$1" | tr -s ' \n' '\n' | awk 'NF { b[n++]=$1 } END { for (i=2; i+8<n; ) { if (b[i]!=255) { i++; continue } m=b[i+1]; if (m>=192 && m<=195) { printf "%d %d", b[i+7]*256+b[i+8], b[i+5]*256+b[i+6]; exit } i += 2 + b[i+2]*256 + b[i+3] } }'; }

check() {
  dir=$1
  [ -s "$manifest" ] || { echo "demo-library: $manifest is missing" >&2; exit 1; }
  [ -d "$dir/data" ] || { echo "demo-library: $dir/data is not a folder" >&2; exit 1; }
  ( cd "$dir" && sha -c --quiet "$OLDPWD/$manifest" ) || { echo "demo-library: $dir/data is not the pinned library (lines above)" >&2; exit 1; }
  # every file the folder holds is one the manifest names, or a skin's PNG
  lists=$(mktemp -d)
  { awk '{ print $2 }' "$manifest"; for s in $skins; do printf 'data/skins/%s.png\n' "$s"; done; } | LC_ALL=C sort > "$lists/want"
  (cd "$dir" && find data -type f) | LC_ALL=C sort > "$lists/have"
  extra=$(LC_ALL=C comm -23 "$lists/have" "$lists/want" | tr '\n' ' ')
  rm -rf "$lists"
  [ -z "$extra" ] || { echo "demo-library: $dir/data holds files the manifest does not: $extra" >&2; exit 1; }
  for s in $skins; do
    png="$dir/data/skins/$s.png"; jpg="$dir/data/skins/$s.jpg"
    [ -s "$png" ] || { echo "demo-library: $png is missing; fetch writes it" >&2; exit 1; }
    [ "$(od -An -tu1 -N8 "$png" | tr -s ' \n' ' ')" = " 137 80 78 71 13 10 26 10 " ] || { echo "demo-library: $png is not a PNG" >&2; exit 1; }
    [ "$(png_size "$png")" = "$(jpg_size "$jpg")" ] || { echo "demo-library: $png is $(png_size "$png"), $jpg is $(jpg_size "$jpg")" >&2; exit 1; }
    if command -v ffmpeg >/dev/null 2>&1; then
      a=$(ffmpeg -loglevel error -i "$png" -pix_fmt gray -f md5 -)
      b=$(ffmpeg -loglevel error -i "$jpg" -pix_fmt gray -f md5 -)
      [ "$a" = "$b" ] || { echo "demo-library: $png does not hold $jpg's pixels" >&2; exit 1; }
    fi
  done
  echo "demo-library: $dir/data is the library of commit $commit, $(wc -l < "$manifest" | tr -d ' ') files and the skins' PNGs"
}

case "${1:-}" in
  fetch)
    dir=${2:?usage: sh tools/demo-library.sh fetch <dir>}
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    curl -sfL -o "$work/repo.tar.gz" "https://codeload.github.com/cihataykas/talktofit-3d-exercises/tar.gz/$commit"
    mkdir -p "$dir"
    tar -xzf "$work/repo.tar.gz" -C "$work" "talktofit-3d-exercises-$commit/data"
    rm -rf "$dir/data"
    mv "$work/talktofit-3d-exercises-$commit/data" "$dir/data"
    for s in $skins; do
      ffmpeg -loglevel error -y -i "$dir/data/skins/$s.jpg" -pix_fmt gray -compression_level 9 -pred mixed "$dir/data/skins/$s.png"
    done
    check "$dir"
    ;;
  check)
    check "${2:?usage: sh tools/demo-library.sh check <dir>}"
    ;;
  manifest)
    dir=${2:?usage: sh tools/demo-library.sh manifest <dir>}
    ( cd "$dir" && find data -type f ! -name '*.png' | LC_ALL=C sort | while read -r f; do sha "$f"; done ) > "$manifest"
    echo "demo-library: wrote $manifest, $(wc -l < "$manifest" | tr -d ' ') files"
    ;;
  *)
    echo "usage: sh tools/demo-library.sh fetch|check|manifest <dir>" >&2
    exit 2
    ;;
esac
