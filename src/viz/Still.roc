import Gate
import LiftPage
import Ui
import UpdateDemo
import UpdateMap

Still :: [].{

	# ── a still window (Ui.Model's `still`) ─────────────────────────────────
	# Two captures of one view over one database are the same bytes only if
	# nothing drawn comes from the moment: the frame's tick, the wall clock, the
	# pointer, the time a directive was written, or how far a task has got. A
	# still window takes none of them. Its frames draw at a tick whose every
	# animation phase is the one it starts at, with the coach corner's
	# directive time masked (still_frame); its clock is the last sync on record
	# (still_now); it sees no pointer, its map playback holds at its start, and
	# it starts no sync of its own (update!); and its captures wait until
	# doctor's answer, the coach terminal's start and the playback's routes
	# have landed (still_settled).

	# the period every tick-driven animation repeats within: the XP rail's head
	# and the plan's done pips breathe every 40 ticks, the loading dots cycle
	# every 90 and the syncing dot every 120, and 360 is a multiple of each
	still_period : U64
	still_period = 360

	# the tick a still frame is drawn at: the first multiple of still_period at
	# or after the frame's own tick, and never before the first, so every age a
	# frame counts from an earlier stamp only grows and the XP rail's 90-tick
	# arrival has run its course
	still_tick : U64 -> U64
	still_tick = |t| {
		n = U64.max(t, still_period)
		(n + still_period - 1) // still_period * still_period
	}

	# the model a frame draws: a still window's at its still tick, with the
	# coach corner's time of the newest directive masked (still_note), since a
	# capture's own directive is written at the moment it is asked for; a live
	# window's as it is
	still_frame : Ui.Model -> Ui.Model
	still_frame = |m|
		if m.still {
			{
				..m,
				tick: still_tick(m.tick),
				bus_note: match m.bus_note {
					Note(n) => Note(still_note(n))
					other => other
				},
			}
		} else {
			m
		}

	# a directive told as Db.directive_text tells it, with no day or time:
	# the corner then says what the coach did and not when
	still_note : { what : Str, day : Str, time : Str } -> { what : Str, day : Str, time : Str }
	still_note = |n| { ..n, day: "", time: "" }

	# the clock a frame counts ages against: the wall's, or a still window's
	# last sync on record once a load has read one
	still_now : Ui.Model, I64 -> I64
	still_now = |m, wall| if (m.still and m.last_sync >= 0) m.last_sync else wall

	# whether a still window's capture may fire: doctor has answered the health
	# tab, whose dot the header draws on every view; the window knows whether
	# it offers the coach panel, whose chip the title row draws; the coach
	# terminal is not mid-start; the map's playback has built the routes
	# its markers ride; and on the lifts page the lift's movement has landed
	# whole (UpdateDemo.settled). A live window's capture waits on none of
	# them.
	still_settled : Ui.Model -> Bool
	still_settled = |m| {
		doctor = m.stride_dir == "" or (
			match m.health.read {
				Unasked => Bool.False
				_ => Bool.True
			}
		)
		offer_known = m.coach.setting != Unset or m.coach.looked
		starting = match m.coach.link {
			Starting => Bool.True
			_ => Bool.False
		}
		coach = offer_known and !starting
		!(m.still) or (doctor and coach and (m.view != 12 or UpdateMap.speed_ready(m.map.speed, m.tick)) and (m.view != 9 or UpdateDemo.settled(m.lifts.demo, (LiftPage.open_lift(m)).map_ok(|l| l.exercise) ?? "")))
	}
}

expect Still.still_tick(0) == 360 and Still.still_tick(360) == 360 and Still.still_tick(361) == 720 and Still.still_tick(719) == 720 and Still.still_tick(720) == 720
expect List.all([0, 1, 359, 360, 361, 5000, 123_457], |t| Still.still_tick(t) >= t and Still.still_tick(t) % 40 == 0 and Still.still_tick(t) % 90 == 0 and Still.still_tick(t) % 120 == 0 and Still.still_tick(t) >= 90)

expect Still.still_note({ what: "opened plan", day: "11-12", time: "08:14" }) == { what: "opened plan", day: "", time: "" }

expect {
	m = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), tick: 1001, bus_note: Note({ what: "opened plan", day: "", time: "08:14" }) }
	s = Still.still_frame({ ..m, still: Bool.True })
	s.tick == 1080 and s.bus_note == Note({ what: "opened plan", day: "", time: "" }) and (Still.still_frame(m)).tick == 1001 and (Still.still_frame(m)).bus_note == Note({ what: "opened plan", day: "", time: "08:14" })
}

expect {
	m = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), last_sync: 5000 }
	Still.still_now({ ..m, still: Bool.True }, 9000) == 5000 and Still.still_now(m, 9000) == 9000 and Still.still_now({ ..m, still: Bool.True, last_sync: -1 }, 9000) == 9000
}

expect {
	m = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), stride_dir: "/h/.stride", view: 0 }
	s = { ..m, still: Bool.True }
	Still.still_settled(m) and !(Still.still_settled(s)) and Still.still_settled({ ..s, health: { ..s.health, read: Unread("slow") } })
		and !(Still.still_settled({ ..s, coach: { ..s.coach, link: Starting }, health: { ..s.health, read: Unread("slow") } }))
		and !(Still.still_settled({ ..s, view: 12, map: { ..s.map, speed: Unbuilt }, tick: 9, health: { ..s.health, read: Unread("slow") } }))
		and Still.still_settled({ ..s, view: 12, map: { ..s.map, speed: Built({ tick: 3, longest: 60.0 }) }, tick: 9, health: { ..s.health, read: Unread("slow") } }) and !(Still.still_settled({ ..s, coach: { ..s.coach, setting: Unset, looked: Bool.False }, health: { ..s.health, read: Unread("slow") } })) and Still.still_settled({ ..s, coach: { ..s.coach, setting: Unset, looked: Bool.True }, health: { ..s.health, read: Unread("slow") } })
}
