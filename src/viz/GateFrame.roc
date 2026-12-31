import Board
import Career
import Db
import Frame
import Gate
import rr.Time
import Theme

# The expects of Frame that read the gate's fixtures or stand beside them, in a
# module of their own so the window builds without them.
GateFrame :: [].{}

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

# busy or just used, the full rate; resting, the rest rate; then idle
expect Frame.frame_rate({ busy: Bool.True, tick: 1000, last_active: 0 }) == Frame.full_fps
expect Frame.frame_rate({ busy: Bool.False, tick: 1000, last_active: 950 }) == Frame.full_fps
expect Frame.frame_rate({ busy: Bool.False, tick: 1000, last_active: 930 }) == Frame.rest_fps
expect Frame.frame_rate({ busy: Bool.False, tick: 1000, last_active: 1000 - Frame.rest_ticks + 1 }) == Frame.rest_fps
expect Frame.frame_rate({ busy: Bool.False, tick: 1000, last_active: 1000 - Frame.rest_ticks }) == Frame.idle_fps

# a window draws at most 170 frames over the rest_ticks after its input
# stops, and reads its input more often resting than idle
expect {
	secs = |t| U64.to_f32(t) / U64.to_f32(Frame.ticks_per_second)
	fps = |r| I32.to_f32(r)
	fps(Frame.full_fps) * secs(Frame.linger_ticks) + fps(Frame.rest_fps) * secs(Frame.rest_ticks - Frame.linger_ticks) <= 170.0 and Frame.rest_fps > Frame.idle_fps
}
expect Frame.idle_fps >= 2
