import rr.Text
import Board
import Career
import Chrome
import Curve
import Days
import Db
import GateBoard
import GateEmpty
import GateKit
import Heat
import Health
import Hud
import Labels
import Map
import NavIcons
import Pane
import Plan
import Ramp
import Scene
import Settings
import Strength
import StateCoach
import Sync
import Table
import Theme
import Trace
import Ui
import Zones

GateChrome :: [].{
	# a view with each note the footer's right end may hold
	noted_states : Ui.Model -> List({ m : Ui.Model, t : Str })
	noted_states = |m| [
		{ m: { ..m, key_note: { text: "screenshot saved to captures/session-trace.png", bad: Bool.False, at: m.tick } }, t: "screenshot saved" },
		{ m: { ..m, key_note: { text: "recording waits for the window to finish loading", bad: Bool.True, at: m.tick } }, t: "recording waits" },
		{ m: { ..m, rec_status: Finished({ frames: 900, bytes: 12000000 }) }, t: "recording saved" },
		{ m: { ..m, rec_status: Failed({ frames: 900, reason: EncodeFailed }) }, t: "recording failed" },
	]

	# The chrome's gate: the title row's chips, the footers, the boot splash
	# and the XP rail's sheet. Its fixtures here, its expects below the
	# block, on the athletes, faces, sizes and judges of GateKit and the
	# board and empty fixtures.

	# the placement check and the wording rule, for a scene drawn over no
	# shapes of its own
	# the chrome's text and shapes clear of each other: the view's, and on a
	# stacked title row the strip and the view's chrome together, the view's
	# moved down by the shift into the window's own rows, as they are drawn
	chrome_clean : Ui.Model, Scene.Measure -> Bool
	chrome_clean = |m, face|
		GateKit.judge(Scene.owned(Chrome.placed(m, face)), Chrome.marks(m)) == []
			and (!(Chrome.stacked(m.win.w)) or GateKit.judge(title_row(m, face), title_marks(m)) == [])

	# a stacked title row's text as drawn: the strip's words, and the view's
	# chrome text moved down by the shift
	title_row : Ui.Model, Scene.Measure -> List(Labels.Owned)
	title_row = |m, face| {
		down = |r| { ..r, y: r.y + Chrome.stack_shift }
		List.concat(Scene.owned(Chrome.strip_placed(m, face)), List.map(Scene.owned(Chrome.placed(m, face)), |o| { ..o, box: down(o.box), region: down(o.region) }))
	}

	title_marks : Ui.Model -> List(Labels.Mark)
	title_marks = |m| List.concat(Chrome.strip_marks(m), List.map(Chrome.marks(m), |k| { ..k, box: { ..k.box, y: k.box.y + Chrome.stack_shift } }))

	# ── the boot splash's fixtures: its words at every size, at each dot
	# count, with and without the note a slow load earns ─────────────────
	splash_models : List({ name : Str, model : Ui.Model, slow : Str })
	splash_models =
		List.join(
			List.map(
				GateKit.sizes,
				|sz| List.join(
					List.map(
						[10.U64, 40, 70],
						|tick| List.map(["", "still loading after 25 s - R retries, ESC quits"], |slow| { name: "splash at tick ${U64.to_str(tick)}${if (slow == "") "" else " running slow"} at ${GateKit.size_name(sz)}", model: { ..GateKit.empty_model(sz), booting: Bool.True, tick }, slow }),
					),
				),
			),
		)
}

# the boot splash's gate: its words at every size and dot count, slow or not
expect List.join(List.map(GateChrome.splash_models, |f| List.map(GateKit.check_words(Scene.owned(Chrome.splash(f.model, GateKit.measure, f.slow))), |e| "${f.name}: ${e}"))) == []

# the XP rail's sheet holds its lines inside its card for every athlete at
# every size
expect List.join(List.map(GateBoard.board_models, |f| List.map(GateKit.check_words(Scene.owned(Labels.place((Hud.sheet(f.model, GateKit.measure)).lines, { boxes: [], segs: [] }))), |e| "${f.name}: ${e}"))) == []

# The update chip on the title row, at every gate size in both faces, in
# every state it words: its words are inside the chip and whole where the
# views fill the window alone (beside the coach panel the slot is
# narrower and a long state is cut with three dots), the chip inside its
# slot, the slot clear of the wordmark and, on a title row the
# pills share, a gap short of the first of them, and the chrome's text and
# shapes clear of each other, the stacked strip's apart from the view's.
# A message too long for the slot is cut with three dots and still fits.
expect {
	now = 1_000_000
	states = [
		{ s: Idle, last: now - 7200 },
		{ s: Idle, last: -1 },
		{ s: Running({ since: 0 }), last: now - 7200 },
		{ s: Synced({ at: 0, new: 2 }), last: now },
		{ s: Synced({ at: 0, new: 0 }), last: now },
		{ s: Synced({ at: 0, new: 1234 }), last: now - 23 * 3600 },
		{ s: Stopped({ at: 0, why: Limit }), last: now },
		{ s: Stopped({ at: 0, why: DailyLimit }), last: now },
		{ s: Stopped({ at: 0, why: NoAuth }), last: now },
		{ s: Stopped({ at: 0, why: Held("") }), last: now },
		{ s: Stopped({ at: 0, why: Held("14:15") }), last: now },
		{ s: Stopped({ at: 0, why: Other("no network, try later") }), last: now },
		{ s: Stopped({ at: 0, why: Other("update timed out") }), last: now },
	]
	long = { s: Stopped({ at: 0, why: Other("the database refused this operation while another program was writing to it") }), last: now }
	model = |sz, st| { ..GateKit.empty_model(sz), sync: st.s, last_sync: st.last, now_secs: now }
	inside = |a, b| a.x >= b.x - 0.01 and a.y >= b.y - 0.01 and a.x + a.w <= b.x + b.w + 0.01 and a.y + a.h <= b.y + b.h + 0.01
	ok = |m, face, c| {
		pill = Chrome.nav_pill(m.win.w, List.len(m.nav), 0)
		words = (List.first(List.keep_if(Scene.owned(Chrome.head_placed(m, face)), |o| o.key == "'${c.text}'"))) ?? { key: "", box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }, region: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 } }
		inside(c.box, c.slot) and inside(words.box, c.box) and words.key != ""
			and (Chrome.stacked(m.win.w) or c.slot.x + c.slot.w <= pill.x - Chrome.sync_gap + 0.01)
			and c.slot.x >= 34.0 + face(Chrome.wordmark, 30.0, Prose) + 8.0
			and GateChrome.chrome_clean(m, face)
	}
	placed = |m, face| ok(m, face, Chrome.sync_chip(m, face))
	whole = |m, face| {
		c = Sync.chip(m.sync, m.last_sync, m.now_secs, m.tick)
		(Chrome.sync_chip(m, face)).text == (if (c.extra == "") c.text else "${c.text}   ${c.extra}")
	}
	faces = [GateKit.measure, GateKit.builtin_measure]
	List.all(GateKit.sizes, |sz| List.all(faces, |face| List.all(states, |st| placed(model(sz, st), face) and (GateKit.beside(sz) or whole(model(sz, st), face)))))
		and List.all(GateKit.sizes, |sz| List.all(faces, |face| placed(model(sz, long), face)))
		and List.any(faces, |face| Str.ends_with((Chrome.sync_chip(model({ w: 980.0, h: 600.0 }, long), face)).text, "..."))
}

# A failed focus write's chip, at every gate size in both faces: the
# lock's words and a constraint's are placed as the sync's are, the lock's
# are whole in the brand face at every size the views fill alone and in
# the fallback face from the default window up, a run in flight keeps the chip, and a cleared
# failure gives the sync's words back.
expect {
	now = 1_000_000
	locked = "database is locked"
	inside = |a, b| a.x >= b.x - 0.01 and a.y >= b.y - 0.01 and a.x + a.w <= b.x + b.w + 0.01 and a.y + a.h <= b.y + b.h + 0.01
	model = |sz, why| { ..GateKit.empty_model(sz), sync: Idle, last_sync: now - 7200, now_secs: now, focus_err: Failed({ why, at: now, recorded: Bool.True }) }
	placed = |m, face| {
		c = Chrome.sync_chip(m, face)
		pill = Chrome.nav_pill(m.win.w, List.len(m.nav), 0)
		words = (List.first(List.keep_if(Scene.owned(Chrome.head_placed(m, face)), |o| o.key == "'${c.text}'"))) ?? { key: "", box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }, region: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 } }
		inside(c.box, c.slot) and inside(words.box, c.box) and words.key != ""
			and (Chrome.stacked(m.win.w) or c.slot.x + c.slot.w <= pill.x - Chrome.sync_gap + 0.01)
			and GateChrome.chrome_clean(m, face)
	}
	whole = |sz, face| (Chrome.sync_chip(model(sz, locked), face)).text == "focus not saved - database is locked"
	faces = [GateKit.measure, GateKit.builtin_measure]
	List.all(GateKit.sizes, |sz| List.all(faces, |face| List.all([locked, "NOT NULL constraint failed: viz_focus.view"], |why| placed(model(sz, why), face))))
		and List.all(List.keep_if(GateKit.sizes, |sz| !(GateKit.beside(sz))), |sz| whole(sz, GateKit.measure))
		and List.all(List.keep_if(GateKit.sizes, |sz| sz.w > 980.0), |sz| whole(sz, GateKit.builtin_measure))
		and (Chrome.sync_chip({ ..model({ w: 980.0, h: 600.0 }, locked), sync: Running({ since: 0 }) }, GateKit.measure)).text == "syncing..."
		and (Chrome.sync_chip({ ..model({ w: 980.0, h: 600.0 }, locked), focus_err: Clear }, GateKit.measure)).text == "synced 2 h ago"
		and (Chrome.sync_chip(model({ w: 980.0, h: 600.0 }, locked), GateKit.measure)).tone == Alarm
}

# the middle dot stands in the middle space between the age and the count,
# and only there: words with no count, or cut short, draw none
expect {
	now = 1_000_000
	m = { ..GateKit.empty_model({ w: 980.0, h: 600.0 }), sync: Synced({ at: 0, new: 2 }), last_sync: now, now_secs: now }
	c = Chrome.sync_chip(m, GateKit.measure)
	at = Chrome.sync_text_x + GateKit.measure("synced just now ", Chrome.sync_size, Prose) + Text.default_spacing + GateKit.measure(" ", Chrome.sync_size, Prose) / 2.0
	bare = Chrome.sync_chip({ ..m, sync: Synced({ at: 0, new: 0 }) }, GateKit.measure)
	c.text == "synced just now   2 new"
		and (
			match c.mid {
				Ok(p) => (p.x - at).abs() < 0.01
				Err(_) => Bool.False
			}
		)
		and (
			match bare.mid {
				Ok(_) => Bool.False
				Err(_) => Bool.True
			}
		)
}

# The coach chip, at every gate size in both faces, with the coach panel's
# flag on and the panel closed and open: its word whole inside it, the chip
# ending a gap short of the first nav pill on one title row and at the
# content's right edge on a stacked one, the update chip's slot ending a
# gap short of it, a press on it read as one and a press beside it not,
# and the chrome clean; with the flag off neither the chip nor its word is
# there.
expect {
	inside = |a, b| a.x >= b.x - 0.01 and a.y >= b.y - 0.01 and a.x + a.w <= b.x + b.w + 0.01 and a.y + a.h <= b.y + b.h + 0.01
	nothing = { key: "", box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }, region: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 } }
	model = |sz, open| { ..GateKit.coached(GateKit.empty_model(sz), Bool.True), pane: { ..Pane.closed, open } }
	word_of = |m, face| (List.first(List.keep_if(Scene.owned(Chrome.head_placed(m, face)), |o| o.key == "'${Chrome.coach_label}'"))) ?? nothing
	ok = |m, face| {
		c = Chrome.coach_chip(m.win)
		pill = Chrome.nav_pill(m.win.w, List.len(m.nav), 0)
		slot = (Chrome.sync_chip(m, face)).slot
		word = word_of(m, face)
		ends = if (Chrome.stacked(m.win.w)) (c.x + c.w - Theme.right_edge(m.win.w)).abs() < 0.01 else (c.x + c.w + Chrome.sync_gap - pill.x).abs() < 0.01
		word.key != "" and inside(word.box, c) and ends
			and slot.x + slot.w <= c.x - Chrome.sync_gap + 0.01
			and Chrome.on_coach_chip(m.win, { x: c.x + c.w / 2.0, y: c.y + c.h / 2.0 })
			and !(Chrome.on_coach_chip(m.win, { x: c.x - 1.0, y: c.y + c.h / 2.0 }))
			and GateChrome.chrome_clean(m, face)
	}
	off = GateKit.coached(GateKit.empty_model({ w: 980.0, h: 600.0 }), Bool.False)
	faces = [GateKit.measure, GateKit.builtin_measure]
	List.all(GateKit.sizes, |sz| List.all(faces, |face| List.all([Bool.False, Bool.True], |open| ok(model(sz, open), face))))
		and !(List.any(Chrome.marks(off), |k| k.key == "the coach chip"))
		and (word_of(off, GateKit.measure)).key == ""
}

# every footer lists U for the update and Ctrl +/- for the scale, which
# left the title row for the update chip
expect {
	feet = [Board.hint_text, Curve.hint_text, Table.hint_text, Plan.hint_text, Strength.hint_text, Career.hint_text, Ramp.hint_text, Zones.hint_text, Heat.hint_text, Trace.keys_text, Trace.bare_hint_text, Map.hint_text(10), Map.hint_text(11), Map.hint_text(12), Map.hint_for(10, Bool.True), Map.hint_for(12, Bool.True)]
	List.all(feet, |t| (Str.contains(t, "U  update") or Str.contains(t, "U update")) and Str.contains(t, "Ctrl +/-"))
}

# and the footer is on screen with them: on every view a scored ride
# fills, at every gate size the views fill alone, in both faces, some
# placed text names U; beside the open coach panel the window's keys may
# drop for room, and some placed text names the panel's first key, the
# one hint that outlasts every other, instead
expect {
	scored = List.keep_if(GateEmpty.empty_models, |e| Str.contains(e.name, " with a scored ride at "))
	names = |e, face, key| List.any(GateEmpty.view_owned(e.model, face), |o| Str.contains(o.key, key))
	alone = List.keep_if(scored, |e| !(GateKit.beside(e.model.win)))
	beside = List.keep_if(scored, |e| GateKit.beside(e.model.win))
	!(List.is_empty(alone)) and !(List.is_empty(beside))
		and List.all(alone, |e| names(e, GateKit.measure, "U update") and names(e, GateKit.builtin_measure, "U update"))
		and List.all(beside, |e| names(e, GateKit.measure, "Ctrl+Tab coach") and names(e, GateKit.builtin_measure, "Ctrl+Tab coach"))
}

# the scale beside the chip after a Ctrl +/- press, at every gate size in
# both faces and beside every state's words: inside the slot, clear of the
# chip's words and of the pills, for Chrome.scale_ticks and then gone
expect {
	now = 1_000_000
	states = [Idle, Running({ since: 0 }), Synced({ at: 0, new: 1234 }), Stopped({ at: 0, why: DailyLimit }), Stopped({ at: 0, why: NoAuth }), Stopped({ at: 0, why: Other("the database refused this operation while another program was writing to it") })]
	model = |sz, s, tick| { ..GateKit.empty_model(sz), sync: s, last_sync: now - 23 * 3600, now_secs: now, tick, scale_at: 400, ui_percent: 200, ui_scale: 2.0 }
	shows = |m, face| List.any(Scene.owned(Chrome.head_placed(m, face)), |o| o.key == "'200%'")
	clean = |m, face| GateChrome.chrome_clean(m, face)
	faces = [GateKit.measure, GateKit.builtin_measure]
	List.all(GateKit.sizes, |sz| List.all(faces, |face| List.all(states, |s| shows(model(sz, s, 400 + Chrome.scale_ticks - 1), face) and clean(model(sz, s, 400 + Chrome.scale_ticks - 1), face) and !(shows(model(sz, s, 400 + Chrome.scale_ticks), face)))))
		and !(shows({ ..GateKit.empty_model({ w: 980.0, h: 600.0 }), ui_scale: 2.0 }, GateKit.measure))
}

# each title-row pill is as wide as its own label in either face, the
# label written beside its icon
expect List.all(Chrome.nav_views, |v| List.all([GateKit.measure, GateKit.builtin_measure], |face| face(Chrome.nav_name(v), Chrome.nav_label_size, Prose) <= Chrome.label_w(v)))

# the coach chip's word fits the width it is given in either face
expect List.all([GateKit.measure, GateKit.builtin_measure], |face| face(Chrome.coach_label, Chrome.sync_size, Prose) <= Chrome.coach_label_w)

# the coach chip wears Lucide's whistle, a file the window loads at boot:
# at every gate size in both faces, with the panel closed and open, its
# square is inside the chip, wholly left of the chip's word, and in the
# word's ink; with the flag off there is no whistle
expect {
	model = |sz, open| { ..GateKit.coached(GateKit.empty_model(sz), Bool.True), pane: { ..Pane.closed, open } }
	worn = |m, face| {
		c = Chrome.coach_chip(m.win)
		words = List.keep_if(Chrome.head_placed(m, face), |p| p.item.text == Chrome.coach_label)
		match (Chrome.coach_icon(m), List.first(words)) {
			(Ok(w), Ok(word)) =>
				w.file == NavIcons.whistle_file
					and w.box.w > 0.0
					and w.box.x >= c.x and w.box.y >= c.y - 0.01 and w.box.x + w.box.w <= c.x + c.w and w.box.y + w.box.h <= c.y + c.h + 0.01
					and w.box.x + w.box.w <= word.box.x
					and w.ink == word.item.color
			_ => Bool.False
		}
	}
	off = GateKit.coached(GateKit.empty_model({ w: 980.0, h: 600.0 }), Bool.False)
	faces = [GateKit.measure, GateKit.builtin_measure]
	List.contains(NavIcons.files, NavIcons.whistle_file)
		and List.all(GateKit.sizes, |sz| List.all(faces, |face| List.all([Bool.False, Bool.True], |open| worn(model(sz, open), face))))
		and Chrome.coach_icon(off) == Err(Hidden)
}

# The health tab's gold dot is drawn only on the health tab, and every tab
# stays reachable: at every gate size, the views' share beside the coach
# panel at both splits among them; at widths from 400 to 1512 points a
# coarse step apart, at both sides of the breakpoints and at both sides
# of every width where the title row stacks or unstacks; with the coach
# panel's flag off, and on with the panel closed and open. The pills the nav draws are the tabs in their order,
# each inside the content's width, wide enough for its icon, clear of the
# next, and a click at its middle picks its tab; the dot sits on the
# health pill's top edge in its right half; nothing else of the chrome
# covers a pill or the dot where the window draws them. With no health
# pill drawn there is no dot, and with nothing to check there is none.
expect {
	doc = "{\"schema_version\":\"4\",\"data\":{\"activities\":3,\"scored_by\":[{\"model\":\"hr\",\"n\":1}],\"areas\":[{\"area\":\"DATA\",\"items\":[],\"summary\":\"3 activities, each dated and scored\",\"state\":\"sound\"},{\"area\":\"THRESHOLDS\",\"items\":[{\"evidence\":\"one running session in 60 days holds a 20-minute best\",\"label\":\"running\",\"next\":\"a second session sets it; `stride mark <id> 5k` marks one\",\"reason_code\":\"one_best\",\"value\":\"no pace\"}],\"summary\":\"0 of 1 set; none yet for running\",\"state\":\"check\"}],\"markers\":{\"durability\":{\"date\":\"\",\"drift_pct\":0,\"held\":false,\"known\":false,\"moving_time\":0,\"name\":\"\",\"sport\":\"\"},\"efficiency\":{\"delta_pct\":6.4,\"early\":1.2,\"early_sessions\":3,\"known\":true,\"late\":1.3,\"late_sessions\":4,\"lens\":\"power\",\"name\":\"indoor cycling\",\"place\":\"indoor\",\"since\":\"2026-09-14\",\"sport\":\"VirtualRide\"},\"zone_check\":{\"age\":0,\"age_known\":false,\"basis\":\"setting\",\"finding\":\"fits\",\"implied_max\":189,\"known\":true,\"recorded_known\":true,\"recorded_max\":181,\"sessions_in_z4\":2,\"tanaka_max\":0,\"z4_start\":159}},\"verdict\":\"your data is sound; no threshold is set yet.\"}}"
	flagged = Db.parse_health(doc)
	fine = List.map_with_index(List.repeat({}, 1113), |_u, i| 400.0 + U64.to_f32(i))
	flips = List.join(List.map(List.keep_if(fine, |w| w > 400.0 and Chrome.stacked(w) != Chrome.stacked(w - 1.0)), |w| [w - 1.0, w]))
	coarse = List.map_with_index(List.repeat({}, 21), |_u, i| 400.0 + 55.6 * U64.to_f32(i))
	sweep = List.map(List.join([coarse, [599.0, 600.0, 979.0, 980.0], flips]), |w| { w, h: 600.0 })
	model = |sz, coach, open| { ..GateKit.with_health(GateKit.coached(GateKit.empty_model(sz), coach), flagged), pane: { ..Pane.closed, open } }
	ours = |k| Str.ends_with(k.key, " pill") or k.key == "the health tab's dot"
	ok = |m| {
		tabs = Chrome.pills(m.win.w, m.nav)
		on_row = List.all(tabs, |t| t.box.x >= Theme.edge_l - 0.01 and t.box.x + t.box.w <= Theme.right_edge(m.win.w) + 0.01 and t.box.w >= Chrome.nav_mark_side)
		apart = List.all(List.map2(List.drop_last(tabs, 1), List.drop_first(tabs, 1), |a, b| a.box.x + a.box.w < b.box.x), |x| x)
		reach = List.all(tabs, |t| Chrome.tab_at(m.win.w, m.nav, { x: t.box.x + t.box.w / 2.0, y: t.box.y + t.box.h / 2.0 }) == Ok(t.v))
		dot =
			match (Chrome.health_dot(m), List.find_first(tabs, |t| t.v == 14)) {
				(Ok(d), Ok(h)) => {
					cx = d.x + d.w / 2.0
					((d.y + d.h / 2.0) - h.box.y).abs() < 0.01 and cx > h.box.x + h.box.w / 2.0 and cx < h.box.x + h.box.w
				}

				_ => Bool.False
			}
		marks = if (Chrome.stacked(m.win.w)) GateChrome.title_marks(m) else Chrome.marks(m)
		clear = List.all(List.keep_if(marks, ours), |a| List.all(List.drop_if(marks, ours), |b| !(Labels.intersects(a.box, b.box))))
		List.map(tabs, |t| t.v) == Chrome.nav_views and on_row and apart and reach and dot and clear
	}
	no_tab = { ..model({ w: 980.0, h: 600.0 }, Bool.True, Bool.False), nav: List.keep_if((GateKit.empty_model({ w: 980.0, h: 600.0 })).nav, |nv| nv.v != 14) }
	calm = GateKit.with_health(model({ w: 980.0, h: 600.0 }, Bool.True, Bool.False), Db.parse_health(""))
	states = [{ coach: Bool.False, open: Bool.False }, { coach: Bool.True, open: Bool.False }, { coach: Bool.True, open: Bool.True }]
	!(List.is_empty(flips))
		and List.all(List.concat(GateKit.sizes, sweep), |sz| List.all(states, |st| ok(model(sz, st.coach, st.open))))
		and Chrome.health_dot(no_tab) == Err(Clear)
		and Chrome.health_dot(calm) == Err(Clear)
}

# ── the coach panel offered by default ──────────────────────────────────
# With nothing set, the title row wears the coach chip once the window's
# search finds an agent, and the panel is closed and its terminal idle, so
# nothing has started; before the search answers, when it finds none, and
# with the flag off whatever it finds, the title row, its words and the
# hint are the window's without the panel; with the flag on the chip is
# there before any search.
expect {
	sz = { w: 1470.0, h: 956.0 }
	base = { ..GateKit.empty_model(sz), pane: Pane.closed }
	coached = |c| { ..base, coach: c }
	unset = StateCoach.initial(Unset)
	found = coached(StateCoach.searched(unset, Bool.True))
	without = [coached(unset), coached(StateCoach.searched(unset, Bool.False)), coached(StateCoach.searched(StateCoach.initial(Off), Bool.True))]
	bare = coached({ ..unset, on: Bool.False })
	hint = |m| Str.join_with(Chrome.foot_groups(m.coach.on, m.pane, GateKit.measure, 900.0, "TAB views"), "   ")
	words = |m| List.map(Scene.owned(Chrome.placed(m, GateKit.measure)), |o| o.key)
	Chrome.coach_mark(found) != [] and found.coach.link == Idle and !(found.pane.open) and Str.contains(hint(found), "coach")
		and List.all(without, |m| Chrome.coach_mark(m) == [] and Chrome.marks(m) == Chrome.marks(bare) and words(m) == words(bare) and hint(m) == hint(bare) and !(Str.contains(hint(m), "coach")))
		and Chrome.coach_mark(coached(StateCoach.initial(On))) != []
}

# Every view's footer names the pill TAB opens from it, in TAB's own order
# (Days.next_view): health's names settings, and each other footer the
# next pill, its only TAB word.
expect {
	hints = [{ v: 0, h: Board.hint_text }, { v: 1, h: Curve.hint_text }, { v: 2, h: Trace.hint_text }, { v: 2, h: Trace.bare_hint_text }, { v: 3, h: Table.hint_text }, { v: 4, h: Plan.hint_text }, { v: 5, h: Heat.hint_text }, { v: 6, h: Zones.hint_text }, { v: 7, h: Ramp.hint_text }, { v: 8, h: Career.hint_text }, { v: 9, h: Strength.hint_text }, { v: 10, h: Map.hint_text(10) }, { v: 11, h: Map.hint_text(11) }, { v: 12, h: Map.hint_text(12) }, { v: 14, h: Health.hint_text }, { v: 15, h: Settings.hint_text }]
	names = |hint, v| {
		goes = Chrome.nav_name(Days.next_view(v))
		parts = Str.split_on(Str.replace_each(hint, "TAB  ", "TAB "), "TAB ")
		List.len(parts) == 2 and List.all(List.drop_first(parts, 1), |p| Str.starts_with(p, "${goes} ") or p == goes)
	}
	List.all(hints, |e| names(e.h, e.v))
		and Str.contains(Health.hint_text, "TAB settings")
		and List.map([0, 3, 4, 5, 6, 7, 2, 10, 11, 12, 1, 9, 8, 14, 15], |v| Chrome.nav_name(Days.next_view(v))) == ["plan", "weeks", "weeks", "weeks", "trace", "trace", "map", "power", "power", "power", "lifts", "career", "health", "settings", "form"]
}

# A running recording's badge has a place of its own on every view at
# every gate size, beside the coach panel too: at the footer's right end,
# written once, clear of every text and shape of the view and of the
# chrome, the footer's hints and a stacked title row's included, in both
# faces. It reads the time filmed, "recording 6:51 - V stops" after 12,345
# frames, and names V, so the footer's hints leave V's out while it runs.
expect {
	rec = |m| { ..m, rec_status: Active({ frames: 12345, dropped: 0 }) }
	ok = |m, face| {
		owned = GateEmpty.view_owned(m, face)
		List.len(List.keep_if(owned, |o| Str.contains(o.key, "recording 6:51 - V stops"))) == 1
			and !(List.any(owned, |o| Str.contains(o.key, "V record")))
			and GateKit.judge(owned, GateEmpty.view_marks(m, face)) == []
			and GateChrome.chrome_clean(m, face)
	}
	List.all(GateEmpty.empty_models, |e| ok(rec(e.model), GateKit.measure) and ok(rec(GateKit.builtin_model(e.model)), GateKit.builtin_measure))
}

# The notes a key press leaves and how a recording ended stand where the
# badge does, whole and clear of every text and shape, at every gate size
# in both faces.
expect {
	bad = |m, face| List.join(
		List.map(
			GateChrome.noted_states(m),
			|s| {
				owned = GateEmpty.view_owned(s.m, face)
				if (List.len(List.keep_if(owned, |o| Str.contains(o.key, s.t))) == 1 and GateKit.judge(owned, GateEmpty.view_marks(s.m, face)) == [] and GateChrome.chrome_clean(s.m, face)) [] else ["${s.t} at ${GateKit.size_name(s.m.win)}"]
			},
		),
	)
	List.join(List.map(GateEmpty.empty_models, |e| List.concat(bad(e.model, GateKit.measure), bad(GateKit.builtin_model(e.model), GateKit.builtin_measure)))) == []
}
