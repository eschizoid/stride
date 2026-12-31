import core.Fmt
import core.Units
import core.Sports
import core.Load
import core.Words
import core.Say
import Metrics
import Dates
import "Analyze.roc" as analyze_src : Str
import "Command.roc" as command_src : Str
import "Config.roc" as config_src : Str
import "Csv.roc" as csv_src : Str
import "Db.roc" as db_src : Str
import "Drain.roc" as drain_src : Str
import "Health.roc" as health_src : Str
import "Import.roc" as import_src : Str
import "Metrics.roc" as metrics_src : Str
import "OpenMeteo.roc" as open_meteo_src : Str
import "Output.roc" as output_src : Str
import "Plan.roc" as plan_src : Str
import "Render.roc" as render_src : Str
import "RenderActivity.roc" as render_activity_src : Str
import "RenderDoctor.roc" as render_doctor_src : Str
import "RenderFitness.roc" as render_fitness_src : Str
import "RenderPlan.roc" as render_plan_src : Str
import "RenderSync.roc" as render_sync_src : Str
import "RenderWeather.roc" as render_weather_src : Str
import "Report.roc" as report_src : Str
import "ReportHealth.roc" as report_health_src : Str
import "ReportReview.roc" as report_review_src : Str
import "ReportSeason.roc" as report_season_src : Str
import "ReportSessions.roc" as report_sessions_src : Str
import "ReportStrength.roc" as report_strength_src : Str
import "Schema.roc" as schema_src : Str
import "Setup.roc" as setup_src : Str
import "Sql.roc" as sql_src : Str
import "Strava.roc" as strava_src : Str
import "Streams.roc" as streams_src : Str
import "Strength.roc" as strength_src : Str
import "ThresholdTest.roc" as threshold_test_src : Str
import "main.roc" as main_src : Str
import "Curves.roc" as curves_src : Str
import "Dates.roc" as dates_src : Str
import "Durability.roc" as durability_src : Str
import "Fitness.roc" as fitness_src : Str
import "Intensity.roc" as intensity_src : Str
import "Intervals.roc" as intervals_src : Str
import "Pace.roc" as pace_src : Str
import "Progress.roc" as progress_src : Str
import "Projection.roc" as projection_src : Str
import "Scoring.roc" as scoring_src : Str
import "Targets.roc" as targets_src : Str
import "Thresholds.roc" as thresholds_src : Str
import "../core/Bus.roc" as core_bus_src : Str
import "../core/Fmt.roc" as core_fmt_src : Str
import "../core/Load.roc" as core_load_src : Str
import "../core/Route.roc" as core_route_src : Str
import "../core/Series.roc" as core_series_src : Str
import "../core/Sports.roc" as core_sports_src : Str
import "../core/Units.roc" as core_units_src : Str
import "../core/Weather.roc" as core_weather_src : Str
import "../strength/Adapter.roc" as strength_adapter_src : Str
import "../strength/Peloton.roc" as strength_peloton_src : Str
import "../strength/StravaLog.roc" as strength_strava_log_src : Str

# The text kit every human screen shares: the aligned table, display width
# and padding, number, duration and unit formatting, and the form phrases.
# Each command's screen lives in a Render module of its own (RenderSync,
# RenderActivity, RenderFitness, RenderPlan, RenderDoctor, RenderWeather),
# which imports this one.

Render :: [].{
	# ── pure text-rendering helpers for human CLI output ────────────────
	# aligned table: headers + rows -> multiline string. Keeps a table within max_total
	# display-columns WITHOUT losing text: columns take natural width; on overflow the
	# single widest column (in practice free text) is squeezed and word-wrapped across
	# continuation lines, character-broken when it has no space to break at.
	#
	# NOT a guarantee: fit_caps squeezes ONE column floored at min_col, so a table
	# whose excess exceeds what that column can surrender still overruns — nothing
	# silently truncates either way. A table needing two columns squeezed needs a
	# narrower design, not a wider budget.
	#
	# 100, not 80: the squeezed column is always the free-text one, so budget spent
	# elsewhere comes out of the workout description. Fixed rather than $COLUMNS:
	# env-dependent output would make the e2e layout assertions unreproducible.
	max_total = 100
	min_col = 12

	# widest display-width among a set of already-wrapped lines
	max_line_width : List(Str) -> U64
	max_line_width = |ls| List.fold(ls, 0, |m, l| m.max(display_width(l)))

	# the builtins have no List.reverse on this compiler — same fold+prepend as Csv.reverse
	reverse_list : List(a) -> List(a)
	reverse_list = |xs| List.fold(xs, [], |acc, x| List.prepend(acc, x))

	# [0, 1, .., n-1]
	indices : U64 -> List(U64)
	indices = |n| indices_go(n, [])
	indices_go : U64, List(U64) -> List(U64)
	indices_go = |n, acc| if (n == 0) acc else indices_go(n - 1, List.prepend(acc, n - 1))

	# greedy word-wrap: pack space-separated words into lines of at most `cap`
	# display-columns. A lone word wider than cap is CHARACTER-BROKEN by hard_break —
	# free text and generated spans (`2021-12-13..2022-02-10`) both produce giant
	# tokens.
	wrap_cell : Str, U64 -> List(Str)
	wrap_cell = |s, cap|
		if (display_width(s) <= cap)
			[s]
		else {
			packed = List.fold(
				Str.split_on(s, " "),
				{ cur: "", out: [] },
				|st, word| {
					cand = if (Str.is_empty(st.cur)) word else "${st.cur} ${word}"
					if (display_width(cand) <= cap)
						{ cur: cand, out: st.out }
					else if (Str.is_empty(st.cur))
						{ cur: "", out: List.append(st.out, word) }
					else
						{ cur: word, out: List.append(st.out, st.cur) }
				},
			)
			final = if (Str.is_empty(packed.cur)) packed.out else List.append(packed.out, packed.cur)
			# The packer above can only break BETWEEN words, so a space-free token comes out
			# whole and ignores the cap — which made fit_caps' squeeze a no-op for precisely
			# the columns that needed it (a season block is `2021-12-13..2022-02-10`,
			# one token). Breaking every produced line covers the arm that carries an
			# over-long word forward as `cur` too.
			capped = List.join(List.map(final, |line| hard_break(line, cap)))
			if (List.is_empty(capped)) [""] else capped
		}

	# Split a token that has no break opportunity into cap-wide pieces. Cuts land on
	# CHARACTER boundaries: a UTF-8 continuation byte contributes 0 display width, so it
	# can never trigger a cut and never starts a piece — the same byte classification
	# `display_width` uses, kept in step with it deliberately.
	hard_break : Str, U64 -> List(Str)
	hard_break = |s, cap|
		if cap == 0 or display_width(s) <= cap {
			[s]
		} else {
			st = List.fold(
				Str.to_utf8(s),
				{ cur: [], w: 0, out: [] },
				|acc, b| {
					bw = if (b >= 0xF0) 2 else if (b < 0x80 or b >= 0xC0) 1 else 0
					if (bw > 0 and acc.w + bw > cap and !(List.is_empty(acc.cur)))
						{ cur: [b], w: bw, out: List.append(acc.out, acc.cur) }
					else
						{ cur: List.append(acc.cur, b), w: acc.w + bw, out: acc.out }
				},
			)
			pieces = if (List.is_empty(st.cur)) st.out else List.append(st.out, st.cur)
			List.map(pieces, |bs| Str.from_utf8(bs).ok_or(""))
		}

	idx_of_max : List(U64) -> U64
	idx_of_max = |xs| {
		best = List.fold(
			List.map_with_index(xs, |w, i| { i, w }),
			{ i: 0, w: 0 },
			|acc, cur| if (cur.w > acc.w) cur else acc,
		)
		best.i
	}

	# per-column caps that fit sum(widths) + borders into max_total, squeezing only
	# the widest column (the real case is one dominant text column). natural widths
	# in, caps out; unchanged when the table already fits.
	fit_caps : List(U64), U64 -> List(U64)
	fit_caps = |nat, overhead| {
		total = List.fold(nat, 0, |a, w| a + w)
		budget = if (max_total > overhead) max_total - overhead else 0
		if (total <= budget)
			nat
		else {
			wi = idx_of_max(nat)
			ww = List.get(nat, wi).ok_or(0)
			excess = total - budget
			shrunk = if (ww > excess + min_col) ww - excess else min_col
			List.map_with_index(nat, |w, i| if (i == wi) shrunk else w)
		}
	}

	# A row that renders as a horizontal RULE spanning the whole table — the
	# spreadsheet divider — instead of as cells. It IS a row, so it sits in the rows
	# list: `render_table(headers, [row_a, Render.rule, row_b])`. Drawn with the
	# table's own border glyphs (cell text like `···` reads as data, and collides with
	# `progress`, where `···` means a gap in time). An EMPTY row, not a string
	# sentinel: a sentinel cell in a one-column table would render data as a divider,
	# while a row with no cells cannot collide with anything.
	rule : List(Str)
	rule = []

	is_rule : List(Str) -> Bool
	is_rule = |row| List.is_empty(row)

	render_table : List(Str), List(List(Str)) -> Str
	render_table = |headers0, rows0| {
		# every cell as a terminal draws it, so its counted width is its drawn one
		headers = List.map(headers0, terminal_text)
		rows = List.map(rows0, |r| List.map(r, terminal_text))
		ncols = List.len(headers)
		overhead = 3 * ncols + 1
		# rule rows carry no data, so they must not influence column widths or wrapping
		data_rows = List.keep_if(rows, |r| !(is_rule(r)))
		nat = List.fold(
			List.prepend(data_rows, headers),
			List.map(headers, |_| 0),
			|acc, row|
				List.map_with_index(acc, |w, i| w.max(display_width(List.get(row, i).ok_or("")))),
		)
		caps = fit_caps(nat, overhead)
		# each row/header becomes a list of columns, each column a list of wrapped lines
		wrap_row = |row| List.map_with_index(row, |cell, i| wrap_cell(cell, List.get(caps, i).ok_or(display_width(cell))))
		wh = wrap_row(headers)
		# Wrap ONCE, keeping rule positions inline: one pass, no index bookkeeping, linear
		# whatever the list representation.
		tagged = List.map(rows, |row| if (is_rule(row)) Rule else Data(wrap_row(row)))
		wrs = List.keep_oks(
			tagged,
			|t| match t {
				Data(w) => Ok(w)
				Rule => Err({})
			},
		)
		widths = List.fold(
			List.prepend(wrs, wh),
			List.map(headers, |_| 0),
			|acc, wrow|
				List.map_with_index(acc, |w, i| w.max(max_line_width(List.get(wrow, i).ok_or([])))),
		)
		# render one logical row (columns-of-wrapped-lines) as N physical lines,
		# continuation lines leaving the other columns blank
		render_wrow = |wrow| {
			height = List.fold(wrow, 1, |h, col_lines| h.max(List.len(col_lines)))
			phys = List.map(
				indices(height),
				|k| {
					cells = List.map_with_index(
						wrow,
						|col_lines, i| {
							w = List.get(widths, i).ok_or(0)
							pad_right(List.get(col_lines, k).ok_or(""), w)
						},
					)
					"│ ${Str.join_with(cells, " │ ")} │"
				},
			)
			Str.join_with(phys, "\n")
		}
		border = |left, mid, right|
			"${left}${Str.join_with(List.map(widths, |w| Str.repeat("─", w + 2)), mid)}${right}"
		# `tagged` already holds every row in order, wrapped once, with rules marked — so
		# emitting the body is a straight map with no counter and no second wrapping pass.
		body = List.map(
			tagged,
			|t| match t {
				Rule => border("├", "┼", "┤")
				Data(w) => render_wrow(w)
			},
		)
		all_lines = List.join([
			[border("╭", "┬", "╮"), render_wrow(wh), border("├", "┼", "┤")],
			body,
			[border("╰", "┴", "╯")],
		])
		Str.join_with(all_lines, "\n")
	}

	pad_right : Str, U64 -> Str
	pad_right = |s, w| {
		n = display_width(s)
		if (n >= w) s else Str.concat(s, Str.repeat(" ", w - n))
	}

	# A delta that keeps its sign: "+5" reads as a build, "-3" as an unload.
	#
	# The sign comes from x, NOT from the rounded string. fmt0 rounds -0.4 to "0", so
	# deciding the sign afterwards silently turned every small unload into a flat zero —
	# and left the two directions asymmetric, since +0.4 still printed "+0". A magnitude
	# that rounds away is still a direction that did not.
	#
	# The companion rule: sign-from-value is for a delta standing ALONE. When a delta
	# prints beside its own operands, the caller computes it from the operands as
	# DISPLAYED (compare_screen's rounded-difference deltas), because three individually
	# correct roundings can contradict each other and a table must agree with itself.
	signed : F64 -> Str
	signed = |x| {
		mag = fmt0((x).abs())
		if (x >= 0.0) "+${mag}" else "-${mag}"
	}

	# How long the band has held, appended to the state. Takes the TAG, not a
	# flattened number: the caller must not decide what Unknown means on the renderer's
	# behalf, and AtLeast must not arrive collapsed into an exact-looking integer.
	#
	#   Known(n)   n >= 2  -> ", 12 days in this band"
	#   AtLeast(n) n >= 2  -> ", 31+ days in this band"   the window ran out mid-streak
	#   either,    n <= 1  -> ""                          a one-day streak is noise
	#   Unknown            -> ""                          nothing known about today
	#
	# The `+` is the point of AtLeast reaching this far: `summary` reads a 31-day
	# window, so a 45-day streak truncates, and a bare "31" would present the window
	# size as a measurement.
	band_days_phrase : [Known(I64), AtLeast(I64), Unknown] -> Str
	band_days_phrase = |band|
		match band {
			Unknown => ""
			Known(n) => if (n <= 1) "" else ", ${(n).to_str()} days in this band"
			AtLeast(n) => if (n <= 1) "" else ", ${(n).to_str()}+ days in this band"
		}

	# The clause that gives the form verdict a memory. Words, not a signed number,
	# because this sits mid-sentence between the value and the band label.
	#
	# Unknown renders as "" and the caller drops the clause entirely: too little history to
	# compare is NOT "level with a week ago", and saying so would be the same fabrication
	# `form_delta_7d` returns a tag to avoid.
	#
	# Rounding is what decides "level", not the raw value: the change reads as the
	# difference of today's printed form and the form a week ago as it would print (core
	# Load.change_tenths), so a 0.04 swing that displays as 0.0 never reads "up 0.0",
	# and a 0.3 swing never reads level.
	form_trend_phrase : F64, [Known(F64), Unknown] -> Str
	form_trend_phrase = |now, delta|
		match delta {
			Unknown => ""
			Known(d) => {
				t = Load.change_tenths(now, d)
				if t == 0 {
					", level with a week ago"
				} else if t > 0 {
					", up ${Fmt.tenths(t)} from a week ago"
				} else {
					", down ${Fmt.tenths(0 - t)} from a week ago"
				}
			}
		}

	pad_left : Str, U64 -> Str
	pad_left = |s, w| {
		n = display_width(s)
		if (n >= w) s else Str.concat(Str.repeat(" ", w - n), s)
	}

	# An epoch second as the athlete's clock reads it, given the zone's offset
	# in minutes east of UTC: "HH:MM", with the date after it when that local
	# day is not the one `now` falls in.
	local_time : I64, I64, I64 -> Str
	local_time = |at, offset_min, now| {
		at_local = Dates.epoch_to_iso(at + offset_min * 60)
		now_local = Dates.epoch_to_iso(now + offset_min * 60)
		hhmm = Str.from_utf8(List.sublist(Str.to_utf8(at_local), { start: 11, len: 5 })).ok_or("")
		day = Str.from_utf8(List.sublist(Str.to_utf8(at_local), { start: 0, len: 10 })).ok_or("")
		now_day = Str.from_utf8(List.sublist(Str.to_utf8(now_local), { start: 0, len: 10 })).ok_or("")
		if (day == now_day) hhmm else "${hhmm} on ${day}"
	}

	# a count with the noun it needs: "1 activity", "2 activities"
	count_noun : I64, Str, Str -> Str
	count_noun = |n, one, many| "${(n).to_str()} ${if (n == 1) one else many}"

	# terminal columns, not bytes. Each UTF-8 code point has exactly one lead byte
	# (< 0x80, or >= 0xC0); continuation bytes (0x80–0xBF) don't count. Astral-plane
	# code points (4-byte lead, >= 0xF0) are emoji — Strava activity names have them
	# ("Morning Ride 🚴") — and occupy TWO terminal columns, so count them twice.
	# (Latin-1/accents like é are 2-byte width-1; our box/bullet glyphs are 3-byte
	# width-1 — both stay correct.)
	display_width : Str -> U64
	display_width = |s|
		List.fold(
			Str.to_utf8(s),
			0,
			|acc, b|
				if b >= 0xF0 {
					acc + 2
				} else if b < 0x80 or b >= 0xC0 {
					acc + 1
				} else {
					acc
				},
		)

	# Text as a terminal draws it at the width `display_width` counts. A
	# terminal draws an emoji sequence as one glyph two columns wide, which
	# its code points do not sum to: an emoji keeps its base, a skin tone
	# (U+1F3FB to U+1F3FF), a variation selector (U+FE00 to U+FE0F) and a
	# subdivision flag's tag characters (U+E0020 to U+E007F) are dropped, a
	# zero-width joiner (U+200D) between two symbols goes with the symbol it
	# joins, and a flag's two regional indicators become their two letters,
	# so "🏃🏽‍♀️" is "🏃" and "🇺🇸" is "US". A joiner beside a letter stays
	# with it, as Devanagari, Bengali, Malayalam and Sinhala write
	# conjuncts. Text with no code point past U+07FF returns as it is.
	terminal_text : Str -> Str
	terminal_text = |s| {
		bytes = Str.to_utf8(s)
		if List.all(bytes, |b| b < 0xE0) {
			s
		} else {
			value = |cp| {
				n = List.len(cp)
				at = |i| (List.get(cp, i) ?? 0).to_i64()
				if (n == 3) (at(0) - 0xE0) * 4096 + (at(1) - 0x80) * 64 + (at(2) - 0x80)
				else if (n == 4) (at(0) - 0xF0) * 262144 + (at(1) - 0x80) * 4096 + (at(2) - 0x80) * 64 + (at(3) - 0x80)
				else -1
			}
			joiner = [0xE2, 0x80, 0x8D]
			# what an emoji sequence joins: the pictographic planes, arrows,
			# technical and miscellaneous symbols, dingbats and the like
			symbol = |v| (v >= 0x1F000 and v <= 0x1FAFF) or (v >= 0x2190 and v <= 0x2BFF) or v == 0x00A9 or v == 0x00AE or v == 0x203C or v == 0x2049 or v == 0x2122 or v == 0x2139
			flush = |st| {
				v = value(st.cur)
				if List.is_empty(st.cur) {
					st
				} else if v == 0x200D {
					{ ..st, out: if (st.held) List.concat(st.out, joiner) else st.out, cur: [], held: Bool.True }
				} else if (v >= 0xFE00 and v <= 0xFE0F) or (v >= 0x1F3FB and v <= 0x1F3FF) or (v >= 0xE0020 and v <= 0xE007F) {
					{ ..st, cur: [] }
				} else if st.held and st.after_symbol and symbol(v) {
					{ ..st, cur: [], held: Bool.False }
				} else {
					out0 = if (st.held) List.concat(st.out, joiner) else st.out
					if v >= 0x1F1E6 and v <= 0x1F1FF {
						{ out: List.append(out0, I64.to_u8_wrap(65 + v - 0x1F1E6)), cur: [], held: Bool.False, after_symbol: Bool.False }
					} else {
						{ out: List.concat(out0, st.cur), cur: [], held: Bool.False, after_symbol: symbol(v) }
					}
				}
			}
			last = flush(
				List.fold(
					bytes,
					{ out: [], cur: [], held: Bool.False, after_symbol: Bool.False },
					|st, b| if (b >= 0x80 and b < 0xC0) { ..st, cur: List.append(st.cur, b) } else { ..(flush(st)), cur: [b] },
				),
			)
			Str.from_utf8(if (last.held) List.concat(last.out, joiner) else last.out) ?? s
		}
	}

	# integer-rounded float, e.g. 71.9 -> "72"
	fmt0 : F64 -> Str
	fmt0 = |x| {
		r = x.round_to_i64_try().ok_or(0)
		I64.to_str(r)
	}

	# one-decimal float, e.g. 12.34 -> "12.3" (for distances). Preserves the sign
	# for -1 < x < 0.
	fmt1 : F64 -> Str
	fmt1 = |x| {
		n = (x * 10.0).round_to_i64_try().ok_or(0)
		Fmt.tenths(n)
	}

	# Rows keyed by a Strava sport, folded under each sport's plain name
	# (core.Sports.plain_name, the name the window's views use): Workout and
	# WeightTraining are one "strength" row, every ride spelling one
	# "cycling" row. A name keeps the place of its first row; `merge` adds a
	# later row into it.
	by_plain_name : List(a), (a -> Str), (a, a -> a) -> List({ name : Str, row : a })
	by_plain_name = |rows, sport_of, merge|
		List.fold(
			rows,
			[],
			|acc, r| {
				n = Sports.plain_name(sport_of(r))
				match List.find_first_index(acc, |e| e.name == n) {
					Ok(i) =>
						match List.get(acc, i) {
							Ok(e) => (List.set(acc, i, { name: n, row: merge(e.row, r) })).ok_or(acc)
							Err(_) => acc
						}

					Err(_) => List.append(acc, { name: n, row: r })
				}
			},
		)

	# two-decimal float, e.g. 0.979 -> "0.98". Preserves the sign for -1 < x < 0
	# (where the integer part rounds to 0 but the value is negative).
	fmt2 : F64 -> Str
	fmt2 = |x| {
		n = (x * 100.0).round_to_i64_try().ok_or(0)
		Fmt.hundredths(n)
	}

	# ── Units ───────────────────────────────────────────────────────────────────────
	# The conversion rule lives in core.Units, one implementation for BOTH binaries:
	# the window renders the same quantities, and a second copy of a conversion
	# constant is how two surfaces drift apart while each looks right alone. These
	# bindings keep the Render.* spelling every CLI call site and unit expect uses —
	# the e2e unit source-sweep greps those spellings, so delegation must not
	# rename them. `pace_per_dist` was `pace_per_km`, renamed when it stopped
	# always being per km: a name asserting a unit while returning the other is
	# exactly the drift this codebase keeps paying for.
	dist_value : [Metric, Imperial], F64 -> F64
	dist_value = Units.dist_value

	dist_unit : [Metric, Imperial] -> Str
	dist_unit = Units.dist_unit

	pace_unit : [Metric, Imperial] -> Str
	pace_unit = Units.pace_unit

	elev_value : [Metric, Imperial], F64 -> F64
	elev_value = Units.elev_value

	elev_unit : [Metric, Imperial] -> Str
	elev_unit = Units.elev_unit

	pace_per_dist : [Metric, Imperial], F64, I64 -> Str
	pace_per_dist = Units.pace_per_dist

	# seconds -> "62m", rounded to the nearest minute by core Fmt.minutes,
	# the rule the window's minutes share
	mins : I64 -> Str
	mins = Fmt.mins

	# Why stride cannot tell how hard a session was, and what settles it: its
	# easy, moderate and hard split was read against a threshold that heart
	# rate has not confirmed and that no marked test or told effort set (the
	# activity_intensity view's `unjudged`), so the threshold may be the
	# athlete's easy output. The sentence names the sports of those sessions
	# (core Sports.no_hard_effort); `pronoun` is the session or sessions it
	# names.
	unjudged_settle : List(Str), Str -> Str
	unjudged_settle = |sports, pronoun| "${Sports.no_hard_effort(sports)} to compare ${pronoun} with; a recent race or best time told to stride (${Say.tell_for(sports)}), or a heart-rate strap on one hard session, settles it"

	unjudged_split_text : List(Str) -> Str
	unjudged_split_text = |sports| Say.cant_tell("how hard it was", unjudged_settle(sports, "it"))

	# What a window's easy/moderate/hard shares leave out: its sessions whose
	# split stands on such a threshold, by count and hours; "" when it holds
	# none.
	unjudged_note : I64, I64, List(Str) -> Str
	unjudged_note = |sessions, secs, sports|
		if sessions <= 0 {
			""
		} else {
			"${sessions.to_str()} ${if (sessions == 1) "session" else "sessions"} (${Fmt.hours_tenths(secs)} h) left out of the split: stride can't tell how hard ${if (sessions == 1) "it was" else "they were"}, since ${unjudged_settle(sports, if (sessions == 1) "it" else "them")}"
		}

	# m:ss for interval durations — 181 -> "3:01"; whole minutes keep :00 so
	# columns align ("12:00", not "12m")
	mmss : I64 -> Str
	mmss = |secs| {
		m = secs // 60
		sec = secs - m * 60
		pad = if (sec < 10) "0" else ""
		"${I64.to_str(m)}:${pad}${I64.to_str(sec)}"
	}

	# h:mm:ss for durations that can exceed an hour. mmss is for intervals and
	# renders 222 days as "320807:09"; tte is the first screen where a query a
	# couple of watts off CP produces that, so it needs the wider format.
	hms : I64 -> Str
	hms = |secs|
		if secs < 3600 {
			mmss(secs)
		} else {
			h = secs // 3600
			rest = secs - h * 3600
			m = rest // 60
			sec = rest - m * 60
			mpad = if (m < 10) "0" else ""
			spad = if (sec < 10) "0" else ""
			"${I64.to_str(h)}:${mpad}${I64.to_str(m)}:${spad}${I64.to_str(sec)}"
		}

	# A speed in m/s rendered as time-per-distance, which is what a runner reads
	# (the rule and its rationale live with the body in core.Units).
	pace_from_speed : [Metric, Imperial], F64 -> Str
	pace_from_speed = Units.pace_from_speed
}

# ── tests ───────────────────────────────────────────────────────────

expect Render.fmt1(12.34) == "12.3"
expect Render.fmt1(9.96) == "10.0"
expect Render.fmt1(0.0) == "0.0"

# an emoji sequence keeps its base, so a table counts the width a terminal
# draws: a skin tone, a joiner and what it joins, and a variation selector
# go, a flag reads as its letters, and plain or accented text stays
expect Render.terminal_text("Philadelphia Running \u(1F3C3)\u(1F3FD)\u(200D)\u(2640)\u(FE0F)") == "Philadelphia Running \u(1F3C3)"
	and Render.terminal_text("\u(1F3C3)\u(1F4A8)") == "\u(1F3C3)\u(1F4A8)"
	and Render.terminal_text("\u(2764)\u(FE0F) run") == "\u(2764) run"
	and Render.terminal_text("Lisboa \u(1F1F5)\u(1F1F9)") == "Lisboa PT"
	and Render.terminal_text("Café — 5 km") == "Café — 5 km"
	and !(Str.contains(Render.render_table(["session"], [["Philadelphia Running \u(1F3C3)\u(1F3FD)\u(200D)\u(2640)\u(FE0F)"]]), "\u(200D)"))

# a joiner inside a word stays with the letter it joins: Devanagari and
# Sinhala write conjuncts with U+200D, and only a joiner between two
# symbols joins emoji; a subdivision flag's tag characters go, leaving
# its black flag
expect Render.terminal_text("\u(0915)\u(094D)\u(200D)\u(0937)") == "\u(0915)\u(094D)\u(200D)\u(0937)"
expect Render.terminal_text("\u(0DC1)\u(0DCA)\u(200D)\u(0DBB)\u(0DD3) run") == "\u(0DC1)\u(0DCA)\u(200D)\u(0DBB)\u(0DD3) run"
expect Render.terminal_text("Glasgow \u(1F3F4)\u(E0067)\u(E0062)\u(E0073)\u(E0063)\u(E0074)\u(E007F)") == "Glasgow \u(1F3F4)"
expect Render.fmt2(0.979) == "0.98"
expect Render.fmt2(1.0) == "1.00"
expect Render.fmt2(1.5) == "1.50"
expect Render.fmt2(-0.5) == "-0.50" # sign survives when the integer part is 0
expect Render.fmt2(-1.25) == "-1.25"
expect Render.fmt0(71.9) == "72"
expect Render.mins(3725) == "62m"
expect List.map([16470, 16499, 16500, 59, 0], Render.mins) == ["275m", "275m", "275m", "1m", "0m"]
expect Render.pad_right("ab", 4) == "ab  "
expect Render.display_width("██") == 2
expect Render.display_width("abc") == 3
expect Render.display_width("café") == 4 # accented Latin stays width 1 per char
expect Render.display_width("🚴") == 2 # 4-byte emoji is two columns
expect Render.display_width("ab🔥") == 4 # a + b + wide emoji
expect Render.pad_right("██", 4) == "██  "
expect Render.pad_left("7", 3) == "  7"
# ── signed: the sign comes from the value, not from the rounded text ──
expect Render.signed(5.0) == "+5"
expect Render.signed(-3.0) == "-3"
expect Render.signed(0.0) == "+0"
# a magnitude that rounds away is still a direction that did not: a slight unload must
# not print the same as no change at all
expect Render.signed(-0.4) == "-0"
expect Render.signed(0.4) == "+0"
# and the two directions stay symmetric either side of zero
expect Render.signed(-0.4) != Render.signed(0.4)
expect Render.pad_left("1234", 3) == "1234" # never truncates
# the local clock: a zone west of UTC reads midnight UTC as the evening before
expect Render.local_time(1795651200, -360, 1795601640) == "18:00"
# ...and one east of it as the next day, which is then named
expect Render.local_time(1795651200, 60, 1795601640) == "01:00 on 2026-11-26"
expect Render.local_time(1795602610, 0, 1795601640) == "10:30"
expect Render.count_noun(1, "new activity", "new activities") == "1 new activity" and Render.count_noun(2, "fetch", "fetches") == "2 fetches" and Render.count_noun(0, "fetch", "fetches") == "0 fetches"

# ── rule rows: a full-width divider, not cells ──
expect {
	t = Render.render_table(["a", "b"], [["1", "2"], Render.rule, ["3", "4"]])
	lines = Str.split_on(t, "\n")
	# the rule sits between the two data rows and is drawn with border glyphs, so it
	# matches the header rule exactly rather than containing any cell text
	List.get(lines, 4).ok_or("") == List.get(lines, 2).ok_or("")
}
# a rule row carries no data, so it must not widen a column or leave stray text
expect {
	t = Render.render_table(["a"], [["x"], Render.rule])
	!(Str.contains(t, "__RENDER_RULE__")) and !(Str.contains(t, "···"))
}
# the marker cannot collide with data: a one-column table whose cell holds the OLD
# sentinel text renders it as content, because only a cell-less row is a rule
expect {
	t = Render.render_table(["a"], [["__RENDER_RULE__"]])
	Str.contains(t, "__RENDER_RULE__")
}
# ...and a table with no rule row is completely unchanged by the feature
expect Render.render_table(["a", "b"], [["1", "2"]]) == "╭───┬───╮\n│ a │ b │\n├───┼───┤\n│ 1 │ 2 │\n╰───┴───╯"

# unicode bars must not skew column alignment
expect {
	t = Render.render_table(["v", "x"], [["██", "y"]])
	t == "╭────┬───╮\n│ v  │ x │\n├────┼───┤\n│ ██ │ y │\n╰────┴───╯"
}

expect {
	t = Render.render_table(["a", "bb"], [["x", "y"], ["long", "z"]])
	t == "╭──────┬────╮\n│ a    │ bb │\n├──────┼────┤\n│ x    │ y  │\n│ long │ z  │\n╰──────┴────╯"
}

# a long detail is WORD-WRAPPED across continuation lines — full text kept (first
# and last words both present, no ellipsis), and the row spans more physical lines
# than an unwrapped single-row table would (3 borders + header + 1 data = 5)
expect {
	long = "Long EASY ride 90min-2h outdoor Z2 ONLY conversational the whole way no chasing wheels"
	t = Render.render_table(
		["day", "date", "type", "status", "detail", "id"],
		[["Sat", "2026-08-08", "endurance", "open", long, "18"]],
	)
	Str.contains(t, "Long EASY ride") and Str.contains(t, "chasing wheels") and List.len(Str.split_on(t, "\n")) > 5
}
# the whole table stays within the budget (the top border spans full width). Asserted
# against the constant, not a literal: hard-coding 80 made this fail the moment the budget
# moved, for no reason other than the number being written down twice.
expect {
	long = "Long EASY ride 90min-2h outdoor Z2 ONLY conversational the whole way no chasing wheels keep it truly easy today"
	t = Render.render_table(
		["day", "date", "type", "status", "detail", "id"],
		[["Sat", "2026-08-08", "endurance", "open", long, "18"]],
	)
	Render.display_width(List.get(Str.split_on(t, "\n"), 0).ok_or("")) <= Render.max_total
}
# ...and the budget still holds when the widest cell has NO break opportunity. The expect
# above wraps a spaced sentence, so it only ever exercised the word packer; a space-free
# token took the other arm of wrap_cell, which emitted it whole and overran the budget in
# silence (a season block is `2021-12-13..2022-02-10`, one token). Checks EVERY
# line, not just the top border: the border is built from the caps, so it can be legal
# while a data row it is supposed to bound is not.
expect {
	span = "2021-12-13..2022-02-10-and-a-tail-long-enough-that-it-cannot-possibly-fit"
	t = Render.render_table(
		["block", "wk", "sessions", "load/wk", "trend", "fit", "intensity", "ftp"],
		[[span, "71", "128", "315", "falling", "0.10", "54/15/31", "239-271"]],
	)
	List.all(Str.split_on(t, "\n"), |l| Render.display_width(l) <= Render.max_total)
}
# hard_break cuts at the cap and loses nothing
expect Render.hard_break("abcdefghij", 4) == ["abcd", "efgh", "ij"]
# ...and cuts on CHARACTER boundaries, not byte offsets. A 4-byte glyph is display-width
# 2, so a cap of 3 fits one glyph plus one ASCII column and never splits the glyph — the
# failure that would print a broken code point into the middle of a table.
expect Render.hard_break("🚴ab🚴", 3) == ["🚴a", "b🚴"]
# a token that already fits is returned untouched, so wrap_cell's fast path is unaffected
expect Render.hard_break("short", 12) == ["short"]
# the phrase distinguishes an exact streak from a truncated one, and stays silent
# where the number carries no information. The n=1/n=2 pair pins the suppression threshold
# — with only n=0 and n=16 tested, `n <= 1` could drift to `n <= 0` and ship ", 1 days".
expect Render.band_days_phrase(Unknown) == ""
expect Render.band_days_phrase(Known(0)) == ""
expect Render.band_days_phrase(Known(1)) == ""
expect Render.band_days_phrase(Known(2)) == ", 2 days in this band"
expect Render.band_days_phrase(Known(16)) == ", 16 days in this band"
# AtLeast prints a FLOOR. A bare "31" would present the window size as a measurement.
expect Render.band_days_phrase(AtLeast(31)) == ", 31+ days in this band"
expect Render.band_days_phrase(AtLeast(1)) == ""

# a short cell is rendered whole on one line — exact match proves no wrapping
expect {
	t = Render.render_table(["a"], [["short"]])
	t == "╭───────╮\n│ a     │\n├───────┤\n│ short │\n╰───────╯"
}

# pace: 10km in 3000s = 5:00/km; padded seconds; no distance -> "-"
expect Render.pace_per_dist(Metric, 10000.0, 3000) == "5:00" and Render.pace_per_dist(Metric, 10000.0, 3070) == "5:07" and Render.pace_per_dist(Metric, 0.0, 100) == "-"
# 10 km in 50:00 is 5:00/km and 8:03/mi. The imperial arm is asserted separately because
# the metric one divides by 1000.0 and would pass against a converter that ignored its
# units argument entirely.
expect Render.pace_per_dist(Imperial, 10000.0, 3000) == "8:03" and Render.pace_per_dist(Imperial, 0.0, 100) == "-"
# The conversion itself, both directions, so a wrong constant fails here rather than
# only inside a formatted sentence.
expect Render.dist_unit(Metric) == "km" and Render.dist_unit(Imperial) == "mi"
expect Render.pace_unit(Metric) == "min/km" and Render.pace_unit(Imperial) == "min/mi"
expect Render.dist_value(Metric, 1609.344) == 1.609344
expect Render.dist_value(Imperial, 1609.344) == 1.0
expect (Render.elev_value(Imperial, 30.48) - 100.0).abs() < 0.001
expect (Render.elev_value(Metric, 30.48) - 30.48).abs() < 0.001
expect Render.elev_unit(Imperial) == "ft" and Render.elev_unit(Metric) == "m"

expect {
	trend_phrases = [
		Render.form_trend_phrase(5.0, Known(4.2)),
		Render.form_trend_phrase(5.0, Known(-8.0)),
		Render.form_trend_phrase(5.0, Known(0.0)),
		Render.form_trend_phrase(5.0, Unknown),
	]
	band_phrases = [
		Render.band_days_phrase(Known(3)),
		Render.band_days_phrase(AtLeast(31)),
		Render.band_days_phrase(Unknown),
	]
	List.all(List.concat(trend_phrases, band_phrases), |p| !(Metrics.has_coaching_language(p)))
}

# the source guard: no string literal in any module of the engine, the
# core package or the strength package uses an internal term bare
# (core.Words.bare, the list and matcher the window's label gate runs).
# The scan itself skips what is never text: comments, expects, SQL, the
# columns a row decoder reads, the keys a json_ reader reads and SQL bind
# names. core/Words is left out, being the list itself. A load a power or
# heart-rate session scored stays "TSS" here, which is why the list leaves
# that term to the window's own rule.
expect {
	sources = [
		{ name: "Analyze", src: analyze_src },
		{ name: "Command", src: command_src },
		{ name: "Config", src: config_src },
		{ name: "Csv", src: csv_src },
		{ name: "Db", src: db_src },
		{ name: "Drain", src: drain_src },
		{ name: "Health", src: health_src },
		{ name: "Import", src: import_src },
		{ name: "Metrics", src: metrics_src },
		{ name: "OpenMeteo", src: open_meteo_src },
		{ name: "Output", src: output_src },
		{ name: "Plan", src: plan_src },
		{ name: "Render", src: render_src },
		{ name: "RenderActivity", src: render_activity_src },
		{ name: "RenderDoctor", src: render_doctor_src },
		{ name: "RenderFitness", src: render_fitness_src },
		{ name: "RenderPlan", src: render_plan_src },
		{ name: "RenderSync", src: render_sync_src },
		{ name: "RenderWeather", src: render_weather_src },
		{ name: "Report", src: report_src },
		{ name: "ReportHealth", src: report_health_src },
		{ name: "ReportReview", src: report_review_src },
		{ name: "ReportSeason", src: report_season_src },
		{ name: "ReportSessions", src: report_sessions_src },
		{ name: "ReportStrength", src: report_strength_src },
		{ name: "Schema", src: schema_src },
		{ name: "Setup", src: setup_src },
		{ name: "Sql", src: sql_src },
		{ name: "Strava", src: strava_src },
		{ name: "Streams", src: streams_src },
		{ name: "Strength", src: strength_src },
		{ name: "ThresholdTest", src: threshold_test_src },
		{ name: "main", src: main_src },
		{ name: "Curves", src: curves_src },
		{ name: "Dates", src: dates_src },
		{ name: "Durability", src: durability_src },
		{ name: "Fitness", src: fitness_src },
		{ name: "Intensity", src: intensity_src },
		{ name: "Intervals", src: intervals_src },
		{ name: "Pace", src: pace_src },
		{ name: "Progress", src: progress_src },
		{ name: "Projection", src: projection_src },
		{ name: "Scoring", src: scoring_src },
		{ name: "Targets", src: targets_src },
		{ name: "Thresholds", src: thresholds_src },
		{ name: "core/Bus", src: core_bus_src },
		{ name: "core/Fmt", src: core_fmt_src },
		{ name: "core/Load", src: core_load_src },
		{ name: "core/Route", src: core_route_src },
		{ name: "core/Series", src: core_series_src },
		{ name: "core/Sports", src: core_sports_src },
		{ name: "core/Units", src: core_units_src },
		{ name: "core/Weather", src: core_weather_src },
		{ name: "strength/Adapter", src: strength_adapter_src },
		{ name: "strength/Peloton", src: strength_peloton_src },
		{ name: "strength/StravaLog", src: strength_strava_log_src },
	]
	List.len(sources) == 56 and List.join(List.map(sources, |f| Words.findings(f.name, f.src))) == []
}

# a window with no session split against an unjudged threshold says nothing; one
# with two names them, their hours, why the split leaves them out and where
# to read what settles it
expect Render.unjudged_note(0, 0, []) == ""
expect Render.unjudged_note(2, 5400, ["Rowing", "VirtualRow"]) == "2 sessions (1.5 h) left out of the split: stride can't tell how hard they were, since it knows no hard rowing effort to compare them with; a recent race or best time told to stride (with your own numbers: `stride tell row 5000m/21:40`), or a heart-rate strap on one hard session, settles it"
# an athlete who rides hard and rows strapless is told of no hard rowing
# effort, never of no hard effort at all; two sports are both named
expect Render.unjudged_split_text(["Rowing"]) == "stride can't tell how hard it was: it knows no hard rowing effort to compare it with; a recent race or best time told to stride (with your own numbers: `stride tell row 5000m/21:40`), or a heart-rate strap on one hard session, settles it" and Str.contains(Render.unjudged_note(3, 3600, ["VirtualRide", "Rowing"]), "no hard cycling or rowing effort")
