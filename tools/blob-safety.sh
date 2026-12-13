#!/usr/bin/env sh
# blob-safety: every TEXT column decoded by `Sql.str` or `Sql.nullable_str` is
# projected through `CAST(... AS TEXT)`.
#
# TEXT affinity converts INTEGER and REAL but not blobs: a blob from a hand-edit or a
# bad import survives the column, and a bare decode answers `UnexpectedType(Bytes)`,
# which the engine reports as `internal_error`, a data fault dressed as a bug. This
# lint pairs each string decode with the projection producing its alias and fails on a
# bare column.
#
# Known limits: a projection split across source lines is read only from the line
# holding ` AS <alias>`, so a bare column on an earlier line of it passes; a comment
# quoting an old bare form above a wrapped projection is reported;
# `${Interpolated} AS alias` and `AS ${alias}` are not understood; two projections for
# one alias on one line keep only the last (grep -o is greedy). Each needs a real SQL
# parse.
#
# Exactly two exemptions: `COUNT(` (integer) and `PRAGMA` (SQLite-generated). A wider
# exemption (MAX/MIN/group_concat/CASE) is false over a TEXT column: MAX over a mixed
# column prefers the blob, since SQLite orders BLOB above TEXT.
#
# Coverage is checked against the source, with no count to keep. The source declares
# a decode by mentioning `str` or `nullable_str` on the Sql module, under its own
# name or the one an `import Sql as X` gives it, on a code line of any .roc file
# under src/; an import exposing either decoder bare declares one too. The scan
# reads a decode only as `Sql.str("alias")` or `Sql.nullable_str("alias")` on one
# line of a file under src/cli. Each file's count of the two must agree, so a
# decode written in another shape (an alias held in a variable, a call split
# across lines, the module renamed on import) or moved to another folder fails as
# a decode the scan cannot read, and a scan that reads no decode at all fails as
# blind. Every decode read then resolves to a projection, a PRAGMA, a bare column,
# or a reported problem. `sh tools/blob-safety.sh count` prints the declared
# count, which tools/test-baseline.sh blob holds against the base branch, so a
# decode deleted from the source is a visible change rather than a silent one.
#
# What this cannot see: a second projection of an alias, in a shape the
# ` AS <alias>` match misses, beside one it finds; a TEXT decoder other than these
# two, which the scan does not know to read; and the Sql module reached by a name
# other than an `import ... as`.
set -eu
export LC_ALL=C
cd "${STRIDE_ROOT:-$(dirname "$0")/..}"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

: > "$tmp/problems"
decodes=0

# The decodes the source declares against the decodes the scan reads, per file.
# A file names the module `Sql`, or whatever `import Sql as X` calls it; every
# `<name>.str` or `<name>.nullable_str` on a code line is a declared decode, and
# an import exposing either decoder bare is one the scan can never read.
declared=0
for f in $(find src -name '*.roc' | sort); do
  code=$(grep -vE '^[[:space:]]*#' "$f" || true)
  names=$(printf '%s\n' "$code" | sed -n 's/^import \([a-z_]*\.\)\{0,1\}Sql as \([A-Za-z_][A-Za-z0-9_]*\).*/\2/p')
  said=0
  for name in Sql $names; do
    n=$(printf '%s\n' "$code" | grep -oE "(^|[^A-Za-z0-9_.])$name\\.(nullable_)?str([^a-z_0-9]|\$)" | wc -l | tr -d ' ')
    said=$((said + n))
  done
  n=$(printf '%s\n' "$code" | grep -cE '^import ([a-z_]*\.)?Sql .*exposing.*[^a-z_](nullable_)?str([^a-z_0-9]|$)' || true)
  said=$((said + n))
  [ "$said" = 0 ] && continue
  declared=$((declared + said))
  case "$f" in
    src/cli/*) read=$(printf '%s\n' "$code" | grep -oE 'Sql\.(nullable_)?str\("[^"]*"\)' | wc -l | tr -d ' ') ;;
    *) read=0 ;;
  esac
  if [ "$said" != "$read" ]; then
    printf "  %s: %s decoder mention(s), %s the scan reads\n" "$f" "$said" "$read" >> "$tmp/unread"
  fi
done
if [ "${1:-}" = count ]; then
  echo "$declared"
  exit 0
fi
if [ -s "$tmp/unread" ]; then
  echo "blob-safety: a TEXT decode the scan cannot read: each must be a Sql.str(\"alias\") or"
  echo "blob-safety: Sql.nullable_str(\"alias\") call on one line of a file under src/cli, with"
  echo "blob-safety: the module imported under its own name."
  cat "$tmp/unread"
  exit 1
fi
for f in src/cli/*.roc; do
  # BOTH string decoders, ANY alias — a lowercase-only alias class misses
  # `Sql.str("sportType")` without moving the asserted count.
  grep -oE 'Sql\.(nullable_)?str\("[^"]*"\)' "$f" 2>/dev/null | sed 's/.*("//;s/")//' | sort -u > "$tmp/aliases" || true
  [ -s "$tmp/aliases" ] || continue
  while IFS= read -r alias; do
    [ -n "$alias" ] || continue
    decodes=$((decodes + 1))
    # The projection that names it: everything on the line BEFORE ` AS <alias>` — the
    # last whitespace token reads `substr(CAST(day AS TEXT), 1, 7) AS month` as `7)`.
    # Leading indentation and a leading record label (`query: \SELECT …`) are
    # trimmed before deduplicating, so one projection is one site wherever the
    # formatter puts its string, and the count below does not move when code is
    # reformatted.
    grep -o ".* AS $alias\\b" "$f" 2>/dev/null | sed -e "s/ AS $alias\$//" -e "s/^[[:space:]]*//" -e "s/^[a-z_][a-z_0-9]*: *//" | sort -u > "$tmp/exprs" || true
    if [ ! -s "$tmp/exprs" ]; then
      # PRAGMA results are SQLite-generated — no blob can reach them.
      if grep -q "PRAGMA $alias" "$f" 2>/dev/null; then continue; fi
      # Otherwise the alias IS the column, selected bare. Scoped to the selecting
      # LINE and any table prefix, so a neighbour's CAST cannot vouch for a bare
      # projection and any `x.` prefix wrap is read.
      grep -E "(SELECT|,) *$alias *(,| FROM)" "$f" 2>/dev/null > "$tmp/bareline" || true
      if [ -s "$tmp/bareline" ]; then
        grep -qE "CAST\(([a-z_][a-z_0-9]*\.)?$alias AS TEXT\)" "$tmp/bareline" ||
          printf '%-24s %-22s selected bare on its own line, no CAST(... AS TEXT)\n' \
            "$(basename "$f")" "$alias" >> "$tmp/problems"
        continue
      fi
      # The bus SQL the window and the headless tick both read lives in core.Bus: a
      # decode that this file neither projects nor selects bare, in a file that reads
      # bus SQL, may be named by a projection there. The bare-line test above runs
      # first, so a bus alias cannot vouch for a bare column selected elsewhere.
      if grep -q 'Bus\.' "$f" 2>/dev/null; then
        grep -o ".* AS $alias\\b" src/core/Bus.roc 2>/dev/null | sed -e "s/ AS $alias\$//" -e "s/^[[:space:]]*//" -e "s/^[a-z_][a-z_0-9]*: *//" | sort -u > "$tmp/exprs" || true
      fi
      if [ ! -s "$tmp/exprs" ]; then
        printf '%-24s %-22s no projection found for this decode\n' "$(basename "$f")" "$alias" >> "$tmp/problems"
        continue
      fi
    fi
    while IFS= read -r expr; do
      [ -n "$expr" ] || continue
      # Scope to THIS projection — an earlier projection's CAST must not vouch for this
      # alias. Boundary: the last ` AS <name>` that is not a type cast.
      tail_expr=$(printf '%s' "$expr" | awk '{
        # cut after the LAST `AS <name>` where <name> is an alias, not a TYPE — cutting
        # at any AS lands inside CAST(x AS TEXT) and takes that CAST as this alias\047s.
        n = 0
        for (i = 1; i <= NF; i++)
          if ($i == "AS" && i < NF && $(i+1) !~ /^(TEXT|REAL|INTEGER|BLOB|NUMERIC)([^A-Za-z_0-9]|$)/) n = i + 1
        out = ""
        for (i = n + 1; i <= NF; i++) out = out " " $i
        print (n ? out : $0)
      }')
      # Blank every balanced `CAST(… AS TEXT)` span, THEN look for a column reference
      # left in ARGUMENT position — "contains AS TEXT anywhere" lets one cast arm vouch
      # for every other, and `COALESCE(CAST(x AS TEXT), y, '')` is a live crash shape.
      # Cut at the first SELECT only AFTER blanking, so a wrapped `CAST((SELECT …))`
      # keeps its subquery; any SELECT still standing is top-level.
      bare=$(printf '%s' "$tail_expr" | awk '{
        line = $0; out = ""
        while ((i = index(line, "CAST(")) > 0) {
          out = out substr(line, 1, i - 1)
          rest = substr(line, i + 5); depth = 1; j = 0
          while (j < length(rest) && depth > 0) {
            j++; c = substr(rest, j, 1)
            if (c == "(") depth++; else if (c == ")") depth--
          }
          span = substr(rest, 1, j)
          out = out (span ~ /AS TEXT/ ? "@" : "CAST(" span)
          line = substr(rest, j + 1)
        }
        print out line
      }' | awk '{ i = index($0, "SELECT"); print (i ? substr($0, i + 7) : $0) }' |
        sed -e "s/'[^']*'/@/g" |
        grep -oE '[(,] *[a-z_][a-z_0-9]*(\.[a-z_][a-z_0-9]*)? *[,)]|(ELSE|THEN) +[a-z_][a-z_0-9]*(\.[a-z_][a-z_0-9]*)? *(END|ELSE|WHEN|$)' |
        sed -e 's/^[(,] *//' -e 's/ *[,)]$//' -e 's/^ELSE *//' -e 's/^THEN *//' -e 's/ *END$//' -e 's/ *ELSE$//' -e 's/ *WHEN$//' | head -1)
      case "$tail_expr" in
        *"AS TEXT"*|*"as text"*)
          # a cast is present — but only clean if nothing UNCAST survives beside it
          if [ -n "$bare" ]; then
            printf '%-24s %-22s %s  (uncast: %s)\n' "$(basename "$f")" "$alias" \
              "$(printf '%s' "$tail_expr" | tail -c 46)" "$bare" >> "$tmp/problems"
          fi
          ;;
        # `COUNT(` only — see the header for why the wider exemption list is false.
        *"COUNT("*) ;;
        # No exemption for quotes: `COALESCE(day, '') AS day` is the COMMON shape and
        # unsafe — COALESCE picks the blob (a blob is not NULL), not the fallback.
        *)
          printf '%-24s %-22s %s\n' "$(basename "$f")" "$alias" "$(printf '%s' "$tail_expr" | tail -c 46)" >> "$tmp/problems" ;;
      esac
    done < "$tmp/exprs"
  done < "$tmp/aliases"
done

if [ "$decodes" = 0 ]; then
  echo "blob-safety: no TEXT decode was read from src/cli, so the scan is blind."
  exit 1
fi

sort -u "$tmp/problems" > "$tmp/problems.u"; mv "$tmp/problems.u" "$tmp/problems"
n=$(wc -l < "$tmp/problems" | tr -d ' ')
if [ "$n" -gt 0 ]; then
  echo "blob-safety: $n TEXT decode(s) read a column that is not CAST to TEXT"
  echo
  sort -u "$tmp/problems"
  echo
  echo "A blob in any of these crashes the reading command with internal_error (#307)."
  echo "Wrap the projection: COALESCE(CAST(<col> AS TEXT), '') AS <alias>"
  exit 1
fi
echo "blob-safety: all $declared decoder calls the source declares were read, as $decodes (file, alias) decode pairs, every projection CAST to TEXT"
sh tools/test-baseline.sh blob
