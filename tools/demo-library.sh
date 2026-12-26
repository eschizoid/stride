#!/usr/bin/env sh
# demo-library — fetches, writes and checks the lift demo library: every
# exercise of TalktoFit 3D Exercises on both of its bodies, with every body,
# piece of equipment and skin picture it needs, as the project lays them out
# under data/, from one pinned commit:
#
#   project  https://github.com/cihataykas/talktofit-3d-exercises
#   commit   f28f0b3bc43bdb826dd366a48aceba1b00261d20
#   archive  https://codeload.github.com/cihataykas/talktofit-3d-exercises/tar.gz/<commit>
#
# The project is MIT licensed, and its gym machines carry a second MIT
# notice, gym3d's; both texts are in assets/demo/, beside the library, and
# every package carries them. The library lives in assets/demo/data, written
# once: nothing is downloaded while the app runs.
#
# The library is the project's files written smaller by src/viz/pack.roc
# (DemoPack): a clip's poses as sixteen-bit quaternions and translations, a
# piece of equipment's points and normals in sixteen and eight bits, every
# other file as it is. The writer refuses any clip whose packing would move
# a point on the skin by more than half a millimetre, and prints the worst.
# The window cannot read the project's skin pictures, which are grayscale
# JPEGs, so each is also written as a PNG beside it, the same pixels.
#
# Two manifests pin every byte: tools/demo-library-source.sha256 each file
# the commit holds under data/, checked before anything is written (a
# generated archive is not promised to keep its own bytes, so its files are
# what is pinned), and tools/demo-library.sha256 each file the library
# holds, the PNGs included; the check also holds each PNG to its JPEG's
# size and, where ffmpeg is present, to its pixels. A PNG fetch writes with
# another ffmpeg may hold the same pixels in other bytes, so fetch keeps the
# repository's PNG wherever its pixels are the new one's.
#
#   sh tools/demo-library.sh fetch <dir>             write the library into <dir>/data, then check it
#   sh tools/demo-library.sh check <dir>             fail unless <dir>/data is the library
#   sh tools/demo-library.sh manifest <dir>          rewrite the library manifest from <dir>/data
#   sh tools/demo-library.sh source-manifest <dir>   rewrite the source manifest from <dir>/data
#
# fetch needs curl, tar, ffmpeg, a sha256 tool, the network, and the pinned
# Roc (ROC, or roc on the PATH) to build the writer; check needs a sha256
# tool and od.
set -eu
cd "$(dirname "$0")/.."

commit=f28f0b3bc43bdb826dd366a48aceba1b00261d20
manifest=tools/demo-library.sha256
source_manifest=tools/demo-library-source.sha256
skins="female male"

sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

# a PNG's width and height from its header, big-endian after the signature
png_size() { od -An -tu1 -j16 -N8 "$1" | awk 'NF { printf "%d %d", $1*16777216+$2*65536+$3*256+$4, $5*16777216+$6*65536+$7*256+$8 }'; }
# a JPEG's width and height from its first start-of-frame marker
jpg_size() { od -An -tu1 -v "$1" | tr -s ' \n' '\n' | awk 'NF { b[n++]=$1 } END { for (i=2; i+8<n; ) { if (b[i]!=255) { i++; continue } m=b[i+1]; if (m>=192 && m<=195) { printf "%d %d", b[i+7]*256+b[i+8], b[i+5]*256+b[i+6]; exit } i += 2 + b[i+2]*256 + b[i+3] } }'; }

# every file under <dir>/data is one the manifest names, plus what $3 adds
only_listed() {
  lists=$(mktemp -d)
  { awk '{ print $2 }' "$2"; printf '%s' "$3"; } | LC_ALL=C sort > "$lists/want"
  (cd "$1" && find data -type f) | LC_ALL=C sort > "$lists/have"
  extra=$(LC_ALL=C comm -23 "$lists/have" "$lists/want" | tr '\n' ' ')
  rm -rf "$lists"
  [ -z "$extra" ] || { echo "demo-library: $1/data holds files $2 does not: $extra" >&2; exit 1; }
}

check() {
  dir=$1
  [ -s "$manifest" ] || { echo "demo-library: $manifest is missing" >&2; exit 1; }
  [ -d "$dir/data" ] || { echo "demo-library: $dir/data is not a folder" >&2; exit 1; }
  ( cd "$dir" && sha -c --quiet "$OLDPWD/$manifest" ) || { echo "demo-library: $dir/data is not the library (lines above)" >&2; exit 1; }
  only_listed "$dir" "$manifest" ""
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
  echo "demo-library: $dir/data is the library written from commit $commit, $(wc -l < "$manifest" | tr -d ' ') files, the skins' PNGs among them"
}

write_manifest() {
  ( cd "$1" && find data -type f | LC_ALL=C sort | while read -r f; do sha "$f"; done ) > "$2"
  echo "demo-library: wrote $2, $(wc -l < "$2" | tr -d ' ') files"
}

case "${1:-}" in
  fetch)
    dir=${2:?usage: sh tools/demo-library.sh fetch <dir>}
    roc=${ROC:-roc}
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    curl -sfL -o "$work/repo.tar.gz" "https://codeload.github.com/cihataykas/talktofit-3d-exercises/tar.gz/$commit"
    tar -xzf "$work/repo.tar.gz" -C "$work" "talktofit-3d-exercises-$commit/data"
    mkdir -p "$work/in"
    mv "$work/talktofit-3d-exercises-$commit/data" "$work/in/data"
    ( cd "$work/in" && sha -c --quiet "$OLDPWD/$source_manifest" ) || { echo "demo-library: the commit's files are not the pinned ones (lines above)" >&2; exit 1; }
    only_listed "$work/in" "$source_manifest" ""
    # the writer reads source/ and writes packed/ under its working directory
    mv "$work/in/data" "$work/source"
    (cd "$work/source" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) > "$work/pack-list.txt"
    "$roc" build --opt=speed --output="$work/pack" src/viz/pack.roc >/dev/null
    (cd "$work" && ./pack --host-hidden --host-frames=1000000 > pack.log 2>/dev/null) || { grep -v '^CLIP\|^KIT\|^COPY\|^SKIP' "$work/pack.log" >&2; echo "demo-library: the writer refused a file (lines above)" >&2; exit 1; }
    tail -1 "$work/pack.log"
    for s in $skins; do
      ffmpeg -loglevel error -y -i "$work/packed/skins/$s.jpg" -pix_fmt gray -compression_level 9 -pred mixed "$work/packed/skins/$s.png"
      kept="assets/demo/data/skins/$s.png"
      if [ -s "$kept" ] && [ "$(ffmpeg -loglevel error -i "$kept" -pix_fmt gray -f md5 -)" = "$(ffmpeg -loglevel error -i "$work/packed/skins/$s.png" -pix_fmt gray -f md5 -)" ]; then
        cp "$kept" "$work/packed/skins/$s.png"
      fi
    done
    mkdir -p "$dir"
    rm -rf "$dir/data"
    mv "$work/packed" "$dir/data"
    check "$dir"
    ;;
  check)
    check "${2:?usage: sh tools/demo-library.sh check <dir>}"
    ;;
  manifest)
    write_manifest "${2:?usage: sh tools/demo-library.sh manifest <dir>}" "$manifest"
    ;;
  source-manifest)
    write_manifest "${2:?usage: sh tools/demo-library.sh source-manifest <dir>}" "$source_manifest"
    ;;
  *)
    echo "usage: sh tools/demo-library.sh fetch|check|manifest|source-manifest <dir>" >&2
    exit 2
    ;;
esac
