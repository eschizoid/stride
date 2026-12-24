#!/usr/bin/env sh
# Check the coaching skill's documented payload shapes against schemas/v3/*.json.
#
# The skill is the coaching agent's instruction sheet: a core `SKILL.md` and the
# reference files under `references/` that it links, all read here as one text, so a
# field moved between them is still documented. An agent given an undocumented field
# does not error, it silently never uses it. Membership lives in
# `tools/skill-shapes.pins`, checked in — NOT measured from the doc, because with the
# doc as denominator, drift lowers coverage and switches the check off. Any change the
# pin sees fails the gate; updating it is the moment someone decides whether the field
# belongs in the skill. What it pins, and what it cannot see, is stated once under
# "Pin agreement" below, and nowhere else in this file.
#
# Two directions: (1) schema -> doc — every required field of a `doc`-pinned object
# must be named in that command's documentation; an object pinned `-` is held to the
# pin alone, so a change the pin sees still fails there while this check's doc side
# never runs (`--refresh` does run it, which is how a `-` becomes `doc`).
#
# (2) doc -> schema — every `{...}` literal's key set must be a SUBSET of some SINGLE
# schema object's properties, catching documentation that still promises a renamed or
# removed field. Per-key existence is NOT the rule: keys drawn from different objects
# each exist and still fail, because no single payload object has them as siblings;
# nested payloads are written as nested literals, peeled innermost-first.
#
# The two directions read DIFFERENT membership: the pin takes objects carrying both
# `properties` and `required`, direction 2 every object carrying `properties`. So a
# properties-only object would widen what direction 2 accepts without the pin moving —
# see "Pin agreement" for why none exists today.
set -eu
# Byte collation everywhere: the pin is a checked-in artifact compared line-by-line
# against a freshly sorted one, so a locale that orders differently makes the SAME
# content disagree with itself (Windows CI: every line both pinned and actual).
export LC_ALL=C
# ...and every generated stream is CR-stripped where written: Windows jq emits CRLF in
# text mode, and normalising at the source beats normalising at each comparison.
cd "$(dirname "$0")/.."
# The skill's files, in a fixed order. An unmatched glob stays literal, and awk then
# fails on the missing file, so a moved references folder stops the gate.
SK="skills/stride/SKILL.md skills/stride/references/*.md"

SCHEMAS=schemas/v3
PINS=tools/skill-shapes.pins
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

# The skill's files with hard-wrapped paragraphs folded to logical lines: a payload
# literal that wraps across source lines is one `{...}` span only after folding, and a
# line-scoped extractor finds none there. Each file's first line starts a new logical
# line, so no paragraph folds across a file boundary. A heading that names an invocation
# (`### `stride summary``) opens that command's section: every line under it, list
# items included and blank lines dropped, folds into the heading's logical line up to the
# next heading, so a command's whole payload is one line that names the command, as a
# table row is. Known limit: a folded paragraph is a big haystack where a common field
# name can be satisfied by unrelated text — a second line of defence weakening, while
# the pin still fails on any change the pin sees (see "Pin agreement").
LOGICAL="$tmp/logical.md"
awk '
  function isnew(l) {
    # A line STARTS a new logical line when it is blank, a heading, a table row, a fence,
    # or a list bullet. Everything else continues the paragraph above it — which is what
    # Markdown means by a hard wrap. Do not require leading whitespace on continuations:
    # a wrapped literal can continue on a column-0 line, and a whitespace condition never
    # joins it, leaving both directions blind while looking covered.
    return (l ~ /^[ \t]*$/) || (l ~ /^#/) || (l ~ /^\|/) || (l ~ /^```/) || (l ~ /^[ \t]*([-*+]|[0-9]+\.)[ \t]/)
  }
  FNR == 1 { sect = 0 }
  /^#/ { sect = ($0 ~ /^#+[ \t]+`stride /) }
  NR == 1 { printf "%s", $0; next }
  FNR == 1 || /^#/ || (!sect && isnew($0)) { printf "\n%s", $0; next }
  sect && /^[ \t]*$/ { next }
  { sub(/^[ \t]+/, ""); printf " %s", $0 }
  END { printf "\n" }
' $SK > "$LOGICAL"

# The command->schema join, derived from the table rather than restated.
grep '\(reads\|writes\)("' src/cli/Command.roc | while IFS= read -r line; do
  n=$(printf '%s\n' "$line" | grep -o '\(reads\|writes\)("[^"]*"' | head -1 | sed 's/.*("//;s/"$//')
  s=$(printf '%s\n' "$line" | grep -o '"[a-z_-]*\.json"' | tail -1 | tr -d '"')
  if [ -n "$n" ] && [ -n "$s" ]; then printf '%s\t%s\n' "$n" "$s"; fi
done | sort -u > "$tmp/join"

# Every required-carrying object's signature, keyed by schema + its JSON PATH — see
# "Pin agreement" for why the path is what makes the comparison total. Renaming a
# wrapper leaves the wrapped object's own property list untouched, but moves both the
# parent's list and the child's path, so the gate fails on either.
: > "$tmp/sig"
for f in "$SCHEMAS"/*.json; do
  b=$(basename "$f")
  # `paths` never emits the empty path, so the root object is added explicitly — without
  # it 33 schemas silently lose their top-level object (81 objects would read as 48).
  jq -r --arg b "$b" '
    ([paths as $p | {p: $p, o: getpath($p)}] + [{p: [], o: .}])
    | .[] | select(.o | type == "object" and has("required") and has("properties"))
    | $b + "\t" + ((.o.properties | keys | sort | join(",")))
         + "\t" + ((.o.required | sort | join(",")))
         + "\t" + (if (.p | length) == 0 then "$" else (.p | map(tostring) | join(".")) end)' \
    "$f" 2>/dev/null | tr -d '\r' >> "$tmp/sig" || true
done
sort "$tmp/sig" > "$tmp/sig.sorted"

# Every skill line documenting a command — rows AND prose (setup's literals live
# in a paragraph). A line is attributed to the LONGEST command it names, derived from
# the join: `stride week add ...` documents `week add`, not `week`. A word boundary
# cannot do this: `([^a-z0-9-]|$)` contains a SPACE, so under it `week` claims
# `week add`'s row and is satisfied by its neighbour's text.
doc_for() {
  cmd=$1
  grep -F "stride $cmd" "$LOGICAL" 2>/dev/null > "$tmp/cand" || true
  # A line naming a LONGER command documents THAT command, not this one. `week add`'s row
  # is not `week`'s. Derived from the join rather than guessed with a character class —
  # see the boundary note above.
  cut -f1 "$tmp/join" | grep "^$cmd " > "$tmp/longer" || true
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    # Redirect first, move always: `grep -v && mv` skips the mv when the filter
    # matches everything (grep exits 1), silently keeping the unfiltered text.
    grep -vF "stride $l" "$tmp/cand" > "$tmp/cand2" || true
    mv "$tmp/cand2" "$tmp/cand"
  done < "$tmp/longer"
  # Strip the invocation, a section's heading or a table row's first cell, before
  # searching: its argument PLACEHOLDERS would let a CLI arg satisfy a same-named payload
  # field. In a row, `[^|]*` after the closing backtick, not ` *`: an alias parenthetical
  # sits before the pipe, and an anchor at the backtick matches nothing there. Known
  # limits: prose invocations bypass both anchors, so a placeholder such as `<key>` in
  # one still names config's required `key`, and a reworded heading or cell can stop
  # matching — second-line defence weakening only; the pin still fails on any change it
  # sees (see "Pin agreement").
  sed -e 's/^| *`[^`]*`[^|]*|//' -e 's/^#\{1,\}[ 	]*`[^`]*`//' "$tmp/cand"
}

# Every command reaching schema $1, unioned — picking one name alphabetically picks
# the ALIAS (`pz`), which the skill never writes, blanking fully-documented schemas.
doc_for_schema() {
  awk -F'\t' -v s="$1" '$2 == s {print $1}' "$tmp/join" | while IFS= read -r c; do
    [ -n "$c" ] && doc_for "$c"
  done
}


: > "$tmp/problems"
pinned=0

# `--refresh` rewrites the pin from current schemas+doc — deliberately separate from
# the check, so refreshing is never something the gate does for you on the way past.
if [ "${1:-}" = "--refresh" ]; then
  : > "$tmp/new"
  while IFS="$(printf '\t')" read -r schema props req path; do
    cmd=$(awk -F'\t' -v s="$schema" '$2 == s {print $1; exit}' "$tmp/join")
    flag="-"
    if [ -n "$cmd" ]; then
      doc_for_schema "$schema" > "$tmp/doc"
      if [ -s "$tmp/doc" ]; then
        miss=0
        for rk in $(printf '%s' "$req" | tr ',' ' '); do
          grep -q "[^A-Za-z0-9_]$rk\([^A-Za-z0-9_]\|\$\)" "$tmp/doc" || miss=1
        done
        [ "$miss" = 0 ] && flag="doc"
      fi
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$schema" "$props" "$req" "$flag" "$path" >> "$tmp/new"
  done < "$tmp/sig.sorted"
  # A doc -> - transition = an object STOPPED being enforced, and refresh is the one
  # place that can happen silently — named loudly here, and the count moves too.
  # Temp files, not `<(...)`: /bin/sh parses process substitution as a syntax error.
  tr -d '\r' < "$PINS" > "$tmp/pins.lf.refresh"
  awk -F'\t' '$4=="doc" {print $1"  "$5}' "$tmp/pins.lf.refresh" | sort > "$tmp/was_doc"
  awk -F'\t' '$4!="doc" {print $1"  "$5}' "$tmp/new" | sort > "$tmp/now_not"
  comm -12 "$tmp/was_doc" "$tmp/now_not" > "$tmp/downgraded"
  if [ -s "$tmp/downgraded" ]; then
    echo "skill-shapes: WARNING — these objects are being DOWNGRADED from enforced to unenforced:"
    sed 's/^/  DOWNGRADED: /' "$tmp/downgraded"
    echo "skill-shapes: that is the skill no longer naming every required field of those objects."
    echo "skill-shapes: document them instead, unless dropping the coverage is what you meant."
  fi
  mv "$tmp/new" "$PINS"
  echo "skill-shapes: refreshed $PINS ($(wc -l < "$PINS" | tr -d ' ') objects, $(awk -F'\t' '$4=="doc"' "$PINS" | wc -l | tr -d ' ') marked doc)"
  echo "skill-shapes: re-run without --refresh, and update EXPECT_PINNED/EXPECT_LITERALS if they moved."
  exit 0
fi

# ── Pin agreement. THE INVARIANT — stated once here; other comments point at it. ──
#
# The pin is a checked-in set of (schema, property-set, required-set, JSON path) rows,
# one per object, as many rows as objects. Keying by PATH is what makes the comparison
# total — every object has its own row, so any object that gains a field, loses one,
# stops being pinned, appears, disappears, moves, or trades shapes with a neighbour
# moves a row. Two weaker keys were tried first and each missed something:
# deduplicating by shape hid an object leaving or arriving beside an identical twin
# (#346), and counting shapes still hid two objects SWAPPING shapes, since a
# permutation preserves every count. A path cannot be permuted.
#
# What it reads is NAMES AND LOCATION ONLY: property names, required names, and the
# path. So a retype or an enum change leaves every row identical and passes, as would
# any attribute that does not RELOCATE a pinned object. Wrapping one in an array does
# relocate it, to `<path>.items`, so that is caught rather than invisible.
# Membership is `properties` AND `required`, so an object carrying only one of them is
# not pinned at all, though no such object exists in the schemas today.
#
# The path also names the object in a failure diff, which shape-keyed rows could not:
# `pinned:` and `actual:` lines now say WHICH object moved, as does the refresh's
# DOWNGRADED warning.
cut -f1,2,3,4 "$tmp/sig.sorted" | sort > "$tmp/sig.cmp"
# Read an LF-normalised copy, never the file on disk — gitattributes asks the checkout
# to behave; this does not have to ask.
tr -d '\r' < "$PINS" > "$tmp/pins.lf"
PINS_LF="$tmp/pins.lf"
cut -f1,2,3,5 "$PINS_LF" | sort > "$tmp/pins.cmp"
if ! diff -q "$tmp/sig.cmp" "$tmp/pins.cmp" >/dev/null 2>&1; then
  echo "skill-shapes: a schema's pinned shapes changed and $PINS does not agree."
  echo
  diff "$tmp/pins.cmp" "$tmp/sig.cmp" | sed 's/^</  pinned:  /;s/^>/  actual:  /' | grep -v '^[0-9-]' || true
  echo
  echo "Decide whether the changed field belongs in the skill, update it if so, then refresh"
  echo "the pin with:  sh tools/skill-shapes.sh --refresh"
  exit 1
fi

# ── Direction 1: every required field of a `doc`-pinned object appears in the doc text. ──
while IFS="$(printf '\t')" read -r schema props req flag path; do
  [ "$flag" = "doc" ] || continue
  pinned=$((pinned + 1))
  # Label with the command that DOCUMENTS the schema, not the alphabetically first
  # name — head -1 labels alias-reached schemas `pc`/`pz`, names the skill never writes.
  cmd=""
  for c in $(awk -F'\t' -v s="$schema" '$2 == s {print $1}' "$tmp/join"); do
    if [ -z "$cmd" ]; then cmd="$c"; fi
    if [ -n "$(doc_for "$c")" ]; then cmd="$c"; break; fi
  done
  [ -n "$cmd" ] || continue
  doc_for_schema "$schema" > "$tmp/doc"
  printf '%s\n' "$req" | tr ',' '\n' | while IFS= read -r rk; do
    [ -n "$rk" ] || continue
    grep -q "[^A-Za-z0-9_]$rk\([^A-Za-z0-9_]\|\$\)" "$tmp/doc" ||
      printf 'undocumented  %-12s %-18s %s is required and the skill does not name it\n' \
        "$cmd" "$schema" "$rk" >> "$tmp/problems"
  done
done < "$PINS_LF"

# ── Direction 2: every brace literal in the skill must match SOME schema object. ──
#
# No command is identified anywhere, deliberately: attributing a literal by which
# command the line MENTIONS mis-filed prose ("run `stride analyze`" is not a statement
# about analyze's payload), and reading table rows only went blind to prose literals.
# Subset-of-some-object needs no attribution and cannot be fooled by a mention; a
# literal matching nothing is a renamed field or a typo — the drift being caught.
: > "$tmp/objprops"
for f in "$SCHEMAS"/*.json; do
  jq -r '[.. | objects | select(has("properties")) | .properties | keys | sort | join(",")] | .[]' \
    "$f" 2>/dev/null | tr -d '\r' >> "$tmp/objprops" || true
done
sort -u "$tmp/objprops" > "$tmp/objprops.u"

: > "$tmp/lits"
cp "$LOGICAL" "$tmp/w"
while grep -q '{[^{}]*}' "$tmp/w"; do
  grep -o '{[^{}]*}' "$tmp/w" >> "$tmp/lits"
  # `@` sentinel, not `X`: with the key class accepting capitals, an X parses as a key
  # and reports phantom unmatched literals on a clean tree.
  sed 's/{[^{}]*}/@/g' "$tmp/w" > "$tmp/w2"; mv "$tmp/w2" "$tmp/w"
done

literals=0
sort -u "$tmp/lits" | while IFS= read -r lit; do
  # `[A-Za-z_]`: a lowercase-only class starts matching AFTER a capital, truncating
  # `Xremoved` to the real property `removed` and passing a field that does not exist.
  keys=$(printf '%s\n' "$lit" | grep -o '[A-Za-z_][A-Za-z_0-9]* *[,:}]' | sed 's/ *.$//' | sort -u)
  [ -n "$keys" ] || continue
  literals=$((literals + 1)); printf '%s\n' "$literals" > "$tmp/lc"
  hit=0
  while IFS= read -r props; do
    all=1
    for k in $keys; do
      case ",$props," in *",$k,"*) ;; *) all=0 ;; esac
    done
    if [ "$all" = 1 ]; then hit=1; break; fi
  done < "$tmp/objprops.u"
  [ "$hit" = 1 ] ||
    printf 'unmatched     %-31s %s\n' "$(printf '%s' "$keys" | tr '\n' ' ')" \
      "names no single schema object holding all of these" >> "$tmp/problems"
done
literals=$(cat "$tmp/lc" 2>/dev/null || echo 0)

n=$(wc -l < "$tmp/problems" | tr -d ' ')
if [ "$n" -gt 0 ]; then
  echo "skill-shapes: $n payload-shape mismatch(es)"
  echo
  sort "$tmp/problems"
  exit 1
fi
# Both counts asserted EXACTLY, not as floors: under a floor, rows can stop matching
# while the gate prints the same clean line a healthy tree prints.
EXPECT_PINNED=166
EXPECT_LITERALS=123
if [ "$pinned" != "$EXPECT_PINNED" ] || [ "$literals" != "$EXPECT_LITERALS" ]; then
  echo "skill-shapes: enforced $pinned doc-pinned objects and matched $literals brace literals;"
  echo "skill-shapes: expected $EXPECT_PINNED and $EXPECT_LITERALS. If intended, update these"
  echo "skill-shapes: numbers in the same commit; if it is not, the join or the doc lookup broke."
  exit 1
fi

echo "skill-shapes: $pinned doc-pinned objects checked for required fields, $literals brace literals matched to schema objects — all clean"
