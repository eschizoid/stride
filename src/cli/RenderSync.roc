import core.Load
import Drain
import Render
import Fitness

# The human lines of `sync` and `analyze`: the narration every long step
# prints on stderr, the note on why a run's drain stopped, sync's one-line
# screen, and the form verdict both commands end on.

RenderSync :: [].{

	# ── narration (ADR 0007, shaped by ADR 0021) ─────────────────────────
	# Every long step is one line on stderr with its label in a fixed column. A
	# step with a count draws the bar; a step without one draws a spinner that
	# advances per unit of work and is replaced by its result when the step
	# ends. Every glyph here is one terminal column wide.
	step_column : U64
	step_column = 20

	# the label padded to the column, keeping one space after a label as long
	# as the column so the content never touches it
	step_label : Str -> Str
	step_label = |label| if (Render.display_width(label) + 1 >= step_column) "${label} " else Render.pad_right(label, step_column)

	# a finished step: its label, then what it did
	step_line : Str, Str -> Str
	step_line = |label, text| "${step_label(label)}${text}"

	# a finished step as a human sees it, redrawn over whatever frame its line
	# held: padded to the widest frame drawn there, the wait's, so no tail of a
	# longer frame is left behind it
	step_result : Str, Str -> Str
	step_result = |label, text| Render.pad_right(step_line(label, text), wait_frame_width)

	# A `\r`-redrawn progress bar for the steps slow enough to look hung. Reuses the
	# table's `█` so the glyph vocabulary stays one thing.
	#
	# CONSTANT WIDTH is the whole trick, not cosmetics: `\r` returns the cursor without
	# clearing the line, so a frame shorter than the one before it leaves the tail of the
	# previous frame on screen ("358/723" redrawn as "9/723" would read "9/7233"). The bar
	# is a fixed cell count and `done` is left-padded to the width of `total`, so every
	# frame of a given run is exactly as wide as the last.
	progress_bar_cells : U64
	progress_bar_cells = 10

	progress_bar : Str, U64, U64 -> Str
	progress_bar = |label, done, total|
		if total == 0 {
			# nothing to divide by, and no honest fraction to show. Same spelling as
			# progress_line's, so a total==0 run reads identically in both modes.
			"${label}…"
		} else {
			capped = if (done > total) total else done
			filled = (capped * progress_bar_cells) // total
			counts = "${Render.pad_left((capped).to_str(), Str.count_utf8_bytes((total).to_str()))}/${(total).to_str()}"
			step_line(label, "[${Str.repeat("█", filled)}${Str.repeat("░", progress_bar_cells - filled)}] ${counts}")
		}

	# machine mode gets the same information with no carriage returns and no padding
	# of the count — a `\r` is garbage in a CI log, and these lines are appended,
	# never redrawn
	progress_line : Str, U64, U64 -> Str
	progress_line = |label, done, total|
		if total == 0 {
			"${label}…"
		} else {
			# clamp exactly as the bar does. The denominator is read once up front and a
			# later pass can re-invalidate rows, so the running count CAN exceed it —
			# without this, machine mode prints an impossible `730/723` while human mode
			# shows a full bar at 723/723.
			capped = if (done > total) total else done
			step_line(label, "${(capped).to_str()}/${(total).to_str()}")
		}

	# the spinner of a step with no count, one frame per unit of work
	spinner : U64 -> Str
	spinner = |tick|
		match tick % 4 {
			0 => "|"
			1 => "/"
			2 => "-"
			_ => "\\"
		}

	spin_frame : Str, U64 -> Str
	spin_frame = |label, tick| step_line(label, spinner(tick))

	# the activity list's result: what it re-listed, and of those what was new
	# or changed. Updated is said only when something was.
	list_result : { checked : U64, new : U64, updated : U64 } -> Str
	list_result = |c| {
		updated = if (c.updated > 0) ", ${(c.updated).to_str()} updated" else ""
		"${(c.checked).to_str()} checked, ${(c.new).to_str()} new${updated}"
	}

	# the time left: m:ss under an hour, hours and minutes past one
	clock_left : I64 -> Str
	clock_left = |secs| {
		s = (secs).max(0)
		if s >= 3600 {
			"${(s // 3600).to_str()} h ${((s % 3600) // 60).to_str()} min"
		} else {
			ss = s % 60
			"${(s // 60).to_str()}:${if (ss < 10) "0" else ""}${(ss).to_str()}"
		}
	}

	# The wait's frame, padded to one width: the time left counts down, and
	# "10:00 left" redrawn as "9:59 left" would otherwise leave a character of
	# the previous frame behind it.
	wait_frame_width : U64
	wait_frame_width = 72

	wait_frame : { daily : Bool, tick : U64, at : Str, left : I64 } -> Str
	wait_frame = |w|
		if w.daily {
			Render.pad_right(step_line("daily allowance", "${spinner(w.tick)} returns ${w.at}, ${clock_left(w.left)} left"), wait_frame_width)
		} else {
			Render.pad_right(step_line("waiting for Strava", "${spinner(w.tick)} next batch at ${w.at}, ${clock_left(w.left)} left"), wait_frame_width)
		}

	# ── drain note, used by sync's human line ────────────────────────────
	# Takes the TAG, not the payload's string, so a new stop reason is a
	# non-exhaustive match HERE and the branch the compiler forces is the branch
	# that runs.
	#
	# Two counts, because a run's stop and its leftovers are different facts. `owed`
	# is everything the run still owes across the streams, notes and routes queues;
	# `streams` is the streams queue alone, which is what a complete run can leave
	# behind as unreadable stream data. `resume` is the local time the run can
	# continue, as Render.local_time writes it.
	drain_note : Drain.StopReason, { streams : I64, owed : I64, resume : Str, again : Bool } -> Str
	drain_note = |stopped, counts| {
		owed = Render.count_noun(counts.owed, "fetch", "fetches")
		# `again`: the run waited for this period and found it spent on arrival,
		# which stride's own reads cannot explain
		match stopped {
			# A stream body that would not decode is skipped WITHOUT storing, and the
			# id stays queued until it has failed Strava.stream_attempt_cap fetches,
			# so a complete run can still owe those. A 404 is NOT this case: it
			# stores a `{}` marker and leaves the queue at once.
			Complete => if (counts.streams == 0) "" else "${I64.to_str(counts.streams)} had unreadable stream data and retry on the next sync"
			BudgetReached =>
				if counts.owed == 0 {
					""
				} else if counts.again {
					"the read window was still full after the wait, so another app on this token may be using it; ${owed} still owed, and the next window opens at ${counts.resume}"
				} else {
					"filled Strava's read window with ${owed} still owed; the next window opens at ${counts.resume}"
				}
			RateLimited =>
				if counts.owed == 0 {
					""
				} else if counts.again {
					"Strava refused reads in a fresh window with ${owed} still owed; the next window opens at ${counts.resume}"
				} else {
					"Strava refused a read with ${owed} still owed; the next window opens at ${counts.resume}"
				}
			# the one stop that speaks on an EMPTY queue: the pre-flight refusal makes
			# no request, so an empty queue says nothing about whether work remains
			DailyCapReached =>
				if counts.again {
					"today's Strava read allowance was still spent after its reset, so another app on this token may be using it; ${owed} still owed, and it returns at ${counts.resume}, midnight UTC"
				} else if counts.owed == 0 {
					"today's Strava read allowance is used up, so nothing was fetched; it returns at ${counts.resume}, midnight UTC"
				} else {
					"today's Strava read allowance is used up with ${owed} still owed; it returns at ${counts.resume}, midnight UTC"
				}
		}
	}

	# sync's human screen: one summary line, then the form verdict, since sync
	# runs analyze to its fixed point. Takes the payload AND the tag it was built
	# from: `p.stopped` is the WIRE string and nothing here reads it, so a new
	# reason is a non-exhaustive match here and in drain_note. `note` carries
	# what the payload does not: the local time the run can continue, how the
	# analysis ended, the verdict line ("" when there is no form yet), and
	# whether the run asked Strava for anything at all.
	#
	# DO NOT, not CANNOT: the signature takes payload and tag independently, so a
	# caller CAN pass a mismatched pair. The producer binds the tag once and
	# derives `stopped:` from that binding.
	SyncNote : { resume : Str, analysis : [Settled, NoZones, Unsettled], verdict : Str, requested : Bool, again : Bool }

	sync_screen : { synced : U64, new_activities : U64, updated_activities : U64, pruned : U64, streams_fetched : I64, streams_skipped : I64, pending_streams : I64, notes_fetched : I64, notes_skipped : I64, pending_notes : I64, routes_fetched : I64, routes_skipped : I64, pending_routes : I64, laps_fetched : I64, laps_skipped : I64, pending_laps : I64, details_fetched : I64, details_skipped : I64, pending_details : I64, stopped : Str, resumable : Bool, resume_at : Str, analyzed : Bool, computed : U64, weather : { attempted : Bool, ok : Bool, reason_code : Str, days : I64, error : Str } }, Drain.SyncStop, SyncNote -> Str
	sync_screen = |p, stop, note| {
		n64 = |n| (n).to_i64_wrap()
		# what landed, in the singular or plural each count needs. New and updated
		# lead: the re-listed count is a function of how often the athlete trains,
		# and the activity list's own narration line already reports it.
		landed = List.join([
			if (p.new_activities > 0) [Render.count_noun(n64(p.new_activities), "new activity", "new activities")] else [],
			if (p.updated_activities > 0) ["${U64.to_str(p.updated_activities)} updated"] else [],
			if (p.pruned > 0) ["${U64.to_str(p.pruned)} removed on Strava"] else [],
			if (p.streams_fetched > 0) ["streams for ${I64.to_str(p.streams_fetched)}"] else [],
			if (p.notes_fetched > 0) [Render.count_noun(p.notes_fetched, "strength description", "strength descriptions")] else [],
			if (p.routes_fetched > 0) ["routes for ${I64.to_str(p.routes_fetched)}"] else [],
			if (p.laps_fetched > 0) ["laps for ${I64.to_str(p.laps_fetched)}"] else [],
			if (p.details_fetched > 0) ["activity details for ${I64.to_str(p.details_fetched)}"] else [],
		])
		# unreadable is not not-yet-fetched, so each says so on its own. A complete
		# run's streams skip is said once, by drain_note's Complete arm.
		unreadable = List.join([
			if (p.streams_skipped > 0 and stop != FromDrain(Complete)) [Str.concat(Render.count_noun(p.streams_skipped, "stream", "streams"), " would not decode")] else [],
			if (p.routes_skipped > 0) [Str.concat(Render.count_noun(p.routes_skipped, "route", "routes"), " would not decode")] else [],
			if (p.laps_skipped > 0) [Str.concat(Render.count_noun(p.laps_skipped, "swim's laps", "swims' laps"), " would not decode")] else [],
		])
		# a run that asked Strava for nothing says so rather than "nothing new",
		# which would claim it looked
		head =
			if !(note.requested) {
				"nothing synced: this run made no request"
			} else if List.is_empty(landed) {
				"synced, nothing new"
			} else {
				"synced ${Str.join_with(landed, ", ")}"
			}
		skips = if (List.is_empty(unreadable)) "" else " (${Str.join_with(unreadable, ", ")})"
		analysis =
			match note.analysis {
				Settled => "; everything analyzed"
				NoZones => "; nothing analyzed until heart-rate zones are set (`stride setup` sets them)"
				Unsettled => "; scoring did not settle, a stride bug that `stride analyze` describes"
			}
		owed = p.pending_streams + p.pending_notes + p.pending_routes + p.pending_laps + p.pending_details
		# WHY it stopped. A refused LIST is matched first and unconditionally: a
		# first sync is refused with the stream queue at its maximum, and the
		# listing, not the drain, is what is incomplete.
		tail =
			match stop {
				# read from `pruned`, not assumed: the early return before the prune is
				# a fact about Strava.sync!, which this function never observes
				ListRateLimited => {
					prune_claim = if (p.pruned == 0) "; nothing was pruned" else ""
					" — the read window was spent before the activity list ended, so it is incomplete${prune_claim}; the next window opens at ${note.resume}"
				}
				ListDailyCapReached => {
					prune_claim = if (p.pruned == 0) "; nothing was pruned" else ""
					" — Strava refused the activity list with today's read allowance used up, so it is incomplete${prune_claim}; it returns at ${note.resume}, midnight UTC"
				}
				FromDrain(r) => {
					said = drain_note(r, { streams: p.pending_streams, owed, resume: note.resume, again: note.again })
					if (Str.is_empty(said)) "" else " — ${said}"
				}
			}
		verdict = if (Str.is_empty(note.verdict)) "" else "\n${note.verdict}"
		"${head}${skips}${analysis}${tail}${verdict}"
	}

	# analyze's and sync's one verdict line, "" while there is no form yet; the
	# full report lives in `stride summary`
	today_verdict : [Some(F64), None], [Known(F64), Unknown] -> Str
	today_verdict = |tsb, delta|
		match tsb {
			Some(t) => "→ today: ${Load.form_now(t)}${Render.form_trend_phrase(t, delta)} — ${Fitness.form_label(t)}"
			None => ""
		}

	# the line an analyze run prints when its guard stopped a rescore that would
	# not settle
	unsettled_note : U64 -> Str
	unsettled_note = |computed| "scoring stopped after ${U64.to_str(computed)} scores without settling: rows kept invalidating each other, which is a stride bug; please report it with `stride doctor --json` at github.com/eschizoid/stride/issues"

	# a sync payload of a complete run that did nothing, and the note of one that
	# analyzed everything with no verdict; the expects widen them field by field
	sync_fixture : { synced : U64, new_activities : U64, updated_activities : U64, pruned : U64, streams_fetched : I64, streams_skipped : I64, pending_streams : I64, notes_fetched : I64, notes_skipped : I64, pending_notes : I64, routes_fetched : I64, routes_skipped : I64, pending_routes : I64, laps_fetched : I64, laps_skipped : I64, pending_laps : I64, details_fetched : I64, details_skipped : I64, pending_details : I64, stopped : Str, resumable : Bool, resume_at : Str, analyzed : Bool, computed : U64, weather : { attempted : Bool, ok : Bool, reason_code : Str, days : I64, error : Str } }
	sync_fixture = { synced: 0, new_activities: 0, updated_activities: 0, pruned: 0, streams_fetched: 0, streams_skipped: 0, pending_streams: 0, notes_fetched: 0, notes_skipped: 0, pending_notes: 0, routes_fetched: 0, routes_skipped: 0, pending_routes: 0, laps_fetched: 0, laps_skipped: 0, pending_laps: 0, details_fetched: 0, details_skipped: 0, pending_details: 0, stopped: "complete", resumable: False, resume_at: "", analyzed: True, computed: 0, weather: { attempted: Bool.False, ok: Bool.False, reason_code: "", days: 0, error: "" } }

	sync_note_fixture : SyncNote
	sync_note_fixture = { resume: "10:45", analysis: Settled, verdict: "", requested: True, again: False }
}

# ── narration: one shape for every step ──
# the label column is fixed, so the ADR's transcripts line up
expect RenderSync.progress_bar("scoring", 0, 10) == "scoring             [░░░░░░░░░░]  0/10"
expect RenderSync.progress_bar("scoring", 5, 10) == "scoring             [█████░░░░░]  5/10"
expect RenderSync.progress_bar("descriptions", 11, 11) == "descriptions        [██████████] 11/11"
expect RenderSync.progress_bar("streams", 1, 1) == "streams             [██████████] 1/1"
# a zero total has no honest fraction to render, and must not divide
expect RenderSync.progress_bar("syncing", 0, 0) == "syncing…"
# ...spelled exactly as the machine-mode line, so the two modes cannot drift apart
expect RenderSync.progress_bar("syncing", 0, 0) == RenderSync.progress_line("syncing", 0, 0)
# done > total would overfill the bar; clamp rather than emit a wider frame
expect RenderSync.progress_bar("x", 99, 10) == "x                   [██████████] 10/10"
# EVERY frame of one run is the same width — `\r` does not clear the line, so a
# shorter frame would leave the previous frame's tail behind it on screen
expect {
	frames = List.map([0, 7, 42, 358, 723], |d| Render.display_width(RenderSync.progress_bar("scoring", d, 723)))
	List.all(frames, |w| w == List.first(frames).ok_or(0))
}
# machine mode: same information, no carriage return and no padding of the count
expect RenderSync.progress_line("scoring", 5, 10) == "scoring             5/10"
expect !(Str.contains(RenderSync.progress_line("scoring", 5, 10), "\r"))
# ...and it clamps like the bar, so neither mode can print an impossible fraction
expect RenderSync.progress_line("scoring", 730, 723) == "scoring             723/723"
# a label as long as the column keeps a space before its content
expect RenderSync.step_line("a label of twenty ch", "x") == "a label of twenty ch x"
expect Render.display_width(RenderSync.step_label("activity list")) == RenderSync.step_column
# the spinner walks four single-width ASCII frames and comes back round
expect List.map([0, 1, 2, 3, 4], RenderSync.spinner) == ["|", "/", "-", "\\", "|"]
expect RenderSync.spin_frame("activity list", 1) == "activity list       /"
# the list's result, as the routine transcript writes it; updated only when some were
expect RenderSync.step_line("activity list", RenderSync.list_result({ checked: 25, new: 1, updated: 0 })) == "activity list       25 checked, 1 new"
expect RenderSync.list_result({ checked: 25, new: 0, updated: 2 }) == "25 checked, 0 new, 2 updated"
# the wait, as the waiting transcript writes it, padded to one width as it counts down
expect Str.trim_end(RenderSync.wait_frame({ daily: False, tick: 1, at: "10:45", left: 252 })) == "waiting for Strava  / next batch at 10:45, 4:12 left"
expect {
	widths = List.map([900, 600, 599, 61, 9, 0], |left| Render.display_width(RenderSync.wait_frame({ daily: False, tick: 0, at: "10:45", left })))
	List.all(widths, |w| w == RenderSync.wait_frame_width)
}
expect RenderSync.clock_left(0) == "0:00" and RenderSync.clock_left(-5) == "0:00" and RenderSync.clock_left(910) == "15:10"

# ── the stream-drain note ───────────────────────────────
# Every arm pinned by full-string equality, and the SCREEN pinned on both inputs it
# forwards — substring or empty-case-only expects pass with every number deleted
# from the format string.
expect RenderSync.drain_note(Complete, { streams: 0, owed: 0, resume: "", again: False }) == ""
# the count outranks the reason: a budget stop that empties every queue is done, as
# `resumable: false` says
expect RenderSync.drain_note(BudgetReached, { streams: 0, owed: 0, resume: "10:45", again: False }) == ""
expect RenderSync.drain_note(RateLimited, { streams: 0, owed: 0, resume: "10:45", again: True }) == ""
# a complete run names only its unreadable streams, and a stop names everything owed
expect RenderSync.drain_note(Complete, { streams: 2, owed: 9, resume: "", again: False }) == "2 had unreadable stream data and retry on the next sync"
expect RenderSync.drain_note(BudgetReached, { streams: 0, owed: 9, resume: "10:45", again: False }) == "filled Strava's read window with 9 fetches still owed; the next window opens at 10:45"
expect RenderSync.drain_note(BudgetReached, { streams: 1, owed: 1, resume: "10:45", again: False }) == "filled Strava's read window with 1 fetch still owed; the next window opens at 10:45"
expect RenderSync.drain_note(RateLimited, { streams: 40, owed: 40, resume: "10:45", again: True }) == "Strava refused reads in a fresh window with 40 fetches still owed; the next window opens at 10:45"
# the day's stop names the local time midnight UTC falls at, on both queue shapes
expect RenderSync.drain_note(DailyCapReached, { streams: 40, owed: 40, resume: "18:00", again: False }) == "today's Strava read allowance is used up with 40 fetches still owed; it returns at 18:00, midnight UTC"
expect RenderSync.drain_note(DailyCapReached, { streams: 0, owed: 0, resume: "18:00", again: False }) == "today's Strava read allowance is used up, so nothing was fetched; it returns at 18:00, midnight UTC"
# no stop sends the athlete away for a vague while: every one names its time
expect {
	notes = [
		RenderSync.drain_note(BudgetReached, { streams: 4, owed: 4, resume: "10:45", again: False }),
		RenderSync.drain_note(RateLimited, { streams: 4, owed: 4, resume: "10:45", again: True }),
		RenderSync.drain_note(DailyCapReached, { streams: 4, owed: 4, resume: "18:00", again: False }),
		RenderSync.drain_note(DailyCapReached, { streams: 0, owed: 0, resume: "18:00", again: False }),
	]
	List.all(notes, |n| !(Str.contains(n, "15 minutes")) and !(Str.contains(n, "tomorrow")) and !(Str.contains(n, "again")))
}

# The wire strings still have to match the producer — drain_note takes a StopReason,
# so the compiler already guarantees every reason has a branch; what no type can
# guarantee is that `stopped_label`'s spellings match schemas/v4/sync.json, a
# document. Hand-typed on purpose: these pin tag -> Roc literal, and the e2e schema
# check pins emitted literal -> schema enum.
expect Drain.stopped_label(Complete) == "complete"
expect Drain.stopped_label(BudgetReached) == "budget_reached"
expect Drain.stopped_label(RateLimited) == "rate_limited"
expect Drain.stopped_label(DailyCapReached) == "daily_cap_reached"
expect Drain.sync_stopped_label(ListRateLimited) == "list_rate_limited"

# No label may appear RAW in the human line. Enumerated by hand: a new SyncStop arm
# forces sync_screen and sync_stopped_label, a new StopReason arm forces
# stopped_label and drain_note, and neither compiler error reaches this list. When
# you add an arm to either type, add it here too. Both `pending` shapes, because the
# tail dispatches on what is owed.
expect {
	stops = [FromDrain(Complete), FromDrain(BudgetReached), FromDrain(RateLimited), FromDrain(DailyCapReached), ListRateLimited, ListDailyCapReached]
	List.all(
		stops,
		|t| {
			lbl = Drain.sync_stopped_label(t)
			row = |pending| { ..RenderSync.sync_fixture, streams_fetched: 2, pending_streams: pending, stopped: lbl, resumable: pending > 0 }
			!(Str.contains(RenderSync.sync_screen(row(9), t, RenderSync.sync_note_fixture), lbl))
				and !(Str.contains(RenderSync.sync_screen(row(0), t, RenderSync.sync_note_fixture), lbl))
		},
	)
}

# ── sync's human screen ─────────────────────────────────────────
# Full-string equality: an e2e `contains` on this line would pass with a number
# deleted from the format string, and these pin each forwarded value.
# the routine transcript of ADR 0021, singular where the count is one
expect
	RenderSync.sync_screen({ ..RenderSync.sync_fixture, synced: 25, new_activities: 1, streams_fetched: 1, notes_fetched: 11 }, FromDrain(Complete), { ..RenderSync.sync_note_fixture, verdict: "→ today: form -1.0 after today's training, down 4.0 from a week ago — balanced" })
		== "synced 1 new activity, streams for 1, 11 strength descriptions; everything analyzed\n→ today: form -1.0 after today's training, down 4.0 from a week ago — balanced"
expect
	RenderSync.sync_screen({ ..RenderSync.sync_fixture, synced: 22, new_activities: 2, updated_activities: 1, streams_fetched: 5, notes_fetched: 1, routes_fetched: 3 }, FromDrain(Complete), RenderSync.sync_note_fixture)
		== "synced 2 new activities, 1 updated, streams for 5, 1 strength description, routes for 3; everything analyzed"
# a sync that brought nothing says so, and still says the history is analyzed
expect RenderSync.sync_screen({ ..RenderSync.sync_fixture, synced: 3 }, FromDrain(Complete), RenderSync.sync_note_fixture) == "synced, nothing new; everything analyzed"
expect RenderSync.sync_screen({ ..RenderSync.sync_fixture, pruned: 2 }, FromDrain(Complete), RenderSync.sync_note_fixture) == "synced 2 removed on Strava; everything analyzed"
# no zones, nothing analyzed, and the command that sets them named
expect RenderSync.sync_screen({ ..RenderSync.sync_fixture, new_activities: 2 }, FromDrain(Complete), { ..RenderSync.sync_note_fixture, analysis: NoZones }) == "synced 2 new activities; nothing analyzed until heart-rate zones are set (`stride setup` sets them)"
expect RenderSync.sync_screen(RenderSync.sync_fixture, FromDrain(Complete), { ..RenderSync.sync_note_fixture, analysis: Unsettled }) == "synced, nothing new; scoring did not settle, a stride bug that `stride analyze` describes"

# A refused LIST says so, about the LIST, with the window's time. `stopped` is built by
# the PRODUCER rather than hand-typed, so a rename on either side fails here.
expect
	RenderSync.sync_screen({ ..RenderSync.sync_fixture, stopped: Drain.sync_stopped_label(ListRateLimited), resumable: True }, ListRateLimited, RenderSync.sync_note_fixture)
		== "synced, nothing new; everything analyzed — the read window was spent before the activity list ended, so it is incomplete; nothing was pruned; the next window opens at 10:45"
# ...and with a FULL queue, the first-run shape, still blaming the list and not the drain
expect
	RenderSync.sync_screen({ ..RenderSync.sync_fixture, synced: 100, new_activities: 100, pending_streams: 100, stopped: Drain.sync_stopped_label(ListRateLimited), resumable: True }, ListRateLimited, RenderSync.sync_note_fixture)
		== "synced 100 new activities; everything analyzed — the read window was spent before the activity list ended, so it is incomplete; nothing was pruned; the next window opens at 10:45"
# the prune claim comes from `pruned`, not from `stopped`
expect
	RenderSync.sync_screen({ ..RenderSync.sync_fixture, pruned: 2, stopped: Drain.sync_stopped_label(ListRateLimited), resumable: True }, ListRateLimited, RenderSync.sync_note_fixture)
		== "synced 2 removed on Strava; everything analyzed — the read window was spent before the activity list ended, so it is incomplete; the next window opens at 10:45"
expect
	RenderSync.sync_screen({ ..RenderSync.sync_fixture, stopped: Drain.sync_stopped_label(ListDailyCapReached), resumable: True }, ListDailyCapReached, { ..RenderSync.sync_note_fixture, resume: "18:00" })
		== "synced, nothing new; everything analyzed — Strava refused the activity list with today's read allowance used up, so it is incomplete; nothing was pruned; it returns at 18:00, midnight UTC"
# a DRAIN refusal gets drain_note's wording, owing every queue
expect
	RenderSync.sync_screen({ ..RenderSync.sync_fixture, synced: 3, streams_fetched: 2, pending_streams: 5, pending_routes: 7, stopped: "rate_limited", resumable: True }, FromDrain(RateLimited), { ..RenderSync.sync_note_fixture, again: True })
		== "synced streams for 2; everything analyzed — Strava refused reads in a fresh window with 12 fetches still owed; the next window opens at 10:45"
# a budget stop states the reason AND the streams that would not decode
expect
	RenderSync.sync_screen({ ..RenderSync.sync_fixture, synced: 9, streams_fetched: 12, streams_skipped: 1, pending_streams: 40, stopped: "budget_reached", resumable: True }, FromDrain(BudgetReached), RenderSync.sync_note_fixture)
		== "synced streams for 12 (1 stream would not decode); everything analyzed — filled Strava's read window with 40 fetches still owed; the next window opens at 10:45"
# a COMPLETE run with skips states the fact once: drain_note owns it there
expect
	RenderSync.sync_screen({ ..RenderSync.sync_fixture, synced: 2, streams_fetched: 1, streams_skipped: 1, pending_streams: 1, resumable: True }, FromDrain(Complete), RenderSync.sync_note_fixture)
		== "synced streams for 1; everything analyzed — 1 had unreadable stream data and retry on the next sync"
# the daily cap reached in the routes drain owes the queued routes, never "nothing was
# fetched" beside the routes it did fetch
expect
	RenderSync.sync_screen({ ..RenderSync.sync_fixture, synced: 3, routes_fetched: 40, pending_routes: 300, stopped: "daily_cap_reached", resumable: True }, FromDrain(DailyCapReached), { ..RenderSync.sync_note_fixture, resume: "18:00" })
		== "synced routes for 40; everything analyzed — today's Strava read allowance is used up with 300 fetches still owed; it returns at 18:00, midnight UTC"
# routes that would not decode are named apart from the routes fetched
expect
	RenderSync.sync_screen({ ..RenderSync.sync_fixture, synced: 3, routes_fetched: 3, routes_skipped: 2, pending_routes: 2, resumable: True }, FromDrain(Complete), RenderSync.sync_note_fixture)
		== "synced routes for 3 (2 routes would not decode); everything analyzed"

# the verdict line analyze and sync both print, and none before there is form
expect RenderSync.today_verdict(Some(-1.2), Known(-4.0)) == "→ today: form -1.2 after today's training, down 4.0 from a week ago — balanced"
# a change of 0.3 is a change: form -1.2 after -1.5 reads up 0.3, never level, and the
# change is the difference of the two printed forms (-1.24 after -1.56 prints -1.2 and
# -1.6, up 0.4), not the raw 0.32
expect RenderSync.today_verdict(Some(-1.2), Known(0.3)) == "→ today: form -1.2 after today's training, up 0.3 from a week ago — balanced"
	and RenderSync.today_verdict(Some(-1.24), Known(0.32)) == "→ today: form -1.2 after today's training, up 0.4 from a week ago — balanced"
expect RenderSync.today_verdict(None, Known(-4.0)) == ""
expect Str.contains(RenderSync.unsettled_note(8064), "8064 scores without settling")

# the waiting transcript of ADR 0021, line by line
expect RenderSync.step_line("activity list", RenderSync.list_result({ checked: 412, new: 412, updated: 0 })) == "activity list       412 checked, 412 new"
expect RenderSync.progress_bar("scoring", 412, 412) == "scoring             [██████████] 412/412"
expect RenderSync.progress_bar("streams", 90, 412) == "streams             [██░░░░░░░░]  90/412"
expect RenderSync.progress_bar("scoring", 90, 90) == "scoring             [██████████] 90/90"

# a finished step redrawn over the wait's frame covers all of it, so the
# frame's "4:12 left" cannot show past the shorter result
expect {
	result = RenderSync.step_result("waiting for Strava", "next batch started at 12:06")
	Render.display_width(result) >= Render.display_width(RenderSync.wait_frame({ daily: False, tick: 0, at: "12:06", left: 899 }))
		and Str.trim_end(result) == "waiting for Strava  next batch started at 12:06"
}
# a run that asked Strava for nothing says so instead of "nothing new"
expect
	RenderSync.sync_screen({ ..RenderSync.sync_fixture, pending_streams: 11, stopped: "daily_cap_reached", resumable: True }, FromDrain(DailyCapReached), { ..RenderSync.sync_note_fixture, resume: "18:00", requested: False })
		== "nothing synced: this run made no request; everything analyzed — today's Strava read allowance is used up with 11 fetches still owed; it returns at 18:00, midnight UTC"

# the wait for the daily allowance names it, with the hours and minutes left
expect Str.trim_end(RenderSync.wait_frame({ daily: True, tick: 2, at: "18:00", left: 27720 })) == "daily allowance     - returns 18:00, 7 h 42 min left"
expect RenderSync.clock_left(3600) == "1 h 0 min" and RenderSync.clock_left(3599) == "59:59"
expect Render.display_width(RenderSync.wait_frame({ daily: True, tick: 0, at: "01:00 on 2026-11-26", left: 86399 })) == RenderSync.wait_frame_width

# a refusal right after a wait names the situation rather than the limit alone
expect RenderSync.drain_note(RateLimited, { streams: 4, owed: 4, resume: "10:45", again: False }) == "Strava refused a read with 4 fetches still owed; the next window opens at 10:45"
expect RenderSync.drain_note(DailyCapReached, { streams: 4, owed: 4, resume: "18:00", again: True }) == "today's Strava read allowance was still spent after its reset, so another app on this token may be using it; 4 fetches still owed, and it returns at 18:00, midnight UTC"
expect RenderSync.drain_note(BudgetReached, { streams: 4, owed: 4, resume: "10:45", again: True }) == "the read window was still full after the wait, so another app on this token may be using it; 4 fetches still owed, and the next window opens at 10:45"

# the daily transcript of ADR 0021, line by line
expect Str.trim_end(RenderSync.wait_frame({ daily: True, tick: 3, at: "18:00", left: 27720 })) == "daily allowance     \\ returns 18:00, 7 h 42 min left"
expect RenderSync.progress_bar("streams", 939, 1412) == "streams             [██████░░░░]  939/1412"
expect RenderSync.progress_bar("scoring", 85, 85) == "scoring             [██████████] 85/85"
