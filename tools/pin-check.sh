#!/usr/bin/env sh
# The compiler pin has ONE definition: the `roc-release` input's default in the
# `setup-roc` composite action, a roc-lang/roc release tag (tools/roc-release.sh
# reads it). Every workflow job takes the compiler through that action and runs
# it as the bare `roc` the action puts on the PATH; the justfile's local viz
# default names the same release; roc-ray names no compiler, so the viz app
# header carries none.
#
# What this refuses, file by file:
#   every YAML file under .github and every action.yml in the repo: a
#     `nightly-` token anywhere, comments included, and the word `nightly` on
#     any line that is not a comment;
#   the setup-roc action: a step other than `uses: roc-lang/setup-roc@<sha>`, a
#     `run:` step, any line naming `version` other than the exact
#     `version: ${{ inputs.roc-release }}` once per setup-roc step, and a
#     setup-roc step without `cache: false`;
#   every other workflow and action: `roc-lang` anywhere (a download from the
#     compiler's own repositories, or setup-roc called directly), a `uses:`
#     naming roc other than ./.github/actions/setup-roc, an input that picks a
#     compiler (`roc-release`, `nightly-tag`, in any case or quoting), a path
#     to a roc binary or archive, `.local/share/roc`, and a ROC or ROC_VIZ
#     setting other than the bare `roc`;
#   src/viz/main.roc: a `roc:` field;
#   the justfile: a viz_pin line other than the one naming the pinned release.
# Not refused, because no text test separates it from ordinary work: a step
# that fetches an archive from a URL naming neither roc nor roc-lang, adds a
# directory to the PATH and runs what it fetched as `roc`.
# Sibling of command-claims.sh: fail-closed extraction, POSIX sh.
set -eu

action=.github/actions/setup-roc/action.yml
release=$(sh tools/roc-release.sh)
fail=0

# prints file:line:text for each line of $1 that is not a comment
code_lines() { grep -n -v '^[[:space:]]*#' "$1" | sed "s|^|$1:|"; }

refuse() { echo "pin-check: $1"; printf '%s\n' "$2"; fail=1; }

files=$( { find .github -type f \( -name '*.yml' -o -name '*.yaml' \); find . \( -path ./.git -o -path ./assets/demo \) -prune -o -type f \( -name action.yml -o -name action.yaml \) -print | sed 's|^\./||'; } | sort -u)
[ -n "$files" ] || { echo "pin-check: found no YAML under .github"; exit 4; }

for f in $files; do
  hit=$(grep -n -i 'nightly-' "$f" | sed "s|^|$f:|" || true)
  [ -z "$hit" ] || refuse "$f names a nightly tag - the pin is a release, installed by its tag:" "$hit"
  hit=$(code_lines "$f" | grep -i 'nightly' || true)
  [ -z "$hit" ] || refuse "$f asks for a nightly - the pin is a release, installed by its tag:" "$hit"
done

# ── the one action ──
uses=$(grep -c -E '^[[:space:]]*-?[[:space:]]*uses:' "$action" || true)
setup=$(grep -c -E '^[[:space:]]*-?[[:space:]]*uses: roc-lang/setup-roc@[0-9a-f]{40}[[:space:]]*$' "$action" || true)
[ "$setup" -ge 1 ] && [ "$uses" = "$setup" ] ||
  refuse "$action must consist of roc-lang/setup-roc steps pinned by commit ($setup of $uses uses: lines are)" "$(grep -n 'uses:' "$action" || true)"
hit=$(code_lines "$action" | grep -E '(^|[[:space:]-])run:' || true)
[ -z "$hit" ] || refuse "$action runs a command - it installs the compiler only through setup-roc:" "$hit"
versions=$(code_lines "$action" | grep -i 'version' || true)
wired=$(printf '%s\n' "$versions" | grep -c -E ':[[:space:]]*version: \$\{\{ inputs\.roc-release \}\}[[:space:]]*$' || true)
total=$(printf '%s\n' "$versions" | grep -c . || true)
[ "$wired" = "$setup" ] && [ "$total" = "$setup" ] ||
  refuse "$action must pass version: \${{ inputs.roc-release }} to each setup-roc step and name no other version ($wired wired, $total version lines, $setup steps):" "$versions"
caches=$(grep -c -E '^[[:space:]]*cache: false[[:space:]]*$' "$action" || true)
[ "$caches" = "$setup" ] ||
  refuse "$action must set cache: false on each setup-roc step ($caches of $setup do)" "$(grep -n 'cache' "$action" || true)"

# ── every other workflow and action ──
for f in $files; do
  [ "$f" = "$action" ] && continue
  case "$f" in .github/dependabot.yml|.github/dependabot.yaml) continue ;; esac
  hit=$(grep -n -i 'roc-lang' "$f" | sed "s|^|$f:|" || true)
  [ -z "$hit" ] || refuse "$f reaches the compiler's own repositories - the compiler comes from ./.github/actions/setup-roc:" "$hit"
  hit=$(code_lines "$f" | grep -i -E 'uses:.*roc' | grep -v -E 'uses:[[:space:]]*["'"'"']?\./\.github/actions/setup-roc["'"'"']?[[:space:]]*$' || true)
  [ -z "$hit" ] || refuse "$f uses an action naming roc other than ./.github/actions/setup-roc:" "$hit"
  hit=$(code_lines "$f" | grep -i -E 'roc-release|nightly-tag' || true)
  [ -z "$hit" ] || refuse "$f chooses its own compiler - one compiler means one release, the action's default:" "$hit"
  hit=$(code_lines "$f" | grep -i -E '[/\\]roc(\.exe)?([[:space:]"'"'"'`;|&)]|$)|\.local/share/roc|roc_nightly|roc[-_][A-Za-z0-9_.-]*\.(tar\.gz|tgz|zip)' || true)
  [ -z "$hit" ] || refuse "$f names a roc binary or archive - jobs run the bare roc the action installs:" "$hit"
  hit=$(code_lines "$f" | grep -i -E '(^|[^A-Za-z0-9_-])ROC(_VIZ)?[[:space:]]*["'"'"']?[[:space:]]*[=:]' | grep -v -E '(^|[^A-Za-z0-9_-])ROC=roc([[:space:]]|$)' || true)
  [ -z "$hit" ] || refuse "$f sets ROC or ROC_VIZ to something other than the bare roc the action installs:" "$hit"
done

headers=$(grep -cE '(^|[{,[:space:]])roc: *"' src/viz/main.roc || true)
[ "$headers" = "0" ] || refuse "src/viz/main.roc's app header names a compiler; roc-ray takes the repo pin, so delete the roc: field" ""

want="viz_pin := \`sh -c 'P=\"\$HOME/.local/share/roc/$release/roc\"; [ -x \"\$P\" ] && echo \"\$P\" || echo roc'\`"
pins=$(grep -c '^viz_pin[[:space:]]*:=' justfile || true)
if [ "$pins" != "1" ] || ! grep -qFx "$want" justfile; then
  refuse "the justfile's viz_pin must be exactly this one line, naming the pinned release:" "$want
found: $(grep -n '^viz_pin' justfile || echo none)"
fi

[ "$fail" = 0 ] || exit 1
echo "pin-check: every workflow and the justfile's viz_pin take the one compiler pin ($release), and the viz header names none"
