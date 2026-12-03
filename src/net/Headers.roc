# ── an answer's headers, each given as `Name: value` ─────────────────────
Headers :: [].{
	# whether a header line is named `name`, matched without regard to case
	# as HTTP header names are; its value trimmed when it is
	named : Str, Str -> Try(Str, [Other])
	named = |line, name|
		match Str.split_first(line, ":") {
			Ok({ before, after }) if Str.with_ascii_lowercased(Str.trim(before)) == Str.with_ascii_lowercased(name) => Ok(Str.trim(after))
			_ => Err(Other)
		}

	# A header whose value is two whole numbers, `<a>,<b>`, each at least
	# `least`, as a rate-limit header reports a short period and a long one:
	# the first header so named whose value reads that way, else Unreported.
	pair : List(Str), Str, I64 -> [Reported({ window : I64, day : I64 }), Unreported]
	pair = |lines, name, least|
		List.fold(
			lines,
			Unreported,
			|found, line|
				match found {
					Reported(_) => found
					Unreported =>
						match named(line, name) {
							Ok(raw) => pair_value(raw, least)
							Err(_) => Unreported
						}
				},
		)

	pair_value : Str, I64 -> [Reported({ window : I64, day : I64 }), Unreported]
	pair_value = |raw, least|
		match Str.split_on(raw, ",") {
			[w, d] =>
				match (I64.from_str(Str.trim(w)), I64.from_str(Str.trim(d))) {
					(Ok(window), Ok(day)) if window >= least and day >= least => Reported({ window, day })
					_ => Unreported
				}
			_ => Unreported
		}
}

expect Headers.named("X-Thing:  7 ", "x-thing") == Ok("7") and Headers.named("Content-Type: text/plain", "x-thing") == Err(Other) and Headers.named("no colon", "no colon") == Err(Other)
expect Headers.pair(["Content-Type: application/json", "x-limit: 27,412"], "X-Limit", 0) == Reported({ window: 27, day: 412 })
expect Headers.pair(["x-limit: 0,1"], "x-limit", 1) == Unreported and Headers.pair(["x-limit: 1,2,3"], "x-limit", 0) == Unreported and Headers.pair(["x-limit: lots"], "x-limit", 0) == Unreported and Headers.pair([], "x-limit", 0) == Unreported
# a garbled header does not hide a readable one after it
expect Headers.pair(["x-limit: lots", "X-Limit: 3, 9"], "x-limit", 0) == Reported({ window: 3, day: 9 })
