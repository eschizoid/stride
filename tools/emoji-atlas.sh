#!/usr/bin/env sh
# emoji-atlas — writes img/emoji.png, the atlas of colour emoji the coach
# panel draws, and src/viz/EmojiSet.roc, the table that says which code
# point sits in which tile, from one pinned release of Twemoji:
#
#   release  jdecked/twemoji v17.0.3, commit b6b55fef1e8636b540a6d016a4729ca8cdf2e60b
#   archive  https://github.com/jdecked/twemoji/archive/refs/tags/v17.0.3.tar.gz
#   sha256   a0855654b633045ae2337537e77f1bb4361162f7fcd910e613eaab1d6d9c5fca
#
# Twemoji's graphics are licensed under CC-BY 4.0 (its LICENSE-GRAPHICS);
# the packages carry that notice as assets/fonts/CC-BY-Twemoji.txt beside
# the fonts' licences, and it names the change made here: the pictures are
# scaled and packed into one image.
#
# The atlas holds every picture of one code point in the release's 72x72
# folder, its file named by that code point alone, except the private-use
# ones (U+E000 to U+F8FF), which name no emoji: a sequence of several code
# points never reaches the panel, whose grid carries one code point per cell.
# The pictures are in code point order, each twice: once 48 pixels square,
# then, below every one of those, once 24 pixels square, each tile with a
# transparent pixel on every side so a filtered draw never reads its
# neighbour. The window draws the smaller copy where an emoji is 24 device
# pixels or fewer and the larger one otherwise, so it never shrinks a copy
# by more than half.
#
# The build and the app never download anything: the atlas and the table are
# committed, and only this script reads the archive.
#
#   sh tools/emoji-atlas.sh <twemoji-17.0.3.tar.gz>   rewrite the atlas and the table
#   sh tools/emoji-atlas.sh --check                   fail unless the committed atlas is an
#                                                     image of the size the table's layout says
#
# The rewrite needs ffmpeg (its PNG decoder and encoder and its premultiply,
# scale, pad, tile and vstack filters), awk and a sha256 tool; the check
# needs od and awk. The check reads the atlas's PNG header and the table's
# code points and sizes, so a table rewritten without its atlas, or an
# atlas without its table, fails it; it cannot see a picture placed in the
# wrong tile.
set -eu
cd "$(dirname "$0")/.."

want_sha=a0855654b633045ae2337537e77f1bb4361162f7fcd910e613eaab1d6d9c5fca
release=v17.0.3
big=48
small=24
big_cols=39
small_cols=75
atlas=img/emoji.png
module=src/viz/EmojiSet.roc

if [ "${1:-}" = "--check" ]; then
  [ -s "$atlas" ] || { echo "emoji-atlas: $atlas is missing" >&2; exit 1; }
  # the PNG signature, then IHDR's width and height, big-endian
  head=$(od -An -tu1 -N24 "$atlas" | tr -s ' \n' ' ')
  set -- $head
  [ "$1 $2 $3 $4 $5 $6 $7 $8" = "137 80 78 71 13 10 26 10" ] || { echo "emoji-atlas: $atlas is not a PNG" >&2; exit 1; }
  png_w=$(( (${17} << 24) + (${18} << 16) + (${19} << 8) + ${20} ))
  png_h=$(( (${21} << 24) + (${22} << 16) + (${23} << 8) + ${24} ))
  # the table's layout as written, and what its code points need
  value() { sed -n "s/^	$1 = \([0-9][0-9]*\)\$/\1/p" "$module"; }
  count=$(grep -c '^		0x[0-9A-F][0-9A-F]*,$' "$module" || true)
  [ "$count" -gt 0 ] || { echo "emoji-atlas: $module lists no code point" >&2; exit 1; }
  for k in big small big_cols small_cols width height small_top; do
    [ -n "$(value "$k")" ] || { echo "emoji-atlas: $module gives no $k" >&2; exit 1; }
  done
  [ "$(value big) $(value small) $(value big_cols) $(value small_cols)" = "$big $small $big_cols $small_cols" ] ||
    { echo "emoji-atlas: $module's sizes are not this script's; rerun it" >&2; exit 1; }
  need_w=$((big_cols * (big + 2)))
  need_top=$((((count + big_cols - 1) / big_cols) * (big + 2)))
  need_h=$((need_top + ((count + small_cols - 1) / small_cols) * (small + 2)))
  [ "$(value width) $(value height) $(value small_top)" = "$need_w $need_h $need_top" ] ||
    { echo "emoji-atlas: $module says $(value width)x$(value height), small level at $(value small_top), but $count pictures need ${need_w}x$need_h at $need_top" >&2; exit 1; }
  [ "$png_w $png_h" = "$need_w $need_h" ] ||
    { echo "emoji-atlas: $atlas is ${png_w}x$png_h, not the ${need_w}x$need_h $module's $count pictures need; rerun the script" >&2; exit 1; }
  echo "emoji-atlas: $atlas is the ${png_w}x$png_h atlas $module's $count pictures need"
  exit 0
fi

archive="${1:?emoji-atlas takes the Twemoji $release archive (the header names where it is)}"
if command -v sha256sum >/dev/null 2>&1; then sum="sha256sum"; else sum="shasum -a 256"; fi
got_sha=$($sum "$archive" | cut -d' ' -f1)
[ "$got_sha" = "$want_sha" ] || { echo "emoji-atlas: $archive has sha256 $got_sha, not $want_sha, the $release archive's" >&2; exit 1; }

work=$(mktemp -d "${TMPDIR:-/tmp}/emoji-atlas.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/src" "$work/frames"
tar xzf "$archive" -C "$work/src"
pngs=$(find "$work/src" -type d -path '*/assets/72x72' | head -n 1)
[ -n "$pngs" ] || { echo "emoji-atlas: $archive holds no assets/72x72 folder" >&2; exit 1; }

# one "decimal<TAB>hex" line per single code point picture, in code point order
find "$pngs" -name '*.png' | sed 's|.*/||; s|\.png$||' | awk '
  /^[0-9a-f]+$/ {
    n = 0
    for (i = 1; i <= length($0); i++) n = n * 16 + index("0123456789abcdef", substr($0, i, 1)) - 1
    if (n >= 57344 && n <= 63743) next
    printf "%d\t%s\n", n, $0
  }' | sort -n > "$work/order"
count=$(wc -l < "$work/order" | tr -d ' ')
[ "$count" -gt 0 ] || { echo "emoji-atlas: no single code point picture found" >&2; exit 1; }

i=0
while IFS="$(printf '\t')" read -r _ hex; do
  cp "$pngs/$hex.png" "$work/frames/$(printf '%05d' "$i").png"
  i=$((i + 1))
done < "$work/order"

big_rows=$(((count + big_cols - 1) / big_cols))
small_rows=$(((count + small_cols - 1) / small_cols))
big_pitch=$((big + 2))
small_pitch=$((small + 2))
[ $((big_cols * big_pitch)) -eq $((small_cols * small_pitch)) ] || { echo "emoji-atlas: the two levels are not one width" >&2; exit 1; }

# every picture as 72x72 RGBA, one raw frame after another, so the tiling
# below sees one pixel format throughout; then each level scaled with its
# colours premultiplied, so a transparent pixel's colour never bleeds into
# an edge, padded and tiled, and the two stacked
ffmpeg -v error -start_number 0 -i "$work/frames/%05d.png" -vf "scale=72:72,format=rgba" -f rawvideo -pix_fmt rgba "$work/all.rgba"
level() {
  ffmpeg -v error -f rawvideo -pix_fmt rgba -s 72x72 -i "$work/all.rgba" \
    -vf "premultiply=inplace=1,scale=$1:$1:flags=area,unpremultiply=inplace=1,pad=$(($1 + 2)):$(($1 + 2)):1:1:color=black@0,tile=$2x$3:color=black@0" \
    -frames:v 1 -pix_fmt rgba "$4"
}
level "$big" "$big_cols" "$big_rows" "$work/big.png"
level "$small" "$small_cols" "$small_rows" "$work/small.png"
ffmpeg -v error -y -i "$work/big.png" -i "$work/small.png" -filter_complex "vstack=inputs=2,format=rgba" -frames:v 1 -pix_fmt rgba -pred mixed -compression_level 9 "$atlas"

{
  printf '# The colour emoji the coach panel draws: every code point that has a\n'
  printf '# picture in img/emoji.png, in code point order, and where its tiles sit.\n'
  printf '# Generated by tools/emoji-atlas.sh from Twemoji %s (CC-BY 4.0); a change\n' "$release"
  printf '# goes in that script and a rerun of it.\n'
  printf 'EmojiSet :: [].{\n'
  printf '\t# the side of a tile at each level, in pixels, its transparent border\n'
  printf '\t# left out\n'
  printf '\tbig : U64\n\tbig = %d\n\n' "$big"
  printf '\tsmall : U64\n\tsmall = %d\n\n' "$small"
  printf '\t# the tiles along a row at each level\n'
  printf '\tbig_cols : U64\n\tbig_cols = %d\n\n' "$big_cols"
  printf '\tsmall_cols : U64\n\tsmall_cols = %d\n\n' "$small_cols"
  printf '\t# the atlas: its size, and the row of pixels the small level starts on\n'
  printf '\twidth : U64\n\twidth = %d\n\n' "$((big_cols * big_pitch))"
  printf '\theight : U64\n\theight = %d\n\n' "$((big_rows * big_pitch + small_rows * small_pitch))"
  printf '\tsmall_top : U64\n\tsmall_top = %d\n\n' "$((big_rows * big_pitch))"
  printf '\tcode_points : List(U32)\n'
  printf '\tcode_points = [\n'
  while IFS="$(printf '\t')" read -r _ hex; do
    printf '\t\t0x%s,\n' "$(printf '%s' "$hex" | tr 'a-f' 'A-F')"
  done < "$work/order"
  printf '\t]\n'
  printf '}\n'
} > "$module"

echo "emoji-atlas: $count pictures, $atlas $((big_cols * big_pitch))x$((big_rows * big_pitch + small_rows * small_pitch)), $(wc -c < "$atlas" | tr -d ' ') bytes; $module"
