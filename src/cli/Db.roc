import Sql
import pf.Cmd
import pf.Utc
import pf.OsStr
import pf.Path
import Config
import Schema
import Dates
import Metrics
import Scoring
import Thresholds
import Told
import Health
import core.Sports
import core.Units
import Platform

Db :: [].{
	# ── paths ────────────────────────────────────────────────────────────

	# The home every path below hangs from, as the system names it
	# (Platform.home!).
	home! : {} => Try({ dir : Str, variable : Str, sep : Str, other : Str }, [NoHome(Str)])
	home! = |{}| Platform.home!({})

	stride_dir! : {} => Try(Str, [NoHome(Str)])
	stride_dir! = |{}| {
		h = home!({})?
		Ok(Config.join_path(h.dir, h.sep, ".stride"))
	}

	db_path! : {} => Try(Str, [NoHome(Str)])
	db_path! = |{}| {
		h = home!({})?
		Ok("${Config.join_path(h.dir, h.sep, ".stride")}${h.sep}db.sqlite")
	}

	# The database under the folder HOME names when USERPROFILE decided over a
	# different one: its path when that file exists ("" otherwise), and the
	# note `Platform.elsewhere_note` writes when it is the only one of the two.
	elsewhere! : {} => Try({ other_db : Str, note : Str }, [NoHome(Str)])
	elsewhere! = |{}| {
		h = home!({})?
		if Str.is_empty(h.other) {
			Ok({ other_db: "", note: "" })
		} else {
			mine = "${Config.join_path(h.dir, h.sep, ".stride")}${h.sep}db.sqlite"
			theirs = "${Config.join_path(h.other, h.sep, ".stride")}${h.sep}db.sqlite"
			other_exists = (Path.is_file!(Path.utf8(theirs))) ?? False
			db_exists = (Path.is_file!(Path.utf8(mine))) ?? False
			Ok({ other_db: if (other_exists) theirs else "", note: Platform.elsewhere_note({ dir: h.dir, other: h.other, db_exists, other_exists }) })
		}
	}

	# For the commands that create a database: refuse while the only one sits
	# under the folder HOME names, so a fresh empty one never hides it.
	refuse_if_elsewhere! : {} => Try({}, [NoHome(Str), DatabaseElsewhere(Str)])
	refuse_if_elsewhere! = |{}| {
		w = elsewhere!({})?
		if (Str.is_empty(w.note)) Ok({}) else Err(DatabaseElsewhere(w.note))
	}
	# The stride folder when this process may not create a file in it, and ""
	# when it may or there is no home to ask about. It asks by creating an
	# empty file beside the database and deleting it, since a folder's mode
	# bits do not show a sandbox's refusal.
	unwritable_folder! : {} => Str
	unwritable_folder! = |{}|
		match (stride_dir!({}), db_path!({})) {
			(Ok(dir), Ok(db)) => {
				probe = Path.utf8("${db}-write-check")
				match Path.write_bytes!(probe, []) {
					Ok(_) => {
						_ = Path.delete!(probe)
						""
					}
					Err(_) => dir
				}
			}
			_ => ""
		}
	# owner-only permissions on the credential store. basic-cli has no file-mode
	# API, so shell out; best-effort (never fails the command — a platform
	# without chmod just doesn't get hardened, and nothing claims it did).
	# Sidecars may not exist.
	secure_perms! : Str => Try({}, _)
	secure_perms! = |dir| {
		# dir is the sh -c positional $1 (double-quoted), never interpolated, so a path
		# with a quote or shell metachar can't break out — same pattern as Platform.zone_offset_now!.
		cmd = "chmod 700 \"$1\" 2>/dev/null; chmod 600 \"$1/db.sqlite\" \"$1/db.sqlite-wal\" \"$1/db.sqlite-shm\" \"$1/db.sqlite-journal\" 2>/dev/null; true"
		_ = Cmd.new(OsStr.from_str("sh")).args(List.map(["-c", cmd, "sh", dir], OsStr.from_str)).capture!()
		Ok({})
	}
	# ── config key-value helpers ─────────────────────────────────────────

	config_get! : Str, Str => Try(Str, _)
	config_get! = |path, key|
		Sql.query!({
			path: Path.utf8(path),
			# CAST(... AS TEXT): `value` is declared TEXT, and TEXT affinity converts
			# INTEGER and REAL but NOT blobs, so a blob written by a hand-edit or a
			# partial corruption survives in the column. A bare `Sql.str` decode then
			# answers `UnexpectedType(Bytes)`, which `config get` would report as
			# `internal_error` — "this is a bug" — about a fault that is entirely the
			# data. Bare `config` asks SQL whether a row holds a value, so a bare decode
			# here would also refuse a key that `config` lists. One rule, decided in one
			# place.
			query: "SELECT COALESCE(CAST(value AS TEXT), '') AS value FROM config WHERE key = :key",
			bindings: [{ name: ":key", value: String(key) }],
			row: Sql.str("value"),
		})

	# read a config key, distinguishing "genuinely absent" from "the db read failed"
	# — so a locked/corrupt db surfaces as a real error instead of masquerading as
	# "not set" / "not authenticated" / "set your FTP".
	config_opt! : Str, Str => Try([Found(Str), NotFound], _)
	config_opt! = |path, key|
		match config_get!(path, key) {
			Ok(v) => Ok(Found(v))
			Err(NoRowsReturned) => Ok(NotFound)
			Err(other) => Err(other)

		}

	# Whether a Strava account is connected: a refresh token is stored, so a
	# sync can fetch what the activities still lack. A home filled by
	# `stride import` alone has none, and no stream, route or lap will ever
	# arrive for its sessions.
	strava_connected! : Str => Try(Bool, _)
	strava_connected! = |path|
		match config_opt!(path, "strava_refresh_token")? {
			Found(v) => Ok(Str.trim(v) != "")
			NotFound => Ok(Bool.False)
		}

	# Whether the stored activities came from an export alone: some are
	# stored and no Strava account is connected, as after `stride init` and
	# `stride import`. A fresh home before setup holds none, and bare
	# `stride setup` is still its next step.
	export_only! : Str => Try(Bool, _)
	export_only! = |path|
		if strava_connected!(path)? {
			Ok(Bool.False)
		} else {
			n = Sql.query!({
				path: Path.utf8(path),
				query: "SELECT COUNT(*) AS n FROM (SELECT 1 FROM activities LIMIT 1)",
				bindings: [],
				row: Sql.i64("n"),
			})?
			Ok(n > 0)
		}

	# The last sync on record as UTC ISO-8601: the epoch `sync` writes once its
	# activity list is complete. "" when sync has never run, which is itself the
	# answer on a fresh install. A negative stamp is "" rather than formatted:
	# arg_i64 accepts one, and epoch_to_iso's `% 86400` then yields a confident
	# fake timestamp. A value that is not an integer is "" too: a display read
	# should not die on a key it only shows, and `sync` is the command that
	# does fail on it (UnreadableConfig).
	last_sync_iso! : Str => Try(Str, _)
	last_sync_iso! = |path|
		match config_opt!(path, "last_sync_epoch")? {
			NotFound => Ok("")
			Found(raw) =>
				match Dates.arg_i64(raw) {
					Ok(e) => Ok(if (e >= 0) Dates.epoch_to_iso(e) else "")
					Err(_) => Ok("")
				}
		}

	# The display unit system and what decided it, by core Units.resolve over
	# the `units_evidence` view, the same rule and rows the window reads: a
	# `units` config that reads as metric or imperial wins; absent, or stored as
	# something that reads as neither, the stored lifting weights decide when
	# they give real evidence; otherwise it is Metric. A display preference
	# must never be the reason a command fails, so no value here is an error.
	#
	# Read once per command and threaded into the renderer, NOT consulted per row: the
	# value cannot change mid-render, and a query per table row would be the same
	# mistake as re-deriving a constant in a loop.
	units_resolved! : Str => Try({ units : [Metric, Imperial], source : Units.Source, unread : Str }, _)
	units_resolved! = |path| {
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT CAST(COALESCE(config, '') AS TEXT) AS c, CAST(COALESCE(w, 0) AS REAL) AS w FROM units_evidence",
			bindings: [],
			rows: |cols| |stmt| {
				c = Sql.str("c")(cols)(stmt)?
				w = Sql.f64("w")(cols)(stmt)?
				Ok({ c, w })
			},
		})?
		cfg = (List.first(rows)).map_ok(|r| r.c).ok_or("")
		Ok(Units.resolve(cfg, List.map(rows, |r| r.w)))
	}

	# the units alone, for the surfaces that render in them
	units! : Str => Try([Metric, Imperial], _)
	units! = |path| units_resolved!(path).map_ok(|r| r.units)
	# Remove a config row outright. Used by `config unset <key>`,
	# the way out for a row the engine does not read.
	#
	# DELETE and not `value = ''`: `Analyze.load_config!` requires every key
	# starting `hr_z` to parse as F64, so one empty zone row stops `analyze`
	# outright, and a misspelled zone key is exactly the row an athlete needs to
	# remove. Storing '' could not reach it anyway: `numeric_key` classifies
	# `hr_z*` as Decimal, so an empty value is refused with `bad_value`. An
	# absent row is the state a fresh install is actually in.
	config_delete! : Str, Str => Try({}, _)
	config_delete! = |path, key|
		Sql.execute!({
			path: Path.utf8(path),
			query: "DELETE FROM config WHERE key = :key",
			bindings: [{ name: ":key", value: String(key) }],
		})

	config_set! : Str, Str, Str => Try({}, _)
	config_set! = |path, key, value|
		Sql.execute!({
			path: Path.utf8(path),
			query: "INSERT OR REPLACE INTO config (key, value) VALUES (:key, :value)",
			bindings: [
				{ name: ":key", value: String(key) },
				{ name: ":value", value: String(value) },
			],
		})

	now_millis! : {} => I64
	now_millis! = |{}| (Utc.to_millis_since_epoch(Utc.now!())).to_i64_wrap()

	now_secs! : {} => I64
	now_secs! = |{}| {
		millis = Utc.to_millis_since_epoch(Utc.now!())
		(millis // 1000).to_i64_wrap()
	}
	# How "today"'s civil-day boundary is anchored. The platform clock (Utc.now!) is
	# UTC-only, but every activity date is Strava's local civil date — so for any user
	# west of UTC, the UTC day rolls over hours before their local day, inserting a
	# phantom "tomorrow" into the load series each evening.
	#   Zone       — config `timezone` (IANA, e.g. America/Chicago): DST-correct for
	#                the CURRENT date, as the operating system reports it
	#                (Platform.zone_offset_now!). Preferred.
	#   FixedOffset — config `utc_offset_minutes`: a fixed offset; set it seasonally
	#                if you observe DST (e.g. -300 CDT / -360 CST).
	#   BadZone    — `timezone` is set but the operating system cannot place the name;
	#                we fall back to the fixed offset (NEVER silently to UTC) and warn.
	#   Utc        — neither configured.
	# BadOffset carries the STORED TEXT, not a number, because there is no number to
	# carry -- that is the whole point. Coalescing an unreadable `utc_offset_minutes`
	# to 0 makes it indistinguishable from a real UTC offset, so a typo reads
	# as "you are on UTC" and silently shifts every civil-day boundary. It is
	# the offset twin of BadZone: report it, do not guess it.
	TimeMode : [Zone(Str, I64), FixedOffset(I64), BadZone(Str, I64), BadOffset(Str), Utc]

	# whether today is read in UTC for want of a timezone and an offset,
	# neither set
	in_utc : TimeMode -> Bool
	in_utc = |mode|
		match mode {
			Utc => Bool.True
			_ => Bool.False
		}

	# a recognised IANA `timezone` anchors "today"; without one the day is a fixed
	# offset at best, and UTC at worst
	timezone_known : TimeMode -> Bool
	timezone_known = |mode|
		match mode {
			Zone(_, _) => Bool.True
			_ => Bool.False
		}

	# Resolving starts a process for a configured zone (`sh`, or PowerShell on
	# Windows, whose start alone takes a noticeable fraction of a second), so a
	# command resolves the mode once and hands it, or today_days!(mode), to
	# everything it calls; nothing below this layer resolves it again.
	resolve_time_mode! : Str => TimeMode
	resolve_time_mode! = |path| {
		# An unreadable value is NOT NoFixed and NOT zero: those both mean "carry
		# on", and carrying on would hide the typo. Keep the raw text so doctor can
		# name it.
		fixed : Try(I64, [NoFixed, Unreadable(Str)])
		fixed =
			match config_get!(path, "utc_offset_minutes") {
				Ok(s) =>
					match Dates.arg_i64(s) {
						Ok(n) => Ok(n)
						Err(_) => Err(Unreadable(s))
					}

				Err(_) => Err(NoFixed)
			}
		tz =
			match config_get!(path, "timezone") {
				Ok(t) if t != "" => Ok(t)
				_ => Err(NoTz)
			}
		match tz {
			Ok(name) =>
				match Platform.zone_offset_now!(name) {
					Ok(off) => Zone(name, off)
					# a bad zone falls back to the fixed offset, but only a READABLE one
					Err(_) => BadZone(name, fixed.ok_or(0))
				}
			Err(_) =>
				match fixed {
					Ok(off) => FixedOffset(off)
					Err(Unreadable(raw)) => BadOffset(raw)
					Err(_) => Utc
				}
		}
	}
	time_mode_offset : TimeMode -> I64
	time_mode_offset = |mode|
		match mode {
			Zone(_, off) => off
			FixedOffset(off) => off
			BadZone(_, off) => off
			# 0 is the only safe arithmetic fallback, but unlike Utc it is REPORTED as a
			# fault (time_ok false) rather than presented as a deliberate UTC setting.
			BadOffset(_) => 0
			Utc => 0

		}
	# minutes east of UTC => "±HH:MM" for display
	fmt_offset : I64 -> Str
	fmt_offset = |m| {
		a = (m).abs()
		pad = |n| if (n < 10) "0${(n).to_str()}" else (n).to_str()
		"${if (m < 0) "-" else "+"}${pad(a // 60)}:${pad(a % 60)}"
	}
	# UTC day number, for the one thing that is anchored to UTC rather than to the
	# athlete's calendar: Strava's daily read cap. Everything else in stride uses
	# today_days! below, because a training day is a local-calendar fact — but the
	# cap resets at UTC midnight regardless of where you live, so counting reads against
	# a local day would reset the counter at the wrong moment by exactly the UTC offset.
	utc_today_days! : {} => I64
	utc_today_days! = |{}| now_secs!({}) // 86400

	today_days! : TimeMode => I64
	today_days! = |mode| {
		(now_secs!({}) + time_mode_offset(mode) * 60) // 86400
	}

	# the power threshold (FTP) a sport's power is judged against. DERIVED, never
	# configured: the sport FAMILY's best 20-min power × 0.95 — the standard FTP
	# estimate, over one fitness pool per family (a gravel 20-min effort IS
	# bike fitness). The engine is sport-agnostic and derives it from the data, so
	# there's nothing to set. 0 when the family has no power history, in which case
	# intensity/TSS fall back to HR.
	sport_ftp! : Str, I64, Str => Try(F64, _)
	sport_ftp! = |path, today, sport| {
		raw = derive_sport_ftp!(path, today, sport)?
		# whole watts — the displayed value rounds the way the stored `ftp_used`
		# comparison does, so the screen cannot show a figure the invalidation
		# check would disagree with.
		Ok(((raw).round_to_i64_try().ok_or(0)).to_f64())
	}
	derive_sport_ftp! : Str, I64, Str => Try(F64, _)
	derive_sport_ftp! = |path, today, sport| Ok((threshold_today!(path, today, "power", sport, "")?).value)

	# The threshold in force today for a population on `signal` and its
	# source, by the rule analyze scores each session by (Told.resolve_today): a
	# marked test, the derivation (`unjudged` where heart rate judged none
	# of its bests), or a told effort, with the athlete's words where one
	# sets it. Power is the population a word names; pace is the one
	# test_population names at `setting`.
	threshold_today! : Str, I64, Str, Str, Str => Try({ value : F64, source : Str, words : Told.Words }, _)
	threshold_today! = |path, today, signal, sport, setting| {
		parts = if (signal == "power") measured_ftp_today!(path, today, sport)? else measured_speed_today!(path, today, sport, setting)?
		pop = if (signal == "power") Sports.power_population(sport) else (test_population("pace", sport, setting)).pop
		told = told_today!(path, today, signal, pop)?
		t = Told.resolve_today(signal, parts, told.value)
		Ok({ value: t.value, source: t.source, words: if (t.source == Told.self_reported) told.words else Told.no_words })
	}

	# What sets the FTP today, apart: the marked test in force (`test`, 0
	# with none) and the 60-day derivation (`derived`, 0 with none),
	# negative where heart rate judged none of its window's bests
	# (Thresholds.signed_factor_sql)
	measured_ftp_today! : Str, I64, Str => Try({ test : F64, derived : F64 }, _)
	measured_ftp_today! = |path, today, sport| {
		# RECENT form: best 20-min power over the last 60 days, not all-time. An old peak
		# shouldn't keep judging today's rides as easy — FTP tracks current fitness.
		# An FTP needs two sessions of the family with a best in the window, and
		# a window holding threshold evidence (ADR 0024), the rules period_ftp_sql
		# scores by; without either the estimate reads 0, as ftp_used does.
		cutoff = Dates.days_to_date_str(today - Health.window_days)
		pop = Sports.population_columns(Sports.power_population(sport))
		best = Sql.query!({
			path: Path.utf8(path),
			# the power population (Sports.power_population): the STORED
			# sport_family column, bound, keeping the predicate sargable (same
			# rule period_ftp_sql uses in Analyze), and whether the rows are on
			# the water, which period_ftp_sql scores as a population of its own
			query: "SELECT CAST(COALESCE(CASE WHEN COUNT(NULLIF(m.best_20min_w, 0)) >= 2 AND ${Thresholds.threshold_evidence_sql("m.best_20min_w", "m.best_20min_z4_s")} THEN MAX(m.best_20min_w) * ${Thresholds.signed_factor_sql("m.best_20min_w", "m.best_20min_z4_s")} END, 0) AS REAL) AS b FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE a.sport_family = :fam AND ${Sports.on_water_sql("a")} = :water AND a.start_local >= :cutoff",
			bindings: [{ name: ":fam", value: String(pop.family) }, { name: ":water", value: Integer(pop.water) }, { name: ":cutoff", value: String(cutoff) }],
			row: Sql.f64("b"),
		})?
		test = test_in_force_today!(path, today, "power", sport, "")?
		Ok({ test: test.value, derived: best })
	}
	# The stored columns a threshold's population is selected by: on power the
	# power population a word names (Sports.population_columns), every setting
	# of it, since power is one measure indoors and out; on pace the family and
	# the pace population (`pop`, Sports.pace_population) at the setting the
	# threshold is read at (pace_setting), the population analyze scores each
	# session against, which no row on the water joins. `pop` is "" on power
	# and for a family whose pace does not split, whose whole family is read.
	test_population : Str, Str, Str -> { family : Str, water : I64, setting : Str, pop : Str }
	test_population = |signal, word, chosen|
		if signal == "power" {
			p = Sports.population_columns(Sports.power_population(word))
			{ family: p.family, water: p.water, setting: "", pop: "" }
		} else {
			setting = pace_setting(word, chosen)
			{ family: Sports.family_head(word), water: 0, setting, pop: Sports.pace_population(word, setting) }
		}

	expect test_population("pace", "VirtualRun", "").pop == "Run@treadmill" and test_population("pace", "Run", "").pop == "Run@outdoor" and test_population("pace", "TrailRun", "").pop == "TrailRun" and test_population("power", "Ride", "").pop == ""

	# The setting a family's pace threshold is read at: the one named, else
	# the sport type's default (Sports.type_settings: a virtual run's is the
	# treadmill), where its pace splits by setting (Sports.pace_splits); "" for
	# every other family, whose sessions share one threshold.
	pace_setting : Str, Str -> Str
	pace_setting = |word, chosen|
		if (!(Sports.pace_splits(word))) "" else if (Str.is_empty(chosen)) (List.first(Sports.type_settings(word))).ok_or("") else chosen

	# the SQL test that a session over alias `a` is of the bound pace
	# population `:pop` (Sports.pace_population_sql), true for every session
	# when it is ""
	at_population_sql : Str -> Str
	at_population_sql = |a| "(:pop = '' OR ${Sports.pace_population_sql(a)} = :pop)"

	# The newest threshold test on `signal` in force today for the power population
	# a word names (Sports.power_population): one whose session is no older than
	# Thresholds.test_in_force_days. `value` is 0 and the text fields empty when none
	# is, so callers take the higher of it and their derivation without a branch.
	# A test on a row on the water belongs to the water's population alone, a
	# pace test to its pace population (test_population), the one analyze scores
	# its sessions against, and a pace test on a session that stores no speed
	# best (Sports.speed_stored_sql) sets nothing.
	test_in_force_today! : Str, I64, Str, Str, Str => Try({ value : F64, date : Str, kind : Str, activity_id : I64 }, _)
	test_in_force_today! = |path, today, signal, family, setting| {
		cutoff = Dates.days_to_date_str(today - Thresholds.test_in_force_days)
		pop = test_population(signal, family, setting)
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT CAST(tt.value AS REAL) AS v, COALESCE(substr(CAST(ta.start_local AS TEXT), 1, 10), '') AS d,
				\\       COALESCE(CAST(tt.kind AS TEXT), '') AS k, tt.activity_id AS id
				\\FROM threshold_tests tt JOIN activities ta ON ta.id = tt.activity_id
				\\WHERE tt.signal = :sig AND ta.sport_family = :fam AND ${Sports.on_water_sql("ta")} = :water
				\\  AND (tt.signal <> 'pace' OR (${Sports.speed_stored_sql("ta")} AND ${at_population_sql("ta")})) AND ta.start_local >= :cutoff
				\\ORDER BY ta.start_local DESC, tt.activity_id DESC LIMIT 1
			,
			bindings: [{ name: ":sig", value: String(signal) }, { name: ":fam", value: String(pop.family) }, { name: ":water", value: Integer(pop.water) }, { name: ":cutoff", value: String(cutoff) }, { name: ":pop", value: String(pop.pop) }],
			rows: |cols| |stmt| {
				value = Sql.f64("v")(cols)(stmt)?
				date = Sql.str("d")(cols)(stmt)?
				kind = Sql.str("k")(cols)(stmt)?
				activity_id = Sql.i64("id")(cols)(stmt)?
				Ok({ value, date, kind, activity_id })
			},
		})?
		Ok(List.first(rows).ok_or({ value: 0.0, date: "", kind: "", activity_id: 0 }))
	}
	# Where the sessions behind a power population's FTP were recorded
	# (Sports.setting), over the derivation's window (`cutoff` on) and population
	# (Sports.power_population). `set_by` is the setting of the session the
	# FTP is read from: the marked test's session when a test sets it (`test_id`
	# above 0), else the session holding the window's highest best 20-minute
	# power, and `none` when the FTP is 0. `indoor`, `outdoor` and `unknown` count
	# the window's sessions that carry a best, so a reader sees an FTP set indoors
	# while outdoor sessions with power exist beside it.
	ftp_setting! : Str, Str, Str, F64, I64 => Try({ set_by : Str, indoor : I64, outdoor : I64, unknown : I64 }, _)
	ftp_setting! = |path, family, cutoff, ftp, test_id| {
		window = "FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE a.sport_family = :fam AND ${Sports.on_water_sql("a")} = :water AND a.start_local >= :cutoff AND COALESCE(m.best_20min_w, 0) > 0"
		pop = Sports.population_columns(Sports.power_population(family))
		binds = [{ name: ":fam", value: String(pop.family) }, { name: ":water", value: Integer(pop.water) }, { name: ":cutoff", value: String(cutoff) }]
		counts = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(SUM(CASE WHEN w.place = 'indoor' THEN 1 ELSE 0 END), 0) AS n_in,
				\\       COALESCE(SUM(CASE WHEN w.place = 'outdoor' THEN 1 ELSE 0 END), 0) AS n_out,
				\\       COALESCE(SUM(CASE WHEN w.place = 'unknown' THEN 1 ELSE 0 END), 0) AS n_unk
				\\FROM (SELECT ${Sports.setting_sql("a")} AS place ${window}) w
			,
			bindings: binds,
			row: |cols| |stmt| {
				indoor = Sql.i64("n_in")(cols)(stmt)?
				outdoor = Sql.i64("n_out")(cols)(stmt)?
				unknown = Sql.i64("n_unk")(cols)(stmt)?
				Ok({ indoor, outdoor, unknown })
			},
		})?
		top =
			if ftp <= 0.0 {
				[]
			} else if test_id > 0 {
				Sql.query_many!({
					path: Path.utf8(path),
					query: "SELECT CAST(${Sports.setting_sql("a")} AS TEXT) AS s FROM activities a WHERE a.id = :id",
					bindings: [{ name: ":id", value: Integer(test_id) }],
					rows: Sql.str("s"),
				})?
			} else {
				Sql.query_many!({
					path: Path.utf8(path),
					query: "SELECT CAST(${Sports.setting_sql("a")} AS TEXT) AS s ${window} ORDER BY m.best_20min_w DESC, a.start_local DESC, a.id DESC LIMIT 1",
					bindings: binds,
					rows: Sql.str("s"),
				})?
			}
		Ok({ set_by: List.first(top).ok_or("none"), indoor: counts.indoor, outdoor: counts.outdoor, unknown: counts.unknown })
	}
	# a family's threshold SPEED (m/s) today over the last 60 days, raised to a pace test
	# in force, else 0. For swimming it is critical swim speed through a 400 m and a
	# 200 m swum between rests, one swim's own pair first (Thresholds.css_window); for every other
	# family, by the rules derive_sport_ftp! uses for power, the best 20-minute speed
	# × 0.95, once two sessions of the family carry one and the window holds threshold
	# evidence, among the sessions of the pace population the word and the
	# setting named or its default select (test_population).
	# The projection prices a planned pace target with it. Only a family
	# whose speed may stand for its effort has one (Sports.speed_scores): a ride, a
	# walk or any other sport answers 0 whatever its speeds. An erg's one threshold is its FTP
	# (Sports.erg_paced), so its threshold speed is the speed whose Concept2
	# watts are its FTP today, in the whole watts analyze stores, over the
	# athlete's erg scale today (Scoring.erg_scale, 1 without one).
	derive_family_threshold_speed! : Str, I64, Str, Str => Try(F64, _)
	derive_family_threshold_speed! = |path, today, family, setting|
		if Sports.erg_paced(Sports.family_head(family)) {
			ftp = sport_ftp!(path, today, Sports.family_head(family))?
			ratios = erg_ratio_rows!(path)?
			scale = Scoring.erg_scale(ratios, today * 86400) ?? 1.0
			Ok(Scoring.concept2_speed(ftp / scale))
		} else if Sports.speed_scores(Sports.family_head(family)) {
			derive_speed_threshold!(path, today, family, setting)
		} else {
			Ok(0.0)
		}

	# Every erg row (Sports.erg_paced, not on the water) that recorded both
	# watts and distance, with the ratio analyze stored for it and its start
	# in seconds: what the athlete's erg scale is read from (Scoring.erg_scale).
	# A row whose start does not read as a time is left out.
	# whether any erg row (Sports.erg_paced, not on the water) holds a stored
	# stream with distance: while the athlete's erg scale is not known, the
	# erg FTP is then derived from those rows alone (Scoring.erg_kind)
	erg_speed_rows_exist! : Str => Try(Bool, _)
	erg_speed_rows_exist! = |path| {
		n = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT COUNT(*) AS n FROM (SELECT 1 FROM activities a JOIN streams s ON s.activity_id = a.id WHERE ${Sports.erg_paced_sql("a.sport_type")} AND NOT ${Sports.on_water_sql("a")} AND (CASE WHEN json_valid(CAST(s.raw_json AS TEXT)) THEN json_type(CAST(s.raw_json AS TEXT), '$.distance') END) IS NOT NULL LIMIT 1)",
			bindings: [],
			row: Sql.i64("n"),
		})?
		Ok(n > 0)
	}

	erg_ratio_rows! : Str => Try(List(Scoring.ErgRatioRow), _)
	erg_ratio_rows! = |path|
		Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT m.activity_id AS id, CAST(strftime('%s', substr(a.start_local, 1, 19)) AS INTEGER) AS at, CAST(m.erg_ratio AS REAL) AS r FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE ${Sports.erg_paced_sql("a.sport_type")} AND NOT ${Sports.on_water_sql("a")} AND m.erg_ratio IS NOT NULL AND ${Dates.rankable_sql("a.start_local")}",
			bindings: [],
			rows: |cols| |stmt| {
				id = Sql.i64("id")(cols)(stmt)?
				at = Sql.i64("at")(cols)(stmt)?
				ratio = Sql.f64("r")(cols)(stmt)?
				Ok({ id, at, ratio })
			},
		})

	derive_speed_threshold! : Str, I64, Str, Str => Try(F64, _)
	derive_speed_threshold! = |path, today, family, setting| Ok((threshold_today!(path, today, "pace", family, setting)?).value)

	# Each session's fastest 400 m and 200 m efforts since `cutoff`, 0 where
	# it holds none, in session order: critical swim speed's evidence
	# (Thresholds.css_window), read over the family's pace population
	# (test_population), so an `OpenWaterSwim`'s efforts never meet a
	# `Swim`'s, nor a pool swim's an open-water one's. A family word names
	# its head type.
	swim_covers! : Str, Str, Str, Str => Try(List({ c400 : F64, c200 : F64 }), _)
	swim_covers! = |path, cutoff, family, setting| {
		pop = test_population("pace", family, setting)
		low = Str.with_ascii_lowercased(family)
		sport_type = (List.first(List.keep_if(Sports.members(Sports.family_head(family)), |m| Str.with_ascii_lowercased(m) == low))).ok_or(Sports.family_head(family))
		Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT CAST(COALESCE(m.best_400m_s, 0) AS REAL) AS c400, CAST(COALESCE(m.best_200m_s, 0) AS REAL) AS c200 FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE a.sport_type = :st AND a.start_local >= :cutoff AND ${at_population_sql("a")} ORDER BY a.start_local, a.id",
			bindings: [{ name: ":st", value: String(sport_type) }, { name: ":cutoff", value: String(cutoff) }, { name: ":pop", value: String(pop.pop) }],
			rows: |cols| |stmt| {
				c400 = Sql.f64("c400")(cols)(stmt)?
				c200 = Sql.f64("c200")(cols)(stmt)?
				Ok({ c400, c200 })
			},
		})
	}

	# Whether a window's 400 m and 200 m efforts give a critical swim speed
	# (css_window): `fitted` when they do, else why not, as test_due_code
	# names it. Over a window holding the derivation's own days a standing
	# derived CSS never reads `css_too_few`, since those days already hold
	# its two 400 m efforts and its 200 m.
	css_status! : Str, Str, Str, Str => Try(Str, _)
	css_status! = |path, cutoff, family, setting| {
		covers = swim_covers!(path, cutoff, family, setting)?
		Ok(
			match Thresholds.css_window(List.map(covers, |c| c.c400), List.map(covers, |c| c.c200)) {
				Ok(_) => "fitted"
				Err(TooFew) => "css_too_few"
				Err(NotHard) => "css_not_hard"
				Err(NotAllOut) => "css_not_all_out"
				Err(Implausible) => "css_implausible"
			},
		)
	}

	# What sets the threshold speed today, apart, as measured_ftp_today!
	# gives the FTP's: critical swim speed is never unjudged, since it counts
	# only the efforts of swims heart rate judged hard
	measured_speed_today! : Str, I64, Str, Str => Try({ test : F64, derived : F64 }, _)
	measured_speed_today! = |path, today, family, setting| {
		cutoff = Dates.days_to_date_str(today - Health.window_days)
		pop = test_population("pace", family, setting)
		binds = [{ name: ":fam", value: String(pop.family) }, { name: ":cutoff", value: String(cutoff) }, { name: ":pop", value: String(pop.pop) }]
		derived =
			if Sports.canonical(family) == "Swim" {
				covers = swim_covers!(path, cutoff, family, setting)?
				Thresholds.css_window(List.map(covers, |c| c.c400), List.map(covers, |c| c.c200)) ?? 0.0
			} else {
				Sql.query!({
					path: Path.utf8(path),
					query: "SELECT CAST(COALESCE(CASE WHEN COUNT(NULLIF(m.best_20min_speed, 0)) >= 2 AND ${Thresholds.pace_evidence_sql("m.best_20min_speed", "m.best_20min_z4_s", "FROM activity_metrics pc JOIN activities pb ON pb.id = pc.activity_id WHERE pb.sport_family = :fam AND ${at_population_sql("pb")} AND pb.start_local >= :cutoff")} THEN MAX(m.best_20min_speed) * ${Thresholds.signed_factor_sql("m.best_20min_speed", "m.best_20min_z4_s")} END, 0) AS REAL) AS s FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE a.sport_family = :fam AND ${at_population_sql("a")} AND a.start_local >= :cutoff",
					bindings: binds,
					row: Sql.f64("s"),
				})?
			}
		test = test_in_force_today!(path, today, "pace", family, setting)?
		Ok({ test: test.value, derived })
	}

	# The told effort that sets a population's threshold today, and the
	# threshold: one in force (told_today!) that a marked test and a
	# derivation heart rate judged leave empty and that no unjudged
	# derivation stands above (threshold_today!). `value` is 0 when none
	# does, and `unjudged` says whether an unjudged derivation sets the
	# threshold instead. The surfaces read it to name a threshold's source
	# `self_reported` or `unjudged`.
	told_filling! : Str, I64, Str, Str, Str => Try({ value : F64, words : Told.Words, unjudged : Bool }, _)
	told_filling! = |path, today, signal, sport, setting| {
		if signal == "power" or (signal == "pace" and Sports.speed_scores(Sports.family_head(sport)) and !(Sports.erg_paced(Sports.family_head(sport)))) {
			t = threshold_today!(path, today, signal, sport, setting)?
			unjudged : Bool
			unjudged = t.source == Scoring.unjudged_source
			if (t.source == Told.self_reported) Ok({ value: t.value, words: t.words, unjudged }) else Ok({ value: 0.0, words: Told.no_words, unjudged })
		} else {
			Ok({ value: 0.0, words: Told.no_words, unjudged: Bool.False })
		}
	}

	# The window today's threshold on `signal` ("power" or "pace") is derived
	# over, counted for Health.absence: the population and the 60 days
	# derive_sport_ftp! and derive_speed_threshold! read, and the best column
	# and effort seconds Thresholds.threshold_evidence_sql judges. A power
	# population is a family split by whether its rows are on the water
	# (Sports.power_population), and a session carries its signal when it has
	# metered power (Health.metered_sql). A pace population is the one
	# test_population names, and a session
	# carries its signal when its stored stream holds a distance series
	# and it stores speed bests (Sports.speed_stored_sql). A
	# long session recorded too sparsely for a best (Curves.too_sparse) is
	# counted unless it is a pool swim, whose stream steps by a length: a
	# swim whose scored row records a route without positions or none
	# stored yet (`route_gps_used`, as Intervals.pool_reading reads it). An
	# open-water swim, whose route holds positions, is a sampled GPS stream
	# and is judged by its spacing as a run is.
	# Among the population's head sport type it also counts what critical
	# swim speed derives from (Thresholds.css_window, which keys on the sport
	# type): the sessions with a heart-rate stream, those
	# storing a 400 m and a 200 m effort, and the fastest of each; for every
	# population but swimming they are 0.
	threshold_window! : Str, I64, Str, Str, Str, Str => Try(Health.Window, _)
	threshold_window! = |path, today, signal, population, setting, owed_sql| {
		cutoff = Dates.days_to_date_str(today - Health.window_days)
		pop = test_population(signal, population, setting)
		best = if (signal == "power") "m.best_20min_w" else "m.best_20min_speed"
		carries = if (signal == "power") Health.metered_sql("a", "m") else "${Sports.speed_stored_sql("a")} AND instr(CAST(s.raw_json AS TEXT), '\"distance\"') > 0"
		water = if (signal == "power") " AND ${Sports.on_water_sql("a")} = :water AND :pop = :pop" else " AND :water = :water AND ${at_population_sql("a")}"
		hr_stream = "instr(CAST(s.raw_json AS TEXT), '\"heartrate\"') > 0"
		span = if (signal == "power") "1200" else "COALESCE(m.best_20min_span_s, 1200)"
		# the span of the highest best, read from the row that holds it: a
		# power best covers its window, a pace best may cover more
		spans = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT CAST(${span} AS INTEGER) AS span
				\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id
				\\WHERE a.sport_family = :fam${water} AND a.start_local >= :cutoff AND COALESCE(${best}, 0) > 0
				\\ORDER BY ${best} DESC, a.id LIMIT 1
			,
			bindings: [{ name: ":fam", value: String(pop.family) }, { name: ":water", value: Integer(pop.water) }, { name: ":cutoff", value: String(cutoff) }, { name: ":pop", value: String(pop.pop) }],
			rows: Sql.i64("span"),
		})?
		best_span_s = List.first(spans).ok_or(0)
		# the window's sessions with a best, ascending, each with whether the
		# working and resting reader read it as a run/walk: the contrast a
		# pace window no heart rate judged is read by
		# (Thresholds.contrast_window, Thresholds.pace_contrast_holds)
		contrast_rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT CAST(${best} AS REAL) AS b, CASE WHEN ${Thresholds.continuous_sql("m")} THEN 0 ELSE 1 END AS rw
				\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id
				\\WHERE a.sport_family = :fam${water} AND a.start_local >= :cutoff AND COALESCE(${best}, 0) > 0
				\\ORDER BY ${best}
			,
			bindings: [{ name: ":fam", value: String(pop.family) }, { name: ":water", value: Integer(pop.water) }, { name: ":cutoff", value: String(cutoff) }, { name: ":pop", value: String(pop.pop) }],
			rows: |cols| |stmt| {
				b = Sql.f64("b")(cols)(stmt)?
				rw = Sql.i64("rw")(cols)(stmt)?
				Ok({ best: b, run_walk: rw == 1 })
			},
		})?
		contrast = Thresholds.contrast_window(contrast_rows)
		# each head-type session's fastest 400 m and 200 m efforts, oldest
		# first, the pair critical swim speed is read from picked as the
		# derivation picks it (Thresholds.css_window_pair); a window of any
		# other population holds none
		covers = if signal == "pace" and Sports.canonical(population) == "Swim" {
			Sql.query_many!({
				path: Path.utf8(path),
				query: "SELECT CAST(COALESCE(m.best_400m_s, 0) AS REAL) AS c400, CAST(COALESCE(m.best_200m_s, 0) AS REAL) AS c200 FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE a.sport_family = :fam${water} AND a.start_local >= :cutoff AND a.sport_type = :head ORDER BY a.start_local, a.id",
				bindings: [{ name: ":fam", value: String(pop.family) }, { name: ":water", value: Integer(pop.water) }, { name: ":cutoff", value: String(cutoff) }, { name: ":pop", value: String(pop.pop) }, { name: ":head", value: String(Sports.family_head(population)) }],
				rows: |cols| |stmt| {
					c400 = Sql.f64("c400")(cols)(stmt)?
					c200 = Sql.f64("c200")(cols)(stmt)?
					Ok({ c400, c200 })
				},
			})?
		} else {
			[]
		}
		pair = Thresholds.css_window_pair(List.map(covers, |c| c.c400), List.map(covers, |c| c.c200)) ?? { t400: 0.0, t200: 0.0, same_session: Bool.False }
		# the sessions of its cross population (Sports.cross_population: the
		# family at its other setting), so a window empty at its own names the
		# other; 0 for a population with no counterpart
		cross = Sports.cross_population(pop.pop)
		other_setting_sessions =
			if signal == "pace" and !(Str.is_empty(cross)) {
				Sql.query!({
					path: Path.utf8(path),
					query: "SELECT COUNT(*) AS n FROM activities a WHERE a.sport_family = :fam AND ${Sports.pace_population_sql("a")} = :pop AND a.start_local >= :cutoff",
					bindings: [{ name: ":fam", value: String(pop.family) }, { name: ":pop", value: String(cross) }, { name: ":cutoff", value: String(cutoff) }],
					row: Sql.i64("n"),
				})?
			} else {
				0
			}
		Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT COUNT(*) AS sessions,
				\\       COALESCE(SUM(CASE WHEN ${carries} THEN 1 ELSE 0 END), 0) AS signal_n,
				\\       COALESCE(SUM(CASE WHEN ${carries} AND COALESCE(a.moving_time, 0) >= 1200 THEN 1 ELSE 0 END), 0) AS long_n,
				\\       COALESCE(SUM(CASE WHEN ${carries} AND COALESCE(a.moving_time, 0) >= 1200 AND COALESCE(m.best_spacing_s, 0) > :sparse AND NOT (a.sport_family = :swim AND COALESCE(m.route_gps_used, -1) <> 1) THEN 1 ELSE 0 END), 0) AS sparse_n,
				\\       COALESCE(SUM(CASE WHEN ${owed_sql} THEN 1 ELSE 0 END), 0) AS owed_n,
				\\       COUNT(NULLIF(${best}, 0)) AS bests,
				\\       COUNT(CASE WHEN COALESCE(${best}, 0) > 0 THEN m.best_20min_z4_s END) AS judged,
				\\       COALESCE(SUM(CASE WHEN COALESCE(${best}, 0) > 0 AND m.best_20min_z4_s >= :hard THEN 1 ELSE 0 END), 0) AS hard,
				\\       COALESCE(MAX(CASE WHEN COALESCE(${best}, 0) > 0 THEN m.best_20min_z4_s END), 0) AS max_z4,
				\\       CAST(COALESCE(MAX(${best}), 0) AS REAL) AS best,
				\\       COALESCE(SUM(CASE WHEN a.sport_type = :head AND ${hr_stream} THEN 1 ELSE 0 END), 0) AS hr_n,
				\\       COALESCE(SUM(CASE WHEN a.sport_type = :head AND COALESCE(m.best_400m_s, 0) > 0 THEN 1 ELSE 0 END), 0) AS e400,
				\\       COALESCE(SUM(CASE WHEN a.sport_type = :head AND COALESCE(m.best_200m_s, 0) > 0 THEN 1 ELSE 0 END), 0) AS e200,
				\\       CAST(COALESCE(MIN(CASE WHEN a.sport_type = :head THEN NULLIF(m.best_400m_s, 0) END), 0) AS REAL) AS b400,
				\\       CAST(COALESCE(MIN(CASE WHEN a.sport_type = :head THEN NULLIF(m.best_200m_s, 0) END), 0) AS REAL) AS b200
				\\FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id LEFT JOIN streams s ON s.activity_id = a.id LEFT JOIN stream_retries r ON r.activity_id = a.id
				\\WHERE a.sport_family = :fam${water} AND a.start_local >= :cutoff
			,
			bindings: [{ name: ":fam", value: String(pop.family) }, { name: ":water", value: Integer(pop.water) }, { name: ":cutoff", value: String(cutoff) }, { name: ":pop", value: String(pop.pop) }, { name: ":hard", value: Integer(Thresholds.effort_hard_s.to_i64_wrap()) }, { name: ":sparse", value: Integer(Metrics.max_sample_gap_s) }, { name: ":swim", value: String(Sports.canonical("Swim")) }, { name: ":head", value: String(Sports.family_head(population)) }],
			row: |cols| |stmt| {
				sessions = Sql.i64("sessions")(cols)(stmt)?
				signal_sessions = Sql.i64("signal_n")(cols)(stmt)?
				long_signal = Sql.i64("long_n")(cols)(stmt)?
				awaiting = Sql.i64("owed_n")(cols)(stmt)?
				bests = Sql.i64("bests")(cols)(stmt)?
				judged = Sql.i64("judged")(cols)(stmt)?
				hard = Sql.i64("hard")(cols)(stmt)?
				max_z4_s = Sql.i64("max_z4")(cols)(stmt)?
				best_v = Sql.f64("best")(cols)(stmt)?
				with_hr = Sql.i64("hr_n")(cols)(stmt)?
				efforts_400 = Sql.i64("e400")(cols)(stmt)?
				efforts_200 = Sql.i64("e200")(cols)(stmt)?
				best_400_s = Sql.f64("b400")(cols)(stmt)?
				best_200_s = Sql.f64("b200")(cols)(stmt)?
				too_sparse = Sql.i64("sparse_n")(cols)(stmt)?
				Ok({ sessions, signal_sessions, long_signal, awaiting, exported: 0, bests, judged, hard, max_z4_s, best: best_v, with_hr, efforts_400, efforts_200, best_400_s, best_200_s, pair_400_s: pair.t400, pair_200_s: pair.t200, pair_same_session: pair.same_session, too_sparse, best_span_s, quartile_best: contrast.quartile, contrast_best: contrast.fastest, other_setting_sessions })
			},
		})
	}

	# The newest test on `signal` for a population, whatever its age: the one
	# whose threshold the derivation alone replaces once it is past
	# Thresholds.test_in_force_days. Empty fields when the population has none.
	newest_test! : Str, Str, Str, Str => Try({ kind : Str, date : Str }, _)
	newest_test! = |path, signal, population, setting| {
		pop = test_population(signal, population, setting)
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(tt.kind AS TEXT), '') AS k, COALESCE(substr(CAST(ta.start_local AS TEXT), 1, 10), '') AS d
				\\FROM threshold_tests tt JOIN activities ta ON ta.id = tt.activity_id
				\\WHERE tt.signal = :sig AND ta.sport_family = :fam AND ${Sports.on_water_sql("ta")} = :water
				\\  AND (tt.signal <> 'pace' OR (${Sports.speed_stored_sql("ta")} AND ${at_population_sql("ta")}))
				\\ORDER BY ta.start_local DESC, tt.activity_id DESC LIMIT 1
			,
			bindings: [{ name: ":sig", value: String(signal) }, { name: ":fam", value: String(pop.family) }, { name: ":water", value: Integer(pop.water) }, { name: ":pop", value: String(pop.pop) }],
			rows: |cols| |stmt| {
				kind = Sql.str("k")(cols)(stmt)?
				date = Sql.str("d")(cols)(stmt)?
				Ok({ kind, date })
			},
		})?
		Ok(List.first(rows).ok_or({ kind: "", date: "" }))
	}
	# ── told efforts (ADR 0032) ──────────────────────────────────────────

	# Every told effort the athlete gave, declined sports included, in sport
	# order: the words alone, as Schema.told_efforts keeps them.
	told_rows! : Str => Try(List(Told.Words), _)
	told_rows! = |path|
		Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(sport AS TEXT), '') AS sport, COALESCE(CAST(relation AS TEXT), '') AS relation, COALESCE(CAST(setting AS TEXT), '') AS setting,
				\\       CAST(COALESCE(metres, 0) AS REAL) AS metres, CAST(COALESCE(seconds, 0) AS REAL) AS seconds, CAST(COALESCE(watts, 0) AS REAL) AS watts,
				\\       CAST(COALESCE(metres2, 0) AS REAL) AS metres2, CAST(COALESCE(seconds2, 0) AS REAL) AS seconds2,
				\\       COALESCE(CAST(effort_date AS TEXT), '') AS effort_date, COALESCE(CAST(told_on AS TEXT), '') AS told_on
				\\FROM told_efforts ORDER BY sport
			,
			bindings: [],
			rows: |cols| |stmt| {
				sport = Sql.str("sport")(cols)(stmt)?
				relation = Sql.str("relation")(cols)(stmt)?
				setting = Sql.str("setting")(cols)(stmt)?
				metres = Sql.f64("metres")(cols)(stmt)?
				seconds = Sql.f64("seconds")(cols)(stmt)?
				watts = Sql.f64("watts")(cols)(stmt)?
				metres2 = Sql.f64("metres2")(cols)(stmt)?
				seconds2 = Sql.f64("seconds2")(cols)(stmt)?
				effort_date = Sql.str("effort_date")(cols)(stmt)?
				told_on = Sql.str("told_on")(cols)(stmt)?
				Ok({ sport, relation, setting, metres, seconds, watts, metres2, seconds2, effort_date, told_on })
			},
		})

	# The told efforts that set a threshold, each valued with the athlete's
	# erg scale at its effort date (Scoring.erg_scale, read at noon), on
	# Concept2's scale when that is not known.
	told_in_force! : Str => Try(List(Told.InForce), _)
	told_in_force! = |path| {
		rows = told_rows!(path)?
		ratios = erg_ratio_rows!(path)?
		Ok(Told.in_force(rows, |d| Scoring.erg_scale_at(ratios, (Dates.date_str_to_days(d) ?? 0) * 86400 + 43200)))
	}

	# The told threshold in force today for a population on `signal` (the
	# keys Told.population names), 0 with the words empty when none is: today
	# lies inside its span (Told.span) and no session of its population on
	# or after its effort date proves more than it (Told.retired_sql).
	told_today! : Str, I64, Str, Str => Try({ value : F64, words : Told.Words }, _)
	told_today! = |path, today, signal, population| {
		rows = told_rows!(path)?
		ratios = erg_ratio_rows!(path)?
		none = { value: 0.0, words: Told.no_words }
		scale_at = |d| Scoring.erg_scale_at(ratios, (Dates.date_str_to_days(d) ?? 0) * 86400 + 43200)
		match List.first(List.keep_if(Told.in_force(rows, scale_at), |t| t.signal == signal and t.population == population)) {
			Err(_) => Ok(none)
			Ok(t) => {
				day = Dates.days_to_date_str(today)
				if !(Told.in_span(t.effort_date, today)) {
					Ok(none)
				} else {
					pop_of = |x| if (signal == "power") Sports.power_population_sql(x) else Sports.pace_population_sql(x)
					retired = Sql.query!({
						path: Path.utf8(path),
						query: "SELECT CASE WHEN ${Told.retired_sql(t, pop_of, ":today")} THEN 1 ELSE 0 END AS r",
						bindings: [{ name: Told.date_name(t.sport), value: String(t.effort_date) }, { name: Told.value_name(t.sport), value: Real(t.value) }, { name: ":today", value: String(day) }],
						row: Sql.i64("r"),
					})?
					words = (List.first(List.keep_if(rows, |w| w.sport == t.sport))).ok_or(Told.no_words)
					if (retired == 1) Ok(none) else Ok({ value: t.value, words })
				}
			}
		}
	}

	# What doctor's told-effort checks read (Told.checks), one per told effort
	# that sets a threshold: the sessions of its population scored against it,
	# each with its best 20 minutes on the told signal, its fastest hard
	# 400 m and the seconds of that best heart rate held above zone 3 (-1
	# where none judged it), and the first session of its population on or
	# after its effort date that proves more than it (Told.retires_sql).
	told_check_inputs! : Str => Try(List(Told.CheckInput), _)
	told_check_inputs! = |path| {
		rows = told_rows!(path)?
		told = told_in_force!(path)?
		List.map_try!(
			told,
			|t| {
				pop_of = |x| if (t.signal == "power") Sports.power_population_sql(x) else Sports.pace_population_sql(x)
				best = if (t.signal == "power") "m.best_20min_w" else "m.best_20min_speed"
				thr = if (t.signal == "power") "m.ftp_used" else "m.threshold_pace_used"
				src = "m.${Told.source_column(t.signal)}"
				in_pop = "a.sport_family = :fam AND ${pop_of("a")} = :pop"
				binds = [{ name: ":fam", value: String(Told.population_family(t.population)) }, { name: ":pop", value: String(t.population) }]
				sessions = Sql.query_many!({
					path: Path.utf8(path),
					query: "SELECT COALESCE(substr(CAST(a.start_local AS TEXT), 1, 10), '') AS d, CAST(COALESCE(${best}, 0) AS REAL) AS b, CAST(COALESCE(m.best_400m_s, 0) AS REAL) AS b400, COALESCE(m.best_20min_z4_s, -1) AS z4 FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE ${in_pop} AND ${src} = :told ORDER BY a.start_local, a.id",
					bindings: List.append(binds, { name: ":told", value: String(Told.self_reported) }),
					rows: |cols| |stmt| {
						day = Sql.str("d")(cols)(stmt)?
						best20 = Sql.f64("b")(cols)(stmt)?
						best400_s = Sql.f64("b400")(cols)(stmt)?
						z4_s = Sql.i64("z4")(cols)(stmt)?
						Ok({ day, best20, best400_s, z4_s })
					},
				})?
				retired = Sql.query_many!({
					path: Path.utf8(path),
					query: "SELECT COALESCE(substr(CAST(a.start_local AS TEXT), 1, 10), '') AS d, CAST(COALESCE(${thr}, 0) AS REAL) AS v FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE ${in_pop} AND a.start_local >= :eff AND ${Told.retires_sql(t, "m")} ORDER BY a.start_local, a.id LIMIT 1",
					bindings: List.concat(binds, [{ name: ":eff", value: String(t.effort_date) }, { name: Told.value_name(t.sport), value: Real(t.value) }]),
					rows: |cols| |stmt| {
						day = Sql.str("d")(cols)(stmt)?
						value = Sql.f64("v")(cols)(stmt)?
						Ok({ day, value })
					},
				})?
				words = (List.first(List.keep_if(rows, |w| w.sport == t.sport))).ok_or(Told.no_words)
				Ok({ words, value: t.value, sessions, retired: (List.first(retired)).ok_or({ day: "", value: 0.0 }) })
			},
		)
	}

	# ── migrations ───────────────────────────────────────────────────────

	# bump when the schema changes; ensure_schema! re-runs migrations when the db's
	# PRAGMA user_version is behind this. (The additive ALTERs below are the columns
	# that post-date the original CREATE statements in Schema.roc.)
	schema_version = 89

	run_migrations! : Str => Try({}, _)
	run_migrations! = |path| {
		# v5: prescriptions => planned_sessions. MUST run before the CREATEs below,
		# or an empty planned_sessions would shadow the old data.
		rename_table_if_exists!(path, "prescriptions", "planned_sessions")?
		Sql.execute!({ path: Path.utf8(path), query: Schema.activities, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.metrics, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.segments, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.daily_load, bindings: [] })?
		# v77: where daily_load's fitness and fatigue start (computed)
		Sql.execute!({ path: Path.utf8(path), query: Schema.load_start, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.planned_sessions, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.config, bindings: [] })?
		# v56: the one sync running on this database (coordination, disposable)
		Sql.execute!({ path: Path.utf8(path), query: Schema.sync_lock, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.streams, bindings: [] })?
		# v39: per-activity count of stream fetches that would not decode
		Sql.execute!({ path: Path.utf8(path), query: Schema.stream_retries, bindings: [] })?
		# ...and a retry row for every stored body that is not JSON at all. A
		# database from before v39 can hold one, and analyze reports such a body
		# only when it rescores the activity, which a converged row never needs;
		# without this the body would never be fetched again. OR IGNORE keeps the
		# count of a row that exists, so re-running the migration re-arms nothing.
		Sql.execute!({ path: Path.utf8(path), query: Schema.seed_stream_retries, bindings: [] })?
		# v34: strength notes (mirror) + parsed set rows (computed) —
		# created before the views below, which read strength_sets
		Sql.execute!({ path: Path.utf8(path), query: Schema.strength_notes, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.strength_sets, bindings: [] })?
		# v47: GPS routes (mirror), drained after the notes
		Sql.execute!({ path: Path.utf8(path), query: Schema.routes, bindings: [] })?
		# v67: a swim's laps (mirror), drained after the routes
		Sql.execute!({ path: Path.utf8(path), query: Schema.laps, bindings: [] })?
		# v76: the rating the athlete gives in Strava (mirror), read from each
		# activity's detail after its laps
		Sql.execute!({ path: Path.utf8(path), query: Schema.activity_details, bindings: [] })?
		# v54: the weather forecast (ADR 0023), mirror tier, and the view every
		# surface reads it through
		Sql.execute!({ path: Path.utf8(path), query: Schema.weather_days, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.weather_fetch, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.weather_forecast_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.weather_forecast, bindings: [] })?
		# v50: the base map's ways and the blocks they were fetched for, from the
		# retired `basemap`, are gone; the window draws its street map from the
		# tiles it caches itself. Both were mirror tier, so no judgment goes with
		# them.
		Sql.execute!({ path: Path.utf8(path), query: "DROP TABLE IF EXISTS map_ways", bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: "DROP TABLE IF EXISTS map_blocks", bindings: [] })?
		# v51: each session's maximum heart rate from the activity list, which setup
		# proposes zones from. Mirror tier: the next sync fills it for the activities
		# in its window, and `sync --all` for the whole history.
		alter_add_column!(path, "ALTER TABLE activities ADD COLUMN max_hr REAL")?
		# v41: a hold's seconds; the next analyze rebuilds every row with it
		alter_add_column!(path, "ALTER TABLE strength_sets ADD COLUMN hold_s INTEGER NOT NULL DEFAULT 0")?
		# v64: whether a set was written per side; NULL on the rows already
		# stored, which the next analyze rebuilds from their kept text
		alter_add_column!(path, "ALTER TABLE strength_sets ADD COLUMN per_side INTEGER")?
		# v38: structured strength logs imported from Strava's connector (mirror)
		Sql.execute!({ path: Path.utf8(path), query: Schema.strength_logs, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.ratings, bindings: [] })?
		# v44: sessions marked as threshold tests
		Sql.execute!({ path: Path.utf8(path), query: Schema.threshold_tests, bindings: [] })?
		# v84: one told effort per sport, the athlete's own words (ADR 0032)
		Sql.execute!({ path: Path.utf8(path), query: Schema.told_efforts, bindings: [] })?
		# v85: the sessions the athlete would rather not rate
		Sql.execute!({ path: Path.utf8(path), query: Schema.rating_declined, bindings: [] })?
		# v27: event targets
		Sql.execute!({ path: Path.utf8(path), query: Schema.events, bindings: [] })?
		alter_add_column!(path, "ALTER TABLE activities ADD COLUMN weighted_avg_watts REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_20min_w REAL")?
		# v21: which signal produced decoupling_pct — provenance stored at analyze
		# time (like load_model), because re-deriving it at render time from the
		# stream mislabels estimated-watts sessions and re-pull windows
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN decoupling_signal TEXT")?
		# v22: a skip can name the activity that replaced the plan —
		# judgment-tier provenance; a substitution is NOT a completion
		alter_add_column!(path, "ALTER TABLE planned_sessions ADD COLUMN substitute_activity_id INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN ftp_used REAL")?
		alter_add_column!(path, "ALTER TABLE planned_sessions ADD COLUMN status TEXT")?
		alter_add_column!(path, "ALTER TABLE planned_sessions ADD COLUMN skipped_reason TEXT")?
		# superseded_activity_id: the completion a later `complete` replaced.
		# `week` and `plan` show the new `completed_activity_id`, and the payload's
		# `replaced_activity` names the old one only once, on stdout; this column
		# keeps it on the row, so an athlete who notices a mistyped session id a
		# week later can restore it.
		#
		# LAST value only, on the row: one column covers the mistyped id, while an
		# audit table, which would also cover repeated overwrites and the
		# cross-session `ReleasedFrom` case, would be a table nothing else reads.
		alter_add_column!(path, "ALTER TABLE planned_sessions ADD COLUMN superseded_activity_id INTEGER")?
		# v26 (ADR 0014): optional structured target beside the prose — coach-written
		# judgment-tier numbers, all three NULL for a prose-only session. `target_watts`
		# names its unit so a future pace column sits beside it, never inside it.
		alter_add_column!(path, "ALTER TABLE planned_sessions ADD COLUMN target_reps INTEGER")?
		alter_add_column!(path, "ALTER TABLE planned_sessions ADD COLUMN target_dur_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE planned_sessions ADD COLUMN target_watts REAL")?
		# v42: the canonical target literal, on every signal (power, HR band, HR
		# zone, pace). The three columns above stay the power target's numbers, which
		# the projection and the window read; a row with no literal is a power target
		# written before it, rebuilt from those columns.
		alter_add_column!(path, "ALTER TABLE planned_sessions ADD COLUMN target_literal TEXT")?
		# v45: the target's result on its own signal as `complete` rendered it,
		# for readers that cannot run the scoring (the window's plan view). Written by
		# `complete` and refreshed by `rate`; NULL on a session completed without it.
		alter_add_column!(path, "ALTER TABLE planned_sessions ADD COLUMN target_result TEXT")?
		# v3: metrics record the HR zone bounds they were computed with, so a zone-
		# config change invalidates + recomputes (like ftp_used does for FTP)
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN zones_used TEXT")?
		# v4: metrics record the algorithm revision they were computed with, so a
		# change to the math itself (metrics_rev bump) invalidates + recomputes
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN metrics_rev INTEGER")?
		# v25: the in-band MEAN of this session's HR stream; NULL when no usable
		# stream exists. Computed tier — never a correction to `activities.avg_hr`, which a
		# re-sync would silently wipe (the mirror-tier rule in AGENTS.md). The scoring lenses
		# divide by this; display surfaces still publish the stored value.
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN avg_hr_stream REAL")?
		# v6: metrics record WHICH ladder rung scored them (load provenance)
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN load_model TEXT")?
		# v8: drop load_confidence. Confidence is a pure function of load_model,
		# derived at read time (doctor), so a stored copy could only disagree with
		# it.
		drop_column_if_exists!(path, "ALTER TABLE activity_metrics DROP COLUMN load_confidence")?
		# v9: time-in-intensity from POWER (easy/moderate/hard seconds), judged against the
		# sport's own FTP — the truer "how hard" for power sports than HR zones
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN pi_easy_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN pi_moderate_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN pi_hard_s INTEGER")?
		# v10: move a cycling `ftp` value to the per-sport key `ftp_ride` when that
		# is not set already.
		Sql.execute!({ path: Path.utf8(path), query: "UPDATE config SET key = 'ftp_ride' WHERE key = 'ftp' AND (SELECT COUNT(*) FROM config WHERE key = 'ftp_ride') = 0", bindings: [] })?
		# v11: synced_at stamps each activity with the sync run that last saw it, so a
		# sync can prune activities deleted on Strava — any row in the pulled window not
		# re-stamped this run is gone upstream. Mirror tier (activities) is re-pullable.
		alter_add_column!(path, "ALTER TABLE activities ADD COLUMN synced_at INTEGER")?
		# v12: power-duration curve — best mean-max power at each ladder duration (the 20-min
		# point stays in best_20min_w). Feeds `power-curve` (MAX per duration over a window →
		# CP/W' fit). REAL; 0/NULL = no data (ride shorter than the window).
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_5s_w REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_15s_w REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_30s_w REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_60s_w REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_300s_w REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_600s_w REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_3600s_w REAL")?
		# v13: pace engine — best_20min_speed is the per-activity best sustained grade-adjusted
		# speed (m/s), the pace analogue of best_20min_w; the derived threshold pace MAXes it
		# over 60d. threshold_pace_used is the threshold (m/s) a row was scored against — the
		# pace twin of ftp_used, compared in the recompute WHERE so a threshold change reanalyzes.
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_20min_speed REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN threshold_pace_used REAL")?
		# v28: the mean-max SPEED ladder — the pace twin of the v12 power curve.
		# best_20min_speed above is the 1200 s point and already existed; critical speed
		# needs at least two points at DISTINCT durations to fit S(t) = D'/t + CS, so the
		# 300 s and 600 s rungs are added here rather than a fuller ladder: they are the
		# mid-range durations where the 2-parameter model holds, and they mirror exactly
		# the three the power fit reads. Grade-adjusted (m/s), so a hilly interval is
		# comparable with a flat one. REAL; 0/NULL = no data (activity shorter than the rung).
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_300s_speed REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_600s_speed REAL")?
		# v48: durability — the best mean-max power after the session's first
		# 500/1000/2000 kJ of work, and the best grade-adjusted speed after its
		# first 30/60/90 moving minutes, each at 300 s and 1200 s. REAL; NULL =
		# the session never reached the threshold or had too little left after
		# it for the window.
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN after_500kj_300s_w REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN after_500kj_1200s_w REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN after_1000kj_300s_w REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN after_1000kj_1200s_w REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN after_2000kj_300s_w REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN after_2000kj_1200s_w REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN after_30min_300s_speed REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN after_30min_1200s_speed REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN after_60min_300s_speed REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN after_60min_1200s_speed REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN after_90min_300s_speed REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN after_90min_1200s_speed REAL")?
		# v58: the seconds of the session's best 20-minute window (power's, else
		# speed's) whose heart rate sat in Z4 or above (Thresholds.effort_seconds); NULL
		# when there is no best or no usable HR over it. The derived thresholds read it
		# through Thresholds.threshold_evidence_sql.
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_20min_z4_s INTEGER")?
		# v58: the power rung the stored normalized_power came from (power_stream,
		# weighted_watts, avg_watts; NULL without power), whichever rung scored the
		# load. The EF lens reads it, so a session scored by heart rate for want of a
		# threshold still trends by its measured NP.
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN np_source TEXT")?
		# ...filled for the rows scored before it from what they already say: a row
		# whose load the power rung scored got its NP from that rung, which is the
		# meaning the EF lens read from load_model until now. The next analyze
		# rewrites every row; until then progress keeps its power rows. Touches only
		# NULL rows, so re-running it is a no-op.
		Sql.execute!({ path: Path.utf8(path), query: "UPDATE activity_metrics SET np_source = load_model WHERE np_source IS NULL AND load_model IN ('power_stream', 'weighted_watts', 'avg_watts')", bindings: [] })?
		# v16: HR / power samples dropped by the validity filters vs offered, recorded
		# here because the filtered values are gone before anything downstream sees the
		# metrics. Counts ONLY valid_hr / valid_watts rejections — the wholesale exclusion of
		# an estimated watts stream is policy, not junk.
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN hr_samples_total INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN hr_samples_dropped INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN watts_samples_total INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN watts_samples_dropped INTEGER")?
		# v17: the activity-input signature a metrics row was computed from,
		# compared on every analyze (same contract as ftp_used) so a changed
		# activity rescores itself. This is what lets `sync` leave metrics alone: it
		# re-lists a 30-day window every run and cannot tell an edit from a no-op.
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN mt_used INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN dist_used INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN elev_used INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN aw_used INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN ahr_used INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN waw_used INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN re_used INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN dw_used INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN sport_used TEXT")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN start_used TEXT")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN stream_len_used INTEGER")?
		# v67: the length of the laps body a row was scored from, compared like
		# stream_len_used, and the pool length read from a swim's laps (NULL when
		# none is known)
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN laps_len_used INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN pool_length_m REAL")?
		# ...where a swim's rests were read from ('laps' or 'stream', NULL for
		# any other sport), and whether its stored route holds positions (1),
		# none (0) or is not stored (-1), compared like the other inputs
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN rests_from TEXT")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN route_gps_used INTEGER")?
		# v19: aerobic decoupling / Pw:HR drift. NULLABLE: 0.0 is a legitimate
		# PERFECT result (no drift), so a 0 default would make an ideal ride and a
		# session with no power meter indistinguishable. NULL means "not computable
		# for this activity"; a stored 0.0 means "computed, and it was flat".
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN decoupling_pct REAL")?
		# v2: index the column every date-range filter and the activities sort use;
		# queries compare a.start_local directly, which the index serves, rather
		# than a substr of it
		Sql.execute!({ path: Path.utf8(path), query: "CREATE INDEX IF NOT EXISTS idx_activities_start ON activities(start_local)", bindings: [] })?
		# v14: period_threshold_sql, the pace-side twin of period_ftp_sql, filters on sport_type AND start_local
		# together, once per row being scored. start_local alone leaves a scan over every
		# activity of every OTHER sport on each lookup; the composite makes it a range seek.
		Sql.execute!({ path: Path.utf8(path), query: "CREATE INDEX IF NOT EXISTS idx_activities_sport_start ON activities(sport_type, start_local)", bindings: [] })?
		# v15: NULL = Strava never said (pre-flag rows, CSV imports); 1 = real meter; 0 =
		# estimated. Estimated watts must not outrank honest fallbacks.
		alter_add_column!(path, "ALTER TABLE activities ADD COLUMN device_watts INTEGER")?
		# v63: the activity list's indoor flag (1 = recorded on a training
		# machine, 0 = not) and workout type, as Strava sends them. Mirror tier:
		# NULL until a sync re-lists the row (its window, or `sync --all` for the
		# whole history), and NULL where the answer leaves the field unset.
		alter_add_column!(path, "ALTER TABLE activities ADD COLUMN trainer INTEGER")?
		alter_add_column!(path, "ALTER TABLE activities ADD COLUMN workout_type INTEGER")?
		# v65: the heart-rate rung's load whichever rung scored the session (NULL
		# without usable heart rate), which the calibration of unrated lifts reads
		# from the rated ones. Computed tier: a row scored before it reads NULL
		# until analyze rescores the row.
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN hr_load REAL")?
		# v66: the trainer flag a metrics row was scored from (1, 0, or -1 for
		# none), one of the activity inputs analyze compares value by value
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN trainer_used INTEGER")?
		# v71: an erg row's measured over Concept2 watts (NULL unless it recorded
		# both watts and distance), and the athlete's erg scale it was scored
		# with (NULL without one); computed tier, filled when analyze rescores
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN erg_ratio REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN erg_scale REAL")?
		# v72: a swim stores the fastest 400 m and 200 m it covered in the series
		# its pace bests read, in seconds, which its sport type's critical swim
		# speed is derived from (Thresholds.css_window); NULL on every other row
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_400m_s REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_200m_s REAL")?
		# v73: the session read as working and resting stretches (WorkRest):
		# the signal it was read by (NULL when it was not read), the reason it
		# was not read or its share not told (NULL when told), its working and
		# resting seconds, its longest continuous working stretch and the
		# errors on its working seconds and its longest stretch (each NULL when
		# the share is not told), the working stretches' speed, watts and heart
		# rate (each NULL when not known), and the recording's median sample
		# spacing; computed tier, filled when analyze rescores
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN work_basis TEXT")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN work_reason TEXT")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN work_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN rest_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN work_longest_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN work_speed REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN work_watts REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN work_hr REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN work_spacing_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN work_err_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN work_longest_err_s INTEGER")?
		# v74: the moving seconds each stored pace best covers (Curves.SampleBest:
		# the window itself at 1 Hz, more between a sparse recording's samples;
		# each NULL beside no best) and the recording's median sample interval
		# (NULL with fewer than two samples); computed tier, filled when analyze
		# rescores
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_300s_span_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_600s_span_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_20min_span_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_spacing_s INTEGER")?
		# v75: whether analyze's working and resting reader read the session as
		# a run/walk (WorkRest.run_walk_of), 1 or 0, NULL where the reader did
		# not read it; computed tier, filled when analyze rescores
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN work_run_walk INTEGER")?
		# v76: the Strava rating and its preference the metrics row was scored
		# from (Analyze.e_spe), so a rating arriving later rescores the row
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN spe_used INTEGER")?
		# v78: the other setting's threshold speed a session with none of its own
		# setting was scored against (Analyze.cross_threshold_sql), 0 otherwise
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN pace_cross_used REAL")?
		# v79: the seconds of each 5- and 10-minute power and speed best's own
		# window whose heart rate sat above the Z4 ceiling
		# (Thresholds.all_out_seconds), the evidence a critical power or speed
		# fit admits those rungs on, NULL beside no best or with heart rate
		# over less than half the window; and the wall seconds each speed
		# best's window spans, which its line is half of. Computed tier, filled
		# when analyze rescores
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_300s_w_z5_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_600s_w_z5_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_300s_speed_z5_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_600s_speed_z5_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_300s_speed_wall_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_600s_speed_wall_s INTEGER")?
		# v84: where the FTP and the threshold speed a row was scored against
		# came from: 'test', 'derived', 'unjudged' (a derivation heart rate
		# judged none of the bests of), 'self_reported' (a told effort, ADR
		# 0032) or '' with none (Told.resolve). Confidence reads it, and a told
		# effort is retired by the first row of its population that proves
		# more than it (Told.retires_sql). Computed tier, filled when analyze
		# rescores
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN ftp_source_used TEXT")?
		# v86: the 15-minute power best, a rung of the power curve the critical
		# power fit does not read (ADR 0004's update of 2026-12-24). Computed
		# tier, filled when analyze rescores
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN best_900s_w REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN pace_source_used TEXT")?
		# v87: a run's fastest time over each race distance (core
		# Races.distances, ADR 0004's update of 2026-12-24), the seconds of
		# each whose heart rate sat above the zone 3 ceiling, and whether
		# analyze read the run for them. Computed tier, filled when analyze
		# rescores
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN race_1k_s REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN race_mile_s REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN race_5k_s REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN race_10k_s REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN race_half_s REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN race_marathon_s REAL")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN race_1k_z4_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN race_mile_z4_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN race_5k_z4_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN race_10k_z4_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN race_half_z4_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN race_marathon_z4_s INTEGER")?
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN race_read INTEGER")?
		# v89: the source of the threshold a row's stored easy/moderate/hard split
		# was read against, which the activity_intensity view holds unknown where
		# it is `unjudged` (ADR 0025's update of 2026-12-26). Computed tier,
		# filled when analyze rescores (metrics_rev 73)
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN split_source_used TEXT")?
		# v89: the source of the other setting's threshold beside pace_cross_used
		# (Told.source_of_code), '' where that is 0, so the invalidation check
		# compares it as a code, value and source, as it does the row's own
		# thresholds. Computed tier, filled when analyze rescores
		alter_add_column!(path, "ALTER TABLE activity_metrics ADD COLUMN pace_cross_source_used TEXT")?
		# v18: backfill the v17 signature so upgrading does not rescore the entire
		# history. Sound because before v17 every activity upsert deleted its
		# metrics row: a surviving metrics row belongs to an activity unwritten
		# since it was computed, so its current values ARE the values it was scored
		# from. Touches only NULL rows, so re-running it is a safe no-op.
		Sql.execute!({
			path: Path.utf8(path),
			query: \\UPDATE activity_metrics SET
				\\  mt_used = (SELECT COALESCE(a.moving_time,0) FROM activities a WHERE a.id = activity_metrics.activity_id),
				\\  dist_used = (SELECT CAST(ROUND(COALESCE(a.distance,0)) AS INTEGER) FROM activities a WHERE a.id = activity_metrics.activity_id),
				\\  elev_used = (SELECT CAST(ROUND(COALESCE(a.elevation,0)) AS INTEGER) FROM activities a WHERE a.id = activity_metrics.activity_id),
				\\  aw_used = (SELECT CAST(ROUND(COALESCE(a.avg_watts,0) * 100) AS INTEGER) FROM activities a WHERE a.id = activity_metrics.activity_id),
				\\  ahr_used = (SELECT CAST(ROUND(COALESCE(a.avg_hr,0) * 100) AS INTEGER) FROM activities a WHERE a.id = activity_metrics.activity_id),
				\\  waw_used = (SELECT CAST(ROUND(COALESCE(a.weighted_avg_watts,0) * 100) AS INTEGER) FROM activities a WHERE a.id = activity_metrics.activity_id),
				\\  re_used = (SELECT CAST(ROUND(COALESCE(a.relative_effort,0)) AS INTEGER) FROM activities a WHERE a.id = activity_metrics.activity_id),
				\\  dw_used = (SELECT COALESCE(a.device_watts,-1) FROM activities a WHERE a.id = activity_metrics.activity_id),
				\\  sport_used = (SELECT COALESCE(a.sport_type,'') FROM activities a WHERE a.id = activity_metrics.activity_id),
				\\  start_used = (SELECT COALESCE(a.start_local,'') FROM activities a WHERE a.id = activity_metrics.activity_id),
				\\  -- COALESCE around the SUBQUERY, not inside it: with no streams row the
				\\  -- subquery yields NULL before the CASE is ever evaluated, and a NULL here
				\\  -- reads as stale, rescoring exactly the activities this backfill exists to
				\\  -- spare. An activity with no stream must record 0, the same value the
				\\  -- compute path stores for it via its LEFT JOIN.
				\\  stream_len_used = COALESCE((SELECT LENGTH(s.raw_json) FROM streams s WHERE s.activity_id = activity_metrics.activity_id), 0)
				\\WHERE mt_used IS NULL
				\\  AND EXISTS (SELECT 1 FROM activities a WHERE a.id = activity_metrics.activity_id)
			,
			bindings: [],
		})?
		# v70: the sport family, which every FTP and threshold population groups
		# on, is the generated column Schema.activities_family defines. No
		# trigger writes it, and one left from the plain column it replaces
		# would fail every insert, since SQLite refuses an UPDATE of a generated
		# column. A database whose stored definition is not that text (the plain
		# column, no column, or an earlier families list) then drops the old
		# column and adds the current one; the index is created either way.
		Sql.execute!({ path: Path.utf8(path), query: "DROP TRIGGER IF EXISTS activities_family_ai", bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: "DROP TRIGGER IF EXISTS activities_family_au", bindings: [] })?
		family_current!(path)?
		Sql.execute!({ path: Path.utf8(path), query: "CREATE INDEX IF NOT EXISTS idx_activities_family_start ON activities(sport_family, start_local)", bindings: [] })?
		# v29: shared-semantics views (plan dedupe, week alignment) — DROP + CREATE
		# so an edited definition always wins; the viz reads these too. LAST in the
		# migration: plan_current references the status column, which the ALTERs
		# above add on databases that predate it, so a database must gain the column
		# before the view names it.
		Sql.execute!({ path: Path.utf8(path), query: Schema.plan_current_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.plan_current, bindings: [] })?
		# v52: the activities no plan claims, read by every surface that lists a week
		Sql.execute!({ path: Path.utf8(path), query: Schema.unclaimed_activities_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.unclaimed_activities, bindings: [] })?
		# v37: the series clock BEFORE week_bounds, which reads it
		Sql.execute!({ path: Path.utf8(path), query: Schema.series_clock_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.series_clock, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.week_bounds_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.week_bounds, bindings: [] })?
		# v59: the configured HR zones as one row, BEFORE activity_intensity,
		# which reads whether they are set
		Sql.execute!({ path: Path.utf8(path), query: Schema.hr_zone_config_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.hr_zone_config, bindings: [] })?
		# v80: the per-sport zone keys and the tested threshold heart rates,
		# which the engine and the window read a zone estimate's source from
		Sql.execute!({ path: Path.utf8(path), query: Schema.hr_zone_overrides_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.hr_zone_overrides, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.hr_zone_tests_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.hr_zone_tests, bindings: [] })?
		# v30: the per-activity intensity classification, shared with the viz;
		# v40 added its `polarized` column, which every share reader selects;
		# v59 made heart-rate zones its first source and added `split_by` and
		# `hard_session`; v82 leaves a Workout out of the share while the
		# athlete declares Workouts lifting; v88 holds a split read against an
		# unjudged threshold as not known (`unjudged`), and v89 reads it from
		# split_source_used
		Sql.execute!({ path: Path.utf8(path), query: Schema.activity_intensity_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.activity_intensity, bindings: [] })?
		# v80: the sessions split by heart rate, AFTER activity_intensity, which
		# it reads
		Sql.execute!({ path: Path.utf8(path), query: Schema.hr_split_sessions_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.hr_split_sessions, bindings: [] })?
		# v53: the scored average heart rate, read by the CLI's session screens
		# and the window's day detail alike
		Sql.execute!({ path: Path.utf8(path), query: Schema.activity_hr_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.activity_hr, bindings: [] })?
		# v31: the power-ladder unpivot and the Monday-week ramp - one
		# definition each, aggregated differently by every consumer.
		# weekly_ramp reads week_bounds, so it stays after it. v36 put the
		# rung LIST beside the unpivot, since the unpivot has a row only where
		# a session recorded one and a reader of the list must not lose a rung
		# nobody has ridden yet; this block runs whole on any bump, so the
		# list lands on every database that reaches 36.
		Sql.execute!({ path: Path.utf8(path), query: Schema.power_ladder_rungs_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.power_ladder_rungs, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.activity_power_ladder_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.activity_power_ladder, bindings: [] })?
		# v43: the speed ladder and its rung list, the pace view's twin of the two above;
		# v78 keys the treadmill runs' rows by their own population
		Sql.execute!({ path: Path.utf8(path), query: Schema.pace_ladder_rungs_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.pace_ladder_rungs, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.activity_pace_ladder_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.activity_pace_ladder, bindings: [] })?
		# v87: the race-distance bests, one row per run per distance
		Sql.execute!({ path: Path.utf8(path), query: Schema.activity_race_bests_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.activity_race_bests, bindings: [] })?
		# v81: weekly_ramp carries the four-week average, ramp_4wk
		Sql.execute!({ path: Path.utf8(path), query: Schema.weekly_ramp_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.weekly_ramp, bindings: [] })?
		# v32: the career trio - totals per sport and month load here; the
		# month-close FTP follows the family-month keys it joins (v37)
		Sql.execute!({ path: Path.utf8(path), query: Schema.career_totals_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.career_totals, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.monthly_load_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.monthly_load, bindings: [] })?
		# v37: the family-month keys BEFORE every view that joins them - the
		# month-close FTP, coverage, the family load and the spine
		Sql.execute!({ path: Path.utf8(path), query: Schema.activity_family_month_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.activity_family_month, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.monthly_ride_ftp_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.monthly_ride_ftp, bindings: [] })?
		# v35: coverage BEFORE the spine view, which joins it
		Sql.execute!({ path: Path.utf8(path), query: Schema.strength_coverage_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.strength_coverage, bindings: [] })?
		# v37: a family's load and sessions per month, on the shared keys
		Sql.execute!({ path: Path.utf8(path), query: Schema.monthly_family_load_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.monthly_family_load, bindings: [] })?
		# v33: the same quantity for every family, with its kind beside it; v46
		# finds each month's last session in one grouped pass and keeps the pace
		# spine to the pace sports
		Sql.execute!({ path: Path.utf8(path), query: Schema.monthly_threshold_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.monthly_threshold, bindings: [] })?
		# v61: each family's fitness by month, on the family-month keys above
		# and the series clock; the career view's fitness panel. v77 starts a
		# family from its share of a seeded start (load_start, created above);
		# v83 adds each family's fatigue beside its fitness.
		Sql.execute!({ path: Path.utf8(path), query: Schema.monthly_family_fitness_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.monthly_family_fitness, bindings: [] })?
		# v55: what the unit system is resolved from, read by both binaries
		Sql.execute!({ path: Path.utf8(path), query: Schema.units_evidence_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.units_evidence, bindings: [] })?
		# v62: where each candidate activity's GPS route stands, read by sync's
		# routes queue and the window's empty map
		Sql.execute!({ path: Path.utf8(path), query: Schema.route_state_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.route_state, bindings: [] })?
		# v67: where each swim's laps stand, read by sync's laps queue, and the
		# laps one row each, read by analyze and the window
		Sql.execute!({ path: Path.utf8(path), query: Schema.lap_state_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.lap_state, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.lap_rows_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.lap_rows, bindings: [] })?
		# v76: the rating in force per session, either source
		Sql.execute!({ path: Path.utf8(path), query: Schema.session_ratings_drop, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: Schema.session_ratings, bindings: [] })?
		Sql.execute!({ path: Path.utf8(path), query: "CREATE INDEX IF NOT EXISTS idx_planned_sessions_date_id ON planned_sessions (target_date, id)", bindings: [] })
	}

	# rename old => new when old exists and new doesn't (idempotent, data-preserving)
	rename_table_if_exists! : Str, Str, Str => Try({}, _)
	rename_table_if_exists! = |path, old, new| {
		count = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT COUNT(*) AS n FROM sqlite_master WHERE type = 'table' AND name = :old",
			bindings: [{ name: ":old", value: String(old) }],
			row: Sql.i64("n"),
		})?
		if (count > 0)
			Sql.execute!({ path: Path.utf8(path), query: "ALTER TABLE ${old} RENAME TO ${new}", bindings: [] })
		else
			Ok({})
	}
	# activities.sport_family as Schema.activities_family defines it. SQLite
	# keeps a table's schema as the text that created and altered it, so a
	# column whose definition is that text appears in it verbatim, and any
	# other is replaced. The replacement runs on one connection in one
	# transaction, so a failure leaves the old column. It drops the index
	# first, since SQLite refuses to drop an indexed column, and turns on
	# legacy_alter_table, since otherwise SQLite refuses to drop a column a
	# view names; the views read the column again once it is added back.
	family_current! : Str => Try({}, _)
	family_current! = |path| {
		state = Sql.query!({
			path: Path.utf8(path),
			query: "SELECT (SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'activities' AND instr(sql, :col) > 0) AS current, (SELECT COUNT(*) FROM pragma_table_xinfo('activities') WHERE name = 'sport_family') AS present",
			bindings: [{ name: ":col", value: String(Schema.activities_family) }],
			row: |cols| |values| {
				current = Sql.i64("current")(cols)(values)?
				present = Sql.i64("present")(cols)(values)?
				Ok({ current, present })
			},
		})?
		if state.current > 0 {
			Ok({})
		} else {
			Sql.transaction!(
				Path.utf8(path),
				|run!| {
					run!("PRAGMA legacy_alter_table = ON", [])?
					run!("DROP INDEX IF EXISTS idx_activities_family_start", [])?
					if state.present > 0 {
						run!("ALTER TABLE activities DROP COLUMN sport_family", [])?
					}
					run!("ALTER TABLE activities ADD COLUMN ${Schema.activities_family}", [])
				},
			)
		}
	}
	# an additive ADD COLUMN. Swallows ONLY "duplicate column" (the expected re-run
	# case); a locked db, disk error, etc. propagate instead of failing silently.
	alter_add_column! : Str, Str => Try({}, _)
	alter_add_column! = |path, q|
		match Sql.execute!({ path: Path.utf8(path), query: q, bindings: [] }) {
			Ok({}) => Ok({})
			Err(SqliteErr(Error, msg)) =>
				if (Str.contains(msg, "duplicate column")) Ok({}) else Err(SqliteErr(Error, msg))
			Err(other) => Err(other)

		}
	# idempotent column drop: a db that never had the column (fresh, or already dropped)
	# reports "no such column" — that's the converged state, not a failure.
	drop_column_if_exists! : Str, Str => Try({}, _)
	drop_column_if_exists! = |path, q|
		match Sql.execute!({ path: Path.utf8(path), query: q, bindings: [] }) {
			Ok({}) => Ok({})
			Err(SqliteErr(Error, msg)) =>
				if (Str.contains(msg, "no such column")) Ok({}) else Err(SqliteErr(Error, msg))
			Err(other) => Err(other)

		}
	# Reads back the journal mode actually in force. `PRAGMA journal_mode = WAL`
	# does NOT error when it cannot switch — on a filesystem without WAL's
	# shared-memory primitives it silently returns the mode it kept, and
	# discarding that answer would leave the engine believing it has concurrency
	# it does not (the silent-fallback trap `time_ok` closes for timezones).
	# Reported by doctor, not fatal: stride works without WAL, and busy_timeout
	# still turns most contention into a wait.
	#
	# Why WAL: analyze rebuilds daily_load in one transaction (a partial
	# day-walk would read as a valid truncated series), which under the rollback
	# journal locks the whole db — and busy_timeout defaults to 0, so a
	# concurrent `stride week` would abort a running analyze outright. WAL is a
	# persistent property of the file; readers proceed against the one long
	# writer.
	journal_mode! : Str => Try(Str, _)
	journal_mode! = |path| {
		# Best-effort for real: a `?` here would abort doctor on a Busy or unopenable db,
		# which is precisely when someone runs doctor. The sentinel below is only honest if
		# the failing paths reach it, so the query error becomes "unknown" too.
		modes =
			match Sql.query_many!({
				path: Path.utf8(path),
				query: "PRAGMA journal_mode",
				bindings: [],
				rows: Sql.str("journal_mode"),
			}) {
				Ok(rows) => rows
				Err(_) => []
			}
		# "unknown", never "": PRAGMA journal_mode always returns a row on a working
		# connection, so no rows means the read itself failed. An empty string would render
		# as a blank cell and read like a mode, hiding that. This stays a sentinel rather
		# than an error because doctor is the command you run WHEN something is wrong — it
		# should report the gap, not refuse to run because of it.
		Ok(Str.with_ascii_lowercased(List.first(modes).ok_or("unknown")))
	}
	configure_concurrency! = |path| {
		# busy_timeout FIRST: switching journal mode takes a write lock, so with the
		# default timeout of 0 the very statement meant to enable WAL is itself the
		# one that fails instantly against a busy database, leaving the engine in
		# the rollback-journal mode it was trying to escape.
		_ = Sql.query_many!({
			path: Path.utf8(path),
			query: "PRAGMA busy_timeout = 5000",
			bindings: [],
			rows: Sql.i64("timeout"),
		})?
		# Read before assigning: setting journal_mode wants a write lock, and every command
		# opens through here, so an unconditional assignment would have each short read
		# command reach for a write lock first. After the first open the answer is already
		# "wal" and there is nothing to set.
		if journal_mode!(path)? == "wal" {
			Ok({})
		} else {
			_ = Sql.query_many!({
				path: Path.utf8(path),
				query: "PRAGMA journal_mode = WAL",
				bindings: [],
				rows: Sql.str("journal_mode"),
			})?
			Ok({})
		}
	}
	# run migrations exactly when the db is behind, then stamp the version. Called on
	# every command entry (via open_db!) so upgrading the binary against an existing db
	# self-migrates instead of failing with an opaque missing-column error.
	ensure_schema! : Str => Try({}, _)
	ensure_schema! = |path| {
		configure_concurrency!(path)?
		v = (
			Sql.query!({
				path: Path.utf8(path),
				query: "SELECT user_version AS v FROM pragma_user_version()",
				bindings: [],
				row: Sql.i64("v"),
			})
		).ok_or(0)
		if v >= schema_version {
			Ok({})
		} else {
			run_migrations!(path)?
			Sql.execute!({ path: Path.utf8(path), query: "PRAGMA user_version = ${(schema_version).to_str()}", bindings: [] })
		}
	}
	# db path + guaranteed-current schema. Every command opens through this.
	open_db! : {} => Try(Str, _)
	open_db! = |{}| {
		p = db_path!({})?
		dir = stride_dir!({})?
		# Harden BEFORE opening, not only after. Enabling WAL creates db.sqlite-wal and
		# -shm, and the WAL file holds recently written pages — including config rows, which
		# is where the Strava client secret and tokens live. Created under the default umask
		# they can be world-readable for the window before the chmod below. Tightening the
		# DIRECTORY to 0700 first closes that window regardless of umask: nobody else can
		# traverse into it, so a sidecar cannot be read even in the instant before it is
		# chmodded. Best-effort by design (see secure_perms!), so a platform without chmod
		# is no worse off than before.
		secure_perms!(dir)?
		ensure_schema!(p)?
		# and again after, to set the modes on files this open just created
		secure_perms!(dir)?
		Ok(p)
	}
	# (schema DDL lives in Schema.roc — pure strings, the one kind of SQL that
	#  can move out of the app module without splitting a query from its decoder)
}
