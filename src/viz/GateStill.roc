import Gate
import Still

# The expects of Still that read the gate's fixtures or stand beside them, in a
# module of their own so the window builds without them.
GateStill :: [].{}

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
