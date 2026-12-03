import rr.Cmd
import core.Bus
import Db

Sync :: [].{
	# ── the window's update: one run of `stride sync` ───────────────────────
	# The window brings the athlete's Strava data up to date by running the
	# engine's own sync, the same command a terminal runs, and reads its JSON
	# answer. It runs once on opening when the last sync is over an hour old,
	# and again whenever U is pressed; one run at a time. Everything here is
	# pure: main.roc spawns the run and folds its answer in, Chrome draws the
	# chip this module words.

	# A sync lists every page of the activity list and then fetches streams,
	# descriptions and routes until Strava's read window is spent, so a run
	# of several minutes is ordinary. The host kills a child at its deadline,
	# and half an hour is past any run the read limits allow.
	timeout_ms : U64
	timeout_ms = 30 * 60 * 1000

	# the command line, exactly: the engine on PATH, its JSON answer, the
	# deadline above
	command : Cmd
	command = Cmd.new("stride").with_args(["sync", "--json"]).with_timeout_ms(timeout_ms)

	# how old the last sync may be when the window opens before it runs one
	stale_secs : I64
	stale_secs = 60 * 60

	# how long a run that brought new activities keeps its chip teal: a
	# minute of the window's ticks, sixty to the second
	fresh_ticks : U64
	fresh_ticks = 60 * 60

	# why a run ended short of a clean finish: Strava's 15-minute read
	# limit, its daily one, no Strava login, another sync holding the
	# database, or anything else in a few plain words
	Why : [Limit, DailyLimit, NoAuth, Held(Str), Other(Str)]

	# Nothing run since the window opened; a run in flight since a tick; a
	# finished run, at a tick, with the new activities it brought; or a run
	# that ended on one of the reasons above.
	State : [Idle, Running({ since : U64 }), Synced({ at : U64, new : I64 }), Stopped({ at : U64, why : Why })]

	# What one run's answer says: the new activities, whether anything the
	# views read changed (so the window reloads), and how it ended.
	Outcome : { new : I64, changed : Bool, end : [Done, Ended(Why)] }

	running : State -> Bool
	running = |s|
		match s {
			Running(_) => Bool.True
			_ => Bool.False
		}

	# whether a window that has just landed its first load runs a sync: only
	# when it knows the last one and that one is over an hour old. A database
	# never synced (no last sync on record) is a first run or an import, and
	# the chip says so rather than asking Strava unprompted.
	due_on_open : I64, I64 -> Bool
	due_on_open = |last, now| last >= 0 and now - last > stale_secs

	# whether this frame starts a run: asked for (U, or the opening check),
	# a database to sync into, and none already running
	starts : State, Bool, Bool -> Bool
	starts = |s, asked, has_dir| asked and has_dir and !(running(s))

	# the state a run's answer leaves
	finish : Outcome, U64 -> State
	finish = |o, tick|
		match o.end {
			Done => Synced({ at: tick, new: o.new })
			Ended(why) => Stopped({ at: tick, why })
		}

	# ── reading the answer ──────────────────────────────────────────────────
	# The engine's envelope: `{"schema_version":3,"data":{...}}` on success,
	# `{"schema_version":3,"error":{"code":...,"message":...}}` on failure.
	# The sync payload's own weather block carries an `error` string, so the
	# failure shape is told apart by `"error":{`, an object, never by the key.
	# A success can still end short: its `stopped` names Strava's limits, and
	# what was stored before the stop is real, so it reloads like any other.
	envelope : Str -> Outcome
	envelope = |out|
		if Str.contains(out, "\"error\":{") {
			{ new: 0, changed: Bool.False, end: Ended(failure(Db.json_string(out, "code"), Db.json_string(out, "message"))) }
		} else if Str.contains(out, "\"data\":{") and Str.contains(out, "\"stopped\":\"") {
			count = |key| (I64.from_str(Db.json_number(out, key))) ?? 0
			moved = List.any(["new_activities", "pruned", "streams_fetched", "notes_fetched", "routes_fetched", "computed"], |k| count(k) > 0)
			{ new: count("new_activities"), changed: moved, end: stop(Db.json_string(out, "stopped")) }
		} else {
			{ new: 0, changed: Bool.False, end: Ended(Other("stride gave no answer")) }
		}

	# how a run that answered with a payload ended
	stop : Str -> [Done, Ended(Why)]
	stop = |token|
		if (token == "complete") Done
		else if (token == "rate_limited" or token == "budget_reached" or token == "list_rate_limited") Ended(Limit)
		else if (token == "daily_cap_reached" or token == "list_daily_cap_reached") Ended(DailyLimit)
		else Ended(Other("sync stopped: ${plain(token)}"))

	# An error envelope's code and message, as the chip says them. Another
	# sync running on the database answers sync_running, its message ending
	# on the local time its hold clears by, which the chip carries; a sync
	# that lost its hold to another answers sync_lock_lost; one that held a
	# write past SQLite's busy wait answers a database_error naming SQLite's
	# Busy or Locked. All three read as already syncing. A failure with no
	# fixed words is said in the message's opening clause.
	failure : Str, Str -> Why
	failure = |code, message|
		if (code == "not_authenticated") NoAuth
		else if (code == "rate_limited") Limit
		else if (code == "sync_running") Held(clears_of(message))
		else if (code == "sync_lock_lost") Held("")
		else if (code == "database_error" and (Str.contains(message, "(Busy)") or Str.contains(message, "(Locked)") or Str.contains(message, "locked"))) Held("")
		else if (code == "network_unreachable") Other("no network, try later")
		else if (code == "missing_client_creds") Other("run stride setup in Terminal")
		else if (code == "strava_error") Other("Strava error, try later")
		else Other(plain(message))

	# the time a sync_running message says the hold clears by: the clock
	# time after "clears by ", without the date a later day adds, or "" when
	# the message names none
	clears_of : Str -> Str
	clears_of = |message|
		match Str.split_first(message, "clears by ") {
			Ok({ before: _, after }) =>
				match Str.split_first(after, " ") {
					Ok({ before: t, after: _ }) => plain(t)
					Err(_) => plain(after)
				}
			Err(_) => ""
		}

	# A message's opening clause in printable ASCII: cut at the first clause
	# break, the dashes and arrows the atlases lack mapped to ASCII and any
	# other byte past it dropped, an escaped quote's backslash dropped, and
	# backticks dropped. Empty when nothing is left, which the chip words as
	# a failure with no reason given.
	plain : Str -> Str
	plain = |message| {
		safe = Db.ascii_safe(message)
		cut = List.fold(
			[" - ", ": ", "; ", ". ", " (", "\\"],
			safe,
			|acc, brk|
				match Str.split_first(acc, brk) {
					Ok({ before, after: _ }) => before
					Err(_) => acc
				},
		)
		kept = List.keep_if(Str.to_utf8(cut), |b| b >= 32 and b < 127 and b != '`')
		Str.trim(Str.from_utf8_lossy(kept))
	}

	# The answer a run that produced no exit status gets: past the deadline,
	# no `stride` to run, the host already running as many programs as it
	# allows, or the host refusing to start one. A run killed at its deadline
	# may have stored activities before it was killed, so it reloads the
	# views as a run that changed them does.
	no_run : [Timeout, NotFound, HostBusy, Refused] -> Outcome
	no_run = |why|
		match why {
			Timeout => { new: 0, changed: Bool.True, end: Ended(Other("update timed out")) }
			NotFound => { new: 0, changed: Bool.False, end: Ended(Other("stride is not installed")) }
			HostBusy => { new: 0, changed: Bool.False, end: Ended(Other("busy, try again")) }
			Refused => { new: 0, changed: Bool.False, end: Ended(Other("could not start stride")) }
		}

	# ── the chip ────────────────────────────────────────────────────────────
	# Quiet is the grey of a fact at rest, Busy the blue of a run in flight,
	# Fresh the teal of new activities just brought in, Alarm the coral of a
	# run that could not finish.
	Tone : [Quiet, Busy, Fresh, Alarm]

	# The chip's words beside its dot, and what follows the drawn middle dot
	# (`extra`, empty for none). `last` is the last sync on record in seconds
	# since 1970, -1 when there is none; `now` the wall clock; `tick` the
	# window's clock.
	Chip : { text : Str, extra : Str, tone : Tone }

	chip : State, I64, I64, U64 -> Chip
	chip = |s, last, now, tick|
		match s {
			Idle => if (last >= 0) { text: "synced ${ago(now - last)}", extra: "", tone: Quiet } else { text: "not synced yet", extra: "", tone: Quiet }
			Running(_) => { text: "syncing...", extra: "", tone: Busy }
			Synced(d) => {
				when = if (last >= 0) ago(now - last) else "just now"
				extra = if (d.new > 0) "${I64.to_str(d.new)} new" else ""
				tone = if (d.new > 0 and tick - d.at < fresh_ticks) Fresh else Quiet
				{ text: "synced ${when}", extra, tone }
			}
			Stopped(st) =>
				match st.why {
					Limit => { text: "Strava limit, try in ~15 min", extra: "", tone: Alarm }
					DailyLimit => { text: "Strava daily limit, try tomorrow", extra: "", tone: Alarm }
					NoAuth => { text: "run stride auth in Terminal", extra: "", tone: Alarm }
					Held(clears) => { text: if (clears == "") "already syncing" else "already syncing, clears by ${clears}", extra: "", tone: Quiet }
					Other(w) => { text: if (w == "") "sync failed" else w, extra: "", tone: Alarm }
				}
		}

	# a span of seconds in plain words: just now under a minute, then whole
	# minutes, hours and days; a clock that reads the sync as ahead of it is
	# just now too
	ago : I64 -> Str
	ago = |secs|
		if (secs < 60) "just now"
		else if (secs < 3600) "${I64.to_str(secs // 60)} min ago"
		else if (secs < 86400) "${I64.to_str(secs // 3600)} h ago"
		else "${I64.to_str(secs // 86400)} d ago"

	# ── the bus ─────────────────────────────────────────────────────────────
	# the focus row's sync_state, one of core.Bus.sync_states, and its
	# sync_new: the new activities of a finished run, 0 otherwise
	focus_state : State -> Str
	focus_state = |s|
		match s {
			Idle => "idle"
			Running(_) => "running"
			Synced(_) => "synced"
			Stopped(st) =>
				match st.why {
					Limit => "limited"
					DailyLimit => "daily_limited"
					NoAuth => "not_authenticated"
					Held(_) => "already_running"
					Other(_) => "failed"
				}
		}

	focus_new : State -> I64
	focus_new = |s|
		match s {
			Synced(d) => d.new
			_ => 0
		}
}

# the command line is the engine's sync, JSON answer, half an hour's
# deadline
expect Sync.command.program == "stride" and Sync.command.args == ["sync", "--json"] and Sync.command.timeout_ms == 1_800_000

# the opening check runs a sync only on a known last sync over an hour old
expect Sync.due_on_open(1000, 1000 + 3601) and !(Sync.due_on_open(1000, 1000 + 3600)) and !(Sync.due_on_open(1000, 1000 + 60)) and !(Sync.due_on_open(-1, 99999999))

# U, or the opening check, starts a run only when none runs and there is
# a database; a second U while one runs does nothing
expect Sync.starts(Idle, Bool.True, Bool.True) and Sync.starts(Synced({ at: 5, new: 0 }), Bool.True, Bool.True) and Sync.starts(Stopped({ at: 5, why: Held("") }), Bool.True, Bool.True)
expect !(Sync.starts(Running({ since: 3 }), Bool.True, Bool.True)) and !(Sync.starts(Idle, Bool.False, Bool.True)) and !(Sync.starts(Idle, Bool.True, Bool.False))

# every stop token the payload names, and complete
expect Sync.stop("complete") == Done and Sync.stop("rate_limited") == Ended(Limit) and Sync.stop("budget_reached") == Ended(Limit) and Sync.stop("list_rate_limited") == Ended(Limit)
expect Sync.stop("daily_cap_reached") == Ended(DailyLimit) and Sync.stop("list_daily_cap_reached") == Ended(DailyLimit) and Sync.stop("someday_new") == Ended(Other("sync stopped: someday_new"))

# the error codes: a login, a rate limit, a database another sync holds
# (by the engine's own guard or by SQLite's lock), the codes with fixed
# words, and the rest by their message's first clause
expect Sync.failure("not_authenticated", "not connected to Strava yet — run `stride setup`") == NoAuth and Sync.failure("rate_limited", "Strava rate limit reached (HTTP 429)") == Limit
expect Sync.failure("database_error", "the database refused this operation (Busy): database is locked") == Held("") and Sync.failure("sync_running", "another stride sync is running on this database - wait for it to finish") == Held("") and Sync.failure("database_error", "the database refused this operation (Locked): database table is locked") == Held("")
expect Sync.failure("database_error", "the database refused this operation (Full): disk full") == Other("the database refused this operation")
expect Sync.failure("network_unreachable", "x") == Other("no network, try later") and Sync.failure("missing_client_creds", "x") == Other("run stride setup in Terminal") and Sync.failure("strava_error", "x") == Other("Strava error, try later")
expect Sync.failure("internal_error", "unexpected \\\"thing\\\" happened — file an issue") == Other("unexpected")
expect Sync.plain("Strava answered 502 — try later") == "Strava answered 502" and Sync.plain("plain words") == "plain words" and Sync.plain("`stride` said: no") == "stride said" and Sync.plain("caf\u(e9) closed") == "caf closed"

# envelopes as the engine prints them: a clean run with new activities, a
# run with nothing new, a run stopped by each limit, and the error shapes
expect {
	ok = |stopped, new, computed| "{\"schema_version\":3,\"data\":{\"analyzed\":true,\"computed\":${computed},\"new_activities\":${new},\"notes_fetched\":0,\"pruned\":0,\"routes_fetched\":0,\"stopped\":\"${stopped}\",\"streams_fetched\":0,\"weather\":{\"attempted\":false,\"days\":0,\"error\":\"\",\"ok\":false,\"reason\":\"fresh\"}}}"
	err = |code, msg| "{\"schema_version\":3,\"error\":{\"code\":\"${code}\",\"message\":\"${msg}\"}}"
	Sync.envelope(ok("complete", "2", "2")) == { new: 2, changed: Bool.True, end: Done }
		and Sync.envelope(ok("complete", "0", "0")) == { new: 0, changed: Bool.False, end: Done }
		and Sync.envelope(ok("budget_reached", "0", "3")) == { new: 0, changed: Bool.True, end: Ended(Limit) }
		and Sync.envelope(ok("rate_limited", "0", "0")).end == Ended(Limit)
		and Sync.envelope(ok("list_rate_limited", "0", "0")).end == Ended(Limit)
		and Sync.envelope(ok("daily_cap_reached", "0", "0")).end == Ended(DailyLimit)
		and Sync.envelope(ok("list_daily_cap_reached", "1", "1")) == { new: 1, changed: Bool.True, end: Ended(DailyLimit) }
		and Sync.envelope(err("not_authenticated", "not connected")).end == Ended(NoAuth)
		and Sync.envelope(err("rate_limited", "Strava rate limit reached")).end == Ended(Limit)
		and Sync.envelope(err("database_error", "the database refused this operation (Busy): database is locked")).end == Ended(Held(""))
		and Sync.envelope(err("sync_running", "another stride sync is running on this database")).end == Ended(Held(""))
		and Sync.envelope(err("network_unreachable", "could not reach Strava")).end == Ended(Other("no network, try later"))
		and Sync.envelope("") == { new: 0, changed: Bool.False, end: Ended(Other("stride gave no answer")) }
		and Sync.envelope("Segmentation fault").end == Ended(Other("stride gave no answer"))
}

# relative ages in plain words
expect Sync.ago(0) == "just now" and Sync.ago(59) == "just now" and Sync.ago(-30) == "just now" and Sync.ago(60) == "1 min ago" and Sync.ago(3599) == "59 min ago"
expect Sync.ago(3600) == "1 h ago" and Sync.ago(2 * 3600 + 5) == "2 h ago" and Sync.ago(86399) == "23 h ago" and Sync.ago(86400) == "1 d ago" and Sync.ago(9 * 86400) == "9 d ago"

# every chip state's words and tone
expect {
	now = 1_000_000
	Sync.chip(Idle, now - 7200, now, 0) == { text: "synced 2 h ago", extra: "", tone: Quiet }
		and Sync.chip(Idle, -1, now, 0) == { text: "not synced yet", extra: "", tone: Quiet }
		and Sync.chip(Running({ since: 4 }), now - 7200, now, 9) == { text: "syncing...", extra: "", tone: Busy }
		and Sync.chip(Synced({ at: 100, new: 2 }), now, now, 100) == { text: "synced just now", extra: "2 new", tone: Fresh }
		and Sync.chip(Synced({ at: 100, new: 0 }), now, now, 100) == { text: "synced just now", extra: "", tone: Quiet }
		and Sync.chip(Stopped({ at: 1, why: Limit }), now, now, 2) == { text: "Strava limit, try in ~15 min", extra: "", tone: Alarm }
		and Sync.chip(Stopped({ at: 1, why: DailyLimit }), now, now, 2) == { text: "Strava daily limit, try tomorrow", extra: "", tone: Alarm }
		and Sync.chip(Stopped({ at: 1, why: NoAuth }), now, now, 2) == { text: "run stride auth in Terminal", extra: "", tone: Alarm }
		and Sync.chip(Stopped({ at: 1, why: Held("") }), now, now, 2) == { text: "already syncing", extra: "", tone: Quiet }
		and Sync.chip(Stopped({ at: 1, why: Other("no network, try later") }), now, now, 2) == { text: "no network, try later", extra: "", tone: Alarm }
		and Sync.chip(Stopped({ at: 1, why: Other("") }), now, now, 2) == { text: "sync failed", extra: "", tone: Alarm }
}

# new activities keep the chip teal for a minute after the run lands, then
# grey, the count still beside the age
expect {
	s = Synced({ at: 500, new: 3 })
	(Sync.chip(s, 0, 30, 500 + Sync.fresh_ticks - 1)).tone == Fresh and Sync.chip(s, 0, 90, 500 + Sync.fresh_ticks) == { text: "synced 1 min ago", extra: "3 new", tone: Quiet } and Sync.fresh_ticks == 60 * 60
}

# a run's answer leaves the state its end names
expect Sync.finish({ new: 2, changed: Bool.True, end: Done }, 7) == Synced({ at: 7, new: 2 }) and Sync.finish({ new: 0, changed: Bool.False, end: Ended(Held("")) }, 7) == Stopped({ at: 7, why: Held("") })

# a run with no exit status says why in words
expect Sync.no_run(Timeout) == { new: 0, changed: Bool.True, end: Ended(Other("update timed out")) } and (Sync.no_run(HostBusy)) == { new: 0, changed: Bool.False, end: Ended(Other("busy, try again")) } and (Sync.no_run(NotFound)).end == Ended(Other("stride is not installed")) and (Sync.no_run(Refused)).end == Ended(Other("could not start stride"))

# the focus row's words are the bus vocabulary, one per state
expect {
	states = [Idle, Running({ since: 1 }), Synced({ at: 1, new: 4 }), Stopped({ at: 1, why: Limit }), Stopped({ at: 1, why: DailyLimit }), Stopped({ at: 1, why: NoAuth }), Stopped({ at: 1, why: Held("") }), Stopped({ at: 1, why: Other("x") })]
	List.map(states, Sync.focus_state) == Bus.sync_states and List.map(states, Sync.focus_new) == [0, 0, 4, 0, 0, 0, 0, 0]
}

# a sync holding the database is said with the time its hold clears by,
# its date dropped on a later day, and a lost hold reads as already
# syncing too
expect Sync.failure("sync_running", "a sync started at 14:02 is still running, or stopped without finishing; it clears by 14:15") == Held("14:15")
	and Sync.clears_of("a sync started at 23:58 is still running, or stopped without finishing; it clears by 00:10 on 2026-12-04") == "00:10"
	and Sync.clears_of("another sync is running") == ""
	and Sync.failure("sync_lock_lost", "this sync went quiet") == Held("")
	and Sync.chip(Stopped({ at: 1, why: Held("14:15") }), 0, 0, 2) == { text: "already syncing, clears by 14:15", extra: "", tone: Quiet }
