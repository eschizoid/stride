import Db
import Gate
import Notch
import UpdateTrace

# The expects of UpdateTrace that read the gate's fixtures or stand beside them, in a
# module of their own so the window builds without them.
GateUpdateTrace :: [].{}

expect UpdateTrace.id_at([{ id: 7, day: "d", name: "n", sport: "Ride", chan: "w", word: "" }], 0) == 7
expect UpdateTrace.id_at([], 0) == -1

expect {
	m = [
		{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, word: "" },
		{ id: 2, day: "d2", name: "n2", sport: "WeightTraining", chan: Db.hr_chan, word: "" },
		{ id: 3, day: "d3", name: "n3", sport: "Ride", chan: Db.watts_chan, word: "" },
	]
	# a compatible pair survives the re-judgment
	UpdateTrace.ghost_for_sel(m, 0, 2) == 2
		# the solid session moved to the workout: the ride ghost is dismissed
		and UpdateTrace.ghost_for_sel(m, 1, 2) == -1
		# and the reverse pairing dies the same way
		and UpdateTrace.ghost_for_sel(m, 0, 1) == -1
		# no ghost stays no ghost
		and UpdateTrace.ghost_for_sel(m, 0, -1) == -1
		# a ghost ON the selection is a session compared against itself
		and UpdateTrace.ghost_for_sel(m, 2, 2) == -1
		# an out-of-range ghost cannot ride entry_at's self-equal fallback
		and UpdateTrace.ghost_for_sel(m, 0, 99) == -1
		and UpdateTrace.ghost_for_sel([], 5, 3) == -1
}

expect {
	m = [
		{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, word: "" },
		{ id: 2, day: "d2", name: "n2", sport: "Rowing", chan: Db.watts_chan, word: "" },
	]
	# a filter the shown session satisfies survives
	UpdateTrace.sport_for_sel(m, 1, "Rowing") == "Rowing"
		# a directive landed a Ride under a Rowing filter: the filter resets
		and UpdateTrace.sport_for_sel(m, 0, "Rowing") == ""
		# the whole-menu filter admits anything, itself included
		and UpdateTrace.sport_for_sel(m, 0, "") == ""
}

expect {
	# a metered ride, an unmetered ride, another metered ride, a metered row
	m = [
		{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, word: "" },
		{ id: 2, day: "d2", name: "n2", sport: "Ride", chan: Db.hr_chan, word: "" },
		{ id: 3, day: "d3", name: "n3", sport: "Ride", chan: Db.watts_chan, word: "" },
		{ id: 4, day: "d4", name: "n4", sport: "Rowing", chan: Db.watts_chan, word: "" },
	]
	# stepping older from the watts ride at 0 SKIPS the bpm ride at 1
	UpdateTrace.next_ghost(m, 0, 0, Bool.True) == 2
		# ...and stops short of the row at 3: same watts, different sport
		and UpdateTrace.next_ghost(m, 2, 0, Bool.True) == -1
		# the bpm ride's only company is itself
		and UpdateTrace.next_ghost(m, 1, 1, Bool.True) == -1
		# the row matches nothing else in the menu, in either direction
		and UpdateTrace.next_ghost(m, 3, 3, Bool.False) == -1
		# stepping newer from cur=2 with the live session AT 0: its own index is
		# skipped, so the walk ends instead of landing the ghost on the live trace
		and UpdateTrace.next_ghost(m, 2, 0, Bool.False) == -1
		# and the honest newer step, live at 2, finds the ride at 0
		and UpdateTrace.next_ghost(m, 2, 2, Bool.False) == 0
		and UpdateTrace.entry_at(m, 1).chan == Db.hr_chan
		# an out-of-range selection matches no real session
		and UpdateTrace.next_ghost(m, 0, 99, Bool.True) == -1
}

expect {
	UpdateTrace.sport_ok("", "Ride")
		and UpdateTrace.sport_ok("Ride", "Ride")
		and !(UpdateTrace.sport_ok("Ride", "Rowing"))
}

expect {
	# a mixed menu, newest first, as the picker orders it
	m = [{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, word: "" }, { id: 2, day: "d2", name: "n2", sport: "Rowing", chan: Db.watts_chan, word: "" }, { id: 3, day: "d3", name: "n3", sport: "Ride", chan: Db.watts_chan, word: "" }]
	# unfiltered, "older" is simply the next index
	UpdateTrace.next_admitted(m, 0, "", Bool.True) == 1
		# filtered to Ride, the Rowing entry between them is skipped entirely
		and UpdateTrace.next_admitted(m, 0, "Ride", Bool.True) == 2
		# and the same skip walking back toward newer sessions
		and UpdateTrace.next_admitted(m, 2, "Ride", Bool.False) == 0
		# nothing older than the last admitted entry: the selection holds rather
		# than wrapping
		and UpdateTrace.next_admitted(m, 2, "Ride", Bool.True) == 2
		and UpdateTrace.next_admitted(m, 0, "", Bool.False) == 0
}

expect {
	m = [{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, word: "" }, { id: 2, day: "d2", name: "n2", sport: "Rowing", chan: Db.watts_chan, word: "" }, { id: 3, day: "d3", name: "n3", sport: "Ride", chan: Db.watts_chan, word: "" }]
	UpdateTrace.first_admitted(m, "Rowing", 0) == 1
		and UpdateTrace.first_admitted(m, "", 2) == 0
		# a filter the menu cannot satisfy leaves the selection where it was
		and UpdateTrace.first_admitted(m, "Run", 2) == 2
}

expect {
	m = [{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, word: "" }, { id: 2, day: "d2", name: "n2", sport: "Rowing", chan: Db.watts_chan, word: "" }, { id: 3, day: "d3", name: "n3", sport: "Ride", chan: Db.watts_chan, word: "" }]
	UpdateTrace.sport_cycle(m) == ["", "Ride", "Rowing"]
		and UpdateTrace.next_sport(m, "") == "Ride"
		and UpdateTrace.next_sport(m, "Ride") == "Rowing"
		# the cycle closes back to the unfiltered menu
		and UpdateTrace.next_sport(m, "Rowing") == ""
}

expect {
	# an empty menu still cycles, so X on a database with no streams is a
	# no-op rather than a filter nothing can satisfy
	UpdateTrace.sport_cycle([]) == [""]
		and UpdateTrace.next_sport([], "") == ""
}

# two sessions the map opens land in newest-first order whichever opens
# first, the shown session and the ghost keep their sessions, and the cache
# keeps only the entries before the first place a session landed
expect {
	row = |id, day| { id, day, name: "", sport: "Ride", chan: "w", word: "" }
	picker = [row(50, "2026-11-15"), row(40, "2026-11-10"), row(30, "2026-11-10"), row(20, "2026-06-01")]
	entry = { tr: [], hr: [], sg: [], du: 0.0, un: "", sp: [], lp: Db.no_laps, st: { rows: [], pasted: Bool.False }, wb: { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: "" }, cd: Db.no_cad }
	m0 = Gate.empty_model(Gate.default_size)
	base = { ..m0, trace: { ..m0.trace, ids: picker, sel: 3, ghost_sel: 2, cache: List.repeat(entry, 4) } }
	mid = row(35, "2026-11-10")
	old = row(10, "2025-10-10")
	may = row(15, "2026-05-31")
	a = UpdateTrace.with_opened(UpdateTrace.with_opened(UpdateTrace.with_opened(base, old), may), mid)
	b = UpdateTrace.with_opened(UpdateTrace.with_opened(UpdateTrace.with_opened(base, mid), may), old)
	List.map(a.trace.ids, |e| e.id) == [50, 40, 35, 30, 20, 15, 10]
		and List.map(b.trace.ids, |e| e.id) == [50, 40, 35, 30, 20, 15, 10]
		and (List.get(a.trace.ids, a.trace.sel)).map_ok(|e| e.id) == Ok(20) and (List.get(b.trace.ids, b.trace.sel)).map_ok(|e| e.id) == Ok(20)
		and (List.get(a.trace.ids, (I64.to_u64_try(a.trace.ghost_sel)) ?? 0)).map_ok(|e| e.id) == Ok(30) and List.len(UpdateTrace.with_opened(base, old).trace.cache) == 4 and List.len(a.trace.cache) == 2 and List.len(UpdateTrace.with_opened(base, may).trace.ids) == 5 and List.len(UpdateTrace.with_opened(UpdateTrace.with_opened(base, may), may).trace.ids) == 5
		and UpdateTrace.day_key("2026-05-31") < UpdateTrace.day_key("2026-11-10")
}

# a day with two sessions resolves to the newest - index 0 of a
# newest-first picker - not to whichever the fold visited last
expect {
	a = { id: 10, day: "2026-09-26", name: "morning", sport: "Ride", chan: "w", word: "" }
	b = { id: 11, day: "2026-09-26", name: "evening", sport: "Ride", chan: "w", word: "" }
	c = { id: 12, day: "2026-09-27", name: "c", sport: "Ride", chan: "w", word: "" }
	UpdateTrace.sel_for_day([c, b, a], "2026-09-26", 7) == 1
		and UpdateTrace.sel_for_day([c, b, a], "2026-09-27", 7) == 0
		and UpdateTrace.sel_for_day([c, b, a], "2026-01-01", 7) == 7
		and UpdateTrace.sel_for_id([c, b, a], 10, 7) == 2
		and UpdateTrace.sel_for_id([c, b, a], 99, 7) == 7
}

# on a day carrying a rowing session (newer) and a ride (older), a ride on
# screen ghosts the ride, not the newer session of the wrong kind
expect {
	live = { id: 1, day: "d0", name: "live", sport: "Ride", chan: "w", word: "" }
	row = { id: 20, day: "2026-09-26", name: "row", sport: "Rowing", chan: "w", word: "" }
	ride = { id: 21, day: "2026-09-26", name: "ride", sport: "Ride", chan: "w", word: "" }
	UpdateTrace.ghost_for_day([live, row, ride], live, "2026-09-26", -1) == 2
		and UpdateTrace.ghost_for_day([live, row, ride], live, "2026-01-01", -1) == -1
		and UpdateTrace.ghost_for_id([live, row, ride], live, 21, -1) == 2
		# the right id but the wrong kind is no ghost
		and UpdateTrace.ghost_for_id([live, row, ride], live, 20, -1) == -1
}

# no ghost: nothing moves and nothing is cleared
expect UpdateTrace.ghost_after_reread(-1, [], [{ id: 1, day: "d", name: "n", sport: "Ride", chan: "w", word: "" }]) == { sel: -1, keep: Bool.True }

# the ghost's session shifted one slot down behind a newer session: it
# follows, and stays drawn
expect {
	a = { id: 10, day: "2026-09-01", name: "a", sport: "Ride", chan: "w", word: "" }
	b = { id: 11, day: "2026-09-02", name: "b", sport: "Ride", chan: "w", word: "" }
	c = { id: 12, day: "2026-09-03", name: "c", sport: "Ride", chan: "w", word: "" }
	UpdateTrace.ghost_after_reread(1, [b, a], [c, b, a]) == { sel: 2, keep: Bool.True }
}

# the ghost's session is gone from the re-read: dismissed, and cleared
expect {
	a = { id: 10, day: "2026-09-01", name: "a", sport: "Ride", chan: "w", word: "" }
	b = { id: 11, day: "2026-09-02", name: "b", sport: "Ride", chan: "w", word: "" }
	UpdateTrace.ghost_after_reread(1, [b, a], [b]) == { sel: -1, keep: Bool.False }
}

# the shown session keeps its identity across a re-read that inserted a
# newer session ahead of it, and is reported found
expect {
	a = { id: 10, day: "2026-09-01", name: "a", sport: "Ride", chan: "watts", word: "" }
	b = { id: 11, day: "2026-09-02", name: "b", sport: "Ride", chan: "watts", word: "" }
	c = { id: 12, day: "2026-09-03", name: "c", sport: "Ride", chan: "watts", word: "" }
	# shown: b at index 0 of [b, a]; fresh read gained c at the top
	UpdateTrace.sel_following_id([b, a], 0, [c, b, a]) == { sel: 1, found: Bool.True }
}

# a shown session deleted since the read falls to the newest entry and is
# reported NOT found, so the caller fetches rather than relabels
expect {
	a = { id: 10, day: "2026-09-01", name: "a", sport: "Ride", chan: "watts", word: "" }
	b = { id: 11, day: "2026-09-02", name: "b", sport: "Ride", chan: "watts", word: "" }
	UpdateTrace.sel_following_id([b, a], 0, [a]) == { sel: 0, found: Bool.False }
		and UpdateTrace.sel_following_id([b, a], 1, [b]) == { sel: 0, found: Bool.False }
}

# an old index past the old list (nothing was shown) and an empty fresh
# picker both resolve to zero, not found, rather than out of range
expect {
	a = { id: 10, day: "2026-09-01", name: "a", sport: "Ride", chan: "watts", word: "" }
	UpdateTrace.sel_following_id([], 0, [a]) == { sel: 0, found: Bool.False }
		and UpdateTrace.sel_following_id([a], 0, []) == { sel: 0, found: Bool.False }
}

# the zooms a run of frames' wheel deltas passes through, one frame a tick
# from tick 100, from the zoom `z0`
zoom_run : F32, List(F32) -> List(F32)
zoom_run = |z0, ys|
	(
		List.fold(
			ys,
			{ z: z0, s: Notch.no_swipe, out: [z0], t: 100 },
			|acc, y| {
				n = UpdateTrace.zoom_by(acc.z, acc.s, y, acc.t)
				{ z: n.zoom, s: n.swipe, out: List.append(acc.out, n.zoom), t: acc.t + 1 }
			},
		)
	).out

# A slow two-finger swipe on a macOS trackpad, five hundredths of a notch a
# frame, zooms the trace a little closer every frame, the twenty together
# exactly one notch, and the same swipe back returns to the zoom it began at
expect {
	zs = zoom_run(2.0, List.repeat(0.05, 20))
	back = zoom_run((List.last(zs)) ?? 2.0, List.repeat(-0.05, 20))
	pairs = List.map_with_index(List.drop_first(zs, 1), |z, i| { was: (List.get(zs, i)) ?? z, now: z })
	List.all(pairs, |p| p.now > p.was and p.now < p.was * 1.01)
		and (((List.last(zs)) ?? 0.0) - 2.0 * 1.15).abs() < 0.002
		and (((List.last(back)) ?? 0.0) - 2.0).abs() < 0.002
}

# One notch of a mouse wheel zooms the trace by its step, in and out, to the
# bit, and the zoom stays within 1 and 20
expect (UpdateTrace.zoom_by(2.0, Notch.no_swipe, 1.0, 100)).zoom == 2.0 * 1.15 and (UpdateTrace.zoom_by(2.0, Notch.no_swipe, -1.0, 100)).zoom == 2.0 / 1.15 and (UpdateTrace.zoom_by(19.9, Notch.no_swipe, 1.0, 100)).zoom == 20.0 and (UpdateTrace.zoom_by(1.05, Notch.no_swipe, -1.0, 100)).zoom == 1.0

# A flick on a macOS trackpad, four frames of the fingers and two seconds of
# the momentum after: no frame zooms more than a notch, and the flick stops
# at Notch.swipe_notches, short of the closest zoom
expect {
	tail = List.map_with_index(List.repeat(0.0, 120), |_, i| 6.0 * F32.pow(0.967, U64.to_f32(i)))
	zs = zoom_run(1.0, List.concat([3.0, 8.0, 12.0, 9.0], tail))
	pairs = List.map_with_index(List.drop_first(zs, 1), |z, i| { was: (List.get(zs, i)) ?? z, now: z })
	end = (List.last(zs)) ?? 0.0
	List.all(pairs, |p| p.now <= p.was * 1.15 * 1.0001) and (end - F32.pow(1.15, Notch.swipe_notches)).abs() < 0.01 and end < 20.0
}
