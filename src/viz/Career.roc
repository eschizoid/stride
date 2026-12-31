import rr.Color
import rr.Draw
import core.Fmt
import core.Say
import core.Sports
import core.Say
import core.Units
import CareerRaces
import CareerTiles
import CareerWork
import Chart
import Chrome
import Db
import DisplayScale
import Heat
import Hud
import Labels
import NavIcons
import Marks
import Scene
import Segmented
import Theme
import Ui
import Wrap

Career :: [].{
	# The whole story of one sport: every month since the first session, in
	# the order it happened, as three panels on one month axis, a hairline
	# between years. FITNESS is the family's CTL at each month's close
	# (monthly_family_fitness, over that family's sessions alone, whatever
	# scored them), so every sport the athlete trains draws one. THRESHOLD
	# is the family's month-close threshold (monthly_threshold: watts for a
	# power family, metres per second for a pace one, kilograms for a tonnage
	# arc) as a step line, since a threshold holds until an effort moves it;
	# neither is season's ftp_end, a family-weighted daily fold with its own
	# body in ReportSeason. HOURS is the family's moving time each month
	# (monthly_family_load). A comet rides the fitness line on arrival and the
	# header digits rack up beneath it: the reveal animates, the values never
	# do. Every drawn height and position is the datum; only WHEN it appears
	# is staged. Tick-driven throughout, so a V-key recording is regenerable.
	pad : F32
	pad = 64.0

	# the arrival sweep, in ticks: five years wants longer than the form
	# board's half second, and any click completes it (main.roc zeroes
	# view_anim, whose zero means "settled" everywhere). A capture of this
	# view waits the whole sweep out (Captures.settle_ticks).
	sweep_ticks : U64
	sweep_ticks = 120

	dur : F32
	dur = U64.to_f32(sweep_ticks)

	# eased progress through the sweep: 0 at arrival, 1 settled
	progress : Ui.Model -> F32
	progress = |model| {
		age = model.tick - model.view_anim
		if (model.view_anim == 0 or U64.to_f32(age) >= dur) (1.0)
		else {
			p = U64.to_f32(age) / dur
			1.0 - (1.0 - p) * (1.0 - p)
		}
	}

	# the spine F has cycled to: the index wraps over the families the
	# athlete has, so the renderer and the focus row name the same one at
	# every press; none when the athlete has no family at all
	spine_at : List(Db.CareerSpine), U64 -> Db.CareerSpine
	spine_at = |spines, idx| {
		n = List.len(spines)
		match List.get(spines, (if (n == 0) 0 else idx % n)) {
			Ok(c) => c
			Err(_) => { fam: "", kind: "", rows: [] }
		}
	}

	# the kind of a page whose family has sessions and no threshold: it
	# draws the family's fitness line and no dots
	no_trend : Str
	no_trend = "none"

	# the pages F cycles: every family's threshold trends in the order given,
	# then a page for every sport and place whose sessions have a told share
	# of work (CareerWork.pages), then the running family's race times where
	# a run holds a best (CareerRaces.pages), then every family the athlete
	# has sessions in and no trend for, widest first by sessions, so no
	# sport the athlete trains is missing from the view. The trends lead, so
	# the page the view opens on draws a line whenever the athlete has one,
	# and the shares follow, so an athlete with no threshold opens on how
	# much of her sessions was work.
	cycle_fams : List(Db.SpineFam), List(Db.CareerSport), List(Db.Work), List(Db.RaceBest) -> List(Db.SpineFam)
	cycle_fams = |fams, sports, works, races| {
		missing = List.keep_if(fold_families(sports), |f| f.sport != "" and !(List.any(fams, |s| s.fam == f.sport)))
		List.join([fams, CareerWork.pages(works), CareerRaces.pages(races), List.map(missing, |f| { fam: f.sport, kind: no_trend, months: 0 })])
	}

	# a sport named in a sentence. A spelling with a plain name, its own or
	# its family's, reads in the words every CLI table uses for the same
	# sessions (core.Sports.plain_name); any other spelling is a sport type
	# a pace curve keeps apart from its family, so it reads as its own
	# words (TrailRun is trail run, beside running)
	sport_word : Str -> Str
	sport_word = |s| if (Sports.has_plain_name(s)) Sports.plain_name(s) else Sports.words_of(s)

	# the sport a page is about, as its heading, cards and legend name it, in
	# plain words on every page, with a trend or without
	page_word : Db.CareerSpine -> Str
	page_word = |cur| sport_word(cur.fam)

	# a spine value at its kind's resolution (Db.spine_scale), in its
	# family's own units - and, for the kilometre family, the ATHLETE's
	# units. Power reads as watts; pace converts the stored SPEED to time
	# over the family's distance, which is what an athlete in that sport
	# actually says, through core Units.sport_pace on the very speed analyze
	# stored (spine_speed), the body the CLI renders with, so the two
	# surfaces cannot disagree on a label.
	# Tonnage is mass lifted in a month (kg, from strength_sets): under a
	# tonne it reads as whole kg, above as tonnes to one decimal - integer
	# arithmetic on the tenths-of-kg value, so no float rounding mode can
	# disagree between the axis and the peak label.
	spine_label : [Metric, Imperial], I64, Str, Str -> Str
	spine_label = |units, v, kind, fam|
		if (kind == "power") "${I64.to_str(v // Db.spine_scale(kind))}W"
		else if (kind == fitness_kind) I64.to_str(v // 10)
		else if kind == "tonnage" {
			kg = v // Db.spine_scale(kind)
			if (kg < 1000) "${I64.to_str(kg)}kg"
			else {
				tenths_t = (v + 500) // 1000
				"${I64.to_str(tenths_t // 10)}.${I64.to_str(tenths_t % 10)}t"
			}
		}
		else Units.sport_pace(units, fam, spine_speed(v))

	# career_totals groups by sport_type; the composition bar wants FAMILIES,
	# so members are merged on Sports.canonical and the result re-sorted
	# widest-first. The fold pins a family to where its LARGEST member first
	# appeared and only adds to it afterwards, so without the sort a family
	# split evenly across two members could finish larger than one that sat
	# between them and still draw behind it.
	fold_families : List(Db.CareerSport) -> List({ sport : Str, sessions : I64 })
	fold_families = |sports| {
		folded = List.fold(
			sports,
			[],
			|acc, s| {
				c = Sports.canonical(s.sport)
				if List.is_empty(List.keep_if(acc, |x| x.sport == c)) {
					List.append(acc, { sport: c, sessions: s.sessions })
				} else {
					List.map(acc, |x| if (x.sport == c) ({ ..x, sessions: x.sessions + s.sessions }) else x)
				}
			},
		)
		List.sort_with(folded, |a, b| b.sessions.order_relative_to(a.sessions))
	}

	# the share of all sessions, in percent, under which a family is too
	# narrow to read as its own segment of the composition strip
	strip_min_pct : I64
	strip_min_pct = 2

	# the narrowest segment the strip draws, so the smallest family is still
	# a swatch the pointer can find rather than a hairline
	strip_min_w : F32
	strip_min_w = 8.0

	# Families with no colour of their own all wear the same faint ink, so
	# side by side they would read as one segment: two or more fold into one
	# `other` segment, its sport naming them (other_prefix), which its key
	# item lists ("other (soccer, sail, alpine ski)").
	fold_colourless : List({ sport : Str, sessions : I64 }) -> List({ sport : Str, sessions : I64 })
	fold_colourless = |fams| {
		grey = |f| f.sport != "other" and Theme.sport_color(f.sport) == Theme.other_c
		greys = List.keep_if(fams, grey)
		if List.len(greys) < 2 {
			fams
		} else {
			List.append(List.keep_if(fams, |f| !(grey(f))), { sport: "${other_prefix}${Str.join_with(List.map(greys, |f| f.sport), ",")}", sessions: List.fold(greys, 0.I64, |a, f| a + f.sessions) })
		}
	}

	# the longest list of names the folded segment's key item spells out; a
	# longer one is counted, so the item fits a legend cell
	other_names_most : U64
	other_names_most = 28

	other_prefix : Str
	other_prefix = "other:"

	# one `other` segment holding these, named by every sport it holds, a
	# folded segment's own sports included, so its key item can list them
	other_of : List({ sport : Str, sessions : I64 }) -> { sport : Str, sessions : I64 }
	other_of = |segs| {
		held = List.join(List.map(segs, |s| if (Str.starts_with(s.sport, other_prefix)) Str.split_on(Str.drop_prefix(s.sport, other_prefix), ",") else if (s.sport == "other") [] else [s.sport]))
		{ sport: "${other_prefix}${Str.join_with(held, ",")}", sessions: List.fold(segs, 0.I64, |a, s| a + s.sessions) }
	}

	# a segment's name in its key item: its sport's word, or for the folded
	# colourless sports "other" and the sports it holds
	segment_name : Str -> Str
	segment_name = |sport|
		if Str.starts_with(sport, other_prefix) {
			sports = List.map(Str.split_on(Str.drop_prefix(sport, other_prefix), ","), sport_word)
			names = Str.join_with(sports, ", ")
			if (Str.count_utf8_bytes(names) <= other_names_most) "other (${names})" else "other (${U64.to_str(List.len(sports))} sports)"
		} else {
			sport_word(sport)
		}

	# the strip's segments: families at or above strip_min_pct keep their
	# own segment in the order given; two or more below it fold into one
	# `other` segment at the end. A single small family keeps its own name,
	# since folding one family into `other` would only hide which it is.
	strip_segments : List({ sport : Str, sessions : I64 }) -> List({ sport : Str, sessions : I64 })
	strip_segments = |given| {
		fams = fold_colourless(given)
		total = List.fold(fams, 0.I64, |a, f| a + f.sessions)
		small = |f| f.sessions * 100 < total * strip_min_pct
		kept = List.keep_if(fams, |f| !small(f))
		smalls = List.keep_if(fams, small)
		if List.len(smalls) < 2 {
			List.concat(kept, smalls)
		} else {
			List.append(kept, other_of(smalls))
		}
	}

	# each segment's width across total_w: proportional to its sessions, never
	# under strip_min_w, and the room the widened segments take comes off the
	# others in proportion, so the strip still ends at total_w
	strip_widths : List(I64), F32 -> List(F32)
	strip_widths = |counts, total_w| {
		tot = List.fold(counts, 0.I64, |a, c| a + c)
		if tot <= 0 {
			[]
		} else {
			raw = List.map(counts, |c| I64.to_f32(c) / I64.to_f32(tot) * total_w)
			floor_sum = List.fold(raw, 0.0, |a, w| if (w < strip_min_w) (a + strip_min_w) else a)
			wide_sum = List.fold(raw, 0.0, |a, w| if (w < strip_min_w) a else a + w)
			scale = if (wide_sum <= 0.0) (1.0) else (total_w - floor_sum) / wide_sum
			List.map(raw, |w| if (w < strip_min_w) strip_min_w else w * scale)
		}
	}

	# ── the strip's legend. Under the strip, a list with one entry per
	# segment, in the strip's order: a swatch in the sport's colour, the
	# sport's name in the prose face, and right-aligned in the data face its
	# session count in the bright ink and its share of every session in the
	# faint ink, to a tenth of a percent. The list runs down its columns,
	# each as wide as the room shared by that many, from the plots' left
	# edge to the card's inner right edge. It takes the width's most
	# columns (legend_cols_most), or more where its entries would otherwise
	# run past legend_rows_most rows, and never more than fit. Whether a
	# number of columns fits is judged at a budget per entry, legend_char_w
	# per byte of the widest name, count and share, the built-in face's
	# widest lower-case letter or digit at legend_size, so the card's
	# height needs no face; a name wider than its column after all ends in
	# "...".
	legend_size : F32
	legend_size = 11.0

	legend_char_w : F32
	legend_char_w = 6.5

	# the room between the name, the count and the share, and between two
	# columns; a swatch and the room before its name are Marks' keys
	cell_gap : F32
	cell_gap = 6.0

	col_gap : F32
	col_gap = 16.0

	# the room between the strip's foot and the legend's first row, and the
	# pitch of its rows
	legend_drop : F32
	legend_drop = 10.0

	legend_pitch : F32
	legend_pitch = 20.0

	# the strip's height
	strip_h : F32
	strip_h = 12.0

	# the most columns the legend takes at a width: five on a Full view, two
	# on a Half one and one on a Narrow one (Theme.width)
	legend_cols_most : F32 -> U64
	legend_cols_most = |win_w|
		match Theme.width(win_w) {
			Full => 5
			Half => 2
			Narrow => 1
		}

	# the rows past which the legend takes another column where one fits,
	# so a long list leaves the chart above it its room
	legend_rows_most : U64
	legend_rows_most = 5

	# a share of every session in whole percents rounded half up, as "43%",
	# and a sliver that rounds to none as "under 1%", never 0
	share_text : I64, I64 -> Str
	share_text = |n, total|
		if total <= 0 or n <= 0 {
			"0%"
		} else {
			p = (n * 200 + total) // (2 * total)
			if (p == 0) "under 1%" else "${I64.to_str(p)}%"
		}

	# a sport's count of sessions with its unit
	count_text : I64 -> Str
	count_text = |n| if (n == 1) "1 session" else "${Db.grouped(n)} sessions"

	Entry : { sport : Str, name : Str, count : Str, share : Str }

	entries_of : List({ sport : Str, sessions : I64 }) -> List(Entry)
	entries_of = |segs| {
		total = List.fold(segs, 0.I64, |a, s| a + s.sessions)
		List.map(segs, |s| { sport: s.sport, name: segment_name(s.sport), count: count_text(s.sessions), share: share_text(s.sessions, total) })
	}

	# the budget of the widest of a list of strings
	budget : List(Str) -> F32
	budget = |ss| legend_char_w * U64.to_f32(List.fold(ss, 0, |a, s| U64.max(a, Str.count_utf8_bytes(s))))

	# The legend's grid across a room: its columns, its rows, each column's
	# width, and the budgets of its count and share. It wants `most`
	# columns, or as many as keep it to legend_rows_most rows if that is
	# more, and takes the most of those whose entries fit their budget with
	# col_gap between columns, one when none does; the entries fill its
	# columns top to bottom, so a column holds `rows` of them.
	Grid : { cols : U64, rows : U64, col_w : F32, count_w : F32, share_w : F32 }

	grid_of : List(Entry), F32, U64 -> Grid
	grid_of = |es, room, most| {
		n = List.len(es)
		count_w = budget(List.map(es, |e| e.count))
		share_w = budget(List.map(es, |e| e.share))
		need = Marks.swatch_room + budget(List.map(es, |e| e.name)) + cell_gap + count_w + cell_gap + share_w
		width_of = |c| (room - col_gap * U64.to_f32(c - 1)) / U64.to_f32(c)
		want = U64.max(U64.max(most, 1), (n + legend_rows_most - 1) // legend_rows_most)
		cols = List.fold(List.map_with_index(List.repeat({}, want), |_u, i| i + 1), 1, |a, c| if (width_of(c) >= need) c else a)
		rows = if (n == 0) 0 else (n + cols - 1) // cols
		{ cols, rows, col_w: width_of(cols), count_w, share_w }
	}

	# the legend's room: from the plots' left edge to the card's inner
	# right edge
	legend_x0 : F32
	legend_x0 = pad + Theme.card_pad

	legend_x1 : F32 -> F32
	legend_x1 = |win_w| Theme.right_edge(win_w) - Theme.card_pad

	# ── the compact legend. On a window shorter than the smallest
	# (DisplayScale.min_height) a list a row per sport would leave the
	# chart above it too short to label its axes, so the legend there
	# flows instead: each entry its swatch, its name and its count, the
	# share left to the strip's tooltip, left to right from the plots' left
	# edge, col_gap apart, an entry that would pass the card's inner right
	# edge starting the next row, compact_pitch apart. It takes at most
	# compact_rows_most rows; where every sport would need more, the
	# leading segments that fit keep their entries and the rest fold into
	# one `other` segment after them, on the strip as in its legend.
	compact : Ui.Model -> Bool
	compact = |model| model.win.h < I32.to_f32(DisplayScale.min_height)

	compact_rows_most : U64
	compact_rows_most = 2

	compact_pitch : F32
	compact_pitch = 16.0

	# a compact entry's budget: its swatch, its name and its count
	compact_w : Entry -> F32
	compact_w = |e| Marks.swatch_room + budget([e.name]) + cell_gap + budget([e.count])

	# The row of each entry of the given widths, flowing from x0 with
	# col_gap between entries: an entry that would end past x1 starts the
	# next row, unless it is its row's first, which keeps the row however
	# wide it is.
	flow : List(F32), F32, F32 -> List(U64)
	flow = |ws, x0, x1|
		(
			List.fold(
				ws,
				{ x: x0, row: 0, out: [] },
				|st, w| {
					row = if (st.x > x0 and st.x + w > x1) st.row + 1 else st.row
					x = if (row == st.row) st.x else x0
					{ x: x + w + col_gap, row, out: List.append(st.out, row) }
				},
			)
		).out

	# the rows a compact legend of these segments takes across a window
	# win_w wide
	compact_rows : List({ sport : Str, sessions : I64 }), F32 -> U64
	compact_rows = |segs, win_w| List.fold(flow(List.map(entries_of(segs), compact_w), legend_x0, legend_x1(win_w)), 0, |a, r| U64.max(a, r + 1))

	# the first k segments and one `other` holding the rest
	fold_after : List({ sport : Str, sessions : I64 }), U64 -> List({ sport : Str, sessions : I64 })
	fold_after = |segs, k| List.append(List.take_first(segs, k), other_of(List.drop_first(segs, k)))

	# The segments the strip and its legend show on a window win_w wide:
	# every one, or in a compact legend that would run past `most` rows
	# (compact_rows_most, or one row where the panels need the room, steps)
	# the most leading ones that fit beside one `other` holding the rest
	# and naming them (other_of).
	shown_of : List({ sport : Str, sessions : I64 }), F32, Bool -> List({ sport : Str, sessions : I64 })
	shown_of = |segs, win_w, tight| shown_most(segs, win_w, tight, compact_rows_most)

	shown_most : List({ sport : Str, sessions : I64 }), F32, Bool, U64 -> List({ sport : Str, sessions : I64 })
	shown_most = |segs, win_w, tight, most|
		if !tight or compact_rows(segs, win_w) <= most {
			segs
		} else {
			ks = List.map_with_index(List.repeat({}, List.len(segs)), |_u, i| i)
			best = List.fold(ks, 0, |a, k| if (compact_rows(fold_after(segs, k), win_w) <= most) k else a)
			fold_after(segs, best)
		}

	shown_segments : Ui.Model -> List({ sport : Str, sessions : I64 })
	shown_segments = |model| shown_at(model, (steps(model)).most)

	shown_at : Ui.Model, U64 -> List({ sport : Str, sessions : I64 })
	shown_at = |model, most| shown_most(strip_segments(fold_families(model.career_sports)), model.win.w, compact(model), most)

	legend_entries : Ui.Model -> List(Entry)
	legend_entries = |model| entries_of(shown_segments(model))

	legend_grid : Ui.Model -> Grid
	legend_grid = |model| grid_of(legend_entries(model), legend_x1(model.win.w) - legend_x0, legend_cols_most(model.win.w))

	# the rows the legend takes, one at the least
	legend_rows : Ui.Model -> U64
	legend_rows = |model| legend_rows_at(model, (steps(model)).most)

	legend_rows_at : Ui.Model, U64 -> U64
	legend_rows_at = |model, most| U64.max(1, if (compact(model)) compact_rows(shown_at(model, most), model.win.w) else (grid_of(entries_of(shown_at(model, most)), legend_x1(model.win.w) - legend_x0, legend_cols_most(model.win.w))).rows)

	# the pitch of the legend's rows
	pitch_of : Ui.Model -> F32
	pitch_of = |model| if (compact(model)) compact_pitch else legend_pitch

	# a name cut to a room: whole when it fits, else the longest opening
	# that fits with three dots after it, and the three dots alone at worst
	name_cut : Str, F32, Scene.Measure -> Str
	name_cut = |s, room, measure|
		if (measure(s, legend_size, Prose) <= room) s else name_cut_more(s, room, measure)

	name_cut_more : Str, F32, Scene.Measure -> Str
	name_cut_more = |s, room, measure| {
		shorter = Str.trim_end(Str.from_utf8_lossy(List.drop_last(Str.to_utf8(s), 1)))
		if (shorter == "") "..."
		else if (measure("${shorter}...", legend_size, Prose) <= room) "${shorter}..."
		else name_cut_more(shorter, room, measure)
	}

	# The legend as drawn: each entry's swatch, its name cut to its room
	# and where it starts, where its count and its share end, and its row's
	# top; a compact entry has no share, and its count follows its name. An
	# entry shows once its segment has started to grow in the sweep, in the
	# place it keeps when every entry shows.
	legend_placed : Ui.Model, Geom, Scene.Measure -> List({ sport : Str, name : Str, count : Str, share : Str, swatch : Labels.Rect, name_x : F32, count_r : F32, share_r : F32, y : F32 })
	legend_placed = |model, g, measure| {
		es = if (strip_shown(model)) legend_entries(model) else []
		top = comp_y(model) + strip_h + legend_drop
		swatch_at = |x, y| Marks.swatch_box(x, y, legend_size)
		placed =
			if compact(model) {
				rows = flow(List.map(es, compact_w), legend_x0, legend_x1(model.win.w))
				(
					List.fold(
						List.map2(es, rows, |e, row| { e, row }),
						{ x: legend_x0, row: 0, out: [] },
						|st, it| {
							x = if (it.row == st.row) st.x else legend_x0
							y = top + U64.to_f32(it.row) * compact_pitch
							name_x = x + Marks.swatch_room
							count_r = name_x + measure(it.e.name, legend_size, Prose) + cell_gap + measure(it.e.count, legend_size, Data)
							{ x: x + compact_w(it.e) + col_gap, row: it.row, out: List.append(st.out, { sport: it.e.sport, name: it.e.name, count: it.e.count, share: "", swatch: swatch_at(x, y), name_x, count_r, share_r: count_r, y }) }
						},
					)
				).out
			} else {
				gr = legend_grid(model)
				name_room = gr.col_w - Marks.swatch_room - cell_gap - gr.count_w - cell_gap - gr.share_w
				List.map_with_index(
					es,
					|e, i| {
						col = if (gr.rows == 0) 0 else i // gr.rows
						row = if (gr.rows == 0) 0 else i % gr.rows
						x = legend_x0 + U64.to_f32(col) * (gr.col_w + col_gap)
						y = top + U64.to_f32(row) * legend_pitch
						share_r = x + gr.col_w
						{ sport: e.sport, name: name_cut(e.name, name_room, measure), count: e.count, share: e.share, swatch: swatch_at(x, y), name_x: x + Marks.swatch_room, count_r: share_r - gr.share_w - cell_gap, share_r, y }
					},
				)
			}
		List.keep_oks(List.map2(placed, strip(model, g), |p, s| { p, s }), |x| if (x.s.seg > 1.0) Ok(x.p) else Err(Ungrown))
	}

	# the page's heading: the sport it is about; its three panels name what
	# each draws
	subtitle : Ui.Model -> Str
	subtitle = |model| {
		cur = spine_at(model.career.spines, model.career.spine_idx)
		# the F key that steps the pages is named on the hint line alone
		if (cur.fam == "") "career - every month since the first session"
		else "career - ${page_word(cur)}"
	}

	# ── the kind control. A family can carry more than one threshold kind
	# (a run with a power meter has a power arc and a pace arc), and F
	# cycles every arc in the list, so the family on screen gets one
	# segment per kind it holds, ending on the content's right edge on the
	# chip row, the character sheet's chips left of it: a click shows that
	# kind's arc. A family with a single kind gets none.
	# The running family's race times page reads "races" there.
	# `idxs` holds each segment's spine index, in the control's order.
	Kinds : { control : Segmented.Control, idxs : List(U64) }

	kind_chips_at : List(Db.CareerSpine), U64, F32 -> Kinds
	kind_chips_at = |spines, spine_idx, x0| {
		n = List.len(spines)
		cur_i = if (n == 0) 0 else spine_idx % n
		cur = spine_at(spines, spine_idx)
		same = List.keep_if(List.map_with_index(spines, |s, i| { s, i }), |x| cur.fam != "" and x.s.fam == cur.fam)
		shown = if (List.len(same) < 2) [] else same
		idxs = List.map(shown, |x| x.i)
		works = CareerWork.keys_of(List.map(shown, |x| x.s.kind))
		{ control: Segmented.from(x0, List.map(shown, |x| if (CareerRaces.is_races(x.s.kind)) CareerRaces.chip_word else CareerWork.chip_word(x.s.kind, works)), (List.find_first_index(idxs, |i| i == cur_i)) ?? List.len(idxs)), idxs }
	}

	kind_chips : Ui.Model -> Kinds
	kind_chips = |model| {
		w = (kind_chips_at(model.career.spines, model.career.spine_idx, 0.0)).control.box.w
		kind_chips_at(model.career.spines, model.career.spine_idx, Theme.right_edge(model.win.w) - w)
	}

	# where the character sheet's chips end: group_gap short of the kind
	# switch where the family on screen has one, else the content's right edge
	sheet_end : Ui.Model -> F32
	sheet_end = |model| {
		k = (kind_chips(model)).control
		if (List.is_empty(k.segs)) Theme.right_edge(model.win.w) else k.box.x - Theme.group_gap
	}

	# the spine index under (x, y), if a kind segment is there
	kind_chip_at : Kinds, F32, F32 -> Try(U64, [None])
	kind_chip_at = |k, x, y|
		match Segmented.hit(k.control, x, y) {
			Ok(i) => (List.get(k.idxs, i)).map_err(|_| None)
			Err(_) => Err(None)
		}

	# a test marks the spine of its own family AND threshold signal: a run's
	# power test belongs on the run power spine, never on its pace spine
	marks_spine : { fam : Str, month : Str, kind : Str, signal : Str }, Str, Str -> Bool
	marks_spine = |t, fam, kind| t.fam == fam and t.signal == kind

	# ── the layout the drawing, the scene and the gate share ───────────────
	# The page is three panels on one month axis: the family's FITNESS by
	# month (Db.CareerMonth.fit, the engine's CTL over that family's sessions
	# alone) on its own axis from zero; its THRESHOLD as a step line on its
	# own axis in the threshold's unit, since a threshold holds until an
	# effort moves it, with a dot at each new best; and its HOURS per month
	# as bars. Each panel labels its own axis down the left, so no panel
	# carries a second one. A threshold is derived only from two 20-minute
	# bests within 60 days, so many athletes have one month of it or none:
	# under spine_need measured months the threshold panel is one line of
	# text that says what was measured and what would measure it
	# (strip_note), and the fitness and hours panels take its room.
	Geom : {
		cur : Db.CareerSpine,
		ready : Bool,
		measured : U64,
		months : List(Db.CareerMonth),
		n : U64,
		p : F32,
		plot_l : F32,
		plot_r : F32,
		plot_w : F32,
		line_top : F32,
		line_bot : F32,
		th_top : F32,
		th_bot : F32,
		bars_top : F32,
		bars_bot : F32,
		titles : { fit : F32, th : F32, hours : F32 },
		shown : F32,
		head_x : F32,
		fmax : I64,
		lo : I64,
		th : ThAxis,
		pace : Chart.PaceAxis,
		pace_m : F32,
		frange : F32,
		has_fit : Bool,
		scored : Bool,
		lead : F32,
		fit_span : I64,
		secs : List(I64),
		hspan : I64,
		hstep : I64,
	}

	# the measured months a kind's threshold panel needs before it draws a
	# line: a tonnage arc three, a threshold two; a page without a threshold
	# draws none
	spine_need : Str -> U64
	spine_need = |kind| if (kind == "tonnage") 3 else if (kind == no_trend) 0 else 2

	# what a withheld tonnage panel says where its line would be
	withheld_note : U64 -> Str
	withheld_note = |measured| "tonnage: ${U64.to_str(measured)} of 3 months measured - the line draws at 3"

	# The threshold scale around the measured extremes, in the spine's scaled
	# units: the data's own range when it spans at least a fifth of the
	# highest value, and otherwise that fifth, rounded up to an even count of
	# steps, centred on the data. A flat series then sits exactly on the
	# middle mark, whose label states its value, rather than on the floor of a
	# range of zero, and a nearly flat one is not stretched to the panel's
	# height, which would draw a few watts as a climb.
	axis_of : I64, I64 -> { lo : I64, span : I64 }
	axis_of = |fmin, fmax| {
		d = fmax - fmin
		fifth = I64.max(fmax // 5, 10)
		least = fifth + fifth % 2
		if (d >= least) { lo: fmin, span: d } else { lo: fmin - (least - d) // 2, span: least }
	}

	# The fitness axis's top, in tenths: the highest month rounded up to a
	# multiple of four, so every quarter mark is a whole value, and never
	# under four.
	fit_span_of : I64 -> I64
	fit_span_of = |fit_max| I64.max(((fit_max + 39) // 40) * 40, 40)

	# The marks' labels, bottom up, at the axis's values in the kind's units.
	# A mark whose label equals the one below it carries none: a label states
	# the value its line is at, and at a label's resolution two lines can
	# round to one value.
	axis_ticks_at : List(F32), [Metric, Imperial], Str, Str, I64, I64 -> List({ q : F32, label : Str })
	axis_ticks_at = |qs, units, kind, fam, lo, span|
		(
			List.fold(
				qs,
				{ prev: "", out: [] },
				|st, q| {
					label = spine_label(units, lo + (F32.to_i64_try(q * I64.to_f32(span)) ?? 0), kind, fam)
					if (label == st.prev) st else { prev: label, out: List.append(st.out, { q, label }) }
				},
			)
		).out

	# the same at the quarter marks
	axis_ticks : [Metric, Imperial], Str, Str, I64, I64 -> List({ q : F32, label : Str })
	axis_ticks = |units, kind, fam, lo, span| axis_ticks_at(grid_qs, units, kind, fam, lo, span)

	# The fitness panel's axis labels: the quarter marks from zero, or on a
	# panel too short to set five labels a label's height apart
	# (quarters_least) the bottom, middle and top, and none on a page whose
	# family has no session yet.
	page_ticks : Ui.Model, Geom -> List({ q : F32, label : Str })
	page_ticks = |model, g|
		if !g.scored {
			[]
		} else {
			qs = if (g.line_bot - g.line_top < quarters_least) strip_qs else grid_qs
			axis_ticks_at(qs, model.units, fitness_kind, g.cur.fam, 0, g.fit_span)
		}

	# the least height that sets an axis's five quarter labels apart: four
	# gaps of a tick label's size with room between
	quarters_least : F32
	quarters_least = 4.0 * (Theme.tick_size + 2.0)

	# An axis's labels as the panel writes them, bottom up: the number with
	# its unit spaced after it on the top mark alone (Chart.with_unit), so a
	# panel states its unit once. A pace panel's title carries its unit
	# (strip_title) and its marks are bare, since a pace with its distance is
	# too wide for the axis's margin. A tonnage arc switches from kg to
	# tonnes within one axis, so each of its marks keeps its own unit, spaced.
	shown_ticks : Str, List({ q : F32, label : Str }) -> List({ q : F32, label : Str })
	shown_ticks = |kind, ts| {
		top = List.len(ts)
		List.map_with_index(
			ts,
			|t, i| {
				last = i + 1 == top
				label =
					if kind == "power" {
						n = Str.drop_suffix(t.label, "W")
						if (last) Chart.with_unit(n, Watts) else n
					} else if kind == "tonnage" {
						if (Str.ends_with(t.label, "kg")) Chart.with_unit(Str.drop_suffix(t.label, "kg"), Kilograms) else Chart.with_unit(Str.drop_suffix(t.label, "t"), Tonnes)
					} else {
						t.label
					}
				{ q: t.q, label }
			},
		)
	}

	# The steps a watts axis counts in, in tenths of a watt: 10, 20, 25 and
	# 50 W, then the same digits a decade up for a range too wide for those.
	watt_steps : List(I64)
	watt_steps = [100, 200, 250, 500, 1000, 2000, 2500, 5000]

	# the most intervals a watts axis is cut into: the threshold panel is
	# short, and four marks are what it holds legibly
	watt_intervals : I64
	watt_intervals = 3

	# A threshold axis in the kind's scaled units, and the step its marks
	# stand at: 0 for an axis marked at its bottom, middle and top.
	ThAxis : { lo : I64, span : I64, step : I64 }

	# A watts axis on round steps: the padded scale (axis_of) widened out to
	# the multiples of the smallest step that cuts it into at most
	# watt_intervals, never below zero. Every mark is then a whole number of
	# watts in that step, and the data stays inside the scale.
	round_axis : { lo : I64, span : I64 } -> ThAxis
	round_axis = |ax| {
		hi = ax.lo + ax.span
		cut = |s| {
			lo = if (ax.lo <= 0) 0 else (ax.lo // s) * s
			top = ((hi + s - 1) // s) * s
			{ lo, span: I64.max(top - lo, s), step: s }
		}
		fits = List.keep_if(watt_steps, |s| (cut(s)).span // s <= watt_intervals)
		cut((List.first(fits)) ?? ((List.last(watt_steps)) ?? 100))
	}

	# the threshold scale a kind draws on: watts on round steps, any other
	# kind on its padded scale, marked at its bottom, middle and top; a pace
	# draws on its own pace axis instead (pace_axis_of)
	th_axis : Str, I64, I64 -> ThAxis
	th_axis = |kind, fmin, fmax| {
		ax = axis_of(fmin, fmax)
		if (kind == "power") round_axis(ax) else { lo: ax.lo, span: ax.span, step: 0 }
	}

	# the shares of the threshold scale its marks stand at, bottom up
	th_qs : ThAxis -> List(F32)
	th_qs = |ax|
		if (ax.step <= 0) strip_qs
		else {
			n = I64.max(ax.span // ax.step, 1)
			List.map_with_index(List.repeat({}, I64.to_u64_try(n + 1) ?? 2), |_, i| U64.to_f32(i) / I64.to_f32(n))
		}

	# The threshold axis's marks, bottom up, in the kind's units: a watts
	# axis at each of its steps, its value counted in whole steps so no
	# float rounds a mark off its round number; any other kind at its
	# bottom, middle and top (axis_ticks_at).
	th_marks : [Metric, Imperial], Str, Str, ThAxis -> List({ q : F32, label : Str })
	th_marks = |units, kind, fam, ax|
		if (ax.step <= 0) axis_ticks_at(strip_qs, units, kind, fam, ax.lo, ax.span)
		else List.map_with_index(th_qs(ax), |q, i| { q, label: spine_label(units, ax.lo + U64.to_i64_wrap(i) * ax.step, kind, fam) })

	# the threshold panel's axis labels in the kind's unit (th_marks), a
	# pace at its pace axis's round paces (pace_marks); none while the panel
	# is a line of text
	threshold_ticks : Ui.Model, Geom -> List({ q : F32, label : Str })
	threshold_ticks = |model, g|
		if (!(g.ready) or g.cur.kind == no_trend or g.fmax <= 0) []
		else if (g.pace.step > 0.0) pace_marks(g.pace)
		else shown_ticks(g.cur.kind, th_marks(model.units, g.cur.kind, g.cur.fam, g.th))

	# ── the pace threshold's axis ─────────────────────────────────────────
	# the metres a kind's threshold reads its pace over; 0 for a kind that
	# is not a pace
	pace_m_of : [Metric, Imperial], Str, Str -> F32
	pace_m_of = |units, kind, fam| if (kind == "pace") F64.to_f32_wrap((Units.pace_basis(units, fam)).m) else 0.0

	# a pace spine value, a speed at its kind's resolution, as seconds over
	# m metres; 0 for no speed
	# a pace spine value as the speed in m/s it holds, exactly (Db.spine_scale)
	spine_speed : I64 -> F64
	spine_speed = |v| I64.to_f64(v) / I64.to_f64(Db.spine_scale("pace"))

	spine_secs : I64, F32 -> F32
	spine_secs = |v, m| if (v <= 0) 0.0 else m * I64.to_f32(Db.spine_scale("pace")) / I64.to_f32(v)

	# A pace threshold is drawn in pace itself, seconds over the family's
	# distance in the athlete's units (core Units.pace_basis), the fastest
	# at the top: a pace axis around the measured months, from the fastest
	# to the slowest, with as many marks as the `h` its marks span holds
	# (Chart.pace_most), so every mark is a round pace, the marks stand one
	# step apart, and the best month and the carry after the last measured
	# one sit inside the scale, clear of its top mark. The unit is in the
	# panel's title (strip_title): a pace with its distance is wider than
	# the axis's margin. A kind that is not a pace has no pace axis.
	pace_axis_of : F32, I64, I64, F32 -> Chart.PaceAxis
	pace_axis_of = |m, fmin, fmax, h| if (m <= 0.0 or fmin <= 0) Chart.no_pace_axis else Chart.pace_axis(spine_secs(fmax, m), spine_secs(fmin, m), Chart.pace_most(h))

	# a pace's share of the axis, 0 at its slowest end and 1 at its fastest
	pace_q : Chart.PaceAxis, F32 -> F32
	pace_q = |ax, secs| (ax.scale.hi - secs) / (ax.scale.hi - ax.scale.lo)

	# the pace axis's marks, bottom up, slowest first, each its round pace
	# with no unit
	pace_marks : Chart.PaceAxis -> List({ q : F32, label : Str })
	pace_marks = |ax| List.fold(Chart.pace_axis_values(ax), [], |acc, p| List.prepend(acc, { q: pace_q(ax, p), label: Fmt.mmss(F32.round_to_i64_try(p) ?? 0) }))

	# the shares the threshold panel's marks and rules stand at, bottom up
	th_shares : Geom -> List(F32)
	th_shares = |g| if (g.pace.step > 0.0) List.map(pace_marks(g.pace), |t| t.q) else th_qs(g.th)

	strip_qs : List(F32)
	strip_qs = [0.0, 0.5, 1.0]

	# the kind the fitness axis labels its values as
	fitness_kind : Str
	fitness_kind = "fitness"
	# The page's boxes (docs/viz.md, "Boxes"): the four readings' tiles
	# under the chip row; under them one card holding the three panels,
	# which share one time axis, with their titles, axes, labels and year
	# names; and at the foot a card holding the composition strip and its
	# legend, card_floor above the window's bottom, card_gap between each.
	# A page with under two months holds its one line in the chart's card,
	# which then runs to the foot, under the tiles of its one month.
	chart_top : Ui.Model -> F32
	chart_top = |model| chart_top_of(one_line(model))

	chart_top_of : Bool -> F32
	chart_top_of = |line| CareerTiles.tiles_bottom_of(line) + Theme.card_gap

	# the strip card's height for a legend of `rows` rows: its padding, the
	# strip, the drop to the legend and the legend's rows
	comp_h_of : U64, F32 -> F32
	comp_h_of = |rows, pitch| 2.0 * Theme.card_pad + strip_h + legend_drop + pitch * U64.to_f32(U64.max(rows, 1) - 1) + legend_size

	comp_h : Ui.Model -> F32
	comp_h = |model| comp_h_at(model, (steps(model)).most)

	comp_h_at : Ui.Model, U64 -> F32
	comp_h_at = |model, most| if (strip_shown(model)) comp_h_of(legend_rows_at(model, most), pitch_of(model)) else 0.0

	# The sport strip shows a mix: with one sport it would say only that
	# sport is all of it, so it goes and the chart's card takes its room.
	strip_shown : Ui.Model -> Bool
	strip_shown = |model| List.len(model.career_sports) > 1

	comp_box : Ui.Model -> Labels.Rect
	comp_box = |model| { x: Theme.edge_l, y: model.win.h - Theme.card_floor - comp_h(model), w: Theme.right_edge(model.win.w) - Theme.edge_l, h: comp_h(model) }

	chart_box : Ui.Model -> Labels.Rect
	chart_box = |model| { x: Theme.edge_l, y: chart_top(model), w: Theme.right_edge(model.win.w) - Theme.edge_l, h: F32.max(0.0, (comp_box(model)).y - (if (strip_shown(model)) Theme.card_gap else 0.0) - chart_top(model)) }

	# the chart's card alone, down to the foot, for a page with no chart
	lone_box : Ui.Model -> Labels.Rect
	lone_box = |model| { x: Theme.edge_l, y: chart_top(model), w: Theme.right_edge(model.win.w) - Theme.edge_l, h: F32.max(0.0, model.win.h - Theme.card_floor - chart_top(model)) }

	# the tiles and the cards the page draws, the one list it draws them
	# from and the gate judges
	boxes : Ui.Model -> List(Labels.Mark)
	boxes = |model|
		if (geom(model)).n >= 2 {
			List.concat(tiles(model), List.concat([Marks.figure("career chart", chart_box(model))], if (strip_shown(model)) [Marks.figure("sport strip", comp_box(model))] else []))
		} else if (geom(model)).n >= 1 {
			if (strip_shown(model)) List.concat(tiles(model), [Marks.figure("career chart", chart_box(model)), Marks.figure("sport strip", comp_box(model))]) else List.append(tiles(model), Marks.figure("career chart", lone_box(model)))
		} else {
			[Marks.figure("career chart", lone_box(model))]
		}

	# the four readings' tiles, as many as the width shows
	tiles : Ui.Model -> List(Labels.Mark)
	tiles = |model| List.map(List.take_first([0, 1, 2, 3], CareerTiles.shown_cards(model.win.w)), |i| Marks.tile("reading ${I64.to_str(i + 1)}", card_box(model, i)))

	# the room under the hours panel for its year names
	years_h : F32
	years_h = 18.0

	# the least a threshold panel with a line takes where the room allows,
	# so its marks stay a label apart
	th_least : F32
	th_least = 46.0

	# the least the hours panel takes, so its bars stay readable when the
	# panels above it take the room
	hours_least : F32
	hours_least = 48.0

	# the hours floor at a window height: hours_least, and 32 on a window
	# under the default height (DisplayScale.min_height), its bars still a
	# point tall at the least
	hours_floor : F32 -> F32
	hours_floor = |win_h| if (win_h < I32.to_f32(DisplayScale.min_height)) 32.0 else hours_least

	# the least the fitness panel keeps, its bottom, middle and top labels a
	# label apart with the line between them: the hours panel gives up
	# room under hours_floor before the fitness panel goes under it
	fit_least : F32
	fit_least = 2.0 * (Theme.tick_size + 2.0) + 16.0

	# A page whose sport has no threshold at all draws no threshold panel
	# (`none`): its title row holds the one line that says why, and its
	# fitness and hours share the rest.
	# The three panels' rows inside the chart's card, from its inner top to
	# the year names over its inner foot: each panel's title, then the
	# panel. A threshold panel with a line to draw takes about a quarter of
	# the room and the fitness panel about half; on a window shorter than
	# the smallest, where a quarter is too short to hold a label clear of a
	# step, the threshold takes over two fifths and the fitness panel two
	# fifths. Where a quarter is under th_least, as when a long legend
	# takes the card's foot, the threshold takes th_least, up to two fifths
	# of the room, and the fitness panel gives up the difference. One that
	# is text takes its `lines` lines, and the fitness panel and the hours
	# bars share the rest, fitness the larger part. The hours bars keep
	# hours_floor until the fitness panel would go under fit_least, and
	# give up their room first.
	panels_of : F32, F32, F32, Bool, U64, Bool -> Rows
	panels_of = |win_w, win_h, foot, ready, lines, none| panels_with(win_w, win_h, foot, ready, lines, none, wide_spacing)

	Rows : { t1 : F32, p1t : F32, p1b : F32, t2 : F32, p2t : F32, p2b : F32, t3 : F32, p3t : F32, p3b : F32 }

	# the room between panels and each panel's title row, and whether the
	# readings' tiles stand on one line: the window's look, and what a short
	# window steps down to (steps)
	Spacing : { gap : F32, title : F32, line : Bool }

	wide_spacing : Spacing
	wide_spacing = { gap: 14.0, title: 18.0, line: Bool.False }

	panels_with : F32, F32, F32, Bool, U64, Bool, Spacing -> Rows
	panels_with = |_win_w, win_h, foot, ready, lines, none, sp| {
		title = sp.title
		gap = sp.gap
		top = chart_top_of(sp.line) + Theme.card_pad
		bot = win_h - Theme.card_floor - foot - Theme.card_gap - Theme.card_pad - years_h
		avail = (bot - top - 3.0 * title - 2.0 * gap).max(60.0)
		short = win_h < I32.to_f32(DisplayScale.min_height)
		share = if (short) 0.42 else 0.28
		base2 = avail * share
		p2 = if (none) 0.0 else if (ready) F32.max(base2, F32.min(th_least, avail * 0.42)) else F32.min(avail * 0.45, 18.0 * U64.to_f32(U64.max(1, lines)))
		p1_want = if (none) avail * 0.66 else if (ready) (avail * (if (short) 0.4 else 0.47) - (p2 - base2)) else (avail - p2) * 0.66
		p3 = F32.max(0.0, F32.min(F32.max(hours_floor(win_h), avail - p1_want - p2), avail - p2 - fit_least))
		p1 = avail - p2 - p3
		t1 = top
		p1t = t1 + title
		p1b = p1t + p1
		t2 = p1b + gap
		p2t = t2 + title
		p2b = p2t + p2
		t3 = p2b + gap
		p3t = t3 + title
		{ t1, p1t, p1b, t2, p2t, p2b, t3, p3t, p3b: p3t + p3 }
	}

	# What a short window gives up, in order, while a panel would stand
	# under its floor (fit_least, th_least for a threshold line,
	# hours_floor): the sport strip's legend folds to one row where that row
	# still names a sport beside `other`, then the gaps between the panels
	# tighten, then their title rows, then the four readings' tiles go to
	# one line each (`line`), the number with its label beside it. A window
	# with room keeps the legend's rows, the wide spacing and the tiles of
	# two lines.
	steps : Ui.Model -> { most : U64, sp : Spacing }
	steps = |model|
		match model.career.laid {
			Laid(st) => st
			Unlaid => steps_of(model)
		}

	# The steps worked out once for a frame: the model holding them
	# (StateCareer's laid), which every helper the page reads its layout
	# through (comp_h, chart_top, card_box, geom and the rest) reads in place
	# of working them out again. The page's entry points (scene, marks,
	# draw!) lay the model they are given.
	laid : Ui.Model -> Ui.Model
	laid = |model| {
		bare = { ..model, career: { ..model.career, laid: Unlaid } }
		{ ..bare, career: { ..bare.career, laid: Laid(steps_of(bare)) } }
	}

	steps_of : Ui.Model -> { most : U64, sp : Spacing }
	steps_of = |model| {
		cur = spine_at(model.career.spines, model.career.spine_idx)
		measured = List.len(List.keep_if(cur.rows, |m| m.spine_v > 0))
		ready = cur.kind != no_trend and measured >= spine_need(cur.kind)
		line = ready or CareerWork.is_work(cur.kind)
		lines = List.len(note_lines(model.units, cur, why_of(model, cur.fam), model.win.w - Theme.pad_r - pad - Theme.card_pad))
		none = no_panel(cur)
		holds = |st| {
			r = panels_with(model.win.w, model.win.h, comp_h_at(model, st.most), line, lines, none, st.sp)
			r.p1b - r.p1t >= fit_least - 0.01 and r.p3b - r.p3t >= hours_floor(model.win.h) - 0.01 and (!(line) or none or r.p2b - r.p2t >= th_least - 0.01)
		}
		# one legend row only where it still names a sport beside `other`
		names = List.len(shown_at(model, 1)) > 1 or !(compact(model))
		tries = [
			{ most: compact_rows_most, sp: wide_spacing },
			{ most: if (names) 1 else compact_rows_most, sp: wide_spacing },
			{ most: if (names) 1 else compact_rows_most, sp: { gap: 10.0, title: 18.0, line: Bool.False } },
			{ most: if (names) 1 else compact_rows_most, sp: { gap: 10.0, title: 16.0, line: Bool.False } },
			{ most: if (names) 1 else compact_rows_most, sp: { gap: 10.0, title: 16.0, line: Bool.True } },
		]
		(List.first(List.keep_if(tries, holds))) ?? (List.last(tries) ?? { most: compact_rows_most, sp: wide_spacing })
	}

	geom : Ui.Model -> Geom
	geom = |model| {
		cur = spine_at(model.career.spines, model.career.spine_idx)
		measured = List.len(List.keep_if(cur.rows, |m| m.spine_v > 0))
		ready = cur.kind != no_trend and measured >= spine_need(cur.kind)
		months = cur.rows
		n = List.len(months)
		nf = U64.to_f32(n)
		p = progress(model)
		plot_l = pad + Theme.card_pad
		plot_r = model.win.w - Theme.pad_r
		plot_w = plot_r - plot_l
		# the camera pulls back: early in the sweep the axis frames only the
		# months that have arrived, and widens to the true full range as more
		# do. It lands exactly on the full range, since the settled view is
		# the honest one. Never under eight months, so a month or two is not
		# a bar filling half the plot; a history shorter than that stands in
		# the eight's right end, its last month in the last slot so "now"
		# stands at the plot's end, a lead of empty months before its first.
		shown = if (nf < 8.0) (8.0) else (nf * p).max(8.0).min(nf)
		led = if (nf < 8.0) (8.0 - nf) else 0.0
		# threshold scale from the measured months only; 0 means that family
		# had no threshold that month
		fmax = List.fold(months, 0.I64, |a, m| if (m.spine_v > a) m.spine_v else a)
		fmin = List.fold(months, fmax, |a, m| if (m.spine_v > 0 and m.spine_v < a) m.spine_v else a)
		axis = th_axis(cur.kind, fmin, fmax)
		pace_m = pace_m_of(model.units, cur.kind, cur.fam)
		# a work page draws its two panels where a threshold with a line
		# draws its fitness and threshold, and no fitness of its own; the race
		# times page draws its table there, and no panel
		work = CareerWork.is_work(cur.kind)
		races = CareerRaces.is_races(cur.kind)
		st = steps(model)
		rows = panels_with(model.win.w, model.win.h, comp_h_at(model, st.most), ready or work, List.len(note_lines(model.units, cur, why_of(model, cur.fam), model.win.w - Theme.pad_r - pad - Theme.card_pad)), no_panel(cur), st.sp)
		pace = pace_axis_of(pace_m, fmin, fmax, th_reach(rows.p2b - rows.p2t))
		secs = List.map(months, |m| List.fold(model.career.fam_months, 0.I64, |a, fm| if (fm.fam == cur.fam and fm.month == m.month) (fm.secs) else a))
		smax = List.fold(secs, 0.I64, |a, s| if (s > a) s else a)
		hours = hours_axis(smax)
		{
			cur,
			ready,
			measured,
			months,
			n,
			p,
			plot_l,
			plot_r,
			plot_w,
			line_top: rows.p1t,
			line_bot: rows.p1b,
			th_top: rows.p2t,
			th_bot: rows.p2b,
			bars_top: rows.p3t,
			bars_bot: rows.p3b,
			titles: { fit: rows.t1, th: rows.t2, hours: rows.t3 },
			shown,
			# the head crosses the months on the axis, from the first month's
			# centre to the last one's, where the line ends: a career shorter
			# than the axis ends where its last month does
			head_x: plot_l + (if (shown >= nf) ((led + 0.5 + p * (nf - 1.0)) / shown) else 1.0) * plot_w,
			fmax,
			lo: axis.lo,
			frange: I64.to_f32(axis.span),
			th: axis,
			pace,
			pace_m,
			has_fit: !work and !races and List.any(months, |m| m.fit >= 0),
			scored: !work and !races and List.any(months, |m| scored_fit(m.fit)),
			lead: led,
			fit_span: fit_span_of(List.fold(months, 0.I64, |a, m| if (m.fit > a) m.fit else a)),
			secs,
			hspan: hours.top,
			hstep: hours.step,
		}
	}

	xf : Geom, U64 -> F32
	xf = |g, i| g.plot_l + (U64.to_f32(i) + 0.5 + g.lead) / g.shown * g.plot_w

	# a fitness above zero, in tenths of a point, as the form board reads
	# the same load: a sport whose every month reads 0 has sessions and no
	# scored load (lifts unrated, runs with no heart rate), and its fitness
	# panel says so rather than draw a line along the floor; a small
	# fitness, such as 0.3 from a few rows scored by heart rate, draws
	scored_fit : I64 -> Bool
	scored_fit = |fit| fit > 0

	# what an unscored fitness panel says, by what would score the sport
	unscored_text : Str -> Str
	unscored_text = |fam|
		if (Sports.class(fam) == StrengthLike) "no scored load yet - rate lifting sessions to score them"
		else "no scored load yet - wear a heart rate strap to score these sessions"

	# The note the fitness panel writes after its title when the page's
	# sessions include ones whose load the engine approximated (Db.Filled):
	# their count over the page's family and the whole arc
	# (Chrome.filled_note). A page of every sport counts every family. On a
	# window narrower than the smallest the note leaves the sport out, which
	# the page's heading names.
	filled_text : Ui.Model, Db.CareerSpine -> Str
	filled_text = |model, cur| {
		mine = if (cur.fam == "") model.filled else List.keep_if(model.filled, |f| Sports.canonical(f.sport) == cur.fam)
		Chrome.filled_note(mine, if (!(Theme.full(model.win.w))) "" else page_word(cur))
	}
	# A seeded start's label in the forms a narrower plot takes, longest
	# first: the whole line, then without its date, which the month axis
	# gives, then shorter, then the shortest, which leaves its subject to
	# the fitness title it stands after (seed_bare); "your" says the start
	# is the athlete's own training.
	seed_forms : Str -> List(Str)
	seed_forms = |whole| [whole, "fitness starts at the average of your first four weeks", "fitness starts at your first four weeks' average", seed_bare]

	# the seeded start's form with no subject, drawn only right after the
	# fitness panel's title, which names what starts
	seed_bare : Str
	seed_bare = "starts at your first four weeks' average"

	# The label of a seeded start (ADR 0029, Db.load_seed!) on a page whose
	# fitness line holds a value in the history's first month, as the line
	# of a family that carried load in the opening does. The career draws
	# every month from the first, so the label stays while the history is
	# seeded. A start from zero, or a page whose family began later, writes
	# none.
	seed_text : Ui.Model, Db.CareerSpine -> Str
	seed_text = |model, cur|
		match List.first(cur.rows) {
			Ok(r) if model.seed.seed > 0.0 and r.fit >= 0 => Say.history_start_short(model.seed.first)
			_ => ""
		}

	# one month's slot on the axis
	slot : Geom -> F32
	slot = |g| g.plot_w / g.shown

	# the threshold panel's inner margin, so a dot at the scale's top or
	# bottom keeps clear of the panel's edge
	th_margin : Geom -> F32
	th_margin = |g| (g.th_bot - g.th_top) * th_edge

	th_edge : F32
	th_edge = 0.14

	# the height the threshold scale spans on a panel `h` high, inside its
	# margin at either end
	th_reach : F32 -> F32
	th_reach = |h| h * (1.0 - 2.0 * th_edge)

	# a height on the threshold panel by its share of the scale
	th_q : Geom, F32 -> F32
	th_q = |g, q| g.th_bot - th_margin(g) - q * th_reach(g.th_bot - g.th_top)

	# a threshold's height on the threshold panel: a pace by its share of
	# the pace axis, any other kind by its share of the scale
	yf : Geom, I64 -> F32
	yf = |g, v| if (g.pace.step > 0.0) th_q(g, pace_q(g.pace, spine_secs(v, g.pace_m))) else th_q(g, I64.to_f32(v - g.lo) / g.frange)

	# a fitness value's height on the fitness panel, from zero
	yfit : Geom, I64 -> F32
	yfit = |g, v| g.line_bot - (I64.to_f32(v) / I64.to_f32(g.fit_span)) * (g.line_bot - g.line_top)

	# a fitness in tenths as the page says it: whole from 10, and to the
	# tenth under 10, so a small fitness never reads as 0
	fit_word : I64 -> Str
	fit_word = |v| if (v >= 95) I64.to_str((v + 5) // 10) else "${I64.to_str(v // 10)}.${I64.to_str(v % 10)}"

	# a month key, YYYY-MM, as the page says it
	month_name : Str -> Str
	month_name = |ym| {
		bytes = Str.to_utf8(ym)
		m = I64.from_str(Str.from_utf8_lossy(List.take_first(List.drop_first(bytes, 5), 2))) ?? 1
		"${(List.get(Heat.month_names, I64.to_u64_try(m - 1) ?? 0)) ?? ""} ${Str.from_utf8_lossy(List.take_first(bytes, 4))}"
	}

	# a threshold as a sentence says it: watts with their unit, a pace with
	# its distance, a tonnage as its label
	thr_words : [Metric, Imperial], I64, Str, Str -> Str
	thr_words = |units, v, kind, fam|
		if (kind == "power") "${I64.to_str(v // Db.spine_scale(kind))} W"
		else if (kind == "pace") "${spine_label(units, v, kind, fam)} ${Sports.pace_label_for(units, fam)}"
		else spine_label(units, v, kind, fam)

	# The families a threshold can be measured for, and how: cycling from a
	# power meter, the tested pace families from a long unbroken effort. A
	# page that holds a measured threshold reads in its kind whatever the
	# family. Any other sport has no threshold, and its page says so.
	threshold_how : Str, Str -> [Power, Pace, NoThreshold]
	threshold_how = |fam, kind|
		if (kind == "power") Power
		else if (kind == "pace") Pace
		else if (fam == Sports.family_head("bike")) Power
		else if (List.contains(tested_pace_families, fam)) Pace
		else NoThreshold

	# The pace families a hard effort tests a threshold for: every family a
	# pace unit fits but walking, since a walk pushed hard for 20 minutes
	# becomes a run, so no walk or hike is a threshold test to suggest.
	tested_pace_families : List(Str)
	tested_pace_families = List.drop_if(Sports.pace_target_families, |f| f == Sports.family_head("walk"))

	# A swimmer's threshold pace is critical swim speed, which the engine
	# derives from the fastest 400 m and the fastest 200 m swum between rests
	# within 60 days, in two swims at least, once the 200 is the faster pace,
	# so the efforts that measure it are those two distances and not a long
	# unbroken swim.
	swim_fam : Str
	swim_fam = Sports.family_head("swim")

	swim_how : Str
	swim_how = Sports.css_how

	# A swim with no threshold pace and no heart rate, rating or relative
	# effort has nothing the engine scores it on, so a swimming page with no
	# threshold says its swims go unscored and what sets one, as the engine's
	# `doctor` and `activity` say it.
	swim_unscored_note : Str
	swim_unscored_note = "no threshold pace: unrated swims without heart rate go unscored - ${Sports.css_how}"

	# one family's efforts, as the pace sentence counts them
	efforts_of : Str -> Str
	efforts_of = |fam|
		if (fam == "Run") "runs"
		else if (fam == "Rowing") "rows"
		else if (fam == "Swim") "swims"
		else if (fam == "Walk") "walks"
		else "efforts"

	# Whether the page's threshold is one heart rate has not confirmed: doctor
	# gives its THRESHOLDS row the code `unjudged`, the row named for the
	# page's sport and its value for the page's signal.
	unconfirmed : Ui.Model, Db.CareerSpine -> Bool
	unconfirmed = |model, cur|
		match model.health.read {
			Read(d) => {
				items = List.join(List.map(List.keep_if(d.areas, |a| a.area == "THRESHOLDS"), |a| a.items))
				List.any(items, |i| i.reason_code == "unjudged" and i.label == page_word(cur) and Str.starts_with(i.value, if (cur.kind == "power") "FTP " else "pace "))
			}
			_ => Bool.False
		}

	# a threshold panel's title with "not confirmed" after its quantity when
	# heart rate has not confirmed it: "threshold pace per km, not confirmed
	# - running"
	confirmed_title : Str, Bool -> Str
	confirmed_title = |title, unconfirmed_now|
		if unconfirmed_now {
			match Str.split_first(title, " - ") {
				Ok(p) => "${p.before}, ${Say.not_confirmed} - ${p.after}"
				Err(_) => "${title}, ${Say.not_confirmed}"
			}
		} else {
			title
		}

	# The line a page with no threshold panel writes on that panel's title
	# row, so a missing threshold always has its reason: for an endurance
	# sport whose speed does not score, the power tab's sentence, longest
	# form first, the first that fits the plot's width; else the page's own
	# note ("strength has no threshold").
	none_forms : Db.CareerSpine -> List(Str)
	none_forms = |cur|
		if Sports.class(cur.fam) != Endurance or Sports.speed_scores(Sports.population_family(cur.fam)) {
			[strip_note(Metric, cur, ""), "no threshold"]
		} else {
			name = Sports.plain_name(cur.fam)
			["no threshold pace for ${name} - its speed follows the ground more than the effort, so it scores on heart rate, a rating or relative effort", "no threshold pace for ${name} - it scores on heart rate, a rating or relative effort", "no threshold pace for ${name}"]
		}

	# whether a page draws no threshold panel: its sport has no threshold to
	# draw, nor a work page's or the race times' panels in its place
	no_panel : Db.CareerSpine -> Bool
	no_panel = |cur| threshold_how(cur.fam, cur.kind) == NoThreshold and !(CareerWork.is_work(cur.kind)) and !(CareerRaces.is_races(cur.kind)) and cur.kind != "tonnage"

	# each month of a short history named under its slot on the year row,
	# its three letters, the running month's with "so far" where its slot
	# holds it; a slot too narrow for every name names fewer, from the newest
	# back (Chart.roomy_right)
	month_texts : Geom, Scene.Measure, Labels.Rect -> List(Labels.Label(Scene.Item))
	month_texts = |g, measure, card| {
		room = slot(g)
		named = List.map_with_index(
			g.months,
			|m, i| {
				name = Str.from_utf8_lossy(List.take_first(Str.to_utf8(month_name(m.month)), 3))
				long = "${name} so far"
				{ x: xf(g, i), label: if (m.partial and measure(long, 11.0, Data) + Theme.label_gap <= room) long else name }
			},
		)
		List.map(Chart.roomy_right(measure, named, 11.0), |t| Scene.fixed(measure, Scene.data(t.label, 11.0, Theme.ink_faint), { x: t.x, y: g.bars_bot + 6.0, align: Center }, card))
	}

	# the threshold panel's title, naming the quantity and the sport
	strip_title : [Metric, Imperial], Db.CareerSpine -> Str
	strip_title = |units, cur|
		if (cur.kind == "tonnage") "monthly tonnage - ${page_word(cur)}"
		else
			match threshold_how(cur.fam, cur.kind) {
				Power => "threshold watts - ${page_word(cur)}"
				Pace => "threshold pace ${Sports.pace_label_for(units, cur.fam)} - ${page_word(cur)}"
				NoThreshold => "threshold - ${page_word(cur)}"
			}

	# What a threshold panel with too few months to draw says instead: the
	# one month measured and its value, or, with none measured, the engine's
	# reason the sport has no threshold today and what sets one (`why`, from
	# the page's curve command, Db.load_career_why!). An engine that gave no
	# reason leaves the rule itself: a cycling page says rides have no
	# threshold without power, since a ride's speed never sets one. A tonnage
	# arc says how many of its three months it has.
	# A threshold panel's note as the lines it is written in: wrapped to the
	# plot's width at note_char_w a character, no narrower than any glyph of
	# the data face at the note's size, so a note that fits is one line and
	# an engine's reason longer than the plot takes as many as it needs.
	note_char_w : F32
	note_char_w = 7.5

	# the engine's reason a page's sport has no threshold and what sets one,
	# joined as the engine words them, "" when it gave none (why_parts)
	why_of : Ui.Model, Str -> Str
	why_of = |model, fam| {
		p = why_parts(model, fam)
		if (Str.is_empty(p.why)) "" else if (Str.is_empty(p.next)) p.why else "${p.why}; ${p.next}"
	}

	# the engine's reason and what sets one, apart, each as the window says
	# it: in the coach's words beside a coach agent, else with its command
	# read as a step in a terminal (core Say.step)
	why_parts : Ui.Model, Str -> { why : Str, next : Str }
	why_parts = |model, fam| (List.first(List.keep_if(model.career.why, |w| w.fam == fam))).map_ok(|w| { why: Say.step(Chrome.answers(model), w.why), next: Say.step(Chrome.answers(model), w.next) }).ok_or({ why: "", next: "" })

	# The panel's note in at most `room` lines of `cols`. A note that is the
	# engine's reason and what sets one, too long for the panel, keeps what
	# sets one whole and as much of the reason's leading clauses before it as
	# fit, since that is what the athlete acts on (reason_fit); any other note
	# is fitted by note_fit.
	panel_note : [Metric, Imperial], Db.CareerSpine, { why : Str, next : Str }, U64, U64 -> List(Str)
	panel_note = |units, cur, parts, cols, room| {
		why = if (Str.is_empty(parts.why)) "" else if (Str.is_empty(parts.next)) parts.why else "${parts.why}; ${parts.next}"
		text = strip_note(units, cur, why)
		if (!(Str.is_empty(why)) and text == "${not_set}${why}") reason_fit(not_set, parts.why, parts.next, cols, room) else note_fit(text, cols, room)
	}

	not_set : Str
	not_set = "not set - "

	# `head`, then the most leading clauses of `reason` that fit with all of
	# `next` after them, none if need be; with no `next`, at least the first
	# clause; and when `next` alone outruns the room, `head` and `next`
	# fitted by note_fit
	reason_fit : Str, Str, Str, U64, U64 -> List(Str)
	reason_fit = |head, reason, next, cols, room| {
		rc = Str.split_on(reason, "; ")
		nc = if (Str.is_empty(next)) [] else Str.split_on(next, "; ")
		least = if (List.is_empty(nc)) 1 else 0
		said = |k| "${head}${Str.join_with(List.concat(List.take_first(rc, k), nc), "; ")}"
		match leading_fit(said, List.len(rc), least, cols, room) {
			Ok(k) => Wrap.wrap(said(k), cols)
			Err(_) => note_fit(if (List.is_empty(nc)) said(List.len(rc)) else said(0), cols, room)
		}
	}

	# the largest k from `k` down to `least` whose text fits the room
	leading_fit : (U64 -> Str), U64, U64, U64, U64 -> Try(U64, [NoFit])
	leading_fit = |said, k, least, cols, room|
		if (List.len(Wrap.wrap(said(k), cols)) <= room) Ok(k)
		else if (k <= least) Err(NoFit)
		else leading_fit(said, k - 1, least, cols, room)

	# A note in at most `room` lines of `cols`: whole when it fits; else
	# without its last clauses, each after a "; ", so a command the engine
	# names is said whole or not at all; else the first of its first
	# clause's shorter forms that fits, the shortest where none does.
	note_fit : Str, U64, U64 -> List(Str)
	note_fit = |text, cols, room| {
		clauses = Str.split_on(text, "; ")
		keep = clauses_fit(clauses, List.len(clauses), cols, room)
		forms = shorter_forms((List.first(clauses)) ?? text)
		short = (List.find_first(forms, |f| List.len(Wrap.wrap(f, cols)) <= room)) ?? ((List.last(forms)) ?? text)
		Wrap.wrap(if (keep == 0) short else Str.join_with(List.take_first(clauses, keep), "; "), cols)
	}

	# A clause's whole forms, longest first: itself, with the way a CSS is
	# set said short, that up to its first " - ", then up to its first ": "
	shorter_forms : Str -> List(Str)
	shorter_forms = |clause| {
		short = Str.join_with(Str.split_on(clause, Sports.css_how), "a CSS test sets one")
		head = (List.first(Str.split_on(short, " - "))) ?? short
		List.fold([clause, short, head, (List.first(Str.split_on(head, ": "))) ?? head], [], |acc, f| if (List.contains(acc, f)) acc else List.append(acc, f))
	}
	# the most of a note's first clauses, up to `n`, whose lines fit the room
	clauses_fit : List(Str), U64, U64, U64 -> U64
	clauses_fit = |clauses, n, cols, room|
		if (n == 0) 0
		else if (List.len(Wrap.wrap(Str.join_with(List.take_first(clauses, n), "; "), cols)) <= room) n
		else clauses_fit(clauses, n - 1, cols, room)

	note_lines : [Metric, Imperial], Db.CareerSpine, Str, F32 -> List(Str)
	note_lines = |units, cur, why, plot_w| {
		text = strip_note(units, cur, why)
		Wrap.wrap(text, F32.floor_to_u64_try(plot_w / note_char_w) ?? 40)
	}

	strip_note : [Metric, Imperial], Db.CareerSpine, Str -> Str
	strip_note = |units, cur, why| {
		how =
			match threshold_how(cur.fam, cur.kind) {
				Power => "a threshold needs a power meter on two hard 20-minute efforts"
				Pace => if (cur.fam == swim_fam) swim_how else "a threshold pace needs two hard 20-minute ${efforts_of(cur.fam)} without stopping"
				NoThreshold => ""
			}
		one = List.first(List.keep_if(cur.rows, |m| m.spine_v > 0))
		if (cur.kind == "tonnage") withheld_note(List.len(List.keep_if(cur.rows, |r| r.spine_v > 0)))
		else if (how == "") "${page_word(cur)} has no threshold"
		else
			match one {
				Ok(m) if List.len(List.keep_if(cur.rows, |r| r.spine_v > 0)) == 1 => "measured once: ${thr_words(units, m.spine_v, cur.kind, cur.fam)} in ${month_name(m.month)} - ${how}"
				_ if why != "" => "${not_set}${why}"
				_ =>
					if (cur.fam == Sports.family_head("bike")) "no threshold for rides without power - a power meter on two hard 20-minute efforts sets one"
					else if (cur.fam == swim_fam) swim_unscored_note
					else "not measured yet - ${how}"
			}
	}

	# words cut to a room: whole when they fit, else the words that fit
	# with three dots after them
	cut_to : Scene.Measure, Str, F32, F32 -> Str
	cut_to = |measure, s, size, room| if (measure(s, size, Data) <= room) s else cut_words(measure, Str.split_on(s, " "), size, room)

	cut_words : Scene.Measure, List(Str), F32, F32 -> Str
	cut_words = |measure, words, size, room| {
		line = "${Str.join_with(words, " ")}..."
		if (List.len(words) <= 1 or measure(line, size, Data) <= room) line else cut_words(measure, List.drop_last(words, 1), size, room)
	}

	# the four readings' tiles (CareerTiles), on one line where the page
	# steps down to it (steps)
	one_line : Ui.Model -> Bool
	one_line = |model| (steps(model)).sp.line

	card_box : Ui.Model, I64 -> Labels.Rect
	card_box = |model, i| CareerTiles.card_box_at(model.win.w, one_line(model), i)

	# the bottom of the tiles' row
	tiles_bottom : Ui.Model -> F32
	tiles_bottom = |model| CareerTiles.tiles_bottom_of(one_line(model))

	# The lead on the header row, from the content's left edge: the
	# subtitle, else the page's word alone ("walking"), the first that ends
	# by sheet_end, group_gap short of the kind switch; where neither does,
	# the word alone, whole. A lead is never cut.
	lead_of : Ui.Model, Scene.Measure -> Str
	lead_of = |model, measure| {
		cur = spine_at(model.career.spines, model.career.spine_idx)
		forms = if (cur.fam == "") [subtitle(model)] else [subtitle(model), page_word(cur)]
		(List.find_first(forms, |t| Theme.edge_l + measure(t, 14.0, Data) <= sheet_end(model))) ?? ((List.last(forms)) ?? "")
	}

	# where the header row's left part ends: the lead's end
	head_end : Ui.Model, Scene.Measure -> F32
	head_end = |model, measure| Theme.edge_l + measure(lead_of(model, measure), 14.0, Data)

	# The character sheet's chips stand on the header row between the lead
	# and the kind switch, and yield to the lead: a chip shows only where
	# sheet_gap of air stands between the lead's end and it, and the streak
	# only beside a level chip. The rail's hover sheet carries the level,
	# the tier and the streak whether the chips show or not.
	sheet_gap : F32
	sheet_gap = 10.0

	sheet : Ui.Model, Scene.Measure -> { level : Bool, streak : Bool }
	sheet = |model, measure| {
		end = head_end(model, measure)
		level = Hud.total_hours(model.career_sports) > 0 and CareerTiles.level_box(sheet_end(model)).x >= end + sheet_gap
		{ level, streak: level and Hud.streak_weeks(model.heat) > 0 and CareerTiles.streak_box(sheet_end(model)).x >= end + sheet_gap }
	}

	# the fitness line's peak and its latest month, by month index and
	# value; the first month at the highest value is the peak. A family with
	# no session has neither.
	fit_marks : Geom -> Try({ peak : { i : U64, f : I64 }, now : { i : U64, f : I64 } }, [NoFitness])
	fit_marks = |g| {
		idx = List.keep_if(List.map_with_index(g.months, |m, i| { m, i }), |x| x.m.fit >= 0)
		match idx {
			[] => Err(NoFitness)
			_ =>
				Ok({
					peak: List.fold(idx, { i: 0.U64, f: -1.I64 }, |a, x| if (x.m.fit > a.f) { i: x.i, f: x.m.fit } else a),
					now: List.fold(idx, { i: 0.U64, f: -1.I64 }, |_a, x| { i: x.i, f: x.m.fit }),
				})
		}
	}

	# The fitness line's runs: each run the consecutive months the family has
	# a fitness in (every month from its first session) as screen points; a
	# month without one ends one run and starts another. The chart draws each
	# run smoothed (Chart's Smooth, a monotone cubic that never overshoots a
	# month), since a month-close series is an aggregate, not a measurement.
	fit_runs : Geom -> List(List(Labels.Pt))
	fit_runs = |g| if (!(g.scored)) [] else {
		folded = List.fold(
			List.map_with_index(g.months, |m, i| { m, i }),
			{ runs: [], cur: [] },
			|st, x|
				if (x.m.fit >= 0) { ..st, cur: List.append(st.cur, { x: xf(g, x.i), y: yfit(g, x.m.fit) }) }
				else if (List.is_empty(st.cur)) st
				else { runs: List.append(st.runs, st.cur), cur: [] },
		)
		if (List.is_empty(folded.cur)) folded.runs else List.append(folded.runs, folded.cur)
	}

	# a run as drawn: its smoothed path, cut at the head as the sweep runs
	fit_path : Geom, List(Labels.Pt) -> List(Labels.Pt)
	fit_path = |g, run| {
		path = Chart.path(run, Smooth)
		if (g.p >= 1.0) path else Marks.clip_x(path, g.plot_l - g.plot_w, g.head_x)
	}

	# the fitness line as segments, the smoothed path whole, for the labels
	# to keep off
	spine_segs : Geom -> List(Labels.Seg)
	spine_segs = |g| List.join(List.map(fit_runs(g), |run| segs_of(Chart.path(run, Smooth))))

	segs_of : List(Labels.Pt) -> List(Labels.Seg)
	segs_of = |pts| List.map2(List.drop_last(pts, 1), List.drop_first(pts, 1), |a, b| { x0: a.x, y0: a.y, x1: b.x, y1: b.y })

	# The threshold's runs: each the consecutive measured months as points,
	# drawn as steps (Chart's Steps), flat at a month's value until the next
	# month and then up or down to that month's, since a threshold holds
	# until an effort moves it. A month with no threshold ends a run, and a
	# run of one month is a point. Only the months the head has passed.
	th_runs : Geom -> List(List(Labels.Pt))
	th_runs = |g|
		if (!(g.ready)) [] else {
			pts = List.keep_oks(
				List.map_with_index(g.months, |m, i| { m, i }),
				|x| if (x.m.spine_v > 0 and xf(g, x.i) <= g.head_x) Ok({ i: x.i, pt: { x: xf(g, x.i), y: yf(g, x.m.spine_v) } }) else Err(Hidden),
			)
			folded = List.fold(
				pts,
				{ runs: [], cur: [], last_i: 0.U64 },
				|st, p|
					if !(List.is_empty(st.cur)) and p.i == st.last_i + 1 {
						{ ..st, cur: List.append(st.cur, p.pt), last_i: p.i }
					} else {
						{ runs: if (List.is_empty(st.cur)) st.runs else List.append(st.runs, st.cur), cur: [p.pt], last_i: p.i }
					},
			)
			if (List.is_empty(folded.cur)) folded.runs else List.append(folded.runs, folded.cur)
		}

	# each run as its line runs: a run of one month a level tick, any longer
	# run its steps
	step_runs : Geom -> List(List(Labels.Pt))
	step_runs = |g| List.map(th_runs(g), |run| if (List.len(run) == 1) lone_tick(g, run) else Chart.stepped(run))

	# Where the threshold was not measured: between two runs, and past the
	# last measured month to the last month the head has passed, the value
	# held (Chart.carries), drawn as the faded dash of a value not measured.
	carry_runs : Geom -> List(List(Labels.Pt))
	carry_runs = |g| {
		end = List.fold(List.map_with_index(g.months, |_m, i| xf(g, i)), 0.0, |a, x| if (x <= g.head_x) x else a)
		Chart.carries(th_runs(g), end)
	}

	# The threshold's last measured month and value, when months follow it
	# with none: the page carries the value on and says when it was taken.
	Stale : { month : Str, v : I64, x : F32, y : F32 }

	stale_of : Geom -> Try(Stale, [Current])
	stale_of = |g| {
		last = List.fold(List.map_with_index(g.months, |m, i| { m, i }), Err(None), |a, x| if (x.m.spine_v > 0) Ok(x) else a)
		match last {
			Ok(x) if g.ready and x.i + 1 < g.n => Ok({ month: x.m.month, v: x.m.spine_v, x: xf(g, x.i), y: yf(g, x.m.spine_v) })
			_ => Err(Current)
		}
	}

	# the carried value's label: the value and the month it was measured in
	stale_text : [Metric, Imperial], Str, Str, Stale -> Str
	stale_text = |units, kind, fam, st| "${thr_words(units, st.v, kind, fam)}, last measured ${month_name(st.month)}"

	# What a stale threshold asks of the athlete, in the sport's own words:
	# the effort that would measure it again, the pace one unbroken, and a
	# swimmer's the two distances its critical swim speed is read from.
	stale_note : Str, Str, Str -> Str
	stale_note = |fam, kind, month| {
		noun = effort_noun(fam)
		verb = if (noun == "effort") "go" else noun
		match threshold_how(fam, kind) {
			Pace if fam == swim_fam => "no threshold pace since ${month_name(month)} - ${Sports.css_how}"
			Pace => "no hard unbroken 20-minute ${noun} since ${month_name(month)} - ${verb} 20 minutes hard without stopping to update it"
			_ => "no hard 20-minute ${noun} since ${month_name(month)} - ${verb} 20 minutes hard to update it"
		}
	}

	# one family's effort as a sentence names it
	effort_noun : Str -> Str
	effort_noun = |fam|
		if (fam == "Ride") "ride"
		else if (fam == "Rowing") "row"
		else if (fam == "Run") "run"
		else if (fam == "Swim") "swim"
		else if (fam == "Walk") "walk"
		else "effort"

	# a run as drawn: a run of one month becomes a level tick across half its
	# slot, centred on the month; a longer run is its own steps
	lone_tick : Geom, List(Labels.Pt) -> List(Labels.Pt)
	lone_tick = |g, run| tick_of(slot(g) / 4.0, run)

	# a run of one point as a level stroke `half` either side of it; any
	# other run as it is
	tick_of : F32, List(Labels.Pt) -> List(Labels.Pt)
	tick_of = |half, run|
		match List.first(run) {
			Ok(pt) if List.len(run) == 1 => [{ x: pt.x - half, y: pt.y }, { x: pt.x + half, y: pt.y }]
			_ => run
		}

	# the step line and its carries as segments, for the labels to keep off
	step_segs : Geom -> List(Labels.Seg)
	step_segs = |g| List.join(List.map(List.concat(step_runs(g), carry_runs(g)), segs_of))

	# Where the threshold resumes after months with none: the first month of
	# every run but the first, a changed value the carry leads into, marked
	# with a dot unless a new best's dot is already there.
	resume_dots : Geom -> List(Labels.Pt)
	resume_dots = |g| {
		bests = List.map(best_dots(g), |d| { x: d.x, y: d.y })
		List.keep_oks(
			List.drop_first(th_runs(g), 1),
			|run| match List.first(run) {
				Ok(p) if !(List.contains(bests, p)) => Ok(p)
				_ => Err(Best)
			},
		)
	}

	# every month that set a new best threshold, in order, as dots on the
	# threshold panel: the first measured month, then each that beat every
	# month before it. A series that never moved has one.
	best_dots : Geom -> List({ x : F32, y : F32, i : U64, v : I64 })
	best_dots = |g|
		if (!(g.ready)) [] else List.keep_oks(bests_of(g.months), |b| if (xf(g, b.i) <= g.head_x) Ok({ x: xf(g, b.i), y: yf(g, b.v), i: b.i, v: b.v }) else Err(Ahead))

	# the threshold line's end: its last month's place and value, when that
	# month was measured (a carried end names its month instead), once the
	# sweep has reached it, whatever month set the best; where the best is
	# that month the two share one label (milestones). The end and the best
	# are labelled both or neither: a plot narrower than the two labels need
	# side by side (ends_least) labels neither (Narrow), since a line
	# labelled at one end alone reads as if that end were today.
	th_now : Scene.Measure, [Metric, Imperial], Geom -> Try({ x : F32, y : F32, v : I64 }, [NoLine, Narrow])
	th_now = |measure, units, g|
		if !(g.ready) or g.n == 0 {
			Err(NoLine)
		} else {
			last = (List.last(g.months)).map_ok(|m| m.spine_v) ?? 0
			x = xf(g, g.n - 1)
			if !(last > 0 and x <= g.head_x + 0.5) {
				Err(NoLine)
			} else if g.plot_w < ends_least(measure, units, g, last) {
				Err(Narrow)
			} else {
				Ok({ x, y: yf(g, last), v: last })
			}
		}

	# The room the threshold line's end labels need side by side: the
	# best's and the end's, a group gap apart, or the one label they share
	# where the best is the last month.
	ends_least : Scene.Measure, [Metric, Imperial], Geom, I64 -> F32
	ends_least = |measure, units, g, last| {
		w = |t| measure(t, Theme.value_size, Data)
		said = |v| thr_words(units, v, g.cur.kind, g.cur.fam)
		end = "last ${effort_noun(g.cur.fam)} ${said(last)}"
		match List.last(best_dots(g)) {
			Ok(b) => if (b.i + 1 == g.n) w("${end}, its best") else w("best ${said(b.v)}") + Theme.group_gap + w(end)
			Err(_) => w(end)
		}
	}

	# whether the threshold's best and its line's end are labelled: not
	# where the plot is too narrow for both (th_now)
	ends_fit : Scene.Measure, [Metric, Imperial], Geom -> Bool
	ends_fit = |measure, units, g|
		match th_now(measure, units, g) {
			Err(Narrow) => Bool.False
			_ => Bool.True
		}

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

	# the dots the threshold panel draws: every new best
	threshold_dots : Geom -> List({ x : F32, y : F32, i : U64 })
	threshold_dots = |g| List.map(best_dots(g), |d| { x: d.x, y: d.y, i: d.i })

	# the composition strip's top edge
	comp_y : Ui.Model -> F32
	comp_y = |model| model.win.h - Theme.card_floor - comp_h(model) + Theme.card_pad

	# the composition strip's segments: each family, its left edge and its
	# width at the sweep's progress. The settled strip spans the plots'
	# width exactly, plot_l to plot_r, so it lines up with the panels above.
	strip : Ui.Model, Geom -> List({ sport : Str, sessions : I64, x0 : F32, seg : F32, last : Bool })
	strip = |model, g| {
		fams = if (strip_shown(model)) shown_segments(model) else []
		ws = strip_widths(List.map(fams, |s| s.sessions), g.plot_w)
		n = List.len(fams)
		(
			List.fold(
				List.map_with_index(fams, |s, i| { s, i }),
				{ x0: g.plot_l, out: [] },
				|st, y| {
					seg = (List.get(ws, y.i) ?? 0.0) * g.p
					{ x0: st.x0 + seg, out: List.append(st.out, { sport: y.s.sport, sessions: y.s.sessions, x0: st.x0, seg, last: y.i + 1 == n }) }
				},
			)
		).out
	}

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model0, frame| {
		model = laid(model0)
		measure = Scene.measure_of(model)
		Marks.draw!(frame, List.concat(Marks.boxes(boxes(model)), sheet_shapes(model, measure)))
		shown = sheet(model, measure)
		if shown.level and shown.streak {
			# Lucide's flame, in the streak's ice
			match List.find_first(model.icons, |i| i.name == NavIcons.flame_file) {
				Ok(i) => Marks.icon!(frame, i.tex, CareerTiles.flame_box(sheet_end(model)), Theme.ember_c)
				Err(_) => {}
			}
		}
		g = geom(model)
		if g.n >= 2 {
			Marks.draw!(frame, List.concat(chart_shapes(model, g), List.join(List.map(legend_placed(model, g, measure), |p| Marks.swatch_bar(p.swatch, Theme.sport_color(p.sport))))))
		} else if g.n == 1 {
			# a first month draws its sport mix under its line, as every page does
			Marks.draw!(frame, List.concat(comp_shapes(model, g), List.join(List.map(legend_placed(model, g, measure), |p| Marks.swatch_bar(p.swatch, Theme.sport_color(p.sport))))))
		}
		Scene.draw!(frame, model, scene(model, measure))
		# the tooltip for the strip segment under the pointer, drawn ABOVE the
		# strip so it never hides the thing it describes, over everything
		if g.n >= 2 {
			match strip_tip(model, g, measure) {
				Ok(tip) => {
					Marks.draw!(frame, List.concat(Marks.card(tip.box), Marks.swatch_bar(tip.swatch, Theme.sport_color(tip.sport))))
					Scene.draw!(frame, model, Labels.place([tip.text], { boxes: [], segs: [] }))
				}
				Err(_) => {}
			}
		}
		Ok({})
	}

	# the header's marks: the kind control, and the character sheet's level
	# chip with its XP gauge, easing in with the sweep, and its streak chip
	sheet_shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	sheet_shapes = |model, measure| {
		chips = Segmented.shapes((kind_chips(model)).control, model.mouse_x, model.mouse_y)
		shown = sheet(model, measure)
		lb = CareerTiles.level_box(sheet_end(model))
		level = if (shown.level) List.concat(Chrome.status_chip(lb, Theme.gold_c), Marks.gauge({ x: lb.x + lb.w - 76.0, y: 72.0, w: 66.0, h: Theme.gauge_h }, Hud.xp_frac(Hud.total_hours(model.career_sports)) * progress(model), Theme.gold_c)) else []
		streak = if (shown.level and shown.streak) Chrome.status_chip(CareerTiles.streak_box(sheet_end(model)), Theme.ember_c) else []
		List.join([chips, level, streak])
	}

	# ── a work page (CareerWork) ─────────────────────────────────────────
	# the sport and place's sessions, told or with a reason they are not
	work_sessions : Ui.Model, Geom -> List(Db.Work)
	work_sessions = |model, g|
		match CareerWork.key_of(g.cur.kind) {
			Ok(k) => CareerWork.of_key(model.works, k)
			Err(_) => []
		}

	# each told session's dots on the share and longest panels, up to the
	# head while the sweep runs
	work_dots : Ui.Model, Geom -> List(CareerWork.Dot)
	work_dots = |model, g| {
		ax = { plot_l: g.plot_l, plot_w: g.plot_w, lead: g.lead, shown: g.shown }
		rows = { share: { top: g.line_top, bot: g.line_bot }, longest: { top: g.th_top, bot: g.th_bot } }
		List.keep_if(CareerWork.dots(work_sessions(model, g), List.map(g.months, |m| m.month), ax, rows), |d| p_done(g) or d.share.x <= g.head_x)
	}

	# the two panels' marks, bottom up: the share at 0, 50 and 100 %, and
	# the longest stretch from zero in round steps
	work_ticks : Ui.Model, Geom -> List(Chart.Tick)
	work_ticks = |model, g|
		if (CareerWork.is_work(g.cur.kind)) List.concat(CareerWork.share_ticks(g.line_top, g.line_bot), CareerWork.longest_ticks(g.th_top, g.th_bot, CareerWork.page_axis(work_sessions(model, g)))) else []

	# a work page's rules at its marks and its sessions' dots in the sport's
	# colour; nothing on any other page
	work_series : Ui.Model, Geom -> List(Chart.Series)
	work_series = |model, g|
		if CareerWork.is_work(g.cur.kind) {
			ds = work_dots(model, g)
			role = Sport(g.cur.fam)
			[
				Grid({ ys: List.map(work_ticks(model, g), |t| t.y), x0: g.plot_l, x1: g.plot_r }),
				Dots({ pts: List.map(ds, |d| d.share), size: Changed, role }),
				Dots({ pts: List.map(ds, |d| d.longest), size: Changed, role }),
			]
		} else {
			[]
		}

	# The chart's marks, in the order they stack, every series drawn through
	# the chart module: the fitness line and its area in fitness azure,
	# smoothed; the threshold's steps, the faded dash carrying it where it
	# was not measured, a dot in the sport's colour at each month it resumes
	# in, and over them a dot in the highlight at each new best, where the
	# threshold changed; a marked test's month in the highlight; the hours
	# bars in the sport's colour, the month in progress faded; and once the
	# sweep settles, the labelled points' dots (milestones).
	chart_shapes : Ui.Model, Geom -> List(Marks.Shape)
	chart_shapes = |model, g| {
		role = Sport(g.cur.fam)
		paths = List.map(fit_runs(g), |run| fit_path(g, run))
		bests = best_dots(g)
		hb = hour_bars(g)
		# a hairline between years up each panel, the threshold's only while
		# it draws a line, so no year stands out from the others
		reach = List.concat([{ y0: g.line_top, y1: g.line_bot }, { y0: g.bars_top, y1: g.bars_bot }], if (g.ready or CareerWork.is_work(g.cur.kind)) [{ y0: g.th_top, y1: g.th_bot }] else [])
		series = List.join([
			work_series(model, g),
			List.map(reach, |r| TimeGrid({ xs: year_rules(g), y0: r.y0, y1: r.y1 })),
			if (rules_shown(g)) [Grid({ ys: List.map(grid_qs, |q| g.line_bot - q * (g.line_bot - g.line_top)), x0: g.plot_l, x1: g.plot_r })] else [],
			List.map(paths, |p| Area({ pts: p, base: g.line_bot, role: Fitness, how: Straight })),
			List.map(paths, |p| Line({ pts: p, role: Fitness, how: Straight })),
			if (g.ready) [Grid({ ys: List.map(th_shares(g), |q| th_q(g, q)), x0: g.plot_l, x1: g.plot_r })] else [],
			List.map(carry_runs(g), |c| Carried({ pts: c, role })),
			List.map(step_runs(g), |st| Line({ pts: st, role, how: Straight })),
			[Dots({ pts: resume_dots(g), size: Changed, role })],
			[Dots({ pts: List.map(if (p_done(g) and ends_fit(Scene.measure_of(model), model.units, g)) List.drop_last(bests, 1) else bests, |d| { x: d.x, y: d.y }), size: Changed, role: Highlight })],
			[Dots({ pts: List.map(test_marks(model, g), |t| { x: t.x, y: t.y }), size: Changed, role: Highlight })],
			[Grid({ ys: List.map(hour_ticks(g), |t| t.y), x0: g.plot_l, x1: g.plot_r })],
			[Bars({ boxes: List.keep_oks(hb, |b| if (b.partial) Err(Running) else Ok(b.box)), role }), RunningBars({ boxes: List.keep_oks(hb, |b| if (b.partial) Ok(b.box) else Err(Whole)), role })],
		])
		dots = if (p_done(g)) Chart.value_dots(milestones(Scene.measure_of(model), model.units, g)) else []
		# the comet: a bright head riding the line, halo fading behind it,
		# gone when settled - the finished view is a chart, not a show
		head_f = List.fold(List.map_with_index(g.months, |m, i| { m, i }), -1.I64, |a, x| if (x.m.fit >= 0 and xf(g, x.i) <= g.head_x) x.m.fit else a)
		comet =
			if g.p < 1.0 and head_f >= 0 and !(CareerWork.is_work(g.cur.kind)) {
				hc = { x: g.head_x, y: yfit(g, head_f) }
				List.join([Marks.halo(hc, 10.0, Color.with_alpha(Theme.ink, Theme.a_halo)), Marks.halo(hc, Marks.dot_r(Mid), Color.with_alpha(Theme.ctl_c, Theme.a_base)), Marks.dot(hc, Data, Theme.ink)])
			} else {
				[]
			}
		# composition: one stack of every family by session count, widest
		# first, filling as the sweep runs, each part in its family's
		# identity colour. Never a pie: an angle is harder to compare than a
		# length.
		comp = comp_shapes(model, g)
		# the race times page draws the strip alone, its table being text
		if (CareerRaces.is_races(g.cur.kind)) comp else List.join([Chart.shapes(series), dots, comet, comp])
	}

	# The points the chart labels: the fitness line's latest month and its
	# peak (one label when they are the same month, "now 32, its highest"),
	# the threshold line's end and its best (one label when they are the
	# same month, "last ride 247 W, its best"), each a dot in its colour
	# (gold for the peak, the highlight for the best) beside its value in ink;
	# the threshold's best and end are labelled both or neither (th_now).
	milestones : Scene.Measure, [Metric, Imperial], Geom -> List(Chart.Stated)
	milestones = |measure, units, g| {
		fit =
			match fit_marks(g) {
				Ok(fm) if g.scored => [
					{ kind: Now, at: { x: xf(g, fm.now.i), y: yfit(g, fm.now.f) }, value: fit_word(fm.now.f), role: Fitness },
					{ kind: Peak, at: { x: xf(g, fm.peak.i), y: yfit(g, fm.peak.f) }, value: fit_word(fm.peak.f), role: Fitness },
				]
				_ => []
			}
		ends = th_now(measure, units, g)
		labelled = match ends {
			Err(Narrow) => Bool.False
			_ => Bool.True
		}
		best =
			match List.last(best_dots(g)) {
				Ok(d) if labelled => [{ kind: Best, at: { x: d.x, y: d.y }, value: thr_words(units, d.v, g.cur.kind, g.cur.fam), role: Sport(g.cur.fam) }]
				_ => []
			}
		# the threshold line's end: the threshold the last session was scored
		# with, which today's may have left behind as its efforts age
		now = match ends {
			Ok(t) => [{ kind: Last(effort_noun(g.cur.fam)), at: { x: t.x, y: t.y }, value: thr_words(units, t.v, g.cur.kind, g.cur.fam), role: Sport(g.cur.fam) }]
			Err(_) => []
		}
		Chart.stated(List.join([fit, now, best]))
	}

	# What a mark on the threshold panel says: a marked test by its kind,
	# "ftp20 test", and a told effort's start and its replacement by their
	# own words (Db.told_start, Db.told_end, ADR 0032).
	mark_words : Str -> Str
	mark_words = |kind| if (told_mark(kind)) kind else "${kind} test"

	# whether a mark is a told effort's rather than a marked test's
	told_mark : Str -> Bool
	told_mark = |kind| kind == Db.told_start or kind == Db.told_end

	# A labelled point with every test marked at it named after its words,
	# "best 247 W, ftp20 test": one point states one label, so a test in the
	# best's month gives no label of its own.
	tested : Ui.Model, Geom, Chart.Stated -> Chart.Stated
	tested = |model, g, s| {
		kinds = List.keep_oks(test_marks(model, g), |t| if (Chart.same_pt(s.at, { x: t.x, y: t.y })) Ok(mark_words(t.kind)) else Err(Elsewhere))
		if (List.is_empty(kinds)) s else { ..s, text: Str.join_with(List.prepend(kinds, s.text), ", ") }
	}

	# The room the threshold's line leaves past a point's run: the line runs
	# flat at the point's height, through its steps and carries, to where it
	# drops, so a label may stand over the run, at that height just past the
	# drop, or over or under the run's end. A point the line leaves at once offers none.
	run_spots : Geom, Labels.Pt -> List(Scene.Anchor)
	run_spots = |g, at| {
		segs = step_segs(g)
		flat = |end, s| if ((s.y0 - at.y).abs() < 0.5 and (s.y1 - at.y).abs() < 0.5 and s.x0 <= end + 0.5 and s.x1 > end) s.x1 else end
		end = List.fold(segs, List.fold(segs, at.x, flat), flat)
		r = Marks.dot_r(Mid) + Theme.label_gap
		h = Theme.value_size
		x = end + Theme.label_gap
		# first over the line, 4 above it, from the dot or 8 inside the plot's
		# left edge, so a best at the history's start clears the axis's ticks
		over = { x: F32.max(g.plot_l + 8.0, at.x + r), y: at.y - 4.0 - h, align: Left }
		if (end - at.x < 0.5) [] else [over, { x, y: at.y - h / 2.0, align: Left }, { x: end, y: at.y - r - h, align: Right }, { x, y: at.y - r - h, align: Left }, { x, y: at.y + r, align: Left }]
	}

	# whether the sweep has settled, when the page's dots stand
	p_done : Geom -> Bool
	p_done = |g| g.p >= 1.0

	grid_qs : List(F32)
	grid_qs = [0.0, 0.25, 0.5, 0.75, 1.0]

	# whether the page rules the fitness panel's quarter marks: on every
	# page whose family has a scored session
	rules_shown : Geom -> Bool
	rules_shown = |g| g.scored

	# The hours axis from zero, in whole hours, for a longest month of
	# `secs` seconds: the smallest of hour_steps that reaches past that
	# month in at most hour_intervals steps, and the top that many steps
	# up, so every mark is a round number of hours from the zero baseline.
	hours_axis : I64 -> { top : I64, step : I64 }
	hours_axis = |secs| {
		cut = |s| { top: I64.max((secs + s * 3600 - 1) // (s * 3600), 1) * s, step: s }
		fits = List.keep_if(hour_steps, |s| (cut(s)).top // s <= hour_intervals)
		cut((List.first(fits)) ?? 1000)
	}

	hour_steps : List(I64)
	hour_steps = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000]

	hour_intervals : I64
	hour_intervals = 3

	# The hours panel's marks, bottom up, from the zero baseline to the
	# axis's top, one step apart. The panel shares the left column with the
	# fitness axis, whose numbers it would otherwise repeat, so each mark
	# carries its unit, "10 h".
	hour_ticks : Geom -> List(Chart.Tick)
	hour_ticks = |g| hour_ticks_of({ top: g.hspan, step: g.hstep }, g.bars_top, g.bars_bot)

	# the marks of an hours axis drawn from y_bot, its zero, up to y_top
	hour_ticks_of : { top : I64, step : I64 }, F32, F32 -> List(Chart.Tick)
	hour_ticks_of = |ax, y_top, y_bot| {
		n = if (ax.step > 0) ax.top // ax.step else 0
		List.map_with_index(
			List.repeat({}, I64.to_u64_try(n + 1) ?? 0),
			|_u, k| {
				v = U64.to_i64_wrap(k) * ax.step
				{ v: I64.to_f32(v), y: y_bot - I64.to_f32(v) / I64.to_f32(ax.top) * (y_bot - y_top), label: Chart.value_text(I64.to_f32(v), Hours) }
			},
		)
	}

	# each month's hours bar as drawn: from the panel's base, a share of the
	# panel's height by its moving time over the axis's top, risen with the
	# sweep, seven tenths of its month's slot wide and never wider than
	# bar_max_w, so a career of a few months draws bars, not blocks. Once
	# the sweep settles, a month with any hours stands at least a point
	# tall, so a little training never reads as none.
	bar_max_w : F32
	bar_max_w = 28.0

	hour_bars : Geom -> List({ box : Labels.Rect, partial : Bool, month : Str })
	hour_bars = |g| {
		bw = (slot(g) * 0.7).min(bar_max_w)
		List.keep_oks(
			List.map_with_index(g.months, |m, i| { m, i, s: (List.get(g.secs, i)) ?? 0 }),
			|x| {
				bx = xf(g, x.i) - bw / 2.0
				risen = bar_rise(g, bx)
				tall = (I64.to_f32(x.s) / I64.to_f32(g.hspan * 3600)) * (g.bars_bot - g.bars_top) * risen
				bh = if (x.s > 0 and risen >= 1.0) F32.max(tall, 1.0) else tall
				if (bh > 0.5) Ok({ box: { x: bx, y: g.bars_bot - bh, w: bw, h: bh }, partial: x.m.partial, month: x.m.month }) else Err(Flat)
			},
		)
	}

	# each year's span on the axis, from its first month's slot to its last,
	# up to the head; a year names itself under the hours panel when its span
	# is wide enough to hold the name
	year_gap : F32
	year_gap = 42.0

	year_spans : Geom -> List({ x0 : F32, x1 : F32, year : Str, named : Bool })
	year_spans = |g| {
		year_of = |m| Str.from_utf8_lossy(List.take_first(Str.to_utf8(m.month), 4))
		half = slot(g) / 2.0
		spans = List.fold(
			List.map_with_index(g.months, |m, i| { m, i }),
			[],
			|acc, x| {
				yr = year_of(x.m)
				match List.last(acc) {
					Ok(lastspan) if lastspan.year == yr => List.append(List.drop_last(acc, 1), { ..lastspan, x1: xf(g, x.i) + half })
					_ => List.append(acc, { x0: xf(g, x.i) - half, x1: xf(g, x.i) + half, year: yr })
				}
			},
		)
		List.keep_oks(
			spans,
			|s|
				if s.x0 >= g.head_x {
					Err(Ahead)
				} else {
					x1 = F32.min(s.x1, F32.max(g.head_x, s.x0))
					Ok({ x0: s.x0, x1, year: s.year, named: x1 - s.x0 >= year_gap })
				},
		)
	}

	# where one year meets the next: the left edge of every year's span but
	# the first, drawn as a hairline of the grid's ink, so a year reads as
	# structure on any length of history
	year_rules : Geom -> List(F32)
	year_rules = |g| List.map(List.drop_first(year_spans(g), 1), |y| y.x0)

	# the marked tests, and a told effort's start and replacement, on the
	# threshold panel whose month the head has passed: the dot's centre and
	# the mark's kind
	test_marks : Ui.Model, Geom -> List({ x : F32, y : F32, kind : Str })
	test_marks = |model, g|
		if (!(g.ready)) [] else {
			List.keep_oks(
				model.career.tests,
				|t|
					if marks_spine(t, g.cur.fam, g.cur.kind) {
						match List.first(List.keep_if(List.map_with_index(g.months, |m, i| { m, i }), |x| x.m.month == t.month)) {
							Ok(x) if x.m.spine_v > 0 and xf(g, x.i) <= g.head_x => Ok({ x: xf(g, x.i), y: yf(g, x.m.spine_v), kind: t.kind })
							_ => Err(Off)
						}
					} else {
						Err(Off)
					},
			)
		}

	# the strip segment under the pointer and its tooltip: the segment's
	# FULL width counts, not the narrower drawn width, so the narrowest
	# segment is still hoverable
	strip_tip : Ui.Model, Geom, Scene.Measure -> Try({ box : Labels.Rect, swatch : Labels.Rect, sport : Str, text : Labels.Label(Scene.Item) }, [None])
	strip_tip = |model, g, measure| {
		cy = comp_y(model)
		segs = strip(model, g)
		tot = List.fold(segs, 0.I64, |a, s| a + s.sessions)
		over = List.find_first(segs, |s| s.seg > 0.5 and model.mouse_y >= cy and model.mouse_y <= cy + 12.0 and model.mouse_x >= s.x0 and model.mouse_x < s.x0 + s.seg)
		match over {
			Ok(s) if tot > 0 => {
				pct = (I64.to_f32(s.sessions) / I64.to_f32(tot) * 100.0).round_to_i64_try().ok_or(0)
				label = "${segment_name(s.sport)}  ${Db.grouped(s.sessions)} sessions  ${I64.to_str(pct)}%"
				tw = 8.0 * U64.to_f32(Str.count_utf8_bytes(label)) + 20.0
				tx = F32.max(g.plot_l, F32.min(s.x0 + s.seg / 2.0 - tw / 2.0, g.plot_r - tw))
				box = { x: tx, y: cy - 30.0, w: tw, h: 22.0 }
				swatch = Marks.swatch_box(tx + 10.0, cy - 25.0, 11.0)
				Ok({ box, swatch, sport: s.sport, text: Scene.fixed(measure, Scene.data(label, 11.0, Theme.ink), { x: Marks.label_x(swatch), y: cy - 25.0, align: Left }, box) })
			}
			_ => Err(None)
		}
	}

	# ── every string the view writes, placed ───────────────────────────────
	# Fixed text first: the subtitle and kind chips, the character sheet,
	# the cards and the story chips, the panels' titles and axes, a
	# threshold panel's note when it has no line, the strip's legend and
	# the footer. Then the labels on the chart: the fitness peak and
	# latest, the threshold's best and the test kinds (kept, they never
	# drop), and the year names.
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model0, measure| {
		model = laid(model0)
		Labels.place(texts(model, measure), obstacles(model, measure))
	}

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	prio_milestone : U64
	prio_milestone = 1

	prio_note : U64
	prio_note = 2

	prio_year : U64
	prio_year = 3

	# the footer: F steps the pages, so it is named only while there is more
	# than one
	hint_of : Ui.Model -> Str
	hint_of = |model| if (List.len(model.career.spines) > 1) hint_text else "click  finish drawing   ${hint_tail}"

	hint_tail : Str
	hint_tail = "TAB  ${Chrome.tab_word(8)}   R  reload   U  update   S  screenshot   Ctrl +/-  resize   ESC  quit"

	hint_text : Str
	hint_text = "click  finish drawing   F  next page   ${hint_tail}"

	# a career with no month says what fills it, the first run
	# (Chrome.first_run_text); one month is a history too short for a line
	empty_text : Str
	empty_text = Chrome.first_run_text(Bool.False)

	one_month_text : Str
	one_month_text = "one month on record so far - the charts start once a second month is in"

	texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |model, measure| {
		win_w = model.win.w
		panel = Labels.panel(model.win)
		ink_muted = Theme.ink_muted
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		chips = Segmented.texts((kind_chips(model)).control, measure, [])
		shown = sheet(model, measure)
		sheet_texts =
			if shown.level {
				lvl = Hud.level_of(Hud.total_hours(model.career_sports))
				lb = CareerTiles.level_box(sheet_end(model))
				sb = CareerTiles.streak_box(sheet_end(model))
				List.concat(
					[fix(Scene.data("level ${I64.to_str(lvl)}", 13.0, Theme.gold_c), lb.x + 10.0, 68.0, Left, lb), fix(Scene.data("- ${Db.num_unit(Hud.total_hours(model.career_sports), "h")} trained", 11.0, ink_muted), lb.x + 66.0, 70.0, Left, lb)],
					if (shown.streak) [fix(Scene.data(CareerTiles.streak_text(Hud.streak_weeks(model.heat)), 11.0, Theme.ember_c), CareerTiles.streak_text_x(sheet_end(model)), 70.0, Left, sb)] else [],
				)
			} else {
				[]
			}
		head = List.concat([fix(Scene.data(lead_of(model, measure), 14.0, ink_muted), Theme.edge_l, 70.0, Left, panel)], Chrome.foot(model, measure, hint_of(model)))
		g = geom(model)
		# a page with under two months writes its one line in the chart's
		# card, wrapped to the plot's width
		lone = if (g.n == 1 and strip_shown(model)) chart_box(model) else lone_box(model)
		room = Marks.room(lone)
		said = |s| List.map_with_index(Wrap.to_width(s, g.plot_r - room.x, |t| measure(t, 14.0, Data)), |ln, i| fix(Scene.data(ln, 14.0, ink_muted), room.x, room.y + U64.to_f32(i) * 18.0, Left, lone))
		body =
			if g.n == 0 {
				said(Chrome.first_run_text(Chrome.answers(model)))
			} else if g.n < 2 and CareerRaces.is_races(g.cur.kind) {
				# the race times need no month axis, so one month shows its table
				List.join([tile_texts(model, g, measure), legend_texts_of(model, g, measure), CareerRaces.texts(measure, { units: model.units, bests: model.career.races, word: page_word(g.cur), narrow: Theme.narrow(win_w), agent: Chrome.answers(model), x0: room.x, x1: room.x + room.w, top: room.y, bot: room.y + room.h }, lone)])
			} else if g.n < 2 {
				List.join([tile_texts(model, g, measure), legend_texts_of(model, g, measure), said(one_month_text)])
			} else {
				chart_texts(model, g, measure)
			}
		List.join([head, chips, sheet_texts, body])
	}

	# The four readings' tiles under the chip row, on every page with history,
	# a new athlete's one month included: the career racking up. The final
	# figures are the true ones; the count-up is the feeling of accumulation,
	# nothing else.
	tile_texts : Ui.Model, Geom, Scene.Measure -> List(Labels.Label(Scene.Item))
	tile_texts = |model, g, measure| {
		win_w = model.win.w
		ink_faint = Theme.ink_faint
		units = model.units
		sp = { fam: g.cur.fam, kind: g.cur.kind }
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		# ── header: the career racking up. The final figures are the true
		# ones; the count-up is the feeling of accumulation, nothing else. The
		# cards count the page's own family, not the whole career: rows fold
		# through Sports.canonical to reach the family the page names, and
		# each caption carries the sport (card_caption), since a scoped number
		# under an unscoped word reads as the whole career's.
		scoped = if (sp.fam == "") (model.career_sports) else List.keep_if(model.career_sports, |s| Sports.canonical(s.sport) == sp.fam)
		word = page_word(g.cur)
		tot = List.fold(scoped, { h10: 0.I64, m: 0.0.F64, ss: 0.I64 }, |a, s| { h10: a.h10 + s.hours10, m: a.m + s.dist_m, ss: a.ss + s.sessions })
		# metres held until here; the card is the last moment (core.Units)
		dist_v = Units.dist_value(units, tot.m)
		ease_i = |v| F32.to_i64_try(I64.to_f32(v) * g.p) ?? v
		# months TRAINED, not months elapsed: the axis spans every month
		# daily_load carries, decay days after the last session included, so
		# a month with no session is on the axis and does not count
		trained =
			if sp.fam == "" {
				List.fold(g.months, 0.I64, |a, m| if (m.load > 0) (a + 1) else a)
			} else {
				List.fold(model.career.fam_months, 0.I64, |a, fm| if (fm.fam == sp.fam and fm.sessions > 0) (a + 1) else a)
			}
		# a family that records no distance says so rather than showing a
		# zero: 0 km under a lifting arc reads as a measurement that came back
		# empty, when the sport does not carry the quantity
		cards = [
			{ v: CareerTiles.time_text(ease_i(tot.h10), tot.h10), f: CareerTiles.time_text(tot.h10, tot.h10), c: "moving time" },
			if (tot.m <= 0.0) { v: CareerTiles.average_text(tot.h10, tot.ss), f: CareerTiles.average_text(tot.h10, tot.ss), c: "average session" } else { v: CareerTiles.dist_text(dist_v * F32.to_f64(g.p), Units.dist_unit(units)), f: CareerTiles.dist_text(dist_v, Units.dist_unit(units)), c: "distance" },
			{ v: Db.grouped(ease_i(tot.ss)), f: Db.grouped(tot.ss), c: "sessions" },
			{ v: Db.grouped(ease_i(trained)), f: Db.grouped(trained), c: "months trained" },
		]
		# On one line the caption stands after the final value's width, so it
		# holds still while the value counts up, its baseline on the value's.
		# The value keeps its size where the value and the caption fit the
		# tile, else takes the first smaller size (CareerTiles.line_sizes)
		# at which they do, its baseline where the larger one's stands.
		line = one_line(model)
		cap_w = |t| measure(t, CareerTiles.caption_size, Data)
		card_texts = List.join(
			List.map_with_index(
				List.take_first(cards, CareerTiles.shown_cards(win_w)),
				|c, i| {
					b = card_box(model, U64.to_i64_wrap(i))
					x = b.x + Theme.card_pad
					y = b.y + Theme.card_pad
					inner = b.w - 2.0 * Theme.card_pad
					after_at = |s| measure(c.f, s, Data) + CareerTiles.tile_space
					fits = |s| after_at(s) + cap_w(CareerTiles.card_caption(c.c, word, inner - after_at(s), cap_w)) <= inner
					size = if (line) ((List.first(List.keep_if(CareerTiles.line_sizes, fits))) ?? ((List.last(CareerTiles.line_sizes)) ?? CareerTiles.value_size)) else CareerTiles.value_size
					after = after_at(size)
					cap = CareerTiles.card_caption(c.c, word, inner - (if (line) after else 0.0), cap_w)
					at = if (line) { x: x + after, y: y + CareerTiles.value_size - CareerTiles.caption_size - CareerTiles.tile_drop } else { x, y: y + CareerTiles.value_size + 6.0 }
					[fix(Scene.data(c.v, size, Theme.ink), x, y + 0.8 * (CareerTiles.value_size - size), Left, b), fix(Scene.data(cap, CareerTiles.caption_size, ink_faint), at.x, at.y, Left, b)]
				},
			),
		)
		card_texts
	}

	# the composition strip: one stack of every family by session count,
	# filling as the sweep runs
	comp_shapes : Ui.Model, Geom -> List(Marks.Shape)
	comp_shapes = |model, g| {
		parts = strip(model, g)
		Chart.shapes([Stacked({ box: { x: (List.first(List.map(parts, |p| p.x0))) ?? g.plot_l, y: comp_y(model), w: List.fold(parts, 0.0, |a, p| a + p.seg), h: 12.0 }, parts: List.map(parts, |p| { len: p.seg, role: Sport(p.sport) }), dir: Right })])
	}

	# the strip's legend (legend_placed): each entry's name, count and
	# share, a compact entry's without its share, fixed text in the strip's
	# card
	legend_texts_of : Ui.Model, Geom, Scene.Measure -> List(Labels.Label(Scene.Item))
	legend_texts_of = |model, g, measure| {
		strip_card = comp_box(model)
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		List.join(
			List.map(
				legend_placed(model, g, measure),
				|p| List.concat(
					[
						fix(Scene.prose(p.name, legend_size, Theme.ink_muted), p.name_x, p.y, Left, strip_card),
						fix(Scene.data(p.count, legend_size, Theme.ink), p.count_r, p.y, Right, strip_card),
					],
					if (p.share == "") [] else [fix(Scene.data(p.share, legend_size, Theme.ink_faint), p.share_r, p.y, Right, strip_card)],
				),
			),
		)
	}

	chart_texts : Ui.Model, Geom, Scene.Measure -> List(Labels.Label(Scene.Item))
	chart_texts = |model, g, measure| {
		win_w = model.win.w
		card = chart_box(model)
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		units = model.units
		sp = { fam: g.cur.fam, kind: g.cur.kind }
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		# where the panels' annotations may sit: over the plot and its left
		# axis, from the chart card's inner top down to the hours panel
		chart = { x: g.plot_l - 40.0, y: chart_top(model) + Theme.card_pad, w: g.plot_w + 40.0, h: g.bars_bot - chart_top(model) - Theme.card_pad }
		word = page_word(g.cur)
		card_texts = tile_texts(model, g, measure)
		# the panels' titles, each naming its quantity and the sport; on a
		# window narrower than the smallest the fitness panel's names its
		# quantity alone, since the line's peak may rise into its row, and on
		# a Narrow view (Theme.width) the threshold's and the hours' too
		fit_title = if (!(Theme.full(win_w))) "fitness" else "fitness - ${word}"
		hours_title = if (Theme.narrow(win_w)) "hours per month" else "hours per month - ${word}"
		# a work page's panels name the share and the longest stretch, the
		# place after the share where it says more than the work's word
		work_key = CareerWork.key_of(g.cur.kind)
		work = work_key.is_ok()
		th_full = confirmed_title(strip_title(units, g.cur), unconfirmed(model, g.cur))
		th_title = if (Theme.narrow(win_w)) ((List.first(Str.split_on(th_full, " - "))) ?? th_full) else th_full
		family_keys = CareerWork.keys_of(List.map(List.keep_if(model.career.spines, |s| s.fam == g.cur.fam), |s| s.kind))
		share_title = work_key.map_ok(|k| CareerWork.share_title(k, family_keys, Theme.narrow(win_w))) ?? fit_title
		titles = List.join([
			[fix(Scene.prose(share_title, 13.0, Theme.ink), g.plot_l, g.titles.fit, Left, card)],
			if (no_panel(g.cur)) [fix(Scene.data(List.first(List.keep_if(none_forms(g.cur), |t| measure(t, 12.0, Data) <= g.plot_w)) ?? (List.last(none_forms(g.cur)) ?? ""), 12.0, ink_muted), g.plot_l, g.titles.th + 1.0, Left, card)] else [fix(Scene.prose(work_key.map_ok(CareerWork.longest_title) ?? th_title, 13.0, Theme.ink), g.plot_l, g.titles.th, Left, card)],
			[fix(Scene.prose(hours_title, 13.0, Theme.ink), g.plot_l, g.titles.hours, Left, card)],
		])
		# a work page's sessions with no share, counted with the engine's
		# reason after the share panel's title, or after the longest panel's;
		# where the reason does not fit before the plot's right edge, the
		# count alone, then its shortest form, after either title, each whole
		no_share =
			if work {
				forms = CareerWork.no_share_forms(work_sessions(model, g))
				share_x = g.plot_l + measure(share_title, 13.0, Prose) + 16.0
				longest_x = g.plot_l + measure(work_key.map_ok(CareerWork.longest_title) ?? "", 13.0, Prose) + 16.0
				spots = [{ x: share_x, y: g.titles.fit }, { x: longest_x, y: g.titles.th }]
				fits = List.join(List.map(forms, |t| List.keep_oks(spots, |at| if (measure(t, 11.0, Data) <= g.plot_r - at.x) Ok({ t, at }) else Err(TooWide))))
				match List.first(fits) {
					Ok(f) => [fix(Scene.data(f.t, 11.0, ink_faint), f.at.x, f.at.y + 2.0, Left, card)]
					Err(_) => []
				}
			} else {
				[]
			}
		# each panel's axis down the left: fitness at its quarter marks, the
		# threshold at its round watts, its round paces, or a tonnage at its
		# bottom, middle and top, and the hours at round steps from zero
		ticks = List.join([
			List.map(page_ticks(model, g), |t| { v: t.q, y: g.line_bot - t.q * (g.line_bot - g.line_top), label: t.label }),
			List.map(threshold_ticks(model, g), |t| { v: t.q, y: th_q(g, t.q), label: t.label }),
			hour_ticks(g),
			work_ticks(model, g),
		])
		grid = Chart.tick_texts(measure, ticks, { x: g.plot_l, y: g.line_top, w: g.plot_w, h: g.bars_bot - g.line_top }, 0, card)
		# a sport whose sessions carry no scored load says so in the fitness
		# panel, where its line would be
		# cut to the plot's width with three dots where it runs past it
		unscored = if (g.has_fit and !(g.scored)) [fix(Scene.data(cut_to(measure, unscored_text(g.cur.fam), 12.0, g.plot_w), 12.0, ink_muted), g.plot_l, g.line_top + 6.0, Left, card)] else []
		# a fitness line that carries sessions whose load the engine
		# approximated says how many: after the panel's title, else at
		# the title row's right end, else at the hours title row's right end,
		# the first of them clear of the line's dots. On a window narrower
		# than the smallest, where the line's peak may rise into the fitness
		# title's row, it is cut with three dots to the room after the hours
		# panel's title and sits there, else after the fitness title.
		filled =
			if work or filled_text(model, g.cur) == "" {
				[]
			} else {
				title_end = g.plot_l + measure(fit_title, 13.0, Prose) + 16.0
				hours_end = g.plot_l + measure(hours_title, 13.0, Prose) + 16.0
				narrow = !(Theme.full(win_w))
				ft = if (narrow) cut_to(measure, filled_text(model, g.cur), 11.0, g.plot_l + g.plot_w - hours_end) else filled_text(model, g.cur)
				spots = if (narrow) [{ x: hours_end, y: g.titles.hours + 2.0, align: Left }, { x: title_end, y: g.titles.fit + 2.0, align: Left }] else [{ x: title_end, y: g.titles.fit + 2.0, align: Left }, { x: g.plot_l + g.plot_w, y: g.titles.fit + 2.0, align: Right }, { x: g.plot_l + g.plot_w, y: g.titles.hours + 2.0, align: Right }]
				[Scene.kept(measure, Scene.data(ft, 11.0, ink_faint), spots, prio_note, card)]
			}
		# a seeded start's label (seed_text) belongs to the fitness chart,
		# placed after the filled note, whole on one line: the first of its
		# forms (seed_forms) whose width the plot holds, under the chart,
		# right-aligned to its right end, else at the fitness title row's
		# right end, else after the fitness title where the room after it
		# holds the form, the first clear of the line's dots and the filled
		# note. The form with no subject (seed_bare) stands only after the
		# title. With no form or spot that holds it, it yields whole, never
		# cut; the form board and the weeks tab's load mode say the same start.
		seeded =
			if work or seed_text(model, g.cur) == "" {
				[]
			} else {
				fits = List.keep_if(seed_forms(seed_text(model, g.cur)), |t| measure(t, 11.0, Data) <= g.plot_w)
				match List.first(fits) {
					Ok(st) => {
						title_end = g.plot_l + measure(fit_title, 13.0, Prose) + 16.0
						after = if (measure(st, 11.0, Data) <= g.plot_l + g.plot_w - title_end) [{ x: title_end, y: g.titles.fit + 2.0, align: Left }] else []
						away = if (st == seed_bare) [] else [{ x: g.plot_l + g.plot_w, y: g.line_bot - 1.0, align: Right }, { x: g.plot_l + g.plot_w, y: g.titles.fit + 2.0, align: Right }]
						spots = List.concat(away, after)
						if (List.is_empty(spots)) [] else [Scene.free(measure, Scene.data(st, 11.0, ink_faint), spots, prio_year, card)]
					}

					Err(_) => []
				}
			}
		# a threshold panel with too few months says what it has instead, in
		# the lines its panel holds (note_fit); the room is counted with a
		# hair to spare, so a panel sized to its lines holds them all
		note_room = U64.max(1, F32.floor_to_u64_try((g.th_bot - g.th_top) / 18.0 + 0.01) ?? 1)
		note_cols = F32.floor_to_u64_try(g.plot_w / note_char_w) ?? 40
		note = if (g.ready or work or no_panel(g.cur)) [] else List.map_with_index(panel_note(units, g.cur, why_parts(model, g.cur.fam), note_cols, note_room), |l, k| fix(Scene.data(l, 12.0, ink_muted), g.plot_l, g.th_top + 18.0 * U64.to_f32(k), Left, card))
		# the labelled points (milestones), once the sweep settles, each
		# naming the tests marked at its point (tested), and offered the
		# room the threshold's line leaves past its run (run_spots)
		stated = List.map(milestones(measure, units, g), |s| tested(model, g, s))
		milestone_texts = if (p_done(g)) Chart.value_texts_with(measure, stated, |s| run_spots(g, s.at), List.concat(spine_segs(g), step_segs(g)), prio_milestone, chart) else []
		# A threshold whose last months went unmeasured: the panel's title row
		# says after the title since when and what would measure it again, and
		# the carried value names the month it was measured in, over or under
		# the carry and clear of a dot on it, or a row further out: at the
		# carry's end, at its start, at its middle, or ending short of the last
		# measured dot. In a panel with no room for it the value yields, and the
		# note still names the month. A note wider than the room to the plot's
		# right edge is cut after its last word that fits (cut_to).
		stale_x = g.plot_l + measure(strip_title(units, g.cur), 13.0, Prose) + 16.0
		stale =
			match stale_of(g) {
				Ok(st) if p_done(g) => {
					end = List.fold(List.map_with_index(g.months, |_m, i| xf(g, i)), st.x, |a, x| F32.max(a, x))
					gap = Theme.label_gap
					r = Marks.dot_r(Mid) + gap
					# a Narrow view's title row has no room for the note: the value's
					# own label says since when
					stale_line = if (Theme.narrow(win_w)) [] else [fix(Scene.data(cut_to(measure, stale_note(sp.fam, sp.kind, st.month), 11.0, g.plot_r + 4.0 - stale_x), 11.0, ink_faint), stale_x, g.titles.th + 2.0, Left, card)]
					List.concat(
						stale_line,
						[
							Scene.free(
								measure,
								Chart.value_item(stale_text(units, sp.kind, sp.fam, st)),
								List.join(List.map([st.y - r - Theme.value_size, st.y + r, st.y - r - 2.0 * Theme.value_size - 2.0, st.y + r + Theme.value_size + 2.0], |y| [{ x: end, y, align: Right }, { x: st.x + r, y, align: Left }, { x: (st.x + end) / 2.0, y, align: Center }, { x: st.x - r, y, align: Right }])),
								prio_milestone,
								chart,
							),
						],
					)
				}
				_ => []
			}
		tests = List.map(
			List.keep_if(test_marks(model, g), |t| !(p_done(g) and List.any(stated, |s| Chart.same_pt(s.at, { x: t.x, y: t.y })))),
			|t| {
				under = { x: t.x, y: t.y + 10.0, align: Center }
				over = { x: t.x, y: t.y - 20.0, align: Center }
				right = { x: t.x + 10.0, y: t.y - 6.5, align: Left }
				left = { x: t.x - 10.0, y: t.y - 6.5, align: Right }
				# a test's name stays whatever it meets; a told effort's two
				# marks can stand a month or none apart, so each name is left
				# out where no spot is clear, its dot still drawn
				place = if (told_mark(t.kind)) Scene.free else Scene.kept
				place(measure, Scene.data(mark_words(t.kind), 11.0, Theme.highlight_c), [under, over, right, left], prio_note, chart)
			},
		)
		# a history under eight months names every month on the year row, the
		# running one "so far"; a longer one names its years
		years = if (g.n < 8) month_texts(g, measure, card) else List.keep_oks(
			year_spans(g),
			|y|
				if y.named {
					Ok(Scene.free(measure, Scene.data(y.year, 10.0, Color.with_alpha(ink_muted, Theme.a_year)), [{ x: (y.x0 + y.x1) / 2.0, y: g.bars_bot + 6.0, align: Center }], prio_year, card))
				} else {
					Err(Unnamed)
				},
		)
		# the strip's legend (legend_placed): each entry's name, count and
		# share, a compact entry's without its share, fixed text in the
		# strip's card
		legend_texts = legend_texts_of(model, g, measure)
		# the race times page writes its table where the panels stand
		if CareerRaces.is_races(g.cur.kind) {
			inner = Marks.room(card)
			races = CareerRaces.texts(measure, { units, bests: model.career.races, word, narrow: Theme.narrow(win_w), agent: Chrome.answers(model), x0: g.plot_l, x1: g.plot_r, top: inner.y, bot: inner.y + inner.h }, card)
			List.join([card_texts, races, legend_texts])
		} else {
			List.join([card_texts, titles, no_share, grid, unscored, filled, seeded, note, milestone_texts, stale, tests, years, legend_texts])
		}
	}

	# what the chart's labels keep off: the chrome, every shape the view
	# draws (marks) but the cards its labels are written inside, the
	# composition strip's whole length, the fitness line and the
	# threshold's step line
	obstacles : Ui.Model, Scene.Measure -> Labels.Obstacles
	obstacles = |model, measure| {
		inside = List.keep_if(boxes(model), |b| !(Str.contains(b.key, " tile")))
		obs = List.concat(Chrome.boxes(model, measure), List.keep_oks(marks(model, measure), |m| if (List.any(inside, |b| Labels.same(b.box, m.box))) Err(Card) else Ok(m.box)))
		g = geom(model)
		if g.n < 2 {
			{ boxes: obs, segs: [] }
		} else {
			{ boxes: List.append(obs, { x: g.plot_l, y: comp_y(model), w: g.plot_w, h: 12.0 }), segs: List.concat(spine_segs(g), step_segs(g)) }
		}
	}

	# the shapes no text may cover but its own: the pills and the XP rail,
	# the kind chips, the level and streak chips, the tiles and the cards,
	# and with a history the fitness peak and latest dots, the threshold's
	# best and test dots, the hours bars, the strip's segments and its
	# legend's swatches
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model0, measure| {
		model = laid(model0)
		dot = |key, x, y, r| { key, box: { x: x - r, y: y - r, w: 2.0 * r, h: 2.0 * r } }
		chips = Segmented.marks((kind_chips(model)).control)
		shown = sheet(model, measure)
		sheet_marks = List.concat(if (shown.level) [{ key: "the level chip", box: CareerTiles.level_box(sheet_end(model)) }] else [], if (shown.streak) [{ key: "the streak chip", box: CareerTiles.streak_box(sheet_end(model)) }] else [])
		shapes = List.join([Chrome.marks(model), chips, sheet_marks, boxes(model)])
		g = geom(model)
		if g.n < 2 {
			shapes
		} else {
			fit_dots = if (p_done(g)) List.map(milestones(measure, model.units, g), |st| { key: "the dot of '${st.text}'", box: Chart.dot_box(st) }) else []
			bd = best_dots(g)
			bests = List.concat(
				List.map(if (p_done(g) and ends_fit(measure, model.units, g)) List.drop_last(bd, 1) else bd, |d| dot("the new best threshold dot of month ${U64.to_str(d.i + 1)}", d.x, d.y, Marks.dot_r(Data))),
				List.map(resume_dots(g), |p| dot("the resumed threshold dot at ${F32.to_str(p.x)}", p.x, p.y, Marks.dot_r(Data))),
			)
			tests = List.map(test_marks(model, g), |t| dot("the ${mark_words(t.kind)} dot", t.x, t.y, Marks.dot_r(Data)))
			bars = if (CareerRaces.is_races(g.cur.kind)) [] else List.map(hour_bars(g), |b| { key: "the hours bar for ${b.month}", box: b.box })
			cy = comp_y(model)
			segments = List.keep_oks(strip(model, g), |s| if (s.seg > 1.0) Ok({ key: "the ${segment_name(s.sport)} strip segment", box: { x: s.x0, y: cy, w: (s.seg - 1.5).max(1.0), h: 12.0 } }) else Err(Undrawn))
			swatches = List.map(legend_placed(model, g, measure), |p| { key: "the ${segment_name(p.sport)} legend swatch", box: p.swatch })
			List.join([shapes, fit_dots, bests, tests, bars, segments, swatches])
		}
	}

	# how far a bar whose left edge is bx has risen: whole once the sweep
	# settles, rising from the moment the head reaches it before then
	bar_rise : Geom, F32 -> F32
	bar_rise = |g, bx| if (g.p >= 1.0) (1.0) else if (g.head_x >= bx) ((((g.head_x - bx) / g.plot_w) * 5.0).min(1.0)) else 0.0
}

# the tonnage label's two regimes and the boundary between them: whole kg
# under a tonne, tonnes to one decimal above - the rounding is integer on
# tenths-of-kg, so 1197 kg carries to 1.2t
expect Career.spine_label(Metric, 11970, "tonnage", "WeightTraining") == "1.2t"
expect Career.spine_label(Metric, 8500, "tonnage", "WeightTraining") == "850kg"

# a month-close value read from the database labels as the threshold it is:
# a swimming threshold of 0.88 m/s is 1:54/100m and 0.742 m/s is 2:15, and
# two months a few seconds per 100 m apart label apart; power keeps its watts
expect {
	swim = |mps| Career.spine_label(Metric, Db.spine_value("pace", mps), "pace", "Swim")
	swim(0.88) == "1:54" and swim(0.742) == "2:15" and swim(0.819) != swim(0.848) and Career.spine_label(Metric, Db.spine_value("power", 243.4), "power", "Ride") == "243W"
}

# members of one family merge and the segment carries the family head, so a
# gravel ride and a road ride are one Ride rather than two neighbours wearing
# the same colour
expect {
	got = Career.fold_families([
		{ sport: "Ride", sessions: 485, hours10: 0, dist_m: 0.0 },
		{ sport: "Rowing", sessions: 208, hours10: 0, dist_m: 0.0 },
		{ sport: "Workout", sessions: 52, hours10: 0, dist_m: 0.0 },
		{ sport: "GravelRide", sessions: 11, hours10: 0, dist_m: 0.0 },
		{ sport: "WeightTraining", sessions: 5, hours10: 0, dist_m: 0.0 },
	])
	got
		== [
			{ sport: "Ride", sessions: 496 },
			{ sport: "Rowing", sessions: 208 },
			{ sport: "WeightTraining", sessions: 57 },
		]
}

# widest-first is ENFORCED by the sort, not inherited from the input order: a
# family split across two members can total more than one that sat between
# them, and must still be drawn first. Rowing's 250 + 80 beats Ride's 300 + 5
# even though Ride's largest member came first.
expect {
	got = Career.fold_families([
		{ sport: "Ride", sessions: 300, hours10: 0, dist_m: 0.0 },
		{ sport: "Rowing", sessions: 250, hours10: 0, dist_m: 0.0 },
		{ sport: "VirtualRow", sessions: 80, hours10: 0, dist_m: 0.0 },
		{ sport: "GravelRide", sessions: 5, hours10: 0, dist_m: 0.0 },
	])
	got == [{ sport: "Rowing", sessions: 330 }, { sport: "Ride", sessions: 305 }]
}

# a sport with no family row stands alone rather than joining anything
expect Career.fold_families([{ sport: "Yoga", sessions: 3, hours10: 0, dist_m: 0.0 }]) == [{ sport: "Yoga", sessions: 3 }]

# F past the last family wraps to the first, and the focus row reads the
# same family the screen draws at every index
expect {
	two = [{ fam: "Ride", kind: "", rows: [] }, { fam: "Rowing", kind: "", rows: [] }]
	Career.spine_at(two, 0).fam == "Ride" and Career.spine_at(two, 1).fam == "Rowing" and Career.spine_at(two, 2).fam == "Ride" and Career.spine_at(two, 7).fam == "Rowing" and Career.spine_at([], 3).fam == ""
}

# a share is written in whole percents, rounded half up, beside its count
# of sessions, and a sport's sliver of two sessions in 514 still reads as a
# share
expect Career.share_text(223, 514) == "43%" and Career.share_text(2, 514) == "under 1%" and Career.share_text(1, 3) == "33%" and Career.share_text(1, 2) == "50%" and Career.share_text(0, 5) == "0%" and Career.share_text(3, 0) == "0%" and Career.count_text(104) == "104 sessions" and Career.count_text(1) == "1 session"

# The legend takes the width's most columns that its widest entry's budget
# fits, and runs down them: five sports in one row of five across a Full
# view's room, in three rows of two when two is the most, and in one
# column of five when one is; seven sports that would run past
# legend_rows_most rows in one column take a second where it fits, and
# stay in one where it does not; no sport makes no row.
expect {
	es = Career.entries_of([{ sport: "Rowing", sessions: 223 }, { sport: "Ride", sessions: 165 }, { sport: "WeightTraining", sessions: 100 }, { sport: "Run", sessions: 24 }, { sport: "Elliptical", sessions: 2 }])
	seven = Career.entries_of(List.map(["Ride", "Run", "Rowing", "Swim", "Walk", "WeightTraining", "Crossfit"], |s| { sport: s, sessions: 120 }))
	full = Career.grid_of(es, Career.legend_x1(980.0) - Career.legend_x0, Career.legend_cols_most(980.0))
	half = Career.grid_of(es, 844.0, 2)
	tight = Career.grid_of(es, 296.0, 1)
	long = Career.grid_of(seven, 296.0, 1)
	longer = Career.grid_of(seven, 200.0, 1)
	List.map(es, |e| "${e.name} ${e.count} ${e.share}") == ["rowing 223 sessions 43%", "cycling 165 sessions 32%", "strength 100 sessions 19%", "running 24 sessions 5%", "elliptical 2 sessions under 1%"]
		and full.cols == 3 and full.rows == 2
		and half.cols == 2 and half.rows == 3
		and tight.cols == 1 and tight.rows == 5
		and long.cols == 1 and long.rows == 7
		and longer.cols == 1 and longer.rows == 7
		and (Career.grid_of([], 844.0, 5)).rows == 0
		and Career.legend_cols_most(980.0) == 5 and Career.legend_cols_most(700.0) == 2 and Career.legend_cols_most(420.0) == 1
}

# A compact legend keeps every sport whose entries fit its rows: five
# sports beside the coach panel's narrowest share flow into two rows
# whole, while seven fold their smallest into one `other` after the
# leading ones that fit; a window tall enough for the list folds none.
expect {
	five = [{ sport: "Rowing", sessions: 223 }, { sport: "Ride", sessions: 165 }, { sport: "WeightTraining", sessions: 100 }, { sport: "Run", sessions: 24 }, { sport: "Elliptical", sessions: 2 }]
	seven = List.map(["Ride", "Run", "Rowing", "Swim", "Walk", "WeightTraining", "Crossfit"], |s| { sport: s, sessions: 120 })
	folded = Career.shown_of(seven, 432.0, Bool.True)
	Career.compact_rows(Career.shown_of(five, 432.0, Bool.True), 432.0) <= Career.compact_rows_most and Career.compact_rows(five, 432.0) == 5
		and List.len(folded) >= 2 and List.fold(folded, 0, |a, s| a + s.sessions) == 840 and (List.last(folded)).map_ok(|s| Str.starts_with(s.sport, "other:")) == Ok(Bool.True) and Career.compact_rows(folded, 432.0) == 2
		and Career.shown_of(seven, 432.0, Bool.False) == seven
}

# two or more families under the strip's minimum share fold into one `other`
# segment at the end, named by the families it holds; the families above # it keep their order
expect {
	got = Career.strip_segments([{ sport: "Ride", sessions: 500 }, { sport: "Rowing", sessions: 213 }, { sport: "WeightTraining", sessions: 70 }, { sport: "Run", sessions: 1 }, { sport: "Swim", sessions: 2 }])
	got == [{ sport: "Ride", sessions: 500 }, { sport: "Rowing", sessions: 213 }, { sport: "WeightTraining", sessions: 70 }, { sport: "other:Run,Swim", sessions: 3 }] and Career.segment_name("other:Run,Swim") == "other (running, swimming)"
}

# a lone small family keeps its own name, and nothing folds when every family
# clears the minimum
expect Career.strip_segments([{ sport: "Ride", sessions: 500 }, { sport: "Run", sessions: 1 }]) == [{ sport: "Ride", sessions: 500 }, { sport: "Run", sessions: 1 }]
expect Career.strip_segments([{ sport: "Ride", sessions: 60 }, { sport: "Rowing", sessions: 40 }]) == [{ sport: "Ride", sessions: 60 }, { sport: "Rowing", sessions: 40 }]

# every segment is at least strip_min_w wide and the strip still spans its
# whole width; proportional widths pass through when none is that narrow
expect {
	ws = Career.strip_widths([999, 1], 1000.0)
	total = List.fold(ws, 0.0, |a, w| a + w)
	List.len(ws) == 2 and List.all(ws, |w| w >= Career.strip_min_w) and (total - 1000.0).abs() < 0.01
}
expect Career.strip_widths([3, 1], 400.0) == [300.0, 100.0]
expect Career.strip_widths([], 400.0) == []

# a sport is named for what the athlete does, in plain words: the strength
# family as one whichever spelling heads it, a family by its activity, and a
# sport outside every family by its words
expect Career.sport_word("WeightTraining") == "strength" and Career.sport_word("Workout") == "workout" and Career.sport_word("Hike") == "hiking" and Career.sport_word("EBikeRide") == "e-bike ride"
expect Career.sport_word("Ride") == "cycling" and Career.sport_word("StandUpPaddling") == "stand up paddling" and Career.sport_word("other") == "other"

# a family holding two threshold kinds gets one segment per kind, the arc
# on screen chosen, and a click on a segment names its arc; a family with
# one kind, or no family, gets none
expect {
	run_pw = { fam: "Run", kind: "power", rows: [] }
	run_pc = { fam: "Run", kind: "pace", rows: [] }
	ride = { fam: "Ride", kind: "power", rows: [] }
	k = Career.kind_chips_at([ride, run_pw, run_pc], 2, 400.0)
	y = Theme.chip_top + 5.0
	List.map(k.control.segs, |s| s.label) == ["power", "pace"]
		and k.idxs == [1, 2]
		and List.map(List.keep_if(k.control.segs, |s| s.on), |s| s.label) == ["pace"]
		and Career.kind_chip_at(k, 400.0 + Segmented.span(["power"]) + 10.0, y) == Ok(2)
		and Career.kind_chip_at(k, 405.0, y) == Ok(1)
		and Career.kind_chip_at(k, 380.0, y) == Err(None)
		and List.is_empty((Career.kind_chips_at([ride, run_pw, run_pc], 0, 400.0)).control.segs)
		and List.is_empty((Career.kind_chips_at([], 0, 400.0)).control.segs)
}

expect Career.marks_spine({ fam: "Run", month: "2026-11", kind: "ftp20", signal: "power" }, "Run", "power")
expect !(Career.marks_spine({ fam: "Run", month: "2026-11", kind: "5k", signal: "pace" }, "Run", "power")) and !(Career.marks_spine({ fam: "Ride", month: "2026-11", kind: "ftp20", signal: "power" }, "Run", "power"))

# a family with sessions and no threshold is in the cycle, after every
# trend: the trends keep their order and kinds, and each family without one
# comes once, its members merged, widest first by sessions
expect {
	sports = [
		{ sport: "Ride", sessions: 300, hours10: 0, dist_m: 0.0 },
		{ sport: "Run", sessions: 14, hours10: 0, dist_m: 0.0 },
		{ sport: "Yoga", sessions: 18, hours10: 0, dist_m: 0.0 },
		{ sport: "TrailRun", sessions: 6, hours10: 0, dist_m: 0.0 },
		{ sport: "VirtualRide", sessions: 40, hours10: 0, dist_m: 0.0 },
	]
	got = Career.cycle_fams([{ fam: "Ride", kind: "power", months: 30 }], sports, [], [])
	got
		== [
			{ fam: "Ride", kind: "power", months: 30 },
			{ fam: "Run", kind: Career.no_trend, months: 0 },
			{ fam: "Yoga", kind: Career.no_trend, months: 0 },
		]
}

# on a database with no threshold at all every family the athlete trains
# is a page without a trend, widest first; with no sessions there is none;
# a run's race best adds the race times page before them
expect {
	sports = [
		{ sport: "Run", sessions: 20, hours10: 131, dist_m: 69548.0 },
		{ sport: "WeightTraining", sessions: 31, hours10: 0, dist_m: 0.0 },
	]
	Career.cycle_fams([], sports, [], []) == [{ fam: "WeightTraining", kind: Career.no_trend, months: 0 }, { fam: "Run", kind: Career.no_trend, months: 0 }]
		and Career.cycle_fams([], [], [], []) == []
		and Career.cycle_fams([], sports, [], [{ distance: "1k", status: "timed", secs: 390.0, day: "2026-03-02", run_m: 5000.0 }]) == [{ fam: "Run", kind: CareerRaces.kind, months: 0 }, { fam: "WeightTraining", kind: Career.no_trend, months: 0 }, { fam: "Run", kind: Career.no_trend, months: 0 }]
}

# a page names its sport in plain words whether it draws a trend or not
expect {
	Career.page_word({ fam: "HighIntensityIntervalTraining", kind: Career.no_trend, rows: [] }) == "high intensity interval training"
		and Career.page_word({ fam: "StandUpPaddling", kind: "power", rows: [] }) == "stand up paddling"
}

# a series that never moved gets an axis a fifth of its value wide, centred
# on it, whose middle mark is the value; a series spanning more than that
# keeps its own range
expect {
	flat = Career.axis_of(770, 770)
	flat == { lo: 693, span: 154 }
		and List.map(Career.axis_ticks(Metric, "power", "Ride", flat.lo, flat.span), |t| t.label) == ["69W", "73W", "77W", "80W", "84W"]
		and Career.axis_of(1790, 2710) == { lo: 1790, span: 920 }
		and Career.axis_of(0, 0) == { lo: -5, span: 10 }
}

# no axis repeats a label: a flat or nearly flat series of every kind, in
# the units each family reads in, gets at least two marks and no two alike
expect {
	distinct = |ls| List.len(ls) >= 2 and List.all(ls, |l| List.len(List.keep_if(ls, |m| m == l)) == 1)
	labels = |units, kind, fam, lo_v, hi_v| {
		a = Career.axis_of(lo_v, hi_v)
		List.map(Career.axis_ticks(units, kind, fam, a.lo, a.span), |t| t.label)
	}
	cases = [
		{ units: Metric, kind: "power", fam: "Ride", lo_v: 770, hi_v: 770 },
		{ units: Metric, kind: "power", fam: "Ride", lo_v: 770, hi_v: 773 },
		{ units: Metric, kind: "power", fam: "Rowing", lo_v: 50, hi_v: 50 },
		{ units: Metric, kind: "pace", fam: "Run", lo_v: 3000, hi_v: 3000 },
		{ units: Imperial, kind: "pace", fam: "Run", lo_v: 3000, hi_v: 3002 },
		{ units: Metric, kind: "pace", fam: "Rowing", lo_v: 3500, hi_v: 3500 },
		{ units: Metric, kind: "pace", fam: "Swim", lo_v: 880, hi_v: 880 },
		{ units: Metric, kind: "pace", fam: "Walk", lo_v: 1400, hi_v: 1400 },
		{ units: Metric, kind: "tonnage", fam: "WeightTraining", lo_v: 11970, hi_v: 11970 },
	]
	List.all(cases, |c| distinct(labels(c.units, c.kind, c.fam, c.lo_v, c.hi_v)))
}

# a mark whose label rounds to the one below it carries none
expect List.map(Career.axis_ticks(Metric, "power", "Ride", 770, 4), |t| t.label) == ["77W"]

# a threshold panel with too few months to draw says what it has and what
# would measure one, in the words of its sport, and a sport with no
# threshold says so
expect {
	mo = |m, v| { month: m, load: 100, spine_v: v, fit: 100, partial: Bool.False }
	Career.strip_note(Metric, { fam: "Ride", kind: "power", rows: [mo("2025-05", 770), mo("2025-06", 0)] }, "") == "measured once: 77 W in May 2025 - a threshold needs a power meter on two hard 20-minute efforts"
		and Career.strip_note(Metric, { fam: "Ride", kind: Career.no_trend, rows: [mo("2025-05", 0)] }, "") == "no threshold for rides without power - a power meter on two hard 20-minute efforts sets one"
		and Career.strip_note(Metric, { fam: "Rowing", kind: Career.no_trend, rows: [mo("2025-05", 0)] }, "") == "not measured yet - a threshold pace needs two hard 20-minute rows without stopping"
		and Career.strip_note(Metric, { fam: "WeightTraining", kind: Career.no_trend, rows: [mo("2025-05", 0)] }, "") == "strength has no threshold"
}

# a new best is the first measured month and each that beats every month
# before it: a series that never moved has one, a dip and a climb back to
# the same value add none
expect {
	mo = |v| { month: "2026-01", load: 100, spine_v: v, fit: 100, partial: Bool.False }
	Career.bests_of([mo(0), mo(770), mo(770), mo(0), mo(770)]) == [{ i: 1, v: 770 }]
		and Career.bests_of([mo(1790), mo(1850), mo(1700), mo(1850), mo(2710), mo(2350)]) == [{ i: 0, v: 1790 }, { i: 1, v: 1850 }, { i: 4, v: 2710 }]
		and Career.month_name("2023-04") == "Apr 2023" and Career.fit_word(375) == "38" and Career.fit_word(3) == "0.3" and Career.fit_word(94) == "9.4" and Career.fit_word(95) == "10"
}

# a threshold panel draws its line from its second measured month, a
# tonnage panel from its third, and the withheld tonnage page says how many
# it has
expect Career.spine_need("power") == 2 and Career.spine_need("pace") == 2 and Career.spine_need("tonnage") == 3 and Career.spine_need(Career.no_trend) == 0
expect Career.withheld_note(2) == "tonnage: 2 of 3 months measured - the line draws at 3"

# the fitness axis runs from zero to the highest month rounded up to a
# multiple of four, so its quarter marks are whole and distinct, and it
# never spans less than four
expect {
	labels = |span| List.map(Career.axis_ticks(Metric, Career.fitness_kind, "Ride", 0, span), |t| t.label)
	Career.fit_span_of(623) == 640 and labels(640) == ["0", "16", "32", "48", "64"]
		and Career.fit_span_of(0) == 40 and labels(Career.fit_span_of(3)) == ["0", "1", "2", "3", "4"]
}
# a threshold month with no measured neighbour draws as a level tick, not a
# dot, so a dot on the threshold panel always marks a new best; a run of
# months draws as its own steps
expect {
	one = Career.tick_of(5.0, [{ x: 100.0, y: 40.0 }])
	two = [{ x: 100.0, y: 40.0 }, { x: 120.0, y: 40.0 }, { x: 120.0, y: 30.0 }]
	one == [{ x: 95.0, y: 40.0 }, { x: 105.0, y: 40.0 }] and Career.tick_of(5.0, two) == two
}

# a sport whose sessions carry no scored load states no fitness, never a
# 0, and the panel says what would score it; any fitness above zero, a
# few rows scored by heart rate included, is one
expect {
	Career.scored_fit(3) and !(Career.scored_fit(0)) and Career.scored_fit(5)
		and Str.contains(Career.unscored_text("WeightTraining"), "rate lifting sessions") and Str.contains(Career.unscored_text("Run"), "heart rate strap")
}

# a watts threshold axis stands on round steps chosen by its range, 10, 20,
# 25 or 50 W, cut into at most three intervals that enclose the data; a
# flat series keeps its padding, widened out to the step
expect {
	labels = |ax| List.map(Career.th_marks(Metric, "power", "Ride", ax), |t| t.label)
	Career.th_axis("power", 2047, 2545) == { lo: 2000, span: 600, step: 200 }
		and labels(Career.th_axis("power", 2047, 2545)) == ["200W", "220W", "240W", "260W"]
		and labels(Career.th_axis("power", 2000, 2700)) == ["200W", "225W", "250W", "275W"]
		and labels(Career.th_axis("power", 1790, 2710)) == ["150W", "200W", "250W", "300W"]
		and labels(Career.th_axis("power", 770, 770)) == ["60W", "70W", "80W", "90W"]
		and labels(Career.th_axis("power", 50, 50)) == ["0W", "10W"]
}

# every watts axis, flat or wide, holds its data inside two to four
# distinct marks, each a whole multiple of its step, and a range too wide
# for 50 W steps counts the same digits a decade up; a tonnage axis keeps its
# padded scale, marked at its bottom, middle and top
expect {
	pairs = [{ lo: 770, hi: 770 }, { lo: 770, hi: 773 }, { lo: 580, hi: 1560 }, { lo: 2047, hi: 2545 }, { lo: 1790, hi: 2710 }, { lo: 2400, hi: 2480 }, { lo: 1500, hi: 3900 }, { lo: 900, hi: 1300 }, { lo: 3000, hi: 3000 }, { lo: 50, hi: 50 }]
	ok = |fmin, fmax| {
		ax = Career.th_axis("power", fmin, fmax)
		ls = List.map(Career.th_marks(Metric, "power", "Ride", ax), |t| t.label)
		n = ax.span // ax.step
		List.contains(Career.watt_steps, ax.step)
			and ax.lo % ax.step == 0 and ax.span % ax.step == 0 and n >= 1 and n <= 3
			and ax.lo <= fmin and ax.lo + ax.span >= fmax
			and List.len(ls) == (I64.to_u64_try(n + 1) ?? 0)
			and List.all(ls, |l| List.len(List.keep_if(ls, |m| m == l)) == 1 and (Str.ends_with(l, "0W") or Str.ends_with(l, "5W")))
	}
	tons = Career.th_axis("tonnage", 3000, 3100)
	flat = Career.axis_of(3000, 3100)
	List.all(pairs, |p| ok(p.lo, p.hi)) and (Career.th_axis("power", 1500, 3900)).step == 1000 and tons == { lo: flat.lo, span: flat.span, step: 0 } and Career.th_qs(tons) == Career.strip_qs
}

# A pace threshold axis marks round paces one step apart, evenly up the
# panel, the fastest at the top, as many as the panel's height holds. On
# the threshold panel of the smallest layout, 600 high, three that fit
# the months: a rower from 3:15 to 2:20 per 500 m reads 2:15 to 3:15 by
# half minutes, a runner from 5:02 to 4:06 per km 4:00 to 5:00 by half
# minutes, a runner from 4:40 to 4:23 per km 4:20 to 4:40 by ten
# seconds, a swimmer from 1:21 to 1:16 per 100 m 1:15 to 1:25 by five. A
# panel 200 high holds four, and the rower reads 2:00 to 3:30 by half
# minutes.
expect {
	rows = Career.panels_of(980.0, 600.0, Career.comp_h_of(1, Career.legend_pitch), Bool.True, 1, Bool.False)
	short = Career.th_reach(rows.p2b - rows.p2t)
	# the fixtures name speeds in whole millimetres per second
	mm = |x| Db.spine_value("pace", I64.to_f64(x) / 1000.0)
	labels = |m, fmin, fmax, h| List.map(Career.pace_marks(Career.pace_axis_of(m, mm(fmin), mm(fmax), h)), |t| t.label)
	labels(500.0, 2564, 3571, short) == ["3:15", "2:45", "2:15"]
		and labels(1000.0, 3311, 4065, short) == ["5:00", "4:30", "4:00"]
		and labels(1000.0, 3572, 3800, short) == ["4:40", "4:30", "4:20"]
		and labels(100.0, 1235, 1320, short) == ["1:25", "1:20", "1:15"]
		and labels(500.0, 2564, 3571, 200.0) == ["3:30", "3:00", "2:30", "2:00"]
		and labels(Career.pace_m_of(Metric, "pace", "Rowing"), 2564, 3571, short) == labels(500.0, 2564, 3571, short)
		and Career.pace_m_of(Metric, "power", "Ride") == 0.0
		and List.is_empty(Career.pace_marks(Career.pace_axis_of(0.0, mm(2564), mm(3571), short)))
}

# every pace threshold axis, flat or wide, in every family's distance, on
# a panel of any height: as many distinct marks as the height holds, three
# on the threshold panel of the smallest layout, evenly spaced from the
# panel's foot to its head, the fastest on top. The best month stands a
# twentieth of the scale or more under the top mark, so it and the carry
# after it never ride the top rule, and the slowest month no more than a
# twentieth past the bottom mark.
expect {
	rows = Career.panels_of(980.0, 600.0, Career.comp_h_of(1, Career.legend_pitch), Bool.True, 1, Bool.False)
	short = Career.th_reach(rows.p2b - rows.p2t)
	cases = [{ m: 500.0, lo: 2564, hi: 3571 }, { m: 500.0, lo: 3546, hi: 3571 }, { m: 500.0, lo: 3500, hi: 3500 }, { m: 1000.0, lo: 3311, hi: 4065 }, { m: 1000.0, lo: 3000, hi: 3000 }, { m: 1609.344, lo: 2500, hi: 3200 }, { m: 100.0, lo: 1149, hi: 1408 }, { m: 100.0, lo: 880, hi: 881 }, { m: 1000.0, lo: 2200, hi: 4500 }]
	mm = |x| Db.spine_value("pace", I64.to_f64(x) / 1000.0)
	ok = |c, h| {
		ax = Career.pace_axis_of(c.m, mm(c.lo), mm(c.hi), h)
		ts = Career.pace_marks(ax)
		qs = List.map(ts, |t| t.q)
		n = List.len(ts)
		gaps = List.map2(List.drop_first(qs, 1), List.drop_last(qs, 1), |a, b| a - b)
		first_gap = (List.first(gaps)) ?? 0.0
		q = |v| Career.pace_q(ax, Career.spine_secs(mm(v), c.m))
		n >= 3 and n <= Chart.pace_most(h)
			and List.all(ts, |t| List.count_if(ts, |o| o.label == t.label) == 1)
			and ((List.first(qs)) ?? 1.0).abs() < 0.001 and (((List.last(qs)) ?? 0.0) - 1.0).abs() < 0.001
			and List.all(gaps, |gp| (gp - first_gap).abs() < 0.001)
			and q(c.hi) <= 0.951 and q(c.lo) >= -0.051
	}
	List.all(cases, |c| ok(c, short) and ok(c, 200.0) and ok(c, 400.0))
		and List.all(cases, |c| List.len(Career.pace_marks(Career.pace_axis_of(c.m, mm(c.lo), mm(c.hi), short))) == 3)
}

# the hours axis stands on round steps from a zero baseline, at most three
# of them, each mark carrying its unit: 23 hours reads 0 to 30 h by tens,
# 10 hours 0 to 10 h by fives, 2 hours 0 to 2 h by ones
expect {
	labels = |secs| List.map(Career.hour_ticks_of(Career.hours_axis(secs), 100.0, 190.0), |t| t.label)
	ys = List.map(Career.hour_ticks_of(Career.hours_axis(23 * 3600), 100.0, 190.0), |t| t.y)
	Career.hours_axis(23 * 3600) == { top: 30, step: 10 }
		and labels(23 * 3600) == ["0 h", "10 h", "20 h", "30 h"]
		and labels(10 * 3600) == ["0 h", "5 h", "10 h"]
		and labels(9 * 3600 + 1200) == ["0 h", "5 h", "10 h"]
		and labels(2 * 3600) == ["0 h", "1 h", "2 h"]
		and labels(0) == ["0 h", "1 h"]
		and labels(470 * 3600) == ["0 h", "200 h", "400 h", "600 h"]
		and List.len(ys) == 4 and List.all(List.map2(ys, [190.0, 160.0, 130.0, 100.0], |a, b| (a - b).abs() < 0.01), |t| t)
}

# a threshold pace reads with its unit spaced after it, in a sentence and
# in the panel's title
expect Career.thr_words(Metric, Db.spine_value("pace", 3.571), "pace", "Rowing") == "2:20 /500m" and Career.strip_title(Metric, { fam: "Rowing", kind: "pace", rows: [] }) == "threshold pace /500m - rowing" and Career.thr_words(Imperial, Db.spine_value("pace", 3.0), "pace", "Run") == "8:56 /mi"

# walking, hiking and yoga have no threshold to test for: their pages say
# so in the threshold panel, with no effort suggested, while the tested
# pace families still say what would measure one
expect {
	mo = |m| { month: m, load: 100, spine_v: 0, fit: 100, partial: Bool.False }
	page = |fam| { fam, kind: Career.no_trend, rows: [mo("2025-05")] }
	Career.strip_note(Metric, page("Walk"), "") == "walking has no threshold"
		and Career.strip_note(Metric, page("Yoga"), "") == "yoga has no threshold"
		and Career.strip_title(Metric, page("Walk")) == "threshold - walking"
		and Career.strip_note(Metric, page("Swim"), "") == "no threshold pace: unrated swims without heart rate go unscored - ${Sports.css_how}"
		and Career.strip_note(Metric, page("Run"), "") == "not measured yet - a threshold pace needs two hard 20-minute runs without stopping"
		and !(List.contains(Career.tested_pace_families, "Walk")) and List.len(Career.tested_pace_families) == 3
}

# a page whose sport the engine gave a reason for says that reason and what
# sets a threshold, never the rule's guess: rides with power and no hard
# 20 minutes are not rides without power
expect {
	mo = |m, v| { month: m, load: 100, spine_v: v, fit: 100, partial: Bool.False }
	why = "best 20 minutes 96 W, with 0:00 above zone 3 at most; an FTP needs 5:00 there in one of them; one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride mark <id> ftp20`"
	Career.strip_note(Metric, { fam: "Ride", kind: Career.no_trend, rows: [mo("2025-05", 0)] }, why) == "not set - ${why}"
		and Career.strip_note(Metric, { fam: "Rowing", kind: Career.no_trend, rows: [mo("2025-05", 0)] }, "2 rowing sessions in 60 days, none with a distance stream recorded where its pace counts") == "not set - 2 rowing sessions in 60 days, none with a distance stream recorded where its pace counts"
		and Career.strip_note(Metric, { fam: "Ride", kind: "power", rows: [mo("2025-05", 770), mo("2025-06", 0)] }, why) == "measured once: 77 W in May 2025 - a threshold needs a power meter on two hard 20-minute efforts"
}

# A threshold note longer than its panel drops its last clauses whole, so
# the command it names is never cut; a first clause too long for the panel
# gives way to a shorter whole form, the swim's way to a CSS in its short
# words first; no form ends in three dots.
expect {
	why = "no swimming session in 60 days holds a 400 m effort between rests that ended above zone 3; a marked css test sets one: stride mark <id> css; until one is set, a session scores from its heart rate or a rating: stride rate <id> <1-10>"
	fit = Career.note_fit("not set - ${why}", 60, 3)
	all = Str.join_with(fit, " ")
	swim = Career.note_fit("not measured yet - ${Sports.css_how}", 40, 2)
	List.len(fit) <= 3 and Str.contains(all, "stride mark <id> css") and !(Str.contains(all, "...")) and !(Str.contains(all, "stride rate"))
		and Career.note_fit("short; note", 60, 3) == ["short; note"]
		and swim == ["not measured yet - a CSS test sets one"]
		and Career.note_fit("not measured yet - ${Sports.css_how}", 20, 1) == ["not measured yet"]
		and !(Str.contains(Str.join_with(Career.note_fit("one clause far too long to fit two narrow lines at all", 12, 2), " "), "..."))
		and Str.join_with(Career.note_fit("one clause far too long to fit two narrow lines at all", 12, 2), " ") == "one clause far too long to fit two narrow lines at all"
}

# A threshold note too long for its panel keeps what sets the threshold
# whole before the reason: the reason's leading clauses stay as far as the
# room holds them beside it, and none when it alone fills the room; with no
# step given, the reason keeps its first clause.
expect {
	reason = "no swimming session in 60 days holds a 400 m effort between rests that ended above zone 3; a threshold pace needs two such swims"
	next = "a marked css test sets one: stride mark <id> css"
	all = |ls| Str.join_with(ls, " ")
	two = Career.reason_fit(Career.not_set, reason, next, 60, 2)
	three = Career.reason_fit(Career.not_set, reason, next, 60, 3)
	List.len(two) <= 2 and all(two) == "not set - a marked css test sets one: stride mark <id> css"
		and List.len(three) <= 3 and Str.ends_with(all(three), "stride mark <id> css") and Str.contains(all(three), "no swimming session")
		and all(Career.reason_fit(Career.not_set, reason, "", 60, 2)) == "not set - no swimming session in 60 days holds a 400 m effort between rests that ended above zone 3"
		and all(Career.panel_note(Metric, { fam: "Ride", kind: Career.no_trend, rows: [{ month: "2025-05", load: 100, spine_v: 0, fit: 100, partial: Bool.False }] }, { why: reason, next }, 60, 2)) == "not set - a marked css test sets one: stride mark <id> css"
}

# sports with no colour of their own fold into one segment with one key
# item naming them, never several grey segments that read as one
expect {
	got = Career.strip_segments([{ sport: "Ride", sessions: 500 }, { sport: "Soccer", sessions: 20 }, { sport: "Sail", sessions: 15 }, { sport: "AlpineSki", sessions: 8 }])
	names = List.map(Career.entries_of(got), |e| e.name)
	List.len(got) == 2
		and (List.last(got)).map_ok(|s| s.sessions) == Ok(43)
		and (List.last(names)).map_ok(|n| Str.starts_with(n, "other (") and Str.contains(n, "soccer")) == Ok(Bool.True)
		and Career.strip_segments([{ sport: "Ride", sessions: 500 }, { sport: "Soccer", sessions: 20 }]) == [{ sport: "Ride", sessions: 500 }, { sport: "Soccer", sessions: 20 }]
}

# Every pace threshold the career page prints reads as the terminal prints
# it for the same stored speed (core Units.sport_pace), through the spine's
# own storage (Db.spine_value): 2:00 to 20:00 a kilometre and a mile, 1:00
# to 4:00 per 100 m and 1:20 to 3:30 per 500 m, every twentieth of a second
expect {
	sweep = |from_s, to_s| List.map_with_index(List.repeat({}, I64.to_u64_wrap((to_s - from_s) * 20 + 1)), |_u, i| I64.to_f64(from_s) + U64.to_f64(i) / 20.0)
	agree = |units, fam, secs| {
		speed = (Units.pace_basis(units, fam)).m / secs
		Career.spine_label(units, Db.spine_value("pace", speed), "pace", fam) == Units.sport_pace(units, fam, speed)
	}
	List.all(sweep(120, 1200), |s| agree(Metric, "Run", s))
		and List.all(sweep(120, 1200), |s| agree(Imperial, "Run", s))
		and List.all(sweep(60, 240), |s| agree(Metric, "Swim", s))
		and List.all(sweep(80, 210), |s| agree(Imperial, "Rowing", s))
}
