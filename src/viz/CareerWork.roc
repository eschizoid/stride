import core.Sports
import core.WorkShare
import Chart
import Db
import Labels
import Marks

CareerWork :: [].{
	# ── how much of each session was work, across the career ─────────────
	# A career page of its own for each sport and place whose sessions the
	# engine read with their share told (core WorkShare, Db.load_works!):
	# the sport and place doctor's work-share marker compares, a sport type
	# and where it was recorded (core Sports.place_sql). Its first panel is
	# each session's share of work, a dot at its day on the month axis, on
	# an axis from 0 to 100 %; its second each session's longest continuous
	# working stretch on an axis from zero in round minutes; its third the
	# family's hours per month, as on every page. Sessions of the sport and
	# place whose share is not told, or that were not read, draw no dot, and
	# the first panel's title row counts them and says why in the engine's
	# words, so no session reads as a measured 0 %.

	# A work page's kind on the career's list of pages: the prefix, the
	# sport type and the place, which no threshold kind starts with.
	prefix : Str
	prefix = "work/"

	Key : { sport : Str, place : Str }

	kind_of : Str, Str -> Str
	kind_of = |sport, place| "${prefix}${sport}/${place}"

	key_of : Str -> Try(Key, [NotWork])
	key_of = |kind|
		if Str.starts_with(kind, prefix) {
			match Str.split_on(Str.drop_prefix(kind, prefix), "/") {
				[sport, place] => Ok({ sport, place })
				_ => Err(NotWork)
			}
		} else {
			Err(NotWork)
		}

	is_work : Str -> Bool
	is_work = |kind| key_of(kind).is_ok()

	# a session whose share is told
	told : Db.Work -> Bool
	told = |w| (WorkShare.view(w.stored)).share_known

	# The pages, one per sport and place with a told share, the most told
	# sessions first and, among equals, the one told first. A page's family
	# is its sport's, so the family's other pages stand beside it.
	pages : List(Db.Work) -> List(Db.SpineFam)
	pages = |works| {
		mine = List.keep_if(works, told)
		keys = List.fold(mine, [], |acc, w| if (List.any(acc, |k| k.sport == w.sport and k.place == w.place)) acc else List.append(acc, { sport: w.sport, place: w.place }))
		counted = List.map(keys, |k| { key: k, n: List.count_if(mine, |w| w.sport == k.sport and w.place == k.place) })
		List.map(most_first(counted), |c| { fam: Sports.canonical(c.key.sport), kind: kind_of(c.key.sport, c.key.place), months: U64.to_i64_wrap(c.n) })
	}

	most_first : List({ key : Key, n : U64 }) -> List({ key : Key, n : U64 })
	most_first = |xs|
		match List.first(xs) {
			Err(_) => []
			Ok(x0) => {
				top = List.fold(xs, x0, |a, x| if (x.n > a.n) x else a)
				i = (List.find_first_index(xs, |x| x.key == top.key)) ?? 0
				List.prepend(most_first(List.drop_at(xs, i)), top)
			}
		}

	# a page's sessions, told or with a reason they are not, oldest first
	of_key : List(Db.Work), Key -> List(Db.Work)
	of_key = |works, k| List.keep_if(works, |w| w.sport == k.sport and w.place == k.place)

	# the words the engine gives a session for no share, "" for one it has
	# no reason to name, a session with no stream among them
	why : Db.Work -> Str
	why = |w| WorkShare.reason_text(w.sport, WorkShare.view(w.stored))

	# The note on the share panel's title row for the page's sessions with
	# no share: how many of the page's sessions, and the engine's reason
	# for the most of them, "" when every session's share is told.
	no_share_note : List(Db.Work) -> Str
	no_share_note = |sessions| {
		gone = List.keep_if(sessions, |w| !(told(w)) and why(w) != "")
		n = List.len(gone)
		total = List.len(List.keep_if(sessions, |w| told(w) or why(w) != ""))
		reasons = List.fold(gone, [], |acc, w| if (List.contains(acc, why(w))) acc else List.append(acc, why(w)))
		top = List.fold(
			reasons,
			{ r: "", k: 0 },
			|a, r| {
				c = List.count_if(gone, |w| why(w) == r)
				if (c > a.k) { r, k: c } else a
			},
		)
		counted = "${U64.to_str(n)} of ${U64.to_str(total)} ${if (total == 1) "session has" else "sessions have"} no share"
		if (n == 0) "" else if (top.k == n) "${counted} - ${top.r}" else "${counted}, ${U64.to_str(top.k)} of them - ${top.r}"
	}

	# The note's whole forms, longest first, for a title row too short for
	# the reason: the note, the count alone ("3 of 4 sessions with no work
	# share"), and the count at its shortest ("3 of 4: no work share"); none
	# when every session's share is told.
	no_share_forms : List(Db.Work) -> List(Str)
	no_share_forms = |sessions| {
		n = List.count_if(sessions, |w| !(told(w)) and why(w) != "")
		total = List.count_if(sessions, |w| told(w) or why(w) != "")
		of = "${U64.to_str(n)} of ${U64.to_str(total)}"
		if (n == 0) [] else [no_share_note(sessions), "${of} ${if (total == 1) "session" else "sessions"} with no work share", "${of}: no work share"]
	}

	# ── the panels' words ────────────────────────────────────────────────
	# the sport and place in words, the way doctor names them
	name : Key -> Str
	name = |k| Sports.place_name(k.sport, k.place)

	# what the page's work is called (core WorkShare.verb)
	verb : Key -> Str
	verb = |k| WorkShare.verb(k.sport)

	# A page's sport and place among its family's work pages `keys`: its
	# name, or where another page of the family has the same name, as a
	# trail run and a virtual run both read running, a sport type other
	# than the family's head in its own words, with its place where the
	# sport does not name it already.
	name_among : Key, List(Key) -> Str
	name_among = |k, keys| {
		plain = name(k)
		clash = List.any(keys, |o| o != k and name(o) == plain)
		own = Sports.words_of(k.sport)
		if (!clash or Sports.canonical(k.sport) == k.sport) plain
		else if (k.place == "" or List.contains(Sports.virtual_types, k.sport)) own
		else if (k.place == "water") "${own} on water"
		else "indoor ${own}"
	}

	# the place's words after a panel's title, where they say more than
	# the work's own word
	named : Key, List(Key) -> Str
	named = |k, keys| if (name_among(k, keys) == verb(k)) "" else " - ${name_among(k, keys)}"

	# the share panel's title, among the family's work pages `keys`; on a
	# Narrow view the same in fewer words
	share_title : Key, List(Key), Bool -> Str
	share_title = |k, keys, narrow| if (narrow) "share ${verb(k)}${named(k, keys)}" else "share of each session ${verb(k)}${named(k, keys)}"

	longest_title : Key -> Str
	longest_title = |k| "longest continuous ${verb(k)}"

	# A page's segment on the kind control: the family's first work page
	# "work share", and each other one only its place, the words that tell it
	# from the first: "indoor", "virtual", "on water", the sport's own first
	# word ("trail"), or its plain name where the sport is the difference
	# ("hiking"); the family's page without a threshold, which draws its
	# fitness, "fitness".
	chip_word : Str, List(Key) -> Str
	chip_word = |kind, keys|
		match key_of(kind) {
			Ok(k) => if (List.first(keys) == Ok(k) or List.len(keys) <= 1) "work share" else place_word(k)
			Err(_) => if (kind == "none") "fitness" else kind
		}

	# the words that tell a work page from its family's first
	place_word : Key -> Str
	place_word = |k| {
		own = Sports.words_of(k.sport)
		parts = Str.split_on(own, " ")
		if (List.contains(Sports.virtual_types, k.sport)) "virtual"
		else if (k.place == "water") "on water"
		else if (k.place != "") k.place
		else if (List.len(parts) > 1) ((List.first(parts)) ?? own)
		else name(k)
	}

	# the work pages' sports and places among a family's pages' kinds
	keys_of : List(Str) -> List(Key)
	keys_of = |kinds| List.keep_oks(kinds, key_of)

	# ── where a session stands ───────────────────────────────────────────
	# the days of a month, YYYY-MM
	month_days : Str -> I64
	month_days = |ym| {
		bytes = Str.to_utf8(ym)
		y = (I64.from_str(Str.from_utf8_lossy(List.take_first(bytes, 4)))) ?? 2001
		m = (I64.from_str(Str.from_utf8_lossy(List.take_first(List.drop_first(bytes, 5), 2)))) ?? 1
		leap = y % 4 == 0 and (y % 100 != 0 or y % 400 == 0)
		if (m == 2) (if (leap) 29 else 28) else if (m == 4 or m == 6 or m == 9 or m == 11) 30 else 31
	}

	# The axis a page's months stand on: the plot's left edge and width,
	# the empty months led before the first, and the months it shows.
	Axis : { plot_l : F32, plot_w : F32, lead : F32, shown : F32 }

	# A day's x on the month axis: inside its month's slot by the day's
	# place in the month, a month's slot centred where the month's bar and
	# value stand. A day whose month the axis does not hold stands nowhere.
	day_x : List(Str), Str, Axis -> Try(F32, [OffAxis])
	day_x = |months, day, ax| {
		bytes = Str.to_utf8(day)
		ym = Str.from_utf8_lossy(List.take_first(bytes, 7))
		dd = (I64.from_str(Str.from_utf8_lossy(List.take_first(List.drop_first(bytes, 8), 2)))) ?? 15
		match List.find_first_index(months, |m| m == ym) {
			Ok(i) => Ok(ax.plot_l + (U64.to_f32(i) + (I64.to_f32(dd) - 0.5) / I64.to_f32(month_days(ym)) + ax.lead) / ax.shown * ax.plot_w)
			Err(_) => Err(OffAxis)
		}
	}

	# A share's height on a panel from `top` to `bot`: 0 % a dot's reach
	# above its foot and 100 % as far under its top, so a dot at either
	# end stays inside the panel.
	share_y : F32, F32, F32 -> F32
	share_y = |top, bot, pct| {
		edge = Marks.dot_r(Data) + 1.0
		bot - edge - (pct / 100.0) * (bot - top - 2.0 * edge)
	}

	share_ticks : F32, F32 -> List(Chart.Tick)
	share_ticks = |top, bot| List.map([0.0, 50.0, 100.0], |p| { v: p, y: share_y(top, bot, p), label: Chart.value_text(p, Percent) })

	# The longest stretch's axis from zero, in whole minutes, for a longest
	# stretch of `secs`: the smallest step of longest_steps that reaches
	# past it in at most two steps, and the top that many steps up: three
	# marks, which a short panel sets a label apart.
	longest_axis : I64 -> { top : I64, step : I64 }
	longest_axis = |secs| {
		cut = |s| { top: I64.max((secs + s - 1) // s, 1) * s, step: s }
		fits = List.keep_if(longest_steps, |s| (cut(s)).top // s <= 2)
		cut((List.first(fits)) ?? 36000)
	}

	# a minute, two, five, ten, fifteen, twenty and thirty, then hours
	longest_steps : List(I64)
	longest_steps = [60, 120, 300, 600, 900, 1200, 1800, 3600, 7200, 10800, 18000, 36000]

	longest_y : F32, F32, { top : I64, step : I64 }, I64 -> F32
	longest_y = |top, bot, ax, secs| {
		edge = Marks.dot_r(Data) + 1.0
		bot - edge - (I64.to_f32(secs) / I64.to_f32(I64.max(ax.top, 1))) * (bot - top - 2.0 * edge)
	}

	# the longest axis's marks from zero, each its time as the work line
	# says one, "15:00", "1:00:00"
	longest_ticks : F32, F32, { top : I64, step : I64 } -> List(Chart.Tick)
	longest_ticks = |top, bot, ax| {
		n = if (ax.step > 0) ax.top // ax.step else 0
		List.map_with_index(
			List.repeat({}, I64.to_u64_try(n + 1) ?? 1),
			|_u, i| {
				s = U64.to_i64_wrap(i) * ax.step
				{ v: I64.to_f32(s), y: longest_y(top, bot, ax, s), label: WorkShare.hms(s) }
			},
		)
	}

	# Each told session's two dots, at its day: its share on the share
	# panel and its longest stretch on the longest panel, the panels'
	# rows as Career lays them.
	Dot : { share : Labels.Pt, longest : Labels.Pt }

	dots : List(Db.Work), List(Str), Axis, { share : { top : F32, bot : F32 }, longest : { top : F32, bot : F32 } } -> List(Dot)
	dots = |sessions, months, ax, rows| {
		shown = List.keep_if(sessions, told)
		lax = longest_axis(List.fold(shown, 0, |a, w| I64.max(a, w.stored.longest_s)))
		List.keep_oks(
			shown,
			|w| {
				v = WorkShare.view(w.stored)
				x = day_x(months, w.day, ax)?
				Ok({ share: { x, y: share_y(rows.share.top, rows.share.bot, F64.to_f32_wrap(v.working_pct)) }, longest: { x, y: longest_y(rows.longest.top, rows.longest.bot, lax, v.longest_s) } })
			},
		)
	}

	# the longest axis a page's sessions draw on
	page_axis : List(Db.Work) -> { top : I64, step : I64 }
	page_axis = |sessions| longest_axis(List.fold(List.keep_if(sessions, told), 0, |a, w| I64.max(a, w.stored.longest_s)))

	# the months of a series that set a new best, by index and value: the
	# first measured month, then each that beat every month before it
	bests_of : List(Db.CareerMonth) -> List({ i : U64, v : I64 })
	bests_of = |months|
		(
			List.fold(
				List.map_with_index(months, |m, i| { m, i }),
				{ run: 0.I64, out: [] },
				|st, x| if (x.m.spine_v > st.run) { run: x.m.spine_v, out: List.append(st.out, { i: x.i, v: x.m.spine_v }) } else st,
			)
		).out
}

# a reading as the fixtures store one: told with `work` of `read` seconds
# and its longest stretch, or with a reason and nothing told
work_at : Str, Str, Str, I64, I64, I64 -> Db.Work
work_at = |day, sport, place, work, read, longest| { id: 0, day, sport, place, stored: { basis: "cadence", reason: "", share_known: Bool.True, working_s: work, resting_s: read - work, longest_s: longest, err_s: 0, longest_err_s: 0, spacing_s: 1, speed: 0.0, speed_known: Bool.False, watts: 0.0, watts_known: Bool.False, hr: 0.0, hr_known: Bool.False } }

unread_at : Str, Str, Str -> Db.Work
unread_at = |day, sport, reason| { id: 0, day, sport, place: "", stored: { basis: "", reason, share_known: Bool.False, working_s: 0, resting_s: 0, longest_s: 0, err_s: 0, longest_err_s: 0, spacing_s: 150, speed: 0.0, speed_known: Bool.False, watts: 0.0, watts_known: Bool.False, hr: 0.0, hr_known: Bool.False } }

# A page for each sport and place with a told share, the most told first:
# a hike beside walks is a page of its own, an indoor ride another, and a
# sport whose every session went unread has none.
expect {
	ws = [work_at("2026-06-02", "Walk", "", 1200, 1500, 600), work_at("2026-06-03", "Hike", "", 3000, 3300, 1800), work_at("2026-06-04", "Walk", "", 1300, 1500, 700), work_at("2026-06-05", "VirtualRide", "indoor", 1700, 1800, 1700), unread_at("2026-06-06", "Swim", "too_sparse")]
	ps = CareerWork.pages(ws)
	List.map(ps, |p| p.kind) == ["work/Walk/", "work/Hike/", "work/VirtualRide/indoor"]
		and List.map(ps, |p| p.fam) == ["Walk", "Walk", "Ride"]
		and CareerWork.key_of("work/VirtualRide/indoor") == Ok({ sport: "VirtualRide", place: "indoor" })
		and CareerWork.key_of("pace") == Err(NotWork) and !(CareerWork.is_work("none"))
}

# A page's words: what its work is called, its place where that says more,
# and its segment on the kind control.
expect {
	run = { sport: "Run", place: "" }
	ride = { sport: "VirtualRide", place: "indoor" }
	walks = [{ sport: "Walk", place: "" }, { sport: "Hike", place: "" }]
	CareerWork.share_title(run, [run], Bool.False) == "share of each session running" and CareerWork.longest_title(run) == "longest continuous running"
		and CareerWork.share_title(ride, [ride], Bool.False) == "share of each session pedalling - indoor cycling" and CareerWork.share_title(ride, [ride], Bool.True) == "share pedalling - indoor cycling"
		and CareerWork.chip_word("work/Hike/", walks) == "hiking" and CareerWork.chip_word("work/Run/", [run]) == "work share" and CareerWork.chip_word("none", []) == "fitness" and CareerWork.chip_word("pace", []) == "pace"
}

# A family's work pages read on the kind control as the first one, "work
# share", and each other by what tells it apart: a treadmill run indoor, a
# virtual run virtual, a trail run trail.
expect {
	keys = CareerWork.keys_of(["pace", "work/Run/", "work/Run/indoor", "work/VirtualRun/", "work/TrailRun/", "none"])
	List.map(["work/Run/", "work/Run/indoor", "work/VirtualRun/", "work/TrailRun/", "none"], |k| CareerWork.chip_word(k, keys)) == ["work share", "indoor", "virtual", "trail", "fitness"]
		and CareerWork.share_title({ sport: "TrailRun", place: "" }, keys, Bool.False) == "share of each session running - trail run"
		and List.len(keys) == 4
}

# Sessions with no share are counted with the engine's reason, never drawn
# as a measured 0 %: three too sparse beside a told swim, and one without
# a stream, which no reason names, left out of the count.
expect {
	swims = [work_at("2026-06-02", "Swim", "", 1500, 2400, 300), unread_at("2026-06-03", "Swim", "too_sparse"), unread_at("2026-06-10", "Swim", "too_sparse"), unread_at("2026-06-17", "Swim", "too_sparse"), unread_at("2026-06-20", "Swim", "no_streams")]
	mixed = List.append(swims, unread_at("2026-06-24", "Swim", "no_signal"))
	CareerWork.no_share_note(swims) == "3 of 4 sessions have no share - swimming or resting: can't tell - the recording's points are too far apart to read"
		and CareerWork.no_share_note(mixed) == "4 of 5 sessions have no share, 3 of them - swimming or resting: can't tell - the recording's points are too far apart to read"
		and CareerWork.no_share_note(List.take_first(swims, 1)) == ""
		and !(Str.contains(CareerWork.no_share_note(mixed), "0 %"))
		and CareerWork.no_share_forms(mixed) == [CareerWork.no_share_note(mixed), "4 of 5 sessions with no work share", "4 of 5: no work share"]
		and CareerWork.no_share_forms(List.take_first(swims, 1)) == []
}

# A day stands inside its month's slot by its place in the month, and a
# day off the axis stands nowhere.
expect {
	ax = { plot_l: 100.0, plot_w: 300.0, lead: 0.0, shown: 3.0 }
	ms = ["2026-04", "2026-05", "2026-06"]
	first = (CareerWork.day_x(ms, "2026-05-01", ax)) ?? 0.0
	last = (CareerWork.day_x(ms, "2026-05-31", ax)) ?? 0.0
	first > 200.0 and first < 205.0 and last > 295.0 and last < 300.0
		and CareerWork.day_x(ms, "2026-07-01", ax) == Err(OffAxis)
		and CareerWork.month_days("2024-02") == 29 and CareerWork.month_days("2026-02") == 28 and CareerWork.month_days("2026-11") == 30
}

# The longest stretch's axis runs from zero in round steps, at most two
# of them, labelled as the work line says a time.
expect {
	short = CareerWork.longest_axis(70)
	long = CareerWork.longest_axis(2101)
	hours = CareerWork.longest_axis(5400)
	short == { top: 120, step: 60 } and long == { top: 2400, step: 1200 } and hours == { top: 7200, step: 3600 }
		and List.map(CareerWork.longest_ticks(0.0, 100.0, long), |t| t.label) == ["0:00", "20:00", "40:00"]
		and List.map(CareerWork.share_ticks(0.0, 100.0), |t| t.label) == ["0 %", "50 %", "100 %"]
}

# A share at either end stays inside its panel, the higher share higher.
expect {
	top = CareerWork.share_y(10.0, 60.0, 100.0)
	bot = CareerWork.share_y(10.0, 60.0, 0.0)
	top > 10.0 and bot < 60.0 and top < bot
}
