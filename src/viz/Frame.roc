import rr.Time
import Board
import Career
import Db
import Gate
import Theme

Frame :: [].{

	# The window's clock. A tick is a sixtieth of a second of the host's
	# simulation time, which follows the wall clock and, under a FixedStep
	# recording, advances by exactly one recorded frame's worth per cycle, so a
	# recording stays regenerable. Every duration and animation below counts
	# ticks, so none depends on how often the window draws, and the frame rate
	# is free to drop while the window idles.
	ticks_per_second : U64
	ticks_per_second = 60

	tick_at : Time.Cycle -> U64
	tick_at = |t| t.simulation_nanos * ticks_per_second / 1_000_000_000

	# A periodic action fires on the cycle whose tick crosses a multiple of its
	# period. One cycle can advance the clock by several ticks or by none, so a
	# test for an exact multiple would skip some periods and repeat others.
	crossed : U64, U64, U64 -> Bool
	crossed = |prev, now, period| now / period > prev / period

	# The pointer the window reads. Until the first motion event the host has
	# no pointer position and reports the window's centre, wherever the pointer
	# is, so a pointer that has not moved, pressed or scrolled since launch is
	# read as off the window, where it hovers nothing: no day card on the form
	# board, no week line on the weeks tab. Once it has, it stays seen.
	pointer_seen : Bool, { x : F32, y : F32 }, Bool -> Bool
	pointer_seen = |was, delta, pressed| was or delta.x != 0.0 or delta.y != 0.0 or pressed

	pointer_at : Bool, { x : F32, y : F32 } -> { x : F32, y : F32 }
	pointer_at = |seen, p| if (seen) p else { x: -1.0, y: -1.0 }

	# the focus heartbeat in ticks: Db.focus_beat_secs of wall clock, and the
	# expect below holds the two together
	focus_beat_ticks : U64
	focus_beat_ticks = ticks_per_second * 30

	# The frame rate. Drawing every frame keeps the CPU and GPU busy even while
	# nothing on screen changes, so the window draws at full rate only while
	# something moves or the athlete is using it, and at the idle rate
	# otherwise. The idle rate still runs update! several times a second, which
	# is what lands a bus directive within about a second of its write. Input
	# keeps the full rate for linger_ticks after it stops, so the next move of a
	# hand that paused is answered at once. raylib ends each frame's wait with a
	# short spin that costs CPU at any frame rate, so an idle rate lower than
	# this one saves little more.
	full_fps : I32
	full_fps = 60

	idle_fps : I32
	idle_fps = 5

	linger_ticks : U64
	linger_ticks = 2 * ticks_per_second

	# how long a view switch animates: the longest arrival a view draws (the
	# career sweep), which also covers the crossfade and view_settled's wait
	view_anim_ticks : U64
	view_anim_ticks = 120

	frame_rate : { busy : Bool, tick : U64, last_active : U64 } -> I32
	frame_rate = |p| if (p.busy or p.tick - p.last_active < linger_ticks) full_fps else idle_fps
}

expect Frame.tick_at({ ..Time.first_cycle, simulation_nanos: 0 }) == 0
expect Frame.tick_at({ ..Time.first_cycle, simulation_nanos: 999_999_999 }) == 59
expect Frame.tick_at({ ..Time.first_cycle, simulation_nanos: 1_000_000_000 }) == 60
expect Frame.tick_at({ ..Time.first_cycle, simulation_nanos: 2_000_000_000 }) == 120

expect Frame.crossed(59, 60, 60)
expect Frame.crossed(55, 66, 60)
expect !Frame.crossed(60, 60, 60)
expect !Frame.crossed(60, 119, 60)
expect Frame.crossed(0, 1800, 1800)

expect !Frame.pointer_seen(Bool.False, { x: 0.0, y: 0.0 }, Bool.False)
expect Frame.pointer_seen(Bool.False, { x: 0.0, y: 2.0 }, Bool.False) and Frame.pointer_seen(Bool.False, { x: 0.0, y: 0.0 }, Bool.True)
expect Frame.pointer_seen(Bool.True, { x: 0.0, y: 0.0 }, Bool.False)
expect Frame.pointer_at(Bool.True, { x: 490.0, y: 300.0 }) == { x: 490.0, y: 300.0 }
# a pointer resting where the host first reports it, the window's centre,
# opens no day card on any plotted board while it has not moved
expect List.all(
	Gate.board_models,
	|f| {
		g = Board.geom(f.model)
		p = Frame.pointer_at(Frame.pointer_seen(Bool.False, { x: 0.0, y: 0.0 }, Bool.False), { x: f.model.win.w / 2.0, y: f.model.win.h / 2.0 })
		!(Board.plotted(f.model)) or Board.hovered({ ..f.model, cursor: -1, mouse_x: p.x, mouse_y: p.y, mouse_in: p.y > g.top and p.y < f.model.win.h - Theme.pad_b }, g).is_err()
	},
)

expect Frame.focus_beat_ticks == Frame.ticks_per_second * (
	match I64.to_u64_try(Db.focus_beat_secs) {
		Ok(b) => b
		Err(_) => 0
	}
)

expect U64.to_f32(Frame.view_anim_ticks) >= Career.dur

expect Frame.frame_rate({ busy: Bool.True, tick: 1000, last_active: 0 }) == Frame.full_fps
expect Frame.frame_rate({ busy: Bool.False, tick: 1000, last_active: 900 }) == Frame.full_fps
expect Frame.frame_rate({ busy: Bool.False, tick: 1000, last_active: 880 }) == Frame.idle_fps
expect Frame.idle_fps >= 2
