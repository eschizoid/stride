import core.Fmt
import core.Units
import core.Sports
import core.Load
import core.Races
import core.Say
import core.ZoneSource
import Metrics
import Health
import Render
import Dates
import Targets
import Fitness
import Thresholds
import RenderActivity

# The human screens of where the athlete stands: `summary`, `load`,
# `season`, `power-curve`, `pace-curve` and `tte`, with the lines that say
# why a fit or an FTP is absent.

RenderFitness :: [].{

	# The sentence that labels a seeded start (ADR 0029) while the seed still
	# moves the numbers shown, which `days` counts from the history's first day
	# to the earliest day a surface shows (two 42-day constants), or "" for any
	# other start or once it does not. Every surface that shows fitness,
	# fatigue or form near a seeded start prints this one sentence.
	seeded_note : { start : Str, seed : F64, first_date : Str, opening_date : Str, early_load : F64, late_load : F64 }, I64 -> Str
	seeded_note = |from, days|
		if from.start == "seeded" and days < 90 {
			Say.history_start(from.first_date, Load.reading(from.seed))
		} else {
			""
		}

	# seeded_note for a surface whose earliest day shown is `earliest`, an
	# epoch day, counted from the history's first day. A first day that does
	# not read as a date counts as the earliest, so a seeded start is
	# labelled rather than lost.
	seeded_note_on : { start : Str, seed : F64, first_date : Str, opening_date : Str, early_load : F64, late_load : F64 }, I64 -> Str
	seeded_note_on = |from, earliest|
		seeded_note(
			from,
			match Dates.usable_date_days(from.first_date) {
				Ok(first) => earliest - first
				Err(_) => 0
			},
		)

	# Where fitness and fatigue started, for every start code (ADR 0029): the
	# line doctor prints whatever the history's length, since that is where the
	# athlete checks what the numbers stand on.
	start_line : { start : Str, seed : F64, first_date : Str, opening_date : Str, early_load : F64, late_load : F64 } -> Str
	start_line = |from|
		if from.start == "seeded" {
			"at ${Load.reading(from.seed)} on ${from.first_date}, the average of the history's first four weeks, which carry steady load"
		} else if from.start == "zero_rising" {
			"at zero on ${from.first_date}: the history's first four weeks ramp up from nothing or hold load in one fortnight only"
		} else if from.start == "zero_pending" {
			"at zero on ${from.first_date} until the history's first four weeks are in, which show whether they carry steady load"
		} else {
			"at zero, from a series built before the start was judged — `stride analyze` judges it"
		}

	# a screen with a note on its own line under it, or the screen alone when the
	# note is empty
	with_note : Str, Str -> Str
	with_note = |screen, note| if (Str.is_empty(note)) screen else "${screen}\n${note}"

	# One line saying where fitness started while that still moves the numbers above,
	# or "" once it does not (ADR 0029). A seeded series names its seed (seeded_note).
	# A series that started from zero while its start is not yet known to be right
	# (`warming`) warns that fitness is still converging and form reads low; one whose
	# opening rose from nothing started where the athlete did, and says nothing. Empty
	# string renders as a blank line the caller already allows for.
	warming_up_note : Bool, I64, { start : Str, seed : F64, first_date : Str, opening_date : Str, early_load : F64, late_load : F64 } -> Str
	warming_up_note = |warming, days, from|
		if from.start == "seeded" and days < 90 {
			"  ${seeded_note(from, days)}"
		} else if warming and from.start == "zero_pending" {
			"  ⚠ only ${I64.to_str(days)} days of history — fitness starts from zero until four weeks show whether training was already under way, so form may read low"
		} else if warming {
			"  ⚠ only ${I64.to_str(days)} days of history — fitness is still converging, so form reads low"
		} else {
			""
		}

	# The sentence a pace curve carries when a best on it covers more moving
	# time than its window: each such best and the span it covers, in one
	# clause for the bests read between a sparse recording's samples
	# (Curves.sample_best) and one for those read from a swim's laps
	# (`laps`), where a lap records only its average, so a best inside a
	# longer lap covers the whole lap (Laps.covered_s). "" when every best
	# covers its window. The window's curve shows the same sentence.
	span_note : List({ dur_s : U64, speed : F64, span_s : I64, laps : Bool }) -> Str
	span_note = |points| {
		long = List.keep_if(points, |p| p.speed > 0.0 and p.span_s > (p.dur_s).to_i64_wrap())
		clause = |lead, ps|
			if List.is_empty(ps) {
				[]
			} else {
				and_of = |xs| match List.last(xs) {
					Ok(z) if List.len(xs) > 1 => "${Str.join_with(List.drop_last(xs, 1), ", ")} and ${z}"
					_ => Str.join_with(xs, "")
				}
				spans = and_of(List.map(ps, |p| Render.mmss(p.span_s)))
				mins = and_of(List.map(ps, |p| ((p.dur_s) // 60).to_str()))
				one = List.len(ps) == 1
				# bests inside one longer stretch, said once, so a 10-minute best
				# over 29:35 reads as the lap it sits in
				shared = List.fold(
					ps,
					Err(None),
					|acc, p| match acc {
						Ok(_) => acc
						Err(_) => {
							same = List.keep_if(ps, |q| q.span_s == p.span_s)
							if (List.len(same) >= 2) Ok(same) else acc
						}
					},
				)
				inside = match shared {
					Ok(same) => "; the ${and_of(List.map(same, |q| ((q.dur_s) // 60).to_str()))}-minute bests ${if (List.len(same) == 2) "both" else "all"} sit inside one ${Render.mmss((List.first(same) ?? { dur_s: 0, speed: 0.0, span_s: 0, laps: Bool.False }).span_s)} stretch"
					Err(_) => ""
				}
				["${lead}, so ${if (one) "this best is" else "these bests are"} measured over ${spans} of moving time rather than exactly ${mins} ${if (one and mins == "1") "minute" else "minutes"}${inside}."]
			}
		Str.join_with(
			List.concat(
				clause("Your recordings have few points", List.keep_if(long, |p| !p.laps)),
				clause("Swims record only each lap's average", List.keep_if(long, |p| p.laps)),
			),
			" ",
		)
	}

	# a week's load in `load`'s weekly table: the scored total, with the
	# sessions that carry no load counted apart, or the word alone when the
	# week held sessions and none was scored
	week_load_text : F64, I64 -> Str
	week_load_text = |tss, unscored_n|
		if (unscored_n == 0) Render.fmt0(tss)
		else if (tss < 0.5) "unscored (${unscored_n.to_str()})"
		else "${Render.fmt0(tss)} + ${unscored_n.to_str()} unscored"

	# what a load cell adds when the fill estimated (Scoring.fill_load) some
	# of its sessions: the part of the load they carry, "" with none
	estimated_of : I64, F64 -> Str
	estimated_of = |imputed_n, imputed_tss| if (imputed_n == 0) "" else ", ${Render.fmt0(imputed_tss)} of it estimated"

	# ── load command screen ─────────────────────────────────────────────
	# daily fitness table for short windows; Mon-aligned weekly rollup beyond 14 days.
	# `sessions` counts the day's sessions and `unscored` those of them that
	# carry no load, which a zero load cannot say (core Load.day_load_text);
	# `imputed` those the fill estimated and `imputed_tss` the load they
	# carry, which each cell and the line under the table state, with what
	# scores one among `imputed_sports` once their share matters
	# (RenderActivity.estimated_lines). `split` is the last day's fitness and
	# fatigue by sport (split_of), written above the verdict on that day when
	# it has two parts or more; form has no split.
	load_screen : List({ day : Str, sessions : I64, unscored : I64, imputed : I64, imputed_tss : F64, tss : F64, ctl : F64, atl : F64, tsb : F64 }), List(Str), List({ name : Str, ctl : F64, atl : F64 }) -> Str
	load_screen = |ordered, imputed_sports, split| {
		shown = List.fold(ordered, 0.0, |acc, d| acc + d.tss)
		estimated = Str.join_with(
			RenderActivity.estimated_lines(
				[
					{
						estimated: List.fold(ordered, 0.0, |acc, d| acc + d.imputed_tss),
						total: shown,
						sessions: List.fold(ordered, 0, |acc, d| acc + d.imputed),
						of: "the ${Render.fmt0(shown)} load shown",
					},
				],
				imputed_sports,
			),
			"\n",
		)
		under = |table| if (Str.is_empty(estimated)) table else "${table}\n\n${estimated}"
		by_sport = if (Load.split_shown(split)) "fitness by sport: ${Load.fitness_split(split)}\nfatigue by sport: ${Load.fatigue_split(split)}\n\n" else ""
		verdict =
			match List.last(ordered) {
				Ok(today) => {
					# the series is right here, so the trend costs nothing extra — no
					# payload field and no second query, unlike the summary screen
					anchor = Dates.date_str_to_days(today.day).ok_or(0)
					# DROP unparseable days rather than collapsing them to epoch day 0.
					# Day 0 is a valid day number, so a collapsed row both truncates the
					# streak early (the walk hits a "missing" day that is really present)
					# and becomes a spurious candidate for the 7-days-back lookup on a
					# short window — a fabricated trend where the honest answer is Unknown.
					tsb_series = List.keep_oks(
						ordered,
						|d|
							match Dates.date_str_to_days(d.day) {
								Ok(day) => Ok({ day, tsb: d.tsb })
								Err(_) => Err({})
							},
					)
					trend = Render.form_trend_phrase(today.tsb, Fitness.form_delta_7d(tsb_series, anchor))
					# the streak can only count as far back as the window `load` was asked
					# for — and now it SAYS so: a streak filling the window renders "N+"
					# rather than a bare N that reads as a measurement
					band = Render.band_days_phrase(Fitness.days_in_band(tsb_series, anchor))
					"→ today: ${Load.form_now(today.tsb)}${trend} — ${Fitness.form_label(today.tsb)}${band}"
				}
				Err(_) => ""
			}
		if List.len(ordered) > 14 {
			# long windows: weekly rollup (Mon-aligned) — trajectory, not noise
			day_loads = List.map(
				ordered,
				|d| {
					days: Dates.date_str_to_days(d.day).ok_or(0),
					tss: d.tss,
					ctl: d.ctl,
					atl: d.atl,
					tsb: d.tsb,
				},
			)
			weeks = Fitness.weekly_rollup(day_loads)
			# the sessions of each week and those of them unscored, counted from
			# the days, since a day's load cannot count them
			week_of = |days| ((days + 3) // 7) * 7 - 3
			counts = |ws| List.fold(List.keep_if(ordered, |d| week_of(Dates.date_str_to_days(d.day).ok_or(0)) == ws), { n: 0, u: 0, i: 0, it: 0.0 }, |acc, d| { n: acc.n + d.sessions, u: acc.u + d.unscored, i: acc.i + d.imputed, it: acc.it + d.imputed_tss })
			table = Render.render_table(
				["week of", "sessions", "load", "fitness at end", "form at end"],
				List.map(
					weeks,
					|w| [
						Dates.days_to_date_str(w.week_start),
						I64.to_str(counts(w.week_start).n),
						"${week_load_text(w.tss, counts(w.week_start).u)}${estimated_of(counts(w.week_start).i, counts(w.week_start).it)}",
						Load.reading(w.ctl_end),
						Load.reading(w.tsb_end),
					],
				),
			)
			legend =
				\\one row per Mon-Sun week — is fitness (ctl) climbing? is weekly load steady or ramping?
				\\form at end is after the week's last day of training
				\\(use `stride load 14` or fewer days for the daily view)
			"${under(table)}\n\n${by_sport}${verdict}\n\n${legend}"
		} else {
			table = Render.render_table(
				["day", "load", "fitness (ctl)", "fatigue (atl)", "form (tsb)"],
				List.map(
					ordered,
					|d| [
						d.day,
						"${if (d.unscored > 0 and d.tss >= 0.5) "${Render.fmt0(d.tss)} + ${d.unscored.to_str()} unscored" else Load.day_load_text(d.tss, d.sessions > 0)}${estimated_of(d.imputed, d.imputed_tss)}",
						Load.reading(d.ctl),
						Load.reading(d.atl),
						Load.reading(d.tsb),
					],
				),
			)
			legend =
				\\load:           training load the day added (power TSS, HR, or sRPE — see doctor)
				\\fitness (ctl):  long-term base, 42d avg — want it climbing slowly
				\\fatigue (atl):  short-term tiredness, 7d avg — spikes after big days, fades with rest
				\\form (tsb):     fitness - fatigue after the day's training — negative = fatigued,
				\\                positive = fresh; a hard session drops it the same day
			"${under(table)}\n\n${by_sport}${verdict}\n\n${legend}"
		}
	}

	# ── why a critical power or speed fit is absent ─────────────────────
	# What Curves.gated_fit's status means for the athlete, and what would set
	# a fit: "" when it is fitted. The payloads that publish a fit carry this
	# beside the status, and the screens print it. `test_kind` is the test a
	# session of the sport is marked with (fit_test_kind); any marked session
	# counts as all-out. `over_dur_s` and `over` name the best a `contradicted`
	# fit sits under, and how far above the curve that best is. `zones` is
	# what the zones that judge the sport were estimated from
	# (ZoneSource.estimate_words), "" when they were not: both heart-rate
	# lines sit where those zones put them, so an absent fit for want of an
	# all-out effort says a measured threshold heart rate may move them.
	fit_reason : Str, U64, Str, F64, F64, Str -> Str
	fit_reason = |status, days, test_kind, over_dur_s, over, zones| {
		window = "the last ${U64.to_str(days)} days"
		# a swim's critical speed is its critical swim speed, set by its own
		# protocol rather than a 3- and a 12-minute effort
		# a marked session counts at every rung, but only a power test reads a
		# 3- and a 12-minute effort: a run's marked test is a 5 km or 3 km time
		# trial, which counts as itself, and a walk's or a hike's one test, tt30,
		# reads a 30-minute effort's heart rate, so they count the efforts by
		# heart rate alone
		three_twelve = "a 3-minute and a 12-minute all-out effort in one"
		set_one =
			if (test_kind == "css") Sports.css_mark
			else if (test_kind == "5k") "${three_twelve} run sets one, counted by its heart rate, and a run marked as a 5K or 3K test counts as all-out at every duration (`stride mark <id> 5k`)"
			else if (test_kind == "") "${three_twelve} session sets one, counted by its heart rate"
			else "${three_twelve} session sets one, counted by its heart rate or, without one, once marked as a test (`stride mark <id> ${test_kind}`)"
		if status == "too_few_bests" {
			"fewer than two of the 5-, 10- and 20-minute bests are on record in ${window}; ${set_one}"
		} else if status == "no_hard_effort" {
			hard_min = U64.to_str(Thresholds.effort_hard_s // 60)
			# a swim's short bests keep their session's 20-minute judgement
			# (Report.fit_hard_at_sql)
			judged = if (test_kind == "css") "come from a session whose best 20 minutes held ${hard_min} minutes or more of heart rate above zone 3" else "were all-out by the heart rate over their own window (a 20-minute best with ${hard_min} minutes or more above zone 3, a 5- or 10-minute best with half of it in zone 5)"
			estimated = if (Str.is_empty(zones)) "" else "; those heart-rate lines come from zones estimated from ${zones}, so a measured threshold heart rate (a 30-minute all-out effort marked with `stride mark <id> tt30 --apply-zones`) may change which bests count"
			"fewer than two of the 5-, 10- and 20-minute bests of ${window} ${judged} or come from a session marked as a test, and a best without a heart rate counts only when marked, so they may be easy efforts or stretches of longer ones rather than limits${estimated}; ${set_one}"
		} else if status == "inconsistent" {
			"the hard 5- to 20-minute bests of ${window} do not fall on one curve (a longer best at or above a shorter one, or a fall too steep for one athlete); ${set_one}"
		} else if status == "implausible" {
			"the hard 5- to 20-minute bests of ${window} fit a curve whose capacity above it (W′ for power, D′ for speed) is outside what an athlete holds, so they are not all maximal efforts; ${set_one}"
		} else if status == "contradicted" {
			over_min = (over_dur_s / 60.0).round_to_i64_try().ok_or(0)
			"your ${I64.to_str(over_min)}-minute best of ${window} sits ${Render.fmt1(over * 100.0)}% above the curve through the hard 5- to 20-minute bests, so it outlasts what that curve predicts and they are not all maximal efforts; ${set_one}"
		} else if status == "no_sport" {
			"critical speed is fitted per sport; name one"
		} else {
			""
		}
	}

	# the test kind a sport's marked session is named by in fit_reason: a run's
	# 5 km time trial, a swim's CSS test, none for a walk or a hike, whose one
	# test, tt30, reads no 3- or 12-minute effort, and the power test cp3-12
	# for every other sport, a ride and an erg included
	fit_test_kind : Str -> Str
	fit_test_kind = |sport| {
		fam = Sports.family_head(sport)
		if (fam == "Run") "5k" else if (fam == "Swim") "css" else if (fam == "Walk") "" else "cp3-12"
	}

	expect {
		easy = RenderFitness.fit_reason("no_hard_effort", 90, "cp3-12", 0.0, 0.0, "")
		Str.contains(easy, "the last 90 days") and Str.contains(easy, "a 20-minute best with 5 minutes or more above zone 3") and Str.contains(easy, "a 5- or 10-minute best with half of it in zone 5")
			and Str.contains(easy, "3-minute and a 12-minute all-out effort") and Str.contains(easy, "`stride mark <id> cp3-12`")
			and RenderFitness.fit_reason("fitted", 90, "cp3-12", 0.0, 0.0, "") == ""
			and Str.starts_with(RenderFitness.fit_reason("too_few_bests", 30, "5k", 0.0, 0.0, ""), "fewer than two of the 5-, 10- and 20-minute bests are on record in the last 30 days")
			and Str.starts_with(RenderFitness.fit_reason("contradicted", 90, "cp3-12", 1200.0, 0.048, ""), "your 20-minute best of the last 90 days sits 4.8% above the curve") and Str.contains(RenderFitness.fit_reason("contradicted", 90, "cp3-12", 600.0, 0.021, ""), "your 10-minute best of the last 90 days sits 2.1% above")
			and RenderFitness.fit_test_kind("TrailRun") == "5k" and RenderFitness.fit_test_kind("Swim") == "css" and RenderFitness.fit_test_kind("VirtualRow") == "cp3-12"
	}

	expect {
		# with zones estimated from an age, an absent fit for want of an
		# all-out effort says its heart-rate lines are estimates a measured
		# threshold heart rate may move; a refused fit does not, and a swim's
		# short bests are named by their session's 20 minutes
		aged = RenderFitness.fit_reason("no_hard_effort", 90, "cp3-12", 0.0, 0.0, "an age formula")
		swim = RenderFitness.fit_reason("no_hard_effort", 90, "css", 0.0, 0.0, "")
		Str.contains(aged, "those heart-rate lines come from zones estimated from an age formula") and Str.contains(aged, "`stride mark <id> tt30 --apply-zones`")
			and !(Str.contains(RenderFitness.fit_reason("no_hard_effort", 90, "cp3-12", 0.0, 0.0, ""), "estimated"))
			and !(Str.contains(RenderFitness.fit_reason("implausible", 90, "cp3-12", 0.0, 0.0, "an age formula"), "estimated"))
			and Str.contains(swim, "come from a session whose best 20 minutes held 5 minutes or more of heart rate above zone 3") and !(Str.contains(swim, "zone 5"))
	}

	# The sports that can record power: a ride's power meter or smart
	# trainer, a run's foot pod and a row's erg monitor. Any other sport
	# records none, so no power-meter advice applies to it.
	power_capable : Str -> Bool
	power_capable = |sport| List.contains(["Ride", "Run", "Rowing"], Sports.family_head(sport))

	# What an empty power curve says: with no sport named, the sports the
	# window holds and that none of them recorded power, and the sports whose
	# speed `pace-curve` reads; with a sport that records no power, that, and
	# its speed curve where it has one. `trained` and `speed` are the sport
	# types the window holds and those of them with a speed best.
	power_absent_text : U64, Str, List(Str), List(Str) -> Str
	power_absent_text = |days, sport, trained, speed| {
		n = U64.to_str(days)
		if Str.is_empty(sport) {
			if List.is_empty(trained) {
				"no session in the last ${n} days."
			} else {
				speed_part = if (List.is_empty(speed)) "" else "; `stride pace-curve ${n} <sport>` reads the speed of ${Str.join_with(speed, ", ")}"
				"no power data in this window: none of its sessions (${Str.join_with(trained, ", ")}) recorded power, which a power meter, a smart trainer or an erg's monitor records${speed_part}"
			}
		} else if power_capable(sport) {
			"no power data in this window."
		} else {
			speed_part = if (List.contains(speed, sport)) "; `stride pace-curve ${n} ${sport}` reads its speed" else ""
			"${Sports.plain_name(sport)} records no power${speed_part}"
		}
	}

	# A curve's sport in plain words at its setting: the sport's own name at
	# its type's default setting (Sports.type_settings), the setting first
	# otherwise ("treadmill running", "open water swimming").
	curve_name : Str, Str -> Str
	curve_name = |sport, setting|
		if (Str.is_empty(setting) or List.first(Sports.type_settings(sport)) == Ok(setting)) Sports.plain_name(sport)
		else "${setting} ${Sports.plain_name(sport)}"

	# What a speed curve with no best says when the sessions of its sport type
	# at its other setting hold `other` bests in the same window: that the
	# sessions were done there, and the curve that draws them. "" for a sport
	# type with one setting, or when the other setting holds none either.
	split_note : U64, Str, Str, I64 -> Str
	split_note = |days, sport, setting, other| {
		n = U64.to_str(days)
		counter = if (List.len(Sports.type_settings(sport)) == 2) Sports.other_setting(sport, setting) else ""
		held = if (other == 1) "1 session with a pace best," else "${other.to_str()} sessions with a pace best, all of them"
		if (Str.is_empty(counter) or other <= 0)
			""
		else
			"the last ${n} days hold ${held} ${Sports.setting_where(counter)}, whose pace stride keeps apart, so the ${curve_name(sport, setting)} curve has none; `stride pace-curve ${n} ${sport} ${if (Str.contains(counter, " ")) "\"${counter}\"" else counter}` draws theirs"
	}

	# What an empty speed curve for a named sport says: a sport done in place
	# records no distance and so has no speed curve; any other sport had no
	# session in the window with a distance stream, which a GPS watch, a foot
	# pod or a speed sensor records, or on a treadmill a watch or a foot pod;
	# and a sport that records power has its power curve.
	pace_absent_text : U64, Str, Str -> Str
	pace_absent_text = |days, sport, setting| {
		n = U64.to_str(days)
		power_part = if (power_capable(sport)) "; `stride power-curve ${n} ${sport}` reads its power" else ""
		fam = Sports.family_head(sport)
		device = if (setting == "treadmill") "a watch or a foot pod on the treadmill records" else if (fam == "Rowing") "an erg's monitor connected through the row records" else if (fam == "Swim") "a watch counting a pool swim's lengths, or GPS in open water, records" else "a GPS watch, a foot pod or a speed sensor records"
		if (List.contains(Sports.strength_like, sport) or List.contains(["Elliptical", "StairStepper"], sport))
			"${Sports.plain_name(sport)} records no distance, so it has no speed curve"
		else
			"no ${curve_name(sport, setting)} session in the last ${n} days with a distance stream, which ${device} one${power_part}"
	}

	# ── power-duration curve screen ─────────────────────────────────────
	power_curve_screen : { window_days : U64, sport : Str, points : List({ dur_s : U64, watts : F64 }), cp : F64, w_prime : F64, fit_r2 : F64, fit_points : I64, fit_status : Str, fit_reason : Str, estimated_sessions : I64, absent_text : Str } -> Str
	power_curve_screen = |pc| {
		dur_label = |s|
			if (s < 60) "${U64.to_str(s)}s"
			else if (s % 60 == 0) "${U64.to_str(s // 60)}m"
			else "${U64.to_str(s // 60)}m${U64.to_str(s % 60)}s"
		sport_lbl = if (pc.sport == "") "all power sports" else Sports.plain_name(pc.sport)
		header = "power-duration curve — ${sport_lbl}, last ${U64.to_str(pc.window_days)} days"
		if List.is_empty(pc.points) {
			(if (pc.estimated_sessions > 0) "${header}\n\n${Sports.estimated_power_only} in this window: ${pc.estimated_sessions.to_str()} ${if (pc.estimated_sessions == 1) "session carries" else "sessions carry"} only Strava's estimated watts." else "${header}\n\n${pc.absent_text}")
		} else {
			table = Render.render_table(
				["duration", "best power (W)"],
				List.map(pc.points, |p| [dur_label(p.dur_s), Render.fmt0(p.watts)]),
			)
			# the fit's own quality, on the command that PUBLISHES the fit --
			# without it a 0.72 fit and a perfect one read identically, while
			# the skill tells the coach to weigh the fit first. At exactly two
			# points a line is exact, so r2 is 1 by construction and would be
			# false reassurance; below that there is no fit and it is 0.
			quality =
				if pc.fit_points >= 3.I64 {
					" · fit quality ${Render.fmt2(pc.fit_r2)} of 1, from ${I64.to_str(pc.fit_points)} bests"
				} else {
					" · from ${I64.to_str(pc.fit_points)} bests (a fit quality needs 3)"
				}
			cp_line =
				# both must be positive: power_curve! already zeroes a non-positive fit, but
				# gate here too so a stray negative W′ can never print as a real fit
				if (pc.cp > 0.0 and pc.w_prime > 0.0)
					"→ Critical Power ${Render.fmt0(pc.cp)} W · W′ ${Render.fmt1(pc.w_prime / 1000.0)} kJ${quality}"
				else
					"→ Critical Power: none, because ${pc.fit_reason}"
			legend =
				\\best mean-max power held for each duration (the peak across the window).
				\\CP ≈ sustainable aerobic ceiling; W′ = the finite above-CP battery (Joules).
			"${header}\n\n${table}\n\n${cp_line}\n\n${legend}"
		}
	}

	# Critical speed's screen. Takes units as a PARAMETER rather than reading a
	# field off the payload: the payload is SI end-to-end (cs in m/s, d_prime in metres)
	# and must not move with the setting, so pace_curve! passes units through a closure
	# and only this function converts.
	#
	# CS prints as a PACE, not as a converted speed. It is a running number and runners
	# read 4:00/km, not 4.17 m/s or 9.3 mph, the same rule the segment screens follow.
	pace_curve_screen : [Metric, Imperial], { window_days : U64, sport : Str, setting : Str, points : List({ dur_s : U64, speed : F64 }), cs : F64, d_prime : F64, fit_r2 : F64, fit_points : I64, fit_status : Str, fit_reason : Str, available_sports : List(Str), split_note : Str } -> Str
	pace_curve_screen = |units, pc| {
		dur_label = |s|
			if (s < 60) "${U64.to_str(s)}s"
			else if (s % 60 == 0) "${U64.to_str(s // 60)}m"
			else "${U64.to_str(s // 60)}m${U64.to_str(s % 60)}s"
		# a sport reads its pace over its own distance (core Units.pace_basis):
		# a row per 500 m, a swim per 100 m, the foot sports per km or mile
		basis = Units.pace_basis(units, pc.sport)
		sport_lbl = curve_name(pc.sport, pc.setting)
		header = "speed-duration curve — ${sport_lbl}, last ${U64.to_str(pc.window_days)} days"
		# No sport named means no fit, deliberately. Pooling every sport that stores a speed
		# would fit ONE curve through unrelated populations — and because analyze writes the
		# speed ladder for anything with a distance stream, that population is mostly RIDES,
		# so the pooled answer came back at bike speed while the screen called it "all pace
		# sports" and SKILL.md told the reading agent to render it as a running pace. The
		# ADR 0002 amendment this command already follows for its WHERE clause says the same
		# thing: a pool swim, an open-water swim and a trail run do not share a speed model.
		# So name the sports that actually hold data rather than inventing a cross-sport one.
		if Str.is_empty(pc.sport) {
			listed = if (List.is_empty(pc.available_sports)) "none in this window" else Str.join_with(pc.available_sports, ", ")
			"speed-duration curve — last ${U64.to_str(pc.window_days)} days\n\ncritical speed is per-sport: a pool swim, an open-water swim and a trail run\ndo not share a speed model, so there is no combined curve to draw.\n\nname one — sports with speed data in this window: ${listed}\n\n  stride pace-curve ${U64.to_str(pc.window_days)} <sport>"
		} else if List.is_empty(pc.points) {
			"${header}\n\n${if (Str.is_empty(pc.split_note)) pace_absent_text(pc.window_days, pc.sport, pc.setting) else pc.split_note}"
		} else {
			table = Render.render_table(
				["duration", "best pace (min${basis.label})"],
				List.map(pc.points, |p| [dur_label(p.dur_s), Units.sport_pace(units, pc.sport, p.speed)]),
			)
			# suppressed below 3 points, for the reason power_curve_screen gives.
			quality =
				if pc.fit_points >= 3.I64 {
					" · fit quality ${Render.fmt2(pc.fit_r2)} of 1, from ${I64.to_str(pc.fit_points)} bests"
				} else {
					" · from ${I64.to_str(pc.fit_points)} bests (a fit quality needs 3)"
				}
			# D' is a DISTANCE, so it converts to yards rather than to miles: the value is
			# a couple of hundred metres and "0.12 mi" would be unreadable at that size.
			dprime =
				match units {
					Metric => "${Render.fmt0(pc.d_prime)} m"
					Imperial => "${Render.fmt0(pc.d_prime * 1.0936133)} yd"
				}
			cs_line =
				# both must be positive: pace_curve! already zeroes a non-positive fit, but
				# gate here too so a stray negative D′ can never print as a real fit
				if (pc.cs > 0.0 and pc.d_prime > 0.0)
					"→ Critical Speed ${Units.sport_pace(units, pc.sport, pc.cs)} min${basis.label} · D′ ${dprime}${quality}"
				else
					{
						# Several causes, and they are not interchangeable. Too few rungs is a
						# DATA gap. Too few rungs from a hard session or a marked test, a D' no
						# athlete holds, a best above the curve, or an erg whose power fit has
						# none: the status (Curves.gated_fit) names each, and `fit_reason` says
						# it. Rungs that hold or rise with duration are a curve no athlete
						# produces, so the model declines rather than fudges. And a curve that
						# descends so steeply the fitted ceiling lands below zero is refused for
						# another reason entirely: the bests are real and ordered, they just
						# cannot come from one athlete's 2-parameter model.
						#
						# The status names the last two `inconsistent` alike. The points tell
						# them apart, and the screen has them, so the shape of the ladder decides
						# which sentence is true. Strictly decreasing speed as duration grows,
						# seeded above any real speed so the first rung always passes; a human
						# sprints nowhere near 1000 m/s.
						descending =
							(
								List.fold(
									pc.points,
									{ ok: True, prev: 1000.0 },
									|a, p| { ok: a.ok and p.speed < a.prev, prev: p.speed },
								)
							).ok
						if (pc.fit_points < 2.I64)
							"→ Critical Speed: needs bests at two different durations"
						else if (pc.fit_status != "inconsistent")
							"→ Critical Speed: none, because ${pc.fit_reason}"
						else if (!(descending))
							"→ Critical Speed: these bests hold or rise with duration, so no fit is possible"
						else
							"→ Critical Speed: these bests fall too steeply to fit one athlete's curve"
					}
			legend =
				\\best mean-max grade-adjusted pace held for each duration (the peak across the window).
				\\CS ≈ sustainable ceiling; D′ = the finite above-CS distance battery.
			"${header}\n\n${table}\n\n${cs_line}\n\n${legend}"
		}
	}

	# ── race distances under a run's speed curve ────────────────────────
	# Why a run's race distances predict nothing, by the code
	# ReportRaces.block_of gives, "" beside a prediction.
	race_reason : Str -> Str
	race_reason = |code|
		if code == "no_sport" {
			"name a running sport, and its race distances are listed"
		} else if code == "not_running" {
			"race distances are kept for runs"
		} else if code == "no_best" {
			"no run in the window covered 1 km on a recording stride can time"
		} else if code == "not_scored" {
			"the runs in the window have not been read for their race distances yet; `stride analyze` reads them"
		} else if code == "unjudged" {
			"no heart rate judged the runs that hold these bests and none is a marked test, so none says it was raced; a run marked with `stride mark <id> 5k` predicts the distances near it"
		} else if code == "no_hard_best" {
			"heart rate judged every run that holds these bests easy, and an easy run says nothing of a race; a best run with heart rate above zone 3 for a quarter of its time, or a marked test, predicts the distances near it that are not run"
		} else if code == "all_measured" {
			"every distance has a hard best of its own"
		} else if code == "already_run" {
			"every distance a hard best reaches has been run in the window, and its time stands"
		} else if code == "out_of_reach" {
			"no distance without a hard best lies within 2.2 times the length of one with a hard best, the furthest a prediction reaches"
		} else {
			""
		}

	# What a race distance without a time says, by its status
	# (ReportRaces.Best), in core Races' words, a short run's recorded
	# distance in the athlete's unit to the hundredth.
	race_word : [Metric, Imperial], Str, F64 -> Str
	race_word = |units, status, run_m| Races.untimed_words(status, "${Render.fmt2(Units.dist_value(units, run_m))} ${Units.dist_unit(units)}")

	# The race distances a run's speed curve shows: each distance the
	# athlete's units show (core Races.shown) with its fastest time in the
	# window, its pace, its date and the run it lies in, or in words why it
	# has no time (race_word); then each predicted range with the best it is
	# read from and, for the marathon, the caveat; or why there is none.
	races_screen : [Metric, Imperial], U64, { bests : List({ distance : Str, metres : F64, status : Str, known : Bool, secs : F64, activity_id : I64, date : Str, run_m : F64, hard : Bool }), predictions : List({ distance : Str, metres : F64, from_distance : Str, from_secs : F64, fast_s : F64, slow_s : F64, reads_fast : Bool }), reason_code : Str } -> Str
	races_screen = |units, days, block| {
		shown = List.map(Races.shown(units), |d| d.key)
		bests = List.keep_if(block.bests, |b| List.contains(shown, b.distance))
		unit = Units.dist_unit(units)
		table = Render.render_table(
			["distance", "time", "pace (${Units.pace_unit(units)})", "date", "in a run of"],
			List.map(
				bests,
				|b|
					if b.known {
						[Races.name(b.distance), Races.time_str(b.secs), Units.pace_from_speed(units, b.metres / b.secs), b.date, "${Render.fmt1(Units.dist_value(units, b.run_m))} ${unit}"]
					} else {
						[Races.name(b.distance), race_word(units, b.status, b.run_m), "", if (b.status == "not_run") "" else b.date, ""]
					},
			),
		)
		header = "race distances: the fastest time over each in the last ${U64.to_str(days)} days, read from the run it lies in"
		predicted = List.keep_if(block.predictions, |p| List.contains(shown, p.distance))
		lines =
			if List.is_empty(predicted) {
				# a prediction of the other unit's short distance alone says nothing here
				reason = if (List.is_empty(block.predictions)) race_reason(block.reason_code) else ""
				if (Str.is_empty(reason)) "" else "\n\nno prediction: ${reason}"
			} else {
				rows = List.map(
					predicted,
					|p| {
						caveat = if (p.reads_fast) "; Riegel reads the marathon fast: half of recreational runners ran it 10 minutes or more slower than it predicts" else ""
						"  ${Races.name(p.distance)}: ${Races.time_str(p.fast_s)} to ${Races.time_str(p.slow_s)}, from the ${Races.name(p.from_distance)} in ${Races.time_str(p.from_secs)}${caveat}"
					},
				)
				"\n\npredicted from the nearest hard best (Riegel, exponents 1.05 to 1.08):\n${Str.join_with(rows, "\n")}"
			}
		"${header}\n\n${table}${lines}"
	}

	# An absent threshold as summary's lead names it: the sport, why, and
	# what sets it.
	threshold_absent_line : Health.Row -> Str
	threshold_absent_line = |r| "  ${r.name}: no ${if (r.signal == "power") "FTP" else "threshold pace"} — ${r.reason}; ${r.next}"
	# A distance as summary's lines show it, with the separator after it, or
	# nothing for a sum of none: a lift, a class or a session on a machine
	# records no distance, so 0.0 km would read as a measurement.
	dist_cell = |units, distance_m|
		if (distance_m < 1.0) "" else "${Render.fmt1(Render.dist_value(units, distance_m))} ${Render.dist_unit(units)} · "

	# A sum of load as summary's lines show it: the scored total, with the
	# sessions that carry no load counted apart, or the word alone when none
	# was scored, so an unscored session never reads as a 0.
	load_cell : F64, I64 -> Str
	load_cell = |tss, unscored_n|
		if (unscored_n == 0) "${Render.fmt0(tss)} load"
		else if (tss < 0.5) "unscored"
		else "${Render.fmt0(tss)} load, ${unscored_n.to_str()} unscored"

	# load_cell with the sessions the fill estimated (Scoring.fill_load)
	# counted beside it, so a load that is partly the athlete's median reads
	# as partly estimated
	estimated_load_cell : F64, I64, I64 -> Str
	estimated_load_cell = |tss, unscored_n, imputed_n|
		if (imputed_n == 0) load_cell(tss, unscored_n) else "${load_cell(tss, unscored_n)}, ${imputed_n.to_str()} estimated"

	# One sport's lines in summary's sport mix: its sessions, time, distance
	# where it records one and load, then, when some of its sessions carry
	# no load, why and what scores one, and when the fill estimated some,
	# that they are estimates and what scores one from the session itself.
	sport_mix_lines = |units, name, row| {
		head = "    ${name}: ${I64.to_str(row.sessions)} sessions · ${Fmt.hours_tenths(row.moving_time)}h · ${dist_cell(units, row.distance_m)}${estimated_load_cell(row.load, row.unscored_sessions, row.imputed_sessions)}"
		unscored = if (row.unscored_sessions == 0) [] else ["      unscored: ${RenderActivity.unscored_why(row.unscored_reason_code, row.sport)}; ${RenderActivity.unscored_fix_for(row.unscored_reason_code, row.sport, "<id>")}"]
		estimated = if (row.imputed_sessions == 0) [] else ["      estimated: ${row.imputed_sessions.to_str()} at your median load per hour for ${name}, with no power, heart rate, rating or relative effort of their own; ${RenderActivity.imputed_fix(row.sport, "<id>")}"]
		List.join([[head], unscored, estimated])
	}

	# Fitness and fatigue by sport, the families listed and the earlier
	# sports summing to the overall values (core Load.split_parts), written
	# when the split has two parts or more; and beside fitness the sports
	# trained in the 28 days that built none because none of their sessions
	# was scored, so a sport left out reads as unscored rather than
	# untrained. Form has no split.
	by_sport_lines = |family_fitness, earlier, sports_28d| {
		parts = Load.split_parts(List.map(family_fitness, |f| { family: f.family, ctl: f.ctl, atl: f.atl }), earlier)
		built = List.map(family_fitness, |f| Sports.plain_name(f.family))
		bare = List.keep_if(Render.by_plain_name(sports_28d, |sp| sp.sport, |a, b| { ..a, sessions: a.sessions + b.sessions, unscored_sessions: a.unscored_sessions + b.unscored_sessions }), |e| e.row.unscored_sessions == e.row.sessions and !(List.contains(built, e.name)))
		unscored = if (List.is_empty(bare)) "" else "; ${Str.join_with(List.map(bare, |e| e.name), ", ")} unscored in the 28 days (sport mix below)"
		if (Load.split_shown(parts)) ["  fitness by sport: ${Load.fitness_split(parts)}${unscored}", "  fatigue by sport: ${Load.fatigue_split(parts)}"]
		else if (List.is_empty(bare)) []
		else if (List.is_empty(parts)) ["  fitness by sport: none built yet${unscored}"]
		else ["  fitness by sport: ${Load.fitness_split(parts)}${unscored}"]
	}

	# The split `load` writes under its table: the families of the last day
	# shown, fittest first, and its remainder (core Load.split_parts).
	split_of : List(Fitness.FamilyDay), Fitness.Earlier -> List({ name : Str, ctl : F64, atl : F64 })
	split_of = |families, earlier| {
		fittest = List.sort_with(families, |a, b| if (a.ctl > b.ctl) Before else if (a.ctl < b.ctl) After else Same)
		Load.split_parts(List.map(fittest, |f| { family: f.family, ctl: f.ctl, atl: f.atl }), earlier)
	}

	# ── zones command screen ────────────────────────────────────────────
	# The heart-rate zones in force, then the power zones from the cycling
	# FTP. With no FTP the power half says why and what sets one, for an
	# athlete who rides; one with no cycling session in the window is told
	# only that power zones come from cycling, since no ride test applies
	# to her sports.
	zones_screen = |p| {
		hr_lines =
			if p.hr_zones.set {
				w = |x| Render.fmt0(x)
				up = |x| Render.fmt0(x + 1.0)
				hz = p.hr_zones
				[
					"heart-rate zones (every sport without zones of its own):",
					Render.render_table(
						["zone", "bpm"],
						[
							["Z1", "≤ ${w(hz.z1_max)}"],
							["Z2", "${up(hz.z1_max)}-${w(hz.z2_max)}"],
							["Z3", "${up(hz.z2_max)}-${w(hz.z3_max)}"],
							["Z4", "${up(hz.z3_max)}-${w(hz.z4_max)}"],
							["Z5", "${up(hz.z4_max)}+"],
						],
					),
				]
			} else {
				["heart-rate zones: not set — `stride setup` sets them"]
			}
		range = |z|
			if (z.lo_w <= 0.0)
				"< ${Render.fmt0(z.hi_w)}"
			else if (z.hi_w <= 0.0)
				"${Render.fmt0(z.lo_w)}+"
			else
				"${Render.fmt0(z.lo_w)}-${Render.fmt0(z.hi_w)}"
		power_lines =
			if p.ftp_known {
				["power zones:", Render.render_table(["zone", "name", "watts (ftp ${Render.fmt0(p.ftp_w)})"], List.map(p.zones, |z| [z.z, z.name, range(z)]))]
			} else if p.power_reason_code == "no_sessions" {
				["power zones: none — they come from a cycling FTP, and no cycling session falls in the last 60 days"]
			} else {
				["power zones: none — ${p.power_reason}"]
			}
		Str.join_with(List.join([hr_lines, [""], power_lines]), "\n")
	}

	# What the load of a window is scored from, under its load line. The
	# confidence line shares out the load (high is power, or pace on a run,
	# a row or a swim; medium heart rate or a rating; low an estimate) and
	# is absent when the window holds no load rather than claiming 0/0/0.
	# An unscored session adds no load to share, so a line counts them, in
	# sessions and hours, whenever there is one.
	coverage_lines = |c| {
		load = if (c.known) ["    confidence: ${I64.to_str(c.high_pct)}% high · ${I64.to_str(c.medium_pct)}% medium · ${I64.to_str(c.low_pct)}% low, of the load"] else []
		unscored = if (c.unscored.sessions > 0) ["    unscored: ${I64.to_str(c.unscored.sessions)} of ${I64.to_str(c.sessions)} sessions, ${Fmt.hours_tenths(c.unscored.moving_time)} of ${Fmt.hours_tenths(c.moving_time)}h, with no load in the numbers above"] else []
		List.concat(load, unscored)
	}

	# ── summary command screen ──────────────────────────────────────────
	# renders the human report straight from the summary payload — ONE source of
	# numbers for the whole screen. (No type annotation: the payload is the summary
	# record, typed at its call sites in Report and Plan; inference keeps this open.)

	summary_screen = |units, s| {
		z = s.last_28d
		# no zone 5 time in 28 days of heart-rate streams: for an athlete who
		# trains easily (Health.easy_only) that is how she trains, so the line
		# says what her easy training shows; for any other it is a gap
		zone_gap =
			if z.hr_streams > 0 and z.z5_s == 0 and s.easy_only {
				["    ${Health.easy_line(s.markers.efficiency, s.markers.durability)}"]
			} else if z.hr_streams > 0 and z.z5_s == 0 {
				["    ⚠ zone gap: no Z5 heart-rate time in 28 days (could be no hard sessions, or power-based / short intervals that didn't drive HR to Z5)"]
			} else {
				[]
			}
		# with no ride FTP and a ride row in the lead, the lead already says
		# why and what sets one, so the FTP line points there
		ride_absent = List.any(s.thresholds, |r| r.sport == "Ride" and r.signal == "power" and !r.known)
		ftp_lines =
			if s.ftp.best_20min_w_60d > 0 and ride_absent and s.ftp.estimated_ftp_w <= 0 {
				["", "  FTP (60d): none yet — best 20-min power ${Render.fmt0(s.ftp.best_20min_w_60d)}W; the cycling line above says why and what sets one"]
			} else if s.ftp.best_20min_w_60d > 0 {
				ftp_calibration_lines(s.ftp)
			} else {
				[]
			}
		# sessions that carry power or pace in a sport with no threshold score
		# by heart rate, which is why they count as estimated below
		unthresholded = List.any(s.thresholds, |r| !r.known and r.signal_sessions > 0)
		zone_lines =
			if (z.hr_streams > 0)
				["    time in HR zones: Z1 ${Render.mins(z.z1_s)}  Z2 ${Render.mins(z.z2_s)}  Z3 ${Render.mins(z.z3_s)}  Z4 ${Render.mins(z.z4_s)}  Z5 ${Render.mins(z.z5_s)}"]
			else
				["    time in HR zones: unavailable — no session in the 28 days recorded heart rate second by second; a chest strap or a watch recording heart rate through the session fills it"]
		# the shares cover the sessions whose split is known; those split
		# against an unjudged threshold are named under them, or stand in their
		# place when no other session was split
		unjudged_lines = if (z.split_unjudged_sessions > 0) ["    ${Render.unjudged_note(z.split_unjudged_sessions, z.split_unjudged_s, z.split_unjudged_sports)}"] else []
		polarization_lines =
			if (z.intensity_streams > 0 and !(z.polarization_known) and z.split_unjudged_sessions > 0)
				List.prepend(unjudged_lines, "    polarization: not known")
			else if (z.intensity_streams > 0 and !(z.polarization_known))
				["    polarization: unavailable (no endurance time; lifting is left out)"]
			else if (z.intensity_streams > 0)
				List.prepend(unjudged_lines, "    polarization: ${I64.to_str(z.easy_pct)}% easy (Z1-2) / ${I64.to_str(z.moderate_pct)}% moderate (Z3) / ${I64.to_str(z.hard_pct)}% hard (Z4-5)")
			else
				["    polarization: unavailable (requires HR, power, or distance streams)"]
		# the heart-rate split's easy/moderate boundary is the top of zone 2,
		# so zones built from one untested number (core ZoneSource) make it an
		# estimate: for every sport heart rate split, or for the ones named
		boundary_lines =
			if !(s.zones_estimated and z.hr_streams > 0 and z.polarization_known) {
				[]
			} else if s.zones_estimate.all {
				["    easy/moderate boundary: estimated, your ${if (s.zones_estimate.partial) "zone 2 ceiling comes" else "zones come"} from ${s.zones_estimate.words}, not a test"]
			} else {
				["    easy/moderate boundary: estimated for ${ZoneSource.sports_named(s.zones_estimate)}, whose ${if (s.zones_estimate.partial) "zone 2 ceilings come" else "zones come"} from ${s.zones_estimate.words}, not a test"]
			}
		# a week whose shares leave sessions out says how many
		left7 = |n| if (n > 0) " (${I64.to_str(n)} not known, left out)" else ""
		last7_line =
			if (s.last_7d.intensity_streams > 0 and s.last_7d.polarization_known)
				"  last 7 days: ${I64.to_str(s.last_7d.sessions)} sessions · ${Fmt.hours_tenths(s.last_7d.moving_time)}h · ${dist_cell(units, s.last_7d.distance_m)}${estimated_load_cell(s.last_7d.load, s.last_7d.unscored_sessions, s.last_7d.imputed_sessions)} — ${I64.to_str(s.last_7d.easy_pct)}% easy / ${I64.to_str(s.last_7d.moderate_pct)}% moderate / ${I64.to_str(s.last_7d.hard_pct)}% hard${left7(s.last_7d.split_unjudged_sessions)}"
			else if (s.last_7d.split_unjudged_sessions > 0)
				"  last 7 days: ${I64.to_str(s.last_7d.sessions)} sessions · ${Fmt.hours_tenths(s.last_7d.moving_time)}h · ${dist_cell(units, s.last_7d.distance_m)}${estimated_load_cell(s.last_7d.load, s.last_7d.unscored_sessions, s.last_7d.imputed_sessions)} — intensity not known"
			else
				"  last 7 days: ${I64.to_str(s.last_7d.sessions)} sessions · ${Fmt.hours_tenths(s.last_7d.moving_time)}h · ${dist_cell(units, s.last_7d.distance_m)}${estimated_load_cell(s.last_7d.load, s.last_7d.unscored_sessions, s.last_7d.imputed_sessions)} — intensity unavailable"
		# a session split against an unjudged threshold is no hard session, and not
		# known to be an easy one either
		last_hard_str =
			if (s.last_hard_session_date != "") s.last_hard_session_date
			else if (z.intensity_streams == 0) "unavailable (no detailed streams)"
			else if (z.split_unjudged_sessions > 0) "none among the sessions whose split is known"
			else "none on record"
		sport_lines =
			if (List.is_empty(s.sports_28d)) []
			else List.concat(
				["", "  sport mix (28d):"],
				List.join(List.map(Render.by_plain_name(s.sports_28d, |sp| sp.sport, |a, b| { ..a, sessions: a.sessions + b.sessions, moving_time: a.moving_time + b.moving_time, distance_m: a.distance_m + b.distance_m, load: a.load + b.load, unscored_sessions: a.unscored_sessions + b.unscored_sessions, imputed_sessions: a.imputed_sessions + b.imputed_sessions }), |e| sport_mix_lines(units, e.name, e.row))),
			)
		# the lead: the week, the next planned session, each absent threshold
		# with why and what sets it, and, while no threshold is set, what easy
		# training shows (Health), each worded in the athlete's units
		absent = List.keep_if(List.map(s.thresholds, |r| Health.in_units(units, r)), |r| !r.known)
		no_threshold = !(List.is_empty(s.thresholds)) and List.len(absent) == List.len(s.thresholds)
		marker_lead = if (no_threshold) List.map(Health.marker_lines(s.markers.efficiency, s.markers.durability, s.markers.zone_check, s.markers.work_share), |l| "  ${l}") else []
		planned = Health.planned_line(s.next_planned)
		lead = List.join([
			["  ${s.verdict}"],
			if (Str.is_empty(planned)) [] else ["  ${planned}"],
			List.map(s.ask_effort, ask_effort_line),
			List.map(absent, threshold_absent_line),
			marker_lead,
			[""],
		])
		Str.join_with(
			List.join([
				[
					"",
					"── stride report (as of ${s.as_of}) ──────────────────",
					"",
				],
				lead,
				["  fitness (CTL): ${Load.reading(s.ctl)}   fatigue (ATL): ${Load.reading(s.atl)}   form (TSB): ${Load.reading(s.tsb)}"],
				# each sport's own fitness and fatigue under the overall figures,
				# every number beside its sport; form has no split
				by_sport_lines(s.family_fitness, s.earlier_sports, s.sports_28d),
				[
					# the tag is reconstructed from the pair the payload carries, the same way the
					# trend clause is: JSON needs a number, the renderer needs to know whether
					# that number is exact or a floor
					"  → ${Load.form_now(s.tsb)}${Render.form_trend_phrase(s.tsb, if (s.form_delta_known) Known(s.form_delta_7d) else Unknown)} — ${Fitness.form_label(s.tsb)}${Render.band_days_phrase(if (s.form_band_days <= 0) Unknown else if (s.form_band_days_capped) AtLeast(s.form_band_days) else Known(s.form_band_days))}",
					# Signed, because a taper reads negative and clamping that to 0
					# would hide a deliberate unload. Each number names its span (core
					# Load.last_days): a rolling week is not the calendar week the
					# window's ramp card reads. The 7-day change is the difference of
					# today's printed fitness and the printed fitness 7 days ago (core
					# Load.change_tenths), so it reads as `compare 7d`'s fitness row
					# does. The 28-day figure is an average of four weekly changes,
					# rounded to a tenth, the figure the weekly_ramp view's ramp_4wk
					# gives the window for each week; past core Load.fast_build_limit
					# both surfaces call it a fast build (ADR 0031).
					"  fitness ramp: ${Fmt.tenths_signed(Load.change_tenths(s.ctl, s.ramp_7d))} ${Load.last_days(7)} · ${Fmt.tenths_signed((s.ramp_28d_avg * 10.0).round_to_i64_try().ok_or(0))} a week averaged ${Load.last_days(28)}${if (Load.fast_build(s.ramp_28d_avg)) ", ${Load.fast_build_words}" else ""}",
					# Where fitness started moves the numbers above while the history is short,
					# and a zero start that may be wrong reads LOW against absolute bands. Say so
					# here, not only in the JSON: a human reading a confident-looking number has
					# no other way to know where it started.
					warming_up_note(s.ctl_warming_up, s.load_days, s.fitness_start),
					"",
					"  last 28 days:",
					"    ${I64.to_str(z.sessions)} sessions · ${Fmt.hours_tenths(z.moving_time)}h · ${Render.fmt1(Render.dist_value(units, z.distance_m))} ${Render.dist_unit(units)}",
					"    training load: ${Render.fmt0(z.load)}${if (z.unscored_sessions > 0) " from the scored sessions, ${z.unscored_sessions.to_str()} unscored" else ""}${if (z.imputed_sessions > 0) ", ${Render.fmt0(z.imputed_load)} of it estimated at your median for the sport on ${z.imputed_sessions.to_str()} ${if (z.imputed_sessions == 1) "session" else "sessions"} with no power, heart rate, rating or relative effort (sport mix below)" else ""} (${I64.to_str(z.measured_pct)}% measured by power or pace — rest estimated from HR/RPE; see doctor)${if (unthresholded) "; sessions with power or pace but no threshold score by heart rate, a rating or your median for the sport" else ""}",
				],
				coverage_lines(z.load_coverage),
				zone_lines,
				polarization_lines,
				boundary_lines,
				zone_gap,
				ftp_lines,
				sport_lines,
				[
					"",
					last7_line,
					"  last hard session (5+ min hard, by power or HR): ${last_hard_str}",
					# stimulus spacing: counts and a median gap — measurements,
					# not verdicts; the gap renders only when there is one to state
					"  hard days: ${I64.to_str(s.hard_days.d14)} in 14d · ${I64.to_str(s.hard_days.d28)} in 28d${if (s.hard_days.unjudged_d28 > 0) ", of the sessions whose split is known; ${I64.to_str(s.hard_days.unjudged_d28)} ${if (s.hard_days.unjudged_d28 == 1) "session" else "sessions"} in 28d not known" else ""}${if (s.hard_days.spacing_known) " · median gap ${I64.to_str(s.hard_days.spacing_median_days_28d)}d" else ""}",
					"  open planned sessions: ${I64.to_str(s.pending_sessions)}",
				],
			]),
			"\n",
		)
	}

	# one session to ask the athlete about today (Report.ask_effort!)
	ask_effort_line : { id : I64, name : Str, sport : Str, moving_time : I64 } -> Str
	ask_effort_line = |a| "  how hard was today's ${Sports.plain_name(a.sport)} (${Render.mins(a.moving_time)})? 1 is easy, 10 is all you had: `stride rate ${I64.to_str(a.id)} <1-10>`, or `none` to leave it"

	# the estimate follows the two-session rule and the evidence rule (ADR 0024)
	# while the best is a raw measurement, so a lone session, or a window of
	# sessions none of which was hard by heart rate, has a best and no FTP: say
	# which rules apply rather than print a 0 W figure derived from a real number. The derived line names the
	# best the estimate stands on, which is the estimate over 0.95 exactly (the
	# derivation is best × 0.95); the raw best beside it reads the inclusive
	# 59-day display window, one day narrower than the estimate's, so the two
	# can differ at the window's edge
	ftp_calibration_lines = |ftp|
		if ftp.source == "test" {
			[
				"",
				"  FTP: ~${Render.fmt0(ftp.estimated_ftp_w)}W — from your ${ftp.test_kind} test on ${ftp.test_date}, at or above the 60-day estimate of ${Render.fmt0(ftp.derived_ftp_w)}W",
				"             ${ftp_setting_line(ftp.ftp_setting)}",
			]
		} else if ftp.source == "self_reported" {
			[
				"",
				"  FTP: ~${Render.fmt0(ftp.estimated_ftp_w)}W — from what you told stride: ${ftp.told_effort} on ${ftp.told_date}; a hard ride heart rate judges, a test or a best above it replaces it",
			]
		} else if ftp.source == "unjudged" {
			[
				"",
				"  FTP (60d): ~${Render.fmt0(ftp.estimated_ftp_w)}W — derived from your best 20-min power ${Render.fmt0(ftp.estimated_ftp_w / 0.95)}W, none of it judged by heart rate",
				"             ${ftp_setting_line(ftp.ftp_setting)}",
				"             ${Health.settle({ signal: "power", sport: "Ride", setting: "" })}",
			]
		} else if ftp.estimated_ftp_w > 0 {
			[
				"",
				"  FTP (60d): ~${Render.fmt0(ftp.estimated_ftp_w)}W — derived from your best 20-min power ${Render.fmt0(ftp.estimated_ftp_w / 0.95)}W",
				"             ${ftp_setting_line(ftp.ftp_setting)}",
			]
		} else {
			[
				"",
				"  FTP (60d): none yet — best 20-min power ${Render.fmt0(ftp.best_20min_w_60d)}W; an FTP needs two sessions",
				"  with a 20-min best in the window, one of them hard by HR (5 min above Z3) unless none recorded HR",
			]
		}
	# where the FTP's sessions were recorded, said under it: the setting of the
	# session it is read from, then the window's sessions with a 20-minute best
	# by setting, the unflagged ones named only when there are any
	ftp_setting_line = |s| {
		set = if (s.set_by == "indoor") "set indoors" else if (s.set_by == "outdoor") "set outdoors" else if (s.set_by == "unknown") "set by an unflagged session" else "set by no session on record"
		unflagged = if (s.unknown > 0) ", ${s.unknown.to_str()} unflagged" else ""
		"${set} · 20-min bests in the window: ${s.indoor.to_str()} indoor, ${s.outdoor.to_str()} outdoor${unflagged}"
	}

	# ── season screen (ADR 0011) ──────────────────────────────────
	# Blocks bounded by absence, described by measurement. No phase names; the trend is
	# a fitted line reported by its ENDPOINTS, because a slope plus a low r2 gets read
	# as "no trend" and r2 is scatter, not evidence the slope is zero.
	#
	# Held under the 100-column budget.
	# The block TOTAL and SLOPE moved to the payload; the total is recoverable from the
	# row (/wk x span) but the SLOPE is NOT — its divisor is the ordinal distance
	# between fitted endpoints, which equals span_weeks - 1 only while the last week is
	# complete, so dividing visible cells is off by 6-17%.
	season_screen = |p| {
		block_rows = List.map(
			p.blocks,
			|b| {
				trend = if (b.trend_known) "${Render.fmt0(b.fitted_start_load)}→${Render.fmt0(b.fitted_end_load)}" else "-"
				r2c = if (b.trend_known) Render.fmt2(b.trend_r2) else "-"
				# a share that leaves out sessions split against an unjudged threshold is
				# marked `+`, and a block with nothing else split reads `?`
				pol =
					if (b.polarization_known) "${I64.to_str(b.easy_pct)}/${I64.to_str(b.moderate_pct)}/${I64.to_str(b.hard_pct)}${if (b.split_unjudged_sessions > 0) "+" else ""}"
					else if (b.split_unjudged_sessions > 0) "?"
					else "-"
				# the share is named when the "dominant" family is close to a coin
				# flip, because 52% and 95% published identically
				share = if (b.ftp_known and b.ftp_family_pct < 65.I64) " ${I64.to_str(b.ftp_family_pct)}%" else ""
				ftp = if (b.ftp_known) "${b.ftp_family}${share} ${ftp_path(b.ftp_start_w, b.ftp_end_w, b.ftp_lo_w, b.ftp_hi_w)}" else "-"
				# the * marks the WEEK COUNT, not the end date -- glued to the date
				# it read as "approximately 08-16", not "this block is still open"
				# (issue-claims: quoting -- that phrase is rendered output, not an issue state)
				wks = "${I64.to_str(b.weeks)}/${I64.to_str(b.span_weeks)}"
				wk = if (b.closed) wks else "${wks}*"
				["${b.start_date}..${b.end_date}", wk, I64.to_str(b.sessions), Render.fmt0(b.mean_weekly_load), trend, r2c, pol, ftp]
			},
		)
		block_body =
			if List.is_empty(p.blocks) {
				# an empty table frame plus a legend explaining what a block is,
				# on a screen with no blocks, is what this replaces
				"no training blocks yet — there are scored days on record but none carry load; `stride analyze` rebuilds them"
			} else {
				Render.render_table(["block", "wk", "sess", "/wk", "trend", "fit", "intensity", "ftp"], block_rows)
			}
		# 13, not 12: twelve is the one count that hides the same month a year
		# ago, which is the obvious question to ask of a month table
		recent = if (List.len(p.months) > 13) List.drop_first(p.months, List.len(p.months) - 13) else p.months
		month_hdr =
			if List.len(p.months) > List.len(recent) {
				"── by month · last ${I64.to_str((List.len(recent)).to_i64_wrap())} of ${I64.to_str((List.len(p.months)).to_i64_wrap())} ──"
			} else {
				"── by month ──"
			}
		month_rows = List.map(
			recent,
			|m| {
				mshare = if (m.ftp_known and m.ftp_family_pct < 65.I64) " ${I64.to_str(m.ftp_family_pct)}%" else ""
				[
					if (m.partial) "${m.month}*" else m.month,
					Render.fmt0(m.load),
					I64.to_str(m.sessions),
					if (m.ftp_known) "${m.ftp_family}${mshare} ${ftp_path(m.ftp_start_w, m.ftp_end_w, m.ftp_lo_w, m.ftp_hi_w)}" else "-",
				]
			},
		)
		month_tbl = Render.render_table(["month", "load", "sessions", "ftp"], month_rows)
		# Topic lines, not one 690-character paragraph: at that length the definitions a
		# reader needs are exactly the ones they skip.
		legend = Str.join_with(
			[
				"a block is a run of training weeks closed by ${I64.to_str(p.gap_weeks)}+ weeks with no load — described by measurement, never named as a phase",
				"wk = weeks trained / calendar weeks spanned · sess = activities · /wk = load over the span",
				"trend = where the fitted line starts and ends · fit = how much of the week-to-week scatter that line explains, from 0 to 1",
				"a LOW fit means the weeks were SCATTERED, not that there was no trend · intensity = easy/moderate/hard time %",
				"ftp = the period's FIRST and LAST recorded threshold, with its peak or trough between them when it went outside both",
				"the ftp cell names the sport it belongs to · NN% = that sport's share when it is close to a coin flip",
				"* = still open: no absence has closed this block, or the month is still running · - = not available",
			],
			"\n",
		)
		unjudged_n = List.fold(p.blocks, 0, |acc, b| acc + b.split_unjudged_sessions)
		unjudged_s = List.fold(p.blocks, 0, |acc, b| acc + b.split_unjudged_s)
		# what `+` and `?` mean, said once, while a block carries either
		unjudged_legend = if (unjudged_n > 0) "\nintensity + = some sessions left out, ? = none known: ${Render.unjudged_note(unjudged_n, unjudged_s, List.join(List.map(p.blocks, |b| b.split_unjudged_sports)))}" else ""
		Str.join_with(["── blocks ──", "", block_body, "", month_hdr, "", month_tbl, "", "${legend}${unjudged_legend}"], "\n")
	}

	# start→end, with the peak or trough spliced in when the path went outside
	# its own endpoints. "Ride 234→239" read as a flat block that actually ran
	# 234→271→239; three of six real blocks were misread that way.
	ftp_path : F64, F64, F64, F64 -> Str
	ftp_path = |start, end, lo, hi| {
		top = if (start > end) start else end
		bot = if (start < end) start else end
		if hi > top + 0.5 {
			"${Render.fmt0(start)}→${Render.fmt0(hi)}→${Render.fmt0(end)}"
		} else if lo > 0.0 and lo < bot - 0.5 {
			"${Render.fmt0(start)}→${Render.fmt0(lo)}→${Render.fmt0(end)}"
		} else {
			"${Render.fmt0(start)}→${Render.fmt0(end)}"
		}
	}

	# time to exhaustion: the number, and what the model thinks of it
	tte_screen = |p| {
		# suppressed below 3 points, for the reason power_curve_screen gives — there the
		# COUNT is the signal.
		quality = if (p.fit_points >= 3.I64) ", fit quality ${Render.fmt2(p.fit_r2)} of 1" else ""
		head = "at ${Render.fmt0(p.watts)}W against your critical power (CP) ${Render.fmt0(p.cp)}W (${p.sport_family} fit, W' ${Render.fmt1(p.w_prime / 1000.0)} kJ from ${I64.to_str(p.fit_points)} of the 5/10/20-min bests over ${I64.to_str(p.window_days)}d${quality})"
		# The athlete's own record at or above this power, when it is on file.
		# A model that predicts less than what is already recorded is refuted by
		# its own inputs, and the coach should see that on the same screen as
		# the prediction rather than having to go find it.
		record =
			if p.demonstrated_known {
				on = " · on record: ${Render.fmt0(p.demonstrated_w)}W for ${Render.hms((p.demonstrated_s).round_to_i64_try().ok_or(0))} in this window"
				if (p.contradicts_model) "${on} — LONGER than the model predicts, so the fit understates this athlete"
				else on
			} else {
				""
			}
		body =
			if p.status == "below_cp" {
				"  at or below CP the model has no limit — it says indefinitely, which is the model's answer and not your body's${record}"
			} else if p.status == "outside_model" {
				"  ~${Render.hms((p.seconds).round_to_i64_try().ok_or(0))} — OUTSIDE the 2-20min band the model holds in, so read it as a direction rather than a number${record}"
			} else {
				"  ~${Render.hms((p.seconds).round_to_i64_try().ok_or(0))}${record}"
			}
		"${head}\n${body}"
	}

	# the pace twin: the same three statuses and the same on-record line, every
	# pace in the unit the caller wrote theirs in
	tte_pace_screen = |p| {
		pace = |s| "${Fmt.pace(s)}${p.pace_unit}"
		quality = if (p.fit_points >= 3.I64) ", fit quality ${Render.fmt2(p.fit_r2)} of 1" else ""
		head = "at ${pace(p.pace_s)} against your critical speed (CS) ${pace(p.cs_pace_s)} (${p.sport} fit, D′ ${Render.fmt0(p.d_prime)} m from ${I64.to_str(p.fit_points)} of the 5/10/20-min speed bests over ${I64.to_str(p.window_days)}d${quality})"
		record =
			if p.demonstrated_known {
				on = " · on record: ${pace(Targets.pace_s_per_unit(p.demonstrated_speed, p.pace_unit))} for ${Render.hms((p.demonstrated_s).round_to_i64_try().ok_or(0))} in this window"
				if (p.contradicts_model) "${on} — LONGER than the model predicts, so the fit understates this athlete"
				else on
			} else {
				""
			}
		body =
			if p.status == "below_cs" {
				"  at or slower than CS the model has no limit — it says indefinitely, which is the model's answer and not your body's${record}"
			} else if p.status == "outside_model" {
				"  ~${Render.hms((p.seconds).round_to_i64_try().ok_or(0))} — OUTSIDE the 2-20min band the model holds in, so read it as a direction rather than a number${record}"
			} else {
				"  ~${Render.hms((p.seconds).round_to_i64_try().ok_or(0))}${record}"
			}
		"${head}\n${body}"
	}
}

# a summary window's coverage counts: four sessions, two hours, all scored
# on power or pace
cov0 = {
	sessions: 4.I64,
	moving_time: 7200.I64,
	high: { sessions: 4.I64, moving_time: 7200.I64 },
	medium: { sessions: 0.I64, moving_time: 0.I64 },
	low: { sessions: 0.I64, moving_time: 0.I64 },
	estimated: { sessions: 0.I64, moving_time: 0.I64 },
	unscored: { sessions: 0.I64, moving_time: 0.I64 },
	high_pct: 100.I64,
	medium_pct: 0.I64,
	low_pct: 0.I64,
	known: Bool.True,
}

# the confidence line shares out the load; a window whose sessions carry
# no load says so in sessions and hours, and with no load at all only that
# line stands
expect {
	whole = RenderFitness.coverage_lines(cov0)
	gap = RenderFitness.coverage_lines({ ..cov0, sessions: 29, moving_time: 153360, high_pct: 33, medium_pct: 67, unscored: { sessions: 17, moving_time: 100080 } })
	bare = RenderFitness.coverage_lines({ ..cov0, known: Bool.False, high_pct: 0, unscored: { sessions: 4, moving_time: 7200 } })
	whole == ["    confidence: 100% high · 0% medium · 0% low, of the load"]
		and gap == ["    confidence: 33% high · 67% medium · 0% low, of the load", "    unscored: 17 of 29 sessions, 27.8 of 42.6h, with no load in the numbers above"]
		and bare == ["    unscored: 4 of 4 sessions, 2.0 of 2.0h, with no load in the numbers above"]
}

# short window: daily table, rest rows, verdict; long window: weekly rollup
expect {
	d = |day, tss| { day, sessions: 0, unscored: 0, imputed: 0, imputed_tss: 0.0, tss, ctl: 10.0, atl: 5.0, tsb: 12.0 }
	s = RenderFitness.load_screen([d("2025-01-01", 50.0), d("2025-01-02", 0.0)], [], [])
	# Both rows sit at tsb 12.0 (Fresh) on consecutive days, and the 2-row series is fully
	# consumed by the streak — so this is the AtLeast path, and it must render the floor
	# marker rather than a bare 2. Without asserting the clause at all, `band = ""` in
	# load_screen passes every test in this file.
	Str.contains(s, "load") and Str.contains(s, "rest") and Str.contains(s, "→ today: form 12")
		and Str.contains(s, ", 2+ days in this band")
		and Str.contains(s, " — fresh") and !(Str.contains(s, "—fresh"))
}

# a zero-load day that held a session reads unscored in the load column,
# and the day with none beside it still reads rest
expect {
	d = |day, n| { day, sessions: n, unscored: n, imputed: 0, imputed_tss: 0.0, tss: 0.0, ctl: 10.0, atl: 5.0, tsb: 5.0 }
	s = RenderFitness.load_screen([d("2025-01-01", 1), d("2025-01-02", 0)], [], [])
	Str.contains(s, "2025-01-01 │ unscored") and Str.contains(s, "2025-01-02 │ rest")
}

expect {
	d = |day, tss| { day, sessions: 0, unscored: 0, imputed: 0, imputed_tss: 0.0, tss, ctl: 10.0, atl: 5.0, tsb: 5.0 }
	many = Iter.fold((0.I64..<21).iter(), [], |acc, i| List.append(acc, d(Dates.days_to_date_str(20000 + i), 30.0)))
	Str.contains(RenderFitness.load_screen(many, [], []), "week of")
}

# power-curve: durations labelled, watts tabled, CP line present when cp fit; empty is graceful
expect {
	s = RenderFitness.power_curve_screen({
		window_days: 90,
		sport: "Ride",
		points: [{ dur_s: 5, watts: 800.0 }, { dur_s: 60, watts: 400.0 }, { dur_s: 1200, watts: 260.0 }],
		cp: 250.0,
		w_prime: 20000.0,
		fit_r2: 0.72,
		fit_points: 3.I64,
		fit_status: "fitted",
		fit_reason: "",
		estimated_sessions: 0.I64,
		absent_text: "no power data in this window.",
	})
	# a degenerate fit and a perfect one rendered identically here, on the
	# command that PUBLISHES the fit -- so the quality travels with it
	thin = RenderFitness.power_curve_screen({
		window_days: 90,
		sport: "Ride",
		points: [{ dur_s: 5, watts: 800.0 }],
		cp: 250.0,
		w_prime: 20000.0,
		fit_r2: 1.0,
		fit_points: 2.I64,
		fit_status: "fitted",
		fit_reason: "",
		estimated_sessions: 0.I64,
		absent_text: "no power data in this window.",
	})
	Str.contains(s, "5s") and Str.contains(s, "20m") and Str.contains(s, "Critical Power 250") and Str.contains(s, "power-duration curve — cycling,")
		and Str.contains(s, "fit quality 0.72 of 1")
		# ...and is suppressed at two points, where it would be false reassurance —
		# power_curve_screen states why.
		and !(Str.contains(thin, "fit quality 1.00")) and Str.contains(thin, "a fit quality needs 3")
}
expect {
	s = RenderFitness.power_curve_screen({ window_days: 30, sport: "", points: [], cp: 0.0, w_prime: 0.0, fit_r2: 0.0, fit_points: 0.I64, fit_status: "too_few_bests", fit_reason: "", estimated_sessions: 0, absent_text: "no power data in this window." })
	est = RenderFitness.power_curve_screen({ window_days: 30, sport: "Ride", points: [], cp: 0.0, w_prime: 0.0, fit_r2: 0.0, fit_points: 0.I64, fit_status: "too_few_bests", fit_reason: "", estimated_sessions: 1, absent_text: "no power data in this window." })
	Str.contains(s, "no power data") and Str.contains(s, "all power sports")
		# a window holding only estimated watts says so, in the words doctor and
		# the window use for the same session
		and Str.contains(est, "estimated power only (no power meter) in this window") and !(Str.contains(est, "no power data"))
}
# bests on record and no hard effort among them: the screen prints no CP and
# says why and what would set one, on the power curve and the pace curve
expect {
	easy = RenderFitness.power_curve_screen({ window_days: 90, sport: "Ride", points: [{ dur_s: 300, watts: 96.0 }, { dur_s: 600, watts: 95.0 }, { dur_s: 1200, watts: 94.5 }], cp: 0.0, w_prime: 0.0, fit_r2: 0.0, fit_points: 3.I64, fit_status: "no_hard_effort", fit_reason: RenderFitness.fit_reason("no_hard_effort", 90, "cp3-12", 0.0, 0.0, ""), estimated_sessions: 0, absent_text: "no power data in this window." })
	run = RenderFitness.pace_curve_screen(Metric, { setting: "", available_sports: ["Run"], window_days: 90, sport: "Run", points: [{ dur_s: 300, speed: 2.6 }, { dur_s: 600, speed: 2.55 }, { dur_s: 1200, speed: 2.5 }], cs: 0.0, d_prime: 0.0, fit_r2: 0.0, fit_points: 3.I64, fit_status: "no_hard_effort", fit_reason: RenderFitness.fit_reason("no_hard_effort", 90, "5k", 0.0, 0.0, ""), split_note: "" })
	Str.contains(easy, "→ Critical Power: none, because fewer than two of the 5-, 10- and 20-minute bests of the last 90 days were all-out by the heart rate over their own window")
		and Str.contains(easy, "`stride mark <id> cp3-12`") and !(Str.contains(easy, "kJ"))
		and Str.contains(run, "→ Critical Speed: none, because") and Str.contains(run, "`stride mark <id> 5k`")
}

# the pace twin. CS renders as a PACE and D' as a DISTANCE, and both follow the
# reader's units while the underlying payload stays SI — the same session, two readings.
expect {
	pts = [{ dur_s: 300, speed: 4.6667 }, { dur_s: 600, speed: 4.3 }, { dur_s: 1200, speed: 4.1667 }]
	m = RenderFitness.pace_curve_screen(Metric, { setting: "", available_sports: ["Run"], window_days: 90, sport: "Run", points: pts, cs: 4.0, d_prime: 200.0, fit_r2: 0.91, fit_points: 3.I64, fit_status: "fitted", fit_reason: "", split_note: "" })
	i = RenderFitness.pace_curve_screen(Imperial, { setting: "", available_sports: ["Run"], window_days: 90, sport: "Run", points: pts, cs: 4.0, d_prime: 200.0, fit_r2: 0.91, fit_points: 3.I64, fit_status: "fitted", fit_reason: "", split_note: "" })
	# 1000/4.0 = 250 s -> 4:10/km; 1609.344/4.0 = 402.3 s -> 6:42/mi; 200 m -> 219 yd
	Str.contains(m, "Critical Speed 4:10 min/km") and Str.contains(m, "D′ 200 m")
		and Str.contains(i, "Critical Speed 6:42 min/mi") and Str.contains(i, "D′ 219 yd")
		and Str.contains(m, "fit quality 0.91 of 1") and Str.contains(m, "speed-duration curve — running,")
}
# a row reads its pace per 500 m in either unit system, as the window's
# rowing pace curve does (core Units.pace_basis): 3.7117 m/s is 2:15/500m,
# never the 4:29/km a running pace would print
expect {
	row = RenderFitness.pace_curve_screen(Imperial, { setting: "", available_sports: ["Rowing"], window_days: 90, sport: "Rowing", points: [{ dur_s: 300, speed: 3.7117 }], cs: 3.53, d_prime: 53.0, fit_r2: 0.97, fit_points: 3.I64, fit_status: "fitted", fit_reason: "", split_note: "" })
	Str.contains(row, "best pace (min/500m)") and Str.contains(row, "2:15") and Str.contains(row, "Critical Speed 2:22 min/500m")
		and !(Str.contains(row, "min/km")) and !(Str.contains(row, "min/mi")) and Str.contains(row, "speed-duration curve — rowing,")
}
# a fit refused (cs 0) must not print as a real fit, and two points is not a quality signal
expect {
	none = RenderFitness.pace_curve_screen(Metric, { setting: "", available_sports: ["Run"], window_days: 90, sport: "Run", points: [{ dur_s: 1200, speed: 4.1667 }], cs: 0.0, d_prime: 0.0, fit_r2: 0.0, fit_points: 1.I64, fit_status: "too_few_bests", fit_reason: "", split_note: "" })
	thin = RenderFitness.pace_curve_screen(Metric, { setting: "", available_sports: ["Run"], window_days: 90, sport: "Run", points: [{ dur_s: 300, speed: 4.6667 }, { dur_s: 1200, speed: 4.1667 }], cs: 4.0, d_prime: 200.0, fit_r2: 1.0, fit_points: 2.I64, fit_status: "fitted", fit_reason: "", split_note: "" })
	empty = RenderFitness.pace_curve_screen(Metric, { setting: "", available_sports: ["Run"], window_days: 30, sport: "Run", points: [], cs: 0.0, d_prime: 0.0, fit_r2: 0.0, fit_points: 0.I64, fit_status: "too_few_bests", fit_reason: "", split_note: "" })
	# no sport named: refuse a pooled fit and name what the athlete CAN ask for, rather than
	# fitting one curve through rides and runs together and labelling it "all pace sports"
	nosport = RenderFitness.pace_curve_screen(Metric, { setting: "", available_sports: ["Run", "Rowing"], window_days: 30, sport: "", points: [], cs: 0.0, d_prime: 0.0, fit_r2: 0.0, fit_points: 0.I64, fit_status: "no_sport", fit_reason: "", split_note: "" })
	bare = RenderFitness.pace_curve_screen(Metric, { setting: "", available_sports: [], window_days: 30, sport: "", points: [], cs: 0.0, d_prime: 0.0, fit_r2: 0.0, fit_points: 0.I64, fit_status: "no_sport", fit_reason: "", split_note: "" })
	Str.contains(none, "needs bests at two different durations") and !(Str.contains(none, "Critical Speed 0"))
		# three rungs DESCENDING but too steeply for the model — the fitted ceiling lands below
		# zero, so the fit is refused for a reason that is neither a data gap nor a flat curve.
		# 10.0/3.0/2.0 m/s renders 1:40, 5:33, 8:20 per km: visibly descending, and the old
		# single message told the reader they were not.
		and Str.contains(
			RenderFitness.pace_curve_screen(Metric, { setting: "", available_sports: ["Run"], window_days: 90, sport: "Run", points: [{ dur_s: 300, speed: 10.0 }, { dur_s: 600, speed: 3.0 }, { dur_s: 1200, speed: 2.0 }], cs: 0.0, d_prime: 0.0, fit_r2: 0.0, fit_points: 3.I64, fit_status: "inconsistent", fit_reason: "", split_note: "" }),
			"fall too steeply",
		)
		and !(Str.contains(thin, "fit quality 1.00")) and Str.contains(thin, "a fit quality needs 3")
		and Str.contains(empty, "no running session in the last 30 days with a distance stream")
		and Str.contains(nosport, "per-sport") and Str.contains(nosport, "Run, Rowing") and !(Str.contains(nosport, "Critical Speed"))
		and Str.contains(bare, "none in this window")
		# three rungs at the SAME speed: enough data, but a flat curve the model must decline.
		# The data-gap message would be false here — the table above it shows three durations.
		and Str.contains(
			RenderFitness.pace_curve_screen(Metric, { setting: "", available_sports: ["Run"], window_days: 90, sport: "Run", points: [{ dur_s: 300, speed: 4.0 }, { dur_s: 600, speed: 4.0 }, { dur_s: 1200, speed: 4.0 }], cs: 0.0, d_prime: 0.0, fit_r2: 0.0, fit_points: 3.I64, fit_status: "inconsistent", fit_reason: "", split_note: "" }),
			"hold or rise with duration",
		)
}

# A curve empty at its setting names the sessions of its sport type at the
# other setting and the curve that draws them, for a run and a swim alike;
# with none there either, or for a sport type with one setting, it says
# what records a distance, worded for a treadmill at that setting. A curve
# at its sport type's other setting is titled with it and reads its paces
# in the sport's own unit.
expect {
	base = { setting: "outdoor", available_sports: [], window_days: 30, sport: "Run", points: [], cs: 0.0, d_prime: 0.0, fit_r2: 0.0, fit_points: 0.I64, fit_status: "too_few_bests", fit_reason: "", split_note: "" }
	road_note = RenderFitness.split_note(30, "Run", "outdoor", 4)
	belt_note = RenderFitness.split_note(30, "Run", "treadmill", 1)
	road_note == "the last 30 days hold 4 sessions with a pace best, all of them on a treadmill, whose pace stride keeps apart, so the running curve has none; `stride pace-curve 30 Run treadmill` draws theirs"
		and belt_note == "the last 30 days hold 1 session with a pace best, outdoors, whose pace stride keeps apart, so the treadmill running curve has none; `stride pace-curve 30 Run outdoor` draws theirs"
		and RenderFitness.split_note(30, "Swim", "pool", 2) == "the last 30 days hold 2 sessions with a pace best, all of them in open water, whose pace stride keeps apart, so the swimming curve has none; `stride pace-curve 30 Swim \"open water\"` draws theirs"
		and RenderFitness.split_note(30, "Run", "outdoor", 0) == "" and RenderFitness.split_note(30, "VirtualRun", "treadmill", 3) == "" and RenderFitness.split_note(30, "Walk", "", 3) == ""
		and RenderFitness.pace_curve_screen(Metric, { ..base, split_note: road_note }) == "speed-duration curve — running, last 30 days\n\n${road_note}"
		and RenderFitness.pace_curve_screen(Metric, { ..base, setting: "treadmill" }) == "speed-duration curve — treadmill running, last 30 days\n\nno treadmill running session in the last 30 days with a distance stream, which a watch or a foot pod on the treadmill records one; `stride power-curve 30 Run` reads its power"
		and Str.contains(RenderFitness.pace_curve_screen(Metric, { ..base, setting: "treadmill", points: [{ dur_s: 1200, speed: 2.5 }], fit_points: 1.I64 }), "6:40")
}

# zone-gap warning fires on 0 Z5 unless she trains easily; empty last-hard reads as none on record
expect {
	s = {
		as_of: "2025-01-01",
		ctl: 20.0,
		family_fitness: [],
		earlier_sports: { known: Bool.False, ctl: 0.0, atl: 0.0 },
		atl: 10.0,
		tsb: 10.0,
		form_delta_7d: 5.0,
		form_delta_known: True,
		form_band_days: 16,
		form_band_days_capped: False,
		ramp_7d: 4.0,
		ramp_28d_avg: -1.0,
		load_days: 400,
		ctl_warming_up: False,
		fitness_start: { start: "seeded", first_date: "2023-01-01", opening_date: "2023-01-01", seed: 30.0, early_load: 400.0, late_load: 440.0 },
		last_28d: { polarization_known: Bool.True, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], load: 100.0, z1_s: 600.I64, z2_s: 0.I64, z3_s: 0.I64, z4_s: 0.I64, z5_s: 0.I64, easy_pct: 100.I64, moderate_pct: 0.I64, hard_pct: 0.I64, measured_pct: 100.I64, sessions: 4.I64, moving_time: 7200.I64, distance_m: 30000.0, hr_streams: 4.I64, intensity_streams: 4.I64, unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0, load_coverage: { ..cov0, high_pct: 100.I64, medium_pct: 0.I64, low_pct: 0.I64, known: True } },
		last_7d: { polarization_known: Bool.True, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], load: 50.0, easy_pct: 100.I64, moderate_pct: 0.I64, hard_pct: 0.I64, sessions: 2.I64, moving_time: 3600.I64, distance_m: 15000.0, hr_streams: 2.I64, intensity_streams: 2.I64, unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0 },
		ftp: { best_20min_w_60d: 0.0, estimated_ftp_w: 0.0, derived_ftp_w: 0.0, source: "derived", told_effort: "", told_date: "", test_kind: "none", test_date: "none", ftp_setting: { set_by: "none", indoor: 0, outdoor: 0, unknown: 0 } },
		last_hard_session_date: "",
		hard_days: { d14: 1.I64, d28: 2.I64, unjudged_d14: 0.I64, unjudged_d28: 0.I64, spacing_median_days_28d: 3.I64, spacing_known: True, days_since_last: 0.I64, days_since_known: True },
		pending_sessions: 2.I64,
		sports_28d: [{ sport: "Run", sessions: 4.I64, load: 100.0, moving_time: 7200.I64, distance_m: 30000.0, unscored_sessions: 0.I64, unscored_reason_code: "", imputed_sessions: 0.I64 }],
		verdict: "",
		next_planned: { known: Bool.False, date: "", session_type: "", detail: "" },
		ask_effort: [],
		thresholds: [],
		markers: { efficiency: Health.efficiency([], 0), durability: Health.durability([]), zone_check: Health.zone_check({ bounds: [], basis: "missing", maxima: [], sessions_in_z4: 0, age: 0 }), work_share: Health.work_share([], 0) },
		easy_only: Bool.False,
		zones_estimated: Bool.False,
		zones_estimate: ZoneSource.none,
	}
	out = RenderFitness.summary_screen(Metric, s)
	easy = RenderFitness.summary_screen(Metric, { ..s, easy_only: Bool.True })
	aged = RenderFitness.summary_screen(Metric, { ..s, zones_estimated: Bool.True, zones_estimate: { sports: ["Run"], all: Bool.True, words: "an age formula", partial: Bool.False } })
	part = RenderFitness.summary_screen(Metric, { ..s, zones_estimated: Bool.True, zones_estimate: { sports: ["Run", "Swim"], all: Bool.False, words: "an age formula", partial: Bool.False } })
	no_hr = RenderFitness.summary_screen(Metric, { ..s, zones_estimated: Bool.True, zones_estimate: { sports: ["Run"], all: Bool.True, words: "an age formula", partial: Bool.False }, last_28d: { ..s.last_28d, hr_streams: 0 } })
	upper = RenderFitness.summary_screen(Metric, { ..s, zones_estimated: Bool.True, zones_estimate: { sports: ["Run"], all: Bool.True, words: "an age formula", partial: Bool.True } })
	fast = RenderFitness.summary_screen(Metric, { ..s, ramp_28d_avg: 8.06 })
	edge = RenderFitness.summary_screen(Metric, { ..s, ramp_28d_avg: 7.0 })
	est = RenderFitness.summary_screen(Metric, { ..s, last_28d: { ..s.last_28d, imputed_sessions: 3, imputed_load: 42.0 }, last_7d: { ..s.last_7d, imputed_sessions: 1 }, sports_28d: [{ sport: "Swim", sessions: 4.I64, load: 100.0, moving_time: 7200.I64, distance_m: 3000.0, unscored_sessions: 0.I64, unscored_reason_code: "", imputed_sessions: 3.I64 }] })
	# hard days count days among the sessions whose split is known; the ones
	# that are not known are counted as sessions, and named so
	unknown = RenderFitness.summary_screen(Metric, { ..s, hard_days: { ..s.hard_days, d14: 0, d28: 0, unjudged_d14: 6, unjudged_d28: 14 }, last_28d: { ..s.last_28d, split_unjudged_sessions: 14, split_unjudged_s: 50400, split_unjudged_sports: ["Rowing"] } })
	Str.contains(out, "stride report") and Str.contains(out, "zone gap") and Str.contains(out, "none on record")
		and Str.contains(unknown, "hard days: 0 in 14d · 0 in 28d, of the sessions whose split is known; 14 sessions in 28d not known")
		and Str.contains(unknown, "no hard rowing effort")
		# a build and an unload each keep their sign in the same line
		and Str.contains(out, "fitness ramp: +4.0 in the last 7 days")
		and Str.contains(out, "-1.0 a week averaged in the last 28 days")
		# past the band of 7 a week the 28-day figure reads as a fast build, and
		# at 7.0 or below it carries no words (ADR 0031)
		and Str.contains(fast, "\n  fitness ramp: +4.0 in the last 7 days · +8.1 a week averaged in the last 28 days, a fast build\n")
		and Str.contains(edge, "+7.0 a week averaged in the last 28 days\n") and !(Str.contains(edge, "fast build")) and !(Str.contains(out, "fast build"))
		and !(Metrics.has_coaching_language(Load.fast_build_words))
		# the verdict carries the trend, not just the band
		and Str.contains(out, "form 10.0 after today's training, up 5.0 from a week ago")
		# the label NAMES the state and no longer prescribes, and the streak says
		# how long it has held — the thing a band label cannot express
		and Str.contains(out, " — balanced, 16 days in this band")
		and !(Str.contains(out, "good day for a big effort"))
		# an athlete who trains easily reads what her easy training shows in
		# the gap's place, never the gap
		and !(Str.contains(easy, "zone gap"))
		and Str.contains(easy, "\n    easy training: no hard session in 28 days and no threshold set, so no time in zone 5; no steady session carries both heart rate and a reading of its power or speed; no steady session in 90 days has a heart-rate drift reading, which needs heart rate and power, or speed on a run or swim\n")
		# zones from an age formula name the split's boundary an estimate, for
		# every sport or for the sports named, and no estimate reads as none
		and Str.contains(aged, "\n    easy/moderate boundary: estimated, your zones come from an age formula, not a test\n")
		and !(Str.contains(out, "easy/moderate boundary"))
		and Str.contains(part, "\n    easy/moderate boundary: estimated for running and swimming, whose zones come from an age formula, not a test\n")
		# with no heart-rate stream the split holds no heart-rate boundary
		and !(Str.contains(no_hr, "easy/moderate boundary"))
		# zones 3 and 4 set by hand over a zone 2 from the formula name the top of zone 2
		and Str.contains(upper, "\n    easy/moderate boundary: estimated, your zone 2 ceiling comes from an age formula, not a test\n")
		# a load partly at the athlete's median says how much, on how many
		# sessions, and for each sport what scores one from the session itself
		and Str.contains(est, "training load: 100, 42 of it estimated at your median for the sport on 3 sessions with no power, heart rate, rating or relative effort (sport mix below)")
		and Str.contains(est, "\n    swimming: 4 sessions · 2.0h · 3.0 km · 100 load, 3 estimated\n      estimated: 3 at your median load per hour for swimming, with no power, heart rate, rating or relative effort of their own; a rating on Strava's save screen or `stride rate <id> <1-10>` scores it from your rating; for a swim, ")
		and Str.contains(est, "50 load, 1 estimated")
		and !(Str.contains(out, "estimated at your median"))
}

# too little history says nothing about the trend rather than claiming form is level.
# Asserts the ABSENCE of the clause AND the presence of the rest of the line, so it cannot
# pass by the whole verdict having gone missing.
expect {
	s = {
		as_of: "2025-01-01",
		ctl: 20.0,
		family_fitness: [],
		earlier_sports: { known: Bool.False, ctl: 0.0, atl: 0.0 },
		atl: 10.0,
		tsb: 10.0,
		form_delta_7d: 0.0,
		form_delta_known: False,
		form_band_days: 0,
		form_band_days_capped: False,
		ramp_7d: 4.0,
		ramp_28d_avg: -1.0,
		load_days: 400,
		ctl_warming_up: False,
		fitness_start: { start: "seeded", first_date: "2023-01-01", opening_date: "2023-01-01", seed: 30.0, early_load: 400.0, late_load: 440.0 },
		last_28d: { polarization_known: Bool.True, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], load: 100.0, z1_s: 600.I64, z2_s: 0.I64, z3_s: 0.I64, z4_s: 0.I64, z5_s: 0.I64, easy_pct: 100.I64, moderate_pct: 0.I64, hard_pct: 0.I64, measured_pct: 100.I64, sessions: 4.I64, moving_time: 7200.I64, distance_m: 30000.0, hr_streams: 4.I64, intensity_streams: 4.I64, unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0, load_coverage: { ..cov0, high_pct: 100.I64, medium_pct: 0.I64, low_pct: 0.I64, known: True } },
		last_7d: { polarization_known: Bool.True, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], load: 50.0, easy_pct: 100.I64, moderate_pct: 0.I64, hard_pct: 0.I64, sessions: 2.I64, moving_time: 3600.I64, distance_m: 15000.0, hr_streams: 2.I64, intensity_streams: 2.I64, unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0 },
		ftp: { best_20min_w_60d: 0.0, estimated_ftp_w: 0.0, derived_ftp_w: 0.0, source: "derived", told_effort: "", told_date: "", test_kind: "none", test_date: "none", ftp_setting: { set_by: "none", indoor: 0, outdoor: 0, unknown: 0 } },
		last_hard_session_date: "",
		hard_days: { d14: 1.I64, d28: 2.I64, unjudged_d14: 0.I64, unjudged_d28: 0.I64, spacing_median_days_28d: 3.I64, spacing_known: True, days_since_last: 0.I64, days_since_known: True },
		pending_sessions: 2.I64,
		sports_28d: [{ sport: "Run", sessions: 4.I64, load: 100.0, moving_time: 7200.I64, distance_m: 30000.0, unscored_sessions: 0.I64, unscored_reason_code: "", imputed_sessions: 0.I64 }],
		verdict: "",
		next_planned: { known: Bool.False, date: "", session_type: "", detail: "" },
		ask_effort: [],
		thresholds: [],
		markers: { efficiency: Health.efficiency([], 0), durability: Health.durability([]), zone_check: Health.zone_check({ bounds: [], basis: "missing", maxima: [], sessions_in_z4: 0, age: 0 }), work_share: Health.work_share([], 0) },
		easy_only: Bool.False,
		zones_estimated: Bool.False,
		zones_estimate: ZoneSource.none,
	}
	out = RenderFitness.summary_screen(Metric, s)
	Str.contains(out, "form 10.0 after today's training —") and !(Str.contains(out, "week ago"))
}

# Missing detailed data is unavailable, never a false zero or a bogus Z5 warning.
expect {
	s = {
		as_of: "2025-01-01",
		ctl: 20.0,
		family_fitness: [],
		earlier_sports: { known: Bool.False, ctl: 0.0, atl: 0.0 },
		atl: 10.0,
		tsb: 10.0,
		form_delta_7d: 0.0,
		form_delta_known: False,
		form_band_days: 0,
		form_band_days_capped: False,
		ramp_7d: 0.0,
		ramp_28d_avg: 0.0,
		load_days: 400,
		ctl_warming_up: False,
		fitness_start: { start: "seeded", first_date: "2023-01-01", opening_date: "2023-01-01", seed: 30.0, early_load: 400.0, late_load: 440.0 },
		last_28d: { polarization_known: Bool.False, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], load: 100.0, z1_s: 0.I64, z2_s: 0.I64, z3_s: 0.I64, z4_s: 0.I64, z5_s: 0.I64, easy_pct: 0.I64, moderate_pct: 0.I64, hard_pct: 0.I64, measured_pct: 0.I64, sessions: 4.I64, moving_time: 7200.I64, distance_m: 30000.0, hr_streams: 0.I64, intensity_streams: 0.I64, unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0, load_coverage: { ..cov0, high_pct: 0.I64, medium_pct: 0.I64, low_pct: 0.I64, known: False } },
		last_7d: { polarization_known: Bool.False, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], load: 50.0, easy_pct: 0.I64, moderate_pct: 0.I64, hard_pct: 0.I64, sessions: 2.I64, moving_time: 3600.I64, distance_m: 15000.0, hr_streams: 0.I64, intensity_streams: 0.I64, unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0 },
		ftp: { best_20min_w_60d: 0.0, estimated_ftp_w: 0.0, derived_ftp_w: 0.0, source: "derived", told_effort: "", told_date: "", test_kind: "none", test_date: "none", ftp_setting: { set_by: "none", indoor: 0, outdoor: 0, unknown: 0 } },
		last_hard_session_date: "",
		hard_days: { d14: 0.I64, d28: 0.I64, unjudged_d14: 0.I64, unjudged_d28: 0.I64, spacing_median_days_28d: 0.I64, spacing_known: False, days_since_last: 0.I64, days_since_known: False },
		pending_sessions: 0.I64,
		sports_28d: [{ sport: "Run", sessions: 4.I64, load: 100.0, moving_time: 7200.I64, distance_m: 30000.0, unscored_sessions: 0.I64, unscored_reason_code: "", imputed_sessions: 0.I64 }],
		verdict: "",
		next_planned: { known: Bool.False, date: "", session_type: "", detail: "" },
		ask_effort: [],
		thresholds: [],
		markers: { efficiency: Health.efficiency([], 0), durability: Health.durability([]), zone_check: Health.zone_check({ bounds: [], basis: "missing", maxima: [], sessions_in_z4: 0, age: 0 }), work_share: Health.work_share([], 0) },
		easy_only: Bool.False,
		zones_estimated: Bool.False,
		zones_estimate: ZoneSource.none,
	}
	out = RenderFitness.summary_screen(Metric, s)
	Str.contains(out, "time in HR zones: unavailable") and Str.contains(out, "intensity unavailable") and !(Str.contains(out, "zone gap"))
}

# a window of lifting alone has intensity streams but no polarized time: its
# shares are absent, never printed as 0%
expect {
	s = {
		as_of: "2025-01-01",
		ctl: 20.0,
		family_fitness: [],
		earlier_sports: { known: Bool.False, ctl: 0.0, atl: 0.0 },
		atl: 10.0,
		tsb: 10.0,
		form_delta_7d: 0.0,
		form_delta_known: False,
		form_band_days: 0,
		form_band_days_capped: False,
		ramp_7d: 0.0,
		ramp_28d_avg: 0.0,
		load_days: 400,
		ctl_warming_up: False,
		fitness_start: { start: "seeded", first_date: "2023-01-01", opening_date: "2023-01-01", seed: 30.0, early_load: 400.0, late_load: 440.0 },
		last_28d: { polarization_known: Bool.False, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], load: 100.0, z1_s: 0.I64, z2_s: 0.I64, z3_s: 0.I64, z4_s: 0.I64, z5_s: 0.I64, easy_pct: 0.I64, moderate_pct: 0.I64, hard_pct: 0.I64, measured_pct: 0.I64, sessions: 4.I64, moving_time: 7200.I64, distance_m: 30000.0, hr_streams: 0.I64, intensity_streams: 2.I64, unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0, load_coverage: { ..cov0, high_pct: 0.I64, medium_pct: 0.I64, low_pct: 0.I64, known: False } },
		last_7d: { polarization_known: Bool.False, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], load: 50.0, easy_pct: 0.I64, moderate_pct: 0.I64, hard_pct: 0.I64, sessions: 2.I64, moving_time: 3600.I64, distance_m: 15000.0, hr_streams: 0.I64, intensity_streams: 2.I64, unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0 },
		ftp: { best_20min_w_60d: 0.0, estimated_ftp_w: 0.0, derived_ftp_w: 0.0, source: "derived", told_effort: "", told_date: "", test_kind: "none", test_date: "none", ftp_setting: { set_by: "none", indoor: 0, outdoor: 0, unknown: 0 } },
		last_hard_session_date: "",
		hard_days: { d14: 0.I64, d28: 0.I64, unjudged_d14: 0.I64, unjudged_d28: 0.I64, spacing_median_days_28d: 0.I64, spacing_known: False, days_since_last: 0.I64, days_since_known: False },
		pending_sessions: 0.I64,
		sports_28d: [{ sport: "Run", sessions: 4.I64, load: 100.0, moving_time: 7200.I64, distance_m: 30000.0, unscored_sessions: 0.I64, unscored_reason_code: "", imputed_sessions: 0.I64 }],
		verdict: "",
		next_planned: { known: Bool.False, date: "", session_type: "", detail: "" },
		ask_effort: [],
		thresholds: [],
		markers: { efficiency: Health.efficiency([], 0), durability: Health.durability([]), zone_check: Health.zone_check({ bounds: [], basis: "missing", maxima: [], sessions_in_z4: 0, age: 0 }), work_share: Health.work_share([], 0) },
		easy_only: Bool.False,
		zones_estimated: Bool.False,
		zones_estimate: ZoneSource.none,
	}
	out = RenderFitness.summary_screen(Metric, s)
	Str.contains(out, "polarization: unavailable (no endurance time; lifting is left out)") and Str.contains(out, "intensity unavailable") and !(Str.contains(out, "0% easy"))
		# no family trained in 90 days writes no sport line, never an empty one
		and !(Str.contains(out, "fitness by sport"))
}

# each family's fitness and fatigue are written beside its sport, under the
# overall line they do not change, and no line splits form; a remainder that
# reads closes both lines, and one family alone, with nothing left over,
# writes no split
expect {
	s = {
		as_of: "2025-01-01",
		ctl: 20.0,
		family_fitness: [{ family: "Ride", ctl: 14.04, atl: 7.26, last_date: "2025-01-01" }, { family: "Run", ctl: 5.96, atl: 2.74, last_date: "2024-12-30" }],
		earlier_sports: { known: Bool.False, ctl: 0.0, atl: 0.0 },
		atl: 10.0,
		tsb: 10.0,
		form_delta_7d: 0.0,
		form_delta_known: False,
		form_band_days: 0,
		form_band_days_capped: False,
		ramp_7d: 0.0,
		ramp_28d_avg: 0.0,
		load_days: 400,
		ctl_warming_up: False,
		fitness_start: { start: "seeded", first_date: "2023-01-01", opening_date: "2023-01-01", seed: 30.0, early_load: 400.0, late_load: 440.0 },
		last_28d: { polarization_known: Bool.False, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], load: 100.0, z1_s: 0.I64, z2_s: 0.I64, z3_s: 0.I64, z4_s: 0.I64, z5_s: 0.I64, easy_pct: 0.I64, moderate_pct: 0.I64, hard_pct: 0.I64, measured_pct: 0.I64, sessions: 4.I64, moving_time: 7200.I64, distance_m: 30000.0, hr_streams: 0.I64, intensity_streams: 0.I64, unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0, load_coverage: { ..cov0, high_pct: 0.I64, medium_pct: 0.I64, low_pct: 0.I64, known: False } },
		last_7d: { polarization_known: Bool.False, split_unjudged_sessions: 0.I64, split_unjudged_s: 0.I64, split_unjudged_sports: [], load: 50.0, easy_pct: 0.I64, moderate_pct: 0.I64, hard_pct: 0.I64, sessions: 2.I64, moving_time: 3600.I64, distance_m: 15000.0, hr_streams: 0.I64, intensity_streams: 0.I64, unscored_sessions: 0.I64, imputed_sessions: 0.I64, imputed_load: 0.0 },
		ftp: { best_20min_w_60d: 0.0, estimated_ftp_w: 0.0, derived_ftp_w: 0.0, source: "derived", told_effort: "", told_date: "", test_kind: "none", test_date: "none", ftp_setting: { set_by: "none", indoor: 0, outdoor: 0, unknown: 0 } },
		last_hard_session_date: "",
		hard_days: { d14: 0.I64, d28: 0.I64, unjudged_d14: 0.I64, unjudged_d28: 0.I64, spacing_median_days_28d: 0.I64, spacing_known: False, days_since_last: 0.I64, days_since_known: False },
		pending_sessions: 0.I64,
		sports_28d: [{ sport: "Run", sessions: 4.I64, load: 100.0, moving_time: 7200.I64, distance_m: 30000.0, unscored_sessions: 0.I64, unscored_reason_code: "", imputed_sessions: 0.I64 }],
		verdict: "",
		next_planned: { known: Bool.False, date: "", session_type: "", detail: "" },
		ask_effort: [],
		thresholds: [],
		markers: { efficiency: Health.efficiency([], 0), durability: Health.durability([]), zone_check: Health.zone_check({ bounds: [], basis: "missing", maxima: [], sessions_in_z4: 0, age: 0 }), work_share: Health.work_share([], 0) },
		easy_only: Bool.False,
		zones_estimated: Bool.False,
		zones_estimate: ZoneSource.none,
	}
	lines_of = |r| Str.split_on(RenderFitness.summary_screen(Metric, r), "\n")
	lines = lines_of(s)
	overall = List.find_first_index(lines, |l| Str.starts_with(l, "  fitness (CTL): 20.0")) ?? 999
	rest = lines_of({ ..s, earlier_sports: { known: Bool.True, ctl: 3.04, atl: 0.0 } })
	solo = lines_of({ ..s, family_fitness: [{ family: "Ride", ctl: 20.0, atl: 10.0, last_date: "2025-01-01" }] })
	faded = lines_of({ ..s, family_fitness: [{ family: "Ride", ctl: 20.0, atl: 10.0, last_date: "2025-01-01" }], earlier_sports: { known: Bool.True, ctl: 0.04, atl: 0.0 } })
	split_lines = |ls| List.keep_if(ls, |l| Str.contains(l, "by sport"))
	List.get(lines, overall + 1) == Ok("  fitness by sport: cycling 14.0, running 6.0")
		and List.get(lines, overall + 2) == Ok("  fatigue by sport: cycling 7.3, running 2.7")
		and List.get(rest, overall + 1) == Ok("  fitness by sport: cycling 14.0, running 6.0, earlier sports 3.0")
		and List.get(rest, overall + 2) == Ok("  fatigue by sport: cycling 7.3, running 2.7, earlier sports 0.0")
		and List.is_empty(split_lines(solo))
		and List.is_empty(split_lines(faded))
		and !(List.any(split_lines(lines), |l| Str.contains(l, "form")))
}

# load writes the last day's fitness and fatigue by sport above its verdict,
# fittest first with the remainder last, in the daily and the weekly table,
# and nothing for one family alone; no line splits form
expect {
	d = |day| { day, sessions: 1, unscored: 0, imputed: 0, imputed_tss: 0.0, tss: 40.0, ctl: 30.0, atl: 20.0, tsb: 10.0 }
	split = RenderFitness.split_of([{ family: "Run", load: 0.0, ctl: 8.0, atl: 4.0 }, { family: "Ride", load: 40.0, ctl: 20.0, atl: 15.96 }], { known: Bool.True, ctl: 2.0, atl: 0.04 })
	short = RenderFitness.load_screen([d("2025-01-01"), d("2025-01-02")], [], split)
	long = RenderFitness.load_screen(Iter.fold((0.I64..<21).iter(), [], |acc, i| List.append(acc, d(Dates.days_to_date_str(20000 + i)))), [], split)
	solo = RenderFitness.load_screen([d("2025-01-01"), d("2025-01-02")], [], RenderFitness.split_of([{ family: "Ride", load: 40.0, ctl: 30.0, atl: 20.0 }], { known: Bool.False, ctl: 0.0, atl: 0.0 }))
	lines = "fitness by sport: cycling 20.0, running 8.0, earlier sports 2.0\nfatigue by sport: cycling 16.0, running 4.0, earlier sports 0.0\n\n→ today:"
	Str.contains(short, lines)
		and Str.contains(long, lines)
		and !(Str.contains(solo, "by sport"))
		and !(Str.contains(short, "form by sport"))
}

# ftp_path splices the peak or trough in when the threshold left its own
# endpoints. "Ride 234→239" read as a flat block that actually ran 234→271→239,
# and three of six real blocks were misread that way.
expect {
	# rose then fell: the peak is above both ends
	peaked = RenderFitness.ftp_path(234.0, 239.0, 234.0, 271.0)
	# fell then rose: the trough is below both ends
	dipped = RenderFitness.ftp_path(300.0, 310.0, 250.0, 310.0)
	# monotone: nothing to splice, either direction
	up = RenderFitness.ftp_path(165.0, 212.0, 165.0, 212.0)
	down = RenderFitness.ftp_path(271.0, 243.0, 243.0, 271.0)
	# a lo of 0 is "no lower value recorded", not a trough at zero
	nolo = RenderFitness.ftp_path(200.0, 220.0, 0.0, 220.0)
	peaked == "234→271→239"
		and dipped == "300→250→310"
		and up == "165→212"
		and down == "271→243"
		and nolo == "200→220"
}

# tte_screen renders the most opinionated prose in stride ("the model's answer
# and not your body's"), and joined the codebase outside this sweep. All three
# statuses plus both demonstrated-effort branches are state, never advice.
expect {
	tte = |status, dem, contra| RenderFitness.tte_screen({
		watts: 265.0,
		seconds: 596.0,
		known: True,
		status,
		cp: 254.0,
		w_prime: 6416.0,
		fit_points: 3.I64,
		estimated_sessions: 0.I64,
		fit_r2: 0.72,
		window_days: 90.I64,
		sport_family: "Ride",
		demonstrated_s: 600.0,
		demonstrated_w: 271.0,
		demonstrated_known: dem,
		contradicts_model: contra,
	})
	tte_phrases = [
		tte("in_model", False, False),
		tte("in_model", True, True),
		tte("outside_model", True, False),
		tte("below_cp", False, False),
	]
	List.all(tte_phrases, |p| !(Metrics.has_coaching_language(p)))
		# the query-independent fit-quality number reaches the human screen -- a
		# coach reading only the terminal must see what the payload sees
		and Str.contains(tte("in_model", False, False), "fit quality 0.72 of 1")
		# ...and is SUPPRESSED at two points. Only the presence direction was asserted, so
		# mutating the gate to always-show left the suite green.
		and !(
			Str.contains(
				RenderFitness.tte_screen({
					watts: 265.0,
					seconds: 596.0,
					known: True,
					status: "in_model",
					cp: 254.0,
					w_prime: 6416.0,
					fit_points: 2.I64,
					fit_r2: 1.0,
					window_days: 90.I64,
					sport_family: "Ride",
					demonstrated_s: 0.0,
					demonstrated_w: 0.0,
					demonstrated_known: False,
					contradicts_model: False,
				}),
				"fit quality",
			)
		)
		# the hour rollover is what keeps a near-CP query from rendering 222 days
		# as "320807:09" — pinned because mmss is the tempting reuse
		and Render.hms(596.I64) == "9:56"
		and Render.hms(3600.I64) == "1:00:00"
		and Render.hms(8405.I64) == "2:20:05"
}

# tte_pace_screen: state, never advice, on every status; every pace in the
# caller's own unit, the on-record speed included; r2 only from three points
expect {
	tp = |status, dem, contra, n| RenderFitness.tte_pace_screen({
		pace_s: 225.0,
		pace_unit: "/km",
		speed: 1000.0 / 225.0,
		seconds: 540.0,
		known: True,
		status,
		cs: 4.0,
		d_prime: 240.0,
		cs_pace_s: 250.0,
		fit_points: n,
		fit_r2: 0.97,
		window_days: 90.I64,
		sport: "Run",
		demonstrated_s: 300.0,
		demonstrated_speed: 4.8,
		demonstrated_known: dem,
		contradicts_model: contra,
	})
	phrases = [tp("in_model", False, False, 3.I64), tp("in_model", True, True, 3.I64), tp("outside_model", True, False, 3.I64), tp("below_cs", False, False, 3.I64)]
	List.all(phrases, |p| !(Metrics.has_coaching_language(p)))
		and Str.contains(tp("in_model", True, False, 3.I64), "at 3:45/km against your critical speed (CS) 4:10/km (Run fit, D′ 240 m")
		and Str.contains(tp("in_model", True, False, 3.I64), "~9:00 · on record: 3:28/km for 5:00")
		and Str.contains(tp("in_model", False, False, 3.I64), "fit quality 0.97 of 1")
		and !(Str.contains(tp("in_model", False, False, 2.I64), "fit quality"))
		and Str.contains(tp("below_cs", False, False, 3.I64), "no limit")
		and Str.contains(tp("outside_model", False, False, 3.I64), "OUTSIDE")
		and Str.contains(tp("in_model", True, True, 3.I64), "LONGER than the model predicts")
}

expect {
	seeded = { start: "seeded", seed: 48.04, first_date: "2026-10-01", opening_date: "2026-10-01", early_load: 640.0, late_load: 705.12 }
	pending = { start: "zero_pending", seed: 0.0, first_date: "2026-12-01", opening_date: "2026-12-01", early_load: 0.0, late_load: 0.0 }
	rising = { start: "zero_rising", seed: 0.0, first_date: "2026-09-01", opening_date: "2026-09-01", early_load: 100.0, late_load: 400.0 }
	unjudged = { start: "zero_unjudged", seed: 0.0, first_date: "", opening_date: "", early_load: 0.0, late_load: 0.0 }
	notes = [
		RenderFitness.warming_up_note(False, 40, seeded),
		RenderFitness.warming_up_note(True, 12, pending),
		RenderFitness.warming_up_note(True, 30, unjudged),
	]
	List.all(notes, |n| !(Metrics.has_coaching_language(n)) and !(Str.is_empty(n)))
		and RenderFitness.warming_up_note(False, 40, seeded) == "  your history starts on 2026-10-01, so fitness and fatigue start at 48.0, the average of its first four weeks"
		and RenderFitness.warming_up_note(False, 90, seeded) == ""
		and RenderFitness.warming_up_note(False, 40, rising) == ""
		and RenderFitness.warming_up_note(False, 400, unjudged) == ""
}

# a measured best with no FTP names both rules it can be missing: the two
# sessions, and a hard one among them by heart rate (ADR 0024), so an athlete
# with several easy rides is not told they have only one
expect {
	lines = RenderFitness.ftp_calibration_lines({ best_20min_w_60d: 200.0, estimated_ftp_w: 0.0, derived_ftp_w: 0.0, source: "derived", told_effort: "", told_date: "", test_kind: "none", test_date: "none", ftp_setting: { set_by: "none", indoor: 0, outdoor: 0, unknown: 0 } })
	text = Str.join_with(lines, "\n")
	Str.contains(text, "best 20-min power 200W") and Str.contains(text, "an FTP needs two sessions") and Str.contains(text, "hard by HR") and !(Str.contains(text, "one session carries"))
}

# A pace curve whose bests cover their windows carries no sentence, a swim's
# laps included; one whose 10- and 20-minute bests were read between a
# sparse recording's samples names each with the moving time it covers; one
# whose bests lie inside a swim's longer laps names each with the time its
# lap covers, and a curve holding both says each in its own clause.
expect {
	exact = [{ dur_s: 300, speed: 2.5, span_s: 300, laps: Bool.False }, { dur_s: 600, speed: 2.5, span_s: 600, laps: Bool.True }, { dur_s: 1200, speed: 2.4, span_s: 1200, laps: Bool.True }]
	long = [{ dur_s: 300, speed: 2.5, span_s: 300, laps: Bool.False }, { dur_s: 600, speed: 2.5, span_s: 607, laps: Bool.False }, { dur_s: 1200, speed: 2.4, span_s: 1206, laps: Bool.False }]
	lapped = [{ dur_s: 300, speed: 1.16, span_s: 345, laps: Bool.True }, { dur_s: 600, speed: 1.07, span_s: 1775, laps: Bool.True }, { dur_s: 1200, speed: 1.07, span_s: 1775, laps: Bool.True }]
	both = [{ dur_s: 300, speed: 1.16, span_s: 300, laps: Bool.True }, { dur_s: 600, speed: 1.1, span_s: 606, laps: Bool.False }, { dur_s: 1200, speed: 1.07, span_s: 1775, laps: Bool.True }]
	RenderFitness.span_note(exact) == ""
		and RenderFitness.span_note(long) == "Your recordings have few points, so these bests are measured over 10:07 and 20:06 of moving time rather than exactly 10 and 20 minutes."
		and RenderFitness.span_note(lapped) == "Swims record only each lap's average, so these bests are measured over 5:45, 29:35 and 29:35 of moving time rather than exactly 5, 10 and 20 minutes; the 10 and 20-minute bests both sit inside one 29:35 stretch."
		and RenderFitness.span_note(both) == "Your recordings have few points, so this best is measured over 10:06 of moving time rather than exactly 10 minutes. Swims record only each lap's average, so this best is measured over 29:35 of moving time rather than exactly 20 minutes."
		and !(Metrics.has_coaching_language(RenderFitness.span_note(long)))
		and !(Metrics.has_coaching_language(RenderFitness.span_note(lapped)))
}

# a week of unscored swims counts its sessions and reads unscored, never a
# week of 0 sessions and 0 load; a week with one scored and one unscored
# counts both and names the unscored one, and a day the same
expect {
	d = |day, n, u, tss| { day: Dates.days_to_date_str(day), sessions: n, unscored: u, imputed: 0, imputed_tss: 0.0, tss, ctl: 10.0, atl: 5.0, tsb: 5.0 }
	mon = Dates.days_from_civil(2026, 9, 28)
	days = Iter.fold((0.I64..<21).iter(), [], |acc, i| List.append(acc, if (i == 1 or i == 3) d(mon + i, 1, 1, 0.0) else if (i == 8) d(mon + i, 1, 0, 12.0) else if (i == 10) d(mon + i, 1, 1, 0.0) else d(mon + i, 0, 0, 0.0)))
	s = RenderFitness.load_screen(days, [], [])
	short = RenderFitness.load_screen([d(mon, 2, 1, 40.0)], [], [])
	Str.contains(s, "2026-09-28 │ 2        │ unscored (2)")
		and Str.contains(s, "2026-10-05 │ 2        │ 12 + 1 unscored")
		and Str.contains(s, "2026-10-12 │ 0        │ 0 ")
		and Str.contains(short, "2026-09-28 │ 40 + 1 unscored")
		and !(Str.contains(s, "estimated")) and !(Str.contains(short, "estimated"))
}

# a day and a week holding sessions the fill estimated say how much of
# their load is estimated, and the line under the table how much of the
# load shown, with what scores one once that share matters
expect {
	d = |day, i, it, tss| { day: Dates.days_to_date_str(day), sessions: i, unscored: 0, imputed: i, imputed_tss: it, tss, ctl: 10.0, atl: 5.0, tsb: 5.0 }
	mon = Dates.days_from_civil(2026, 9, 28)
	days = Iter.fold((0.I64..<21).iter(), [], |acc, i| List.append(acc, if (i == 2) d(mon + i, 2, 30.0, 30.0) else if (i == 9) d(mon + i, 1, 10.0, 60.0) else d(mon + i, 0, 0.0, 0.0)))
	s = RenderFitness.load_screen(days, ["Swim"], [])
	short = RenderFitness.load_screen([d(mon, 1, 10.0, 200.0)], ["Walk"], [])
	Str.contains(s, "2026-09-28 │ 2        │ 30, 30 of it estimated")
		and Str.contains(s, "2026-10-05 │ 1        │ 60, 10 of it estimated")
		and Str.contains(s, "\n\nestimated at your median load per hour for the sport, with no power, heart rate, rating or relative effort: 40 of the 90 load shown (44%) on 3 sessions\na rating on Strava's save screen or `stride rate <id> <1-10>` scores one from your rating; for a swim, ")
		and Str.contains(short, "2026-09-28 │ 200, 10 of it estimated")
		and Str.contains(short, "10 of the 200 load shown (5%) on 1 session\n\n→ today")
}

# zones shows the heart-rate zones in force to an athlete without an FTP, and
# tells one who never rides no ride test, while one who rides is told why
# she has no FTP and what sets one
expect {
	p = {
		ftp_w: 0.0,
		ftp_known: Bool.False,
		zones: [],
		power_reason_code: "no_sessions",
		power_reason: "no cycling session in the last 60 days (no_sessions); one 20-minute effort sets it: stride mark <id> ftp20",
		hr_zones: { set: Bool.True, z1_max: 128.0, z2_max: 146.0, z3_max: 160.0, z4_max: 172.0 },
	}
	walker = RenderFitness.zones_screen(p)
	rider = RenderFitness.zones_screen({ ..p, power_reason_code: "none_hard", power_reason: "no hard effort (none_hard); stride mark <id> ftp20" })
	Str.contains(walker, "│ Z2   │ 129-146 │") and Str.contains(walker, "│ Z5   │ 173+    │")
		and !(Str.contains(walker, "ftp20"))
		and Str.contains(rider, "(none_hard); stride mark <id> ftp20")
}

# an empty power curve names the athlete's own sports and where their speed
# is read, and a sport that records no power gets no power-meter advice
expect RenderFitness.power_absent_text(90, "", ["Walk", "Hike"], ["Walk", "Hike"]) == "no power data in this window: none of its sessions (Walk, Hike) recorded power, which a power meter, a smart trainer or an erg's monitor records; `stride pace-curve 90 <sport>` reads the speed of Walk, Hike"
	and RenderFitness.power_absent_text(90, "Walk", ["Walk"], ["Walk"]) == "walking records no power; `stride pace-curve 90 Walk` reads its speed"
	and RenderFitness.power_absent_text(90, "WeightTraining", [], []) == "strength records no power"
	and RenderFitness.power_absent_text(90, "Ride", [], []) == "no power data in this window."

# an empty speed curve says a lift records no distance, and points a ride to
# its power curve
expect RenderFitness.pace_absent_text(90, "WeightTraining", "") == "strength records no distance, so it has no speed curve"
	and RenderFitness.pace_absent_text(90, "Ride", "") == "no cycling session in the last 90 days with a distance stream, which a GPS watch, a foot pod or a speed sensor records one; `stride power-curve 90 Ride` reads its power"

# a run's 3- and 12-minute efforts count by heart rate alone: its marked
# test is a 5 km or 3 km trial, which counts as itself, so the reason
# never sends those efforts to `stride mark <id> 5k`; a walk has no test
expect {
	run = RenderFitness.fit_reason("no_hard_effort", 90, RenderFitness.fit_test_kind("Run"), 0.0, 0.0, "")
	walk = RenderFitness.fit_reason("too_few_bests", 90, RenderFitness.fit_test_kind("Walk"), 0.0, 0.0, "")
	Str.ends_with(run, "a 3-minute and a 12-minute all-out effort in one run sets one, counted by its heart rate, and a run marked as a 5K or 3K test counts as all-out at every duration (`stride mark <id> 5k`)")
		and !(Str.contains(run, "once marked as a test"))
		and Str.ends_with(walk, "a 3-minute and a 12-minute all-out effort in one session sets one, counted by its heart rate")
		and !(Str.contains(walk, "stride mark"))
		and RenderFitness.fit_test_kind("Ride") == "cp3-12" and RenderFitness.fit_test_kind("GravelRide") == "cp3-12" and RenderFitness.fit_test_kind("Hike") == ""
}

# a swim's missing critical speed names the swim protocol, never the
# 3- and 12-minute efforts of the other sports
expect Str.ends_with(RenderFitness.fit_reason("too_few_bests", 90, "css", 0.0, 0.0, ""), Sports.css_mark)
	and !(Str.contains(RenderFitness.fit_reason("too_few_bests", 90, "css", 0.0, 0.0, ""), "12-minute"))

# rows with a total distance alone are pointed at the erg's monitor
expect RenderFitness.pace_absent_text(90, "Rowing", "") == "no rowing session in the last 90 days with a distance stream, which an erg's monitor connected through the row records one; `stride power-curve 90 Rowing` reads its power"

# Every start reads as what it is, seeded or zero and why, with no advice;
# the seeded sentence labels `load`, `analyze` and `summary` while the seed
# still moves the numbers shown, and goes under a screen on its own line.
expect {
	from = |start, seed| { start, seed, first_date: "2026-10-01", opening_date: "2026-10-01", early_load: 700.0, late_load: 700.0 }
	lines = List.map(["seeded", "zero_rising", "zero_pending", "zero_unjudged"], |c| RenderFitness.start_line(from(c, if (c == "seeded") 50.0 else 0.0)))
	RenderFitness.start_line(from("seeded", 50.0)) == "at 50.0 on 2026-10-01, the average of the history's first four weeks, which carry steady load"
		and RenderFitness.start_line(from("zero_rising", 0.0)) == "at zero on 2026-10-01: the history's first four weeks ramp up from nothing or hold load in one fortnight only"
		and List.all(lines, |l| !(Str.is_empty(l)) and !(Metrics.has_coaching_language(l)))
		and RenderFitness.seeded_note(from("seeded", 50.0), 89) == "your history starts on 2026-10-01, so fitness and fatigue start at 50.0, the average of its first four weeks"
		and RenderFitness.seeded_note(from("seeded", 50.0), 90) == ""
		and RenderFitness.seeded_note(from("zero_rising", 0.0), 10) == ""
		and RenderFitness.with_note("table", "note") == "table\nnote"
		and RenderFitness.with_note("table", "") == "table"
}

# A surface labels a seeded start by its earliest day shown, counted from
# the history's first day: 88 days on is labelled, 90 is not, and a first
# day that does not read as a date is labelled rather than lost.
expect {
	from = { start: "seeded", seed: 50.0, first_date: "2026-10-01", opening_date: "2026-10-01", early_load: 700.0, late_load: 700.0 }
	undated = { start: "seeded", seed: 50.0, first_date: "", opening_date: "", early_load: 700.0, late_load: 700.0 }
	day = |s| (Dates.date_str_to_days(s)).ok_or(0)
	RenderFitness.seeded_note_on(from, day("2026-12-28")) == RenderFitness.seeded_note(from, 88)
		and !(Str.is_empty(RenderFitness.seeded_note_on(from, day("2026-12-28"))))
		and RenderFitness.seeded_note_on(from, day("2026-12-30")) == ""
		and RenderFitness.seeded_note_on(undated, 0) == RenderFitness.seeded_note(undated, 0)
		and !(Str.is_empty(RenderFitness.seeded_note_on(undated, 0)))
}

# A beginner's race distances: the ones she has run with their time, pace,
# date and the run they lie in, the others not run, and why nothing is
# predicted; an imperial athlete sees the mile in place of the kilometre
expect {
	best = |d, m, s| { distance: d, metres: m, status: if (s > 0.0) "timed" else "not_run", known: s > 0.0, secs: s, activity_id: 1, date: "2026-12-01", run_m: 6100.0, hard: Bool.False }
	block = { bests: [best("1k", 1000.0, 400.0), best("mile", 1609.344, 650.0), best("5k", 5000.0, 2000.0), best("10k", 10000.0, 0.0), best("half", 21097.5, 0.0), best("marathon", 42195.0, 0.0)], predictions: [], reason_code: "no_hard_best" }
	m = RenderFitness.races_screen(Metric, 90, block)
	i = RenderFitness.races_screen(Imperial, 90, block)
	Str.contains(m, "6:40") and Str.contains(m, "33:20") and Str.contains(m, "6.1 km") and Str.contains(m, "not run") and !(Str.contains(m, "1 mile"))
		and Str.contains(m, "no prediction: heart rate judged every run")
		and Str.contains(i, "1 mile") and !(Str.contains(i, "1 km ")) and Str.contains(i, "3.8 mi")
}

# A prediction reads as its range with the best it comes from, and the
# marathon's with its caveat; a metric athlete's only prediction being the
# mile shows no prediction line at all
expect {
	block = { bests: [], predictions: [{ distance: "marathon", metres: 42195.0, from_distance: "half", from_secs: 6000.0, fast_s: 12483.0, slow_s: 12740.0, reads_fast: Bool.True }], reason_code: "" }
	mile = { bests: [], predictions: [{ distance: "mile", metres: 1609.344, from_distance: "1k", from_secs: 300.0, fast_s: 495.0, slow_s: 501.0, reads_fast: Bool.False }], reason_code: "" }
	s = RenderFitness.races_screen(Metric, 90, block)
	Str.contains(s, "marathon: 3:28:03 to 3:32:20, from the half marathon in 1:40:00; Riegel reads the marathon fast")
		and !(Str.contains(RenderFitness.races_screen(Metric, 90, mile), "predict"))
}

# A distance without a time says why in words: a 5 km race recorded as
# 4.98 km, a 10 km whose recording jumped, a half not read yet
expect {
	entry = |d, m, status, run_m| { distance: d, metres: m, status, known: Bool.False, secs: 0.0, activity_id: 2, date: "2026-12-02", run_m, hard: Bool.False }
	block = { bests: [entry("5k", 5000.0, "short", 4980.0), entry("10k", 10000.0, "not_timed", 10100.0), entry("half", 21097.5, "not_scored", 21500.0)], predictions: [], reason_code: "no_best" }
	s = RenderFitness.races_screen(Metric, 90, block)
	Str.contains(s, "4.98 km recorded, just short") and Str.contains(s, "run, not timed") and Str.contains(s, "not scored yet")
}
