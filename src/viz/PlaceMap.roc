PlaceMap :: [].{
	# The map of the athlete's own places with the list of places (MapList,
	# MapPicker), as pure geometry: the camera that fits a set of places, the
	# dots and the groups they make at a camera, the labels that keep clear
	# of them, the views a click into a group steps through, and the eased
	# moves between two cameras. Points are Web Mercator metres from the
	# map's origin and cameras are Geo's ({ cx, cy, mpp }), held here as
	# their own records so the module imports nothing and its expects run
	# alone.

	Cam : { cx : F32, cy : F32, mpp : F32 }

	Rect : { x : F32, y : F32, w : F32, h : F32 }

	Pt : { x : F32, y : F32 }

	# A place as the map draws it: its index among the places, where its
	# routes gather, its sessions, and where it stands in the list's order
	# (home first, then newest, or a filter's ranking), which a group's
	# members keep.
	Spot : { place : U64, at : Pt, n : U64, order : U64 }

	radius : F64
	radius = 6378137.0

	# the projected world's width, in metres
	world : F32
	world = 40075016.0

	to_screen : Cam, Rect, Pt -> Pt
	to_screen = |c, r, p| { x: r.x + r.w / 2.0 + (p.x - c.cx) / c.mpp, y: r.y + r.h / 2.0 - (p.y - c.cy) / c.mpp }

	to_world : Cam, Rect, F32, F32 -> Pt
	to_world = |c, r, sx, sy| { x: c.cx + (sx - r.x - r.w / 2.0) * c.mpp, y: c.cy - (sy - r.y - r.h / 2.0) * c.mpp }

	# ── the ground under a projected point ─────────────────────────────────
	# Web Mercator stretches the ground by the secant of the latitude, so a
	# distance on the ground at a projected height y (absolute, the origin's
	# height added) spans that distance times cosh(y / R) in projected metres:
	# the latitude is atan(sinh(y / R)), and its secant is cosh(y / R).
	e : F64
	e = 2.718281828459045

	stretch : F64 -> F64
	stretch = |y| {
		u = F64.pow(e, y / radius)
		(u + 1.0 / u) / 2.0
	}

	# the latitude in degrees at a projected height
	lat_of : F64 -> F64
	lat_of = |y| {
		u = F64.pow(e, y / radius)
		F64.atan((u - 1.0 / u) / 2.0) * 180.0 / 3.141592653589793
	}

	# a ground distance in metres as projected metres at a latitude
	projected : F64, F64 -> F32
	projected = |metres, lat| {
		c = F32.cos(F64.to_f32_wrap(lat * 3.141592653589793 / 180.0))
		F64.to_f32_wrap(metres) / F32.max(0.01, c)
	}

	# ── the antimeridian ───────────────────────────────────────────────────
	# Places on both sides of the antimeridian read as one region when the
	# map runs across it: the widest gap between the places' longitudes is
	# the one the map leaves out. `seam` is the east edge of the places
	# carried a world east to close that gap, every place at or west of it
	# moving; with the widest gap already across the antimeridian, no place
	# moves.
	seam : List(F32) -> Try(F32, [Unwrapped])
	seam = |xs| {
		sorted = List.sort_with(xs, |a, b| if (a < b) Before else if (a > b) After else Same)
		pairs = List.map2(List.drop_last(sorted, 1), List.drop_first(sorted, 1), |a, b| { at: a, gap: b - a })
		around = match (List.first(sorted), List.last(sorted)) {
			(Ok(lo), Ok(hi)) => lo + world - hi
			_ => world
		}
		gapped = List.fold(pairs, { gap: around, at: 0.0, found: Bool.False }, |best, p| if (p.gap > best.gap) { gap: p.gap, at: p.at, found: Bool.True } else best)
		if (gapped.found) Ok(gapped.at) else Err(Unwrapped)
	}

	# a point carried across the seam when it lies at or west of it
	across : Try(F32, [Unwrapped]), Pt -> Pt
	across = |s, p|
		match s {
			Ok(edge) => if (p.x <= edge) { ..p, x: p.x + world } else p
			Err(_) => p
		}

	# ── dots ───────────────────────────────────────────────────────────────
	# A dot's radius grows with the square root of its sessions, so its area
	# reads as how much was done there.
	dot_r : U64 -> F32
	dot_r = |n| 3.0 + 1.5 * F32.sqrt(U64.to_f32(n))

	# ── fitting a camera ───────────────────────────────────────────────────
	# The camera that shows every spot with room for its dot: padded by
	# `pad` plus the largest dot's radius on each side, and never closer than
	# `floor_m` of ground across the rectangle at the spots' mean latitude,
	# so one city opens among its neighbours rather than as a street map and
	# an athlete who trains in one country gets that country. `oy` is the
	# origin's projected height. No spot fits the whole world.
	pad : F32
	pad = 28.0

	floor_m : F64
	floor_m = 450000.0

	fit : List(Spot), F64, Rect -> Cam
	fit = |spots, oy, r|
		if List.is_empty(spots) {
			{ cx: 0.0, cy: 0.0 - F64.to_f32_wrap(oy), mpp: world / F32.max(1.0, r.w) }
		} else {
			x0 = List.fold(spots, 1.0e30, |a, s| F32.min(a, s.at.x))
			x1 = List.fold(spots, -1.0e30, |a, s| F32.max(a, s.at.x))
			y0 = List.fold(spots, 1.0e30, |a, s| F32.min(a, s.at.y))
			y1 = List.fold(spots, -1.0e30, |a, s| F32.max(a, s.at.y))
			lat = List.fold(spots, 0.0, |a, s| a + lat_of(oy + F32.to_f64(s.at.y))) / U64.to_f64(List.len(spots))
			least = projected(floor_m, lat)
			sx = F32.max(x1 - x0, least)
			sy = F32.max(y1 - y0, least * r.h / F32.max(1.0, r.w))
			room = pad + dot_r(List.fold(spots, 0, |a, s| U64.max(a, s.n)))
			mpp = F32.max(sx / F32.max(1.0, r.w - 2.0 * room), sy / F32.max(1.0, r.h - 2.0 * room))
			{ cx: (x0 + x1) / 2.0, cy: (y0 + y1) / 2.0, mpp: F32.min(mpp, widest(r)) }
		}

	# the widest the map goes: the whole world across the rectangle
	widest : Rect -> F32
	widest = |r| world / F32.max(1.0, r.w)

	# the closest the wheel takes the map: `floor_m` of ground across the
	# rectangle at the camera's latitude
	closest : Cam, F64, Rect -> F32
	closest = |c, oy, r| projected(floor_m, lat_of(oy + F32.to_f64(c.cy))) / F32.max(1.0, r.w)

	# the camera zoomed by `factor` (above 1 closer) keeping the point under
	# (sx, sy) under it, held between the closest and the widest
	zoom_at : Cam, F64, Rect, F32, F32, F32 -> Cam
	zoom_at = |c, oy, r, factor, sx, sy| {
		w = to_world(c, r, sx, sy)
		mpp = F32.max(closest(c, oy, r), F32.min(widest(r), c.mpp / factor))
		{ cx: w.x - (sx - r.x - r.w / 2.0) * mpp, cy: w.y + (sy - r.y - r.h / 2.0) * mpp, mpp }
	}

	# The camera a drag of (dx, dy) screen pixels carries with the cursor,
	# held so it never carries the box around the spots out of the
	# rectangle: the box's nearest edge stays `pad` inside. The wheel zooms
	# at the pointer with no such hold, so a camera already past it is
	# carried back by the hand alone, never moved to the box in one step.
	pan : Cam, List(Spot), Rect, F32, F32 -> Cam
	pan = |c, spots, r, dx, dy| {
		to = { ..c, cx: c.cx - dx * c.mpp, cy: c.cy + dy * c.mpp }
		if List.is_empty(spots) {
			to
		} else {
			half_w = F32.max(0.0, r.w / 2.0 - pad) * c.mpp
			half_h = F32.max(0.0, r.h / 2.0 - pad) * c.mpp
			x0 = F32.min(c.cx, List.fold(spots, 1.0e30, |a, s| F32.min(a, s.at.x)) - half_w)
			x1 = F32.max(c.cx, List.fold(spots, -1.0e30, |a, s| F32.max(a, s.at.x)) + half_w)
			y0 = F32.min(c.cy, List.fold(spots, 1.0e30, |a, s| F32.min(a, s.at.y)) - half_h)
			y1 = F32.max(c.cy, List.fold(spots, -1.0e30, |a, s| F32.max(a, s.at.y)) + half_h)
			{ ..to, cx: F32.max(x0, F32.min(x1, to.cx)), cy: F32.max(y0, F32.min(y1, to.cy)) }
		}
	}

	# ── groups ─────────────────────────────────────────────────────────────
	# Dots that would overlap at a camera are one group: two whose centres
	# stand closer than their radii and `apart` become one, its sessions
	# summed, its centre their session-weighted mean and its radius that of
	# the summed sessions; merging repeats, largest first, until no two
	# overlap. A group's members keep the list's order, and its lead is its
	# member with the most sessions, the first in the list's order of a tie.
	apart : F32
	apart = 2.0

	Group : { members : List(U64), orders : List(U64), lead : U64, lead_n : U64, n : U64, x : F32, y : F32, r : F32 }

	groups : Cam, Rect, List(Spot) -> List(Group)
	groups = |c, r, spots| {
		start = List.map(
			spots,
			|s| {
				p = to_screen(c, r, s.at)
				{ members: [s.place], orders: [s.order], lead: s.place, lead_n: s.n, n: s.n, x: p.x, y: p.y, r: dot_r(s.n) }
			},
		)
		merged(start)
	}

	# the groups after every overlap is merged, largest first
	merged : List(Group) -> List(Group)
	merged = |gs| {
		sorted = List.sort_with(gs, |a, b| if (a.n > b.n) Before else if (a.n < b.n) After else if (first(a.orders) < first(b.orders)) Before else After)
		n = List.len(sorted)
		var $pair = Err(NoPair)
		var $i = 0
		while $i < n {
			a = List.get(sorted, $i) ?? empty_group
			var $j = $i + 1
			while $j < n {
				b = List.get(sorted, $j) ?? empty_group
				dx = a.x - b.x
				dy = a.y - b.y
				if F32.sqrt(dx * dx + dy * dy) < a.r + b.r + apart {
					$pair = Ok({ i: $i, j: $j })
					$j = n
					$i = n
				} else {
					$j = $j + 1
				}
			}
			$i = $i + 1
		}
		match $pair {
			Err(_) => sorted
			Ok(p) => {
				a = List.get(sorted, p.i) ?? empty_group
				b = List.get(sorted, p.j) ?? empty_group
				merged(List.append(List.drop_if(List.map_with_index(sorted, |g, k| { g, k }), |x| x.k == p.i or x.k == p.j).map(|x| x.g), join(a, b)))
			}
		}
	}

	empty_group : Group
	empty_group = { members: [], orders: [], lead: 0, lead_n: 0, n: 0, x: 0.0, y: 0.0, r: 0.0 }

	first : List(U64) -> U64
	first = |xs| (List.first(xs)) ?? 0

	# two groups as one, their members in the list's order
	join : Group, Group -> Group
	join = |a, b| {
		n = a.n + b.n
		w = U64.to_f32(U64.max(n, 1))
		both = List.sort_with(List.concat(List.map2(a.members, a.orders, |m, o| { m, o }), List.map2(b.members, b.orders, |m, o| { m, o })), |p, q| if (p.o < q.o) Before else if (p.o > q.o) After else Same)
		lead = if (b.lead_n > a.lead_n or (b.lead_n == a.lead_n and first(b.orders) < first(a.orders))) { lead: b.lead, lead_n: b.lead_n } else { lead: a.lead, lead_n: a.lead_n }
		{ members: List.map(both, |p| p.m), orders: List.map(both, |p| p.o), lead: lead.lead, lead_n: lead.lead_n, n, x: (a.x * U64.to_f32(a.n) + b.x * U64.to_f32(b.n)) / w, y: (a.y * U64.to_f32(a.n) + b.y * U64.to_f32(b.n)) / w, r: dot_r(n) }
	}

	# the group holding a place
	group_of : List(Group), U64 -> Try(Group, [NotShown])
	group_of = |gs, place| List.find_first(gs, |g| List.contains(g.members, place)).map_err(|_| NotShown)

	# The group a point lies on, its edge widened by `reach` so a small dot
	# takes a pointer near it; of two, the one whose edge is nearer.
	reach : F32
	reach = 5.0

	hit : List(Group), F32, F32 -> Try(Group, [Sea])
	hit = |gs, x, y| {
		near = List.keep_oks(
			gs,
			|g| {
				d = F32.sqrt((g.x - x) * (g.x - x) + (g.y - y) * (g.y - y)) - g.r
				if (d < reach) Ok({ g, d }) else Err(Far)
			},
		)
		match List.first(List.sort_with(near, |a, b| if (a.d < b.d) Before else if (a.d > b.d) After else Same)) {
			Ok(best) => Ok(best.g)
			Err(_) => Err(Sea)
		}
	}

	# whether a point stands on the map, `inset` inside its edges
	inset : F32
	inset = 12.0

	shows : Cam, Rect, Pt -> Bool
	shows = |c, r, p| {
		s = to_screen(c, r, p)
		s.x > r.x + inset and s.x < r.x + r.w - inset and s.y > r.y + inset and s.y < r.y + r.h - inset
	}

	# ── labels ─────────────────────────────────────────────────────────────
	# A label on a plate beside its dot: the highlighted and open groups
	# always (`must`, in that order), then at most `extra` more, the largest
	# groups whose label keeps clear of every dot, count and label already
	# placed. A label tries the right of its dot, then the left, then above
	# and below, its text cut between whole letters to the room on that side
	# and its plate kept inside the map; a group whose dot lies wholly off
	# the map takes no label. `text_of` names a group (its lead, and the
	# count of the rest), `measure` gives a text's width, and `counts` are
	# the boxes of the counts drawn inside the groups.
	extra : U64
	extra = 3

	plate_h : F32
	plate_h = 17.0

	# the plate's room either side of its text, and the gap from the dot
	plate_pad : F32
	plate_pad = 3.0

	gap : F32
	gap = 6.0

	# the narrowest a cut label may be
	least_w : F32
	least_w = 36.0

	Label : { group : U64, box : Rect, text : Str, must : Bool }

	labels : { groups : List(Group), rect : Rect, must : List(U64), text_of : Group -> Str, measure : Str -> F32, counts : List(Rect) } -> List(Label)
	labels = |a| {
		gs = List.map_with_index(a.groups, |g, i| { g, i })
		dots = List.map(gs, |x| { i: x.i, box: { x: x.g.x - x.g.r, y: x.g.y - x.g.r, w: 2.0 * x.g.r, h: 2.0 * x.g.r } })
		by_size = List.sort_with(gs, |p, q| if (p.g.n > q.g.n) Before else if (p.g.n < q.g.n) After else if (p.i < q.i) Before else After)
		order = List.fold(
			List.concat(List.keep_oks(a.must, |i| List.get(gs, i)), by_size),
			[],
			|acc, x| if (List.any(acc, |y| y.i == x.i)) acc else List.append(acc, x),
		)
		walk = List.fold(
			order,
			{ out: [], extras: 0 },
			|acc, x| {
				must = List.contains(a.must, x.i)
				g = x.g
				off = g.x < a.rect.x - g.r or g.x > a.rect.x + a.rect.w + g.r or g.y < a.rect.y - g.r or g.y > a.rect.y + a.rect.h + g.r
				if off or (!must and acc.extras >= extra) {
					acc
				} else {
					taken = List.concat(List.keep_oks(dots, |d| if (d.i == x.i) Err(Own) else Ok(d.box)), List.concat(a.counts, List.map(acc.out, |l| l.box)))
					name = a.text_of
					spots = candidates(g, name(g), a.rect, a.measure)
					clear = List.find_first(spots, |s| !(List.any(taken, |t| meets(s.box, t))))
					pick = match clear {
						Ok(s) => Ok(s)
						Err(_) => if (must) List.first(spots).map_err(|_| NoRoom) else Err(NoRoom)
					}
					match pick {
						Ok(s) => { out: List.append(acc.out, { group: x.i, box: s.box, text: s.text, must }), extras: if (must) acc.extras else acc.extras + 1 }
						Err(_) => acc
					}
				}
			},
		)
		walk.out
	}

	# the spots a group's label may take, in the order tried, each with its
	# text cut to the room it has there
	candidates : Group, Str, Rect, (Str -> F32) -> List({ box : Rect, text : Str })
	candidates = |g, text, r, measure| {
		lo_x = r.x + 4.0
		hi_x = r.x + r.w - 4.0
		lo_y = r.y + 2.0
		hi_y = r.y + r.h - 2.0
		mid_y = F32.max(lo_y, F32.min(hi_y - plate_h, g.y - plate_h / 2.0))
		spot = |x_from, x_to, y, side| {
			room = x_to - x_from - 2.0 * plate_pad
			if room < least_w or y < lo_y or y + plate_h > hi_y {
				Err(NoRoom)
			} else {
				t = cut(text, room, measure)
				w = measure(t) + 2.0 * plate_pad
				x = match side {
					Right => x_from
					Left => x_to - w
					Mid => F32.max(lo_x, F32.min(hi_x - w, g.x - w / 2.0))
				}
				Ok({ box: { x, y, w, h: plate_h }, text: t })
			}
		}
		List.keep_oks(
			[
				spot(g.x + g.r + gap, hi_x, mid_y, Right),
				spot(lo_x, g.x - g.r - gap, mid_y, Left),
				spot(lo_x, hi_x, g.y - g.r - gap - plate_h, Mid),
				spot(lo_x, hi_x, g.y + g.r + gap, Mid),
			],
			|s| s,
		)
	}

	meets : Rect, Rect -> Bool
	meets = |a, b| a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h

	# ── whole letters ──────────────────────────────────────────────────────
	# A text cut with three dots to a width, between whole letters: a UTF-8
	# sequence is dropped whole, and a combining mark with the letter it
	# sits on, so an accented name never ends in half a character or a
	# letter stripped of its accent.
	cut : Str, F32, (Str -> F32) -> Str
	cut = |s, w, measure| if (measure(s) <= w) s else dotted(s, w, measure)

	# the text less a letter at a time until it fits with its three dots
	dotted : Str, F32, (Str -> F32) -> Str
	dotted = |s, w, measure| {
		shorter = Str.trim_end(Str.from_utf8_lossy(drop_letter(Str.to_utf8(s))))
		if (shorter == "") "..." else if (measure("${shorter}...") <= w) "${shorter}..." else dotted(shorter, w, measure)
	}

	# the bytes less their last letter: the last scalar, and while it was a
	# combining mark (U+0300 to U+036F) the scalar before it too
	drop_letter : List(U8) -> List(U8)
	drop_letter = |bs| {
		n = List.len(bs)
		var $at = n
		var $done = Bool.False
		while !$done and $at > 0 {
			var $k = $at - 1
			while $k > 0 and is_tail(List.get(bs, $k) ?? 0) {
				$k = $k - 1
			}
			lead = List.get(bs, $k) ?? 0
			second = List.get(bs, $k + 1) ?? 0
			mark = (lead == 0xCC) or (lead == 0xCD and second < 0xB0)
			$at = $k
			$done = !mark
		}
		List.take_first(bs, $at)
	}

	is_tail : U8 -> Bool
	is_tail = |b| b >= 0x80 and b < 0xC0

	# the bytes less their first letter, for a field that keeps the end of
	# what was typed in view
	drop_first_letter : List(U8) -> List(U8)
	drop_first_letter = |bs| {
		n = List.len(bs)
		var $k = if (n > 0) 1 else 0
		var $go = Bool.True
		while $go and $k < n {
			b = List.get(bs, $k) ?? 0
			next = List.get(bs, $k + 1) ?? 0
			if is_tail(b) {
				$k = $k + 1
			} else if b == 0xCC or (b == 0xCD and next < 0xB0) {
				$k = $k + 2
			} else {
				$go = Bool.False
			}
		}
		List.drop_first(bs, $k)
	}

	# ── the views a click into a group steps through ───────────────────────
	# The map's camera at rest (`view`), the athlete's own view, which the
	# map returns to when a typed filter is cleared (`own`), and the views a
	# click into a group pushed (`back`). A click into a group pushes the
	# view on screen and makes the group's fit the athlete's own; stepping
	# out pops it back; a highlight carried off the map, or a fresh opening,
	# clears the history.
	Views : { view : Cam, own : Cam, back : List(Cam) }

	views_at : Cam -> Views
	views_at = |c| { view: c, own: c, back: [] }

	into : Views, Cam -> Views
	into = |v, c| { view: c, own: c, back: List.append(v.back, v.view) }

	out : Views -> Try(Views, [Top])
	out = |v|
		match List.last(v.back) {
			Ok(c) => Ok({ view: c, own: c, back: List.drop_last(v.back, 1) })
			Err(_) => Err(Top)
		}

	# What a typed filter does to the view: a query that matches moves it
	# to the matches' fit, one cleared returns to the athlete's own, and one
	# that matches nothing leaves it.
	filtered : Views, Str, List(Spot), F64, Rect -> Views
	filtered = |v, query, matched, oy, r|
		if Str.trim(query) == "" {
			{ ..v, view: v.own }
		} else if List.is_empty(matched) {
			v
		} else {
			{ ..v, view: fit(matched, oy, r) }
		}

	# A highlight carried to a place the map does not show steps the map
	# back out to every place listed, and the history clears; one the map
	# shows leaves it.
	followed : Views, Pt, List(Spot), Bool, F64, Rect -> Views
	followed = |v, at, listed, typed, oy, r|
		if shows(v.view, r, at) {
			v
		} else {
			c = fit(listed, oy, r)
			{ view: c, own: if (typed) v.own else c, back: [] }
		}

	# ── moves ──────────────────────────────────────────────────────────────
	# A camera move eases by smoothstep (3t^2 - 2t^3): its centre in a
	# straight line and its scale geometrically, so a zoom reads at an even
	# pace. A move between two views takes `move_ms`, a step into a group
	# `group_ms`, and opening a place `leave_ms`.
	move_ms : F32
	move_ms = 260.0

	group_ms : F32
	group_ms = 300.0

	leave_ms : F32
	leave_ms = 340.0

	ease : F32 -> F32
	ease = |t0| {
		t = F32.max(0.0, F32.min(1.0, t0))
		t * t * (3.0 - 2.0 * t)
	}

	tween : Cam, Cam, F32 -> Cam
	tween = |a, b, t| {
		k = ease(t)
		{ cx: a.cx + (b.cx - a.cx) * k, cy: a.cy + (b.cy - a.cy) * k, mpp: a.mpp * F32.pow(b.mpp / a.mpp, k) }
	}

	# Opening a place from the map: the chosen point moves in a straight
	# line from where it stood on screen at the start (`from`) to the map's
	# centre, while the scale grows geometrically to show about `leave_m`
	# of ground across, both eased.
	leave_m : F64
	leave_m = 80000.0

	leave_mpp : Pt, F64, Rect -> F32
	leave_mpp = |at, oy, r| projected(leave_m, lat_of(oy + F32.to_f64(at.y))) / F32.max(1.0, r.w)

	leaving : Cam, Rect, Pt, F32, F32 -> Cam
	leaving = |from, r, at, end_mpp, t| {
		k = ease(t)
		s0 = to_screen(from, r, at)
		mx = r.x + r.w / 2.0
		my = r.y + r.h / 2.0
		sx = s0.x + (mx - s0.x) * k
		sy = s0.y + (my - s0.y) * k
		mpp = from.mpp * F32.pow(end_mpp / from.mpp, k)
		{ cx: at.x - (sx - mx) * mpp, cy: at.y + (sy - my) * mpp, mpp }
	}

	# the panel's opacity while a place opens: whole, then falling to
	# nothing over the last `fade_share` of the move
	fade_share : F32
	fade_share = 0.45

	panel_alpha : F32 -> F32
	panel_alpha = |t| if (t <= 1.0 - fade_share) 1.0 else F32.max(0.0, 1.0 - (t - (1.0 - fade_share)) / fade_share)
}

spot : U64, F32, F32, U64 -> PlaceMap.Spot
spot = |place, x, y, n| { place, at: { x, y }, n, order: place }

near : F32, F32 -> Bool
near = |a, b| (a - b).abs() <= F32.max(0.01, b.abs() * 0.0001)

box : PlaceMap.Rect
box = { x: 100.0, y: 50.0, w: 900.0, h: 500.0 }

# a measure of six points a byte, which the labels and the cut read
six : Str -> F32
six = |s| 6.0 * U64.to_f32(Str.count_utf8_bytes(s))

# A dot's radius grows with the root of its sessions: 64 sessions draw 15,
# two draw a little over 5, one 4.5.
expect near(PlaceMap.dot_r(64), 15.0) and near(PlaceMap.dot_r(2), 5.12132) and near(PlaceMap.dot_r(1), 4.5)

# The fit holds every spot with the pad and the largest dot's radius clear
# on every side: a spread wider than the floor fits its spread, and its
# tighter axis has that room exactly.
expect {
	ss = [spot(0, -5000000.0, 0.0, 64), spot(1, 5000000.0, 1000000.0, 2)]
	c = PlaceMap.fit(ss, 0.0, box)
	room = PlaceMap.pad + PlaceMap.dot_r(64)
	a = PlaceMap.to_screen(c, box, { x: -5000000.0, y: 0.0 })
	b = PlaceMap.to_screen(c, box, { x: 5000000.0, y: 1000000.0 })
	near(a.x, box.x + room) and near(b.x, box.x + box.w - room) and a.y < box.y + box.h - room and b.y > box.y + room and near(c.cx, 0.0) and near(c.cy, 500000.0)
}

# One city, or a few close together, opens on 450 km of ground across:
# 450 km at the equator, and more projected metres toward the poles, by the
# secant of the latitude (60 degrees north, twice as many).
expect {
	one = PlaceMap.fit([spot(0, 0.0, 0.0, 9)], 0.0, box)
	room = PlaceMap.pad + PlaceMap.dot_r(9)
	across = one.mpp * (box.w - 2.0 * room)
	y60 = 8399737.89
	north = PlaceMap.fit([spot(0, 0.0, 0.0, 9)], y60, box)
	across >= 450000.0 and across <= 520000.0 and near(north.mpp / one.mpp, 2.0) and near(F64.to_f32_wrap(PlaceMap.lat_of(y60)), 60.0)
}

# The floor rules only where the spread is smaller: two cities 300 km
# apart get the floor, 3000 km apart their spread; and no fit is wider
# than the whole world across the map.
expect {
	close = PlaceMap.fit([spot(0, 0.0, 0.0, 1), spot(1, 300000.0, 0.0, 1)], 0.0, box)
	far = PlaceMap.fit([spot(0, 0.0, 0.0, 1), spot(1, 3000000.0, 0.0, 1)], 0.0, box)
	room = PlaceMap.pad + PlaceMap.dot_r(1)
	world = PlaceMap.fit([spot(0, -30000000.0, 0.0, 1), spot(1, 30000000.0, 0.0, 1)], 0.0, box)
	near(close.mpp, (PlaceMap.fit([spot(0, 150000.0, 0.0, 1)], 0.0, box)).mpp) and close.mpp * box.w >= 450000.0 and near(far.mpp * (box.w - 2.0 * room), 3000000.0) and near(world.mpp, PlaceMap.widest(box))
}

# Dots that overlap at a camera are one group, its sessions summed, its
# centre their session-weighted mean, its radius that of the sum and its
# members in the list's order; dots apart by more than their radii and two
# points stay apart; merging repeats until no two overlap, so a chain
# closes into one group.
expect {
	c = { cx: 0.0, cy: 0.0, mpp: 1.0 }
	r = { x: 0.0, y: 0.0, w: 1000.0, h: 1000.0 }
	apart = PlaceMap.groups(c, r, [spot(0, 0.0, 0.0, 4), spot(1, 100.0, 0.0, 4)])
	pair = PlaceMap.groups(c, r, [{ ..spot(0, 0.0, 0.0, 1), order: 1 }, { ..spot(1, 6.0, 0.0, 3), order: 0 }])
	chain = PlaceMap.groups(c, r, [spot(0, 0.0, 0.0, 1), spot(1, 6.0, 0.0, 1), spot(2, 12.0, 0.0, 1), spot(3, 18.0, 0.0, 1)])
	g = (List.first(pair)) ?? PlaceMap.empty_group
	List.len(apart) == 2 and List.len(pair) == 1 and g.members == [1, 0] and g.n == 4 and g.lead == 1 and near(g.x, 500.0 + 4.5) and near(g.r, PlaceMap.dot_r(4))
		and List.len(chain) == 1 and ((List.first(chain)) ?? PlaceMap.empty_group).members == [0, 1, 2, 3]
}

# Grouping depends on the camera: the same two places are one group from
# far out and two closer in.
expect {
	r = { x: 0.0, y: 0.0, w: 1000.0, h: 1000.0 }
	ss = [spot(0, 0.0, 0.0, 9), spot(1, 100000.0, 0.0, 2)]
	List.len(PlaceMap.groups({ cx: 0.0, cy: 0.0, mpp: 10000.0 }, r, ss)) == 1 and List.len(PlaceMap.groups({ cx: 0.0, cy: 0.0, mpp: 1000.0 }, r, ss)) == 2
}

# A point on a dot, or within reach of its edge, takes its group; a point
# on the sea takes none; of two in reach, the nearer edge wins.
expect {
	c = { cx: 0.0, cy: 0.0, mpp: 1.0 }
	r = { x: 0.0, y: 0.0, w: 1000.0, h: 1000.0 }
	gs = PlaceMap.groups(c, r, [spot(0, 0.0, 0.0, 4), spot(1, 30.0, 0.0, 1)])
	at = |x, y| (PlaceMap.hit(gs, x, y)).map_ok(|g| g.members)
	at(500.0, 500.0) == Ok([0]) and at(500.0, 500.0 + 6.0 + 4.0) == Ok([0]) and at(500.0, 500.0 + 6.0 + 6.0) == Err(Sea) and at(528.0, 500.0) == Ok([1]) and at(800.0, 800.0) == Err(Sea)
}

# The highlighted and open groups are always labelled, before any other;
# at most three more follow, the largest first, each clear of every dot,
# count and label; a label that would leave the map takes the dot's left,
# and a group wholly off the map takes none.
expect {
	c = { cx: 0.0, cy: 0.0, mpp: 1.0 }
	r = { x: 0.0, y: 0.0, w: 1000.0, h: 600.0 }
	ss = [spot(0, -400.0, 0.0, 1), spot(1, -200.0, 100.0, 50), spot(2, 0.0, -100.0, 40), spot(3, 200.0, 0.0, 30), spot(4, 300.0, 200.0, 20), spot(5, 485.0, 0.0, 10), spot(6, 5000.0, 0.0, 99)]
	gs = PlaceMap.groups(c, r, ss)
	idx = |p| (List.find_first_index(gs, |g| List.contains(g.members, p))) ?? 99
	ls = PlaceMap.labels({ groups: gs, rect: r, must: [idx(0)], text_of: |g| "place ${U64.to_str(g.lead)}", measure: six, counts: [] })
	got = List.map(ls, |l| l.text)
	right_of_5 = (List.find_first(ls, |l| l.text == "place 5")).map_ok(|l| l.box.x + l.box.w <= 485.0 + 500.0 - PlaceMap.dot_r(10))
	List.first(got) == Ok("place 0") and List.len(ls) == 4 and !(List.contains(got, "place 6")) and List.contains(got, "place 1")
		and List.all(ls, |a| List.all(ls, |b| a.group == b.group or !(PlaceMap.meets(a.box, b.box))))
		and List.all(ls, |l| List.all(gs, |g| !(PlaceMap.meets(l.box, { x: g.x - g.r, y: g.y - g.r, w: 2.0 * g.r, h: 2.0 * g.r }))))
		and List.all(ls, |l| l.box.x >= r.x and l.box.x + l.box.w <= r.x + r.w and l.box.y >= r.y and l.box.y + l.box.h <= r.y + r.h)
		and right_of_5 != Ok(Bool.False)
}

# A must-label with no clear room on the right takes the left, then above
# or below; a long name is cut between whole letters to the room it has.
expect {
	c = { cx: 0.0, cy: 0.0, mpp: 1.0 }
	r = { x: 0.0, y: 0.0, w: 300.0, h: 200.0 }
	gs = PlaceMap.groups(c, r, [spot(0, 0.0, 0.0, 4), spot(1, 30.0, 0.0, 4)])
	ls = PlaceMap.labels({ groups: gs, rect: r, must: [0], text_of: |_| "Santiago de Compostela", measure: six, counts: [] })
	match List.first(ls) {
		Ok(l) => l.box.x + l.box.w <= 150.0 and Str.ends_with(l.text, "...") and l.box.x >= 4.0
		Err(_) => Bool.False
	}
}

# A cut drops whole letters: an accented letter whole, a combining mark
# with its letter, and never half a sequence; the field drops its first
# letter the same way.
expect {
	w = |s| 6.0 * U64.to_f32(List.len(List.keep_if(Str.to_utf8(s), |b| b < 0x80 or b >= 0xC0)))
	PlaceMap.cut("São Paulo", 48.0, w) == "São P..." and PlaceMap.cut("Bogotá", 30.0, w) == "Bo..." and PlaceMap.cut("Zürich", 30.0, w) == "Zü..." and PlaceMap.cut("São Paulo", 54.0, w) == "São Paulo"
		and PlaceMap.cut("Cafe\u(0301)s", 30.0, w) == "Ca..." and PlaceMap.cut("Lisbon", 100.0, w) == "Lisbon"
		and Str.from_utf8_lossy(PlaceMap.drop_letter(Str.to_utf8("Malmö"))) == "Malm" and Str.from_utf8_lossy(PlaceMap.drop_letter(Str.to_utf8("Cafe\u(0301)"))) == "Caf"
		and Str.from_utf8_lossy(PlaceMap.drop_first_letter(Str.to_utf8("Ølstykke"))) == "lstykke" and Str.from_utf8_lossy(PlaceMap.drop_first_letter(Str.to_utf8("e\u(0301)te"))) == "te"
}

# A click into a group pushes the view on screen and makes the group's fit
# the athlete's own; stepping out pops back one view at a time, and with
# nothing pushed there is nothing to pop.
expect {
	a = { cx: 0.0, cy: 0.0, mpp: 100.0 }
	b = { cx: 10.0, cy: 0.0, mpp: 10.0 }
	c = { cx: 12.0, cy: 1.0, mpp: 1.0 }
	v = PlaceMap.into(PlaceMap.into(PlaceMap.views_at(a), b), c)
	o1 = PlaceMap.out(v)
	o2 = o1.map_ok(|x| PlaceMap.out(x))
	v.view == c and v.own == c and v.back == [a, b] and o1.map_ok(|x| x.view) == Ok(b) and o1.map_ok(|x| x.own) == Ok(b)
		and (
			match o2 {
				Ok(Ok(x)) => x.view == a and x.back == [] and PlaceMap.out(x) == Err(Top)
				_ => Bool.False
			}
		)
}

# Typing moves the view to the matches' fit and clearing returns it to the
# athlete's own; a query that matches nothing leaves it where it is.
expect {
	own = { cx: 1.0, cy: 2.0, mpp: 3000.0 }
	v = { view: own, own, back: [] }
	m = [spot(3, 1000000.0, 0.0, 2)]
	typed = PlaceMap.filtered(v, "li", m, 0.0, box)
	cleared = PlaceMap.filtered(typed, " ", m, 0.0, box)
	typed.view == PlaceMap.fit(m, 0.0, box) and typed.own == own and cleared.view == own and PlaceMap.filtered(v, "xyz", [], 0.0, box) == v
}

# A highlight carried off the map steps it back out to every place listed
# and clears the history; one on the map leaves the view.
expect {
	c = { cx: 0.0, cy: 0.0, mpp: 10.0 }
	v = { view: c, own: c, back: [{ cx: 5.0, cy: 5.0, mpp: 100.0 }] }
	listed = [spot(0, 0.0, 0.0, 1), spot(1, 2000000.0, 0.0, 1)]
	away = PlaceMap.followed(v, { x: 2000000.0, y: 0.0 }, listed, Bool.False, 0.0, box)
	typed = PlaceMap.followed(v, { x: 2000000.0, y: 0.0 }, listed, Bool.True, 0.0, box)
	PlaceMap.followed(v, { x: 100.0, y: 100.0 }, listed, Bool.False, 0.0, box) == v and away.back == [] and away.view == PlaceMap.fit(listed, 0.0, box) and away.own == away.view and typed.own == c
}

# A move eases from where it was to where it goes, its centre straight and
# its scale geometric: half way in time it is half way along and at the
# geometric mean of the scales, and it starts and ends exactly.
expect {
	a = { cx: 0.0, cy: 0.0, mpp: 10.0 }
	b = { cx: 100.0, cy: -50.0, mpp: 1000.0 }
	mid = PlaceMap.tween(a, b, 0.5)
	PlaceMap.tween(a, b, 0.0) == a and PlaceMap.tween(a, b, 1.0) == b and near(mid.cx, 50.0) and near(mid.cy, -25.0) and near(mid.mpp, 100.0)
		and near(PlaceMap.ease(0.25), 0.15625) and PlaceMap.ease(-1.0) == 0.0 and PlaceMap.ease(2.0) == 1.0
}

# Opening a place carries its point from where it stood to the map's
# centre while the scale grows to about 80 km across; the panel stays whole
# until the last 45% of the move and is gone at its end.
expect {
	from = { cx: 0.0, cy: 0.0, mpp: 40000.0 }
	at = { x: 3000000.0, y: 1000000.0 }
	end = PlaceMap.leave_mpp(at, 0.0, box)
	s = |t| PlaceMap.to_screen(PlaceMap.leaving(from, box, at, end, t), box, at)
	start = PlaceMap.leaving(from, box, at, end, 0.0)
	done = PlaceMap.leaving(from, box, at, end, 1.0)
	half = s(0.5)
	s0 = PlaceMap.to_screen(from, box, at)
	near(start.mpp, from.mpp) and near(start.cx, from.cx) and near(done.mpp, end) and near((s(1.0)).x, box.x + box.w / 2.0) and near((s(1.0)).y, box.y + box.h / 2.0)
		and near(half.x, (s0.x + box.x + box.w / 2.0) / 2.0)
		and near(end * box.w, 80000.0 * F64.to_f32_wrap(PlaceMap.stretch(1000000.0)))
		and PlaceMap.panel_alpha(0.5) == 1.0 and PlaceMap.panel_alpha(0.55) == 1.0 and near(PlaceMap.panel_alpha(0.775), 0.5) and PlaceMap.panel_alpha(1.0) == 0.0
}

# The wheel zooms at the pointer between 450 km across and the whole world.
expect {
	c = { cx: 0.0, cy: 0.0, mpp: 1000.0 }
	closer = PlaceMap.zoom_at(c, 0.0, box, 1000.0, 550.0, 300.0)
	wide = PlaceMap.zoom_at(c, 0.0, box, 0.00001, 550.0, 300.0)
	near(closer.mpp * box.w, 450000.0) and near(wide.mpp, PlaceMap.widest(box)) and near((PlaceMap.zoom_at(c, 0.0, box, 1.25, 550.0, 300.0)).mpp, 800.0)
}

# Places on both sides of the Pacific are carried across the antimeridian
# when that closes the widest gap between them: Vancouver, Tokyo and
# Sydney read as one ocean's rim, the west coast a world east; places with
# their widest gap across the antimeridian already stay where they are.
expect {
	deg = PlaceMap.world / 360.0
	xs = [-123.0 * deg, 139.7 * deg, 151.2 * deg]
	s = PlaceMap.seam(xs)
	moved = List.map(xs, |x| (PlaceMap.across(s, { x, y: 0.0 })).x)
	near(((List.first(moved)) ?? 0.0) / deg, 237.0) and (List.get(moved, 1)) ?? 0.0 == 139.7 * deg
		and PlaceMap.seam([-10.0 * deg, 2.0 * deg, 30.0 * deg]) == Err(Unwrapped) and PlaceMap.seam([]) == Err(Unwrapped)
}

# A drag stops with the box around the spots `pad` inside the map, and a
# camera the wheel took past that point moves by the drag and no further:
# back towards the spots as far as the hand goes, and never further away.
expect {
	spots = [spot(0, 0.0, 0.0, 1), spot(1, 100.0, 0.0, 1)]
	home = { cx: 50.0, cy: 0.0, mpp: 1.0 }
	away = { ..home, cx: 5000.0, cy: 9000.0 }
	edge = PlaceMap.pan(home, spots, box, -90000.0, 0.0)
	back = PlaceMap.pan(away, spots, box, 10.0, -20.0)
	out = PlaceMap.pan(away, spots, box, -10.0, 20.0)
	near(edge.cx, 100.0 + box.w / 2.0 - PlaceMap.pad) and near(back.cx, 4990.0) and near(back.cy, 8980.0) and near(out.cx, 5000.0) and near(out.cy, 9000.0)
}
