import core.Fmt
import core.Units
import core.Sports
import core.Load
import core.WorkShare
import core.Cadence
import core.Say
import Metrics
import WorkRest
import Render
import Dates
import Scoring
import Curves
import Progress

# The human screens of sessions: `activity`'s interval, pace-best and work
# lines, `reps`, `progress` and `compare`, and the words for the scoring
# step a session's load came from.

RenderActivity :: [].{

	# signed(), at the precision the signal is displayed in. A pace delta of
	# -0.04 m/s is the difference between 4:00/km and 4:03/km; through fmt0 it
	# renders as "0" and the column reports no change at all.
	# The session's change from first rep to last, signed so NEGATIVE always means WORSE —
	# weaker watts, or slower pace. Sport-consistent by decision: a cyclist and a
	# runner read the same sign for the same event. The cost is that for pace this is the
	# inverse of raw last-minus-first, since pace counts UP as you slow down, so the legend
	# states what the number is rather than how it was subtracted.
	#
	# Takes both ENDPOINTS, not the delta: pace cannot be derived from a speed difference,
	# because k/v_last - k/v_first is not a function of (v_last - v_first).
	fade_value : [Metric, Imperial], F64, F64, Str -> Str
	fade_value = |units, first, last, signal|
		if signal == "pace" {
			if first <= 0.0 or last <= 0.0 {
				"-"
			} else {
				per = match units {
					Metric => 1000.0
					Imperial => 1609.344
				}
				# seconds per unit at each end; slowing means MORE seconds, so first-minus-last
				# is negative exactly when the athlete faded
				d = ((per / first) - (per / last)).round_to_i64_try().ok_or(0)
				if (d >= 0) "+${Render.mmss(d)}" else "-${Render.mmss((d).abs())}"
			}
		} else {
			d = last - first
			mag = seg_value(units, (d).abs(), signal)
			if (d >= 0.0) "+${mag}" else "-${mag}"
		}

	# The progress trend verdict: a closed set of three, pinned by equality below
	# (ADR 0012). Named rather than inline for exactly that reason — see the pin.
	trend_label : Bool, Bool -> Str
	trend_label = |improved, declined|
		if (improved) "improving" else if (declined) "declining" else "holding steady"

	SegRow : { ordinal : I64, kind : Str, start_s : I64, dur_s : I64, avg_signal : F64, signal : Str, peak_hr : F64, avg_hr : F64, rec_drop : F64, rec_drop_known : Bool }

	seg_unit : [Metric, Imperial], Str -> Str
	seg_unit = |units, signal|
		if signal == "power" {
			"W"
		} else if signal == "pace" {
			match units {
				Metric => "/km"
				Imperial => "/mi"
			}
		} else {
			" m/s"
		}

	# The legend names the unit in prose, where the inline suffix's "/km" would read as
	# "reps ... in /km". Same information, different position, so it gets its own spelling
	# rather than the legend trimming a suffix meant to butt against a number.
	seg_legend_unit : [Metric, Imperial], Str -> Str
	seg_legend_unit = |units, signal|
		if signal == "power" {
			"W"
		} else if signal == "pace" {
			Render.pace_unit(units)
		} else {
			"m/s"
		}

	# A rep's rate, in the reader's units. Power stays watts; a PACE signal goes through
	# pace_from_speed. An empty signal keeps fmt2: it means "no signal identified", and
	# inventing a pace for it would assert something the detector did not find.
	seg_value : [Metric, Imperial], F64, Str -> Str
	seg_value = |units, v, signal|
		if (signal == "power") Render.fmt0(v) else if (signal == "pace") Render.pace_from_speed(units, v) else Render.fmt2(v)

	# "4×[3:00 @ 251W / 2:00 easy]" — the detected shape in one line. Reps vary in
	# the wild, so durations/levels are MEDIANS of the work reps; recovery is the
	# median of recovery segments lying BETWEEN the first and last work (a
	# mislabeled pre-work block must not become the "easy" half of a summary).
	# No between-works recoveries (blocks back to back, or a single rep) drops
	# the "/ ..." half.
	interval_summary : [Metric, Imperial], List(SegRow) -> Str
	interval_summary = |units, segs| {
		works = List.keep_if(segs, |s| s.kind == "work")
		n = List.len(works)
		if n == 0 {
			""
		} else {
			first_work = (List.first(works)).map_ok(|w| w.ordinal).ok_or(0)
			last_work = (List.last(works)).map_ok(|w| w.ordinal).ok_or(0)
			recs = List.keep_if(segs, |s| s.kind == "recovery" and s.ordinal > first_work and s.ordinal < last_work)
			med = |xs| {
				sorted = List.sort_with(xs, |a, b| if (a < b) Before else if (a > b) After else Same)
				(List.get(sorted, List.len(sorted) // 2)).ok_or(0.0)
			}
			sig = (List.first(works)).map_ok(|w| w.signal).ok_or("power")
			dur_med = med(List.map(works, |w| ((w.dur_s)).to_f64()))
			level_med = med(List.map(works, |w| w.avg_signal))
			work_part = "${I64.to_str((n).to_i64_wrap())}×[${Render.mmss((dur_med).round_to_i64_try().ok_or(0))} @ ${seg_value(units, level_med, sig)}${seg_unit(units, sig)}"
			if List.is_empty(recs) {
				Str.concat(work_part, "]")
			} else {
				rec_med = med(List.map(recs, |r| ((r.dur_s)).to_f64()))
				"${work_part} / ${Render.mmss((rec_med).round_to_i64_try().ok_or(0))} easy]"
			}
		}
	}

	# The `activity` line for a session's pace bests (Curves.PaceBests): each
	# best stored, as a pace; read between a sparse recording's samples, the
	# recording's spacing and the moving time each best covers; read from a
	# swim's laps with a best covering more than its duration, the time each
	# best covers, since a lap records only its average (Laps.covered_s); a
	# recording too sparse for a best says so. "" with no best and no reason.
	pace_bests_line : [Metric, Imperial], Str, Curves.PaceBests -> Str
	pace_bests_line = |units, sport, b| {
		as_pace = |v| "${Units.sport_pace(units, sport, v)}${(Units.pace_basis(units, sport)).label}"
		rungs = List.keep_if([("5min", b.s300, b.span300_s, 300), ("10min", b.s600, b.span600_s, 600), ("20min", b.s1200, b.span1200_s, 1200)], |(_, v, _, _)| v > 0.0)
		spans = Str.join_with(List.map(rungs, |(_, _, s, _)| Render.mmss(s)), ", ")
		if b.reason_code == "too_sparse" {
			"no best: samples ${b.spacing_s.to_str()} s apart, past the ${Metrics.max_sample_gap_s.to_str()} s a best bridges"
		} else if List.is_empty(rungs) {
			""
		} else {
			shown = Str.join_with(List.map(rungs, |(n, v, _, _)| "${n} ${as_pace(v)}"), " · ")
			if b.between_samples {
				"${shown} · read between samples ${b.spacing_s.to_str()} s apart, over ${spans}"
			} else if List.any(rungs, |(_, _, s, d)| s > d) {
				"${shown} · read from laps, which record only their average, over ${spans}"
			} else {
				shown
			}
		}
	}

	# The `activity` line for a session read as working and resting
	# (WorkRest): its phrases (core WorkShare.parts), the share of it that
	# was work, give or take its error when that reaches a whole point, its
	# working time of the read time, its longest continuous working stretch
	# give or take its error, the working stretches' pace (a ride's watts
	# instead) and their output a heartbeat. A session whose share is not
	# told, whose signal was not recorded, or whose samples lie too far
	# apart, says so; any other unread session has no line ("").
	work_line : [Metric, Imperial], Str, WorkRest.View -> Str
	work_line = |units, sport, w| Str.join_with(WorkShare.parts(units, sport, w), " · ")

	# The `activity` line for a session's cadence (core Cadence): its rate
	# while moving and a row's work a stroke, or why it has none; "" for a
	# sport with no cadence.
	cadence_line : Cadence.Read, Try(F64, [NoStroke]) -> Str
	cadence_line = |cad, stroke| {
		said = Cadence.session_text(cad)
		match stroke {
			Ok(j) if cad.session.known => "${said} · ${Cadence.stroke_text(j)}"
			_ => said
		}
	}

	# A rep's cadence and a row's work a stroke over its stretch
	# (Cadence.spans), each only when it has one.
	rep_cadence : Cadence.Read, [Whole, Within(I64, I64)] -> List(Str)
	rep_cadence = |cad, span| {
		rate = Cadence.block(cad, span)
		stroke = Cadence.per_stroke_j(cad, span)
		if rate.known {
			match stroke {
				Ok(j) => [Cadence.rate_text(cad.count, rate.per_min), Cadence.stroke_text(j)]
				Err(_) => [Cadence.rate_text(cad.count, rate.per_min)]
			}
		} else {
			[]
		}
	}

	# per-rep detail lines under the summary — one work rep per line, its
	# cadence and HR only when measured (honest absence: a rep with no HR
	# simply has no hr clause)
	segments_block : [Metric, Imperial], List(SegRow), (SegRow -> List(Str)) -> Str
	segments_block = |units, segs, cadence_of| {
		works = List.keep_if(segs, |s| s.kind == "work")
		lines = List.map_with_index(
			works,
			|w, i| {
				base = "rep ${I64.to_str(((i)).to_i64_wrap() + 1)}  ${Render.mmss(w.dur_s)} @ ${seg_value(units, w.avg_signal, w.signal)}${seg_unit(units, w.signal)}"
				cad_part = Str.join_with(List.map(cadence_of(w), |p| " · ${p}"), "")
				hr_part = if (w.avg_hr > 0.0) " · hr ${Render.fmt0(w.avg_hr)} avg / ${Render.fmt0(w.peak_hr)} peak" else ""
				drop_part = if (w.rec_drop_known) " · 60s drop ${Render.signed(w.rec_drop)}" else ""
				Str.join_with([base, cad_part, hr_part, drop_part], "")
			},
		)
		Str.join_with(lines, "\n")
	}

	# HR drift across work reps (fatigue signature): last rep's avg minus first's,
	# only when both were measured. Err(NotEnough) below 2 measured reps.
	seg_hr_drift : List(SegRow) -> Try(F64, [NotEnough])
	seg_hr_drift = |segs| {
		measured = List.keep_if(segs, |s| s.kind == "work" and s.avg_hr > 0.0)
		if List.len(measured) < 2 {
			Err(NotEnough)
		} else {
			first = (List.first(measured)).map_ok(|s| s.avg_hr).ok_or(0.0)
			last = (List.last(measured)).map_ok(|s| s.avg_hr).ok_or(0.0)
			Ok(last - first)
		}
	}

	## the group label when progress keys on detected structure rather than name: the
	## shape first, then one anchor-day class name so the reader recognizes the session.
	## "~" because mates match by duration BAND, not exact duration — the label must not
	## promise a precision the predicate does not have.
	structure_group_label : I64, I64, Str, Str -> Str
	structure_group_label = |reps, mean_dur, sig, example|
		"${(reps).to_str()}×[~${Render.mmss(mean_dur)}] ${sig} intervals (${example})"

	# display label for a progress group, from anchor_filter's structured kind
	# what a sport's sessions are called in a sentence: rides, runs, walks
	# and so on by family, and sessions for a sport no family names
	sessions_noun : Str -> Str
	sessions_noun = |sport| {
		fam = Sports.canonical(sport)
		if (fam == "Ride") "rides"
		else if (fam == "Run") "runs"
		else if (fam == "Rowing") "rows"
		else if (fam == "Swim") "swims"
		else if (sport == "Hike") "hikes"
		else if (fam == "Walk") "walks"
		else "sessions"
	}

	progress_group_label : [Metric, Imperial], Str, Str, [Exact, SimilarDistance(F64), LoneNoDistance] -> Str
	progress_group_label = |units, sport, name, kind|
		match kind {
			Exact => name
			SimilarDistance(m) => "${name} (~${Render.fmt1(Render.dist_value(units, m))} ${Render.dist_unit(units)} ${sessions_noun(sport)})"
			LoneNoDistance => "${name} (no distance recorded — can't match similar ${sessions_noun(sport)})"
		}

	# ONE number for the operator and for the sentence describing it. `··· = a break
	# over 90 days` is a user-facing claim, and nothing pinned it: the legend could
	# say "over 60 days" with the comparison still at `> 90` and the whole suite
	# stayed green. Deriving both from this constant makes the drift impossible rather
	# than merely detectable. The inclusivity — `>`, so exactly 90 is NOT a break — is
	# pinned in `tests/E2eProgress.roc`, because a constant cannot express it. Comments across
	# the repo quote the literal 90 as history; only the operator and the legend
	# follow this constant, so moving the number means reading those too.
	gap_days : I64
	gap_days = 90

	# one workout's table + trend verdict, rendered through its sport-aware lens
	# (power->EF, distance->speed/HR, rated->RPE; RPE is lower-is-better). The last two
	# parameters are `scope_dropped`/`scope_why`: the caller passes only the rows the
	# anchor's scope dropped; the lens drops are counted here.
	progress_section : [Metric, Imperial], Str, List(Progress.ProgressRow), Str, [Ef, SpeedHr, Rpe], [Asc, Desc], List(I64), U64, Str -> Str
	progress_section = |units, name, rows, asked, lens, sort, all_days, scope_dropped, scope_why| {
		higher = Progress.lens_higher_better(lens)
		sc = |row| Progress.lens_score(lens, row).ok_or(0.0)
		# `rows` arrives BEFORE the lens gate, so the table can show a session the lens
		# cannot score rather than deleting it. Everything that reasons about VALUE
		# — scale, trend, verdict count, last-vs-best — reads `scored_rows`, because
		# `ok_or(0.0)` would fold a 0 into the mean and squash the bars against a floor no
		# session reached.
		scored_rows = List.keep_if(rows, |r| Progress.lens_score(lens, r).is_ok())
		unscored_n = List.len(rows) - List.len(scored_rows)
		scores = List.map(scored_rows, sc)
		max_s = List.fold(scores, 0.0, |acc, s| acc.max(s))
		min_s = List.fold(scores, max_s, |acc, s| acc.min(s))
		best = if (higher) max_s else min_s
		worst = if (higher) min_s else max_s
		pfmt = |v| match lens {
			Rpe => Render.fmt0(v)
			_ => Render.fmt2(v)
		}
		# the SCORED heart rate, not the stored one. This column sits beside
		# `ef`/`spd_hr`, whose legend reads "per heartbeat" — showing 86 next to a score
		# computed from 147.7 makes the legend false with the divisor nowhere on screen.
		# The stored value is still published raw by `activities --json` and `activity`.
		hr_of = |row| if (row.avg_hr_scored > 0.0) Render.fmt0(row.avg_hr_scored) else "-"
		prim_of = |row|
			# "-", never `0.00` with an empty bar. A fabricated zero in the lens column is
			# the same class of lie as a fabricated gap: it reads as a measured worst-ever
			# session rather than as an absent measurement, and it would sit in the same
			# column the bars are scaled against.
			if Progress.lens_score(lens, row).is_err() {
				"-"
			} else {
				n = Progress.scale_to_blocks(sc(row), worst, best, 12)
				"${pfmt(sc(row))} ${Str.repeat("█", n)}"
			}
		# The ◀ marker rides on the DATE cell, and headers stay terse (meaning lives in
		# the legend, per the numbers-in-tables philosophy) — both keep every column
		# under render_table's column budget so the BAR column is never the widest one
		# that gets squeezed and word-wrapped mid-bar.
		date_of = |row| if (row.date == asked) "${row.date} ◀" else row.date
		# each lens picks its own columns (list of header + per-row cell); the primary
		# (bar) column direction is already handled by best/worst above
		cols =
			match lens {
				Ef => [
					# "-" at zero, not `0`: a zero here is UNREACHABLE on a scored row (the EF lens
					# requires `np_w > 0`), so it can only mean absent, and it only appears on rows
					# the lens cannot score. `kJ` and `load` keep their bare 0 — the file's convention,
					# and a real value there.
					("np (W)", |row| if (row.np_w > 0.0) Render.fmt0(row.np_w) else "-"),
					("hr", hr_of),
					("W/beat", prim_of),
					# aerobic decoupling per session — "-" when not computable,
					# never a fabricated 0 (0.0 is a real, perfect result)
					("drift", |row| if (row.decoupling_known) "${Render.signed(row.decoupling_pct)}%" else "-"),
					("kJ", |row| Render.fmt0(row.output_kj)),
					("load", |row| if (row.load >= 0.5) Render.fmt0(row.load) else "-"),
				]
				SpeedHr => [
					(Units.split_rate_head(units, (List.first(rows)).map_ok(|r| r.sport).ok_or("")), |row| Units.split_rate(units, row.sport, row.distance_m, row.moving_time)),
					("hr", hr_of),
					("speed/beat", prim_of),
					("drift", |row| if (row.decoupling_known) "${Render.signed(row.decoupling_pct)}%" else "-"),
					# same rule: the speed/HR lens requires `distance_m > 0`, so 0.0 km on
					# a row it refused is an absence rather than a measurement
					(Render.dist_unit(units), |row| if (row.distance_m > 0.0) Render.fmt1(Render.dist_value(units, row.distance_m)) else "-"),
					("load", |row| if (row.load >= 0.5) Render.fmt0(row.load) else "-"),
				]
				Rpe => [
					# "-" at zero here too, but NOT for the neighbours' reason: `lens_score(Rpe, r)`
					# requires only `rpe > 0`, so a fully SCORED row can carry duration 0 and render a
					# full bar beside this cell. `0m` was never a measurement either way; the blank is
					# right, the justification is different.
					("duration", |row| if (row.moving_time > 0) Render.mins(row.moving_time) else "-"),
					("hr", hr_of),
					("rpe", prim_of),
					("load", |row| if (row.load >= 0.5) Render.fmt0(row.load) else "-"),
				]
			}
		headers = List.prepend(List.map(cols, |c| c.0), "date")
		to_cells = |row| List.prepend(List.map(cols, |c| (c.1)(row)), date_of(row))
		gap_row = List.map(headers, |_| "···")
		body_rows = {
			folded = List.fold(
				rows,
				{ prev: -1000000.I64, cells: [] },
				|acc, row| {
					days = Dates.date_str_to_days(row.date).ok_or(acc.prev)
					# ...against the UNFILTERED series, not the rows that survived the lens. Folding
					# the gap over the filtered list merges the intervals either side of a dropped ride
					# and announces a break that did not happen — and the legend prints "a break over N
					# days", a claim about TRAINING, so the artifact is a false statement rather than
					# an ambiguous glyph. In production `rows` and `all_days` describe the same set
					# (unscorable rows render; a scope drop removes the row from both), so the fold
					# is an identity there — it stays because it handles the case where the two
					# lists diverge. N is `gap_days`, shared with the comparison below,
					# so the printed threshold cannot drift from the tested one.
					with_gap =
						if acc.prev > -1000000 and Progress.max_real_gap(all_days, acc.prev, days) > gap_days {
							List.append(acc.cells, gap_row)
						} else {
							acc.cells
						}
					{ prev: days, cells: List.append(with_gap, to_cells(row)) }
				},
			)
			# gap markers, scores, and the trend verdict are all computed on the
			# CHRONOLOGICAL rows above; Desc only flips the displayed order. Reversing
			# after the fold keeps each ··· marker between the same two neighbours.
			match sort {
				Asc => folded.cells
				Desc => Render.reverse_list(folded.cells)
			}
		}
		table = Render.render_table(headers, body_rows)
		t = Progress.trend_ends(scores)
		# no baseline (an unscorable first session) claims neither direction — it falls
		# through to "holding steady" rather than inventing a 0% trend
		trend = Progress.pct_change(t.early, t.late)
		improved = match trend {
			Ok(p) => if (higher) (p > 5.0) else (p < -5.0)
			Err(NoBaseline) => False
		}
		declined = match trend {
			Ok(p) => if (higher) (p < -5.0) else (p > 5.0)
			Err(NoBaseline) => False
		}
		label = trend_label(improved, declined)
		# Sessions absent from the table are absent from every figure on this line too, and
		# saying so is the difference between a filtered view and a wrong one.
		#
		# TWO clauses, because the two causes have different OUTCOMES: a scope drop is
		# HIDDEN (a different distance, not in this table), while a lens drop is SHOWN
		# with its lens cells blank — calling it hidden while the reader looks at the row
		# would contradict the table. The SCOPE reason
		# arrives from the caller (only the anchor filter can tell its two truncation kinds
		# apart); the LENS reason derives here, where the count it must agree with is
		# counted. The counts match the payload's `hidden_scope`/`hidden_lens` exactly;
		# only the verb differs — the agent reading `sessions[]` genuinely cannot see those
		# rows, and the athlete can.
		scope_clause =
			if scope_dropped == 0 {
				""
			} else {
				"${U64.to_str(scope_dropped)} hidden: ${scope_why}"
			}
		unscored_clause =
			if unscored_n == 0 {
				""
			} else {
				"${U64.to_str(unscored_n)} shown unscored: ${Progress.lens_needs(lens, unscored_n != 1)}"
			}
		# ONE parenthetical holding both clauses, not two side by side. Two adjacent parens
		# read as two afterthoughts about unrelated things, and these are the two halves of
		# one fact: what happened to the sessions that are not in the trend.
		hidden_note =
			if Str.is_empty(scope_clause) and Str.is_empty(unscored_clause) {
				""
			} else if Str.is_empty(unscored_clause) {
				" (${scope_clause})"
			} else if Str.is_empty(scope_clause) {
				" (${unscored_clause})"
			} else {
				" (${scope_clause}; ${unscored_clause})"
			}
		avg = Metrics.mean(scores)
		short = match lens {
			Ef => "watts per heartbeat"
			SpeedHr => "speed per heartbeat"
			Rpe => "rpe"
		}
		legend = match lens {
			Ef => "W/beat = normalized power (np) / avg HR — watts per heartbeat, climbing = fitter · drift = aerobic decoupling, 2nd half vs 1st — LOWER is better, - = not computable · kJ = total work"
			SpeedHr => "speed/beat = speed per heartbeat — climbing = fitter · drift = aerobic decoupling, 2nd half vs 1st — LOWER is better, - = not computable · ${Units.split_rate_head(units, (List.first(rows)).map_ok(|r| r.sport).ok_or(""))}"
			Rpe => "rpe = how hard it felt (1-10) — for a fixed workout, dropping = adapting"
		}
		# no baseline -> no percentage. Printing "(0%)" there claimed a measurement we
		# never made, which is the whole reason pct_change stopped returning a bare float.
		pct_str = match trend {
			Ok(p) => " (${Render.fmt0(p)}%)"
			Err(_) => ""
		}
		# One session compares its own score against itself, so trend_ends returns early ==
		# late and pct_change dutifully reports a real 0% — "holding steady" reads as a
		# measured finding when it is the absence of one. State the score and stop.
		verdict =
			if List.len(scored_rows) == 1 and scope_dropped == 0 and unscored_n == 0 {
				# "one comparable session" read as though it were pointing at some OTHER
				# session to compare with. The single row IS this session — there is simply
				# no history behind it yet.
				"→ ${short} ${pfmt(avg)} — first session of this workout, nothing to compare against yet"
			} else if List.len(scored_rows) == 1 {
				# ...but only when there IS no history. `hidden_note` once reached the multi-row
				# arm alone, so a workout whose lens could score exactly one session claimed
				# "first session, nothing to compare against yet" over ELEVEN sessions, ten
				# unrated — asserting the absence is worse than the silence it replaced.
				"→ ${short} ${pfmt(avg)} — the only session shown${hidden_note}; the rest are in your log"
			} else {
				"→ ${short} early avg ${pfmt(t.early)} → recent avg ${pfmt(t.late)} (overall avg ${pfmt(avg)}) over ${U64.to_str(List.len(scored_rows))} sessions${hidden_note} — ${label}${pct_str}"
			}
		footer = "${legend}\nbar = scaled worst→best · ◀ marks the asked date · ··· = a break over ${I64.to_str(gap_days)} days"
		"── ${name} ──\n${table}\n\n${verdict}${last_vs_best(scored_rows, lens)}\n\n${footer}"
	}

	# "last vs best" line: the most recent session vs the all-time best FOR THIS LENS
	# (highest score, or lowest for RPE). Empty when last IS the best, or <2 rows.
	last_vs_best : List(Progress.ProgressRow), [Ef, SpeedHr, Rpe] -> Str
	last_vs_best = |rows, lens| {
		higher = Progress.lens_higher_better(lens)
		sc = |row| Progress.lens_score(lens, row).ok_or(0.0)
		pfmt = |v| match lens {
			Rpe => Render.fmt0(v)
			_ => Render.fmt2(v)
		}
		desc = List.sort_with(
			rows,
			|a, b| {
				x = sc(b)
				y = sc(a)
				if (x < y) Before else if (x > y) After else Same
			},
		)
		best_row = if (higher) List.first(desc) else List.last(desc)
		match (List.last(rows), best_row) {
			(Ok(last), Ok(best)) =>
				if last.date == best.date or List.len(rows) < 2 {
					""
				} else {
					# with no baseline there is no gap to state — say nothing rather than
					# "0% below your best", which reads as "you matched it"
					match Progress.pct_change(sc(best), sc(last)) {
						Err(_) => ""
						Ok(g) => {
							word = if (higher) "below your best" else "above your easiest"
							"\n→ last: ${pfmt(sc(last))} (${last.date}) vs best: ${pfmt(sc(best))} (${best.date}) — ${Render.fmt0(g.abs())}% ${word}"
						}
					}
				}

			_ => ""
		}
	}

	# ── rep-level comparison screen ──────────────────────────────
	# One row per session, newest first, with the per-rep watts spelled out so
	# the shape of a session is visible at a glance rather than summarized away.
	# Numbers only — a fade is reported, never judged.
	reps_screen = |units, p| {
		shown = (List.len(p.sessions)).to_i64_wrap()
		# seg_unit carries a leading space for " m/s" so it can suffix a
		# number directly; the legend needs it bare.
		unit = seg_legend_unit(units, p.signal)
		# Rows are RANKED by uniformity and then capped, so saying only "12 of
		# 21" invites the reading that the other 9 are older, when they are in
		# fact the least regular. On this athlete the dropped rows included
		# five sessions from the current year, under a newest-first table.
		more = if (p.matched_total > shown) " · showing the ${I64.to_str(shown)} most uniform of ${I64.to_str(p.matched_total)}" else ""
		# How much of the evidence is itself the shape named in the header.
		# Because the rows are ranked by uniformity, a conforming session can
		# never rank below a non-conforming one: so when this count is under
		# the number shown, it is exact over the WHOLE matched set, not just
		# the visible rows. When every visible row conforms there may be more
		# below the cap, hence the "≥".
		conforming = (List.len(List.keep_if(p.sessions, |s| Progress.is_uniform_reps(s.min_dur_s, s.max_dur_s)))).to_i64_wrap()
		atleast = if (conforming == shown and p.matched_total > shown) "≥" else ""
		# the NOUN follows how many were matched, the VERB how many conform:
		# "1 of 8 matched sessions is itself" -- pluralizing both gives
		# "1 of 8 matched session is itself"
		noun = if (p.matched_total == 1.I64) "matched session" else "matched sessions"
		verb = if (conforming == 1.I64) "is itself" else "are themselves"
		# A trailing clause would describe rows that may not exist: on a first
		# structured session "1 of 1 ... the rest are listed" names a
		# rest of zero. It would also imply the un-annotated rows are the
		# conforming ones, but the annotation fires at a spread of 1.15 and the
		# census counts at 1.6, so on real data that mapping gives 1 where the
		# census says 3.
		rest = p.matched_total - conforming
		# When the window caps and every visible row conforms, `conforming` is a
		# LOWER bound (hidden rows rank worse but may still conform), so the
		# remainder is an UPPER bound. Naming it exactly said "at least 12 of 35"
		# and "the other 23 are not like-for-like" in one breath, while two of
		# those 23 were identical in shape to the anchor.
		tail =
			if rest <= 0 {
				""
			} else if atleast != "" and rest == 1.I64 {
				" — up to one other matches its rep count and duration band without being this shape"
			} else if atleast != "" {
				" — up to ${I64.to_str(rest)} others match its rep count and duration band without being this shape"
			} else if rest == 1.I64 {
				" — the other one matches its rep count and duration band without being this shape"
			} else {
				" — the other ${I64.to_str(rest)} match its rep count and duration band without being this shape"
			}
		# A caveat that fires on 11 of 12 rows has stopped being a caveat, so
		# the count of like-for-like evidence leads instead of hiding in a
		# per-row parenthetical.
		census = "${atleast}${I64.to_str(conforming)} of ${I64.to_str(p.matched_total)} ${noun} ${verb} this repeated shape${tail}"
		# "anchor" is load-bearing: the shape describes the anchor session, and
		# each row states its own spread — claiming it for the whole table would
		# contradict the rows beneath it.
		header = "── anchor ${I64.to_str(p.shape_reps)}×${Render.mmss(p.shape_dur)} · ${p.anchor_date}${more} ──"
		rows = List.map(
			p.sessions,
			|s| {
				# seg_value/seg_unit, not fmt0: on a run avg_signal is metres per
				# second, and fmt0 rendered every rep of a 4:00/km and a 4:13/km
				# session as an identical "4".
				vals = Str.join_with(List.map(s.reps, |r| seg_value(units, r.avg_signal, p.signal)), " · ")
				# signed(), not a hardcoded "+": a HR DROP across reps is a real
				# signal, and a fixed "+" would print it as "hr +-8".
				hr = if (s.hr_rise_known) " · hr ${Render.signed(s.hr_rise_bpm)}" else ""
				spread = if (s.uniformity >= 1.15) " · reps ${Render.mmss(s.min_dur_s)}-${Render.mmss(s.max_dur_s)}" else ""
				"${s.date}  ${vals}  (mean ${seg_value(units, s.mean_signal, p.signal)}, fade ${fade_value(units, (List.first(s.reps)).map_ok(|r| r.avg_signal).ok_or(0.0), (List.last(s.reps)).map_ok(|r| r.avg_signal).ok_or(0.0), p.signal)}${hr}${spread})"
			},
		)
		legend = "reps left to right within each session, in ${unit} · fade = change across the session, NEGATIVE means faded (weaker watts, slower pace) · hr = first-to-last change across reps"
		Str.join_with(List.join([[header, "", census, ""], rows, ["", legend]]), "\n")
	}

	# the scoring step a load came from, in the words a person reads; the
	# payload keeps the stored name, and a name this list lacks reads as stored
	load_model_name : Str -> Str
	load_model_name = |m|
		if (m == "power_stream") "power, second by second"
		else if (m == "weighted_watts") "Strava's weighted power"
		else if (m == "avg_watts") "average power"
		else if (m == "rtss") "pace"
		else if (m == Scoring.erg_load_model) "erg pace as Concept2 watts"
		else if (m == Scoring.erg_unverified_load_model) "erg power, scale unverified"
		else if (m == Scoring.cross_setting_load_model) "pace, against the other setting's threshold"
		else if (m == "hr_zones") "time in heart-rate zones"
		else if (m == "hr_avg") "average heart rate"
		else if (m == "session_rpe") "your rating (session-RPE)"
		else if (m == "strava_rpe") "your rating in Strava (session-RPE)"
		else if (m == "relative_effort") "Strava's relative effort"
		else if (m == Scoring.imputed_load_model) "your median for the sport"
		else if (m == Scoring.hr_strength_load_model) "heart rate with no ratings to scale it"
		else if (m == Scoring.calibrated_load_model) "heart rate scaled by your ratings"
		else if (m == "none") "not scored"
		else if (Str.starts_with(m, "unknown")) "unknown"
		else m

	# one session's load, named by the rung that scored it: power, pace and
	# heart rate score in TSS, while a session rating, relative effort, the
	# athlete's median for the sport or heart rate scaled by the athlete's
	# ratings does not, so those read as load. A load under 1 means no usable
	# data.
	session_load_text : F64, Str -> Str
	session_load_text = |load, load_model| {
		if load < 1.0 {
			"no usable data"
		} else if List.contains(Scoring.tss_load_models, load_model) {
			"${Render.fmt0(load)} TSS"
		} else {
			"${Render.fmt0(load)} load"
		}
	}

	# Each sport family in `rows` (its sessions counted by the rung that
	# scored them, most first, with why an unscored group carries no load,
	# Thresholds.unscored_reason_sql's code), in plain words, with how its
	# sessions were scored: the rungs that scored any, and the unscored count
	# with the reason of its largest group. A family a threshold row names is
	# dropped by the THRESHOLDS area itself.
	scored_without_threshold : List({ fam : Str, lm : Str, n : I64, why : Str }) -> List({ name : Str, how : Str })
	scored_without_threshold = |rows| {
		fams = List.fold(rows, [], |acc, r| if (List.contains(acc, r.fam)) acc else List.append(acc, r.fam))
		List.map(
			fams,
			|f| {
				mine = List.keep_if(rows, |r| r.fam == f)
				lms = List.map(List.keep_if(mine, |r| !(Scoring.unscored(r.lm))), |r| r.lm)
				# heart rate scaled by the ratings and the ratings themselves are one
				# way of scoring, said once
				rated = List.contains(lms, Scoring.calibrated_load_model) and List.contains(lms, "session_rpe")
				scored = List.keep_oks(lms, |lm| if (rated and lm == "session_rpe") Err(Said) else if (rated and lm == Scoring.calibrated_load_model) Ok("heart rate, scaled by how hard you rated each session (session-RPE)") else Ok(load_model_name(lm)))
				open = List.keep_if(mine, |r| Scoring.unscored(r.lm))
				unscored_n = List.fold(open, 0, |a, r| a + r.n)
				why = (List.first(open)).map_ok(|r| r.why).ok_or("no_signal")
				scored_text = if (List.is_empty(scored)) "" else "scored from ${Str.join_with(scored, ", ")}; no threshold needed"
				many = unscored_n > 1
				cause = if (List.contains(Sports.strength_like, f)) "no heart rate or rating to score ${if (many) "them" else "it"} from" else unscored_why(why, f)
				unscored_text = if (unscored_n == 0) "" else "${unscored_n.to_str()} ${if (many) "sessions have" else "session has"} no load: ${cause} - ${Say.rate_step(many)}"
				{ name: Sports.plain_name(f), how: Str.join_with(List.keep_if([scored_text, unscored_text], |t| !(Str.is_empty(t))), "; ") }
			},
		)
	}

	# What a session's zone row says when it holds no heart-rate stream:
	# a recorded average alone cannot place time in zones, and a session
	# with no heart rate at all has none to place; a chest strap or a watch
	# recording heart rate through the session records the stream.
	no_hr_stream_text : Bool, F64 -> Str
	no_hr_stream_text = |hr_known, avg_hr|
		if (hr_known and avg_hr > 0.0) "no heart-rate stream, only an average (${Render.fmt0(avg_hr)} bpm), which places no time in a zone; a chest strap or a watch recording heart rate through the session fills it"
		else "no heart-rate stream; a chest strap or a watch recording heart rate through the session fills it"

	# Why a session carries no load, from its unscored reason
	# (Thresholds.unscored_reason_sql's codes) and its sport: a strength-like
	# session scores from a rating or heart rate, a swim with a distance from
	# a threshold pace too, any other session from a threshold for its power
	# or pace as well, and a sport with no pace rung from the athlete's own
	# median once enough of its sessions before it are measured.
	unscored_why : Str, Str -> Str
	unscored_why = |reason, sport|
		if (reason == "not_analyzed") "not analyzed yet"
		else if (reason == "no_css") "no heart rate or rating, and no threshold pace (critical swim speed) for its pace"
		else if (reason == "no_threshold_pace") "no heart rate or rating, and no threshold pace for its pace, since its 60 days hold no hard effort"
		else if (reason == "too_few_measured") "no power, heart rate or rating${if (Str.is_empty(Sports.pace_threshold_how([sport]))) "" else ", no threshold pace"}, and fewer than ${Scoring.fill_min_sessions.to_str()} measured ${Sports.plain_name(sport)} sessions in the ${Scoring.fill_window_days.to_str()} days before it to fill its load from"
		else if (List.contains(Sports.strength_like, sport)) "no heart rate and no rating"
		else "no heart rate or rating, and no threshold for its power or pace"

	# The one command that scores an unscored session, `id` its activity id
	# or a placeholder: analyze for one it has not reached, else the
	# athlete's rating of it, which scores any sport, given on Strava's save
	# screen or with `stride rate`
	unscored_fix : Str, Str -> Str
	unscored_fix = |reason, id|
		if (reason == "not_analyzed") "`stride analyze` scores it" else "a rating on Strava's save screen or `stride rate ${id} <1-10>` scores it from your rating"

	# unscored_fix, and for a swim or a run the fill had too few measured
	# sessions to score, the threshold pace that would score its pace
	unscored_fix_for : Str, Str, Str -> Str
	unscored_fix_for = |reason, sport, id| {
		paced = Sports.pace_threshold_how([sport])
		if (reason == "too_few_measured" and !(Str.is_empty(paced))) "${unscored_fix(reason, id)}; ${Str.replace_each(paced, "<id>", id)}" else unscored_fix(reason, id)
	}

	# What scores a session of `sport` the fill estimated (Scoring.fill_load)
	# from the session itself: the athlete's rating of it, or for a swim or a
	# run the threshold pace its pace would score against. `id` is its
	# activity id or a placeholder.
	imputed_fix : Str, Str -> Str
	imputed_fix = |sport, id| {
		paced = Sports.pace_threshold_how([sport])
		"a rating on Strava's save screen or `stride rate ${id} <1-10>` scores it from your rating${if (Str.is_empty(paced)) "" else "; ${Str.replace_each(paced, "<id>", id)}"}"
	}

	# What a session the fill estimated says under its load: the load is the
	# athlete's median for the sport, an estimate, and what scores the
	# session itself instead (imputed_fix).
	imputed_note : Str, Str -> Str
	imputed_note = |sport, id| {
		paced = !(Str.is_empty(Sports.pace_threshold_how([sport])))
		"estimated: no power, heart rate, rating or relative effort${if (paced) " and no threshold pace" else ""}, so its load is your median load per hour for ${Sports.plain_name(sport)} over the ${Scoring.fill_window_days.to_str()} days before it; ${imputed_fix(sport, id)}"
	}

	# What a strength-class session scored on its heart rate alone
	# (Scoring.hr_strength_load_model) says under its load: heart rate reads
	# that work low, and what scores it instead, its own rating or enough
	# rated sessions with heart rate to scale it by. `id` is its activity id.
	hr_strength_note : Str -> Str
	hr_strength_note = |id|
		"read from heart rate alone, which reads strength work low; a rating on Strava's save screen or `stride rate ${id} <1-10>` scores it, and ${Scoring.calibration_min_sessions.to_str()} rated sessions of its kind with heart rate scale the rest by your ratings"

	# What scores one of the sessions the fill estimated among `sports`
	# (sport types or family heads) from the session itself: imputed_fix
	# for a total that holds several, with a placeholder id
	imputed_fix_any : List(Str) -> Str
	imputed_fix_any = |sports| {
		paced = Sports.pace_threshold_how(sports)
		"a rating on Strava's save screen or `stride rate <id> <1-10>` scores one from your rating${if (Str.is_empty(paced)) "" else "; ${paced}"}"
	}

	# The lines a screen writes under totals that hold sessions the fill
	# estimated: for each total, `of` naming it ("the week's 420 load"),
	# how much of it those sessions carry and on how many, and, once that
	# share matters for any of them (core Load.estimated_matters), what
	# scores one from the session itself (imputed_fix_any over `sports`,
	# the estimated sessions' sports). A total holding none is left out,
	# and with none anywhere there are no lines.
	estimated_lines : List({ estimated : F64, total : F64, sessions : I64, of : Str }), List(Str) -> List(Str)
	estimated_lines = |totals, sports| {
		held = List.keep_if(totals, |t| t.sessions > 0)
		part = |t| "${Render.fmt0(t.estimated)} of ${t.of} (${Load.estimated_pct(t.estimated, t.total).to_str()}%) on ${t.sessions.to_str()} ${if (t.sessions == 1) "session" else "sessions"}"
		if List.is_empty(held) {
			[]
		} else {
			head = "estimated at your median load per hour for the sport, with no power, heart rate, rating or relative effort: ${Str.join_with(List.map(held, part), ", ")}"
			if (List.any(held, |t| Load.estimated_matters(t.estimated, t.total))) [head, imputed_fix_any(sports)] else [head]
		}
	}

	# ── compare command screen ──────────────────────────────────────────
	# this rolling window vs the prior one, metric by metric, with a signed delta
	# The compare verdict as a PURE producer, extracted so the boundary guard can
	# sweep it — state words only, never advice.
	compare_verdict : F64, F64, F64, Str -> Str
	compare_verdict = |prior_tss, cur_tss, ctl_d, lab| {
		load_word =
			match Progress.pct_change(prior_tss, cur_tss) {
				Err(NoBaseline) =>
					if cur_tss > 0.0 {
						"load resumed (${Render.fmt0(cur_tss)} load vs none the prior ${lab})"
					} else {
						"no load recorded either ${lab}"
					}
				Ok(pct) =>
					if pct > 10.0 {
						"load ramping (${Render.fmt0(pct)}%)"
					} else if pct < -10.0 {
						"load backed off (${Render.fmt0(pct)}%)"
					} else {
						"load steady (${Render.fmt0(pct)}%)"
					}
			}
		"${load_word} · ${fitness_word(ctl_d)}"
	}

	fitness_word : F64 -> Str
	fitness_word = |ctl_d|
		if (ctl_d > 0.5) "fitness building"
		else if (ctl_d < -0.5) "fitness slipping"
		else "fitness holding"

	# The verdict when either window holds an unscored session: its load is
	# no reading, so the two totals are not compared and no trend is drawn
	# from them; the fitness half stands, since fitness is what the scored
	# load built.
	compare_verdict_unscored : I64, I64, F64, Str -> Str
	compare_verdict_unscored = |prior_n, cur_n, ctl_d, lab| {
		n_word = |n| if (n == 1) "1 session" else "${n.to_str()} sessions"
		spread =
			if (prior_n > 0 and cur_n > 0) "${n_word(prior_n)} the prior ${lab} and ${n_word(cur_n)} the last ${lab}"
			else if (prior_n > 0) "${n_word(prior_n)} the prior ${lab}"
			else "${n_word(cur_n)} the last ${lab}"
		"load not compared: ${spread} unscored · ${fitness_word(ctl_d)}"
	}

	# a window's load cell: its scored total, and its unscored sessions beside
	# it, or the word alone when nothing in it was scored
	window_load_cell : F64, I64 -> Str
	window_load_cell = |tss, unscored_n|
		if (unscored_n == 0) Render.fmt0(tss)
		else if (tss < 0.5) "unscored"
		else "${Render.fmt0(tss)} + ${unscored_n.to_str()} unscored"

	compare_screen = |p| {
		c = p.current
		pr = p.prior
		lab = p.window_label
		# The delta is computed from the values AS DISPLAYED, not from the raw
		# F64s: each cell rounds independently, so three individually-correct
		# roundings can contradict each other (276.4 and 232.8 print 276, 233
		# and a raw delta of -44 - every reader subtracts the columns, gets
		# 43, and concludes the arithmetic is wrong). A table must agree with
		# itself; signed() on the raw value remains right for a delta with no
		# columns beside it. The agreement rests
		# on rf sharing fmt0's exact body, ok_or(0) fallback included - change
		# how fmt0 rounds and this rounding must move with it, or the deltas
		# quietly stop describing the cells beside them.
		rf = |x| x.round_to_i64_try().ok_or(0)
		df = |cur, prev| Render.signed((rf(cur) - rf(prev)).to_f64())
		di = |cur, prev| Render.signed(cur.to_f64() - prev.to_f64())
		# fitness reads to the tenth (core Load.reading), and its delta is the
		# difference of the two printed tenths
		ctl_d = (Fmt.tenths_of(c.ctl) - Fmt.tenths_of(pr.ctl)).to_f64() / 10.0
		dt = Fmt.tenths_signed(Fmt.tenths_of(c.ctl) - Fmt.tenths_of(pr.ctl))
		# hard (min) and easy % are measurements only when the window holds
		# zone data at all: an athlete with no HR zones would otherwise read
		# "easy % 0" as zero easy training, when no measurement exists - the
		# season block table renders the same absence as "-", and ADR 0009's
		# rule is that absence is flagged or discriminated, never zeroed.
		zc = |known, v| if (known) v else "-"
		zd = |v| if (c.polarization_known and pr.polarization_known) v else "-"
		# an unscored session's load is no reading, so a window holding one
		# has no total to subtract
		unscored_any = c.unscored_sessions > 0 or pr.unscored_sessions > 0
		table = Render.render_table(
			["metric", "prior ${lab}", "last ${lab}", "Δ"],
			[
				["load", window_load_cell(pr.load, pr.unscored_sessions), window_load_cell(c.load, c.unscored_sessions), if (unscored_any) "-" else df(c.load, pr.load)],
				["sessions", I64.to_str(pr.sessions), I64.to_str(c.sessions), di(c.sessions, pr.sessions)],
				["hard (min)", zc(pr.polarization_known, I64.to_str(Fmt.minutes(pr.hard_s))), zc(c.polarization_known, I64.to_str(Fmt.minutes(c.hard_s))), zd(di(Fmt.minutes(c.hard_s), Fmt.minutes(pr.hard_s)))],
				["easy %", zc(pr.polarization_known, I64.to_str(pr.easy_pct)), zc(c.polarization_known, I64.to_str(c.easy_pct)), zd(di(c.easy_pct, pr.easy_pct))],
				["fitness (ctl)", Load.reading(pr.ctl), Load.reading(c.ctl), dt],
			],
		)
		# Match on the baseline rather than defaulting it: with no prior load there is no
		# percentage to state, and the two no-baseline cases read differently — training
		# after nothing is "resumed", nothing after nothing is not a change at all.
		# Defaulting to 0.0 here reports the second case as "load steady (0%)", which
		# claims a measurement that was never taken.
		# The verdict reads DISPLAYED values on both halves, the same rule as
		# the table's deltas. The ctl half reads the difference of the two
		# printed tenths, so a row reading +0.0 never sits above "fitness
		# building", and a change is called one only past ±0.5 as printed.
		# The load half: a prior in (0, 0.5) displays as 0, and a percentage
		# computed against it bypasses the NoBaseline branch whose whole job
		# is to speak when the table shows none - rounding first sends that
		# case to "vs none", agreeing with the column. compare_verdict itself
		# takes whatever it is given; this caller hands it displayed values,
		# and a caller passing raw deltas could print a verdict the table
		# beside it does not show.
		# each window's load the fill estimated, under the verdict, with what
		# scores one once a window's share matters
		estimated = Str.join_with(
			List.map(
				estimated_lines(
					[
						{ estimated: c.imputed_load, total: c.load, sessions: c.imputed_sessions, of: "the last ${lab}'s ${Render.fmt0(c.load)} load" },
						{ estimated: pr.imputed_load, total: pr.load, sessions: pr.imputed_sessions, of: "the prior ${lab}'s ${Render.fmt0(pr.load)}" },
					],
					p.imputed_sports,
				),
				|l| "\n  ${l}",
			),
			"",
		)
		# each window's sessions whose split stands on an unjudged threshold, which
		# its hard minutes and easy share leave out
		unjudged_windows = [
			{ n: c.split_unjudged_sessions, s: c.split_unjudged_s, sports: c.split_unjudged_sports, of: "last ${lab}" },
			{ n: pr.split_unjudged_sessions, s: pr.split_unjudged_s, sports: pr.split_unjudged_sports, of: "prior ${lab}" },
		]
		unjudged = Str.join_with(List.map(List.keep_if(unjudged_windows, |u| u.n > 0), |u| "\n  ${u.of}: ${Render.unjudged_note(u.n, u.s, u.sports)}"), "")
		if unscored_any {
			"${table}\n\n→ ${compare_verdict_unscored(pr.unscored_sessions, c.unscored_sessions, ctl_d, lab)}\n  an unscored session has no heart rate, rating or threshold to score it from; ${unscored_fix("", "<id>")} (`stride activities` shows its load as -)${estimated}${unjudged}"
		} else {
			"${table}\n\n→ ${compare_verdict(rf(pr.load).to_f64(), rf(c.load).to_f64(), ctl_d, lab)}${estimated}${unjudged}"
		}
	}
}

expect RenderActivity.progress_group_label(Metric, "Ride", "Morning Ride", SimilarDistance(31400.0)) == "Morning Ride (~31.4 km rides)"
# The same distance under the other system — 31400 m is 19.5 mi. Both are asserted
# because a converter tested on one system only proves the identity path.
expect RenderActivity.progress_group_label(Imperial, "Ride", "Morning Ride", SimilarDistance(31400.0)) == "Morning Ride (~19.5 mi rides)"

# EF lens: gap row for >90-day breaks, asked marker, last-vs-best all present.
# The gap half COUNTS markers: the legend ends with `··· = a break over 90 days`,
# so `Str.contains(s, "···")` is true in every rendering and could never fail.
# `all_days` is populated so this exercises the real fold, not the degenerate
# `d - p` path.
expect {
	pr = |date, ef| { name: "X", date, sport: "Ride", distance_m: 0.0, moving_time: 3600, np_w: ef * 100.0, avg_hr: 100.0, avg_hr_scored: 100.0, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	dayof = |x| Dates.date_str_to_days(x).ok_or(0)
	s = RenderActivity.progress_section(Metric, "X", [pr("2025-01-01", 1.5), pr("2025-08-01", 1.2)], "2025-08-01", Ef, Asc, [dayof("2025-01-01"), dayof("2025-08-01")], 0, "a different distance for this workout")
	marks = List.len(Str.split_on(s, "···")) - 1
	marks == 8 and Str.contains(s, "2025-08-01 ◀") and Str.contains(s, "below your best") and Str.contains(s, "declining")
}

# a single session states its score and stops: comparing a value to itself yields a real
# 0%, and "holding steady" would read as a measured finding rather than an absent one
expect {
	pr = |date, ef| { name: "X", date, sport: "Ride", distance_m: 0.0, moving_time: 3600, np_w: ef * 100.0, avg_hr: 100.0, avg_hr_scored: 100.0, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	s = RenderActivity.progress_section(Metric, "X", [pr("2025-01-01", 1.5)], "2025-01-01", Ef, Asc, [], 0, "a different distance for this workout")
	Str.contains(s, "first session of this workout, nothing to compare against yet") and !(Str.contains(s, "holding steady")) and !(Str.contains(s, "(0%)"))
}

# The gap marker is folded over the UNFILTERED series. Both halves asserted —
# asserting only the suppression passes on a build that never draws a marker.
# The measured shape: a no-HR ride on 2025-12-06 between two scorable ones, so the
# real legs are 62 and 41 days (no break) while the rendered rows sit 103 apart.
# `all_days` is DERIVED with the fold's own function — hardcoded day numbers landed
# on a different epoch and both cases drew a marker.
expect {
	pr = |date, ef| { name: "X", date, sport: "Ride", distance_m: 0.0, moving_time: 3600, np_w: ef * 100.0, avg_hr: 100.0, avg_hr_scored: 100.0, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	rendered = [pr("2025-10-05", 1.5), pr("2026-01-16", 1.6)]
	# the dropped 2025-12-06 ride is present in all_days and absent from the rows
	dayof = |x| Dates.date_str_to_days(x).ok_or(0)
	with_dropped = RenderActivity.progress_section(Metric, "X", rendered, "2026-01-16", Ef, Asc, [dayof("2025-10-05"), dayof("2025-12-06"), dayof("2026-01-16")], 1, "a different distance for this workout")
	# ...and with nothing dropped, the same two rows ARE 103 days apart and DO get a marker
	without = RenderActivity.progress_section(Metric, "X", rendered, "2026-01-16", Ef, Asc, [dayof("2025-10-05"), dayof("2026-01-16")], 0, "a different distance for this workout")
	# COUNTED, not `Str.contains`: the legend line ends with "··· = a break over 90 days",
	# so a plain substring test is true of every rendering and the suppression half of this
	# expect passed for the wrong reason. Counting separates the table's marker row from the
	# legend's one mention.
	marks = |x| List.len(Str.split_on(x, "···")) - 1
	marks(with_dropped) == 1 and marks(without) == 8
}

# ...and the footer says what it withheld rather than presenting a filtered count as a
# total. Named by lens, since WHY a session is unscorable is what the athlete can act on.
expect {
	pr = |date, ef| { name: "X", date, sport: "Ride", distance_m: 0.0, moving_time: 3600, np_w: ef * 100.0, avg_hr: 100.0, avg_hr_scored: 100.0, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	rows = [pr("2025-10-05", 1.5), pr("2026-01-16", 1.6)]
	dayof = |x| Dates.date_str_to_days(x).ok_or(0)
	hid = RenderActivity.progress_section(Metric, "X", rows, "2026-01-16", Ef, Asc, [dayof("2025-10-05"), dayof("2025-12-06"), dayof("2026-01-16")], 1, "a different distance for this workout")
	none = RenderActivity.progress_section(Metric, "X", rows, "2026-01-16", Ef, Asc, [dayof("2025-10-05"), dayof("2026-01-16")], 0, "a different distance for this workout")
	Str.contains(hid, "2 sessions (1 hidden: a different distance for this workout)") and Str.contains(none, "2 sessions —")
}

# A lone row means "first session, nothing to compare against" ONLY when nothing
# was hidden. Both arms asserted, and the hidden arm also asserts the ABSENCE of
# the first-session wording — the defect was that the false sentence printed, so a
# check looking only for the new text passes on a build that prints both. Pinned
# HERE because an expect can hold both arms against ONE input; the e2e reaches each
# arm from different data.
expect {
	pr = |date, ef| { name: "X", date, sport: "Ride", distance_m: 0.0, moving_time: 3600, np_w: ef * 100.0, avg_hr: 100.0, avg_hr_scored: 100.0, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	lone = [pr("2025-01-01", 1.5)]
	genuine = RenderActivity.progress_section(Metric, "X", lone, "2025-01-01", Ef, Asc, [], 0, "a different distance for this workout")
	withheld = RenderActivity.progress_section(Metric, "X", lone, "2025-01-01", Ef, Asc, [], 10, "a different distance for this workout")
	Str.contains(genuine, "first session of this workout")
		and !(Str.contains(genuine, "the only session this lens can score"))
		and Str.contains(withheld, "the only session shown (10 hidden: a different distance for this workout)")
		and !(Str.contains(withheld, "first session of this workout"))
}

# the best row's value + full 12-block bar stay on ONE line: terse headers keep the
# progress table under render_table's column budget, so the bar column is never the
# widest-column victim of squeeze-and-word-wrap (a split bar reads as broken output)
expect {
	pr = |date, ef| { name: "X", date, sport: "Ride", distance_m: 0.0, moving_time: 3600, np_w: ef * 100.0, avg_hr: 100.0, avg_hr_scored: 100.0, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	s = RenderActivity.progress_section(Metric, "X", [pr("2025-01-01", 1.2), pr("2025-02-01", 1.66)], "2025-02-01", Ef, Asc, [], 0, "a different distance for this workout")
	Str.contains(s, "1.66 ████████████")
}

# Desc flips only the DISPLAY order — the newest row prints first (everything before
# the 2025-01-01 row already contains 2025-02-01), while the trend verdict is still
# computed chronologically (1.2 → 1.66 reads as improving, not declining)
expect {
	pr = |date, ef| { name: "X", date, sport: "Ride", distance_m: 0.0, moving_time: 3600, np_w: ef * 100.0, avg_hr: 100.0, avg_hr_scored: 100.0, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	s = RenderActivity.progress_section(Metric, "X", [pr("2025-01-01", 1.2), pr("2025-02-01", 1.66)], "2025-02-01", Ef, Desc, [], 0, "a different distance for this workout")
	before_old = List.first(Str.split_on(s, "2025-01-01")).ok_or("")
	Str.contains(before_old, "2025-02-01") and Str.contains(s, "improving")
}

# ADR 0012's hard guard applied to the progress verdict: a closed set of three,
# pinned by full-string EQUALITY. A named function rather than an inline `if` so
# the pin can BE equality — Str.contains accepts every superstring ("holding
# steadyZ" contains "holding steady"), so a substring check cannot pin a closed set.
expect RenderActivity.trend_label(True, False) == "improving"
expect RenderActivity.trend_label(False, True) == "declining"
expect RenderActivity.trend_label(False, False) == "holding steady"
expect List.all(
	[RenderActivity.trend_label(True, False), RenderActivity.trend_label(False, True), RenderActivity.trend_label(False, False)],
	|v| !(Metrics.has_coaching_language(v)),
)

# RPE lens is lower-is-better: RPE dropping 8 -> 6 reads as improving, "above your easiest"
expect {
	pr = |date, rpe| { name: "Lift", date, sport: "WeightTraining", distance_m: 0.0, moving_time: 2700, np_w: 0.0, avg_hr: 0.0, avg_hr_scored: 0.0, rpe, output_kj: 0.0, load: 0.0, np_source: "session_rpe", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	s = RenderActivity.progress_section(Metric, "Lift", [pr("2025-01-01", 8.0), pr("2025-02-01", 6.0), pr("2025-03-01", 7.0)], "2025-03-01", Rpe, Asc, [], 0, "a different distance for this workout")
	Str.contains(s, "│ rpe") and Str.contains(s, "improving") and Str.contains(s, "above your easiest")
}

# compare table + verdict render; ramp shows in the load word
expect {
	w = |load, sessions, hard, easy, ctl| { load, sessions, hard_s: hard * 60, easy_pct: easy, ctl, polarization_known: Bool.True, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0 }
	s = RenderActivity.compare_screen({ imputed_sports: [], period: "7d", window_label: "7d", current: w(227.0, 6.I64, 18.I64, 17.I64, 26.0), prior: w(193.0, 5.I64, 12.I64, 37.I64, 24.0) })
	Str.contains(s, "load") and Str.contains(s, "+34") and Str.contains(s, "ramping") and Str.contains(s, "building")
		and !(Str.contains(s, "estimated"))
}

# a window whose load the fill partly estimated says how much under the
# verdict, the other window too when it holds any, and the fix once a
# window's share matters
expect {
	w = |load, n, est| { load, sessions: 4.I64, hard_s: 0.I64, easy_pct: 100.I64, ctl: 20.0, polarization_known: Bool.True, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], unscored_sessions: 0.I64, imputed_sessions: n, imputed_load: est }
	s = RenderActivity.compare_screen({ imputed_sports: ["Swim"], period: "7d", window_label: "7d", current: w(120.0, 3.I64, 90.0), prior: w(100.0, 1.I64, 10.0) })
	Str.contains(s, "\n  estimated at your median load per hour for the sport, with no power, heart rate, rating or relative effort: 90 of the last 7d's 120 load (75%) on 3 sessions, 10 of the prior 7d's 100 (10%) on 1 session\n  a rating on Strava's save screen or `stride rate <id> <1-10>` scores one from your rating; for a swim, ")
}

# a session scored in TSS says TSS; a rated or relative-effort session says
# load; nothing scored says so
expect RenderActivity.session_load_text(110.4, "power_stream") == "110 TSS"
expect RenderActivity.session_load_text(98.0, "weighted_watts") == "98 TSS"
expect RenderActivity.session_load_text(80.0, "avg_watts") == "80 TSS"
expect RenderActivity.session_load_text(72.0, "rtss") == "72 TSS"
expect RenderActivity.session_load_text(64.4, "erg_pace") == "64 TSS"
expect RenderActivity.session_load_text(64.4, "erg_unverified") == "64 load" and RenderActivity.load_model_name("erg_unverified") == "erg power, scale unverified"
expect RenderActivity.session_load_text(55.0, "hr_zones") == "55 TSS"
expect RenderActivity.session_load_text(48.0, "hr_avg") == "48 TSS"
expect RenderActivity.session_load_text(52.5, "session_rpe") == "53 load"
expect RenderActivity.session_load_text(30.0, "relative_effort") == "30 load"
expect RenderActivity.session_load_text(24.0, "imputed") == "24 load"
expect RenderActivity.session_load_text(43.6, "calibrated_hr") == "44 load"
expect RenderActivity.session_load_text(55.0, "hr_strength") == "55 TSS"
# a lift heart rate alone scored names the weak signal and what scores it
expect RenderActivity.hr_strength_note("42") == "read from heart rate alone, which reads strength work low; a rating on Strava's save screen or `stride rate 42 <1-10>` scores it, and 5 rated sessions of its kind with heart rate scale the rest by your ratings"
expect RenderActivity.session_load_text(0.0, "none") == "no usable data"

# zero prior load must NOT read as "steady 0%" — it's a resumption. The
# window total blends TSS with session-RPE load, so the screen names it load.
expect {
	w = |load, sessions, hard, easy, ctl| { load, sessions, hard_s: hard * 60, easy_pct: easy, ctl, polarization_known: Bool.True, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0 }
	s = RenderActivity.compare_screen({ imputed_sports: [], period: "7d", window_label: "7d", current: w(200.0, 4.I64, 10.I64, 40.I64, 20.0), prior: w(0.0, 0.I64, 0.I64, 0.I64, 18.0) })
	Str.contains(s, "load resumed (200 load vs none the prior 7d)") and !(Str.contains(s, "steady")) and !(Str.contains(s, "TSS"))
}

# the delta agrees with the columns it sits beside: 276.4 and 232.8 display as
# 276 and 233, and the delta is computed from THOSE, so it reads -43 — the raw
# delta -43.6 rounds to -44, which contradicts the subtraction every reader
# performs on the printed cells
expect {
	w = |load, sessions, hard, easy, ctl| { load, sessions, hard_s: hard * 60, easy_pct: easy, ctl, polarization_known: Bool.True, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0 }
	s = RenderActivity.compare_screen({ imputed_sports: [], period: "7d", window_label: "7d", current: w(232.8, 5.I64, 10.I64, 40.I64, 24.0), prior: w(276.4, 6.I64, 12.I64, 38.I64, 24.0) })
	Str.contains(s, "276") and Str.contains(s, "233") and Str.contains(s, "-43") and !(Str.contains(s, "-44"))
}

# a window with no zone data renders hard (min) and easy % as "-", never as a
# number that claims a measurement — and only the zoneless SIDE goes dark: a
# real week beside a zoneless week keeps its own numbers, while the delta,
# which needs both sides, goes dark with the darker one. The sentinels 88 and
# 99 exist nowhere else in the fixture, so their absence is the gating and
# nothing else — and the DELTA cells must go dark too, because +76 and +62
# beside a suppressed cell hand the reader the suppressed values back by
# subtraction (12 + 76 and 37 + 62 recover exactly what the "-" hid).
expect {
	w = |load, sessions, hard, easy, ctl, zk| { load, sessions, hard_s: hard * 60, easy_pct: easy, ctl, polarization_known: zk, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0 }
	s = RenderActivity.compare_screen({ imputed_sports: [], period: "7d", window_label: "7d", current: w(200.0, 4.I64, 88.I64, 99.I64, 20.0, Bool.False), prior: w(193.0, 5.I64, 12.I64, 37.I64, 24.0, Bool.True) })
	Str.contains(s, "-") and Str.contains(s, "37") and Str.contains(s, "12") and !(Str.contains(s, "88")) and !(Str.contains(s, "99")) and !(Str.contains(s, "+76")) and !(Str.contains(s, "+62"))
}

# A window whose every session was split against an unjudged threshold holds no
# share, its cells read "-" and never 0, and each window names the sessions
# it left out with their hours; a window with none names nothing.
expect {
	w = |easy, known, n, secs, sp| { load: 300.0, sessions: 4.I64, hard_s: 0.I64, easy_pct: easy, ctl: 30.0, polarization_known: known, split_unjudged_sessions: n, split_unjudged_s: secs, split_unjudged_sports: sp, unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0 }
	s = RenderActivity.compare_screen({ imputed_sports: [], period: "7d", window_label: "7d", current: w(0.I64, Bool.False, 4.I64, 14400.I64, ["Rowing"]), prior: w(90.I64, Bool.True, 1.I64, 3600.I64, ["VirtualRide"]) })
	clean = RenderActivity.compare_screen({ imputed_sports: [], period: "7d", window_label: "7d", current: w(85.I64, Bool.True, 0.I64, 0.I64, []), prior: w(90.I64, Bool.True, 0.I64, 0.I64, []) })
	Str.contains(s, "\n  last 7d: ${Render.unjudged_note(4, 14400, ["Rowing"])}")
		and Str.contains(s, "\n  prior 7d: ${Render.unjudged_note(1, 3600, ["VirtualRide"])}")
		and List.any(Str.split_on(s, "\n"), |l| Str.contains(l, "easy %") and Str.contains(l, "90") and Str.contains(l, "-") and !(Str.contains(l, " 0 ")))
		and !(Str.contains(clean, "left out of the split"))
		and Str.contains(s, "no hard rowing effort") and Str.contains(s, "no hard cycling effort")
}

# the verdict agrees with the row above it: 23.66 -> 24.20 prints the ctl
# cells as 23.7 and 24.2 and the delta as +0.5, so the verdict says
# holding, though the raw change of 0.54 is over the ±0.5 line; and a
# printed +0.6 says building
expect {
	w = |load, sessions, hard, easy, ctl| { load, sessions, hard_s: hard * 60, easy_pct: easy, ctl, polarization_known: Bool.True, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0 }
	h = RenderActivity.compare_screen({ imputed_sports: [], period: "7d", window_label: "7d", current: w(200.0, 5.I64, 10.I64, 40.I64, 24.2), prior: w(195.0, 5.I64, 10.I64, 40.I64, 23.66) })
	b = RenderActivity.compare_screen({ imputed_sports: [], period: "7d", window_label: "7d", current: w(200.0, 5.I64, 10.I64, 40.I64, 24.2), prior: w(195.0, 5.I64, 10.I64, 40.I64, 23.6) })
	Str.contains(h, "23.7") and Str.contains(h, "24.2") and Str.contains(h, "+0.5") and Str.contains(h, "fitness holding") and !(Str.contains(h, "building"))
		and Str.contains(b, "+0.6") and Str.contains(b, "fitness building")
}

# ...and the LOAD half follows the same rule: a prior of 0.4 TSS displays as
# 0, so the verdict must say "vs none" — a percentage against a baseline the
# table prints as none (250% here) would contradict the column it sits under
expect {
	w = |load, sessions, hard, easy, ctl| { load, sessions, hard_s: hard * 60, easy_pct: easy, ctl, polarization_known: Bool.True, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0 }
	s = RenderActivity.compare_screen({ imputed_sports: [], period: "7d", window_label: "7d", current: w(1.4, 1.I64, 0.I64, 50.I64, 5.0), prior: w(0.4, 1.I64, 0.I64, 50.I64, 5.0) })
	Str.contains(s, "vs none") and !(Str.contains(s, "250"))
}

# an unscored session's 0 is no reading: a week whose only session is an
# unscored lift after a scored ride reads unscored, draws no load trend and
# names what scores it, and a week of unscored swims before a scored one
# draws no "resumed"
expect {
	w = |load, sessions, unscored| { load, sessions, hard_s: 0.I64, easy_pct: 0.I64, ctl: 1.2, polarization_known: Bool.False, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], unscored_sessions: unscored, imputed_sessions: 0.I64, imputed_load: 0.0 }
	lift = RenderActivity.compare_screen({ imputed_sports: [], period: "7d", window_label: "7d", current: w(0.0, 1.I64, 1.I64), prior: w(55.0, 2.I64, 1.I64) })
	swims = RenderActivity.compare_screen({ imputed_sports: [], period: "7d", window_label: "7d", current: w(18.0, 2.I64, 1.I64), prior: w(0.0, 3.I64, 3.I64) })
	Str.contains(lift, "│ load          │ 55 + 1 unscored │ unscored │ -  ")
		and Str.contains(lift, "→ load not compared: 1 session the prior 7d and 1 session the last 7d unscored · fitness holding")
		and Str.contains(lift, "`stride rate <id> <1-10>`")
		and !(Str.contains(lift, "backed off"))
		and Str.contains(swims, "load not compared: 3 sessions the prior 7d and 1 session the last 7d unscored")
		and !(Str.contains(swims, "resumed"))
		and !(Metrics.has_coaching_language(RenderActivity.compare_verdict_unscored(1, 0, 0.0, "7d")))
}

expect RenderActivity.window_load_cell(55.0, 0) == "55" and RenderActivity.window_load_cell(0.0, 2) == "unscored" and RenderActivity.window_load_cell(18.0, 1) == "18 + 1 unscored"

# the reason and the fix for an unscored session, by its reason and sport
expect RenderActivity.unscored_why("no_signal", "WeightTraining") == "no heart rate and no rating"
	and RenderActivity.unscored_why("no_signal", "Run") == "no heart rate or rating, and no threshold for its power or pace"
	and RenderActivity.unscored_why("no_css", "Swim") == "no heart rate or rating, and no threshold pace (critical swim speed) for its pace"
	and RenderActivity.unscored_why("no_threshold_pace", "Run") == "no heart rate or rating, and no threshold pace for its pace, since its 60 days hold no hard effort"
	and RenderActivity.unscored_why("too_few_measured", "Walk") == "no power, heart rate or rating, and fewer than 5 measured walking sessions in the 90 days before it to fill its load from"
	and RenderActivity.unscored_fix("no_signal", "42") == "a rating on Strava's save screen or `stride rate 42 <1-10>` scores it from your rating"
	and RenderActivity.unscored_fix("not_analyzed", "42") == "`stride analyze` scores it"
	and RenderActivity.unscored_why("too_few_measured", "Swim") == "no power, heart rate or rating, no threshold pace, and fewer than 5 measured swimming sessions in the 90 days before it to fill its load from"
	and RenderActivity.unscored_fix_for("too_few_measured", "Swim", "42") == "a rating on Strava's save screen or `stride rate 42 <1-10>` scores it from your rating; for a swim, ${Sports.css_how}: `stride mark 42 css`"
	and RenderActivity.unscored_fix_for("too_few_measured", "Walk", "42") == RenderActivity.unscored_fix("too_few_measured", "42")
	and RenderActivity.unscored_fix_for("no_signal", "Run", "42") == RenderActivity.unscored_fix("no_signal", "42")

# a session the fill estimated says its load is an estimate, names the
# rating that scores it instead, and for a swim or a run the threshold
# pace with its own id; a walk names no threshold
expect {
	swim = RenderActivity.imputed_note("Swim", "42")
	walk = RenderActivity.imputed_note("Walk", "7")
	Str.starts_with(swim, "estimated: no power, heart rate, rating or relative effort and no threshold pace, so its load is your median load per hour for swimming over the 90 days before it")
		and Str.contains(swim, "`stride rate 42 <1-10>`")
		and Str.contains(swim, "`stride mark 42 css`")
		and Str.contains(RenderActivity.imputed_note("Run", "9"), "`stride mark 9 5k`")
		and walk == "estimated: no power, heart rate, rating or relative effort, so its load is your median load per hour for walking over the 90 days before it; a rating on Strava's save screen or `stride rate 7 <1-10>` scores it from your rating"
}

# totals holding estimated sessions say how much of each is estimated; the
# fix follows only once one share reaches the rule's threshold, and names
# a threshold pace only for the swims and runs among them; no estimated
# session is no line
expect {
	small = RenderActivity.estimated_lines([{ estimated: 10.0, total: 200.0, sessions: 1, of: "the week's 200 load" }], ["Walk"])
	big = RenderActivity.estimated_lines([{ estimated: 30.0, total: 100.0, sessions: 3, of: "the last 7d's 100 load" }, { estimated: 0.0, total: 90.0, sessions: 0, of: "the prior 7d's 90" }], ["Swim"])
	small == ["estimated at your median load per hour for the sport, with no power, heart rate, rating or relative effort: 10 of the week's 200 load (5%) on 1 session"]
		and big == ["estimated at your median load per hour for the sport, with no power, heart rate, rating or relative effort: 30 of the last 7d's 100 load (30%) on 3 sessions", "a rating on Strava's save screen or `stride rate <id> <1-10>` scores one from your rating; for a swim, ${Sports.css_mark}"]
		and RenderActivity.estimated_lines([{ estimated: 0.0, total: 90.0, sessions: 0, of: "x" }], []) == []
}

# ── interval structure rendering ────────────────────────────────────

# summary uses medians and drops the recovery half when there are no recoveries
expect {
	seg = |o, k, d, v| { ordinal: o, kind: k, start_s: 0.I64, dur_s: d, avg_signal: v, signal: "power", peak_hr: 0.0, avg_hr: 0.0, rec_drop: 0.0, rec_drop_known: False }
	full = RenderActivity.interval_summary(Metric, [seg(0.I64, "warmup", 300.I64, 120.0), seg(1.I64, "work", 181.I64, 251.0), seg(2.I64, "recovery", 120.I64, 100.0), seg(3.I64, "work", 179.I64, 249.0), seg(4.I64, "cooldown", 300.I64, 110.0)])
	lone = RenderActivity.interval_summary(Metric, [seg(0.I64, "work", 1200.I64, 258.0)])
	none = RenderActivity.interval_summary(Metric, [seg(0.I64, "recovery", 600.I64, 100.0)])
	# a recovery-shaped block BEFORE the first work must not become the "easy" half
	pre = RenderActivity.interval_summary(Metric, [seg(0.I64, "recovery", 300.I64, 100.0), seg(1.I64, "work", 1200.I64, 258.0)])
	full == "2×[3:01 @ 251W / 2:00 easy]" and lone == "1×[20:00 @ 258W]" and none == "" and pre == "1×[20:00 @ 258W]"
}

# The same shape for a PACE-routed session. This is the documented format in SKILL.md,
# so it is asserted rather than described.
expect {
	pseg = |o, k, d, v| { ordinal: o, kind: k, start_s: 0.I64, dur_s: d, avg_signal: v, signal: "pace", peak_hr: 0.0, avg_hr: 0.0, rec_drop: 0.0, rec_drop_known: False }
	reps = [pseg(0.I64, "work", 240.I64, 4.1667), pseg(1.I64, "recovery", 120.I64, 2.0), pseg(2.I64, "work", 240.I64, 4.1667)]
	RenderActivity.interval_summary(Metric, reps) == "2×[4:00 @ 4:00/km / 2:00 easy]"
		# and the unit follows the reader, while the VALUE is the same session
		and RenderActivity.interval_summary(Imperial, reps) == "2×[4:00 @ 6:26/mi / 2:00 easy]"
		# and the NO-RECOVERY form, which is what the e2e fixture (activity 9003) actually
		# emits — two work reps and no recovery row. Without this the shipped string is the
		# one string nothing pins: the arms above cover only the with-recovery shape, and the
		# e2e regex accepts either, so the exact form the payload really carries went unasserted.
		and RenderActivity.interval_summary(Metric, [pseg(0.I64, "work", 240.I64, 4.1667), pseg(1.I64, "work", 240.I64, 4.13)]) == "2×[4:00 @ 4:00/km]"
}

# rep lines carry HR only when measured; drift needs two measured reps
expect {
	seg = |hr, drop_known| { ordinal: 0.I64, kind: "work", start_s: 0.I64, dur_s: 180.I64, avg_signal: 250.0, signal: "power", peak_hr: hr + 8.0, avg_hr: hr, rec_drop: 20.0, rec_drop_known: drop_known }
	with_hr = RenderActivity.segments_block(Metric, [seg(150.0, True)], |_| [])
	no_hr = RenderActivity.segments_block(Metric, [seg(0.0, False)], |_| [])
	drift = RenderActivity.seg_hr_drift([seg(150.0, True), seg(158.0, True)])
	Str.contains(with_hr, "hr 150 avg / 158 peak") and Str.contains(with_hr, "60s drop +20")
		and !(Str.contains(no_hr, "hr"))
		and drift == Ok(8.0)
		# one measured rep is NOT a drift — Ok(0.0) here would print a fabricated
		# flat-drift verdict on every single-rep session
		and RenderActivity.seg_hr_drift([seg(150.0, True)]) == Err(NotEnough)
}

# reps_screen: units, sign, caption and census, each pinned against a shape real
# data produces.
expect {
	rep = |v| { avg_signal: v, ordinal: 0.I64, dur_s: 240.I64 }
	sess = |date, unif, hr_rise, mean, fade, vals| {
		date,
		uniformity: unif,
		min_dur_s: 240.I64,
		max_dur_s: 241.I64,
		mean_signal: mean,
		fade_signal: fade,
		hr_rise_bpm: hr_rise,
		hr_rise_known: True,
		reps: List.map(vals, rep),
	}
	power = RenderActivity.reps_screen(
		Metric,
		{
			anchor_date: "2026-08-16",
			shape_reps: 3.I64,
			shape_dur: 718.I64,
			matched_total: 21.I64,
			signal: "power",
			sessions: [sess("2026-08-16", 1.01, 11.0, 262.0, -16.0, [268.0, 265.0, 252.0])],
		},
	)
	pace = RenderActivity.reps_screen(
		Metric,
		{
			anchor_date: "2026-08-10",
			shape_reps: 5.I64,
			shape_dur: 241.I64,
			matched_total: 2.I64,
			signal: "pace",
			sessions: [
				sess("2026-08-10", 1.01, 12.0, 4.15, -0.04, [4.1667, 4.13]),
				sess("2026-05-10", 1.01, 12.0, 3.94, -0.03, [3.9526, 3.92]),
			],
		},
	)
	# some shown rows do NOT conform, so the count is exact and the remainder
	# is named rather than hedged
	mixed = RenderActivity.reps_screen(
		Metric,
		{
			anchor_date: "2026-08-16",
			shape_reps: 3.I64,
			shape_dur: 718.I64,
			matched_total: 3.I64,
			signal: "power",
			sessions: [
				sess("2026-08-16", 1.01, 11.0, 262.0, -16.0, [268.0, 252.0]),
				{ date: "2025-10-15", uniformity: 4.3, min_dur_s: 264.I64, max_dur_s: 1144.I64, mean_signal: 236.0, fade_signal: -5.0, hr_rise_bpm: 13.0, hr_rise_known: True, reps: List.map([231.0, 227.0], rep) },
			],
		},
	)
	dropped = RenderActivity.reps_screen(
		Metric,
		{
			anchor_date: "2023-02-11",
			shape_reps: 7.I64,
			shape_dur: 63.I64,
			matched_total: 16.I64,
			signal: "power",
			sessions: [sess("2023-02-11", 1.02, -8.0, 248.0, -11.0, [248.0, 236.0])],
		},
	)
	# pace renders as time-per-distance, not the stored m/s: 4.1667 m/s is 4:00/km
	# both rendered every rep as "4", making the whole screen useless for runs
	Str.contains(pace, "4:00") and Str.contains(pace, "in min/km")
		# and the fade is signed so NEGATIVE means slower, matching how watts read
		and Str.contains(pace, "fade -0:02")
		# a HR DROP across reps rendered as "hr +-8" -- the + was hardcoded
		and Str.contains(dropped, "hr -8") and !(Str.contains(dropped, "+-"))
		# rows are ranked by uniformity then capped, so "showing 12 of 21" reads as
		# "the other 9 are older" when they are the least regular
		and Str.contains(power, "most uniform of 21")
		# and the count of like-for-like evidence leads, rather than hiding in a
		# per-row caveat that fired on 11 of 12 rows
		# a contains-check on "1 of 21" passes with or without the ≥, so the ≥
		# itself is pinned, along with a case where it must be ABSENT.
		# capped AND every shown row conforms: the count is a LOWER bound, so the
		# remainder is hedged rather than named exactly -- "≥1 of 21" and "the
		# other 20" together would contradict each other
		and Str.contains(power, "≥1 of 21 matched sessions is itself")
		and Str.contains(power, "up to 20 others")
		# ...and the HEDGED branch needs the singular too, or it reads "up to 1
		# others match".
		and Str.contains(
			RenderActivity.reps_screen(
				Metric,
				{
					anchor_date: "2026-08-16",
					shape_reps: 3.I64,
					shape_dur: 718.I64,
					matched_total: 2.I64,
					signal: "power",
					sessions: [sess("2026-08-16", 1.01, 11.0, 262.0, -16.0, [268.0, 252.0])],
				},
			),
			"up to one other matches",
		)
		and !(Str.contains(power, "the other 20"))
		# the NOUN stays plural even when one row conforms
		and !(Str.contains(power, "matched session is"))
		# nothing capped and everything conforms: no ≥, and no clause naming a
		# remainder of zero (it read "1 of 1 ... the rest are listed")
		and Str.contains(pace, "2 of 2 matched sessions are themselves")
		and !(Str.contains(pace, "≥"))
		and !(Str.contains(pace, "the other"))
		and !(Str.contains(pace, "up to"))
		and Str.contains(mixed, "1 of 3 matched sessions is itself")
		and Str.contains(mixed, "the other 2 match its rep count")
		and !(Str.contains(mixed, "≥")) and !(Str.contains(mixed, "up to"))
		and Str.contains(power, "W ·") and !(Str.contains(power, "m/s"))
}

# fade_value inherits the rounds-away-but-still-a-direction contract that Render.roc's
# signed expects pin, which is why a pace fade keeps its sign instead of collapsing to a
# bare zero. It takes ENDPOINTS, not a delta, because a pace change cannot be derived
# from a speed change.
# Sign is flipped for pace so NEGATIVE means worse in both sports:
# 4.1667 m/s -> 4.13 m/s is a slowdown of 2.13 s/km, so it reads -0:02, not +0:02.
expect RenderActivity.fade_value(Metric, 4.1667, 4.13, "pace") == "-0:02"
expect RenderActivity.fade_value(Imperial, 4.1667, 4.13, "pace") == "-0:03"
# speeding up reads positive, the same direction a power gain does
expect RenderActivity.fade_value(Metric, 4.13, 4.1667, "pace") == "+0:02"
expect RenderActivity.fade_value(Metric, 250.0, 240.0, "power") == "-10"
expect RenderActivity.fade_value(Metric, 240.0, 250.0, "power") == "+10"
# a missing endpoint is not a fade of zero
expect RenderActivity.fade_value(Metric, 0.0, 4.13, "pace") == "-"

# ── the engine/coach boundary across this module's verdict producers ────
# Every human verdict line stride renders is state, never advice. Each producer
# is exercised at representative inputs and swept with the shared predicate —
# mutation-tested wording ("you should consider a rest day") fails here. Every
# other Render module sweeps its own producers the same way (ADR 0012).
expect {
	compare_verdicts = [
		RenderActivity.compare_verdict(958.0, 1181.0, 6.0, "28d"),
		RenderActivity.compare_verdict(1181.0, 900.0, -2.0, "28d"),
		RenderActivity.compare_verdict(1000.0, 1030.0, 0.0, "28d"),
		RenderActivity.compare_verdict(0.0, 500.0, 3.0, "week"),
		RenderActivity.compare_verdict(0.0, 0.0, 0.0, "week"),
	]
	List.all(compare_verdicts, |v| !(Metrics.has_coaching_language(v)))
}

# the HARD boundary invariant for compare: the verdict templates are a
# CLOSED SET, pinned by full-string equality like form_label — a reworded
# template ("time to push harder") fails HERE even if the denylist misses it.
# One pin per load template, cycling the three fitness words.
expect {
	RenderActivity.compare_verdict(1000.0, 1200.0, 6.0, "28d") == "load ramping (20%) · fitness building"
		and RenderActivity.compare_verdict(1200.0, 900.0, -2.0, "28d") == "load backed off (-25%) · fitness slipping"
		and RenderActivity.compare_verdict(1000.0, 1030.0, 0.0, "28d") == "load steady (3%) · fitness holding"
		and RenderActivity.compare_verdict(0.0, 500.0, 3.0, "week") == "load resumed (500 load vs none the prior week) · fitness building"
		and RenderActivity.compare_verdict(0.0, 0.0, 0.0, "week") == "no load recorded either week · fitness holding"
}

# doctor names each scoring step in words; a name the list lacks reads as stored
expect List.map(["power_stream", "rtss", "erg_pace", "hr_zones", "session_rpe", "strava_rpe", "relative_effort", "imputed", "hr_strength", "calibrated_hr", "none", "unknown (pre-provenance)", "later_model"], RenderActivity.load_model_name) == ["power, second by second", "pace", "erg pace as Concept2 watts", "time in heart-rate zones", "your rating (session-RPE)", "your rating in Strava (session-RPE)", "Strava's relative effort", "your median for the sport", "heart rate with no ratings to scale it", "heart rate scaled by your ratings", "not scored", "unknown", "later_model"]

# A run/walk read by its cadence: its share, give or take its error, its
# working time of the read time, its longest run, its running pace and
# metres a heartbeat; a share not told says why.
expect {
	w = { read: Bool.True, basis: "cadence", reason_code: "", share_known: Bool.True, working_s: 480, resting_s: 1320, longest_s: 60, working_pct: 26.7, err_s: 160, err_pct: 8.9, longest_err_s: 38, spacing_s: 20, speed_mps: 2.3, speed_known: Bool.True, watts: 0.0, watts_known: Bool.False, hr: 138.0, hr_known: Bool.True, per_beat: 1.0, per_beat_known: Bool.True, per_beat_lens: "speed" }
	RenderActivity.work_line(Metric, "Run", w) == "27% ± 9 running (8:00 of 30:00) · longest continuous 1:00 ± 0:38 · pace 7:15 /km · 1.00 m a heartbeat"
		and RenderActivity.work_line(Metric, "Ride", { ..w, basis: "power", err_pct: 0.2, longest_err_s: 0, speed_known: Bool.False, watts: 84.0, watts_known: Bool.True, per_beat: 0.68, per_beat_lens: "power" }) == "27% pedalling (8:00 of 30:00) · longest continuous 1:00 · 84 W · 0.68 W a heartbeat"
		and RenderActivity.work_line(Metric, "Run", { ..w, basis: "speed", reason_code: "uncertain_speed", share_known: Bool.False }) == "running or walking: can't tell - its speeds don't split into running and walking: they sit between a walk and a jog, where speed alone can't place them · pace 7:15 /km · 1.00 m a heartbeat"
		and RenderActivity.work_line(Metric, "Run", { ..w, reason_code: "too_coarse", share_known: Bool.False }) == "running or walking: can't tell - samples 20 s apart, too far apart for stretches this short"
		and RenderActivity.work_line(Metric, "Run", { ..w, read: Bool.False, share_known: Bool.False, basis: "", reason_code: "no_signal" }) == "running or walking: can't tell - no cadence or distance stream"
		and RenderActivity.work_line(Metric, "WeightTraining", { ..w, read: Bool.False, share_known: Bool.False, basis: "", reason_code: "not_read" }) == ""
		and RenderActivity.work_line(Metric, "Hike", { ..w, basis: "moving", working_pct: 96.4, working_s: 5205, resting_s: 195, err_pct: 0.0, longest_s: 2410, longest_err_s: 0, speed_mps: 1.1, per_beat_known: Bool.False }) == "96% hiking (1:26:45 of 1:30:00) · longest continuous 40:10 · pace 15:09 /km"
		and RenderActivity.work_line(Metric, "Walk", { ..w, read: Bool.False, share_known: Bool.False, basis: "", reason_code: "no_signal" }) == "walking or resting: can't tell - no distance stream"
		and !(Metrics.has_coaching_language(RenderActivity.work_line(Metric, "Run", w)))
}

# A session's pace bests: on a 1 Hz recording the paces alone; read between
# a sparse recording's samples, with its spacing and the moving time each
# best covers; read from a pool swim's laps, the time each best covers when
# one covers more than its duration, and the paces alone when every best
# covers its own; a recording too sparse for any best says so, an
# open-water swim's too and a pool swim's, which steps by a length, never;
# nothing at all without a best.
expect {
	stored = { s300: 2.5, s600: 2.5, s1200: 2.4, span300_s: 300, span600_s: 600, span1200_s: 1200, spacing_s: 1 }
	sparse = { s300: 2.5, s600: 2.5, s1200: 2.4, span300_s: 309, span600_s: 608, span1200_s: 1209, spacing_s: 12 }
	none = { s300: 0.0, s600: 0.0, s1200: 0.0, span300_s: 0, span600_s: 0, span1200_s: 0, spacing_s: 45 }
	lapped = { s300: 1.25, s600: 1.0, s1200: 1.0, span300_s: 300, span600_s: 1775, span1200_s: 1775, spacing_s: 23 }
	RenderActivity.pace_bests_line(Metric, "Run", Curves.pace_bests_view(Bool.False, stored)) == "5min 6:40/km · 10min 6:40/km · 20min 6:57/km"
		and RenderActivity.pace_bests_line(Metric, "Run", Curves.pace_bests_view(Bool.False, sparse)) == "5min 6:40/km · 10min 6:40/km · 20min 6:57/km · read between samples 12 s apart, over 5:09, 10:08, 20:09"
		and RenderActivity.pace_bests_line(Metric, "Run", Curves.pace_bests_view(Bool.False, { ..sparse, s1200: 0.0, span1200_s: 0 })) == "5min 6:40/km · 10min 6:40/km · read between samples 12 s apart, over 5:09, 10:08"
		and Str.ends_with(RenderActivity.pace_bests_line(Metric, "Swim", Curves.pace_bests_view(Bool.True, lapped)), " · read from laps, which record only their average, over 5:00, 29:35, 29:35")
		and !(Str.contains(RenderActivity.pace_bests_line(Metric, "Swim", Curves.pace_bests_view(Bool.True, { ..lapped, span600_s: 600, span1200_s: 1200 })), "laps"))
		and RenderActivity.pace_bests_line(Metric, "Run", Curves.pace_bests_view(Bool.False, none)) == "no best: samples 45 s apart, past the 30 s a best bridges"
		and RenderActivity.pace_bests_line(Metric, "Swim", Curves.pace_bests_view(Bool.True, none)) == ""
		and RenderActivity.pace_bests_line(Metric, "Swim", Curves.pace_bests_view(Bool.False, { ..none, spacing_s: 150 })) == "no best: samples 150 s apart, past the 30 s a best bridges"
		and RenderActivity.pace_bests_line(Metric, "Run", Curves.pace_bests_view(Bool.False, { ..none, spacing_s: 1 })) == ""
		and !(Curves.pace_bests_view(Bool.True, sparse).between_samples)
		and !(Metrics.has_coaching_language(RenderActivity.pace_bests_line(Metric, "Run", Curves.pace_bests_view(Bool.False, sparse))))
}

# a session with only an average heart rate, and one with none, say why the
# zone row is empty and what records a stream
expect Str.starts_with(RenderActivity.no_hr_stream_text(Bool.True, 140.0), "no heart-rate stream, only an average (140 bpm)")
	and RenderActivity.no_hr_stream_text(Bool.False, 0.0) == "no heart-rate stream; a chest strap or a watch recording heart rate through the session fills it"

# a group of walks of one distance is named walks, never rides
expect RenderActivity.progress_group_label(Metric, "Walk", "Morning Walk", SimilarDistance(3500.0)) == "Morning Walk (~3.5 km walks)"
	and RenderActivity.progress_group_label(Metric, "Hike", "Hill", LoneNoDistance) == "Hill (no distance recorded — can't match similar hikes)"
	and RenderActivity.sessions_noun("VirtualRide") == "rides" and RenderActivity.sessions_noun("Yoga") == "sessions"

# heart rate scaled by the ratings and the ratings themselves read as one
# way of scoring a lifter's sessions
expect RenderActivity.scored_without_threshold([{ fam: "WeightTraining", lm: Scoring.calibrated_load_model, n: 30, why: "" }, { fam: "WeightTraining", lm: "session_rpe", n: 10, why: "" }])
	== [{ name: Sports.plain_name("WeightTraining"), how: "scored from heart rate, scaled by how hard you rated each session (session-RPE); no threshold needed" }]

# a walker's families read how each was scored, and a family with unscored
# sessions says why, by the reason its sessions carry
expect RenderActivity.scored_without_threshold([{ fam: "Walk", lm: "imputed", n: 30, why: "" }, { fam: "Walk", lm: "hr_zones", n: 10, why: "" }, { fam: "Walk", lm: "none", n: 4, why: "too_few_measured" }, { fam: "Yoga", lm: "hr_zones", n: 3, why: "" }, { fam: "Yoga", lm: "none", n: 1, why: "no_signal" }])
	== [
		{ name: "walking", how: "scored from your median for the sport, time in heart-rate zones; no threshold needed; 4 sessions have no load: no power, heart rate or rating, and fewer than 5 measured walking sessions in the 90 days before it to fill its load from - rate how hard they felt on Strava, or `stride rate <id> <1-10>`" },
		{ name: "yoga", how: "scored from time in heart-rate zones; no threshold needed; 1 session has no load: no heart rate or rating to score it from - rate how hard it felt on Strava, or `stride rate <id> <1-10>`" },
	]

# A rep's line carries its cadence beside its power over the seconds to the
# next rep's start, and a row's its work a stroke; a ride whose stored
# streams hold no cadence says so in those words and its reps carry no
# rate, never a 0; a session whose streams stride does not hold has no line.
expect {
	secs = |from, n, v| Iter.fold((0.I64..<n).iter(), [], |acc, i| List.append(acc, { t: from + i, v }))
	rep = { ordinal: 1.I64, kind: "work", start_s: 300.I64, dur_s: 240.I64, avg_signal: 230.0, signal: "power", peak_hr: 0.0, avg_hr: 0.0, rec_drop: 0.0, rec_drop_known: Bool.False }
	span = Within(300, 540)
	ride = Cadence.read("Ride", Stored(List.join([secs(0, 300, 85.0), secs(300, 240, 92.0), secs(540, 60, 85.0)])))
	row = Cadence.with_watts(Cadence.read("Rowing", Stored(List.concat(secs(0, 300, 22.0), secs(300, 300, 28.0)))), Bool.True, secs(0, 600, 230.0))
	bare = Cadence.read("Ride", Stored([]))
	gone = Cadence.read("Ride", NoStreams)
	RenderActivity.segments_block(Metric, [rep], |_| RenderActivity.rep_cadence(ride, span)) == "rep 1  4:00 @ 230W · 92 rpm"
		and RenderActivity.segments_block(Metric, [rep], |_| RenderActivity.rep_cadence(row, span)) == "rep 1  4:00 @ 230W · 28 strokes/min · 493 J of work a stroke"
		and RenderActivity.segments_block(Metric, [rep], |_| RenderActivity.rep_cadence(bare, span)) == "rep 1  4:00 @ 230W"
		and RenderActivity.cadence_line(bare, Cadence.per_stroke_j(bare, Whole)) == "cadence: none in stride's copy of this recording"
		and RenderActivity.cadence_line(gone, Cadence.per_stroke_j(gone, Whole)) == ""
		and Str.starts_with(RenderActivity.cadence_line(row, Cadence.per_stroke_j(row, Whole)), "stroke rate 25 strokes/min while rowing · ")
}
