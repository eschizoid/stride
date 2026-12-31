import core.Fmt
import core.Load
import core.Say
import core.Sports
import core.Units
import core.ZoneSource
import Dates
import Durability
import Intervals
import Metrics
import Progress
import Scoring
import Thresholds
import Config
import WorkRest

# ── what stride can and cannot tell yet (pure) ─────────────────────────
#
# One source for three things `doctor` and `summary` both say:
#
#   why a threshold is absent   a machine code, one sentence and what sets
#                               one, from the counts of the derivation's own
#                               window (ADR 0024's evidence rule)
#   what easy training shows    the efficiency trend, durability and the zone
#                               check, read from numbers analyze already stores
#   the doctor's areas          a verdict per area with its evidence, and one
#                               sentence over all of them
#
# Every sentence states what the data holds or what would set a number, never
# what to train (ADR 0012). The expects below hold the reasons, their remedies
# and the summary lead by full-string equality, and sweep them with
# Metrics.has_coaching_language.
Health :: [].{
	# The 60-day window one threshold is derived over, counted the way the
	# derivation reads it. `signal_sessions` carry the derivation's signal
	# (power from a meter, or speed that counts toward the sport's speed
	# numbers) and `long_signal` are those of them lasting 20 minutes or more;
	# `bests` carry a 20-minute best on it; `judged` are bests whose heart rate
	# covered half their window; `hard` are judged bests with
	# Thresholds.effort_hard_s above the Z3 ceiling; `max_z4_s` is the most any
	# judged best spent there (read only when `judged` > 0); `best` the
	# highest best (W or m/s, 0 with no best); `awaiting` the sessions a plain
	# `stride sync` still owes a stream (Strava.stream_owed_sql); `exported`
	# the same sessions when no Strava account is connected to fetch their
	# streams (Db.strava_connected!), as after `stride import`, with
	# `awaiting` then 0, since nothing will arrive for them; `too_sparse`
	# the sessions of `long_signal` whose recording is too sparse for a
	# best, a pool swim aside (its stream steps by a length; Db.threshold_window!),
	# its median sample interval past the longest gap a recording bridges
	# (Curves.too_sparse); `best_span_s` the moving seconds the highest best
	# covers, 1200 at 1 Hz and more for a pace best read between a sparse
	# recording's samples (Curves.sample_best), 0 with no best.
	# A swimmer's threshold pace is critical swim speed (Thresholds.css_window),
	# read from 400 m and 200 m efforts rather than 20-minute bests, so its
	# window also counts, among the head sport type's sessions, `with_hr`
	# those with a heart-rate stream, `efforts_400` and `efforts_200` those
	# storing a hard 400 m and 200 m effort, `best_400_s` and `best_200_s`
	# the fastest of each in seconds (0 with none), and `pair_400_s` and
	# `pair_200_s` the pair the derivation reads (Thresholds.css_window_pair),
	# `pair_same_session` saying whether that is one swim's own pair (0 and
	# False with too few efforts). Every other population counts them 0.
	# `other_setting_sessions` counts the family's sessions at the other setting of a
	# pace threshold read at one (Sports.other_setting): the treadmill runs for
	# the outdoor runs' window, the pool swims for open water's, and 0 for
	# every population whose pace does not split by setting.
	Window : { sessions : I64, signal_sessions : I64, long_signal : I64, awaiting : I64, exported : I64, bests : I64, judged : I64, hard : I64, max_z4_s : I64, best : F64, with_hr : I64, efforts_400 : I64, efforts_200 : I64, best_400_s : F64, best_200_s : F64, pair_400_s : F64, pair_200_s : F64, pair_same_session : Bool, too_sparse : I64, best_span_s : I64, quartile_best : F64, contrast_best : F64, other_setting_sessions : I64 }

	# Whether a session, over an activities alias `a` and its metrics alias
	# `m`, carries power from a meter: a power best analyze stored, which it
	# reads only from measured watts, or a measured summary average from
	# Strava (Sports.measured_watts_sql) on a session with no stream yet.
	metered_sql : Str, Str -> Str
	metered_sql = |a, m| "(COALESCE(${m}.best_5s_w, 0) > 0 OR (COALESCE(${a}.avg_watts, ${a}.weighted_avg_watts, 0) > 0 AND ${Sports.measured_watts_sql("${a}.device_watts")}))"

	# The days the derivation looks back over (Db.derive_sport_ftp!).
	window_days : I64
	window_days = 60

	# Why a window yields no threshold. A window with two bests and evidence
	# always yields one, so `NotDerived` names the state no count explains.
	Absence : [NoSessions, OtherPlace, ExportOnly, AwaitingStreams, NoPower, NoPace, NoBest, PaceUnreadable, TooSparse, OneBest, NoneHard, NoHrToJudge, NoHardPace, NotDerived, NoHard400, No200, OnePace, NotAllOut, PastRecord]

	absence : Str, Window -> Absence
	absence = |signal, w|
		if w.sessions == 0 and w.other_setting_sessions > 0 {
			OtherPlace
		} else if w.sessions == 0 {
			NoSessions
		} else if w.exported > 0 and w.bests < 2 {
			ExportOnly
		} else if w.awaiting > 0 and w.bests < 2 {
			AwaitingStreams
		} else if signal == "power" and w.signal_sessions == 0 {
			NoPower
		} else if signal == "pace" and w.signal_sessions == 0 {
			NoPace
		} else if w.bests < 2 and w.too_sparse > 0 {
			TooSparse
		} else if w.bests == 0 and (signal == "power" or w.long_signal == 0) {
			NoBest
		} else if signal == "pace" and w.bests < 2 and w.long_signal > w.bests {
			PaceUnreadable
		} else if w.bests == 1 {
			OneBest
		} else if w.bests >= 2 and w.judged > 0 and w.hard == 0 and w.judged == w.bests {
			NoneHard
		} else if w.bests >= 2 and w.judged > 0 and w.hard == 0 {
			NoHrToJudge
		} else if signal == "pace" and w.bests >= 2 and w.judged == 0 and !(Thresholds.pace_contrast_holds(w.contrast_best, w.quartile_best)) {
			NoHardPace
		} else {
			NotDerived
		}

	# Why a swimmer's window yields no critical swim speed, by the rules
	# Thresholds.css_window derives it by: two sessions storing a hard 400 m
	# effort, a separate hard 200 m, and a pair passing
	# Thresholds.css_derived_pair. When no swim's own pair passes, the pair
	# read is the window's fastest 400 m and fastest 200 m
	# (Thresholds.css_window_pair), so the reason judges and names that pair.
	# A window that holds all of them derives one, so `NotDerived` again names
	# the state no count explains. An open-water swim recorded too sparsely
	# for a best is too sparse to time an effort over, so the window names
	# it as `absence` names a sparse session, before the efforts it lacks.
	# A window empty at its own setting while the other holds swims (a pool
	# row while every swim was in open water) names the other, as `absence`
	# does, rather than reading as no swimming at all.
	css_absence : Window -> Absence
	css_absence = |w|
		if w.sessions == 0 and w.other_setting_sessions > 0 {
			OtherPlace
		} else if w.sessions == 0 {
			NoSessions
		} else if w.exported > 0 and w.efforts_400 < 2 {
			ExportOnly
		} else if w.awaiting > 0 and w.efforts_400 < 2 {
			AwaitingStreams
		} else if w.efforts_400 == 0 and w.signal_sessions == 0 {
			NoPace
		} else if w.efforts_400 < 2 and w.too_sparse > 0 {
			TooSparse
		} else if w.efforts_400 == 0 and w.with_hr == 0 {
			NoHrToJudge
		} else if w.efforts_400 == 0 {
			NoHard400
		} else if w.efforts_400 == 1 {
			OneBest
		} else if w.efforts_200 == 0 {
			No200
		} else {
			match Thresholds.css_derived_pair(w.best_400_s, w.best_200_s) {
				Err(NotHard) => OnePace
				Err(NotAllOut) => NotAllOut
				Err(Implausible) => PastRecord
				Ok(_) => NotDerived
			}
		}

	# whether a row's threshold is critical swim speed: a swimmer's pace
	is_css : Str, Str -> Bool
	is_css = |signal, family| signal == "pace" and family == "Swim"

	# why a threshold is absent, by the rule its population derives by
	cause : Str, Str, Window -> Absence
	cause = |signal, family, w| if (is_css(signal, family)) css_absence(w) else absence(signal, w)

	code_name : Absence -> Str
	code_name = |a|
		match a {
			NoSessions => "no_sessions"
			OtherPlace => "other_setting"
			ExportOnly => "export_only"
			AwaitingStreams => "awaiting_streams"
			NoPower => "no_power"
			NoPace => "no_pace"
			NoBest => "no_best"
			PaceUnreadable => "pace_unreadable"
			TooSparse => "too_sparse"
			OneBest => "one_best"
			NoneHard => "none_hard"
			NoHrToJudge => "no_hr_to_judge"
			NoHardPace => "no_hard_pace"
			NotDerived => "not_derived"
			NoHard400 => "no_hard_400"
			No200 => "no_200"
			OnePace => "one_pace"
			NotAllOut => "not_all_out"
			PastRecord => "past_record"
		}

	# every code a reason can carry, "" being a threshold that is set
	reason_codes : List(Str)
	reason_codes = List.map([NoSessions, OtherPlace, ExportOnly, AwaitingStreams, NoPower, NoPace, NoBest, PaceUnreadable, TooSparse, OneBest, NoneHard, NoHrToJudge, NoHardPace, NotDerived, NoHard400, No200, OnePace, NotAllOut, PastRecord], code_name)

	# The threshold a row names, in words: an FTP for power, a threshold pace
	# for speed.
	what : Str -> Str
	what = |signal| if (signal == "power") "an FTP" else "a threshold pace"

	# A value of a signal as it reads: whole watts, or the sport's pace.
	value_text : [Metric, Imperial], Str, Str, F64 -> Str
	value_text = |units, signal, sport, v|
		if signal == "power" {
			"${((v).round_to_i64_try().ok_or(0)).to_str()} W"
		} else {
			"${Units.sport_pace(units, sport, v)} ${(Units.pace_basis(units, sport)).label}"
		}

	# The test kind that sets a population's threshold on a signal, "" where
	# no protocol does (ADR 0020: ftp20 for any power family, 5k for running,
	# css for swimming).
	test_kind_for : Str, Str -> Str
	test_kind_for = |signal, family|
		if signal == "power" {
			"ftp20"
		} else if family == "Run" {
			"5k"
		} else if family == "Swim" {
			"css"
		} else {
			""
		}

	# The sentence saying why a threshold is absent, from the window's counts.
	# `name` is the sport in plain words, `setting` the setting a pace
	# threshold is read at where the family's pace splits by setting
	# (Sports.pace_splits; "" for every other) and `expired` names a marked
	# test past Thresholds.test_in_force_days ("" when there is none).
	sentence : [Metric, Imperial], { signal : Str, sport : Str, name : Str, expired : Str, setting : Str }, Window -> Str
	sentence = |units, r, w| {
		hard_line = Fmt.mmss(Thresholds.effort_hard_s.to_i64_wrap())
		best = value_text(units, r.signal, r.sport, w.best)
		contrast = Fmt.tenths(Fmt.tenths_of(1.0 / Thresholds.pace_contrast))
		body =
			if is_css(r.signal, r.sport) {
				match css_absence(w) {
					OtherPlace => other_place_sentence(r.sport, r.setting, w)
					_ => css_sentence({ name: r.name }, w)
				}
			} else {
				match absence(r.signal, w) {
					OtherPlace => other_place_sentence(r.sport, r.setting, w)
					NoSessions => "no ${r.name} session in the last ${window_days.to_str()} days"
					ExportOnly => exported_sentence(r.name, w.exported, "20-minute best")
					AwaitingStreams => "${w.awaiting.to_str()} ${r.name} ${plural(w.awaiting, "session", "sessions")} in ${window_days.to_str()} days still ${plural(w.awaiting, "waits", "wait")} for ${plural(w.awaiting, "its stream", "their streams")} from Strava, so ${if (w.awaiting == 1) "its" else "their"} 20-minute ${plural(w.awaiting, "best is", "bests are")} not read yet"
					NoPower => if (Sports.erg_paced(r.sport)) "${if (w.sessions == 1) "your one row in ${window_days.to_str()} days recorded no" else if (w.sessions == 2) "neither of your 2 rows in ${window_days.to_str()} days recorded" else "none of your ${w.sessions.to_str()} rows in ${window_days.to_str()} days recorded"} power or distance from the erg's monitor, and a total distance alone holds no 20-minute best" else "${w.sessions.to_str()} ${r.name} ${plural(w.sessions, "session", "sessions")} in ${window_days.to_str()} days, none with power from a power meter"
					NoPace => if (r.setting == "treadmill") "${w.sessions.to_str()} ${r.name} ${plural(w.sessions, "session", "sessions")} in ${window_days.to_str()} days, none with a distance stream" else "${w.sessions.to_str()} ${r.name} ${plural(w.sessions, "session", "sessions")} in ${window_days.to_str()} days, none with a distance stream recorded where its pace counts"
					NoBest => "no ${r.name} session in ${window_days.to_str()} days holds 20 minutes of ${if (r.signal == "power") "power" else "pace that counts"}"
					PaceUnreadable => "${w.bests.to_str()} of ${w.long_signal.to_str()} ${r.name} sessions of 20 minutes or more held an unbroken 20 minutes of pace; a threshold pace needs two"
					TooSparse => "${w.too_sparse.to_str()} of ${w.long_signal.to_str()} ${r.name} sessions of 20 minutes or more ${plural(w.too_sparse, "is", "are")} recorded too sparsely for a best, ${plural(w.too_sparse, "its", "their")} samples a median of more than ${Metrics.max_sample_gap_s.to_str()} s apart; ${what(r.signal)} needs two sessions with a 20-minute best"
					OneBest => "one ${r.name} session in ${window_days.to_str()} days holds a 20-minute best (${best}); ${what(r.signal)} needs two sessions with one"
					NoneHard => "your best 20 minutes, ${best}, spent ${if (w.max_z4_s <= 0) "no time" else "at most ${Fmt.mmss(w.max_z4_s)}"} above zone 3; ${what(r.signal)} needs a 20-minute best with ${hard_line} above zone 3"
					NoHardPace => "${w.bests.to_str()} ${r.name} sessions in ${window_days.to_str()} days hold a 20-minute best and no heart rate to judge one, and among those that are not run/walks the fastest (${value_text(units, r.signal, r.sport, w.contrast_best)}) is not ${contrast} times the speed of a quarter of them (lower quartile ${value_text(units, r.signal, r.sport, w.quartile_best)}), as a hard effort stands beside easy running; ${what(r.signal)} needs one that is"
					NoHrToJudge => "${(w.bests - w.judged).to_str()} of ${w.bests.to_str()} 20-minute bests carry too little heart rate to judge, and none of the rest spent ${hard_line} above zone 3"
					_ => "the ${window_days.to_str()}-day derivation found none"
				}
			}
		if (Str.is_empty(r.expired)) body else "${body}; ${r.expired}"
	}

	# Why a pace threshold read at one setting is absent while the family's
	# sessions in the window were all at the other: the treadmill runs for the
	# outdoor row, the open-water swims for the pool's, and the reverse.
	other_place_sentence : Str, Str, Window -> Str
	other_place_sentence = |sport, setting, w| "${w.other_setting_sessions.to_str()} ${Sports.plain_name(sport)} ${plural(w.other_setting_sessions, "session", "sessions")} in ${window_days.to_str()} days, all of them ${Sports.setting_where(Sports.other_setting(sport, setting))}, whose pace has a threshold of its own, and none ${Sports.setting_where(setting)}"

	# What sets the threshold of a setting whose window holds no session
	# while the other setting holds them.
	other_place_next : Str, Str, Str -> Str
	other_place_next = |family, name, setting| "a session ${Sports.setting_where(setting)} recorded with its distance gives ${name} its pace; ${Sports.setting_name(family, Sports.other_setting(family, setting))}'s threshold reads the sessions ${Sports.setting_where(Sports.other_setting(family, setting))}"

	# A 400 m's speed over a 200 m's, 2 x t200 / t400, in whole hundredths
	# rounded down, so a ratio under Thresholds.css_min_ratio never reads as
	# equal to it.
	speed_ratio_hundredths : F64, F64 -> I64
	speed_ratio_hundredths = |t400, t200| if (t400 > 0.0) (200.0 * t200 / t400 - 0.5).round_to_i64_try().ok_or(0) else 0

	# The sentence saying why a swimmer's critical swim speed is absent, from
	# the window's counts of its 400 m and 200 m efforts.
	css_sentence : { name : Str }, Window -> Str
	css_sentence = |r, w| {
		t400 = Fmt.mmss(w.best_400_s.round_to_i64_try().ok_or(0))
		t200 = Fmt.mmss(w.best_200_s.round_to_i64_try().ok_or(0))
		days = window_days.to_str()
		match css_absence(w) {
			NoSessions => "no ${r.name} session in the last ${days} days"
			ExportOnly => exported_sentence(r.name, w.exported, "400 m or 200 m effort")
			AwaitingStreams => "${w.awaiting.to_str()} ${r.name} ${plural(w.awaiting, "session", "sessions")} in ${days} days still ${plural(w.awaiting, "waits", "wait")} for ${plural(w.awaiting, "its stream", "their streams")} from Strava, so ${if (w.awaiting == 1) "its" else "their"} 400 m and 200 m efforts are not read yet"
			NoPace => "${w.sessions.to_str()} ${r.name} ${plural(w.sessions, "session", "sessions")} in ${days} days, none with a distance stream recorded where its pace counts"
			TooSparse => "${w.too_sparse.to_str()} of ${w.long_signal.to_str()} ${r.name} sessions of 20 minutes or more ${plural(w.too_sparse, "is", "are")} recorded too sparsely to time an effort over, ${plural(w.too_sparse, "its", "their")} samples a median of more than ${Metrics.max_sample_gap_s.to_str()} s apart; critical swim speed needs a hard 400 m in two swims"
			NoHrToJudge => "${w.sessions.to_str()} ${r.name} ${plural(w.sessions, "session", "sessions")} in ${days} days, none with heart rate to judge a 400 m or 200 m effort by"
			NoHard400 => "no ${r.name} session in ${days} days holds a 400 m effort between rests that ended above zone 3"
			OneBest => "one ${r.name} session in ${days} days holds a hard 400 m effort (${t400}); critical swim speed needs two"
			No200 => "${w.efforts_400.to_str()} ${r.name} sessions in ${days} days hold a hard 400 m effort (fastest ${t400}), and none a separate hard 200 m"
			OnePace => "the fastest 200 m (${t200}) is not faster per metre than the fastest 400 m (${t400}), so the two give no critical swim speed"
			NotAllOut => "the fastest 400 m (${t400}) is too slow beside the fastest 200 m (${t200}) for two all-out swims: its speed is ${Fmt.hundredths(speed_ratio_hundredths(w.best_400_s, w.best_200_s))} of the 200 m's, under the ${Fmt.hundredths((Thresholds.css_min_ratio * 100.0).round_to_i64_try().ok_or(0))} all-out pairs reach, so the two give no critical swim speed"
			PastRecord => "the fastest 400 m (${t400}) and 200 m (${t200}) give a speed past the 400 m world record's, so one of them is a recording fault"
			_ => "the ${days}-day derivation found none"
		}
	}

	# What scores a session of a sport whose threshold pace is not set: its
	# heart rate, the athlete's rating, or with neither the athlete's median
	# for the sport (Scoring.fill_load)
	meanwhile_how : Str
	meanwhile_how = "until one is set, a session scores from its heart rate, a rating (`stride rate <id> <1-10>`) or, with neither, your median for the sport"

	# What a session loaded from a Strava export lacks, said in these words
	# on every surface that meets one while no Strava account is connected:
	# the threshold rows of summary, plan, zones, the curves and doctor,
	# doctor's SYNC area and details, and the plan's freshness line.
	no_streams_words : Str
	no_streams_words = "a Strava export carries no second-by-second data"

	# What a surface says where it would count what a sync still fetches,
	# when no Strava account is connected to fetch it.
	export_summary : Str
	export_summary = "no Strava account connected: ${no_streams_words}"

	# Why a threshold is absent when its sessions came from an export:
	# `count` of them, none holding the `best` the derivation reads.
	exported_sentence : Str, I64, Str -> Str
	exported_sentence = |name, count, best| "${count.to_str()} ${name} ${plural(count, "session", "sessions")} in ${window_days.to_str()} days ${plural(count, "holds", "hold")} no ${best}: ${no_streams_words}, and no Strava account is connected to fetch it"

	# The told effort (ADR 0032) that sets a population's threshold, as the
	# command an athlete types, "" for a population no told effort fills:
	# a ride's power, an erg's power, road runs' pace and either swim
	# setting's critical swim speed (Told.population).
	told_how : Str, Str, Str -> Str
	told_how = |signal, population, setting|
		if signal == "power" and population == "Ride" {
			"${Say.own_numbers}`stride tell ride 20min/210W`"
		} else if signal == "power" and population == "Rowing" {
			"${Say.own_numbers}`stride tell row 5000m/21:40`"
		} else if signal == "pace" and population == "Run" and setting == "outdoor" {
			"${Say.own_numbers}`stride tell run 5k/25:00`"
		} else if signal == "pace" and population == "Swim" and setting == "open water" {
			"${Say.own_numbers}`stride tell swim 400m/8:10,200m/3:50 --open-water`"
		} else if signal == "pace" and population == "Swim" {
			"${Say.own_numbers}`stride tell swim 400m/8:10,200m/3:50`"
		} else {
			""
		}

	# What helps a population whose sessions came from an export: the told
	# effort `how` names, whose threshold prices a plan's targets, since no
	# session of the export holds a best to derive one from; the sessions
	# themselves score from their heart rate or a rating either way.
	export_next : Str -> Str
	export_next = |how| {
		scored = "the sessions score from their heart rate or a rating (`stride rate <id> <1-10>`)"
		if (Str.is_empty(how)) scored else "a recent race or best time told to stride (${how}) sets the threshold your plan's targets are read against; ${scored}"
	}

	# What sets a swimmer's critical swim speed.
	css_next : { name : Str }, Window -> Str
	css_next = |r, w| css_next_by(r, css_absence(w))

	# what sets a swimmer's critical swim speed, by why it is absent
	css_next_by : { name : Str }, Absence -> Str
	css_next_by = |r, why|
		match why {
			ExportOnly => export_next("")
			AwaitingStreams => "`stride sync` fetches them, and `stride analyze` reads their efforts"
			NoPace => "GPS or a pool swim recorded with its lengths gives ${r.name} its pace; heart rate scores it meanwhile"
			TooSparse => "a device recording a sample at least every ${Metrics.max_sample_gap_s.to_str()} s, or a pool swim recorded with its lengths, gives a swim its efforts; ${Sports.css_mark}; ${meanwhile_how}"
			NoHrToJudge => "a heart-rate strap recording the swims lets their efforts count, or a marked test: `stride mark <id> css`; ${meanwhile_how}"
			_ => "${Sports.css_mark}; ${meanwhile_how}"
		}

	# What sets the threshold, as a statement of what the engine reads.
	next : { signal : Str, family : Str, name : Str, setting : Str }, Window -> Str
	next = |r, w| if (is_css(r.signal, r.family) and css_absence(w) == OtherPlace) other_place_next(r.family, r.name, r.setting) else if (is_css(r.signal, r.family)) css_next({ name: r.name }, w) else next_by(r, absence(r.signal, w))

	# what sets a threshold other than a swim's, by why it is absent
	next_by : { signal : Str, family : Str, name : Str, setting : Str }, Absence -> Str
	next_by = |r, why| {
		kind = test_kind_for(r.signal, r.family)
		test = if (Str.is_empty(kind)) "" else "`stride mark <id> ${kind}`"
		effort = "one 20-minute effort with ${Fmt.mmss(Thresholds.effort_hard_s.to_i64_wrap())} above zone 3"
		marked = if (Str.is_empty(test)) "${effort} sets it" else "${effort} sets it, or a marked test: ${test}"
		match why {
			ExportOnly => export_next("")
			AwaitingStreams => "`stride sync` fetches them, and `stride analyze` reads their bests"
			NoPower => if (Sports.erg_paced(r.family)) "rowing with the monitor connected sets it, and heart rate scores your rows meanwhile" else "a power meter or smart trainer gives ${r.name} its power; heart rate scores it meanwhile"
			OtherPlace => other_place_next(r.family, r.name, r.setting)
			NoPace => if (r.setting == "treadmill") "a watch or foot pod recording the distance of a treadmill run gives ${r.name} its pace; heart rate scores it meanwhile" else "GPS or a foot pod, outdoors, gives ${r.name} its pace; heart rate scores it meanwhile"
			PaceUnreadable => "a watch recording every second keeps 20 minutes of pace unbroken${if (Str.is_empty(test)) "" else "; a marked test sets one too: ${test}"}"
			TooSparse => "a device recording a sample at least every ${Metrics.max_sample_gap_s.to_str()} s gives a session its bests${if (Str.is_empty(test) or r.signal == "power") "" else "; a marked test, timed over its samples, sets one too: ${test}"}"
			NoHardPace => "20 minutes run well above the easy runs sets it, as does a heart-rate strap judging the runs${if (Str.is_empty(test)) "" else ", or a marked test: ${test}"}; ${meanwhile_how}"
			NoHrToJudge => "the same effort with heart rate recorded sets it${if (Str.is_empty(test)) "" else ", or a marked test: ${test}"}"
			OneBest => "a second session with a 20-minute best sets it, if one of them spent ${Fmt.mmss(Thresholds.effort_hard_s.to_i64_wrap())} above zone 3"
			_ => marked
		}
	}

	plural : I64, Str, Str -> Str
	plural = |n, one, many| if (n == 1) one else many

	# ── one row per threshold ───────────────────────────────────────────
	# What `doctor`, `summary` and the coach read for each threshold stride
	# scores by: the value in force today (0 when absent, `known` saying
	# which), what set it, and, when absent, why and what would set it, with
	# the window counts it was judged from, so `in_units` can word it again.
	# `max_z4_known` is ADR 0009's flag for `max_z4_s`, a seconds count where
	# 0 is a real answer and absence is no judged best. `expired_kind` and
	# `expired_date` name a marked test past its days, empty when none is.
	Row : {
		sport : Str,
		setting : Str,
		name : Str,
		signal : Str,
		known : Bool,
		value : F64,
		source : Str,
		test_kind : Str,
		test_date : Str,
		told_effort : Str,
		told_relation : Str,
		told_date : Str,
		reason_code : Str,
		reason : Str,
		next : Str,
		sessions : I64,
		signal_sessions : I64,
		long_signal : I64,
		awaiting : I64,
		exported : I64,
		bests : I64,
		judged : I64,
		hard : I64,
		best : F64,
		max_z4_s : I64,
		max_z4_known : Bool,
		needed_s : I64,
		window_days : I64,
		expired_kind : Str,
		expired_date : Str,
		with_hr : I64,
		efforts_400 : I64,
		efforts_200 : I64,
		best_400_s : F64,
		best_200_s : F64,
		pair_400_s : F64,
		pair_200_s : F64,
		pair_same_session : Bool,
		too_sparse : I64,
		best_span_s : I64,
		quartile_best : F64,
		contrast_best : F64,
		other_setting_sessions : I64,
		test_due : Bool,
		test_due_code : Str,
		test_due_reason : Str,
	}

	# `test` is the test in force today (value 0 when none), `expired` the
	# newest one past its days ("" when none).
	row : [Metric, Imperial], { sport : Str, setting : Str, signal : Str, value : F64, test : { value : F64, kind : Str, date : Str }, expired : { kind : Str, date : Str } }, Window -> Row
	row = |units, r, w| {
		known : Bool
		known = r.value > 0.0
		from_test = known and Thresholds.test_sets_threshold(r.test.value, r.value)
		max_z4_known : Bool
		max_z4_known = w.judged > 0
		said = {
			sport: r.sport,
			setting: r.setting,
			name: if (r.sport == Sports.on_water_population) "rowing on water" else Sports.setting_name(r.sport, r.setting),
			signal: r.signal,
			known,
			value: r.value,
			source: if (!known) "none" else if (from_test) "test" else "derived",
			test_kind: if (from_test) r.test.kind else "",
			test_date: if (from_test) r.test.date else "",
			told_effort: "",
			told_relation: "",
			told_date: "",
			reason_code: "",
			reason: "",
			next: "",
			sessions: w.sessions,
			signal_sessions: w.signal_sessions,
			long_signal: w.long_signal,
			awaiting: w.awaiting,
			exported: w.exported,
			bests: w.bests,
			judged: w.judged,
			hard: w.hard,
			best: w.best,
			max_z4_s: if (max_z4_known) w.max_z4_s else 0,
			max_z4_known,
			needed_s: Thresholds.effort_hard_s.to_i64_wrap(),
			window_days,
			expired_kind: r.expired.kind,
			expired_date: r.expired.date,
			with_hr: w.with_hr,
			efforts_400: w.efforts_400,
			efforts_200: w.efforts_200,
			best_400_s: w.best_400_s,
			best_200_s: w.best_200_s,
			pair_400_s: w.pair_400_s,
			pair_200_s: w.pair_200_s,
			pair_same_session: w.pair_same_session,
			too_sparse: w.too_sparse,
			best_span_s: w.best_span_s,
			quartile_best: w.quartile_best,
			contrast_best: w.contrast_best,
			other_setting_sessions: w.other_setting_sessions,
			test_due: Bool.False,
			test_due_code: "",
			test_due_reason: "",
		}
		in_units(units, said)
	}

	# the window a row was judged from
	window_of : Row -> Window
	window_of = |r| { sessions: r.sessions, signal_sessions: r.signal_sessions, long_signal: r.long_signal, awaiting: r.awaiting, exported: r.exported, bests: r.bests, judged: r.judged, hard: r.hard, max_z4_s: r.max_z4_s, best: r.best, with_hr: r.with_hr, efforts_400: r.efforts_400, efforts_200: r.efforts_200, best_400_s: r.best_400_s, best_200_s: r.best_200_s, pair_400_s: r.pair_400_s, pair_200_s: r.pair_200_s, pair_same_session: r.pair_same_session, too_sparse: r.too_sparse, best_span_s: r.best_span_s, quartile_best: r.quartile_best, contrast_best: r.contrast_best, other_setting_sessions: r.other_setting_sessions }

	# A row's reason and what sets it, worded in `units` (a pace reads per
	# kilometre or per mile); the code and every count stay as they are.
	in_units : [Metric, Imperial], Row -> Row
	in_units = |units, r| {
		w = window_of(r)
		fam = Sports.population_family(r.sport)
		expired = if (Str.is_empty(r.expired_date)) "" else "your ${r.expired_kind} test on ${r.expired_date} is past its ${Thresholds.test_in_force_days.to_str()} days"
		if r.known {
			{ ..r, reason_code: "", reason: "", next: if (r.source == Scoring.unjudged_source) settle({ signal: r.signal, sport: r.sport, setting: r.setting }) else "" }
		} else {
			why = cause(r.signal, fam, w)
			then = if (why == ExportOnly) export_next(told_how(r.signal, r.sport, r.setting)) else next({ signal: r.signal, family: fam, name: r.name, setting: r.setting }, w)
			{ ..r, reason_code: code_name(why), reason: sentence(units, { signal: r.signal, sport: fam, name: r.name, expired, setting: r.setting }, w), next: then }
		}
	}

	# How a set threshold reads: its value, and where it came from.
	value_line : [Metric, Imperial], Row -> Str
	value_line = |units, r| {
		label = if (r.signal == "power") "FTP" else "pace"
		if (r.known) "${label} ${value_text(units, r.signal, Sports.population_family(r.sport), r.value)}" else "no ${label}"
	}

	# A row whose threshold a told effort sets (ADR 0032): neither a marked
	# test nor a derivation heart rate judged sets it today, and no unjudged
	# derivation stands above it, so its source is `self_reported`, with the
	# athlete's words beside it. `effort` is the effort in plain words, empty
	# when no told effort fills the row. A row the derivation sets where
	# heart rate judged none of its bests (`unjudged`, Db.told_filling!)
	# carries the source `unjudged` and, as its `next`, what settles it.
	with_told : Row, { effort : Str, relation : Str, date : Str }, Bool -> Row
	with_told = |r, t, unjudged|
		if r.known and r.source == "derived" and !(Str.is_empty(t.effort)) {
			{ ..r, source: Scoring.self_reported_source, told_effort: t.effort, told_relation: t.relation, told_date: t.date }
		} else if r.known and r.source == "derived" and unjudged and !(is_css(r.signal, Sports.population_family(r.sport))) {
			{ ..r, source: Scoring.unjudged_source, next: settle({ signal: r.signal, sport: r.sport, setting: r.setting }) }
		} else {
			r
		}

	# ── whether a new test is due ─────────────────────────────────────
	# One answer for every surface (ADR 0020's update of 2026-12-30): a set
	# threshold is due a new test when no marked test of its population is
	# in force and the critical power or speed fit over the last
	# `test_due_days` is not one core Fit accepts, the evidence that the
	# window's bests were flat out; a threshold heart rate judged none of
	# the bests behind (`unjudged`) is due one too, since nothing confirms
	# it. A told threshold stands until a measured one replaces it (ADR
	# 0032), a marked test in force is the evidence itself, and an absent
	# threshold has its own reason, so none of them is due one. The days
	# are fixed, not the reader's: a curve's default window (ADR 0004) and
	# the days a marked test stays in force (ADR 0020), so a threshold
	# reads the same on every page and in every command.
	TestDue : { due : Bool, code : Str, reason : Str, next : Str }

	no_test_due : TestDue
	no_test_due = { due: Bool.False, code: "", reason: "", next: "" }

	test_due_days : I64
	test_due_days = Thresholds.test_in_force_days

	# the verb a session of a family is done by
	effort_verb : Str -> Str
	effort_verb = |sport| {
		fam = Sports.canonical(Sports.population_family(sport))
		if (sport == "Hike") "hike" else if (fam == "Ride") "ride" else if (fam == "Rowing") "row" else if (fam == "Run") "run" else if (fam == "Walk") "walk" else if (fam == "Swim") "swim" else "go"
	}

	# the fit's bests named by their durations: "your 5, 10 and 20-minute
	# bests", "your 5 and 20-minute bests", "your 20-minute best"
	bests_named : List(I64) -> Str
	bests_named = |secs| {
		mins = List.map(secs, |s| (s // 60).to_str())
		n = List.len(mins)
		joined =
			if (n <= 1) Str.join_with(mins, "")
			else "${Str.join_with(List.take_first(mins, n - 1), ", ")} and ${(List.last(mins)) ?? ""}"
		if (n == 1) "your ${joined}-minute best" else "your ${joined}-minute bests"
	}

	# The answer for one threshold: `fit_status` is the fit's status over
	# the days (`fitted` when core Fit accepts it), or for critical swim
	# speed the status of the days' 400 m and 200 m efforts (Db.css_status!);
	# of the 5-, 10- and 20-minute rungs that hold a best, `hard` names those
	# that stand for a flat-out effort, the ones the fit reads, `unhard` those
	# heart rate judged not hard, and `unjudged` those with too little heart
	# rate to judge, in seconds;
	# `test_in_force` whether a marked test of the population is.
	test_due : { known : Bool, source : Str, signal : Str, sport : Str, next : Str, test_in_force : Bool, fit_status : Str, hard : List(I64), unhard : List(I64), unjudged : List(I64) } -> TestDue
	test_due = |t| {
		pace = t.signal == "pace"
		thr_name = if (pace) "threshold pace" else "FTP"
		swim = is_css(t.signal, Sports.population_family(t.sport))
		verb = effort_verb(t.sport)
		noun = if (verb == "go") "session" else verb
		days = test_due_days.to_str()
		one = |xs| List.len(xs) == 1
		not_flat = |xs| "${bests_named(xs)} of the last ${days} days ${if (one(xs)) "was" else "were"} not flat out by heart rate"
		to_judge = |xs| "had too little heart rate to judge ${if (one(xs)) "it" else "them"}"
		if !(t.known) or t.source == Scoring.self_reported_source or t.test_in_force or t.source == "test" {
			no_test_due
		} else if t.source == Scoring.unjudged_source {
			{ due: Bool.True, code: Scoring.unjudged_source, reason: "heart rate judged none of the bests behind it, so it may stand on easy sessions", next: t.next }
		} else if t.fit_status == "fitted" {
			no_test_due
		} else {
			reason =
				if (t.fit_status == "css_too_few") "stride found fewer than two hard 400 m swims, or no hard 200 m, in the last ${days} days"
				else if (t.fit_status == "css_not_hard") "your fastest 400 m and 200 m of the last ${days} days are too close in pace for both to be flat out"
				else if (t.fit_status == "css_not_all_out") "your fastest 400 m of the last ${days} days is too slow beside your 200 m to have been flat out"
				else if (t.fit_status == "css_implausible") "your fastest 400 m and 200 m of the last ${days} days give a pace no swimmer holds, so stride doesn't use them"
				else if (t.fit_status == "too_few_bests") "stride has fewer than two of your 5, 10 and 20-minute bests from the last ${days} days, so it can't check your ${thr_name} yet"
				else if (t.fit_status == "no_hard_effort" and List.is_empty(t.unjudged)) not_flat(t.unhard)
				else if (t.fit_status == "no_hard_effort" and List.is_empty(t.unhard)) "${bests_named(t.unjudged)} of the last ${days} days ${to_judge(t.unjudged)}"
				else if (t.fit_status == "no_hard_effort") "${not_flat(t.unhard)}, and ${bests_named(t.unjudged)} ${to_judge(t.unjudged)}"
				else if (t.fit_status == "implausible") "${bests_named(t.hard)} of the last ${days} days are too far apart for ${if (List.len(t.hard) > 2) "all of them" else "both"} to have been flat out"
				else "${bests_named(t.hard)} of the last ${days} days don't fit one curve, so stride can't read a threshold from them"
			how =
				if (swim) "a 400 m and a 200 m swum flat out set a new one"
				else if (pace) "a 20-minute ${noun} as hard as you can hold, without stopping, sets a new threshold pace"
				else "a 20-minute ${noun} as hard as you can hold sets a new FTP"
			{ due: Bool.True, code: t.fit_status, reason, next: how }
		}
	}

	# a row with its test-due answer: a due row carries the reason and, as
	# its next step, what sets a new one
	with_test_due : Row, TestDue -> Row
	with_test_due = |r, d| if (d.due) { ..r, test_due: Bool.True, test_due_code: d.code, test_due_reason: d.reason, next: d.next } else r

	# What settles a threshold heart rate judged none of the bests behind
	# (Thresholds.unjudged_sql), on a population: heart rate recorded
	# through one hard session, or a test of the population's kind or a
	# recent race or best time told to stride, where a told effort sets the
	# population's threshold (told_how). Each replaces it, or a told effort
	# outranks it, so the step names what the engine reads, not what to
	# train. Why it needs settling is the evidence beside it (set_line).
	settle : { signal : Str, sport : Str, setting : Str } -> Str
	settle = |r| {
		fam = Sports.population_family(r.sport)
		kind = test_kind_for(r.signal, fam)
		how = told_how(r.signal, r.sport, r.setting)
		test = (List.first(List.keep_if(Say.tests, |t| t.kind == kind))).map_ok(|t| t.words) ?? ""
		told = List.join([if (Str.is_empty(test)) [] else [test], if (Str.is_empty(how)) [] else ["recent race or best time"]])
		listed =
			match told {
				[] => ""
				[one] if Str.is_empty(how) => ", or ${one} (${Say.mark(kind)})"
				[one] => ", or a ${one}"
				_ => ", or ${Str.join_with(List.drop_last(told, 1), ", ")}, ${List.last(told) ?? ""}"
			}
		by = if (Str.is_empty(how)) "" else " told to stride (${how})"
		ways = if (Str.is_empty(listed)) "a heart-rate strap on one hard session settles it" else "a heart-rate strap on one hard session${listed}${by}, settles it"
		ways
	}

	# why a threshold heart rate judged none of the bests behind may stand
	# on easy sessions, in the sport's own words
	unjudged_why : Str -> Str
	unjudged_why = Say.unconfirmed_why

	set_line : [Metric, Imperial], Row -> Str
	set_line = |units, r|
		if r.source == "test" {
			"from your ${r.test_kind} test on ${r.test_date}"
		} else if r.source == Scoring.self_reported_source {
			"from what you told stride: ${r.told_effort} on ${r.told_date}, through ${r.told_relation}; a hard session heart rate judges, a marked test or a best above it replaces it"
		} else if r.source == Scoring.unjudged_source {
			"from your best 20 minutes in ${window_days.to_str()} days, ${value_text(units, r.signal, Sports.population_family(r.sport), r.best)}, on ${Say.sessions_of(Sports.population_family(Sports.canonical(r.sport)))} with too little heart rate to judge them"
		} else if is_css(r.signal, Sports.population_family(r.sport)) {
			t400 = Fmt.mmss(r.pair_400_s.round_to_i64_try().ok_or(0))
			t200 = Fmt.mmss(r.pair_200_s.round_to_i64_try().ok_or(0))
			if (r.pair_same_session) "from your 400 m (${t400}) and 200 m (${t200}) in one swim within ${window_days.to_str()} days" else "from your fastest 400 m (${t400}) and 200 m (${t200}) in ${window_days.to_str()} days"
		} else {
			"from your best 20 minutes in ${window_days.to_str()} days, ${value_text(units, r.signal, Sports.population_family(r.sport), r.best)}"
		}

	# ── what easy training shows ───────────────────────────────────────
	# The window every marker reads, counted back from today.
	marker_days : I64
	marker_days = 90

	# One steady session as the efficiency trend reads it: its day number,
	# the progress row `progress` scores (Progress.lens_score), so a session's
	# efficiency is the number `progress` shows for it, where it was
	# recorded: "indoor" where its speed does not count (Sports.speed_counts_sql:
	# a trainer, a treadmill, a virtual sport), "water" for a row on the
	# water (Sports.on_water_sql), "" otherwise, and its working stretches'
	# speed a heartbeat (WorkRest), which a run's efficiency reads.
	Steady : { day : I64, row : Progress.ProgressRow, place : Str, work : WorkBeat }

	# The working stretches' metres a minute a heartbeat, the unit
	# Progress.lens_score's speed lens reads, known when their speed and
	# heart rate both are.
	WorkBeat : { per_beat : F64, known : Bool }

	work_beat : { speed : F64, hr : F64, known : Bool } -> WorkBeat
	work_beat = |w| if (w.known and Metrics.valid_hr(w.hr) and w.speed > 0.0) { per_beat: w.speed * 60.0 / w.hr, known: Bool.True } else { per_beat: 0.0, known: Bool.False }

	# Watts or speed per heartbeat on steady sessions of the sport and place
	# with the most of them, the earlier half of the marker window against
	# the later half, each the median of its sessions. Indoor and outdoor
	# sessions of one sport are read apart, so a season moving indoors is not
	# a change in fitness. A run's speed a heartbeat is its working
	# stretches' alone, so a run/walk that walks less is not read as running
	# more efficiently, and a run without a working reading is left out.
	# Known when each half holds two scored sessions. `lens` is "power"
	# (normalized power per beat) or "speed" (metres per minute per beat),
	# the richer one the sessions carry. When it is not known, `reason_code`
	# and `reason` say why (ADR 0009): `too_few` from the sessions read here,
	# or, once the window's steady sessions are counted (steady_cause), the
	# cause they show.
	Efficiency : { known : Bool, sport : Str, setting : Str, name : Str, lens : Str, early : F64, late : F64, delta_pct : F64, early_sessions : I64, late_sessions : I64, since : Str, reason_code : Str, reason : Str }

	efficiency : List(Steady), I64 -> Efficiency
	efficiency = |sessions, today| efficiency_across(sessions, today - marker_days // 2)

	# The same trend with the halves split at day `mid`: the sessions before
	# it against those from it on, so a surface comparing two windows of its
	# own (the power tab's) reads them with this one rule.
	efficiency_across : List(Steady), I64 -> Efficiency
	efficiency_across = |sessions, mid| {
		none = { known: Bool.False, sport: "", setting: "", name: "", lens: "", early: 0.0, late: 0.0, delta_pct: 0.0, early_sessions: 0, late_sessions: 0, since: "", reason_code: "too_few", reason: "no steady session carries both heart rate and a reading of its power or speed" }
		keys = List.fold(sessions, [], |acc, s| if (List.contains(acc, { sport: s.row.sport, place: s.place })) acc else List.append(acc, { sport: s.row.sport, place: s.place }))
		scored = List.map(
			keys,
			|k| {
				mine = List.keep_if(sessions, |s| s.row.sport == k.sport and s.place == k.place)
				lens = Progress.progress_lens(List.map(mine, |s| s.row))
				values = List.keep_oks(
					mine,
					|s|
						match lens {
							Ef => Progress.lens_score(Ef, s.row).map_ok(|v| { day: s.day, date: s.row.date, v })
							SpeedHr => speed_beat(s).map_ok(|v| { day: s.day, date: s.row.date, v })
							_ => Err(Unscorable)
						},
				)
				{ sport: k.sport, place: k.place, lens: if (lens == Ef) "power" else "speed", values }
			},
		)
		best = List.fold(
			scored,
			Err({}),
			|acc, s| match acc {
				Ok(b) if List.len(b.values) >= List.len(s.values) => acc
				_ => if (List.is_empty(s.values)) acc else Ok(s)
			},
		)
		match best {
			Err(_) => none
			Ok(b) => {
				early = List.keep_if(b.values, |v| v.day < mid)
				late = List.keep_if(b.values, |v| v.day >= mid)
				e = Intervals.median_f64(List.map(early, |v| v.v))
				l = Intervals.median_f64(List.map(late, |v| v.v))
				known : Bool
				known = List.len(early) >= 2 and List.len(late) >= 2 and e > 0.0
				since = List.fold(early, { day: mid, date: "" }, |acc, v| if (v.day < acc.day) { day: v.day, date: v.date } else acc)
				name = steady_name(b.sport, b.place)
				n_early = List.len(early).to_i64_wrap()
				n_late = List.len(late).to_i64_wrap()
				{
					known,
					sport: b.sport,
					setting: b.place,
					name,
					lens: b.lens,
					early: e,
					late: l,
					delta_pct: if (known) (l - e) / e * 100.0 else 0.0,
					early_sessions: n_early,
					late_sessions: n_late,
					since: since.date,
					reason_code: if (known) "" else "too_few",
					reason: if (known) "" else "${n_early.to_str()} steady ${name} ${plural(n_early, "session", "sessions")} in the earlier half and ${n_late.to_str()} in the later carry heart rate and a reading of its ${b.lens}; the trend needs two in each",
				}
			}
		}
	}

	# A curve's trend for the sport word the athlete typed: none for a family
	# stride knows and the markers never read (word_not_read), with that as
	# its reason, since no count of its sessions would set it; else
	# efficiency_across over its sessions, whatever the word.
	sport_efficiency : Str, List(Steady), I64 -> Efficiency
	sport_efficiency = |sport, sessions, mid|
		if word_not_read(sport) {
			name = word_name(sport)
			{ known: Bool.False, sport, setting: "", name, lens: "", early: 0.0, late: 0.0, delta_pct: 0.0, early_sessions: 0, late_sessions: 0, since: "", reason_code: "sport_not_read", reason: "power or speed per heartbeat is read only from rides, runs, rows and swims, not from ${name}" }
		} else {
			efficiency_across(sessions, mid)
		}

	# A typed sport word in plain words: the sport it spells, in any case,
	# named as core Sports.plain_name names it (a hike reads hiking), else
	# the family it names (a family word reads its family).
	word_name : Str -> Str
	word_name = |word| {
		lower = Str.with_ascii_lowercased(word)
		match List.first(List.keep_if(List.join(List.map(Sports.families, |f| f.sports)), |s| Str.with_ascii_lowercased(s) == lower)) {
			Ok(s) => Sports.plain_name(s)
			Err(_) => steady_name(word_family(word), "")
		}
	}

	# The family a typed sport word names, the way the curve commands read
	# it: a family word (`bike`, `row`) or any member's spelling in any case,
	# and the rows on the water's population as rowing (core
	# Sports.power_population, Sports.population_family); a word outside
	# every family passes through.
	word_family : Str -> Str
	word_family = |word| Sports.population_family(Sports.power_population(word))

	# Whether a typed sport word names a family stride knows (core
	# Sports.families) that the markers never read; a word outside every
	# family, a misspelling among them, is not known to be one.
	word_not_read : Str -> Bool
	word_not_read = |word| {
		fam = word_family(word)
		known = List.any(Sports.families, |f| List.first(f.sports) == Ok(fam))
		known and !(List.contains(read_families, fam))
	}

	# a steady session's speed a heartbeat: a run's working stretches', any
	# other sport's whole session
	speed_beat : Steady -> Try(F64, [Unscorable])
	speed_beat = |s|
		if Sports.canonical(s.row.sport) == "Run" {
			if (s.work.known) Ok(s.work.per_beat) else Err(Unscorable)
		} else {
			Progress.lens_score(SpeedHr, s.row)
		}

	# a sport as the efficiency trend names it, with where it was recorded
	# (core Sports.place_name, which the window's career view names it by)
	steady_name : Str, Str -> Str
	steady_name = Sports.place_name

	# ── why neither marker can read ────────────────────────────────────
	# The marker window's steady sessions by sport type, over every sport:
	# those of 20 minutes or more that the activity_intensity view does not
	# call hard, the population Report.steady_sessions! narrows to the
	# families the markers read. Each counts the sessions with heart rate
	# (Metrics.usable_hr_sql), with an output to set it against (power, or a
	# distance; a ride's power alone, since a rider's speed follows the
	# terrain), and with both. `unjudged` counts the sport's sessions of 20
	# minutes or more whose split stands on an unjudged threshold (the view's
	# `unjudged`), which are not among them: whether they were steady is not
	# known.
	SteadyCount : { sport : Str, sessions : I64, with_hr : I64, with_output : I64, with_both : I64, unjudged : I64 }

	# The families efficiency and durability read: rides, runs, rows and
	# swims. Walking and hiking are not among them. Efficiency Factor and
	# Pa:HR (Friel; Allen and Coggan) are defined on a ride's power and a
	# run's pace, and no published method reads them from walking speed. A
	# walk's energy cost a metre is lowest near an easy pace and rises on
	# either side of it (Ralston 1958), and rises steeply with grade (Minetti
	# et al. 2002), so a walk's speed per heartbeat reads its pace and route
	# more than the walker's aerobic fitness.
	read_families : List(Str)
	read_families = ["Ride", "Run", "Rowing", "Swim"]

	marker_reads : Str -> Bool
	marker_reads = |sport| List.contains(read_families, Sports.canonical(sport))

	# Why the window's steady sessions give neither marker anything to read.
	# `Readable` when a session of a family they read carries both heart rate
	# and an output, and each marker's own reason then stands. Otherwise, in
	# order: no steady session at all, with sessions whose split stands on an
	# unjudged threshold (Unjudged) or without; steady sessions of sports they do not
	# read carrying both (walks and hikes with GPS and a strap), with their
	# names and count; steady sessions with heart rate and nothing to set it
	# against (a class, an elliptical, a lift); and steady sessions without
	# heart rate.
	SteadyCause : [Readable, NoSteady, Unjudged(List(Str), I64), NotRead(List(Str), I64), NoOutput(List(Str), I64), NoHr(I64)]

	steady_cause : List(SteadyCount) -> SteadyCause
	steady_cause = |counts| {
		sum = |rows, f| List.fold(rows, 0, |n, r| n + f(r))
		names = |rows| dedup(List.map(rows, |r| Sports.plain_name(r.sport)))
		read = List.keep_if(counts, |c| marker_reads(c.sport))
		unread_both = List.keep_if(counts, |c| !(marker_reads(c.sport)) and c.with_both > 0)
		hr_only = List.keep_if(counts, |c| c.with_hr > c.with_both)
		total = sum(counts, |c| c.sessions)
		unjudged = sum(counts, |c| c.unjudged)
		if total == 0 and unjudged > 0 {
			Unjudged(List.map(List.keep_if(counts, |c| c.unjudged > 0), |c| c.sport), unjudged)
		} else if total == 0 {
			NoSteady
		} else if sum(read, |c| c.with_both) > 0 {
			Readable
		} else if !(List.is_empty(unread_both)) {
			NotRead(names(unread_both), sum(unread_both, |c| c.with_both))
		} else if !(List.is_empty(hr_only)) {
			NoOutput(names(hr_only), sum(hr_only, |c| c.with_hr - c.with_both))
		} else {
			NoHr(total)
		}
	}

	# "walking", "walking and hiking", "walking, hiking and strength"
	and_list : List(Str) -> Str
	and_list = |xs|
		match xs {
			[] => ""
			[one] => one
			_ => "${Str.join_with(List.drop_last(xs, 1), ", ")} and ${(List.last(xs)).ok_or("")}"
		}

	cause_code : SteadyCause -> Str
	cause_code = |c|
		match c {
			Readable => ""
			NoSteady => "no_sessions"
			Unjudged(_, _) => "split_unjudged"
			NotRead(_, _) => "sport_not_read"
			NoOutput(_, _) => "no_output"
			NoHr(_) => "no_hr"
		}

	# the cause in one sentence, the same for both markers
	cause_reason : SteadyCause -> Str
	cause_reason = |c| {
		days = marker_days.to_str()
		some = |n, ns| "${n.to_str()} steady ${and_list(ns)} ${plural(n, "session", "sessions")} in ${days} days ${plural(n, "carries", "carry")}"
		match c {
			Readable => ""
			NoSteady => "no session in ${days} days was steady, 20 minutes or more and not hard, the sessions efficiency and durability read"
			Unjudged(sports, n) => Say.cant_tell("whether ${if (n == 1) "your one session" else "your ${n.to_str()} sessions"} of 20 minutes or more in ${days} days ${plural(n, "was", "were")} steady", "${Sports.no_hard_effort(sports)} to compare ${plural(n, "it", "them")} with")
			NotRead(ns, n) => "${some(n, ns)} heart rate and speed, and efficiency and durability read only rides, runs, rows and swims"
			NoOutput(ns, n) => "${some(n, ns)} heart rate and no power or speed to set it against"
			NoHr(n) => if (n == 1) "the one steady session in ${days} days carries no heart rate" else "none of the ${n.to_str()} steady sessions in ${days} days carries heart rate"
		}
	}

	# The sports whose steady sessions wait on an unjudged threshold, which is
	# why neither marker has a reading; none for any other cause.
	unjudged_sports : List(SteadyCount) -> List(Str)
	unjudged_sports = |counts|
		match steady_cause(counts) {
			Unjudged(sports, _) => sports
			_ => []
		}

	# What gives an absent marker its reading, by its reason code and, for
	# sessions that wait on an unjudged threshold, their sports, whose told
	# effort it names; "" for a known one.
	marker_next : Str, List(Str) -> Str
	marker_next = |code, sports|
		match code {
			"no_sessions" => "a ride, run, row or swim of 20 minutes or more that is not hard, recorded with heart rate, is what they read"
			"sport_not_read" => "a steady ride, run, row or swim of 20 minutes or more, recorded with heart rate, is what they read"
			"no_output" => "a steady ride, run, row or swim recorded with heart rate and power or a distance is what they read"
			"no_hr" => "a heart-rate strap, or a watch recording heart rate, gives them one"
			"split_unjudged" => "heart rate recorded through a steady session gives them one; a recent race or best time told to stride (${Say.tell_for(sports)}), or a heart-rate strap on one hard session, says which sessions were steady"
			"too_few" => "two steady sessions of one sport with heart rate in each half of ${marker_days.to_str()} days set it"
			"no_drift" => "a steady session recorded with heart rate and power, or a run or swim with speed, gives a drift reading"
			"output_not_held" => "a steady session whose second half holds its first half's output within ${Fmt.tenths(Fmt.tenths_of(steady_output_pct))}% gives one"
			_ => ""
		}

	# Efficiency as doctor and summary carry it: its own reason while a
	# family it reads holds steady sessions with heart rate and an output,
	# else the cause the window's steady sessions show.
	efficiency_marker : Efficiency, List(SteadyCount) -> Efficiency
	efficiency_marker = |e, counts|
		if e.known {
			e
		} else {
			match steady_cause(counts) {
				Readable => e
				c => { ..e, reason_code: cause_code(c), reason: cause_reason(c) }
			}
		}

	# ── how much of each session is work ───────────────────────────────
	# One session whose share of work is told (WorkRest): its day number and
	# date, its sport, where it was recorded (as Steady names it), its
	# working and read seconds, its longest continuous working stretch, and
	# whether it was scored against a threshold, an FTP or a threshold pace.
	WorkSession : { day : I64, date : Str, sport : Str, place : Str, working_s : I64, read_s : I64, longest_s : I64, scored : Bool }

	# The share of each session that is work, and how it moved, for an
	# athlete who began the window as a beginner: in a sport and place whose
	# sessions of the window's earlier half were all scored against no
	# threshold (ADR 0024's beginner), every session of it is read, those
	# after a threshold sets one included, so the later half is the same
	# athlete's sessions of the same kind as the earlier. Of the sports and
	# places trained with rests, the one with the most sessions: the median
	# share of the earlier half against the later, and the longest
	# continuous working stretch in each. Known when each half holds two
	# sessions, the earlier half's median share is under `work_rest_pct`
	# and none of its sessions was scored against a threshold; otherwise
	# `reason_code` and `reason` say why (ADR 0009), for the sport and place
	# with the most sessions: `no_sessions`, `too_few`, `no_rests`, or
	# `threshold`, the earlier half holding a session scored against a
	# threshold, with the date of the first; and `next` names the sessions
	# that would measure it (work_share_next).
	WorkShare : { known : Bool, sport : Str, setting : Str, name : Str, verb : Str, early_pct : F64, late_pct : F64, early_longest_s : I64, late_longest_s : I64, early_sessions : I64, late_sessions : I64, since : Str, reason_code : Str, reason : Str, next : Str }

	# What measures a work share doctor could not: a session of a sport
	# WorkRest reads, for an athlete with none; two of the sport's sessions
	# in each half, for one with too few; its sessions with rests between
	# their efforts, for one trained without rests. An athlete scored against
	# a threshold from the window's start is not the beginner the marker
	# follows, so nothing measures it: "". `name` is the sport in words.
	work_share_next : Str, Str -> Str
	work_share_next = |code, name|
		if (code == "no_sessions") "a run, row, swim, ride, walk or hike recorded with its cadence, distance, laps or power measures it; gym sessions carry no work share"
		else if (code == "too_few") "two ${name} sessions in each half of ${marker_days.to_str()} days measure it"
		else if (code == "no_rests") "${name} sessions with rests between their efforts measure it"
		else ""

	# the median share of work, in percent, at and above which a sport's
	# sessions are trained without rests
	work_rest_pct : F64
	work_rest_pct = 90.0

	work_share : List(WorkSession), I64 -> WorkShare
	work_share = |sessions, today| {
		none = { known: Bool.False, sport: "", setting: "", name: "", verb: "", early_pct: 0.0, late_pct: 0.0, early_longest_s: 0, late_longest_s: 0, early_sessions: 0, late_sessions: 0, since: "", reason_code: "no_sessions", reason: "no session in ${marker_days.to_str()} days was read as working and resting with its share told", next: work_share_next("no_sessions", "") }
		read = List.keep_if(sessions, |s| s.read_s > 0)
		keys = List.fold(read, [], |acc, s| if (List.contains(acc, { sport: s.sport, place: s.place })) acc else List.append(acc, { sport: s.sport, place: s.place }))
		mid = today - marker_days // 2
		shares = List.map(
			keys,
			|k| {
				mine = List.keep_if(read, |s| s.sport == k.sport and s.place == k.place)
				early = List.keep_if(mine, |s| s.day < mid)
				late = List.keep_if(mine, |s| s.day >= mid)
				pct = |s| 100.0 * I64.to_f64(s.working_s) / I64.to_f64(s.read_s)
				e = Intervals.median_f64(List.map(early, pct))
				longest = |xs| List.fold(xs, 0, |m, s| I64.max(m, s.longest_s))
				first_scored = List.fold(early, { day: today + 1, date: "" }, |acc, s| if (s.scored and s.day < acc.day) { day: s.day, date: s.date } else acc)
				name = steady_name(k.sport, k.place)
				why =
					if List.len(early) < 2 or List.len(late) < 2 {
						{ code: "too_few", text: "fewer than two ${name} sessions in one half of ${marker_days.to_str()} days" }
					} else if e >= work_rest_pct {
						{ code: "no_rests", text: "${name} sessions are ${work_rest_pct.round_to_i64_try().ok_or(0).to_str()}% work or more, trained without rests" }
					} else if !(Str.is_empty(first_scored.date)) {
						{ code: "threshold", text: "${name} sessions scored against a threshold since ${first_scored.date}; the work share follows an athlete who began the window without one" }
					} else {
						{ code: "", text: "" }
					}
				since = List.fold(early, { day: today + 1, date: "" }, |acc, s| if (s.day < acc.day) { day: s.day, date: s.date } else acc)
				{
					known: Str.is_empty(why.code),
					sport: k.sport,
					setting: k.place,
					name,
					verb: WorkRest.verb(k.sport),
					early_pct: e,
					late_pct: Intervals.median_f64(List.map(late, pct)),
					early_longest_s: longest(early),
					late_longest_s: longest(late),
					early_sessions: List.len(early).to_i64_wrap(),
					late_sessions: List.len(late).to_i64_wrap(),
					since: since.date,
					reason_code: why.code,
					reason: why.text,
					next: work_share_next(why.code, name),
				}
			},
		)
		# of the sports trained with rests, the one with the most sessions;
		# with none known, the reason of the one with the most sessions
		count = |w| w.early_sessions + w.late_sessions
		List.fold(
			shares,
			none,
			|acc, w|
				if w.known {
					if (!(acc.known) or count(w) > count(acc)) w else acc
				} else if !(acc.known) and (acc.reason_code == "no_sessions" or count(w) > count(acc)) {
					w
				} else {
					acc
				},
		)
	}

	# "running 75% of each running session, from 46% in September; longest
	# continuous 35:00, from 8:00", "" when not known
	work_share_line : WorkShare -> Str
	work_share_line = |w|
		if w.known {
			whole = |p| p.round_to_i64_try().ok_or(0).to_str()
			"${w.verb} ${whole(w.late_pct)}% of each ${w.name} session, from ${whole(w.early_pct)}% in ${Dates.month_name(w.since)}; longest continuous ${Fmt.mmss(w.late_longest_s)}, from ${Fmt.mmss(w.early_longest_s)}"
		} else {
			""
		}

	# The trend in one word, a change inside two percent reading as holding.
	trend_word : Efficiency -> Str
	trend_word = |e|
		if (!e.known) "" else if (e.delta_pct >= 2.0) "growing" else if (e.delta_pct <= -2.0) "falling" else "holding"

	efficiency_line : Efficiency -> Str
	efficiency_line = |e|
		if e.known {
			per = if (e.lens == "power") "power" else "speed"
			"${signed_pct(e.delta_pct)} ${per} per heartbeat on steady ${e.name} since ${Dates.month_name(e.since)}"
		} else {
			""
		}

	signed_pct : F64 -> Str
	signed_pct = |p| {
		n = (p).round_to_i64_try().ok_or(0)
		"${if (n > 0) "+" else ""}${n.to_str()}%"
	}

	# Heart-rate drift on the longest steady session of the window that held
	# its output. Under five percent is Friel's mark of an established aerobic
	# base: the second half cost few more heartbeats than the first.
	#
	# The drift and the output change are read from the session's settled
	# part, its halves after the warm-up (Durability.durability_halves), over the
	# series analyze scored it from: power, or for a run or swim its speed.
	# Aerobic decoupling (Friel's Pa:HR) is defined on a steady output. When
	# the output itself changes between the halves, the ratio moves with it
	# whatever the heart did, so an easier second half at the same heart rate
	# reads as drift. A session is therefore read only when its second half's
	# mean output is within `steady_output_pct` of its first half's. Friel and
	# TrainingPeaks' Pa:HR guidance describe the measure on steady aerobic
	# efforts, and Maunder et al. (2021) frame durability as the deterioration
	# of physiological characteristics over prolonged exercise; none of them
	# gives a number for how far the halves' output may differ. The tolerance
	# is therefore a labelled best approximation (ADR 0026): the size of the
	# mark the drift is read against, so the output change it lets through is
	# never larger than that mark.
	#
	# When no session qualifies the marker is absent with its reason
	# (ADR 0009): `no_drift` when no steady session in the window has a drift
	# reading (it needs heart rate and power, or speed for a run or swim), and
	# `output_not_held` when none that has a reading held its output within
	# the tolerance between its halves. durability_marker replaces `no_drift`
	# with the cause the window's steady sessions show when no session of a
	# family it reads carries heart rate and an output (steady_cause).
	Durability : { known : Bool, drift_pct : F64, output_change_pct : F64, sport : Str, name : Str, date : Str, moving_time : I64, held : Bool, reason_code : Str, reason : Str }

	durability_mark_pct : F64
	durability_mark_pct = 5.0

	steady_output_pct : F64
	steady_output_pct = 5.0

	# One steady session with a drift reading: its drift and how far its
	# output moved between the same halves, both after its warm-up
	# (`output_known` False when those halves could not be read, which never
	# qualifies it).
	DriftSession : { date : Str, sport : Str, moving_time : I64, drift_pct : F64, output_change_pct : F64, output_known : Bool }

	# whether a session's halves held the same output
	output_held : DriftSession -> Bool
	output_held = |s| s.output_known and (s.output_change_pct).abs() <= steady_output_pct

	durability : List(DriftSession) -> Durability
	durability = |sessions| {
		longest = List.fold(
			List.keep_if(sessions, output_held),
			Err({}),
			|acc, s| match acc {
				Ok(b) if b.moving_time > s.moving_time => acc
				_ => Ok(s)
			},
		)
		absent = |code, reason| { known: Bool.False, drift_pct: 0.0, output_change_pct: 0.0, sport: "", name: "", date: "", moving_time: 0, held: Bool.False, reason_code: code, reason }
		match longest {
			Ok(s) => {
				held : Bool
				held = s.drift_pct < durability_mark_pct
				{ known: Bool.True, drift_pct: s.drift_pct, output_change_pct: s.output_change_pct, sport: s.sport, name: Sports.plain_name(s.sport), date: s.date, moving_time: s.moving_time, held, reason_code: "", reason: "" }
			}

			Err(_) =>
				if List.is_empty(sessions) {
					absent("no_drift", "no steady session in ${marker_days.to_str()} days has a heart-rate drift reading, which needs heart rate and power, or speed on a run or swim")
				} else {
					n = List.len(sessions).to_i64_wrap()
					within = "its output within ${Fmt.tenths(Fmt.tenths_of(steady_output_pct))}% between its halves, and drift read across a change of output measures that change"
					absent("output_not_held", if (n == 1) "the one steady session in ${marker_days.to_str()} days with a heart-rate drift reading did not hold ${within}" else "none of the ${n.to_str()} steady sessions in ${marker_days.to_str()} days with a heart-rate drift reading held ${within}")
				}
		}
	}

	durability_line : Durability -> Str
	durability_line = |d|
		if d.known {
			"${Fmt.tenths(Fmt.tenths_of(d.drift_pct))}% heart-rate drift on the longest steady session (${d.name}, ${Fmt.hours_tenths(d.moving_time)} h, ${d.date}); ${if (d.held) "under" else "at or over"} the ${Fmt.tenths(Fmt.tenths_of(durability_mark_pct))}% mark of an aerobic base"
		} else {
			d.reason
		}

	# Durability as doctor and summary carry it, by the same rule; a session
	# that has a drift reading and did not hold its output keeps that reason.
	durability_marker : Durability, List(SteadyCount) -> Durability
	durability_marker = |d, counts|
		if d.known or d.reason_code == "output_not_held" {
			d
		} else {
			match steady_cause(counts) {
				Readable => d
				c => { ..d, reason_code: cause_code(c), reason: cause_reason(c) }
			}
		}

	# The efficiency trend across two windows of `days` each, the later
	# against the earlier, as the curve commands print it; "" when unknown.
	window_efficiency_line : Efficiency, U64 -> Str
	window_efficiency_line = |e, days|
		if e.known {
			per = if (e.lens == "power") "power" else "speed"
			"${signed_pct(e.delta_pct)} ${per} per heartbeat on steady ${e.name} against the ${days.to_str()} days before"
		} else {
			""
		}

	# How hard the sessions behind a curve's bests were, in one of the two
	# windows the curve compares: the sessions holding a best, those the
	# activity_intensity view could split none of or split only against an
	# unjudged threshold, whose split is not known, and those it calls hard.
	WindowEffort : { sessions : I64, unsplit : I64, hard : I64 }

	# What the two windows' bests can say, this window against the one
	# before: "easy" when both hold sessions, every one split and none hard,
	# so the bests are easy efforts and a change in them is no change in
	# what the athlete can do; "hard_now_only" or "hard_before_only" when
	# one window held a hard session and the other held only easy ones, so
	# their bests do not compare; "compare" otherwise, the bests read as
	# they are.
	bests_reading : WindowEffort, WindowEffort -> Str
	bests_reading = |now, before| {
		easy = |w| w.sessions > 0 and w.unsplit == 0 and w.hard == 0
		if (easy(now) and easy(before)) "easy"
		else if (now.hard > 0 and easy(before)) "hard_now_only"
		else if (easy(now) and before.hard > 0) "hard_before_only"
		else "compare"
	}

	# An athlete who trains easily: endurance time in the 28 days (an
	# easy/moderate/hard split, which lifting alone never holds), no hard
	# session in them and no threshold set for any sport stride scores her
	# by. Her time in zone 5 is then absent by how she trains, which is no
	# gap in her data.
	easy_only : List(Row), I64, Bool -> Bool
	easy_only = |rows, hard_days_28, endurance| endurance and hard_days_28 == 0 and List.all(rows, |r| !r.known)

	# What summary writes for an easy-only athlete where a zone gap would
	# stand: why there is no zone 5 time, and what her easy training shows,
	# the efficiency trend and durability when they can be read, or why
	# neither can, each reason once.
	easy_line : Efficiency, Durability -> Str
	easy_line = |e, d| {
		shown = List.join([if (e.known) [efficiency_line(e)] else [], if (d.known) [durability_line(d)] else []])
		head = "easy training: no hard session in 28 days and no threshold set, so no time in zone 5"
		if (List.is_empty(shown)) "${head}; ${Str.join_with(dedup([e.reason, d.reason]), "; ")}"
		else "${head}; it shows ${Str.join_with(shown, "; ")}"
	}

	# Tanaka's maximum heart rate for an age (core ZoneSource)
	tanaka_max : I64 -> I64
	tanaka_max = ZoneSource.tanaka_max

	# Where the global zones came from, read from what is stored (core
	# ZoneSource.of, the one rule the window's weeks view reads too).
	zone_basis : List(I64), { lthr : List(I64), age : I64 } -> Str
	zone_basis = ZoneSource.of

	basis_text : Str, I64 -> Str
	basis_text = |basis, age|
		match basis {
			"test" => "from a 30-minute test"
			"age_formula" => "from Tanaka's age formula: 208 - 0.7 x your age of ${age.to_str()} = ${tanaka_max(age).to_str()} bpm"
			"heart_rate" => "from one heart rate given at setup"
			"setting" => "set by hand"
			_ => "not set"
		}

	# The zone check: the highest heart rate the athlete has recorded (the
	# second-highest session maximum of the last year, Config.max_hr_estimate,
	# so one strap spike is set aside) and whether any session of the last
	# `marker_days` reached zone 4. Only zones built from a maximum are judged
	# against the recorded one: an age formula's (Tanaka's maximum) and the
	# one heart rate setup runs through Config.zone_bounds, whose maximum is
	# the one that tops zone 4 at hr_z4_max. Zones from a marked test are a
	# measured threshold and are not judged; zones set by hand imply no
	# maximum to judge. `z4_start` and `implied_max` are 0 when no zones are
	# set, which `known` flags (ADR 0009).
	ZoneCheck : { known : Bool, basis : Str, z4_start : I64, implied_max : I64, recorded_max : I64, recorded_known : Bool, sessions_in_z4 : I64, age : I64, age_known : Bool, tanaka_max : I64, finding : Str }

	# the bases whose zones were built from a maximum heart rate
	judged_basis : Str -> Bool
	judged_basis = |basis| basis == "age_formula" or basis == "heart_rate"

	zone_check : { bounds : List(I64), basis : Str, maxima : List(F64), sessions_in_z4 : I64, age : I64 } -> ZoneCheck
	zone_check = |z| {
		known : Bool
		known = List.len(z.bounds) == 4
		z3 = (List.get(z.bounds, 2)).ok_or(0)
		z4 = (List.get(z.bounds, 3)).ok_or(0)
		implied = if (known) (z4 * 1000 + 445) // 891 else 0
		rec = match Config.max_hr_estimate(z.maxima) {
			Estimate(e) => e.max
			NoEstimate => 0
		}
		recorded_known : Bool
		recorded_known = rec > 0
		age_known : Bool
		age_known = z.age > 0
		finding =
			if !known {
				"no_zones"
			} else if z.basis == "test" {
				"measured"
			} else if !recorded_known {
				"too_few_sessions"
			} else if judged_basis(z.basis) and rec > implied + 2 {
				"recorded_above_max"
			} else if z.sessions_in_z4 == 0 and rec <= z3 {
				"zone4_never_reached"
			} else if !(judged_basis(z.basis)) {
				"unjudged"
			} else {
				"fits"
			}
		{ known, basis: z.basis, z4_start: if (known) z3 + 1 else 0, implied_max: implied, recorded_max: rec, recorded_known, sessions_in_z4: z.sessions_in_z4, age: z.age, age_known, tanaka_max: if (age_known) tanaka_max(z.age) else 0, finding }
	}

	zone_sentence : ZoneCheck -> Str
	zone_sentence = |z|
		match z.finding {
			"no_zones" => Config.zones_unset_words
			"measured" => if (z.recorded_known) "your zones come from a marked 30-minute test, a measured threshold; your highest recorded is ${z.recorded_max.to_str()} bpm" else "your zones come from a marked 30-minute test, a measured threshold"
			"too_few_sessions" => "fewer than two sessions recorded a maximum heart rate in the last year"
			"recorded_above_max" => "your heart rate has reached ${z.recorded_max.to_str()} bpm, above the ${z.implied_max.to_str()} bpm maximum your zones were built from"
			"zone4_never_reached" => "your highest recorded is ${z.recorded_max.to_str()} bpm, under zone 4: no session in ${marker_days.to_str()} days reached it, which an athlete who has not trained hard also shows"
			"unjudged" => "your highest recorded is ${z.recorded_max.to_str()} bpm; zones set by hand give no maximum heart rate to check it against"
			_ => "your highest recorded, ${z.recorded_max.to_str()} bpm, fits zones built from a maximum of ${z.implied_max.to_str()} bpm"
		}

	# what the zone check's finding asks for, worded for whether bare setup
	# proposes the zones (`by_setup`; false on a home an export alone
	# filled, Config.zones_remedy_export)
	zone_next : ZoneCheck, Bool -> Str
	zone_next = |z, by_setup|
		match z.finding {
			"no_zones" => if (by_setup) Config.zones_setup_step else Config.zones_remedy_export
			"recorded_above_max" => "a 30-minute all-out effort marked with `stride mark <id> tt30 --apply-zones` sets zones from your own threshold"
			_ => ""
		}

	tanaka_line : ZoneCheck -> Str
	tanaka_line = |z|
		if (z.age_known and z.basis != "age_formula") "Tanaka's formula (208 - 0.7 x age ${z.age.to_str()}) gives ${z.tanaka_max.to_str()} bpm, a population estimate" else ""

	# ── summary's lead ──────────────────────────────────────────────────
	# The rolling week in one sentence of state: how much, how much of it
	# easy, where fitness stands and how it moved, and the form band. Every
	# number is the one the screen below it prints (Load.reading and
	# Load.change_tenths), so the lead never disagrees with the body.
	week_sentence : { sessions : I64, moving_time : I64, easy_pct : I64, polarization_known : Bool, ctl : F64, ramp_7d : F64, tsb : F64, form_label : Str } -> Str
	week_sentence = |w| {
		easy = if (w.polarization_known) ", ${w.easy_pct.to_str()}% of it easy" else ""
		"last 7 days: ${w.sessions.to_str()} ${plural(w.sessions, "session", "sessions")} over ${Fmt.hours_tenths(w.moving_time)} h${easy}; fitness ${Load.reading(w.ctl)}, ${Fmt.tenths_signed(Load.change_tenths(w.ctl, w.ramp_7d))} in 7 days; ${Load.form_now(w.tsb)}, ${w.form_label}"
	}

	# The next open planned session as summary leads with it, "" when none is.
	planned_line : { known : Bool, date : Str, session_type : Str, detail : Str } -> Str
	planned_line = |p|
		if (p.known) "next planned: ${p.date} ${p.session_type}" else ""

	# What easy training shows, in one line per marker that can be measured.
	marker_lines : Efficiency, Durability, ZoneCheck, WorkShare -> List(Str)
	marker_lines = |e, d, z, w| {
		zone = if (z.known and z.finding != "fits" and z.finding != "too_few_sessions") "zone check: ${zone_sentence(z)}" else ""
		List.keep_if([if (w.known) "work share: ${work_share_line(w)}" else "", if (e.known) "efficiency: ${efficiency_line(e)}" else "", if (d.known) "durability: ${durability_line(d)}" else "", zone], |s| !Str.is_empty(s))
	}
	# ── the doctor's areas ──────────────────────────────────────────────
	Item : { label : Str, value : Str, evidence : Str, next : Str, reason_code : Str }
	Area : { area : Str, state : Str, summary : Str, items : List(Item) }

	item : Str, Str, Str, Str -> Item
	item = |label, value, evidence, next_text| { label, value, evidence, next: next_text, reason_code: "" }

	verdict_of : List(Str) -> Str
	verdict_of = |vs| if (List.contains(vs, "problem")) "problem" else if (List.contains(vs, "check")) "check" else "sound"

	# The counts `doctor` gathers that the DATA, SCORING and SYNC areas read.
	# `rated` counts the sessions the athlete rated; of the strength-class
	# sessions without a rating, `strength_calibrated` are scored from heart
	# rate scaled by the athlete's ratings (Scoring.calibration_ratio) and
	# `strength_hr_alone` from heart rate alone, too few rated lifts with
	# heart rate standing beside them; `workouts_setless` counts the
	# Workout sessions with no recorded sets, and `workouts_lifting` those
	# of them the activity_intensity view leaves out of the easy, moderate
	# and hard split because the athlete declared Workouts lifting
	# (Sports.workout_lifting_key); `unscored` counts the sessions with no
	# load by sport type and Thresholds.unscored_reason_sql's reason, and
	# `imputed` the sessions the fill estimated (Scoring.fill_load) by sport
	# type, each with its moving time in seconds; `coverage` counts every
	# session of the history and its moving time by confidence tier, the
	# unscored ones included (Scoring.tally); `connected` whether a Strava
	# account is connected to fetch what is pending (Db.strava_connected!);
	# `zones_unset` whether the zone config holds no zone at all, which ZONES
	# names with the step that sets them, while `config_error` says why
	# analyze cannot read the config.
	Counts : {
		activities : I64,
		unanalyzed : I64,
		awaiting : I64,
		awaiting_known : Bool,
		config_error : Str,
		zones_unset : Bool,
		undateable : I64,
		unrankable : I64,
		time_ok : Bool,
		# today is read in UTC, no timezone and no offset being set
		in_utc : Bool,
		strength_without_sets : I64,
		strength_unread_lines : I64,
		strength_unrated : I64,
		strength_calibrated : I64,
		strength_hr_alone : I64,
		workouts_setless : I64,
		workouts_lifting : I64,
		rated : I64,
		conf_high : I64,
		conf_medium : I64,
		conf_low : I64,
		conf_none : I64,
		unscored : List(Unscored),
		imputed : List(Imputed),
		coverage : Scoring.Tally,
		hr_missing_streak : I64,
		pending_streams : I64,
		pending_routes : I64,
		pending_laps : I64,
		capped : I64,
		connected : Bool,
	}

	Unscored : { reason : Str, sport : Str, n : I64, moving_time : I64 }

	Imputed : { sport : Str, n : I64, moving_time : I64 }

	# a count of sessions with the hours they took, as SCORING's items give it
	sessions_hours : I64, I64, Str, Str -> Str
	sessions_hours = |n, moving_time, one, many| "${n.to_str()} ${plural(n, one, many)}, ${Fmt.hours_tenths(moving_time)} h"

	data_area : Counts -> Area
	data_area = |c| {
		again = rescored(c)
		checks = [
			if (c.activities == 0) Ok({ v: "check", i: item("activities", "none", "no activity is stored yet", "`stride sync` fetches them from Strava") }) else Err({}),
			if (c.undateable + c.unrankable > 0) Ok({ v: "problem", i: item("dates", "${(c.undateable + c.unrankable).to_str()} unreadable", "activities whose date or clock cannot be read are left out of every window", "`stride activities` lists them first; `stride sync --all` replaces each one Strava still lists") }) else Err({}),
			if (config_unreadable(c)) Ok({ v: "problem", i: config_item(c.config_error) }) else Err({}),
			if (again > 0) Ok({ v: "sound", i: item("scoring", "${again.to_str()} to score again", again_words(again), again_step(c, again)) }) else Err({}),
			if (!c.time_ok) Ok({ v: "check", i: item("time", "unreadable", "the configured timezone or offset cannot be read, so today may be the wrong day", "`stride doctor` details below name the fix") }) else Err({}),
			if (c.strength_without_sets > 0) Ok({ v: "check", i: item("lifting", "${c.strength_without_sets.to_str()} without sets", "recent strength sessions with no sets, so their tonnage is missing", "paste the share summary into the description, or `stride strength import` the log") }) else Err({}),
			if (c.strength_unread_lines > 0) Ok({ v: "check", i: item("lifting", "${c.strength_unread_lines.to_str()} unread", "pieces of strength text stride could not read", "fix the line, then `stride sync`") }) else Err({}),
		]
		found = List.keep_oks(checks, |x| x)
		verdict = verdict_of(List.map(found, |f| f.v))
		summary =
			if c.activities == 0 {
				"no activities yet"
			} else if verdict == "sound" {
				if (c.conf_none == 0 and c.unanalyzed == 0) "${c.activities.to_str()} activities, each dated and scored"
				else if (c.unanalyzed > 0 and c.conf_none <= c.unanalyzed) "${c.activities.to_str()} activities, each dated; ${c.unanalyzed.to_str()} not scored yet, named under SCORING"
				else "${c.activities.to_str()} activities, each dated; ${c.conf_none.to_str()} unscored, named under SCORING"
			} else if List.map(List.keep_if(found, |f| f.v != "sound"), |f| f.i.label) == ["config"] {
				# a config analyze cannot read is the only fault: its item names
				# it with its fix, so the summary does not say it twice
				"${c.activities.to_str()} activities, each dated"
			} else {
				"${c.activities.to_str()} activities, ${found_count(List.keep_if(found, |f| f.v != "sound"))} to check"
			}
		# today read in UTC is a fact of every day shown, said beside the count
		said = if (c.in_utc) "${summary}; ${Say.utc_days}" else summary
		{ area: "DATA", state: verdict, summary: said, items: List.map(found, |f| f.i) }
	}

	# DATA's item for a config analyze cannot read: what is wrong, then the
	# fix as its step, which doctor's config messages name after " — "
	# (ReportHealth's zone-config read, Output.unreadable_config_msg), a
	# "fix it with" command said as the command that fixes it so the window
	# reads it whole beside a coach and without one; a message with no fix
	# is the evidence whole
	# A config analyze cannot read, though it holds zones: DATA names it with
	# its fix, and ZONES points there. Zones that are not set at all are
	# ZONES' own, with the step that sets them.
	config_unreadable : Counts -> Bool
	config_unreadable = |c| !c.awaiting_known and !c.zones_unset

	config_item : Str -> Item
	config_item = |error|
		match Str.split_first(error, " — ") {
			Ok({ before, after }) => item("config", "unreadable", before, if (Str.starts_with(after, "fix it with ")) "${Str.drop_prefix(after, "fix it with ")} fixes it" else after)
			Err(_) => item("config", "unreadable", error, "")
		}

	# The sessions that keep a load and wait to be scored again because
	# something they were scored with no longer matches what is stored: a
	# threshold (a told effort, a marked test, a new derivation), the zones,
	# the recording or its rating on Strava, or metrics_rev after an update
	# of stride (Analyze.pending_where). They are the sessions analyze would
	# score (`awaiting`, which also holds every session with no metrics row)
	# beyond the ones never scored (`unanalyzed`), none while that count is
	# unknown.
	rescored : Counts -> I64
	rescored = |c| if (c.awaiting_known) I64.max(0, c.awaiting - c.unanalyzed) else 0

	# why `n` sessions wait to be scored again, true of every cause
	again_words : I64 -> Str
	again_words = |n| "${n.to_str()} ${plural(n, "session keeps its", "sessions keep their")} load until stride scores ${plural(n, "it", "them")} again: something ${plural(n, "it was", "they were")} scored with has changed (a threshold, your zones, the recording or its rating, or stride itself after an update)"

	# What scores again the `n` sessions that wait. `stride analyze` does; a
	# sync settles analyze, so with a Strava account connected the window
	# says it as its U (Say.windowed). With none, `stride sync` refuses
	# before it settles anything, so the step is analyze's own words, which
	# the window gives to the coach, or to a terminal without one.
	again_step : Counts, I64 -> Str
	again_step = |c, n| if (c.connected) "`stride analyze` scores ${plural(n, "it", "them")} again" else "`stride analyze` scores ${plural(n, "it", "them")}"

	# The verdict's clause for the sessions that wait to be scored again,
	# with the step: right after an update that moves metrics_rev every
	# session waits, and every number on every page is the one the earlier
	# scoring gave, while DATA stays sound. "" when none waits.
	waiting_said : Counts -> Str
	waiting_said = |c| {
		n = rescored(c)
		if (n <= 0) "" else "${n.to_str()} ${plural(n, "session waits", "sessions wait")} to be scored again, and the numbers drawn from ${plural(n, "it", "them")} stay as they were until then - ${again_step(c, n)}"
	}

	found_count : List({ v : Str, i : Item }) -> Str
	found_count = |found| {
		n = List.len(found).to_i64_wrap()
		"${n.to_str()} ${plural(n, "thing", "things")}"
	}

	# what most of the load was scored from, by confidence: high is power or
	# pace, medium heart rate or a rating, low an estimate; ratings are named
	# only when the athlete has given one
	mostly : Counts -> Str
	mostly = |c|
		if (c.conf_high >= c.conf_medium and c.conf_high >= c.conf_low) "mostly on power or pace"
		else if (c.conf_medium >= c.conf_low and c.rated > 0) "mostly on heart rate or your ratings"
		else if (c.conf_medium >= c.conf_low) "mostly on heart rate"
		else "mostly on estimates"

	# How the athlete rates a session: on Strava's save screen, which sync
	# reads with the activity's detail, or with `stride rate`, which wins
	# over a rating given in Strava
	rating_how : Str
	rating_how = "a rating on Strava's save screen (\"How did that activity feel?\") or `stride rate <id> <1-10>`"

	# One SCORING item per reason a session carries no load
	# (Thresholds.unscored_reason_sql), with the sports it holds, why, and
	# what scores one. A session analyze has not reached is the summary's.
	unscored_items : List(Unscored) -> List(Item)
	unscored_items = |rows| {
		rate = "${rating_how} scores one from your rating"
		List.keep_oks(
			List.drop_if(Thresholds.unscored_reasons, |r| r == Thresholds.unscored_not_analyzed),
			|reason| {
				mine = List.keep_if(rows, |r| r.reason == reason)
				n = List.fold(mine, 0, |acc, r| acc + r.n)
				h = List.fold(mine, 0, |acc, r| acc + r.moving_time)
				names = and_list(dedup(List.map(mine, |r| Sports.plain_name(r.sport))))
				fill = "${Scoring.fill_min_sessions.to_str()} measured sessions of its sport in the ${Scoring.fill_window_days.to_str()} days before"
				paced = Sports.pace_threshold_how(List.map(mine, |r| r.sport))
				if n == 0 {
					Err({})
				} else if reason == Thresholds.unscored_no_css {
					Ok({ label: "unscored swims", value: sessions_hours(n, h, "swim", "swims"), evidence: "pace with no threshold pace (critical swim speed) to score it against, and no heart rate, rating or relative effort", next: "${rate}; ${Sports.css_mark}", reason_code: reason })
				} else if reason == Thresholds.unscored_no_threshold_pace {
					Ok({ label: "unscored runs", value: sessions_hours(n, h, "run", "runs"), evidence: "pace with no threshold to score it against, since their 60 days hold no hard effort, and no heart rate, rating or relative effort", next: "${rate}; ${Sports.run_threshold_how}", reason_code: reason })
				} else if reason == Thresholds.unscored_too_few_measured {
					evidence = "${names} with no power, heart rate, rating or relative effort${if (Str.is_empty(paced)) "" else ", nor a threshold pace to score a pace against"}, and fewer than ${fill} each to fill its load from"
					Ok({ label: "unscored", value: sessions_hours(n, h, "session", "sessions"), evidence, next: "${rate}; with ${fill} one, it fills from their median${if (Str.is_empty(paced)) "" else "; ${paced}"}", reason_code: reason })
				} else {
					Ok({ label: "unscored", value: sessions_hours(n, h, "session", "sessions"), evidence: "${names} with no power, pace, heart rate, rating or relative effort to score from", next: rate, reason_code: reason })
				}
			},
		)
	}

	# The SCORING item for the sessions the fill estimated (Scoring.fill_load),
	# by sport type: their load is the athlete's median for the sport, not a
	# reading of the session, so the item says so and what makes one exact,
	# the athlete's rating of it, or for a swim or a run the threshold pace
	# its pace would score against. Err when the fill estimated none.
	imputed_item : List(Imputed) -> Try(Item, [NoneImputed])
	imputed_item = |rows| {
		n = List.fold(rows, 0, |acc, r| acc + r.n)
		h = List.fold(rows, 0, |acc, r| acc + r.moving_time)
		names = and_list(dedup(List.map(rows, |r| Sports.plain_name(r.sport))))
		paced = Sports.pace_threshold_how(List.map(rows, |r| r.sport))
		if n == 0 {
			Err(NoneImputed)
		} else {
			Ok({
				label: "estimated",
				value: sessions_hours(n, h, "session", "sessions"),
				evidence: "${names} with no power, heart rate, rating or relative effort${if (Str.is_empty(paced)) "" else " and no threshold pace"}, each scored at your median load per hour for its sport over the ${Scoring.fill_window_days.to_str()} days before it, an estimate rather than a reading",
				next: "${rating_how} scores one from your rating instead${if (Str.is_empty(paced)) "" else "; ${paced}"}",
				reason_code: Scoring.imputed_load_model,
			})
		}
	}

	# What an unrated strength session is scored from: heart rate scaled by
	# the athlete's ratings where enough rated lifts with heart rate stand
	# beside it, else heart rate alone, which ratings would scale; ratings
	# the athlete has not given are never named as the scale.
	ratings_evidence : Counts -> Str
	ratings_evidence = |c| {
		scaled = "scored from heart rate scaled by your other ratings"
		alone =
			if (c.rated == 0) "scored on heart rate alone, since you have rated none; ${Scoring.calibration_min_sessions.to_str()} rated with heart rate would scale the rest by your ratings"
			else "scored on heart rate alone, with fewer than ${Scoring.calibration_min_sessions.to_str()} rated sessions of their sport with heart rate to scale them by"
		rest = c.strength_unrated - c.strength_calibrated - c.strength_hr_alone
		parts = List.keep_if(
			[
				if (c.strength_calibrated > 0) "${c.strength_calibrated.to_str()} ${scaled}" else "",
				if (c.strength_hr_alone > 0) "${c.strength_hr_alone.to_str()} ${alone}" else "",
				if (rest > 0) "${rest.to_str()} with no heart rate to scale" else "",
			],
			|p| !(Str.is_empty(p)),
		)
		if (c.strength_calibrated == c.strength_unrated) "strength sessions ${scaled}"
		else if (c.strength_hr_alone == c.strength_unrated) "strength sessions ${alone}"
		else Str.join_with(parts, "; ")
	}

	# Where the Workout sessions with no recorded sets stand: in the easy,
	# moderate and hard split, as a class worked by heart rate is, with the
	# switch that declares them lifting; or out of it, read as lifting, with
	# the switch that counts them again. None, no item.
	workouts_item : Counts -> Try(Item, [NoWorkouts])
	workouts_item = |c| {
		key = Sports.workout_lifting_key
		if (c.workouts_lifting > 0)
			Ok(item("workouts", "${c.workouts_lifting.to_str()} read as lifting", "${c.workouts_lifting.to_str()} ${plural(c.workouts_lifting, "Workout", "Workouts")} with no recorded sets ${if (c.workouts_lifting == 1) "is" else "are"} read as lifting and left out of the easy, moderate and hard split", "`stride config set ${key} off` counts them in it again"))
		else if (c.workouts_setless > 0)
			Ok(item("workouts", "${c.workouts_setless.to_str()} in the split", "${c.workouts_setless.to_str()} ${plural(c.workouts_setless, "Workout", "Workouts")} with no recorded sets ${if (c.workouts_setless == 1) "counts" else "count"} in the easy, moderate and hard split, as a class worked by heart rate does", "if they are lifting, `stride config set ${key} on` leaves them out of it"))
		else
			Err(NoWorkouts)
	}

	scoring_area : Counts -> Area
	scoring_area = |c| {
		unscored = List.map(unscored_items(c.unscored), |i| { v: "check", i })
		checks = [
			if (c.strength_unrated > 0) Ok({ v: "check", i: item("ratings", "${c.strength_unrated.to_str()} unrated", ratings_evidence(c), Say.rate_step(c.strength_unrated > 1)) }) else Err({}),
			if (c.hr_missing_streak >= 3) Ok({ v: "check", i: item("heart rate", "none usable in the last ${c.hr_missing_streak.to_str()}", "no usable heart rate in your last ${c.hr_missing_streak.to_str()} endurance sessions", "a strap or a watch's heart rate fills it again") }) else Err({}),
			# an estimate is labelled, not a fault: it leaves the verdict alone
			imputed_item(c.imputed).map_ok(|i| { v: "sound", i }).map_err(|_| {}),
			# which split a set-less Workout is in is the athlete's call: it
			# leaves the verdict alone too
			workouts_item(c).map_ok(|i| { v: "sound", i }).map_err(|_| {}),
		]
		found = List.concat(unscored, List.keep_oks(checks, |x| x))
		# the sessions and hours scored, of every session the history holds:
		# one never scored is unscored here, and the summary names it with the
		# step that scores it, or, while analyze refuses, with what it waits
		# for: the zones ZONES names when none is set, else DATA's config
		# item that names the fix; one waiting to be scored again keeps its
		# load, counts as scored, and the summary says how many wait, as DATA
		# does
		cov = c.coverage
		scored = cov.sessions - cov.unscored.sessions
		again = rescored(c)
		new = c.unanalyzed
		new_step = if (c.awaiting_known) "`stride analyze` scores ${plural(new, "it", "them")}" else if (c.zones_unset) "your heart-rate zones need setting first, under ZONES" else "the config under DATA needs fixing first"
		new_said = if (new > 0) "; ${new.to_str()} not scored yet - ${new_step}" else ""
		again_said = if (again > 0) "; ${again.to_str()} ${plural(again, "waits", "wait")} to be scored again" else ""
		summary =
			if (scored <= 0 and new > 0) "${scored.to_str()} of ${cov.sessions.to_str()} sessions scored${new_said}"
			else if (scored <= 0) "nothing scored yet"
			else if (cov.unscored.sessions == 0 and again > 0) "every session has its load; ${again.to_str()} of them ${plural(again, "waits", "wait")} to be scored again"
			else if (cov.unscored.sessions == 0) "every session scored, ${mostly(c)}"
			else if (new > 0 and cov.unscored.sessions == new) "${scored.to_str()} of ${cov.sessions.to_str()} sessions scored${new_said}${again_said}"
			else "${scored.to_str()} of ${cov.sessions.to_str()} sessions scored (${Fmt.hours_tenths(cov.moving_time - cov.unscored.moving_time)} of ${Fmt.hours_tenths(cov.moving_time)} h), ${mostly(c)}${new_said}${again_said}"
		# a session never scored leaves a number missing until analyze reaches it
		states = List.concat(List.map(found, |f| f.v), if (new > 0) ["check"] else [])
		{ area: "SCORING", state: verdict_of(states), summary, items: List.map(found, |f| f.i) }
	}

	sync_area : Counts -> Area
	sync_area = |c| {
		waiting = c.pending_streams + c.pending_routes + c.pending_laps
		checks = [
			if (waiting > 0) Ok({ v: "check", i: item("waiting", "${waiting.to_str()} ${plural(waiting, "fetch", "fetches")}", "${c.pending_streams.to_str()} streams, ${c.pending_routes.to_str()} routes and ${c.pending_laps.to_str()} swims' laps not yet fetched", "`stride sync` fetches them") }) else Err({}),
			if (c.capped > 0) Ok({ v: "check", i: item("stopped", "${c.capped.to_str()} ${plural(c.capped, "fetch", "fetches")}", "streams, routes or laps that would not decode after repeated fetches", "`stride sync --all` fetches them again") }) else Err({}),
		]
		found = List.keep_oks(checks, |x| x)
		summary = if (List.is_empty(found)) "nothing waiting on Strava" else "${found_count(found)} waiting on Strava"
		# what is pending with no account to fetch it is an export's lack,
		# which nothing the athlete runs would fill
		if (!c.connected and waiting > 0)
			{ area: "SYNC", state: "sound", summary: export_summary, items: [] }
		else
			{ area: "SYNC", state: verdict_of(List.map(found, |f| f.v)), summary, items: List.map(found, |f| f.i) }
	}

	# The value a THRESHOLDS item shows for a sport trained in the window that
	# no threshold scores: walking, a class, a session on a machine, scored
	# from heart rate, a rating or the athlete's own median for it.
	no_threshold_value : Str
	no_threshold_value = "none to set"

	# THRESHOLDS: one item per threshold row, then one per sport trained in
	# the window that no threshold scores (`others`, each with how its
	# sessions were scored), so a sport left out reads as scored without one
	# rather than missing, then what the told-effort checks found (`told`,
	# Told.checks), each of which marks the area for attention when it says
	# the told threshold reads wrong. A threshold heart rate judged none of
	# the bests behind (`unjudged`) is set and may stand on easy sessions, so
	# its item carries the code `unjudged` beside what settles it, and it
	# marks the area for attention as an absent one does.
	thresholds_area : [Metric, Imperial], List(Row), List({ name : Str, how : Str }), List({ label : Str, value : Str, evidence : Str, next : Str, reason_code : Str, attention : Bool }) -> Area
	thresholds_area = |units, rows, others_in, told| {
		absent = List.keep_if(rows, |r| !r.known)
		n = List.len(rows).to_i64_wrap()
		k = n - List.len(absent).to_i64_wrap()
		row_names = List.map(rows, |r| r.name)
		others = List.keep_if(others_in, |o| !(List.contains(row_names, o.name)))
		items = List.join([
			List.map(
				rows,
				|r| {
					label = r.name
					value = value_line(units, r)
					if (r.known and r.test_due and r.test_due_code != Scoring.unjudged_source) { label, value, evidence: "${test_due_words}: ${r.test_due_reason}", next: r.next, reason_code: test_due_words_code } else if (r.known) { label, value, evidence: set_line(units, r), next: r.next, reason_code: if (r.source == Scoring.unjudged_source) Scoring.unjudged_source else "" } else { label, value, evidence: r.reason, next: r.next, reason_code: r.reason_code }
				},
			),
			List.map(others, |o| item(o.name, no_threshold_value, o.how, "")),
			List.map(told, |t| { label: t.label, value: t.value, evidence: t.evidence, next: t.next, reason_code: t.reason_code }),
		])
		names = Str.join_with(dedup(List.map(absent, |r| r.name)), ", ")
		other_names = Str.join_with(List.map(others, |o| o.name), ", ")
		flagged = List.keep_if(told, |t| t.attention)
		unjudged = Str.join_with(dedup(List.map(List.keep_if(rows, |r| r.source == Scoring.unjudged_source), |r| r.name)), ", ")
		due = Str.join_with(dedup(List.map(List.keep_if(rows, |r| r.known and r.test_due and r.test_due_code != Scoring.unjudged_source), |r| r.name)), ", ")
		base =
			if (n == 0 and List.is_empty(others)) "no sport in the last ${window_days.to_str()} days is scored by one"
			else if (n == 0) "none to set: ${other_names} ${if (List.len(others) == 1) "scores" else "score"} without a threshold"
			else if (List.is_empty(absent)) "${k.to_str()} of ${n.to_str()} set"
			else "${k.to_str()} of ${n.to_str()} set; none yet for ${names}"
		judged = if (Str.is_empty(unjudged)) base else "${base}, ${Say.not_confirmed_by_hr}: ${unjudged}"
		with_due = if (Str.is_empty(due)) judged else "${judged}; ${test_due_words} for ${due}"
		summary = if (List.is_empty(flagged)) with_due else "${with_due}; a told effort reads wrong"
		{ area: "THRESHOLDS", state: if (List.is_empty(absent) and List.is_empty(flagged) and Str.is_empty(unjudged) and Str.is_empty(due)) "sound" else "check", summary, items }
	}

	# the words and the code a threshold due a new test carries on the
	# THRESHOLDS area, as the power tab says it
	test_due_words : Str
	test_due_words = "test due"

	test_due_words_code : Str
	test_due_words_code = "test_due"

	dedup : List(Str) -> List(Str)
	dedup = |xs| List.fold(xs, [], |acc, x| if (List.contains(acc, x)) acc else List.append(acc, x))

	# ZONES: where the zones came from and the check, or, with none read,
	# the step that sets them; zones the config holds but analyze cannot
	# read (`unreadable`, config_unreadable) are a problem DATA's config
	# item fixes, so ZONES points there and names no step of its own.
	zones_area : ZoneCheck, Bool, Bool -> Area
	zones_area = |z, by_setup, unreadable| if (!z.known and unreadable) zones_unreadable_area(z) else {
		verdict =
			match z.finding {
				"no_zones" => "problem"
				"recorded_above_max" => "check"
				"zone4_never_reached" => "sound"
				_ => "sound"
			}
		head = if (z.known) "${basis_text(z.basis, z.age)}; zone 4 starts at ${z.z4_start.to_str()} bpm" else if (Str.is_empty(zone_next(z, by_setup))) Config.zones_unset_words else "${Config.zones_unset_words} - ${zone_next(z, by_setup)}"
		main = { label: "zone check", value: if (z.recorded_known) "${z.recorded_max.to_str()} bpm" else "-", evidence: zone_sentence(z), next: zone_next(z, by_setup), reason_code: if (z.finding == "recorded_above_max" or z.finding == "no_zones") z.finding else "" }
		tanaka = tanaka_line(z)
		extra = if (Str.is_empty(tanaka)) [] else [item("age formula", "${z.tanaka_max.to_str()} bpm", tanaka, "")]
		{ area: "ZONES", state: verdict, summary: head, items: List.concat([main], extra) }
	}

	zones_unreadable_area : ZoneCheck -> Area
	zones_unreadable_area = |z| {
		words = "your heart-rate zones can't be read"
		main = { label: "zone check", value: if (z.recorded_known) "${z.recorded_max.to_str()} bpm" else "-", evidence: words, next: "", reason_code: "zones_unreadable" }
		{ area: "ZONES", state: "problem", summary: "${words} - see the config item under DATA", items: [main] }
	}

	easy_area : Efficiency, Durability, WorkShare, List(Str) -> Area
	easy_area = |e, d, w, unjudged| {
		share = if (w.known) [{ label: "work share", value: "${(w.late_pct).round_to_i64_try().ok_or(0).to_str()}%", evidence: work_share_line(w), next: "", reason_code: "" }] else []
		eff =
			if (e.known)
				[{ label: "efficiency", value: trend_word(e), evidence: efficiency_line(e), next: "", reason_code: "" }]
			else
				[{ label: "efficiency", value: "-", evidence: e.reason, next: marker_next(e.reason_code, unjudged), reason_code: e.reason_code }]
		dur =
			if (d.known)
				[{ label: "durability", value: "${Fmt.tenths(Fmt.tenths_of(d.drift_pct))}%", evidence: durability_line(d), next: "", reason_code: "" }]
			else
				[{ label: "durability", value: "-", evidence: d.reason, next: marker_next(d.reason_code, unjudged), reason_code: d.reason_code }]
		summary =
			if (e.known) efficiency_line(e)
			else if (w.known) work_share_line(w)
			else if (d.known or d.reason_code == "output_not_held") durability_line(d)
			else e.reason
		{ area: "EASY WORK", state: "sound", summary, items: List.join([share, eff, dur]) }
	}

	# One sentence over every area: the data, the sessions that wait to be
	# scored again with the step (waiting_said), the thresholds, and what
	# steady training shows when it can be measured.
	verdict_sentence : List(Area), Efficiency, Counts -> Str
	verdict_sentence = |areas, e, c| {
		of = |name| List.first(List.keep_if(areas, |a| a.area == name))
		data_vs = List.map(List.keep_if(areas, |a| a.area == "DATA" or a.area == "SCORING" or a.area == "SYNC"), |a| a.state)
		data =
			if (List.contains(data_vs, "problem")) "your data has a problem"
			else if (List.contains(data_vs, "check")) "your data is usable, with things to check"
			else "your data is sound"
		thr =
			match of("THRESHOLDS") {
				Ok(a) =>
					if List.is_empty(List.keep_if(a.items, |i| i.value != no_threshold_value)) {
						""
					} else {
						# a threshold heart rate judged none of the bests behind is set, and
						# is named apart: it may stand on easy sessions
						unjudged = List.len(List.keep_if(a.items, |i| i.reason_code == Scoring.unjudged_source)).to_i64_wrap()
						absent = List.len(List.keep_if(a.items, |i| !Str.is_empty(i.reason_code) and i.reason_code != Scoring.unjudged_source and i.reason_code != test_due_words_code)).to_i64_wrap()
						total = List.len(List.keep_if(a.items, |i| i.value != no_threshold_value)).to_i64_wrap()
						easy = if (unjudged == 0) "" else ", ${unjudged.to_str()} of them may stand on easy sessions"
						if (absent == 0) "every threshold is set${easy}" else if (absent == total) "no threshold is set yet" else "${absent.to_str()} of ${total.to_str()} thresholds ${if (absent == 1) "is" else "are"} not set yet${if (unjudged == 0) "" else if (total - absent == 1) "; the one set may stand on easy sessions" else "; of the ${(total - absent).to_str()} set, ${unjudged.to_str()} may stand on easy sessions"}"
					}

				Err(_) => ""
			}
		zones =
			match of("ZONES") {
				Ok(a) if a.state != "sound" => "your heart-rate zones are worth checking"
				_ => ""
			}
		easy = if (e.known) "steady ${e.name} shows ${efficiency_line_short(e)}" else ""
		parts = List.keep_if([data, waiting_said(c), thr, zones, easy], |s| !Str.is_empty(s))
		"${Str.join_with(parts, "; ")}."
	}

	efficiency_line_short : Efficiency -> Str
	efficiency_line_short = |e| "${signed_pct(e.delta_pct)} ${if (e.lens == "power") "power" else "speed"} per heartbeat since ${Dates.month_name(e.since)}"
}

# ── the reasons, one per count shape ───────────────────────────────────
w0 : Health.Window
w0 = { sessions: 6, signal_sessions: 6, long_signal: 6, awaiting: 0, exported: 0, bests: 6, judged: 6, hard: 0, max_z4_s: 10, best: 97.0, with_hr: 0, efforts_400: 0, efforts_200: 0, best_400_s: 0.0, best_200_s: 0.0, pair_400_s: 0.0, pair_200_s: 0.0, pair_same_session: Bool.False, too_sparse: 0, best_span_s: 1200, quartile_best: 0.0, contrast_best: 0.0, other_setting_sessions: 0 }

expect Health.absence("power", { ..w0, sessions: 0 }) == NoSessions
expect Health.absence("power", { ..w0, signal_sessions: 0, bests: 0 }) == NoPower
expect Health.absence("power", { ..w0, bests: 0 }) == NoBest
expect Health.absence("pace", { ..w0, long_signal: 0, bests: 0 }) == NoBest
expect Health.absence("pace", { ..w0, bests: 1, judged: 1 }) == PaceUnreadable
expect Health.absence("pace", { ..w0, bests: 0, judged: 0 }) == PaceUnreadable
expect Health.absence("power", { ..w0, bests: 1, judged: 1 }) == OneBest
expect Health.absence("power", w0) == NoneHard
expect Health.absence("power", { ..w0, judged: 4 }) == NoHrToJudge
expect Health.absence("power", { ..w0, hard: 1 }) == NotDerived
# a window no heart rate judged derives (ADR 0024), so no count names it
expect Health.absence("power", { ..w0, judged: 0 }) == NotDerived
# A pace window none of whose bests heart rate judged says why it has no
# threshold when its fastest best does not stand above a quarter of them by the
# easy margin; with the margin it derives, so no count names it. A judged
# window and a power window keep their own reasons.
expect Health.absence("pace", { ..w0, judged: 0, best: 2.6, contrast_best: 2.6, quartile_best: 2.45 }) == NoHardPace
expect Health.absence("pace", { ..w0, judged: 0, best: 3.6, contrast_best: 3.6, quartile_best: 2.45 }) == NotDerived
expect Health.absence("power", { ..w0, judged: 0, best: 260.0, contrast_best: 260.0, quartile_best: 250.0 }) == NotDerived
expect Health.absence("pace", { ..w0, best: 2.6, contrast_best: 2.6, quartile_best: 2.45 }) == NoneHard
expect {
	s = Health.sentence(Metric, { signal: "pace", sport: "Run", name: "running", expired: "", setting: "" }, { ..w0, judged: 0, best: 2.6, contrast_best: 2.6, quartile_best: 2.45 })
	n = Health.next({ signal: "pace", family: "Run", name: "running", setting: "" }, { ..w0, judged: 0, best: 2.6, contrast_best: 2.6, quartile_best: 2.45 })
	s == "6 running sessions in 60 days hold a 20-minute best and no heart rate to judge one, and among those that are not run/walks the fastest (6:25 /km) is not 1.2 times the speed of a quarter of them (lower quartile 6:48 /km), as a hard effort stands beside easy running; a threshold pace needs one that is"
		and n == "20 minutes run well above the easy runs sets it, as does a heart-rate strap judging the runs, or a marked test: `stride mark <id> 5k`; ${Health.meanwhile_how}"
}

# A pace threshold read at one setting whose window holds no session of
# its own, while the family's sessions at the other setting do, names the
# setting they were at rather than an empty window, for a run and a swim
# alike; a window empty at both is still empty. A treadmill window with
# runs and no distance names what records one on a treadmill.
expect {
	w = { ..w0, sessions: 0, other_setting_sessions: 4 }
	out = { signal: "pace", sport: "Run", name: "running", expired: "", setting: "outdoor" }
	tread = { ..out, name: "treadmill running", setting: "treadmill" }
	Health.absence("pace", w) == OtherPlace
		and Health.absence("pace", { ..w0, sessions: 0 }) == NoSessions
		and Health.sentence(Metric, out, w) == "4 running sessions in 60 days, all of them on a treadmill, whose pace has a threshold of its own, and none outdoors"
		and Health.sentence(Metric, tread, w) == "4 running sessions in 60 days, all of them outdoors, whose pace has a threshold of its own, and none on a treadmill"
		and Health.next({ signal: "pace", family: "Run", name: "running", setting: "outdoor" }, w) == "a session outdoors recorded with its distance gives running its pace; treadmill running's threshold reads the sessions on a treadmill"
		and Health.next({ signal: "pace", family: "Run", name: "treadmill running", setting: "treadmill" }, w) == "a session on a treadmill recorded with its distance gives treadmill running its pace; running's threshold reads the sessions outdoors"
		and Health.next({ signal: "pace", family: "Run", name: "treadmill running", setting: "treadmill" }, { ..w0, signal_sessions: 0 }) == "a watch or foot pod recording the distance of a treadmill run gives treadmill running its pace; heart rate scores it meanwhile"
}

# a row is named for its setting: the default reads as the sport, the
# other with its setting first
expect {
	r = |sport, setting| (Health.row(Metric, { sport, setting, signal: "pace", value: 0.0, test: { value: 0.0, kind: "", date: "" }, expired: { kind: "", date: "" } }, { ..w0, sessions: 0, other_setting_sessions: 3 })).name
	r("Run", "treadmill") == "treadmill running" and r("Run", "outdoor") == "running" and r("Swim", "open water") == "open water swimming" and r("Ride", "") == "cycling" and r("RowingOnWater", "") == "rowing on water"
}

expect Health.reason_codes == ["no_sessions", "other_setting", "export_only", "awaiting_streams", "no_power", "no_pace", "no_best", "pace_unreadable", "too_sparse", "one_best", "none_hard", "no_hr_to_judge", "no_hard_pace", "not_derived", "no_hard_400", "no_200", "one_pace", "not_all_out", "past_record"]

# Sessions an export loaded, with no Strava account to fetch their streams,
# are said to lack them for good: no row waits on Strava or points at
# `stride sync`, and each names the told effort that prices its targets
expect {
	none = { value: 0.0, kind: "", date: "" }
	gone = { ..w0, signal_sessions: 0, long_signal: 0, bests: 0, judged: 0, exported: 26 }
	row = |sport, setting, signal, w| Health.row(Metric, { sport, setting, signal, value: 0.0, test: none, expired: { kind: "", date: "" } }, w)
	ride = row("Ride", "", "power", gone)
	run = row("Run", "outdoor", "pace", gone)
	trail = row("TrailRun", "", "pace", gone)
	swim = row("Swim", "open water", "pace", { ..gone, efforts_400: 0, efforts_200: 0 })
	ride.reason_code == "export_only"
		and ride.reason == "26 cycling sessions in 60 days hold no 20-minute best: a Strava export carries no second-by-second data, and no Strava account is connected to fetch it"
		and ride.next == "a recent race or best time told to stride (with your own numbers: `stride tell ride 20min/210W`) sets the threshold your plan's targets are read against; the sessions score from their heart rate or a rating (`stride rate <id> <1-10>`)"
		and run.next == "a recent race or best time told to stride (with your own numbers: `stride tell run 5k/25:00`) sets the threshold your plan's targets are read against; the sessions score from their heart rate or a rating (`stride rate <id> <1-10>`)"
		and trail.next == "the sessions score from their heart rate or a rating (`stride rate <id> <1-10>`)"
		and swim.reason_code == "export_only"
		and swim.reason == "26 open water swimming sessions in 60 days hold no 400 m or 200 m effort: a Strava export carries no second-by-second data, and no Strava account is connected to fetch it"
		and Str.contains(swim.next, "--open-water")
		and List.all([ride, run, trail, swim], |r| !(Str.contains(r.reason, "stride sync")) and !(Str.contains(r.next, "stride sync")) and !(Str.contains(r.reason, "wait")))
		and (row("Ride", "", "power", { ..gone, exported: 0, awaiting: 26 })).reason_code == "awaiting_streams"
}

# A window whose long sessions are recorded too sparsely for a best says so
# while it holds fewer than two bests, on either signal; with two bests the
# sparse sessions do not matter
expect Health.absence("pace", { ..w0, bests: 1, judged: 1, too_sparse: 3 }) == TooSparse
expect Health.absence("power", { ..w0, bests: 0, judged: 0, too_sparse: 2 }) == TooSparse
expect Health.absence("pace", { ..w0, too_sparse: 2 }) == NoneHard
expect {
	s = |sig, w| Health.sentence(Metric, { signal: sig, sport: if (sig == "power") "Ride" else "Run", name: if (sig == "power") "cycling" else "running", expired: "", setting: "" }, w)
	n = |sig, w| Health.next({ signal: sig, family: if (sig == "power") "Ride" else "Run", name: if (sig == "power") "cycling" else "running", setting: "" }, w)
	s("pace", { ..w0, bests: 0, judged: 0, too_sparse: 1 }) == "1 of 6 running sessions of 20 minutes or more is recorded too sparsely for a best, its samples a median of more than 30 s apart; a threshold pace needs two sessions with a 20-minute best"
		and s("power", { ..w0, bests: 1, judged: 1, too_sparse: 4 }) == "4 of 6 cycling sessions of 20 minutes or more are recorded too sparsely for a best, their samples a median of more than 30 s apart; an FTP needs two sessions with a 20-minute best"
		and n("pace", { ..w0, bests: 0, judged: 0, too_sparse: 1 }) == "a device recording a sample at least every 30 s gives a session its bests; a marked test, timed over its samples, sets one too: `stride mark <id> 5k`"
		and n("power", { ..w0, bests: 0, judged: 0, too_sparse: 1 }) == "a device recording a sample at least every 30 s gives a session its bests"
}

# A swimmer's window, judged by critical swim speed's rules rather than
# 20-minute bests: six swims with distance and heart rate, two of them
# holding a hard 400 m effort (360 s) and a hard 200 m (176 s).
sw0 : Health.Window
sw0 = { ..w0, bests: 0, judged: 0, with_hr: 6, efforts_400: 2, efforts_200: 2, best_400_s: 360.0, best_200_s: 176.0 }

expect Health.cause("pace", "Swim", { ..sw0, sessions: 0 }) == NoSessions

# a pool row while every swim of the window was in open water names the
# other setting, as a run's row does, never "no swimming session"
expect {
	w = { ..sw0, sessions: 0, other_setting_sessions: 12 }
	pool = { signal: "pace", sport: "Swim", name: "swimming", expired: "", setting: "pool" }
	Health.cause("pace", "Swim", w) == OtherPlace
		and Health.sentence(Metric, pool, w) == "12 swimming sessions in 60 days, all of them in open water, whose pace has a threshold of its own, and none in a pool"
		and Health.next({ signal: "pace", family: "Swim", name: "swimming", setting: "pool" }, w) == "a session in a pool recorded with its distance gives swimming its pace; open water swimming's threshold reads the sessions in open water"
}

expect Health.cause("pace", "Swim", { ..sw0, awaiting: 2, efforts_400: 1 }) == AwaitingStreams
expect Health.cause("pace", "Swim", { ..sw0, signal_sessions: 0, efforts_400: 0, efforts_200: 0 }) == NoPace
expect Health.cause("pace", "Swim", { ..sw0, with_hr: 0, efforts_400: 0, efforts_200: 0 }) == NoHrToJudge
expect Health.cause("pace", "Swim", { ..sw0, efforts_400: 0, efforts_200: 0 }) == NoHard400
expect Health.cause("pace", "Swim", { ..sw0, efforts_400: 1 }) == OneBest
expect Health.cause("pace", "Swim", { ..sw0, efforts_200: 0, best_200_s: 0.0 }) == No200
expect Health.cause("pace", "Swim", { ..sw0, best_200_s: 180.0 }) == OnePace
expect Health.cause("pace", "Swim", { ..sw0, best_400_s: 200.0, best_200_s: 95.0 }) == PastRecord
expect Health.cause("pace", "Swim", sw0) == NotDerived
# A 400 m in 396 s beside a 200 m in 176 s, the window's fastest of each,
# swims at 2 x 176 / 396 = 0.889 of the 200 m's speed, too slow for two
# all-out swims (Thresholds.css_all_out): the reason names the pair and why,
# its ratio rounded down so it never reads as the floor itself
expect {
	w = { ..sw0, best_400_s: 396.0, best_200_s: 176.0 }
	s = Health.sentence(Metric, { signal: "pace", sport: "Swim", name: "swimming", expired: "", setting: "" }, w)
	Health.cause("pace", "Swim", w) == NotAllOut
		and s == "the fastest 400 m (6:36) is too slow beside the fastest 200 m (2:56) for two all-out swims: its speed is 0.88 of the 200 m's, under the 0.90 all-out pairs reach, so the two give no critical swim speed"
		and Health.speed_ratio_hundredths(391.0, 175.9) == 89
}
# a derived CSS names the pair it was read from: one swim's own pair, or
# the window's fastest 400 m and 200 m
expect {
	row = |w| Health.row(Metric, { sport: "Swim", setting: "pool", signal: "pace", value: 1.087, test: { value: 0.0, kind: "", date: "" }, expired: { kind: "", date: "" } }, w)
	own = { ..sw0, best_400_s: 350.0, pair_400_s: 360.0, pair_200_s: 176.0, pair_same_session: Bool.True }
	fastest = { ..sw0, pair_400_s: 360.0, pair_200_s: 176.0 }
	Health.set_line(Metric, row(own)) == "from your 400 m (6:00) and 200 m (2:56) in one swim within 60 days"
		and Health.set_line(Metric, row(fastest)) == "from your fastest 400 m (6:00) and 200 m (2:56) in 60 days"
}
# An open-water swim recorded too sparsely for a best is too sparse to time
# an effort over: a window short of two hard 400 m efforts says so, before
# the efforts it lacks; with two the sparse swims do not matter
expect Health.cause("pace", "Swim", { ..sw0, efforts_400: 0, efforts_200: 0, too_sparse: 3 }) == TooSparse
expect Health.cause("pace", "Swim", { ..sw0, with_hr: 0, efforts_400: 0, efforts_200: 0, too_sparse: 1 }) == TooSparse
expect Health.cause("pace", "Swim", { ..sw0, efforts_400: 1, too_sparse: 1 }) == TooSparse
expect Health.cause("pace", "Swim", { ..sw0, too_sparse: 2 }) == NotDerived
expect {
	s = Health.sentence(Metric, { signal: "pace", sport: "Swim", name: "swimming", expired: "", setting: "" }, { ..sw0, efforts_400: 0, efforts_200: 0, too_sparse: 3 })
	n = Health.next({ signal: "pace", family: "Swim", name: "swimming", setting: "" }, { ..sw0, efforts_400: 0, efforts_200: 0, too_sparse: 3 })
	s == "3 of 6 swimming sessions of 20 minutes or more are recorded too sparsely to time an effort over, their samples a median of more than 30 s apart; critical swim speed needs a hard 400 m in two swims"
		and n == "a device recording a sample at least every 30 s, or a pool swim recorded with its lengths, gives a swim its efforts; ${Sports.css_mark}; ${Health.meanwhile_how}"
}
# a run's pace and a swim's power keep the 20-minute rule
expect Health.cause("pace", "Run", sw0) == Health.absence("pace", sw0) and Health.cause("power", "Swim", sw0) == Health.absence("power", sw0)

# each swimming sentence and what sets it, pinned whole
expect {
	s = |w| Health.sentence(Metric, { signal: "pace", sport: "Swim", name: "swimming", expired: "", setting: "" }, w)
	s({ ..sw0, with_hr: 0, efforts_400: 0, efforts_200: 0 }) == "6 swimming sessions in 60 days, none with heart rate to judge a 400 m or 200 m effort by"
		and s({ ..sw0, efforts_400: 0, efforts_200: 0 }) == "no swimming session in 60 days holds a 400 m effort between rests that ended above zone 3"
		and s({ ..sw0, efforts_400: 1 }) == "one swimming session in 60 days holds a hard 400 m effort (6:00); critical swim speed needs two"
		and s({ ..sw0, efforts_200: 0, best_200_s: 0.0 }) == "2 swimming sessions in 60 days hold a hard 400 m effort (fastest 6:00), and none a separate hard 200 m"
		and s({ ..sw0, best_200_s: 180.0 }) == "the fastest 200 m (3:00) is not faster per metre than the fastest 400 m (6:00), so the two give no critical swim speed"
		and s({ ..sw0, best_400_s: 200.0, best_200_s: 95.0 }) == "the fastest 400 m (3:20) and 200 m (1:35) give a speed past the 400 m world record's, so one of them is a recording fault"
}
expect {
	n = |w| Health.next({ signal: "pace", family: "Swim", name: "swimming", setting: "" }, w)
	n({ ..sw0, with_hr: 0, efforts_400: 0, efforts_200: 0 }) == "a heart-rate strap recording the swims lets their efforts count, or a marked test: `stride mark <id> css`; ${Health.meanwhile_how}"
		and n({ ..sw0, efforts_400: 1 }) == "${Sports.css_mark}; ${Health.meanwhile_how}"
}

# each sentence, pinned whole (ADR 0012's closed-set guard)
expect {
	s = |sig, w| Health.sentence(Metric, { signal: sig, sport: if (sig == "power") "Ride" else "Run", name: if (sig == "power") "cycling" else "running", expired: "", setting: "" }, w)
	s("power", { ..w0, sessions: 0 }) == "no cycling session in the last 60 days"
		and s("power", { ..w0, signal_sessions: 0, bests: 0 }) == "6 cycling sessions in 60 days, none with power from a power meter"
		and s("power", { ..w0, bests: 0 }) == "no cycling session in 60 days holds 20 minutes of power"
		and s("pace", { ..w0, long_signal: 0, bests: 0 }) == "no running session in 60 days holds 20 minutes of pace that counts"
		and s("pace", { ..w0, bests: 1, judged: 1, best: 3.0 }) == "1 of 6 running sessions of 20 minutes or more held an unbroken 20 minutes of pace; a threshold pace needs two"
		and s("power", { ..w0, bests: 1, judged: 1 }) == "one cycling session in 60 days holds a 20-minute best (97 W); an FTP needs two sessions with one"
		and s("power", w0) == "your best 20 minutes, 97 W, spent at most 0:10 above zone 3; an FTP needs a 20-minute best with 5:00 above zone 3"
		and s("pace", { ..w0, best: 3.0 }) == "your best 20 minutes, 5:33 /km, spent at most 0:10 above zone 3; a threshold pace needs a 20-minute best with 5:00 above zone 3"
		and s("pace", { ..w0, best: 2.5, max_z4_s: 0 }) == "your best 20 minutes, 6:40 /km, spent no time above zone 3; a threshold pace needs a 20-minute best with 5:00 above zone 3"
		and s("power", { ..w0, judged: 4 }) == "2 of 6 20-minute bests carry too little heart rate to judge, and none of the rest spent 5:00 above zone 3"
		and s("power", { ..w0, hard: 1 }) == "the 60-day derivation found none"
}

expect Health.sentence(Metric, { signal: "power", sport: "Ride", name: "cycling", expired: "your ftp20 test on 2026-08-01 is past its 90 days", setting: "" }, { ..w0, sessions: 0 }) == "no cycling session in the last 60 days; your ftp20 test on 2026-08-01 is past its 90 days"

# what sets each one, pinned whole, by signal and sport
expect {
	n = |sig, fam, w| Health.next({ signal: sig, family: fam, name: "x", setting: "" }, w)
	n("power", "Ride", w0) == "one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride mark <id> ftp20`"
		and n("pace", "Run", w0) == "one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride mark <id> 5k`"
		and n("pace", "Swim", w0) == "a heart-rate strap recording the swims lets their efforts count, or a marked test: `stride mark <id> css`; ${Health.meanwhile_how}"
		and n("power", "Rowing", w0) == "one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride mark <id> ftp20`"
		and n("pace", "Rowing", w0) == "one 20-minute effort with 5:00 above zone 3 sets it"
		and n("power", "Ride", { ..w0, signal_sessions: 0, bests: 0 }) == "a power meter or smart trainer gives x its power; heart rate scores it meanwhile"
		and n("pace", "Run", { ..w0, bests: 1 }) == "a watch recording every second keeps 20 minutes of pace unbroken; a marked test sets one too: `stride mark <id> 5k`"
		and n("power", "Ride", { ..w0, judged: 4 }) == "the same effort with heart rate recorded sets it, or a marked test: `stride mark <id> ftp20`"
		and n("power", "Ride", { ..w0, bests: 1, judged: 1 }) == "a second session with a 20-minute best sets it, if one of them spent 5:00 above zone 3"
}

# no sentence a reason or a remedy prints is advice (ADR 0012's second layer)
expect {
	ws = [{ ..w0, sessions: 0 }, { ..w0, signal_sessions: 0, bests: 0 }, { ..w0, bests: 0 }, { ..w0, bests: 1, judged: 1 }, w0, { ..w0, judged: 4 }, { ..w0, hard: 1 }]
	texts = List.join(List.map(ws, |w| [Health.sentence(Metric, { signal: "power", sport: "Ride", name: "cycling", expired: "", setting: "" }, w), Health.next({ signal: "power", family: "Ride", name: "cycling", setting: "" }, w), Health.next({ signal: "pace", family: "Run", name: "running", setting: "" }, w)]))
	List.all(texts, |t| !(Metrics.has_coaching_language(t)))
}

# a set threshold carries no reason; an absent one carries its code, and the
# seconds above zone 3 are flagged absent when no best was judged
expect {
	t0 = { value: 0.0, kind: "", date: "" }
	set = Health.row(Metric, { sport: "Ride", setting: "", signal: "power", value: 235.0, test: t0, expired: { kind: "", date: "" } }, { ..w0, hard: 2 })
	refused = Health.row(Metric, { sport: "Ride", setting: "", signal: "power", value: 0.0, test: t0, expired: { kind: "", date: "" } }, w0)
	unjudged = Health.row(Metric, { sport: "Rowing", setting: "", signal: "power", value: 0.0, test: t0, expired: { kind: "", date: "" } }, { ..w0, bests: 1, judged: 0 })
	set.known and set.source == "derived" and set.reason_code == "" and set.reason == ""
		and !refused.known and refused.source == "none" and refused.reason_code == "none_hard" and refused.max_z4_s == 10 and refused.max_z4_known
		and unjudged.reason_code == "one_best" and !unjudged.max_z4_known and unjudged.max_z4_s == 0 and unjudged.name == "rowing"
}

# a test in force at or above the derivation is what sets the row
expect {
	r = Health.row(Metric, { sport: "Ride", setting: "", signal: "power", value: 250.0, test: { value: 250.0, kind: "ftp20", date: "2026-12-01" }, expired: { kind: "", date: "" } }, w0)
	r.source == "test" and r.test_kind == "ftp20" and Health.set_line(Metric, r) == "from your ftp20 test on 2026-12-01" and Health.value_line(Metric, r) == "FTP 250 W"
}

# an FTP heart rate judged none of the bests behind is labelled unjudged on
# its row, says what settles it, and names itself in THRESHOLDS' summary; a
# told effort that outranks it names the told one instead, and a population
# no told effort sets names no telling
expect {
	t0 = { value: 0.0, kind: "", date: "" }
	no_told = { effort: "", relation: "", date: "" }
	erg = Health.with_told(Health.row(Metric, { sport: "Rowing", setting: "", signal: "power", value: 103.0, test: t0, expired: { kind: "", date: "" } }, { ..w0, judged: 0, best: 108.0 }), no_told, Bool.True)
	told = Health.with_told(Health.row(Metric, { sport: "Rowing", setting: "", signal: "power", value: 192.0, test: t0, expired: { kind: "", date: "" } }, { ..w0, judged: 0, best: 108.0 }), { effort: "6 km in 24:00", relation: "Concept2", date: "2026-12-20" }, Bool.False)
	water = Health.with_told(Health.row(Metric, { sport: "RowingOnWater", setting: "", signal: "power", value: 150.0, test: t0, expired: { kind: "", date: "" } }, { ..w0, judged: 0 }), no_told, Bool.True)
	area = Health.thresholds_area(Metric, [erg], [], [])
	erg.source == "unjudged"
		and Health.set_line(Metric, erg) == "from your best 20 minutes in 60 days, 108 W, on rowing sessions with too little heart rate to judge them"
		and erg.next == "a heart-rate strap on one hard session, or a 20-minute test, recent race or best time told to stride (${Health.told_how("power", "Rowing", "")}), settles it"
		and told.source == "self_reported"
		and water.source == "unjudged" and !(Str.contains(water.next, "told to stride"))
		and area.summary == "1 of 1 set, not confirmed by heart rate: rowing"
		and List.map(area.items, |i| i.next) == [erg.next]
		and (Health.in_units(Imperial, erg)).next == erg.next
		and !(Metrics.has_coaching_language(erg.next))
}

# ── efficiency: the earlier half of the window against the later ───────
steady : I64, Str, F64 -> Health.Steady
steady = |day, sport, np| { day, row: { name: "X", date: Dates.days_to_date_str(day), sport, distance_m: 0.0, moving_time: 3600, np_w: np, avg_hr: 130.0, avg_hr_scored: 130.0, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: Bool.False, id: 0 }, place: "", work: { per_beat: 0.0, known: Bool.False } }

expect {
	today = 20000
	e = Health.efficiency([steady(today - 80, "Ride", 130.0), steady(today - 70, "Ride", 130.0), steady(today - 20, "Ride", 143.0), steady(today - 10, "Ride", 143.0)], today)
	e.known and e.lens == "power" and e.name == "cycling" and (e.delta_pct - 10.0).abs() < 0.001 and e.early_sessions == 2 and e.late_sessions == 2 and Health.trend_word(e) == "growing"
}

# one session in a half is no trend, and the sport with the most sessions is
# the one read
expect {
	today = 20000
	e = Health.efficiency([steady(today - 80, "Ride", 130.0), steady(today - 20, "Ride", 143.0), steady(today - 10, "Ride", 143.0), steady(today - 85, "VirtualRide", 100.0), steady(today - 84, "VirtualRide", 100.0), steady(today - 15, "VirtualRide", 99.0), steady(today - 5, "VirtualRide", 99.0)], today)
	e.known and e.sport == "VirtualRide" and Health.trend_word(e) == "holding"
		and !(Health.efficiency([steady(today - 80, "Ride", 130.0), steady(today - 20, "Ride", 143.0), steady(today - 10, "Ride", 143.0)], today)).known
}

expect {
	e = { known: Bool.True, sport: "Ride", setting: "", name: "cycling", lens: "power", early: 1.0, late: 1.06, delta_pct: 6.2, early_sessions: 3, late_sessions: 3, since: "2026-09-14", reason_code: "", reason: "" }
	Health.efficiency_line(e) == "+6% power per heartbeat on steady cycling since September"
		and Health.trend_word({ ..e, delta_pct: -2.5 }) == "falling"
		and !(Metrics.has_coaching_language(Health.efficiency_line(e)))
}

# ── durability: the longest steady session's drift ─────────────────────
drift_session : Str, I64, F64, F64 -> Health.DriftSession
drift_session = |date, moving_time, drift_pct, change| { date, sport: "Ride", moving_time, drift_pct, output_change_pct: change, output_known: Bool.True }

expect {
	d = Health.durability([drift_session("2026-12-01", 3600, 7.0, 1.0), drift_session("2026-12-05", 7500, 3.14, -2.0)])
	d.known and d.held and d.date == "2026-12-05" and d.output_change_pct == -2.0 and d.reason_code == ""
		and Health.durability_line(d) == "3.1% heart-rate drift on the longest steady session (cycling, 2.1 h, 2026-12-05); under the 5.0% mark of an aerobic base"
		and !(Metrics.has_coaching_language(Health.durability_line(d)))
}

# A session whose second half is easier at a steady heart rate: after its
# warm-up, 200 W then 160 W at 140 bpm. Its Pa:HR reads 20% drift, all of it
# the easier half, so durability reads no drift from it; a shorter session
# that held its output is read instead, and alone the easier one leaves the
# marker absent. The output steps down at the midpoint of the settled part,
# 600 + 2999 // 2.
expect {
	power = Iter.fold((0.I64..<3600).iter(), [], |acc, t| List.append(acc, { t, v: if (t < 2099) 200.0 else 160.0 }))
	hr = Iter.fold((0.I64..<3600).iter(), [], |acc, t| List.append(acc, { t, v: 140.0 }))
	match Durability.durability_halves(power, hr, 3600) {
		Known(h) => {
			easier = { date: "2026-11-28", sport: "Ride", moving_time: 3600, drift_pct: h.drift_pct, output_change_pct: h.output_change_pct, output_known: Bool.True }
			alone = Health.durability([easier])
			beside = Health.durability([easier, drift_session("2026-11-20", 2400, 2.0, 0.5)])
			(h.drift_pct - 20.0).abs() < 0.01 and (h.output_change_pct + 20.0).abs() < 0.01
				and !alone.known and alone.reason_code == "output_not_held"
				and Health.durability_line(alone) == "the one steady session in 90 days with a heart-rate drift reading did not hold its output within 5.0% between its halves, and drift read across a change of output measures that change"
				and !(Metrics.has_coaching_language(alone.reason))
				and beside.known and beside.date == "2026-11-20" and beside.drift_pct == 2.0
		}

		Unknown => Bool.False
	}
}

# A steady session whose heart rate rises in its first minutes: 200 W
# throughout, heart rate climbing from 95 to 135 bpm over its first eight
# minutes and holding there. Read after its warm-up, its drift is zero; read
# over the whole session, the low first minutes alone would read as drift.
expect {
	power = Iter.fold((0.I64..<3600).iter(), [], |acc, t| List.append(acc, { t, v: 200.0 }))
	hr = Iter.fold((0.I64..<3600).iter(), [], |acc, t| List.append(acc, { t, v: if (t < 480) 95.0 + 40.0 * t.to_f64() / 480.0 else 135.0 }))
	match Durability.durability_halves(power, hr, 3600) {
		Known(h) => {
			d = Health.durability([{ date: "2026-11-03", sport: "Ride", moving_time: 3600, drift_pct: h.drift_pct, output_change_pct: h.output_change_pct, output_known: Bool.True }])
			d.known and d.held and (d.drift_pct).abs() < 0.5 and (d.output_change_pct).abs() < 0.5
		}

		Unknown => Bool.False
	}
}

# the settled part is what the coverage gate reads: a 20-minute session
# keeps ten minutes to split, and one shorter than the warm-up has none
expect {
	watts = |n| Iter.fold((0.I64..<n).iter(), [], |acc, t| List.append(acc, { t, v: 200.0 }))
	beats = |n| Iter.fold((0.I64..<n).iter(), [], |acc, t| List.append(acc, { t, v: 130.0 }))
	twenty =
		match Durability.durability_halves(watts(1200), beats(1200), 1200) {
			Known(_) => Bool.True
			Unknown => Bool.False
		}
	short =
		match Durability.durability_halves(watts(500), beats(500), 500) {
			Known(_) => Bool.False
			Unknown => Bool.True
		}
	twenty and short
}

# the tolerance holds in both directions and at its edge; a session whose
# halves could not be read again never qualifies
expect {
	at_edge = Health.durability([drift_session("2026-12-01", 3600, 4.0, 5.0)])
	harder = Health.durability([drift_session("2026-12-01", 3600, -6.0, 5.1)])
	easier = Health.durability([drift_session("2026-12-01", 3600, 6.0, -5.1)])
	unread = Health.durability([{ ..drift_session("2026-12-01", 3600, 4.0, 0.0), output_known: Bool.False }])
	at_edge.known and !harder.known and !easier.known and !unread.known
		and Health.durability_line(Health.durability([drift_session("a", 1, 9.0, 9.0), drift_session("b", 2, 9.0, -9.0)])) == "none of the 2 steady sessions in 90 days with a heart-rate drift reading held its output within 5.0% between its halves, and drift read across a change of output measures that change"
}

# with no drift reading at all the reason says what one needs
expect {
	d = Health.durability([])
	!d.known and d.reason_code == "no_drift"
		and d.reason == "no steady session in 90 days has a heart-rate drift reading, which needs heart rate and power, or speed on a run or swim"
		and !(Metrics.has_coaching_language(d.reason))
}

# the doctor's EASY WORK area carries each absent marker with its reason
# code and what gives it a reading
expect {
	none = Health.efficiency([], 0)
	unsteady = Health.durability([drift_session("2026-12-01", 3600, 9.0, -9.0)])
	a = Health.easy_area(none, unsteady, Health.work_share([], 0), [])
	b = Health.easy_area(none, Health.durability([]), Health.work_share([], 0), [])
	a.summary == Health.durability_line(unsteady)
		and List.map(a.items, |i| "${i.label}: ${i.reason_code}") == ["efficiency: too_few", "durability: output_not_held"]
		and List.all(a.items, |i| !(Str.is_empty(i.next)))
		and b.summary == "no steady session carries both heart rate and a reading of its power or speed"
		and List.map(b.items, |i| i.reason_code) == ["too_few", "no_drift"]
}

# ── why neither marker can read: the window's steady sessions ─────────
# A walker's strapped walks and hikes carry heart rate and speed, and the
# markers read neither sport; a gym-goer's elliptical and lifts carry heart
# rate and nothing to set it against; strapless sessions carry no heart
# rate; a strapless rider's sessions split against an unjudged threshold are not
# known to be steady, and say so rather than that none was steady; and a
# ride with heart rate and power leaves each marker's own reason standing.
expect {
	k = |sport, sessions, with_hr, with_output, with_both| { sport, sessions, with_hr, with_output, with_both, unjudged: 0 }
	unjudged = [{ ..k("VirtualRide", 0, 0, 0, 0), unjudged: 28 }, { ..k("Rowing", 0, 0, 0, 0), unjudged: 28 }]
	eu = Health.efficiency_marker(Health.efficiency([], 0), unjudged)
	walker = [k("Walk", 30, 14, 30, 14), k("Hike", 8, 4, 8, 4)]
	gym = [k("Elliptical", 12, 12, 0, 0), k("WeightTraining", 40, 38, 0, 0)]
	strapless = [k("Run", 6, 0, 6, 0)]
	runs_only = [{ ..k("Run", 0, 0, 0, 0), unjudged: 34 }]
	rider = [k("Ride", 4, 4, 4, 4), k("Walk", 9, 9, 9, 9)]
	none = Health.efficiency([], 0)
	no_drift = Health.durability([])
	ew = Health.efficiency_marker(none, walker)
	dw = Health.durability_marker(no_drift, walker)
	eg = Health.efficiency_marker(none, gym)
	Health.steady_cause(walker) == NotRead(["walking", "hiking"], 18)
		and ew.reason_code == "sport_not_read" and dw.reason_code == "sport_not_read" and ew.reason == dw.reason
		and ew.reason == "18 steady walking and hiking sessions in 90 days carry heart rate and speed, and efficiency and durability read only rides, runs, rows and swims"
		and eg.reason_code == "no_output"
		and eg.reason == "50 steady elliptical and strength sessions in 90 days carry heart rate and no power or speed to set it against"
		and (Health.efficiency_marker(none, strapless)).reason == "none of the 6 steady sessions in 90 days carries heart rate"
		and (Health.efficiency_marker(none, strapless)).reason_code == "no_hr"
		and (Health.efficiency_marker(none, [])).reason_code == "no_sessions"
		and Health.steady_cause(unjudged) == Unjudged(["VirtualRide", "Rowing"], 56) and Health.steady_cause([{ ..k("Ride", 0, 0, 0, 0), unjudged: 1 }]) == Unjudged(["Ride"], 1)
		and eu.reason_code == "split_unjudged"
		and eu.reason == "stride can't tell whether your 56 sessions of 20 minutes or more in 90 days were steady: it knows no hard cycling or rowing effort to compare them with"
		and (Health.durability_marker(Health.durability([]), unjudged)).reason == eu.reason
		and Health.steady_cause(List.concat(unjudged, strapless)) == NoHr(6)
		and Health.efficiency_marker(none, rider) == none
		and Health.durability_marker(no_drift, rider) == no_drift
		and List.all([ew.reason, eg.reason, eu.reason, (Health.efficiency_marker(none, [])).reason], |t| !(Metrics.has_coaching_language(t)))
		and List.all(["no_sessions", "split_unjudged", "sport_not_read", "no_output", "no_hr", "too_few", "no_drift", "output_not_held"], |c| !(Str.is_empty(Health.marker_next(c, ["Run"]))) and !(Metrics.has_coaching_language(Health.marker_next(c, ["Run"]))))
		and (Health.easy_area(ew, dw, Health.work_share([], 0), [])).summary == ew.reason
		and Health.unjudged_sports(unjudged) == ["VirtualRide", "Rowing"] and Health.unjudged_sports(walker) == []
		and List.all((Health.easy_area(Health.efficiency_marker(none, runs_only), Health.durability_marker(no_drift, runs_only), Health.work_share([], 0), Health.unjudged_sports(runs_only))).items, |i| Str.contains(i.next, "with your own numbers: `stride tell run 5k/25:00`"))
		and Health.easy_line(ew, dw) == "easy training: no hard session in 28 days and no threshold set, so no time in zone 5; ${ew.reason}"
}

# a marker that read a session keeps its own reason: a drift read across a
# change of output, and a known trend, are never replaced by the census
expect {
	k = { sport: "Walk", sessions: 9, with_hr: 9, with_output: 9, with_both: 9, unjudged: 0 }
	unsteady = Health.durability([drift_session("2026-12-01", 3600, 9.0, -9.0)])
	Health.durability_marker(unsteady, [k]) == unsteady
}

# ── zones: where they came from, and what the heart rate says ──────────
expect Health.tanaka_max(40) == 180 and Health.tanaka_max(30) == 187
expect Health.zone_basis(Config.zone_bounds(Max(180)), { lthr: [], age: 40 }) == "age_formula"
expect Health.zone_basis(Config.zone_bounds(Threshold(160)), { lthr: [160], age: 40 }) == "test"
expect Health.zone_basis(Config.zone_bounds(Threshold(161)), { lthr: [], age: 0 }) == "heart_rate"
expect Health.zone_basis([120, 145, 158, 168], { lthr: [], age: 0 }) == "setting"
expect Health.zone_basis([], { lthr: [], age: 0 }) == "missing"

expect {
	zb = Config.zone_bounds(Max(180))
	z = |maxima, n| Health.zone_check({ bounds: zb, basis: "age_formula", maxima, sessions_in_z4: n, age: 40 })
	never = z([140.0, 142.0, 150.0], 0)
	above = z([190.0, 192.0], 3)
	fits = z([178.0, 179.0], 4)
	never.finding == "zone4_never_reached" and never.z4_start == 153 and never.implied_max == 180 and never.recorded_max == 142
		and above.finding == "recorded_above_max"
		and fits.finding == "fits"
		and (z([150.0], 0)).finding == "too_few_sessions"
		and (Health.zone_check({ bounds: [], basis: "missing", maxima: [], sessions_in_z4: 0, age: 0 })).finding == "no_zones"
		and Health.zone_sentence(never) == "your highest recorded is 142 bpm, under zone 4: no session in 90 days reached it, which an athlete who has not trained hard also shows"
		and Health.zone_sentence(above) == "your heart rate has reached 190 bpm, above the 180 bpm maximum your zones were built from"
		and (Health.zones_area(never, Bool.True, Bool.False)).summary == "from Tanaka's age formula: 208 - 0.7 x your age of 40 = 180 bpm; zone 4 starts at 153 bpm"
		and (Health.zones_area(never, Bool.True, Bool.False)).state == "sound" and Health.zone_next(never, Bool.True) == ""
		and (Health.zones_area(fits, Bool.True, Bool.False)).state == "sound"
}

# ── the areas and the sentence over them ───────────────────────────────
counts0 : Health.Counts
counts0 = { activities: 512, unanalyzed: 0, awaiting: 0, awaiting_known: Bool.True, config_error: "", zones_unset: Bool.False, undateable: 0, unrankable: 0, time_ok: Bool.True, in_utc: Bool.False, strength_without_sets: 0, strength_unread_lines: 0, strength_unrated: 0, strength_calibrated: 0, strength_hr_alone: 0, workouts_setless: 0, workouts_lifting: 0, rated: 40, conf_high: 10, conf_medium: 400, conf_low: 2, conf_none: 0, unscored: [], imputed: [], coverage: { ..Scoring.no_tally, sessions: 512, moving_time: 512 * 3600 }, hr_missing_streak: 0, pending_streams: 0, pending_routes: 0, pending_laps: 0, capped: 0, connected: Bool.True }

expect (Health.data_area(counts0)).summary == "512 activities, each dated and scored" and (Health.data_area(counts0)).state == "sound"
expect (Health.data_area({ ..counts0, undateable: 1 })).state == "problem"

# Sessions never scored (no metrics row) and sessions waiting to be scored
# again are counted apart. One never scored leaves a number missing: DATA
# names it under SCORING, which counts it unscored, gives the step that
# scores it and asks for attention. One waiting to be scored again keeps
# its load: SCORING still counts it scored and says how many wait, and
# DATA says why, true of every cause, with the step, a note rather than a
# fault. `awaiting` holds both, so the count waiting is what it holds
# beyond the never scored, never below zero, and none while it is unknown.
expect {
	tally = |total, unscored| { ..Scoring.no_tally, sessions: total, moving_time: total * 3600, unscored: { sessions: unscored, moving_time: unscored * 3600 } }
	at = |unanalyzed, awaiting| { ..counts0, activities: 90, unanalyzed, awaiting, coverage: tally(90, unanalyzed) }
	both = at(17, 20)
	new_only = at(17, 17)
	old_only = at(0, 17)
	one_each = at(1, 2)
	neither = at(0, 0)
	data = |c| Health.data_area(c)
	scoring = |c| Health.scoring_area(c)
	items = |c| List.map((data(c)).items, |i| { value: i.value, evidence: i.evidence, next: i.next })
	(data(new_only)).summary == "90 activities, each dated; 17 not scored yet, named under SCORING"
		and (data({ ..new_only, conf_none: 17 })).summary == "90 activities, each dated; 17 not scored yet, named under SCORING"
		and (data(new_only)).state == "sound"
		and items(new_only) == []
		and (scoring(new_only)).summary == "73 of 90 sessions scored; 17 not scored yet - `stride analyze` scores them"
		and (scoring(new_only)).state == "check"
		and (data(old_only)).summary == "90 activities, each dated and scored"
		and (data(old_only)).state == "sound"
		and items(old_only) == [{ value: "17 to score again", evidence: "17 sessions keep their load until stride scores them again: something they were scored with has changed (a threshold, your zones, the recording or its rating, or stride itself after an update)", next: "`stride analyze` scores them again" }]
		and (scoring(old_only)).summary == "every session has its load; 17 of them wait to be scored again"
		and (scoring(old_only)).state == "sound"
		and (data(both)).summary == "90 activities, each dated; 17 not scored yet, named under SCORING"
		and (scoring(both)).summary == "73 of 90 sessions scored; 17 not scored yet - `stride analyze` scores them; 3 wait to be scored again"
		and items(one_each) == [{ value: "1 to score again", evidence: "1 session keeps its load until stride scores it again: something it was scored with has changed (a threshold, your zones, the recording or its rating, or stride itself after an update)", next: "`stride analyze` scores it again" }]
		and (scoring(one_each)).summary == "89 of 90 sessions scored; 1 not scored yet - `stride analyze` scores it; 1 waits to be scored again"
		and (scoring(at(0, 1))).summary == "every session has its load; 1 of them waits to be scored again"
		and (data(neither)).summary == "90 activities, each dated and scored"
		and items(neither) == []
		and (scoring(neither)).state == "sound"
		and (data({ ..both, awaiting: 5 })).summary == "90 activities, each dated; 17 not scored yet, named under SCORING"
		and List.all(items({ ..old_only, awaiting_known: Bool.False }), |i| i.value != "17 to score again")
		and (scoring({ ..at(5, 5), coverage: tally(5, 5) })).summary == "0 of 5 sessions scored; 5 not scored yet - `stride analyze` scores them"
}

# With no Strava account connected, `stride sync` refuses before it
# settles analyze, so the step for the sessions waiting to be scored
# again is analyze's own: the window gives it to the coach, or to a
# terminal without one, and never to its U, in the singular and plural.
# Connected, the window's U scores them again.
expect {
	tally = |total| { ..Scoring.no_tally, sessions: total, moving_time: total * 3600 }
	away = |n, awaiting| { ..counts0, activities: n, awaiting, coverage: tally(n), connected: Bool.False }
	nexts = |c| List.map((Health.data_area(c)).items, |i| i.next)
	said = |agent, c| List.map(nexts(c), |t| Say.step(agent, t))
	nexts(away(90, 17)) == ["`stride analyze` scores them"]
		and nexts(away(90, 1)) == ["`stride analyze` scores it"]
		and said(Bool.True, away(90, 17)) == ["ask the coach to score them again"]
		and said(Bool.False, away(90, 17)) == ["in a terminal: stride analyze scores them"]
		and said(Bool.True, away(90, 1)) == ["ask the coach to score it again"]
		and said(Bool.False, away(90, 1)) == ["in a terminal: stride analyze scores it"]
		and said(Bool.True, { ..away(90, 17), connected: Bool.True }) == ["press U to update, or ask the coach"]
		and said(Bool.False, { ..away(90, 1), connected: Bool.True }) == ["press U to update"]
		and List.all([Bool.True, Bool.False], |a| List.all([away(90, 17), away(90, 1)], |c| List.all(said(a, c), |t| !(Str.contains(t, "press U")))))
}

# With a config analyze cannot read, analyze refuses, so SCORING names
# DATA's config item rather than analyze for the sessions never scored,
# and no count waits to be scored again while `awaiting` is unknown. The
# config item says what is wrong, and its fix as the step, which reads
# whole beside a coach and without one. Zones not set at all are ZONES'
# alone: DATA holds no config item for them and stays sound, and SCORING
# names the zones.
expect {
	tally = { ..Scoring.no_tally, sessions: 90, moving_time: 90 * 3600, unscored: { sessions: 17, moving_time: 17 * 3600 } }
	broken = { ..counts0, activities: 90, unanalyzed: 17, awaiting: 0, awaiting_known: Bool.False, config_error: "hr_z1_max is set to 'abc', which is not a number — fix it with `stride config set hr_z1_max <value>`", coverage: tally }
	s = (Health.scoring_area(broken)).summary
	d = Health.data_area(broken)
	item = |c| List.map((Health.data_area(c)).items, |i| { label: i.label, evidence: i.evidence, next: i.next })
	unset = { ..broken, config_error: "your heart-rate zones are not set — run `stride setup`, which proposes them from your activities' heart rates", zones_unset: Bool.True }
	s == "73 of 90 sessions scored; 17 not scored yet - the config under DATA needs fixing first"
		and !(Str.contains(s, "stride analyze"))
		and d.state == "problem"
		and d.summary == "90 activities, each dated"
		and item(broken) == [{ label: "config", evidence: "hr_z1_max is set to 'abc', which is not a number", next: "`stride config set hr_z1_max <value>` fixes it" }]
		and List.map(item(broken), |i| Say.step(Bool.False, i.next)) == ["in a terminal: stride config set hr_z1_max <value> fixes it"]
		and List.map(item(broken), |i| Say.step(Bool.True, i.next)) == ["ask the coach to fix it"]
		and item(unset) == [] and (Health.data_area(unset)).state == "sound"
		and (Health.scoring_area(unset)).summary == "73 of 90 sessions scored; 17 not scored yet - your heart-rate zones need setting first, under ZONES"
		and item({ ..broken, config_error: "the zone config could not be read" }) == [{ label: "config", evidence: "the zone config could not be read", next: "" }]
		and (Health.scoring_area({ ..broken, unanalyzed: 1, coverage: { ..tally, unscored: { sessions: 1, moving_time: 3600 } } })).summary == "89 of 90 sessions scored; 1 not scored yet - the config under DATA needs fixing first"
}

# Doctor's verdict names how many sessions wait to be scored again and
# the step, as after an update that moves metrics_rev, when every session
# waits and DATA stays sound; with none waiting it says nothing of it.
expect {
	tally = |total| { ..Scoring.no_tally, sessions: total, moving_time: total * 3600 }
	at = |n, awaiting, connected| { ..counts0, activities: n, awaiting, coverage: tally(n), connected }
	verdict = |c| Health.verdict_sentence([Health.data_area(c), Health.scoring_area(c), Health.sync_area(c)], Health.efficiency([], 0), c)
	all = at(512, 512, Bool.True)
	verdict(all) == "your data is sound; 512 sessions wait to be scored again, and the numbers drawn from them stay as they were until then - `stride analyze` scores them again."
		and (Health.data_area(all)).state == "sound"
		and verdict(at(90, 1, Bool.True)) == "your data is sound; 1 session waits to be scored again, and the numbers drawn from it stay as they were until then - `stride analyze` scores it again."
		and verdict(at(90, 17, Bool.False)) == "your data is sound; 17 sessions wait to be scored again, and the numbers drawn from them stay as they were until then - `stride analyze` scores them."
		and Say.step(Bool.True, verdict(all)) == "your data is sound; 512 sessions wait to be scored again, and the numbers drawn from them stay as they were until then - press U to update, or ask the coach."
		and Say.step(Bool.False, verdict(at(90, 17, Bool.False))) == "your data is sound; 17 sessions wait to be scored again, and the numbers drawn from them stay as they were until then - in a terminal: stride analyze scores them."
		and Say.step(Bool.True, verdict(at(90, 17, Bool.False))) == "your data is sound; 17 sessions wait to be scored again, and the numbers drawn from them stay as they were until then - ask the coach to score them again."
		and verdict(at(90, 0, Bool.True)) == "your data is sound."
		and verdict({ ..at(90, 17, Bool.True), awaiting_known: Bool.False, config_error: "x" }) == "your data has a problem."
}
expect (Health.scoring_area(counts0)).summary == "every session scored, mostly on heart rate or your ratings"
# an athlete who has rated nothing is not told her load came from ratings
expect (Health.scoring_area({ ..counts0, rated: 0 })).summary == "every session scored, mostly on heart rate"

# A history whose long sessions went unscored says so in hours as well as
# sessions, a session not yet analyzed counting as unscored, and one with
# nothing scored says that rather than share out nothing
expect {
	long = { ..Scoring.no_tally, sessions: 194, moving_time: 301 * 3600, unscored: { sessions: 112, moving_time: 183 * 3600 } }
	none = { ..Scoring.no_tally, sessions: 5, moving_time: 5 * 3600, unscored: { sessions: 5, moving_time: 5 * 3600 } }
	(Health.scoring_area({ ..counts0, rated: 0, coverage: long })).summary == "82 of 194 sessions scored (118.0 of 301.0 h), mostly on heart rate"
		and (Health.scoring_area({ ..counts0, coverage: none })).summary == "nothing scored yet"
		and (Health.scoring_area({ ..counts0, coverage: Scoring.no_tally })).summary == "nothing scored yet"
}

# A history with unscored sessions does not read as each one scored: DATA
# says how many are unscored and SCORING names them
expect (Health.data_area({ ..counts0, conf_none: 29 })).summary == "512 activities, each dated; 29 unscored, named under SCORING"

# Each reason a session carries no load is its own SCORING item, with the
# reason's code, the sports it holds and what scores one: sessions too few
# measured sessions of their sport stand before to fill from, swims with
# pace and no critical swim speed, runs with pace and no threshold, and
# sessions with nothing
expect {
	u = |reason, sport, n| { reason, sport, n, moving_time: n * 3600 }
	c = { ..counts0, conf_none: 47, unscored: [u("no_css", "Swim", 29), u("no_threshold_pace", "Run", 3), u("too_few_measured", "Walk", 12), u("too_few_measured", "Hike", 5), u("no_signal", "Yoga", 1)] }
	items = (Health.scoring_area(c)).items
	List.map(items, |i| "${i.label}: ${i.value}: ${i.reason_code}") == ["unscored: 17 sessions, 17.0 h: too_few_measured", "unscored swims: 29 swims, 29.0 h: no_css", "unscored runs: 3 runs, 3.0 h: no_threshold_pace", "unscored: 1 session, 1.0 h: no_signal"]
		and List.map(items, |i| i.evidence) == [
			"walking and hiking with no power, heart rate, rating or relative effort, and fewer than 5 measured sessions of its sport in the 90 days before each to fill its load from",
			"pace with no threshold pace (critical swim speed) to score it against, and no heart rate, rating or relative effort",
			"pace with no threshold to score it against, since their 60 days hold no hard effort, and no heart rate, rating or relative effort",
			"yoga with no power, pace, heart rate, rating or relative effort to score from",
		]
		and List.all(items, |i| Str.starts_with(i.next, "${Health.rating_how} scores one from your rating") and Str.contains(i.next, "Strava's save screen") and Str.contains(i.next, "`stride rate <id> <1-10>`"))
		and (List.get(items, 1)).map_ok(|i| Str.contains(i.next, "`stride mark <id> css`")) == Ok(Bool.True)
		and (List.get(items, 0)).map_ok(|i| i.next) == Ok("${Health.rating_how} scores one from your rating; with 5 measured sessions of its sport in the 90 days before one, it fills from their median")
		and List.all(items, |i| !(Metrics.has_coaching_language(i.evidence)) and !(Metrics.has_coaching_language(i.next)))
		and List.map((Health.scoring_area({ ..counts0, conf_none: 3, unscored: [u("no_threshold_pace", "Run", 3)] })).items, |i| i.label) == ["unscored runs"]
}

# A swim or a run too few measured sessions of its sport stand before to
# fill from is named with the threshold pace that would score its pace
# beside the rating, and a walk is not
expect {
	u = |reason, sport, n| { reason, sport, n, moving_time: n * 3600 }
	items = (Health.scoring_area({ ..counts0, conf_none: 11, unscored: [u("too_few_measured", "Swim", 8), u("too_few_measured", "Run", 3)] })).items
	walk = (Health.scoring_area({ ..counts0, conf_none: 2, unscored: [u("too_few_measured", "Walk", 2)] })).items
	List.map(items, |i| i.evidence) == ["swimming and running with no power, heart rate, rating or relative effort, nor a threshold pace to score a pace against, and fewer than 5 measured sessions of its sport in the 90 days before each to fill its load from"]
		and List.map(items, |i| i.next) == ["${Health.rating_how} scores one from your rating; with 5 measured sessions of its sport in the 90 days before one, it fills from their median; for a swim, ${Sports.css_mark}; for a run, ${Sports.run_threshold_how}"]
		and List.all(walk, |i| !(Str.contains(i.next, "threshold")) and !(Str.contains(i.evidence, "threshold")))
}

# The sessions the fill estimated are one SCORING item that calls their load
# an estimate and names the rating, and for swims the threshold pace, that
# makes one exact; it leaves the verdict and the summary as they were
expect {
	c = { ..counts0, conf_low: 26, imputed: [{ sport: "Swim", n: 24, moving_time: 24 * 3600 }, { sport: "Walk", n: 2, moving_time: 7200 }] }
	area = Health.scoring_area(c)
	walks = (Health.scoring_area({ ..counts0, imputed: [{ sport: "Walk", n: 2, moving_time: 7200 }] })).items
	List.map(area.items, |i| "${i.label}: ${i.value}: ${i.reason_code}") == ["estimated: 26 sessions, 26.0 h: imputed"]
		and area.state == (Health.scoring_area(counts0)).state
		and List.map(area.items, |i| i.evidence) == ["swimming and walking with no power, heart rate, rating or relative effort and no threshold pace, each scored at your median load per hour for its sport over the 90 days before it, an estimate rather than a reading"]
		and List.map(area.items, |i| i.next) == ["${Health.rating_how} scores one from your rating instead; for a swim, ${Sports.css_mark}"]
		and List.map(walks, |i| i.next) == ["${Health.rating_how} scores one from your rating instead"]
		and List.all(area.items, |i| !(Metrics.has_coaching_language(i.evidence)) and !(Metrics.has_coaching_language(i.next)))
}

# Workouts with no recorded sets are named by which side of the split they
# stand on, with the switch that moves them, and leave the verdict alone;
# with none there is no item
expect {
	of = |c| List.keep_if((Health.scoring_area(c)).items, |i| i.label == "workouts")
	inside = of({ ..counts0, workouts_setless: 6 })
	out = of({ ..counts0, workouts_setless: 6, workouts_lifting: 6 })
	one = of({ ..counts0, workouts_setless: 1 })
	List.map(inside, |i| [i.value, i.evidence, i.next]) == [["6 in the split", "6 Workouts with no recorded sets count in the easy, moderate and hard split, as a class worked by heart rate does", "if they are lifting, `stride config set workout_is_lifting on` leaves them out of it"]]
		and List.map(out, |i| [i.value, i.evidence, i.next]) == [["6 read as lifting", "6 Workouts with no recorded sets are read as lifting and left out of the easy, moderate and hard split", "`stride config set workout_is_lifting off` counts them in it again"]]
		and List.map(one, |i| i.evidence) == ["1 Workout with no recorded sets counts in the easy, moderate and hard split, as a class worked by heart rate does"]
		and of(counts0) == []
		and (Health.scoring_area({ ..counts0, workouts_setless: 6 })).state == (Health.scoring_area(counts0)).state
}

# Unrated lifts are named by what scored them: heart rate scaled by the
# athlete's ratings, or heart rate alone when too few rated lifts stand
# beside them, and an athlete who rated none is told ratings would scale them
expect {
	ev = |c| List.map((Health.scoring_area(c)).items, |i| i.evidence)
	ev({ ..counts0, strength_unrated: 65, strength_hr_alone: 65, rated: 0 }) == ["strength sessions scored on heart rate alone, since you have rated none; 5 rated with heart rate would scale the rest by your ratings"]
		and ev({ ..counts0, strength_unrated: 15, strength_calibrated: 15 }) == ["strength sessions scored from heart rate scaled by your other ratings"]
		and ev({ ..counts0, strength_unrated: 6, strength_hr_alone: 6, rated: 3 }) == ["strength sessions scored on heart rate alone, with fewer than 5 rated sessions of their sport with heart rate to scale them by"]
		and ev({ ..counts0, strength_unrated: 9, strength_calibrated: 5, strength_hr_alone: 2 }) == ["5 scored from heart rate scaled by your other ratings; 2 scored on heart rate alone, with fewer than 5 rated sessions of their sport with heart rate to scale them by; 2 with no heart rate to scale"]
}
expect (Health.sync_area(counts0)).summary == "nothing waiting on Strava" and (Health.sync_area({ ..counts0, pending_streams: 4 })).state == "check"

# with no Strava account connected, what is pending is an export's lack:
# nothing waits on Strava, nothing points at a sync, and the verdict stands
expect {
	gone = Health.sync_area({ ..counts0, pending_streams: 60, pending_routes: 60, connected: Bool.False })
	empty = Health.sync_area({ ..counts0, connected: Bool.False })
	gone.summary == "no Strava account connected: a Strava export carries no second-by-second data"
		and gone.state == "sound" and List.is_empty(gone.items)
		and empty.summary == "nothing waiting on Strava"
}

# unset zones on a home an export alone filled name the one heart rate,
# the maximum first, and never bare `stride setup`, whose first steps are
# Strava's; every other home keeps the pointer at setup
expect {
	z = { known: Bool.False, basis: "", z4_start: 0, implied_max: 0, recorded_max: 0, recorded_known: Bool.False, sessions_in_z4: 0, age: 0, age_known: Bool.False, tanaka_max: 0, finding: "no_zones" }
	Health.zone_next(z, Bool.False) == "give one heart rate and all four bounds follow: `stride setup max_hr=<bpm>` (your maximum heart rate) or `stride setup threshold_hr=<bpm>` (your average over an all-out 30 to 60 minute effort)"
		and Health.zone_next(z, Bool.True) == "run `stride setup`, which proposes them from your activities' heart rates"
}

expect {
	t0 = { value: 0.0, kind: "", date: "" }
	no = { kind: "", date: "" }
	rows = [
		Health.row(Metric, { sport: "Rowing", setting: "", signal: "power", value: 71.0, test: t0, expired: no }, { ..w0, hard: 1, best: 75.0 }),
		Health.row(Metric, { sport: "Ride", setting: "", signal: "power", value: 0.0, test: t0, expired: no }, w0),
		Health.row(Metric, { sport: "Run", setting: "", signal: "pace", value: 0.0, test: t0, expired: no }, { ..w0, bests: 0, judged: 0 }),
	]
	a = Health.thresholds_area(Metric, rows, [], [])
	e = { known: Bool.True, sport: "VirtualRide", setting: "", name: "cycling", lens: "power", early: 1.0, late: 1.06, delta_pct: 6.0, early_sessions: 3, late_sessions: 3, since: "2026-09-14", reason_code: "", reason: "" }
	areas = [Health.data_area(counts0), Health.scoring_area(counts0), Health.sync_area(counts0), a]
	a.summary == "1 of 3 set; none yet for cycling, running"
		and a.state == "check"
		and List.map(a.items, |i| i.reason_code) == ["", "none_hard", "pace_unreadable"]
		and Health.verdict_sentence(areas, e, counts0) == "your data is sound; 2 of 3 thresholds are not set yet; steady cycling shows +6% power per heartbeat since September."
		and !(Metrics.has_coaching_language(Health.verdict_sentence(areas, e, counts0)))
}

# Two thresholds set from bests heart rate judged none of: each item carries
# `unjudged`, the area asks for attention, and the verdict calls both set
# and says they may stand on easy sessions, never that none is set.
expect {
	t0 = { value: 0.0, kind: "", date: "" }
	no = { kind: "", date: "" }
	no_told = { effort: "", relation: "", date: "" }
	row = |sport, v| Health.with_told(Health.row(Metric, { sport, setting: "", signal: "power", value: v, test: t0, expired: no }, { ..w0, judged: 0, best: v / 0.95 }), no_told, Bool.True)
	a = Health.thresholds_area(Metric, [row("Ride", 114.0), row("Rowing", 103.0)], [], [])
	areas = [Health.data_area(counts0), Health.scoring_area(counts0), Health.sync_area(counts0), a]
	none = Health.efficiency([], 0)
	List.map(a.items, |i| i.reason_code) == ["unjudged", "unjudged"]
		and a.state == "check"
		and Health.verdict_sentence(areas, none, counts0) == "your data is sound; every threshold is set, 2 of them may stand on easy sessions."
}

# beside a threshold that is not set, the ones that may stand on easy
# sessions are counted among the set ones, never among the missing
expect {
	t0 = { value: 0.0, kind: "", date: "" }
	no = { kind: "", date: "" }
	no_told = { effort: "", relation: "", date: "" }
	set = Health.with_told(Health.row(Metric, { sport: "Rowing", setting: "", signal: "power", value: 103.0, test: t0, expired: no }, { ..w0, judged: 0, best: 108.0 }), no_told, Bool.True)
	judged = Health.row(Metric, { sport: "Ride", setting: "", signal: "power", value: 250.0, test: t0, expired: no }, { ..w0, hard: 1, best: 263.0 })
	absent = Health.row(Metric, { sport: "Run", setting: "", signal: "pace", value: 0.0, test: t0, expired: no }, { ..w0, bests: 0, judged: 0 })
	a = Health.thresholds_area(Metric, [set, judged, absent], [], [])
	areas = [Health.data_area(counts0), Health.scoring_area(counts0), Health.sync_area(counts0), a]
	one = Health.thresholds_area(Metric, [set, absent], [], [])
	Health.verdict_sentence(areas, Health.efficiency([], 0), counts0) == "your data is sound; 1 of 3 thresholds is not set yet; of the 2 set, 1 may stand on easy sessions."
		and Health.verdict_sentence([Health.data_area(counts0), Health.scoring_area(counts0), Health.sync_area(counts0), one], Health.efficiency([], 0), counts0) == "your data is sound; 1 of 2 thresholds is not set yet; the one set may stand on easy sessions."
}

# A new test is due for a set threshold whose 90-day evidence no rule
# accepts, over the fixed days, and for one heart rate judged none of the
# bests behind; none is due for one a test, a told effort or accepted
# evidence stands on, nor for an absent one. Each status says its own
# reason: a best heart rate judged hard is never called not flat out, one
# with too little heart rate is never said to be judged, the fit's own
# statuses name only the bests it read, and critical swim speed is read
# from its 400 m and 200 m.
expect {
	d = |source, status, ev, in_force, signal, sport| Health.test_due({ known: Bool.True, source, signal, sport, next: "settles", test_in_force: in_force, fit_status: status, hard: ev.hard, unhard: ev.unhard, unjudged: ev.unjudged })
	ride = |source, status, ev, in_force| d(source, status, ev, in_force, "power", "Ride")
	all3 = [300, 600, 1200]
	none = { hard: [], unhard: [], unjudged: [] }
	flat = { hard: all3, unhard: [], unjudged: [] }
	soft = { hard: [], unhard: all3, unjudged: [] }
	swim = |status| d("derived", status, none, Bool.False, "pace", "Swim")
	ride("derived", "no_hard_effort", soft, Bool.False) == { due: Bool.True, code: "no_hard_effort", reason: "your 5, 10 and 20-minute bests of the last 90 days were not flat out by heart rate", next: "a 20-minute ride as hard as you can hold sets a new FTP" }
		and (ride("derived", "no_hard_effort", { hard: [300], unhard: [600, 1200], unjudged: [] }, Bool.False)).reason == "your 10 and 20-minute bests of the last 90 days were not flat out by heart rate"
		and (ride("derived", "no_hard_effort", { hard: [600], unhard: [1200], unjudged: [] }, Bool.False)).reason == "your 20-minute best of the last 90 days was not flat out by heart rate"
		and (ride("derived", "no_hard_effort", { hard: [1200], unhard: [], unjudged: [300, 600] }, Bool.False)).reason == "your 5 and 10-minute bests of the last 90 days had too little heart rate to judge them"
		and (ride("derived", "no_hard_effort", { hard: [1200], unhard: [], unjudged: [300] }, Bool.False)).reason == "your 5-minute best of the last 90 days had too little heart rate to judge it"
		and (ride("derived", "no_hard_effort", { hard: [], unhard: [1200], unjudged: [300, 600] }, Bool.False)).reason == "your 20-minute best of the last 90 days was not flat out by heart rate, and your 5 and 10-minute bests had too little heart rate to judge them"
		and (ride("derived", "inconsistent", { hard: [300, 1200], unhard: [600], unjudged: [] }, Bool.False)).reason == "your 5 and 20-minute bests of the last 90 days don't fit one curve, so stride can't read a threshold from them"
		and (ride("derived", "contradicted", flat, Bool.False)).reason == "your 5, 10 and 20-minute bests of the last 90 days don't fit one curve, so stride can't read a threshold from them"
		and (ride("derived", "implausible", { hard: [300, 1200], unhard: [], unjudged: [600] }, Bool.False)).reason == "your 5 and 20-minute bests of the last 90 days are too far apart for both to have been flat out"
		and (ride("derived", "implausible", flat, Bool.False)).reason == "your 5, 10 and 20-minute bests of the last 90 days are too far apart for all of them to have been flat out"
		and (ride("derived", "too_few_bests", { hard: [], unhard: [1200], unjudged: [] }, Bool.False)).reason == "stride has fewer than two of your 5, 10 and 20-minute bests from the last 90 days, so it can't check your FTP yet"
		and (d("derived", "too_few_bests", none, Bool.False, "pace", "Run")).reason == "stride has fewer than two of your 5, 10 and 20-minute bests from the last 90 days, so it can't check your threshold pace yet"
		and ride("derived", "fitted", flat, Bool.False) == Health.no_test_due
		and ride("derived", "no_hard_effort", soft, Bool.True) == Health.no_test_due
		and ride("self_reported", "no_hard_effort", soft, Bool.False) == Health.no_test_due
		and ride("test", "no_hard_effort", soft, Bool.False) == Health.no_test_due
		and ride("unjudged", "fitted", flat, Bool.False) == { due: Bool.True, code: "unjudged", reason: "heart rate judged none of the bests behind it, so it may stand on easy sessions", next: "settles" }
		and Health.test_due({ known: Bool.False, source: "none", signal: "power", sport: "Ride", next: "", test_in_force: Bool.False, fit_status: "too_few_bests", hard: [], unhard: [], unjudged: [] }) == Health.no_test_due
		and (d("derived", "no_hard_effort", soft, Bool.False, "pace", "Run")).next == "a 20-minute run as hard as you can hold, without stopping, sets a new threshold pace"
		and swim("fitted") == Health.no_test_due
		and swim("css_too_few") == { due: Bool.True, code: "css_too_few", reason: "stride found fewer than two hard 400 m swims, or no hard 200 m, in the last 90 days", next: "a 400 m and a 200 m swum flat out set a new one" }
		and (swim("css_not_hard")).reason == "your fastest 400 m and 200 m of the last 90 days are too close in pace for both to be flat out"
		and (swim("css_not_all_out")).reason == "your fastest 400 m of the last 90 days is too slow beside your 200 m to have been flat out"
		and (swim("css_implausible")).reason == "your fastest 400 m and 200 m of the last 90 days give a pace no swimmer holds, so stride doesn't use them"
}

# A set threshold a test is due for reads "test due" on the THRESHOLDS
# area, with its reason and what sets a new one, and asks for attention;
# the verdict still counts it as set.
expect {
	t0 = { value: 0.0, kind: "", date: "" }
	no = { kind: "", date: "" }
	set = Health.row(Metric, { sport: "Ride", setting: "", signal: "power", value: 241.0, test: t0, expired: no }, { ..w0, hard: 1, best: 254.0 })
	due = Health.with_test_due(set, { due: Bool.True, code: "no_hard_effort", reason: "your 5, 10 and 20-minute bests of the last 90 days were not flat out by heart rate", next: "a 20-minute ride as hard as you can hold sets a new FTP" })
	a = Health.thresholds_area(Metric, [due], [], [])
	areas = [Health.data_area(counts0), Health.scoring_area(counts0), Health.sync_area(counts0), a]
	List.map(a.items, |i| { code: i.reason_code, evidence: i.evidence, next: i.next }) == [{ code: "test_due", evidence: "test due: your 5, 10 and 20-minute bests of the last 90 days were not flat out by heart rate", next: "a 20-minute ride as hard as you can hold sets a new FTP" }]
		and a.state == "check"
		and a.summary == "1 of 1 set; test due for cycling"
		and Health.verdict_sentence(areas, Health.efficiency([], 0), counts0) == "your data is sound; every threshold is set."
		and (Health.thresholds_area(Metric, [set], [], [])).state == "sound"
}

# summary's lead, pinned whole
expect
	Health.week_sentence({ sessions: 5, moving_time: 19800, easy_pct: 85, polarization_known: Bool.True, ctl: 54.31, ramp_7d: -2.0, tsb: 12.5, form_label: "fresh" })
		== "last 7 days: 5 sessions over 5.5 h, 85% of it easy; fitness 54.3, -2.0 in 7 days; form 12.5 after today's training, fresh"
expect Health.week_sentence({ sessions: 1, moving_time: 3600, easy_pct: 0, polarization_known: Bool.False, ctl: 3.0, ramp_7d: 3.0, tsb: -3.0, form_label: "balanced" }) == "last 7 days: 1 session over 1.0 h; fitness 3.0, +3.0 in 7 days; form -3.0 after today's training, balanced"
expect Health.planned_line({ known: Bool.True, date: "2026-12-12", session_type: "endurance", detail: "90 min" }) == "next planned: 2026-12-12 endurance" and Health.planned_line({ known: Bool.False, date: "", session_type: "", detail: "" }) == ""
expect !(Metrics.has_coaching_language(Health.week_sentence({ sessions: 5, moving_time: 19800, easy_pct: 85, polarization_known: Bool.True, ctl: 54.31, ramp_7d: -2.0, tsb: 12.5, form_label: "fresh" })))

# a pace sport with no distance stream where its pace counts names that, and
# what gives it one
expect {
	w = { ..w0, signal_sessions: 0, long_signal: 0, bests: 0, judged: 0 }
	Health.absence("pace", w) == NoPace
		and Health.sentence(Metric, { signal: "pace", sport: "Run", name: "running", expired: "", setting: "" }, w) == "6 running sessions in 60 days, none with a distance stream recorded where its pace counts"
		and Health.next({ signal: "pace", family: "Run", name: "running", setting: "" }, w) == "GPS or a foot pod, outdoors, gives running its pace; heart rate scores it meanwhile"
}

# the rows on the water are named apart from the erg's
expect (Health.row(Metric, { sport: "RowingOnWater", setting: "", signal: "power", value: 0.0, test: { value: 0.0, kind: "", date: "" }, expired: { kind: "", date: "" } }, w0)).name == "rowing on water"

# zones from a marked test are a measured threshold, never judged against
# the recorded maximum: a tt30 at 172 bpm with a recorded 196 is not zones
# set too low. Zones set by hand imply no maximum, so they are not judged
# either; zones built from a maximum (setup's one heart rate) are
expect {
	tested = Config.zone_bounds(Threshold(172))
	m = Health.zone_check({ bounds: tested, basis: "test", maxima: [196.0, 196.0], sessions_in_z4: 9, age: 0 })
	hand = Health.zone_check({ bounds: [118, 147, 158, 168], basis: "setting", maxima: [194.0, 194.0], sessions_in_z4: 9, age: 0 })
	setup = Health.zone_check({ bounds: Config.zone_bounds(Max(175)), basis: "heart_rate", maxima: [194.0, 194.0], sessions_in_z4: 9, age: 0 })
	m.finding == "measured" and (Health.zones_area(m, Bool.True, Bool.False)).state == "sound" and Health.zone_next(m, Bool.True) == ""
		and Health.zone_sentence(m) == "your zones come from a marked 30-minute test, a measured threshold; your highest recorded is 196 bpm"
		and hand.finding == "unjudged" and (Health.zones_area(hand, Bool.True, Bool.False)).state == "sound"
		and Health.zone_sentence(hand) == "your highest recorded is 194 bpm; zones set by hand give no maximum heart rate to check it against"
		and setup.finding == "recorded_above_max"
}

# with no zones set, zone 4 has no start and the zones no maximum
expect {
	z = Health.zone_check({ bounds: [], basis: "missing", maxima: [190.0, 190.0], sessions_in_z4: 0, age: 0 })
	!z.known and z.z4_start == 0 and z.implied_max == 0
}

# a season moving indoors is not a fall in efficiency: indoor and outdoor
# rides are read apart, and the place with more sessions is the one read
expect {
	today = 20000
	at = |day, np, place| { ..steady(day, "Ride", np), place }
	e = Health.efficiency([at(today - 80, 150.0, ""), at(today - 75, 150.0, ""), at(today - 70, 150.0, ""), at(today - 20, 120.0, "indoor"), at(today - 10, 120.0, "indoor"), at(today - 60, 150.0, "")], today)
	!e.known and e.setting == "" and e.early_sessions == 4
		and Health.steady_name("Ride", "indoor") == "indoor cycling" and Health.steady_name("Rowing", "water") == "rowing on water"
}

# sessions a sync still owes their streams are named as waiting, ahead of
# every cause their missing bests would otherwise suggest
expect {
	w = { ..w0, signal_sessions: 0, long_signal: 0, bests: 0, judged: 0, awaiting: 3 }
	Health.absence("pace", w) == AwaitingStreams
		and Health.absence("pace", { ..w, awaiting: 0 }) == NoPace
		and Health.absence("power", { ..w0, awaiting: 2 }) == NoneHard
		and Health.sentence(Metric, { signal: "pace", sport: "Run", name: "running", expired: "", setting: "" }, w) == "3 running sessions in 60 days still wait for their streams from Strava, so their 20-minute bests are not read yet"
		and Health.next({ signal: "pace", family: "Run", name: "running", setting: "" }, w) == "`stride sync` fetches them, and `stride analyze` reads their bests"
}

# an erg with neither watts nor a distance series is told what gives an erg
# its FTP, which its pace does as well as its power
expect Health.next({ signal: "power", family: "Rowing", name: "rowing", setting: "" }, { ..w0, signal_sessions: 0, bests: 0 }) == "rowing with the monitor connected sets it, and heart rate scores your rows meanwhile"

# an easy-only athlete is one with endurance time, no hard session in 28
# days and no threshold set; lifting alone, one threshold or one hard day
# makes her no longer one
expect {
	t0 = { value: 0.0, kind: "", date: "" }
	set = Health.row(Metric, { sport: "Ride", setting: "", signal: "power", value: 235.0, test: t0, expired: { kind: "", date: "" } }, { ..w0, hard: 2 })
	refused = Health.row(Metric, { sport: "Ride", setting: "", signal: "power", value: 0.0, test: t0, expired: { kind: "", date: "" } }, w0)
	Health.easy_only([refused, refused], 0, Bool.True) and Health.easy_only([], 0, Bool.True) and !(Health.easy_only([], 0, Bool.False))
		and !(Health.easy_only([refused, set], 0, Bool.True)) and !(Health.easy_only([refused], 1, Bool.True))
}

# what summary writes in the zone gap's place, and the curve commands'
# efficiency line, by full-string equality; each is state, never advice
expect {
	today = 20000
	e = Health.efficiency([steady(today - 80, "Ride", 130.0), steady(today - 70, "Ride", 130.0), steady(today - 20, "Ride", 143.0), steady(today - 10, "Ride", 143.0)], today)
	d = Health.durability([{ date: "2026-12-05", sport: "Ride", moving_time: 3600, drift_pct: 3.14, output_change_pct: 1.0, output_known: Bool.True }])
	w = Health.efficiency_across([steady(today - 50, "Ride", 130.0), steady(today - 40, "Ride", 130.0), steady(today - 20, "Ride", 143.0), steady(today - 10, "Ride", 143.0)], today - 30)
	full = Health.easy_line(e, d)
	none = Health.easy_line(Health.efficiency([], today), Health.durability([]))
	full == "easy training: no hard session in 28 days and no threshold set, so no time in zone 5; it shows ${Health.efficiency_line(e)}; ${Health.durability_line(d)}"
		and Str.starts_with(Health.efficiency_line(e), "+10% power per heartbeat on steady cycling since ")
		and none == "easy training: no hard session in 28 days and no threshold set, so no time in zone 5; no steady session carries both heart rate and a reading of its power or speed; no steady session in 90 days has a heart-rate drift reading, which needs heart rate and power, or speed on a run or swim"
		and Health.window_efficiency_line(w, 30) == "+10% power per heartbeat on steady cycling against the 30 days before"
		and Health.window_efficiency_line(Health.efficiency_across([], today), 30) == ""
		and List.all([full, none, Health.window_efficiency_line(w, 30)], |t| !(Metrics.has_coaching_language(t)))
}

# A curve's word is read by its family, as the curve commands read it: a
# walk or a hike, in any case, says the trend never reads it, whatever its
# sessions; a family word or spelling of a sport the trend reads (bike,
# run, row, trailrun, the rows on the water's population) reads its
# sessions as before; and a word stride knows no family for, a misspelling
# among them, or a pooled curve keeps the reason its sessions give.
expect {
	today = 20000
	rides = [steady(today - 50, "Ride", 130.0), steady(today - 40, "Ride", 130.0), steady(today - 20, "Ride", 143.0), steady(today - 10, "Ride", 143.0)]
	walk = Health.sport_efficiency("Walk", rides, today - 30)
	read = Health.efficiency_across(rides, today - 30)
	walk.reason_code == "sport_not_read" and !(walk.known)
		and walk.reason == "power or speed per heartbeat is read only from rides, runs, rows and swims, not from walking"
		and !(Metrics.has_coaching_language(walk.reason))
		and List.all(["Hike", "hike", "WALK"], |w| (Health.sport_efficiency(w, rides, today - 30)).reason_code == "sport_not_read")
		and (Health.sport_efficiency("Hike", rides, today - 30)).reason == "power or speed per heartbeat is read only from rides, runs, rows and swims, not from ${Sports.plain_name("Hike")}"
		and Sports.plain_name("Hike") != "walking"
		and (Health.sport_efficiency("hike", rides, today - 30)).name == Sports.plain_name("Hike")
		and (Health.sport_efficiency("WALK", rides, today - 30)).name == "walking"
		and (Health.sport_efficiency("walk", rides, today - 30)).name == "walking"
		and List.all(["Ride", "bike", "run", "row", "trailrun", "RowingOnWater", "rowingonwater", "Swim"], |w| Health.sport_efficiency(w, rides, today - 30) == read)
		and Health.sport_efficiency("Rde", [], today - 30) == Health.efficiency_across([], today - 30)
		and Health.sport_efficiency("", [], today - 30) == Health.efficiency_across([], today - 30)
		and !(Health.word_not_read("Rde")) and !(Health.word_not_read("Yoga"))
}

# a curve's two windows read easy only when both hold split sessions and
# none hard; one hard window beside an easy one does not compare; anything
# else, an unsplit or an empty window included, reads the bests as they are
expect {
	easy = { sessions: 6, unsplit: 0, hard: 0 }
	hard = { sessions: 6, unsplit: 0, hard: 2 }
	List.map([(easy, easy), (hard, easy), (easy, hard), (hard, hard), ({ ..easy, unsplit: 1 }, easy), (easy, { sessions: 0, unsplit: 0, hard: 0 }), ({ ..hard, unsplit: 1 }, easy)], |p| Health.bests_reading(p.0, p.1))
		== ["easy", "hard_now_only", "hard_before_only", "compare", "compare", "compare", "hard_now_only"]
}

# A run/walk's efficiency reads its running alone: four runs whose whole
# session gets faster a heartbeat as the walking shrinks (1.6 to 2.1 m/s
# at 130 bpm) while their running holds at 2.4 m/s at 140 bpm hold their
# efficiency, and a run without a working reading is left out.
expect {
	today = 20000
	run = |day, whole_mps, work| {
		s = steady(day, "Run", 0.0)
		{ ..s, row: { ..s.row, np_w: 0.0, np_source: "", distance_m: whole_mps * 1800.0, moving_time: 1800 }, work }
	}
	held = Health.work_beat({ speed: 2.4, hr: 140.0, known: Bool.True })
	e = Health.efficiency([run(today - 80, 1.6, held), run(today - 70, 1.7, held), run(today - 20, 2.0, held), run(today - 10, 2.1, held), run(today - 5, 2.3, Health.work_beat({ speed: 0.0, hr: 0.0, known: Bool.False }))], today)
	e.known and e.lens == "speed" and e.delta_pct.abs() < 0.01 and e.late_sessions == 2 and (e.late - 2.4 * 60.0 / 140.0).abs() < 0.001
}

# The work share: a beginner's runs, half of each running early in the
# window and three quarters late, their longest run from 10 to 30 minutes,
# read in one line; rides all pedalling carry no marker, beside them the
# runs are what it reads, and a sport with too few read sessions in a half
# carries none either, each saying why.
expect {
	today = Dates.date_str_to_days("2026-12-12") ?? 0
	run = |ago, working_s, longest_s| { day: today - ago, date: Dates.days_to_date_str(today - ago), sport: "Run", place: "", working_s, read_s: 2400, longest_s, scored: Bool.False }
	runs = [run(85, 1200, 480), run(80, 1100, 480), run(70, 1300, 600), run(30, 1800, 1500), run(20, 1800, 1800), run(10, 1850, 1800)]
	w = Health.work_share(runs, today)
	ride = |ago| { day: today - ago, date: Dates.days_to_date_str(today - ago), sport: "Ride", place: "indoor", working_s: 1800, read_s: 1800, longest_s: 1800, scored: Bool.False }
	rides = Health.work_share([ride(85), ride(80), ride(75), ride(30), ride(20), ride(10), ride(5)], today)
	both = Health.work_share(List.concat(runs, [ride(85), ride(80), ride(75), ride(30), ride(20), ride(10), ride(5)]), today)
	few = Health.work_share(List.take_first(runs, 4), today)
	w.known and w.reason_code == ""
		and Health.work_share_line(w) == "running 75% of each running session, from 50% in September; longest continuous 30:00, from 10:00"
		and !(Metrics.has_coaching_language(Health.work_share_line(w)))
		and !(rides.known) and rides.reason_code == "no_rests" and Health.work_share_line(rides) == "" and both.sport == "Run"
		and !(few.known) and few.reason_code == "too_few"
		and Health.work_share([], today).reason_code == "no_sessions"
		and (Health.work_share([], today)).next == "a run, row, swim, ride, walk or hike recorded with its cadence, distance, laps or power measures it; gym sessions carry no work share"
		and few.next == "two running sessions in each half of 90 days measure it"
		and rides.next == "indoor cycling sessions with rests between their efforts measure it"
		and w.next == ""
		and List.all([(Health.work_share([], today)).next, few.next, rides.next], |s| !(Metrics.has_coaching_language(s)))
		and List.len(Health.marker_lines(Health.efficiency([], 0), Health.durability([]), Health.zone_check({ bounds: [], basis: "missing", maxima: [], sessions_in_z4: 0, age: 0 }), w)) == 1
}

# The athlete, not each session, decides: a beginner whose runs are scored
# against a threshold from a test 30 days ago keeps her line, every run
# read, the later ones too; an athlete whose runs were already scored
# against one in the window's earlier half carries no line, and says since
# when.
expect {
	today = Dates.date_str_to_days("2026-12-12") ?? 0
	run = |ago, working_s, scored| { day: today - ago, date: Dates.days_to_date_str(today - ago), sport: "Run", place: "", working_s, read_s: 2400, longest_s: working_s, scored }
	tested = Health.work_share([run(85, 1200, Bool.False), run(80, 1100, Bool.False), run(70, 1300, Bool.False), run(29, 1800, Bool.True), run(20, 1800, Bool.True), run(10, 1850, Bool.True)], today)
	trained = Health.work_share([run(85, 1200, Bool.False), run(60, 1100, Bool.True), run(50, 1300, Bool.True), run(29, 1800, Bool.True), run(20, 1800, Bool.True)], today)
	tested.known and tested.late_sessions == 3 and tested.late_pct == 75.0
		and !(trained.known) and trained.reason_code == "threshold"
		and trained.reason == "running sessions scored against a threshold since ${Dates.days_to_date_str(today - 60)}; the work share follows an athlete who began the window without one"
		and !(Metrics.has_coaching_language(trained.reason))
}

# rows on an erg without its monitor's power or distance stream: the
# sentence names the stream an erg row derives from, since each row's total
# distance alone holds no 20-minute best
expect Health.sentence(Metric, { signal: "power", sport: "Rowing", name: "rowing", expired: "", setting: "" }, { ..w0, sessions: 2, signal_sessions: 0, bests: 0 }) == "neither of your 2 rows in 60 days recorded power or distance from the erg's monitor, and a total distance alone holds no 20-minute best"

# a walker with no threshold row reads each sport she trains and how it is
# scored, and the verdict counts no threshold for it
expect {
	a = Health.thresholds_area(Metric, [], [{ name: "walking", how: "scored from your median for the sport and time in heart-rate zones, which need no threshold" }, { name: "hiking", how: "scored from time in heart-rate zones, which needs no threshold" }], [])
	a.summary == "none to set: walking, hiking score without a threshold"
		and a.state == "sound"
		and List.map(a.items, |i| "${i.label}|${i.value}") == ["walking|none to set", "hiking|none to set"]
		and Health.verdict_sentence([Health.data_area(counts0), a], Health.efficiency([], 0), counts0) == Health.verdict_sentence([Health.data_area(counts0)], Health.efficiency([], 0), counts0)
}

# with no timezone and no offset, doctor's DATA area says the days are
# counted in UTC, and says nothing of it once one is set
expect (Health.data_area({ ..counts0, in_utc: Bool.True })).summary == "512 activities, each dated and scored; days are counted in UTC until you set your timezone"
	and !(Str.contains((Health.data_area(counts0)).summary, "UTC"))

# Beside a coach agent no next step or reason the engine writes for the
# window names a stride command once the window says it (core Say.step):
# every cause of every threshold signal and of a swim's, both zone
# remedies, every item of the data, scoring and sync areas, the unscored
# sessions of every reason and the told efforts' steps
expect {
	causes = [NoSessions, OtherPlace, ExportOnly, AwaitingStreams, NoPower, NoPace, NoBest, PaceUnreadable, TooSparse, OneBest, NoneHard, NoHrToJudge, NoHardPace, NotDerived, NoHard400, No200, OnePace, NotAllOut, PastRecord]
	rows = [
		{ signal: "power", family: "Ride", name: "cycling", setting: "" },
		{ signal: "power", family: "Rowing", name: "rowing", setting: "" },
		{ signal: "pace", family: "Run", name: "running", setting: "outdoor" },
		{ signal: "pace", family: "Run", name: "running", setting: "treadmill" },
		{ signal: "pace", family: "Rowing", name: "rowing", setting: "" },
	]
	z = { known: Bool.False, basis: "", z4_start: 0, implied_max: 0, recorded_max: 0, recorded_known: Bool.False, sessions_in_z4: 0, age: 0, age_known: Bool.False, tanaka_max: 0, finding: "no_zones" }
	u = |reason, sport| { reason, sport, n: 2, moving_time: 7200 }
	every = {
		..counts0,
		activities: 0,
		unanalyzed: 3,
		awaiting: 3,
		undateable: 1,
		unrankable: 1,
		strength_without_sets: 2,
		strength_unread_lines: 2,
		strength_unrated: 3,
		workouts_setless: 2,
		hr_missing_streak: 5,
		conf_none: 6,
		pending_streams: 2,
		pending_routes: 1,
		pending_laps: 1,
		capped: 1,
		unscored: [u("no_css", "Swim"), u("no_threshold_pace", "Run"), u("too_few_measured", "Walk"), u("no_signal", "Yoga")],
		imputed: [{ sport: "Swim", n: 3, moving_time: 3600 }, { sport: "Walk", n: 2, moving_time: 3600 }],
	}
	items = |a| List.join(List.map(a.items, |i| [i.value, i.evidence, i.next]))
	tells = List.map(rows, |r| Health.export_next(Health.told_how(r.signal, r.family, r.setting)))
	texts = List.join([
		List.join(List.map(rows, |r| List.map(causes, |c| Health.next_by(r, c)))),
		List.map(causes, |c| Health.css_next_by({ name: "swimming" }, c)),
		List.join(List.map(["no_zones", "recorded_above_max"], |f| [Health.zone_next({ ..z, finding: f }, Bool.True), Health.zone_next({ ..z, finding: f }, Bool.False)])),
		items(Health.data_area(every)),
		items(Health.scoring_area(every)),
		items(Health.sync_area(every)),
		items(Health.scoring_area({ ..every, workouts_setless: 0, workouts_lifting: 2 })),
		items(Health.data_area({ ..every, awaiting: 9 })),
		items(Health.data_area({ ..every, awaiting: 9, connected: Bool.False })),
		[(Health.scoring_area({ ..every, awaiting_known: Bool.False })).summary, Health.waiting_said({ ..every, awaiting: 9 }), Health.waiting_said({ ..every, awaiting: 4, connected: Bool.False })],
		tells,
		[Health.export_next(""), Health.meanwhile_how, Health.rating_how],
	])
	left = List.keep_if(texts, |t| Say.names_command(Say.step(Bool.True, t)))
	List.len(texts) > 100 and List.is_empty(left)
}

# Every threshold step, for each cause of a ride's, a run's, a row's and a
# swim's, and each zone remedy, reads whole in both forms the window gives
# it: with a coach and without, no "with in a terminal" and no command
# that lost its argument; and an erg rower's test is named as a session,
# never a ride
expect {
	causes = [NoSessions, OtherPlace, ExportOnly, AwaitingStreams, NoPower, NoPace, NoBest, PaceUnreadable, TooSparse, OneBest, NoneHard, NoHrToJudge, NoHardPace, NotDerived, NoHard400, No200, OnePace, NotAllOut, PastRecord]
	rows = [
		{ signal: "power", family: "Ride", name: "cycling", setting: "" },
		{ signal: "pace", family: "Run", name: "running", setting: "outdoor" },
		{ signal: "power", family: "Rowing", name: "rowing", setting: "" },
	]
	z = { known: Bool.False, basis: "", z4_start: 0, implied_max: 0, recorded_max: 0, recorded_known: Bool.False, sessions_in_z4: 0, age: 0, age_known: Bool.False, tanaka_max: 0, finding: "no_zones" }
	steps = List.join([
		List.join(List.map(rows, |r| List.map(causes, |c| Health.next_by(r, c)))),
		List.map(causes, |c| Health.css_next_by({ name: "swimming" }, c)),
		List.join(List.map(["no_zones", "recorded_above_max"], |f| [Health.zone_next({ ..z, finding: f }, Bool.True), Health.zone_next({ ..z, finding: f }, Bool.False)])),
		[Health.marker_next("split_unjudged", ["Run"]), Health.marker_next("split_unjudged", [])],
	])
	bare = |t| List.any(["tell", "mark", "rate"], |c| List.any(["|", ",", ")", ".", ";"], |p| Str.contains("${t}|", "stride ${c}${p}")))
	broken = |t| Str.contains(t, "with in a terminal") or bare(t)
	said = List.join(List.map(steps, |t| [Say.step(Bool.True, t), Say.step(Bool.False, t)]))
	row_none = Health.next_by({ signal: "power", family: "Rowing", name: "rowing", setting: "" }, NoneHard)
	List.is_empty(List.keep_if(said, broken))
		and Str.contains(Say.step(Bool.True, row_none), "which session was a 20-minute test")
		and !(Str.contains(Say.step(Bool.True, row_none), "which ride"))
}

# ZONES with no zones set says so with the step that sets them, since its
# card shows the summary alone: what setup proposes, as the window says it
# beside a coach and without one, or one heart rate on a home an export
# alone filled
expect {
	z = { known: Bool.False, basis: "", z4_start: 0, implied_max: 0, recorded_max: 0, recorded_known: Bool.False, sessions_in_z4: 0, age: 0, age_known: Bool.False, tanaka_max: 0, finding: "no_zones" }
	s = (Health.zones_area(z, Bool.True, Bool.False)).summary
	s == "your heart-rate zones are not set - run `stride setup`, which proposes them from your activities' heart rates"
		and Say.step(Bool.True, s) == "your heart-rate zones are not set - ask the coach, who proposes them from your activities' heart rates"
		and Say.step(Bool.False, s) == "your heart-rate zones are not set - in a terminal: stride setup proposes them from your activities' heart rates"
		and Str.starts_with((Health.zones_area(z, Bool.False, Bool.False)).summary, "your heart-rate zones are not set - give one heart rate and all four bounds follow")
		and (Health.zones_area(z, Bool.True, Bool.False)).state == "problem"
}

# Zones the config holds and analyze cannot read are no unset zones:
# ZONES says they can't be read and points at DATA's config item, which
# carries the fix, with no step of its own; zones that read keep their
# area, and a config with no zone at all leaves the pointer off.
expect {
	z = { known: Bool.False, basis: "", z4_start: 0, implied_max: 0, recorded_max: 149, recorded_known: Bool.True, sessions_in_z4: 0, age: 40, age_known: Bool.True, tanaka_max: 180, finding: "no_zones" }
	broken = { ..counts0, awaiting_known: Bool.False, config_error: "hr_z1_max is set to 'abc', which is not a number — fix it with `stride config set hr_z1_max <value>`" }
	a = Health.zones_area(z, Bool.False, Health.config_unreadable(broken))
	set = Health.zone_check({ bounds: [118, 147, 158, 168], basis: "setting", maxima: [194.0, 194.0], sessions_in_z4: 9, age: 0 })
	a.summary == "your heart-rate zones can't be read - see the config item under DATA"
		and a.state == "problem"
		and List.map(a.items, |i| { evidence: i.evidence, next: i.next, code: i.reason_code }) == [{ evidence: "your heart-rate zones can't be read", next: "", code: "zones_unreadable" }]
		and Health.zones_area(set, Bool.True, Bool.True) == Health.zones_area(set, Bool.True, Bool.False)
		and !(Health.config_unreadable({ ..broken, zones_unset: Bool.True })) and !(Health.config_unreadable(counts0))
}
