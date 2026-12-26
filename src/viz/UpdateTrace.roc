import core.Bus
import core.Series
import rr.Devices
import Db
import Gate
import Notch
import Scene
import Theme
import Trace
import Ui

UpdateTrace :: [].{

	# A picker row: the session's id, day, name and sport, and the channel its
	# trace draws.
	TraceId : { id : I64, day : Str, name : Str, sport : Str, chan : Str, setting : Str }

	# An empty filter admits every sport, which is what makes "" the whole menu.
	sport_ok : Str, Str -> Bool
	sport_ok = |filt, sp| filt == "" or filt == sp

	# The nearest picker index past `cur` in one direction whose sport the filter
	# admits. `older` walks toward earlier sessions, which is toward HIGHER indices:
	# the menu is newest-first. Returning `cur` when nothing further qualifies makes
	# a key press at either end a no-op rather than a wrap-around jump.
	next_admitted : List(TraceId), U64, Str, Bool -> U64
	next_admitted = |ids, cur, filt, older|
		List.fold(
			List.map_with_index(ids, |e, i| { e, i }),
			cur,
			|acc, x|
				if (!(sport_ok(filt, x.e.sport))) acc
				else if (older) (if (x.i > cur and (acc == cur or x.i < acc)) x.i else acc)
				else if (x.i < cur and (acc == cur or x.i > acc)) x.i else acc,
		)

	# The newest session a filter admits, for snapping the selection when the
	# filter changes under it. `fallback` stands when the filter admits nothing,
	# so an empty result leaves the window on the session it already had.
	first_admitted : List(TraceId), Str, U64 -> U64
	first_admitted = |ids, filt, fallback|
		match List.first(List.keep_oks(List.map_with_index(ids, |e, i| { e, i }), |x| if (sport_ok(filt, x.e.sport)) (Ok(x.i)) else Err({}))) {
			Ok(h) => h
			Err(_) => fallback
		}

	# The filter cycle: "" first, then each sport the menu actually holds, in the
	# menu's own newest-first order. Built from the menu rather than from a fixed
	# list of sports, so X can never land on a filter that admits nothing.
	sport_cycle : List(TraceId) -> List(Str)
	sport_cycle = |ids|
		List.fold(ids, [""], |acc, e| if (e.sport != "" and !(List.contains(acc, e.sport))) (List.append(acc, e.sport)) else acc)

	# A ghost candidate must be the SAME KIND of session as the live one: same
	# sport AND same measured channel. The two tests guard different lies. The
	# channel alone keeps the axis honest — heart rate drawn on a watts scale is
	# a plausible-looking three-digit fraud — but an honest axis is not yet a
	# meaningful comparison: a strength workout and a road ride both plot bpm,
	# and overlaying them answers no question, because "is this better than
	# last time" only means anything against the same kind of session. The
	# sport alone is not enough either, since one sport spans both units — a
	# metered ride is watts, the same rider's road ride without a meter is
	# heart rate — and those two cannot share a scale.
	ghost_matches : TraceId, TraceId -> Bool
	ghost_matches = |live, cand| live.sport == cand.sport and live.chan == cand.chan

	# The next compatible ghost candidate past `cur`, or -1 for none. Candidates
	# of another kind are stepped over, and so is the live session's own index —
	# ghost_matches is reflexive, and a session compared against itself is the
	# one pairing that answers nothing. Running out of candidates dismisses the
	# ghost rather than freezing on the last compatible one.
	next_ghost : List(TraceId), I64, U64, Bool -> I64
	next_ghost = |ids, cur, sel, older| {
		live = entry_at(ids, sel)
		sel_i = match U64.to_i64_try(sel) {
			Ok(v) => v
			Err(_) => -1
		}
		List.fold(
			List.map_with_index(ids, |e, i| { e, i }),
			-1,
			|acc, x| {
				xi = match U64.to_i64_try(x.i) {
					Ok(v) => v
					Err(_) => -1
				}
				if (xi < 0 or xi == sel_i or !(ghost_matches(live, x.e))) acc
				else if (older) (if (xi > cur and (acc < 0 or xi < acc)) xi else acc)
				else if (xi < cur and (acc < 0 or xi > acc)) xi else acc
			},
		)
	}

	# The picker entry at `sel`. The fallback's empty channel matches no real
	# session, so an out-of-range LIVE selection admits no ghost; the ghost's own
	# index is bounds-checked directly where it is judged, never through this
	# fallback, because the fallback compares equal to itself.
	entry_at : List(TraceId), U64 -> TraceId
	entry_at = |ids, sel|
		match List.get(ids, sel) {
			Ok(te) => te
			Err(_) => { id: 0, day: "", name: "", sport: "", chan: "", setting: "" }
		}

	# the activity id at a picker slot, -1 when the slot is empty: the focus row
	# writes -1 as NULL, so an empty picker reports no session rather than id 0
	id_at : List(TraceId), U64 -> I64
	id_at = |ids, sel|
		match List.get(ids, sel) {
			Ok(te) => te.id
			Err(_) => -1
		}

	# A ghost is chosen against one selection and outlives it: stepping the
	# solid session, a directive, or a filter snap all move the live trace
	# while the ghost index stays where it was. Compatibility is therefore a
	# property of the PAIR, re-judged against each frame's own selection - a
	# pairing of two kinds cannot survive a switch, a ghost sitting ON the
	# selection is dismissed rather than drawn under itself, and the ghost
	# index is bounds-checked here directly because entry_at's fallback would
	# compare equal to itself. -1 dismisses.
	ghost_for_sel : List(TraceId), U64, I64 -> I64
	ghost_for_sel = |ids, sel, ghost|
		match I64.to_u64_try(ghost) {
			Err(_) => -1
			Ok(gu) =>
				if (gu == sel) (-1)
				else match List.get(ids, gu) {
					Err(_) => -1
					Ok(ge) => if (ghost_matches(entry_at(ids, sel), ge)) ghost else -1
				}
		}

	# The filter and the selection are stored as a pair, and a directive can move
	# the selection without consulting the filter. Reconciled the same way the
	# ghost pair is: a filter the shown session violates resets to the whole
	# menu, so the header can never claim "Rowing only" over a Ride.
	sport_for_sel : List(TraceId), U64, Str -> Str
	sport_for_sel = |ids, sel, filt|
		if (sport_ok(filt, entry_at(ids, sel).sport)) filt else ""

	next_sport : List(TraceId), Str -> Str
	next_sport = |ids, cur| {
		cyc = sport_cycle(ids)
		idx = List.fold(List.map_with_index(cyc, |s, i| { s, i }), 0.U64, |acc, x| if (x.s == cur) x.i else acc)
		match List.get(cyc, (idx + 1) % List.len(cyc)) {
			Ok(s9) => s9
			Err(_) => ""
		}
	}

	# The selection after the picker is re-read: the same SESSION, found by id
	# in the fresh list, wherever it now sits. A session synced since the old
	# read shifts every position after it, so carrying the old index forward
	# would silently select a neighbour. `found` says whether the shown session
	# is still there; when it is not, the selection falls to the newest entry -
	# the only index every non-empty picker has - and the caller must fetch
	# that entry, because the samples on screen belong to a session no index
	# names any more. An empty picker keeps zero.
	sel_following_id : List(TraceId), U64, List(TraceId) -> { sel : U64, found : Bool }
	sel_following_id = |old, old_sel, fresh| {
		cur_id = match List.get(old, old_sel) {
			Ok(e) => e.id
			Err(_) => -1
		}
		List.fold(List.map_with_index(fresh, |e, i| { e, i }), { sel: 0, found: Bool.False }, |s, x| if (x.e.id == cur_id) ({ sel: x.i, found: Bool.True }) else s)
	}

	# A directive's session, resolved against the picker. A day names its
	# NEWEST session - the picker is newest-first, and the first match is the
	# one the athlete most likely means on a day that carries two; an id names
	# one session exactly. Absent, the selection stays where it was.
	# A session the map opened that the picker lacks, placed where the
	# picker's newest-first order puts it: before the first row from an
	# earlier day, or from the same day with a lower id, since Strava numbers
	# a day's sessions in the order they were uploaded. The picker re-reads
	# only on R or a session-naming directive, so every session the map opens
	# meanwhile is placed this way. Every index from that place on moves up
	# one: the selection and the ghost move with their sessions, and the
	# trace cache, aligned to the picker by index, keeps only the entries
	# before it.
	with_opened : Ui.Model, TraceId -> Ui.Model
	with_opened = |m, row|
		if List.any(m.trace.ids, |e| e.id == row.id) {
			m
		} else {
			k = day_key(row.day)
			at = (List.find_first_index(m.trace.ids, |e| day_key(e.day) < k or (day_key(e.day) == k and e.id < row.id))) ?? List.len(m.trace.ids)
			ids = List.concat(List.append(List.take_first(m.trace.ids, at), row), List.drop_first(m.trace.ids, at))
			{ ..m, trace: { ..m.trace, ids: ids, cache: List.take_first(m.trace.cache, at), sel: if (m.trace.sel >= at) m.trace.sel + 1 else m.trace.sel, ghost_sel: if (m.trace.ghost_sel >= U64.to_i64_wrap(at)) m.trace.ghost_sel + 1 else m.trace.ghost_sel } }
		}

	# a YYYY-MM-DD day as the number its digits spell, which orders as the days do
	day_key : Str -> I64
	day_key = |day| List.fold(Str.to_utf8(day), 0, |acc, b| if (b >= 48 and b <= 57) acc * 10 + U8.to_i64(b - 48) else acc)

	sel_for_day : List(TraceId), Str, U64 -> U64
	sel_for_day = |ids, day, fallback|
		match List.find_first_index(ids, |e| e.day == day) {
			Ok(i) => i
			Err(_) => fallback
		}

	sel_for_id : List(TraceId), I64, U64 -> U64
	sel_for_id = |ids, id, fallback|
		match List.find_first_index(ids, |e| e.id == id) {
			Ok(i) => i
			Err(_) => fallback
		}

	# The ghost the same way, with the kind test the keyboard path applies: the
	# newest session of that day that is the shown session's kind, or the
	# fallback. Given as an I64 index because -1 is "no ghost".
	ghost_for_day : List(TraceId), TraceId, Str, I64 -> I64
	ghost_for_day = |ids, live, day, fallback|
		match List.find_first_index(ids, |e| e.day == day and ghost_matches(live, e)) {
			Ok(i) => match U64.to_i64_try(i) {
				Ok(gi) => gi
				Err(_) => fallback
			}
			Err(_) => fallback
		}

	ghost_for_id : List(TraceId), TraceId, I64, I64 -> I64
	ghost_for_id = |ids, live, id, fallback|
		match List.find_first_index(ids, |e| e.id == id and ghost_matches(live, e)) {
			Ok(i) => match U64.to_i64_try(i) {
				Ok(gi) => gi
				Err(_) => fallback
			}
			Err(_) => fallback
		}

	# Where the ghost stands after a picker re-read: no ghost stays no ghost
	# (keep, nothing to clear); a ghost whose session is still listed follows
	# it to its new index; a ghost whose session is gone is dismissed, and
	# `keep` false tells the fold to clear its samples, day and duration and
	# to open a new ghost generation. Follows sel_following_id for the same
	# reason the trace does - an index is a position, a session is an id.
	ghost_after_reread : I64, List(TraceId), List(TraceId) -> { sel : I64, keep : Bool }
	ghost_after_reread = |ghost_sel, old, fresh|
		match I64.to_u64_try(ghost_sel) {
			Err(_) => { sel: -1, keep: Bool.True }
			Ok(gu) => {
				gr = sel_following_id(old, gu, fresh)
				if (gr.found) (
					match U64.to_i64_try(gr.sel) {
						Ok(gs) => { sel: gs, keep: Bool.True }
						Err(_) => { sel: -1, keep: Bool.False }
					}
				) else { sel: -1, keep: Bool.False }
			}
		}

	# the trace's zoom a wheel notch multiplies, or divides
	zoom_step : F32
	zoom_step = 1.15

	# The zoom after a frame's wheel delta `y` on the frame at `tick`, and
	# the swipe after it, as the window reads every zoom (Notch.zoom): a
	# notch zooms by zoom_step, in or out to the bit as it always has, and a
	# frame by zoom_step raised to its notches, kept within 1 and 20.
	zoom_by : F32, Notch.Swipe, F32, U64 -> { zoom : F32, swipe : Notch.Swipe }
	zoom_by = |zoom, swipe, y, tick| {
		z = Notch.zoom(swipe, y, tick)
		moved = if (z.notches < 0.0) zoom / Notch.factor(zoom_step, 0.0 - z.notches) else zoom * Notch.factor(zoom_step, z.notches)
		{ zoom: F32.min(20.0, F32.max(1.0, moved)), swipe: z.swipe }
	}

	# The trace view's frame once its keys have picked: the session a
	# directive or the map names, whether it is a switch and a fetch, the
	# camera, the ghost beside it, the sport filter and the layers, and the
	# samples a cache hit lands. The fetches it asks for are spawned by the
	# caller.
	switch_step : { model : Ui.Model, d : Devices.Snapshot, tick : U64, view : U8, ctrl : Bool, m : { x : F32, y : F32 }, layout : { scale : F32, w : F32, h : F32 }, win : { w : F32, h : F32 }, directive : Ui.Asked, map_open : I64, want_sel : U64, want_ghost : I64, want_sport : Str } -> { want_sel2 : U64, moving : Bool, trace_fetch : Bool, trace_gen2 : U64, wheel : { x : F32, y : F32 }, trace_zoom2 : F32, trace_swipe2 : Notch.Swipe, trace_pan2 : F32, want_ghost2 : I64, want_sport2 : Str, layers2 : Bus.Layers, ghost_gen2 : U64, ghost_fetch : Bool, ghost_loading2 : Bool, ghost2 : List(F32), ghost_day2 : Str, ghost_dur2 : F32, trace2 : List(F32), segs2m : List(Db.Seg), trace_splits2 : List(Series.Split), trace_laps2 : Db.LapPanel, trace_sets2 : Db.StrengthLog, trace_hr2 : List(F32), trace_wbal2 : { line : List(F32), w_prime_kj : F32, low_kj : F32, past : Bool, why : Str }, trace_cad2 : Db.Cad, trace_dur2 : F32, trace_day2 : Str, trace_unit2 : Str }
	switch_step = |{ model, d, tick, view, ctrl, m, layout, win, directive, map_open, want_sel, want_ghost, want_sport }| {
		# The map's card opens the session whose route was clicked. A
		# directive's session wins over it: an id names one session exactly
		# and wins over a day, and a day names whichever session of that day
		# sorts first, which is the newest. Reloads and trace switches SPAWN -
		# Cmd panics in update!, and the task lane is where Sqlite and text
		# preparation park legally
		want_sel2 =
			if (directive.has_d and directive.trace_id >= 0) (sel_for_id(model.trace.ids, directive.trace_id, want_sel))
			else if (directive.has_d and directive.trace_day != "") (sel_for_day(model.trace.ids, directive.trace_day, want_sel))
			else if (map_open >= 0) (sel_for_id(model.trace.ids, map_open, want_sel))
			else want_sel
		# a switch is the selection moving, or a refetch the picker re-read
		# asked for: the shown session is gone and the index it fell to
		# names a session whose samples are not on screen. NoSwitch joins
		# List.get's OutOfBounds in one inferred error union
		moving = want_sel2 != model.trace.sel or model.trace.refetch
		switched = if (moving) (List.get(model.trace.cache, want_sel2)) else Err(NoSwitch)
		# a switch that misses the cache fetches off the main loop and blanks the
		# plot until it lands; a switch that HITS answers from memory this frame,
		# so only the miss is a load in flight
		trace_fetch = moving and (
			match switched {
				Ok(_) => Bool.False
				Err(_) => Bool.True
			}
		)
		# every switch opens a new generation, fetch or not: a hit also retires
		# whatever fetch the previous selection still had in flight
		trace_gen2 = if (moving) (model.trace.gen + 1) else model.trace.gen
		# the trace camera: the wheel zooms anchored at the cursor's moment
		# by the size of its movement (zoom_by), a held left drag pans, 0
		# resets - and a session switch resets (the window belonged to the
		# old ride)
		wheel = d.mouse.wheel_delta()
		wheeled = if (view == 2) zoom_by(model.trace.zoom, model.trace.swipe, wheel.y, tick) else { zoom: model.trace.zoom, swipe: model.trace.swipe }
		trace_swipe2 = wheeled.swipe
		zoom_raw =
			if (view != 2) model.trace.zoom
			else if (d.is_key_pressed(Key0) and !ctrl) 1.0
			else wheeled.zoom
		trace_zoom2 = if (moving) (1.0) else F32.min(20.0, F32.max(1.0, zoom_raw))
		pan_raw =
			if (view != 2) model.trace.pan
			else if ((d.is_key_pressed(Key0) and !ctrl) or moving) 0.0
			else {
				tg9 = Trace.geom(model, Scene.measure_of(model))
				pw9 = tg9.pw
				u9 = F32.min(1.0, F32.max(0.0, (m.x - tg9.left) / pw9))
				if trace_zoom2 != model.trace.zoom {
					# hold the moment under the cursor still through the zoom
					t9 = model.trace.pan + u9 / model.trace.zoom
					t9 - u9 / trace_zoom2
				} else if layout.scale == model.ui_scale and d.mouse.is_button_down(Left) and m.y > Theme.pad_t and m.y < win.h - Theme.pad_b {
					model.trace.pan - (m.x - model.mouse_x) / pw9 / trace_zoom2
				} else model.trace.pan
			}
		trace_pan2 = F32.min(1.0 - 1.0 / trace_zoom2, F32.max(0.0, pan_raw))
		# a directive naming a ghost of another kind is refused rather than
		# honoured: ghost_matches is the same test the keyboard path applies
		want_ghost_raw =
			if (directive.has_d and directive.ghost_day == "none") (-1)
			else if (directive.has_d and directive.ghost_id >= 0) (ghost_for_id(model.trace.ids, entry_at(model.trace.ids, want_sel2), directive.ghost_id, want_ghost))
			else if (directive.has_d and directive.ghost_day != "") (ghost_for_day(model.trace.ids, entry_at(model.trace.ids, want_sel2), directive.ghost_day, want_ghost))
			else want_ghost
		# whatever chose the ghost, the PAIR is re-judged against this frame's
		# selection: a ghost summoned beside one session must not outlive a
		# switch to a session of another kind
		want_ghost2 = ghost_for_sel(model.trace.ids, want_sel2, want_ghost_raw)
		# the filter is re-judged against the same frame-true selection: a
		# directive can land a session the filter excludes, and the reset
		# keeps the header honest instead of claiming a sport the trace is not
		want_sport2 = sport_for_sel(model.trace.ids, want_sel2, want_sport)
		# The trace's layers. B, H and W turn one over, as a click on its segment
		# of the layer control does, only on the trace view and only while
		# that toggle shows (Trace.pressed); a directive's layers set both
		# wherever it lands, and one outside the vocabulary leaves them be. A
		# change is kept in config for the next launch.
		layers2 =
			if directive.has_d and directive.layers != "" {
				(Bus.layers_of(directive.layers)) ?? model.trace.layers
			} else if view != 2 {
				model.trace.layers
			} else {
				keyed = Trace.pressed(model, { b: d.is_key_pressed(KeyB) and !ctrl, h: d.is_key_pressed(KeyH) and !ctrl, w: d.is_key_pressed(KeyW) and !ctrl })
				clicked = if (d.mouse.is_button_pressed(Left)) (Trace.layer_at(model, Scene.measure_of(model), m.x, m.y)) else Err(Miss)
				match clicked {
					Ok(l) => Trace.flip(keyed, l)
					Err(_) => keyed
				}
			}
		ghost_hit =
			if want_ghost2 != model.trace.ghost_sel and want_ghost2 >= 0 {
				match I64.to_u64_try(want_ghost2) {
					Ok(gu9) => List.get(model.trace.cache, gu9)
					Err(_) => Err(OutOfBounds)
				}
			} else Err(NoSwitch)
		# any ghost change - a new pick, a cache hit, or a dismissal - opens a
		# new generation, so a load still in flight for the old pick lands nowhere
		ghost_gen2 = if (want_ghost2 != model.trace.ghost_sel) (model.trace.ghost_gen + 1) else model.trace.ghost_gen
		ghost_fetch = want_ghost2 != model.trace.ghost_sel and want_ghost2 >= 0 and (
			match ghost_hit {
				Ok(_) => Bool.False
				Err(_) => Bool.True
			}
		)
		# the flag a capture waits on: raised with the fetch, lowered by its
		# answer, and dropped by a change that needs no fetch (a hit, a dismissal)
		ghost_loading2 = if (ghost_fetch) Bool.True else if (want_ghost2 != model.trace.ghost_sel) Bool.False else model.trace.ghost_loading
		# any ghost change clears the overlay this frame: a failed load leaves
		# no ghost rather than the previous one
		ghost2 = match ghost_hit {
			Ok(gc) => gc.tr
			Err(_) => if (want_ghost2 != model.trace.ghost_sel) ([]) else model.trace.ghost
		}
		ghost_day2 = match ghost_hit {
			Ok(_) => match I64.to_u64_try(want_ghost2) {
				Ok(gu8) => (
					match List.get(model.trace.ids, gu8) {
						Ok(ge) => ge.day
						Err(_) => ""
					}
				)
				Err(_) => ""
			}
			Err(_) => if (want_ghost2 != model.trace.ghost_sel) ("") else model.trace.ghost_day
		}
		ghost_dur2 = match ghost_hit {
			Ok(gc) => gc.du
			Err(_) => model.trace.ghost_dur
		}
		# a cache hit lands its data this frame; a miss clears rather than
		# drawing the previous ride under the new day
		switching = moving
		trace2 = match switched {
			Ok(sc) => sc.tr
			Err(_) => if (switching) ([]) else model.trace.samples
		}
		segs2m = match switched {
			Ok(sc) => sc.sg
			Err(_) => if (switching) ([]) else model.trace.segs
		}
		trace_splits2 = match switched {
			Ok(sc) => sc.sp
			Err(_) => if (switching) ([]) else model.trace.splits
		}
		trace_laps2 = match switched {
			Ok(sc) => sc.lp
			Err(_) => if (switching) (Db.no_laps) else model.trace.laps
		}
		trace_sets2 = match switched {
			Ok(sc) => sc.st
			Err(_) => if (switching) ({ rows: [], pasted: Bool.False }) else model.trace.sets
		}
		trace_hr2 = match switched {
			Ok(sc) => sc.hr
			Err(_) => if (switching) ([]) else model.trace.hr
		}
		trace_wbal2 = match switched {
			Ok(sc) => sc.wb
			Err(_) => if (switching) ({ line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: "" }) else model.trace.wbal
		}
		trace_cad2 = match switched {
			Ok(sc) => sc.cd
			Err(_) => if (switching) (Db.no_cad) else model.trace.cadence
		}
		trace_dur2 = match switched {
			Ok(sc) => sc.du
			Err(_) => if (switching) (1.0) else model.trace.dur
		}
		trace_day2 =
			if switching {
				match List.get(model.trace.ids, want_sel2) {
					Ok(se) => se.day
					Err(_) => model.trace.day
				}
			} else model.trace.day
		# the unit is re-derived from the picker row's CHANNEL, not read from
		# the cache entry, so it is right on a cache miss too - the axis must
		# never label a heart-rate trace in watts while the samples load
		trace_unit2 =
			if switching {
				match List.get(model.trace.ids, want_sel2) {
					Ok(se) => Db.trace_unit(se.chan, model.units, se.sport)
					Err(_) => model.trace.unit
				}
			} else model.trace.unit
		{ want_sel2, moving, trace_fetch, trace_gen2, wheel, trace_zoom2, trace_swipe2, trace_pan2, want_ghost2, want_sport2, layers2, ghost_gen2, ghost_fetch, ghost_loading2, ghost2, ghost_day2, ghost_dur2, trace2, segs2m, trace_splits2, trace_laps2, trace_sets2, trace_hr2, trace_wbal2, trace_cad2, trace_dur2, trace_day2, trace_unit2 }
	}

	# The trace view's keys: the picker's walk and sport filter, and the
	# ghost's summons, steps and dismissal.
	keys_step : { model : Ui.Model, d : Devices.Snapshot, view : U8 } -> { want_sport : Str, want_sel : U64, want_ghost : I64 }
	keys_step = |{ model, d, view }| {
		# on the trace view, [ and ] walk the picker, X narrows it to one sport.
		# A filter change moves the selection itself, because the session the
		# window is showing may be one the new filter does not admit.
		shifted = d.is_key_down(KeyLeftShift) or d.is_key_down(KeyRightShift)
		want_sport = if (view == 2 and !shifted and d.is_key_pressed(KeyX)) (next_sport(model.trace.ids, model.trace.sport)) else model.trace.sport
		want_sel =
			if (view != 2 or shifted) model.trace.sel
			else if (want_sport != model.trace.sport) (first_admitted(model.trace.ids, want_sport, model.trace.sel))
			else if (d.is_key_pressed(KeyLeftBracket)) (next_admitted(model.trace.ids, model.trace.sel, want_sport, Bool.True))
			else if (d.is_key_pressed(KeyRightBracket)) (next_admitted(model.trace.ids, model.trace.sel, want_sport, Bool.False))
			else model.trace.sel
		# shift+[ summons/ages the ghost; shift+] youngs it and clears it when
		# it would pass the newest candidate. -1 is no ghost. next_ghost owns
		# the bounds, so running off either end dismisses rather than sticks;
		# it admits only sessions of the live one's kind, never the live
		# session's own index.
		want_ghost =
			if (view != 2) model.trace.ghost_sel
			# C clears in ONE press from any state - stepping the ghost off the
			# end also clears, but from deep in the menu that is many presses,
			# each one looking like nothing happened
			else if (d.is_key_pressed(KeyC)) (-1)
			else if (!shifted) model.trace.ghost_sel
			else if d.is_key_pressed(KeyLeftBracket) {
				start = if (model.trace.ghost_sel < 0) (
					match U64.to_i64_try(model.trace.sel) {
						Ok(ts9) => ts9
						Err(_) => -1
					}
				) else model.trace.ghost_sel
				next_ghost(model.trace.ids, start, model.trace.sel, Bool.True)
			}
			else if (d.is_key_pressed(KeyRightBracket)) (if (model.trace.ghost_sel >= 0) (next_ghost(model.trace.ids, model.trace.ghost_sel, model.trace.sel, Bool.False)) else -1)
			else model.trace.ghost_sel
		{ want_sport, want_sel, want_ghost }
	}
}

expect UpdateTrace.id_at([{ id: 7, day: "d", name: "n", sport: "Ride", chan: "w", setting: "" }], 0) == 7
expect UpdateTrace.id_at([], 0) == -1

expect {
	m = [
		{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, setting: "" },
		{ id: 2, day: "d2", name: "n2", sport: "WeightTraining", chan: Db.hr_chan, setting: "" },
		{ id: 3, day: "d3", name: "n3", sport: "Ride", chan: Db.watts_chan, setting: "" },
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
		{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, setting: "" },
		{ id: 2, day: "d2", name: "n2", sport: "Rowing", chan: Db.watts_chan, setting: "" },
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
		{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, setting: "" },
		{ id: 2, day: "d2", name: "n2", sport: "Ride", chan: Db.hr_chan, setting: "" },
		{ id: 3, day: "d3", name: "n3", sport: "Ride", chan: Db.watts_chan, setting: "" },
		{ id: 4, day: "d4", name: "n4", sport: "Rowing", chan: Db.watts_chan, setting: "" },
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
	m = [{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, setting: "" }, { id: 2, day: "d2", name: "n2", sport: "Rowing", chan: Db.watts_chan, setting: "" }, { id: 3, day: "d3", name: "n3", sport: "Ride", chan: Db.watts_chan, setting: "" }]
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
	m = [{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, setting: "" }, { id: 2, day: "d2", name: "n2", sport: "Rowing", chan: Db.watts_chan, setting: "" }, { id: 3, day: "d3", name: "n3", sport: "Ride", chan: Db.watts_chan, setting: "" }]
	UpdateTrace.first_admitted(m, "Rowing", 0) == 1
		and UpdateTrace.first_admitted(m, "", 2) == 0
		# a filter the menu cannot satisfy leaves the selection where it was
		and UpdateTrace.first_admitted(m, "Run", 2) == 2
}

expect {
	m = [{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, setting: "" }, { id: 2, day: "d2", name: "n2", sport: "Rowing", chan: Db.watts_chan, setting: "" }, { id: 3, day: "d3", name: "n3", sport: "Ride", chan: Db.watts_chan, setting: "" }]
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
	row = |id, day| { id, day, name: "", sport: "Ride", chan: "w", setting: "" }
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
	a = { id: 10, day: "2026-09-26", name: "morning", sport: "Ride", chan: "w", setting: "" }
	b = { id: 11, day: "2026-09-26", name: "evening", sport: "Ride", chan: "w", setting: "" }
	c = { id: 12, day: "2026-09-27", name: "c", sport: "Ride", chan: "w", setting: "" }
	UpdateTrace.sel_for_day([c, b, a], "2026-09-26", 7) == 1
		and UpdateTrace.sel_for_day([c, b, a], "2026-09-27", 7) == 0
		and UpdateTrace.sel_for_day([c, b, a], "2026-01-01", 7) == 7
		and UpdateTrace.sel_for_id([c, b, a], 10, 7) == 2
		and UpdateTrace.sel_for_id([c, b, a], 99, 7) == 7
}

# on a day carrying a rowing session (newer) and a ride (older), a ride on
# screen ghosts the ride, not the newer session of the wrong kind
expect {
	live = { id: 1, day: "d0", name: "live", sport: "Ride", chan: "w", setting: "" }
	row = { id: 20, day: "2026-09-26", name: "row", sport: "Rowing", chan: "w", setting: "" }
	ride = { id: 21, day: "2026-09-26", name: "ride", sport: "Ride", chan: "w", setting: "" }
	UpdateTrace.ghost_for_day([live, row, ride], live, "2026-09-26", -1) == 2
		and UpdateTrace.ghost_for_day([live, row, ride], live, "2026-01-01", -1) == -1
		and UpdateTrace.ghost_for_id([live, row, ride], live, 21, -1) == 2
		# the right id but the wrong kind is no ghost
		and UpdateTrace.ghost_for_id([live, row, ride], live, 20, -1) == -1
}

# no ghost: nothing moves and nothing is cleared
expect UpdateTrace.ghost_after_reread(-1, [], [{ id: 1, day: "d", name: "n", sport: "Ride", chan: "w", setting: "" }]) == { sel: -1, keep: Bool.True }

# the ghost's session shifted one slot down behind a newer session: it
# follows, and stays drawn
expect {
	a = { id: 10, day: "2026-09-01", name: "a", sport: "Ride", chan: "w", setting: "" }
	b = { id: 11, day: "2026-09-02", name: "b", sport: "Ride", chan: "w", setting: "" }
	c = { id: 12, day: "2026-09-03", name: "c", sport: "Ride", chan: "w", setting: "" }
	UpdateTrace.ghost_after_reread(1, [b, a], [c, b, a]) == { sel: 2, keep: Bool.True }
}

# the ghost's session is gone from the re-read: dismissed, and cleared
expect {
	a = { id: 10, day: "2026-09-01", name: "a", sport: "Ride", chan: "w", setting: "" }
	b = { id: 11, day: "2026-09-02", name: "b", sport: "Ride", chan: "w", setting: "" }
	UpdateTrace.ghost_after_reread(1, [b, a], [b]) == { sel: -1, keep: Bool.False }
}

# the shown session keeps its identity across a re-read that inserted a
# newer session ahead of it, and is reported found
expect {
	a = { id: 10, day: "2026-09-01", name: "a", sport: "Ride", chan: "watts", setting: "" }
	b = { id: 11, day: "2026-09-02", name: "b", sport: "Ride", chan: "watts", setting: "" }
	c = { id: 12, day: "2026-09-03", name: "c", sport: "Ride", chan: "watts", setting: "" }
	# shown: b at index 0 of [b, a]; fresh read gained c at the top
	UpdateTrace.sel_following_id([b, a], 0, [c, b, a]) == { sel: 1, found: Bool.True }
}

# a shown session deleted since the read falls to the newest entry and is
# reported NOT found, so the caller fetches rather than relabels
expect {
	a = { id: 10, day: "2026-09-01", name: "a", sport: "Ride", chan: "watts", setting: "" }
	b = { id: 11, day: "2026-09-02", name: "b", sport: "Ride", chan: "watts", setting: "" }
	UpdateTrace.sel_following_id([b, a], 0, [a]) == { sel: 0, found: Bool.False }
		and UpdateTrace.sel_following_id([b, a], 1, [b]) == { sel: 0, found: Bool.False }
}

# an old index past the old list (nothing was shown) and an empty fresh
# picker both resolve to zero, not found, rather than out of range
expect {
	a = { id: 10, day: "2026-09-01", name: "a", sport: "Ride", chan: "watts", setting: "" }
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
