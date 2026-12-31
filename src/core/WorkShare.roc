# stride-core: how much of a session was work, as both binaries say it.
#
# The engine reads a session as working and resting stretches (the
# engine's WorkRest) and stores the reading on the session's metrics row:
# how it was read (`work_basis`) or why it was not (`work_reason`), its
# working, resting and longest continuous working seconds with their
# errors, and the working stretches' speed, watts and heart rate. `stride
# activity` prints it on its work line and the window shows it on the
# session trace and the career view, so the reading's shape, the place a
# session was recorded in and every phrase they say it in live here.
import Fmt
import Sports
import Units

WorkShare :: [].{
	# A stored reading as the metrics row holds it: `basis` is "" when the
	# session was not read and `reason` then names why; `share_known` is
	# false when it was read but its share is not told, and its seconds are
	# then not stored.
	Stored : { basis : Str, reason : Str, share_known : Bool, working_s : I64, resting_s : I64, longest_s : I64, err_s : I64, longest_err_s : I64, spacing_s : I64, speed : F64, speed_known : Bool, watts : F64, watts_known : Bool, hr : F64, hr_known : Bool }

	# A stored reading as `activity` shows it. `read` is false when the
	# session was not read, `reason_code` then naming why. `share_known` is false
	# when it was read but its share is not told (`reason_code` "uncertain_speed"
	# or "too_coarse"), and its seconds are then 0. `working_pct` is the
	# working seconds' share of the read seconds, give or take `err_pct`
	# (`err_s`, the working seconds' error: each working stretch's edges
	# known to within their sample intervals), and `longest_s` give or take
	# `longest_err_s`. `spacing_s` is the recording's median sample
	# interval. `per_beat` is the working stretches' output per heartbeat:
	# watts a beat when their watts and heart rate are known (`per_beat_lens`
	# "power"), else metres a beat, their speed in metres a minute over their
	# heart rate ("speed"); 0 with `per_beat_known` false when neither pair is
	# known.
	View : { read : Bool, basis : Str, reason_code : Str, share_known : Bool, working_s : I64, resting_s : I64, longest_s : I64, working_pct : F64, err_s : I64, err_pct : F64, longest_err_s : I64, spacing_s : I64, speed_mps : F64, speed_known : Bool, watts : F64, watts_known : Bool, hr : F64, hr_known : Bool, per_beat : F64, per_beat_known : Bool, per_beat_lens : Str }

	view : Stored -> View
	view = |s| {
		was_read : Bool
		was_read = !(Str.is_empty(s.basis))
		told : Bool
		told = was_read and s.share_known
		total = s.working_s + s.resting_s
		pct = |n| if (told and total > 0) 100.0 * I64.to_f64(n) / I64.to_f64(total) else 0.0
		beat = per_beat(s)
		{
			read: was_read,
			basis: s.basis,
			reason_code: s.reason,
			share_known: told,
			working_s: if (told) s.working_s else 0,
			resting_s: if (told) s.resting_s else 0,
			longest_s: if (told) s.longest_s else 0,
			working_pct: pct(s.working_s),
			err_s: if (told) s.err_s else 0,
			err_pct: pct(s.err_s),
			longest_err_s: if (told) s.longest_err_s else 0,
			spacing_s: s.spacing_s,
			speed_mps: if (s.speed_known) s.speed else 0.0,
			speed_known: s.speed_known,
			watts: if (s.watts_known) s.watts else 0.0,
			watts_known: s.watts_known,
			hr: if (s.hr_known) s.hr else 0.0,
			hr_known: s.hr_known,
			per_beat: beat.value,
			per_beat_known: beat.known,
			per_beat_lens: beat.lens,
		}
	}

	# the working stretches' output per heartbeat (see View)
	per_beat : Stored -> { value : F64, known : Bool, lens : Str }
	per_beat = |s|
		if s.hr_known and s.hr > 0.0 and s.watts_known {
			{ value: s.watts / s.hr, known: Bool.True, lens: "power" }
		} else if s.hr_known and s.hr > 0.0 and s.speed_known {
			{ value: s.speed * 60.0 / s.hr, known: Bool.True, lens: "speed" }
		} else {
			{ value: 0.0, known: Bool.False, lens: "" }
		}

	# what a session's work is called: pedalling on a ride, rowing, swimming,
	# walking or hiking, and running on foot
	verb : Str -> Str
	verb = |sport| {
		fam = Sports.canonical(sport)
		if (List.contains(Sports.cycling_types, sport)) "pedalling" else if (fam == "Rowing") "rowing" else if (fam == "Swim") "swimming" else if (fam == "Walk") Sports.plain_name(sport) else "running"
	}

	# the families whose sessions the reader reads: every other sport has no
	# reading and carries the reason `not_read`
	read_families : List(Str)
	read_families = ["Ride", "Run", "Rowing", "Swim", "Walk"]

	# read_families as an SQL list
	read_families_sql : Str
	read_families_sql = Str.join_with(List.map(read_families, |f| "'${f}'"), ", ")

	# a duration as h:mm:ss from an hour, m:ss under it
	hms : I64 -> Str
	hms = |secs|
		if secs < 3600 {
			Fmt.mmss(secs)
		} else {
			h = secs // 3600
			m = (secs % 3600) // 60
			s = secs % 60
			"${I64.to_str(h)}:${if (m < 10) "0" else ""}${I64.to_str(m)}:${if (s < 10) "0" else ""}${I64.to_str(s)}"
		}

	whole : F64 -> Str
	whole = |x| I64.to_str(x.round_to_i64_try().ok_or(0))

	# The share of a told reading: its percent of the read time, give or
	# take its error when that reaches a whole point, what the work was
	# called, and its working time of the read time.
	share_text : Str, View -> Str
	share_text = |sport, w| {
		err = if (w.err_pct >= 0.5) " ± ${whole(w.err_pct)}" else ""
		"${whole(w.working_pct)}%${err} ${verb(sport)} (${hms(w.working_s)} of ${hms(w.working_s + w.resting_s)})"
	}

	# the longest continuous working stretch, give or take its error
	longest_text : View -> Str
	longest_text = |w| {
		err = if (w.longest_err_s > 0) " ± ${Fmt.mmss(w.longest_err_s)}" else ""
		"longest continuous ${hms(w.longest_s)}${err}"
	}

	# the working stretches' pace in the sport's own unit, never a ride's
	pace_text : [Metric, Imperial], Str, View -> Str
	pace_text = |units, sport, w|
		if (w.speed_known and !(List.contains(Sports.cycling_types, sport))) "pace ${Units.sport_pace(units, sport, w.speed_mps)} ${(Units.pace_basis(units, sport)).label}" else ""

	# the working stretches' watts
	watts_text : View -> Str
	watts_text = |w| if (w.watts_known) "${whole(w.watts)} W" else ""

	# their output a heartbeat
	beat_text : View -> Str
	beat_text = |w| if (w.per_beat_known) "${Fmt.hundredths((w.per_beat * 100.0).round_to_i64_try().ok_or(0))} ${if (w.per_beat_lens == "power") "W" else "m"} a heartbeat" else ""

	# Why a session's share is not told, or why it was not read, as a head
	# and its cause, " - " between them: what stride can't tell, the work
	# against its rest in the sport's words ("running or walking: can't
	# tell"), then the cause: speeds that do not split into working and
	# resting, samples too far apart for its stretches, a recording whose
	# points lie further apart than the longest gap it bridges, or its
	# sport's signal not recorded. "" for any other session, a sport the
	# reader does not read among them.
	reason_text : Str, View -> Str
	reason_text = |sport, w| {
		fam = Sports.canonical(sport)
		ride = List.contains(Sports.cycling_types, sport)
		head = "${verb(sport)} or ${rest_word(sport)}: can't tell"
		if w.share_known {
			""
		} else if w.reason_code == "uncertain_speed" {
			"${head} - its speeds don't split into running and walking: they sit between a walk and a jog, where speed alone can't place them"
		} else if w.reason_code == "too_coarse" {
			"${head} - samples ${w.spacing_s.to_str()} s apart, too far apart for stretches this short"
		} else if w.reason_code == "too_sparse" {
			"${head} - the recording's points are too far apart to read"
		} else if w.reason_code == "no_signal" {
			signals = if (ride) "power or cadence stream" else if (fam == "Rowing") "stroke rate was recorded, nor a distance from an erg's monitor" else if (fam == "Swim") "laps marking a rest, nor a distance stream" else if (fam == "Walk") "distance stream" else "cadence or distance stream"
			"${head} - no ${signals}"
		} else {
			""
		}
	}

	# what a session's rest is called beside its work: walking on a run,
	# coasting on a ride, resting otherwise
	rest_word : Str -> Str
	rest_word = |sport| if (Sports.canonical(sport) == "Run") "walking" else if (List.contains(Sports.cycling_types, sport)) "coasting" else "resting"

	# The work line's phrases in its order, which `activity` joins with
	# " · ": a told share, its longest continuous stretch, the working
	# stretches' pace (a ride's watts instead) and their output a
	# heartbeat; a share not told for one pace keeps that pace and output;
	# any other session its reason alone, and none when it has no reason
	# to give.
	parts : [Metric, Imperial], Str, View -> List(Str)
	parts = |units, sport, w| {
		said = |xs| List.keep_if(xs, |x| !(Str.is_empty(x)))
		if w.share_known {
			said([share_text(sport, w), longest_text(w), pace_text(units, sport, w), watts_text(w), beat_text(w)])
		} else if w.reason_code == "uncertain_speed" {
			said([reason_text(sport, w), pace_text(units, sport, w), beat_text(w)])
		} else {
			said([reason_text(sport, w)])
		}
	}
}

# A stored reading shows its share, give or take its error, and its output
# per beat: watts a beat when its watts are known, else metres a beat from
# its speed; a reading whose share is not told shows no seconds and no
# share, and keeps its speed a beat.
expect {
	stored = { basis: "cadence", reason: "", share_known: Bool.True, working_s: 480, resting_s: 1320, longest_s: 60, err_s: 8, longest_err_s: 2, spacing_s: 1, speed: 2.3, speed_known: Bool.True, watts: 0.0, watts_known: Bool.False, hr: 138.0, hr_known: Bool.True }
	v = WorkShare.view(stored)
	untold = WorkShare.view({ ..stored, basis: "speed", reason: "uncertain_speed", share_known: Bool.False })
	v.read and v.share_known and (v.working_pct - 26.67).abs() < 0.01 and (v.err_pct - 0.44).abs() < 0.01 and v.per_beat_lens == "speed" and (v.per_beat - 1.0).abs() < 0.001
		and untold.read and !(untold.share_known) and untold.working_s == 0 and untold.working_pct == 0.0 and untold.per_beat_known
		and !(WorkShare.view({ ..stored, basis: "", reason: "too_sparse" }).read)
		and WorkShare.view({ ..stored, watts: 120.0, watts_known: Bool.True }).per_beat_lens == "power"
		and !(WorkShare.view({ ..stored, hr_known: Bool.False }).per_beat_known)
}

# Each sport's work has its own word: a hike is hiking, a row rowing, an
# e-bike pedalling, a trail run running.
expect WorkShare.verb("Hike") == "hiking" and WorkShare.verb("Walk") == "walking" and WorkShare.verb("VirtualRow") == "rowing" and WorkShare.verb("EBikeRide") == "pedalling" and WorkShare.verb("TrailRun") == "running" and WorkShare.verb("OpenWaterSwim") == "swimming"

expect WorkShare.read_families_sql == "'Ride', 'Run', 'Rowing', 'Swim', 'Walk'"

# A duration reads in minutes under an hour and in hours from one.
expect WorkShare.hms(480) == "8:00" and WorkShare.hms(3599) == "59:59" and WorkShare.hms(5205) == "1:26:45" and WorkShare.hms(3600) == "1:00:00"

# A told share's phrases, a share not told for one pace, and a reason with
# nothing told: a measured-looking 0% is never among them.
expect {
	told = WorkShare.view({ basis: "cadence", reason: "", share_known: Bool.True, working_s: 480, resting_s: 1320, longest_s: 60, err_s: 160, longest_err_s: 38, spacing_s: 20, speed: 2.3, speed_known: Bool.True, watts: 0.0, watts_known: Bool.False, hr: 0.0, hr_known: Bool.False })
	untold = WorkShare.view({ basis: "speed", reason: "uncertain_speed", share_known: Bool.False, working_s: 0, resting_s: 0, longest_s: 0, err_s: 0, longest_err_s: 0, spacing_s: 1, speed: 2.3, speed_known: Bool.True, watts: 0.0, watts_known: Bool.False, hr: 0.0, hr_known: Bool.False })
	sparse = WorkShare.view({ basis: "", reason: "too_sparse", share_known: Bool.False, working_s: 0, resting_s: 0, longest_s: 0, err_s: 0, longest_err_s: 0, spacing_s: 150, speed: 0.0, speed_known: Bool.False, watts: 0.0, watts_known: Bool.False, hr: 0.0, hr_known: Bool.False })
	WorkShare.parts(Metric, "Run", told) == ["27% ± 9 running (8:00 of 30:00)", "longest continuous 1:00 ± 0:38", "pace 7:15 /km"]
		and WorkShare.parts(Metric, "Run", untold) == ["running or walking: can't tell - its speeds don't split into running and walking: they sit between a walk and a jog, where speed alone can't place them", "pace 7:15 /km"]
		and WorkShare.parts(Metric, "Swim", sparse) == ["swimming or resting: can't tell - the recording's points are too far apart to read"]
		and WorkShare.parts(Metric, "WeightTraining", { ..sparse, reason_code: "not_read" }) == []
		and List.all(List.join([WorkShare.parts(Metric, "Run", untold), WorkShare.parts(Metric, "Swim", sparse)]), |p| !(Str.contains(p, "%")))
}
