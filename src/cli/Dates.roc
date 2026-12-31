Dates :: [].{
	# ── calendar dates, and the plain numbers they are written in ────────
	# Civil-date arithmetic, date and offset parsing, Strava's bulk-export
	# dates, the SQL that ranks a stored date, the Monday-aligned week, and
	# the strict integer and decimal readers the date parsers and the command
	# line share. Pure: no I/O.

	# Parse a POSIX `date +%z` offset ("+HHMM" / "-HHMM", ASCII digits) into signed
	# minutes east of UTC: "-0500" -> -300, "+0530" -> 330. Used to turn a system
	# timezone into the current civil-day offset (DST-correct for today).
	parse_utc_offset : Str -> Try(I64, [BadOffset])
	parse_utc_offset = |raw|
		match Str.trim(raw).to_utf8() {
			[sign, h1, h2, m1, m2] => {
				digit = |b| if (b >= 48 and b <= 57) Ok(b.to_i64() - 48) else Err(BadOffset)
				hh = (digit(h1)? * 10) + digit(h2)?
				mm = (digit(m1)? * 10) + digit(m2)?
				mag = (hh * 60) + mm
				if sign == 45 {
					Ok(-mag)
				} else if sign == 43 {
					Ok(mag)
				} else {
					Err(BadOffset)
				}
			}
			_ => Err(BadOffset)
		}

	# ── Strava bulk-export date parsing ─────────────────────────────────
	# activities.csv dates look like "Feb 17, 2022, 12:18:26 PM" (English-language
	# exports only — that's a documented Strava export caveat, not ours).
	export_date_to_iso : Str -> Try(Str, [BadExportDate])
	export_date_to_iso = |raw|
		match Str.split_on(Str.trim(raw), ", ") {
			[month_day, year, clock] =>
				match (Str.split_on(month_day, " "), Str.split_on(clock, " ")) {
					([mon, day], [hms, ampm]) => {
						month = month_num(mon)?
						day_n = Try.map_err(Dates.arg_u64(day), |_| BadExportDate)?
						hour24 = hour_24(hms, ampm)?
						rest =
							match Str.split_on(hms, ":") {
								[_, mi, se] => {
									mi_n = Try.map_err(Dates.arg_u64(mi), |_| BadExportDate)?
									se_n = Try.map_err(Dates.arg_u64(se), |_| BadExportDate)?
									if mi_n > 59 or se_n > 59 {
										Err(BadExportDate)
									} else {
										Ok("${pad2(mi_n.to_i64_wrap())}:${pad2(se_n.to_i64_wrap())}")
									}
								}
								_ => Err(BadExportDate)
							}
						# EVERY component is range-checked, not just parsed. These are
						# interpolated into start_local verbatim, so a plain-digit but
						# out-of-range part would store a non-canonical date ("Jul 100"
						# as 2025-07-100, "25:00:00 PM" as T37) that every later date
						# read refuses.
						# pad2 cannot save a 3-digit day -- it only pads, never truncates.
						year_n = Try.map_err(Dates.arg_u64(year), |_| BadExportDate)?
						date_part = "${(year_n).to_str()}-${pad2(month.to_i64_wrap())}-${pad2(day_n.to_i64_wrap())}"
						# is_canonical_date rather than a hand-rolled day range: it
						# round-trips through days_to_date_str, so it rejects Feb 30 and
						# every other calendar-invalid day without this function owning a
						# second, divergent definition of what a real date is. The year
						# bound is separate because canonicality accepts year 1000.
						if year_n < 1900 or year_n > 2999 or hour24 > 23 or !(Dates.is_canonical_date(date_part)) {
							Err(BadExportDate)
						} else {
							Ok("${date_part}T${pad2(hour24.to_i64_wrap())}:${rest?}Z")
						}
					}

					_ => Err(BadExportDate)
				}

			_ => Err(BadExportDate)
		}

	month_num : Str -> Try(U64, [BadExportDate])
	month_num = |m|
		match m {
			"Jan" => Ok(1)
			"Feb" => Ok(2)
			"Mar" => Ok(3)
			"Apr" => Ok(4)
			"May" => Ok(5)
			"Jun" => Ok(6)
			"Jul" => Ok(7)
			"Aug" => Ok(8)
			"Sep" => Ok(9)
			"Oct" => Ok(10)
			"Nov" => Ok(11)
			"Dec" => Ok(12)
			_ => Err(BadExportDate)
		}

	hour_24 : Str, Str -> Try(U64, [BadExportDate])
	hour_24 = |hms, ampm| {
		h =
			match Str.split_on(hms, ":") {
				[hh, _, _] => Try.map_err(Dates.arg_u64(hh), |_| BadExportDate)
				_ => Err(BadExportDate)
			}
		hour = h?
		# bound BEFORE the +12: an unbounded `hour + 12` overflows U64 on a large
		# plain-digit hour and CRASHES the process, so a single poison row would deny the
		# whole export -- worse than the bad row it was meant to reject.
		if hour > 12 {
			Err(BadExportDate)
		} else {
			match ampm {
				"AM" => Ok(if (hour == 12) 0 else hour)
				"PM" => Ok(if (hour == 12) 12 else hour + 12)
				_ => Err(BadExportDate)
			}
		}
	}

	# "YYYY-MM" for a day number — the same key shape SQL's substr(day,1,7)
	# produces, so a Roc-side grouping and a SQL-side one agree.
	month_key : I64 -> Str
	month_key = |days| {
		c = civil_from_days(days)
		pad = if (c.m < 10) "0" else ""
		"${I64.to_str(c.y)}-${pad}${I64.to_str(c.m)}"
	}

	# ── civil-date arithmetic (Howard Hinnant's algorithms) ─────────────

	days_from_civil : I64, I64, I64 -> I64
	days_from_civil = |y_in, m, d| {
		y = if (m <= 2) (y_in - 1) else y_in
		era = (if (y >= 0) y else y - 399) // 400
		yoe = y - era * 400
		mp = (m + 9) % 12
		doy = (153 * mp + 2) // 5 + d - 1
		doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
		era * 146097 + doe - 719468
	}

	civil_from_days : I64 -> { y : I64, m : I64, d : I64 }
	civil_from_days = |z_in| {
		z = z_in + 719468
		era = (if (z >= 0) z else z - 146096) // 146097
		doe = z - era * 146097
		yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
		y = yoe + era * 400
		doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
		mp = (5 * doy + 2) // 153
		d = doy - (153 * mp + 2) // 5 + 1
		m = if (mp < 10) (mp + 3) else mp - 9
		{ y: (if (m <= 2) (y + 1) else y), m, d }
	}

	# "2026-07-25T15:30:21Z" (or "2026-07-25") -> epoch day number
	date_str_to_days : Str -> Try(I64, [BadDate])
	date_str_to_days = |s| {
		date_part = List.first(Str.split_on(s, "T")).ok_or(s)
		match Str.split_on(date_part, "-") {
			[ys, ms, ds] =>
				match (Dates.arg_i64(ys), Dates.arg_i64(ms), Dates.arg_i64(ds)) {
					(Ok(y), Ok(m), Ok(d)) => Ok(days_from_civil(y, m, d))
					_ => Err(BadDate)
				}

			_ => Err(BadDate)
		}
	}

	days_to_date_str : I64 -> Str
	days_to_date_str = |days| {
		c = civil_from_days(days)
		"${I64.to_str(c.y)}-${pad2(c.m)}-${pad2(c.d)}"
	}

	pad2 : I64 -> Str
	pad2 = |n|
		if (n < 10) "0${I64.to_str(n)}" else I64.to_str(n)

	# Integer parsing for USER ARGUMENTS, deliberately narrower than the stdlib's.
	#
	# The stdlib's `from_str` accepts exponent notation, so `skip 1e1` would address
	# planned session 10 and perform a judgment-tier write that cannot be re-derived
	# (ADR 0000 s3). Not even self-consistent — `1e1` parses, `3.3e1` does
	# not — which is the tell it is a stdlib side effect, not a designed input format.
	# An id or count typed by a human is digits, optionally signed; rejecting the rest
	# BEFORE the stdlib pins the accepted SHAPE here rather than to the compiler pin.
	# Overflow stays the stdlib's call ("99999999999999999999" passes the shape, fails
	# from_str). A leading `+` is deliberately dropped.
	#
	# Calling from_str directly instead allows an unrecoverable write on a fat-fingered
	# argument (docs/roc-new-compiler-notes.md).

	is_plain_int : Str -> Bool
	is_plain_int = |s| {
		bytes = Str.to_utf8(s)
		digits = if (Str.starts_with(s, "-")) List.drop_first(bytes, 1) else bytes
		!(List.is_empty(digits)) and List.all(digits, |b| b >= 48 and b <= 57)
	}

	arg_i64 : Str -> Try(I64, [NotAnInt])
	arg_i64 = |s| if (Dates.is_plain_int(s)) I64.from_str(s).map_err(|_| NotAnInt) else Err(NotAnInt)

	# The decimal sibling, for arguments like RPE that are genuinely fractional.
	# Same rule: digits, at most one dot, no exponent, so `rate latest 1e1` cannot write a
	# 10/10 rating. Every argument of a command needs the narrow reader, not only its id.
	is_plain_decimal : Str -> Bool
	is_plain_decimal = |s| {
		body = if (Str.starts_with(s, "-")) List.drop_first(Str.to_utf8(s), 1) else Str.to_utf8(s)
		dots = List.len(List.keep_if(body, |b| b == 46))
		digits = List.keep_if(body, |b| b >= 48 and b <= 57)
		!(List.is_empty(digits)) and dots <= 1 and List.len(digits) + dots == List.len(body)
	}

	arg_f64 : Str -> Try(F64, [NotANumber])
	arg_f64 = |s| if (Dates.is_plain_decimal(s)) F64.from_str(s).map_err(|_| NotANumber) else Err(NotANumber)

	arg_u64 : Str -> Try(U64, [NotAnInt])
	arg_u64 = |s| if (Dates.is_plain_int(s)) U64.from_str(s).map_err(|_| NotAnInt) else Err(NotAnInt)

	# Parseable AND canonical — the one predicate every stored-date guard needs, in the
	# module where both halves live, so no site can implement a different rule. What
	# legitimately varies per site is the error TAG (an
	# activity date is repaired by re-fetching a row, a daily_load day by rebuilding
	# the table), so the rule is factored here and the tag stays local.
	#
	# Both halves matter and the parse alone is the weaker one: `date_str_to_days`
	# accepts "2026-3-05", and a non-canonical day is the DANGEROUS case because date
	# columns are compared and sorted as STRINGS in SQL — days_from_civil also silently
	# NORMALIZES out-of-range fields (2026-02-30 becomes March 2). The year bound holds
	# the string at ten characters, since a 3-digit year sorts after every 2xxx one.
	# The SQL twins live here (not `Report`) because `Analyze` and `Strava` also rank
	# on this column and cannot import `Report`. The SQL round-trips through SQLite's
	# own date(), which is version-dependent: 3.43.2 returns '2026-02-30' verbatim
	# while the linked 3.49.1 rejects it — the e2e fixture for '1000-02-30' is what
	# holds SQL to the Roc rule across a platform upgrade.
	date_known_sql_for : Str -> Str
	date_known_sql_for = |col| "(CASE WHEN ${col} IS NULL OR date(substr(${col}, 1, 10)) IS NOT substr(${col}, 1, 10) OR substr(${col}, 1, 4) < '1000' THEN 0 ELSE 1 END)"

	# "is this timestamp RANKABLE", and the ordering that uses it — emitted together, as
	# one clause, because that is the only form that stays correct:
	# THE GUARD'S DOMAIN MUST EQUAL ITS CONSUMER'S. Comparing `MAX(start_local)` as a
	# string lets a malformed timestamp outrank every real one, putting `rate latest`
	# on the wrong activity, so every ranking site emits this clause.
	# TWO terms, always both — the clause form exists so no caller pairs the predicate
	# with a key by hand. The flag sorts DESC unconditionally so unrankable rows go last
	# in EITHER direction: NULL is SQLite's smallest value, so a bare `key ASC` would
	# put them FIRST. No current ASC caller can observe the flag (both discard or
	# don't depend on SQL order); it is pinned by the expects below as insurance for
	# the first ASC caller whose order does matter.
	#
	# The date half is `date_known_sql_for`. The TIME half is `datetime(...) IS NOT
	# NULL`, which rejects `37:00:00` and `09:99:00` while accepting a bare date
	# (rankable, sorts as midnight). It cannot subsume the date half on either sqlite
	# version in play: `2026-02-30T09:00:00` is non-NULL to `datetime()` on 3.43.2
	# (verbatim) and 3.49.1 (NORMALISED to March 2) — `date_known_sql_for` catches an
	# impossible day because it is a round-trip EQUALITY test, not a NULL test. One
	# edge: `T24:00:00` is non-NULL on 3.49.1 and therefore rankable; it happens to
	# sort correctly, and `export_date_to_iso` refuses hour > 23 so only legacy rows
	# could hold it.
	rank_ts_sql : Str, [Asc, Desc] -> Str
	rank_ts_sql = |col, dir| {
		d =
			match dir {
				Asc => "ASC"
				Desc => "DESC"
			}
		"(CASE WHEN ${rankable_sql(col)} THEN 1 ELSE 0 END) DESC, (CASE WHEN ${rankable_sql(col)} THEN substr(${col}, 1, 19) ELSE NULL END) ${d}"
	}

	# "is this timestamp rankable", alone, so the two orderings below cannot spell it
	# differently. Both halves are needed and neither subsumes the other — see rank_ts_sql.
	rankable_sql : Str -> Str
	rankable_sql = |col| "${date_known_sql_for(col)} = 1 AND datetime(substr(${col}, 1, 19)) IS NOT NULL"

	# The MIRROR of rank_ts_sql, for a listing whose job is surfacing rows that need
	# repair: unrankable rows go FIRST. The two intents pull opposite ways — ranking
	# wants an unrankable row last so it is never mistaken for the newest; the
	# `activities` repair hoist wants it first so it cannot fall past the limit and hide.
	#
	# It hoists on RANKABILITY, not `date_known` — the flag subsumes that term. Within
	# the hoisted group the key is the raw `substr(...)`, not the NULL-yielding form: a
	# NULL key would collapse the whole group onto `a.id`.
	hoist_unrankable_sql : Str -> Str
	hoist_unrankable_sql = |col| "(CASE WHEN ${rankable_sql(col)} THEN 1 ELSE 0 END) ASC, substr(${col}, 1, 19) DESC"

	# Returns the DAY, not a Bool, so a caller never parses twice; the Bool form beneath it
	# is defined in terms of it.
	usable_date_days : Str -> Try(I64, _)
	usable_date_days = |s|
		match date_str_to_days(s) {
			# ONE parse. The obvious spelling — `if is_canonical_date(s) date_str_to_days(s)` —
			# parses twice and leaves the second call's Err arm unreachable.
			#
			# The round trip is what "canonical" MEANS: only one spelling of a day survives
			# days -> string. The YEAR BOUND is the other half and is not optional:
			# `date_str_to_days` accepts any integer year and `days_to_date_str` emits it
			# unpadded, so "999-01-01" round-trips cleanly and sorts ABOVE every real date
			# under `ORDER BY day DESC` ('9' > '2') — the precise hazard every caller exists
			# to prevent.
			Ok(d) => {
				c = civil_from_days(d)
				if (days_to_date_str(d) == s and c.y >= 1000 and c.y <= 9999) Ok(d) else Err(BadDate)
			}
			Err(_) => Err(BadDate)
		}

	is_usable_date : Str -> Bool
	is_usable_date = |s|
		match usable_date_days(s) {
			Ok(_) => True
			Err(_) => False
		}

	is_canonical_date : Str -> Bool
	# DEFINED OVER usable_date_days, not beside it: two independent bodies of one rule
	# drift, and a copy that lost the year bound would have `plan add 999-01-01`
	# answer `bad_date` while every stored-date guard accepts it, in the same binary.
	is_canonical_date = |s| is_usable_date(s)

	# exactly two digits, and within range — a one-digit hour sorts WRONG against a
	# two-digit one under byte comparison, the property callers protect when ranking
	# timestamps as strings.
	#
	# Not called by anything: `rankable_sql` answers the same question inside a query,
	# where the sites that need it need it. The two time halves disagree: SQLite
	# `datetime()` accepts T24:00:00, this rejects hour > 23, so a Roc-side caller
	# must reconcile that before relying on either.
	two_digit_in : Str, I64 -> Bool
	two_digit_in = |s, hi|
		if Str.count_utf8_bytes(s) != 2 {
			False
		} else {
			match arg_i64(s) {
				Ok(n) => n >= 0 and n <= hi
				Err(_) => False
			}
		}

	# epoch day number -> "Mon".."Sun". Epoch day 0 (1970-01-01) was a Thursday, so
	# (days + 3) mod 7 makes Monday = 0 (matches the Mon-aligned week convention).
	day_of_week : I64 -> Str
	day_of_week = |days|
		match (days + 3) % 7 {
			0 => "Mon"
			1 => "Tue"
			2 => "Wed"
			3 => "Thu"
			4 => "Fri"
			5 => "Sat"
			_ => "Sun"
		}

	# the Monday of the Mon-Sun training week holding an epoch day; the same
	# (days + 3) mod 7 offset day_of_week reads
	week_monday : I64 -> I64
	week_monday = |days| days - (days + 3) % 7

	# epoch seconds (UTC) -> "YYYY-MM-DDTHH:MM:SSZ" — so stored timestamps read like
	# the ISO dates elsewhere instead of a raw epoch integer
	epoch_to_iso : I64 -> Str
	epoch_to_iso = |epoch| {
		days = epoch // 86400
		tod = epoch % 86400
		c = civil_from_days(days)
		h = tod // 3600
		m = (tod % 3600) // 60
		s = tod % 60
		"${I64.to_str(c.y)}-${pad2(c.m)}-${pad2(c.d)}T${pad2(h)}:${pad2(m)}:${pad2(s)}Z"
	}

	# a YYYY-MM-DD date's month in words
	month_name : Str -> Str
	month_name = |d|
		match Str.split_on(d, "-") {
			[_, m, ..] =>
				match m {
					"01" => "January"
					"02" => "February"
					"03" => "March"
					"04" => "April"
					"05" => "May"
					"06" => "June"
					"07" => "July"
					"08" => "August"
					"09" => "September"
					"10" => "October"
					"11" => "November"
					"12" => "December"
					_ => d
				}

			_ => d
		}
}

# ── tests ───────────────────────────────────────────────────────────

# rank_ts_sql emits TWO terms, and the FLAG is the half no fixture reaches from a
# DESC site: NULL is SQLite's smallest value, so `key DESC` already sinks unrankable
# rows and dropping the flag is invisible there; `key ASC` inverts. The flag is
# always DESC regardless of direction — that is what makes one helper correct both
# ways — so the shape is pinned directly.
# two_digit_in has no callers; these pin the Roc half of the divergence its comment
# describes: SQLite `datetime()` accepts T24:00:00 and this does not.
expect Dates.two_digit_in("24", 23) == False
expect Dates.two_digit_in("23", 23) == True

expect Str.contains(Dates.rank_ts_sql("a.start_local", Asc), "END) DESC,")
expect Str.contains(Dates.rank_ts_sql("a.start_local", Desc), "END) DESC,")
expect Str.ends_with(Dates.rank_ts_sql("a.start_local", Asc), " ASC")
expect Str.ends_with(Dates.rank_ts_sql("a.start_local", Desc), " DESC")
# ...and both halves of rankability are present. Each is separately deletable, and a
# fixture aimed at one does not catch the other's removal.
expect Str.contains(Dates.rank_ts_sql("a.start_local", Desc), "datetime(substr(a.start_local, 1, 19)) IS NOT NULL")
expect Str.contains(Dates.rank_ts_sql("a.start_local", Desc), "date(substr(a.start_local, 1, 10))")
# ...and the KEY's own domain: the sort key must span the same 19 characters the
# guard checks. A key cut to `substr(col, 1, 10)` collapses every intra-day comparison
# to a tie, which falls through to `a.id` where a query appends it and to nothing in the
# queries that ORDER BY the key alone (Plan's open-session scan, Strava's newest-first
# sync query). This expect is the only guard on that width.
expect Str.contains(Dates.rank_ts_sql("a.start_local", Desc), "THEN substr(a.start_local, 1, 19) ELSE NULL END")
# the caller's column reaches every term — a helper that hardcoded one would be wrong at
# any caller that ranks on a bare `start_local` rather than `a.start_local`
expect !(Str.contains(Dates.rank_ts_sql("start_local", Desc), "a.start_local"))

# ...and the same three for the HOISTING twin. Sharing `rankable_sql` holds the
# PREDICATE across both helpers; the direction and the key are per-helper, so pinning
# one leaves the other open. These are the only guard on this helper's key: shrinking
# it to 1..10 while its guard stays at 1..19 is caught nowhere else.
expect Str.contains(Dates.hoist_unrankable_sql("a.start_local"), "substr(a.start_local, 1, 19) DESC")
expect Str.contains(Dates.hoist_unrankable_sql("a.start_local"), "END) ASC,")
expect !(Str.contains(Dates.hoist_unrankable_sql("start_local"), "a.start_local"))

expect Dates.export_date_to_iso("Feb 17, 2022, 12:18:26 PM") == Ok("2022-02-17T12:18:26Z")
expect Dates.export_date_to_iso("Jul 4, 2026, 6:05:09 AM") == Ok("2026-07-04T06:05:09Z")
expect Dates.export_date_to_iso("Dec 31, 2025, 12:00:00 AM") == Ok("2025-12-31T00:00:00Z")
expect Dates.export_date_to_iso("17 Feb 2022") == Err(BadExportDate)

expect Dates.parse_utc_offset("-0500") == Ok(-300)
expect Dates.parse_utc_offset("+0530") == Ok(330)
expect Dates.parse_utc_offset("+0000") == Ok(0)
expect Dates.parse_utc_offset("INVALID") == Err(BadOffset)
expect Dates.parse_utc_offset("-05:0") == Err(BadOffset)

# epoch day 0 is 1970-01-01, and roundtrips
expect Dates.days_from_civil(1970, 1, 1) == 0
expect Dates.days_to_date_str(0) == "1970-01-01"
expect Dates.date_str_to_days("2026-07-25T15:30:21Z") == Ok(Dates.days_from_civil(2026, 7, 25))
expect {
	days = Dates.date_str_to_days("2026-07-25").ok_or(0)
	Dates.days_to_date_str(days) == "2026-07-25"
}

# leap-year boundary roundtrip
expect Dates.days_to_date_str(Dates.days_from_civil(2024, 2, 29)) == "2024-02-29"

# a storable date must be canonical, not merely parseable
expect Dates.is_canonical_date("2026-08-09")
expect Dates.is_canonical_date("2024-02-29") # real leap day
expect !(Dates.is_canonical_date("tomorrow"))
expect !(Dates.is_canonical_date(""))
expect !(Dates.is_canonical_date("2026-08"))
# each of these PARSES and would be silently normalized to a different day
expect !(Dates.is_canonical_date("2026-13-45"))
expect !(Dates.is_canonical_date("2026-02-30"))
expect !(Dates.is_canonical_date("2026-02-29")) # 2026 is not a leap year
# parses to the right day but sorts wrong as text, which is how it is compared
expect !(Dates.is_canonical_date("2026-8-5"))
expect !(Dates.is_canonical_date("999-01-01"))
# a timestamp is not a plan date — date_str_to_days accepts the T suffix, this must not
expect !(Dates.is_canonical_date("2026-08-09T10:00:00Z"))

# day-of-week: 2026-07-27 is a Monday (the anchor), through the week
expect Dates.day_of_week(Dates.days_from_civil(2026, 7, 27)) == "Mon"
expect Dates.day_of_week(Dates.days_from_civil(2026, 7, 28)) == "Tue"
expect Dates.day_of_week(Dates.days_from_civil(2026, 8, 2)) == "Sun"
expect Dates.day_of_week(0) == "Thu" # epoch day 0 = 1970-01-01 = Thursday
# every day of a week maps to that week's Monday, and the Monday to itself
expect {
	mon = Dates.days_from_civil(2026, 7, 27)
	List.all([0, 1, 2, 3, 4, 5, 6], |i| Dates.week_monday(mon + i) == mon)
		and Dates.week_monday(mon + 7) == mon + 7
		and Dates.week_monday(mon - 1) == mon - 7
}

# epoch -> ISO datetime (UTC)
expect Dates.epoch_to_iso(0) == "1970-01-01T00:00:00Z"
# The negative case, pinned rather than asserted in a comment elsewhere: Plan.roc rejects a
# negative last_sync_epoch specifically because this formatter mangles one, and a claim
# about an exact output string with no expect behind it is the kind that rots. `%` truncates
# toward zero, so tod is -1 and pad2 renders "0-1" rather than borrowing a second.
expect Dates.epoch_to_iso(-1) == "1970-01-01T00:00:0-1Z"
expect Dates.epoch_to_iso(1000000000) == "2001-09-09T01:46:40Z"

# ── arg_i64 / arg_u64 / arg_f64: user-argument number parsing ───────────
# Plain integers parse; every non-digit form is refused BEFORE the stdlib sees it,
# which is what makes the accepted SHAPE independent of the compiler pin. Not the whole
# set: overflow stays the stdlib's call, and arg_i64/arg_f64 differ there on purpose
# ("99999999999999999999" is Err for the integer, Ok(1e20) for the float).
expect Dates.is_plain_int("10") and Dates.is_plain_int("-3") and Dates.is_plain_int("0")
expect !(Dates.is_plain_int("1e1")) and !(Dates.is_plain_int("3.3e1")) and !(Dates.is_plain_int("1E1"))
expect !(Dates.is_plain_int("")) and !(Dates.is_plain_int("-")) and !(Dates.is_plain_int("ten")) and !(Dates.is_plain_int(" 1"))
expect !(Dates.is_plain_int("0x10")) and !(Dates.is_plain_int("1_0")) and !(Dates.is_plain_int("+1"))
# both ENDS of the digit range: '/' is 47 and ':' is 58, so a range widened by one
# either way to 47..58 would admit "1/0" and "1:0"; this is the only pin on either end
expect !(Dates.is_plain_int("1/0")) and !(Dates.is_plain_int("1:0"))
# ...and the SAME bounds on is_plain_decimal, which the line above does not cover:
# each of the two functions needs its own pin on both ends
expect !(Dates.is_plain_decimal("1/0")) and !(Dates.is_plain_decimal("1:0"))
expect Dates.is_plain_decimal("7.5") and Dates.is_plain_decimal("7") and Dates.is_plain_decimal("-0.5")
expect !(Dates.is_plain_decimal("1e1")) and !(Dates.is_plain_decimal("0.5e1")) and !(Dates.is_plain_decimal("7.5.5"))
expect !(Dates.is_plain_decimal(".")) and !(Dates.is_plain_decimal("")) and !(Dates.is_plain_decimal("7,5"))
expect Dates.arg_f64("7.5") == Ok(7.5)
expect Dates.arg_f64("1e1") == Err(NotANumber)
expect Dates.arg_i64("10") == Ok(10)
expect Dates.arg_i64("-10") == Ok(-10)
expect Dates.arg_i64("1e1") == Err(NotAnInt)
expect Dates.arg_u64("10") == Ok(10)
expect Dates.arg_u64("1e1") == Err(NotAnInt)
# the stdlib accepts `1e1` but not `3.3e1`; both are refused here
expect Dates.arg_i64("1e1") == Err(NotAnInt) and Dates.arg_i64("3.3e1") == Err(NotAnInt)

expect Dates.month_name("2026-10-03") == "October" and Dates.month_name("2026-13-01") == "2026-13-01" and Dates.month_name("bad") == "bad"
