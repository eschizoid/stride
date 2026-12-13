import core.Route
import rr.Sqlite
import map.Geo
import DbKit
import Motion

DbMap :: [].{
	# The map view's queries, each beside its row decoder: the routes, paged,
	# and why a route is missing.

	# ── the map view's data ────────────────────────────────────────────────
	# one session's route as the map draws it, in metres from the map's
	# origin, in the style its kind names (Map.style), with its extent for
	# culling. `pts` keeps no two points closer than two metres, `far` none
	# closer than forty, for the zooms where forty metres is a few pixels: a
	# full backfill holds millions of points, and every repaint walks the
	# list it draws. A route with times keeps each kept point's seconds since
	# its start in `ts` and `fts`, aligned with `pts` and `far`, for
	# playback; one without times keeps none. `bands` and `fbands` hold each
	# segment's speed band for the two lists (Motion.banded), empty until
	# playback first shows the map (with_bands), so the routes and the heat
	# never pay for them. `session` is the session the route belongs to, as
	# a click on the route names it (RouteSession).
	MapLine : { kind : U8, pts : List(Geo.Pt), ts : List(F32), far : List(Geo.Pt), fts : List(F32), bands : List(U8), fbands : List(U8), box : Geo.Bounds, session : RouteSession }

	# A route's session as the map's card states it: the activity id; its
	# start in seconds since 1970, read from Strava's local start, the only
	# start an activity row stores, and the key the most recent of several
	# routes under one click wins by; its name, day and sport type; its
	# distance in metres and moving time in seconds; and its average watts,
	# 0 when none were recorded or Strava marked them estimated
	# (device_watts 0). Analyze reads an unmarked row's watts as measured
	# and scores nothing from an estimate, and so does the card.
	RouteSession : { id : I64, start : I64, name : Str, day : Str, sport : Str, dist_m : F64, moving_s : I64, watts : I64 }

	no_session : RouteSession
	no_session = { id: -1, start: 0, name: "", day: "", sport: "", dist_m: 0.0, moving_s: 0, watts: 0 }

	# every route, all relative to one origin, and that origin in projected
	# metres, which places the street map's tiles; the routes' extent, which
	# the map opens on; where the routes gather, for when that extent is too
	# wide to show (Geo.opening); why a read failed, empty when none did;
	# and, for a map with no route to draw, why it has none (RouteGap)
	MapData : { routes : List(MapLine), origin : { x : F64, y : F64 }, fit : Geo.Bounds, focus : Geo.Focus, err : Str, gap : RouteGap }

	no_map : MapData
	no_map = { routes: [], origin: { x: 0.0, y: 0.0 }, fit: Geo.no_box, focus: { box: Geo.no_box, anchor: { x: 0.0, y: 0.0 } }, err: "", gap: Owed }

	# Why a map holds no route, from the engine's route_state view: no
	# activity synced at all; a candidate whose route sync has not asked for
	# yet (Owed, which the next sync fetches); an answer that would not
	# decode (Unread, which `stride sync --all` asks for again); or every
	# candidate answered with no GPS, or no candidate at all, as an indoor
	# or lifting athlete's sessions are (NoGps). A database the view cannot
	# be read from reads as Owed.
	RouteGap : [NothingSynced, Owed, Unread, NoGps]

	route_gap : I64, I64, I64 -> RouteGap
	route_gap = |activities, owed, unread|
		if (activities == 0) NothingSynced
		else if (owed > 0) Owed
		else if (unread > 0) Unread
		else NoGps

	expect route_gap(0, 0, 0) == NothingSynced and route_gap(3, 1, 1) == Owed and route_gap(3, 0, 1) == Unread and route_gap(3, 0, 0) == NoGps

	route_gap_sql : Str
	route_gap_sql = "SELECT (SELECT COUNT(*) FROM activities) AS n, (SELECT COUNT(*) FROM route_state WHERE asked = 0) AS owed, (SELECT COUNT(*) FROM route_state WHERE unread = 1) AS unread"

	load_route_gap! : Sqlite.Database => RouteGap
	load_route_gap! = |db|
		match db.query!(route_gap_sql, []) {
			Ok(rows) => (List.first(rows)).map_ok(|r| route_gap(r.i64("n") ?? 0, r.i64("owed") ?? 0, r.i64("unread") ?? 0)).ok_or(Owed)
			Err(_) => Owed
		}

	route_kind : U8
	route_kind = 9

	# the spacing, in metres, of a map line's near and far point lists
	near_step : F32
	near_step = 2.0

	far_step : F32
	far_step = 40.0

	# the projected line of a list of coordinates, with each one's seconds
	# since the start when the route has times and none when it has not;
	# fewer than two points draw nothing, so they make no line
	map_line : { x : F64, y : F64 }, U8, List({ lat : F64, lng : F64 }), List(F32) -> Try(MapLine, [TooShort])
	map_line = |origin, kind, coords, times|
		if List.len(coords) < 2 {
			Err(TooShort)
		} else if List.is_empty(times) {
			pts = Geo.thin(List.map(coords, |c| Geo.rel(origin, c.lat, c.lng)), near_step)
			Ok({ kind, pts, ts: [], far: Geo.thin(pts, far_step), fts: [], bands: [], fbands: [], box: Geo.box_of(pts), session: no_session })
		} else {
			near = Geo.thin_timed(List.map(coords, |c| Geo.rel(origin, c.lat, c.lng)), times, near_step)
			far = Geo.thin_timed(near.pts, near.ts, far_step)
			Ok({ kind, pts: near.pts, ts: near.ts, far: far.pts, fts: far.ts, bands: [], fbands: [], box: Geo.box_of(near.pts), session: no_session })
		}

	# every route's speed bands for both of its lists, each measured against
	# the route's moving speed over its far list; a route without times
	# keeps none
	with_bands : MapData -> MapData
	with_bands = |m| {
		..m,
		routes: List.map(
			m.routes,
			|l|
				if List.is_empty(l.ts) {
					l
				} else {
					ref = Motion.moving_speed(l.far, l.fts)
					{ ..l, bands: Motion.banded(l.pts, l.ts, ref), fbands: Motion.banded(l.far, l.fts, ref) }
				},
		),
	}

	# a failed read, named for the athlete
	query_err : Str, Sqlite.QueryError -> Str
	query_err = |what, e|
		match e {
			SqliteError(_, msg) => "could not read ${what}: ${msg}"
			ResultTooLarge => "could not read ${what}: one page is larger than the window reads at once"
			_ => "could not read ${what}"
		}

	# The window's SQLite binding refuses a query whose result passes a byte
	# budget rather than returning part of it, and one stored route answer
	# runs to hundreds of kilobytes, so routes are read in pages keyed by
	# id. A page of routes is decoded by the engine's own rule (core.Route)
	# as it lands, keeping the coordinates and their times, beside the
	# session each belongs to (route_session). A route whose session row is
	# missing keeps its id and reads empty.
	route_page_size : I64
	route_page_size = 16

	Track : { coords : List({ lat : F64, lng : F64 }), times : List(F32), session : RouteSession }

	route_page_sql : Str
	route_page_sql = "SELECT r.activity_id AS id, CAST(r.raw_json AS TEXT) AS j, CAST(COALESCE(strftime('%s', a.start_local), 0) AS INTEGER) AS t, CAST(COALESCE(a.name, '') AS TEXT) AS nm, CAST(COALESCE(substr(a.start_local, 1, 10), '') AS TEXT) AS dy, CAST(COALESCE(a.sport_type, '') AS TEXT) AS sp, CAST(COALESCE(a.distance, 0) AS REAL) AS dm, CAST(COALESCE(a.moving_time, 0) AS INTEGER) AS mt, CAST(CASE WHEN COALESCE(a.device_watts, 1) <> 0 THEN ROUND(COALESCE(a.avg_watts, 0)) ELSE 0 END AS INTEGER) AS w FROM routes r LEFT JOIN activities a ON a.id = r.activity_id WHERE r.raw_json IS NOT NULL AND r.raw_json <> '{}' AND r.activity_id > :a ORDER BY r.activity_id LIMIT :n"

	# a route row's session; its names pass the same gate and cap the trace
	# picker's do, since the brand atlases carry ASCII
	route_session : I64, Sqlite.Row -> RouteSession
	route_session = |id, r| {
		id,
		start: r.i64("t") ?? 0,
		name: DbKit.cap_name(DbKit.ascii_safe(r.str("nm") ?? "")),
		day: r.str("dy") ?? "",
		sport: r.str("sp") ?? "",
		dist_m: r.f64("dm") ?? 0.0,
		moving_s: r.i64("mt") ?? 0,
		watts: r.i64("w") ?? 0,
	}

	route_pages! : Sqlite.Database, I64, List(Track) => Try(List(Track), Str)
	route_pages! = |db, after, acc|
		match db.query!(route_page_sql, [{ name: ":a", value: Integer(after) }, { name: ":n", value: Integer(route_page_size) }]) {
			Err(e) => Err(query_err("the routes", e))
			Ok(rs) =>
				match List.last(rs) {
					Err(_) => Ok(acc)
					Ok(last) => {
						tracks = List.keep_oks(
							rs,
							|r| {
								b = r.str("j") ? |_| BadBody
								id = r.i64("id") ? |_| BadId
								match Route.decode_route(b) {
									Points(ps) => Ok({ coords: List.map(ps, |p| { lat: p.lat, lng: p.lng }), times: List.map(ps, |p| I64.to_f32(p.t)), session: route_session(id, r) })
									_ => Err(NoGps)
								}
							},
						)
						match last.i64("id") {
							Ok(id) => route_pages!(db, id, List.concat(acc, tracks))
							Err(_) => Err("could not read the routes: a route row has no id")
						}
					}
				}
		}

	# A database without the routes table holds no route yet, and draws the
	# empty-map note, which says why from the route gap (load_route_gap!).
	# Any other failed read is named on the map. The origin is the first
	# route point: anything near the data keeps the F32 metres small. A
	# route is unwrapped across the antimeridian before it is projected.
	load_map! : Sqlite.Database => MapData
	load_map! = |db| {
		has_routes = match db.query!("SELECT COUNT(*) AS n FROM sqlite_master WHERE type = 'table' AND name = 'routes'", []) {
			Ok(rs) => (List.first(rs)).map_ok(|r| r.i64("n") ?? 0).ok_or(0) > 0
			Err(_) => Bool.False
		}
		tracks = if (has_routes) route_pages!(db, -9223372036854775807, []) else Ok([])
		ts = List.map(tracks ?? [], |tr| { ..tr, coords: Geo.unwrap(tr.coords) })
		origin = match List.first(ts) {
			Ok(tr) =>
				match List.first(tr.coords) {
					Ok(c) => Geo.merc(c.lat, c.lng)
					Err(_) => { x: 0.0, y: 0.0 }
				}
			Err(_) => { x: 0.0, y: 0.0 }
		}
		routes = List.keep_oks(ts, |tr| map_line(origin, route_kind, tr.coords, tr.times).map_ok(|l| { ..l, session: tr.session }))
		err = match tracks {
			Err(e) => e
			Ok(_) => ""
		}
		gap = load_route_gap!(db)
		{
			routes,
			origin,
			fit: List.fold(routes, Geo.no_box, |b, l| Geo.union(b, l.box)),
			focus: Geo.focus(List.keep_oks(routes, |l| (List.first(l.pts)).map_ok(|p| { start: p, box: l.box }))),
			err,
			gap,
		}
	}
}

# a single coordinate makes no line. Fifty points 0.0001 degrees of latitude
# apart, about fifteen projected metres each, keep every point in the near
# list and every third, with the last, in the far list, and the box holds
# them all
expect {
	o = Geo.merc(41.88, -87.63)
	coords = List.map_with_index(List.repeat(0, 50), |_, i| { lat: 41.88 + U64.to_f64(i) * 0.0001, lng: -87.63 })
	short = match DbMap.map_line(o, 1, [{ lat: 41.88, lng: -87.63 }], []) {
		Ok(_) => Bool.False
		Err(TooShort) => Bool.True
	}
	match DbMap.map_line(o, 1, coords, []) {
		Ok(l) => short and List.len(l.pts) == 50 and List.len(l.far) == 18 and l.box.y1 > 700.0 and l.box.y0.abs() < 0.001
		Err(_) => Bool.False
	}
}

# a route's line keeps each kept point's time beside it, in both lists, and
# no speed bands; with_bands then bands each list segment by segment (a
# steady route at its own speed throughout), and a line with no times keeps
# no times and gets no bands
expect {
	o = Geo.merc(41.88, -87.63)
	coords = List.map_with_index(List.repeat(0, 50), |_, i| { lat: 41.88 + U64.to_f64(i) * 0.0001, lng: -87.63 })
	times = List.map_with_index(coords, |_, i| U64.to_f32(i) * 3.0)
	match (DbMap.map_line(o, DbMap.route_kind, coords, times), DbMap.map_line(o, 1, coords, [])) {
		(Ok(r), Ok(w)) => {
			b = DbMap.with_bands({ ..DbMap.no_map, routes: [r, w] })
			rb = (List.first(b.routes)) ?? w
			wb = (List.last(b.routes)) ?? r
			r.ts == times and List.len(r.fts) == List.len(r.far) and List.first(r.fts) == Ok(0.0) and List.last(r.fts) == Ok(147.0) and List.get(r.fts, 1) == Ok(9.0) and List.is_empty(r.bands) and List.is_empty(r.fbands)
				and rb.bands == List.repeat(2, List.len(r.pts) - 1) and rb.fbands == List.repeat(2, List.len(r.far) - 1) and rb.pts == r.pts
				and List.is_empty(w.ts) and List.is_empty(w.fts) and List.is_empty(wb.bands) and List.is_empty(wb.fbands)
		}
		_ => Bool.False
	}
}
