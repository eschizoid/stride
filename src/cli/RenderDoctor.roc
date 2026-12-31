import Health
import Render
import Scoring
import core.Fmt
import core.Sports

# The human screens of the install's state: `doctor`'s areas, `viz` and
# `viz tick`, and the `config` listing.

RenderDoctor :: [].{

	# ── doctor's areas ──────────────────────────────────────────────────
	# One line per area (its name, its state, what it found), each item under
	# it with its value and evidence and, when something sets or fixes it, an
	# arrow to that; then the one sentence over every area.
	doctor_head : Str, List(Health.Area), Str -> List(Str)
	doctor_head = |date, areas, verdict| {
		cols = item_columns(List.join(List.map(areas, |a| a.items)))
		area_lines = List.map(
			areas,
			|a|
				List.concat(
					[Str.trim_end("${Render.pad_right(a.area, 12)}${Render.pad_right(a.state, 9)}${a.summary}")],
					List.join(List.map(a.items, |i| item_lines(cols, i))),
				),
		)
		List.join([
			["stride doctor - ${date}", ""],
			List.join(List.map_with_index(area_lines, |ls, i| if (i == 0) ls else List.prepend(ls, ""))),
			["", "verdict: ${verdict}", "", "`stride doctor --json` gives the same report to a coach, with a reason code per item."],
		])
	}

	# The widths of the item columns, the same for every area so the evidence
	# stands in one column: each the widest label or value in display width
	# and two spaces, and never under 12 and 16, the widths a short report
	# reads at.
	item_columns : List(Health.Item) -> { label_w : U64, value_w : U64 }
	item_columns = |items| {
		widest = |f| List.fold(items, 0.U64, |acc, i| acc.max(Render.display_width(f(i))))
		{ label_w: (widest(|i| i.label) + 2).max(12), value_w: (widest(|i| i.value) + 2).max(16) }
	}

	# an item's line, its label and value each padded to its column, and the
	# arrow to what sets or fixes it under the evidence
	item_lines : { label_w : U64, value_w : U64 }, Health.Item -> List(Str)
	item_lines = |cols, i| {
		head = Str.trim_end("  ${Render.pad_right(i.label, cols.label_w)}${Render.pad_right(i.value, cols.value_w)}${i.evidence}")
		if (Str.is_empty(i.next)) [head] else [head, "${Str.repeat(" ", 2 + cols.label_w + cols.value_w)}-> ${i.next}"]
	}

	# a session a window request or the window's focus names, by its day and
	# its activity id, each part only when it is set: an id below zero and an
	# empty day both mean the row did not name one
	session_ref : Str, Str, I64 -> Str
	session_ref = |label, day, id| {
		id_part = if (id < 0) "" else "id ${id.to_str()}"
		if (day == "" and id_part == "") ""
		else if (day == "") " ${label} ${id_part}"
		else if (id_part == "") " ${label} ${day}"
		else " ${label} ${day} (${id_part})"
	}

	# `stride viz`'s first two lines: what the window published, and what it
	# shows now
	viz_head : { protocol : I64, published : Str, staleness : I64, fstale : I64 } -> Str
	viz_head = |s| "window protocol ${s.protocol.to_str()}, published ${s.published}; a request expires after ${s.staleness.to_str()}s, the focus after ${s.fstale.to_str()}s"

	# a view id's name in the list the window published, "" when the list
	# names no such view: an id is not a tab's position in the nav, so a
	# reader is handed the name rather than left to map the number
	viz_view_name : List({ id : I64, name : Str }), I64 -> Str
	viz_view_name = |views, id| List.fold(views, "", |found, v| if (v.id == id) v.name else found)

	viz_focus_line : { present : Bool, live : Bool, view : I64, view_name : Str, trace_day : Str, trace_id : I64, age_seconds : I64 } -> Str
	viz_focus_line = |f|
		if (!f.present) "focus: none - the window is not open"
		else {
			trace = Str.trim_start(session_ref("trace", f.trace_day, f.trace_id))
			view = if (Str.is_empty(f.view_name)) "view ${f.view.to_str()}" else "view ${f.view.to_str()} (${f.view_name})"
			parts = List.keep_if([view, trace, "${f.age_seconds.to_str()}s ago"], |p| p != "")
			"focus: ${if (f.live) "live" else "stale"} - ${Str.join_with(parts, ", ")}"
		}

	# a focus write the window could not make, printed under the focus line
	# only while it is current: the row above names the last screen a write
	# landed for, which the athlete may have left
	viz_write_error_line : { error : Str, at : Str } -> Str
	viz_write_error_line = |w| "focus write failed at ${w.at}: ${w.error} - the focus above may be behind the window"

	# the window's update under its focus: what its sync is doing, the new
	# activities a finished run brought, and the last sync on record
	viz_sync_line : { state : Str, new : I64, last_sync : Str } -> Str
	viz_sync_line = |s| {
		count = if (s.state == "synced" and s.new > 0) " (${s.new.to_str()} new)" else ""
		last = if (s.last_sync == "") "never synced" else "last sync ${s.last_sync}"
		"sync: ${s.state}${count} - ${last}"
	}

	# the config keys this database has set, never their values: each key a
	# person sets stands unmarked, every other names who owns it, a secret
	# says so, and the last line names the command that reads a value
	config_screen : List({ key : Str, status : Str, redacted : Bool }) -> Str
	config_screen = |keys|
		if List.is_empty(keys) {
			"no config set — `stride config set <key> <value>`"
		} else {
			lines = List.map(
				keys,
				|e| {
					owner =
						if (e.status == "settable") ""
						else if (e.status == "managed") "set by stride"
						else if (e.status == "derived") "derived from your power history"
						else "unrecognised, stride does not read it"
					marks = List.keep_if([if (e.redacted) "secret" else "", owner], |m| m != "")
					if (List.is_empty(marks)) e.key else "${e.key}  (${Str.join_with(marks, "; ")})"
				},
			)
			Str.join_with(List.append(lines, "values are not listed — `stride config get <key>` reads one"), "\n")
		}

	# what one headless tick did with the request it took
	tick_line : { id : I64, status : Str, view : I64, range : I64, trace_day : Str, trace_id : I64, ghost_day : Str, ghost_id : I64 } -> Str
	tick_line = |t| {
		parts = List.keep_if(
			[
				if (t.view < 0) "" else "view ${t.view.to_str()}",
				if (t.range < 0) "" else "range ${t.range.to_str()}",
				Str.trim_start(session_ref("trace", t.trace_day, t.trace_id)),
				Str.trim_start(session_ref("ghost", t.ghost_day, t.ghost_id)),
			],
			|p| p != "",
		)
		"tick: request ${t.id.to_str()} ${t.status}${if (List.is_empty(parts)) "" else " (${Str.join_with(parts, ", ")})"}"
	}

	# `viz show`'s one line: the window's answer when it was waited for, or
	# that the request is written and who will read it
	show_line : { id : I64, status : Str, error : Str, result : Str, waited : Bool, live : Bool, wait_secs : I64, stale_secs : I64 } -> Str
	show_line = |s| {
		req = "request ${s.id.to_str()}"
		if (!s.live) "${req} written; no window is open, so it waits up to ${s.stale_secs.to_str()} seconds for one to start"
		else if (!s.waited) "${req} written; the open window reads it at its next poll, and `stride viz` shows its status"
		else if (s.status == "pending" and s.error != "") "${req} still pending after ${s.wait_secs.to_str()} seconds, ${s.error}; send it again if it goes stale"
		else if (s.status == "pending") "${req} still pending after ${s.wait_secs.to_str()} seconds; `stride viz` shows its status"
		else "${req} ${s.status}${if (s.error == "") "" else ": ${s.error}"}${if (s.result == "") "" else " (${s.result})"}"
	}

	# `doctor`'s rung lines: each family scored on power or pace, with each
	# other rung's load as a share of that load on the sessions carrying
	# both, or how many carry both against the fewest a ratio is read from,
	# and a sentence when no ratio can be read at all
	rung_lines : Scoring.RungRatios -> List(Str)
	rung_lines = |r| {
		min = r.min_sessions.to_str()
		name = |rung| if (rung == "heart_rate") "heart rate" else if (rung == "relative_effort") "relative effort" else "rating"
		cell = |x| if (x.known) "${name(x.rung)} ${Render.fmt2(x.ratio)} (${x.sessions.to_str()} sessions)" else "${name(x.rung)} too few (${x.sessions.to_str()} of ${min})"
		family = |f| "    ${Sports.plain_name(f.family)}, ${f.sessions.to_str()} scored on power or pace: ${Str.join_with(List.map(f.rungs, cell), " · ")}"
		head = "  load from each other signal as a share of power or pace, on the sessions that carry both:"
		if List.is_empty(r.families) {
			[head, "    too few sessions carry two signals: none is scored on power or pace, and a ratio is read from ${min} in one sport"]
		} else if r.known {
			List.prepend(List.map(r.families, family), head)
		} else {
			List.join([[head], List.map(r.families, family), ["    too few sessions carry two signals: ${r.two_signal_sessions.to_str()} of the ${r.sessions.to_str()} scored on power or pace carry heart rate, relative effort or a rating, and a ratio is read from ${min} in one sport"]])
		}
	}

	# `doctor`'s coverage lines: of every session and hour, how many are
	# scored, then the hours in each confidence tier that holds any, the
	# estimated ones (in the low tier) and the unscored ones, in all and
	# for each family, the most hours first
	coverage_lines : { total : CoverageTally, families : List({ family : Str, sessions : I64, moving_time : I64, high : Share, medium : Share, low : Share, estimated : Share, unscored : Share }) } -> List(Str)
	coverage_lines = |c| {
		h = |s| "${Fmt.hours_tenths(s)}h"
		line = |name, t| {
			median = if (t.estimated.sessions > 0) " (your median ${h(t.estimated.moving_time)})" else ""
			tiers = List.keep_oks(
				[{ label: "power or pace", s: t.high, more: "" }, { label: "heart rate or rating", s: t.medium, more: "" }, { label: "estimates", s: t.low, more: median }, { label: "unscored", s: t.unscored, more: "" }],
				|e| if (e.s.sessions > 0) Ok("${e.label} ${h(e.s.moving_time)}${e.more}") else Err({}),
			)
			"    ${name}: ${(t.sessions - t.unscored.sessions).to_str()} of ${t.sessions.to_str()} sessions scored, ${h(t.moving_time - t.unscored.moving_time)} of ${h(t.moving_time)}${if (List.is_empty(tiers)) "" else " · ${Str.join_with(tiers, " · ")}"}"
		}
		head = "  coverage, unscored sessions included:"
		if (c.total.sessions == 0) [head, "    no session yet"]
		else List.join([[head, line("all", c.total)], List.map(c.families, |f| line(if (Str.is_empty(f.family)) "no sport" else Sports.plain_name(f.family), { sessions: f.sessions, moving_time: f.moving_time, high: f.high, medium: f.medium, low: f.low, estimated: f.estimated, unscored: f.unscored }))])
	}

	Share : { sessions : I64, moving_time : I64 }

	CoverageTally : { sessions : I64, moving_time : I64, high : Share, medium : Share, low : Share, estimated : Share, unscored : Share }

	# `doctor`'s ride lines, its FTP and its critical power, for an athlete
	# with a cycling session on record (`ride_cp.sessions`); an athlete who
	# never rides gets neither, since a ride's FTP and fit say nothing of her
	ride_lines : I64, Str, Str -> List(Str)
	ride_lines = |rides, ftp, cp| if (rides > 0) [ftp, cp] else []

	expect ride_lines(0, "  ride FTP: none today", "  ride critical power: none") == [] and ride_lines(4, "  ride FTP: none today", "  ride critical power: none") == ["  ride FTP: none today", "  ride critical power: none"]

	# `doctor`'s units line: the system human screens read in, what decided it,
	# why the default holds when nothing did, and a stored value it could not read
	units_doctor_line : Str, Str, Str, Str -> Str
	units_doctor_line = |units, source, reason, unread| {
		main =
			match source {
				"config" => "${units}, as configured"
				"inferred_from_weights" => "${units}, inferred from the logged lifting weights — `stride config set units` pins it"
				_ =>
					if reason == "undecided" {
						"${units}, the default: no units set, and the logged lifting weights are too few or too mixed to show which unit they were entered in — `stride config set units` sets it"
					} else {
						"${units}, the default: no units set, and no lifting weights logged to infer from — `stride config set units` sets it"
					}
			}
		if (unread == "") main else "${main}; the stored units value '${unread}' is neither metric nor imperial, so it is read as unset"
	}
}

expect Str.starts_with(RenderDoctor.units_doctor_line("imperial", "inferred_from_weights", "", ""), "imperial, inferred from the logged lifting weights") and RenderDoctor.units_doctor_line("metric", "config", "", "") == "metric, as configured"
# each default says its own reason: nothing logged, or weights that settle nothing
expect Str.contains(RenderDoctor.units_doctor_line("metric", "default", "no_weights", ""), "no lifting weights logged") and Str.contains(RenderDoctor.units_doctor_line("metric", "default", "undecided", ""), "too few or too mixed")
expect Str.ends_with(RenderDoctor.units_doctor_line("metric", "default", "no_weights", "imperal"), "the stored units value 'imperal' is neither metric nor imperial, so it is read as unset")

# the config listing names who owns each key and never shows a value, a
# secret included, and says which command reads one
expect {
	s = RenderDoctor.config_screen([{ key: "ftp_ride", status: "derived", redacted: Bool.False }, { key: "strava_access_token", status: "managed", redacted: Bool.True }, { key: "timezone", status: "settable", redacted: Bool.False }, { key: "timezon", status: "unrecognised", redacted: Bool.False }])
	s == "ftp_ride  (derived from your power history)\nstrava_access_token  (secret; set by stride)\ntimezone\ntimezon  (unrecognised, stride does not read it)\nvalues are not listed — `stride config get <key>` reads one"
}
expect RenderDoctor.config_screen([]) == "no config set — `stride config set <key> <value>`"

# the window's lines name a session only by what the row set, never by a
# sentinel id
expect RenderDoctor.viz_focus_line({ present: Bool.True, live: Bool.True, view: 6, view_name: "zones", trace_day: "", trace_id: -1, age_seconds: 24 }) == "focus: live - view 6 (zones), 24s ago"
expect RenderDoctor.viz_focus_line({ present: Bool.True, live: Bool.False, view: 2, view_name: "", trace_day: "2026-11-25", trace_id: 211, age_seconds: 95 }) == "focus: stale - view 2, trace 2026-11-25 (id 211), 95s ago"
expect RenderDoctor.viz_focus_line({ present: Bool.False, live: Bool.False, view: -1, view_name: "", trace_day: "", trace_id: -1, age_seconds: -1 }) == "focus: none - the window is not open"
# a failed focus write is named with its time and words, and with what it
# means for the line above
expect RenderDoctor.viz_write_error_line({ error: "database is locked", at: "2026-12-09 10:00:00" }) == "focus write failed at 2026-12-09 10:00:00: database is locked - the focus above may be behind the window"
# a view is named by the id the window published it under, never by its
# place in the list, and an id the list lacks has no name
expect {
	views = [{ id: 0, name: "form-board" }, { id: 4, name: "plan" }, { id: 6, name: "zones" }]
	RenderDoctor.viz_view_name(views, 6) == "zones" and RenderDoctor.viz_view_name(views, 4) == "plan" and RenderDoctor.viz_view_name(views, 2) == "" and RenderDoctor.viz_view_name(views, -1) == "" and RenderDoctor.viz_view_name([], 0) == ""
}
expect RenderDoctor.viz_sync_line({ state: "synced", new: 2, last_sync: "2026-12-03T09:00:00Z" }) == "sync: synced (2 new) - last sync 2026-12-03T09:00:00Z" and RenderDoctor.viz_sync_line({ state: "none", new: 0, last_sync: "" }) == "sync: none - never synced" and RenderDoctor.viz_sync_line({ state: "running", new: 0, last_sync: "2026-12-03T09:00:00Z" }) == "sync: running - last sync 2026-12-03T09:00:00Z"
expect RenderDoctor.tick_line({ id: 7, status: "applied", view: 2, range: -1, trace_day: "2026-11-25", trace_id: -1, ghost_day: "", ghost_id: -1 }) == "tick: request 7 applied (view 2, trace 2026-11-25)"
expect RenderDoctor.tick_line({ id: 8, status: "superseded", view: -1, range: -1, trace_day: "", trace_id: -1, ghost_day: "", ghost_id: -1 }) == "tick: request 8 superseded"
# viz show names the window's answer, its refusals and file, or why there is none yet
expect {
	base = { id: 4, status: "pending", error: "", result: "", waited: Bool.False, live: Bool.True, wait_secs: 10, stale_secs: 600 }
	RenderDoctor.show_line({ ..base, live: Bool.False }) == "request 4 written; no window is open, so it waits up to 600 seconds for one to start"
		and RenderDoctor.show_line(base) == "request 4 written; the open window reads it at its next poll, and `stride viz` shows its status"
		and RenderDoctor.show_line({ ..base, waited: Bool.True }) == "request 4 still pending after 10 seconds; `stride viz` shows its status"
		and RenderDoctor.show_line({ ..base, waited: Bool.True, error: "held while the athlete types in a settings value; it applies when they stop" }) == "request 4 still pending after 10 seconds, held while the athlete types in a settings value; it applies when they stop; send it again if it goes stale"
		and RenderDoctor.show_line({ ..base, waited: Bool.True, status: "applied" }) == "request 4 applied"
		and RenderDoctor.show_line({ ..base, waited: Bool.True, status: "applied_partial", error: "trace_id 9 not in the picker" }) == "request 4 applied_partial: trace_id 9 not in the picker"
		and RenderDoctor.show_line({ ..base, waited: Bool.True, status: "applied", result: "/tmp/captures/power.png" }) == "request 4 applied (/tmp/captures/power.png)"
}
expect RenderDoctor.viz_head({ protocol: 1, published: "2026-11-26 19:45:05", staleness: 600, fstale: 90 }) == "window protocol 1, published 2026-11-26 19:45:05; a request expires after 600s, the focus after 90s"

# the rung lines read each family's ratios to two places with their session
# counts, a rung under the minimum as too few, and say when no ratio can be
# read: no session scored on power or pace, or none with two signals enough
expect {
	hr = { rung: "heart_rate", sessions: 58, known: Bool.True, ratio: 1.2249, load: 1224.9, reference_load: 1000.0, reason_code: "" }
	rated = { rung: "rating", sessions: 4, known: Bool.False, ratio: 0.0, load: 0.0, reference_load: 0.0, reason_code: "too_few_sessions" }
	lines = RenderDoctor.rung_lines({ min_sessions: 10, sessions: 60, two_signal_sessions: 58, known: Bool.True, families: [{ family: "Ride", sessions: 60, rungs: [hr, rated] }] })
	lines == ["  load from each other signal as a share of power or pace, on the sessions that carry both:", "    cycling, 60 scored on power or pace: heart rate 1.22 (58 sessions) · rating too few (4 of 10)"]
}
expect RenderDoctor.rung_lines({ min_sessions: 10, sessions: 0, two_signal_sessions: 0, known: Bool.False, families: [] }) == ["  load from each other signal as a share of power or pace, on the sessions that carry both:", "    too few sessions carry two signals: none is scored on power or pace, and a ratio is read from 10 in one sport"]
expect {
	few = { rung: "heart_rate", sessions: 3, known: Bool.False, ratio: 0.0, load: 0.0, reference_load: 0.0, reason_code: "too_few_sessions" }
	lines = RenderDoctor.rung_lines({ min_sessions: 10, sessions: 5, two_signal_sessions: 3, known: Bool.False, families: [{ family: "Run", sessions: 5, rungs: [few] }] })
	List.last(lines) == Ok("    too few sessions carry two signals: 3 of the 5 scored on power or pace carry heart rate, relative effort or a rating, and a ratio is read from 10 in one sport")
}

# the coverage lines count every session and hour, the unscored ones
# included, in all and for each family, and name only the tiers that hold
# a session, the estimated hours inside the low tier's
expect {
	sh = |sessions, hours| { sessions, moving_time: hours * 3600 }
	none = sh(0, 0)
	walk = { family: "Walk", sessions: 9, moving_time: 12 * 3600, high: none, medium: sh(1, 1), low: sh(2, 2), estimated: sh(2, 2), unscored: sh(6, 9) }
	ride = { family: "Ride", sessions: 4, moving_time: 4 * 3600, high: sh(4, 4), medium: none, low: none, estimated: none, unscored: none }
	total = { sessions: 13, moving_time: 16 * 3600, high: sh(4, 4), medium: sh(1, 1), low: sh(2, 2), estimated: sh(2, 2), unscored: sh(6, 9) }
	RenderDoctor.coverage_lines({ total, families: [walk, ride] }) == [
		"  coverage, unscored sessions included:",
		"    all: 7 of 13 sessions scored, 7.0h of 16.0h · power or pace 4.0h · heart rate or rating 1.0h · estimates 2.0h (your median 2.0h) · unscored 9.0h",
		"    walking: 3 of 9 sessions scored, 3.0h of 12.0h · heart rate or rating 1.0h · estimates 2.0h (your median 2.0h) · unscored 9.0h",
		"    cycling: 4 of 4 sessions scored, 4.0h of 4.0h · power or pace 4.0h",
	]
}
expect RenderDoctor.coverage_lines({ total: { sessions: 0, moving_time: 0, high: { sessions: 0, moving_time: 0 }, medium: { sessions: 0, moving_time: 0 }, low: { sessions: 0, moving_time: 0 }, estimated: { sessions: 0, moving_time: 0 }, unscored: { sessions: 0, moving_time: 0 } }, families: [] }) == ["  coverage, unscored sessions included:", "    no session yet"]

# No item's label or value runs into the column after it: every label and
# value stands two spaces or more from what follows, and every area's
# evidence and arrow start in one column, with values as long as a
# history's unscored hours and labels as long as "unscored swims"
expect {
	it = |label, value, evidence, next| { label, value, evidence, next, reason_code: "" }
	areas = [
		{ area: "DATA", state: "check", summary: "833 activities, 1 thing to check", items: [it("lifting", "3 without sets", "recent strength sessions with no sets", "paste the share summary")] },
		{ area: "SCORING", state: "check", summary: "82 of 194 sessions scored (118.0 of 301.2 h), mostly on heart rate", items: [it("unscored", "112 sessions, 183.2 h", "walking, strength, hiking and sail with no signal", "a rating scores one"), it("unscored swims", "29 swims, 29.0 h", "pace with no threshold pace", ""), it("estimated", "5 sessions, 7.2 h", "cycling and workout at your median", "a rating"), it("ratings", "52 unrated", "26 scored on heart rate alone", "")] },
		{ area: "ZONES", state: "sound", summary: "set by hand", items: [it("zone check", "194 bpm", "your highest recorded is 194 bpm", "")] },
	]
	items = List.join(List.map(areas, |a| a.items))
	lines = RenderDoctor.doctor_head("2026-12-19", areas, "usable")
	heads = List.keep_if(lines, |l| List.any(items, |i| Str.starts_with(l, "  ${i.label} ") and Str.ends_with(l, i.evidence)))
	List.len(heads) == List.len(items)
		and List.all(items, |i| List.any(heads, |l| l == "  ${Render.pad_right(i.label, 16)}${Render.pad_right(i.value, 23)}${i.evidence}"))
		and List.all(List.keep_if(lines, |l| Str.contains(l, "-> ")), |l| Str.starts_with(l, "${Str.repeat(" ", 41)}-> "))
		and RenderDoctor.item_columns(items) == { label_w: 16, value_w: 23 }
		and RenderDoctor.item_columns([it("cycling", "FTP 235 W", "", "")]) == { label_w: 12, value_w: 16 }
}
