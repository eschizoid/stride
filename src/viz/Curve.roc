import rr.Color
import rr.Draw
import rr.Text
import core.Bus
import core.Fit
import core.Fmt
import core.Sports
import core.Units
import core.Say
import BestsNote
import Career
import Chart
import Chrome
import Db
import DisplayScale
import Labels
import Marks
import Scene
import Scroll
import Segmented
import Theme
import Ui
import Wrap

Curve :: [].{
	# ── the power view (TAB) ────────────────────────────────────────────────
	# The power-duration curve: the athlete's best power for every duration
	# the curve's ladder has, on a log time axis from its shortest rung to
	# its longest (5 seconds to an hour on a power curve, 5 to 20 minutes on
	# a pace curve, whose axis reads pace with faster up). This window's
	# bests are a line in the sport's colour and the window before's a grey
	# one; the threshold the engine scores with is a dashed level named with
	# its value in the key, and a few points of this window's line carry
	# their values. A headline over the chart says what changed: which
	# durations held, and the largest fall and rise with their values; when
	# the engine reads no hard session behind either window's bests, that
	# they are easy efforts, and when it reads one behind only one window's,
	# that the two do not compare, each followed by what changed on steady
	# sessions instead (head_text). Beside the chart a table reads the bests
	# at its durations, now, before and the change, coloured by its
	# direction (teal a gain, coral a loss, grey the same), then a line on
	# where the threshold comes from and the critical power the bests fit,
	# and one sentence on what would lift the curve where it fell. Every
	# colour means one thing: the sport's this window, grey the window
	# before. The shapes and the strings come from one layout (story), so
	# the drawing, the label placer and the gate read the same positions.
	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		Marks.draw!(frame, shapes(model, measure))
		Scene.draw!(frame, model, scene(model, measure))
		Ok({})
	}

	# the marks under the text: the chips, the two cards, then the chart:
	# the grid, the window before's line, the threshold, this window's line
	# and its labelled points, and the key's samples
	shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	shapes = |model, measure| {
		crow = row_of(model)
		chips = List.join(List.map(controls(crow), |c| Segmented.shapes(c, model.mouse_x, model.mouse_y)))
		if has_records(model) {
			s = story(model, measure)
			curve_drawn = s.hidden == Drawn
			card_drawn = s.hidden != Both
			List.join([
				chips,
				if (curve_drawn) Marks.card(s.chart) else [],
				if (card_drawn) Marks.card(s.side) else [],
				if (card_drawn) note_shapes(s) else [],
				if (curve_drawn) Chart.shapes(series(s, now_role(model.curve.shown.fam))) else [],
			])
		} else {
			chips
		}
	}

	# the bests card's own marks: the hairline over the note, the note's
	# dots, and the scrollbar while its rows scroll
	note_shapes : Story -> List(Marks.Shape)
	note_shapes = |s| {
		x0 = s.side.x + inset
		rules = List.join(List.map(s.rules, |y| Marks.block({ x: x0, y, w: s.side.w - 2.0 * inset, h: Theme.hair_w }, Color.with_alpha(Theme.ink_faint, Theme.a_base))))
		List.join([rules, BestsNote.shapes(s.note, x0), Scroll.shapes(s.scroll.at, s.scroll.off, s.scroll.shown, s.scroll.total)])
	}

	# the chart as the chart module draws it
	series : Story, Chart.Role -> List(Chart.Series)
	series = |s, role| {
		p = s.plot
		told = (s.thr.map_ok(|t| t.told)) ?? Bool.False
		thr = match s.thr {
			Ok(t) => [thr_level(t.y, p.x, p.x + p.w, told)]
			Err(_) => []
		}
		keys = List.keep_oks(
			s.legend,
			|e|
				match e.kind {
					Now => Ok(Key({ x: e.x, y: (key_box(e)).y, role, beside: Bool.False }))
					Before => Ok(Key({ x: e.x, y: (key_box(e)).y, role: Compare, beside: Bool.False }))
					Thr => Ok(thr_level(e.y + legend_size / 2.0, e.x, (key_box(e)).x + (key_box(e)).w, told))
					Note | Aside => Err(NoSample)
				},
		)
		List.join([
			[
				Grid({ ys: List.map(s.ticks, |t| t.y), x0: p.x, x1: p.x + p.w }),
				TimeGrid({ xs: List.map(s.xs, |x| x.x), y0: p.y, y1: p.y + p.h }),
				Line({ pts: s.before, role: Compare, how: Straight }),
			],
			thr,
			[
				Line({ pts: s.now, role, how: Straight }),
				Dots({ pts: List.map(s.points, |q| q.at), size: Event, role }),
			],
			keys,
		])
	}

	# The threshold's level from x0 to x1 at y, on the chart and as its key's
	# sample: the dashed level a measured threshold is drawn as, or, for one
	# a told effort sets, the faded dash every view draws a value not
	# measured as (Chart's Carried), so the told number reads as an estimate.
	thr_level : F32, F32, F32, Bool -> Chart.Series
	thr_level = |y, x0, x1, told| if (told) Carried({ pts: [{ x: x0, y }, { x: x1, y }], role: thr_role }) else Level({ y, x0, x1, role: thr_role })

	# the threshold's dashed level, in the colour of form
	thr_role : Chart.Role
	thr_role = Form

	# a legend entry's sample, on its text's line (Marks' keys)
	key_box : Legend -> Labels.Rect
	key_box = |e| Marks.swatch_line_box(e.x, e.y, legend_size)

	# ── the durations and the bests ─────────────────────────────────────────
	# a duration of the curve's ladder, with each window's best at it: whole
	# watts, or the speed in m/s as the engine stored it (0 for none)
	Best : { secs : I64, now : F64, prev : F64 }

	# every rung of the ladder, shortest first, the record book listing them
	# all (Db.load_prs)
	bests_of : List(Db.PrRung), List(Db.CurvePt), List(Db.CurvePt) -> List(Best)
	bests_of = |prs, now, prev| List.map(prs, |pr| { secs: pr.secs, now: window_w(now, pr.secs), prev: window_w(prev, pr.secs) })

	model_bests : Ui.Model -> List(Best)
	model_bests = |model| bests_of(model.curve.prs, model.curve.pts, model.curve.prev)

	# the window's best at one duration as the curve carries it; 0 when it
	# has none
	window_w : List(Db.CurvePt), I64 -> F64
	window_w = |pts, secs|
		match List.find_first(pts, |c| c.dur_s == secs) {
			Ok(c) => c.watts
			Err(_) => 0.0
		}

	# a duration as the axis names it, "5s", "1m", "1h"; as the table names
	# it, "5 s", "1 min", "1 h"; as a word before power or pace,
	# "5-second", "20-minute"; and in words, "5 seconds", "1 minute"
	axis_name : I64 -> Str
	axis_name = |s| if (s < 60) "${I64.to_str(s)}s" else if (s < 3600 or s % 3600 != 0) "${I64.to_str(s // 60)}m" else "${I64.to_str(s // 3600)}h"

	row_name : I64 -> Str
	row_name = |s| if (s < 60) "${I64.to_str(s)} s" else if (s < 3600 or s % 3600 != 0) "${I64.to_str(s // 60)} min" else "${I64.to_str(s // 3600)} h"

	unit_word : I64 -> Str
	unit_word = |s| if (s < 60) "second" else "minute"

	unit_count : I64 -> I64
	unit_count = |s| if (s < 60) s else s // 60

	adjective : I64 -> Str
	adjective = |s| "${I64.to_str(unit_count(s))}-${unit_word(s)}"

	# durations as one phrase of adjectives: "5-second", "20- and 60-minute",
	# "5-, 15- and 30-second", and with both units each in full, "5-second
	# and 20-minute"
	adjectives : List(I64) -> Str
	adjectives = |secs| {
		n = List.len(secs)
		one_unit = List.all(secs, |s| unit_word(s) == unit_word((List.first(secs)) ?? s))
		joined = |parts| if (List.len(parts) <= 1) Str.join_with(parts, "") else "${Str.join_with(List.drop_last(parts, 1), ", ")} and ${(List.last(parts)) ?? ""}"
		if n == 0 {
			""
		} else if one_unit {
			unit = unit_word((List.first(secs)) ?? 0)
			"${joined(List.map(secs, |s| "${I64.to_str(unit_count(s))}-"))}${unit}"
		} else {
			joined(List.map(secs, adjective))
		}
	}

	# ── the change at a duration ───────────────────────────────────────────
	# This window's best against the window before's: a power best by the
	# percent it moved, whole, the same when that rounds to 0; a pace best by
	# the seconds its printed pace moved, the same when they print alike,
	# faster a gain. None when either window has no best there.
	Change : { text : Str, dir : [Up, Down, Same, Absent] }

	change_of : Str, [Metric, Imperial], Best -> Change
	change_of = |curve, units, b|
		if b.now <= 0 or b.prev <= 0 {
			{ text: absent, dir: Absent }
		} else {
			match Bus.curve_key(curve) {
				Power(_) => {
					pct = F64.round_to_i64_try((b.now - b.prev) * 100.0 / b.prev) ?? 0
					if (pct == 0) { text: same, dir: Same }
					else if (pct > 0) { text: "+${I64.to_str(pct)} %", dir: Up }
					else { text: "${I64.to_str(pct)} %", dir: Down }
				}
				Pace(sp) => {
					m = (pace_unit_for(units, sp)).m
					c = Say.pace_change(pace_secs(b.now, m) - pace_secs(b.prev, m))
					match c.dir {
						Faster => { text: c.text, dir: Up }
						Slower => { text: c.text, dir: Down }
						Same => { text: same, dir: Same }
					}
				}
			}
		}

	same : Str
	same = "same"

	# what a cell shows for a best its window does not hold
	absent : Str
	absent = "-"

	# teal for a gain, coral for a loss, the muted ink for the same
	change_col : [Up, Down, Same, Absent] -> Color.Rgba
	change_col = |dir|
		match dir {
			Up => Theme.tsb_c
			Down => Theme.loss_c
			_ => Theme.ink_muted
		}

	# how far a best moved, in thousandths of the window before's, the
	# measure the headline ranks the changes by on either curve
	moved : Best -> I64
	moved = |b| if (b.prev <= 0.0) 0 else F64.round_to_i64_try((b.now - b.prev) * 1000.0 / b.prev) ?? 0

	# ── the headline ────────────────────────────────────────────────────────
	# What changed, from the durations both windows hold a best at: those
	# whose change reads the same held, two or fewer named and more by their
	# span; then those that fell and those that rose (moved_s). With nothing
	# to compare, what the windows hold instead, one value said once when
	# every duration holds it.
	headline : Str, [Metric, Imperial], I64, List(Best) -> Str
	headline = |curve, units, days, bs| {
		kind = if (is_pace(curve)) "pace" else "power"
		v = |x| v_text(curve, units, x)
		both = List.keep_if(bs, |b| b.now > 0 and b.prev > 0)
		held = List.map(List.keep_if(both, |b| (change_of(curve, units, b)).dir == Same), |b| b.secs)
		downs = List.keep_if(both, |b| (change_of(curve, units, b)).dir == Down)
		ups = List.keep_if(both, |b| (change_of(curve, units, b)).dir == Up)
		nows = List.keep_if(bs, |b| b.now > 0)
		d = I64.to_str(days)
		if List.is_empty(both) {
			if List.is_empty(nows) {
				if (List.any(bs, |b| b.prev > 0)) "No ${kind} best in the last ${d} days - the grey line is the ${d} days before."
				else "No ${kind} best in the last ${I64.to_str(days * 2)} days - your bests on record are older."
			} else {
				first = (List.first(nows)) ?? { secs: 0, now: 0, prev: 0 }
				last = (List.last(nows)) ?? first
				if (List.len(nows) == 1) "Nothing in the ${d} days before to compare with: your best is ${v(first.now)} for ${in_words(first.secs)}."
				else if (v(first.now) == v(last.now)) "Nothing in the ${d} days before to compare with: your best ${kind} is ${v(first.now)} at every duration from ${in_words(first.secs)} to ${in_words(last.secs)}."
				else "Nothing in the ${d} days before to compare with: your ${kind} runs from ${v(first.now)} for ${in_words(first.secs)} to ${v(last.now)} for ${in_words(last.secs)}."
			}
		} else {
			verb = |n| if (n == 1) "is where it was" else "are where they were"
			# the durations that held: two or fewer by name, more by their span
			span = |xs| "from ${in_words((List.first(xs)) ?? 0)} to ${in_words((List.last(xs)) ?? 0)}"
			held_s =
				if (List.is_empty(held)) []
				else if (List.is_empty(downs) and List.is_empty(ups) and List.len(held) > 2) ["Every best held: your ${kind} is where it was ${span(held)}."]
				else if (List.is_empty(downs) and List.is_empty(ups)) ["Every best held: your ${adjectives(held)} ${kind} ${verb(List.len(held))}."]
				else if (List.len(held) > 2) ["Your ${kind} held at ${U64.to_str(List.len(held))} durations ${span(held)}."]
				else ["Your ${adjectives(held)} ${kind} ${verb(List.len(held))}."]
			pick = |xs, better| List.fold(
				xs,
				Err(NoneYet),
				|acc, b| match acc {
					Ok(a) if !(better(b, a)) => acc
					_ => Ok(b)
				},
			)
			# one direction's sentence: a single duration by name with both its
			# values; two by name, the one that moved most with both values and
			# the other by how much; more by their count among the durations
			# both windows hold, each run of durations that moved alike by how
			# much. The first direction said opens "Your <kind> is", the second
			# "It is".
			total = U64.to_str(List.len(both))
			mag = |b|
				match Bus.curve_key(curve) {
					Power(_) => "${I64.to_str(I64.abs(F64.round_to_i64_try((b.now - b.prev) * 100.0 / b.prev) ?? 0))}%"
					Pace(sp) => {
						m = (pace_unit_for(units, sp)).m
						"${I64.to_str(I64.abs(pace_secs(b.now, m) - pace_secs(b.prev, m)))} s"
					}
				}
			runs = |xs|
				List.fold(
					xs,
					[],
					|acc, b| match List.last(acc) {
						Ok(r) if r.mag == mag(b) => List.append(List.drop_last(acc, 1), { ..r, last: b.secs })
						_ => List.append(acc, { mag: mag(b), first: b.secs, last: b.secs })
					},
				)
			listed = |items| match List.last(items) {
				Ok(z) if List.len(items) > 1 => "${Str.join_with(List.drop_last(items, 1), ", ")}, and ${z}"
				_ => Str.join_with(items, "")
			}
			moved_s = |xs, better, word, lead| {
				match pick(xs, better) {
					Ok(b) if List.len(xs) == 1 => ["Your ${adjective(b.secs)} ${kind} is ${word}: ${v(b.now)} against ${v(b.prev)} before."]
					Ok(b) if List.len(xs) == 2 => {
						at = |x| if (x.secs == b.secs) "at ${in_words(x.secs)}, ${v(x.now)} against ${v(x.prev)}" else "at ${in_words(x.secs)}, by ${mag(x)}"
						["${lead} ${word} ${listed(List.map(xs, at))}."]
					}
					Ok(_) => {
						said = List.map(runs(xs), |r| if (r.first == r.last) "${r.mag} at ${in_words(r.first)}" else "${r.mag} at each from ${range_words(r.first, r.last)}")
						["${lead} ${word} at ${U64.to_str(List.len(xs))} of ${total} durations: ${listed(said)}."]
					}
					Err(_) => []
				}
			}
			fall = moved_s(downs, |b, a| moved(b) < moved(a), if (kind == "pace") "slower" else "down", "Your ${kind} is")
			rise = moved_s(ups, |b, a| moved(b) > moved(a), if (kind == "pace") "faster" else "up", if (List.is_empty(fall)) "Your ${kind} is" else "It is")
			Str.join_with(List.join([held_s, fall, rise]), " ")
		}
	}

	# ── the headline over easy efforts ──────────────────────────────────────
	# The engine reads how hard the sessions behind each window's bests were
	# (`bests_reading`, Db.FitRead.bests). When neither window held a hard
	# session, the bests are easy efforts rather than limits, and a change in
	# them is no change in what the athlete can do; when some of those
	# sessions carried no heart rate to split ("easy_untold"), the headline
	# says the bests read as easy where heart rate could tell; when only one
	# window held a hard session, the two windows' bests do not compare.
	# Where both windows hold a best, the headline says which, then what did
	# change: the engine's power or speed per heartbeat on steady sessions of
	# the sport (Db.CurveEff), this window against the one before, moving
	# when it moved by 2% or more; or, where the engine read none, its reason
	# (eff_sentence).
	easy_headline : Str, I64, Bool, Db.CurveEff -> Str
	easy_headline = |curve, days, untold, eff| {
		d = I64.to_str(days)
		first =
			if (untold) "No ${effort_noun(curve)} behind these bests, in the last ${d} days or the ${d} before, was hard where heart rate could tell, so they read as easy efforts, not your limits."
			else "No ${effort_noun(curve)} behind these bests, in the last ${d} days or the ${d} before, was hard, so they are easy efforts, not your limits."
		"${first} ${eff_sentence(curve, days, eff)}"
	}

	# one window held a hard session and the other did not: `now_hard` when
	# it was this window
	mixed_headline : Str, I64, Bool, Db.CurveEff -> Str
	mixed_headline = |curve, days, now_hard, eff| {
		d = I64.to_str(days)
		noun = effort_noun(curve)
		first =
			if (now_hard) "The last ${d} days held a hard ${noun} and the ${d} before did not, so their bests do not compare: the earlier ones are easy efforts, not your limits."
			else "The ${d} days before held a hard ${noun} and the last ${d} did not, so their bests do not compare: these are easy efforts, not your limits."
		"${first} ${eff_sentence(curve, days, eff)}"
	}

	# what changed on steady sessions, the sentence both headlines end with:
	# the change where the engine read one, else the engine's reason it read
	# none (a sport it never reads, too few sessions), else that it has none
	eff_sentence : Str, I64, Db.CurveEff -> Str
	eff_sentence = |curve, days, eff| {
		d = I64.to_str(days)
		if eff.known {
			per = if (eff.lens == "power") "power" else "speed"
			pct = F32.round_to_i64_try(F32.abs(eff.delta_pct)) ?? 0
			change =
				if (eff.delta_pct >= 2.0) "up ${I64.to_str(pct)}%"
				else if (eff.delta_pct <= -2.0) "down ${I64.to_str(pct)}%"
				else "within 2% of where it was"
			"On steady ${eff.name}, your ${per} per heartbeat is ${change} against the ${d} days before."
		} else if !(Str.is_empty(eff.reason)) {
			Db.sentence(eff.reason)
		} else {
			"Your ${if (is_pace(curve)) "speed" else "power"} per heartbeat on steady ${effort_noun(curve)}s has no reading to compare."
		}
	}

	# the headline the view writes: by the engine's reading of the two
	# windows, where both hold a best, the easy or the mixed one; else what
	# the bests the table lists did (table_rows)
	head_text : Str, [Metric, Imperial], I64, List(Best), Str, Db.CurveEff -> Str
	head_text = |curve, units, days, bs, bests, eff| {
		both = List.any(bs, |b| b.now > 0 and b.prev > 0)
		if (both and bests == "easy") easy_headline(curve, days, Bool.False, eff)
		else if (both and bests == "easy_untold") easy_headline(curve, days, Bool.True, eff)
		else if (both and bests == "hard_now_only") mixed_headline(curve, days, Bool.True, eff)
		else if (both and bests == "hard_before_only") mixed_headline(curve, days, Bool.False, eff)
		else headline(curve, units, days, table_rows(bs))
	}

	in_words : I64 -> Str
	in_words = |s| {
		n = unit_count(s)
		"${I64.to_str(n)} ${unit_word(s)}${if (n == 1) "" else "s"}"
	}

	# two durations as a span, the unit said once where both share it: "5 to
	# 20 minutes", "5 seconds to 5 minutes"
	range_words : I64, I64 -> Str
	range_words = |a, b| if (unit_word(a) == unit_word(b)) "${I64.to_str(unit_count(a))} to ${in_words(b)}" else "${in_words(a)} to ${in_words(b)}"

	# What the card advises (advice_text), except on a pace curve at one
	# setting with no best in the window while the sessions at its other
	# setting hold some (the engine's `other_place_sessions`), where it says
	# where the window's sessions were and names the toggle that draws them,
	# rather than asking for a session the athlete already did.
	split_advice : Str, [Metric, Imperial], I64, List(Best), Db.CurveInfo -> Str
	split_advice = |curve, units, days, bs, info|
		if (is_pace(curve) and Bus.curve_setting(curve) != "" and info.other_place > 0 and List.all(bs, |b| b.now <= 0)) split_line(curve, days, info.other_place)
		else advice_text(curve, units, days, bs, info.bests)

	# the sessions of the window at the curve's other setting, and the
	# setting toggle's word that draws them
	split_line : Str, I64, I64 -> Str
	split_line = |curve, days, other| {
		held = if (other == 1) "1 ${effort_noun(curve)}" else "${I64.to_str(other)} ${effort_noun(curve)}s"
		were = if (other == 1) "was" else "were"
		own = Bus.curve_setting(curve)
		there = Sports.other_setting(
			Sports.canonical(
				match Bus.curve_key(curve) {
					Pace(sp) => sp
					Power(fam) => fam
				},
			),
			own,
		)
		"Your ${held} of the ${now_name(days)} ${were} ${Sports.setting_where(there)}, so this curve ${Sports.setting_where(own)} has none - ${there} on the toggle draws them."
	}

	# ── what the curve shows ──────────────────────────────────────────────
	# The line under the source, by the engine's reading of the two windows:
	# over bests that are easy efforts in both ("easy", "easy_untold"), that
	# the curve shows the power or pace the athlete's easy sessions hold; any
	# other reading, what the curve shows and why (suggestion).
	advice_text : Str, [Metric, Imperial], I64, List(Best), Str -> Str
	advice_text = |curve, units, days, bs, bests| {
		easy = bests == "easy" or bests == "easy_untold"
		some = List.any(bs, |b| b.now > 0)
		gap = List.any(bs, |b| b.now <= 0)
		noun = effort_noun(curve)
		kind = if (is_pace(curve)) "pace" else "power"
		if (easy and some and !gap) "These bests come from easy ${noun}s: the curve shows the ${kind} your easy ${noun}s hold at each duration, not a limit."
		else if (easy and some) suggestion(curve, units, days, List.map(bs, |b| { ..b, prev: 0 }))
		else suggestion(curve, units, days, bs)
	}

	# What the curve shows and why, never what would move it (ADR 0012): no
	# curve when no best is in the window; a curve level at every duration,
	# or level from its shortest rung on, as its values are written, says no
	# effort went past that best over those durations; a duration with no best
	# says the window holds none there; with an earlier window to compare, how
	# many of the durations the table lists (table_rows) fell against it, or
	# that nothing fell; with none, that there is nothing to compare with.
	suggestion : Str, [Metric, Imperial], I64, List(Best) -> Str
	suggestion = |curve, units, days, bs| {
		noun = effort_noun(curve)
		pace = is_pace(curve)
		window = "in the last ${I64.to_str(days)} days"
		present = List.keep_if(bs, |b| b.now > 0)
		missing = List.keep_if(bs, |b| b.now <= 0)
		first = List.first(bs) ?? { secs: 0, now: 0, prev: 0 }
		shown = v_text(curve, units, first.now)
		level = List.fold(bs, { run: [], open: Bool.True }, |st, b| if (st.open and b.now > 0 and v_text(curve, units, b.now) == shown) { run: List.append(st.run, b), open: Bool.True } else { ..st, open: Bool.False })
		last = List.last(level.run) ?? first
		span = range_words(first.secs, last.secs)
		if List.is_empty(present) {
			"No ${noun} ${window} was recorded with ${if (pace) "its distance" else "a power meter"}, so this window has no curve."
		} else if List.len(level.run) >= 2 and List.len(level.run) == List.len(bs) {
			"Every duration from ${span} reads ${shown}: no ${noun} went ${if (pace) "faster" else "higher"}, even for ${in_words(first.secs)}."
		} else if List.len(level.run) >= 2 {
			"No effort under ${in_words(last.secs)} ${window} went ${if (pace) "faster than" else "above"} ${shown}, so the curve is flat from ${span}."
		} else {
			match List.last(missing) {
				Ok(b) => "No ${adjective(b.secs)} ${noun} ${window} holds a best, so the curve has none there."
				Err(_) =>
					if List.any(bs, |b| b.prev > 0) {
						rows = table_rows(bs)
						fell = List.len(List.keep_if(rows, |b| (change_of(curve, units, b)).dir == Down))
						if (fell == 0) "Nothing fell against the ${I64.to_str(days)} days before."
						else "${fell.to_str()} of ${List.len(rows).to_str()} durations fell against the ${I64.to_str(days)} days before."
					} else {
						"Every duration holds a best; the ${I64.to_str(days)} days before hold none to compare with."
					}
			}
		}
	}

	# ── the threshold and critical power ───────────────────────────────────
	# The threshold the chart draws, in the curve's own units, and its name
	# in the key: none when the engine's answer could not be read, names no
	# threshold, or the sport's speed never scores. One a told effort sets is
	# named "told" (ADR 0032), and one derived from bests heart rate judged
	# none of "unjudged".
	threshold : Str, [Metric, Imperial], Db.CurveInfo -> Try({ v : F64, label : Str, told : Bool }, [NoThreshold])
	threshold = |curve, units, info| {
		pace = is_pace(curve)
		v = info.thr
		scores =
			match Bus.curve_key(curve) {
				Pace(sp) => Sports.speed_scores(Sports.population_family(sp))
				Power(_) => Bool.True
			}
		if (info.thr_known and info.fit.ok and scores and v > 0.0) Ok({ v, label: "${if (info.told) "told " else ""}${if (pace) "threshold" else "FTP"} ${thr_text(curve, units, info.thr)}${if (info.unjudged and !(info.told)) ", ${Say.not_confirmed}" else ""}", told: info.told })
		else Err(NoThreshold)
	}

	# How to tell stride one recent effort for a sport, in setup's words
	# (Sports.tell_effort_how), which the note reads in the coach's words
	# beside a coach agent and as a terminal step without one (Say.step).
	tell_words : Str -> Str
	tell_words = |sport| Sports.tell_effort_how(sport)

	# The word `stride tell` takes for the sport whose threshold a
	# curve draws, "" where no told effort sets one (ADR 0032): a ride's
	# power, an erg's power or pace, a road run's pace and a pool swim's
	# pace, never a treadmill run, a trail run, open water or the rows on
	# the water.
	told_sport : Str -> Str
	told_sport = |curve| {
		at = Bus.curve_setting(curve)
		own = |sp| List.contains(Sports.own_pace_types, sp)
		match Bus.curve_key(curve) {
			Power(fam) =>
				if (fam == Sports.on_water_population or at == "water") ""
				else if (Sports.population_family(fam) == "Ride") "ride"
				else if (Sports.population_family(fam) == "Rowing") "row"
				else ""
			Pace(sp) => {
				head = Sports.family_head(sp)
				if (head == "Rowing") "row"
				else if (head == "Run" and !(own(sp)) and at != "treadmill") "run"
				else if (head == "Swim" and !(own(sp)) and at != "open water") "swim"
				else ""
			}
		}
	}

	# The name and signal of doctor's threshold row for a curve's told
	# sport, named as doctor names its rows (Sports.setting_name at the
	# sport's default setting): an erg's pace curve reads the erg's FTP, so
	# its row is the power one.
	told_row : Str -> Db.ToldRow
	told_row = |curve| {
		sport = told_sport(curve)
		if (sport == "ride") { name: Sports.setting_name("Ride", ""), signal: "power" }
		else if (sport == "row") { name: Sports.setting_name("Rowing", ""), signal: "power" }
		else if (sport == "run") { name: Sports.setting_name("Run", ""), signal: "pace" }
		else if (sport == "swim") { name: Sports.setting_name("Swim", ""), signal: "pace" }
		else { name: "", signal: "" }
	}

	# Doctor's words for where a told threshold on the curve comes from: the
	# evidence of its THRESHOLDS item, the effort, its day and the relation,
	# then what replaces it, split where doctor joins them. The item is the
	# row doctor names as told for the curve's sport, told apart from a
	# second row of the same name by its value's word, FTP for power and
	# pace for a pace. None until doctor answers, and none when doctor names
	# no told row for the sport.
	told_words_of : Str, Db.HealthRead -> List(Str)
	told_words_of = |curve, health|
		match health {
			Read(d) => {
				want = told_row(curve)
				word = if (want.signal == "power") "FTP " else "pace "
				told = want.name != "" and List.contains(d.told, want)
				items = List.join(List.map(List.keep_if(d.areas, |a| a.area == "THRESHOLDS"), |a| a.items))
				match List.first(List.keep_if(items, |i| i.label == want.name and Str.starts_with(i.value, word) and Str.is_empty(i.reason_code))) {
					Ok(i) if told => List.keep_if(List.map(Str.split_on(i.evidence, "; "), Str.trim), |t| t != "")
					_ => []
				}
			}
			_ => []
		}

	# Doctor's words for a threshold on the curve derived from bests heart
	# rate judged none of (the source `unjudged`): the evidence of its
	# THRESHOLDS item, then what settles it, the item's `next`, each split
	# where doctor joins them, found as told_words_of finds a told row's.
	# None until doctor answers, and none for a curve no told sport names;
	# the view says unjudged_words then, the engine's sentence for the
	# curve's family (core Say.unconfirmed_why).
	unjudged_words : Str -> Str
	unjudged_words = |curve|
		Say.unconfirmed_why(
			match Bus.curve_key(curve) {
				Pace(sp) => Sports.population_family(Sports.canonical(sp))
				Power(fam) => Sports.population_family(Sports.canonical(fam))
			},
		)

	unjudged_words_of : Str, Db.HealthRead -> List(Str)
	unjudged_words_of = |curve, health|
		match health {
			Read(d) => {
				want = told_row(curve)
				word = if (want.signal == "power") "FTP " else "pace "
				items = List.join(List.map(List.keep_if(d.areas, |a| a.area == "THRESHOLDS"), |a| a.items))
				match List.first(List.keep_if(items, |i| want.name != "" and i.label == want.name and Str.starts_with(i.value, word) and i.reason_code == "unjudged")) {
					Ok(i) => List.keep_if(List.map(List.join([Str.split_on(i.evidence, "; "), Str.split_on(i.next, "; ")]), Str.trim), |t| t != "")
					_ => []
				}
			}
			_ => []
		}

	# The note under the table (BestsNote): the top line's verdict on the
	# threshold as a status (top_line, by the same rule), then why and what
	# would set it as at most two bullets, each the engine's sentence or the
	# view's own as it stands in the top line, split where the line joins
	# them; then, where a bullet is free, the critical power or pace the
	# window's 5 to 20-minute bests give with a usable fit, or, when the
	# engine has no fit because too few of those bests came from a hard
	# effort (easy_only), what would set one, an effort of the curve's own
	# sport. A sport whose speed never scores (a walk, a hike) uses no
	# critical pace, so its note asks for none. A best covering more moving
	# time than its rung, read between a sparse recording's samples or
	# inside a swim's longer lap, is named in the engine's own sentence as
	# the data note (span_note). A threshold a told effort sets says so in
	# its status, and doctor's words for the effort it comes from are its
	# bullets (told_words_of). A curve with no threshold, in a sport a told
	# effort could still set one for by setup's rule (`tell`: no measured
	# threshold ever, nothing told or declined), keeps its first bullet and
	# says how to tell stride one recent effort in setup's own words
	# (Sports.tell_effort_how).
	note_of : Str, [Metric, Imperial], I64, Db.CurveInfo, List(Best) -> BestsNote.Note
	note_of = |curve, units, days, info, bs| {
		fits = fit_bests(bs)
		pace = is_pace(curve)
		verb = effort_verb(curve)
		swim = pace and verb == "swim"
		thr_name = if (pace) "threshold pace" else "FTP"
		thr_v = F64.round_to_i64_try(if (pace) (info.thr * 1000.0) else info.thr) ?? 0
		shown = thr_text(curve, units, info.thr)
		# the engine's answer, over its fixed days (Db.Due)
		due = info.due.due
		unscored_speed =
			match Bus.curve_key(curve) {
				Pace(sp) => if (Sports.speed_scores(Sports.population_family(sp))) "" else Sports.plain_name(sp)
				Power(_) => ""
			}
		tell = if (info.tell and told_sport(curve) != "") [tell_words(told_sport(curve))] else []
		then_tell = |bullets| if (List.is_empty(tell)) bullets else List.concat(List.take_first(bullets, 1), tell)
		head =
			if !(info.thr_known) or !(info.fit.ok) {
				{ status: "Your ${thr_name} could not be read from stride", tone: Attention, bullets: ["press R to try again, or update stride"] }
			} else if unscored_speed != "" {
				{ status: "No threshold pace for ${unscored_speed}", tone: Unused, bullets: ["its speed follows the ground more than the effort, so it scores on heart rate, a rating or relative effort"] }
			} else if thr_v <= 0 and info.why != "" {
				{ status: "No ${thr_name} yet", tone: Attention, bullets: then_tell(List.keep_if([info.why, info.next], |t| t != "")) }
			} else if thr_v <= 0 and swim {
				{ status: "No ${thr_name} yet", tone: Attention, bullets: then_tell([Sports.css_how]) }
			} else if thr_v <= 0 {
				test_way = if (pace and verb == "run") ", or run 5 km as fast as you can and mark it as a test" else " to set one"
				how_first = if (pace) "without stopping" else "hard"
				{ status: "No ${thr_name} yet", tone: Attention, bullets: then_tell(["${verb} 20 minutes ${how_first} twice within 60 days${test_way}"]) }
			} else if info.told {
				{ status: "told ${thr_name} ${shown}", tone: Set, bullets: info.told_words }
			} else if info.unjudged {
				{ status: "${thr_name} ${shown}, ${Say.not_confirmed}", tone: Attention, bullets: if (List.is_empty(info.told_words)) [unjudged_words(curve)] else info.told_words }
			} else if due {
				{ status: "Test due: ${thr_name} now ${shown}", tone: Attention, bullets: List.keep_if([info.due.reason, info.due.next], |t| t != "") }
			} else if info.from_test {
				{ status: "${thr_name} ${shown}", tone: Set, bullets: ["set by your test on ${short_day(info.test.date)}"] }
			} else if info.test.value > 0.0 {
				above = if (pace) "faster" else "higher"
				from = if (swim) "your 400 m and 200 m efforts" else "your best 20 minutes"
				{ status: "${thr_name} ${shown}", tone: Set, bullets: ["from ${from} of the last 60 days, ${above} than your test on ${short_day(info.test.date)}"] }
			} else {
				{ status: "${thr_name} ${shown}, no test due", tone: Set, bullets: [] }
			}
		cp = F64.round_to_i64_try(if (pace) (info.fit.cp * 1000.0) else info.fit.cp) ?? 0
		named = if (pace) "critical pace" else "critical power"
		used =
			match Bus.curve_key(curve) {
				Pace(sp) => Sports.speed_scores(sp)
				Power(_) => Bool.True
			}
		extra =
			if (fit_usable_for(curve, info.fit) and info.thr_known and cp > 0 and !(List.is_empty(fits))) ["${named} ${thr_text(curve, units, info.fit.cp)}, from ${bests_named(fits)}"]
			else if (info.easy_only and used and !(List.is_empty(fits))) ["no ${named} yet: too few of ${bests_named(fits)} of the ${now_name(days)} were all-out efforts. A 3-minute and a 12-minute all-out effort in one ${effort_noun(curve)} would set it"]
			else []
		{
			status: BestsNote.raised(head.status),
			tone: head.tone,
			bullets: List.map(List.take_first(List.concat(head.bullets, extra), BestsNote.most_bullets), BestsNote.sentence),
			data: info.span_note,
		}
	}

	# a note as the window says it: each step in the coach's words beside a
	# coach agent and each command read as a terminal step without one
	spoken_note : Bool, BestsNote.Note -> BestsNote.Note
	spoken_note = |agent, n| { ..n, status: Say.step(agent, n.status), bullets: List.map(n.bullets, |b| Say.step_marked(agent, b)), data: Say.step_marked(agent, n.data) }

	# the window's bests the fit reads: this window's bests that exist at
	# the durations the engine's fit reads (core Fit.fit_secs), never the
	# curve's other rungs, its 15-minute one among them
	fit_bests : List(Best) -> List(I64)
	fit_bests = |bs| List.map(List.keep_if(bs, |b| b.now > 0 and List.any(Fit.fit_secs, |s| s.to_i64_wrap() == b.secs)), |b| b.secs)

	# ── the table's rows ────────────────────────────────────────────────────
	# the durations the bests card's table reads: every rung the chart
	# plots but card_skips
	table_rows : List(Best) -> List(Best)
	table_rows = |bs| List.keep_if(bs, |b| b.secs != card_skips)

	# The rung the bests card leaves out, in seconds: the 15-minute power
	# best. Beside the coach panel, at 650 by 494 points, the card holds the
	# other eight power rungs with its note's status line in view, and a
	# ninth row pushes that line out of it. The 15-minute best stays a point
	# on the curve, which says what its row would, and a row of `stride
	# power-curve`'s table and JSON.
	card_skips : I64
	card_skips = 900

	# whether text names a duration, by its words ("10 minutes") or as an
	# adjective ("10-minute"), a space before either so 15 seconds never
	# names 5
	names_secs : Str, I64 -> Bool
	names_secs = |said, secs| Str.contains(" ${said}", " ${in_words(secs)}") or Str.contains(" ${said}", " ${adjective(secs)}")

	# a best as its cell prints it: watts with their unit, or the pace bare,
	# its unit in the column's head; absent for none
	cell : Str, [Metric, Imperial], F64 -> Str
	cell = |curve, units, v|
		if (v <= 0.0) absent
		else if (is_pace(curve)) num_text(curve, units, v)
		else v_text(curve, units, v)

	# a column's head: its name, and on a pace curve the pace's unit
	col_head : Str, [Metric, Imperial], Str -> Str
	col_head = |curve, units, name| if (is_pace(curve)) "${name} ${col_unit(curve, units)}" else name

	# ── the points that carry their values ─────────────────────────────────
	# this window's shortest and longest bests and its 5 and 20-minute ones,
	# each where the ladder has it
	labelled_secs : List(Best) -> List(I64)
	labelled_secs = |bs| {
		nows = List.keep_if(bs, |b| b.now > 0)
		want = List.join([List.map(List.take_first(nows, 1), |b| b.secs), [300, 1200], List.map(List.take_last(nows, 1), |b| b.secs)])
		List.map(List.keep_if(nows, |b| List.contains(want, b.secs)), |b| b.secs)
	}

	# ── the layout the drawing, the scene and the gate share ───────────────
	# The lead sentence from body_top, across the content's whole width at
	# the lead's size (Theme.lead_size: one step down below a Full view, as
	# beside the coach panel), and whole: it never ends in three dots. Under
	# it the chart's card and the bests card, in one of two arrangements
	# chosen by the width alone (docs/design.md, rule 4):
	#
	# - side by side, the chart at the left and the bests card at the right,
	#   their tops and their bottoms level, both down to the hint row,
	#   wherever the chart keeps chart_least_w beside the card. The card is
	#   as wide as its table needs and at least side_share of the content,
	#   at most side_most, and widens to side_most where that lets its rows
	#   fit and the chart still keeps chart_least_w: the chart gives up width
	#   and height first;
	# - stacked, the chart over the bests card, both the content's width,
	#   where the chart cannot keep chart_least_w beside it. The card is as
	#   tall as its rows and the chart takes the rest, down to its least:
	#   chart_least, less where the card would keep under card_least, but
	#   never less than its key's rows and a plot of plot_least take
	#   (chart_need).
	#
	# A card whose rows outrun it keeps the note right under the table and
	# the curve's line after it, so its status shows first; then it
	# scrolls: its heading and column names stay, and its rows below them
	# show from the athlete's offset (StateCurve's bests_off), a whole row at
	# a time, with a scrollbar inside its edge and the rows it hides counted
	# at its left on lines of their own (Scroll's scrolling card).
	#
	# The card's rows under its column names: the table's, one per rung,
	# the pace's unit named once in the card's title; the curve's line,
	# what would lift it, in the muted ink; a hairline; then the note
	# (BestsNote). In the chart's card, the key's rows at its top, a name
	# too wide for its row wrapping onto the next, then the plot, the
	# duration names under it and the axis's caption under them; the value
	# scale's labels in a gutter left of the plot.
	Legend : { kind : [Now, Before, Thr, Note, Aside], label : Str, x : F32, y : F32 }

	Tick : { label : Str, y : F32 }

	Point : { at : Chart.Pt, text : Str }

	TRow : { name : Str, now : Str, prev : Str, change : Change, y : F32 }

	Cols : { name_x : F32, now_x : F32, prev_x : F32, chg_x : F32 }

	# a row of the bests card under its column names, and its height
	Line : [Cell(Best), Advice(Str), Rule, Said(BestsNote.Row)]

	Body : { line : Line, h : F32, dy : F32 }

	# where the card's rows scroll: the first shown, how many show, how many
	# there are, and the strip they show in
	Shown : { off : U64, shown : U64, total : U64, hinted : Bool, at : { x : F32, top : F32, bottom : F32, hint_x : F32 }, rows_bottom : F32 }

	Story : {
		head : List(Str),
		lead : F32,
		lead_pitch : F32,
		stacked : Bool,
		chart : Labels.Rect,
		side : Labels.Rect,
		legend : List(Legend),
		plot : Labels.Rect,
		ticks : List(Tick),
		xs : List({ secs : I64, x : F32, label : Str }),
		now : List(Chart.Pt),
		before : List(Chart.Pt),
		points : List(Point),
		thr : Try({ y : F32, label : Str, told : Bool }, [NoThreshold]),
		cols : Cols,
		head_y : F32,
		rows : List(TRow),
		advice : List({ text : Str, y : F32 }),
		rules : List(F32),
		note : List({ row : BestsNote.Row, y : F32 }),
		said : BestsNote.Note,
		scroll : Shown,
		caption_y : F32,
		caption_lines : List(Str),
		# what a window too short for both cards leaves out (hidden_line)
		hidden : Hidden,
	}

	# Where the stacked chart and the bests card do not both fit, the chart
	# gives way: the card keeps its rows, its count and its note, and one
	# line takes the chart's place. Where the card cannot show one row and
	# its count either, it gives way too, and the line counts the bests.
	Hidden : [Drawn, Curve, Both]

	# the line in the place of what gave way, none while both are drawn
	hidden_line : Hidden, U64 -> Str
	hidden_line = |h, n|
		match h {
			Drawn => ""
			Curve => "the curve is hidden - make the window taller"
			Both => "your bests, ${U64.to_str(n)} durations - make the window taller"
		}

	# the height of the line in the chart's place
	hidden_h : F32
	hidden_h = 22

	legend_size : F32
	legend_size = 13.0

	# a note under the key, as the window before's with no session in it
	aside_size : F32
	aside_size = 11.0

	legend_pitch : F32
	legend_pitch = 20.0

	table_size : F32
	table_size = 13.0

	table_pitch : F32
	table_pitch = 20.0

	note_size : F32
	note_size = 13.0

	note_pitch : F32
	note_pitch = 18.0

	inset : F32
	inset = 16.0

	col_gap : F32
	col_gap = 12.0

	side_share : F32
	side_share = 0.28

	side_most : F32
	side_most = 340.0

	cards_gap : F32
	cards_gap = 16.0

	# the room above the curve's line, and the hairline's row with the line
	# at rule_at in it
	advice_gap : F32
	advice_gap = 10.0

	rule_h : F32
	rule_h = 18.0

	rule_at : F32
	rule_at = 8.0

	# the card's heading and column names above its rows, and its foot
	card_head : F32
	card_head = 44.0 + table_pitch

	card_foot : F32
	card_foot = 10.0

	# the least the chart's card keeps under the lead, which the bests card
	# gives way to; and the least width it keeps beside the bests card
	chart_least : F32
	chart_least = 150.0

	# the least height the plot keeps inside the chart's card, so its scale
	# names two steps apart
	plot_least : F32
	plot_least = 40.0

	# the least the stacked bests card keeps, which the chart gives way to
	# down to chart_need: its heading, three rows, a count's line and its foot
	card_least : F32
	card_least = card_head + 3.0 * table_pitch + Scroll.more_room + card_foot

	chart_least_w : F32
	chart_least_w = 150.0

	caption : Str
	caption = "how long the effort lasted"

	caption_pitch : F32
	caption_pitch = 14.0

	# The bests card's rows `w` wide: the table's, the curve's line wrapped,
	# the hairline, then the note's.
	card_rows : List(Best), { ws : List(BestsNote.Sized), gap : F32 }, BestsNote.Measured, F32, Bool -> List(Body)
	card_rows = |bs, advice, note, w, late| {
		cells = List.map(table_rows(bs), |b| { line: Cell(b), h: table_pitch, dy: 0.0 })
		lines = List.map_with_index(List.map(BestsNote.lines_of(advice.ws, advice.gap, w), |rs| Str.join_with(List.map(rs, |r| r.text), " ")), |l, i| { line: Advice(l), h: note_pitch + (if (i == 0) advice_gap else 0.0), dy: if (i == 0) advice_gap else 0.0 })
		noted = List.map(BestsNote.rows_at(note, w, All), |r| { line: Said(r), h: r.h, dy: 0.0 })
		rule = [{ line: Rule, h: rule_h, dy: rule_at }]
		if (late) List.join([cells, rule, noted, lines]) else List.join([cells, lines, rule, noted])
	}

	# a line of the threshold's section: the rule over the note, or the note
	in_section : Body -> Bool
	in_section = |l|
		match l.line {
			Rule => Bool.True
			Said(_) => Bool.True
			_ => Bool.False
		}

	# the card's height for its rows: its heading, the rows and its foot
	need_of : List(Body) -> F32
	need_of = |ls| card_head + Scroll.px_total(List.map(ls, |l| l.h)) + card_foot

	# The key, flowing in rows across a chart card from x0 to x1, its first
	# row at y: this window, the window before, the threshold. The note an
	# empty window before leaves stands under the key, wrapped to the card,
	# whole, at aside_size in the faint ink: it names no mark.
	key_of : Scene.Measure, Str, I64, List(Best), Try({ v : F64, label : Str, told : Bool }, [NoThreshold]), F32, F32, F32 -> List(Legend)
	key_of = |measure, curve, days, bs, thr, x0, x1, y| {
		note_all = wrap_to(measure, "${prev_name(days)}: ${no_sessions(curve)}", aside_size, Prose, x1 - x0)
		key_note = List.map(note_all, |l| { kind: Aside, label: l })
		items0 = List.join([
			if (List.any(bs, |b| b.now > 0)) [{ kind: Now, label: now_name(days) }] else [],
			if (List.any(bs, |b| b.prev > 0)) [{ kind: Before, label: prev_name(days) }] else [],
			match thr {
				Ok(t) => [{ kind: Thr, label: t.label }]
				Err(_) => []
			},
			if (List.any(bs, |b| b.prev > 0)) [] else key_note,
		])
		# a name too wide for a row beside its sample, as on a narrow chart,
		# keeps its first words there and its rest on rows of their own
		items = List.join(
			List.map(
				items0,
				|it|
					if it.kind == Note or it.kind == Aside {
						[it]
					} else {
						parts = wrap_to(measure, it.label, legend_size, Prose, x1 - x0 - Marks.line_room)
						List.concat([{ kind: it.kind, label: (List.first(parts)) ?? it.label }], List.map(List.drop_first(parts, 1), |l| { kind: Note, label: l }))
					},
			),
		)
		(
			List.fold(
				items,
				{ x: x0, y, out: [] },
				|acc, it| {
					w = (if (it.kind == Note or it.kind == Aside) 0.0 else Marks.line_room) + measure(it.label, if (it.kind == Aside) aside_size else legend_size, Prose)
					at = if (acc.x > x0 and (it.kind == Note or it.kind == Aside or acc.x + w > x1)) { x: x0, y: acc.y + legend_pitch } else { x: acc.x, y: acc.y }
					{ x: if (it.kind == Note or it.kind == Aside) x1 + 1.0 else at.x + w + 20.0, y: at.y, out: List.append(acc.out, { kind: it.kind, label: it.label, x: at.x, y: at.y }) }
				},
			)
		).out
	}

	# the least height of a chart card whose top is at y: its key's rows, a
	# plot of plot_least, the duration names and the caption under it
	chart_need : List(Legend), F32 -> F32
	chart_need = |legend, y| {
		key_bot = List.fold(legend, y, |a, e| F32.max(a, e.y + legend_size))
		key_bot - y + 26.0 + plot_least + 6.0 + Theme.tick_size + Theme.tick_gap + 24.0
	}

	story : Ui.Model, Scene.Measure -> Story
	story = |model, measure| {
		curve = model.curve.shown.fam
		units = model.units
		days = model.curve.shown.days
		win = model.win
		bs = model_bests(model)
		info = { ..model.curve.info, why: Say.step_marked(Chrome.answers(model), model.curve.info.why), next: Say.step_marked(Chrome.answers(model), model.curve.info.next), told_words: if (model.curve.info.unjudged) unjudged_words_of(curve, Db.spoken(Chrome.answers(model), model.health.read)) else told_words_of(curve, Db.spoken(Chrome.answers(model), model.health.read)), tell: List.contains(model.curve.owed, told_sport(curve)) }
		left = Theme.edge_l
		right = Theme.right_edge(win.w)
		content = right - left
		lead = Theme.lead_size(win.w)
		lead_pitch = Theme.lead_pitch(win.w)
		head = wrap_to(measure, head_text(curve, units, days, bs, model.curve.info.bests, model.curve.info.eff), lead, Prose, content)
		top = Theme.body_top + (title_row_of(model)).drop + U64.to_f32(U64.max(1, List.len(head))) * lead_pitch + 10.0
		bottom = win.h - 44.0
		# the table's columns, right to left from the side card's inner edge
		trs = table_rows(bs)
		rows0 = List.map(trs, |b| { name: row_name(b.secs), now: cell(curve, units, b.now), prev: cell(curve, units, b.prev), change: change_of(curve, units, b) })
		widest = |strs| List.fold(strs, 0.0, |a, t| F32.max(a, measure(t, table_size, Data)))
		name_w = widest(List.append(List.map(rows0, |r| r.name), "effort"))
		now_w = widest(List.append(List.map(rows0, |r| r.now), "now"))
		prev_w = widest(List.append(List.map(rows0, |r| r.prev), "before"))
		chg_w = widest(List.append(List.map(rows0, |r| r.change.text), "change"))
		need = 2.0 * inset + name_w + now_w + prev_w + chg_w + 3.0 * col_gap
		side_w0 = F32.max(need, F32.min(side_most, content * side_share))
		said = spoken_note(Chrome.answers(model), note_of(curve, units, days, info, bs))
		# the note's and the curve line's words, measured once for every width
		# the card is weighed at
		note_ws = BestsNote.measured(measure, said)
		advice = { ws: List.map(Wrap.phrases(split_advice(curve, units, days, bs, info)), |t| { text: t, face: Prose, w: measure(t, note_size, Prose) }), gap: BestsNote.space_w(measure, note_size) }
		# the key across either chart card, whose rows the chart's least height
		# holds over its plot (chart_need)
		thr = threshold(curve, units, info)
		pair_w = content - side_w0 - cards_gap
		key0 = key_of(measure, curve, days, bs, thr, left + inset, left + pair_w - inset, top + 14.0)
		# side by side wherever the chart keeps its least width beside the card
		wide = pair_w >= chart_least_w and bottom - top >= chart_need(key0, top)
		# the stacked chart's key and least height, weighed only where it stacks
		key_stack = if (wide) [] else key_of(measure, curve, days, bs, thr, left + inset, right - inset, top + 14.0)
		chart_low = if (wide) 0.0 else F32.max(chart_need(key_stack, top), F32.min(chart_least, bottom - top - cards_gap - card_least))
		# each arrangement's rows laid out only where it is weighed
		beside0 = if (wide) card_rows(bs, advice, note_ws, side_w0 - 2.0 * inset, Bool.False) else []
		fits0 = wide and top + need_of(beside0) <= bottom
		# a card whose rows outrun it widens to side_most, where the chart
		# keeps chart_least_w beside it
		side_w1 = F32.max(side_w0, side_most)
		wider = wide and !fits0 and side_w1 > side_w0 and content - side_w1 - cards_gap >= chart_least_w
		beside1 = if (wider) card_rows(bs, advice, note_ws, side_w1 - 2.0 * inset, Bool.False) else []
		fits1 = wider and top + need_of(beside1) <= bottom
		side_w = if (wider) side_w1 else side_w0
		# a card that still outruns its height keeps the note under the table
		# and the curve's line after it, so the status shows first
		beside = if (fits1) beside1 else if (fits0 or !wide) beside0 else card_rows(bs, advice, note_ws, side_w - 2.0 * inset, Bool.True)
		key_pair = if (wider) key_of(measure, curve, days, bs, thr, left + inset, right - side_w1 - cards_gap - inset, top + 14.0) else key0
		under0 = if (wide) [] else card_rows(bs, advice, note_ws, content - 2.0 * inset, Bool.False)
		under = if (wide or top + chart_low + cards_gap + need_of(under0) <= bottom) under0 else card_rows(bs, advice, note_ws, content - 2.0 * inset, Bool.True)
		stacked = !wide
		ls = if (stacked) under else beside
		# a card shows one row only with both its counts, as when scrolled to
		# its end, and any of its rows, a note's taller one too, can be that row
		one_h = card_head + List.fold(ls, table_pitch, |a, l| F32.max(a, l.h)) + 2.0 * Scroll.more_room + card_foot
		gone =
			if (!stacked or Chrome.keeps_charts(win) or top + chart_need(key_stack, top) + cards_gap + one_h <= bottom) Drawn
			else if (top + hidden_h + cards_gap + one_h <= bottom) Curve
			else Both
		side_y = if (gone == Drawn) F32.max(top + chart_low + cards_gap, bottom - need_of(ls)) else top + hidden_h + cards_gap
		side = if (stacked) { x: left, y: side_y, w: content, h: bottom - side_y } else { x: right - side_w, y: top, w: side_w, h: bottom - top }
		chart = if (gone != Drawn) { x: left, y: top, w: content, h: hidden_h } else if (stacked) { x: left, y: top, w: content, h: side.y - cards_gap - top } else { x: left, y: top, w: side.x - cards_gap - left, h: bottom - top }
		chg_x = side.x + side.w - inset
		prev_x = chg_x - chg_w - col_gap
		now_x = prev_x - prev_w - col_gap
		cols = { name_x: side.x + inset, now_x, prev_x, chg_x }
		head_y = side.y + 44.0
		# the rows the card shows: all of them where they fit; else, where
		# three rows and both counts still fit above it, the threshold's
		# section (the rule and the note) keeps its place at the card's foot,
		# and the rows above it scroll from the athlete's offset
		# in the room left by the lines that count the rows hidden above and
		# below (Scroll.more_room), whole rows only
		body_top = head_y + table_pitch
		room_all = side.y + side.h - card_foot - body_top
		fits = Scroll.px_total(List.map(ls, |l| l.h)) <= room_all
		section = if (fits) [] else List.keep_if(ls, in_section)
		section_h = Scroll.px_total(List.map(section, |l| l.h))
		keeps = !(fits) and room_all - section_h >= 3.0 * table_pitch + 2.0 * Scroll.more_room
		kept = if (keeps) section else []
		rows_of = if (keeps) List.drop_if(ls, in_section) else ls
		heights = List.map(rows_of, |l| l.h)
		room_rows = room_all - Scroll.px_total(List.map(kept, |l| l.h))
		# the count below takes a line while rows are hidden, the count above
		# one more while the card is scrolled
		below_room = if (fits) room_rows else room_rows - Scroll.more_room
		off0 = if (fits) 0 else U64.min(model.curve.bests_off, Scroll.last_offset(heights, below_room))
		strip_top = if (off0 > 0) body_top + Scroll.more_room else body_top
		room = if (off0 > 0) below_room - Scroll.more_room else below_room
		off = if (fits) 0 else U64.min(model.curve.bests_off, Scroll.last_offset(heights, room))
		# only whole rows: where not even one fits, none, and the count alone
		first_n = Scroll.shown(heights, off, room)
		shown = if (fits) List.len(rows_of) else if (Scroll.px_total(List.take_first(List.drop_first(heights, off), first_n)) > room) first_n - 1 else first_n
		rows_h = Scroll.px_total(List.take_first(List.drop_first(heights, off), shown))
		rows_bottom = F32.min(strip_top + rows_h, side.y + side.h - card_foot - Scroll.more_room - Scroll.px_total(List.map(kept, |l| l.h)))
		scroll = { off, shown, total: List.len(rows_of), hinted: !(fits), at: Scroll.card_at(side, strip_top, strip_top + room), rows_bottom }
		below_n = List.len(rows_of) - off - shown
		section_top = rows_bottom + (if (below_n > 0) Scroll.more_room else 0.0)
		lay = |items, y0| (List.fold(items, { y: y0, out: [] }, |acc, l| { y: acc.y + l.h, out: List.append(acc.out, { line: l.line, y: acc.y + l.dy }) })).out
		placed = List.concat(lay(List.take_first(List.drop_first(rows_of, off), shown), strip_top), lay(kept, section_top))
		rows = List.keep_oks(
			placed,
			|p| match p.line {
				Cell(b) => Ok({ name: row_name(b.secs), now: cell(curve, units, b.now), prev: cell(curve, units, b.prev), change: change_of(curve, units, b), y: p.y })
				_ => Err(NotACell)
			},
		)
		advice_lines = List.keep_oks(
			placed,
			|p| match p.line {
				Advice(t) => Ok({ text: t, y: p.y })
				_ => Err(NotAdvice)
			},
		)
		rules = List.keep_oks(
			placed,
			|p| match p.line {
				Rule => Ok(p.y)
				_ => Err(NotARule)
			},
		)
		note = List.keep_oks(
			placed,
			|p| match p.line {
				Said(r) => Ok({ row: r, y: p.y })
				_ => Err(NotSaid)
			},
		)
		legend = if (stacked) key_stack else key_pair
		key_bot = List.fold(legend, chart.y, |a, e| F32.max(a, e.y + legend_size))
		# the axis's caption, wrapped to a chart too narrow for it on one line
		caption_lines = wrap_to(measure, caption, 12.0, Prose, chart.w - 2.0 * inset)
		caption_y = chart.y + chart.h - 12.0 - 12.0 - caption_pitch * U64.to_f32(U64.max(1, List.len(caption_lines)) - 1)
		p_top = key_bot + 26.0
		p_bot = caption_y - 6.0 - Theme.tick_size - Theme.tick_gap
		axis = y_axis(curve, units, bs, thr, p_bot - p_top)
		probe = { x: 0.0, y: p_top, w: 1.0, h: p_bot - p_top }
		gutter = List.fold(ticks_of(axis, probe), 0.0, |a, t| F32.max(a, measure(t.label, Theme.tick_size, Data)))
		plot = { x: chart.x + inset + gutter + Theme.tick_gap, y: p_top, w: chart.x + chart.w - inset - 6.0 - (chart.x + inset + gutter + Theme.tick_gap), h: p_bot - p_top }
		xs = x_axis(bs, plot)
		x_of = |secs| (List.find_first(xs, |x| x.secs == secs)).map_ok(|x| x.x) ?? plot.x
		y_of = |v| y_in(axis, plot, v)
		now = List.map(List.keep_if(bs, |b| b.now > 0), |b| { x: x_of(b.secs), y: y_of(b.now) })
		before = List.map(List.keep_if(bs, |b| b.prev > 0), |b| { x: x_of(b.secs), y: y_of(b.prev) })
		points = List.keep_oks(
			labelled_secs(bs),
			|secs| match List.find_first(bs, |b| b.secs == secs) {
				Ok(b) => Ok({ at: { x: x_of(b.secs), y: y_of(b.now) }, text: v_text(curve, units, b.now) })
				Err(_) => Err(NotOnLadder)
			},
		)
		{
			head,
			lead,
			lead_pitch,
			stacked,
			chart,
			side,
			legend,
			plot,
			ticks: ticks_of(axis, plot),
			xs,
			now,
			before,
			points,
			thr: thr.map_ok(|t| { y: y_of(t.v), label: t.label, told: t.told }),
			cols,
			head_y,
			rows,
			advice: advice_lines,
			rules,
			note,
			said,
			scroll,
			caption_y,
			caption_lines,
			hidden: gone,
		}
	}

	# the furthest the bests card scrolls: its last offset, 0 where its rows
	# fit (story)
	bests_last : Ui.Model, Scene.Measure -> U64
	bests_last = |model, measure|
		if has_records(model) {
			s = story({ ..model, curve: { ..model.curve, bests_off: 1000000 } }, measure)
			s.scroll.off
		} else {
			0
		}

	# whether a wheel at a point moves the bests card: the point is on the
	# card and the card has rows to scroll
	wheels_card : Ui.Model, Scene.Measure, F32, F32 -> Bool
	wheels_card = |model, measure, x, y|
		if has_records(model) {
			s = story(model, measure)
			c = s.side
			s.hidden != Both and x >= c.x and x <= c.x + c.w and y >= c.y and y <= c.y + c.h and s.scroll.shown < s.scroll.total
		} else {
			Bool.False
		}

	now_name : I64 -> Str
	now_name = |days| "last ${I64.to_str(days)} days"

	prev_name : I64 -> Str
	prev_name = |days| "the ${I64.to_str(days)} days before"

	# What a window before with nothing in it lacked, named for the sport
	# and for what a best on this curve is read from: a power best from a
	# power meter's stream, a pace best from a stream of distance over time.
	# That window can hold sessions of the sport recorded without either.
	no_sessions : Str -> Str
	no_sessions = |curve| {
		v = effort_verb(curve)
		what = if (v == "ride") "no rides" else if (v == "row") "no rowing" else if (v == "run") "no runs" else if (v == "walk") "no walks" else if (v == "hike") "no hikes" else if (v == "swim") "no swims" else "no sessions"
		if (is_pace(curve)) "${what} with a recorded pace" else "${what} with a power meter"
	}

	# ── the axes ────────────────────────────────────────────────────────────
	# The duration axis: each rung at its logarithm's place between the
	# shortest and the longest, pad_x inside the plot's ends, so 5 to 15
	# seconds stands as far apart as 20 to 60 minutes; a ladder of one rung
	# stands at the middle.
	x_axis : List(Best), Labels.Rect -> List({ secs : I64, x : F32, label : Str })
	x_axis = |bs, plot| {
		lo = log_of((List.first(bs)).map_ok(|b| b.secs) ?? 1)
		hi = log_of((List.last(bs)).map_ok(|b| b.secs) ?? 1)
		span = plot.w - 2.0 * pad_x
		List.map(bs, |b| { secs: b.secs, x: if (hi > lo) (plot.x + pad_x + (log_of(b.secs) - lo) / (hi - lo) * span) else plot.x + plot.w / 2.0, label: axis_name(b.secs) })
	}

	pad_x : F32
	pad_x = 10.0

	# the natural logarithm of a duration in seconds: the powers of two in
	# it, ln_2 each, and the rest m in [1, 2) by the series
	# 2 (t + t^3/3 + t^5/5 + ...), t = (m - 1) / (m + 1), which at t under
	# a third is exact to well inside a pixel at any plot width
	log_of : I64 -> F32
	log_of = |secs| {
		x = I64.to_f32(I64.max(secs, 1))
		halved = List.fold(List.repeat({}, 40), { m: x, k: 0.0 }, |acc, _u| if (acc.m >= 2.0) { m: acc.m / 2.0, k: acc.k + 1.0 } else acc)
		t = (halved.m - 1.0) / (halved.m + 1.0)
		t2 = t * t
		sum = 1.0 + t2 * List.fold([11.0, 9.0, 7.0, 5.0, 3.0], 0.0, |acc, n| 1.0 / n + t2 * acc)
		halved.k * ln_2 + 2.0 * t * sum
	}

	ln_2 : F32
	ln_2 = 0.6931472

	# this window's role: the sport's colour, for a power family or a pace
	# sport, at every setting the key names (Bus.curve_base)
	now_role : Str -> Chart.Role
	now_role = |key| Sport(Str.drop_prefix(Bus.curve_base(key), "pace:"))

	# The value axis. A power axis is in watts from a round step under the
	# lowest value to one over the highest, the threshold counted among the
	# values; a pace axis is in pace (Chart.pace_axis), the faster up. With no
	# value the axis has no span and names nothing.
	Axis : [Watts({ scale : Chart.Scale, step : F32 }), Pace({ scale : Chart.Scale, dist : F32, unit : Str }), NoAxis]

	y_axis : Str, [Metric, Imperial], List(Best), Try({ v : F64, label : Str, told : Bool }, [NoThreshold]), F32 -> Axis
	y_axis = |curve, units, bs, thr, h| {
		vals = List.join([
			List.map(bs, |b| b.now),
			List.map(bs, |b| b.prev),
			match thr {
				Ok(t) => [t.v]
				Err(_) => []
			},
		])
		vs = List.map(List.keep_if(vals, |v| v > 0.0), F64.to_f32_wrap)
		most = Chart.pace_most(h)
		if List.is_empty(vs) {
			NoAxis
		} else {
			lo = List.fold(vs, 1000000000.0, F32.min)
			hi = List.fold(vs, 0.0, F32.max)
			match Bus.curve_key(curve) {
				Power(_) => {
					s = Chart.padded(lo, hi, 20.0)
					step = Chart.nice_step(s, most)
					margin = (s.hi - s.lo) * 0.06
					Watts({ scale: { lo: F32.max(0.0, F32.div_floor_by(s.lo - margin, step) * step), hi: 0.0 - F32.div_floor_by(0.0 - (s.hi + margin), step) * step }, step })
				}
				Pace(sp) => {
					u = pace_unit_for(units, sp)
					dist = F64.to_f32_wrap(u.m)
					# never the short three-tick axis, whose slowest value may stand
					# past its bottom tick: every line here keeps inside the plot
					ax = Chart.pace_axis(Chart.pace_of(dist, hi), Chart.pace_of(dist, lo), U64.max(4, most))
					if (ax.scale.hi > ax.scale.lo) Pace({ scale: ax.scale, dist, unit: u.label }) else NoAxis
				}
			}
		}
	}

	# a value's height on the axis: watts in proportion, a speed at the
	# height of the pace it is
	y_in : Axis, Labels.Rect, F64 -> F32
	y_in = |axis, plot, v|
		match axis {
			Watts(a) => Chart.y_at(a.scale, plot, F64.to_f32_wrap(v))
			Pace(a) => Chart.pace_y(a.scale, plot, Chart.pace_of(a.dist, F64.to_f32_wrap(v)))
			NoAxis => plot.y + plot.h / 2.0
		}

	# the axis's labels, bottom up, the unit once on the top one
	ticks_of : Axis, Labels.Rect -> List(Tick)
	ticks_of = |axis, plot|
		match axis {
			Watts(a) => List.map(Chart.ticks(a.scale, plot, a.step, Watts), |t| { label: t.label, y: t.y })
			Pace(a) => List.map(Chart.pace_ticks(a.scale, plot, Chart.pace_most(plot.h), a.unit), |t| { label: t.label, y: t.y })
			NoAxis => []
		}

	# the rows with values on record or in either window: every rung at
	# zero IS the no-records state, since the loader materializes every rung
	has_records : Ui.Model -> Bool
	has_records = |model| !(List.is_empty(model.curve.prs)) and List.fold(model.curve.prs, 0.I64, |a, pr| a + pr.w) != 0

	# where the view's body starts, under the chips: the XP rail's hover
	# band on this view begins here
	plot_top : F32
	plot_top = Theme.body_top

	# ── every string the view writes, placed ───────────────────────────────
	# Fixed text everywhere but the points' values, which take the first
	# spot around their dot that is clear (Chart.value_spots) or are left
	# out; the layout keeps the fixed text apart, and the gate proves it.
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| {
		# one layout for the text and what it keeps off
		laid = if (has_records(model)) Ok(story(model, measure)) else Err(NoRecords)
		Labels.place(texts(model, measure, laid), obstacles(model, measure, laid))
	}

	# What the points' values keep off: the chrome, the dots and the
	# threshold's dashed level as boxes, so no value stands on the level,
	# whose dashes would cut through its digits; the two windows' lines as
	# lines, which a value crosses only where no spot avoids them.
	obstacles : Ui.Model, Scene.Measure, Try(Story, [NoRecords]) -> Labels.Obstacles
	obstacles = |model, measure, laid|
		match laid {
			Ok(s) => {
				segs = |pts| List.map2(List.drop_last(pts, 1), List.drop_first(pts, 1), |a, b| { x0: a.x, y0: a.y, x1: b.x, y1: b.y })
				{ boxes: List.join([Chrome.boxes(model, measure), List.map(s.points, |q| dot_box(q.at)), level_box(s)]), segs: List.concat(segs(s.now), segs(s.before)) }
			}

			Err(_) => { boxes: [], segs: [] }
		}

	# the threshold's dashed level across the plot, as thick as it is drawn;
	# none without a threshold
	level_box : Story -> List(Labels.Rect)
	level_box = |s|
		match s.thr {
			Ok(t) => [{ x: s.plot.x, y: t.y - Theme.line_w / 2.0, w: s.plot.w, h: Theme.line_w }]
			Err(_) => []
		}

	dot_box : Chart.Pt -> Labels.Rect
	dot_box = |at| {
		r = Marks.dot_r(Mid)
		{ x: at.x - r, y: at.y - r, w: 2.0 * r, h: 2.0 * r }
	}

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	texts : Ui.Model, Scene.Measure, Try(Story, [NoRecords]) -> List(Labels.Label(Scene.Item))
	texts = |model, measure, laid| {
		panel = Labels.panel(model.win)
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		crow = row_of(model)
		head = List.concat(
			Chrome.title_texts(measure, model.win.w, title_row_of(model), panel),
			Chrome.foot(model, measure, hint_text),
		)
		chips = List.join([Segmented.texts(crow.sports, measure, []), Segmented.texts(crow.range, measure, List.map(model.subs, |s| s.chip)), Segmented.texts(crow.modes, measure, []), Segmented.texts(crow.toggle, measure, [])])
		none = wrap_item(measure, Scene.data(none_text(model), 14.0, Theme.ink_muted), none_room(model.win.w))
		body =
			match laid {
				Ok(s) => story_texts(model, measure, s)
				Err(_) => List.map_with_index(none, |it, k| fix(it, 36.0, 110.0 + (title_row_of(model)).drop + U64.to_f32(k) * 20.0, Left, panel))
			}
		List.join([head, chips, body])
	}

	story_texts : Ui.Model, Scene.Measure, Story -> List(Labels.Label(Scene.Item))
	story_texts = |model, measure, s| {
		curve = model.curve.shown.fam
		units = model.units
		panel = Labels.panel(model.win)
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		faint = Theme.ink_faint
		muted = Theme.ink_muted
		head = List.map_with_index(s.head, |l, i| fix(Scene.prose(l, s.lead, Theme.ink), Theme.edge_l, Theme.body_top + (title_row_of(model)).drop + U64.to_f32(i) * s.lead_pitch, Left, panel))
		legend = List.map(s.legend, |e| if (e.kind == Aside) fix(Scene.prose(e.label, aside_size, faint), e.x, e.y + (legend_size - aside_size) / 2.0, Left, s.chart) else fix(Scene.prose(e.label, legend_size, muted), if (e.kind == Note) e.x else Marks.label_x(key_box(e)), e.y, Left, s.chart))
		ticks = List.map(s.ticks, |t| fix(Scene.data(t.label, Theme.tick_size, faint), s.plot.x - Theme.tick_gap, t.y - Theme.tick_size / 2.0, Right, s.chart))
		# a duration whose name would cover a labelled point's dot, as on a
		# short plot whose point sits on its floor, gives way
		dot_r = Marks.dot_r(Mid)
		on_dot = |x| {
			hw = measure(x.label, Theme.tick_size, Data) / 2.0
			box = { x: x.x - hw, y: s.plot.y + s.plot.h + Theme.tick_gap, w: 2.0 * hw, h: Theme.tick_size }
			List.any(s.points, |q| Labels.intersects(box, { x: q.at.x - dot_r, y: q.at.y - dot_r, w: 2.0 * dot_r, h: 2.0 * dot_r }))
		}
		xs = List.map(List.keep_if(roomy(measure, s.xs), |x| !(on_dot(x))), |x| fix(Scene.data(x.label, Theme.tick_size, faint), x.x, s.plot.y + s.plot.h + Theme.tick_gap, Center, s.chart))
		cap = List.map_with_index(s.caption_lines, |l, i| fix(Scene.prose(l, 12.0, faint), s.chart.x + s.chart.w / 2.0, s.caption_y + caption_pitch * U64.to_f32(i), Center, s.chart))
		# a point's value stays inside the plot's right edge, so the newest
		# point's label never reaches the card's edge
		value_room = { ..s.chart, w: s.plot.x + s.plot.w - s.chart.x }
		newest = List.fold(s.points, 0.0, |a, q| F32.max(a, q.at.x))
		first_newest = List.find_first_index(s.points, |q| q.at.x >= newest) ?? 0
		edge_spot = |q, i| if (q.at.x >= newest and i == first_newest) [{ x: s.plot.x + s.plot.w, y: q.at.y - Marks.dot_r(Mid) - Theme.label_gap - Theme.value_size, align: Right }] else []
		# a value whose spots above and below its dot meet the threshold's
		# level or a value beside it stands beside its dot instead
		beside = |q| {
			r = Marks.dot_r(Mid) + Theme.label_gap
			[{ x: q.at.x + r, y: q.at.y - Theme.value_size / 2.0, align: Left }, { x: q.at.x - r, y: q.at.y - Theme.value_size / 2.0, align: Right }]
		}
		# the values are placed from the longest duration back, since a point
		# near the plot's right edge has the fewest spots inside it
		last = List.len(s.points)
		points = List.map_with_index(s.points, |q, i| Scene.free(measure, Chart.value_item(q.text), List.join([edge_spot(q, i), Chart.value_spots(q.at), beside(q)]), 2 + last - i, value_room))
		c = s.cols
		side = s.side
		title = [fix(Scene.prose(col_head(curve, units, "your bests"), 15.0, Theme.ink), side.x + inset, side.y + 14.0, Left, side)]
		loading = if (model.reloading) [fix(Scene.data(loading_note, 11.0, muted), side.x + side.w - inset, side.y + 16.0, Right, side)] else []
		col = |t, x, y, colr| fix(Scene.data(t, table_size, colr), x, y, Right, side)
		heads = [
			fix(Scene.data("effort", table_size, faint), c.name_x, s.head_y, Left, side),
			col("now", c.now_x, s.head_y, faint),
			col("before", c.prev_x, s.head_y, faint),
			col("change", c.chg_x, s.head_y, faint),
		]
		rows = List.join(
			List.map(
				s.rows,
				|r| [
					fix(Scene.data(r.name, table_size, Theme.ink), c.name_x, r.y, Left, side),
					col(r.now, c.now_x, r.y, if (r.now == absent) faint else Theme.ink),
					col(r.prev, c.prev_x, r.y, faint),
					col(r.change.text, c.chg_x, r.y, change_col(r.change.dir)),
				],
			),
		)
		advice = List.map(s.advice, |l| fix(Scene.prose(l.text, note_size, muted), side.x + inset, l.y, Left, side))
		note = BestsNote.texts(measure, s.note, side.x + inset, side)
		hints = if (s.scroll.hinted and !(model.reloading)) Scroll.hints(measure, { ..s.scroll.at, bottom: s.scroll.rows_bottom }, s.scroll.off, s.scroll.shown, s.scroll.total, side) else []
		gone = hidden_line(s.hidden, List.len(table_rows(model_bests(model))))
		line = if (gone == "") [] else [fix(Scene.prose(gone, 13.0, faint), s.chart.x, s.chart.y + 4.0, Left, panel)]
		curve_texts = if (s.hidden == Drawn) List.join([legend, ticks, xs, cap, points]) else line
		card_texts = if (s.hidden == Both) [] else List.join([title, loading, heads, rows, advice, note, hints])
		List.join([head, curve_texts, card_texts])
	}

	# The duration names a plot has room for: from the left, each that
	# starts name_gap past the last one kept ends, the longest always kept
	# and the one before it dropped when they meet.
	roomy : Scene.Measure, List({ secs : I64, x : F32, label : Str }) -> List({ secs : I64, x : F32, label : Str })
	roomy = |measure, xs| {
		half = |t| measure(t.label, Theme.tick_size, Data) / 2.0
		clear = |a, b| a.x + half(a) + name_gap <= b.x - half(b)
		kept = List.fold(
			xs,
			[],
			|acc, t| match List.last(acc) {
				Ok(k) => if (clear(k, t)) List.append(acc, t) else acc
				Err(_) => [t]
			},
		)
		match (List.last(xs), List.last(kept)) {
			(Ok(l), Ok(k)) if l.secs != k.secs => List.append(List.keep_if(kept, |t| clear(t, l)), l)
			_ => kept
		}
	}

	name_gap : F32
	name_gap = 6.0

	# the shapes no text may cover but its own: the pills and the XP rail,
	# the chips, and with records on file the two cards, the labelled dots
	# and the key's samples
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure| {
		chips = List.join(List.map(controls(row_of(model)), Segmented.marks))
		chrome_chips = List.concat(Chrome.marks(model), chips)
		if has_records(model) {
			s = story(model, measure)
			dots = List.map(s.points, |q| { key: "the dot of '${q.text}'", box: dot_box(q.at) })
			samples = List.keep_oks(s.legend, |e| if (e.kind == Note or e.kind == Aside) Err(NoSample) else Ok({ key: "the ${e.label} sample", box: key_box(e) }))
			cards = List.concat(if (s.hidden == Drawn) [{ key: "the chart card", box: s.chart }] else [], if (s.hidden == Both) [] else [{ key: "the table card", box: s.side }])
			List.join([chrome_chips, cards, if (s.hidden == Drawn) List.concat(dots, samples) else []])
		} else {
			chrome_chips
		}
	}

	hint_text : Str
	hint_text = "1/2/3 or click a window   TAB ${Chrome.tab_word(1)}   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	loading_note : Str
	loading_note = "loading"

	# a line wrapped between words to a width in a face (Wrap.to_room)
	wrap_to : Scene.Measure, Str, F32, Scene.Face, F32 -> List(Str)
	wrap_to = |measure, s, size, face, room| Wrap.to_room(measure, s, size, face, room)

	# A threshold or a critical power or speed as it prints, from the
	# engine's own F64, so it reads as health, settings and the terminal read
	# it (v_text)
	thr_text : Str, [Metric, Imperial], F64 -> Str
	thr_text = |curve, units, x| v_text(curve, units, x)

	# a value as it prints: whole watts, or the pace in the sport's own unit
	# from the speed as stored, by the engine's own rule (pace_secs)
	v_text : Str, [Metric, Imperial], F64 -> Str
	v_text = |curve, units, v|
		match Bus.curve_key(curve) {
			Power(_) => Db.num_unit(F64.round_to_i64_try(v) ?? 0, "W")
			Pace(sp) => {
				u = pace_unit_for(units, sp)
				"${Fmt.mmss(pace_secs(v, u.m))} ${u.label}"
			}
		}

	# a value as a column prints it: whole watts grouped by thousands, or
	# the pace with no unit, which the column's header names once
	num_text : Str, [Metric, Imperial], F64 -> Str
	num_text = |curve, units, v|
		match Bus.curve_key(curve) {
			Power(_) => Db.grouped(F64.round_to_i64_try(v) ?? 0)
			Pace(sp) => Fmt.mmss(pace_secs(v, (pace_unit_for(units, sp)).m))
		}

	# the unit the columns' headers name: W, or the pace's own unit
	col_unit : Str, [Metric, Imperial] -> Str
	col_unit = |curve, units|
		match Bus.curve_key(curve) {
			Power(_) => "W"
			Pace(sp) => (pace_unit_for(units, sp)).label
		}

	# one effort of the curve's sport as a noun: a ride, a row, a run, a
	# walk, a hike, a swim, or a session for a sport no family holds
	effort_noun : Str -> Str
	effort_noun = |curve| {
		v = effort_verb(curve)
		if (v == "go") "session" else v
	}

	# the verb for one effort of the curve's sport
	effort_verb : Str -> Str
	effort_verb = |curve| {
		hike = match Bus.curve_key(curve) {
			Power(f) => f == "Hike"
			Pace(sp) => sp == "Hike"
		}
		fam = match Bus.curve_key(curve) {
			Power(f) => Sports.population_family(f)
			Pace(sp) => Sports.canonical(Sports.population_family(sp))
		}
		if (hike) "hike" else if (fam == "Ride") "ride" else if (fam == "Rowing") "row" else if (fam == "Run") "run" else if (fam == "Walk") "walk" else if (fam == "Swim") "swim" else "go"
	}

	# ── the top line ────────────────────────────────────────────────────────
	# The threshold the engine scores the curve with and whether a test is
	# due, the engine's answer (Db.Due): over the engine's fixed days,
	# whatever window the view shows, so the power, health and settings tabs
	# give one answer. A due line says the engine's reason and what sets a
	# new threshold. An answer from the engine that is missing, or lacks the
	# threshold or the fit, is said as such and claims nothing else. A test
	# stays in force for the engine's 90 days and stands in for the fit. A
	# curve the engine answered with no threshold says the engine's reason
	# and what sets one (`why`); an engine that gave no reason leaves the
	# rule itself: two 20-minute bests within 60 days set the derived one,
	# on foot a marked 5 km time trial sets it too, and a swimmer's is
	# critical swim speed, set by a hard 400 m and a faster 200 m between
	# rests in two swims within 60 days or by a marked css test. A pace
	# curve of a sport whose speed never scores (Sports.speed_scores: a walk, a hike)
	# has no threshold to get, and names what scores it instead.
	TestNote : { text : Str, due : Bool }

	top_line : Str, [Metric, Imperial], I64, Db.CurveInfo, List(I64) -> TestNote
	top_line = |curve, units, _days, info, _bests| {
		pace = is_pace(curve)
		verb = effort_verb(curve)
		# a swimmer's threshold pace is critical swim speed, read from a 400 m
		# and a 200 m rather than from 20 minutes
		swim = pace and verb == "swim"
		thr_name = if (pace) "threshold pace" else "FTP"
		thr_v = F64.round_to_i64_try(if (pace) (info.thr * 1000.0) else info.thr) ?? 0
		shown = thr_text(curve, units, info.thr)
		# the engine's answer, over its fixed days (Db.Due)
		due = info.due.due
		unscored_speed =
			match Bus.curve_key(curve) {
				Pace(sp) => if (Sports.speed_scores(Sports.population_family(sp))) "" else Sports.plain_name(sp)
				Power(_) => ""
			}
		if !(info.thr_known) or !(info.fit.ok) {
			{ text: "Your ${thr_name} could not be read from stride - press R to try again, or update stride", due: Bool.False }
		} else if unscored_speed != "" {
			{ text: "No threshold pace for ${unscored_speed} - its speed follows the ground more than the effort, so it scores on heart rate, a rating or relative effort", due: Bool.False }
		} else if thr_v <= 0 and info.why != "" {
			why = if (info.next == "") info.why else "${info.why}; ${info.next}"
			{ text: "No ${thr_name} yet - ${why}", due: Bool.True }
		} else if thr_v <= 0 and swim {
			{ text: "No ${thr_name} yet - ${Sports.css_how}", due: Bool.True }
		} else if thr_v <= 0 {
			test_way = if (pace and verb == "run") ", or run 5 km as fast as you can and mark it as a test" else " to set one"
			how_first = if (pace) "without stopping" else "hard"
			{ text: "No ${thr_name} yet - ${verb} 20 minutes ${how_first} twice within 60 days${test_way}", due: Bool.True }
		} else if info.told {
			{ text: Str.join_with(List.prepend(info.told_words, "Told ${thr_name} ${shown}"), " - "), due: Bool.False }
		} else if info.unjudged {
			{ text: Str.join_with(List.prepend(if (List.is_empty(info.told_words)) [unjudged_words(curve)] else info.told_words, BestsNote.raised("${thr_name} ${shown}, ${Say.not_confirmed}")), " - "), due: Bool.True }
		} else if due {
			{ text: "Test due: ${Str.join_with(List.keep_if([info.due.reason, info.due.next], |t| t != ""), " - ")} (now ${shown})", due: Bool.True }
		} else if info.from_test {
			{ text: "${thr_name} ${shown} - set by your test on ${short_day(info.test.date)}", due: Bool.False }
		} else if info.test.value > 0.0 {
			above = if (pace) "faster" else "higher"
			from = if (swim) "your 400 m and 200 m efforts" else "your best 20 minutes"
			{ text: "${thr_name} ${shown} - from ${from} of the last 60 days, ${above} than your test on ${short_day(info.test.date)}", due: Bool.False }
		} else {
			{ text: "${thr_name} ${shown} - no test due", due: Bool.False }
		}
	}

	# one word for a single item, another for several
	if_one : List(a), Str, Str -> Str
	if_one = |xs, one, many| if (List.len(xs) == 1) one else many

	# the fit's bests named by their durations: "your 5, 10 and 20-minute
	# bests", "your 5 and 20-minute bests", "your 20-minute best"
	bests_named : List(I64) -> Str
	bests_named = |secs| {
		mins = List.map(secs, |s| I64.to_str(s // 60))
		n = List.len(mins)
		joined =
			if (n <= 1) Str.join_with(mins, "")
			else "${Str.join_with(List.take_first(mins, n - 1), ", ")} and ${(List.last(mins)) ?? ""}"
		if (n == 1) "your ${joined}-minute best" else "your ${joined}-minute bests"
	}

	# "2026-08-16" -> "08-16"
	short_day : Str -> Str
	short_day = |day| Str.from_utf8_lossy(List.drop_first(Str.to_utf8(day), 5))

	# An Item in the lines a room holds: itself while it fits, else its
	# words packed greedily into fresh lines no wider than the room, a
	# number kept with its unit (Wrap.phrases).
	wrap_item : Scene.Measure, Scene.Item, F32 -> List(Scene.Item)
	wrap_item = |measure, it, room|
		if Scene.width(measure, it) <= room {
			[it]
		} else {
			fits = |s| measure(s, it.size, it.face) <= room
			out = List.fold(
				Wrap.phrases(it.text),
				{ lines: [], cur: "" },
				|acc, word|
					if (acc.cur == "") { lines: acc.lines, cur: word }
					else if (fits("${acc.cur} ${word}")) { lines: acc.lines, cur: "${acc.cur} ${word}" }
					else { lines: List.append(acc.lines, acc.cur), cur: word },
			)
			List.map(if (out.cur == "") out.lines else List.append(out.lines, out.cur), |l| { ..it, text: l, prep: Fresh })
		}

	# ── the chip row ────────────────────────────────────────────────────────
	# Three segmented controls (Segmented) on the window's one chip row,
	# ending on the content's right edge. Right to left, a group gap apart:
	# the range; the sports (sports_for), as many as fit beside the title,
	# the one on screen always among them; and power and pace, which switch
	# between the two curves of the sport on screen, shown only when that
	# sport has a curve of the other kind (a ride has no pace curve, so a
	# bike curve shows none). The range and the sports keep their places
	# whether the pair shows or not, and the pair's room beside the title is
	# held whenever any sport on record has both kinds, so the sports that
	# fit do not change with the sport on screen. The clicks UpdateBoard and
	# UpdateCurve read, and the hovers main.roc reads, test the same Row the
	# view draws.
	mode_labels : List(Str)
	mode_labels = ["power", "pace"]

	Row : { sports : Segmented.Control, sport_keys : List(Str), range : Segmented.Control, modes : Segmented.Control, mode_keys : List(Str), toggle : Segmented.Control, toggle_keys : List(Str) }

	# the title shares the chip row, so the sports start where its text
	# ends: its left inset, its width at the title's size (title_char_w per
	# character, generous against the size-15 prose face's average advance)
	# and a group gap
	title_char_w : F32
	title_char_w = 9.0

	title_reserve_for : Str -> F32
	title_reserve_for = |title| Theme.edge_l + U64.to_f32(Str.count_utf8_bytes(title)) * title_char_w + Theme.group_gap

	# The sports the athlete has a curve of in the kind on screen, read from
	# the curves on record (Db.load_curve_keys), never from a fixed list, in
	# chip_order. Power mode lists the power families, then each pace sport
	# whose family has no power curve; pace mode the reverse. One sport is
	# no choice, and the title already names it, so fewer than two gives no
	# sport control.
	sports_for : Db.CurveKeys, Str -> List(Str)
	sports_for = |keys, cur| {
		ks = chip_order(
			if is_pace(cur) {
				List.concat(keys.pace, List.keep_if(keys.power, |k| counterpart(keys, k) == ""))
			} else {
				List.concat(keys.power, List.keep_if(keys.pace, |k| counterpart(keys, k) == ""))
			},
		)
		if (List.len(ks) < 2) [] else ks
	}

	# the row for the curve on screen, laid out against its own title; on a
	# Narrow view (Theme.width) the controls take the row first, where it
	# holds them all, and the title gives way to them
	row : F32, Db.CurveKeys, Str, I64 -> Row
	row = |win_w, keys, cur, days| {
		bare = row_beside(win_w, keys, cur, days, 0.0)
		if (Theme.narrow(win_w) and row_start(bare) >= Theme.edge_l) bare else row_beside(win_w, keys, cur, days, title_reserve_for(title_text(cur)))
	}

	# where a row's first control starts
	row_start : Row -> F32
	row_start = |r| List.fold([r.sports.box, r.range.box, r.modes.box, r.toggle.box], 1000000.0, |a, b| if (b.w > 0.0) F32.min(a, b.x) else a)

	# The view's title row (Chrome.title_row): its lead names the curve, and
	# its controls are the row's, right-aligned. Beside the lead the row
	# keeps the sports that fit after it, the one on screen always among
	# them, as a wide row does; where even that does not fit, the lead
	# takes the line and the whole row the next, and the view under them
	# moves down by the row's drop.
	controls_of : Ui.Model -> Row
	controls_of = |model| {
		lead_w = Scene.measure_of(model)(title_text(model.curve.shown.fam), Theme.lead_size(model.win.w), Prose)
		reserve = Theme.edge_l + lead_w + Theme.group_gap
		beside = row_beside(model.win.w, model.curve.keys, model.curve.shown.fam, model.curve.shown.days, reserve)
		if (row_start(beside) >= reserve - 0.01) beside else row_beside(model.win.w, model.curve.keys, model.curve.shown.fam, model.curve.shown.days, Theme.edge_l)
	}

	title_row_of : Ui.Model -> Chrome.TitleRow
	title_row_of = |model| Chrome.title_row(Scene.measure_of(model), model.win.w, title_text(model.curve.shown.fam), [Theme.right_edge(model.win.w) - row_start(controls_of(model))])

	row_of : Ui.Model -> Row
	row_of = |model| {
		bare = controls_of(model)
		dy = ((List.first((title_row_of(model)).ys)) ?? (title_row_of(model)).y) - Theme.chip_top
		{ ..bare, sports: Segmented.down(bare.sports, dy), range: Segmented.down(bare.range, dy), modes: Segmented.down(bare.modes, dy), toggle: Segmented.down(bare.toggle, dy) }
	}

	row_beside : F32, Db.CurveKeys, Str, I64, F32 -> Row
	row_beside = |win_w, keys, cur0, days, title_reserve| {
		# the sport on screen without its setting, which its pill names, and
		# the settings it has on record, which the toggle names when there are
		# two
		cur = Bus.curve_base(cur0)
		set_labels = if (List.len(Db.recorded_settings(keys, cur)) >= 2) Db.recorded_settings(keys, cur) else []
		toggle_room = if (List.is_empty(set_labels)) 0.0 else Segmented.span(set_labels) + Theme.group_gap
		pace_on = is_pace(cur)
		other = counterpart(keys, cur)
		mode_keys = if (other == "") [] else if (pace_on) [other, cur] else [cur, other]
		range = Segmented.ending(Theme.right_edge(win_w), Theme.range_labels, Segmented.index_of(Theme.range_labels, "${I64.to_str(days)}d"))
		# the sports that fit between the title, and the pair's room after
		# it, and the range, in order, the one on screen always among them,
		# ending a group gap short of the range
		right = range.box.x - Theme.group_gap
		any_pair = List.any(keys.power, |k| counterpart(keys, k) != "")
		pair_room = if (any_pair) Segmented.span(mode_labels) + Theme.group_gap else 0.0
		all = sports_for(keys, cur)
		fits = |ks| Segmented.span(List.map(ks, chip_label)) <= right - title_reserve - pair_room - toggle_room
		# the longest leading run of ks that fits with tail after it
		lead = |ks, tail| (List.fold(ks, { out: [], open: Bool.True }, |acc, k| if (acc.open and fits(List.concat(List.append(acc.out, k), tail))) { out: List.append(acc.out, k), open: Bool.True } else { out: acc.out, open: Bool.False })).out
		first_n = lead(all, [])
		shown =
			if (List.contains(first_n, cur) or !(List.contains(all, cur)) or !(fits([cur]))) first_n
			else List.append(lead(first_n, [cur]), cur)
		sports = Segmented.ending(right, List.map(shown, chip_label), Segmented.index_of(shown, cur))
		modes_end = if (List.is_empty(shown)) right else sports.box.x - Theme.group_gap
		# the power and pace pair, and left of it the setting toggle; where the
		# two do not both fit inside the view's left edge, the toggle keeps its
		# place and the pair gives way, since the setting is what the view
		# reads and the other kind of curve is a pill away
		paired = Segmented.ending(modes_end, if (other == "") [] else mode_labels, if (pace_on) 1 else 0)
		both_fit = other == "" or List.is_empty(set_labels) or paired.box.x - Theme.group_gap - Segmented.span(set_labels) >= Theme.edge_l
		modes = if (both_fit) paired else Segmented.ending(modes_end, [], 0)
		kept_keys = if (both_fit) mode_keys else []
		toggle_end = if (other == "" or !(both_fit)) modes_end else modes.box.x - Theme.group_gap
		toggle = Segmented.ending(toggle_end, set_labels, Segmented.index_of(set_labels, Bus.curve_setting(cur0)))
		{ sports, sport_keys: shown, range, modes, mode_keys: kept_keys, toggle, toggle_keys: List.map(set_labels, |s| Bus.with_setting(cur, s)) }
	}

	# the range a click at (x, y) picks, by index
	range_at : Ui.Model, F32, F32 -> Try(U64, [Miss])
	range_at = |model, x, y| Segmented.hit((row_of(model)).range, x, y)

	# the curve a click at (x, y) names, a sport's, a mode's or a setting's;
	# '' anywhere else
	family_at : Row, F32, F32 -> Str
	family_at = |r, x, y|
		match Segmented.hit(r.sports, x, y) {
			Ok(i) => (List.get(r.sport_keys, i)) ?? ""
			Err(_) =>
				match Segmented.hit(r.modes, x, y) {
					Ok(i) => (List.get(r.mode_keys, i)) ?? ""
					Err(_) =>
						match Segmented.hit(r.toggle, x, y) {
							Ok(i) => (List.get(r.toggle_keys, i)) ?? ""
							Err(_) => ""
						}
				}
		}

	# the row's controls: the sports, the range, the power and pace pair, and
	# the setting toggle
	controls : Row -> List(Segmented.Control)
	controls = |r| [r.sports, r.range, r.modes, r.toggle]

	# the same sport's curve of the other kind: a power family's most-used
	# pace sport, or a pace sport's power family; '' when it has none
	counterpart : Db.CurveKeys, Str -> Str
	counterpart = |keys, cur|
		match Bus.curve_key(cur) {
			Power(fam) => (List.first(List.keep_if(keys.pace, |k| pace_family(k) == fam))).ok_or("")
			Pace(_) => if (List.contains(keys.power, pace_family(cur))) pace_family(cur) else ""
		}

	# the family a pace key's sport belongs to; '' for a power key
	pace_family : Str -> Str
	pace_family = |k|
		match Bus.curve_key(k) {
			Pace(sp) => Sports.canonical(Sports.population_family(sp))
			Power(_) => ""
		}

	# the sports in one order on every page: bike, row, run, then any other
	# sport the athlete has in the order it arrived (most-used first)
	chip_order : List(Str) -> List(Str)
	chip_order = |ks| {
		rank = |k| {
			fam = match Bus.curve_key(k) {
				Power(f) => f
				Pace(sp) => Sports.canonical(Sports.population_family(sp))
			}
			if (fam == "Ride") 0.U64 else if (fam == "Rowing") 1 else if (fam == "Run") 2 else 3
		}
		ranked = List.map_with_index(ks, |k, i| { k, i, r: rank(k) })
		List.map(List.sort_with(ranked, |a, b| if (a.r < b.r) Before else if (a.r > b.r) After else if (a.i < b.i) Before else if (a.i > b.i) After else Same), |e| e.k)
	}

	# ── the signal a curve key draws. A family head draws power in watts; a
	# pace key draws speed, carried through the rows in m/s as the engine
	# stored it and read aloud as pace in the sport's own unit, so the dot
	# further right is the faster one either way.
	is_pace : Str -> Bool
	is_pace = |curve|
		match Bus.curve_key(curve) {
			Pace(_) => Bool.True
			Power(_) => Bool.False
		}

	# the metres a pace curve reads its pace over, and how that reads aloud,
	# as the engine's pace-curve reads it (core Units.pace_basis)
	pace_unit_for : [Metric, Imperial], Str -> { m : F64, label : Str }
	pace_unit_for = Units.pace_basis

	# a speed in m/s as the pace it is, in whole seconds per unit; 0 for no
	# speed. The same F64 expression core Units.sport_pace prints, so a pace
	# here reads as the terminal's to the second
	pace_secs : F64, F64 -> I64
	pace_secs = |mps, unit_m| if (mps <= 0.0) 0 else Fmt.pace_s(unit_m / mps)

	# what the key is called on screen: a chip's short label, a family's own
	# word, and a sport outside every family in plain words
	# (Career.sport_word)
	chip_label : Str -> Str
	chip_label = |curve|
		match Bus.curve_key(curve) {
			Power(fam) =>
				if (fam == "Ride") "bike"
				else match List.first(List.keep_if(Sports.families, |f| List.first(f.sports) == Ok(fam))) {
					Ok(f) => (List.first(f.words)).ok_or(Career.sport_word(fam))
					Err(_) => Career.sport_word(fam)
				}
			Pace(sp) =>
				if (sp == "TrailRun") "trail"
				else if (sp == "VirtualRun") "v-run"
				else if (sp == "OpenWaterSwim") "open"
				else if (sp == "VirtualRow") "v-row"
				else if (sp == "Hike") "hike"
				else match List.first(List.keep_if(Sports.families, |f| List.first(f.sports) == Ok(sp))) {
					Ok(f) => (List.first(f.words)).ok_or(Career.sport_word(sp))
					Err(_) => Career.sport_word(sp)
				}
		}

	# the view's title line, the sport in plain words and, at a setting,
	# where; with no curve on
	# screen, what the view would show
	title_text : Str -> Str
	title_text = |curve| {
		at = if (Str.is_empty(Bus.curve_setting(curve))) "" else " ${Sports.setting_where(Bus.curve_setting(curve))}"
		if (curve == Db.no_curve) "your best power and pace"
		else match Bus.curve_key(curve) {
			Pace(sp) => "your best ${Career.sport_word(sp)} pace${at}"
			Power(fam) => "your best ${Career.sport_word(fam)} power${at}"
		}
	}

	# what the view says when the chosen curve has no data on record: the
	# choice is kept, and the note says which kind of effort is missing. A
	# power family whose sessions carry only Strava's estimated watts says
	# that instead, in the words `doctor` and `power-curve` use (core
	# Sports.estimated_power_only): it has rides, just no power meter.
	empty_note : Str, List(Str) -> Str
	empty_note = |curve, estimated|
		match Bus.curve_key(curve) {
			Pace(sp) => "no ${Career.sport_word(sp)} pace on record yet"
			Power(fam) => if (List.contains(estimated, fam)) "${Career.sport_word(fam)}: ${Sports.estimated_power_only}" else "no ${Career.sport_word(fam)} power on record yet"
		}

	# the line the view writes for an empty curve: the first run while no
	# activity exists, the analyze still owed while none is scored; with no
	# curve on screen, that no sport the athlete trains records power or a
	# pace sport's distance, and the sessions that would; for a pace sport
	# whose recorded sessions hold no best, that none holds a continuous
	# stretch as long as the curve's shortest duration (unbested_note); else
	# the missing kind of effort and what records it
	none_text : Ui.Model -> Str
	none_text = |model|
		Chrome.empty_line(
			model,
			if (model.curve.shown.fam == Db.no_curve) no_curve_text
			else match Bus.curve_key(model.curve.shown.fam) {
				Pace(sp) if model.curve.unbested > 0 => unbested_note(sp, model.curve.unbested, shortest_rung(model.curve.prs))
				Pace(_) => "${empty_note(model.curve.shown.fam, model.curve.est_power)} - a session recorded with its distance fills it"
				Power(_) => "${empty_note(model.curve.shown.fam, model.curve.est_power)} - a session recorded with a power meter fills it"
			},
		)

	# the width the empty line wraps to: the content's, from its left edge to
	# its right, the edges every view's text keeps inside
	none_room : F32 -> F32
	none_room = |win_w| Theme.right_edge(win_w) - Theme.edge_l

	no_curve_text : Str
	no_curve_text = "none of the sports you train records power or pace - a ride with a power meter, or a run, walk, row or swim recorded with its distance, fills this view"

	# A pace sport's recorded sessions that hold no best: each was read and
	# none holds `shortest` seconds of the sport without a stop, a rest at
	# the wall for a swim, the shortest best the curve reads; that stretch
	# is what fills it.
	unbested_note : Str, I64, I64 -> Str
	unbested_note = |sp, n, shortest| {
		stop = if (Sports.canonical(sp) == "Swim") "a rest at the wall" else "a stop"
		noun = effort_noun(Bus.pace_key(sp))
		doing = Career.sport_word(sp)
		span = in_words(shortest)
		held = if (n == 1) "your one ${noun} holds no ${span}" else "none of your ${I64.to_str(n)} ${noun}s holds ${span}"
		"${held} of ${doing} without ${stop}, the shortest best this view reads - ${span} of ${doing} without ${stop} fills it"
	}

	# the shortest duration a ladder reads, 5 minutes where it names none
	shortest_rung : List(Db.PrRung) -> I64
	shortest_rung = |prs| {
		s = List.fold(prs, 0, |a, pr| if (a == 0 or pr.secs < a) pr.secs else a)
		if (s > 0) s else 300
	}

	# ── whether the window's fit is usable, the test-due rule's half ───────
	# A fit is usable when the engine answered it and its capacity above the
	# ceiling, W' for power and D' for speed in the sport's own band, is one
	# an athlete holds: core Fit, the rule the engine refuses a fit by, so the
	# window never shows a model the engine would not spend. A fit through
	# steady bests rather than maximal ones returns a W' of a few kJ, far
	# below any rider's anaerobic capacity.
	d_prime_band : Str -> { lo : F32, hi : F32 }
	d_prime_band = |sport| {
		b = Fit.d_prime_band(sport)
		{ lo: F64.to_f32_wrap(b.lo), hi: F64.to_f32_wrap(b.hi) }
	}

	fit_usable : Db.Fit -> Bool
	fit_usable = |fit| fit.ok and Fit.usable_power(F32.to_f64(fit.w_prime))

	fit_usable_for : Str, Db.Fit -> Bool
	fit_usable_for = |curve, fit|
		match Bus.curve_key(curve) {
			Pace(sp) => fit.ok and Fit.usable_speed(Sports.population_family(sp), fit.cp, F32.to_f64(fit.w_prime))
			Power(_) => fit_usable(fit)
		}

	# the focus row's curve_short: the view folds no rungs, so always -1
	# (NULL), the value that has always meant nothing to fold
	focus_short : I64
	focus_short = -1
}

# ── the curve ───────────────────────────────────────────────────────────────
# a power curve shaped like a real rider's: the last 90 days against the 90
# before, the short end fallen and the long end level
ride_bests : List(Curve.Best)
ride_bests = List.map3([5, 15, 30, 60, 300, 600, 900, 1200, 3600], [320, 300, 295, 286, 262, 260, 257, 254, 233], [424, 350, 330, 308, 273, 262, 257, 254, 233], |secs, now, prev| { secs, now, prev })

# every rung of the ladder takes each window's best at it, rounded to whole
# units, 0 where a window has none
expect {
	pt = |d, w| { dur_s: d, watts: w }
	prs = List.map([5, 15, 300, 3600], |s| { secs: s, w: 300 })
	Curve.bests_of(prs, [pt(300, 262.4), pt(5, 320.6)], [pt(3600, 230.0)]) == [{ secs: 5, now: 320.6, prev: 0 }, { secs: 15, now: 0, prev: 0 }, { secs: 300, now: 262.4, prev: 0 }, { secs: 3600, now: 0, prev: 230 }]
}

# the duration axis is logarithmic: 5 to 15 seconds stands as far apart as
# 20 to 60 minutes, the shortest and longest rungs pad_x inside the plot,
# every rung right of the one before; one rung stands at the middle
expect {
	plot = { x: 100.0, y: 0.0, w: 600.0, h: 300.0 }
	xs = Curve.x_axis(ride_bests, plot)
	at = |s| (List.find_first(xs, |x| x.secs == s)).map_ok(|x| x.x) ?? 0.0
	steps = List.map2(List.drop_first(xs, 1), List.drop_last(xs, 1), |b, a| b.x - a.x)
	((at(15) - at(5)) - (at(3600) - at(1200))).abs() < 0.01
		and (at(5) - 110.0).abs() < 0.01 and (at(3600) - 690.0).abs() < 0.01
		and List.all(steps, |d| d > 0.0)
		and List.map(xs, |x| x.label) == ["5s", "15s", "30s", "1m", "5m", "10m", "15m", "20m", "1h"]
		and List.map(Curve.x_axis([{ secs: 300, now: 1, prev: 0 }], plot), |x| x.x) == [400.0]
}

# the durations in words: the table's, the headline's adjectives, joined
# under one unit where they share it
expect List.map([5, 60, 300, 1200, 3600], Curve.row_name) == ["5 s", "1 min", "5 min", "20 min", "1 h"]
expect Curve.adjectives([1200, 3600]) == "20- and 60-minute" and Curve.adjectives([5, 15, 30]) == "5-, 15- and 30-second" and Curve.adjectives([5, 1200]) == "5-second and 20-minute" and Curve.adjectives([300]) == "5-minute"
expect Curve.in_words(5) == "5 seconds" and Curve.in_words(60) == "1 minute" and Curve.in_words(3600) == "60 minutes"

# The change: a power best by the percent it moved, a pace best by the
# seconds its pace moved, faster a gain; the same when that rounds to
# nothing; absent when either window has none. A gain is teal, a loss
# coral, the same the muted ink.
expect {
	ch = |now, prev| Curve.change_of("Ride", Metric, { secs: 5, now, prev })
	ch(320, 424) == { text: "-25 %", dir: Down }
		and ch(262, 273) == { text: "-4 %", dir: Down }
		and ch(254, 254) == { text: "same", dir: Same }
		and ch(256, 254) == { text: "+1 %", dir: Up }
		and ch(255, 254) == { text: "same", dir: Same }
		and ch(0, 254) == { text: "-", dir: Absent }
		and Curve.change_of("pace:Run", Metric, { secs: 300, now: 4.0, prev: 3.846 }) == { text: "10 s faster", dir: Up }
		and Curve.change_of("pace:Run", Metric, { secs: 300, now: 3.846, prev: 4.0 }) == { text: "10 s slower", dir: Down }
		and (Curve.change_of("pace:Run", Metric, { secs: 300, now: 4.0, prev: 4.001 })).dir == Same
		and Curve.change_col(Up) == Theme.tsb_c and Curve.change_col(Down) == Theme.loss_c and Curve.change_col(Same) == Theme.ink_muted
}

# ── the headline ────────────────────────────────────────────────────────────
# the durations that held, then the falls: the rider's 15, 20 and 60
# minutes held, and six durations fell, each said with how much it fell
expect Curve.headline("Ride", Metric, 90, ride_bests) == "Your power held at 3 durations from 15 minutes to 60 minutes. Your power is down at 6 of 9 durations: 25% at 5 seconds, 14% at 15 seconds, 11% at 30 seconds, 7% at 1 minute, 4% at 5 minutes, and 1% at 10 minutes."

# a single rise is named with its values beside the falls, a pace curve
# says faster and slower, several rises read their count and how much each
# run of them moved, every duration held says so, one held reads singular,
# and more than two held read their span
expect {
	up = List.map(ride_bests, |b| if (b.secs == 3600) { ..b, now: 250 } else b)
	pace = [{ secs: 300, now: 4.0, prev: 3.846 }, { secs: 600, now: 3.7, prev: 3.8 }, { secs: 1200, now: 3.6, prev: 3.6 }]
	level = List.map(ride_bests, |b| { ..b, now: b.prev })
	Curve.headline("Ride", Metric, 90, up) == "Your 15- and 20-minute power are where they were. Your power is down at 6 of 9 durations: 25% at 5 seconds, 14% at 15 seconds, 11% at 30 seconds, 7% at 1 minute, 4% at 5 minutes, and 1% at 10 minutes. Your 60-minute power is up: 250 W against 233 W before."
		and Curve.headline("pace:Run", Metric, 90, [{ secs: 300, now: 3.623, prev: 3.546 }, { secs: 600, now: 3.597, prev: 3.534 }, { secs: 1200, now: 3.584, prev: 3.521 }]) == "Your pace is faster at 3 of 3 durations: 6 s at 5 minutes, and 5 s at each from 10 to 20 minutes."
		and Curve.headline("pace:Run", Metric, 30, pace) == "Your 20-minute pace is where it was. Your 10-minute pace is slower: 4:30 ${Curve.col_unit("pace:Run", Metric)} against 4:23 ${Curve.col_unit("pace:Run", Metric)} before. Your 5-minute pace is faster: 4:10 ${Curve.col_unit("pace:Run", Metric)} against 4:20 ${Curve.col_unit("pace:Run", Metric)} before."
		and Curve.headline("Ride", Metric, 90, level) == "Every best held: your power is where it was from 5 seconds to 60 minutes."
		and Curve.headline("Ride", Metric, 90, List.map(level, |b| if (b.secs == 3600) { ..b, now: 200 } else b)) == "Your power held at 8 durations from 5 seconds to 20 minutes. Your 60-minute power is down: 200 W against 233 W before."
		and Curve.headline("Ride", Metric, 90, List.keep_if(level, |b| b.secs >= 1200)) == "Every best held: your 20- and 60-minute power are where they were."
}

# with nothing to compare: this window's range alone, the window before's
# alone, or neither window holding a best
expect {
	fresh = List.map(ride_bests, |b| if (b.secs <= 300) { ..b, prev: 0 } else { ..b, now: 0, prev: 0 })
	gone = List.map(ride_bests, |b| { ..b, now: 0 })
	none = List.map(ride_bests, |b| { ..b, now: 0, prev: 0 })
	Curve.headline("Ride", Metric, 90, fresh) == "Nothing in the 90 days before to compare with: your power runs from 320 W for 5 seconds to 262 W for 5 minutes."
		and Curve.headline("Ride", Metric, 90, List.keep_if(fresh, |b| b.secs == 300)) == "Nothing in the 90 days before to compare with: your best is 262 W for 5 minutes."
		and Curve.headline("Ride", Metric, 30, gone) == "No power best in the last 30 days - the grey line is the 30 days before."
		and Curve.headline("Ride", Metric, 30, none) == "No power best in the last 60 days - your bests on record are older."
}

# ── what the curve shows ────────────────────────────────────────────────────
# the note describes the curve and names no effort to make (ADR 0012): a
# level stretch from the shortest rung says no shorter effort went past it,
# a curve level at every duration says so, a rung with no best says the
# window holds none there, and against an earlier window the note counts
# the durations that fell, or says nothing fell
expect {
	flat_left = List.map(ride_bests, |b| if (b.secs <= 300) { ..b, now: 277 } else b)
	level = [{ secs: 300, now: 2.451, prev: 0 }, { secs: 600, now: 2.451, prev: 0 }, { secs: 1200, now: 2.451, prev: 0 }]
	gap = List.map(ride_bests, |b| if (b.secs >= 1200) { ..b, now: 0 } else { ..b, now: b.prev })
	notes = [
		Curve.suggestion("Ride", Metric, 90, flat_left),
		Curve.suggestion("pace:Run", Metric, 60, level),
		Curve.suggestion("Ride", Metric, 90, gap),
		Curve.suggestion("Ride", Metric, 90, List.map(ride_bests, |b| { ..b, now: 0 })),
		Curve.suggestion("Ride", Metric, 90, List.map(ride_bests, |b| { ..b, now: b.prev })),
		Curve.suggestion("Ride", Metric, 90, ride_bests),
	]
	notes == [
		"No effort under 5 minutes in the last 90 days went above 277 W, so the curve is flat from 5 seconds to 5 minutes.",
		"Every duration from 5 to 20 minutes reads ${Curve.v_text("pace:Run", Metric, 2.451)}: no run went faster, even for 5 minutes.",
		"No 60-minute ride in the last 90 days holds a best, so the curve has none there.",
		"No ride in the last 90 days was recorded with a power meter, so this window has no curve.",
		"Nothing fell against the 90 days before.",
		"6 of 8 durations fell against the 90 days before.",
	]
		and List.all(notes, |n| !(Str.contains(n, "would")) and !(Str.contains(n, "efforts")))
}

# ── the threshold, critical power and the table ─────────────────────────────
# the dashed level is the threshold the engine scores with, named with its
# value; none for a threshold of 0, an unread answer, or a walk
expect {
	fit = { cp: 252.0, w_prime: 15000.0, r2: 0.95, points: 3.0, ok: Bool.True }
	info = { fit, test: { value: 0.0, kind: "none", date: "none" }, thr: 235.0, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }
	Curve.threshold("Ride", Metric, info) == Ok({ v: 235, label: "FTP 235 W", told: Bool.False })
		and Curve.threshold("pace:Run", Metric, { ..info, thr: 4.0 }) == Ok({ v: 4.0, label: "threshold 4:10 ${Curve.col_unit("pace:Run", Metric)}", told: Bool.False })
		and Curve.threshold("Ride", Metric, { ..info, thr: 0.0 }) == Err(NoThreshold)
		and Curve.threshold("Ride", Metric, { ..info, thr_known: Bool.False }) == Err(NoThreshold)
		and Curve.threshold("pace:Walk", Metric, { ..info, thr: 1.4 }) == Err(NoThreshold)
}

# a threshold a told effort sets is named "told" in the key, and the note
# says so in its status with doctor's words for the effort as its bullets,
# ahead of a test it would otherwise call due; the same threshold measured
# reads as it always has
expect {
	fit = { cp: 252.0, w_prime: 15000.0, r2: 0.95, points: 3.0, ok: Bool.True }
	info = { fit, test: { value: 0.0, kind: "none", date: "none" }, thr: 235.0, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.True, told_words: ["from what you told stride: 20 minutes at 247 W on 2026-11-20, through 0.95 of a 20-minute average power", "the first hard session or test replaces it"], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }
	weak = { ..fit, r2: 0.5 }
	Curve.threshold("Ride", Metric, info) == Ok({ v: 235, label: "told FTP 235 W", told: Bool.True })
		and Curve.note_of("Ride", Metric, 90, info, ride_bests) == { status: "Told FTP 235 W", tone: Set, bullets: ["From what you told stride: 20 minutes at 247 W on 2026-11-20, through 0.95 of a 20-minute average power.", "The first hard session or test replaces it."], data: "" }
		and (Curve.note_of("Ride", Metric, 90, { ..info, fit: weak }, ride_bests)).status == "Told FTP 235 W"
		and (Curve.note_of("Ride", Metric, 90, { ..info, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }, ride_bests)).bullets == ["Critical power 252 W, from your 5, 10 and 20-minute bests."]
		and Curve.threshold("Ride", Metric, { ..info, told: Bool.False }) == Ok({ v: 235, label: "FTP 235 W", told: Bool.False })
		and (Curve.note_of("Ride", Metric, 90, { ..info, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }, ride_bests)).status == "FTP 235 W, no test due"
}

# a threshold derived from bests heart rate judged none of is named "not
# confirmed" in the key, and the note says so with doctor's words, or the
# view's own until doctor answers, as bullets that say what settles it
expect {
	fit = { cp: 252.0, w_prime: 15000.0, r2: 0.95, points: 3.0, ok: Bool.True }
	info = { fit, test: { value: 0.0, kind: "none", date: "none" }, thr: 114.0, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.True, due: Db.no_due }
	note = Curve.note_of("Ride", Metric, 90, info, ride_bests)
	Curve.threshold("Ride", Metric, info) == Ok({ v: 114, label: "FTP 114 W, not confirmed", told: Bool.False })
		and note.status == "FTP 114 W, not confirmed"
		and List.first(note.bullets) == Ok("With too little heart rate on those rides, stride can't tell whether they were hard, so it may come from easy rides.")
		and List.take_first((Curve.note_of("Ride", Metric, 90, { ..info, told_words: ["from your best 20 minutes in 60 days, 120 W, on rides with too little heart rate to judge them", "a heart-rate strap on one hard session settles it"] }, ride_bests)).bullets, 2) == ["From your best 20 minutes in 60 days, 120 W, on rides with too little heart rate to judge them.", "A heart-rate strap on one hard session settles it."]
}

# the note under the table: the threshold's verdict as its status, then
# with a usable fit the critical power the window's 5 to 20-minute bests
# give; a beginner with no threshold is told what sets one
expect {
	good = { cp: 252.0, w_prime: 15000.0, r2: 0.95, points: 3.0, ok: Bool.True }
	none = { value: 0.0, kind: "none", date: "none" }
	info = { fit: good, test: none, thr: 235.0, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }
	Curve.note_of("Ride", Metric, 90, info, ride_bests) == { status: "FTP 235 W, no test due", tone: Set, bullets: ["Critical power 252 W, from your 5, 10 and 20-minute bests."], data: "" }
		and Curve.note_of("Ride", Metric, 90, { ..info, thr: 0.0, fit: { ..good, cp: 0.0, ok: Bool.True, r2: 0.0, w_prime: 0.0, points: 0.0 } }, []) == { status: "No FTP yet", tone: Attention, bullets: ["Ride 20 minutes hard twice within 60 days to set one."], data: "" }
}

# an athlete whose bests are all easy is told she has no critical power and
# what would set one, beside what sets her FTP
expect {
	none = { value: 0.0, kind: "none", date: "none" }
	easy = { fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 3.0, ok: Bool.True }, test: none, thr: 0.0, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.True, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }
	(Curve.note_of("Ride", Metric, 90, easy, ride_bests)).bullets == ["Ride 20 minutes hard twice within 60 days to set one.", "No critical power yet: too few of your 5, 10 and 20-minute bests of the last 90 days were all-out efforts. A 3-minute and a 12-minute all-out effort in one ride would set it."]
		and (Curve.note_of("Ride", Metric, 90, { ..easy, easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }, ride_bests)).bullets == ["Ride 20 minutes hard twice within 60 days to set one."]
}

# a pace curve whose bests were read between a sparse recording's samples
# says so under the table in the engine's own sentence, read from its JSON
expect {
	note = "Read between a sparse recording's samples: the 10-minute best over 10:07, the 20-minute best over 20:06 of moving time."
	read = Db.parse_fit("{\"schema_version\":4,\"data\":{\"cs\":0,\"d_prime\":0,\"fit_r2\":0,\"fit_points\":3,\"test_value\":0,\"threshold_speed\":0,\"fit_status\":\"no_hard_effort\",\"bests_span_note\":\"${note}\"}}", Bool.True)
	read.span_note == note
		and (Curve.note_of("pace:Run", Metric, 90, read, [])).data == note
		and (Curve.note_of("pace:Run", Metric, 90, { ..read, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }, [])).data == ""
}

# a swimming curve whose bests lie inside longer laps says how long each
# covers under the table, in the engine's own sentence
expect {
	note = "Read from a swim's laps, which record only their average: the 5-minute best over 5:45, the 10-minute best over 29:35, the 20-minute best over 29:35 of moving time."
	read = Db.parse_fit("{\"schema_version\":4,\"data\":{\"cs\":0,\"d_prime\":0,\"fit_r2\":0,\"fit_points\":3,\"test_value\":0,\"threshold_speed\":1.105,\"fit_status\":\"no_hard_effort\",\"bests_span_note\":\"${note}\"}}", Bool.True)
	read.span_note == note and (Curve.note_of("pace:Swim", Metric, 90, read, [])).data == note
}

# the table reads every rung of the power ladder and of the pace ladder; a
# power cell carries its unit and a pace cell leaves it to the column's
# head
expect {
	pace = [{ secs: 300, now: 4.0, prev: 0 }, { secs: 600, now: 0, prev: 0 }, { secs: 1200, now: 3.6, prev: 3.6 }]
	List.map(Curve.table_rows(ride_bests), |b| b.secs) == [5, 15, 30, 60, 300, 600, 1200, 3600]
		and List.len(Curve.table_rows(pace)) == 3
		and Curve.cell("Ride", Metric, 320) == "320 W" and Curve.cell("Ride", Metric, 0) == "-"
		and Curve.cell("pace:Run", Metric, 4.0) == "4:10" and Curve.col_head("pace:Run", Metric, "now") == "now ${Curve.col_unit("pace:Run", Metric)}" and Curve.col_head("Ride", Metric, "now") == "now"
}

# the points that carry their values: the shortest and longest of this
# window's bests and its 5 and 20-minute ones
expect Curve.labelled_secs(ride_bests) == [5, 300, 1200, 3600] and Curve.labelled_secs([{ secs: 300, now: 4.0, prev: 0 }, { secs: 600, now: 3.9, prev: 0 }, { secs: 1200, now: 3.6, prev: 0 }]) == [300, 1200]
expect Curve.labelled_secs(List.map(ride_bests, |b| if (b.secs > 30) { ..b, now: 0 } else b)) == [5, 30]

# A power axis runs from a round step under the lowest value to one over
# the highest, the threshold among them, the watts once on the top label;
# a pace axis stands the faster pace higher; with no value there is no
# axis.
expect {
	plot = { x: 0.0, y: 100.0, w: 500.0, h: 300.0 }
	w = Curve.y_axis("Ride", Metric, ride_bests, Ok({ v: 200, label: "", told: Bool.False }), 300.0)
	ts = Curve.ticks_of(w, plot)
	p = Curve.y_axis("pace:Run", Metric, [{ secs: 300, now: 4.0, prev: 3.5 }], Err(NoThreshold), 300.0)
	low = Curve.y_in(w, plot, 200)
	high = Curve.y_in(w, plot, 424)
	low <= 400.01 and high >= 99.99 and high < low
		and Str.ends_with(((List.last(ts)) ?? { label: "", y: 0.0 }).label, " W")
		and List.all(List.drop_last(ts, 1), |t| !(Str.contains(t.label, "W")))
		and Curve.y_in(p, plot, 4000) < Curve.y_in(p, plot, 3500)
		and Curve.y_axis("Ride", Metric, [{ secs: 5, now: 0, prev: 0 }], Err(NoThreshold), 300.0) == NoAxis
		and Curve.ticks_of(NoAxis, plot) == []
}

# the duration names a narrow plot has room for, from the left, the
# longest always among them
expect {
	m = |s, _size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * 6.0
	xs = [{ secs: 5, x: 10.0, label: "5s" }, { secs: 15, x: 20.0, label: "15s" }, { secs: 30, x: 60.0, label: "30s" }, { secs: 60, x: 75.0, label: "1m" }]
	List.map(Curve.roomy(m, xs), |x| x.secs) == [5, 60]
}

# a long line wraps greedily at word breaks, a word wider than the line
# is broken where the line ends (Wrap.to_room), and a line that fits
# stays one
expect {
	m = |s, size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * size / 16.0
	Curve.wrap_to(m, "aa bb cc dd", 16.0, Prose, 5.0) == ["aa bb", "cc dd"]
		and Curve.wrap_to(m, "aa bbbbbbb cc", 16.0, Prose, 5.0) == ["aa", "bbbbb", "bb", "cc"]
		and Curve.wrap_to(m, "aa bb", 16.0, Prose, 20.0) == ["aa bb"]
}

# The engine's reason and what sets the threshold, which its JSON gives
# apart, are the note's two bullets in that order, each the engine's own
# sentence raised and stopped, under a status in the attention colour; a
# command keeps its backticks for the data face and no stop after it.
expect {
	out = "{\"data\":{\"cp\":96.0,\"w_prime\":200.0,\"fit_r2\":0.99,\"fit_points\":3,\"test_value\":0,\"ftp_w\":0,\"ftp_source\":\"derived\",\"ftp_reason\":\"best 20 minutes 96 W, with 0:00 above zone 3 at most; an FTP needs 5:00 there in one of them\",\"ftp_next\":\"one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride mark <id> ftp20`\"}}"
	note = Curve.note_of("Ride", Metric, 90, Db.parse_fit(out, Bool.False), [])
	note == { status: "No FTP yet", tone: Attention, bullets: ["Best 20 minutes 96 W, with 0:00 above zone 3 at most; an FTP needs 5:00 there in one of them.", "One 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride mark <id> ftp20`"], data: "" }
		and BestsNote.tone_c(note.tone) == Theme.gold_c
}

# an empty window before is named in the key for the sport and what its
# bests are read from
expect Curve.no_sessions("Rowing") == "no rowing with a power meter" and Curve.no_sessions("pace:VirtualRow") == "no rowing with a recorded pace" and Curve.no_sessions("pace:Swim") == "no swims with a recorded pace" and Curve.no_sessions("Run") == "no runs with a power meter"
expect Curve.fit_bests(List.map(ride_bests, |b| if (b.secs == 600) { ..b, now: 0 } else b)) == [300, 1200]

# ── the top line ────────────────────────────────────────────────────────────
# The due line is the engine's answer, said whole: its reason and what sets
# a new threshold, whatever the window's own fit; an answer that says no
# test is due reads so over a weak fit, and one that lacks the fit says it
# could not be read and asks for no test
expect {
	weak = { cp: 252.9, w_prime: 2980.0, r2: 0.84, points: 3.0, ok: Bool.True }
	none = { value: 0.0, kind: "none", date: "none" }
	due = { due: Bool.True, code: "no_hard_effort", reason: "your 5, 10 and 20-minute bests of the last 90 days were not flat out by heart rate", next: "a 20-minute ride as hard as you can hold sets a new FTP" }
	info = { fit: weak, test: none, thr: 241.0, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due }
	all3 = [300, 600, 1200]
	line = Curve.top_line("Ride", Metric, 30, info, all3)
	line == { text: "Test due: your 5, 10 and 20-minute bests of the last 90 days were not flat out by heart rate - a 20-minute ride as hard as you can hold sets a new FTP (now 241 W)", due: Bool.True }
		and Curve.top_line("Ride", Metric, 90, { ..info, fit: { ..weak, r2: 0.95, w_prime: 60000.0 } }, all3) == line
		and Curve.top_line("Ride", Metric, 90, { ..info, due: Db.no_due }, all3) == { text: "FTP 241 W - no test due", due: Bool.False }
		and Curve.top_line("Ride", Metric, 90, { ..info, fit: { ..weak, ok: Bool.False } }, all3) == { text: "Your FTP could not be read from stride - press R to try again, or update stride", due: Bool.False }
}
expect Curve.bests_named([300, 600, 1200]) == "your 5, 10 and 20-minute bests" and Curve.bests_named([600, 1200]) == "your 10 and 20-minute bests" and Curve.bests_named([1200]) == "your 20-minute best"

# the top line over what the loader really reads: a failed call (no text)
# and an answer from a stride that predates the threshold fields both say
# the threshold could not be read and claim nothing else, never "No FTP
# yet"; an answer with a threshold of 0 is the engine saying there is none;
# an answer with one is printed, credited to the test only when its source
# says the test set it
expect {
	head = "{\"schema_version\":4,\"data\":{\"window_days\":90,\"sport\":\"Ride\",\"points\":[],\"cp\":252.9,\"w_prime\":2980.0,\"fit_r2\":0.84,\"fit_points\":3,\"test_known\":false,\"test_value\":0,\"test_kind\":\"\",\"test_date\":\"\""
	old = Db.parse_fit("${head}}}", Bool.False)
	failed = Db.parse_fit("", Bool.False)
	none = Db.parse_fit("${head},\"ftp_w\":0,\"ftp_source\":\"derived\"}}", Bool.False)
	derived = Db.parse_fit("${head},\"ftp_w\":241,\"ftp_source\":\"derived\",\"test_due\":true,\"test_due_code\":\"no_hard_effort\",\"test_due_reason\":\"your 5, 10 and 20-minute bests of the last 90 days were not flat out by heart rate\",\"test_due_next\":\"a 20-minute ride as hard as you can hold sets a new FTP\"}}", Bool.False)
	undue = Db.parse_fit("${head},\"ftp_w\":241,\"ftp_source\":\"derived\",\"test_due\":false}}", Bool.False)
	unread = "Your FTP could not be read from stride - press R to try again, or update stride"
	line = |info| (Curve.top_line("Ride", Metric, 90, info, [300, 600, 1200])).text
	!old.thr_known and !failed.thr_known and none.thr_known and derived.thr_known
		and line(failed) == unread
		and line(old) == unread
		and line(none) == "No FTP yet - ride 20 minutes hard twice within 60 days to set one"
		and line(derived) == "Test due: your 5, 10 and 20-minute bests of the last 90 days were not flat out by heart rate - a 20-minute ride as hard as you can hold sets a new FTP (now 241 W)"
		and line(undue) == "FTP 241 W - no test due"
		# the engine's reason for an absent fit is read only when it names
		# bests too easy to fit, and an answer without it never does
		and !old.easy_only and !derived.easy_only
		and (Db.parse_fit("${head},\"fit_status\":\"no_hard_effort\",\"ftp_w\":0}}", Bool.False)).easy_only
		and !((Db.parse_fit("${head},\"fit_status\":\"inconsistent\",\"ftp_w\":0}}", Bool.False)).easy_only)
}
expect {
	tested = Db.parse_fit("{\"data\":{\"cp\":250.0,\"w_prime\":15000.0,\"fit_r2\":0.95,\"fit_points\":3,\"test_known\":true,\"test_value\":246.5,\"test_kind\":\"cp3-12\",\"test_date\":\"2026-10-27\",\"ftp_w\":247,\"ftp_source\":\"test\"}}", Bool.False)
	under = Db.parse_fit("{\"data\":{\"cp\":250.0,\"w_prime\":15000.0,\"fit_r2\":0.95,\"fit_points\":3,\"test_known\":true,\"test_value\":217.0,\"test_kind\":\"ftp20\",\"test_date\":\"2026-11-14\",\"ftp_w\":241,\"ftp_source\":\"derived\"}}", Bool.False)
	run = Db.parse_fit("{\"data\":{\"cs\":3.4,\"d_prime\":200.0,\"fit_r2\":0.95,\"fit_points\":3,\"test_known\":false,\"test_value\":0,\"test_kind\":\"\",\"test_date\":\"\",\"threshold_speed\":3.5,\"threshold_source\":\"derived\"}}", Bool.True)
	(Curve.top_line("Ride", Metric, 90, tested, [300, 600, 1200])).text == "FTP 247 W - set by your test on 10-27"
		and (Curve.top_line("Ride", Metric, 90, under, [300, 600, 1200])).text == "FTP 241 W - from your best 20 minutes of the last 60 days, higher than your test on 11-14"
		and run.thr_known and (run.thr - 3.5).abs() < 0.001 and (Curve.top_line("pace:Run", Metric, 90, run, [300, 600, 1200])).text == "threshold pace ${Curve.v_text("pace:Run", Metric, 3.5)} - no test due"
}

# a test is credited only when it set the threshold the engine scores
# with: in force and at least the derivation, the line names the test;
# in force but under the 60-day derivation, it names the derivation and
# says the test is lower, both orders; a usable fit with no test says no
# test is due and never asks for flat-out efforts
expect {
	weak = { cp: 252.9, w_prime: 2980.0, r2: 0.84, points: 3.0, ok: Bool.True }
	good = { cp: 250.0, w_prime: 15000.0, r2: 0.95, points: 3.0, ok: Bool.True }
	none = { value: 0.0, kind: "none", date: "none" }
	all3 = [300, 600, 1200]
	low = Curve.top_line("Ride", Metric, 90, { fit: weak, test: { value: 217.0, kind: "ftp20", date: "2026-11-14" }, thr: 241.0, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }, all3)
	high = Curve.top_line("Ride", Metric, 90, { fit: weak, test: { value: 246.5, kind: "cp3-12", date: "2026-10-27" }, thr: 246.5, thr_known: Bool.True, from_test: Bool.True, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }, all3)
	usable = Curve.top_line("Ride", Metric, 90, { fit: good, test: none, thr: 241.0, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }, all3)
	low == { text: "FTP 241 W - from your best 20 minutes of the last 60 days, higher than your test on 11-14", due: Bool.False }
		and !(Str.contains(low.text, "set by your test"))
		and high == { text: "FTP 247 W - set by your test on 10-27", due: Bool.False }
		and usable == { text: "FTP 241 W - no test due", due: Bool.False }
		and !(Str.contains(usable.text, "flat out"))
		and (Curve.top_line("pace:Run", Metric, 90, { fit: weak, test: { value: 3.2, kind: "5k", date: "2026-11-02" }, thr: 3.5, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }, all3)).text == "threshold pace ${Curve.v_text("pace:Run", Metric, 3.5)} - from your best 20 minutes of the last 60 days, faster than your test on 11-02"
}

# a curve with no threshold says how to get one, in the sport's own verb,
# on foot names the 5 km time trial too, and in the water the 400 m and
# 200 m its critical swim speed is read from
expect {
	none = { value: 0.0, kind: "none", date: "none" }
	info = { fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 0.0, ok: Bool.True }, test: none, thr: 0.0, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }
	Curve.top_line("Ride", Metric, 90, info, []) == { text: "No FTP yet - ride 20 minutes hard twice within 60 days to set one", due: Bool.True }
		and (Curve.top_line("Rowing", Metric, 90, info, [])).text == "No FTP yet - row 20 minutes hard twice within 60 days to set one"
		and (Curve.top_line("RowingOnWater", Metric, 90, info, [])).text == "No FTP yet - row 20 minutes hard twice within 60 days to set one"
		and (Curve.top_line("pace:Run", Imperial, 90, info, [])).text == "No threshold pace yet - run 20 minutes without stopping twice within 60 days, or run 5 km as fast as you can and mark it as a test"
		and (Curve.top_line("pace:TrailRun", Metric, 90, info, [])).text == "No threshold pace yet - run 20 minutes without stopping twice within 60 days, or run 5 km as fast as you can and mark it as a test"
		and (Curve.top_line("pace:Rowing", Metric, 90, info, [])).text == "No threshold pace yet - row 20 minutes without stopping twice within 60 days to set one"
		and (Curve.top_line("pace:Swim", Metric, 90, info, [])).text == "No threshold pace yet - ${Sports.css_how}"
}

# a walk's or a hike's pace curve has no threshold to get, whatever the
# engine answered, and asks for no test
expect {
	none = { value: 0.0, kind: "none", date: "none" }
	info = { fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 0.0, ok: Bool.True }, test: none, thr: 0.0, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }
	Curve.top_line("pace:Walk", Metric, 90, info, []) == { text: "No threshold pace for walking - its speed follows the ground more than the effort, so it scores on heart rate, a rating or relative effort", due: Bool.False }
		and (Curve.top_line("pace:Hike", Imperial, 90, { ..info, thr: 1.4 }, [])).text == "No threshold pace for hiking - its speed follows the ground more than the effort, so it scores on heart rate, a rating or relative effort"
}

# a pace curve's due line says the engine's words and reads the threshold
# as a pace in the sport's unit
expect {
	info = { fit: { cp: 3.4, w_prime: 2000.0, r2: 0.95, points: 3.0, ok: Bool.True }, test: { value: 0.0, kind: "none", date: "none" }, thr: 3.5, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: { due: Bool.True, code: "no_hard_effort", reason: "your 5, 10 and 20-minute bests of the last 90 days were not flat out by heart rate", next: "a 20-minute run as hard as you can hold, without stopping, sets a new threshold pace" } }
	(Curve.top_line("pace:Run", Metric, 60, info, [300, 600, 1200])).text == "Test due: your 5, 10 and 20-minute bests of the last 90 days were not flat out by heart rate - a 20-minute run as hard as you can hold, without stopping, sets a new threshold pace (now ${Curve.v_text("pace:Run", Metric, 3.5)})" and Curve.pace_secs(3.5, 1000.0) == 286
}

# the focus row's curve_short: the view folds nothing
expect Curve.focus_short == -1

# ── the chips ──────────────────────────────────────────────────────────────
# the sports keep one order on every page: bike, row, run, then the rest
# in arrival order
expect Curve.chip_order(["pace:Run", "Rowing", "Ride", "pace:Swim", "Walk"]) == ["Ride", "Rowing", "pace:Run", "pace:Swim", "Walk"]

# The sport control lists the curves on record, never a fixed list: an
# athlete with swims gets a swim segment, one with no rows gets no row
# segment, and a ski erg's family takes its own. One sport in the kind on
# screen is no choice, so no control; no curves at all, no control.
expect {
	swims = { power: ["Ride"], pace: ["pace:Swim", "pace:Run"], settings: [] }
	Curve.sports_for(swims, "Ride") == ["Ride", "pace:Run", "pace:Swim"]
		and Curve.sports_for({ power: ["Ride"], pace: ["pace:Run"], settings: [] }, "pace:Run") == ["Ride", "pace:Run"]
		and Curve.sports_for({ power: ["NordicSki", "Ride"], pace: [], settings: [] }, "Ride") == ["Ride", "NordicSki"]
		and Curve.sports_for({ power: [], pace: ["pace:Run"], settings: [] }, "pace:Run") == []
		and Curve.sports_for({ power: ["Rowing"], pace: ["pace:Rowing"], settings: [] }, "Rowing") == []
		and Curve.sports_for({ power: [], pace: [], settings: [] }, "Ride") == []
}
# a click on a sport's segment names that sport's curve, in the order the
# athlete's own list draws them; a rower's power and pace still switch
# with no sport control beside them
expect {
	r = Curve.row(1470.0, { power: ["Ride"], pace: ["pace:Swim", "pace:Run"], settings: [] }, "Ride", 90)
	rower = Curve.row(1470.0, { power: ["Rowing"], pace: ["pace:Rowing"], settings: [] }, "Rowing", 90)
	y = Theme.chip_top + 5.0
	List.map(r.sports.segs, |s| s.label) == ["bike", "run", "swim"]
		and List.map(r.sports.segs, |s| Curve.family_at(r, s.box.x + 5.0, y)) == ["Ride", "pace:Run", "pace:Swim"]
		and List.is_empty(rower.sports.segs)
		and Curve.family_at(rower, Segmented.end(rower.modes) - 5.0, y) == "pace:Rowing"
		and (Segmented.end(rower.modes) + Theme.group_gap - rower.range.box.x).abs() < 0.01
}
expect List.map((Curve.row_beside(1400.0, { power: ["Rowing", "Ride"], pace: ["pace:Rowing", "pace:Run"], settings: [] }, "pace:Run", 90, 340.0)).sports.segs, |s| s.label) == ["bike", "row", "run"]
expect {
	r = Curve.row_beside(1400.0, { power: ["Rowing", "Ride"], pace: ["pace:Rowing", "pace:Run"], settings: [] }, "Rowing", 90, 340.0)
	List.map(r.sports.segs, |s| s.label) == ["bike", "row", "run"] and List.map(r.modes.segs, |s| s.label) == ["power", "pace"]
}

# The row: the range on the right edge, the sports right-aligned a group
# gap short of it in the fixed order, as many as fit beside the title,
# the one on screen always among them and chosen, and the power and pace
# pair a group gap left of the sports. The pair appears only when the
# sport on screen has a curve of the other kind, so a ride, which has no
# pace curve, shows none, and the sports stand where they stood: a click
# from the bike to the rower moves no sport segment. The range chosen is
# the curve's window.
expect {
	keys = { power: ["Ride", "Rowing", "Run"], pace: ["pace:Rowing", "pace:Run", "pace:Swim", "pace:TrailRun", "pace:Walk"], settings: [] }
	labels = |c| List.map(c.segs, |s| s.label)
	bike = Curve.row_beside(1400.0, keys, "Ride", 90, 340.0)
	row = Curve.row_beside(1400.0, keys, "Rowing", 60, 340.0)
	narrow = Curve.row_beside(980.0, keys, "pace:TrailRun", 30, 470.0)
	y = Theme.chip_top + 5.0
	labels(bike.sports) == ["bike", "row", "run", "swim", "walk"]
		and List.map(List.keep_if(bike.sports.segs, |s| s.on), |s| s.label) == ["bike"]
		and List.is_empty(bike.modes.segs)
		and labels(row.modes) == ["power", "pace"]
		and bike.sports.box == row.sports.box
		and Curve.family_at(row, Segmented.end(row.modes) - 10.0, y) == "pace:Rowing"
		and Curve.family_at(row, row.modes.box.x + 10.0, y) == "Rowing"
		and Curve.family_at(bike, row.modes.box.x + 10.0, y) == ""
		and labels(narrow.sports) == ["bike", "row", "trail"]
		and List.map(List.keep_if(List.concat(narrow.sports.segs, narrow.modes.segs), |s| s.on), |s| s.label) == ["trail", "pace"]
		and narrow.mode_keys == ["Run", "pace:TrailRun"]
		and narrow.modes.box.x >= 470.0
		and Curve.family_at(bike, bike.range.box.x - 2.0, y) == ""
		and (Segmented.end(bike.range) - Theme.right_edge(1400.0)).abs() < 0.01
		and (Segmented.end(row.range) - Theme.right_edge(1400.0)).abs() < 0.01
		and (Segmented.end(row.modes) + Theme.group_gap - row.sports.box.x).abs() < 0.01
		and (Segmented.end(bike.sports) + Theme.group_gap - bike.range.box.x).abs() < 0.01
		and List.map(row.range.segs, |s| s.on) == [Bool.False, Bool.True, Bool.False]
		and Segmented.hit(row.range, row.range.box.x + 5.0, y) == Ok(0)
}

# an athlete whose ride has no pace curve and whose row has both: the
# sport segment stands at one place on the ride and on the row, with the
# pair showing only on the row
expect {
	keys = { power: ["Ride", "Rowing"], pace: ["pace:Rowing", "pace:Run"], settings: [] }
	ride = Curve.row(1470.0, keys, "Ride", 90)
	row = Curve.row(1470.0, keys, "Rowing", 90)
	ride.sports.box == row.sports.box and ride.range.box == row.range.box and List.is_empty(ride.modes.segs) and List.len(row.modes.segs) == 2
}
# a pace sport's counterpart is its family's power curve, and a power
# family's is its most-used pace sport; a ride and a pool swim have none
expect {
	keys = { power: ["Ride", "Run"], pace: ["pace:TrailRun", "pace:Run", "pace:Swim"], settings: [] }
	Curve.counterpart(keys, "Run") == "pace:TrailRun" and Curve.counterpart(keys, "pace:Run") == "Run" and Curve.counterpart(keys, "Ride") == "" and Curve.counterpart(keys, "pace:Swim") == ""
}
# one kind of curve on record: no power and pace pair
expect {
	r = Curve.row_beside(1400.0, { power: [], pace: ["pace:Swim", "pace:OpenWaterSwim"], settings: [] }, "pace:Swim", 90, 340.0)
	List.map(r.sports.segs, |s| s.label) == ["swim", "open"] and List.is_empty(r.modes.segs)
}
# the longest title a pace curve takes, at the minimum width with three
# curves on record: the sport control starts past the title's text
expect {
	keys = { power: [], pace: ["pace:OpenWaterSwim", "pace:Swim", "pace:Run"], settings: [] }
	title = Curve.title_text("pace:OpenWaterSwim")
	r = Curve.row(980.0, keys, "pace:OpenWaterSwim", 90)
	title == "your best open water swim pace"
		and !(List.is_empty(r.sports.segs))
		and r.sports.box.x >= Theme.edge_l + U64.to_f32(Str.count_utf8_bytes(title)) * Curve.title_char_w
}
expect List.all(Curve.controls(Curve.row(1400.0, { power: ["Rowing", "Ride"], pace: ["pace:Rowing"], settings: [] }, "Rowing", 90)), |c| c.box.h == 22.0)

# ── words and units ────────────────────────────────────────────────────────
# a sport reads in plain words: a family by its activity, a sport outside
# every family split into its words, on the title, the empty note and an
# empty row
expect Curve.title_text("Ride") == "your best cycling power" and Curve.title_text("Rowing") == "your best rowing power" and Curve.title_text("pace:TrailRun") == "your best trail run pace" and Curve.title_text("StandUpPaddling") == "your best stand up paddling power"
expect Curve.empty_note("Rowing", []) == "no rowing power on record yet" and Curve.empty_note("Ride", []) == "no cycling power on record yet" and Curve.empty_note("pace:Swim", []) == "no swimming pace on record yet" and Curve.empty_note("StandUpPaddling", []) == "no stand up paddling power on record yet"
# a ride family whose only watts are estimated reads the words `stride
# doctor` and `stride power-curve` print for the same sessions (pinned in
# the e2e suite), never "no power"
expect Curve.empty_note("Ride", ["Ride"]) == "cycling: estimated power only (no power meter)" and Curve.empty_note("Rowing", ["Ride"]) == "no rowing power on record yet"
expect Curve.chip_label("StandUpPaddling") == "stand up paddling" and Curve.chip_label("pace:Hike") == "hike" and Curve.chip_label("pace:Walk") == "walk" and Curve.chip_label("pace:Rowing") == "row" and Curve.chip_label("pace:Run") == "run"
# a segment widens to hold a long label, the next abutting it, and the
# control still ends a group gap short of the range; a click anywhere on
# it names its curve
expect {
	r = Curve.row_beside(1400.0, { power: ["Ride", "StandUpPaddling"], pace: [], settings: [] }, "StandUpPaddling", 90, 340.0)
	match r.sports.segs {
		[bike, sup] => (bike.box.w - Theme.chip_w).abs() < 0.01 and sup.box.w > 120.0 and (sup.box.x - (bike.box.x + bike.box.w)).abs() < 0.01 and (Segmented.end(r.sports) + Theme.group_gap - r.range.box.x).abs() < 0.01 and Curve.family_at(r, Segmented.end(r.sports) - 1.0, Theme.chip_top + 5.0) == "StandUpPaddling"
		_ => Bool.False
	}
}
expect Curve.chip_label("Ride") == "bike" and Curve.chip_label("Run") == "run" and Curve.chip_label("WeightTraining") == "strength" and Curve.chip_label("Kayaking") == "kayaking" and Curve.chip_label("pace:OpenWaterSwim") == "open"
# A sport with two settings on record keeps one pill and gains a toggle in
# its own words, in its sport's order, the one on screen picked, each
# naming the curve of its setting; a sport with one setting has no toggle.
# The title names where a curve at a setting was done, its threshold is
# drawn as the sport's, and a curve with no best in its window while the
# other setting holds some says where the sessions were and which toggle
# draws them, while one with none on the other side either asks for a
# session as before.
expect {
	keys = { power: ["Ride"], pace: ["pace:Run"], settings: [{ key: "pace:Run", settings: ["outdoor", "treadmill"], latest: "treadmill" }, { key: "Ride", settings: ["indoor"], latest: "indoor" }] }
	r = Curve.row_beside(1400.0, keys, "pace:Run@treadmill", 30, 340.0)
	ride = Curve.row_beside(1400.0, keys, "Ride", 30, 340.0)
	info = { fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 0.0, ok: Bool.True }, test: { value: 0.0, kind: "none", date: "none" }, thr: 2.5, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 8, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }
	empty = [{ secs: 300, now: 0, prev: 2.4 }, { secs: 1200, now: 0, prev: 2.3 }]
	r.toggle_keys == ["pace:Run@outdoor", "pace:Run@treadmill"]
		and List.map(r.toggle.segs, |s| s.label) == ["outdoor", "treadmill"] and List.map(r.toggle.segs, |s| s.on) == [Bool.False, Bool.True]
		and r.sport_keys == ["Ride", "pace:Run"] and List.map(r.sports.segs, |s| s.on) == [Bool.False, Bool.True]
		and List.is_empty(ride.toggle_keys) and List.is_empty(ride.toggle.segs)
		and Curve.title_text("pace:Run@treadmill") == "your best running pace on a treadmill" and Curve.title_text("Ride") == "your best cycling power"
		and (Curve.threshold("pace:Run@treadmill", Metric, info)) == Ok({ v: 2.5, label: "threshold 6:40 ${Curve.col_unit("pace:Run", Metric)}", told: Bool.False })
		# a threshold reads to the nearest second as the engine's screens read it
		# (core Fmt.pace): a swim's 1:30.5 /100m reads 1:31 in both units
		and List.all([Metric, Imperial], |u| (Curve.threshold("pace:Swim", u, { ..info, thr: 100.0 / 90.5 })).map_ok(|t| t.label) == Ok("threshold ${Units.sport_pace(u, "Swim", 100.0 / 90.5)} ${Curve.col_unit("pace:Swim", u)}"))
		and Units.sport_pace(Metric, "Swim", 100.0 / 90.5) == "1:31"
		and Curve.split_advice("pace:Run@outdoor", Metric, 28, empty, info) == "Your 8 runs of the last 28 days were on a treadmill, so this curve outdoors has none - treadmill on the toggle draws them."
		and Curve.split_advice("pace:Swim@pool", Metric, 28, empty, { ..info, other_place: 1 }) == "Your 1 swim of the last 28 days was in open water, so this curve in a pool has none - open water on the toggle draws them."
		and Curve.split_advice("pace:Run@outdoor", Metric, 28, empty, { ..info, other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }) == Curve.advice_text("pace:Run", Metric, 28, empty, info.bests)
}
# speed reads as pace in the sport's own unit, the foot sports in the
# athlete's units; power reads in watts
expect Curve.v_text("pace:Run", Metric, 4.0) == "4:10 /km" and Curve.v_text("pace:Run", Imperial, 4.0) == "6:42 /mi" and Curve.v_text("pace:Swim", Imperial, 1.0) == "1:40 /100m" and Curve.v_text("pace:VirtualRow", Metric, 4.0) == "2:05 /500m"
expect Curve.v_text("Ride", Metric, 1234) == "1,234 W" and Curve.v_text("Ride", Metric, 262) == "262 W"

# ── whether the fit is usable ──────────────────────────────────────────────
# a fit is usable with a W' inside the band, and not a hair below either
# edge, whatever its r² (ADR 0013: r² is precision, not plausibility); an
# unanswered fit never is
expect Curve.fit_usable({ cp: 250.0, w_prime: 15000.0, r2: 0.9, points: 3.0, ok: Bool.True })
expect Curve.fit_usable({ cp: 250.0, w_prime: 15000.0, r2: 0.72, points: 3.0, ok: Bool.True })
expect !Curve.fit_usable({ cp: 253.0, w_prime: 2980.0, r2: 0.95, points: 3.0, ok: Bool.True })
expect !Curve.fit_usable({ cp: 250.0, w_prime: 40001.0, r2: 0.95, points: 3.0, ok: Bool.True })
expect Curve.fit_usable({ cp: 250.0, w_prime: 5000.0, r2: 0.95, points: 3.0, ok: Bool.True })
expect !Curve.fit_usable({ cp: 250.0, w_prime: 15000.0, r2: 0.95, points: 3.0, ok: Bool.False })
# a CS fit is usable with D' inside its band, whatever its r²
expect Curve.fit_usable_for("pace:Run", { cp: 4.0, w_prime: 200.0, r2: 0.95, points: 3.0, ok: Bool.True }) and !Curve.fit_usable_for("pace:Run", { cp: 4.0, w_prime: 2000.0, r2: 0.95, points: 3.0, ok: Bool.True }) and Curve.fit_usable_for("pace:Run", { cp: 4.0, w_prime: 200.0, r2: 0.85, points: 3.0, ok: Bool.True })
# the D' band is the sport's own: a 150 m D' is a plausible run fit and an
# implausible swim one, and an open-water swim takes the pool's band
expect Curve.fit_usable_for("pace:Run", { cp: 4.0, w_prime: 150.0, r2: 0.95, points: 3.0, ok: Bool.True }) and !Curve.fit_usable_for("pace:Swim", { cp: 1.2, w_prime: 150.0, r2: 0.95, points: 3.0, ok: Bool.True }) and Curve.fit_usable_for("pace:OpenWaterSwim", { cp: 1.2, w_prime: 30.0, r2: 0.95, points: 3.0, ok: Bool.True })
expect Curve.d_prime_band("Rowing") == { lo: 10.0, hi: 300.0 } and Curve.d_prime_band("VirtualRow") == { lo: 10.0, hi: 300.0 } and Curve.d_prime_band("TrailRun") == { lo: 50.0, hi: 400.0 }
# a row's best reads per 500 m in either unit system, at the pace `stride
# pace-curve Rowing` prints for the same speed (core Units.pace_basis), its
# unit spaced after it as every unit in the window is
expect Curve.v_text("pace:Rowing", Imperial, 3.712) == "2:15 /500m" and Curve.v_text("pace:Rowing", Metric, 3.712) == "2:15 /500m"

# a curve the engine answered with no threshold and a reason says that
# reason and what sets one, read from the engine's own fields
expect {
	out = "{\"data\":{\"cp\":96.0,\"w_prime\":200.0,\"fit_r2\":0.99,\"fit_points\":3,\"test_value\":0,\"ftp_w\":0,\"ftp_source\":\"derived\",\"ftp_reason\":\"best 20 minutes 96 W, with 0:00 above zone 3 at most; an FTP needs 5:00 there in one of them\",\"ftp_next\":\"one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride mark <id> ftp20`\"}}"
	info = Db.parse_fit(out, Bool.False)
	(Curve.top_line("Ride", Metric, 90, info, [300, 600, 1200])).text == "No FTP yet - best 20 minutes 96 W, with 0:00 above zone 3 at most; an FTP needs 5:00 there in one of them; one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride mark <id> ftp20`"
		and (Db.parse_fit("{\"data\":{\"ftp_w\":0}}", Bool.False)).why == ""
}
# the logarithm the duration axis places rungs by, against its known values
expect (Curve.log_of(5) - 1.609438).abs() < 0.0005 and (Curve.log_of(3600) - 8.188689).abs() < 0.0005 and (Curve.log_of(1200) - 7.090077).abs() < 0.0005 and Curve.log_of(1) == 0.0

# Over easy efforts the headline names them so and reads what changed on
# steady sessions, by full-string equality: a rise, a fall, a hold inside 2%,
# and too few to compare, on a power and a pace curve. One window holding a
# hard session and the other none reads as windows that do not compare, in
# either order; the engine's "compare", or a window with no best to compare,
# reads the bests as ever.
expect {
	eff = |d| { known: Bool.True, delta_pct: d, name: "cycling", lens: "power", reason: "" }
	bs = [{ secs: 1200, now: 105, prev: 96 }]
	Curve.easy_headline("Ride", 90, Bool.False, eff(6.4)) == "No ride behind these bests, in the last 90 days or the 90 before, was hard, so they are easy efforts, not your limits. On steady cycling, your power per heartbeat is up 6% against the 90 days before."
		and Curve.easy_headline("Ride", 30, Bool.False, eff(-3.0)) == "No ride behind these bests, in the last 30 days or the 30 before, was hard, so they are easy efforts, not your limits. On steady cycling, your power per heartbeat is down 3% against the 30 days before."
		and Curve.easy_headline("Ride", 60, Bool.False, eff(1.9)) == "No ride behind these bests, in the last 60 days or the 60 before, was hard, so they are easy efforts, not your limits. On steady cycling, your power per heartbeat is within 2% of where it was against the 60 days before."
		and Curve.easy_headline("pace:Run", 90, Bool.False, { known: Bool.True, delta_pct: 4.0, name: "running", lens: "speed", reason: "" }) == "No run behind these bests, in the last 90 days or the 90 before, was hard, so they are easy efforts, not your limits. On steady running, your speed per heartbeat is up 4% against the 90 days before."
		and Curve.easy_headline("Ride", 90, Bool.False, Db.no_eff) == "No ride behind these bests, in the last 90 days or the 90 before, was hard, so they are easy efforts, not your limits. Your power per heartbeat on steady rides has no reading to compare."
		and Curve.easy_headline("Ride", 90, Bool.False, { ..Db.no_eff, reason: "1 steady cycling session in the earlier half and 2 in the later carry heart rate and a reading of its power; the trend needs two in each" }) == "No ride behind these bests, in the last 90 days or the 90 before, was hard, so they are easy efforts, not your limits. 1 steady cycling session in the earlier half and 2 in the later carry heart rate and a reading of its power; the trend needs two in each."
		and Curve.mixed_headline("Ride", 90, Bool.True, eff(6.4)) == "The last 90 days held a hard ride and the 90 before did not, so their bests do not compare: the earlier ones are easy efforts, not your limits. On steady cycling, your power per heartbeat is up 6% against the 90 days before."
		and Curve.mixed_headline("Ride", 30, Bool.False, Db.no_eff) == "The 30 days before held a hard ride and the last 30 did not, so their bests do not compare: these are easy efforts, not your limits. Your power per heartbeat on steady rides has no reading to compare."
		and Curve.head_text("Ride", Metric, 90, bs, "easy", eff(6.4)) == Curve.easy_headline("Ride", 90, Bool.False, eff(6.4))
		and Curve.head_text("Ride", Metric, 90, bs, "hard_now_only", eff(6.4)) == Curve.mixed_headline("Ride", 90, Bool.True, eff(6.4))
		and Curve.head_text("Ride", Metric, 90, bs, "hard_before_only", eff(6.4)) == Curve.mixed_headline("Ride", 90, Bool.False, eff(6.4))
		and Curve.head_text("Ride", Metric, 90, bs, "compare", eff(6.4)) == Curve.headline("Ride", Metric, 90, bs)
		and Curve.head_text("Ride", Metric, 90, [{ secs: 1200, now: 105, prev: 0 }], "easy", eff(6.4)) == Curve.headline("Ride", Metric, 90, [{ secs: 1200, now: 105, prev: 0 }])
}

# the engine's reading reaches the window from its curve command, and a
# command that gave none reads the bests as they are
expect (Db.parse_fit("{\"data\":{\"bests_reading\":\"hard_before_only\",\"ftp_w\":0}}", Bool.False)).bests == "hard_before_only" and (Db.parse_fit("{\"data\":{\"ftp_w\":0}}", Bool.False)).bests == "compare"

# A walker's walks behind both windows' bests, easy where heart rate could
# tell and many strapless, read as easy efforts in her own sport's words,
# and her speed a heartbeat gives the engine's reason it reads no walk,
# never a request for walks with heart rate; her line asks no critical
# pace of a walk, whose speed never scores, and names no run, while a
# runner's easy bests still ask for an all-out effort in a run; walks and
# hikes are named alike on their chips.
expect {
	none = { value: 0.0, kind: "none", date: "none" }
	info = { fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 3.0, ok: Bool.True }, test: none, thr: 0.0, thr_known: Bool.True, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "easy_untold", easy_only: Bool.True, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due: Db.no_due }
	bs = [{ secs: 300, now: 1.557, prev: 1.524 }, { secs: 600, now: 1.549, prev: 1.52 }, { secs: 1200, now: 1.541, prev: 1.515 }]
	said = |n| { text: Str.join_with(List.concat([n.status], n.bullets), " ") }
	walk = said(Curve.note_of("pace:Walk", Metric, 90, info, bs))
	run = said(Curve.note_of("pace:Run", Metric, 90, info, bs))
	Curve.head_text("pace:Walk", Metric, 90, bs, "easy_untold", { ..Db.no_eff, reason: "power or speed per heartbeat is read only from rides, runs, rows and swims, not from walking" }) == "No walk behind these bests, in the last 90 days or the 90 before, was hard where heart rate could tell, so they read as easy efforts, not your limits. Power or speed per heartbeat is read only from rides, runs, rows and swims, not from walking."
		and !(Str.contains(Curve.head_text("pace:Walk", Metric, 90, bs, "easy_untold", Db.no_eff), "with heart rate"))
		and Str.starts_with(Curve.head_text("pace:Hike", Metric, 90, bs, "easy_untold", Db.no_eff), "No hike behind these bests")
		and !(Str.contains(walk.text, "all-out")) and !(Str.contains(walk.text, "run")) and !(Str.contains(walk.text, "critical pace"))
		and Str.contains(run.text, "A 3-minute and a 12-minute all-out effort in one run would set it.")
		and Curve.chip_label("pace:Walk") == "walk" and Curve.chip_label("pace:Hike") == "hike"
}

# An easy swimmer whose every pool swim rests at the wall before 5 minutes
# hears that, and what fills the curve, never that she has no pace data;
# one swim reads as one, a runner's stops as stops; an athlete who trains
# no sport the view reads opens on no curve, titled for what it would show.
expect {
	Curve.unbested_note("Swim", 47, 300) == "none of your 47 swims holds 5 minutes of swimming without a rest at the wall, the shortest best this view reads - 5 minutes of swimming without a rest at the wall fills it"
		and Curve.unbested_note("Swim", 1, 300) == "your one swim holds no 5 minutes of swimming without a rest at the wall, the shortest best this view reads - 5 minutes of swimming without a rest at the wall fills it"
		and Curve.unbested_note("Run", 3, 300) == "none of your 3 runs holds 5 minutes of running without a stop, the shortest best this view reads - 5 minutes of running without a stop fills it"
		and Curve.shortest_rung([{ secs: 600, w: 0 }, { secs: 300, w: 0 }, { secs: 1200, w: 0 }]) == 300 and Curve.shortest_rung([]) == 300
		and Curve.title_text(Db.no_curve) == "your best power and pace"
}

# Over bests that are easy efforts in both windows the note says the curve
# shows what easy sessions hold, whatever moved; a duration with no best
# says the window holds none there; a curve read as it is says what it shows.
expect {
	held = [{ secs: 300, now: 1.557, prev: 1.557 }, { secs: 600, now: 1.549, prev: 1.549 }, { secs: 1200, now: 1.541, prev: 1.541 }]
	watts = [{ secs: 300, now: 255, prev: 255 }, { secs: 600, now: 248, prev: 248 }, { secs: 1200, now: 233, prev: 233 }]
	fell = [{ secs: 300, now: 1.4, prev: 1.557 }, { secs: 600, now: 1.549, prev: 1.549 }, { secs: 1200, now: 1.541, prev: 1.541 }]
	gap = [{ secs: 300, now: 1.557, prev: 1.524 }, { secs: 600, now: 1.549, prev: 1.52 }, { secs: 1200, now: 0, prev: 1.515 }]
	walk = "These bests come from easy walks: the curve shows the pace your easy walks hold at each duration, not a limit."
	Curve.advice_text("pace:Walk", Metric, 90, held, "easy_untold") == walk
		and Curve.advice_text("pace:Walk", Metric, 90, fell, "easy_untold") == walk
		and Curve.advice_text("Ride", Metric, 90, held, "easy") == "These bests come from easy rides: the curve shows the power your easy rides hold at each duration, not a limit."
		and Curve.advice_text("pace:Walk", Metric, 90, gap, "easy") == "No 20-minute walk in the last 90 days holds a best, so the curve has none there."
		and Curve.advice_text("Ride", Metric, 90, watts, "compare") == "Nothing fell against the 90 days before."
}

# the empty line wraps inside the content's right edge, never past it
expect Curve.none_room(980.0) == Theme.right_edge(980.0) - Theme.edge_l and Theme.edge_l + Curve.none_room(980.0) <= Theme.right_edge(980.0)

# The headline reads the rows the table lists, so the 15-minute best the
# card leaves out is never counted; a largest change several rows share
# names how many share it rather than one of them; a new athlete's flat
# pace is said once; and nothing is said to have fallen with nothing
# earlier to compare. Bests that read the same are level, whatever the last
# digits a division left them.
expect {
	ride = [{ secs: 5, now: 277, prev: 312 }, { secs: 15, now: 277, prev: 312 }, { secs: 30, now: 277, prev: 312 }, { secs: 60, now: 277, prev: 312 }, { secs: 300, now: 277, prev: 312 }, { secs: 600, now: 277, prev: 251 }, { secs: 900, now: 270, prev: 251 }, { secs: 1200, now: 260, prev: 251 }, { secs: 3600, now: 191, prev: 202 }]
	said = Curve.head_text("Ride", Metric, 90, ride, "compare", Db.no_eff)
	flat = [{ secs: 300, now: 2.1740000000000006, prev: 0 }, { secs: 600, now: 2.1740000000000006, prev: 0 }, { secs: 1200, now: 2.174, prev: 0 }]
	said == "Your power is down at 6 of 8 durations: 11% at each from 5 seconds to 5 minutes, and 5% at 60 minutes. It is up at 10 minutes, 277 W against 251 W, and at 20 minutes, by 4%."
		and Str.starts_with(Curve.headline("pace:Run", Metric, 90, flat), "Nothing in the 90 days before to compare with: your best pace is ")
		and Str.ends_with(Curve.headline("pace:Run", Metric, 90, flat), " at every duration from 5 minutes to 20 minutes.")
		and Curve.suggestion("pace:Run", Metric, 90, flat) == "Every duration from 5 to 20 minutes reads ${Curve.v_text("pace:Run", Metric, 2.174)}: no run went faster, even for 5 minutes."
}

# Every pace the power page prints reads as the terminal prints it for the
# same stored speed (core Units.sport_pace): from 2:00 to 20:00 a kilometre
# and a mile, 1:00 to 4:00 per 100 m swum and 1:20 to 3:30 per 500 m rowed,
# every twentieth of a second, so each tenth and each half-tenth where the
# rounding turns is read
expect {
	sweep = |from_s, to_s| List.map_with_index(List.repeat({}, I64.to_u64_wrap((to_s - from_s) * 20 + 1)), |_u, i| I64.to_f64(from_s) + U64.to_f64(i) / 20.0)
	agree = |curve, units, sport, secs| {
		speed = (Units.pace_basis(units, sport)).m / secs
		# the best as the view carries it, through the bests it reads
		carried = ((List.first(Curve.bests_of([{ secs: 300, w: 1 }], [{ dur_s: 300, watts: speed }], []))) ?? { secs: 0, now: 0.0, prev: 0.0 }).now
		Curve.v_text(curve, units, carried) == "${Units.sport_pace(units, sport, speed)} ${(Units.pace_basis(units, sport)).label}"
	}
	List.all(sweep(120, 1200), |s| agree("pace:Run", Metric, "Run", s))
		and List.all(sweep(120, 1200), |s| agree("pace:Run", Imperial, "Run", s))
		and List.all(sweep(60, 240), |s| agree("pace:Swim", Metric, "Swim", s))
		and List.all(sweep(80, 210), |s| agree("pace:Rowing", Imperial, "Rowing", s))
}
