import rr.Text
import core.Say
import core.Weather
import core.Sports
import Curve
import Db
import GateKit
import GateLook
import Glyphs
import Heat
import Labels
import Marks
import Plan
import Scene
import Scroll
import Table
import Theme
import Ui

GateDays :: [].{
	# The day tab's gate, the week, the log and the year: their fixtures
	# here, their expects below the block, on the athletes, faces, sizes and
	# judges of GateKit.

	# ── the day tab's fixtures ──────────────────────────────────────────────

	# a session's target in its own signal and the result `complete` stored
	# for it: watts on a power family, a pace in the family's unit, an RPE on
	# strength work
	with_target : Db.PlanRow, [Metric, Imperial], Str -> Db.PlanRow
	with_target = |p, units, sport| {
		fam = Sports.canonical(sport)
		label = (Curve.pace_unit_for(units, fam)).label
		if List.contains(Sports.pace_target_families, fam) {
			{ ..p, tgt_lit: "5x4:00@4:10${label}", tgt_res: "whole session at 4:14${label}" }
		} else if Sports.class(fam) == Endurance {
			{ ..p, tgt_reps: 2, tgt_dur_s: 900, tgt_watts: 225.0, det_reps: 2, det_dur_s: 905, det_watts: 228.0 }
		} else {
			{ ..p, tgt_lit: "1x45:00@RPE6", tgt_res: "rated 7.0" }
		}
	}

	long_detail : Str
	long_detail = "Warm up 15 min easy, then 3 x 12 min at threshold with 4 min easy between, keeping the effort steady and the cadence high; cool down 10 min, and if the legs are heavy from the weekend cut the third rep and finish with 20 min easy instead"

	long_rationale : Str
	long_rationale = "Fatigue is high after the weekend block, so the threshold work stays short and the long day moves to Saturday, two easy days after it"

	# A planned week from Monday 11-09 to the Wednesday after the as-of
	# Thursday: past sessions done, skipped with and without a substitute
	# and several a day, more of them than the widest window's ladder holds,
	# a rest day rested, today's session open with a long prescription
	# beside one already done, and the days ahead open with prescriptions
	# long enough to wrap.
	plan_rows : GateKit.Athlete -> List(Db.PlanRow)
	plan_rows = |a| {
		at = |day, wi, typ, i| { ..Plan.blank_row, day, wi, typ, detail: "${GateKit.sport_at(a, i)}: ${typ} as written, 60 min", today: Bool.False, past: wi < 3, day_load_known: Bool.True, day_load: 60.0 }
		done = |p, i| with_target({ ..p, status: "done", act_name: "Morning ${GateKit.sport_at(a, i)} on the river loop", act_secs: 3720, act_load: 64 }, a.units, GateKit.sport_at(a, i))
		ahead = |p| { ..p, detail: long_detail, rationale: long_rationale }
		# a past day's extra sessions, each done
		more = |day, wi| List.map(GateKit.seq(5), |n| done(at(day, wi, if (n % 2 == 0) "endurance" else "strength", I64.to_u64_wrap(n)), I64.to_u64_wrap(n)))
		List.join([
			[
				done(at("2026-11-09", 0, "endurance", 0), 0),
				done(at("2026-11-09", 0, "strength", 1), 1),
				{ ..at("2026-11-09", 0, "vo2", 2), status: "skipped", reason: "the pool was closed for a meet" },
			],
			more("2026-11-09", 0),
			[
				done(at("2026-11-10", 1, "threshold", 3), 3),
				{ ..at("2026-11-10", 1, "threshold", 4), status: "skipped", reason: "sick", sub_id: 7, sub_name: "Easy ${GateKit.sport_at(a, 4)} with the club" },
			],
			more("2026-11-10", 1),
			[
				{ ..at("2026-11-11", 2, "rest", 0), day_load: 0.0 },
				{ ..done(at("2026-11-11", 2, "endurance", 5), 5), done_day: "2026-11-12" },
				{ ..at("2026-11-11", 2, "strength", 2), status: "skipped", reason: "travel day, the hotel gym was closed" },
			],
			more("2026-11-11", 2),
			[
				done(at("2026-11-12", 3, "strength", 6), 6),
				{ ..ahead(at("2026-11-12", 3, "threshold", 0)), today: Bool.True, past: Bool.False },
				ahead(at("2026-11-13", 4, "vo2", 1)),
				ahead(at("2026-11-14", 5, "endurance", 2)),
				{ ..at("2026-11-15", 6, "rest", 0), past: Bool.False, day_load_known: Bool.False },
				ahead(at("2026-11-16", 7, "strength", 3)),
				ahead(at("2026-11-17", 8, "threshold", 4)),
				ahead(at("2026-11-18", 9, "endurance", 5)),
			],
		])
	}

	plan_models : List({ name : Str, model : Ui.Model })
	plan_models =
		List.join(
			List.map(
				GateKit.athletes,
				|a| List.join(
					List.map(
						GateKit.sizes,
						|sz| {
							base = { ..GateKit.with_plan(GateKit.athlete_model(a, sz), |t| { ..t, rows: plan_rows(a), wx: plan_forecast, week_tss: { ..Db.no_week_load, this: 412, last: 1385, sessions: 6 }, week: { done: 4, total: 6 } }), view: 4, bus_note: Note({ what: "opened plan over 30 days", day: "11-12", time: "08:14" }) }
							[
								{ name: "${a.name} week at ${GateKit.size_name(sz)}", model: base },
								{ name: "${a.name} week scrolled with the quest complete at ${GateKit.size_name(sz)}", model: GateKit.with_plan(Plan.at_row(base, 4), |t| { ..t, week: { done: 6, total: 6 } }) },
								{ name: "${a.name} week no coach has steered at ${GateKit.size_name(sz)}", model: { ..base, bus_note: NoDirective } },
								{ name: "${a.name} week with a session unscored at ${GateKit.size_name(sz)}", model: { ..base, plan: { ..base.plan, week_tss: { ..base.plan.week_tss, unscored: 1 } } } },
								{ name: "${a.name} week with no session scored at ${GateKit.size_name(sz)}", model: { ..base, plan: { ..base.plan, week_tss: { ..base.plan.week_tss, this: 0, unscored: 6 } } } },
								{ name: "${a.name} week with the bus unreadable at ${GateKit.size_name(sz)}", model: { ..base, bus_note: Unreadable } },
								{ name: "${a.name} week scrolled to today at ${GateKit.size_name(sz)}", model: Plan.at_row(base, List.count_if(base.plan.rows, |p| p.past)) },
								{ name: "${a.name} week with no weather place set at ${GateKit.size_name(sz)}", model: { ..base, plan: { ..base.plan, wx: { ..Db.no_forecast, today: "2026-11-12" } } } },
								{ name: "${a.name} week whose forecast could not be fetched at ${GateKit.size_name(sz)}", model: { ..base, plan: { ..base.plan, wx: { ..Db.no_forecast, today: "2026-11-12", place_known: Bool.True, last_error: "HTTP 400: the place is outside every model" } } } },
								{ name: "${a.name} week whose forecast is for another place at ${GateKit.size_name(sz)}", model: { ..base, plan: { ..base.plan, wx: { ..plan_forecast, matches_config: Bool.False } } } },
								{ name: "${a.name} week whose forecast could not be read at ${GateKit.size_name(sz)}", model: Plan.at_row({ ..base, plan: { ..base.plan, wx: { ..plan_forecast, readable: Bool.False } } }, List.count_if(base.plan.rows, |p| p.past)) },
							]
						},
					),
				),
			),
		)

	# A stored forecast over the plan's week, fetched two days before the
	# as-of Thursday, so its credit carries the fetch time: today rain, then
	# a storm at the widest values each part takes (a high and a low below
	# zero, a certain rain, a gale), a partly cloudy day, a code no icon
	# draws, and snow with no wind; the days after it lie beyond the forecast.
	plan_forecast_day : Weather.Day
	plan_forecast_day = {
		temp_known: Bool.True,
		temp_max_c: 12.0,
		temp_min_c: 4.0,
		feels_known: Bool.True,
		feels_max_c: 9.0,
		feels_min_c: 1.0,
		precip_known: Bool.True,
		precip_mm: 6.0,
		rain_chance_known: Bool.True,
		rain_chance_pct: 60.0,
		wind_known: Bool.True,
		wind_max_ms: 7.0,
		gust_max_ms: 14.0,
		code_known: Bool.True,
		weather_code: 61,
	}

	plan_forecast : Db.Forecast
	plan_forecast = {
		known = plan_forecast_day
		{
			today: "2026-11-12",
			readable: Bool.True,
			place_known: Bool.True,
			fetched_known: Bool.True,
			matches_config: Bool.True,
			stale: Bool.True,
			fetched_local: "11-10 09:14",
			last_error: "",
			days_stored: 5,
			first: "2026-11-12",
			last: "2026-11-16",
			days: [
				{ date: "2026-11-12", day: known },
				{ date: "2026-11-13", day: { ..known, temp_max_c: -12.4, temp_min_c: -20.4, rain_chance_pct: 100.0, wind_max_ms: 33.4, weather_code: 95 } },
				{ date: "2026-11-14", day: { ..known, rain_chance_pct: 0.0, weather_code: 2 } },
				{ date: "2026-11-15", day: { ..known, rain_chance_known: Bool.False, weather_code: 42 } },
				{ date: "2026-11-16", day: { ..known, wind_known: Bool.False, weather_code: 73 } },
			],
		}
	}

	# the open day's activities: three blocks with long titles and their
	# load, physiology and zone lines
	detail_lines : GateKit.Athlete -> List(Db.DayLine)
	detail_lines = |a| {
		du = Str.drop_prefix((Curve.pace_unit_for(a.units, "Run")).label, "/")
		List.map([0, 1, 2], |i| { title: "Evening ${GateKit.sport_at(a, i)} along the lakefront path and back through the park [${GateKit.sport_at(a, i)}]", stats: Db.stats_line({ secs: 3720, dist: "42.1 ${du}", load: 85, np: 230 }), extra: "IF 0.84   142 bpm avg   rpe 6.0", zones: [600, 1500, 900, 420, 60] })
	}

	table_models : List({ name : Str, model : Ui.Model })
	table_models =
		List.join(
			List.map_with_index(
				GateKit.athletes,
				|a, k| List.join(
					List.map(
						GateKit.sizes,
						|sz| {
							base = { ..GateKit.with_plan(GateKit.athlete_model(a, sz), |t| { ..t, table_head: List.map(Table.head_texts, |_t| Text.Prepared.stub) }), view: 3, data: GateKit.board_series(k), days: GateKit.series_days, day_notes: GateKit.day_notes_of(a) }
							[
								{ name: "${a.name} log at ${GateKit.size_name(sz)}", model: base },
								{ name: "${a.name} log seeded at ${GateKit.size_name(sz)}", model: { ..base, seed: GateKit.young_seed } },
								{ name: "${a.name} log scrolled with a day open at ${GateKit.size_name(sz)}", model: { ..base, cursor: 30, plan: { ..base.plan, detail_day: "2026-10-13", detail: detail_lines(a) } } },
								{ name: "${a.name} log with a day loading at ${GateKit.size_name(sz)}", model: { ..base, plan: { ..base.plan, detail_day: "2026-11-12", detail: [] } } },
							]
						},
					),
				),
			),
		)

	# 2025-10-01, a Wednesday, through the as-of day: more weeks than the
	# widest window holds
	year_days : List(Db.HeatDay)
	year_days = {
		spans = [{ y: 2025, m: 10, n: 31 }, { y: 2025, m: 11, n: 30 }, { y: 2025, m: 12, n: 31 }, { y: 2026, m: 1, n: 31 }, { y: 2026, m: 2, n: 28 }, { y: 2026, m: 3, n: 31 }, { y: 2026, m: 4, n: 30 }, { y: 2026, m: 5, n: 31 }, { y: 2026, m: 6, n: 30 }, { y: 2026, m: 7, n: 31 }, { y: 2026, m: 8, n: 31 }, { y: 2026, m: 9, n: 30 }, { y: 2026, m: 10, n: 31 }, { y: 2026, m: 11, n: 12 }]
		days = List.join(List.map(spans, |mo| List.map(GateKit.seq(mo.n), |d| "${I64.to_str(mo.y)}-${GateKit.two(mo.m)}-${GateKit.two(d)}")))
		List.map_with_index(days, |day, i| { day, tss: if (i % 7 == 4) 0 else 30 + U64.to_i64_wrap(i % 9) * 15, dow: U64.to_i64_wrap((i + 3) % 7) })
	}

	# a history that begins on a Thursday, its first session that day and
	# none after it, two weeks before the as-of day
	fresh_days : List(Db.HeatDay)
	fresh_days = {
		days = List.concat(List.map([26, 27, 28, 29, 30], |d| "2026-11-${GateKit.two(d)}"), List.map(GateKit.seq(9), |d| "2026-12-${GateKit.two(d)}"))
		List.map_with_index(days, |day, i| { day, tss: if (i == 0) 55 else 0, dow: U64.to_i64_wrap((i + 4) % 7) })
	}

	# a year of Monday weeks from 2025-12-01, whose lower band opens on the
	# second Monday of June, June's first Monday closing the upper band
	split_june_days : List(Db.HeatDay)
	split_june_days = {
		spans = [{ y: 2025, m: 12, n: 31 }, { y: 2026, m: 1, n: 31 }, { y: 2026, m: 2, n: 28 }, { y: 2026, m: 3, n: 31 }, { y: 2026, m: 4, n: 30 }, { y: 2026, m: 5, n: 31 }, { y: 2026, m: 6, n: 30 }, { y: 2026, m: 7, n: 31 }, { y: 2026, m: 8, n: 31 }, { y: 2026, m: 9, n: 30 }, { y: 2026, m: 10, n: 31 }, { y: 2026, m: 11, n: 30 }, { y: 2026, m: 12, n: 6 }]
		days = List.join(List.map(spans, |mo| List.map(GateKit.seq(mo.n), |d| "${I64.to_str(mo.y)}-${GateKit.two(mo.m)}-${GateKit.two(d)}")))
		List.map_with_index(days, |day, i| { day, tss: if (i % 3 == 0) 40 + U64.to_i64_wrap(i % 5) * 10 else 0, dow: U64.to_i64_wrap((i + 1) % 7) })
	}

	# the hover card's failures over the cells it is read from: the year's
	# first day, which has no session note, and its last week, whose days
	# carry short and long ones. A line outside the card, over another, or
	# naming a load TSS fails, and so does a hovered cell with no card.
	tip_judge : Ui.Model, Scene.Measure -> List(Str)
	tip_judge = |m, ms| {
		cells = (Heat.layout(m)).cells
		hovered = List.concat(List.take_first(cells, 1), List.take_last(cells, 7))
		List.join(
			List.map(
				hovered,
				|c| match Heat.tip({ ..m, mouse_x: c.x + 1.0, mouse_y: c.y + 1.0 }, ms) {
					Ok(t) => List.map(GateKit.judge(Scene.owned(Labels.place(t.lines, { boxes: [], segs: [] })), []), |e| "${c.h.day}: ${e}")
					Err(_) => ["${c.h.day}: no card is up"]
				},
			),
		)
	}

	heat_models : List({ name : Str, model : Ui.Model })
	heat_models = {
		per_athlete = List.join(
			List.map(
				GateKit.athletes,
				|a| List.join(
					List.map(
						GateKit.sizes,
						|sz| {
							base = { ..GateKit.athlete_model(a, sz), view: 5, heat: year_days, day_notes: GateKit.day_notes_of(a) }
							[
								{ name: "${a.name} year at ${GateKit.size_name(sz)}", model: base },
								{ name: "${a.name} year with event days at ${GateKit.size_name(sz)}", model: { ..base, plan: { ..base.plan, heat_events: ["2026-06-27", "2026-11-08"] } } },
							]
						},
					),
				),
			),
		)
		empty = List.map(GateKit.sizes, |sz| { name: "year with no history at ${GateKit.size_name(sz)}", model: { ..GateKit.empty_model(sz), view: 5 } })
		# a history begun mid-week, and a year whose bands split a month
		shapes = List.join(
			List.map(
				GateKit.sizes,
				|sz| [
					{ name: "history begun on a Thursday at ${GateKit.size_name(sz)}", model: { ..GateKit.empty_model(sz), view: 5, heat: fresh_days } },
					{ name: "year split in June at ${GateKit.size_name(sz)}", model: { ..GateKit.empty_model(sz), view: 5, heat: split_june_days } },
				],
			),
		)
		List.join([per_athlete, empty, shapes])
	}
}

# the day tab's gates: the week with its card, ladder, scroll hints and
# quest, the log with a day open and loading, and the year with and without
# event days, for every athlete at every size
expect {
	bad = GateKit.failures(|m| GateKit.judge(Plan.owned(m, GateKit.measure), Plan.marks(m)), GateDays.plan_models)
	bad == []
}
expect {
	bad = GateKit.failures(|m| GateKit.judge(Table.owned(m, GateKit.measure), Table.marks(m)), GateDays.table_models)
	bad == []
}
expect {
	bad = GateKit.failures(|m| GateKit.judge(Heat.owned(m, GateKit.measure), Heat.marks(m, GateKit.measure)), GateDays.heat_models)
	bad == []
}

# the same three in the built-in face, which runs wider than the brand
# faces, and the heat tab's hover card in both faces
expect {
	bad = GateKit.failures(|m| GateKit.judge(Plan.owned(m, GateKit.builtin_measure), Plan.marks(m)), GateDays.plan_models)
	bad == []
}
expect GateKit.failures(|m| GateKit.judge(Table.owned(m, GateKit.builtin_measure), Table.marks(m)), GateDays.table_models) == []
expect GateKit.failures(|m| GateKit.judge(Heat.owned(m, GateKit.builtin_measure), Heat.marks(m, GateKit.builtin_measure)), GateDays.heat_models) == []
expect {
	bad = GateKit.failures(|m| GateDays.tip_judge(m, GateKit.measure), GateDays.heat_models)
	bad == []
}
expect GateKit.failures(|m| GateDays.tip_judge(m, GateKit.builtin_measure), GateDays.heat_models) == []

# the weather column's cells: a day gone by is blank; a covered day reads
# its parts in the athlete's units, a part the forecast did not supply left
# empty and a code no icon draws left without one
expect Plan.cell(GateDays.plan_forecast, Metric, "2026-11-11") == Blank
expect Plan.cell(Db.no_forecast, Metric, "2026-11-12") == Blank
expect Plan.cell(GateDays.plan_forecast, Metric, "2026-11-12") == Shown({ sky: Ok(Rain), temp: "12° / 4° C", rain: "60% rain", wind: "25 km/h" })
expect Plan.cell(GateDays.plan_forecast, Imperial, "2026-11-13") == Shown({ sky: Ok(Storm), temp: "10° / -5° F", rain: "100% rain", wind: "75 mph" })
expect Plan.cell(GateDays.plan_forecast, Metric, "2026-11-13") == Shown({ sky: Ok(Storm), temp: "-12° / -20° C", rain: "100% rain", wind: "120 km/h" })
expect Plan.cell(GateDays.plan_forecast, Metric, "2026-11-15") == Shown({ sky: Err(NoIcon), temp: "12° / 4° C", rain: "", wind: "25 km/h" })
expect Plan.cell(GateDays.plan_forecast, Metric, "2026-11-16") == Shown({ sky: Ok(Snow), temp: "12° / 4° C", rain: "60% rain", wind: "" })

# every day the forecast does not cover says why in words
expect Plan.cell(GateDays.plan_forecast, Metric, "2026-11-17") == Absent("beyond the forecast")
expect Plan.cell({ ..GateDays.plan_forecast, place_known: Bool.False }, Metric, "2026-11-13") == Absent(Plan.no_place_text)
expect Plan.cell({ ..Db.no_forecast, today: "2026-11-12", place_known: Bool.True }, Metric, "2026-11-12") == Absent("no forecast fetched yet")
expect Plan.cell({ ..Db.no_forecast, today: "2026-11-12", place_known: Bool.True, last_error: "timeout after 10 s" }, Metric, "2026-11-12") == Absent("could not fetch the forecast")
expect Plan.cell({ ..GateDays.plan_forecast, matches_config: Bool.False }, Metric, "2026-11-13") == Absent("forecast is for another place")
expect Plan.cell({ ..GateDays.plan_forecast, days: List.drop_first(GateDays.plan_forecast.days, 1), first: "2026-11-13" }, Metric, "2026-11-12") == Absent("before the forecast starts")
expect Plan.cell({ ..GateDays.plan_forecast, days: List.drop_at(GateDays.plan_forecast.days, 2) }, Metric, "2026-11-14") == Absent("no forecast stored for this day")
expect Plan.cell({ ..GateDays.plan_forecast, days: [], days_stored: 0 }, Metric, "2026-11-13") == Absent("no forecast stored for this day")
expect Plan.cell({ ..GateDays.plan_forecast, days: [{ date: "2026-11-13", day: { ..GateDays.plan_forecast_day, temp_known: Bool.False, rain_chance_known: Bool.False, wind_known: Bool.False, code_known: Bool.False } }] }, Metric, "2026-11-13") == Absent("no forecast values for this day")

# a forecast the window could not read says so on every day from today on,
# even before it knows today, and a day gone by stays blank
expect Plan.cell({ ..GateDays.plan_forecast, readable: Bool.False }, Metric, "2026-11-13") == Absent(Plan.unreadable_text)
expect Plan.cell({ ..Db.no_forecast, readable: Bool.False }, Metric, "2026-11-13") == Absent(Plan.unreadable_text)
expect Plan.cell({ ..GateDays.plan_forecast, readable: Bool.False }, Metric, "2026-11-11") == Blank

# A reason that holds for every day (no place set, a forecast fetched for
# another place, a forecast that could not be read) is said once, in
# today's card: with the ladder at today, no row carries a block and the
# words are placed once, in both faces at every size. A reason a day has
# of its own still shows on that day's row.
expect {
	at_today = |m| Plan.at_row(m, List.count_if(m.plan.rows, |p| p.past))
	pick = |tag| List.keep_if(GateDays.plan_models, |e| Str.contains(e.name, tag))
	once = |e, words|
		List.all(
			[GateKit.measure, GateKit.builtin_measure],
			|face| {
				m = at_today(e.model)
				List.is_empty(Plan.wx_rows(m, (Plan.shown_rows(m)).rows))
					and List.count_if(Plan.scene(m, face), |p| p.item.text == words) == (if (Plan.wx_shown(m)) 1 else 0)
			},
		)
	place = pick("no weather place set")
	other = pick("for another place")
	unread = pick("could not be read")
	own = pick("could not be fetched")
	List.len(place) > 0
		and List.all(place, |e| once(e, Plan.no_place_text))
		and List.all(other, |e| once(e, "forecast is for another place"))
		and List.all(unread, |e| List.is_empty(Plan.wx_rows(e.model, (Plan.shown_rows(e.model)).rows)) and Plan.weather_focus(e.model) == Plan.unreadable_said(e.model))
		and List.all(own, |e| List.len(Plan.wx_rows(at_today(e.model), (Plan.shown_rows(at_today(e.model))).rows)) > 0 or !(Plan.wx_shown(e.model)))
}

# the focus row names what today's card shows: the sky in a word and the
# parts as drawn, or the words of a day without a forecast
expect {
	m = { ..GateKit.with_plan(GateKit.athlete_model(GateKit.first_athlete, { w: 1280.0, h: 800.0 }), |t| { ..t, rows: GateDays.plan_rows(GateKit.first_athlete), wx: GateDays.plan_forecast }), view: 4 }
	Plan.weather_focus(m) == "rain, 12° / 4° C, 60% rain, 25 km/h"
		and Plan.weather_focus({ ..m, plan: { ..m.plan, wx: { ..GateDays.plan_forecast, readable: Bool.False } } }) == Plan.unreadable_said(m)
		and Plan.weather_focus({ ..m, plan: { ..m.plan, wx: { ..GateDays.plan_forecast, place_known: Bool.False } } }) == Plan.no_place_text
		and Plan.weather_focus({ ..m, plan: { ..m.plan, wx: Db.no_forecast } }) == ""
}

# Today's card carries today's weather block on its head line, its icon
# inside the card and its fetch time under it while the forecast is over a
# day old; on the ladder each day from today on carries its block on its
# first row alone, past days none; in both faces at every size. The placed
# text carries its degree signs and middle dots.
expect List.all(
	List.keep_if(GateDays.plan_models, |e| Str.contains(e.name, "scrolled to today") and Plan.wx_shown(e.model)),
	|e| {
		card = Plan.card_box(e.model, (Plan.today_card(e.model)).h)
		shown = Plan.whole_rows(e.model)
		skies = Plan.sky_marks(e.model, shown)
		ahead = List.fold(shown, [], |acc, r| if (r.p.past or List.contains(acc, r.p.day)) acc else List.append(acc, r.p.day))
		reads = |measure| {
			placed = Plan.scene(e.model, measure)
			in_card = List.map(List.keep_if(placed, |p| Labels.inside(p.box, card) and p.box.x >= Plan.wx_x(e.model)), |p| p.item.text)
			in_card == ["12° / 4° C", "60% rain · 25 km/h", "forecast from 11-10 09:14"] or in_card == ["54° / 39° F", "60% rain · 16 mph", "forecast from 11-10 09:14"]
		}
		List.any(skies, |m| m.key == "today's weather icon" and m.sky == Rain and Labels.inside(m.box, card))
			and List.len(ahead) > 0
			and List.map(Plan.wx_rows(e.model, shown), |w| w.day) == ahead
			and List.all(ahead, |d| List.any(skies, |m| m.key == "the ${d} weather icon") or d == "2026-11-15" or d == "2026-11-17" or d == "2026-11-18")
			and reads(GateKit.measure)
			and reads(GateKit.builtin_measure)
	},
)

# The prescription never reaches the weather block: in both faces at every
# size, every line of a row from today on ends short of the block's left
# edge where the block is drawn, and every other line ends short of the
# status column, or of the card's inner right edge in a view that drops
# the words under the status (Plan.text_end).
expect List.all(
	GateDays.plan_models,
	|e| {
		m = e.model
		ends = |measure, r| List.fold(Plan.row_lines(r.p, r.cols), 0.0, |acc, ln| acc.max(Plan.text_at(m.win.w) + measure(ln, 12.0, Data)))
		edge = |r| if (!(r.p.past) and Plan.wx_shown(m)) Plan.wx_x(m) - 8.0 else if (Plan.narrow(m.win.w)) Plan.inner_right(m.win.w) else Plan.status_x(m) - 8.0
		fits = |measure| List.all(Plan.whole_rows(m), |r| ends(measure, r) <= edge(r))
		fits(GateKit.measure) and fits(GateKit.builtin_measure)
	},
)

# The weather block draws its degree signs and middle dots as text: both
# are characters the window draws, and every line of every day's block
# holds only characters it draws.
expect Glyphs.drawable(0xB0) and Glyphs.drawable(0xB7)
expect {
	days = ["2026-11-12", "2026-11-13", "2026-11-15", "2026-11-16"]
	lines = List.join(List.join(List.map([Metric, Imperial], |u| List.map(days, |d| List.map(Plan.block_lines(Plan.cell(GateDays.plan_forecast, u, d)), |l| l.text)))))
	List.len(lines) > 0 and List.all(lines, |t| List.all(Glyphs.points(t), |p| Glyphs.drawable(p.cp)))
}

# Every weather block on the plan tab shares one x: with the ladder resting
# on today, today's card and today's row show the same day's block, and in
# both faces at every size the card's icon, its high and low and its muted
# line sit at the same x as the row's. Each block's first line tops its
# own first text line: the card's the head's, the row's the day's.
expect List.all(
	List.keep_if(GateDays.plan_models, |e| Str.contains(e.name, "scrolled to today") and Plan.wx_shown(e.model)),
	|e| {
		m = e.model
		icons = Plan.sky_marks(m, Plan.whole_rows(m))
		card_icon = List.keep_if(icons, |i| i.key == "today's weather icon")
		row_icon = List.keep_if(icons, |i| i.key == "the ${m.plan.wx.today} weather icon")
		same_icon = List.all(card_icon, |c| List.all(row_icon, |r| (c.box.x - r.box.x).abs() < 0.01)) and !(List.is_empty(card_icon)) and !(List.is_empty(row_icon))
		aligned = |measure| {
			placed = Plan.scene(m, measure)
			lines = List.map(Plan.card_lines(m), |l| l.text)
			List.all(
				lines,
				|t| {
					xs = List.map(List.keep_if(placed, |p| p.item.text == t), |p| p.box.x)
					List.len(xs) >= 1 and List.all(xs, |x| List.all(xs, |y| (x - y).abs() < 0.01))
				},
			)
		}
		today_row = List.take_first(List.keep_if(Plan.whole_rows(m), |r| r.p.day == m.plan.wx.today), 1)
		tops = |measure| {
			placed = Plan.scene(m, measure)
			temp = (List.first(Plan.card_lines(m))).map_ok(|l| l.text) ?? ""
			ys = List.map(List.keep_if(placed, |p| p.item.text == temp), |p| p.box.y)
			head = List.keep_if(placed, |p| p.item.text == (Plan.today_card(m)).head)
			days = List.keep_if(placed, |p| List.any(today_row, |r| r.p.day == p.item.text and (p.box.y - r.top).abs() < 0.01))
			List.len(head) == 1
				and List.len(days) == 1
				and List.all(head, |h| List.any(ys, |y| (y - h.box.y).abs() < 0.01))
				and List.all(days, |d| List.any(ys, |y| (y - d.box.y).abs() < 0.01))
		}
		same_icon and aligned(GateKit.measure) and aligned(GateKit.builtin_measure) and tops(GateKit.measure) and tops(GateKit.builtin_measure)
	},
)

# The heat grid shows the whole period and uses the view: at every size it
# draws a column for every week the period touches, up to a year, the
# period's first day among its cells unless a year's columns shed it, in
# two stacked bands inside the calendar card's padding, its square cells
# as large as the tighter of the width and the height allows, up to their
# cap; each band's month ticks name months in words, the upper band's
# first with its year; and with any day on record the card's last row
# carries the load key, "load a day: less" to "more", whose swatches no
# text covers.
expect List.all(
	List.keep_if(GateDays.heat_models, |e| !(List.is_empty(e.model.heat))),
	|e| {
		lay = Heat.layout(e.model)
		bottom = Heat.grid_bottom(lay.sz, lay.cells)
		right = List.fold(lay.cells, 0.0, |a, c| a.max(c.x + lay.sz.cell))
		begun_mid_week = List.any(List.take_first(e.model.heat, 1), |h| h.dow != 1)
		touched = List.count_if(e.model.heat, |h| h.dow == 1) + (if (begun_mid_week) 1 else 0)
		first_drawn = touched > Heat.max_weeks or List.map(List.take_first(lay.cells, 1), |c| c.h.day) == List.map(List.take_first(e.model.heat, 1), |h| h.day)
		all_weeks = lay.cols == U64.min(touched, Heat.max_weeks) and first_drawn and right <= e.model.win.w - Heat.right_margin + 0.01
		fills = all_weeks and (lay.sz.cell >= Heat.max_cell - 0.01 or bottom >= e.model.win.h - Heat.under_grid - lay.sz.step or right >= e.model.win.w - Heat.right_margin - lay.sz.step)
		owned = Heat.owned(e.model, GateKit.measure)
		keys = List.map(owned, |o| o.key)
		placed = Heat.scene(e.model, GateKit.measure)
		tick_row = |b| List.keep_if(placed, |p| (p.box.y - (Heat.band_top(lay.sz, b) - 16.0)).abs() < 1.0)
		ticks = List.concat(tick_row(0), tick_row(1))
		named = List.all(ticks, |p| List.any(Heat.month_names, |n| Str.starts_with(p.item.text, n)))
		first_year = match List.first(tick_row(0)) {
			Ok(t) => Str.count_utf8_bytes(t.item.text) == 8
			Err(_) => Bool.True
		}
		fills and named and first_year and (List.contains(keys, "'${Heat.less_text}'") or List.contains(keys, "'less'")) and List.contains(keys, "'more'") and List.any(Heat.marks(e.model, GateKit.measure), |m| m.key == "the load key")
	},
)

# The heat grid names each month once in each band, in both faces at every
# size: no two ticks in a row of a band name the same month, so a history
# begun in the days before a month's first Monday names that month there and
# not over its first column too; a band that opens mid-month names that
# month over its first column.
expect List.all(
	List.keep_if(GateDays.heat_models, |e| !(List.is_empty(e.model.heat))),
	|e| {
		lay = Heat.layout(e.model)
		once = |measure| {
			bands = List.map(Heat.bands_of(lay.cells), |b| List.map(Heat.month_ticks(List.keep_if(lay.cells, |c| c.band == b), measure, b == 0), |t| Str.from_utf8_lossy(List.take_first(Str.to_utf8(t.label), 3))))
			!(List.is_empty(List.join(bands))) and List.all(bands, |names| List.all(List.map2(List.drop_last(names, 1), List.drop_first(names, 1), |a, b| a != b), |d| d))
		}
		once(GateKit.measure) and once(GateKit.builtin_measure)
	},
)

# A year draws in two bands, its block centred in the panel's content
# width, and a hover reads the day of the cell under the pointer in either:
# over every cell of the lower band the card names that cell's day, the
# grids moved right of the left edge to centre included.
expect {
	years = List.keep_if(GateDays.heat_models, |e| List.any((Heat.layout(e.model)).cells, |c| c.band == 1))
	centred = |e| {
		lay = Heat.layout(e.model)
		band_w = U64.to_f32(Heat.band_cols(e.model.win, lay.cols)) * lay.sz.step - lay.sz.gap
		left = lay.x0 - Heat.grid_x
		right = e.model.win.w - Heat.right_margin - (lay.x0 + band_w)
		(left - right).abs() < 0.5 or (lay.x0 - Heat.grid_x).abs() < 0.01
	}
	!(List.is_empty(years))
		and List.all(years, centred)
		and List.any(years, |e| (Heat.layout(e.model)).x0 > Heat.grid_x + 1.0)
		and List.all(
			years,
			|e| List.all(
				List.keep_if((Heat.layout(e.model)).cells, |c| c.band == 1),
				|c| match Heat.tip({ ..e.model, mouse_x: c.x + 1.0, mouse_y: c.y + 1.0 }, GateKit.measure) {
					Ok(t) => List.any(Labels.place(t.lines, { boxes: [], segs: [] }), |p| Str.starts_with(p.item.text, c.h.day))
					Err(_) => Bool.False
				},
			),
		)
}

# The data table's numbers line up: in both faces at every size, every
# fitness, fatigue, form and load cell and its header end at their
# column's right edge, so the digits and decimal points stack. Its page
# fills the height down to its card's inner foot: no older row would fit
# under the rows it shows.
expect {
	ok = |measure|
		List.all(
			GateDays.table_models,
			|e| {
				m = e.model
				placed = Table.scene(m, measure)
				aligned = List.all(
					[1, 2, 3, 4],
					|j|
						match Table.anchor_of(j, Table.table_edge(m.win.w, m.plan.detail_day)) {
							Ok(a) => {
								right = a.x
								left = right - Table.num_w - 1.0
								cells = List.keep_if(placed, |p| p.box.y >= Table.rows_top - 30.0 and p.box.x >= left and p.box.x + p.box.w <= right + 0.5 and p.box.x + p.box.w >= right - 30.0)
								!(List.is_empty(cells)) and List.all(cells, |p| (p.box.x + p.box.w - right).abs() < 0.6)
							}
							Err(_) => Bool.True
						},
				)
				page = Table.page_for(m, m.cursor)
				used = List.fold(page.rows, 0.0, |a, r| a + r.h)
				older = match List.first(page.rows) {
					Ok(r) if r.i > 0 => Table.row_h_at(m.day_notes, (List.get(m.days, r.i - 1)) ?? "", m.win.w)
					_ => 0.0
				}
				fills = older == 0.0 or used + older > Table.rows_avail(m.win.w, m.win.h)
				aligned and fills and (Table.rows_avail(m.win.w, m.win.h) - ((Marks.room(Table.card_box(m.win.w, m.win.h, m.plan.detail_day))).y + (Marks.room(Table.card_box(m.win.w, m.win.h, m.plan.detail_day))).h - Table.rows_top_at(m.win.w))).abs() < 0.01
			},
		)
	ok(GateKit.measure) and ok(GateKit.builtin_measure)
}

# The high and low name their scale once: a degree sign after each number
# and the scale's letter one space after the last, C under metric and F
# under imperial, on the rows' blocks and today's card alike.
expect {
	temp = |units, date|
		match Plan.cell(GateDays.plan_forecast, units, date) {
			Shown(s) => s.temp
			_ => ""
		}
	m = { ..GateKit.with_plan(GateKit.athlete_model(GateKit.first_athlete, { w: 1280.0, h: 800.0 }), |t| { ..t, rows: GateDays.plan_rows(GateKit.first_athlete), wx: GateDays.plan_forecast }), view: 4 }
	card = List.map(Plan.card_lines(m), |l| l.text)
	temp(Metric, "2026-11-12") == "12° / 4° C"
		and temp(Imperial, "2026-11-13") == "10° / -5° F"
		and List.contains(card, "12° / 4° C")
}
# the rain chance and the wind share a line, a middle dot between them
expect List.contains(List.map(Plan.block_lines(Plan.cell(GateDays.plan_forecast, Metric, "2026-11-12")), |l| l.text), "60% rain · 25 km/h")

# The ladder's room runs from under today's card to the `more below` line
# over the load strip, which may take two lines, at every size. The list
# draws only rows that show whole, inside the room, or a row taller than
# the room through it, and counts every other row above or below them;
# while rows are hidden below, the next would not fit. The card hugs the
# rows it draws: the line below, when rows are hidden below or the room
# cuts a row, more_gap under the last of them, the total line strip_gap
# under that, and the card's foot card_pad under the total line. A list
# that fills its room keeps the same spacing, so the total line never
# meets the count, and a list not scrolled starts card_pad under the
# card's top.
expect List.all(
	GateDays.plan_models,
	|e| {
		m = e.model
		l = Plan.ladder(m)
		ws = Plan.whole_rows(m)
		hid = Plan.hidden_rows(m)
		w = Plan.shown_whole(m)
		lb = Plan.ladder_box(m)
		next_h = List.get(l.heights, hid.above + List.len(ws)) ?? 0.0
		count = if (Plan.below_line(m) != "") Scroll.more_room else 0.0
		foot = w.bottom + count + Plan.strip_gap + 13.0 + Plan.strip_more(m) + Theme.card_pad
		(l.top + l.room - (m.win.h - Plan.list_foot - Plan.strip_more(m))).abs() < 0.01
			and List.all(ws, |r| (r.top >= l.top - 0.5 and r.top + r.h <= l.top + l.room + 0.5) or r.h > l.room + 0.5)
			and hid.above + List.len(ws) + hid.below == List.len(l.heights)
			and (hid.below == 0 or w.bottom + next_h > l.top + l.room)
			and ((lb.y + lb.h - foot).abs() < 0.01 or (lb.y + lb.h - (m.win.h - Plan.card_foot)).abs() < 0.01)
			and (Plan.strip_top(m) - (w.bottom + count + Plan.strip_gap)).abs() < 0.01
			and (Plan.resolved_off(m) > 0.5 or List.is_empty(ws) or ((List.first(ws)).map_ok(|r| (r.top - (lb.y + Theme.card_pad)).abs() < 0.01) ?? Bool.False))
	},
)

# every row is clipped to the list: the clip holds the room and the row
# highlight's lead above it, and ends where the room does, over the hints
# and the load strip
expect List.all(
	GateDays.plan_models,
	|e| {
		s = Plan.shown_rows(e.model)
		(s.clip.y - (s.at.top - 4.0)).abs() < 0.01 and (s.clip.y + s.clip.h - s.at.bottom).abs() < 0.01 and s.clip.y + s.clip.h <= e.model.win.h - Plan.list_foot + 0.01
	},
)

# a ladder a few pixels into its rows draws none of the row the offset
# cuts at the top: that row goes into the `more above` count
expect {
	e = (List.first(List.keep_if(GateDays.plan_models, |x| Str.contains(x.name, "week at")))) ?? { name: "", model: GateKit.empty_model({ w: 1280.0, h: 800.0 }) }
	m = { ..e.model, plan: { ..e.model.plan, week_off: 9.0 } }
	s = Plan.shown_rows(m)
	match List.first(s.rows) {
		Ok(r) => !(r.whole) and r.top < s.at.top and List.len(Plan.whole_rows(m)) < List.len(s.rows) and (Plan.hidden_rows(m)).above >= 1
		Err(_) => Bool.False
	}
}

# the coach corner draws nothing until a directive exists, the directive
# once one does, and says so when the bus cannot be read
expect {
	m = { ..GateKit.empty_model({ w: 1280.0, h: 800.0 }), view: 4 }
	coach = |note| List.keep_if(List.map(Plan.owned({ ..m, bus_note: note }, GateKit.measure), |t| t.key), |k| Str.starts_with(k, "'the coach"))
	coach(NoDirective) == [] and coach(Note({ what: "opened plan over 30 days", day: "", time: "08:14" })) == ["'the coach opened plan over 30 days at 08:14'"] and coach(Note({ what: "opened plan", day: "", time: "" })) == ["'the coach opened plan'"] and coach(Unreadable) == ["'the coach's last request is unreadable'"]
}

# On every year with history, an event day on screen draws one gold ring
# under its cell, and the legend's swatch joins the grid's shapes; a year
# with no event day draws neither.
expect List.all(
	List.keep_if(GateDays.heat_models, |e| !(List.is_empty(e.model.heat)) and !(List.is_empty(e.model.plan.heat_events))),
	|e| {
		lay = Heat.layout(e.model)
		on = List.count_if(lay.cells, |c| List.contains(e.model.plan.heat_events, c.h.day))
		plain = { ..e.model, plan: { ..e.model.plan, heat_events: [] } }
		on > 0 and List.len(Heat.shapes(e.model, GateKit.measure)) == List.len(Heat.shapes(plain, GateKit.measure)) + on + 1
	},
)

# a Narrow view (Theme.width) drops the weather column: no block on today's
# card or on any row, no icon, and a row's words run to the status column
expect {
	slim = List.keep_if(GateDays.plan_models, |e| Theme.narrow(e.model.win.w))
	!(List.is_empty(slim))
		and List.all(slim, |e| !(Plan.wx_shown(e.model)) and List.is_empty(Plan.sky_marks(e.model, Plan.whole_rows(e.model))) and List.is_empty(Plan.card_lines(e.model)) and List.is_empty(Plan.wx_rows(e.model, Plan.whole_rows(e.model))))
		and List.all(List.keep_if(GateDays.plan_models, |e| !(Theme.narrow(e.model.win.w))), |e| Plan.wx_shown(e.model))
}

# The day panel reads a session's rating from the session_ratings view, so a
# session scored from a rating given on Strava's save screen shows its
# rating, and one rated with `stride rate` the rating that wins; reading
# `ratings` alone shows a Strava-rated session as unrated.
expect Str.contains(Db.day_detail_q, "LEFT JOIN session_ratings r ON r.activity_id = a.id") and !(Str.contains(Db.day_detail_q, "LEFT JOIN ratings "))

# A day that held a session and scored no load is outlined on the year grid,
# never drawn as the rest day beside it, and the key names it while one is on
# screen; a grid with none keeps the key as it was
expect {
	days = GateKit.heat_days
	lifted = (List.last(List.keep_if(days, |h| h.tss <= 0))) ?? { day: "", tss: 0, dow: 0 }
	m0 = { ..GateKit.empty_model({ w: 1280.0, h: 800.0 }), view: 5, heat: days }
	m = { ..m0, day_notes: [{ day: lifted.day, note: "Strength" }] }
	texts = |mm| List.map(Heat.scene(mm, GateKit.measure), |p| p.item.text)
	lifted.day != ""
		and Heat.unscored(m, lifted)
		and !(Heat.unscored(m0, lifted))
		and Heat.cell_shapes({ x: 0.0, y: 0.0, w: 10.0, h: 10.0 }, Bool.True, Theme.panel) != Heat.cell_shapes({ x: 0.0, y: 0.0, w: 10.0, h: 10.0 }, Bool.False, Theme.panel)
		and List.contains(texts(m), Heat.unscored_text)
		and !(List.contains(texts(m0), Heat.unscored_text))
		and List.contains(texts(m), Heat.less_text)
}

# the year's key sits under the grid's left edge, 16 under its last row,
# where the grid it names ends, and the hovered day's line under the key
expect {
	m = { ..GateKit.empty_model({ w: 1280.0, h: 800.0 }), view: 5, heat: GateKit.heat_days }
	lay = Heat.layout(m)
	!(List.is_empty(lay.cells))
		and (Heat.key_y(m) - (Heat.grid_bottom(lay.sz, lay.cells) + 16.0)).abs() < 0.01
		and (Heat.key_left(m) - lay.x0).abs() < 0.01
}

# the week opens on today's row with the days gone by counted above it, a
# rest day that passed without load among them, while the list outruns its
# room; a scroll moves it from there
expect {
	m0 = { ..GateKit.empty_model({ w: 632.0, h: 520.0 }), view: 4 }
	done = { ..Plan.blank_row, past: Bool.True, status: "done", act_name: "Run", act_secs: 1800, act_load: 30 }
	today = { ..Plan.blank_row, today: Bool.True, status: "open", typ: "endurance", detail: "easy spin" }
	ahead = { ..Plan.blank_row, status: "open", typ: "rest", detail: "rest day" }
	rested = { ..Plan.blank_row, past: Bool.True, typ: "rest", status: "open", day_load_known: Bool.True, day_load: 0.0 }
	m1 = GateKit.with_plan(m0, |t| { ..t, rows: [done, done, rested, today, ahead, ahead, ahead, ahead] })
	m = { ..m1, plan: { ..m1.plan, week_off: Plan.at_today } }
	opened = (List.first(Plan.whole_rows(m))).map_ok(|r| r.p.today) == Ok(Bool.True) and (Plan.hidden_rows(m)).above == 3
	scrolled = (List.first(Plan.whole_rows({ ..m, plan: { ..m.plan, week_off: 0.0 } }))).map_ok(|r| r.p.past) == Ok(Bool.True)
	opened and scrolled
}

# a week of one row draws a card that hugs it, its total line 16 under the
# row, never a column of empty card
expect {
	m0 = { ..GateKit.empty_model({ w: 1280.0, h: 800.0 }), view: 4 }
	one = GateKit.with_plan(m0, |t| { ..t, rows: [{ ..Plan.blank_row, past: Bool.True, status: "done", act_name: "Run", act_secs: 1800, act_load: 30 }] })
	lad = Plan.ladder(one)
	lb = Plan.ladder_box(one)
	row_end = lad.top + List.fold(lad.heights, 0.0, |a, h| a + h)
	(Plan.strip_top(one) - (row_end + Plan.strip_gap)).abs() < 0.01
		and lb.y + lb.h < 800.0 - Plan.card_foot - 1.0
}

# the log's title is written whole at its 15-point size at every width,
# beside the mode control or on its own row under it, the card below it;
# a Narrow view takes the row under the control
expect {
	whole = |e| List.any(Table.scene(e.model, GateKit.measure), |p| p.item.text == Table.title_text and p.item.size == 15.0 and p.box.y + p.box.h <= (Table.card_box(e.model.win.w, e.model.win.h, e.model.plan.detail_day)).y)
	List.all(GateDays.table_models, whole) and !(Table.title_beside(432.0)) and Table.title_beside(1280.0)
}

# the week's title and its quest label are written at every size, the title
# whole on one row or wrapped onto the next, and neither ever dropped
expect {
	planned = List.keep_if(GateDays.plan_models, |e| (Plan.week_count(e.model)).total > 0)
	written = |e| {
		owned = Plan.owned(e.model, GateKit.measure)
		GateKit.writes(owned, Plan.title_text) and GateKit.writes(owned, "${Plan.quest_label((Plan.week_count(e.model)).done, (Plan.week_count(e.model)).total)}")
	}
	!(List.is_empty(planned)) and List.all(planned, written)
}

# a planned week names each pip's weekday under it, Monday first
expect {
	m0 = { ..GateKit.empty_model({ w: 1280.0, h: 800.0 }), view: 4 }
	m = GateKit.with_plan(m0, |t| { ..t, week: { done: 0, total: 4 }, rows: List.map([0, 1, 2, 3], |i| { ..Plan.blank_row, wi: i }) })
	texts = List.map(Plan.scene(m, GateKit.measure), |p| p.item.text)
	List.count_if(texts, |t| t == "M" or t == "T" or t == "W" or t == "F" or t == "S") == 7
		and List.contains(texts, "0 of 4 planned done")
}

# a narrow log drops load first and then fatigue, keeps form beside
# fitness, and right-aligns the last column it keeps to the card's inside
# right edge; a wide one keeps every column where it stands
expect {
	narrow = 480.0
	shown = |edge|
		List.keep_if(
			[1, 2, 3, 4, 5],
			|j|
				match Table.anchor_of(j, edge) {
					Ok(_) => Bool.True
					Err(_) => Bool.False
				},
		)
	shown(narrow) == [1, 3]
		and (Table.anchor_of(3, narrow)) == Ok({ x: narrow - Theme.card_pad, align: Right })
		and shown(2000.0) == [1, 2, 3, 4, 5]
		and Table.anchor_of(2, 2000.0) == Ok(Table.col_anchor(2))
}

# the week list's "more below" and "more above" lines start at the card's
# inside left, as every scrolling card's do
expect {
	m = { ..GateKit.empty_model({ w: 1280.0, h: 800.0 }), view: 4 }
	(Plan.shown_rows(m)).at.hint_x == Theme.edge_l + Theme.card_pad
}

# the pip under the pointer names its day and its shade's meaning in the
# quest label's place, and no pip under it leaves the label as it was
expect {
	m0 = { ..GateKit.empty_model({ w: 1280.0, h: 800.0 }), view: 4 }
	rows = [{ ..Plan.blank_row, wi: 2, status: "done", act_name: "Ride", act_secs: 3600, act_load: 60 }]
	m = GateKit.with_plan(m0, |t| { ..t, rows, week: { done: 1, total: 4 } })
	b = Plan.pip_box(m, 2)
	over = { ..m, mouse_x: b.x + 2.0, mouse_y: b.y + 2.0 }
	Plan.pip_said(over) == Ok("Wed: done") and Plan.pip_said({ ..m, mouse_x: 0.0, mouse_y: 0.0 }) == Err(NoPip)
}

# a total line too long for one line wraps onto a second, never cut
expect {
	m0 = { ..GateKit.empty_model({ w: 632.0, h: 600.0 }), view: 4 }
	m = GateKit.with_plan(m0, |t| { ..t, rows: [{ ..Plan.blank_row, past: Bool.True, status: "done", act_name: "Run", act_secs: 1800, act_load: 0, act_load_known: Bool.False }], week_tss: { ..Db.no_week_load, last: 55, sessions: 1, unscored: 1 } })
	Plan.strip_lines_n(m) == 2
}

# A step the plan owes the engine reads as the window takes it: U where
# Strava is connected, the coach's words beside a coach agent, and the
# terminal's step with neither; today's card says a forecast that could not
# be read in that form, and the week strip a week not yet analyzed.
expect {
	base = (List.first(List.keep_if(GateDays.plan_models, |e| Str.contains(e.name, "forecast could not be read")))) ?? { name: "", model: GateKit.empty_model({ w: 980.0, h: 600.0 }) }
	m0 = { ..base.model, plan: { ..base.model.plan, week_tss: { ..base.model.plan.week_tss, analyzed: Bool.False } } }
	linked = { ..m0, settings: { ..m0.settings, stored: { ..m0.settings.stored, connected: Bool.True } } }
	coached = { ..m0, coach: { ..m0.coach, on: Bool.True, found: Bool.True, agents: { claude: Bool.True, codex: Bool.False, agy: Bool.False } } }
	alone = { ..m0, coach: { ..m0.coach, on: Bool.False } }
	card = |m| Plan.card_cell(m) == Absent(Plan.unreadable_said(m))
	Plan.unreadable_said(linked) == "could not read the weather forecast - press U to update"
		and Plan.unreadable_said(coached) == "could not read the weather forecast - ask the coach to connect Strava, then press U to update"
		and Plan.unreadable_said(alone) == "could not read the weather forecast - in a terminal: stride setup, then press U to update"
		and Plan.strip_said(linked) == "this week's load is not scored yet - press U to update"
		and !(Say.names_command(Plan.strip_said(coached))) and Say.names_command(Plan.strip_said(alone))
		and card(linked) and card(coached) and card(alone)
}

# The coach's words are never cut: no text the plan places ends in three
# dots, in both faces at every size. The list keeps a row whole under
# today's card, and where the list opens by itself today's prescription
# reads whole on screen, in the card or on today's row under it.
expect List.all(
	GateDays.plan_models,
	|e| {
		m = e.model
		uncut = |face| List.all(Plan.scene(m, face), |p| !(Str.ends_with(Str.trim(p.item.text), "...")) and !(Str.ends_with(Str.trim(p.item.text), "…")))
		card = Plan.today_card(m)
		read = m.plan.week_off >= 0.0 or !(List.is_empty(card.dlines)) or List.any(Plan.whole_rows(m), |r| r.p.today and r.p.detail == card.today.detail)
		uncut(GateKit.measure) and uncut(GateKit.builtin_measure) and !(List.is_empty(Plan.whole_rows(m))) and read
	},
)

# Every word the coach wrote for today is reachable beside the panel: with
# a prescription and a why twice the long ones, and a why of some 1,200
# characters, each word reads in today's card or on today's row as the
# list scrolls through it, and the card ends above the list's foot.
expect {
	twice = |s| "${s} ${s}"
	cases = [
		{ detail: twice(GateDays.long_detail), why: twice(GateDays.long_rationale) },
		{ detail: GateDays.long_detail, why: Str.join_with(List.repeat(GateDays.long_rationale, 9), " ") },
	]
	words = |s| List.keep_if(Str.split_on(s, " "), |w| w != "")
	List.all(
		cases,
		|c| List.all(
			[{ w: 432.0, h: 566.0 }, { w: 500.0, h: 566.0 }],
			|sz| {
				rows = List.map(GateDays.plan_rows(GateKit.first_athlete), |p| if (p.today) { ..p, detail: c.detail, rationale: c.why } else p)
				m = { ..GateKit.with_plan(GateKit.athlete_model(GateKit.first_athlete, sz), |t| { ..t, rows, wx: GateDays.plan_forecast }), view: 4 }
				card = Plan.today_card(m)
				# from the offset that rests the list on today's row, a line at a time
				start = Plan.off_at((Plan.ladder(m)).heights, Plan.today_index(m))
				drawn = List.join(
					List.map_with_index(
						List.repeat(0, 100),
						|_, i| {
							mo = { ..m, plan: { ..m.plan, week_off: start + U64.to_f32(i) * 12.0 } }
							List.map(Plan.row_texts(mo, GateKit.measure, Plan.whole_rows(mo)), |l| l.item.text)
						},
					),
				)
				seen = List.join(List.map(List.join([card.dlines, card.rlines, drawn]), words))
				List.all(List.concat(words(c.detail), words(c.why)), |w| List.contains(seen, w))
					and (Plan.card_box(m, card.h)).y + card.h <= m.win.h - Plan.list_foot
			},
		),
	)
}

# The day tab's title row: in every mode at every gated size the switch
# ends on the content's right edge and the lead starts on its left
# (GateLook.judge_title).
expect {
	title = |scene, marks| |m| GateLook.judge_title(m.win.w, m.view, scene(m, GateKit.measure), marks(m))
	GateKit.failures(title(Plan.scene, Plan.marks), GateDays.plan_models) == []
		and GateKit.failures(title(Table.scene, Table.marks), GateDays.table_models) == []
		and GateKit.failures(title(Heat.scene, |m| Heat.marks(m, GateKit.measure)), GateDays.heat_models) == []
}

# A row taller than the list beside the panel, today's with a why of some
# 1,200 characters, resting on today: the room's foot cuts it, and it fills
# the room down to the line below. Every line of it that fits shows, the
# next would not, and its last line ends cut_lead over where the row, its
# highlight and the list end; the line below stands more_gap under that and
# names the row ahead of the count and the step after it, "today's row
# continues, 3 more below - scroll down", inside the card; the total line
# strip_gap under the count.
# The rows' clip lands on the screen where the views' camera draws the
# room: moved down by a stacked title row's shift, then scaled.
expect {
	why = Str.join_with(List.repeat(GateDays.long_rationale, 9), " ")
	List.all(
		[{ w: 432.0, h: 566.0 }, { w: 500.0, h: 566.0 }, { w: 980.0, h: 600.0 }],
		|sz| {
			rows = List.map(GateDays.plan_rows(GateKit.first_athlete), |p| if (p.today) { ..p, detail: GateDays.long_detail, rationale: why } else p)
			m0 = { ..GateKit.with_plan(GateKit.athlete_model(GateKit.first_athlete, sz), |t| { ..t, rows, wx: GateDays.plan_forecast }), view: 4 }
			m = { ..m0, plan: { ..m0.plan, week_off: Plan.at_today } }
			lad = Plan.ladder(m)
			foot = lad.top + lad.room
			w = Plan.shown_whole(m)
			lb = Plan.ladder_box(m)
			hid = Plan.hidden_rows(m)
			said = if (hid.below > 0) "today's row continues, ${U64.to_str(hid.below)} more below - scroll down" else "today's row continues - scroll down"
			below = List.keep_if(Plan.scene(m, GateKit.measure), |p| p.item.text == said)
			s = Plan.shown_rows(m)
			px = Scroll.clip_px(s.clip, 1.5, 35.0)
			clip = (px.y - (s.clip.y + 35.0) * 1.5).abs() < 0.01 and (px.height - s.clip.h * 1.5).abs() < 0.01
			match List.last(Plan.whole_rows(m)) {
				Ok(r) => {
					tops = List.keep_oks(Plan.row_texts(m, GateKit.measure, [r]), |l| if (l.item.size == 11.0) (List.first(l.spots)).map_ok(|p| p.y) else Err(NotWhy))
					last = List.fold(tops, 0.0, |a, y| a.max(y)) + 11.0
					r.p.today
						and r.top + r.h > foot
						and !(List.is_empty(tops))
						and last + 16.0 + Plan.cut_lead > foot
						and (w.bottom - (last + Plan.cut_lead)).abs() < 0.01
						and ((Plan.lit_span_in(m, Plan.sheet(m), r)).y1 - w.bottom).abs() < 0.01
						and Plan.below_line(m) == said
						and List.len(below) == 1
						and List.all(below, |p| (p.box.y - (w.bottom + Scroll.more_gap)).abs() < 0.01 and p.box.x + p.box.w <= lb.x + lb.w - Theme.card_pad + 0.01)
						and (Plan.strip_top(m) - (w.bottom + Scroll.more_room + Plan.strip_gap)).abs() < 0.01
						and clip
				}
				Err(_) => Bool.False
			}
		},
	)
}

# A list whose top cuts a row draws none of it and counts it above, and
# its first whole row starts at the list's top, right under the `more
# above` line, the room the cut row leaves going to the list's foot: at
# every size, through the week a few pixels at a time.
expect List.all(
	List.keep_if(GateDays.plan_models, |e| Str.contains(e.name, " week at ")),
	|e| List.all(
		List.map_with_index(List.repeat(0, 20), |_, i| U64.to_f32(i) * 11.0),
		|off| {
			m = { ..e.model, plan: { ..e.model.plan, week_off: off } }
			s = Plan.shown_rows(m)
			match (List.first(s.rows), List.first(Plan.whole_rows(m))) {
				(Ok(r), Ok(w)) => r.whole or r.top >= s.at.top - 0.5 or (w.top - s.at.top).abs() < 0.01
				(Ok(_), Err(_)) => Bool.False
				_ => Bool.True
			}
		},
	),
)

# A session type reads in words, "easy_run" as "easy run", on today's
# card's head and on the row's type pill, and the stored type is left as
# the coach wrote it.
expect {
	rows = List.map(GateDays.plan_rows(GateKit.first_athlete), |p| if (p.today or p.day == "2026-11-13") { ..p, typ: "easy_run", status: "open" } else p)
	m0 = { ..GateKit.with_plan(GateKit.athlete_model(GateKit.first_athlete, { w: 1280.0, h: 800.0 }), |t| { ..t, rows, wx: GateDays.plan_forecast }), view: 4 }
	m = { ..m0, plan: { ..m0.plan, week_off: Plan.at_today } }
	texts = List.map(Plan.scene(m, GateKit.measure), |p| p.item.text)
	Str.starts_with((Plan.today_card(m)).head, "today - easy run")
		and List.contains(texts, "easy run")
		and !(List.any(texts, |t| Str.contains(t, "easy_run")))
		and List.any(m.plan.rows, |p| p.typ == "easy_run")
}
