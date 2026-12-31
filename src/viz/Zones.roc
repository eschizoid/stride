import rr.Color
import rr.Draw
import Chart
import Chrome
import core.Fmt
import core.Say
import core.Sports
import core.ZoneSource
import Db
import Labels
import Marks
import Scene
import Theme
import Wrap
import Ui
import Weeks

Zones :: [].{
	# The weeks tab's zones mode: twelve Monday weeks of the polarized split
	# as share bars. Every bar with polarized time stands the full height of
	# a short plot, its whole being 100% of that week's polarized time,
	# stacked easy at the base, then moderate, then hard. The split counts the
	# sessions the activity_intensity view marks `polarized`, classified by
	# heart-rate zones for every sport (easy Z1-Z2, moderate Z3, hard Z4-Z5)
	# and by power or pace for a session whose heart rate cannot carry it, so
	# a lifting session adds nothing. A session split against an FTP heart
	# rate never judged (`unjudged`) holds no class: how hard it was is not
	# known, so the bars and shares cover the rest, a week's easy row marks a
	# share that leaves such time out with `*` and reads "unknown" when that
	# is all it holds, and the headline, the tiles and the week in focus give
	# those hours as not known. A dashed line crosses the plot at 80%: an
	# easy segment that reaches it holds the 80/20 split. Over the chart a
	# headline says how many full weeks held it and what moved last week, a
	# last week whose sessions carried no heart rate saying so and what
	# splits them, then the hours left out as not known with what settles
	# them, and, when heart-rate zones built from one untested number
	# classified the split, that the easy/moderate boundary is an estimate
	# and what the zones came from; while a week is in focus, the week's own
	# line stands in its place. The key names each class's zones and the 80%
	# line, and the row under it says which zones classified the split: HR
	# zones for every sport, naming the sports whose own zones differ; with
	# zones set and no session in the twelve weeks split by heart rate, that
	# there was no heart rate and the split is power and pace, the key naming
	# the classes alone; or, with none set, that the split comes from power
	# and pace alone; and, while any week holds strength or mobility, that
	# the hours count it and the split does not. Under the bars three rows,
	# each named in the gutter: the week's date, the hours of every session
	# in it, and its easy share, gold under 80%, or "no HR" for a week whose
	# endurance sessions carried no heart rate to split. The current week,
	# until the series covers all seven of its days, is judged by neither:
	# its bar is faded, its hours read "so far" and its share is muted. The
	# key, the note, the scale, the bars and the three rows sit in one card,
	# and under it three tiles: the newest week's hours by class, the twelve
	# weeks' easy share, and why 80/20 (docs/viz.md, "Boxes"). With no week
	# split, the card holds one line saying why and what fills it.

	pad : F32
	pad = 36.0

	# the polarized-training floor: the easy share a full week must reach
	easy_floor : I64
	easy_floor = 80

	# a week's easy share as its row writes it, floored as core Fmt.shares
	# floors it, so 79.9% never reads 80; a dash for a week with no
	# polarized time
	easy_pct : Db.ZoneWeek -> I64
	easy_pct = |w| (Fmt.shares(w.easy, w.moderate, w.hard)).easy

	holds : Db.ZoneWeek -> Bool
	holds = |w| split_s(w) > 0 and easy_pct(w) >= easy_floor

	# a week's easy share in its row's ink: absence and a week still running
	# read muted, a full week short of 80% gold, one that holds it the ink
	verdict : I64, I64, I64 -> Color.Rgba
	verdict = |easy, itot, days|
		if (itot <= 0 or Weeks.partial(days)) (Theme.ink_muted)
		else if (easy * 100 // itot >= easy_floor) (Theme.ink)
		else Theme.gold_c

	# a week's easy row: its share, marked `*` when some of its endurance
	# time is not known (unjudged_s) and the share covers the rest; with no
	# split, `?` when its sessions were split against an unjudged threshold,
	# "no HR" when they carried no heart rate to split, else a dash. The
	# note row says what the two marks mean (marks_note).
	easy_text : Db.ZoneWeek -> Str
	easy_text = |w|
		if (split_s(w) > 0) "${I64.to_str(easy_pct(w))}%${if (w.unjudged_s > 0) "*" else ""}"
		else if (w.unjudged_s > 0) unknown_cell
		else if (w.no_hr_s > 0) no_hr_cell
		else "-"

	unknown_cell : Str
	unknown_cell = "?"

	# what the easy row's two marks mean, said on the note row while any of
	# the twelve weeks holds time whose split is not known
	marks_note : Str
	marks_note = "? = not known, * = partly known"

	no_hr_cell : Str
	no_hr_cell = "no HR"

	hours : I64 -> Str
	hours = Weeks.hours

	# ── the headline ──────────────────────────────────────────────────────
	# How many full weeks with polarized time held 80/20, then the newest
	# full week: its easy share, and below 80% the class that grew most
	# against its share over the other full weeks. With one full week, that
	# week alone; with none, the running week's share so far.
	headline : List(Db.ZoneWeek) -> Str
	headline = |weeks| joined([base_headline(weeks), unknown_text(weeks, [], Bool.True)])

	# the headline's own sentences, without the hours not known
	base_headline : List(Db.ZoneWeek) -> Str
	base_headline = |weeks| {
		full = List.keep_if(weeks, |w| !(Weeks.partial(w.days)) and split_s(w) > 0)
		m = List.len(full)
		held = List.count_if(full, holds)
		finished = List.keep_if(weeks, |w| !(Weeks.partial(w.days)))
		if m == 0 {
			match List.last(weeks) {
				Ok(w) if split_s(w) > 0 => "This week so far is ${I64.to_str(easy_pct(w))}% easy - a week is judged once it ends."
				_ => ""
			}
		} else if m == 1 {
			w = (List.first(full)) ?? { wk: "", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
			"Your one full week was ${I64.to_str(easy_pct(w))}% easy, ${if (holds(w)) "holding" else "short of"} 80/20."
		} else {
			first = "${U64.to_str(held)} of your ${U64.to_str(m)} full weeks ${if (held == 1) "was" else "were"} at least 80% easy."
			match List.last(finished) {
				Ok(last) => "${first} ${last_week(last, List.keep_if(full, |w| w.wk != last.wk))}"
				Err(_) => first
			}
		}
	}

	# sentences joined by a space, the empty ones left out, and nothing when
	# the first is empty: no headline stands on what it leaves out alone
	joined : List(Str) -> Str
	joined = |parts|
		match parts {
			[first, ..] if !(Str.is_empty(first)) => Str.join_with(List.keep_if(parts, |p| !(Str.is_empty(p))), " ")
			_ => ""
		}

	# What the shares leave out, once, when any of the twelve weeks holds
	# endurance time split against an unjudged threshold and other time is split:
	# its hours, why they are not known, naming the sport types of those
	# sessions, and what settles them. With nothing
	# else split the chart is not drawn and the empty card says it
	# (unjudged_empty).
	unknown_text : List(Db.ZoneWeek), List(Str), Bool -> Str
	unknown_text = |weeks, sports, agent| {
		u = List.fold(weeks, 0, |a, w| a + w.unjudged_s)
		if (u <= 0) "" else "${Say.cant_tell("how hard ${Weeks.hours(u)} of these weeks were", "${Sports.no_hard_effort(sports)} to compare them with")}. ${settle(sports, agent)} a heart-rate strap on one hard session settles the two months after it."
	}

	# the hours not known in one clause, the form the headline keeps when its
	# room would squeeze the plot (headlines)
	unknown_short : I64 -> Str
	unknown_short = |u| "stride can't tell how hard ${Weeks.hours(u)} of these weeks were"

	# the one sport the effort names, for "one recent rowing race"; none
	# when it names more than one or none
	one_sport : List(Str) -> Str
	one_sport = |sports| {
		word = Str.drop_suffix(Str.drop_prefix(Sports.hard_effort(sports), "hard "), "effort")
		if (Str.contains(word, " or ")) "" else word
	}

	# What settles the hours not known, in words for an athlete who has not
	# met the term: a told effort fills the 60 days before it (ADR 0032),
	# said as a word to the coach with an agent at hand and as the command
	# without one; a strap's hard session judges the 60-day windows that
	# hold it (ADR 0024), the clause each sentence ends with.
	settle : List(Str), Bool -> Str
	settle = |sports, agent| Say.coach_or(agent, "Tell the coach one recent ${one_sport(sports)}race or best time and that settles the last two months;", "Telling stride one recent ${one_sport(sports)}race or best time settles the last two months - `${tell_for(one_sport(sports))}`;")

	# the step alone, the form a headline short of room keeps
	settle_short : List(Str), Bool -> Str
	settle_short = |sports, agent| Say.coach_or(agent, "Tell the coach one recent ${one_sport(sports)}race or best time.", "Tell stride one recent ${one_sport(sports)}race or best time - `${tell_for(one_sport(sports))}`.")

	# the told effort's command for the sport the words name, with the
	# example effort setup's step gives that sport (core
	# Sports.tell_effort_how), the bare command for any other
	tell_for : Str -> Str
	tell_for = |word|
		if (word == "running ") "stride tell run 5k/25:00"
		else if (word == "cycling ") "stride tell ride 20m/210W"
		else if (word == "rowing ") "stride tell row 5000m/21:40"
		else if (word == "swimming ") "stride tell swim 400m/8:10,200m/3:50"
		else "stride tell"

	# The headline, longest first, ending, while heart rate classified the
	# split under zones built from one untested number (core
	# ZoneSource.estimate, sport by sport), with that the easy/moderate
	# boundary its shares read is an estimate, for which sports when not all,
	# and what their zones came from; then shorter forms of it the layout
	# falls back to, in turn, while a longer one would leave the plot under
	# plot_least. With hours not known: those hours in one clause with the
	# step that settles them, then that clause and the step alone after the
	# weeks' reading, then without that reading, which the tiles still give,
	# then with the estimate in one clause (est_short). With none: the
	# weeks' reading with the estimate in one clause. Every form keeps the
	# step and says when the boundary is estimated, and the tiles still give
	# the hours not known.
	headlines : Ui.Model -> List(Str)
	headlines = |model| {
		weeks = model.weeks.zones
		base = base_headline(weeks)
		est = estimate_text(shown_zones(model))
		short_est = est_short(shown_zones(model))
		u = List.fold(weeks, 0, |a, w| a + w.unjudged_s)
		sports = model.weeks.basis.unjudged_sports
		agent = Chrome.answers(model)
		short = if (u > 0) "${unknown_short(u)}. ${settle(sports, agent)} a heart-rate strap on one hard session settles the two months after it." else ""
		shorter = if (u > 0) "${unknown_short(u)}. ${settle_short(sports, agent)}" else ""
		List.concat(
			[
				joined([base, unknown_text(weeks, sports, agent), est]),
				joined([base, short, est]),
				joined([base, shorter, est]),
			],
			if (u > 0) [joined([shorter, est]), joined([shorter, short_est])] else [joined([base, short_est])],
		)
	}

	# the estimate in one clause, for the shortest headlines: that the
	# boundary is estimated, and for which sports when not all
	est_short : Db.HrZones -> Str
	est_short = |hz|
		match hz {
			Set(z) if List.is_empty(z.estimate.sports) => ""
			Set(z) if z.estimate.all => "The easy/moderate boundary is estimated."
			Set(z) => "The easy/moderate boundary is estimated for ${ZoneSource.sports_named(z.estimate)}."
			_ => ""
		}

	estimate_text : Db.HrZones -> Str
	estimate_text = |hz|
		match hz {
			Set(z) if List.is_empty(z.estimate.sports) => ""
			Set(z) if z.estimate.all => "The easy/moderate boundary is estimated: your ${if (z.estimate.partial) "zone 2 ceiling comes" else "zones come"} from ${z.estimate.words}, not a test."
			Set(z) => "The easy/moderate boundary is estimated for ${ZoneSource.sports_named(z.estimate)}: their ${if (z.estimate.partial) "zone 2 ceilings come" else "zones come"} from ${z.estimate.words}, not a test."
			_ => ""
		}

	# the newest full week against the others' usual moderate and hard
	# shares, the mean of their whole percents
	last_week : Db.ZoneWeek, List(Db.ZoneWeek) -> Str
	last_week = |last, others| {
		e = I64.to_str(easy_pct(last))
		if split_s(last) <= 0 {
			no_split_line(last)
		} else if holds(last) {
			"Last week was ${e}%, holding 80/20."
		} else if List.is_empty(others) {
			"Last week was ${e}% easy."
		} else {
			usual = List.fold(others, 0, |a, w| a + easy_pct(w)) // U64.to_i64_wrap(List.len(others))
			"Last week was ${e}% easy, against ${I64.to_str(usual)}% in the weeks before."
		}
	}

	# the newest full week with no split, by why: its sessions were split
	# against an unjudged threshold, so how hard they were is not known; they
	# carried no heart rate, which a chest strap gives; it held time and none
	# of it endurance; or it held no session
	no_split_line : Db.ZoneWeek -> Str
	no_split_line = |w|
		if (w.unjudged_s > 0) "How hard last week's ${Weeks.hours(w.unjudged_s)} was is not known."
		else if (w.no_hr_s > 0) "Last week's ${Weeks.hours(w.secs)} had no heart rate, so none of it splits into easy, moderate or hard - a heart-rate strap on your sessions fills it."
		else if (w.secs > 0) "Last week had no easy, moderate or hard time."
		else "Last week held no session."

	# ── the tiles ─────────────────────────────────────────────────────────
	# the newest week's hours by class, named "this week so far" while it
	# runs
	newest_label : Db.ZoneWeek -> Str
	newest_label = |w| if (Weeks.partial(w.days)) "this week so far" else "week of ${Weeks.week_label(w.wk)}"

	# its split time by class, then the time whose split is not known; a
	# week with none split says why
	newest_text : Db.ZoneWeek -> Str
	newest_text = |w| {
		unknown = if (w.unjudged_s > 0) ", ${Weeks.hours(w.unjudged_s)} not known" else ""
		if (split_s(w) <= 0 and w.unjudged_s > 0) "${Weeks.hours(w.unjudged_s)}, how hard not known"
		else if (split_s(w) <= 0 and w.no_hr_s > 0) "${Weeks.hours(w.secs)}, no heart rate to split"
		else if (split_s(w) <= 0) "no easy, moderate or hard time"
		else "${Weeks.tenths_of_hour(w.easy)} h easy, ${Weeks.tenths_of_hour(w.moderate)} moderate, ${Weeks.tenths_of_hour(w.hard)} hard${unknown}"
	}

	# the twelve weeks' easy share, the running week's time included, and
	# whether it holds 80/20, gold when it does not, with the hours it
	# leaves out as not known; "not known" when nothing else was split
	overall : List(Db.ZoneWeek) -> { text : Str, color : Color.Rgba }
	overall = |weeks| {
		e = List.fold(weeks, 0, |a, w| a + w.easy)
		m = List.fold(weeks, 0, |a, w| a + w.moderate)
		h = List.fold(weeks, 0, |a, w| a + w.hard)
		p = (Fmt.shares(e, m, h)).easy
		u = List.fold(weeks, 0, |a, w| a + w.unjudged_s)
		left = if (u > 0) ", ${Weeks.hours(u)} not known" else ""
		if (e + m + h <= 0 and u > 0) { text: "not known", color: Theme.ink_muted }
		else if (e + m + h <= 0) { text: "-", color: Theme.ink_muted }
		else if (p >= easy_floor) { text: "${I64.to_str(p)}%, holding 80/20${left}", color: Theme.ink }
		else { text: "${I64.to_str(p)}%, short of 80/20${left}", color: Theme.gold_c }
	}

	why_text : Str
	why_text = "most endurance gains come from easy hours, with a little hard work on top"

	# which zones classified the split, the note row's lead: HR zones for
	# every sport, naming each sport a per-sport key gives zones of its own;
	# with none set, that the split is power and pace alone; nothing when
	# the zones could not be read, which claims neither
	source_note : Db.HrZones -> Str
	source_note = |hz|
		match hz {
			Set(z) => if (List.is_empty(z.overrides)) "split by heart-rate zone" else "split by heart-rate zone, ${Str.join_with(z.overrides, ", ")} zones differ"
			NotSet => "no heart-rate zones set - easy/moderate/hard from power and pace"
			Unread => ""
		}

	# whether the twelve weeks hold a split and none of it came from heart
	# rate: every session in them was split by power or pace, so the key
	# names no zones and the note says where the split came from
	no_hr_split : Db.ZoneBasis -> Bool
	no_hr_split = |b| b.hr == 0 and b.power_pace > 0

	no_hr_text : Str
	no_hr_text = "no heart rate in these 12 weeks - easy/moderate/hard from power and pace"

	# the zones the key reads and the note the row under it carries, for the
	# weeks on screen: a split with no heart rate in it keys the classes
	# alone, as with no zones set
	shown_zones : Ui.Model -> Db.HrZones
	shown_zones = |model| if (no_hr_split(model.weeks.basis)) NotSet else model.weeks.hr_zones

	# A Narrow view's key (Theme.width) names the classes alone, without
	# the heart-rate zones each spans, and its note is cut to one line of the
	# card with three dots
	key_zones : Ui.Model -> Db.HrZones
	key_zones = |model| if (Theme.narrow(model.win.w)) NotSet else shown_zones(model)

	note_line : Ui.Model -> Str
	note_line = |model| Str.join_with(Wrap.fit(shown_note(model), Wrap.cols_for(Theme.right_edge(model.win.w) - Theme.card_pad - inner_x, 6.2), 1), "")

	# the note row's lines: the note wrapped between words to the card's
	# room, every line of it, never cut; the plot starts under the last
	note_lines : Ui.Model, Scene.Measure -> List(Str)
	note_lines = |model, measure| Wrap.to_room(measure, shown_note(model), 10.0, Data, Theme.right_edge(model.win.w) - Theme.card_pad - inner_x)

	note_pitch : F32
	note_pitch = 14.0

	# the note row: which zones classified the split, then, while any of the
	# twelve weeks holds time whose split is not known, what the easy row's
	# marks mean, and while any holds strength, yoga or pilates, that the
	# hours row counts that time and the split does not
	shown_note : Ui.Model -> Str
	shown_note = |model| {
		source =
			match model.weeks.hr_zones {
				Set(_) if no_hr_split(model.weeks.basis) => no_hr_text
				hz => source_note(hz)
			}
		lifted = List.any(model.weeks.zones, |w| w.lift_s > 0)
		unknown = List.any(model.weeks.zones, |w| w.unjudged_s > 0)
		gold = List.any(model.weeks.zones, |w| split_s(w) > 0 and !(holds(w)))
		Str.join_with(List.keep_if([source, if (gold) gold_note else "", if (unknown) marks_note else "", if (lifted) lift_note else ""], |s| !(Str.is_empty(s))), "; ")
	}

	lift_note : Str
	lift_note = "the hours row also counts strength and mobility, which the split leaves out"

	# what an easy share in gold means, while a week shown has one
	gold_note : Str
	gold_note = "gold: under 80% easy"

	# each class's key text, base first: its name, and with zones set the
	# heart-rate zones it spans
	key_texts : Db.HrZones -> List(Str)
	key_texts = |hz|
		match hz {
			Set(_) => ["easy, zones 1-2", "moderate, zone 3", "hard, zones 4-5"]
			_ => List.map(classes, |c| c.name)
		}

	# the key's last entry, the dashed line's
	line_key : Str
	line_key = "80% easy"

	title_text : Str
	title_text = "easy and harder, last 12 weeks"

	hint_text : Str
	hint_text = "zones / load modes   hover or click a week   TAB ${Chrome.tab_word(6)}   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	# the three classes the bar stacks, base first, each with the intensity
	# its colour means
	classes : List({ name : Str, role : Chart.Role })
	classes = [
		{ name: "easy", role: Easy },
		{ name: "moderate", role: Moderate },
		{ name: "hard", role: Hard },
	]

	# the seconds a week's bar and rows count
	split_s : Db.ZoneWeek -> I64
	split_s = |w| w.easy + w.moderate + w.hard

	# the chart's line while its twelve weeks hold no polarized time: the
	# first run while no activity exists, the analyze still owed while none
	# is scored; with no heart-rate zones set, that a session with power or
	# pace fills it, since no heart-rate session splits without zones; with
	# zones set and sessions that carry an average heart rate and no
	# heart-rate stream, that no split can be made of them; with zones set
	# and endurance sessions that carry no heart rate at all, their hours
	# and the strap that splits them; else the session that fills it. Ahead
	# of them all, endurance sessions split against an FTP heart rate never
	# judged: how hard they were is not known, whatever zones are set, and
	# the line says what settles it.
	empty_text : Ui.Model -> Str
	empty_text = |model| {
		no_hr = List.fold(model.weeks.zones, 0, |a, w| a + w.no_hr_s)
		unjudged = List.fold(model.weeks.zones, 0, |a, w| a + w.unjudged_s)
		match model.weeks.hr_zones {
			_ if unjudged > 0 => Chrome.empty_line(model, unjudged_empty(unjudged, model.weeks.basis.unjudged_sports, Chrome.answers(model)))
			NotSet => Chrome.empty_line(model, "no easy, moderate or hard time in the last 12 weeks - no heart-rate zones set, so a session with power or pace fills it")
			_ if model.weeks.basis.avg_only > 0 => Chrome.empty_line(model, avg_only_text)
			_ if no_hr > 0 => Chrome.empty_line(model, no_hr_empty(no_hr))
			_ => Chrome.empty_line(model, "no easy, moderate or hard time in the last 12 weeks - an endurance session with heart rate, power or pace fills it")
		}
	}

	unjudged_empty : I64, List(Str), Bool -> Str
	unjudged_empty = |secs, sports, agent| "${Say.cant_tell("how hard your ${Weeks.hours(secs)} of sessions in the last 12 weeks were", "${Sports.no_hard_effort(sports)} to compare them with")}. ${settle([], agent)} wearing a heart-rate strap for one hard session settles the two months after it."

	no_hr_empty : I64 -> Str
	no_hr_empty = |secs| "no easy, moderate or hard time in the last 12 weeks - your ${Weeks.hours(secs)} of sessions carry no heart rate, so a heart-rate strap on them fills it"

	avg_only_text : Str
	avg_only_text = "no easy, moderate or hard time in 12 weeks - these sessions have an average heart rate, not a second-by-second one, so no split; a session recorded with a heart-rate strap or watch the whole way through fills it"

	# the chart draws once any week holds polarized time
	charted : Ui.Model -> Bool
	charted = |model| List.any(model.weeks.zones, |w| split_s(w) > 0)

	# each class's height on a share bar `h` tall: easy, moderate and hard,
	# base first, together the whole bar; nothing for a week with no
	# polarized time
	segments : Db.ZoneWeek, F32 -> List(F32)
	segments = |w, h| {
		t = split_s(w)
		if t <= 0 {
			[0.0, 0.0, 0.0]
		} else {
			easy = I64.to_f32(w.easy) / I64.to_f32(t) * h
			moderate = I64.to_f32(w.moderate) / I64.to_f32(t) * h
			[easy, moderate, h - easy - moderate]
		}
	}

	# ── the layout, top to bottom ─────────────────────────────────────────
	# The headline's lines from head_y, bare on the panel; under them the
	# figure's card, holding the key at its top, the note row under the
	# key, then the plot, a third of the band the load mode's bars stand in
	# (Weeks.bars_top to Weeks.bars_bot), held between plot_least and
	# plot_max and never past the room left, and the three rows under it;
	# the three tiles stand card_gap under the card. The view's drawing, its
	# scene and the gate read this one layout.
	Tile : { box : Labels.Rect, label : Str, lines : List(Str), size : F32, face : Scene.Face, color : Color.Rgba }

	Layout : { head : List(Str), card : Labels.Rect, key_y : F32, note_y : F32, top : F32, bot : F32, week_y : F32, hours_y : F32, easy_y : F32, tiles : List(Tile) }

	head_y : F32
	head_y = 96.0

	head_size : F32
	head_size = 15.0

	head_pitch : F32
	head_pitch = 20.0

	# the room between the headline's last line and the card
	head_gap : F32
	head_gap = 8.0

	plot_max : F32
	plot_max = 240.0

	plot_least : F32
	plot_least = 110.0

	# the least the plot keeps at any size, the floor the gates hold it to;
	# a Narrow view gives up a tile before the plot goes under it
	plot_floor : F32
	plot_floor = 80.0

	row_size : F32
	row_size = 10.0

	# the three rows under the plot, from its base to the last row's foot
	rows_h : F32
	rows_h = 50.0

	# a tile's label, its lines' drop under the label and their pitch
	tile_label : F32
	tile_label = 10.0

	tile_drop : F32
	tile_drop = 18.0

	tile_pitch : F32
	tile_pitch = 16.0

	tile_line : F32
	tile_line = 12.0

	# where the card's text and the rows' names start: its inner left edge
	inner_x : F32
	inner_x = Theme.edge_l + Theme.card_pad

	# The layout under the longest headline that leaves the plot plot_least
	# tall or more (headlines), else under the shortest
	layout : Ui.Model, Scene.Measure -> Layout
	layout = |model, measure| {
		forms = headlines(model)
		fitting = List.keep_oks(
			forms,
			|t| {
				lay = layout_of(model, measure, t)
				if (lay.bot - lay.top >= plot_least) Ok(lay) else Err(Squeezed)
			},
		)
		match List.first(fitting) {
			Ok(lay) => lay
			Err(_) => layout_of(model, measure, List.last(forms) ?? "")
		}
	}

	layout_of : Ui.Model, Scene.Measure, Str -> Layout
	layout_of = |model, measure, text| {
		win = model.win
		room = Theme.right_edge(win.w) - Theme.edge_l
		head = wrap(measure, text, head_size, Prose, room)
		card_top = head_y + U64.to_f32(U64.max(1, List.len(head))) * head_pitch + head_gap
		key_y = card_top + Theme.card_pad
		note_y = if (Str.is_empty(shown_note(model))) key_y else key_y + 18.0
		top = note_y + 32.0 + U64.to_f32(U64.max(1, List.len(note_lines(model, measure))) - 1) * note_pitch
		newest = (List.last(model.weeks.zones)) ?? { wk: "", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
		o = overall(model.weeks.zones)
		# A Narrow view (Theme.width) keeps the two readings and drops the
		# tile that explains the rule, so each tile keeps a readable width;
		# where the two readings' tiles would leave the plot under
		# plot_floor, it keeps the 12-week share alone, across the content
		all_specs = [
			{ label: newest_label(newest), text: newest_text(newest), size: tile_line, face: Data, color: Theme.ink },
			{ label: "12-week easy share", text: o.text, size: tile_line, face: Data, color: o.color },
			{ label: "why 80/20", text: why_text, size: tile_line, face: Prose, color: Theme.ink_muted },
		]
		share = (Weeks.bars_bot(win.h) - Weeks.bars_top) / 3.0
		tiles_of = |specs| {
			n_tiles = U64.to_f32(List.len(specs))
			tile_w = (room - (n_tiles - 1.0) * Theme.card_gap) / n_tiles
			inner = tile_w - 2.0 * Theme.card_pad
			wrapped = List.map(specs, |s| { s, lines: wrap(measure, s.text, s.size, s.face, inner) })
			most = List.fold(wrapped, 1, |a, c| U64.max(a, List.len(c.lines)))
			tile_h = 2.0 * Theme.card_pad + tile_drop + U64.to_f32(most - 1) * tile_pitch + tile_line
			plot_h = F32.min(F32.min(plot_max, F32.max(plot_least, share)), win.h - Theme.card_floor - tile_h - Theme.card_gap - Theme.card_pad - rows_h - top)
			{ tile_w, wrapped, tile_h, plot_h }
		}
		two = tiles_of(List.take_first(all_specs, 2))
		t = if (!(Theme.narrow(win.w))) tiles_of(all_specs) else if (two.plot_h >= plot_floor) two else tiles_of(List.drop_first(List.take_first(all_specs, 2), 1))
		tile_w = t.tile_w
		wrapped = t.wrapped
		tile_h = t.tile_h
		plot_h = t.plot_h
		bot = top + plot_h
		card = { x: Theme.edge_l, y: card_top, w: room, h: bot + rows_h + Theme.card_pad - card_top }
		tiles_y = card.y + card.h + Theme.card_gap
		tiles = List.map_with_index(wrapped, |c, i| { box: { x: Theme.edge_l + U64.to_f32(i) * (tile_w + Theme.card_gap), y: tiles_y, w: tile_w, h: tile_h }, label: c.s.label, lines: c.lines, size: c.s.size, face: c.s.face, color: c.s.color })
		{ head, card, key_y, note_y, top, bot, week_y: bot + 10.0, hours_y: bot + 25.0, easy_y: bot + 40.0, tiles }
	}

	# With no polarized time in the twelve weeks the card holds the line
	# that says what fills it, wrapped to its room, from under the chip row.
	empty_size : F32
	empty_size = 14.0

	empty_pitch : F32
	empty_pitch = 18.0

	empty_lines : Ui.Model, Scene.Measure -> List(Str)
	empty_lines = |model, measure| {
		f = empty_face(model)
		wrap(measure, empty_text(model), f.size, f.face, Theme.right_edge(model.win.w) - Theme.edge_l - 2.0 * Theme.card_pad)
	}

	# the empty card's face: the lead's, prose at head_size in ink, while it
	# says the hours not known, so that sentence looks the same as the lead
	# that carries it beside a chart; the data face otherwise
	empty_face : Ui.Model -> { size : F32, pitch : F32, face : Scene.Face, color : Color.Rgba }
	empty_face = |model|
		if (List.any(model.weeks.zones, |w| w.unjudged_s > 0)) { size: head_size, pitch: head_pitch, face: Prose, color: Theme.ink } else { size: empty_size, pitch: empty_pitch, face: Data, color: Theme.ink_muted }

	empty_card : Ui.Model, Scene.Measure -> Labels.Rect
	empty_card = |model, measure| {
		n = U64.max(1, List.len(empty_lines(model, measure)))
		{ x: Theme.edge_l, y: Theme.body_top, w: Theme.right_edge(model.win.w) - Theme.edge_l, h: F32.max(2.0 * Theme.card_pad + U64.to_f32(n - 1) * (empty_face(model)).pitch + (empty_face(model)).size, model.win.h - Theme.card_floor - Theme.body_top) }
	}

	# the card and the tiles the view draws, the one list it draws them
	# from and the gate judges
	boxes : Ui.Model, Scene.Measure -> List(Labels.Mark)
	boxes = |model, measure|
		if charted(model) {
			lay = layout(model, measure)
			List.prepend(List.map(lay.tiles, |t| Marks.tile(t.label, t.box)), Marks.figure("zones chart", lay.card))
		} else {
			[Marks.figure("zones chart", empty_card(model, measure))]
		}

	# a line wrapped between words to a width in a face: each line takes the
	# most words that fit, and a word wider than the width stands alone
	wrap : Scene.Measure, Str, F32, Scene.Face, F32 -> List(Str)
	wrap = |measure, s, size, face, room| {
		words = List.keep_if(Str.split_on(s, " "), |w| w != "")
		last = List.fold(
			words,
			{ done: [], cur: "" },
			|acc, w|
				if (acc.cur == "") { ..acc, cur: w }
				else if (measure("${acc.cur} ${w}", size, face) <= room) { ..acc, cur: "${acc.cur} ${w}" }
				else { done: List.append(acc.done, acc.cur), cur: w },
		)
		if (last.cur == "") last.done else List.append(last.done, last.cur)
	}

	# the 80/20 line's height: 80% of the way from the plot's base to its top
	line_y : Layout -> F32
	line_y = |lay| lay.bot - (lay.bot - lay.top) * I64.to_f32(easy_floor) / 100.0

	line_box : Layout, { w : F32, h : F32 } -> Labels.Rect
	line_box = |lay, win| { x: Weeks.plot_left - 2.0, y: line_y(lay) - 1.0, w: Weeks.plot_right(win.w) - Weeks.plot_left + 2.0, h: 2.0 }

	# The share scale: a bar's base is none of its week's split and its top
	# the whole of it. The axis names the base, the 80/20 line and the top,
	# the percent once, on the top.
	share_scale : Chart.Scale
	share_scale = { lo: 0.0, hi: 100.0 }

	plot_box : Layout, { w : F32, h : F32 } -> Labels.Rect
	plot_box = |lay, win| { x: Weeks.plot_left, y: lay.top, w: Weeks.plot_right(win.w) - Weeks.plot_left, h: lay.bot - lay.top }

	ticks : Layout, { w : F32, h : F32 } -> List(Chart.Tick)
	ticks = |lay, win| Chart.ticks_at(share_scale, plot_box(lay, win), [0.0, I64.to_f32(easy_floor), 100.0], Percent)

	Bar : { w : Db.ZoneWeek, i : U64, cx : F32, box : Labels.Rect }

	# each week's bar on screen: its slot's centre and its body, the full
	# plot for a week with polarized time or with hours whose split is not
	# known (`unknown_week`), and a 3px stub for one with neither
	bars_of : List(Db.ZoneWeek), { w : F32, h : F32 }, Layout -> List(Bar)
	bars_of = |weeks, win, lay| {
		n = List.len(weeks)
		bw = Weeks.bar_w(win.w, n)
		List.map_with_index(
			weeks,
			|w, i| {
				cx = Weeks.slot_cx(win.w, n, i)
				box = if (split_s(w) > 0 or unknown_week(w)) { x: cx - bw / 2.0, y: lay.top, w: bw, h: lay.bot - lay.top } else { x: cx - bw / 2.0, y: lay.bot - 3.0, w: bw, h: 3.0 }
				{ w, i, cx, box }
			},
		)
	}

	# a week with hours whose split is not known and no split time: it draws
	# an outline the plot's full height, never the stub of a week with none
	# (ADR 0009), its `?` under it
	unknown_week : Db.ZoneWeek -> Bool
	unknown_week = |w| split_s(w) <= 0 and w.unjudged_s > 0

	bars : Ui.Model, Scene.Measure -> List(Bar)
	bars = |model, measure| bars_of(model.weeks.zones, model.win, layout(model, measure))

	# the bars with room under them for their date, hours and easy share
	# (Chart.roomy_right, from the newest week, judged by the widest of the
	# three), so a plot too narrow for every week labels every other
	labelled : Ui.Model, Scene.Measure, Layout -> List(Bar)
	labelled = |model, measure, lay| {
		all_bars = bars_of(model.weeks.zones, model.win, lay)
		widest = |b| {
			ws = [Weeks.week_label(b.w.wk), hours_text(b.w, so_far_fits(model, measure, b.w)), easy_text(b.w)]
			List.fold(ws, "", |a, t| if (measure(t, row_size, Data) > measure(a, row_size, Data)) t else a)
		}
		kept = List.map(Chart.roomy_right(measure, List.map(all_bars, |b| { x: b.cx, label: widest(b) }), row_size), |t| t.x)
		List.keep_if(all_bars, |b| List.contains(kept, b.cx))
	}

	# The hours row's text for a week: every session's hours to the tenth
	# (Weeks.week_secs), with or without heart rate, unit left to the row's
	# name; the running week's carries "so far" when that fits its slot,
	# else the words stand over its bar.
	hours_text : Db.ZoneWeek, Bool -> Str
	hours_text = |w, roomy|
		if (Weeks.partial(w.days) and roomy) "${Weeks.tenths_of_hour(Weeks.week_secs(w))} so far"
		else Weeks.tenths_of_hour(Weeks.week_secs(w))

	# whether a running week's hours and "so far" fit its slot
	so_far_fits : Ui.Model, Scene.Measure, Db.ZoneWeek -> Bool
	so_far_fits = |model, measure, w| measure(hours_text(w, Bool.True), row_size, Data) <= Weeks.slot_w(model.win.w, List.len(model.weeks.zones)) - 4.0

	row_names : List(Str)
	row_names = ["week", "hours", "easy"]

	# the class key on its own row (Layout.key_y): each swatch and its text
	# (Marks' keys), the next swatch 14px past the text's end; last the 80%
	# line's dashed swatch, a key line long
	KeyItem : { name : Str, text : Str, color : Color.Rgba, swatch : Labels.Rect, text_x : F32, line : Bool }

	key_row : Db.HrZones, Scene.Measure, F32 -> List(KeyItem)
	key_row = |hz, measure, key_y|
		List.fold(
			List.append(List.map2(classes, key_texts(hz), |c, t| { name: c.name, t, color: Chart.color(c.role), line: Bool.False }), { name: "80% line", t: line_key, color: Theme.ink_faint, line: Bool.True }),
			{ x: inner_x, row: [] },
			|acc, e| {
				w = measure(e.t, 10.0, Data)
				box = if (e.line) Marks.swatch_line_box(acc.x, key_y, 10.0) else Marks.swatch_box(acc.x, key_y, 10.0)
				text_x = Marks.label_x(box)
				{ x: text_x + w + 14.0, row: List.append(acc.row, { name: e.name, text: e.t, color: e.color, swatch: box, text_x, line: e.line }) }
			},
		).row

	# ── every string the view writes, placed ───────────────────────────────
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| Labels.place(texts(model, measure), obstacles(model, measure))

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |model, measure| {
		win_w = model.win.w
		panel = Labels.panel(model.win)
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		head = if (Weeks.tight(win_w)) [] else [fix(Scene.prepared(model.weeks.zones_title, title_text, 15.0, Prose, ink_muted), Weeks.title_x, 70.0, Left, panel)]
		chart =
			if !(charted(model)) {
				# the empty chart's line, inside its card, wrapped to its room
				card = empty_card(model, measure)
				List.map_with_index(empty_lines(model, measure), |l, i| fix(if ((empty_face(model)).face == Prose) Scene.prose(l, (empty_face(model)).size, (empty_face(model)).color) else Scene.data(l, empty_size, ink_muted), inner_x, card.y + Theme.card_pad + U64.to_f32(i) * (empty_face(model)).pitch, Left, card))
			} else {
				lay = layout(model, measure)
				card = lay.card
				# the headline, or the week in focus in its place, bare on the
				# panel over the card
				top_line =
					if (Weeks.focus_week(model) != "") Weeks.focus_texts(model, measure)
					else List.map_with_index(lay.head, |l, i| fix(Scene.prose(l, head_size, Theme.ink), Theme.edge_l, head_y + U64.to_f32(i) * head_pitch, Left, panel))
				# under every bar with room for them (labelled) its date, its hours
				# and its easy share; over the running week's bar "so far" when its
				# hours row has no room
				per_bar = List.join(
					List.map(
						labelled(model, measure, lay),
						|b| {
							roomy = so_far_fits(model, measure, b.w)
							List.join([
								[
									fix(Scene.data(Weeks.week_label(b.w.wk), row_size, ink_faint), b.cx, lay.week_y, Center, card),
									fix(Scene.data(hours_text(b.w, roomy), row_size, ink_faint), b.cx, lay.hours_y, Center, card),
									fix(Scene.data(easy_text(b.w), row_size, verdict(b.w.easy, split_s(b.w), b.w.days)), b.cx, lay.easy_y, Center, card),
								],
								if (Weeks.partial(b.w.days) and !roomy) [fix(Scene.data("so far", row_size, ink_faint), b.cx, b.box.y - 14.0, Center, card)] else [],
							])
						},
					),
				)
				names = List.map2(row_names, [lay.week_y, lay.hours_y, lay.easy_y], |n, y| fix(Scene.data(n, row_size, ink_faint), inner_x, y, Left, card))
				# each tile: its label, then its lines
				tiles = List.join(
					List.map(
						lay.tiles,
						|t| List.prepend(
							List.map_with_index(t.lines, |l, i| fix((if (t.face == Data) Scene.data(l, t.size, t.color) else Scene.prose(l, t.size, t.color)), t.box.x + Theme.card_pad, t.box.y + Theme.card_pad + tile_drop + U64.to_f32(i) * tile_pitch, Left, t.box)),
							fix(Scene.data(t.label, tile_label, ink_faint), t.box.x + Theme.card_pad, t.box.y + Theme.card_pad, Left, t.box),
						),
					),
				)
				List.join([
					top_line,
					# the share scale, in the gutter inside the card
					Chart.tick_texts(measure, ticks(lay, model.win), plot_box(lay, model.win), 1, card),
					# which zones classified the split, on the row under the key
					List.map_with_index(note_lines(model, measure), |l, i| fix(Scene.data(l, 10.0, ink_faint), inner_x, lay.note_y + U64.to_f32(i) * note_pitch, Left, card)),
					List.map(key_row(key_zones(model), measure, lay.key_y), |k| fix(Scene.data(k.text, 10.0, ink_faint), k.text_x, lay.key_y, Left, card)),
					names,
					per_bar,
					tiles,
				])
			}
		foot = Chrome.foot(model, measure, hint_text)
		List.join([head, chart, foot, Weeks.chip_texts(model, measure)])
	}

	# what the placer keeps text off: the chrome, the swatches, the bars and
	# the line; never the card or the tiles, which the text is written in
	obstacles : Ui.Model, Scene.Measure -> Labels.Obstacles
	obstacles = |model, measure| {
		inside = boxes(model, measure)
		{ boxes: List.concat(Chrome.boxes(model, measure), List.keep_oks(marks(model, measure), |m| if (List.any(inside, |b| Labels.same(b.box, m.box))) Err(Box) else Ok(m.box))), segs: [] }
	}

	# the shapes no text may cover but its own: the pills, the mode chips,
	# the card and the tiles, the key's swatches, every bar, and the 80/20
	# line
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure|
		if charted(model) {
			lay = layout(model, measure)
			List.join([
				Chrome.marks(model),
				Weeks.chip_marks,
				boxes(model, measure),
				[{ key: "the 80/20 line", box: line_box(lay, model.win) }],
				List.map(key_row(key_zones(model), measure, lay.key_y), |k| { key: "the ${k.name} swatch", box: k.swatch }),
				List.map(bars_of(model.weeks.zones, model.win, lay), |b| { key: "the ${b.w.wk} bar", box: b.box }),
			])
		} else {
			List.join([Chrome.marks(model), Weeks.chip_marks, boxes(model, measure)])
		}

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		Marks.draw!(frame, shapes(model, measure))
		Scene.draw!(frame, model, scene(model, measure))
		Ok({})
	}

	# the marks under the text: the card, the tiles and the key's swatches,
	# then the chart: the baseline, each week's stack (an outline for hours
	# whose split is not known, a stub with neither), and the 80/20 line over them, ticked across every
	# stack it crosses, its dashed swatch in the key. The week in focus is
	# brightest; the running week is faded.
	shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	shapes = |model, measure| {
		cards = Marks.boxes(boxes(model, measure))
		if charted(model) {
			lay = layout(model, measure)
			focus = Weeks.focus_week(model)
			bs = bars_of(model.weeks.zones, model.win, lay)
			split = List.keep_if(bs, |b| split_s(b.w) > 0)
			keys = key_row(key_zones(model), measure, lay.key_y)
			List.join([
				cards,
				List.join(List.map(focus_band(focus, bs, lay), |b| Marks.round(b, Theme.chip_r, Theme.glow_c))),
				List.join(List.map(List.keep_if(keys, |k| !(k.line)), |k| Marks.swatch_bar(k.swatch, k.color))),
				Chart.shapes(List.concat(series(split, List.keep_if(bs, |b| unknown_week(b.w)), List.keep_if(bs, |b| split_s(b.w) <= 0 and !(unknown_week(b.w))), focus, model.win, lay), List.map(List.keep_if(keys, |k| k.line), |k| Reference({ y: k.swatch.y + k.swatch.h / 2.0, x0: k.swatch.x, x1: k.swatch.x + k.swatch.w, spans: [] })))),
			])
		} else {
			cards
		}
	}

	# the picked week's column, glowing behind its bar and its three label
	# rows, so the chart shows which week the line over it reads; none with no
	# week in focus
	focus_band : Str, List(Bar), Layout -> List(Labels.Rect)
	focus_band = |focus, bs, lay|
		List.map(List.keep_if(bs, |b| focus != "" and b.w.wk == focus), |b| { x: b.box.x - band_pad, y: lay.top - band_pad, w: b.box.w + 2.0 * band_pad, h: lay.easy_y + row_size + band_pad - (lay.top - band_pad) })

	band_pad : F32
	band_pad = 6.0

	# the chart as the chart module draws it, from the bars with polarized
	# time, the bars of hours not known, in faint ink, and the bars with neither
	series : List(Bar), List(Bar), List(Bar), Str, { w : F32, h : F32 }, Layout -> List(Chart.Series)
	series = |split, unknowns, none, focus, win, lay| [
		Baseline({ x0: Weeks.plot_left, x1: Weeks.plot_right(win.w), y: lay.bot }),
		Stacks({ stacks: List.map(split, |b| { box: b.box, parts: List.map2(segments(b.w, b.box.h), classes, |seg, c| { len: seg, role: c.role }), stress: Weeks.stress(b.w.wk, focus, b.w.days) }) }),
		Planned({ boxes: List.map(unknowns, |b| b.box), role: Rug }),
		Stubs({ boxes: List.map(none, |b| b.box) }),
		Reference({ y: line_y(lay), x0: Weeks.plot_left, x1: Weeks.plot_right(win.w), spans: List.map(split, |b| { x0: b.box.x, x1: b.box.x + b.box.w }) }),
	]

	# twelve Monday weeks of a real athlete's zone and polarized seconds and
	# session counts, the newest five days into its week. Every polarized
	# session but a few carries a heart-rate stream, so most weeks' easy is
	# their z1+z2; lifting sessions count zone time but no polarized time.
	real_weeks : List(Db.ZoneWeek)
	real_weeks = [
		{ wk: "2026-09-14", days: 7, z1: 4486, z2: 6593, z3: 6970, z4: 1657, z5: 487, easy: 8371, moderate: 6959, hard: 2144, sessions: 5, easy_sessions: 3, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 },
		{ wk: "2026-09-21", days: 7, z1: 10259, z2: 16515, z3: 4077, z4: 1058, z5: 0, easy: 23397, moderate: 4056, hard: 1058, sessions: 6, easy_sessions: 4, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 },
		{ wk: "2026-09-28", days: 7, z1: 13406, z2: 7900, z3: 1709, z4: 3579, z5: 625, easy: 18324, moderate: 1584, hard: 4204, sessions: 5, easy_sessions: 3, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 },
		{ wk: "2026-10-05", days: 7, z1: 9391, z2: 8810, z3: 714, z4: 146, z5: 0, easy: 18201, moderate: 714, hard: 146, sessions: 4, easy_sessions: 4, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 },
		{ wk: "2026-10-12", days: 7, z1: 8371, z2: 10767, z3: 2022, z4: 1065, z5: 102, easy: 12499, moderate: 2022, hard: 1167, sessions: 2, easy_sessions: 1, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 },
		{ wk: "2026-10-19", days: 7, z1: 14204, z2: 8179, z3: 3980, z4: 3761, z5: 0, easy: 18918, moderate: 3971, hard: 3761, sessions: 6, easy_sessions: 3, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 },
		{ wk: "2026-10-26", days: 7, z1: 4818, z2: 3228, z3: 1851, z4: 1715, z5: 184, easy: 4683, moderate: 1851, hard: 1899, sessions: 2, easy_sessions: 1, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 },
		{ wk: "2026-11-02", days: 7, z1: 13188, z2: 8494, z3: 2785, z4: 1554, z5: 0, easy: 21682, moderate: 2785, hard: 1554, sessions: 6, easy_sessions: 5, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 },
		{ wk: "2026-11-09", days: 7, z1: 15365, z2: 18176, z3: 1550, z4: 1719, z5: 1169, easy: 26334, moderate: 1345, hard: 2888, sessions: 4, easy_sessions: 3, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 },
		{ wk: "2026-11-16", days: 7, z1: 8460, z2: 5513, z3: 1696, z4: 1029, z5: 0, easy: 13973, moderate: 1696, hard: 1029, sessions: 5, easy_sessions: 4, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 },
		{ wk: "2026-11-23", days: 7, z1: 13308, z2: 22227, z3: 4309, z4: 294, z5: 0, easy: 29151, moderate: 4130, hard: 238, sessions: 4, easy_sessions: 4, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 },
		{ wk: "2026-11-30", days: 5, z1: 2050, z2: 7411, z3: 1394, z4: 1760, z5: 30, easy: 9461, moderate: 1394, hard: 1790, sessions: 4, easy_sessions: 3, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 },
	]

	# a fixed layout for the pure expects: the plot from 160 to 380
	test_layout : Layout
	test_layout = { head: [], card: { x: 36.0, y: 104.0, w: 904.0, h: 342.0 }, key_y: 120.0, note_y: 138.0, top: 160.0, bot: 380.0, week_y: 390.0, hours_y: 405.0, easy_y: 420.0, tiles: [] }
}

# a full week at the floor holds 80/20 and reads in the ink, one point under
# reads gold, and a week still running or with no split is muted
expect Zones.easy_floor == 80
expect Zones.verdict(80, 100, 7) == Theme.ink
expect Zones.verdict(79, 100, 7) == Theme.gold_c
expect Zones.verdict(39, 100, 3) == Theme.ink_muted
expect Zones.verdict(95, 100, 6) == Theme.ink_muted
expect Zones.verdict(0, 0, 7) == Theme.ink_muted

# a week's easy share is floored, so 79.99% reads 79, and a week with no
# polarized time reads a dash, never a measured-looking 0%
expect {
	wk = |e, m, h| { wk: "2026-11-23", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: e, moderate: m, hard: h, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
	Zones.easy_text(wk(8000, 0, 2000)) == "80%"
		and Zones.easy_text(wk(7999, 1, 2000)) == "79%"
		and Zones.easy_text(wk(0, 0, 0)) == "-"
		and Zones.holds(wk(8000, 0, 2000)) and !(Zones.holds(wk(7999, 1, 2000))) and !(Zones.holds(wk(0, 0, 0)))
}

# The headline over the real weeks: of the eleven full weeks, those whose
# easy share reaches 80% are counted, and the newest full week, 11-23, at
# 86% holds 80/20.
expect {
	full = List.keep_if(Zones.real_weeks, |w| w.days == 7)
	held = List.count_if(full, Zones.holds)
	Zones.headline(Zones.real_weeks) == "${U64.to_str(held)} of your 11 full weeks were at least 80% easy. Last week was 86%, holding 80/20."
		and held == 6
}

# Below 80%, the headline gives last week's easy share beside the mean of
# the other full weeks', both numbers and no verdict on them; a newest full week with no split says so; one full week
# reads alone; and with no full week the running week reads its share so
# far, or nothing with no split at all.
expect {
	wk = |d, e, m, h, days| { wk: d, days, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: e, moderate: m, hard: h, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
	base = [wk("2026-11-02", 85, 10, 5, 7), wk("2026-11-09", 85, 10, 5, 7)]
	Zones.headline(List.append(base, wk("2026-11-16", 70, 25, 5, 7))) == "2 of your 3 full weeks were at least 80% easy. Last week was 70% easy, against 85% in the weeks before."
		and Zones.headline([wk("2026-10-26", 30, 44, 26, 7), wk("2026-11-02", 28, 46, 26, 7), wk("2026-11-09", 23, 47, 30, 7), wk("2026-11-16", 26, 47, 27, 7)]) == "0 of your 4 full weeks were at least 80% easy. Last week was 26% easy, against 27% in the weeks before."
		and Zones.headline(List.concat(base, [wk("2026-11-16", 0, 0, 0, 7), wk("2026-11-23", 50, 50, 0, 3)])) == "2 of your 2 full weeks were at least 80% easy. Last week held no session."
		and Zones.headline([wk("2026-11-16", 70, 25, 5, 7), wk("2026-11-23", 90, 10, 0, 2)]) == "Your one full week was 70% easy, short of 80/20."
		and Zones.headline([wk("2026-11-23", 90, 10, 0, 2)]) == "This week so far is 90% easy - a week is judged once it ends."
		and Zones.headline([wk("2026-11-23", 0, 0, 0, 2)]) == ""
		and Zones.headline([wk("2026-11-09", 85, 10, 5, 7), wk("2026-11-16", 80, 15, 5, 7)]) == "2 of your 2 full weeks were at least 80% easy. Last week was 80%, holding 80/20."
}

# the tiles: the running week's hours by class under "this week so far", a
# finished newest week under its date, the twelve weeks' share with the
# running week's time in it, gold short of 80/20
expect {
	run = (List.last(Zones.real_weeks)) ?? { wk: "", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
	o = Zones.overall(Zones.real_weeks)
	e = List.fold(Zones.real_weeks, 0, |a, w| a + w.easy)
	t = List.fold(Zones.real_weeks, 0, |a, w| a + Zones.split_s(w))
	Zones.newest_label(run) == "this week so far"
		and Zones.newest_text(run) == "2.6 h easy, 0.4 moderate, 0.5 hard"
		and Zones.newest_label({ ..run, days: 7 }) == "week of 11-30"
		and o.text == "${I64.to_str(e * 100 // t)}%, short of 80/20" and o.color == Theme.gold_c
		and (Zones.overall([{ ..run, easy: 900, moderate: 50, hard: 50 }])).text == "90%, holding 80/20"
		and (Zones.overall([{ ..run, easy: 0, moderate: 0, hard: 0 }])).text == "-"
}

# every real week is a share bar: it stands the whole plot, from its top to
# its base, its three segments stack to exactly its height, and its easy
# segment's share of the bar floors to its easy row's share
expect {
	lay = Zones.test_layout
	bs = Zones.bars_of(Zones.real_weeks, { w: 980.0, h: 600.0 }, lay)
	h = lay.bot - lay.top
	List.len(bs) == 12
		and List.all(
			bs,
			|b| {
				segs = Zones.segments(b.w, b.box.h)
				easy_h = (List.first(segs)) ?? 0.0
				stack = List.fold(segs, 0.0, |a, s| a + s)
				e = b.w.easy * 100 // Zones.split_s(b.w)
				share = easy_h / b.box.h * 100.0
				(b.box.h - h).abs() < 0.01
					and (b.box.y - lay.top).abs() < 0.01
					and (stack - b.box.h).abs() < 0.01
					and share >= I64.to_f32(e) and share < I64.to_f32(e + 1)
					and Zones.easy_text(b.w) == "${I64.to_str(e)}%"
			},
		)
}

# the 80/20 line is the verdict drawn: it crosses the plot at 80% of its
# height, and on every real finished week, some of which hold the split
# and some break it, the easy segment reaches the line exactly when the
# week holds 80/20
expect {
	lay = Zones.test_layout
	bs = Zones.bars_of(Zones.real_weeks, { w: 980.0, h: 600.0 }, lay)
	finished = List.keep_if(bs, |b| !(Weeks.partial(b.w.days)))
	reaches = |b| lay.bot - ((List.first(Zones.segments(b.w, b.box.h))) ?? 0.0) <= Zones.line_y(lay)
	List.len(finished) == 11
		and List.any(finished, |b| Zones.holds(b.w))
		and List.any(finished, |b| !(Zones.holds(b.w)))
		and List.all(finished, |b| reaches(b) == Zones.holds(b.w))
		and ((lay.bot - Zones.line_y(lay)) / (lay.bot - lay.top) - 0.8).abs() < 0.0001
		and ((Zones.line_box(lay, { w: 980.0, h: 600.0 })).y + 1.0 - Zones.line_y(lay)).abs() < 0.01
}

# a week of strength sessions alone, with zone time and no polarized time,
# keeps a 3px stub at the base, draws no segment and reads neither 0% nor
# 100% easy
expect {
	lay = Zones.test_layout
	lift = { wk: "2026-11-16", days: 7, z1: 1800, z2: 1200, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
	ride = { wk: "2026-11-23", days: 7, z1: 600, z2: 3000, z3: 0, z4: 0, z5: 0, easy: 3600, moderate: 0, hard: 0, sessions: 1, easy_sessions: 1, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
	bs = Zones.bars_of([lift, ride], { w: 980.0, h: 600.0 }, lay)
	stub = ((List.first(bs)) ?? { w: lift, i: 0, cx: 0.0, box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 } }).box
	List.all(Zones.segments(lift, 300.0), |s| s.abs() < 0.001)
		and (stub.h - 3.0).abs() < 0.001
		and (stub.y + stub.h - lay.bot).abs() < 0.001
		and Zones.verdict(lift.easy, Zones.split_s(lift), 7) == Theme.ink_muted
		and Zones.easy_text(lift) == "-"
		and Zones.easy_text(ride) == "100%"
}

# a week of hours whose split is not known draws an outline the plot's full
# height, never the stub a week with no hours keeps, so absence does not
# read as zero; its `?` stays under it
expect {
	lay = Zones.test_layout
	win = { w: 980.0, h: 600.0 }
	base = { wk: "2026-11-09", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
	empty = base
	unknown = { ..base, wk: "2026-11-16", secs: 8280, unjudged_s: 8280 }
	ride = { ..base, wk: "2026-11-23", z2: 3600, easy: 3600, sessions: 1, easy_sessions: 1, secs: 3600 }
	bs = Zones.bars_of([empty, unknown, ride], win, lay)
	boxes = List.map(bs, |b| b.box)
	full = lay.bot - lay.top
	split = List.keep_if(bs, |b| Zones.split_s(b.w) > 0)
	unknowns = List.keep_if(bs, |b| Zones.unknown_week(b.w))
	none = List.keep_if(bs, |b| Zones.split_s(b.w) <= 0 and !(Zones.unknown_week(b.w)))
	match (boxes, Zones.series(split, unknowns, none, "", win, lay)) {
		([e, u, _], [Baseline(_), Stacks(st), Planned(p), Stubs(s), Reference(_)]) =>
			(e.h - 3.0).abs() < 0.001
				and (u.h - full).abs() < 0.001
				and (u.y - lay.top).abs() < 0.001
				and p.boxes == [u]
				and p.role == Rug
				and s.boxes == [e]
				and List.len(st.stacks) == 1
				and Zones.easy_text(unknown) == Zones.unknown_cell
		_ => Bool.False
	}
}

# the hours row reads a week's hours to the tenth, the running week's with
# "so far" after it while its slot has room
expect {
	w = { wk: "2026-11-30", days: 4, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 9000, moderate: 1800, hard: 1800, sessions: 0, easy_sessions: 0, secs: 12600, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
	Zones.hours_text(w, Bool.True) == "3.5 so far" and Zones.hours_text(w, Bool.False) == "3.5" and Zones.hours_text({ ..w, days: 7 }, Bool.True) == "3.5"
}

# The hours row counts every session's time, a strapless swim's and a
# lift's with the strapped ones', never the split's alone; a week whose
# endurance time carried no heart rate reads "no HR" in its easy row and
# says so in its line, its tile and the headline, with the strap that
# splits it, never 0.0 hours or no easy, moderate or hard time; a week
# of lifting alone still reads that it holds no endurance time.
expect {
	two = { wk: "2026-11-30", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0, secs: 5040, no_hr_s: 5040, unjudged_s: 0, lift_s: 0 }
	mixed = { ..two, wk: "2026-11-23", easy: 1500, sessions: 1, easy_sessions: 1, secs: 4500, no_hr_s: 3000 }
	lift = { ..two, wk: "2026-11-16", no_hr_s: 0, secs: 2700 }
	base = [{ ..mixed, wk: "2026-11-02" }, { ..mixed, wk: "2026-11-09" }]
	Zones.hours_text(two, Bool.True) == "1.4"
		and Zones.easy_text(two) == "no HR"
		and Zones.verdict(two.easy, Zones.split_s(two), two.days) == Theme.ink_muted
		and Weeks.week_line(two.wk, [two], []) == "week of 11-30: 1.4 h, no heart rate"
		and Zones.newest_text(two) == "1.4 h, no heart rate to split"
		and Zones.headline(List.append(base, two)) == "2 of your 2 full weeks were at least 80% easy. Last week's 1.4 h had no heart rate, so none of it splits into easy, moderate or hard - a heart-rate strap on your sessions fills it."
		and Zones.hours_text(mixed, Bool.True) == "1.3"
		and Zones.easy_text(mixed) == "100%"
		and Weeks.week_line(mixed.wk, [mixed], []) == "week of 11-23: 1.3 h, 100% easy, 0.8 h no heart rate"
		and Zones.hours_text(lift, Bool.True) == "0.8"
		and Zones.easy_text(lift) == "-"
		and Weeks.week_line(lift.wk, [lift], []) == "week of 11-16: 0.8 h, no easy, moderate or hard time"
		and Zones.headline(List.append(base, lift)) == "2 of your 2 full weeks were at least 80% easy. Last week had no easy, moderate or hard time."
		and Zones.headline(List.append(base, { ..lift, secs: 0 })) == "2 of your 2 full weeks were at least 80% easy. Last week held no session."
}

# the key names each class's zones while heart-rate zones classify the
# split, and the classes alone without them
expect Zones.key_texts(Set({ z2_max: 147.0, z3_max: 158.0, overrides: [], estimate: ZoneSource.none })) == ["easy, zones 1-2", "moderate, zone 3", "hard, zones 4-5"]
expect Zones.key_texts(NotSet) == ["easy", "moderate", "hard"] and Zones.key_texts(Unread) == ["easy", "moderate", "hard"]

# the note row says which zones classified the split: HR zones for every
# sport, the sports with their own zones named, or plainly that no zones are
# set and the split is power and pace; nothing when the zones were not read
expect Zones.source_note(Set({ z2_max: 147.0, z3_max: 158.0, overrides: [], estimate: ZoneSource.none })) == "split by heart-rate zone"
expect Zones.source_note(Set({ z2_max: 147.0, z3_max: 158.0, overrides: ["ride", "rowing"], estimate: ZoneSource.none })) == "split by heart-rate zone, ride, rowing zones differ"
expect Zones.source_note(NotSet) == "no heart-rate zones set - easy/moderate/hard from power and pace"
expect Zones.source_note(Unread) == ""

# every legend and card string is ASCII, the only glyphs the window's fonts
# draw
expect {
	set = Set({ z2_max: 147.0, z3_max: 158.0, overrides: ["ride"], estimate: ZoneSource.none })
	strs = List.join([Zones.key_texts(set), [Zones.line_key, Zones.why_text, Zones.headline(Zones.real_weeks), Zones.source_note(set), Zones.source_note(NotSet)]])
	List.all(strs, |s| List.all(Str.to_utf8(s), |b| b < 128))
}

# a week 81.5% easy, 16.5% moderate and 2% hard reads 81% in its row and
# easy 81% in the header line, the shares `stride review` prints for the
# same week ("easy 81%  moderate 17%  hard 2%", pinned in the e2e suite);
# its 17244 s read 4.8, the nearest tenth, as the CLI rounds hours
expect {
	w = { wk: "2026-11-16", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 14054, moderate: 2845, hard: 345, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
	Zones.easy_text(w) == "81%" and Zones.hours_text(w, Bool.True) == "4.8" and Weeks.week_line("2026-11-16", [w], []) == "week of 11-16: 4.8 h, 81% easy"
}

# The axis names the base, the 80/20 line and the top, the percent once,
# on the top: the 80 at the line's height and the 100 % at the bars' top.
expect {
	lay = Zones.test_layout
	win = { w: 980.0, h: 600.0 }
	ts = Zones.ticks(lay, win)
	List.map(ts, |t| t.label) == ["0", "80", "100 %"]
		and List.map2(List.map(ts, |t| t.y), [lay.bot, Zones.line_y(lay), lay.top], |a, b| (a - b).abs() < 0.01) == [Bool.True, Bool.True, Bool.True]
}

# Each week with polarized time is one stack of easy, moderate and hard,
# base first, through the chart module: the week in focus at full strength,
# the running week faded, the rest plain; a week without is a stub, and the
# 80/20 line is ticked across every stack.
expect {
	lay = Zones.test_layout
	win = { w: 980.0, h: 600.0 }
	bs = Zones.bars_of(Zones.real_weeks, win, lay)
	match Zones.series(bs, [], [], "2026-10-05", win, lay) {
		[Baseline(_), Stacks(st), Planned(_), Stubs(u), Reference(r)] =>
			List.len(st.stacks) == 12
				and List.all(st.stacks, |k| List.map(k.parts, |p| p.role) == [Easy, Moderate, Hard])
				and List.map(st.stacks, |k| k.stress) == List.join([List.repeat(Plain, 3), [Focus], List.repeat(Plain, 7), [Running]])
				and List.is_empty(u.boxes)
				and List.len(r.spans) == 12
		_ => Bool.False
	}
}

# zones built from one untested number name the estimated easy/moderate
# boundary and its source, for every sport heart rate split or for the
# sports named, the zone 2 ceiling alone when zones 3 and 4 were set by
# hand, by full-string equality; tested zones, zones set by hand and no
# zones name none
expect {
	g = ZoneSource.bounds_of_threshold(ZoneSource.threshold_from_max(180))
	z = |est| Set({ z2_max: 147.0, z3_max: 158.0, overrides: [], estimate: est })
	hand = [{ n: 1, sport: "ride", v: 120 }, { n: 2, sport: "ride", v: 145 }, { n: 3, sport: "ride", v: 158 }, { n: 4, sport: "ride", v: 168 }]
	Zones.estimate_text(z(ZoneSource.estimate(g, [], ["Run", "Ride"], { lthr: [], age: 40 }))) == "The easy/moderate boundary is estimated: your zones come from an age formula, not a test."
		and Zones.estimate_text(z(ZoneSource.estimate(g, [], ["Run"], { lthr: [], age: 0 }))) == "The easy/moderate boundary is estimated: your zones come from one heart rate given at setup, not a test."
		and Zones.estimate_text(z(ZoneSource.estimate(g, hand, ["Run", "Ride", "Swim"], { lthr: [], age: 40 }))) == "The easy/moderate boundary is estimated for running and swimming: their zones come from an age formula, not a test."
		and Zones.estimate_text(z(ZoneSource.estimate(g, hand, ["Ride"], { lthr: [], age: 40 }))) == ""
		and Zones.estimate_text(z(ZoneSource.estimate(g, [{ n: 3, sport: "ride", v: 160 }, { n: 4, sport: "ride", v: 170 }], ["Ride"], { lthr: [], age: 40 }))) == "The easy/moderate boundary is estimated: your zone 2 ceiling comes from an age formula, not a test."
		and Zones.estimate_text(z(ZoneSource.estimate(g, [{ n: 3, sport: "ride", v: 160 }, { n: 4, sport: "ride", v: 170 }], ["Ride", "Run"], { lthr: [], age: 40 }))) == "The easy/moderate boundary is estimated: your zone 2 ceiling comes from an age formula, not a test."
		and Zones.estimate_text(z(ZoneSource.estimate(ZoneSource.bounds_of_threshold(160), [], ["Run"], { lthr: [160], age: 40 }))) == ""
		and Zones.estimate_text(z(ZoneSource.none)) == ""
		and Zones.estimate_text(NotSet) == ""
		and Zones.estimate_text(Unread) == ""
}

# A week split against an unjudged threshold alone reads `?` in its easy
# row, muted, never 0%; a week partly so reads its known share marked `*`;
# the headline counts the weeks with a split and gives the unknown hours
# with what settles them, in words that need no term, and its fallback
# forms shorten it; the tiles and the week in focus give those hours as
# not known, the week in focus its strength hours too; and with nothing
# split the empty line says why and what settles it.
expect {
	base = { wk: "2026-11-02", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
	unknown = { ..base, wk: "2026-11-16", secs: 7200, unjudged_s: 7200 }
	part = { ..base, wk: "2026-11-09", easy: 9000, hard: 1000, sessions: 2, easy_sessions: 2, secs: 13600, unjudged_s: 3600 }
	known = { ..base, easy: 9000, moderate: 500, hard: 500, sessions: 2, easy_sessions: 2, secs: 12600, lift_s: 2600 }
	Zones.easy_text(unknown) == "?"
		and Zones.verdict(unknown.easy, Zones.split_s(unknown), 7) == Theme.ink_muted
		and Zones.easy_text(part) == "90%*"
		and Zones.easy_text(known) == "90%"
		and Zones.headline([known, part, unknown]) == "2 of your 2 full weeks were at least 80% easy. How hard last week's 2.0 h was is not known. stride can't tell how hard 3.0 h of these weeks were: it knows no hard effort to compare them with. Tell the coach one recent race or best time and that settles the last two months; a heart-rate strap on one hard session settles the two months after it."
		and Zones.headline([known]) == "Your one full week was 90% easy, holding 80/20."
		and Zones.joined(["", "How hard 3.0 h of these weeks were is not known."]) == ""
		and Zones.newest_text(unknown) == "2.0 h, how hard not known"
		and Zones.newest_text(part) == "2.5 h easy, 0.0 moderate, 0.3 hard, 1.0 h not known"
		and (Zones.overall([known, part, unknown])).text == "90%, holding 80/20, 3.0 h not known"
		and (Zones.overall([unknown])).text == "not known"
		and Weeks.week_line(part.wk, [part], []) == "week of 11-09: 3.8 h, 90% easy, 1.0 h not known"
		and Weeks.week_line(known.wk, [known], []) == "week of 11-02: 3.5 h, 90% easy, 0.7 h strength and mobility"
		and Weeks.week_line(unknown.wk, [unknown], []) == "week of 11-16: 2.0 h, how hard not known"
		# the coach's words: what stride can't tell and the sport it knows no hard
		# effort in (a runner's, or a rower who rides hard, told of no hard
		# rowing effort), then what settles it: a word to the coach with an
		# agent at hand, the command in a terminal without one
		and Zones.unjudged_empty(181800, ["Run"], Bool.True) == "stride can't tell how hard your 50.5 h of sessions in the last 12 weeks were: it knows no hard running effort to compare them with. Tell the coach one recent race or best time and that settles the last two months; wearing a heart-rate strap for one hard session settles the two months after it."
		and Zones.unknown_text([{ ..unknown, unjudged_s: 16200 }], ["Rowing", "VirtualRow"], Bool.True) == "stride can't tell how hard 4.5 h of these weeks were: it knows no hard rowing effort to compare them with. Tell the coach one recent rowing race or best time and that settles the last two months; a heart-rate strap on one hard session settles the two months after it."
		and Zones.unknown_text([unknown], ["Rowing"], Bool.False) == "stride can't tell how hard 2.0 h of these weeks were: it knows no hard rowing effort to compare them with. Telling stride one recent rowing race or best time settles the last two months - in a terminal: stride tell row 5000m/21:40; a heart-rate strap on one hard session settles the two months after it."
		and Zones.unknown_text([unknown], ["Ride", "Rowing"], Bool.True) == "stride can't tell how hard 2.0 h of these weeks were: it knows no hard cycling or rowing effort to compare them with. Tell the coach one recent race or best time and that settles the last two months; a heart-rate strap on one hard session settles the two months after it."
		and List.all([Zones.unjudged_empty(7200, ["Rowing"], Bool.True), Zones.lift_note, Zones.avg_only_text, Zones.unknown_cell, Zones.marks_note], |s| List.all(Str.to_utf8(s), |b| b < 128))
		and !(Str.contains(Zones.unjudged_empty(7200, [], Bool.True), "FTP")) and !(Str.contains(Zones.unjudged_empty(7200, [], Bool.True), "judged"))
}

# the picked week's column glows behind its bar and its three label rows,
# and no column glows with no week picked
expect {
	lay = Zones.test_layout
	bs = Zones.bars_of(Zones.real_weeks, { w: 980.0, h: 600.0 }, lay)
	picked = (List.get(bs, 3)) ?? { w: (List.first(Zones.real_weeks)) ?? { wk: "", days: 0, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }, i: 0, cx: 0.0, box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 } }
	match Zones.focus_band(picked.w.wk, bs, lay) {
		[band] =>
			band.x < picked.box.x
				and band.x + band.w > picked.box.x + picked.box.w
				and band.y < lay.top
				and band.y + band.h > lay.easy_y + Zones.row_size
				and List.is_empty(Zones.focus_band("", bs, lay))
		_ => Bool.False
	}
}

# each sport's told effort names the example setup's step gives it, so the
# window and the terminal show one example per sport
expect List.all([{ word: "running ", sport: "run" }, { word: "cycling ", sport: "ride" }, { word: "rowing ", sport: "row" }, { word: "swimming ", sport: "swim" }], |p| Str.contains(Sports.tell_effort_how(p.sport), "`${Zones.tell_for(p.word)}`"))
