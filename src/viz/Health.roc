import rr.Color
import rr.Draw
import core.Fmt
import Chrome
import Db
import Labels
import Marks
import Scene
import Scroll
import Theme
import Ui
import Wrap

Health :: [].{
	# The health tab (view 14): what stride knows about the athlete's data,
	# why a number is missing and what easy training is building, every word
	# and number of it `stride doctor --json`'s own (Db.load_health!). Five
	# tiles give an area's verdict and summary each (DATA, SCORING,
	# THRESHOLDS, ZONES, SYNC), the data areas with what they found; under
	# them the "thresholds, by sport" card gives each threshold, or why it is
	# missing and what sets it, and the "what your easy training shows" card
	# gives the work share, the efficiency trend, durability and the zone
	# check (markers). A window too narrow for five tiles side by side has
	# one list instead: each area's tile as a row, then both cards, each box
	# its own (docs/viz.md, "Boxes"). Each list scrolls a block at a time.

	view : U8
	view = 14

	title_text : Str
	title_text = "health - what stride knows about your data, and what it can't tell yet"

	hint_text : Str
	hint_text = "wheel or up/down scroll   TAB ${Chrome.tab_word(14)}   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	# the areas the cards show, in the order they stand
	card_areas : List(Str)
	card_areas = ["DATA", "SCORING", "THRESHOLDS", "ZONES", "SYNC"]

	# a verdict in words, and the colour its dot and words wear; a verdict
	# doctor did not give, an area its answer lacks among them, is not
	# reported, in the faint ink
	verdict_word : Str -> Str
	verdict_word = |v| if (v == "sound") "sound" else if (v == "check") "worth checking" else if (v == "problem") "needs fixing" else not_reported

	verdict_c : Str -> Color.Rgba
	verdict_c = |v| if (v == "sound") Theme.tsb_c else if (v == "check") Theme.gold_c else if (v == "problem") Theme.alarm_c else Theme.ink_faint

	not_reported : Str
	not_reported = "not reported"

	area_of : Db.Doctor, Str -> Db.HealthArea
	area_of = |d, name| (List.first(List.keep_if(d.areas, |a| a.area == name))) ?? { area: name, state: not_reported, summary: "doctor did not report this area", items: [] }

	# ── geometry ───────────────────────────────────────────────────────────
	gap : F32
	gap = Theme.card_gap

	pad : F32
	pad = Theme.card_pad

	# A Full view (Theme.width) stands the five cards side by side and the
	# two lists beside each other; a narrower one has the one list
	content_w : F32 -> F32
	content_w = |win_w| Theme.right_edge(win_w) - Theme.edge_l

	wide : F32 -> Bool
	wide = |win_w| Theme.full(win_w)

	title_size : F32
	title_size = 15.0

	# the cards start under the view's title row (Chrome.title_row)
	cards_top : Scene.Measure, F32 -> F32
	cards_top = |measure, win_w| Theme.body_top + (Chrome.title_row(measure, win_w, title_text, [])).drop

	# a line wrapped between words to a width (Wrap.to_room), the age
	# formula's words ("208 - 0.7 x your age of 40 = 180 bpm") kept on one
	# line where a line holds them
	wrap_to : Scene.Measure, Str, F32, Scene.Face, F32 -> List(Str)
	wrap_to = |measure, s, size, face, room| {
		ps = Wrap.phrases(s)
		start = List.find_first_index(ps, |p| Str.starts_with(p, "208"))
		ends = |i| List.find_first_index(List.drop_first(ps, i), |p| Str.contains(p, "bpm"))
		match start {
			Ok(i) if measure(s, size, face) > room =>
				match ends(i) {
					Ok(n) => {
						formula = Str.join_with(List.sublist(ps, { start: i, len: n + 1 }), " ")
						if (measure(formula, size, face) <= room) Wrap.wrap_phrases(measure, List.join([List.take_first(ps, i), [formula], List.drop_first(ps, i + n + 1)]), size, face, room)
						else Wrap.to_room(measure, s, size, face, room)
					}
					Err(_) => Wrap.to_room(measure, s, size, face, room)
				}
			_ => Wrap.to_room(measure, s, size, face, room)
		}
	}

	# One text a block writes, placed from the block's top left: its words,
	# size, face and colour.
	Line : { text : Str, size : F32, face : Scene.Face, color : Color.Rgba, x : F32, y : F32 }

	# A block of the view: its lines, its dots (centre and colour, from the
	# block's top left) and its height.
	Block : { lines : List(Line), dots : List({ x : F32, y : F32, color : Color.Rgba }), h : F32 }

	line_pitch : F32
	line_pitch = 15.0

	# the pitch of a wrapped value line
	value_pitch : F32
	value_pitch = 18

	small : F32
	small = 12.0

	value_size : F32
	value_size = 14.0

	label_size : F32
	label_size = 11.0

	# lines of `size` text from `y` down, each `line_pitch` apart
	stacked : List(Str), F32, F32, Color.Rgba, F32 -> List(Line)
	stacked = |strs, x, y, color, size| List.map_with_index(strs, |t, i| { text: t, size, face: Data, color, x, y: y + U64.to_f32(i) * line_pitch })

	# ── the tiles ──────────────────────────────────────────────────────────
	# What a card writes under its verdict: the area's summary, and for the
	# data areas each thing found as its label and value; the unrated
	# sessions, a config that cannot be read and the sessions waiting to be
	# scored again with the step that settles each (stepped), and a run of
	# sessions with no heart rate as its evidence and what fills it.
	# THRESHOLDS and ZONES name theirs in the lists under the cards.
	card_texts : Db.HealthArea -> List(Str)
	card_texts = |a| {
		found = if (a.area == "THRESHOLDS" or a.area == "ZONES") [] else List.map(a.items, |i| if (List.contains(stepped, i.label) and i.next != "") "${i.label}: ${i.value} - ${i.next}" else if (i.label == "heart rate" and i.evidence != "") "${i.evidence} - ${i.next}" else "${i.label}: ${i.value}")
		List.concat([a.summary], found)
	}

	# the labels of the items a card writes with their step
	stepped : List(Str)
	stepped = ["ratings", "config", "scoring"]

	# a card's block `w` wide: the dot and the area's name, the verdict in
	# words, then its texts wrapped
	card_block : Scene.Measure, Db.HealthArea, F32 -> Block
	card_block = |measure, a, w| {
		room = w - 2.0 * pad
		body = List.join(List.map(card_texts(a), |t| wrap_to(measure, t, label_size, Data, room)))
		lines = List.concat(
			[
				{ text: a.area, size: label_size, face: Data, color: Theme.ink_muted, x: pad + 14.0, y: pad },
				{ text: verdict_word(a.state), size: title_size, face: Prose, color: Theme.ink, x: pad, y: pad + 18.0 },
			],
			List.map_with_index(body, |t, i| { text: t, size: label_size, face: Data, color: Theme.ink_muted, x: pad, y: pad + 42.0 + U64.to_f32(i) * 14.0 }),
		)
		{ lines, dots: [{ x: pad + 4.0, y: pad + 6.0, color: verdict_c(a.state) }], h: pad + 42.0 + U64.to_f32(List.len(body)) * 14.0 + pad }
	}

	# a narrow window's area tile, a row: the dot, the area's name and
	# the verdict in its colour in a column at the left, the texts wrapped
	# beside it
	row_label_w : F32
	row_label_w = 118.0

	row_block : Scene.Measure, Db.HealthArea, F32 -> Block
	row_block = |measure, a, w| {
		body = List.join(List.map(card_texts(a), |t| wrap_to(measure, t, label_size, Data, w - row_label_w)))
		lines = List.concat(
			[
				{ text: a.area, size: label_size, face: Data, color: Theme.ink_muted, x: 14.0, y: 0.0 },
				{ text: verdict_word(a.state), size: label_size, face: Data, color: verdict_c(a.state), x: 14.0, y: 15.0 },
			],
			List.map_with_index(body, |t, i| { text: t, size: label_size, face: Data, color: Theme.ink, x: row_label_w, y: U64.to_f32(i) * 14.0 }),
		)
		{ lines, dots: [{ x: 4.0, y: 6.0, color: verdict_c(a.state) }], h: F32.max(28.0, U64.to_f32(List.len(body)) * 14.0) }
	}

	# the five tiles with their boxes, side by side; a narrow window has
	# none, its list leading with the areas as rows (lists)
	cards : Ui.Model, Scene.Measure, Db.Doctor -> List({ key : Str, box : Labels.Rect, block : Block })
	cards = |model, measure, d| {
		ww = model.win.w
		if wide(ww) {
			top = cards_top(measure, ww)
			areas = List.map(card_areas, |n| area_of(d, n))
			cw = (content_w(ww) - 4.0 * gap) / 5.0
			blocks = List.map(areas, |a| card_block(measure, a, cw))
			h = List.fold(blocks, 76.0, |acc, b| F32.max(acc, b.h))
			List.map_with_index(List.map2(areas, blocks, |a, b| { a, b }), |e, i| { key: "the ${e.a.area} tile", box: { x: Theme.edge_l + U64.to_f32(i) * (cw + gap), y: top, w: cw, h }, block: e.b })
		} else {
			[]
		}
	}

	# where the lists start: under the cards, or where they would stand
	lists_top : Ui.Model, Scene.Measure, Db.Doctor -> F32
	lists_top = |model, measure, d| List.fold(cards(model, measure, d), cards_top(measure, model.win.w), |acc, c| F32.max(acc, c.box.y + c.box.h + gap))

	# ── the lists ──────────────────────────────────────────────────────────
	thr_heading : Str
	thr_heading = "thresholds, by sport"

	easy_heading : Str
	easy_heading = "what your easy training shows"

	name_w : F32
	name_w = 96.0

	# a threshold's block: the sport's name in a column at the left, then
	# the threshold or that none is set, by a dot in the colour of whether
	# it stands: set and sound with no reason code, gold with one, which an
	# absent threshold carries, and so do one heart rate judged none of the
	# bests behind (`unjudged`) and one a new test is due for (`test_due`,
	# doctor's answer, the power tab's); the evidence or the reason under it,
	# and what sets or settles it
	thr_block : Scene.Measure, Db.HealthItem, F32 -> Block
	thr_block = |measure, i, w| {
		tx = name_w + 12.0
		room = w - tx
		names = wrap_to(measure, i.label, value_size, Prose, name_w)
		set = Str.is_empty(i.reason_code)
		ev = wrap_to(measure, i.evidence, small, Data, room)
		nx = if (Str.is_empty(i.next)) [] else wrap_to(measure, "next: ${i.next}", small, Data, room)
		below = 22.0
		lines = List.join([
			List.map_with_index(names, |t, k| { text: t, size: value_size, face: Prose, color: Theme.ink_muted, x: 0.0, y: U64.to_f32(k) * 17.0 }),
			[{ text: i.value, size: value_size, face: Data, color: if (set) Theme.ink else Theme.gold_c, x: tx + 14.0, y: 0.0 }],
			stacked(ev, tx, below, Theme.ink_muted, small),
			stacked(nx, tx, below + U64.to_f32(List.len(ev)) * line_pitch, Theme.ink, small),
		])
		h = F32.max(U64.to_f32(List.len(names)) * 17.0, below + U64.to_f32(List.len(ev) + List.len(nx)) * line_pitch)
		{ lines, dots: [{ x: tx + 4.0, y: 7.0, color: if (set) Theme.tsb_c else Theme.gold_c }], h: h + 14.0 }
	}

	# a marker's block: its label, its value in the colour of what it says,
	# and the evidence under it, then what would change it
	marker_block : Scene.Measure, { label : Str, value : Str, color : Color.Rgba, sub : Str, next : Str }, F32 -> Block
	marker_block = |measure, mk, w| {
		sub = wrap_to(measure, mk.sub, small, Data, w)
		nx = if (Str.is_empty(mk.next)) [] else wrap_to(measure, "next: ${mk.next}", small, Data, w)
		# the value wraps at the card's inside edge, as the evidence does
		values = wrap_to(measure, mk.value, value_size, Data, w)
		below = 38.0 + U64.to_f32(U64.max(1, List.len(values)) - 1) * value_pitch
		lines = List.join([
			[{ text: mk.label, size: label_size, face: Data, color: Theme.ink_muted, x: 0.0, y: 0.0 }],
			List.map_with_index(values, |v, i| { text: v, size: value_size, face: Data, color: mk.color, x: 0.0, y: 16.0 + U64.to_f32(i) * value_pitch }),
			stacked(sub, 0.0, below, Theme.ink_muted, small),
			stacked(nx, 0.0, below + U64.to_f32(List.len(sub)) * line_pitch, Theme.ink, small),
		])
		{ lines, dots: [], h: below + U64.to_f32(List.len(sub) + List.len(nx)) * line_pitch + 14.0 }
	}

	heading_block : Str -> Block
	heading_block = |t| { lines: [{ text: t, size: title_size, face: Prose, color: Theme.ink, x: 0.0, y: 0.0 }], dots: [], h: 30.0 }

	# a percent as the engine rounds a change: whole, signed when it grew
	signed_pct : F64 -> Str
	signed_pct = |p| {
		n = (p.round_to_i64_try()) ?? 0
		"${if (n > 0) "+" else ""}${n.to_str()}%"
	}

	# the evidence under a value, without the words the value already says
	after : Str, Str -> Str
	after = |evidence, value| if (Str.starts_with(evidence, value)) Str.trim(Str.drop_prefix(evidence, value)) else evidence

	item_of : Db.HealthArea, Str -> Try(Db.HealthItem, [Absent])
	item_of = |a, label| (List.first(List.keep_if(a.items, |i| i.label == label))).map_err(|_| Absent)

	# what a marker doctor could not measure says when doctor gave no reason
	no_reason : Str
	no_reason = "doctor gave no reason"

	# The four markers as the list states them. A marker doctor could not
	# measure says so and gives doctor's reason: the marker's own, or the
	# EASY WORK area's item for it; the area's summary when neither trend
	# could be measured; else that doctor gave none. The work share, the
	# marker that shows progress for an athlete who trains in work and rest,
	# leads the list when doctor measured it and closes it when not.
	markers : Db.Doctor -> List({ label : Str, value : Str, color : Color.Rgba, sub : Str, next : Str })
	markers = |d| {
		three = trends(d)
		if (d.markers.work_share.known) List.prepend(three, work_share_marker(d)) else List.append(three, work_share_marker(d))
	}

	# the work share as its row states it: the later half's share of each
	# session spent working, with doctor's own sentence on how it grew under
	# it (the EASY WORK area's "work share" item), or the earlier half's
	# share when doctor gave no item; not measured, doctor's reason and the
	# sessions that would measure it after `next:`
	work_share_marker : Db.Doctor -> { label : Str, value : Str, color : Color.Rgba, sub : Str, next : Str }
	work_share_marker = |d| {
		ws = d.markers.work_share
		whole = |p| ((p.round_to_i64_try()) ?? 0).to_str()
		if ws.known {
			said = (item_of(area_of(d, "EASY WORK"), "work share")).map_ok(|i| i.evidence) ?? ""
			verb = (List.first(Str.split_on(said, " "))) ?? ""
			sub = match Str.split_first(said, ", ") {
				Ok(s) => s.after
				Err(_) => if (Str.is_empty(said)) "from ${whole(ws.early_pct)}% in the earlier half of 90 days" else said
			}
			value = if (Str.is_empty(verb)) "${whole(ws.late_pct)}% of each session working" else "${verb} ${whole(ws.late_pct)}% of each session"
			{ label: "WORK SHARE - ${ws.name}", value, color: Theme.ctl_c, sub, next: "" }
		} else {
			{ label: "WORK SHARE", value: "not measured yet", color: Theme.ink_muted, sub: if (Str.is_empty(ws.reason)) no_reason else ws.reason, next: ws.next }
		}
	}

	# efficiency, durability and the zone check, in that order
	trends : Db.Doctor -> List({ label : Str, value : Str, color : Color.Rgba, sub : Str, next : Str })
	trends = |d| {
		easy = area_of(d, "EASY WORK")
		zones = area_of(d, "ZONES")
		e = d.markers.efficiency
		du = d.markers.durability
		z = d.markers.zone_check
		neither = !(e.known) and !(du.known)
		eff =
			if e.known {
				per = "${if (e.lens == "power") "power" else "speed"} per heartbeat"
				bare = if (signed_pct(e.delta_pct) == "0%") "${per} about the same" else "${signed_pct(e.delta_pct)} ${per}"
				ev = (item_of(easy, "efficiency")).map_ok(|i| i.evidence) ?? ""
				# the span the change is over goes in the headline, so it never reads
				# as power's change against the 90 days before
				parts = Str.split_on(ev, " since ")
				span = match List.last(parts) {
					Ok(s) if List.len(parts) > 1 => { since: " since ${s}", rest: Str.join_with(List.drop_last(parts, 1), " since ") }
					_ => { since: "", rest: ev }
				}
				value = "${bare}${span.since}"
				{ label: "EFFICIENCY - ${e.name}", value, color: Theme.ctl_c, sub: after(span.rest, "${signed_pct(e.delta_pct)} ${per}"), next: "" }
			} else {
				# doctor's reason when it names one, as the marker or as the
				# area's efficiency item carries it
				said = (item_of(easy, "efficiency")) ?? { label: "efficiency", value: "", evidence: "", next: "", reason_code: "" }
				why = if (!(Str.is_empty(e.reason))) e.reason else if (!(Str.is_empty(said.evidence))) said.evidence else if (neither) easy.summary else no_reason
				{ label: "EFFICIENCY", value: "not measured yet", color: Theme.ink_muted, sub: why, next: said.next }
			}
		dur =
			if du.known {
				value = "${Fmt.tenths(Fmt.tenths_of(du.drift_pct))}% heart-rate drift"
				ev = (item_of(easy, "durability")).map_ok(|i| i.evidence) ?? ""
				{ label: "DURABILITY", value, color: if (du.held) Theme.tsb_c else Theme.gold_c, sub: after(ev, value), next: "" }
			} else {
				# doctor's reason when it names one, as the marker or as the
				# area's durability item carries it
				said = (item_of(easy, "durability")) ?? { label: "durability", value: "", evidence: "", next: "", reason_code: "" }
				why = if (!(Str.is_empty(du.reason))) du.reason else if (!(Str.is_empty(said.evidence))) said.evidence else if (neither) "as for efficiency: ${easy.summary}" else no_reason
				# what sets it, unless efficiency's row above says the same
				{ label: "DURABILITY", value: "not measured yet", color: Theme.ink_muted, sub: why, next: if (said.next == eff.next) "" else said.next }
			}
		check = (item_of(zones, "zone check")) ?? { label: "zone check", value: "", evidence: "", next: "", reason_code: "" }
		zone = {
			label: "ZONE CHECK",
			value: if (z.known) "zone 4 starts at ${z.z4_start.to_str()} bpm" else if (check.reason_code == "zones_unreadable") "zones can't be read" else "no heart-rate zones set",
			color: if (zones.state == "sound") Theme.ink else verdict_c(zones.state),
			sub: check.evidence,
			next: check.next,
		}
		[eff, dur, zone]
	}

	# what the threshold list holds: each threshold's block, or the area's
	# summary when no sport is scored by one
	thr_blocks : Scene.Measure, Db.Doctor, F32 -> List(Block)
	thr_blocks = |measure, d, w| {
		a = area_of(d, "THRESHOLDS")
		if List.is_empty(a.items) {
			said = wrap_to(measure, a.summary, small, Data, w)
			[{ lines: stacked(said, 0.0, 0.0, Theme.ink_muted, small), dots: [], h: U64.to_f32(List.len(said)) * line_pitch + 14.0 }]
		} else {
			List.map(a.items, |i| thr_block(measure, i, w))
		}
	}

	easy_blocks : Scene.Measure, Db.Doctor, F32 -> List(Block)
	easy_blocks = |measure, d, w| List.map(markers(d), |mk| marker_block(measure, mk, w))

	# A list on screen: its panel, the heading the panel writes over it (none
	# on a narrow window, whose one list carries both headings as rows), the
	# room its rows scroll in, its blocks, the offset drawn, and on a narrow
	# window each block's frame. A wide window's panel is its list's card; a
	# narrow window's is the room its boxes scroll through, drawn bare.
	Shelf : { key : Str, panel : Labels.Rect, heading : Str, room : { x : F32, top : F32, bottom : F32, w : F32 }, blocks : List(Block), off : U64, frames : List(Frame) }

	# Which box a narrow window's block belongs to (the checks one card, the
	# thresholds and the easy training each a card) and the space above the
	# block's part of that box: card_gap before a box's first block, none
	# inside one.
	Frame : { group : U64, gap : F32 }

	# the room between a narrow window's boxes and the scrollbar at its right
	bar_room : F32
	bar_room = 16.0

	# Each block of a narrow window's one list, framed by its box: a box's
	# first block takes card_gap above it (but the list's first) and card_pad
	# over its lines, its last card_pad under them, so the box holds its
	# blocks card_pad in from each edge.
	framed : List({ group : U64, block : Block }) -> { blocks : List(Block), frames : List(Frame) }
	framed = |gs| {
		group_at = |i| (List.get(gs, i)).map_ok(|e| e.group) ?? 0
		out = List.map_with_index(
			gs,
			|e, i| {
				first = i == 0 or group_at(i - 1) != e.group
				last = i + 1 >= List.len(gs) or group_at(i + 1) != e.group
				gap_above = if (first and i > 0) Theme.card_gap else 0.0
				drop = gap_above + (if (first) Theme.card_pad else 0.0)
				b = e.block
				{
					block: { lines: List.map(b.lines, |l| { ..l, y: l.y + drop }), dots: List.map(b.dots, |dt| { ..dt, y: dt.y + drop }), h: drop + b.h + (if (last) Theme.card_pad else 0.0) },
					frame: { group: e.group, gap: gap_above },
				}
			},
		)
		{ blocks: List.map(out, |o| o.block), frames: List.map(out, |o| o.frame) }
	}

	# the lists under the cards: thresholds at the left and the easy work at
	# the right on a wide window; on a narrow one a single list of cards,
	# the checks as rows of one card, then the thresholds' card and the easy
	# training's card
	lists : Ui.Model, Scene.Measure, Db.Doctor -> List(Shelf)
	lists = |model, measure, d| {
		ww = model.win.w
		top = lists_top(model, measure, d)
		bottom = model.win.h - Theme.card_floor
		room_of = |p| { x: p.x + Theme.card_pad, top: p.y + 46.0, bottom: p.y + p.h - Theme.card_pad, w: p.w - 2.0 * Theme.card_pad - 8.0 }
		if wide(ww) {
			lw = (content_w(ww) - Theme.card_gap) * 0.6
			left = { x: Theme.edge_l, y: top, w: lw, h: bottom - top }
			right = { x: Theme.edge_l + lw + Theme.card_gap, y: top, w: content_w(ww) - lw - Theme.card_gap, h: bottom - top }
			lr = room_of(left)
			rr = room_of(right)
			[
				reserved({ key: "the thresholds card", panel: left, heading: thr_heading, room: lr, blocks: thr_blocks(measure, d, lr.w), off: model.health.off.thr, frames: [] }),
				reserved({ key: "the easy training card", panel: right, heading: easy_heading, room: rr, blocks: easy_blocks(measure, d, rr.w), off: model.health.off.easy, frames: [] }),
			]
		} else {
			p = { x: Theme.edge_l, y: top, w: content_w(ww), h: bottom - top }
			r = { x: p.x + Theme.card_pad, top: p.y + 16.0, bottom: p.y + p.h - 16.0, w: p.w - bar_room - 2.0 * Theme.card_pad }
			last_area = List.len(card_areas) - 1
			rows = List.map_with_index(card_areas, |n, i| { group: 0, block: ruled(row_block(measure, area_of(d, n), r.w), i > 0, i < last_area) })
			in_group = |g, bs| List.map(bs, |b| { group: g, block: b })
			f = framed(
				List.join([
					rows,
					in_group(5, List.prepend(thr_blocks(measure, d, r.w), heading_block(thr_heading))),
					in_group(6, List.prepend(easy_blocks(measure, d, r.w), heading_block(easy_heading))),
				]),
			)
			[reserved({ key: "the health list", panel: p, heading: "", room: r, blocks: f.blocks, off: model.health.off.thr, frames: f.frames })]
		}
	}

	# A list that outruns its room keeps a line under its last whole row for
	# the count of the rows it hides, and a line above its first only while
	# it is scrolled (Scroll.more_room).
	reserved : Shelf -> Shelf
	reserved = |l| {
		r = l.room
		if Scroll.px_total(List.map(l.blocks, |b| b.h)) > r.bottom - r.top {
			{ ..l, room: { ..r, top: r.top + (if (l.off > 0) Scroll.more_room else 0.0), bottom: r.bottom - Scroll.more_room } }
		} else {
			l
		}
	}

	heights : Shelf -> List(F32)
	heights = |l| List.map(l.blocks, |b| b.h)

	# the offset a list draws: the one asked, pulled back so its last
	# block still ends the list
	off_of : Shelf -> U64
	off_of = |l| l.off.min(Scroll.last_offset(heights(l), l.room.bottom - l.room.top))

	# the blocks a list shows: every whole one that fits from its offset,
	# and never the thresholds' or the easy training's heading without the
	# row under it (the checks have no heading)
	shown_of : Shelf -> U64
	shown_of = |l| Scroll.shown_headed(heights(l), off_of(l), l.room.bottom - l.room.top, Scroll.heads_of(List.map(l.frames, |f| f.group), |g| g == 5 or g == 6))

	# each shown block with the top it is drawn at
	placed_blocks : Shelf -> List({ block : Block, top : F32 })
	placed_blocks = |l| {
		walk = List.fold(
			List.take_first(List.drop_first(l.blocks, off_of(l)), shown_of(l)),
			{ y: l.room.top, out: [] },
			|acc, b| { y: acc.y + b.h, out: List.append(acc.out, { block: b, top: acc.y }) },
		)
		walk.out
	}

	# The boxes a narrow window's list draws: one around each run of shown
	# blocks that share a frame's group, from under its first block's gap to
	# its last block's foot, so a box the scroll cuts ends at the room's
	# edge. A wide window's lists draw none here; their panels are cards.
	runs : Shelf -> List({ group : U64, box : Labels.Rect })
	runs = |l| reach(l, runs_of(l))

	runs_of : Shelf -> List({ group : U64, box : Labels.Rect })
	runs_of = |l| {
		shown = List.map2(placed_blocks(l), List.take_first(List.drop_first(l.frames, off_of(l)), shown_of(l)), |p, f| { p, f })
		List.fold(
			shown,
			[],
			|acc, e| {
				y0 = e.p.top + e.f.gap
				y1 = e.p.top + e.p.block.h
				match List.last(acc) {
					Ok(r) if r.group == e.f.group => List.append(List.drop_last(acc, 1), { ..r, box: { ..r.box, h: y1 - r.box.y } })
					_ => List.append(acc, { group: e.f.group, box: { x: l.panel.x, y: y0, w: l.panel.w, h: y1 - y0 } })
				}
			},
		)
	}

	# The cards of a list run its full height: the first card shown starts
	# at its top and the last ends at its foot, the counts of hidden rows
	# inside them.
	reach : Shelf, List({ group : U64, box : Labels.Rect }) -> List({ group : U64, box : Labels.Rect })
	reach = |l, rs| {
		n = List.len(rs)
		List.map_with_index(
			rs,
			|r, i| {
				top = if (i == 0) l.panel.y else r.box.y
				bottom = if (i + 1 == n) l.panel.y + l.panel.h else r.box.y + r.box.h
				{ ..r, box: { ..r.box, y: top, h: bottom - top } }
			},
		)
	}

	# what a run's box is named: an area's tile, or a list's card
	run_mark : { group : U64, box : Labels.Rect } -> Labels.Mark
	run_mark = |r|
		if (r.group == 5) Marks.figure("thresholds", r.box)
		else if (r.group == 6) Marks.figure("easy training", r.box)
		else Marks.figure("checks", r.box)

	# the room between a check's row and the rule over or under it
	rule_gap : F32
	rule_gap = 10.0

	# a check's row in the checks' card: rule_gap under the rule over it and
	# over the rule under it
	ruled : Block, Bool, Bool -> Block
	ruled = |b, above, below| {
		dy = if (above) rule_gap else 0.0
		{ ..b, lines: List.map(b.lines, |l| { ..l, y: l.y + dy }), dots: List.map(b.dots, |dt| { ..dt, y: dt.y + dy }), h: b.h + dy + (if (below) rule_gap else 0.0) }
	}

	# A narrow window's checks are rows of one card, a rule over each
	# but the first, as the settings rows are.
	check_rules : Shelf -> List(Labels.Rect)
	check_rules = |l| {
		frs = List.take_first(List.drop_first(l.frames, off_of(l)), shown_of(l))
		List.join(List.map2(placed_blocks(l), frs, |pb, f| if (f.group == 0 and f.gap == 0.0 and pb.top > l.room.top) [{ x: l.room.x, y: pb.top, w: l.room.w, h: 1.0 }] else []))
	}

	# each shown block with its top and the box its text is written in: its
	# run's box on a narrow window, the list's card on a wide one
	placed_in : Shelf -> List({ block : Block, top : F32, region : Labels.Rect })
	placed_in = |l| {
		rs = runs(l)
		frs = List.take_first(List.drop_first(l.frames, off_of(l)), shown_of(l))
		if List.is_empty(l.frames) {
			List.map(placed_blocks(l), |pb| { block: pb.block, top: pb.top, region: l.panel })
		} else {
			List.map2(placed_blocks(l), frs, |pb, f| { block: pb.block, top: pb.top, region: ((List.first(List.keep_if(rs, |r| r.group == f.group))).map_ok(|r| r.box)) ?? l.panel })
		}
	}

	scroll_at : Shelf -> { x : F32, top : F32, bottom : F32, hint_x : F32 }
	scroll_at = |l| Scroll.card_at(l.panel, l.room.top, l.room.bottom)

	# the counts' places: the scrollbar's, the count below under the last
	# block shown
	counts_at : Shelf -> { x : F32, top : F32, bottom : F32, hint_x : F32 }
	counts_at = |l| { x: l.panel.x + l.panel.w, top: l.room.top, bottom: List.fold(placed_blocks(l), l.room.top, |a, pb| F32.max(a, pb.top + pb.block.h)), hint_x: l.panel.x + Theme.card_pad }

	# the cards a list's counts are written in: the one at its top for the
	# count above, the one at its foot for the count below, its panel where
	# it draws no card of its own
	top_card : Shelf -> Labels.Rect
	top_card = |l| ((List.first(runs(l))).map_ok(|r| r.box)) ?? l.panel

	foot_card : Shelf -> Labels.Rect
	foot_card = |l| ((List.last(runs(l))).map_ok(|r| r.box)) ?? l.panel

	# which list a wheel at (x, y) scrolls: 1 over the easy list, 0 for the
	# thresholds list anywhere else
	list_under : Ui.Model, F32, F32 -> U64
	list_under = |model, x, y|
		match Db.spoken(Chrome.answers(model), model.health.read) {
			Read(d) => {
				ls = lists(model, Scene.measure_of(model), d)
				if (List.len(ls) > 1 and ((List.get(ls, 1)).map_ok(|l| Marks.inside(x, y, l.panel)) ?? Bool.False)) 1 else 0
			}

			_ => 0
		}

	# The offsets after a frame's wheel notches or key steps: the list under
	# the pointer moves, the thresholds list for a key, each clamped to its
	# end; a list a resize or reload shortened pulls its offset back in.
	scrolled : Ui.Model, F32, F32, I64, I64 -> { thr : U64, easy : U64 }
	scrolled = |model, x, y, wheel, keys| {
		measure = Scene.measure_of(model)
		match Db.spoken(Chrome.answers(model), model.health.read) {
			Read(d) => {
				ls = lists(model, measure, d)
				last = |i| (List.get(ls, i)).map_ok(|l| Scroll.last_offset(heights(l), l.room.bottom - l.room.top)) ?? 0
				on_easy = (List.get(ls, 1)).map_ok(|l| Marks.inside(x, y, l.panel)) ?? Bool.False
				over_easy = List.len(ls) > 1 and on_easy
				step = if (wheel != 0) wheel else keys
				thr = if (step != 0 and !(over_easy and wheel != 0)) Scroll.step(model.health.off.thr, step, last(0)) else model.health.off.thr.min(last(0))
				easy = if (wheel != 0 and over_easy) Scroll.step(model.health.off.easy, wheel, last(1)) else model.health.off.easy.min(last(1))
				{ thr, easy }
			}

			_ => model.health.off
		}
	}

	# ── the scene ──────────────────────────────────────────────────────────
	# What the tab writes while doctor's answer is not there: until its
	# first answer lands, and, with what happened, when the command could
	# not run, ran past its deadline or answered with an error or in a
	# shape this window does not read.
	waiting_text : Str
	waiting_text = "reading what stride knows about your data"

	unread_text : Str -> Str
	unread_text = |why| "the health check could not be read: ${why} - press R to try again"

	block_labels : Scene.Measure, Block, F32, F32, Labels.Rect -> List(Labels.Label(Scene.Item))
	block_labels = |measure, b, x, y, region| List.map(b.lines, |l| Scene.fixed(measure, { text: l.text, size: l.size, color: l.color, face: l.face, prep: Fresh }, { x: x + l.x, y: y + l.y, align: Left }, region))

	texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |model, measure| {
		ww = model.win.w
		panel = Labels.panel(model.win)
		title = Chrome.title_texts(measure, ww, Chrome.title_row(measure, ww, title_text, []), panel)
		foot = Chrome.foot(model, measure, hint_text)
		note = |t| List.map_with_index(wrap_to(measure, t, 13.0, Data, content_w(ww)), |l, i| Scene.fixed(measure, Scene.data(l, 13.0, Theme.ink_muted), { x: Theme.edge_l, y: cards_top(measure, ww) + U64.to_f32(i) * 17.0, align: Left }, panel))
		body =
			match Db.spoken(Chrome.answers(model), model.health.read) {
				Unasked => note(waiting_text)
				Unread(why) => note(unread_text(why))
				Read(d) =>
					List.concat(
						List.join(List.map(cards(model, measure, d), |c| block_labels(measure, c.block, c.box.x, c.box.y, c.box))),
						List.join(
							List.map(
								lists(model, measure, d),
								|l| List.join([
									if (Str.is_empty(l.heading)) [] else [Scene.fixed(measure, Scene.prose(l.heading, title_size, Theme.ink), { x: l.room.x, y: l.panel.y + Theme.card_pad, align: Left }, l.panel)],
									List.join(List.map(placed_in(l), |pb| block_labels(measure, pb.block, l.room.x, pb.top, pb.region))),
									Scroll.hints_in(measure, counts_at(l), off_of(l), shown_of(l), List.len(l.blocks), top_card(l), foot_card(l)),
								]),
							),
						),
					)
			}
		List.join([title, body, foot])
	}

	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| Labels.place(texts(model, measure), { boxes: Chrome.boxes(model, measure), segs: [] })

	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	dot_box : F32, F32 -> Labels.Rect
	dot_box = |x, y| { x: x - Theme.dot_mid_r, y: y - Theme.dot_mid_r, w: 2.0 * Theme.dot_mid_r, h: 2.0 * Theme.dot_mid_r }

	# every dot the tab draws, with its key and its centre
	dots : Ui.Model, Scene.Measure -> List({ key : Str, x : F32, y : F32, color : Color.Rgba })
	dots = |model, measure|
		match Db.spoken(Chrome.answers(model), model.health.read) {
			Read(d) =>
				List.concat(
					List.join(List.map(cards(model, measure, d), |c| List.map(c.block.dots, |dt| { key: "${c.key}'s dot", x: c.box.x + dt.x, y: c.box.y + dt.y, color: dt.color }))),
					List.join(List.map(lists(model, measure, d), |l| List.join(List.map_with_index(placed_blocks(l), |pb, i| List.map(pb.block.dots, |dt| { key: "${l.key}'s dot ${i.to_str()}", x: l.room.x + dt.x, y: pb.top + dt.y, color: dt.color }))))),
				)
			_ => []
		}

	# the tiles and cards the tab draws, the one list it draws them from and
	# the gate judges: on a wide window the five areas' tiles and the two
	# lists' cards, on a narrow one the boxes its one list shows
	boxes : Ui.Model, Scene.Measure -> List(Labels.Mark)
	boxes = |model, measure|
		match Db.spoken(Chrome.answers(model), model.health.read) {
			Read(d) =>
				List.concat(
					List.map(cards(model, measure, d), |c| { key: c.key, box: c.box }),
					List.join(List.map(lists(model, measure, d), |l| if (List.is_empty(l.frames)) [{ key: l.key, box: l.panel }] else List.map(runs(l), run_mark))),
				)
			_ => []
		}

	# the shapes no text may cover but its own: the chrome's, each tile and
	# card, and each dot
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure|
		List.join([
			Chrome.marks(model),
			boxes(model, measure),
			List.map(dots(model, measure), |dt| { key: dt.key, box: dot_box(dt.x, dt.y) }),
		])

	shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	shapes = |model, measure|
		match Db.spoken(Chrome.answers(model), model.health.read) {
			Read(d) =>
				List.join([
					Marks.boxes(boxes(model, measure)),
					List.join(List.map(dots(model, measure), |dt| Marks.dot({ x: dt.x, y: dt.y }, Mid, dt.color))),
					List.join(List.map(lists(model, measure, d), |l| Scroll.shapes(scroll_at(l), off_of(l), shown_of(l), List.len(l.blocks)))),
					List.join(List.map(lists(model, measure, d), |l| List.join(List.map(check_rules(l), |r| Marks.block(r, Color.with_alpha(Theme.ink_faint, Theme.a_grid)))))),
				])
			_ => []
		}

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		Marks.draw!(frame, shapes(model, measure))
		Scene.draw!(frame, model, scene(model, measure))
		Ok({})
	}
}

# an area doctor's answer lacks is not reported, never sound
expect {
	d = { verdict: "", areas: [], markers: { efficiency: { known: Bool.False, name: "", lens: "", delta_pct: 0.0, reason: "" }, durability: { known: Bool.False, drift_pct: 0.0, held: Bool.False, reason: "" }, zone_check: { known: Bool.False, z4_start: 0 }, work_share: Db.no_work_share }, told: [] }
	a = Health.area_of(d, "SYNC")
	a.state == "not reported" and Health.verdict_word(a.state) == "not reported" and Health.verdict_c(a.state) == Theme.ink_faint
}

# a durability marker doctor could not measure gives doctor's reason, the
# area's item for it in its place, and says no reason was given when doctor
# gave none, never an empty line
expect {
	eff = { known: Bool.True, name: "running", lens: "speed", delta_pct: 2.0, reason: "" }
	base = { verdict: "", areas: [], markers: { efficiency: eff, durability: { known: Bool.False, drift_pct: 0.0, held: Bool.False, reason: "" }, zone_check: { known: Bool.True, z4_start: 150 }, work_share: Db.no_work_share }, told: [] }
	sub = |d| ((List.get(Health.markers(d), 1)) ?? { label: "", value: "", color: Theme.ink, sub: "", next: "" }).sub
	item = { label: "durability", value: "", evidence: "no steady session held its output", next: "", reason_code: "" }
	sub(base) == "doctor gave no reason"
		and sub({ ..base, markers: { ..base.markers, durability: { known: Bool.False, drift_pct: 0.0, held: Bool.False, reason: "no session held steady output" } } }) == "no session held steady output"
		and sub({ ..base, areas: [{ area: "EASY WORK", state: "sound", summary: "", items: [item] }] }) == "no steady session held its output"
}

# an efficiency marker doctor could not measure gives doctor's reason
# while durability is measured, the area's item for it in its place with
# what sets it, and says no reason was given only when doctor gave none
expect {
	du = { known: Bool.True, drift_pct: 1.0, held: Bool.True, reason: "" }
	off = { known: Bool.False, name: "cycling", lens: "power", delta_pct: 0.0, reason: "" }
	base = { verdict: "", areas: [], markers: { efficiency: off, durability: du, zone_check: { known: Bool.True, z4_start: 150 }, work_share: Db.no_work_share }, told: [] }
	first = |d| (List.first(Health.markers(d))) ?? { label: "", value: "", color: Theme.ink, sub: "", next: "" }
	why = "1 steady cycling session in the earlier half and 2 in the later carry heart rate and a reading of its power; the trend needs two in each"
	item = { label: "efficiency", value: "-", evidence: why, next: "two steady sessions of one sport with heart rate in each half of 90 days set it", reason_code: "too_few" }
	(first({ ..base, markers: { ..base.markers, efficiency: { ..off, reason: why } } })).sub == why
		and (first({ ..base, areas: [{ area: "EASY WORK", state: "sound", summary: "", items: [item] }] })) == { label: "EFFICIENCY", value: "not measured yet", color: Theme.ink_muted, sub: why, next: item.next }
		and (first(base)).sub == "doctor gave no reason"
}

# doctor's efficiency reason reaches the window with its marks, for the view
# to say plainly, and a doctor that gives none reads with an empty one
expect {
	of = |eff| "{\"schema_version\":\"4\",\"data\":{\"areas\":[],\"markers\":{\"durability\":{\"drift_pct\":0,\"held\":false,\"known\":false,\"reason\":\"\"},\"efficiency\":${eff},\"zone_check\":{\"known\":false,\"z4_start\":0}},\"verdict\":\"\"}}"
	reason = |h|
		match h {
			Read(d) => d.markers.efficiency.reason
			_ => "unread"
		}
	reason(Db.parse_health(of("{\"delta_pct\":0,\"known\":false,\"lens\":\"power\",\"name\":\"cycling\",\"reason\":\"too few `steady` rides\",\"reason_code\":\"too_few\"}"))) == "too few `steady` rides"
		and reason(Db.parse_health(of("{\"delta_pct\":0,\"known\":false,\"lens\":\"\",\"name\":\"\"}"))) == ""
}

# the age formula stays on one line where the zone check's summary wraps
# and a line holds it, and on a card narrower than the formula, as the five
# area cards of the default window are, it breaks between words
expect {
	measure = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 7.0
	said = "from Tanaka's age formula: 208 - 0.7 x your age of 40 = 180 bpm; zone 4 starts at 153 bpm"
	lines = |room| Health.wrap_to(measure, said, 11.0, Data, room)
	card = (Health.content_w(980.0) - 4.0 * 16.0) / 5.0 - 2.0 * 16.0
	List.len(lines(300.0)) > 1 and List.any(lines(300.0), |l| Str.contains(l, "208 - 0.7 x your age of 40 = 180 bpm"))
		and measure("208 - 0.7 x your age of 40 = 180 bpm", 11.0, Data) > card
		and List.all(lines(card), |l| measure(l, 11.0, Data) <= card)
		and Str.join_with(lines(card), " ") == said
}

# a card writes the step beside an unrated session, a config that cannot be
# read and the sessions waiting to be scored again, and only the value
# beside any other item, as the window says each step
expect {
	it = |label, value, next| { label, value, evidence: "", next, reason_code: "" }
	data = { area: "DATA", state: "problem", summary: "79 activities, each dated; a setting can't be read, named below", items: [it("config", "unreadable", "ask the coach to fix it"), it("scoring", "9 to score again", "press U to update"), it("lifting", "2 without sets", "paste the share summary")] }
	Health.card_texts(data) == ["79 activities, each dated; a setting can't be read, named below", "config: unreadable - ask the coach to fix it", "scoring: 9 to score again - press U to update", "lifting: 2 without sets"]
		and Health.card_texts({ ..data, items: [it("config", "unreadable", "")] }) == ["79 activities, each dated; a setting can't be read, named below", "config: unreadable"]
		and Health.card_texts({ ..data, area: "ZONES" }) == ["79 activities, each dated; a setting can't be read, named below"]
}

# the zone check under the cards says zones the config holds and analyze
# cannot read as unreadable, never as zones not set
expect {
	zone = |code| { area: "ZONES", state: "problem", summary: "", items: [{ label: "zone check", value: "-", evidence: "", next: "", reason_code: code }] }
	d = |code| { verdict: "", areas: [zone(code)], markers: { efficiency: { known: Bool.False, name: "", lens: "", delta_pct: 0.0, reason: "" }, durability: { known: Bool.False, drift_pct: 0.0, held: Bool.False, reason: "" }, zone_check: { known: Bool.False, z4_start: 0 }, work_share: Db.no_work_share }, told: [] }
	value = |code| ((List.get(Health.markers(d(code)), 2)) ?? { label: "", value: "", color: Theme.ink, sub: "", next: "" }).value
	value("zones_unreadable") == "zones can't be read" and value("no_zones") == "no heart-rate zones set"
}
