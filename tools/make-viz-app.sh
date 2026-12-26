#!/usr/bin/env sh
# Builds the viz window as a real macOS app under $VIZ_APP_DIR (default
# ~/Applications), launchable from Launchpad/Spotlight/Dock like anything
# else. The bundle carries its own binary (no roc needed at launch), the
# stride command from the same build as Contents/MacOS/stride, the coach
# panel's helper (term/, ADR 0027) built for the window's own target, its
# architecture and oldest macOS, as Contents/MacOS/stride-term, and the
# stride plugin of the same checkout, the coach's instructions, as
# Contents/Resources/plugin; the stride logo becomes the icon. STRIDE_CLI
# names a stride binary already built, which the release sets to its own
# CLI asset; without it the command is built here on the same compiler.
# The helper is always built here, with ZIG (default `zig`), which must be
# the release term/build.zig.zon pins. ROC_OPT is roc's --opt, `dev` unless
# named: the release sets `speed`, which takes minutes where `dev` takes
# seconds and draws the map several times faster.
#
# The launcher puts the bundle's command and helper first on the PATH and
# widens the rest: a GUI app inherits launchd's minimal PATH, and the board
# runs `stride` for the CP fit, `stride-term` for the coach panel and `sh`
# for the zone offset. It replaces ~/.stride/plugin with the bundle's
# plugin, which the window hands the coach's agent. It also passes the
# athlete's directory, the window's read-write grant, which cannot be
# written into the source because it sits under a home resolved at launch,
# and the home itself as the launch directory a capture's status row names
# its file under.
set -euo pipefail
cd "$(dirname "$0")/.."

# sips, iconutil and .app bundles are macOS-only — say so instead of failing
# three commands deep with a cryptic missing-tool error
[ "$(uname)" = Darwin ] || { echo "make-viz-app: macOS only (needs sips/iconutil and an .app bundle target)" >&2; exit 1; }

WORK=$(mktemp -d /tmp/stride-viz-app.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

ROC_VIZ="${ROC_VIZ:-roc}"
APP_DIR="${VIZ_APP_DIR:-$HOME/Applications}"
mkdir -p "$APP_DIR"
APP="$APP_DIR/Stride.app"
C="$APP/Contents"

echo "building the viz binary ($ROC_VIZ)..."
# through roc-viz.sh for the same reason every CI viz job is: the wrapper
# carries roc's exit code
ROC="$ROC_VIZ" sh tools/roc-viz.sh build src/viz/main.roc --output="$WORK/stride-viz" --opt="${ROC_OPT:-dev}"

mkdir -p "$C/MacOS" "$C/Resources"
cp "$WORK/stride-viz" "$C/MacOS/stride-viz"

# the command is copied as built, never re-signed, so the bundle's copy is
# the release's CLI asset byte for byte
if [ -n "${STRIDE_CLI:-}" ]; then
  [ -s "$STRIDE_CLI" ] || { echo "make-viz-app: STRIDE_CLI names no binary: $STRIDE_CLI" >&2; exit 1; }
  cp "$STRIDE_CLI" "$C/MacOS/stride"
else
  echo "building the stride command ($ROC_VIZ)..."
  "$ROC_VIZ" build src/cli/main.roc --output="$WORK/stride" --opt="${ROC_OPT:-dev}"
  cp "$WORK/stride" "$C/MacOS/stride"
fi
chmod +x "$C/MacOS/stride"

# the coach panel's helper, for the window's own target: its architecture
# and the oldest macOS it runs on, as its Mach-O header names them, with the
# CPU features every Mac of that architecture has rather than this
# machine's. It is copied as built and never re-signed, like the command:
# Zig's linker signs an arm64 build ad hoc, which is what an arm64 Mac needs
# to run it.
ZIG="${ZIG:-zig}"
zig_want=$(sh tools/zig-release.sh)
zig_got=$("$ZIG" version 2>/dev/null || echo none)
[ "$zig_got" = "$zig_want" ] ||
  { echo "make-viz-app: stride-term builds with Zig $zig_want (term/build.zig.zon), and $ZIG is $zig_got; set ZIG to a Zig $zig_want" >&2; exit 1; }
viz_arch=$(lipo -archs "$C/MacOS/stride-viz")
viz_minos=$(otool -l "$C/MacOS/stride-viz" | awk '$1 == "cmd" { b = ($2 == "LC_BUILD_VERSION") } b && $1 == "minos" { print $2; exit }')
case "$viz_arch" in
  arm64) zig_target="aarch64-macos.$viz_minos" ;;
  x86_64) zig_target="x86_64-macos.$viz_minos" ;;
  *) echo "make-viz-app: the window is built for '$viz_arch', which no stride-term target matches" >&2; exit 1 ;;
esac
minos_ok=$(printf '%s\n' "$viz_minos" | grep -E '^[0-9]+\.[0-9]+(\.[0-9]+)?$' || true)
[ -n "$minos_ok" ] ||
  { echo "make-viz-app: the window's header names no minimum macOS ('$viz_minos')" >&2; exit 1; }
echo "building stride-term for $zig_target ($ZIG)..."
(cd term && "$ZIG" build -Doptimize=ReleaseFast -Dtarget="$zig_target" --prefix "$WORK/term")
cp "$WORK/term/bin/stride-term" "$C/MacOS/stride-term"
chmod +x "$C/MacOS/stride-term"

cat > "$C/MacOS/launcher" <<'SH'
#!/bin/sh
# step: locate
here="$(cd "$(dirname "$0")" && pwd)"
assets="$here/../Resources"
# step: path
# the window runs `stride` for the CP fit and `stride-term` for the coach
# panel, found on the PATH: the command and the helper in this bundle come
# first, so the window runs its own build's. A GUI app inherits launchd's
# minimal PATH, so the usual install folders follow, for `sh`, which the
# zone offset runs, and for the coach's agent
PATH="$here:$HOME/.local/bin:/usr/local/bin:/opt/homebrew/bin:$PATH"
export PATH
# step: log
log="$HOME/.stride/seed.log"
# step: seed-img
# the splash's mark, the coach panel's emoji atlas and every icon the
# window draws (the weather's in img's weather folder, the rest in its
# icons folder) render from ~/.stride/img; seed it from the copies
# shipped with the app, copying any that are missing or differ in size, so
# a copy cut short is repaired on the next launch
if [ -d "$assets/img" ]; then
  if mkdir -p "$HOME/.stride/img/weather" "$HOME/.stride/img/icons" 2>/dev/null; then
    for f in "$assets"/img/*.png "$assets"/img/weather/*.png "$assets"/img/icons/*.png; do
      [ -e "$f" ] || continue
      dst="$HOME/.stride/img/${f#"$assets"/img/}"
      if [ ! -e "$dst" ] || [ "$(wc -c < "$f")" != "$(wc -c < "$dst")" ]; then
        cp "$f" "$dst" 2>>"$log" || echo "$(date): could not write $dst" >> "$log"
      fi
    done
  else
    echo "$(date): could not create $HOME/.stride/img - the splash and every icon will show their words alone" >> "$log" 2>/dev/null || true
  fi
fi
# step: seed-plugin
# the coach's instructions: the stride skill and the plugin manifests of
# this release, which the window hands the coach's agent from
# ~/.stride/plugin. The copy is replaced whole at every launch, so it is
# always this release's and keeps no file an older release left
if [ -d "$assets/plugin" ]; then
  rm -rf "$HOME/.stride/plugin.new"
  if mkdir -p "$HOME/.stride" 2>/dev/null && cp -R "$assets/plugin" "$HOME/.stride/plugin.new" 2>>"$log"; then
    rm -rf "$HOME/.stride/plugin"
    mv "$HOME/.stride/plugin.new" "$HOME/.stride/plugin" 2>>"$log" || echo "$(date): could not write $HOME/.stride/plugin" >> "$log"
  else
    echo "$(date): could not copy the stride plugin to $HOME/.stride/plugin" >> "$log" 2>/dev/null || true
  fi
fi
# step: home
cd "$HOME"
# step: start
# the athlete's directory first: it is the window's read-write grant, which
# a home resolved at launch cannot be written into the source it is
# declared in; then the home, the launch directory a capture's status row
# names its file under; then the lift demo library this package carries,
# by its full path, which the window reads in place
exec "$here/stride-viz" "$HOME/.stride" "$HOME" "--demo=$(cd "$assets/demo/data" 2>/dev/null && pwd)"
SH
chmod +x "$C/MacOS/launcher" "$C/MacOS/stride-viz"

# release-please maintains this marker; a second number would drift
VERSION=$(sed -n 's/^version = "stride \(.*\)".*/\1/p' src/cli/main.roc | head -1)
[ -n "$VERSION" ] || VERSION="0.0.0-dev"

# NSSupportsAutomaticGraphicsSwitching: on a Mac with two GPUs, an OpenGL app
# without it holds the discrete GPU on for as long as it runs; with it the
# window can stay on the integrated one
cat > "$C/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Stride</string>
  <key>CFBundleDisplayName</key><string>Stride</string>
  <key>CFBundleIdentifier</key><string>com.eschizoid.stride.app</string>
  <key>CFBundleVersion</key><string>__VERSION__</string>
  <key>CFBundleShortVersionString</key><string>__VERSION__</string>
  <key>CFBundleExecutable</key><string>launcher</string>
  <key>CFBundleIconFile</key><string>stride</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
</dict></plist>
PLIST
sed -i '' "s/__VERSION__/$VERSION/g" "$C/Info.plist"

# icon: the symbol badge, not the banner - a wordmark does not survive 16px.
# img/make-icons.sh renders each iconset size from the master at that size,
# the gradient frame alone on Apple's 824/1024 tile, masked just inside the
# frame's edge; scaling an already-masked image would blur that edge again
ICONSET="$WORK/stride.iconset"
sh img/make-icons.sh --iconset "$ICONSET"
iconutil -c icns "$ICONSET" -o "$C/Resources/stride.icns"

# the window draws in the faces compiled into it; the bundle carries
# assets/fonts as it stands, those faces beside their licences, the weather
# icons', the CLDR zone table's and the coach panel's emoji's
mkdir -p "$C/Resources/fonts"
cp assets/fonts/*.ttf assets/fonts/*.txt "$C/Resources/fonts/" 2>/dev/null || true
# the splash's mark, the coach panel's emoji atlas and every icon the
# window draws, carried for the launcher to seed, and seeded on this
# machine for a repo-less launch, the weather's in img's weather folder and
# the rest in its icons folder
mkdir -p "$C/Resources/img/weather" "$C/Resources/img/icons" "$HOME/.stride/img/weather" "$HOME/.stride/img/icons"
cp img/splash-mark.png img/emoji.png "$C/Resources/img/" 2>/dev/null || true
cp img/weather/*.png "$C/Resources/img/weather/" 2>/dev/null || true
cp img/icons/*.png "$C/Resources/img/icons/" 2>/dev/null || true
cp img/splash-mark.png img/emoji.png "$HOME/.stride/img/" 2>/dev/null || true
cp img/weather/*.png "$HOME/.stride/img/weather/" 2>/dev/null || true
cp img/icons/*.png "$HOME/.stride/img/icons/" 2>/dev/null || true

# the coach's instructions of this release, the stride skill and the three
# plugin manifests, carried for the launcher to seed into ~/.stride/plugin;
# the folder is written afresh, so a bundle rebuilt in place keeps no file
# an older checkout had
rm -rf "$C/Resources/plugin"
for f in .claude-plugin/plugin.json .codex-plugin/plugin.json .antigravity-plugin/plugin.json $(find skills/stride -type f); do
  mkdir -p "$C/Resources/plugin/$(dirname "$f")"
  cp "$f" "$C/Resources/plugin/$f"
done

# the lift demo library (tools/demo-library.sh) and its licences, written
# afresh for the same reason
rm -rf "$C/Resources/demo"
cp -R assets/demo "$C/Resources/demo"

# Apple Silicon refuses to exec an unsigned arm64 Mach-O, quarantine cleared
# or not. Ad-hoc needs no Developer ID; the launcher is a script and needs
# no signature.
if command -v codesign >/dev/null 2>&1; then
  codesign --force --sign - "$C/MacOS/stride-viz" 2>/dev/null || echo "warning: could not ad-hoc sign the binary"
fi

# clear any quarantine flag (absent on a local build, harmless either way)
# and bump mtime so Launch Services re-reads the bundle
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
touch "$APP"
echo "installed: $APP"
echo "launch it from Launchpad/Spotlight as 'Stride'"
if [ -d "$APP_DIR/Stride Form Board.app" ]; then
  echo "note: the old 'Stride Form Board.app' is still in $APP_DIR - delete it to keep one entry in Launchpad"
fi
