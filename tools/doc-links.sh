#!/usr/bin/env sh
# doc-links: every repo path and ADR number the agent-facing docs name must exist.
#
# AGENTS.md points rather than restates, so a pointer that dangles leaves a rule with no
# statement anywhere. This reads AGENTS.md, the coaching skill (skills/stride/SKILL.md
# and the reference files beside it) and docs/*.md, and resolves three kinds of
# reference:
#   1. a repo path starting with docs/, tools/, schemas/, src/, tests/, skills/, img/,
#      term/ or .github/ (a file or a directory), read from the repo root;
#   2. a markdown link target `](path)`, read relative to the linking file's folder;
#   3. `ADR NNNN`, which must match one docs/adr/NNNN-*.md file.
# Skipped as repo paths: one followed by `*`, `<`, `{` or `$` (a pattern or a
# placeholder); one glued to a preceding `/`, `.`, `~` or word character (part of a URL,
# a home path or another path); and one opening a markdown link, which rule 2 reads
# relative to its file. A path git ignores is a build output and resolves without
# existing. Trailing `.`, `,`, `:` and `;` are sentence punctuation and are stripped.
#
# Fails naming file, line and target. The extractor proves it can refute before the
# real run (a self-test on a fabricated line), and a run that resolves no reference at
# all fails, so an extractor that stops matching cannot pass by reading nothing.
# Pins: none; a reference either resolves or names its file and line. Reads the tree
# only: no binary, no database, no network. POSIX sh and awk, byte-wise.
set -u
LC_ALL=C
export LC_ALL
cd "$(dirname "$0")/.." || exit 2

FILES="AGENTS.md skills/stride/SKILL.md skills/stride/references/*.md docs/*.md"

# prints `file<TAB>line<TAB>kind<TAB>target` for every reference in the named files. The
# files are read as logical lines (tools/md-lines.awk), a paragraph or list item as one
# line whatever its wrapping, so an `ADR NNNN` split across two source lines is still
# one reference; line is where its paragraph starts.
extract() {
  awk -f tools/md-lines.awk "$@" > "$TMP/logical" || return 2
  awk '
    function emit(kind, t) { printf "%s\t%d\t%s\t%s\n", f, ln, kind, t }
    {
      i = index($0, "\t"); f = substr($0, 1, i - 1); r = substr($0, i + 1)
      i = index(r, "\t"); ln = substr(r, 1, i - 1)
      s = substr(r, i + 1)
      # 1. repo paths
      rest = s; off = 0
      while (match(rest, /(docs|tools|schemas|src|tests|skills|img|term|\.github)\/[A-Za-z0-9_.\/-]*/)) {
        start = off + RSTART; len = RLENGTH
        prev = (start > 1) ? substr(s, start - 1, 1) : ""
        next_c = substr(s, start + len, 1)
        tok = substr(s, start, len)
        off = start + len - 1
        rest = substr(s, off + 1)
        if (prev ~ /[A-Za-z0-9_\/.~-]/) continue
        if (start > 2 && substr(s, start - 2, 2) == "](") continue
        if (next_c ~ /[*<{$]/) continue
        sub(/[.,:;]+$/, "", tok)
        emit("path", tok)
      }
      # 2. markdown link targets
      rest = s
      while (match(rest, /\]\([^) ]+\)/)) {
        tok = substr(rest, RSTART + 2, RLENGTH - 3)
        rest = substr(rest, RSTART + RLENGTH)
        if (tok ~ /^(https?:|mailto:|#)/) continue
        sub(/#.*$/, "", tok)
        if (tok != "") emit("link", tok)
      }
      # 3. ADR numbers
      rest = s
      while (match(rest, /ADR [0-9][0-9][0-9][0-9]/)) {
        emit("adr", substr(rest, RSTART + 4, 4))
        rest = substr(rest, RSTART + RLENGTH)
      }
    }
  ' "$TMP/logical"
}

# resolves extract's output; prints each miss and returns the miss count's truth
judge() {
  _miss=0
  _seen=0
  while IFS="$(printf '\t')" read -r _f _l _k _t; do
    _seen=$((_seen + 1))
    case "$_k" in
      path) { [ -e "$_t" ] || git check-ignore -q "$_t"; } && continue ;;
      link) [ -e "$(dirname "$_f")/$_t" ] && continue ;;
      adr)  set -- docs/adr/"$_t"-*.md; [ -e "$1" ] && continue ;;
    esac
    echo "doc-links: $_f:$_l names $_k '$_t', which does not exist" >&2
    _miss=$((_miss + 1))
  done
  echo "$_seen $_miss"
}

TMP=$(mktemp -d) || exit 2
trap 'rm -rf "$TMP"' EXIT

# self-test: one line holding a missing path, a missing link, a missing ADR, and one of
# each that exists; exactly the three missing ones must be reported, and the skips must
# not count.
cat > "$TMP/probe.md" <<'EOF'
`tools/no-such-gate.sh` and [x](no-such-page.md) and ADR 9999; `tools/doc-links.sh`, ADR 0000, `src/viz/*.roc`, https://example.com/tools/nope.sh, ~/.cache/src/nope
EOF
extract "$TMP/probe.md" > "$TMP/probe.refs"
probe=$(judge < "$TMP/probe.refs" 2>/dev/null)
if [ "$probe" != "5 3" ]; then
  echo "doc-links: SELF-TEST FAILED — expected 5 references with 3 missing, got '$probe'" >&2
  exit 3
fi

# shellcheck disable=SC2086  # FILES is a glob list on purpose
for f in $FILES; do
  [ -r "$f" ] || { echo "doc-links: cannot read $f" >&2; exit 2; }
done
# shellcheck disable=SC2086
extract $FILES > "$TMP/refs"
result=$(judge < "$TMP/refs")
seen=${result% *}
miss=${result#* }
if [ "$seen" = "0" ]; then
  echo "doc-links: read no reference at all — the extractor stopped matching" >&2
  exit 4
fi
if [ "$miss" != "0" ]; then
  echo "doc-links: $miss of $seen references do not resolve" >&2
  exit 1
fi
echo "doc-links: all $seen references resolve"
