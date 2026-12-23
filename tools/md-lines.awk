# Prints the logical lines of the Markdown files it reads, one per output line, as
# `file<TAB>line<TAB>text`, where line is the source line the logical line starts on.
#
# A logical line is what Markdown means by one block of prose: a paragraph or one list
# item's text, its hard-wrapped source lines joined by single spaces with their
# indentation dropped. So a phrase, a marker or a reference reads the same however the
# file is wrapped, and a gate reading logical lines gives one verdict before and after
# `just md-fmt` rewraps the prose.
#
# A source line starts a new logical line when it is blank (and is not printed), an ATX
# heading (`#` to `######` then a space or the line's end), a table row, a block quote
# (whose following `>` lines continue it, markers dropped), an HTML comment or tag at
# the line's start, or a list item (`-`, `*`, `+`, or a number
# and `.` or `)`, then a space). Every other line continues the one above. A line opening
# with `#` and no space, such as an issue reference, is paragraph text, as in
# CommonMark. Fenced code is not prose: a fence line and every line inside one is
# printed as it stands, one logical line each, with its leading whitespace kept, and
# fence state resets at each file's start. Both fence dialects, backticks and tildes,
# open and close a fence. Front matter, a `---` first line through the next `---`, is
# printed line by line in the same way.
#
# POSIX awk. The caller sets LC_ALL; the tab separator assumes no file name holds one.

function flush() {
  if (have) printf "%s\t%d\t%s\n", file, start, text
  have = 0
}
function opens(l) {
  return (l ~ /^[ \t]*##?#?#?#?#?([ \t]|$)/) || (l ~ /^[ \t]*\|/) || (l ~ /^[ \t]*>/) ||
    (l ~ /^[ \t]*<[!\/A-Za-z]/) || (l ~ /^[ \t]*([-*+]|[0-9]+[.)])([ \t]|$)/)
}
FNR == 1 { flush(); fence = 0; front = ($0 == "---"); file = FILENAME }
front { printf "%s\t%d\t%s\n", file, FNR, $0; if (FNR > 1 && $0 == "---") front = 0; next }
/^[ \t]*(```|~~~)/ { flush(); printf "%s\t%d\t%s\n", file, FNR, $0; fence = !fence; next }
fence { printf "%s\t%d\t%s\n", file, FNR, $0; next }
/^[ \t]*$/ { flush(); next }
{
  l = $0
  # a quoted line continues the quote above it, its `>` markers dropped
  if (have && quote && l ~ /^[ \t]*>/) {
    sub(/^[ \t>]+/, "", l)
    text = text " " l
    next
  }
  if (!have || opens(l)) {
    flush()
    have = 1; start = FNR; text = l; quote = (l ~ /^[ \t]*>/)
    next
  }
  sub(/^[ \t]+/, "", l)
  text = text " " l
}
END { flush() }
