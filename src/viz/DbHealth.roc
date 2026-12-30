import rr.Cmd
import DbKit
import core.Say

DbHealth :: [].{
	# The health tab's data: the answer stride doctor gives, read whole.

	# ── the health view's data: `stride doctor --json` ─────────────────────
	# The view draws doctor's own reading of the data, so the window holds no
	# second copy of doctor's rules. An area is one of DATA, SCORING, SYNC,
	# THRESHOLDS, ZONES and EASY WORK: its state (sound, check or
	# problem), a one-line summary, and the items it names, each a label, a
	# value, the evidence and what sets or fixes it. THRESHOLDS carries one
	# item per threshold, its reason_code empty when the threshold is set and
	# judged (`unjudged` for one heart rate judged none of the bests behind).
	HealthItem : { label : Str, value : Str, evidence : Str, next : Str, reason_code : Str }

	HealthArea : { area : Str, state : Str, summary : Str, items : List(HealthItem) }

	# What easy training shows, as doctor's markers carry it. A marker whose
	# `known` is false has its numbers at 0, which the view never prints, and
	# efficiency's, durability's and the work share's `reason` say why it is
	# absent, "" when doctor names none, and the work share's `next` the sessions that
	# would measure it. The work share is the share of each session
	# spent working, its later half's median against its earlier half's,
	# and the longest continuous working stretch in each (doctor's
	# `markers.work_share`); a doctor that predates it reads as not known with
	# no reason.
	HealthMarkers : {
		efficiency : { known : Bool, name : Str, lens : Str, delta_pct : F64, reason : Str },
		durability : { known : Bool, drift_pct : F64, held : Bool, reason : Str },
		zone_check : { known : Bool, z4_start : I64 },
		work_share : WorkShare,
	}

	WorkShare : { known : Bool, name : Str, early_pct : F64, late_pct : F64, early_longest_s : I64, late_longest_s : I64, reason : Str, next : Str }

	no_work_share : WorkShare
	no_work_share = { known: Bool.False, name: "", early_pct: 0.0, late_pct: 0.0, early_longest_s: 0, late_longest_s: 0, reason: "", next: "" }

	# `told` names each threshold row doctor reads from a told effort (its
	# `thresholds` row's source `self_reported`, ADR 0032) by the row's name
	# and signal; the row's THRESHOLDS item carries that name as its label.
	# Empty from a doctor that predates told efforts.
	Doctor : { verdict : Str, areas : List(HealthArea), markers : HealthMarkers, told : List(ToldRow) }

	ToldRow : { name : Str, signal : Str }

	# the source the engine names a threshold a told effort sets by
	told_source : Str
	told_source = "self_reported"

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
			Timeout(_) => "the health check did not answer within ${U64.to_str(health_timeout_ms / 60_000)} minutes"
			CommandNotFound => "stride is not installed where the window looks for it"
			Busy => "the window is running as many programs as it allows"
			PermissionDenied | AccessRefused | SpawnFailed | InvalidEnvName(_) => "stride could not be started"
			Unavailable => "the window is closing"
			OutputNotUtf8 | StdoutLimitExceeded | StderrLimitExceeded | LimitExceedsMax(_) => "the health check's answer could not be read"
		}

	# The envelope's data, decoded by the builtin JSON parser, which takes
	# the keys the record names and leaves every other key alone. A
	# marker's reason, efficiency's and durability's, and the work share are each read apart, so
	# a payload without them still reads. An error envelope's message is the
	# reason it did not read. Every string is made one the font atlases draw
	# (plain).
	parse_health : Str -> HealthRead
	parse_health = |out| {
		got : Try({ data : DoctorWire }, _)
		got = Json.parse(out)
		why : Try({ data : { markers : { durability : { reason : Str } } } }, _)
		why = Json.parse(out)
		eff_why : Try({ data : { markers : { efficiency : { reason : Str } } } }, _)
		eff_why = Json.parse(out)
		share : Try({ data : { markers : { work_share : { known : Bool, name : Str, early_pct : F64, late_pct : F64, early_longest_s : I64, late_longest_s : I64, reason : Str } } } }, _)
		share = Json.parse(out)
		share_next : Try({ data : { markers : { work_share : { next : Str } } } }, _)
		share_next = Json.parse(out)
		refused : Try({ error : { message : Str } }, _)
		refused = Json.parse(out)
		rows : Try({ data : { thresholds : List({ name : Str, signal : Str, source : Str }) } }, _)
		rows = Json.parse(out)
		told = match rows {
			Ok(r) => List.map(List.keep_if(r.data.thresholds, |t| t.source == told_source), |t| { name: plain(t.name), signal: t.signal })
			Err(_) => []
		}
		match got {
			Ok(d) => {
				item = |i| { label: plain(i.label), value: DbKit.stepped(i.value), evidence: DbKit.stepped(i.evidence), next: DbKit.stepped(i.next), reason_code: i.reason_code }
				area = |a| { area: a.area, state: a.state, summary: DbKit.stepped(a.summary), items: List.map(a.items, item) }
				m = d.data.markers
				reason = match why {
					Ok(w) => DbKit.stepped(w.data.markers.durability.reason)
					Err(_) => ""
				}
				eff_reason = match eff_why {
					Ok(w) => DbKit.stepped(w.data.markers.efficiency.reason)
					Err(_) => ""
				}
				du = m.durability
				ws = match share {
					Ok(s) => {
						w = s.data.markers.work_share
						next = match share_next {
							Ok(n) => DbKit.stepped(n.data.markers.work_share.next)
							Err(_) => ""
						}
						{ known: w.known, name: plain(w.name), early_pct: w.early_pct, late_pct: w.late_pct, early_longest_s: w.early_longest_s, late_longest_s: w.late_longest_s, reason: DbKit.stepped(w.reason), next }
					}
					Err(_) => no_work_share
				}
				Read({ verdict: DbKit.stepped(d.data.verdict), areas: List.map(d.data.areas, area), markers: { efficiency: { known: m.efficiency.known, name: plain(m.efficiency.name), lens: m.efficiency.lens, delta_pct: m.efficiency.delta_pct, reason: eff_reason }, durability: { known: du.known, drift_pct: du.drift_pct, held: du.held, reason }, zone_check: m.zone_check, work_share: ws }, told })
			}

			Err(_) =>
				match refused {
					Ok(r) => Unread(plain(r.error.message))
					Err(_) => if (Str.is_empty(Str.trim(out))) Unread("the health check answered nothing") else Unread("this stride's health check lacks the areas the window reads - update stride")
				}
		}
	}

	# engine text as the window draws it (DbKit.plain)
	plain : Str -> Str
	plain = DbKit.plain

	# Doctor's answer as the window says it: every reason and step in the
	# coach's words beside a coach agent, and each command read plainly as a
	# terminal step without one (core Say.step).
	spoken : Bool, HealthRead -> HealthRead
	spoken = |agent, h|
		match h {
			Read(d) => {
				s = |t| Say.step(agent, t)
				item = |i| { ..i, value: s(i.value), evidence: s(i.evidence), next: s(i.next) }
				m = d.markers
				Read({ ..d, verdict: s(d.verdict), areas: List.map(d.areas, |a| { ..a, summary: s(a.summary), items: List.map(a.items, item) }), markers: { ..m, efficiency: { ..m.efficiency, reason: s(m.efficiency.reason) }, durability: { ..m.durability, reason: s(m.durability.reason) }, work_share: { ..m.work_share, reason: s(m.work_share.reason), next: s(m.work_share.next) } } })
			}

			_ => h
		}

	# whether doctor found anything to check: some area's verdict other than
	# sound, which lights the health tab's gold dot
	health_flagged : HealthRead -> Bool
	health_flagged = |h|
		match h {
			Read(d) => List.any(d.areas, |a| a.state != "sound")
			_ => Bool.False
		}

	# doctor's answer is read whole, whatever else the envelope holds: a
	# threshold's reason and what sets it arrive with their commands
	# still marked, and the zone check's numbers with their flags
	expect {
		doc = "{\"schema_version\":\"4\",\"data\":{\"activities\":3,\"scored_by\":[{\"model\":\"hr\",\"n\":1}],\"areas\":[{\"area\":\"DATA\",\"items\":[],\"summary\":\"3 activities, each dated and scored\",\"state\":\"sound\"},{\"area\":\"THRESHOLDS\",\"items\":[{\"evidence\":\"one running session in 60 days holds a 20-minute best\",\"label\":\"running\",\"next\":\"a second session sets it; `stride mark <id> 5k` marks one\",\"reason_code\":\"one_best\",\"value\":\"no pace\"}],\"summary\":\"0 of 1 set; none yet for running\",\"state\":\"check\"}],\"markers\":{\"durability\":{\"date\":\"\",\"drift_pct\":0,\"held\":false,\"known\":false,\"moving_time\":0,\"name\":\"\",\"sport\":\"\"},\"efficiency\":{\"delta_pct\":6.4,\"early\":1.2,\"early_sessions\":3,\"known\":true,\"late\":1.3,\"late_sessions\":4,\"lens\":\"power\",\"name\":\"indoor cycling\",\"setting\":\"indoor\",\"since\":\"2026-09-14\",\"sport\":\"VirtualRide\"},\"zone_check\":{\"age\":0,\"age_known\":false,\"basis\":\"setting\",\"finding\":\"fits\",\"implied_max\":189,\"known\":true,\"recorded_known\":true,\"recorded_max\":181,\"sessions_in_z4\":2,\"tanaka_max\":0,\"z4_start\":159}},\"verdict\":\"your data is sound; no threshold is set yet.\"}}"
		match parse_health(doc) {
			Read(d) =>
				List.map(d.areas, |a| a.area) == ["DATA", "THRESHOLDS"]
					and List.map(List.join(List.map(d.areas, |a| a.items)), |i| i.next) == ["a second session sets it; `stride mark <id> 5k` marks one"]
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
		said(parse_health("")) == "the health check answered nothing"
			and said(parse_health("{\"schema_version\":\"4\",\"data\":{\"activities\":3}}")) == "this stride's health check lacks the areas the window reads - update stride"
			and said(parse_health("{\"schema_version\":4,\"error\":{\"code\":\"database_error\",\"message\":\"database is locked\"}}")) == "database is locked"
			and run_why(CommandNotFound) == "stride is not installed where the window looks for it"
			and run_why(Busy) == "the window is running as many programs as it allows"
			and !(health_flagged(parse_health("")))
	}

	# doctor's threshold rows a told effort sets are named by their name and
	# signal; a row a test or the derivation sets is not, and a doctor that
	# predates told efforts, or answers without the rows, names none
	expect {
		of = |rows| "{\"schema_version\":\"4\",\"data\":{\"areas\":[],\"markers\":{\"durability\":{\"drift_pct\":0,\"held\":false,\"known\":false},\"efficiency\":{\"delta_pct\":0,\"known\":false,\"lens\":\"\",\"name\":\"\"},\"zone_check\":{\"known\":false,\"z4_start\":0}}${rows},\"verdict\":\"\"}}"
		told = |h|
			match h {
				Read(d) => d.told
				_ => [{ name: "unread", signal: "" }]
			}
		rows = ",\"thresholds\":[{\"name\":\"cycling\",\"signal\":\"power\",\"source\":\"self_reported\",\"told_effort\":\"20 minutes at 230 W\"},{\"name\":\"running\",\"signal\":\"pace\",\"source\":\"derived\",\"told_effort\":\"\"}]"
		told(parse_health(of(rows))) == [{ name: "cycling", signal: "power" }]
			and told(parse_health(of(""))) == []
			and told(parse_health(of(",\"thresholds\":[{\"name\":\"running\",\"signal\":\"pace\",\"source\":\"test\"}]"))) == []
	}

	# the work share reads with its numbers when doctor measured it, with
	# doctor's reason when it did not, and as not known with no reason from
	# a doctor that predates it
	expect {
		of = |ws| "{\"schema_version\":\"4\",\"data\":{\"areas\":[],\"markers\":{\"durability\":{\"drift_pct\":0,\"held\":false,\"known\":false,\"reason\":\"\"},\"efficiency\":{\"delta_pct\":0,\"known\":false,\"lens\":\"\",\"name\":\"\"},\"zone_check\":{\"known\":false,\"z4_start\":0}${ws}},\"verdict\":\"\"}}"
		known = ",\"work_share\":{\"early_longest_s\":282,\"early_pct\":67.2,\"early_sessions\":13,\"known\":true,\"late_longest_s\":278,\"late_pct\":71.1,\"late_sessions\":13,\"name\":\"swimming\",\"setting\":\"\",\"reason\":\"\",\"reason_code\":\"\",\"since\":\"2026-09-16\",\"sport\":\"Swim\",\"verb\":\"swimming\"}"
		absent = ",\"work_share\":{\"early_longest_s\":0,\"early_pct\":0,\"early_sessions\":0,\"known\":false,\"late_longest_s\":0,\"late_pct\":0,\"late_sessions\":0,\"name\":\"\",\"setting\":\"\",\"next\":\"a run, row, swim or ride recorded with its cadence, distance, laps or power measures it\",\"reason\":\"no session in 90 days was read as working and resting with its share told\",\"reason_code\":\"no_sessions\",\"since\":\"\",\"sport\":\"\",\"verb\":\"\"}"
		share = |h|
			match h {
				Read(d) => Ok(d.markers.work_share)
				_ => Err(Unread)
			}
		match (share(parse_health(of(known))), share(parse_health(of(absent))), share(parse_health(of("")))) {
			(Ok(k), Ok(a), Ok(old)) =>
				k.known and k.name == "swimming" and (k.late_pct - 71.1).abs() < 0.001 and (k.early_pct - 67.2).abs() < 0.001 and k.late_longest_s == 278 and k.early_longest_s == 282
					and !(a.known) and a.reason == "no session in 90 days was read as working and resting with its share told" and a.next == "a run, row, swim or ride recorded with its cadence, distance, laps or power measures it" and k.next == ""
					and old == no_work_share
			_ => Bool.False
		}
	}

	# doctor runs exactly, under the two-minute deadline docs/viz.md states
	expect health_command.program == "stride" and health_command.args == ["doctor", "--json"] and health_command.timeout_ms == 120_000

	# engine text reaches the window as the characters it draws
	expect plain("`stride sync` fetches them—nowé 中\n") == "stride sync fetches them—nowé ? "
}
