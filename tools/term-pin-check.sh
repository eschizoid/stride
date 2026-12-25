#!/usr/bin/env sh
# stride-term (term/) has two pins, both in term/build.zig.zon: the Zig
# release (`minimum_zig_version`, which term/build.zig holds as the exact
# version) and the ghostty commit libghostty-vt comes from (the `ghostty`
# dependency's archive URL and its hash). Every CI job takes Zig through
# the setup-zig composite action, which reads the release through
# tools/zig-release.sh. Sibling of pin-check.sh, which holds the Roc pin;
# the two pins share no file, so neither gate reads the other's.
#
# What this refuses, file by file:
#   term/build.zig.zon: a release that is not X.Y.Z; a dependency URL other
#     than one ghostty archive named by a full commit; no hash, or a hash
#     not of a ghostty package; a `.path` dependency, which builds whatever
#     sits at that path;
#   term/build.zig: a build without the exact-release check against the
#     manifest;
#   the setup-zig action: a step other than one mlugg/setup-zig pinned by
#     commit and the one `sh tools/zig-release.sh` read, a version other
#     than that read's output, and a cache left on;
#   every other workflow and action: a `uses:` naming zig other than
#     ./.github/actions/setup-zig, a download from ziglang.org, a Zig archive
#     by name, a ZIG setting other than the bare `zig`, and ghostty's
#     repository named at all;
#   every tracked file but the manifest: the ghostty commit, so no second
#     copy can drift from the first.
# POSIX sh, fail-closed extraction, like pin-check.sh.
set -eu

zon=term/build.zig.zon
build=term/build.zig
action=.github/actions/setup-zig/action.yml
fail=0

refuse() { echo "term-pin-check: $1"; printf '%s\n' "$2"; fail=1; }
code_lines() { grep -n -v '^[[:space:]]*#' "$1" | sed "s|^|$1:|"; }

release=$(sh tools/zig-release.sh)

# ── the manifest ──
urls=$(grep -c '^[[:space:]]*\.url[[:space:]]*=' "$zon" || true)
rev=$(sed -n 's|^[[:space:]]*\.url[[:space:]]*=[[:space:]]*"https://github\.com/ghostty-org/ghostty/archive/\([0-9a-f]\{40\}\)\.tar\.gz",[[:space:]]*$|\1|p' "$zon")
[ "$urls" = 1 ] && [ -n "$rev" ] ||
  refuse "$zon must fetch exactly one dependency, ghostty's archive at a full commit ($urls url lines)" "$(grep -n '\.url' "$zon" || true)"
hashes=$(grep -c '^[[:space:]]*\.hash[[:space:]]*=[[:space:]]*"ghostty-[^"]*",[[:space:]]*$' "$zon" || true)
[ "$hashes" = 1 ] || refuse "$zon must carry the ghostty package hash once ($hashes found)" "$(grep -n '\.hash' "$zon" || true)"
hit=$(grep -n '\.path[[:space:]]*=' "$zon" || true)
[ -z "$hit" ] || refuse "$zon names a dependency by path, which no pin holds:" "$hit"

guard=$(grep -c 'builtin\.zig_version_string, manifest\.minimum_zig_version' "$build" || true)
[ "$guard" -ge 1 ] && grep -q '@import("build.zig.zon")' "$build" ||
  refuse "$build must refuse a Zig other than the manifest's minimum_zig_version" ""

# ── the one action ──
uses=$(grep -c -E '^[[:space:]]*-?[[:space:]]*uses:' "$action" || true)
setup=$(grep -c -E '^[[:space:]]*-?[[:space:]]*uses: mlugg/setup-zig@[0-9a-f]{40}[[:space:]]*$' "$action" || true)
[ "$setup" = 1 ] && [ "$uses" = 1 ] ||
  refuse "$action must consist of one mlugg/setup-zig step pinned by commit ($setup of $uses uses: lines are)" "$(grep -n 'uses:' "$action" || true)"
runs=$(code_lines "$action" | grep -E '(^|[[:space:]-])run:' || true)
[ "$(printf '%s\n' "$runs" | grep -c .)" = 1 ] && printf '%s\n' "$runs" | grep -qF 'run: echo "release=$(sh tools/zig-release.sh)" >> "$GITHUB_OUTPUT"' ||
  refuse "$action may run only the read of tools/zig-release.sh:" "$runs"
versions=$(code_lines "$action" | grep -E '^[^:]*:[0-9]+:[[:space:]]*version:' || true)
[ "$(printf '%s\n' "$versions" | grep -c .)" = 1 ] && printf '%s\n' "$versions" | grep -qE ':[[:space:]]*version: \$\{\{ steps\.pin\.outputs\.release \}\}[[:space:]]*$' ||
  refuse "$action must pass version: \${{ steps.pin.outputs.release }} and no other version:" "$versions"
caches=$(grep -c -E '^[[:space:]]*use-cache: false[[:space:]]*$' "$action" || true)
[ "$caches" = 1 ] || refuse "$action must set use-cache: false" "$(grep -n 'cache' "$action" || true)"

# ── every other workflow and action ──
files=$( { find .github -type f \( -name '*.yml' -o -name '*.yaml' \); find . \( -path ./.git -o -path ./assets/demo \) -prune -o -type f \( -name action.yml -o -name action.yaml \) -print | sed 's|^\./||'; } | sort -u)
[ -n "$files" ] || { echo "term-pin-check: found no YAML under .github"; exit 4; }
for f in $files; do
  [ "$f" = "$action" ] && continue
  hit=$(code_lines "$f" | grep -i -E 'uses:.*zig' | grep -v -E 'uses:[[:space:]]*["'"'"']?\./\.github/actions/setup-zig["'"'"']?[[:space:]]*$' || true)
  [ -z "$hit" ] || refuse "$f installs Zig other than through ./.github/actions/setup-zig:" "$hit"
  hit=$(code_lines "$f" | grep -i -E 'ziglang\.org|zig-[A-Za-z0-9_.-]*\.(tar\.xz|tar\.gz|zip)' || true)
  [ -z "$hit" ] || refuse "$f fetches Zig itself - jobs run the zig the action installs:" "$hit"
  hit=$(code_lines "$f" | grep -E '(^|[^A-Za-z0-9_-])ZIG[[:space:]]*["'"'"']?[[:space:]]*[=:]' | grep -v -E '(^|[^A-Za-z0-9_-])ZIG=zig([[:space:]]|$)' || true)
  [ -z "$hit" ] || refuse "$f sets ZIG to something other than the bare zig the action installs:" "$hit"
  hit=$(grep -n -i 'ghostty-org' "$f" | sed "s|^|$f:|" || true)
  [ -z "$hit" ] || refuse "$f fetches from ghostty's repository - libghostty-vt comes from $zon alone:" "$hit"
done

# ── the commit has one home ──
copies=$(git grep -l -F "$rev" -- . ":(exclude)$zon" || true)
[ -z "$copies" ] || refuse "the ghostty commit $rev appears outside $zon:" "$copies"

[ "$fail" = 0 ] || exit 1
echo "term-pin-check: stride-term builds with Zig $release and ghostty $rev, both pinned in $zon alone, and every job installs Zig through the setup-zig action"
