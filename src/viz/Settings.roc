import rr.Color
import rr.Draw
import core.Bus
import core.ConfigKeys
import core.Say
import Chrome
import Db
import Labels
import Marks
import NavIcons
import Scene
import Scroll
import Segmented
import Theme
import Ui
import Wrap

Settings :: [].{
	# The settings view (view 15): every setting stride reads, what it does
	# and where each value comes from, in seven cards. A person's own
	# settings (you, heart-rate zones, weather, coach) are edited in place;
	# the thresholds stride works out from training are read-only and say
	# where each came from and what changes it, in `stride doctor`'s own
	# words; the Strava connection says only whether it is connected, never
	# a stored credential; and the bookkeeping stride keeps itself is shown
	# as it stands. Every change runs `stride config set` or `stride config
	# unset` (Db.write_setting!), so the engine checks it exactly as on the
	# command line, and a refusal shows the engine's message under the
	# field. Ice marks a value only for a minute after it changed. A Full
	# view stands the cards in two lists side by side; a narrower one has
	# one list. Each list scrolls a block at a time.

	view : U8
	view = 15

	title_text : Str
	title_text = "settings - what stride uses, and where each value comes from"

	hint_text : Str
	hint_text = "click or ENTER edit   up/down choose   left/right pick   ESC cancel   wheel scroll   TAB ${Chrome.tab_word(15)}   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	checked_text : Str
	checked_text = "Every change is checked before it is saved."

	# how long a change wears the ice, in ticks: a minute
	fresh_ticks : U64
	fresh_ticks = 60 * 60

	# ── what each setting is called and what it does ─────────────────────
	label_of : Str -> Str
	label_of = |k|
		if (k == "units") "units"
		else if (k == "timezone") "timezone"
		else if (k == "utc_offset_minutes") "fixed UTC offset"
		else if (k == "age") "age"
		else if (k == "strength_log_weight") "dumbbell weights"
		else if (k == "workout_is_lifting") "workouts are lifting"
		else if (k == "weather_place") "place"
		else if (k == "weather_lat") "latitude"
		else if (k == "weather_lon") "longitude"
		else if (k == "coach_panel") "coach panel"
		else if (k == "coach_agent") "agent"
		else if (k == "coach_resume") "resume the last conversation"
		else if (k == "strava") "Strava"
		else zone_label(k)

	# a zone key's words: its zone, and its sport when it carries one
	zone_label : Str -> Str
	zone_label = |k| {
		n = List.find_first_index(ConfigKeys.zone_keys, |z| Str.starts_with(k, z)) ?? 0
		sport = List.fold(ConfigKeys.zone_keys, k, |acc, z| Str.drop_prefix(acc, "${z}_"))
		top = "zone ${U64.to_str(n + 1)} to"
		if (sport == k) top else "${top}, ${sport}"
	}

	note_of : Str -> Str
	note_of = |k|
		if (k == "units") "What every screen reads in. Unset, stride follows the unit your logged lifting weights show."
		else if (k == "timezone") "Decides which day is today, with daylight saving. Area/City, as this computer names it."
		else if (k == "utc_offset_minutes") "Used only when no timezone is set. A fixed offset never moves for daylight saving."
		else if (k == "age") "Read by the zone check, beside Tanaka's formula for maximum heart rate."
		else if (k == "strength_log_weight") "How you enter a pair of dumbbells in Strava's strength log: each hand, or both together."
		else if (k == "workout_is_lifting") "On, your Workouts leave the easy and hard split even without sets, as lifting does. Off unless on."
		else if (k == "weather_place") "The place the forecast is for. `stride weather place <name>` looks a town up and sets it."
		else if (k == "coach_panel") "A terminal beside your training where your own coaching agent reads stride's numbers. Unset, it is ${Bus.coach_default_text}."
		else if (k == "coach_agent") "What the panel runs. Auto picks whichever agent is installed."
		else if (k == "coach_resume") "Opening the panel returns to your last conversation as you left it. On unless off."
		else ""

	# A row's note as the window says it: the timezone's adds, while neither
	# a timezone nor an offset is set, that days are counted in UTC; the
	# weather place's names its step for a coach or a terminal (core Say).
	note_for : Ui.Model, Str -> Str
	note_for = |model, k|
		if (k == "timezone" and stored(model, "timezone") == "" and stored(model, "utc_offset_minutes") == "") "${note_of(k)} ${Db.sentence(Say.utc_days)}"
		else if (k == "weather_place") Say.coach_or(Chrome.answers(model), "The place the forecast is for. Tell the coach a town and it sets it.", note_of(k))
		else note_of(k)

	# the unit a number's field is followed by
	unit_of : Str -> Str
	unit_of = |k|
		if (k == "utc_offset_minutes") "min"
		else if (k == "age") "years"
		else if (Str.starts_with(k, "hr_z")) "bpm"
		else ""

	# a closed set's options, each its label and the value it writes; ""
	# writes the key's removal
	options_of : Str -> List({ label : Str, value : Str })
	options_of = |k|
		if (k == "units") [{ label: "metric", value: "metric" }, { label: "imperial", value: "imperial" }]
		else if (k == "strength_log_weight") [{ label: "per hand", value: "per_hand" }, { label: "total", value: "total" }]
		else if (k == "coach_agent") [{ label: "auto", value: "" }, { label: "Claude Code", value: "claude" }, { label: "Codex", value: "codex" }, { label: "Antigravity", value: "agy" }, { label: "shell", value: "shell" }]
		else []

	# the options' labels at a width: whole when the row holds them, else
	# the agent's by their short names
	labels_for : Str, F32 -> List(Str)
	labels_for = |k, w| {
		full = List.map(options_of(k), |o| o.label)
		if (Segmented.span(full) <= w) full else List.map(full, |l| if (l == "Claude Code") "Claude" else if (l == "Antigravity") "Agy" else l)
	}

	# the option an unset key reads as: strength_log_weight is per hand and
	# the agent is picked by the window; units unset picks neither
	unset_option : Str -> Str
	unset_option = |k| if (k == "strength_log_weight") "per_hand" else ""

	# ── values ─────────────────────────────────────────────────────────────
	stored : Ui.Model, Str -> Str
	stored = |model, k|
		if (k == "strava") (if (model.settings.stored.connected) "connected" else "not connected")
		else ((List.first(List.keep_if(model.settings.stored.values, |v| v.key == k))).map_ok(|v| v.value)) ?? ""

	# What became of a key's last write from the window, with the value it
	# tried: none, on its way, stored (the value before, the value stored
	# and the tick it landed at), or refused with the engine's message.
	Write : [NoWrite, Saving(Str), Saved({ was : Str, now : Str, at : U64 }), Refused(Str, Str)]

	write_of : Ui.Model, Str -> Write
	write_of = |model, k|
		match List.first(List.keep_if(model.settings.ui.outcomes, |o| o.key == k)) {
			Ok(o) =>
				match o.state {
					Saving => Saving(o.tried)
					Saved(s) => Saved(s)
					Refused(why) => Refused(o.tried, why)
				}

			Err(_) => NoWrite
		}

	# the value the window holds for a key: what the last write stored until
	# the reload it starts lands, else what the load read
	held : Ui.Model, Str -> Str
	held = |model, k|
		match write_of(model, k) {
			Saved(s) => s.now
			_ => stored(model, k)
		}

	# what a key's control shows: the text being typed, a value on its way
	# or refused as it was tried, else the value held
	shown : Ui.Model, Str -> Str
	shown = |model, k|
		match model.settings.ui.edit {
			Typing(t) if t.key == k => t.text
			_ =>
				match write_of(model, k) {
					Saving(tried) => tried
					Refused(tried, _) => tried
					_ => held(model, k)
				}
		}

	# A switch's state: on when its value reads on, and its default when
	# unset, which for the coach panel is the window's own rule (core
	# Bus.coach_offered): on once its search found an agent.
	switch_on : Ui.Model, Str -> Bool
	switch_on = |model, k| {
		v = shown(model, k)
		if v != "" {
			v == "on"
		} else {
			match ConfigKeys.kind_of(k) {
				Ok(OnOff(d)) => d == "on"
				Ok(OnOffFound) => Bus.coach_offered(Unset, model.coach.found)
				_ => Bool.False
			}
		}
	}

	# whether a key changed within the last minute, which the ice marks
	fresh : Ui.Model, Str -> Bool
	fresh = |model, k|
		match write_of(model, k) {
			Saved(s) => model.tick < s.at + fresh_ticks
			_ => Bool.False
		}

	# the per-sport zone keys stored, which the zones card lists after the
	# four every sport shares
	sport_zones : Ui.Model -> List(Str)
	sport_zones = |model| List.keep_if(List.map(model.settings.stored.values, |v| v.key), ConfigKeys.sport_zone)

	# every key the view selects, in the order up and down walk them
	keys : Ui.Model -> List(Str)
	keys = |model| List.join([["units", "timezone", "utc_offset_minutes", "age", "strength_log_weight", "workout_is_lifting"], ConfigKeys.zone_keys, sport_zones(model), ["weather_place", "weather_lat", "weather_lon", "coach_panel", "coach_agent", "coach_resume", "strava"]])

	# ── the headline ───────────────────────────────────────────────────────
	# The you card's note under its heading: the change that landed last
	# within the minute, the entries refused, a write on its way, and that
	# stride checks each.
	headline : Ui.Model -> Str
	headline = |model| {
		ws = List.map(model.settings.ui.outcomes, |o| { key: o.key, w: write_of(model, o.key) })
		last = List.fold(
			ws,
			{ key: "", now: "", at: 0 },
			|acc, e|
				match e.w {
					Saved(s) if model.tick < s.at + fresh_ticks and (acc.key == "" or s.at >= acc.at) => { key: e.key, now: s.now, at: s.at }
					_ => acc
				},
		)
		changed = if (last.key == "") "" else if (last.now == "") "Your ${label_of(last.key)} is no longer set. " else "Your ${label_of(last.key)} changed to ${last.now}. "
		refused = List.keep_oks(
			ws,
			|e|
				match e.w {
					Refused(_, _) => Ok(label_of(e.key))
					_ => Err(NotRefused)
				},
		)
		n = List.len(refused)
		refusals = if (n == 0) "" else if (n == 1) "One entry was refused: ${Str.join_with(refused, "")}, below. " else "${U64.to_str(n)} entries were refused: ${Str.join_with(refused, ", ")}, below. "
		saving = List.keep_oks(
			ws,
			|e|
				match e.w {
					Saving(_) => Ok(label_of(e.key))
					_ => Err(NotSaving)
				},
		)
		on_way = if (List.is_empty(saving)) "" else "Saving ${Str.join_with(saving, ", ")}. "
		"${changed}${refusals}${on_way}${checked_text}"
	}

	# ── the focus row's words ──────────────────────────────────────────────
	# The selected setting as key=value, the value the window holds, then
	# what became of its last write: saving the value tried, saved with the
	# value it had before, or refused with the engine's message. Empty with
	# nothing selected.
	focus_text : Ui.Model -> Str
	focus_text = |model| {
		k = model.settings.ui.sel
		if k == "" {
			""
		} else {
			base = "${k}=${held(model, k)}"
			match write_of(model, k) {
				Saving(tried) => "${base} saving ${tried}"
				Saved(s) => if (s.was == "") "${base} saved, was not set" else "${base} saved, was ${s.was}"
				Refused(tried, why) => "${base} refused ${tried}: ${why}"
				NoWrite => base
			}
		}
	}

	# ── geometry ───────────────────────────────────────────────────────────
	content_w : F32 -> F32
	content_w = |win_w| Theme.right_edge(win_w) - Theme.edge_l

	wide : F32 -> Bool
	wide = |win_w| Theme.full(win_w)

	title_size : F32
	title_size = 15.0

	head_size : F32
	head_size = 14.0

	label_size : F32
	label_size = 13.0

	key_size : F32
	key_size = 10.0

	note_size : F32
	note_size = 11.0

	value_size : F32
	value_size = 12.0

	pitch : F32
	pitch = 15.0

	field_h : F32
	field_h = 22.0

	# the room a card keeps at its right for the scrollbar inside it
	bar_room : F32
	bar_room = 16.0

	wrap_to : Scene.Measure, Str, F32, Scene.Face, F32 -> List(Str)
	wrap_to = |measure, s, size, face, room| Wrap.to_room(measure, s, size, face, room)

	# the view's title row (Chrome.title_row): its lead alone
	title : Scene.Measure, F32 -> Chrome.TitleRow
	title = |measure, win_w| Chrome.title_row(measure, win_w, title_text, [])

	# the lists start where every view's cards do, under the title row
	lists_top : Ui.Model, Scene.Measure -> F32
	lists_top = |model, measure| Theme.body_top + (title(measure, model.win.w)).drop

	# ── blocks ─────────────────────────────────────────────────────────────
	# A text a block writes, from the block's top left, held to the card it
	# stands in or to a box of its own (a field's value inside its field).
	Line : { text : Str, size : F32, face : Scene.Face, color : Color.Rgba, x : F32, y : F32, align : [Left, Center, Right], region : [InCard, InBox(Labels.Rect)] }

	# How a control is marked: as it stands, typed into, changed within the
	# minute (ice), or refused (the alarm).
	Tone : [Plain, Typing, Fresh, Refused]

	# What a block draws beside its text, from its top left.
	Piece : [
		Field({ key : Str, box : Labels.Rect, tone : Tone }),
		Choice({ key : Str, ctl : Segmented.Control, tone : Tone }),
		Switch({ key : Str, box : Labels.Rect, on : Bool, tone : Tone }),
		Icon({ file : Str, box : Labels.Rect, tint : Color.Rgba }),
		Dot({ x : F32, y : F32, color : Color.Rgba }),
		Rule(Labels.Rect),
		Caret(Labels.Rect),
		Lit(Labels.Rect),
	]

	# What a click on a box of a block does: type into a key's field, write
	# one of a closed set's values, turn a switch, or select a row.
	Act : [Edit(Str), Pick(Str, Str), Flip(Str), Select(Str)]

	Hit : { box : Labels.Rect, act : Act }

	Block : { lines : List(Line), pieces : List(Piece), hits : List(Hit), keys : List(Str), h : F32 }

	empty_block : Block
	empty_block = { lines: [], pieces: [], hits: [], keys: [], h: 0.0 }

	line : Str, F32, Scene.Face, Color.Rgba, F32, F32 -> Line
	line = |text, size, face, color, x, y| { text, size, face, color, x, y, align: Left, region: InCard }

	# lines of text from y down, a pitch apart
	stacked : List(Str), F32, F32, F32, Scene.Face, Color.Rgba -> List(Line)
	stacked = |strs, x, y, size, face, color| List.map_with_index(strs, |t, i| line(t, size, face, color, x, y + U64.to_f32(i) * pitch))

	tone_of : Ui.Model, Str -> Tone
	tone_of = |model, k|
		match model.settings.ui.edit {
			Typing(t) if t.key == k => Typing
			_ =>
				match write_of(model, k) {
					Refused(_, _) => Refused
					_ => if (fresh(model, k)) Fresh else Plain
				}
		}

	# a field's text cut to its room: whole when it fits, else its end,
	# which is where typing happens
	tail_fit : Scene.Measure, Str, F32 -> Str
	tail_fit = |measure, s, room|
		if (measure(s, value_size, Data) <= room or s == "") s
		else tail_fit(measure, Str.from_utf8_lossy(List.drop_first(Str.to_utf8(s), 1)), room)

	# a field for a key at (x, y), w wide: its box, its text (the value, or
	# `not set` in the faint ink), the caret while it is typed into, and the
	# click that types into it
	field : Ui.Model, Scene.Measure, Str, F32, F32, F32 -> { lines : List(Line), pieces : List(Piece), hits : List(Hit) }
	field = |model, measure, k, x, y, w| {
		box = { x, y, w, h: field_h }
		v = shown(model, k)
		tone = tone_of(model, k)
		inner = { x: x + 3.0, y: y + 3.0, w: w - 6.0, h: field_h - 6.0 }
		text = if (v == "" and tone != Typing) "not set" else tail_fit(measure, v, w - 14.0)
		color = if (v == "" and tone != Typing) Theme.ink_faint else Theme.ink
		tx = x + 6.0
		caret = if (tone == Typing) [Caret({ x: tx + measure(text, value_size, Data) + 1.0, y: y + 5.0, w: 1.5, h: field_h - 10.0 })] else []
		lines = if (text == "") [] else [{ text, size: value_size, face: Data, color, x: tx, y: y + 5.0, align: Left, region: InBox(inner) }]
		{ lines, pieces: List.concat([Field({ key: k, box, tone })], caret), hits: [{ box, act: Edit(k) }] }
	}

	# a closed set's control at (x, y): one segment per option, the option
	# the value reads as filled
	choice : Ui.Model, Str, F32, F32, F32 -> { pieces : List(Piece), hits : List(Hit), w : F32 }
	choice = |model, k, x, y, room| {
		opts = options_of(k)
		v = shown(model, k)
		read = if (v == "") unset_option(k) else v
		chosen = List.find_first_index(opts, |o| o.value == read) ?? List.len(opts)
		c0 = Segmented.from(x, labels_for(k, room), chosen)
		c = moved(c0, y - Segmented.top)
		hits = List.map2(c.segs, opts, |s, o| { box: s.hit, act: Pick(k, o.value) })
		{ pieces: [Choice({ key: k, ctl: c, tone: tone_of(model, k) })], hits, w: c.box.w }
	}

	# a control moved down by dy
	moved : Segmented.Control, F32 -> Segmented.Control
	moved = |c, dy| {
		down = |r| { ..r, y: r.y + dy }
		{ box: down(c.box), segs: List.map(c.segs, |s| { ..s, box: down(s.box), hit: down(s.hit) }) }
	}

	switch_w : F32
	switch_w = 30.0

	switch_h : F32
	switch_h = 16.0

	# an on/off switch at (x, y) with its word after it
	switch : Ui.Model, Str, F32, F32 -> { lines : List(Line), pieces : List(Piece), hits : List(Hit) }
	switch = |model, k, x, y| {
		on = switch_on(model, k)
		box = { x, y: y + (field_h - switch_h) / 2.0, w: switch_w, h: switch_h }
		word = switch_word(on, shown(model, k) == "")
		hit = { x, y, w: switch_w + 30.0, h: field_h }
		{ lines: [line(word, value_size, Data, Theme.ink, x + switch_w + 8.0, y + 5.0)], pieces: [Switch({ key: k, box, on, tone: tone_of(model, k) })], hits: [{ box: hit, act: Flip(k) }] }
	}

	# A switch's word: on or off, and that the value is the default while
	# nothing is stored, since unset is a state of its own that a flip
	# leaves and `stride config unset` returns to.
	switch_word : Bool, Bool -> Str
	switch_word = |on, unset| {
		w = if (on) "on" else "off"
		if (unset) "${w}, default" else w
	}

	# how wide a key's control stands
	control_w : Scene.Measure, Str, F32 -> F32
	control_w = |measure, k, room|
		match ConfigKeys.kind_of(k) {
			Ok(Choice(_)) => Segmented.span(labels_for(k, room))
			Ok(OnOff(_)) => switch_w + 8.0 + measure(switch_word(Bool.False, Bool.True), value_size, Data)
			Ok(OnOffFound) => switch_w + 8.0 + measure(switch_word(Bool.False, Bool.True), value_size, Data)
			Ok(Words) => words_w + 6.0 + unit_slot
			Ok(Whole) => number_w + 6.0 + unit_slot
			Ok(Decimal) => number_w + 6.0 + unit_slot
			Err(_) => 0.0
		}

	number_w : F32
	number_w = 64.0

	words_w : F32
	words_w = 160.0

	# every field keeps a slot this wide after it for its unit, empty where
	# it has none, so every field ends in one column
	unit_slot : F32
	unit_slot = 40.0

	# the widest a row's control is: a row stands its control beside its
	# words where the card holds this beside them, under them otherwise,
	# one form for every row of the card
	control_col : F32
	control_col = words_w + 6.0 + unit_slot

	# a number's field with its unit after it
	number : Ui.Model, Scene.Measure, Str, F32, F32 -> { lines : List(Line), pieces : List(Piece), hits : List(Hit) }
	number = |model, measure, k, x, y| {
		f = field(model, measure, k, x, y, number_w)
		u = unit_of(k)
		{ ..f, lines: if (u == "") f.lines else List.append(f.lines, line(u, note_size, Data, Theme.ink_faint, x + number_w + 6.0, y + 6.0)) }
	}

	# a key's control at (x, y)
	control : Ui.Model, Scene.Measure, Str, F32, F32, F32 -> { lines : List(Line), pieces : List(Piece), hits : List(Hit) }
	control = |model, measure, k, x, y, room|
		match ConfigKeys.kind_of(k) {
			Ok(Choice(_)) => {
				c = choice(model, k, x, y, room)
				{ lines: [], pieces: c.pieces, hits: c.hits }
			}

			Ok(OnOff(_)) => switch(model, k, x, y)
			Ok(OnOffFound) => switch(model, k, x, y)
			Ok(Words) => field(model, measure, k, x, y, words_w)
			Ok(Whole) => number(model, measure, k, x, y)
			Ok(Decimal) => number(model, measure, k, x, y)

			Err(_) => { lines: [], pieces: [], hits: [] }
		}

	# What a key's last write says under its row: a refusal's message in
	# the alarm and what stride still has, or for a minute after a change
	# the ice dot and what it was before; nothing otherwise.
	after : Ui.Model, Scene.Measure, Str, F32, F32 -> { lines : List(Line), pieces : List(Piece), h : F32 }
	after = |model, measure, k, y, w|
		match write_of(model, k) {
			Refused(_, why) => {
				said = wrap_to(measure, why, note_size, Data, w)
				still = stored(model, k)
				rest = if (still == "") "nothing saved; it is still not set" else "nothing saved; stride still has ${still}"
				n = U64.to_f32(List.len(said))
				{ lines: List.concat(stacked(said, 0.0, y, note_size, Data, Theme.alarm_c), [line(rest, note_size, Prose, Theme.ink_faint, 0.0, y + n * pitch)]), pieces: [], h: (n + 1.0) * pitch + 4.0 }
			}

			Saved(s) if fresh(model, k) => {
				was = if (s.was == "") "was not set" else "was ${s.was}"
				{ lines: [line("saved just now, ${was}", note_size, Data, Theme.highlight_c, 12.0, y)], pieces: [Dot({ x: 4.0, y: y + 6.0, color: Theme.highlight_c })], h: pitch + 4.0 }
			}

			_ => { lines: [], pieces: [], h: 0.0 }
		}

	# the selected row's light, under everything it holds
	lit : Ui.Model, List(Str), F32, F32 -> List(Piece)
	lit = |model, ks, w, h| if (List.contains(ks, model.settings.ui.sel)) [Lit({ x: 0.0, y: 1.0, w, h: h - 1.0 })] else []

	# the hairline over a row that is not its card's first
	rule : Bool, F32 -> List(Piece)
	rule = |first, w| if (first) [] else [Rule({ x: 0.0, y: 0.0, w, h: 1.0 })]

	# A setting's row, w wide: its name and key, what it does, and its
	# control beside the words when they keep room enough, else under them;
	# then what its last write says.
	row : Ui.Model, Scene.Measure, Str, Bool, F32 -> Block
	row = |model, measure, k, first, w| {
		cw = control_w(measure, k, w)
		beside = w - control_col - 16.0 >= 170.0
		tw = if (beside) w - cw - 16.0 else w
		name = label_of(k)
		nw = measure(name, label_size, Prose)
		# the config key beside its label, only where it differs from it
		same = k == name
		key_on_line = same or nw + 8.0 + measure(k, key_size, Data) <= tw
		key_line = if (same) [] else if (key_on_line) [line(k, key_size, Data, Theme.ink_faint, nw + 8.0, 13.0)] else [line(k, key_size, Data, Theme.ink_faint, 0.0, 28.0)]
		note_y = if (key_on_line) 30.0 else 44.0
		notes = wrap_to(measure, note_for(model, k), note_size, Prose, tw)
		text_h = note_y + U64.to_f32(List.len(notes)) * pitch
		cy = if (beside) 10.0 else text_h + 4.0
		cx = if (beside) w - cw else 0.0
		c = control(model, measure, k, cx, cy, w)
		below = F32.max(text_h, cy + field_h) + 8.0
		a = after(model, measure, k, below, w)
		h = below + a.h + 4.0
		lines = List.join([[line(name, label_size, Prose, Theme.ink, 0.0, 10.0)], key_line, stacked(notes, 0.0, note_y, note_size, Prose, Theme.ink_muted), c.lines, a.lines])
		{ lines, pieces: List.join([lit(model, [k], w, h), rule(first, w), c.pieces, a.pieces]), hits: List.concat([{ box: { x: 0.0, y: 0.0, w, h }, act: Select(k) }], c.hits), keys: [k], h }
	}

	# A card's heading: its name, and at its right a caption, with the lock
	# before it on a read-only card.
	heading : Scene.Measure, Str, Str, Bool, F32 -> Block
	heading = |measure, name, caption, locked, w| {
		cw = measure(caption, key_size, Data)
		fits = measure(name, head_size + 1.0, Prose) + 24.0 + cw + 16.0 <= w
		cap_y = if (fits) 4.0 else 22.0
		cap_x = if (fits) w - cw else (if (locked) 16.0 else 0.0)
		lock = if (locked) [Icon({ file: NavIcons.lock_file, box: { x: cap_x - 15.0, y: cap_y, w: 11.0, h: 11.0 }, tint: Theme.ink_faint })] else []
		{ ..empty_block, lines: [line(name, head_size + 1.0, Prose, Theme.ink, 0.0, 0.0), line(caption, key_size, Data, Theme.ink_faint, cap_x, cap_y + 1.0)], pieces: lock, h: cap_y + 26.0 }
	}

	# a card's words of its own, under its heading
	note : Scene.Measure, Str, F32, Color.Rgba -> Block
	note = |measure, s, w, color| {
		ls = wrap_to(measure, s, note_size, Prose, w)
		{ ..empty_block, lines: stacked(ls, 0.0, 0.0, note_size, Prose, color), h: U64.to_f32(List.len(ls)) * pitch + 8.0 }
	}

	# The four zones' tops in one block: a field each with its label over it
	# and the unit after it, four across, or two when the card is narrow;
	# then what any of their last writes says.
	zones : Ui.Model, Scene.Measure, F32 -> Block
	zones = |model, measure, w| {
		across : U64
		across = if ((w - 36.0) / 4.0 >= 92.0) 4 else 2
		cw = (w - U64.to_f32(across - 1) * 12.0) / U64.to_f32(across)
		fw = F32.min(number_w, cw - 8.0 - measure("bpm", note_size, Data))
		cells = List.map_with_index(
			ConfigKeys.zone_keys,
			|k, i| {
				x = U64.to_f32(i % across) * (cw + 12.0)
				y = 10.0 + U64.to_f32(i // across) * 50.0
				f = field(model, measure, k, x, y + 18.0, fw)
				{ lines: List.concat([line(zone_label(k), note_size, Prose, Theme.ink_muted, x, y), line("bpm", note_size, Data, Theme.ink_faint, x + fw + 6.0, y + 24.0)], f.lines), pieces: f.pieces, hits: List.concat([{ box: { x, y, w: cw, h: 44.0 }, act: Select(k) }], f.hits) }
			},
		)
		grid_h = 10.0 + U64.to_f32(4 // across) * 50.0
		outs = List.fold(
			ConfigKeys.zone_keys,
			{ y: grid_h, lines: [], pieces: [] },
			|acc, k| {
				a = after(model, measure, k, acc.y, w)
				{ y: acc.y + a.h, lines: List.concat(acc.lines, a.lines), pieces: List.concat(acc.pieces, a.pieces) }
			},
		)
		h = outs.y + 4.0
		{
			lines: List.concat(List.join(List.map(cells, |c| c.lines)), outs.lines),
			pieces: List.join([lit(model, ConfigKeys.zone_keys, w, h), List.join(List.map(cells, |c| c.pieces)), outs.pieces]),
			hits: List.join(List.map(cells, |c| c.hits)),
			keys: ConfigKeys.zone_keys,
			h,
		}
	}

	# the coordinates in one row: latitude and longitude, a field each
	coords : Ui.Model, Scene.Measure, F32 -> Block
	coords = |model, measure, w| {
		name = "coordinates"
		pair_w = 2.0 * (measure("lat", note_size, Data) + 6.0 + 72.0) + 12.0
		beside = w - pair_w - 16.0 >= 170.0
		tw = if (beside) w - pair_w - 16.0 else w
		notes = wrap_to(measure, "Stored to two decimals, about 1.1 km. The only thing the forecast request carries.", note_size, Prose, tw)
		key_line = line("weather_lat, weather_lon", key_size, Data, Theme.ink_faint, 0.0, 28.0)
		text_h = 44.0 + U64.to_f32(List.len(notes)) * pitch
		cy = if (beside) 10.0 else text_h + 4.0
		x0 = if (beside) w - pair_w else 0.0
		lat_x = x0 + measure("lat", note_size, Data) + 6.0
		lon_l = lat_x + 72.0 + 12.0
		lon_x = lon_l + measure("lon", note_size, Data) + 6.0
		la = field(model, measure, "weather_lat", lat_x, cy, 72.0)
		lo = field(model, measure, "weather_lon", lon_x, cy, 72.0)
		below = F32.max(text_h, cy + field_h) + 8.0
		a1 = after(model, measure, "weather_lat", below, w)
		a2 = after(model, measure, "weather_lon", below + a1.h, w)
		h = below + a1.h + a2.h + 4.0
		ks = ["weather_lat", "weather_lon"]
		{
			lines: List.join([[line(name, label_size, Prose, Theme.ink, 0.0, 10.0), key_line, line("lat", note_size, Data, Theme.ink_faint, x0, cy + 6.0), line("lon", note_size, Data, Theme.ink_faint, lon_l, cy + 6.0)], stacked(notes, 0.0, 44.0, note_size, Prose, Theme.ink_muted), la.lines, lo.lines, a1.lines, a2.lines]),
			pieces: List.join([lit(model, ks, w, h), rule(Bool.False, w), la.pieces, lo.pieces, a1.pieces, a2.pieces]),
			hits: List.join([[{ box: { x: 0.0, y: 0.0, w, h }, act: Select(if (model.settings.ui.sel == "weather_lon") "weather_lon" else "weather_lat") }], la.hits, lo.hits]),
			keys: ks,
			h,
		}
	}

	# one threshold stride works out, as doctor states it: the sport, the
	# value or that there is none, where it came from, and what changes it
	# set apart under `next:` with a gap above it, as the health tab writes
	# it, so doctor's reason and its next step never read as one sentence. The
	# value reads in the ink when it is set, in gold when it is set from bests
	# heart rate judged none of (`unjudged`) or a new test is due for it
	# (`test_due`), as the health tab gives it, and muted when there is none
	derived : Scene.Measure, Db.HealthItem, Bool, F32 -> Block
	derived = |measure, i, first, w| {
		tx = 96.0
		room = w - tx
		set = Str.is_empty(i.reason_code)
		names = wrap_to(measure, i.label, label_size, Prose, tx - 8.0)
		ev = wrap_to(measure, i.evidence, note_size, Prose, room)
		nx = if (Str.is_empty(i.next)) [] else wrap_to(measure, "next: ${i.next}", note_size, Prose, room)
		gap = if (List.is_empty(nx)) 0.0 else next_gap
		lines = List.join([
			stacked(names, 0.0, 12.0, label_size, Prose, Theme.ink_muted),
			[line(i.value, value_size + 2.0, Data, if (set) Theme.ink else if (i.reason_code == "unjudged" or i.reason_code == "test_due") Theme.gold_c else Theme.ink_muted, tx, 10.0)],
			stacked(ev, tx, 32.0, note_size, Prose, Theme.ink_muted),
			stacked(nx, tx, 32.0 + gap + U64.to_f32(List.len(ev)) * pitch, note_size, Prose, Theme.ink_faint),
		])
		h = F32.max(12.0 + U64.to_f32(List.len(names)) * pitch, 32.0 + gap + U64.to_f32(List.len(ev) + List.len(nx)) * pitch) + 10.0
		{ ..empty_block, lines, pieces: rule(first, w), h }
	}

	# the room between a worked-out value's reason and its next step
	next_gap : F32
	next_gap = 6.0

	# what the card of worked-out values holds while doctor's answer is not
	# there, and when it could not be read
	waiting_text : Str
	waiting_text = "reading what stride works out from your training"

	derived_blocks : Ui.Model, Scene.Measure, F32 -> List(Block)
	derived_blocks = |model, measure, w|
		match Db.spoken(Chrome.answers(model), model.health.read) {
			Read(d) => {
				thr = (List.first(List.keep_if(d.areas, |a| a.area == "THRESHOLDS"))) ?? { area: "THRESHOLDS", state: "", summary: "doctor did not report the thresholds", items: [] }
				if (List.is_empty(thr.items)) [note(measure, thr.summary, w, Theme.ink_muted)]
				else List.map_with_index(thr.items, |i, n| derived(measure, i, n == 0, w))
			}

			Unread(why) => [note(measure, "the health check could not be read: ${why} - press R to try again", w, Theme.ink_muted)]
			Unasked => [note(measure, waiting_text, w, Theme.ink_muted)]
		}

	# where the zones came from, in doctor's words, and what sets them
	zones_source : Ui.Model -> Str
	zones_source = |model| {
		from = match Db.spoken(Chrome.answers(model), model.health.read) {
			Read(d) => ((List.first(List.keep_if(d.areas, |a| a.area == "ZONES"))).map_ok(|a| "${a.summary}. ")) ?? ""
			_ => ""
		}
		"${from}${Say.coach_or(Chrome.answers(model), "A 30-minute time trial you tell the coach was a test sets your own.", "A 30-minute time trial sets your own: `stride mark <id> tt30 --apply-zones`")}"
	}

	# the Strava connection: connected or not, and never a stored value
	strava : Ui.Model, Scene.Measure, F32 -> Block
	strava = |model, measure, w| {
		on = model.settings.stored.connected
		head = if (on) "Strava connected" else "Strava not connected"
		says = if (on) "Your Strava app's ID and secret and the access tokens are stored on this computer. stride renews the token itself and never shows any of them. ${Say.coach_or(Chrome.answers(model), "To connect again, ask the coach.", "To connect again: `stride auth`.")}" else "stride holds no Strava login. ${Say.coach_or(Chrome.answers(model), "Ask the coach to connect Strava, then press U to sync.", "`stride setup` connects Strava, then press U to sync.")}"
		ls = wrap_to(measure, says, note_size, Prose, w)
		hx = if (on) 20.0 else 0.0
		icon = if (on) [Icon({ file: NavIcons.check_file, box: { x: 0.0, y: 1.0, w: 15.0, h: 15.0 }, tint: Theme.tsb_c })] else []
		h = 28.0 + U64.to_f32(List.len(ls)) * pitch + 4.0
		{
			lines: List.concat([line(head, head_size + 1.0, Prose, if (on) Theme.ink else Theme.alarm_c, hx, 0.0)], stacked(ls, 0.0, 26.0, note_size, Prose, Theme.ink_muted)),
			pieces: List.concat(lit(model, ["strava"], w, h), icon),
			hits: [{ box: { x: 0.0, y: 0.0, w, h }, act: Select("strava") }],
			keys: ["strava"],
			h,
		}
	}

	# an age in seconds in words
	ago : I64 -> Str
	ago = |s|
		if (s < 60) "just now"
		else if (s < 3600) "${I64.to_str(s // 60)} min ago"
		else if (s < 86400) "${I64.to_str(s // 3600)} h ago"
		else "${I64.to_str(s // 86400)} d ago"

	# the bookkeeping rows: the last sync, the day's Strava reads against
	# their limit, and the trace's layers
	kept_rows : Ui.Model -> List({ label : Str, key : Str, value : Str })
	kept_rows = |model| {
		last = I64.from_str(stored(model, "last_sync_epoch")) ?? -1
		reads = if (stored(model, "strava_reads_day") == model.settings.stored.utc_day) stored(model, "strava_reads_today") else "0"
		limit = stored(model, "strava_limit_day")
		layers = stored(model, "trace_layers")
		[
			{ label: "last sync", key: "last_sync_epoch", value: if (last < 0) "never" else ago(model.now_secs - last) },
			{ label: "Strava reads today", key: "strava_reads_today", value: if (limit == "") (if (reads == "") "0" else reads) else "${if (reads == "") "0" else reads} of ${limit}" },
			{ label: "trace layers, from the trace tab", key: "trace_layers", value: if (layers == "") "blocks" else layers },
		]
	}

	kept : Ui.Model, Scene.Measure, F32 -> List(Block)
	kept = |model, measure, w|
		List.map_with_index(
			kept_rows(model),
			|r, i| {
				vw = measure(r.value, value_size, Data)
				lw = measure(r.label, value_size, Prose)
				key_fits = lw + 8.0 + measure(r.key, key_size, Data) + 16.0 + vw <= w
				lines = List.concat(
					[line(r.label, value_size, Prose, Theme.ink_muted, 0.0, 8.0), { ..line(r.value, value_size, Data, Theme.ink, w, 8.0), align: Right }],
					if (key_fits) [line(r.key, key_size, Data, Theme.ink_faint, lw + 8.0, 10.0)] else [],
				)
				{ ..empty_block, lines, pieces: rule(i == 0, w), h: 30.0 }
			},
		)

	# ── the cards ──────────────────────────────────────────────────────────
	# Each card's blocks, by its group: you (0), heart-rate zones (1),
	# weather (2), worked out by stride (3), coach (4), Strava (5), kept by
	# stride (6).
	group_blocks : Ui.Model, Scene.Measure, U64, F32 -> List(Block)
	group_blocks = |model, measure, g, w|
		if g == 0 {
			List.concat([heading(measure, "you", "yours to set", Bool.False, w), note(measure, headline(model), w, Theme.ink_faint)], List.map_with_index(["units", "timezone", "utc_offset_minutes", "age", "strength_log_weight", "workout_is_lifting"], |k, i| row(model, measure, k, i == 0, w)))
		} else if g == 1 {
			List.join([
				[heading(measure, "heart-rate zones", "hr_z1_max .. hr_z4_max", Bool.False, w), note(measure, "The top of each zone, in beats per minute. Zone 5 is everything above zone 4. They split your sessions into easy, moderate and hard.", w, Theme.ink_muted), zones(model, measure, w)],
				List.map(sport_zones(model), |k| row(model, measure, k, Bool.False, w)),
				[note(measure, zones_source(model), w, Theme.ink_faint)],
			])
		} else if g == 2 {
			[heading(measure, "weather", "the forecast's place", Bool.False, w), row(model, measure, "weather_place", Bool.True, w), coords(model, measure, w)]
		} else if g == 3 {
			List.concat([heading(measure, "worked out by stride", "read only", Bool.True, w), note(measure, "Each comes from your own sessions, so there is nothing to type. Your training, or a test you mark, changes it.", w, Theme.ink_muted)], derived_blocks(model, measure, w))
		} else if g == 4 {
			List.prepend(List.map_with_index(["coach_panel", "coach_agent", "coach_resume"], |k, i| row(model, measure, k, i == 0, w)), heading(measure, "coach", "the panel beside the window", Bool.False, w))
		} else if g == 5 {
			[strava(model, measure, w)]
		} else {
			List.prepend(kept(model, measure, w), heading(measure, "kept by stride", "stride writes these itself", Bool.False, w))
		}

	group_name : U64 -> Str
	group_name = |g|
		if (g == 0) "you"
		else if (g == 1) "heart-rate zones"
		else if (g == 2) "weather"
		else if (g == 3) "worked out by stride"
		else if (g == 4) "coach"
		else if (g == 5) "Strava"
		else "kept by stride"

	# A list on screen: its room, its blocks framed by the card each
	# belongs to, and the first block it draws.
	Shelf : { key : Str, panel : Labels.Rect, room : { x : F32, top : F32, bottom : F32, w : F32 }, blocks : List(Block), frames : List(Frame), off : U64 }

	# Which card a block belongs to, and the space above the block's part
	# of it: card_gap before a card's first block, none inside one.
	Frame : { group : U64, gap : F32 }

	# each block framed by its card: a card's first block takes card_gap
	# above it (but the list's first) and card_pad over its lines, its last
	# card_pad under them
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
				down = |r| { ..r, y: r.y + drop }
				piece = |p|
					match p {
						Field(f) => Field({ ..f, box: down(f.box) })
						Choice(c) => Choice({ ..c, ctl: moved(c.ctl, drop) })
						Switch(s) => Switch({ ..s, box: down(s.box) })
						Icon(ic) => Icon({ ..ic, box: down(ic.box) })
						Dot(dt) => Dot({ ..dt, y: dt.y + drop })
						Rule(r) => Rule(down(r))
						Caret(r) => Caret(down(r))
						Lit(r) => Lit(down(r))
					}
				ln = |l|
					match l.region {
						InBox(r) => { ..l, y: l.y + drop, region: InBox(down(r)) }
						InCard => { ..l, y: l.y + drop }
					}
				{
					block: { lines: List.map(b.lines, ln), pieces: List.map(b.pieces, piece), hits: List.map(b.hits, |h| { ..h, box: down(h.box) }), keys: b.keys, h: drop + b.h + (if (last) Theme.card_pad else 0.0) },
					frame: { group: e.group, gap: gap_above },
				}
			},
		)
		{ blocks: List.map(out, |o| o.block), frames: List.map(out, |o| o.frame) }
	}

	# the lists: on a Full view the person's cards at the left and the rest
	# at the right, on a narrower one every card in one list
	lists : Ui.Model, Scene.Measure -> List(Shelf)
	lists = |model, measure| {
		ww = model.win.w
		top = lists_top(model, measure)
		bottom = model.win.h - Theme.card_floor
		shelf = |key, x, w, groups, off_asked| {
			p = { x, y: top, w, h: bottom - top }
			rw = p.w - bar_room - 2.0 * Theme.card_pad
			f = framed(List.join(List.map(groups, |g| List.map(group_blocks(model, measure, g, rw), |b| { group: g, block: b }))))
			off = keep_in_view(model, f.blocks, off_asked, p.h - 2.0 * Scroll.more_room - Theme.card_pad)
			# A card's first line stands card_pad under its top (framed). A list
			# that outruns its room keeps a line under its last whole row for the
			# count of the rows it hides, and a line above its first while it is
			# scrolled (Scroll.more_room).
			over = Scroll.px_total(List.map(f.blocks, |b| b.h)) > p.h
			above = if (over and off > 0) Scroll.more_room else 0.0
			below = if (over) Scroll.more_room + Theme.card_pad else 0.0
			r = { x: p.x + Theme.card_pad, top: p.y + above, bottom: p.y + p.h - below, w: rw }
			{ key, panel: p, room: r, blocks: f.blocks, frames: f.frames, off }
		}
		if wide(ww) {
			lw = (content_w(ww) - Theme.card_gap) / 2.0
			[
				shelf("the settings list", Theme.edge_l, lw, [0, 1, 2], model.settings.ui.off),
				shelf("the stride list", Theme.edge_l + lw + Theme.card_gap, content_w(ww) - lw - Theme.card_gap, [3, 4, 5, 6], model.settings.ui.off2),
			]
		} else {
			[shelf("the settings list", Theme.edge_l, content_w(ww), [0, 1, 2, 3, 4, 5, 6], model.settings.ui.off)]
		}
	}

	heights : Shelf -> List(F32)
	heights = |l| List.map(l.blocks, |b| b.h)

	# The offset a list opens at: the one asked, or where the selected row a
	# save refused, else the row being typed in, would sit outside it, the
	# nearest that shows that row, so its words are on the page.
	keep_in_view : Ui.Model, List(Block), U64, F32 -> U64
	keep_in_view = |model, blocks, off, room| {
		ui = model.settings.ui
		refused = List.any(ui.outcomes, |o| o.key == ui.sel and refused_state(o.state))
		typed =
			match ui.edit {
				Typing(t) => t.key
				Idle => ""
			}
		want = if (refused) ui.sel else typed
		match List.find_first_index(blocks, |b| want != "" and List.contains(b.keys, want)) {
			Ok(i) => Scroll.follow(List.map(blocks, |b| b.h), off, room, i)
			Err(_) => off
		}
	}

	refused_state : [Saving, Saved({ was : Str, now : Str, at : U64 }), Refused(Str)] -> Bool
	refused_state = |s|
		match s {
			Refused(_) => Bool.True
			_ => Bool.False
		}

	room_h : Shelf -> F32
	room_h = |l| l.room.bottom - l.room.top

	# the offset a list draws: the one asked, pulled back so its last block
	# still ends the list
	off_of : Shelf -> U64
	off_of = |l| l.off.min(Scroll.last_offset(heights(l), room_h(l)))

	# the blocks a list shows: every whole one that fits from its offset,
	# and never a card's heading without the row under it
	shown_of : Shelf -> U64
	shown_of = |l| Scroll.shown_headed(heights(l), off_of(l), room_h(l), Scroll.heads_of(List.map(l.frames, |f| f.group), |_| Bool.True))

	# each shown block with the top it is drawn at and its card's group
	placed_blocks : Shelf -> List({ block : Block, top : F32, frame : Frame })
	placed_blocks = |l| {
		visible = List.map2(List.take_first(List.drop_first(l.blocks, off_of(l)), shown_of(l)), List.take_first(List.drop_first(l.frames, off_of(l)), shown_of(l)), |b, f| { b, f })
		walk = List.fold(visible, { y: l.room.top, out: [] }, |acc, e| { y: acc.y + e.b.h, out: List.append(acc.out, { block: e.b, top: acc.y, frame: e.f }) })
		walk.out
	}

	# the card around each run of shown blocks of one group, from under its
	# first block's gap to its last block's foot
	runs : Shelf -> List({ group : U64, box : Labels.Rect })
	runs = |l|
		reach(
			l,
			List.fold(
				placed_blocks(l),
				[],
				|acc, e| {
					y0 = e.top + e.frame.gap
					y1 = e.top + e.block.h
					match List.last(acc) {
						Ok(r) if r.group == e.frame.group => List.append(List.drop_last(acc, 1), { ..r, box: { ..r.box, h: y1 - r.box.y } })
						_ => List.append(acc, { group: e.frame.group, box: { x: l.panel.x, y: y0, w: l.panel.w, h: y1 - y0 } })
					}
				},
			),
		)

	# The cards of a list run its column's full height, so the two columns'
	# cards share a bottom edge: the first card shown starts at the column's
	# top and the last ends at its foot.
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

	# Every shown block where it stands: its left, its top and its card.
	Placed : { block : Block, x : F32, y : F32, card : Labels.Rect }

	# The view laid out once a frame: its lists, and every shown block where
	# it stands, which the shapes, the texts, the marks and a click all read.
	Laid : { shelves : List(Shelf), placed : List(Placed) }

	laid : Ui.Model, Scene.Measure -> Laid
	laid = |model, measure| {
		shelves = lists(model, measure)
		placed = List.join(
			List.map(
				shelves,
				|l| {
					rs = runs(l)
					List.map(placed_blocks(l), |pb| { block: pb.block, x: l.room.x, y: pb.top, card: ((List.first(List.keep_if(rs, |r| r.group == pb.frame.group))).map_ok(|r| r.box)) ?? l.panel })
				},
			),
		)
		{ shelves, placed }
	}

	scroll_at : Shelf -> { x : F32, top : F32, bottom : F32, hint_x : F32 }
	scroll_at = |l|
		match List.last(runs(l)) {
			Ok(r) => Scroll.card_at(r.box, F32.max(l.room.top, r.box.y + Theme.card_pad), F32.min(l.room.bottom, r.box.y + r.box.h - Theme.card_pad))
			Err(_) => Scroll.card_at(l.panel, l.room.top, l.room.bottom)
		}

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

	# ── input ──────────────────────────────────────────────────────────────
	# what a click at (x, y) lands on: the last hit that holds it, so a
	# control wins over the row it stands in
	act_at : Ui.Model, Scene.Measure, F32, F32 -> Try(Act, [Miss])
	act_at = |model, measure, x, y|
		List.fold(
			(laid(model, measure)).placed,
			Err(Miss),
			|acc, p|
				List.fold(
					p.block.hits,
					acc,
					|acc2, h| if (Marks.inside(x - p.x, y - p.y, h.box)) Ok(h.act) else acc2,
				),
		)

	# which list a wheel at (x, y) scrolls: the index of the list under it,
	# or the number of lists when it is over none
	list_under : Ui.Model, Scene.Measure, F32, F32 -> U64
	list_under = |model, measure, x, y| {
		ls = lists(model, measure)
		(List.find_first_index(ls, |l| Marks.inside(x, y, l.panel))) ?? List.len(ls)
	}

	# the offsets after a frame's wheel notches over a list, and with the
	# selected key brought into view after the keys moved it
	scrolled : Ui.Model, Scene.Measure, F32, F32, I64, Bool -> { off : U64, off2 : U64 }
	scrolled = |model, measure, x, y, wheel, keep_sel|
		if wheel == 0 and !keep_sel {
			{ off: model.settings.ui.off, off2: model.settings.ui.off2 }
		} else {
			ls = lists(model, measure)
			one = |i, off|
				match List.get(ls, i) {
					Ok(l) => {
						last = Scroll.last_offset(heights(l), room_h(l))
						over = Marks.inside(x, y, l.panel)
						stepped = if (wheel != 0 and over) Scroll.step(off, wheel, last) else off.min(last)
						if (keep_sel) shown_with(l, model.settings.ui.sel, stepped) else stepped
					}

					Err(_) => off
				}
			{ off: one(0, model.settings.ui.off), off2: one(1, model.settings.ui.off2) }
		}

	# an offset that shows the block holding a key, the one given when it
	# does already or the list holds no such block
	shown_with : Shelf, Str, U64 -> U64
	shown_with = |l, k, off|
		match List.find_first_index(l.blocks, |b| List.contains(b.keys, k)) {
			Ok(i) => if (i < off) i else reveal(heights(l), room_h(l), i, off)
			Err(_) => off
		}

	# the first offset from off on whose shown blocks reach block i
	reveal : List(F32), F32, U64, U64 -> U64
	reveal = |hs, room, i, off| if (off >= i or off + Scroll.shown(hs, off, room) > i) off else reveal(hs, room, i, off + 1)

	# ── the scene ──────────────────────────────────────────────────────────
	block_labels : Scene.Measure, Placed -> List(Labels.Label(Scene.Item))
	block_labels = |measure, p|
		List.map(
			p.block.lines,
			|l| {
				region = match l.region {
					InBox(r) => { ..r, x: r.x + p.x, y: r.y + p.y }
					InCard => p.card
				}
				Scene.fixed(measure, { text: l.text, size: l.size, color: l.color, face: l.face, prep: Fresh }, { x: p.x + l.x, y: p.y + l.y, align: l.align }, region)
			},
		)

	shift : Labels.Rect, Placed -> Labels.Rect
	shift = |r, p| { ..r, x: r.x + p.x, y: r.y + p.y }

	# every piece where it stands
	pieces_of : Laid -> List(Piece)
	pieces_of = |lay|
		List.join(
			List.map(
				lay.placed,
				|p|
					List.map(
						p.block.pieces,
						|pc|
							match pc {
								Field(f) => Field({ ..f, box: shift(f.box, p) })
								Choice(c) => Choice({ ..c, ctl: { box: shift(c.ctl.box, p), segs: List.map(c.ctl.segs, |s| { ..s, box: shift(s.box, p), hit: shift(s.hit, p) }) } })
								Switch(s) => Switch({ ..s, box: shift(s.box, p) })
								Icon(ic) => Icon({ ..ic, box: shift(ic.box, p) })
								Dot(dt) => Dot({ ..dt, x: dt.x + p.x, y: dt.y + p.y })
								Rule(r) => Rule(shift(r, p))
								Caret(r) => Caret(shift(r, p))
								Lit(r) => Lit(shift(r, p))
							},
					),
			),
		)

	# every choice row where it stands
	controls_of : List(Piece) -> List(Segmented.Control)
	controls_of = |ps|
		List.keep_oks(
			ps,
			|pc|
				match pc {
					Choice(c) => Ok(c.ctl)
					_ => Err(NotChoice)
				},
		)

	texts_of : Ui.Model, Scene.Measure, Laid, List(Piece) -> List(Labels.Label(Scene.Item))
	texts_of = |model, measure, lay, ps| {
		ww = model.win.w
		panel = Labels.panel(model.win)
		lead = Chrome.title_texts(measure, ww, title(measure, ww), panel)
		foot = Chrome.foot(model, measure, hint_text)
		body = List.join(List.map(lay.placed, |p| block_labels(measure, p)))
		segs = List.join(List.map(controls_of(ps), |c| Segmented.texts(c, measure, [])))
		hints = List.join(List.map(lay.shelves, |l| Scroll.hints_in(measure, counts_at(l), off_of(l), shown_of(l), List.len(l.blocks), top_card(l), foot_card(l))))
		List.join([lead, body, segs, hints, foot])
	}

	scene_of : Ui.Model, Scene.Measure, Laid, List(Piece) -> List(Labels.Placed(Scene.Item))
	scene_of = |model, measure, lay, ps| Labels.place(texts_of(model, measure, lay, ps), { boxes: Chrome.boxes(model, measure), segs: [] })

	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| {
		lay = laid(model, measure)
		scene_of(model, measure, lay, pieces_of(lay))
	}

	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	# the cards the view draws, the one list it draws them from and the gate
	# judges
	boxes_of : Laid -> List(Labels.Mark)
	boxes_of = |lay| List.join(List.map(lay.shelves, |l| List.map(runs(l), |r| Marks.figure(group_name(r.group), r.box))))

	boxes : Ui.Model, Scene.Measure -> List(Labels.Mark)
	boxes = |model, measure| boxes_of(laid(model, measure))

	# the shapes no text may cover but its own: the chrome's, each card,
	# each control and each dot and icon
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure| {
		lay = laid(model, measure)
		ps = pieces_of(lay)
		List.join([
			Chrome.marks(model),
			boxes_of(lay),
			List.keep_oks(
				ps,
				|pc|
					match pc {
						Field(f) => Ok({ key: "the ${f.key} field", box: f.box })
						Switch(s) => Ok({ key: "the ${s.key} switch", box: s.box })
						Icon(ic) => Ok({ key: "the ${ic.file} icon", box: ic.box })
						Dot(dt) => Ok({ key: "a dot", box: { x: dt.x - Theme.dot_mid_r, y: dt.y - Theme.dot_mid_r, w: 2.0 * Theme.dot_mid_r, h: 2.0 * Theme.dot_mid_r } })
						_ => Err(NoMark)
					},
			),
			List.join(List.map(controls_of(ps), Segmented.marks)),
		])
	}

	# the colour a control's edge wears by its tone
	edge_c : Tone -> Color.Rgba
	edge_c = |t|
		match t {
			Plain => Color.with_alpha(Theme.ink_faint, Theme.a_seg_line)
			Typing => Theme.ink
			Fresh => Theme.highlight_c
			Refused => Theme.alarm_c
		}

	# a box drawn as its edge and the field's ground inside it
	edged : Labels.Rect, F32, Color.Rgba -> List(Marks.Shape)
	edged = |b, w, edge| Marks.edged(b, w, edge, Theme.panel)

	edge_w : Tone -> F32
	edge_w = |t| if (t == Refused or t == Typing) 2.0 else 1.0

	piece_shapes : Piece, F32, F32 -> List(Marks.Shape)
	piece_shapes = |pc, mx, my|
		match pc {
			Field(f) => edged(f.box, edge_w(f.tone), edge_c(f.tone))
			Choice(c) => {
				ring = if (c.tone == Plain) [] else Marks.chip_ring(c.ctl.box, 2.0, edge_c(c.tone))
				List.concat(ring, Segmented.shapes(c.ctl, mx, my))
			}

			Switch(s) => {
				track = if (s.on) Theme.ctl_c else Color.with_alpha(Theme.ink_faint, Theme.a_track)
				ring = if (s.tone == Plain) [] else Marks.capsule({ x: s.box.x - 2.0, y: s.box.y - 2.0, w: s.box.w + 4.0, h: s.box.h + 4.0 }, edge_c(s.tone))
				r = s.box.h / 2.0 - 2.0
				knob_x = if (s.on) s.box.x + s.box.w - 2.0 - r else s.box.x + 2.0 + r
				List.join([ring, Marks.capsule(s.box, track), Marks.disc({ x: knob_x, y: s.box.y + s.box.h / 2.0 }, r, Theme.ink)])
			}

			Icon(_) => []
			Dot(dt) => Marks.dot({ x: dt.x, y: dt.y }, Mid, dt.color)
			Rule(r) => Marks.block(r, Color.with_alpha(Theme.ink_faint, Theme.a_grid))
			Caret(r) => Marks.block(r, Theme.ink)
			Lit(r) => Marks.block(r, Color.with_alpha(Theme.ink, Theme.a_row_hot))
		}

	shapes_of : Ui.Model, Laid, List(Piece) -> List(Marks.Shape)
	shapes_of = |model, lay, ps|
		List.join([
			Marks.boxes(boxes_of(lay)),
			List.join(List.map(ps, |pc| piece_shapes(pc, model.mouse_x, model.mouse_y))),
			List.join(List.map(lay.shelves, |l| Scroll.shapes(scroll_at(l), off_of(l), shown_of(l), List.len(l.blocks)))),
		])

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		lay = laid(model, measure)
		ps = pieces_of(lay)
		Marks.draw!(frame, shapes_of(model, lay, ps))
		List.for_each!(
			ps,
			|pc|
				match pc {
					Icon(ic) =>
						match List.find_first(model.icons, |i| i.name == ic.file) {
							Ok(i) => Marks.icon!(frame, i.tex, ic.box, ic.tint)
							Err(_) => {}
						}

					_ => {}
				},
		)
		Scene.draw!(frame, model, scene_of(model, measure, lay, ps))
		Ok({})
	}
}

# a zone key's words name its zone, and its sport when it carries one
expect Settings.zone_label("hr_z1_max") == "zone 1 to" and Settings.zone_label("hr_z3_max_ride") == "zone 3 to, ride"

# every settable key has words of its own, and every one with a row of its
# own says what it does (the zones and the coordinates say it for their
# group)
expect List.all(ConfigKeys.settable, |s| Settings.label_of(s.key) != "")
expect List.all(["units", "timezone", "utc_offset_minutes", "age", "strength_log_weight", "workout_is_lifting", "weather_place", "coach_panel", "coach_agent", "coach_resume"], |k| Settings.note_of(k) != "")

# each closed set's options are the values core.ConfigKeys names for it,
# the agent's auto first as the key's removal
expect {
	vals = |k| List.map(Settings.options_of(k), |o| o.value)
	vals("units") == ["metric", "imperial"] and vals("strength_log_weight") == ["per_hand", "total"] and vals("coach_agent") == List.prepend(["claude", "codex", "agy", "shell"], "")
}

# an age in words
expect Settings.ago(30) == "just now" and Settings.ago(180) == "3 min ago" and Settings.ago(7200) == "2 h ago" and Settings.ago(200000) == "2 d ago"

# a worked-out threshold's reason and its next step stand apart: the step
# under `next:`, below a gap, never run on from the reason's last line
expect {
	m = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 7.0
	item = { label: "treadmill running", value: "no pace", evidence: "a threshold pace needs two sessions with one", next: "a second session with a 20-minute best sets it", reason_code: "one_best" }
	b = Settings.derived(m, item, Bool.True, 900.0)
	reason = List.keep_if(b.lines, |l| l.text == item.evidence)
	step = List.keep_if(b.lines, |l| l.text == "next: ${item.next}")
	match (List.first(reason), List.first(step)) {
		(Ok(r), Ok(s)) => s.y - r.y >= Settings.next_gap + 1.0
		_ => Bool.False
	}
}
