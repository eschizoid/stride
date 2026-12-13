import rr.Cmd
import DbKit

DbHealth :: [].{
	# The health tab's data: the answer stride doctor gives, read whole.

	# ── the health view's data: `stride doctor --json` ─────────────────────
	# The view draws doctor's own reading of the data, so the window holds no
	# second copy of doctor's rules. An area is one of DATA, SCORING, SYNC,
	# THRESHOLDS, ZONES and EASY WORK: its verdict (sound, attention or
	# problem), a one-line summary, and the items it names, each a label, a
	# value, the evidence and what sets or fixes it. THRESHOLDS carries one
	# item per threshold, its reason_code empty when the threshold is set.
	HealthItem : { label : Str, value : Str, evidence : Str, next : Str, reason_code : Str }

	HealthArea : { area : Str, verdict : Str, summary : Str, items : List(HealthItem) }

	# What easy training shows, as doctor's markers carry it. A marker whose
	# `known` is false has its numbers at 0, which the view never prints, and
	# durability's `reason` says why it is absent, "" when doctor names none.
	HealthMarkers : {
		efficiency : { known : Bool, name : Str, lens : Str, delta_pct : F64 },
		durability : { known : Bool, drift_pct : F64, held : Bool, reason : Str },
		zone_check : { known : Bool, z4_start : I64 },
	}

	Doctor : { verdict : Str, areas : List(HealthArea), markers : HealthMarkers }

	# the payload's fields every doctor that carries areas answers with
	DoctorWire : {
		verdict : Str,
		areas : List(HealthArea),
		markers : {
			efficiency : { known : Bool, name : Str, lens : Str, delta_pct : F64 },
			durability : { known : Bool, drift_pct : F64, held : Bool },
			zone_check : { known : Bool, z4_start : I64 },
		},
	}

	# Unasked until doctor's answer lands; Unread with what happened when the
	# command could not run, ran past its deadline, answered with an error
	# envelope, or answered without the fields above, as a `stride` older
	# than the areas does
	HealthRead : [Unasked, Unread(Str), Read(Doctor)]

	# how long the window waits for doctor before it says so; doctor reads
	# the whole history, so a long one takes far longer than a curve command
	health_timeout_ms : U64
	health_timeout_ms = 2 * 60 * 1000

	health_command : Cmd
	health_command = { program: "stride", args: ["doctor", "--json"], timeout_ms: health_timeout_ms }

	# Runs doctor, off the frame loop in its own task (main.roc's
	# health_task!), so no other view waits for it.
	load_health! : Cmd.Runner => HealthRead
	load_health! = |runner|
		match runner.run_utf8!(health_command) {
			Ok(o) => parse_health(o.stdout)
			Err(e) => Unread(run_why(e))
		}

	# why the command gave no answer to read, in plain words
	run_why : Cmd.RunError -> Str
	run_why = |e|
		match e {
			Timeout(_) => "stride doctor did not answer within ${U64.to_str(health_timeout_ms / 60_000)} minutes"
			CommandNotFound => "stride is not installed where the window looks for it"
			Busy => "the window is running as many programs as it allows"
			PermissionDenied | AccessRefused | SpawnFailed | InvalidEnvName(_) => "stride could not be started"
			Unavailable => "the window is closing"
			OutputNotUtf8 | StdoutLimitExceeded | StderrLimitExceeded | LimitExceedsMax(_) => "stride doctor's answer could not be read"
		}

	# The envelope's data, decoded by the builtin JSON parser, which takes
	# the keys the record names and leaves every other key alone. A
	# durability marker's reason is read apart, so a payload without one
	# still reads. An error envelope's message is the reason it did not
	# read. Every string is made one the font atlases draw (plain).
	parse_health : Str -> HealthRead
	parse_health = |out| {
		got : Try({ data : DoctorWire }, _)
		got = Json.parse(out)
		why : Try({ data : { markers : { durability : { reason : Str } } } }, _)
		why = Json.parse(out)
		refused : Try({ error : { message : Str } }, _)
		refused = Json.parse(out)
		match got {
			Ok(d) => {
				item = |i| { label: plain(i.label), value: plain(i.value), evidence: plain(i.evidence), next: plain(i.next), reason_code: i.reason_code }
				area = |a| { area: a.area, verdict: a.verdict, summary: plain(a.summary), items: List.map(a.items, item) }
				m = d.data.markers
				reason = match why {
					Ok(w) => plain(w.data.markers.durability.reason)
					Err(_) => ""
				}
				du = m.durability
				Read({ verdict: plain(d.data.verdict), areas: List.map(d.data.areas, area), markers: { efficiency: { ..m.efficiency, name: plain(m.efficiency.name) }, durability: { known: du.known, drift_pct: du.drift_pct, held: du.held, reason }, zone_check: m.zone_check } })
			}

			Err(_) =>
				match refused {
					Ok(r) => Unread(plain(r.error.message))
					Err(_) => if (Str.is_empty(Str.trim(out))) Unread("stride doctor answered nothing") else Unread("this stride answers doctor without the areas the window reads - update stride")
				}
		}
	}

	# Engine text as the window draws it: the backticks that mark a command
	# in a terminal dropped, the punctuation ascii_safe knows mapped, every
	# other character the atlases lack a `?`, and a control character a space.
	plain : Str -> Str
	plain = |s| {
		bytes = Str.to_utf8(DbKit.ascii_safe(Str.replace_each(s, "`", "")))
		kept = List.keep_oks(bytes, |b| if (b >= 0x80 and b < 0xC0) Err(Continuation) else if (b >= 0xC0) Ok('?') else if (b < 32) Ok(' ') else Ok(b))
		Str.from_utf8_lossy(kept)
	}

	# whether doctor found anything to check: some area's verdict other than
	# sound, which lights the health tab's gold dot
	health_flagged : HealthRead -> Bool
	health_flagged = |h|
		match h {
			Read(d) => List.any(d.areas, |a| a.verdict != "sound")
			_ => Bool.False
		}

	# doctor's answer is read whole, whatever else the envelope holds: a
	# threshold's reason and what sets it arrive with the command's
	# backticks dropped, and the zone check's numbers with their flags
	expect {
		doc = "{\"schema_version\":\"3\",\"data\":{\"activities\":3,\"scored_by\":[{\"model\":\"hr\",\"n\":1}],\"areas\":[{\"area\":\"DATA\",\"items\":[],\"summary\":\"3 activities, each dated and scored\",\"verdict\":\"sound\"},{\"area\":\"THRESHOLDS\",\"items\":[{\"evidence\":\"one running session in 60 days holds a 20-minute best\",\"label\":\"running\",\"next\":\"a second session sets it; `stride test <id> 5k` marks one\",\"reason_code\":\"one_best\",\"value\":\"no pace\"}],\"summary\":\"0 of 1 set; none yet for running\",\"verdict\":\"attention\"}],\"markers\":{\"durability\":{\"date\":\"\",\"drift_pct\":0,\"held\":false,\"known\":false,\"moving_time\":0,\"name\":\"\",\"sport\":\"\"},\"efficiency\":{\"delta_pct\":6.4,\"early\":1.2,\"early_sessions\":3,\"known\":true,\"late\":1.3,\"late_sessions\":4,\"lens\":\"power\",\"name\":\"indoor cycling\",\"place\":\"indoor\",\"since\":\"2026-09-14\",\"sport\":\"VirtualRide\"},\"zone_check\":{\"age\":0,\"age_known\":false,\"basis\":\"setting\",\"finding\":\"fits\",\"implied_max\":189,\"known\":true,\"recorded_known\":true,\"recorded_max\":181,\"sessions_in_z4\":2,\"tanaka_max\":0,\"z4_start\":159}},\"verdict\":\"your data is sound; no threshold is set yet.\"}}"
		match parse_health(doc) {
			Read(d) =>
				List.map(d.areas, |a| a.area) == ["DATA", "THRESHOLDS"]
					and List.map(List.join(List.map(d.areas, |a| a.items)), |i| i.next) == ["a second session sets it; stride test <id> 5k marks one"]
					and d.markers.efficiency.known and d.markers.efficiency.lens == "power" and (d.markers.efficiency.delta_pct - 6.4).abs() < 0.001
					and !(d.markers.durability.known) and d.markers.zone_check.z4_start == 159
					and health_flagged(Read(d))
			_ => Bool.False
		}
	}

	# an empty answer, a `stride` that answers without the areas and an
	# error envelope each read as unread with what happened, never as a
	# sound report; a command that could not run says why
	expect {
		said = |h|
			match h {
				Unread(why) => why
				_ => ""
			}
		said(parse_health("")) == "stride doctor answered nothing"
			and said(parse_health("{\"schema_version\":\"3\",\"data\":{\"activities\":3}}")) == "this stride answers doctor without the areas the window reads - update stride"
			and said(parse_health("{\"schema_version\":3,\"error\":{\"code\":\"database_error\",\"message\":\"database is locked\"}}")) == "database is locked"
			and run_why(CommandNotFound) == "stride is not installed where the window looks for it"
			and run_why(Busy) == "the window is running as many programs as it allows"
			and !(health_flagged(parse_health("")))
	}

	# doctor runs exactly, under the two-minute deadline docs/viz.md states
	expect health_command.program == "stride" and health_command.args == ["doctor", "--json"] and health_command.timeout_ms == 120_000

	# engine text reaches the atlases as printable ASCII
	expect plain("`stride sync` fetches them—nowé\n") == "stride sync fetches them-now? "
}
