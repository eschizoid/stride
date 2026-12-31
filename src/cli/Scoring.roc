import Metrics
import Pace
import core.Sports
Scoring :: [].{
	# ── a session's load ────────────────────────────────────────────────
	# Normalized power and TSS, the load ladder and the names of its models
	# (ADR 0003), the fill and the calibration for a session without a
	# signal, an erg's pace as the watts it restates, and the bound on one
	# analyze run's rescoring. Pure: no I/O.

	# ── normalized power ────────────────────────────────────────────────
	# 30s rolling average of 1 Hz power, each mean ^4, averaged, ^0.25.

	np_window : U64
	np_window = 30

	normalized_power : List(F64) -> Try(F64, [TooShort])
	normalized_power = |watts_1s| {
		n = List.len(watts_1s)
		if n < np_window {
			Err(TooShort)
		} else {
			prefix = List.fold(watts_1s, [0.0.F64], |acc, w| List.append(acc, Metrics.last_or_zero(acc) + w))
			window_count = n - np_window + 1
			sum4 = Iter.fold(
				(0.U64..<window_count).iter(),
				0.0.F64,
				|acc, i| {
					hi = Metrics.get_or_zero(prefix, i + np_window)
					lo = Metrics.get_or_zero(prefix, i)
					window_avg = (hi - lo) / np_window.to_f64()
					acc + (window_avg * window_avg * window_avg * window_avg)
				},
			)
			Ok((sum4 / window_count.to_f64()).pow(0.25))
		}
	}

	# The config key selecting a sport's intensity MODEL (power | pace | css | hr | rpe),
	# `model_<sport>`. Orthogonal to Sports.class (which sets fallback priority) — this picks
	# which ladder rung a sport routes to. Absent -> the safe default (power if watts, else HR).
	model_key : Str -> Str
	model_key = |sport|
		"model_${Str.with_ascii_lowercased(sport)}"

	# ── training stress ─────────────────────────────────────────────────

	tss_from_power : { np : F64, ftp : F64, dur_s : F64 } -> F64
	tss_from_power = |{ np, ftp, dur_s }|
		if ftp <= 0 {
			0
		} else {
			intensity = np / ftp
			(dur_s * np * intensity) / (ftp * 3600.0) * 100.0
		}

	# hrTSS heuristic: TSS per hour spent in each HR zone.
	# Standard coaching approximations (documented, deliberately simple).
	hr_tss_per_hour : { z1 : F64, z2 : F64, z3 : F64, z4 : F64, z5 : F64 }
	hr_tss_per_hour = { z1: 30.0, z2: 55.0, z3: 70.0, z4: 80.0, z5: 100.0 }

	hr_tss : Metrics.ZoneSeconds -> F64
	hr_tss = |zs| {
		f = hr_tss_per_hour
		(zs.z1.to_f64() * f.z1 + zs.z2.to_f64() * f.z2 + zs.z3.to_f64() * f.z3 + zs.z4.to_f64() * f.z4 + zs.z5.to_f64() * f.z5) / 3600.0
	}

	# How many of the most recent ENDURANCE sessions in a row recorded no usable HR.
	# `rows` must be newest-first; the walk stops at the first session that did record it.
	#
	# Strength-like sports are FILTERED OUT rather than treated as breaks in the streak.
	# They routinely run without a strap, so counting them would inflate the number, and
	# letting them stop the walk would hide the thing worth seeing: two strapless rides in
	# a row stay a streak of two with a lifting session between them. This reports a
	# count and nothing else — what it means is the coach's call.
	hr_missing_streak : List({ sport : Str, has_hr : Bool }) -> U64
	hr_missing_streak = |rows|
		List.fold(
			List.keep_if(rows, |r| Sports.class(r.sport) == Endurance),
			{ n: 0, stopped: False },
			|acc, r|
				if acc.stopped {
					acc
				} else if r.has_hr {
					{ n: acc.n, stopped: True }
				} else {
					{ n: acc.n + 1, stopped: False }
				},
		).n

	# ── session-RPE load (Foster) ───────────────────────────────────────
	# hours × RPE × 10, so one hour at RPE 10 = 100 — TSS-commensurate BY
	# CONSTRUCTION. Raw Foster units (minutes × RPE) would be ~6x too large and
	# corrupt CTL/ATL.
	srpe_load : { rpe : F64, moving_time : I64 } -> F64
	srpe_load = |{ rpe, moving_time }|
		(moving_time.to_f64() / 3600.0) * rpe * 10.0

	# The Strava rating a metrics row reads, from the value Analyze.e_spe
	# stores: the rating in tenths times 4 plus the preference (0 none sent,
	# 1 no, 2 yes), -1 with no rating. The preference counts only beside a
	# rating.
	strava_rating : I64 -> { rpe : Try(F64, [Missing]), prefer : Bool }
	strava_rating = |code|
		if code < 0 {
			{ rpe: Err(Missing), prefer: Bool.False }
		} else {
			{ rpe: Ok(I64.to_f64(code // 4) / 10.0), prefer: code % 4 == 2 }
		}

	# ── the TSS ladder ──────────────────────────────────────────────────
	# Best-available-data fallback chain, one decision in one testable place:
	#   stream NP -> Strava weighted watts -> avg watts -> pace (rTSS, or an erg's
	#   Concept2 watts) -> zone-based hrTSS -> avg-HR classified into one zone ->
	#   session-RPE -> relative_effort -> 0 (no data). For strength-class sports the
	#   athlete's session-RPE outranks HR — it moves above BOTH HR rungs, which are
	#   one slot here (hr_zones falls back to hr_avg internally), with
	#   relative_effort last in either class. HR-based load systematically
	#   underestimates lifting: the aerobic model doesn't see bar weight.
	#   `Sports.class` decides which order applies, `Sports.speed_scores` whether
	#   the pace rung is on it at all (only running, rowing and swimming have one),
	#   and `Sports.erg_paced` whether that rung reads an erg's watts.
	# Returns the tss and the power figure used (Err NoPower if HR/RE path).
	# The highest session-wide intensity factor a real athlete can produce. FTP and
	# threshold pace are 20-minute-best-derived, hour-scale limits, so a WHOLE session
	# normalized to 1.5x threshold is not a performance — it is the tell of a broken
	# denominator: a threshold derived from a window whose only best was a stroll
	# logged as a run. Genuine all-out short sessions top out near 1.3, and a broken
	# denominator produces 4 to 7. Beyond the bound, the
	# power/pace rung refuses and the ladder falls to HR/RPE/RE — a humbler rung
	# over an invented number, the same rule ADR 0009 applies to absent data.
	max_plausible_if : F64
	max_plausible_if = 1.5

	tss_ladder :
		{
			np_stream : Try(F64, [TooShort]),
			weighted_watts : Try(F64, [Missing]),
			avg_watts : Try(F64, [Missing]),
			avg_hr : Try(F64, [Missing]),
			relative_effort : Try(F64, [Missing]),
			rpe : Try(F64, [Missing]),
			# the rating the athlete gave in Strava (its save screen's 1 to 10 slider),
			# read only when `rpe`, the rating `stride rate` stored, is Missing, and
			# whether the athlete asked Strava to score the session from its rating
			# rather than heart rate
			strava_rpe : Try(F64, [Missing]),
			prefer_rating : Bool,
			sport_type : Str,
			zones : Metrics.ZoneSeconds,
			zb : Metrics.ZoneBounds,
			ftp : F64,
			# pace rung (m/s SPEEDS, not s/km): the normalized graded pace speed (Missing
			# when there is no distance stream, or when the series is shorter than the
			# np_window — analyze falls back to a flat time+dist triple when altitude is
			# absent; only a sport Sports.speed_scores names scores by it) and the
			# sport's threshold speed (0 when none). See pace_tss / normalized_graded_pace.
			ngp : Try(F64, [Missing]),
			threshold_speed : F64,
			# an erg's pace rung (Sports.erg_paced): the normalized power of the
			# Concept2 watts its 1 Hz speed series restates (erg_watts_pairs),
			# Missing for any other sport or a series shorter than np_window
			erg_np : Try(F64, [Missing]),
			dur_s : F64,
			moving_time : I64,
			# False = Strava marked these watts ESTIMATED (no power meter). An estimate is
			# a guess dressed as a measurement — it must not outrank the honest fallback
			# rungs (pace/HR/RPE/RE), so all three power candidates are skipped.
			device_watts : Bool,
		}
		# np_source names the power rung `np` came from ("" when there is none),
		# whichever rung scored the load: a session without a usable threshold
		# still carries a measured normalized power.
		# power_if is the intensity the POWER rung actually scored with — absent
		# whenever any other rung won, so a ratio the plausibility bound refused
		# can never be published as a stored measurement beside an honest tss.
		# hr_load is the heart-rate rung's load whichever rung scored the
		# session, absent without usable heart rate: a rated lift still carries
		# the load its heart rate reads, which the calibration compares.
		-> { tss : F64, np : Try(F64, [NoPower]), np_source : Str, model : Str, power_if : Try(F64, [NoPowerIf]), hr_load : Try(F64, [NoHr]) }
	tss_ladder = |input| {
		power_rung =
			if (!input.device_watts)
				Err(NoPower)
			else
				match input.np_stream {
					Ok(np) => Ok({ w: np, m: "power_stream" })
					Err(_) =>
						match input.weighted_watts {
							Ok(w) => Ok({ w, m: "weighted_watts" })
							Err(_) =>
								match input.avg_watts {
									Ok(w) => Ok({ w, m: "avg_watts" })
									Err(_) => Err(NoPower)
								}
						}
				}

		zone_total = input.zones.z1 + input.zones.z2 + input.zones.z3 + input.zones.z4 + input.zones.z5
		# measured HR load, when there is any usable HR at all
		hr_scored =
			if zone_total > 0 {
				Ok({ t: hr_tss(input.zones), m: hr_rung_model(zone_total) })
			} else {
				# `valid_hr`, because load is the consumer that propagates furthest — into CTL,
				# ATL and every form verdict downstream. An out-of-band average would otherwise
				# score here as if it were a heart rate (250 bpm scoring far above a real 139).
				#
				# Reachable in normal operation, not only via import: a freshly listed activity
				# whose stream has not drained yet (rate limit / daily cap — doctor's undrained
				# line) has no zone seconds, so analyze takes this rung; it self-heals on the next
				# drain. `top hr` still bounds the STORED column.
				#
				# Refused means `NoHr`, not zero and not unknown: the ladder falls to its next rung
				# exactly as for a session that never carried HR, so the outcome is visible in
				# `load_model` rather than a silent number.
				match input.avg_hr {
					Ok(hr) if Metrics.valid_hr(hr) => Ok({ t: hr_tss(all_seconds_in_zone(input.moving_time, Metrics.zone_of(hr, input.zb))), m: hr_rung_model(zone_total) })
					_ => Err(NoHr)
				}
			}
		# the session's rating: the one `stride rate` stored, judgment tier, which
		# a rating in Strava never replaces, else the one the athlete gave in
		# Strava, mirror tier; `load_model` names which
		rpe_scored =
			match input.rpe {
				Ok(r) => Ok({ t: srpe_load({ rpe: r, moving_time: input.moving_time }), m: "session_rpe" })
				Err(_) =>
					match input.strava_rpe {
						Ok(r) => Ok({ t: srpe_load({ rpe: r, moving_time: input.moving_time }), m: "strava_rpe" })
						Err(_) => Err(NoRpe)
					}
			}
		re_scored =
			match input.relative_effort {
				Ok(re) => Ok({ t: re, m: "relative_effort" })
				Err(_) => Err(NoRe)
			}

		# endurance: measured beats reported (power > HR > RPE > RE), unless the
		# athlete asked Strava to score the session from its rating rather than
		# heart rate (prefer_rating), which puts the rating above heart rate
		# for that session; power and pace keep their rungs.
		# strength-like: the athlete's rating beats HR (power still wins if present —
		# a strength session with real watts is measured too).
		ordered =
			match Sports.class(input.sport_type) {
				Endurance => if (input.prefer_rating) [rpe_scored, hr_scored, re_scored] else [hr_scored, rpe_scored, re_scored]
				StrengthLike => [rpe_scored, hr_scored, re_scored]
			}
		# the HR/RPE/RE fallback ladder, used when there is no power OR no usable FTP
		fallback =
			List.fold_until(
				ordered,
				{ t: 0.0, m: "none" },
				|acc, candidate|
					match candidate {
						Ok(pair) => Break(pair)
						Err(_) => Continue(acc)
					},
			)
		# pace rung, slotting in as power -> PACE -> HR -> RPE -> RE. Scores when the
		# sport's speed may stand for its effort (Sports.speed_scores), a normalized
		# graded pace SPEED was computed (graded when altitude exists, flat otherwise),
		# a threshold speed exists, AND the implied intensity is one a human can
		# produce (max_plausible_if); otherwise falls through to HR/RPE/RE.
		# The gate keeps every sport but running, rowing and swimming off speed. A
		# strength-like session with a distance would score as a run: a generic
		# Workout whose watch kept recording covers kilometres at a walk, its
		# per-sport threshold pace derives from that same session, and the ratio
		# scores hours of walking at threshold intensity. A ride's speed follows
		# wind, grade, drafting and surface, a walk's or a hike's the ground, a ski
		# day's gravity and lifts, so each goes from power straight to HR.
		# rTSS/sTSS is IF^exp * hours * 100 with IF = ngp_speed / threshold_speed; the
		# exponent is per-sport (running 2, swimming 3 — see Sports.pace_tss_exponent).
		# An erg's pace (Sports.erg_paced) is its flywheel's power restated, so it
		# scores by the power formula instead: the normalized power of its Concept2
		# watts against the erg's one threshold, its FTP, under its own load model
		# (erg_load_model), with the power rung's plausibility bound.
		pace_or_fallback =
			if Sports.erg_paced(input.sport_type) {
				match input.erg_np {
					Ok(w) =>
						if (input.ftp > 0.0 and w / input.ftp <= max_plausible_if)
							{ t: tss_from_power({ np: w, ftp: input.ftp, dur_s: input.dur_s }), m: erg_load_model }
						else
							fallback
					Err(_) => fallback
				}
			} else {
				match input.ngp {
					Ok(ngp_speed) if Sports.speed_scores(input.sport_type) =>
						if (input.threshold_speed > 0.0 and ngp_speed / input.threshold_speed <= max_plausible_if)
							{ t: pace_tss({ ngp_speed, threshold_speed: input.threshold_speed, dur_s: input.dur_s, exponent: Sports.pace_tss_exponent(input.sport_type) }), m: "rtss" }
						else
							fallback
					_ => fallback
				}
			}
		scored =
			match power_rung {
				# power scores ONLY with a usable FTP and a plausible intensity. Without an
				# FTP (no stream to derive it — CSV imports, pre-backfill syncs), power would
				# compute TSS 0 and, by winning the ladder, BLOCK the rest — silently scoring
				# a real ride 0. An IMPLAUSIBLE intensity (np/ftp beyond max_plausible_if) is
				# the mirror failure: the FTP itself is broken, and power would win the
				# ladder with an invented number. Both fall through to pace / HR / RPE / RE.
				Ok(p) =>
					if (input.ftp > 0.0 and p.w / input.ftp <= max_plausible_if)
						{ t: tss_from_power({ np: p.w, ftp: input.ftp, dur_s: input.dur_s }), m: p.m, pif: Ok(p.w / input.ftp) }
					else
						{ t: pace_or_fallback.t, m: pace_or_fallback.m, pif: Err(NoPowerIf) }
				Err(_) => { t: pace_or_fallback.t, m: pace_or_fallback.m, pif: Err(NoPowerIf) }
			}
		{
			tss: scored.t,
			np: Try.map_ok(power_rung, |p| p.w),
			np_source: match power_rung {
				Ok(p) => p.m
				Err(_) => ""
			},
			model: scored.m,
			power_if: scored.pif,
			hr_load: match hr_scored {
				Ok(h) => Ok(h.t)
				Err(_) => Err(NoHr)
			},
		}
	}

	# The ladder for a session whose own pace population holds no threshold
	# speed while its cross population's (`cross`, above 0) does. The
	# cross-setting pace rung sits below heart rate, since the two settings
	# read pace differently and heart rate reads the session itself: a
	# session with usable heart rate scores from it, and only one without
	# falls to its pace against the other setting's threshold, labelled
	# cross_setting_load_model. Every other rung keeps its place.
	cross_setting_ladder = |input, cross| {
		own = tss_ladder({ ..input, threshold_speed: 0.0 })
		if (List.contains(hr_load_models, own.model)) own else {
			across = tss_ladder({ ..input, threshold_speed: cross })
			if (across.model == "rtss") { ..across, model: cross_setting_load_model } else across
		}
	}

	# The heart-rate rung's name for a session with `zone_seconds` of heart
	# rate attributed to zones: time in zones when there is any, else its
	# average heart rate placed in one zone.
	hr_rung_model : I64 -> Str
	hr_rung_model = |zone_seconds| if (zone_seconds > 0) "hr_zones" else "hr_avg"

	all_seconds_in_zone : I64, U8 -> Metrics.ZoneSeconds
	all_seconds_in_zone = |secs, zone| {
		zero = { z1: 0.I64, z2: 0.I64, z3: 0.I64, z4: 0.I64, z5: 0.I64 }
		match zone {
			1 => { ..zero, z1: secs }
			2 => { ..zero, z2: secs }
			3 => { ..zero, z3: secs }
			4 => { ..zero, z4: secs }
			_ => { ..zero, z5: secs }
		}
	}

	# The load_model names analyze writes, grouped three ways from one set of
	# lists. By confidence: high is measured power (power_load_models), or a
	# pace rung (pace_load_models: pace against a threshold derived from
	# measured speed, or an erg's pace scored as the Concept2 watts its
	# monitor restates from the flywheel's measured power) on a sport whose
	# pace is its effort (`confidence`); medium is heart rate on a session
	# heart rate reads (hr_rung_load_models) or a session rating; low is
	# relative effort, Strava's opaque estimate, the fill from the athlete's
	# own median for the sport (imputed_load_model), an unrated
	# strength-class session's heart rate, which reads that work low, alone
	# (hr_strength_load_model) or scaled by the athlete's own ratings
	# (calibrated_load_model), an erg row's watts scored against an FTP read
	# on another scale (erg_unverified_load_model), and a pace scored against
	# the other setting's threshold (cross_setting_load_model). By unit: the
	# power, pace and heart-rate models score in TSS (hr_load_models), and a
	# rating, relative effort, the fill, the calibration or an unverified
	# erg row scores load that is only TSS-commensurate. By source: every
	# name but the fill's reads something the session itself recorded
	# (recorded_load_models); the calibration reads the session's heart
	# rate.
	power_load_models : List(Str)
	power_load_models = ["power_stream", "weighted_watts", "avg_watts"]

	pace_load_models : List(Str)
	pace_load_models = ["rtss", erg_load_model]

	high_load_models : List(Str)
	high_load_models = List.concat(power_load_models, pace_load_models)

	# A session's confidence tier, read from its load_model and sport type
	# and never stored, since both are columns already. A pace rung is High
	# only on a sport whose pace is its effort (Sports.speed_scores: the run,
	# rowing and swim families) and Low on any other, where speed follows
	# the ground, the wind or a lift as much as the athlete. No metrics row
	# (""), "none" and a name outside every list are Unscored.
	Confidence : [High, Medium, Low, Unscored]

	confidence : Str, Str -> Confidence
	confidence = |model, sport|
		if (List.contains(power_load_models, model)) High
		else if (List.contains(pace_load_models, model)) (if (Sports.speed_scores(sport)) High else Low)
		else if (List.contains(medium_load_models, model)) Medium
		else if (List.contains(low_load_models, model)) Low
		else Unscored

	# The `source` a threshold read from a told effort carries (ADR 0032),
	# stored on a scored row in ftp_source_used and pace_source_used.
	self_reported_source : Str
	self_reported_source = "self_reported"

	# The `source` a derived threshold carries when heart rate judged none of
	# the bests it stands on and no marked test sets it
	# (Thresholds.unjudged_sql), stored where `derived` is. It scores as a
	# derived threshold does; a told effort outranks it (Told.resolve).
	unjudged_source : Str
	unjudged_source = "unjudged"

	# The sources whose threshold no hard effort of the athlete's stands
	# behind for certain: a load scored against one is told as less sure.
	soft_sources : List(Str)
	soft_sources = [self_reported_source, unjudged_source]

	# The source of the threshold a row's load was scored against: its FTP's
	# for a power rung or an erg's pace, its threshold speed's for the pace
	# rung, and "" for every rung that reads no threshold.
	threshold_source_of : Str, Str, Str -> Str
	threshold_source_of = |model, ftp_source, pace_source|
		if (List.contains(power_load_models, model) or model == erg_load_model) ftp_source
		else if (model == "rtss") pace_source
		else ""

	# A row's confidence with the source of its threshold: a load is Medium
	# where its rung alone would read High when the number it is measured
	# against is the athlete's memory, a told threshold (ADR 0032), or may be
	# their easy output, an unjudged one (ADR 0024).
	sourced_confidence : Str, Str, Str, Str -> Confidence
	sourced_confidence = |model, sport, ftp_source, pace_source|
		match confidence(model, sport) {
			High => if (List.contains(soft_sources, threshold_source_of(model, ftp_source, pace_source))) Medium else High
			other => other
		}

	# `sourced_confidence` as SQL over an activity_metrics alias `m` and an
	# activities alias `a`: 'high', 'medium', 'low' or 'none'. A missing
	# metrics row or sport type reads as `confidence` reads "". The names
	# are our own literals, so the splice is safe.
	confidence_sql : Str, Str -> Str
	confidence_sql = |m, a| {
		soft = |col| "COALESCE(${m}.${col}, '') IN (${Metrics.sql_names(soft_sources)})"
		"CASE WHEN ${m}.load_model IN (${Metrics.sql_names(power_load_models)}) THEN (CASE WHEN ${soft("ftp_source_used")} THEN 'medium' ELSE 'high' END) WHEN ${m}.load_model IN (${Metrics.sql_names(pace_load_models)}) THEN (CASE WHEN NOT ${Sports.speed_scores_sql("${a}.sport_type")} THEN 'low' WHEN (${m}.load_model = 'rtss' AND ${soft("pace_source_used")}) OR (${m}.load_model = '${erg_load_model}' AND ${soft("ftp_source_used")}) THEN 'medium' ELSE 'high' END) WHEN ${m}.load_model IN (${Metrics.sql_names(medium_load_models)}) THEN 'medium' WHEN ${m}.load_model IN (${Metrics.sql_names(low_load_models)}) THEN 'low' ELSE 'none' END"
	}

	# the tier `confidence_sql` writes for a tier
	confidence_word : Confidence -> Str
	confidence_word = |c|
		match c {
			High => "high"
			Medium => "medium"
			Low => "low"
			Unscored => "none"
		}

	# the pace rung's name for an erg scored as Concept2 watts (Sports.erg_paced)
	erg_load_model : Str
	erg_load_model = "erg_pace"

	# the label of a session scored on its pace against the threshold its
	# family sets at the other setting, its own population having none and
	# the session no usable heart rate (cross_setting_ladder: a treadmill run
	# against the road's, an open-water swim against the pool's): an
	# approximation, since the two settings read pace differently
	cross_setting_load_model : Str
	cross_setting_load_model = "rtss_cross_setting"

	# the label of an erg row scored on its own watts against an FTP read on
	# another scale, before the athlete's erg scale is known (erg_kind)
	erg_unverified_load_model : Str
	erg_unverified_load_model = "erg_unverified"

	# the heart-rate rung's names (hr_rung_model), which an endurance
	# session keeps
	hr_rung_load_models : List(Str)
	hr_rung_load_models = ["hr_zones", "hr_avg"]

	# the label of an unrated strength-class session (Sports.class) scored
	# on its heart rate alone, too few rated sessions of its family with
	# heart rate standing beside it to scale it (calibration_writes): its
	# heart-rate rung's load, read at low confidence, since heart rate has
	# no input for the load on the bar
	hr_strength_load_model : Str
	hr_strength_load_model = "hr_strength"

	# every name whose load is the session's heart-rate load as the zones
	# score it
	hr_load_models : List(Str)
	hr_load_models = List.append(hr_rung_load_models, hr_strength_load_model)

	medium_load_models : List(Str)
	medium_load_models = List.concat(hr_rung_load_models, ["session_rpe", "strava_rpe"])

	# the rungs that score a session from the athlete's own rating: the one
	# `stride rate` stored, and the one given in Strava
	rated_load_models : List(Str)
	rated_load_models = ["session_rpe", "strava_rpe"]

	imputed_load_model : Str
	imputed_load_model = "imputed"

	low_load_models : List(Str)
	low_load_models = ["relative_effort", imputed_load_model, hr_strength_load_model, calibrated_load_model, erg_unverified_load_model, cross_setting_load_model]

	recorded_load_models : List(Str)
	recorded_load_models = List.concat(List.concat(high_load_models, medium_load_models), ["relative_effort", hr_strength_load_model, calibrated_load_model, erg_unverified_load_model, cross_setting_load_model])

	tss_load_models : List(Str)
	tss_load_models = List.concat(List.append(high_load_models, cross_setting_load_model), hr_load_models)

	# Whether a session carries no load: no metrics row ("", analyze has not
	# reached it) or a ladder that found nothing to score ("none"). Its stored
	# load is then 0 and stands for no reading, so a sum of loads counts it
	# apart rather than adding its 0.
	unscored : Str -> Bool
	unscored = |load_model| load_model == "" or load_model == "none"

	# unscored as SQL over an activity_metrics alias `m`, LEFT JOINed so a
	# missing row reads unscored
	unscored_sql : Str -> Str
	unscored_sql = |m| "COALESCE(${m}.load_model, '') IN ('', 'none')"

	# the rungs a rating replaces, every one below it on the ladder: nothing,
	# the athlete's median, relative effort, and a strength session's heart
	# rate, scaled by the athlete's ratings or not
	rating_wanted_sql : Str -> Str
	rating_wanted_sql = |m| "${m}.load_model IN ('none', '${imputed_load_model}', 'relative_effort', '${hr_strength_load_model}', '${calibrated_load_model}')"

	# ── the fill: a session with no signal, at the athlete's own median ──
	# One scored session as the fill reads it: `at` is its start in seconds
	# (`dated` false when the start does not read as a time), so "before" and
	# the window are exact to the second; `moving_s` is its moving time, and
	# `load`, `model` and `np_source` are what analyze stored for it ("" when
	# no power rung read a power number).
	FillRow : { id : I64, sport : Str, at : I64, dated : Bool, moving_s : I64, load : F64, model : Str, np_source : Str }

	# the days before a session whose measured sessions its median reads
	fill_window_days : I64
	fill_window_days = 90

	# the fewest measured sessions in the window that a median is read from
	fill_min_sessions : U64
	fill_min_sessions = 5

	# A session the fill decides: the ladder found no power, heart rate,
	# rating or relative effort on it (`none` with no power number), or the
	# fill scored it before. Anything the session recorded wins the ladder,
	# so a session that gains one leaves this set when analyze rescores it.
	fill_open : FillRow -> Bool
	fill_open = |r| (r.model == "none" or r.model == imputed_load_model) and Str.is_empty(r.np_source)

	## The load of an open session (fill_open): the median load per hour of
	## the athlete's sessions of the same sport type scored by a rung that
	## read something they recorded (recorded_load_models), that started in
	## the fill_window_days before it, times its moving time. A swim, a run or
	## a row is open like any other session: its pace scores only against a
	## threshold pace, which an athlete who never swims or runs hard never
	## has, so without heart rate, a rating or relative effort the ladder
	## reads nothing else on it. Fewer than fill_min_sessions such sessions,
	## an empty sport type, an undated session or no moving time is Unfilled.
	## A filled session is never a measured one, so one fill never feeds
	## another.
	fill_load : List(FillRow), FillRow -> [Filled(F64), Unfilled]
	fill_load = |rows, s| {
		if Str.is_empty(s.sport) or s.moving_s <= 0 or !(s.dated) {
			Unfilled
		} else {
			from = s.at - fill_window_days * 86400
			rates = List.keep_oks(
				rows,
				|m|
					if m.sport == s.sport and m.dated and m.at < s.at and m.at >= from and m.moving_s > 0 and List.contains(recorded_load_models, m.model) {
						Ok(m.load * 3600.0 / (m.moving_s).to_f64())
					} else {
						Err({})
					},
			)
			if List.len(rates) < fill_min_sessions {
				Unfilled
			} else {
				Filled(Metrics.median_of(rates) * (s.moving_s).to_f64() / 3600.0)
			}
		}
	}

	## The writes that bring every open session to what the fill says of it
	## now: the filled load under imputed_load_model, or an unscored 0 under
	## `none`. A session already holding that load and model is left out, and
	## a session that is not open is never written.
	fill_writes : List(FillRow) -> List({ id : I64, load : F64, model : Str })
	fill_writes = |rows|
		List.keep_oks(
			rows,
			|r|
				if fill_open(r) {
					want =
						match fill_load(rows, r) {
							Filled(t) => { id: r.id, load: t, model: imputed_load_model }
							Unfilled => { id: r.id, load: 0.0, model: "none" }
						}
					if (want.model == r.model and (want.load - r.load).abs() < 0.000001) Err({}) else Ok(want)
				} else {
					Err({})
				},
		)

	# ── the calibration: an unrated lift's heart rate, on its rating's scale ──
	# One session as the calibration reads it: `sport` is its sport type, `at`
	# its start in seconds (`dated` false when the start does not read as a
	# time), `moving_s` its moving time, `load` and `model` what analyze
	# stored for it, and `hr_load` its heart-rate rung's load (0 without
	# usable heart rate).
	CalRow : { id : I64, sport : Str, at : I64, dated : Bool, moving_s : I64, load : F64, model : Str, hr_load : F64 }

	calibrated_load_model : Str
	calibrated_load_model = "calibrated_hr"

	# the most rated sessions with heart rate, nearest in date, that a ratio
	# is read from
	calibration_nearest : U64
	calibration_nearest = 20

	# the fewest rated sessions with heart rate that a ratio is read from
	calibration_min_sessions : U64
	calibration_min_sessions = 5

	# A session the calibration decides: a strength-class one (Sports.class)
	# with heart rate that the heart-rate rung scored, or that the
	# calibration labelled, scaled or not (hr_load_models,
	# calibrated_load_model). Such a session reaches the heart-rate rung only
	# without a rating, since the class puts session-RPE above it, so a
	# rating takes the session out of this set when analyze rescores it.
	calibration_open : CalRow -> Bool
	calibration_open = |r| Sports.class(r.sport) == StrengthLike and (List.contains(hr_load_models, r.model) or r.model == calibrated_load_model) and r.hr_load > 0.0

	## The ratio an open session's heart-rate load is scaled by: the median of
	## (session-RPE load / heart-rate load) over the calibration_nearest
	## sessions of its sport family (Sports.canonical) that the athlete rated,
	## that carry heart rate and that have a moving time, nearest to it in
	## start time, earlier or later. Of two at the same distance the earlier
	## comes first, and of two that started in the same second the lower id,
	## so the choice is the same in any order. A rated session with no moving
	## time scores no load, so it is no evidence of the ratio. Fewer than
	## calibration_min_sessions such sessions, an empty sport type or an
	## undated session is Uncalibrated. A calibrated session is never a rated
	## one, so one calibration never feeds another.
	calibration_ratio : List(CalRow), CalRow -> [Ratio(F64), Uncalibrated]
	calibration_ratio = |rows, s| {
		if Str.is_empty(s.sport) or !(s.dated) {
			Uncalibrated
		} else {
			family = Sports.canonical(s.sport)
			nearer = |a, b| a.d < b.d or (a.d == b.d and (a.at < b.at or (a.at == b.at and a.id < b.id)))
			# the nearest so far, nearest first, never longer than
			# calibration_nearest: each candidate goes in after every one
			# nearer than it
			nearest = List.fold(
				rows,
				[],
				|best, m|
					if Sports.canonical(m.sport) == family and m.dated and m.moving_s > 0 and List.contains(rated_load_models, m.model) and m.hr_load > 0.0 {
						c = { d: (m.at - s.at).abs(), at: m.at, id: m.id, k: m.load / m.hr_load }
						full = List.len(best) >= calibration_nearest
						beaten =
							match List.last(best) {
								Ok(l) => full and !(nearer(c, l))
								Err(_) => False
							}
						if beaten {
							best
						} else {
							List.take_first(List.join([List.keep_if(best, |b| nearer(b, c)), [c], List.drop_if(best, |b| nearer(b, c))]), calibration_nearest)
						}
					} else {
						best
					},
			)
			if (List.len(nearest) < calibration_min_sessions) Uncalibrated else Ratio(Metrics.median_of(List.map(nearest, |n| n.k)))
		}
	}

	## The writes that bring every open session (calibration_open) to what the
	## calibration says of it now: its heart-rate load times the ratio under
	## calibrated_load_model, or its heart-rate load under
	## hr_strength_load_model when there is no ratio. A session already
	## holding that load and model is left out, and a session that is not
	## open is never written.
	calibration_writes : List(CalRow) -> List({ id : I64, load : F64, model : Str })
	calibration_writes = |rows|
		List.keep_oks(
			rows,
			|r|
				if calibration_open(r) {
					want =
						match calibration_ratio(rows, r) {
							Ratio(k) => { id: r.id, load: r.hr_load * k, model: calibrated_load_model }
							Uncalibrated => { id: r.id, load: r.hr_load, model: hr_strength_load_model }
						}
					if (want.model == r.model and (want.load - r.load).abs() < 0.000001) Err({}) else Ok(want)
				} else {
					Err({})
				},
		)

	# three-way percentage split that ALWAYS sums to exactly 100 (largest-
	# remainder rounding) — the coverage invariant. All-zero inputs return
	# zeros; callers carry a _known flag for that case per ADR 0009.
	coverage_pcts : F64, F64, F64 -> { high_pct : I64, medium_pct : I64, low_pct : I64 }
	coverage_pcts = |hi, med, lo| {
		total = hi + med + lo
		if total <= 0.0 {
			{ high_pct: 0, medium_pct: 0, low_pct: 0 }
		} else {
			exact = [hi / total * 100.0, med / total * 100.0, lo / total * 100.0]
			# F64 has no floor method in this compiler, and round(x - 0.5) mis-floors
			# exact integers under half-to-even — correct the rounded value instead,
			# which is exact floor under ANY rounding mode
			floors = List.map(
				exact,
				|x| {
					r = (x).round_to_i64_try().ok_or(0)
					if ((r).to_f64() > x) r - 1 else r
				},
			)
			floor_sum = List.fold(floors, 0.I64, |acc, f| acc + f)
			remainder = 100 - floor_sum
			rema = List.map2(exact, floors, |x, f| x - (f).to_f64())
			# hand the leftover points to the largest fractional parts, ties by
			# position (high before medium before low) — deterministic
			order = List.sort_with(
				[0.U64, 1, 2],
				|a, b| {
					ra = List.get(rema, a) ?? 0.0
					rb = List.get(rema, b) ?? 0.0
					if (ra > rb) Before else if (ra < rb) After else if (a < b) Before else if (a > b) After else Same
				},
			)
			bump = List.take_first(order, (remainder).to_u64_wrap())
			out = List.map_with_index(floors, |f, i| f + (if (List.contains(bump, i)) 1 else 0))
			{
				high_pct: List.get(out, 0) ?? 0,
				medium_pct: List.get(out, 1) ?? 0,
				low_pct: List.get(out, 2) ?? 0,
			}
		}
	}

	# ── coverage: what share of the training carries a load ─────────────
	# Load-weighted shares cannot see an unscored session, whose load is no
	# reading, so coverage also counts sessions and moving time, unscored
	# ones included. One CoverageRow is a query's count for one family, one
	# confidence tier (confidence_sql's word) and whether the fill estimated
	# the load (imputed_load_model). An estimated session is scored, in the
	# low tier, and `estimated` counts it again on its own, as summary's
	# `imputed_sessions` beside `unscored_sessions` does.
	CoverageRow : { family : Str, tier : Str, estimated : Bool, sessions : I64, moving_time : I64 }

	Share : { sessions : I64, moving_time : I64 }

	Tally : { sessions : I64, moving_time : I64, high : Share, medium : Share, low : Share, estimated : Share, unscored : Share }

	FamilyTally : { family : Str, sessions : I64, moving_time : I64, high : Share, medium : Share, low : Share, estimated : Share, unscored : Share }

	no_share : Share
	no_share = { sessions: 0, moving_time: 0 }

	no_tally : Tally
	no_tally = { sessions: 0, moving_time: 0, high: no_share, medium: no_share, low: no_share, estimated: no_share, unscored: no_share }

	tally_row : Tally, CoverageRow -> Tally
	tally_row = |t, r| {
		plus = |a| { sessions: a.sessions + r.sessions, moving_time: a.moving_time + r.moving_time }
		base = { ..t, sessions: t.sessions + r.sessions, moving_time: t.moving_time + r.moving_time, estimated: if (r.estimated) plus(t.estimated) else t.estimated }
		if (r.tier == "high") { ..base, high: plus(t.high) }
		else if (r.tier == "medium") { ..base, medium: plus(t.medium) }
		else if (r.tier == "low") { ..base, low: plus(t.low) }
		else { ..base, unscored: plus(t.unscored) }
	}

	tally : List(CoverageRow) -> Tally
	tally = |rows| List.fold(rows, no_tally, tally_row)

	# every family's tally, the most moving time first, a tie in the order
	# the rows name them
	coverage_families : List(CoverageRow) -> List(FamilyTally)
	coverage_families = |rows| {
		names = List.fold(rows, [], |acc, r| if (List.contains(acc, r.family)) acc else List.append(acc, r.family))
		each = List.map_with_index(names, |f, i| { i, family: f, t: tally(List.keep_if(rows, |r| r.family == f)) })
		sorted = List.sort_with(
			each,
			|a, b|
				if (a.t.moving_time > b.t.moving_time) Before
				else if (a.t.moving_time < b.t.moving_time) After
				else if (a.i < b.i) Before
				else if (a.i > b.i) After
				else Same,
		)
		List.map(sorted, |e| { family: e.family, sessions: e.t.sessions, moving_time: e.t.moving_time, high: e.t.high, medium: e.t.medium, low: e.t.low, estimated: e.t.estimated, unscored: e.t.unscored })
	}

	# ── analyze's fixed point ────────────────────────────────────────────
	# How many scores one analyze run may compute before it is called a loop
	# rather than a rescore: eight per activity, plus one batch so an empty or
	# tiny history still runs a full pass. See Analyze.converge_metrics! for why
	# a converging history stays far below it.
	rescore_cap : U64 -> U64
	rescore_cap = |activities| activities * 8 + 64

	# after one pass: nothing scored is the fixed point; reaching the cap with
	# work still appearing is a run that will not settle
	converge_step : { pass : U64, total : U64, cap : U64 } -> [Settled, Again, Runaway]
	converge_step = |s|
		if s.pass == 0 {
			Settled
		} else if s.total >= s.cap {
			Runaway
		} else {
			Again
		}

	test_zb : Metrics.ZoneBounds
	test_zb = { z1_max: 123.0, z2_max: 153.0, z3_max: 168.0, z4_max: 183.0 }

	test_zeroz : Metrics.ZoneSeconds
	test_zeroz = { z1: 0, z2: 0, z3: 0, z4: 0, z5: 0 }

	ladder_base = {
		np_stream: Err(TooShort),
		weighted_watts: Err(Missing),
		avg_watts: Err(Missing),
		avg_hr: Err(Missing),
		relative_effort: Err(Missing),
		rpe: Err(Missing),
		strava_rpe: Err(Missing),
		prefer_rating: Bool.False,
		sport_type: "Ride",
		zones: test_zeroz,
		zb: test_zb,
		ftp: 200.0,
		ngp: Err(Missing),
		threshold_speed: 0.0,
		erg_np: Err(Missing),
		dur_s: 3600.0,
		moving_time: 3600,
		device_watts: True,
	}

	# Normalized Graded Pace as a SPEED (m/s): the grade-adjusted speed stream through
	# the same 30-SAMPLE-rolling / 4th-power machinery as NP. That window is 30 s only if
	# samples are ~1 Hz — the power path guarantees it via resample_1s; a caller here
	# must resample time/dist/alt to 1 Hz first (graded_speed_1s does), or a
	# variable-rate stream over-smooths NGP toward the mean. (Swim NSS: flat altitude.)
	normalized_graded_pace : List(F64), List(F64), List(F64) -> Try(F64, [TooShort])
	normalized_graded_pace = |time, dist, alt|
		normalized_power(Pace.grade_adjusted_speeds(time, dist, alt))

	# rTSS / sTSS: the power formula with speed for watts — IF = ngp_speed /
	# threshold_speed, IF^exp x hours x 100; 1 h at threshold = 100 for any exponent.
	# The exponent is per-sport (Sports.pace_tss_exponent): running resistance is near
	# linear in speed so it keeps 2 (TrainingPeaks rTSS); swimming fights drag, which
	# rises with v^3, so it uses 3 (TP sSS). Squaring a swim would under-score hard
	# sets by ~20% (at IF 1.2: 144 vs 173 per hour).
	pace_tss : { ngp_speed : F64, threshold_speed : F64, dur_s : F64, exponent : F64 } -> F64
	pace_tss = |{ ngp_speed, threshold_speed, dur_s, exponent }|
		if threshold_speed <= 0.0 {
			0.0
		} else {
			intensity = ngp_speed / threshold_speed
			(dur_s / 3600.0) * intensity.pow(exponent) * 100.0
		}

	# ── an erg's pace, read as the watts it restates ────────────────────
	# Concept2's watts calculator (concept2.com/training/watts-calculator)
	# states watts = 2.80 / pace^3 and pace = (2.80 / watts)^(1/3), pace in
	# seconds per metre, for its RowErg, SkiErg and BikeErg: the monitor
	# measures the flywheel's power and displays the split that power
	# implies. At a speed v in metres per second that is 2.80 * v^3, so an
	# erg's power and its pace are one quantity, and an erg has one
	# threshold, its FTP in watts, on the scale its measured watts read. An
	# erg of another make restates its power with another constant, so a row
	# with no watts reads its pace as Concept2 watts times the athlete's own
	# erg scale (erg_scale), and the erg's threshold pace is the pace whose
	# Concept2 watts are the FTP over that scale.
	concept2_watts : F64 -> F64
	concept2_watts = |speed| if (speed > 0.0) 2.80 * speed * speed * speed else 0.0

	# the SQL twin of concept2_watts over a speed expression; the constant is
	# our own, so the splice is safe
	concept2_watts_sql : Str -> Str
	concept2_watts_sql = |v| "(2.8 * (${v}) * (${v}) * (${v}))"

	# the speed whose Concept2 watts are `watts`, 0 for none
	concept2_speed : F64 -> F64
	concept2_speed = |watts| if (watts > 0.0) (watts / 2.80).pow(1.0 / 3.0) else 0.0

	# The fastest second an erg's speed series may hold, in metres per
	# second; a faster one is a recording fault and is dropped before its
	# speed becomes watts, as heart rate outside 35-220 bpm is (valid_hr).
	# 10 m/s is a 0:50 split and 2,800 W, faster than any stroke in the
	# fastest sprint on record (erg_record_speed), and the cube makes one
	# second past it outweigh an hour of rowing in a normalized power.
	erg_max_speed : F64
	erg_max_speed = 10.0

	# The fastest three seconds an erg's speed series may hold on average.
	# The highest erg power on record is the 1,818 W peak of Loic
	# Schalbetter's 12.1 s 100 m on a Concept2 with slides
	# (boxrox.com/?p=235528), 8.66 m/s by Concept2's formula; 9.0 m/s, 2,041 W,
	# clears it, and no three consecutive seconds of a row average more than
	# any stroke's peak. Three that do are a recording fault spreading one
	# jump of distance over a few seconds, each of them under erg_max_speed,
	# and all three are dropped. A sprint, a power ten or an interval with
	# stops between its pieces stays under it however fast it is against the
	# rowing around it.
	erg_record_speed : F64
	erg_record_speed = 9.0

	# An erg row's 1 Hz speed series as the Concept2 watts it restates, each
	# second faster than erg_max_speed dropped, and then every second of
	# three consecutive ones whose mean is faster than erg_record_speed.
	erg_watts_pairs : List({ t : I64, v : F64 }) -> List({ t : I64, v : F64 })
	erg_watts_pairs = |speed_pairs| {
		capped = List.keep_if(speed_pairs, |p| p.v <= erg_max_speed)
		at = |j|
			match List.get(capped, j) {
				Ok(p) => Ok(p)
				Err(_) => Err(Missing)
			}
		# whether the three seconds from index j on are consecutive and a fault
		fault_from = |j|
			match (at(j), at(j + 1), at(j + 2)) {
				(Ok(a), Ok(b), Ok(c)) => c.t - a.t == 2 and (a.v + b.v + c.v) / 3.0 > erg_record_speed
				_ => Bool.False
			}
		faults = List.map_with_index(capped, |_, j| fault_from(j))
		flagged = |j| (List.get(faults, j)) ?? Bool.False
		kept = List.keep_if(
			List.map_with_index(capped, |p, i| { p, i }),
			|x| !(flagged(x.i) or (x.i >= 1 and flagged(x.i - 1)) or (x.i >= 2 and flagged(x.i - 2))),
		)
		List.map(kept, |x| { t: x.p.t, v: concept2_watts(x.p.v) })
	}

	# ── the athlete's own erg scale ─────────────────────────────────────
	# One erg row that records both watts and distance, as the scale reads
	# it: `at` its start in seconds and `ratio` its measured normalized power
	# over the normalized power of the Concept2 watts its pace restates.
	ErgRatioRow : { id : I64, at : I64, ratio : F64 }

	# the rows nearest a session that its erg scale reads, and the fewest it
	# reads one from
	erg_scale_rows : U64
	erg_scale_rows = 20

	erg_scale_min : U64
	erg_scale_min = 5

	# The athlete's erg scale at a time: the median ratio of the erg_scale_rows
	# rows with both watts and distance nearest it in start time, earlier or
	# later, the earlier and then the lower id first at an equal distance,
	# when at least erg_scale_min exist. With fewer, the scale is not known,
	# and every erg row with a distance stream scores on the Concept2 watts
	# its pace restates, measured or not, so one scale holds. `rows` come in
	# ascending start time, then id (Db.erg_ratio_rows!): the nearest are
	# found from where the time falls, among the erg_scale_rows on either
	# side of it, so no row's lookup sorts the history.
	erg_scale : List(ErgRatioRow), I64 -> Try(F64, [TooFew])
	erg_scale = |rows, at| {
		k = first_at_or_after(rows, at, 0, List.len(rows))
		from = if (k > erg_scale_rows) k - erg_scale_rows else 0
		around = List.sublist(rows, { start: from, len: k - from + erg_scale_rows })
		ordered = List.sort_with(
			around,
			|a, b| {
				da = (a.at - at).abs()
				db = (b.at - at).abs()
				if (da < db) Before
				else if (da > db) After
				else if (a.at < b.at) Before
				else if (a.at > b.at) After
				else if (a.id < b.id) Before
				else if (a.id > b.id) After
				else Same
			},
		)
		near = List.take_first(ordered, erg_scale_rows)
		if (List.len(near) < erg_scale_min) Err(TooFew) else Ok(Metrics.median_of(List.map(near, |r| r.ratio)))
	}

	# the index of the first of `rows` (ascending start time) starting at or
	# after `at` within [lo, hi), hi when none does
	first_at_or_after : List(ErgRatioRow), I64, U64, U64 -> U64
	first_at_or_after = |rows, at, lo, hi|
		if lo >= hi {
			lo
		} else {
			mid = lo + (hi - lo) // 2
			match List.get(rows, mid) {
				Ok(r) if r.at < at => first_at_or_after(rows, at, mid + 1, hi)
				_ => first_at_or_after(rows, at, lo, mid)
			}
		}

	# How an erg row (Sports.erg_paced, not on the water) reads its watts.
	# Once the athlete's scale is known (erg_scale), a row with measured watts
	# scores on them and a row with a speed series and no watts reads its pace
	# as Concept2 watts times the scale. While it is not known, the FTP is
	# derived from one kind of row so that it reads one scale: the rows with
	# a speed series when any exist (every erg row with distance then reads
	# its pace as Concept2 watts, measured watts or not), else the rows with
	# watts alone. A row of the other kind, watts and no speed series while
	# rows with one exist, still scores on its watts against that FTP, sets
	# no power best, and is labelled unverified (erg_unverified_load_model).
	ErgKind : [Measured, Formula, Scaled, Unverified]

	erg_kind : { has_watts : Bool, has_speed : Bool, scale_known : Bool, speed_rows : Bool } -> ErgKind
	erg_kind = |r|
		if r.scale_known {
			if (r.has_watts or !r.has_speed) Measured else Scaled
		} else if r.has_speed {
			Formula
		} else if r.speed_rows {
			Unverified
		} else {
			Measured
		}

	# the scale an erg row is scored with and stores: erg_scale at its start,
	# 0 for none (a row whose start does not read as a time, or too few rows
	# to read one from)
	erg_scale_at : List(ErgRatioRow), I64 -> F64
	erg_scale_at = |rows, at| if (at == 0) 0.0 else (erg_scale(rows, at) ?? 0.0)

	# The intensity factor a steady speed carries against a sport's threshold
	# speed: the ratio of their Concept2 watts for an erg-paced sport, the
	# speed ratio for every other. 0 without a threshold.
	pace_intensity : Str, F64, F64 -> F64
	pace_intensity = |sport, speed, threshold|
		if threshold <= 0.0 {
			0.0
		} else {
			r = speed / threshold
			if (Sports.erg_paced(sport)) r * r * r else r
		}

	# The load of a steady speed held for dur_s against a sport's threshold
	# speed, as the pace rung scores it: an erg-paced sport's by the power
	# formula on the Concept2 watts of both (the threshold's being the FTP),
	# every other sport's by its pace exponent.
	steady_pace_load : Str, F64, F64, F64 -> F64
	steady_pace_load = |sport, speed, threshold, dur_s|
		if (Sports.erg_paced(sport))
			tss_from_power({ np: concept2_watts(speed), ftp: concept2_watts(threshold), dur_s })
		else
			pace_tss({ ngp_speed: speed, threshold_speed: threshold, dur_s, exponent: Sports.pace_tss_exponent(sport) })

	# The signal a session's intensity split reads: the one its load was
	# scored from. A session scored from an erg's pace (erg_load_model)
	# splits on its Concept2 watts, a measured power stream on its watts, a
	# pool swim with laps on its laps, an erg row without watts on its
	# Concept2 watts, and any other session on its speed. Each power-like
	# signal is split against the FTP in force.
	split_source : { model : Str, measured_watts : Bool, erg : Bool, laps : Bool } -> [ErgWatts, Watts, Laps, Speed]
	split_source = |s|
		if (s.model == erg_load_model) ErgWatts
		else if (s.measured_watts) Watts
		else if (s.laps) Laps
		else if (s.erg) ErgWatts
		else Speed

	# ── each load rung against power or pace ────────────────────────────
	# A session scored on power or pace (Scoring.high_load_models) often
	# carries other signals the ladder passed over: a heart rate, Strava's
	# relative effort, a rating. Each rung's load on the same sessions,
	# summed and divided by their power or pace load, says how that rung
	# reads the athlete's effort against the measured one, the load it would
	# give a session that carries only that signal. A ratio is read per sport
	# family, from its sessions that carry both, and only from
	# rung_min_sessions of them or more. A session filled from the athlete's
	# median (Scoring.imputed_load_model) is scored on no signal, so it is
	# never among them.

	# One session scored on power or pace: its family, that load, and each
	# other rung's load on it, Missing when the session does not carry the
	# rung's signal: the heart-rate rung's load as analyze stored it, Strava's
	# relative effort, and its rating's session-RPE load (Scoring.srpe_load).
	RungSession : { family : Str, reference : F64, hr : Try(F64, [Missing]), relative_effort : Try(F64, [Missing]), rating : Try(F64, [Missing]) }

	# One rung in one family: the sessions carrying both, their summed load on
	# the rung and on power or pace, and the ratio of the two, `known` only
	# from rung_min_sessions sessions or more (`reason_code`
	# `too_few_sessions` otherwise, and the ratio 0).
	RungRatio : { rung : Str, sessions : I64, known : Bool, ratio : F64, load : F64, reference_load : F64, reason_code : Str }

	# A family's sessions scored on power or pace, and each rung against them.
	RungFamily : { family : Str, sessions : I64, rungs : List(RungRatio) }

	# Every family's rungs, with the sessions scored on power or pace, those
	# of them carrying at least one other rung's signal, and whether any
	# ratio is known; with none known, too few sessions carry two signals.
	RungRatios : { min_sessions : I64, sessions : I64, two_signal_sessions : I64, known : Bool, families : List(RungFamily) }

	# the fewest sessions carrying both signals a ratio is read from
	rung_min_sessions : I64
	rung_min_sessions = 10

	rung_ratio : Str, List({ reference : F64, other : Try(F64, [Missing]) }) -> RungRatio
	rung_ratio = |rung, pairs| {
		both = List.keep_oks(pairs, |p| Try.map_ok(p.other, |o| { reference: p.reference, other: o }))
		n = List.len(both).to_i64_wrap()
		load = List.fold(both, 0.0, |s, p| s + p.other)
		reference_load = List.fold(both, 0.0, |s, p| s + p.reference)
		known = n >= rung_min_sessions and reference_load > 0.0
		{ rung, sessions: n, known, ratio: if (known) load / reference_load else 0.0, load, reference_load, reason_code: if (known) "" else "too_few_sessions" }
	}

	rung_family : Str, List(RungSession) -> RungFamily
	rung_family = |family, rows| {
		of = |rung, pick| rung_ratio(rung, List.map(rows, |r| { reference: r.reference, other: pick(r) }))
		{
			family,
			sessions: List.len(rows).to_i64_wrap(),
			rungs: [of("heart_rate", |r| r.hr), of("relative_effort", |r| r.relative_effort), of("rating", |r| r.rating)],
		}
	}

	# the families in the order of their sessions scored on power or pace,
	# most first, a tie in the order the rows name them
	rung_ratios : List(RungSession) -> RungRatios
	rung_ratios = |rows| {
		names = List.fold(rows, [], |acc, r| if (List.contains(acc, r.family)) acc else List.append(acc, r.family))
		families = List.map_with_index(names, |f, i| { i, fam: rung_family(f, List.keep_if(rows, |r| r.family == f)) })
		ordered = List.map(List.sort_with(families, |a, b| if (a.fam.sessions > b.fam.sessions) Before else if (a.fam.sessions < b.fam.sessions) After else if (a.i < b.i) Before else if (a.i > b.i) After else Same), |e| e.fam)
		two = List.keep_if(rows, |r| r.hr.is_ok() or r.relative_effort.is_ok() or r.rating.is_ok())
		{
			min_sessions: rung_min_sessions,
			sessions: List.len(rows).to_i64_wrap(),
			two_signal_sessions: List.len(two).to_i64_wrap(),
			known: List.any(ordered, |f| List.any(f.rungs, |r| r.known)),
			families: ordered,
		}
	}
}

# ── tests ───────────────────────────────────────────────────────────

# swim TSS cubes the speed ratio (drag), running squares it. At IF 1.2 for one hour that is
# 173 vs 144 — the square under-scores hard swim sets by ~20%.
expect {
	swim = Scoring.pace_tss({ ngp_speed: 1.2, threshold_speed: 1.0, dur_s: 3600.0, exponent: Sports.pace_tss_exponent("Swim") })
	run = Scoring.pace_tss({ ngp_speed: 1.2, threshold_speed: 1.0, dur_s: 3600.0, exponent: Sports.pace_tss_exponent("Run") })
	(swim - 172.8).abs() < 0.01 and (run - 144.0).abs() < 0.01
}

# at threshold both are 100 regardless of exponent — the curves only diverge off threshold
expect {
	swim = Scoring.pace_tss({ ngp_speed: 1.0, threshold_speed: 1.0, dur_s: 3600.0, exponent: 3.0 })
	(swim - 100.0).abs() < 0.001
}

# hrTSS per-hour weights follow Friel: 30 / 55 / 70 / 80 / 100. One hour in each zone,
# one zone at a time, so every weight is pinned and not only Z2's.
expect {
	hour = |z| Scoring.hr_tss(z)
	zero = { z1: 0, z2: 0, z3: 0, z4: 0, z5: 0 }
	(hour({ ..zero, z1: 3600 }) - 30.0).abs() < 0.001
		and (hour({ ..zero, z2: 3600 }) - 55.0).abs() < 0.001
		and (hour({ ..zero, z3: 3600 }) - 70.0).abs() < 0.001
		and (hour({ ..zero, z4: 3600 }) - 80.0).abs() < 0.001
		and (hour({ ..zero, z5: 3600 }) - 100.0).abs() < 0.001
}

# NP of constant power == that power
expect
	match Scoring.normalized_power(List.repeat(200.0, 3600)) {
		Ok(np) => (np - 200.0).abs() < 0.001
		Err(_) => False
	}

# NP requires at least 30 samples
expect Scoring.normalized_power(List.repeat(200.0, 10)).is_err()

# riding exactly at FTP for one hour == 100 TSS
expect {
	tss = Scoring.tss_from_power({ np: 190.0, ftp: 190.0, dur_s: 3600.0 })
	(tss - 100.0).abs() < 0.001
}

# half an hour at FTP == 50 TSS
expect {
	tss = Scoring.tss_from_power({ np: 190.0, ftp: 190.0, dur_s: 1800.0 })
	(tss - 50.0).abs() < 0.001
}

# TSS is quadratic in IF — pin it AWAY from IF == 1, where the `intensity` factor is a
# no-op and a formula missing it entirely would still pass the two tests above.
# 1 h at IF 0.8 -> 0.8^2 * 100 = 64.
expect {
	tss = Scoring.tss_from_power({ np: 152.0, ftp: 190.0, dur_s: 3600.0 })
	(tss - 64.0).abs() < 0.001
}

# 1 h at IF 1.1 -> 1.1^2 * 100 = 121. Above threshold, so it also pins that nothing clamps.
expect {
	tss = Scoring.tss_from_power({ np: 209.0, ftp: 190.0, dur_s: 3600.0 })
	(tss - 121.0).abs() < 0.001
}

# NP must 4th-power the 30-sample ROLLING MEANS, not the raw samples. Constant power
# can't tell those apart (both return the input), so use a step: 30 s @ 100 W then
# 30 s @ 300 W. The 31 rolling means ramp 100 -> 300 linearly, giving NP ~= 222;
# 4th-powering the raw samples instead — the classic NP bug — gives ~253. Only the
# correct implementation lands in this band.
expect {
	step = List.concat(List.repeat(100.0, 30), List.repeat(300.0, 30))
	match Scoring.normalized_power(step) {
		Ok(np) => np > 210.0 and np < 235.0
		Err(_) => False
	}
}

# ...and NP must exceed the plain average (200 W here) for any varying input — the
# whole point of the metric.
expect {
	step = List.concat(List.repeat(100.0, 30), List.repeat(300.0, 30))
	match Scoring.normalized_power(step) {
		Ok(np) => np > 200.0
		Err(_) => False
	}
}

# an hour fully in Z2 == 55 hrTSS
expect {
	tss = Scoring.hr_tss({ z1: 0, z2: 3600, z3: 0, z4: 0, z5: 0 })
	(tss - 55.0).abs() < 0.001
}

# ── tss_ladder tests ────────────────────────────────────────────────

# stream NP wins even when weighted watts disagree
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, np_stream: Ok(200.0), weighted_watts: Ok(300.0) })
	(r.tss - 100.0).abs() < 0.001
}

# weighted watts is the second rung
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, weighted_watts: Ok(200.0) })
	(r.tss - 100.0).abs() < 0.001
}

# avg watts is the third rung
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, avg_watts: Ok(200.0) })
	(r.tss - 100.0).abs() < 0.001
}

# power present but NO usable FTP (streamless import / pre-backfill sync): power must NOT
# win with TSS 0 — it falls through to HR (here avg_hr 150 -> 55 hrTSS, model hr_avg)
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, weighted_watts: Ok(190.0), avg_hr: Ok(150.0), ftp: 0.0 })
	(r.tss - 55.0).abs() < 0.001 and r.model == "hr_avg"
}

# ...and an IMPOSSIBLE average does not reach that rung, which scores LOAD from a
# summary average when no zone seconds exist. Refused means the ladder falls to its
# NEXT rung, visible in `load_model`.
expect {
	hi = Scoring.tss_ladder({ ..Scoring.ladder_base, avg_hr: Ok(250.0), rpe: Ok(7.0) })
	lo = Scoring.tss_ladder({ ..Scoring.ladder_base, avg_hr: Ok(18.0), rpe: Ok(7.0) })
	# Names the rung that DOES answer, and its number. `!= "hr_avg"` is absence-only: a
	# refused HR scoring 0 with model "none", which WINS and blocks the rpe rung, would
	# satisfy it. The point is which rung answers, so say which.
	hi.model == "session_rpe" and lo.model == "session_rpe"
		and (hi.tss - 70.0).abs() < 0.001
		and (lo.tss - 70.0).abs() < 0.001
}

# the bound is INCLUSIVE at both ends here, the same as everywhere else it is applied —
# 35 and 220 still score through the HR rung
expect {
	lo_edge = Scoring.tss_ladder({ ..Scoring.ladder_base, avg_hr: Ok(35.0) })
	hi_edge = Scoring.tss_ladder({ ..Scoring.ladder_base, avg_hr: Ok(220.0) })
	lo_edge.model == "hr_avg" and hi_edge.model == "hr_avg"
}

# power present, no FTP, no HR: honest zero (not a fabricated power-0), model "none"
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, weighted_watts: Ok(190.0), ftp: 0.0 })
	r.tss.abs() < 0.001 and r.model == "none"
}

# estimated watts: device_watts=False skips ALL power rungs — a 120-min meterless
# ride with estimated avg 85 W must not score IF 0.35 / TSS 24 when honest rungs exist.
# Here avg_hr 150 scores instead (55 hrTSS), exactly as if no watts were reported.
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, device_watts: False, np_stream: Ok(85.0), weighted_watts: Ok(85.0), avg_watts: Ok(85.0), avg_hr: Ok(150.0) })
	(r.tss - 55.0).abs() < 0.001 and r.model == "hr_avg"
}

# estimated watts with NO fallback data at all: honest zero, never a fabricated power score
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, device_watts: False, avg_watts: Ok(85.0) })
	r.tss.abs() < 0.001 and r.model == "none"
}

# pace rung: an NGP speed + a threshold speed, no power -> rTSS (IF^exp * hours * 100)
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Run", ngp: Ok(3.0), threshold_speed: 3.0 })
	(r.tss - 100.0).abs() < 0.001 and r.model == "rtss"
}

# power still beats pace (the ladder is power -> pace -> HR -> ...)
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Run", weighted_watts: Ok(200.0), ngp: Ok(3.5), threshold_speed: 3.0 })
	r.model == "weighted_watts"
}

# pace beats HR when there is no usable power
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Run", ngp: Ok(3.0), threshold_speed: 3.0, zones: { ..Scoring.test_zeroz, z2: 3600 } })
	r.model == "rtss"
}

# an NGP with no threshold speed does NOT fire pace — falls through to HR
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Run", ngp: Ok(3.0), threshold_speed: 0.0, zones: { ..Scoring.test_zeroz, z2: 3600 } })
	(r.tss - 55.0).abs() < 0.001 and r.model == "hr_zones"
}

# no power: an hour of Z2 HR time -> 55 hrTSS, np reports NoPower
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, zones: { ..Scoring.test_zeroz, z2: 3600 } })
	(r.tss - 55.0).abs() < 0.001 and r.np.is_err()
}

# a threshold anchored by a stroll makes a real run's implied IF 7 — the
# pace rung refuses and the hour of Z2 HR scores instead, 55 not ~4900
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Run", ngp: Ok(4.0), threshold_speed: 0.57, zones: { ..Scoring.test_zeroz, z2: 3600 } })
	(r.tss - 55.0).abs() < 0.001 and r.model == "hr_zones"
}

# the plausibility bound from both sides: exactly max_plausible_if still scores
# the pace rung, a hair beyond refuses it
expect {
	at = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Run", ngp: Ok(1.5), threshold_speed: 1.0, zones: { ..Scoring.test_zeroz, z2: 3600 } })
	over = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Run", ngp: Ok(1.51), threshold_speed: 1.0, zones: { ..Scoring.test_zeroz, z2: 3600 } })
	at.model == "rtss" and over.model == "hr_zones"
}

# the power mirror: np/ftp beyond the bound refuses the power rung the same way
# (a broken FTP from a sparse window), while a hard-but-human 1.45 still scores
expect {
	over = Scoring.tss_ladder({ ..Scoring.ladder_base, weighted_watts: Ok(400.0), zones: { ..Scoring.test_zeroz, z2: 3600 } })
	hard = Scoring.tss_ladder({ ..Scoring.ladder_base, weighted_watts: Ok(290.0), zones: { ..Scoring.test_zeroz, z2: 3600 } })
	over.model == "hr_zones" and hard.model == "weighted_watts"
		# the refused ratio must not surface as an intensity either - power_if
		# follows the rung, so only the scored 1.45 exists as a measurement
		and over.power_if.is_err()
		and (
			match hard.power_if {
				Ok(v) => (v - 1.45).abs() < 0.001
				Err(_) => Bool.False
			}
		)
}

# an implausible power intensity falls THROUGH the pace rung, not past it: with a
# sane pace beside the broken FTP, pace scores rather than HR
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Run", weighted_watts: Ok(400.0), ngp: Ok(3.0), threshold_speed: 3.0, zones: { ..Scoring.test_zeroz, z2: 3600 } })
	r.model == "rtss"
}

# no power, no zone seconds: avg HR classifies the whole session (150 -> Z2)
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, avg_hr: Ok(150.0) })
	(r.tss - 55.0).abs() < 0.001
}

# last data rung: relative_effort passes through
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, relative_effort: Ok(42.0) })
	(r.tss - 42.0).abs() < 0.001
}

# nothing at all -> honest zero, model "none"
expect {
	r = Scoring.tss_ladder(Scoring.ladder_base)
	r.tss.abs() < 0.001 and r.np.is_err() and r.model == "none"
}

# provenance: each rung reports which model scored it
expect {
	a = Scoring.tss_ladder({ ..Scoring.ladder_base, np_stream: Ok(200.0) })
	b = Scoring.tss_ladder({ ..Scoring.ladder_base, zones: { ..Scoring.test_zeroz, z2: 3600 } })
	c = Scoring.tss_ladder({ ..Scoring.ladder_base, relative_effort: Ok(42.0) })
	a.model == "power_stream" and b.model == "hr_zones" and c.model == "relative_effort"
}

# a power session whose family has no threshold scores its load by heart rate, and
# still names the power rung its normalized power came from: the EF lens reads the
# power number's source, not the rung that scored the load
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, np_stream: Ok(200.0), ftp: 0.0, zones: { ..Scoring.test_zeroz, z2: 3600 } })
	bare = Scoring.tss_ladder(Scoring.ladder_base)
	r.model == "hr_zones" and r.np_source == "power_stream" and r.power_if.is_err() and bare.np_source == ""
}

# sRPE: 45min at RPE 7 -> 52.5 (hours x RPE x 10, TSS-commensurate)
expect (Scoring.srpe_load({ rpe: 7.0, moving_time: 2700 }) - 52.5).abs() < 0.001

# ENDURANCE ride with HR AND rpe: measured HR wins over reported RPE
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, zones: { ..Scoring.test_zeroz, z2: 3600 }, rpe: Ok(9.0) })
	r.model == "hr_zones" and (r.tss - 55.0).abs() < 0.001
}

# STRENGTH session with junk-free HR AND rpe: the athlete's rating wins
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Workout", zones: { ..Scoring.test_zeroz, z2: 3600 }, rpe: Ok(7.0), moving_time: 2700 })
	r.model == "session_rpe" and (r.tss - 52.5).abs() < 0.001
}

# strength WITHOUT a rating still falls back to HR (never zero when data exists)
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Workout", zones: { ..Scoring.test_zeroz, z2: 3600 } })
	r.model == "hr_zones"
}

expect Sports.class("Ride") == Endurance and Sports.class("WeightTraining") == StrengthLike and Sports.class("Workout") == StrengthLike
expect Scoring.model_key("Run") == "model_run"
expect Scoring.model_key("TrailRun") == "model_trailrun"

# ── hr_missing_streak: newest-first walk, endurance only ──
expect Scoring.hr_missing_streak([]) == 0
# two strapless rides in a row
expect Scoring.hr_missing_streak([{ sport: "Ride", has_hr: False }, { sport: "Ride", has_hr: False }, { sport: "Ride", has_hr: True }]) == 2
# the most recent session recorded HR, so there is no streak at all
expect Scoring.hr_missing_streak([{ sport: "Ride", has_hr: True }, { sport: "Ride", has_hr: False }]) == 0
# a strength session between two strapless rides neither counts nor resets: lifting
# without a strap is normal, and letting it stop the walk would hide the real gap
expect Scoring.hr_missing_streak([{ sport: "Ride", has_hr: False }, { sport: "WeightTraining", has_hr: False }, { sport: "Ride", has_hr: False }, { sport: "Ride", has_hr: True }]) == 2
# ...and a strength session WITH hr still does not stop it, for the same reason
expect Scoring.hr_missing_streak([{ sport: "Ride", has_hr: False }, { sport: "Yoga", has_hr: True }, { sport: "Ride", has_hr: False }]) == 2
# nothing but strength sessions: no endurance history to judge, so no streak
expect Scoring.hr_missing_streak([{ sport: "WeightTraining", has_hr: False }, { sport: "Yoga", has_hr: False }]) == 0

# NGP of a constant-speed flat run equals that speed (>=30 steps fills the NP window)
expect
	match Scoring.normalized_graded_pace(
		List.fold(List.repeat(1.0, 40), [0.0], |acc, v| List.append(acc, List.last(acc).ok_or(0.0) + v)),
		List.fold(List.repeat(4.0, 40), [0.0], |acc, v| List.append(acc, List.last(acc).ok_or(0.0) + v)),
		List.repeat(0.0, 41),
	) {
		Ok(ngp) => (ngp - 4.0).abs() < 0.001
		Err(_) => False
	}

# rTSS commensurability: NGP == threshold => IF 1 => 1 h => 100 TSS
expect (Scoring.pace_tss({ ngp_speed: 3.5, threshold_speed: 3.5, dur_s: 3600.0, exponent: 2.0 }) - 100.0).abs() < 0.001
# faster than threshold scores MORE, not less — the IF direction is the whole point
expect Scoring.pace_tss({ ngp_speed: 4.0, threshold_speed: 3.5, dur_s: 3600.0, exponent: 2.0 }) > 100.0
# swim sTSS uses the same function (normalized swim speed vs CSS, no grade term)
expect Scoring.pace_tss({ ngp_speed: 1.4, threshold_speed: 1.25, dur_s: 3600.0, exponent: 3.0 }) > 100.0

# normalization actually normalizes: a varying run (30 s @ 6 m/s + 30 s @ 2 m/s, mean 4)
# gives NGP ABOVE the mean, since the 4th-power weighting favors the fast segment
expect
	match Scoring.normalized_graded_pace(
		List.fold(List.repeat(1.0, 60), [0.0], |acc, v| List.append(acc, List.last(acc).ok_or(0.0) + v)),
		List.fold(List.concat(List.repeat(6.0, 30), List.repeat(2.0, 30)), [0.0], |acc, v| List.append(acc, List.last(acc).ok_or(0.0) + v)),
		List.repeat(0.0, 61),
	) {
		Ok(ngp) => ngp > 4.0
		Err(_) => False
	}

# short / empty streams surface TooShort / [] cleanly, no crash
expect Scoring.normalized_graded_pace([0.0, 1.0], [0.0, 3.0], [0.0, 0.0]).is_err()

# graded_speed_1s on a COARSE recording (5 s interval, still 4 m/s). Distance is
# cumulative, so forward-HOLDING it and then differencing would give four 0 m/s samples
# and one 20 m/s spike per interval — 5x the truth, raised to the 4th power by NGP.
# Linear interpolation keeps every sample at ~4; a gapless 1 Hz fixture cannot see this.
expect {
	ramp = |n, step| List.map_with_index(List.repeat(0.0, n), |_, i| (i).to_f64() * step)
	gas = Pace.graded_speed_1s(ramp(25, 5.0), ramp(25, 20.0), List.repeat(0.0, 25))
	all_sane = List.all(gas, |p| p.v > 3.5 and p.v < 4.5)
	ngp_ok = match Scoring.normalized_power(List.map(gas, |p| p.v)) {
		Ok(v) => (v - 4.0).abs() < 0.5
		Err(_) => 1 == 0
	}
	all_sane and ngp_ok
}

# ── coverage split: sums to exactly 100 under every rounding shape —
# thirds, halves, tiny slivers, single-tier, and the all-zero honest case
expect {
	sum_of = |c| c.high_pct + c.medium_pct + c.low_pct
	thirds = Scoring.coverage_pcts(1.0, 1.0, 1.0)
	halves = Scoring.coverage_pcts(50.0, 50.0, 0.0)
	sliver = Scoring.coverage_pcts(99.9, 0.05, 0.05)
	lone = Scoring.coverage_pcts(0.0, 0.0, 42.0)
	zero = Scoring.coverage_pcts(0.0, 0.0, 0.0)
	sum_of(thirds) == 100 and sum_of(halves) == 100 and sum_of(sliver) == 100
		and thirds.high_pct == 34 and thirds.medium_pct == 33 and thirds.low_pct == 33
		and halves.high_pct == 50 and halves.medium_pct == 50
		and lone.low_pct == 100 and sum_of(lone) == 100
		and sum_of(zero) == 0
}

# the pace rung is for endurance-class sports only: a strength-like session with
# a distance (a Workout whose watch kept recording a walk) has an NGP speed and a
# per-sport threshold derived from itself, and without the gate that pair scores
# hours at threshold intensity. It falls through to the HR/RPE/RE ladder; below
# is the reported row at its real moving time and heart rate.
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Workout", ngp: Ok(1.36), threshold_speed: 1.33, dur_s: 16998.0, moving_time: 16998, avg_hr: Ok(101.6) })
	r.model == "hr_avg" and (r.tss - 141.65).abs() < 0.05
}
expect {
	r = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Run", ngp: Ok(3.0), threshold_speed: 3.0 })
	r.model == "rtss"
}

# A ride never scores on speed. Every cycling type, holding an NGP speed and a
# threshold speed that would score a run at threshold, takes the rung below
# power: an hour of Z2 heart rate scores 55 hrTSS, an average heart rate alone
# its zone's rate, estimated watts change nothing, and the same inputs on a run
# still score rTSS.
expect {
	by_zones = |s| Scoring.tss_ladder({ ..Scoring.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, zones: { ..Scoring.test_zeroz, z2: 3600 } })
	by_avg = |s| Scoring.tss_ladder({ ..Scoring.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, avg_hr: Ok(150.0) })
	estimated = |s| Scoring.tss_ladder({ ..Scoring.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, device_watts: False, avg_watts: Ok(120.0), zones: { ..Scoring.test_zeroz, z2: 3600 } })
	List.all(
		Sports.cycling_types,
		|s|
			by_zones(s).model == "hr_zones" and (by_zones(s).tss - 55.0).abs() < 0.001
				and by_avg(s).model == "hr_avg" and (by_avg(s).tss - 55.0).abs() < 0.001
				and estimated(s).model == "hr_zones",
	)
		and Scoring.tss_ladder({ ..Scoring.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: "Run", zones: { ..Scoring.test_zeroz, z2: 3600 } }).model == "rtss"
}

# a ride with neither power nor heart rate falls to the athlete's rating, then
# to Strava's relative effort, and with neither to an unscored 0, never to speed
expect {
	rated = |s| Scoring.tss_ladder({ ..Scoring.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, rpe: Ok(6.0), relative_effort: Ok(40.0) })
	re_only = |s| Scoring.tss_ladder({ ..Scoring.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, relative_effort: Ok(40.0) })
	bare = |s| Scoring.tss_ladder({ ..Scoring.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s })
	List.all(
		Sports.cycling_types,
		|s|
			rated(s).model == "session_rpe" and (rated(s).tss - 60.0).abs() < 0.001
				and re_only(s).model == "relative_effort" and (re_only(s).tss - 40.0).abs() < 0.001
				and bare(s).model == "none" and bare(s).tss.abs() < 0.001,
	)
}

# a ride's measured power still scores first; a power ride with no FTP yet (an
# athlete's first rides) or an implausible one falls past speed to heart rate
expect {
	List.all(
		Sports.cycling_types,
		|s|
			Scoring.tss_ladder({ ..Scoring.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, zones: { ..Scoring.test_zeroz, z2: 3600 }, weighted_watts: Ok(200.0) }).model == "weighted_watts"
				and Scoring.tss_ladder({ ..Scoring.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, zones: { ..Scoring.test_zeroz, z2: 3600 }, weighted_watts: Ok(200.0), ftp: 0.0 }).model == "hr_zones"
				and Scoring.tss_ladder({ ..Scoring.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, zones: { ..Scoring.test_zeroz, z2: 3600 }, weighted_watts: Ok(400.0) }).model == "hr_zones",
	)
}

# A walk, a hike, a ski day and a sport type no table names never score on
# speed. Each holds an NGP speed and a threshold speed that would score a run
# at threshold and has no heart rate: with nothing else it is unscored at 0,
# with a rating it scores session-RPE, with relative effort that, and with
# heart rate its zones.
expect {
	off_speed = ["Walk", "Hike", "AlpineSki", "NordicSki", "BackcountrySki", "Hoverboarding"]
	at = |s| { ..Scoring.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s }
	List.all(
		off_speed,
		|s| {
			bare = Scoring.tss_ladder(at(s))
			rated = Scoring.tss_ladder({ ..at(s), rpe: Ok(6.0), relative_effort: Ok(40.0) })
			re_only = Scoring.tss_ladder({ ..at(s), relative_effort: Ok(40.0) })
			by_zones = Scoring.tss_ladder({ ..at(s), zones: { ..Scoring.test_zeroz, z2: 3600 } })
			bare.model == "none" and bare.tss.abs() < 0.001
				and rated.model == "session_rpe" and (rated.tss - 60.0).abs() < 0.001
				and re_only.model == "relative_effort" and (re_only.tss - 40.0).abs() < 0.001
				and by_zones.model == "hr_zones" and (by_zones.tss - 55.0).abs() < 0.001
		},
	)
}

# a run, an erg row and a swim on the same inputs still score on pace, at
# threshold an hour's 100, and ahead of their heart rate: a run and a swim
# by rTSS, an erg row by the Concept2 watts of its speed
expect {
	List.all(
		["Run", "TrailRun", "VirtualRun", "VirtualRow", "Rowing", "Swim", "OpenWaterSwim"],
		|s| {
			r = Scoring.tss_ladder({ ..Scoring.ladder_base, ftp: Scoring.concept2_watts(3.0), ngp: Ok(3.0), erg_np: Ok(Scoring.concept2_watts(3.0)), threshold_speed: 3.0, sport_type: s, zones: { ..Scoring.test_zeroz, z2: 3600 } })
			r.model == (if (Sports.erg_paced(s)) "erg_pace" else "rtss") and (r.tss - 100.0).abs() < 0.001
		},
	)
}

# analyze's fixed point: a pass that scores nothing settles, whatever came before
expect Scoring.converge_step({ pass: 0, total: 5000, cap: 100 }) == Settled
expect Scoring.converge_step({ pass: 64, total: 64, cap: 100 }) == Again
# work still appearing at the cap is the loop the guard exists for
expect Scoring.converge_step({ pass: 64, total: 128, cap: 100 }) == Runaway
expect Scoring.converge_step({ pass: 1, total: 100, cap: 100 }) == Runaway
expect Scoring.rescore_cap(0) == 64 and Scoring.rescore_cap(1000) == 8064

# the SQL IN-lists the coverage and doctor queries splice, as text
expect Metrics.sql_names(Scoring.high_load_models) == "'power_stream','weighted_watts','avg_watts','rtss','erg_pace'"
expect Metrics.sql_names(Scoring.medium_load_models) == "'hr_zones','hr_avg','session_rpe','strava_rpe'"
expect Metrics.sql_names(Scoring.low_load_models) == "'relative_effort','imputed','hr_strength','calibrated_hr','erg_unverified','rtss_cross_setting'"

# a pace rung is high confidence on a run, a row or a swim and low on any
# other sport; power is high whatever the sport, and every other list keeps
# its tier
expect {
	c = Scoring.confidence
	c("rtss", "Run") == High and c("rtss", "TrailRun") == High and c("rtss", "OpenWaterSwim") == High and c("erg_pace", "Rowing") == High
		and c("rtss", "Walk") == Low and c("rtss", "Hike") == Low and c("rtss", "AlpineSki") == Low and c("rtss", "Sail") == Low and c("erg_pace", "Kayaking") == Low and c("rtss", "") == Low
		and c("power_stream", "Walk") == High and c("avg_watts", "Ride") == High
		and c("hr_zones", "Walk") == Medium and c("session_rpe", "WeightTraining") == Medium
		and c("imputed", "Run") == Low and c("rtss_cross_setting", "Run") == Low and c("relative_effort", "Ride") == Low
		and c("none", "Run") == Unscored and c("", "Run") == Unscored and c("unknown", "Run") == Unscored
}

# the SQL twin names the same tiers in the order `sourced_confidence` reads
# them: a power rung, or a pace rung on a sport whose pace is its effort, is
# medium against a told or an unjudged threshold and high otherwise
expect {
	sql = Scoring.confidence_sql("m", "a")
	Str.starts_with(sql, "CASE WHEN m.load_model IN ('power_stream','weighted_watts','avg_watts') THEN (CASE WHEN COALESCE(m.ftp_source_used, '') IN ('self_reported','unjudged') THEN 'medium' ELSE 'high' END) WHEN m.load_model IN ('rtss','erg_pace') THEN (CASE WHEN NOT a.sport_type IN ('Run', 'VirtualRun', 'TrailRun', 'Rowing', 'VirtualRow', 'Swim', 'OpenWaterSwim') THEN 'low' WHEN (m.load_model = 'rtss' AND COALESCE(m.pace_source_used, '') IN ('self_reported','unjudged')) OR (m.load_model = 'erg_pace' AND COALESCE(m.ftp_source_used, '') IN ('self_reported','unjudged')) THEN 'medium' ELSE 'high' END)")
		and Str.ends_with(sql, "THEN 'low' ELSE 'none' END")
		and List.all([High, Medium, Low, Unscored], |t| Str.contains(sql, "'${Scoring.confidence_word(t)}'"))
}

# a load scored against a told or an unjudged threshold is medium where its
# rung alone is high: a power rung against a told FTP, an erg's pace against a told FTP, a
# run's pace against a told threshold speed; a told threshold on the other
# signal, or a rung below high, keeps its tier
expect {
	c = Scoring.sourced_confidence
	told = Scoring.self_reported_source
	c("power_stream", "Ride", told, "") == Medium and c("power_stream", "Ride", "derived", told) == High
		and c("erg_pace", "Rowing", told, "") == Medium and c("rtss", "Run", "", told) == Medium and c("rtss", "Run", told, "derived") == High
		and c("rtss", "Walk", "", told) == Low and c("hr_zones", "Run", told, told) == Medium and c("imputed", "Run", told, told) == Low
		and c("avg_watts", "Ride", "test", "") == High
		and c("rtss", "Run", "", Scoring.unjudged_source) == Medium and c("power_stream", "Ride", Scoring.unjudged_source, "") == Medium and c("rtss", "Walk", "", Scoring.unjudged_source) == Low
}

# coverage counts every session and its moving time, the unscored ones
# included; an estimated session is scored in the low tier and counted
# again as estimated; families run from the most moving time
expect {
	row = |family, tier, estimated, sessions, hours| { family, tier, estimated, sessions, moving_time: hours * 3600 }
	rows = [
		row("Ride", "high", Bool.False, 4, 4),
		row("Walk", "none", Bool.False, 6, 9),
		row("Walk", "low", Bool.True, 2, 2),
		row("Walk", "medium", Bool.False, 1, 1),
	]
	t = Scoring.tally(rows)
	fams = Scoring.coverage_families(rows)
	t.sessions == 13 and t.moving_time == 16 * 3600
		and t.high == { sessions: 4, moving_time: 4 * 3600 } and t.medium.sessions == 1 and t.low.sessions == 2
		and t.estimated == { sessions: 2, moving_time: 2 * 3600 } and t.unscored == { sessions: 6, moving_time: 9 * 3600 }
		and List.map(fams, |f| f.family) == ["Walk", "Ride"]
		and List.map(fams, |f| f.unscored.sessions) == [6, 0]
		and List.map(fams, |f| f.sessions) == [9, 4]
}

# no session: every count is 0, and no family is named
expect Scoring.tally([]) == Scoring.no_tally and List.is_empty(Scoring.coverage_families([]))

# the fill's load is low confidence and only TSS-commensurate, and it is not a
# rung that read the session: every other rung is, so a median reads them all
expect {
	imp = Scoring.imputed_load_model
	!(List.contains(Scoring.recorded_load_models, imp))
		and !(List.contains(Scoring.high_load_models, imp))
		and !(List.contains(Scoring.medium_load_models, imp))
		and !(List.contains(Scoring.tss_load_models, imp))
		and List.all(List.concat(Scoring.high_load_models, Scoring.medium_load_models), |m| List.contains(Scoring.recorded_load_models, m))
		and List.contains(Scoring.recorded_load_models, "relative_effort")
}

# ── the fill ─────────────────────────────────────────────────────────────
# a scored session `ago` seconds before the open walk walk_open, an hour long,
# carrying `load` under `model`
walk_open : Scoring.FillRow
walk_open = { id: 1, sport: "Walk", at: 1000 * 86400, dated: True, moving_s: 2400, load: 0.0, model: "none", np_source: "" }

scored_before : I64, Str, I64, F64, Str -> Scoring.FillRow
scored_before = |id, sport, ago, load, model| { id, sport, at: walk_open.at - ago, dated: True, moving_s: 3600, load, model, np_source: "" }

# five measured walks an hour each, a day apart, at 10, 20, 30, 40 and 100
# an hour, so their median is not their mean
walk_loads : List((I64, F64))
walk_loads = [(1, 10.0), (2, 20.0), (3, 30.0), (4, 40.0), (5, 100.0)]

five_walks : List(Scoring.FillRow)
five_walks = List.map(walk_loads, |(d, l)| scored_before(100 + d, "Walk", d * 86400, l, "hr_zones"))

filled_as : [Filled(F64), Unfilled], F64 -> Bool
filled_as = |got, want|
	match got {
		Filled(t) => (t - want).abs() < 0.0001
		Unfilled => False
	}

# the median per hour of the measured walks times the walk's own 40 minutes:
# the middle one of an odd count, and the mean of the middle two of an even
# count, whatever order the sessions arrive in
expect {
	six = List.append(five_walks, scored_before(106, "Walk", 6 * 86400, 60.0, "session_rpe"))
	filled_as(Scoring.fill_load(five_walks, walk_open), 20.0)
		and filled_as(Scoring.fill_load(List.fold(five_walks, [], |acc, r| List.prepend(acc, r)), walk_open), 20.0)
		and filled_as(Scoring.fill_load(six, walk_open), 35.0 * 2400.0 / 3600.0)
}

# five measured sessions of the sport are the floor: four leave it unscored
expect Scoring.fill_load(List.drop_last(five_walks, 1), walk_open) == Unfilled

# the window is the 90 days before the session, to the second: a session
# exactly 90 days earlier counts, one a second older does not, and neither
# does one that starts with it or after it
expect {
	four = List.drop_last(five_walks, 1)
	edge = |ago| Scoring.fill_load(List.append(four, scored_before(109, "Walk", ago, 50.0, "hr_avg")), walk_open)
	filled_as(edge(90 * 86400), 20.0)
		and edge(90 * 86400 + 1) == Unfilled
		and edge(0) == Unfilled
		and edge(-3600) == Unfilled
}

# an imputed or unscored session never feeds a median, and neither does a
# session with no moving time or an undated one
expect {
	four = List.drop_last(five_walks, 1)
	plus = |r| Scoring.fill_load(List.append(four, r), walk_open)
	plus(scored_before(110, "Walk", 86400, 50.0, "imputed")) == Unfilled
		and plus(scored_before(111, "Walk", 86400, 0.0, "none")) == Unfilled
		and plus({ ..scored_before(112, "Walk", 86400, 50.0, "hr_zones"), moving_s: 0 }) == Unfilled
		and plus({ ..scored_before(113, "Walk", 86400, 50.0, "hr_zones"), dated: False }) == Unfilled
		and filled_as(plus(scored_before(114, "Walk", 86400, 50.0, "relative_effort")), 20.0)
}

# a sport type no table names fills from its own sessions and never from
# another sport's; an empty sport type and an undated session never fill
expect {
	as_sport = |s| List.map(five_walks, |r| { ..r, sport: s })
	Scoring.fill_load(five_walks, { ..walk_open, sport: "Hoverboarding" }) == Unfilled
		and filled_as(Scoring.fill_load(as_sport("Hoverboarding"), { ..walk_open, sport: "Hoverboarding" }), 20.0)
		and Scoring.fill_load(as_sport(""), { ..walk_open, sport: "" }) == Unfilled
		and Scoring.fill_load(five_walks, { ..walk_open, dated: False }) == Unfilled
		and Scoring.fill_load(five_walks, { ..walk_open, moving_s: 0 }) == Unfilled
}

# a swim, a run and a row with no threshold pace and nothing else to score
# them fill like any other sport, from their own type's measured sessions,
# paced ones among them, and never from another type's
expect {
	as_sport = |s, model| List.map(five_walks, |r| { ..r, sport: s, model })
	filled_as(Scoring.fill_load(as_sport("Swim", "hr_zones"), { ..walk_open, sport: "Swim" }), 20.0)
		and filled_as(Scoring.fill_load(as_sport("Run", "rtss"), { ..walk_open, sport: "Run" }), 20.0)
		and filled_as(Scoring.fill_load(as_sport("Rowing", "power_stream"), { ..walk_open, sport: "Rowing" }), 20.0)
		and Scoring.fill_load(five_walks, { ..walk_open, sport: "Swim" }) == Unfilled
		and Scoring.fill_load(as_sport("Swim", "hr_zones"), { ..walk_open, sport: "OpenWaterSwim" }) == Unfilled
}

# the writes: an unscored walk takes the fill; a walk the fill scored keeps
# it unwritten while its median holds and returns to an unscored 0 when the
# median loses its floor; a session that recorded anything, power with no
# FTP to score it included, is never written, so a measured session always
# replaces the fill
expect {
	open = Scoring.fill_writes(List.append(five_walks, walk_open))
	held = Scoring.fill_writes(List.append(five_walks, { ..walk_open, load: 20.0, model: "imputed" }))
	lost = Scoring.fill_writes(List.append(List.drop_last(five_walks, 1), { ..walk_open, load: 20.0, model: "imputed" }))
	rated = Scoring.fill_writes(List.append(five_walks, { ..walk_open, load: 30.0, model: "session_rpe" }))
	powered = Scoring.fill_writes(List.append(five_walks, { ..walk_open, np_source: "avg_watts" }))
	match open {
		[w] => w.id == 1 and w.model == "imputed" and (w.load - 20.0).abs() < 0.0001
		_ => False
	}
		and held == []
		and lost == [{ id: 1, load: 0.0, model: "none" }]
		and rated == []
		and powered == []
		and List.all(Scoring.recorded_load_models, |m| !(Scoring.fill_open({ ..walk_open, model: m })))
}

# the calibration's load is low confidence and only TSS-commensurate, and a
# session it scores still read something it recorded (its heart rate), so a
# median fill reads it
expect {
	cal = Scoring.calibrated_load_model
	List.contains(Scoring.low_load_models, cal)
		and List.contains(Scoring.recorded_load_models, cal)
		and !(List.contains(Scoring.high_load_models, cal))
		and !(List.contains(Scoring.medium_load_models, cal))
		and !(List.contains(Scoring.tss_load_models, cal))
}

# the ladder carries a session's heart-rate load whichever rung scored it: a
# rated lift's rating wins the load, and its heart rate still reads; without
# usable heart rate there is none
expect {
	lift = { ..Scoring.ladder_base, sport_type: "WeightTraining", ftp: 0.0, rpe: Ok(5.0) }
	rated = Scoring.tss_ladder({ ..lift, zones: { z1: 3600, z2: 0, z3: 0, z4: 0, z5: 0 } })
	avg = Scoring.tss_ladder({ ..lift, rpe: Err(Missing), avg_hr: Ok(150.0) })
	none = Scoring.tss_ladder(lift)
	rated.model == "session_rpe"
		and (rated.hr_load == Ok(30.0))
		and avg.model == "hr_avg"
		and (avg.hr_load == Ok(avg.tss))
		and none.hr_load == Err(NoHr)
}

# ── the calibration ──────────────────────────────────────────────────────
# an unrated lift scored by heart rate at 30, and a rated lift `ago` seconds
# before it, an hour long, whose rating scored `srpe` and whose heart rate
# reads `hr`
lift_open : Scoring.CalRow
lift_open = { id: 1, sport: "WeightTraining", at: 1000 * 86400, dated: True, moving_s: 3600, load: 30.0, model: "hr_zones", hr_load: 30.0 }

rated_before : I64, Str, I64, F64, F64 -> Scoring.CalRow
rated_before = |id, sport, ago, srpe, hr| { id, sport, at: lift_open.at - ago, dated: True, moving_s: 3600, load: srpe, model: "session_rpe", hr_load: hr }

# five rated lifts a day apart, each with heart rate reading 30, whose
# ratings score 1.2, 1.4, 1.5, 1.6 and 3.0 times that, so the median is not
# the mean
five_rated : List(Scoring.CalRow)
five_rated = List.map([(1, 36.0), (2, 42.0), (3, 45.0), (4, 48.0), (5, 90.0)], |(d, l)| rated_before(100 + d, "WeightTraining", d * 86400, l, 30.0))

ratio_is : [Ratio(F64), Uncalibrated], F64 -> Bool
ratio_is = |got, want|
	match got {
		Ratio(k) => (k - want).abs() < 0.0001
		Uncalibrated => False
	}

# the ratio is the median of rating load over heart-rate load: the middle one
# of an odd count, the mean of the middle two of an even count, whatever
# order the sessions arrive in, and the lift scores its heart-rate load times it
expect {
	six = List.append(five_rated, rated_before(106, "WeightTraining", 6 * 86400, 51.0, 30.0))
	ratio_is(Scoring.calibration_ratio(five_rated, lift_open), 1.5)
		and ratio_is(Scoring.calibration_ratio(List.fold(five_rated, [], |acc, r| List.prepend(acc, r)), lift_open), 1.5)
		and ratio_is(Scoring.calibration_ratio(six, lift_open), 1.55)
		and (
			match Scoring.calibration_writes(List.append(five_rated, lift_open)) {
				[w] => w.id == 1 and w.model == "calibrated_hr" and (w.load - 45.0).abs() < 0.0001
				_ => False
			}
		)
}

# five rated sessions with heart rate are the floor: four leave the lift on
# its heart-rate load
expect Scoring.calibration_ratio(List.drop_last(five_rated, 1), lift_open) == Uncalibrated

# the whole numbers 1 to n
days_1_to : U64 -> List(I64)
days_1_to = |n| List.map_with_index(List.repeat(0, n), |_, i| (i + 1).to_i64_wrap())

# no window bounds the rated lifts a ratio reads: one a year after the
# unrated lift counts as one a year before does
expect {
	four = List.drop_last(five_rated, 1)
	plus = |ago| Scoring.calibration_ratio(List.append(four, rated_before(109, "WeightTraining", ago, 45.0, 30.0)), lift_open)
	ratio_is(plus(-365 * 86400), 1.5)
		and ratio_is(plus(365 * 86400), 1.5)
		and ratio_is(plus(0), 1.5)
}

# the ratio reads the 20 rated lifts nearest in date and no more: ten a
# few days off at a ratio of 1 and twelve months off at 3 give twenty that
# are ten 1s and ten 3s, median 2, in any order; a twenty-first would make
# it 3
expect {
	near = List.map(days_1_to(10), |d| rated_before(200 + d, "WeightTraining", d * 86400, 30.0, 30.0))
	far = List.map(days_1_to(12), |d| rated_before(300 + d, "WeightTraining", -(100 + d) * 86400, 90.0, 30.0))
	rows = List.concat(far, near)
	ratio_is(Scoring.calibration_ratio(rows, lift_open), 2.0)
		and ratio_is(Scoring.calibration_ratio(List.fold(rows, [], |acc, r| List.prepend(acc, r)), lift_open), 2.0)
}

# of two rated lifts that started in the same second, the lower id is
# nearer: ten before at a ratio of 1 and nine after at 3, then two 20 days
# before for the twentieth place, id 701 at 3 and id 702 at 1; 701 takes
# it, so the median is 2, in either order
expect {
	before = List.map(days_1_to(10), |d| rated_before(400 + d, "WeightTraining", d * 86400, 30.0, 30.0))
	after = List.map(days_1_to(9), |d| rated_before(500 + d, "WeightTraining", -d * 86400, 90.0, 30.0))
	same = [rated_before(702, "WeightTraining", 20 * 86400, 30.0, 30.0), rated_before(701, "WeightTraining", 20 * 86400, 90.0, 30.0)]
	rows = List.join([after, same, before])
	ratio_is(Scoring.calibration_ratio(rows, lift_open), 2.0)
		and ratio_is(Scoring.calibration_ratio(List.fold(rows, [], |acc, r| List.prepend(acc, r)), lift_open), 2.0)
}

# a rated lift with no moving time scored no load, so it is no evidence: it
# neither makes the fifth session nor enters the median
expect {
	four = List.drop_last(five_rated, 1)
	Scoring.calibration_ratio(List.append(four, { ..rated_before(116, "WeightTraining", 86400, 0.0, 30.0), moving_s: 0 }), lift_open) == Uncalibrated
		and ratio_is(Scoring.calibration_ratio(List.append(five_rated, { ..rated_before(117, "WeightTraining", 86400, 0.0, 30.0), moving_s: 0 }), lift_open), 1.5)
}

# of two rated lifts the same distance away, the earlier is nearer: ten
# before at a ratio of 1 and nine after at 3, then one 20 days before at 1
# and one 20 days after at 3 for the twentieth place; the earlier takes it,
# so the median is 1 rather than 2, in either order
expect {
	before = List.map(days_1_to(10), |d| rated_before(400 + d, "WeightTraining", d * 86400, 30.0, 30.0))
	after = List.map(days_1_to(9), |d| rated_before(500 + d, "WeightTraining", -d * 86400, 90.0, 30.0))
	tie = [rated_before(601, "WeightTraining", -20 * 86400, 90.0, 30.0), rated_before(602, "WeightTraining", 20 * 86400, 30.0, 30.0)]
	rows = List.join([after, tie, before])
	ratio_is(Scoring.calibration_ratio(rows, lift_open), 1.0)
		and ratio_is(Scoring.calibration_ratio(List.fold(rows, [], |acc, r| List.prepend(acc, r)), lift_open), 1.0)
}

# only a rated session with heart rate of the lift's own family feeds the
# ratio: a Workout is lifting, a rated yoga class is not, and neither is a
# rated lift without heart rate, an unrated or calibrated one, or an undated
# one; an undated lift or an empty sport type is never calibrated
expect {
	four = List.drop_last(five_rated, 1)
	plus = |r| Scoring.calibration_ratio(List.append(four, r), lift_open)
	ratio_is(plus(rated_before(110, "Workout", 86400, 45.0, 30.0)), 1.5)
		and plus(rated_before(111, "Yoga", 86400, 45.0, 30.0)) == Uncalibrated
		and plus(rated_before(112, "WeightTraining", 86400, 45.0, 0.0)) == Uncalibrated
		and plus({ ..rated_before(113, "WeightTraining", 86400, 30.0, 30.0), model: "hr_zones" }) == Uncalibrated
		and plus({ ..rated_before(114, "WeightTraining", 86400, 45.0, 30.0), model: "calibrated_hr" }) == Uncalibrated
		and plus({ ..rated_before(115, "WeightTraining", 86400, 45.0, 30.0), dated: False }) == Uncalibrated
		and Scoring.calibration_ratio(five_rated, { ..lift_open, dated: False }) == Uncalibrated
		and Scoring.calibration_ratio(five_rated, { ..lift_open, sport: "" }) == Uncalibrated
}

# the writes: a lift its heart rate scored takes the calibration, or
# hr_strength at its heart-rate load when the ratio has no floor, whichever
# heart-rate rung scored it; one the calibration scored keeps it unwritten
# while its ratio holds and returns to hr_strength at its heart-rate load
# when the ratio loses its floor; an hr_strength lift is unwritten until a
# ratio has its floor, and then takes the calibration; a rating on the
# session, or no heart rate, or a sport outside the strength class leaves
# it unwritten, so a rating always replaces both
expect {
	four = List.drop_last(five_rated, 1)
	alone = { ..lift_open, model: "hr_strength" }
	held = Scoring.calibration_writes(List.append(five_rated, { ..lift_open, load: 45.0, model: "calibrated_hr" }))
	lost = Scoring.calibration_writes(List.append(four, { ..lift_open, load: 45.0, model: "calibrated_hr" }))
	under = Scoring.calibration_writes(List.append(four, lift_open))
	under_avg = Scoring.calibration_writes(List.append(four, { ..lift_open, model: "hr_avg" }))
	stays = Scoring.calibration_writes(List.append(four, alone))
	gains = Scoring.calibration_writes(List.append(five_rated, alone))
	rated = Scoring.calibration_writes(List.append(five_rated, { ..lift_open, load: 50.0, model: "session_rpe" }))
	strapless = Scoring.calibration_writes(List.append(five_rated, { ..lift_open, load: 0.0, model: "none", hr_load: 0.0 }))
	ride = Scoring.calibration_writes(List.append(List.map(five_rated, |r| { ..r, sport: "Ride" }), { ..lift_open, sport: "Ride" }))
	held == []
		and lost == [{ id: 1, load: 30.0, model: "hr_strength" }]
		and under == [{ id: 1, load: 30.0, model: "hr_strength" }]
		and under_avg == [{ id: 1, load: 30.0, model: "hr_strength" }]
		and stays == []
		and gains == [{ id: 1, load: 45.0, model: "calibrated_hr" }]
		and rated == []
		and strapless == []
		and ride == []
		and List.all(List.concat(Scoring.high_load_models, ["session_rpe", "relative_effort", "imputed", "none"]), |m| !(Scoring.calibration_open({ ..lift_open, model: m })))
}

# a lift heart rate alone scored is low confidence, in TSS, a heart-rate
# model, and a session that recorded its heart rate, so a median fill reads
# it; an endurance session's heart-rate rung keeps medium
expect {
	h = Scoring.hr_strength_load_model
	List.contains(Scoring.low_load_models, h)
		and !(List.contains(Scoring.medium_load_models, h))
		and List.contains(Scoring.hr_load_models, h)
		and List.contains(Scoring.tss_load_models, h)
		and List.contains(Scoring.recorded_load_models, h)
		and Scoring.confidence(h, "WeightTraining") == Low
		and Scoring.confidence("hr_zones", "WeightTraining") == Medium
		and List.all(Scoring.hr_rung_load_models, |m| List.contains(Scoring.medium_load_models, m))
}

# Concept2's watts calculator, two of its pairs: a 1:40.0 split per 500 m
# (0.2 s/m) is 350.0 W, and a 2:00.0 split (0.24 s/m) is 202.5 W; its
# inverse reads them back
expect {
	(Scoring.concept2_watts(500.0 / 100.0) - 350.0).abs() < 0.001
		and (Scoring.concept2_watts(500.0 / 120.0) - 202.546).abs() < 0.001
		and (Scoring.concept2_speed(350.0) - 5.0).abs() < 0.00001
		and (500.0 / Scoring.concept2_speed(202.546) - 120.0).abs() < 0.001
		and Scoring.concept2_watts(0.0) == 0.0
		and Scoring.concept2_watts(-1.0) == 0.0
		and Scoring.concept2_speed(0.0) == 0.0
}

# an erg's threshold pace is the pace the formula gives its FTP: 134 W is
# 2:17.7 per 500 m
expect (500.0 / Scoring.concept2_speed(134.0) - 137.72).abs() < 0.01

# The same steady erg row scores the same load from its pace as from its
# power, against the one FTP. An hour at 3.5 m/s is 120.05 W; against an
# FTP of 0.95 of a 4.0 m/s best's 179.2 W it scores 49.73. The squared
# speed ratio against 0.95 of the best speed would score it 84.8, 1.7
# times its power load.
expect {
	w = Scoring.concept2_watts(3.5)
	ftp = 0.95 * Scoring.concept2_watts(4.0)
	powered = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Rowing", np_stream: Ok(w), ftp })
	paced = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Rowing", ftp, ngp: Ok(3.5), erg_np: Ok(w), threshold_speed: Scoring.concept2_speed(ftp) })
	powered.model == "power_stream"
		and paced.model == "erg_pace"
		and (paced.tss / powered.tss - 1.0).abs() < 0.000001
		and (paced.tss - 49.73).abs() < 0.01
		and paced.np == Err(NoPower)
		and paced.power_if == Err(NoPowerIf)
}
# a virtual row is erg-paced too; a run with the same inputs keeps rTSS
expect {
	base = { ..Scoring.ladder_base, ftp: Scoring.concept2_watts(3.5), ngp: Ok(3.5), erg_np: Ok(Scoring.concept2_watts(3.5)), threshold_speed: 3.5 }
	v = Scoring.tss_ladder({ ..base, sport_type: "VirtualRow" })
	r = Scoring.tss_ladder({ ..base, sport_type: "Run" })
	v.model == "erg_pace" and (v.tss - 100.0).abs() < 0.001 and r.model == "rtss" and (r.tss - 100.0).abs() < 0.001
}
# an erg row's watts past max_plausible_if of its FTP fall through, as the
# power rung's do, and an erg row without an FTP or without a speed series
# is not scored on its pace
expect {
	ftp = Scoring.concept2_watts(4.0)
	base = { ..Scoring.ladder_base, sport_type: "Rowing", ftp, threshold_speed: 4.0, avg_hr: Ok(140.0) }
	over = Scoring.tss_ladder({ ..base, ngp: Ok(4.6), erg_np: Ok(1.52 * ftp) })
	under = Scoring.tss_ladder({ ..base, ngp: Ok(4.5), erg_np: Ok(1.42 * ftp) })
	over.model == "hr_avg" and under.model == "erg_pace"
		and Scoring.tss_ladder({ ..base, ftp: 0.0, ngp: Ok(4.0), erg_np: Ok(ftp) }).model == "hr_avg"
		and Scoring.tss_ladder({ ..base, ngp: Ok(4.0) }).model == "hr_avg"
}

# One second of a recording fault does not move an erg row off its pace.
# An hour at 3.5 m/s holding a single 26 m/s second: cubed, that second is
# 49,000 W and its normalized power would read four times the session's,
# past the plausibility bound. The series drops it (erg_max_speed), so the
# session scores within a whisker of the hour without it.
expect {
	clean = Iter.fold((0.I64..<3600.I64).iter(), [], |acc, t| List.append(acc, { t, v: 3.5.F64 }))
	spiked = List.map(clean, |p| if (p.t == 1800) { t: p.t, v: 26.0 } else p)
	np_of = |pairs| Scoring.normalized_power(List.map(pairs, |p| p.v)) ?? 0.0
	ftp = Scoring.concept2_watts(4.0) * 0.95
	raw_np = np_of(List.map(spiked, |p| { t: p.t, v: Scoring.concept2_watts(p.v) }))
	kept = Scoring.erg_watts_pairs(spiked)
	scored = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Rowing", ftp, erg_np: Ok(np_of(kept)), avg_hr: Ok(140.0) })
	raw_np / ftp > Scoring.max_plausible_if
		and List.len(kept) == 3599
		and scored.model == "erg_pace"
		and (scored.tss - 49.73).abs() < 0.05
}

# The split reads the signal the load was scored from: a row scored from
# its pace splits on its Concept2 watts though it carries a power stream,
# a power-scored session on its watts, a pool swim on its laps, a row
# without watts on its Concept2 watts whatever scored it, and any other
# session on its speed.
expect {
	src = |model, measured_watts, erg, laps| Scoring.split_source({ model, measured_watts, erg, laps })
	src("erg_pace", Bool.True, Bool.True, Bool.False) == ErgWatts
		and src("power_stream", Bool.True, Bool.True, Bool.False) == Watts
		and src("hr_zones", Bool.False, Bool.True, Bool.False) == ErgWatts
		and src("rtss", Bool.False, Bool.False, Bool.True) == Laps
		and src("rtss", Bool.False, Bool.False, Bool.False) == Speed
		and src("hr_zones", Bool.True, Bool.False, Bool.False) == Watts
}
expect Scoring.concept2_watts_sql("m.v") == "(2.8 * (m.v) * (m.v) * (m.v))"

# A recording fault spread over three seconds: 28 m gained across them is
# 9.3 m/s each, under erg_max_speed and faster on average than the highest
# erg power on record allows (erg_record_speed), so all three are dropped
# and the hour scores as it does without them; kept, they would read the
# hour harder. Three seconds at that record's own 8.66 m/s are kept.
expect {
	clean = Iter.fold((0.I64..<3600.I64).iter(), [], |acc, t| List.append(acc, { t, v: 3.5.F64 }))
	spread = List.map(clean, |p| if (p.t >= 1800 and p.t < 1803) { t: p.t, v: 28.0 / 3.0 } else p)
	record = List.map(clean, |p| if (p.t >= 1800 and p.t < 1803) { t: p.t, v: 8.66 } else p)
	np_of = |pairs| Scoring.normalized_power(List.map(pairs, |p| p.v)) ?? 0.0
	ftp = Scoring.concept2_watts(4.0) * 0.95
	kept = Scoring.erg_watts_pairs(spread)
	raw = List.map(spread, |p| { t: p.t, v: Scoring.concept2_watts(p.v) })
	tss_of = |np| Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Rowing", ftp, erg_np: Ok(np) }).tss
	List.len(kept) == 3597
		and (tss_of(np_of(kept)) - 49.73).abs() < 0.05
		and tss_of(np_of(raw)) / tss_of(np_of(kept)) > 1.1
		and List.len(Scoring.erg_watts_pairs(record)) == 3600
}
# Real work stays, however fast it is against the rowing around it: a
# minute at 1.9 times the speed around it, a power ten (10 s at 5.5 m/s, a
# 1:31 split, out of a 3:20 paddle at 2.5 m/s), and an interval session of
# 10 s at 4.5 m/s with 20 s stopped between, each keeping every second and
# the load it reads unfiltered.
expect {
	ftp = Scoring.concept2_watts(4.0) * 0.95
	session = |f| Iter.fold((0.I64..<3600.I64).iter(), [], |acc, t| List.append(acc, { t, v: f(t) }))
	tss_of = |pairs| Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Rowing", ftp, erg_np: Ok(Scoring.normalized_power(List.map(pairs, |p| p.v)) ?? 0.0) }).tss
	raw = |pairs| List.map(pairs, |p| { t: p.t, v: Scoring.concept2_watts(p.v) })
	keeps = |pairs| {
		kept = Scoring.erg_watts_pairs(pairs)
		List.len(kept) == List.len(pairs) and (tss_of(kept) - tss_of(raw(pairs))).abs() < 0.000001
	}
	sprint = session(|t| if (t >= 300 and t < 360) 6.6 else 3.5.F64)
	power_ten = session(|t| if (t >= 1800 and t < 1810) 5.5 else 2.5.F64)
	on_off = session(|t| if (t % 30 < 10) 4.5 else 0.0.F64)
	keeps(sprint) and keeps(power_ten) and keeps(on_off) and tss_of(Scoring.erg_watts_pairs(on_off)) > 0.0
}

# The athlete's erg scale: the median of the 20 nearest rows' ratios, the
# earlier and then the lower id first at an equal distance, once 5 exist;
# the ids here run against the days, so only the time decides a tie.
# Thirty rows a day apart; the five farthest read 9.9 and are not among the
# 20 nearest to day 0, so the median of those 20 is the steady 1.095.
expect {
	day = 86400
	rows = Iter.fold((0.I64..<30.I64).iter(), [], |acc, i| List.append(acc, { id: 100 - i, at: i * day, ratio: if (i >= 25) 9.9 else if (i == 22) 1.20 else if (i % 2 == 0) 1.09 else 1.10 }))
	at0 = Scoring.erg_scale(rows, 0)
	# at day 12 the 20 nearest run from day 2 to day 21: at an equal distance
	# the earlier one (day 2) is taken over the later (day 22, which reads 1.20)
	mid = Scoring.erg_scale(rows, 12 * day)
	few = Scoring.erg_scale(List.take_first(rows, 4), 0)
	near = |r, x| ((r ?? 0.0) - x).abs() < 0.000001
	near(at0, 1.095) and near(mid, 1.095) and few == Err(TooFew)
		and near(Scoring.erg_scale(List.take_first(rows, 5), 0), 1.09)
}
# Seconds past the physical cap are dropped though they last longer than
# the median window can see past: forty seconds at 12 m/s are their own
# median, and erg_max_speed alone takes them out.
expect {
	pairs = Iter.fold((0.I64..<3600.I64).iter(), [], |acc, t| List.append(acc, { t, v: if (t >= 1800 and t < 1840) 12.0 else 3.5.F64 }))
	List.len(Scoring.erg_watts_pairs(pairs)) == 3560
}
# A long history's scale is read from where each session falls, not by
# sorting the history for it: twenty thousand rows a day apart, read at its
# start, its middle and its end, the middle reading the 20 nearest both ways
expect {
	day = 86400
	rows = Iter.fold((0.I64..<20000.I64).iter(), [], |acc, i| List.append(acc, { id: i, at: i * day, ratio: if (i % 2 == 0) 1.09 else 1.10 }))
	near = |r, x| ((r ?? 0.0) - x).abs() < 0.000001
	near(Scoring.erg_scale(rows, 0), 1.095) and near(Scoring.erg_scale(rows, 10000 * day), 1.095) and near(Scoring.erg_scale(rows, 30000 * day), 1.095)
		# the 20 nearest to the middle are days 9990 to 10009: ten even, ten odd
		and near(Scoring.erg_scale(List.map(rows, |r| if (r.at >= 9990 * day and r.at <= 10009 * day) { ..r, ratio: 2.0 } else r), 10000 * day), 2.0)
}

# How an erg row reads its watts: measured once the scale is known, scaled
# pace when it has no watts; before the scale is known, Concept2 watts from
# any row with a speed series, a row with watts alone unverified while rows
# with a speed series exist, and measured when none does
expect {
	k = |has_watts, has_speed, scale_known, speed_rows| Scoring.erg_kind({ has_watts, has_speed, scale_known, speed_rows })
	k(Bool.True, Bool.True, Bool.True, Bool.True) == Measured
		and k(Bool.False, Bool.True, Bool.True, Bool.True) == Scaled
		and k(Bool.True, Bool.False, Bool.True, Bool.True) == Measured
		and k(Bool.True, Bool.True, Bool.False, Bool.True) == Formula
		and k(Bool.False, Bool.True, Bool.False, Bool.True) == Formula
		and k(Bool.True, Bool.False, Bool.False, Bool.True) == Unverified
		and k(Bool.True, Bool.False, Bool.False, Bool.False) == Measured
}

# a session with no metrics row and one the ladder found nothing in are both
# unscored; every rung's name, the fill and the calibration included, is a load
expect Scoring.unscored("") and Scoring.unscored("none") and List.all(List.concat(Scoring.recorded_load_models, [Scoring.imputed_load_model]), |m| !(Scoring.unscored(m)))

# a run whose pace has no threshold (its window holds no hard effort, ADR
# 0024) and no heart rate scores on the athlete's rating, as session-RPE,
# and with no rating is unscored, never scored on its own pace
expect {
	rated = Scoring.tss_ladder({ ..Scoring.ladder_base, ngp: Ok(2.3), threshold_speed: 0.0, sport_type: "Run", rpe: Ok(4.0) })
	bare = Scoring.tss_ladder({ ..Scoring.ladder_base, ngp: Ok(2.3), threshold_speed: 0.0, sport_type: "Run" })
	rated.model == "session_rpe" and (rated.tss - 40.0).abs() < 0.001 and bare.model == "none" and bare.tss.abs() < 0.001
}

# The rating an athlete gives in Strava scores a session as session-RPE
# (`strava_rpe`) only where nothing better does, below a rating given with
# `stride rate`, which always wins; with `prefer_perceived_exertion` the
# athlete asked Strava to score the session from the rating, and it then
# outranks heart rate, never power. A strength session's rating outranks
# heart rate whichever source gave it.
expect {
	hr = { ..Scoring.ladder_base, sport_type: "Run", zones: { ..Scoring.test_zeroz, z2: 3600 } }
	alone = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Run", strava_rpe: Ok(6.0) })
	beside_hr = Scoring.tss_ladder({ ..hr, strava_rpe: Ok(6.0) })
	preferred = Scoring.tss_ladder({ ..hr, strava_rpe: Ok(6.0), prefer_rating: Bool.True })
	both = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Run", rpe: Ok(4.0), strava_rpe: Ok(6.0) })
	powered = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "Ride", np_stream: Ok(150.0), strava_rpe: Ok(6.0), prefer_rating: Bool.True })
	lift = Scoring.tss_ladder({ ..Scoring.ladder_base, sport_type: "WeightTraining", zones: { ..Scoring.test_zeroz, z2: 3600 }, strava_rpe: Ok(7.0), moving_time: 2700 })
	alone.model == "strava_rpe" and (alone.tss - 60.0).abs() < 0.001
		and beside_hr.model == "hr_zones"
		and preferred.model == "strava_rpe" and (preferred.tss - 60.0).abs() < 0.001
		and both.model == "session_rpe" and (both.tss - 40.0).abs() < 0.001
		and powered.model == "power_stream"
		and lift.model == "strava_rpe" and (lift.tss - 52.5).abs() < 0.001
}

# the stored Strava rating reads back as given, its preference only beside
# a rating
expect Scoring.strava_rating(-1) == { rpe: Err(Missing), prefer: Bool.False }
expect Scoring.strava_rating(60 * 4 + 2) == { rpe: Ok(6.0), prefer: Bool.True } and Scoring.strava_rating(75 * 4 + 1) == { rpe: Ok(7.5), prefer: Bool.False } and Scoring.strava_rating(30 * 4) == { rpe: Ok(3.0), prefer: Bool.False }

# a session scored across settings: usable heart rate scores it, and only a
# session without falls to its pace against the other setting's threshold
expect {
	base = { ..Scoring.ladder_base, sport_type: "Run", ngp: Ok(3.0) }
	with_hr = Scoring.cross_setting_ladder({ ..base, zones: { ..Scoring.test_zeroz, z2: 3600 } }, 3.0)
	without = Scoring.cross_setting_ladder(base, 3.0)
	with_hr.model == "hr_zones" and without.model == "rtss_cross_setting" and (without.tss - Scoring.tss_ladder({ ..base, threshold_speed: 3.0 }).tss).abs() < 0.001
}

# ── each load rung against power or pace ─────────────────────────────
rs : Str, F64, Try(F64, [Missing]), Try(F64, [Missing]), Try(F64, [Missing]) -> Scoring.RungSession
rs = |family, reference, hr, relative_effort, rating| { family, reference, hr, relative_effort, rating }

# a ratio is the rung's summed load over the summed power or pace load of
# the sessions carrying both, read from rung_min_sessions of them; a
# session without the rung's signal counts in neither sum
expect {
	rides = List.concat(List.repeat(rs("Ride", 100.0, Ok(120.0), Ok(140.0), Err(Missing)), 10), [rs("Ride", 50.0, Err(Missing), Err(Missing), Err(Missing))])
	got = Scoring.rung_ratios(rides)
	fam = List.first(got.families) ?? { family: "", sessions: 0, rungs: [] }
	hr = List.first(fam.rungs) ?? { rung: "", sessions: 0, known: Bool.False, ratio: 0.0, load: 0.0, reference_load: 0.0, reason_code: "" }
	got.sessions == 11 and got.two_signal_sessions == 10 and got.known and fam.family == "Ride" and fam.sessions == 11
		and hr == { rung: "heart_rate", sessions: 10, known: Bool.True, ratio: 1.2, load: 1200.0, reference_load: 1000.0, reason_code: "" }
		and List.map(fam.rungs, |r| r.rung) == ["heart_rate", "relative_effort", "rating"]
		and List.map(fam.rungs, |r| r.known) == [Bool.True, Bool.True, Bool.False]
}

# fewer than rung_min_sessions sessions carrying both is no ratio, flagged
# and never zeroed into a reading; no session at all is no family
expect {
	got = Scoring.rung_ratios(List.repeat(rs("Run", 80.0, Ok(90.0), Err(Missing), Ok(70.0)), 9))
	rungs = List.join(List.map(got.families, |f| f.rungs))
	!got.known and got.two_signal_sessions == 9 and List.all(rungs, |r| !r.known and r.ratio == 0.0 and r.reason_code == "too_few_sessions")
		and List.map(rungs, |r| r.sessions) == [9, 0, 9]
}
expect {
	got = Scoring.rung_ratios([])
	!got.known and got.sessions == 0 and got.two_signal_sessions == 0 and List.is_empty(got.families) and got.min_sessions == 10
}

# families run from the most sessions scored on power or pace, a tie in the
# order the rows name them
expect {
	row = |f| rs(f, 10.0, Ok(10.0), Err(Missing), Err(Missing))
	got = Scoring.rung_ratios([row("Row"), row("Ride"), row("Run"), row("Run"), row("Ride")])
	List.map(got.families, |f| f.family) == ["Ride", "Run", "Row"]
}
