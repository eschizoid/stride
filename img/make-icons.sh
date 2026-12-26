#!/usr/bin/env sh
# Renders every app icon and the splash's mark from img/stride-icon.png, the
# master: a 512 px opaque square, the gradient frame drawn on a dark ground
# around the S-and-summit mark.
#
#   img/stride-icon-256.png  the linux menu icon
#   img/stride.ico           the windows icon: 16, 24, 32, 48 and 256 px
#   img/splash-mark.png      the window's splash: the mark alone, 512 px
#   img/weather/*.png        the plan view's weather icons, white on
#                            transparent, from the Lucide SVGs beside them
#   img/icons/*.png          every other icon the window draws (the tab
#                            bar's, the coach chip's whistle, the streak's
#                            flame, the settings view's), white on
#                            transparent, from the Lucide SVGs beside them
#   img/stride-icons.sha256  the SHA-256 of the master, this script, the
#                            three outputs, and each Lucide icon and its SVG
#
#   sh img/make-icons.sh               regenerate the linux and windows icons
#                                      and the splash's mark, and pin them;
#                                      the Lucide icons' pins are kept as
#                                      they are
#   sh img/make-icons.sh --lucide      render the Lucide icons from their
#                                      SVGs and pin each by its name, the one
#                                      act that changes their pins (needs
#                                      Google Chrome; CHROME names another
#                                      build of it)
#   sh img/make-icons.sh --iconset D   render the macOS iconset into folder D,
#                                      which tools/make-viz-app.sh turns into
#                                      the bundle's stride.icns
#   sh img/make-icons.sh --check       regenerate them into a scratch folder
#                                      and fail when a committed image's
#                                      pixels differ, or when any platform's
#                                      icon or the mark carries a light
#                                      fringe at its edge
#
# The outputs are committed, so packaging needs no image tool, and
# tools/package-viz.sh checks every hash in the pin. It needs macOS's sips.
#
# Every icon is the frame alone: the master scaled so the frame's taller
# side spans its platform's share of the canvas, centered, and masked at
# the target size to a rounded rectangle just inside the frame's outer
# edge, so no dark ground shows outside the frame and no masked edge is
# ever scaled again. Apple's macOS icon grid draws its tile at 824 of
# 1024 px and GNOME's app icon template its square keyline at 103 of 128,
# so macOS and linux give the frame 80.5%; Windows' 48 px grid draws its
# square keyline at 42 of 48, so windows gives it 87.5%. Above 512 px the
# master is scaled up, as any 1024 px icon drawn from it must be.
#
# The splash's mark is the S-and-summit alone, unscaled and where the
# master draws it, with every other pixel transparent: no frame, no ground
# and no contour lines, so it floats on whatever the splash clears to. The
# mark is the master's only saturated colour inside the frame; its ground
# and contour lines are near-grey. So a pixel is the mark's by its chroma,
# its largest channel less its smallest, and an edge pixel's chroma, the
# mark's colour mixed with the grey ground, says how much of it is the
# mark's. No scaling is involved, so the regeneration must match the
# committed image byte for byte once decoded.
#
# Every icon the window draws is Lucide's (lucide-static 0.460.0, and
# 1.39.0 for the whistle, which no earlier release draws; ISC licence,
# assets/fonts/ISC-Lucide.txt): a 24 px grid stroked 2 px with round caps
# and joins; each SVG's first line names its release. Each is rendered with its stroke white on a
# transparent page, at twice the size the window draws it at (22 px for a
# weather icon, 16 px at most for the others), so it stays sharp at the
# window's largest scale; the window tints it as it draws. sips cannot read
# SVG, so a headless Chrome renders them. --check holds each icon to the
# hash --lucide pinned under its own name, so an icon copied over another
# fails, and to its shape: its size, every visible pixel pure white, and
# at least a twelfth of its square visible, enough to be an icon. Only
# --lucide writes those pins: a bare run keeps them, so it cannot bless
# whatever the folders hold.
#
# An ICO file may hold PNG images directly (Windows Vista and later read
# them): a 6-byte header (reserved 0, type 1, image count), one 16-byte
# entry per image (width and height, 0 meaning 256; colour count 0;
# reserved 0; planes 1; bits per pixel 32; byte length; byte offset), then
# the PNG files back to back. Every integer is little-endian.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
cd "$here"
command -v sips >/dev/null || { echo "make-icons: needs sips (macOS)" >&2; exit 1; }
command -v xxd >/dev/null || { echo "make-icons: needs xxd" >&2; exit 1; }

# the frame's outer edge in the master, in master px as continuous
# coordinates (left top right bottom), its corner radius, and how far
# inside that edge the mask runs: past the edge's antialiased pixels and
# the brighter band sips' scaler leaves beside an edge it scales up
frame_box="33 37 475 486"
frame_radius=95
frame_inset=2.5
share_macos=0.8047
share_linux=0.805
share_windows=0.875
# the Lucide icons, by folder under img/, the size each folder's icons are
# rendered at, and their file names
weather_icons="sun cloud-sun cloud cloud-fog cloud-drizzle cloud-rain cloud-snow cloud-lightning"
weather_px=44
ui_icons="chart-spline calendar chart-column activity map-pin zap dumbbell mountain heart sliders-horizontal flame lock check whistle globe play pause"
ui_px=32
lucide_sets="weather:$weather_px icons:$ui_px"
# the icon names a folder holds
names_in() {
  case "$1" in
    weather) printf '%s\n' "$weather_icons" ;;
    icons) printf '%s\n' "$ui_icons" ;;
  esac
}
ico_sizes="16 24 32 48 256"
# Apple's iconset: each point size at 1x and 2x
iconset_points="16 32 128 256 512"
# the box the mark lies in, in master px (left top right bottom, inclusive):
# a few px past its outermost pixels and clear of the frame's inner edge.
# Below mark_low a pixel's chroma is the ground's or a contour line's; from
# mark_high up it is a whole pixel of the mark's own stroke
mark_box="75 76 420 442"
mark_low=24
mark_high=136

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# the header of a top-down 32bpp BGRA BMP of N px square, as hex: a
# BITMAPV5HEADER whose masks name the fourth byte as alpha, which sips
# carries into the PNG it writes
cat > "$work/bmp.awk" <<'AWK'
function hex4(v) { return sprintf("%02x%02x%02x%02x", v % 256, int(v / 256) % 256, int(v / 65536) % 256, int(v / 16777216) % 256) }
function header(N,   i) {
  printf "424d%s00000000%s", hex4(138 + N * N * 4), hex4(138)
  printf "%s%s%s01002000%s%s%s%s%s%s", hex4(124), hex4(N), hex4(4294967296 - N), hex4(3), hex4(N * N * 4), hex4(2835), hex4(2835), hex4(0), hex4(0)
  printf "0000ff0000ff0000ff000000000000ff42475273"
  for (i = 0; i < 48; i++) printf "00"
  printf "%s%s%s%s", hex4(4), hex4(0), hex4(0), hex4(0)
}
AWK

# the masking pass: reads a scaled master as the bytes of a top-down 24bpp
# BMP (M px square) and prints, as hex, a top-down 32bpp BGRA BMP of N px:
# each pixel is the master pixel at (x - OX, y - OY), its alpha the share of
# 4x4 samples inside the rounded rectangle [X0, X1] x [Y0, Y1] with corner
# radius R, in canvas px. The rectangle is convex, so a pixel whose four
# corners are inside is wholly inside, and one outside its bounding box is
# wholly outside; only the rest are sampled
cat > "$work/mask.awk" <<'AWK'
function inside(px, py,   cx, cy, dx, dy) {
  if (px < X0 || px > X1 || py < Y0 || py > Y1) return 0
  cx = (px < X0 + R) ? X0 + R : (px > X1 - R) ? X1 - R : px
  cy = (py < Y0 + R) ? Y0 + R : (py > Y1 - R) ? Y1 - R : py
  dx = px - cx; dy = py - cy
  return dx * dx + dy * dy <= R * R
}
function coverage(x, y,   k, c, sx, sy) {
  k = inside(x, y) + inside(x + 1, y) + inside(x, y + 1) + inside(x + 1, y + 1)
  if (k == 4) return 255
  if (k == 0 && (x + 1 < X0 || x > X1 || y + 1 < Y0 || y > Y1)) return 0
  c = 0
  for (sy = 0; sy < 4; sy++) for (sx = 0; sx < 4; sx++) c += inside(x + (sx + 0.5) / 4, y + (sy + 0.5) / 4)
  return int(c * 255 / 16 + 0.5)
}
{ for (i = 1; i <= NF; i++) byte[n++] = $i }
END {
  row = int((M * 3 + 3) / 4) * 4
  header(N)
  for (y = 0; y < N; y++) {
    line = ""
    for (x = 0; x < N; x++) {
      a = coverage(x, y)
      mx = x - OX; my = y - OY
      if (a == 0 || mx < 0 || my < 0 || mx >= M || my >= M) { line = line "00000000"; continue }
      o = my * row + mx * 3
      line = line sprintf("%02x%02x%02x%02x", byte[o], byte[o + 1], byte[o + 2], a)
    }
    printf "%s", line
  }
}
AWK

# the mark's pass: reads the master as the bytes of a top-down 24bpp BMP (M
# px square) and prints, as hex, a top-down 32bpp BGRA BMP of M px. A pixel
# inside the box [X0, X1] x [Y0, Y1] whose chroma reaches LO, with a pixel
# of chroma HI or more within 3 px, is the mark's: opaque from HI up and
# ramping linearly to nothing at LO, and coloured as the most chromatic
# pixel within 3 px, the mark's own colour at that point. Every other pixel
# is transparent
cat > "$work/mark.awk" <<'AWK'
{ for (i = 1; i <= NF; i++) byte[n++] = $i }
END {
  row = int((M * 3 + 3) / 4) * 4
  for (y = Y0; y <= Y1; y++) for (x = X0; x <= X1; x++) {
    o = y * row + x * 3; hi = byte[o]; lo = byte[o]
    for (k = 1; k < 3; k++) { if (byte[o + k] > hi) hi = byte[o + k]; if (byte[o + k] < lo) lo = byte[o + k] }
    chroma[y * M + x] = hi - lo
  }
  header(M)
  for (y = 0; y < M; y++) {
    line = ""
    for (x = 0; x < M; x++) {
      c = (x < X0 || x > X1 || y < Y0 || y > Y1) ? 0 : chroma[y * M + x]
      if (c < LO) { line = line "00000000"; continue }
      best = -1
      for (dy = -3; dy <= 3; dy++) for (dx = -3; dx <= 3; dx++) {
        if (x + dx < X0 || x + dx > X1 || y + dy < Y0 || y + dy > Y1) continue
        q = (y + dy) * M + (x + dx)
        if (chroma[q] > best) { best = chroma[q]; bx = x + dx; by = y + dy }
      }
      a = (c >= HI) ? 255 : int((c - LO) * 255 / (HI - LO) + 0.5)
      if (best < HI || a == 0) { line = line "00000000"; continue }
      if (a == 255) { bx = x; by = y }
      o = by * row + bx * 3
      line = line sprintf("%02x%02x%02x%02x", byte[o], byte[o + 1], byte[o + 2], a)
    }
    printf "%s", line
  }
}
AWK

# the frame at N px, its taller side the share $2 of N, written to $3
render() {
  n=$1
  # shellcheck disable=SC2086
  set -- "$1" "$2" "$3" $frame_box
  m=$(awk -v N="$n" -v F="$2" -v T="$5" -v B="$7" 'BEGIN { printf "%d", N * F / (B - T) * 512 + 0.5 }')
  sips -z "$m" "$m" "$here/stride-icon.png" --out "$work/scaled.png" >/dev/null
  sips -s format bmp "$work/scaled.png" --out "$work/scaled.bmp" >/dev/null
  off=$(od -An -tu4 -j10 -N4 "$work/scaled.bmp" | tr -d ' ')
  geometry=$(awk -v N="$n" -v M="$m" -v L="$4" -v T="$5" -v R="$6" -v B="$7" -v RAD="$frame_radius" -v I="$frame_inset" 'BEGIN {
    k = M / 512; ox = int(N / 2 - (L + R) / 2 * k + 0.5); oy = int(N / 2 - (T + B) / 2 * k + 0.5)
    printf "%d %d %.4f %.4f %.4f %.4f %.4f", ox, oy, ox + (L + I) * k, ox + (R - I) * k, oy + (T + I) * k, oy + (B - I) * k, (RAD - I) * k }')
  # shellcheck disable=SC2086
  set -- "$3" $geometry
  od -An -tu1 -v -j"$off" "$work/scaled.bmp" |
    awk -v N="$n" -v M="$m" -v OX="$2" -v OY="$3" -v X0="$4" -v X1="$5" -v Y0="$6" -v Y1="$7" -v R="$8" -f "$work/bmp.awk" -f "$work/mask.awk" |
    xxd -r -p > "$work/masked.bmp"
  sips -s format png "$work/masked.bmp" --out "$1" >/dev/null
}

# the splash's mark at the master's own size, written to $1
mark() {
  sips -s format bmp "$here/stride-icon.png" --out "$work/master.bmp" >/dev/null
  off=$(od -An -tu4 -j10 -N4 "$work/master.bmp" | tr -d ' ')
  m=$(sips -g pixelWidth "$here/stride-icon.png" | awk '/pixelWidth/ { print $2 }')
  # shellcheck disable=SC2086
  set -- "$1" $mark_box
  od -An -tu1 -v -j"$off" "$work/master.bmp" |
    awk -v M="$m" -v X0="$2" -v Y0="$3" -v X1="$4" -v Y1="$5" -v LO="$mark_low" -v HI="$mark_high" -f "$work/bmp.awk" -f "$work/mark.awk" |
    xxd -r -p > "$work/mark.bmp"
  sips -s format png "$work/mark.bmp" --out "$1" >/dev/null
}

# the macOS iconset, each size rendered at that size, into the folder given
iconset() {
  mkdir -p "$1"
  for p in $iconset_points; do
    for scale in 1 2; do
      s=$((p * scale))
      [ -s "$work/mac-$s.png" ] || render "$s" "$share_macos" "$work/mac-$s.png"
      if [ "$scale" = 1 ]; then name="icon_${p}x${p}.png"; else name="icon_${p}x${p}@2x.png"; fi
      cp "$work/mac-$s.png" "$1/$name"
    done
  done
}

# one byte per call, as an octal escape, which every printf reads
byte() { printf "\\$(printf '%03o' "$(($1 & 255))")"; }
u16() { byte "$1"; byte "$(($1 >> 8))"; }
u32() { u16 "$(($1 & 65535))"; u16 "$(($1 >> 16))"; }

# the linux and windows icons and the splash's mark, rendered into the
# folder given
build() {
  render 256 "$share_linux" "$1/stride-icon-256.png"
  count=0
  for s in $ico_sizes; do
    render "$s" "$share_windows" "$1/win-$s.png"
    count=$((count + 1))
  done
  {
    u16 0
    u16 1
    u16 "$count"
    offset=$((6 + 16 * count))
    for s in $ico_sizes; do
      len=$(wc -c < "$1/win-$s.png" | tr -d ' ')
      byte "$((s % 256))"
      byte "$((s % 256))"
      byte 0
      byte 0
      u16 1
      u16 32
      u32 "$len"
      u32 "$offset"
      offset=$((offset + len))
    done
    for s in $ico_sizes; do cat "$1/win-$s.png"; done
  } > "$1/stride.ico"
  mark "$1/splash-mark.png"
}

# the unsigned little-endian integer of $3 bytes at offset $2 in file $1
le() {
  od -An -tu1 -j "$2" -N "$3" "$1" | awk '{ for (i = NF; i >= 1; i--) v = v * 256 + $i } END { print v + 0 }'
}

# the ICO's images, by position, into $2/entry-N.png
unpack_ico() {
  n=$(le "$1" 4 2)
  i=0
  while [ "$i" -lt "$n" ]; do
    e=$((6 + 16 * i))
    tail -c +$(($(le "$1" $((e + 12)) 4) + 1)) "$1" | head -c "$(le "$1" $((e + 8)) 4)" > "$2/entry-$i.png"
    i=$((i + 1))
  done
  echo "$n"
}

# whether two PNGs show the same pixels: decoded to BMP, byte for byte, or,
# where a different build of sips scales differently, a mean byte
# difference of at most 0.5 with at most 0.1% of bytes off by more than
# 32. A frame moved by 4 master px, at any size here, differs by more.
same_pixels() {
  sips -s format bmp "$1" --out "$work/a.bmp" >/dev/null
  sips -s format bmp "$2" --out "$work/b.bmp" >/dev/null
  cmp -s "$work/a.bmp" "$work/b.bmp" && return 0
  sa=$(wc -c < "$work/a.bmp" | tr -d ' ')
  sb=$(wc -c < "$work/b.bmp" | tr -d ' ')
  [ "$sa" = "$sb" ] || { echo "make-icons: $3 is ${sb} bytes decoded, the regenerated one $sa" >&2; return 1; }
  cmp -l "$work/a.bmp" "$work/b.bmp" | awk -v n="$sa" -v what="$3" '
    function oct(s,  v, i) { v = 0; for (i = 1; i <= length(s); i++) v = v * 8 + substr(s, i, 1); return v }
    { d = oct($2) - oct($3); if (d < 0) d = -d; sum += d; if (d > 32) big++ }
    END {
      mean = sum / n; frac = big / n
      if (mean > 0.5 || frac > 0.001) { printf "make-icons: %s differs from its regeneration (mean %.3f, %.3f%% of bytes off by more than 32)\n", what, mean, frac * 100 > "/dev/stderr"; exit 1 }
    }'
}

# whether two PNGs show exactly the same pixels, decoded to BMP: for an
# image no scaler touched, where any difference is an edit
identical_pixels() {
  sips -s format bmp "$1" --out "$work/a.bmp" >/dev/null
  sips -s format bmp "$2" --out "$work/b.bmp" >/dev/null
  cmp -s "$work/a.bmp" "$work/b.bmp" || { echo "make-icons: $3 differs from its regeneration" >&2; return 1; }
}

# whether a PNG's partly transparent pixels are no lighter than the opaque
# pixels within 3 px of them, beyond 16 levels of mean RGB: a light halo
# outside a darker edge, from scaling colour and alpha apart, fails. It
# holds an icon whose frame is at least a pixel wide; below 48 px the
# frame is narrower, and its own edge pixels are the lightest around
no_light_fringe() {
  sips -s format bmp "$1" --out "$work/f.bmp" >/dev/null
  w=$(le "$work/f.bmp" 18 4)
  off=$(le "$work/f.bmp" 10 4)
  [ "$(le "$work/f.bmp" 28 2)" = 32 ] || { echo "make-icons: $2 decodes without alpha" >&2; return 1; }
  od -An -tu1 -v -j"$off" "$work/f.bmp" | awk -v W="$w" -v what="$2" '
    { for (i = 1; i <= NF; i++) { k = n % 4; p = int(n / 4); if (k < 3) s[p] += $i; else a[p] = $i; n++ } }
    END {
      for (p in a) {
        if (a[p] == 0 || a[p] == 255) continue
        x = p % W; y = int(p / W); lum = s[p] / 3; best = -1
        for (dy = -3; dy <= 3; dy++) for (dx = -3; dx <= 3; dx++) {
          q = (y + dy) * W + (x + dx)
          if (x + dx < 0 || x + dx >= W || !(q in a) || a[q] != 255) continue
          if (s[q] / 3 > best) best = s[q] / 3
        }
        if ((best >= 0 && lum > best + 16) || (best < 0 && lum > 48)) { bad++; if (bad <= 3) printf "make-icons: %s has a light edge pixel at %d,%d\n", what, x, y > "/dev/stderr" }
      }
      if (bad) { printf "make-icons: %s has %d edge pixels lighter than the edge they border\n", what, bad > "/dev/stderr"; exit 1 }
    }'
}

# one folder's Lucide icons, each rendered from its SVG with a white stroke
# by a headless Chrome at the folder's size, square on a transparent page,
# into that folder; a render that writes nothing is tried twice more
lucide() {
  dir="$1"; px="$2"
  chrome="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
  [ -x "$chrome" ] || { echo "make-icons: --lucide needs Google Chrome; set CHROME to its binary" >&2; exit 1; }
  command -v perl >/dev/null || { echo "make-icons: --lucide needs perl, for the render's time limit" >&2; exit 1; }
  for n in $(names_in "$dir"); do
    sed -e 's/stroke="currentColor"/stroke="#ffffff"/' -e "s/width=\"24\"/width=\"$px\"/" -e "s/height=\"24\"/height=\"$px\"/" "$dir/$n.svg" > "$work/$n.svg"
    printf '<!doctype html><html><head><style>html,body{margin:0;padding:0;background:transparent;overflow:hidden}img{display:block;width:%spx;height:%spx}</style></head><body><img src="%s.svg"></body></html>' "$px" "$px" "$n" > "$work/$n.html"
    for _ in 1 2 3; do
      rm -f "$work/$n.png"
      perl -e 'alarm 90; exec @ARGV' "$chrome" --headless=new --disable-gpu --user-data-dir="$work/profile" --hide-scrollbars \
        --force-device-scale-factor=1 --default-background-color=00000000 --window-size="$px,$px" \
        --screenshot="$work/$n.png" "file://$work/$n.html" >/dev/null 2>&1 || true
      [ -s "$work/$n.png" ] && break
    done
    [ -s "$work/$n.png" ] || { echo "make-icons: Chrome rendered no img/$dir/$n.png" >&2; exit 1; }
    cp "$work/$n.png" "$dir/$n.png"
  done
  # the pins: every line but this folder's icons' as it stands, then each
  # icon's SVG and PNG by name
  {
    grep -v "  $dir/" stride-icons.sha256 || true
    for n in $(names_in "$dir"); do shasum -a 256 "$dir/$n.svg" "$dir/$n.png"; done
  } > "$work/pins"
  cp "$work/pins" stride-icons.sha256
}

# the hash the pin holds for a file under img/, by its name; the SVG is
# text, hashed with carriage returns dropped as a windows checkout writes
# them, the PNG as it is
pinned_as() {
  tr -d '\r' < stride-icons.sha256 | awk -v f="$1" '$2 == f { print $1 }'
}
hash_of() {
  case "$1" in
    *.svg) tr -d '\r' < "$1" | shasum -a 256 | cut -d' ' -f1 ;;
    *) shasum -a 256 "$1" | cut -d' ' -f1 ;;
  esac
}

# whether a Lucide icon is its folder's size square, every pixel it shows
# pure white (the window's tint is its only colour), and at least a twelfth
# of its square visible
lucide_shape() {
  px="$2"
  sips -s format bmp "$1" --out "$work/w.bmp" >/dev/null
  [ "$(le "$work/w.bmp" 18 4)" = "$px" ] && [ "$(le "$work/w.bmp" 22 4 | awk -v p="$px" '{ v = $1; if (v > 2147483647) v -= 4294967296; print (v == p || v == -p) ? "ok" : v }')" = ok ] ||
    { echo "make-icons: $1 is not $px px square" >&2; return 1; }
  [ "$(le "$work/w.bmp" 28 2)" = 32 ] || { echo "make-icons: $1 decodes without alpha" >&2; return 1; }
  od -An -tu1 -v -j"$(le "$work/w.bmp" 10 4)" "$work/w.bmp" | awk -v what="$1" -v least="$((px * px / 12))" '
    { for (i = 1; i <= NF; i++) { k = n % 4; v[k] = $i; if (k == 3 && v[3] > 0) { seen++; if (v[0] != 255 || v[1] != 255 || v[2] != 255) tinted++ } n++ } }
    END {
      if (tinted) { printf "make-icons: %s has %d visible pixels that are not pure white\n", what, tinted > "/dev/stderr"; exit 1 }
      if (seen < least) { printf "make-icons: %s shows only %d pixels\n", what, seen + 0 > "/dev/stderr"; exit 1 }
    }'
}

case "${1:-}" in
  --iconset)
    iconset "${2:?the folder to render the macOS iconset into}"
    ;;
  --lucide)
    # every folder, or the one named
    for set in $lucide_sets; do
      dir="${set%%:*}"
      [ -z "${2:-}" ] || [ "$2" = "$dir" ] || continue
      lucide "$dir" "${set##*:}"
      echo "make-icons: rendered and pinned img/$dir/ ($(names_in "$dir"))"
    done
    ;;
  --check)
    mkdir -p "$work/new" "$work/old"
    build "$work/new"
    same_pixels "$work/new/stride-icon-256.png" stride-icon-256.png img/stride-icon-256.png
    n=$(unpack_ico stride.ico "$work/old")
    # shellcheck disable=SC2086
    set -- $ico_sizes
    [ "$n" = "$#" ] || { echo "make-icons: img/stride.ico holds $n images, not the $# of $ico_sizes" >&2; exit 1; }
    i=0
    for s in $ico_sizes; do
      same_pixels "$work/new/win-$s.png" "$work/old/entry-$i.png" "img/stride.ico's $s px image"
      [ "$s" -lt 48 ] || no_light_fringe "$work/old/entry-$i.png" "img/stride.ico's $s px image"
      i=$((i + 1))
    done
    no_light_fringe stride-icon-256.png img/stride-icon-256.png
    iconset "$work/iconset"
    for f in "$work"/iconset/*.png; do
      w=$(sips -g pixelWidth "$f" | awk '/pixelWidth/ { print $2 }')
      [ "$w" -lt 48 ] || no_light_fringe "$f" "the macOS iconset's ${f##*/}"
    done
    identical_pixels "$work/new/splash-mark.png" splash-mark.png img/splash-mark.png
    no_light_fringe splash-mark.png img/splash-mark.png
    for set in $lucide_sets; do
      dir="${set%%:*}"
      for n in $(names_in "$dir"); do
        for f in "$dir/$n.svg" "$dir/$n.png"; do
          [ -s "$f" ] || { echo "make-icons: img/$f is missing" >&2; exit 1; }
          want=$(pinned_as "$f")
          [ -n "$want" ] || { echo "make-icons: img/stride-icons.sha256 pins no hash for $f; run make-icons.sh --lucide $dir" >&2; exit 1; }
          [ "$(hash_of "$f")" = "$want" ] || { echo "make-icons: img/$f is not the $n icon make-icons.sh --lucide rendered and pinned" >&2; exit 1; }
        done
        lucide_shape "$dir/$n.png" "${set##*:}"
      done
    done
    echo "make-icons: every icon and the splash's mark are the master's by their recorded transforms, with no light fringe, and every Lucide icon is white on transparent at its folder's size ($lucide_sets)"
    ;;
  "")
    build "$work"
    cp "$work/stride-icon-256.png" stride-icon-256.png
    cp "$work/stride.ico" stride.ico
    cp "$work/splash-mark.png" splash-mark.png
    {
      shasum -a 256 stride-icon.png make-icons.sh stride.ico stride-icon-256.png splash-mark.png
      grep '  weather/\|  icons/' stride-icons.sha256 || true
    } > "$work/pins"
    cp "$work/pins" stride-icons.sha256
    echo "make-icons: wrote img/stride.ico ($ico_sizes), img/stride-icon-256.png, img/splash-mark.png and img/stride-icons.sha256, keeping the Lucide icons' pins"
    ;;
  *)
    echo "usage: make-icons.sh [--iconset <folder> | --lucide [weather|icons] | --check]" >&2
    exit 2
    ;;
esac
