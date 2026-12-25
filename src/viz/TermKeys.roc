import rr.Devices
import rr.Keys
import Notch
import Pane
import TermGrid

TermKeys :: [].{
	# ── the keyboard, as the coach's terminal hears it (pure) ──────────────
	# While the coach has the keyboard, each key reaches the shell as xterm
	# sends it. Typed text, which follows the keyboard layout and includes
	# characters outside ASCII, is sent as its UTF-8. A key that types no
	# text is encoded here: Enter, Tab, Backspace and ESC as their control
	# bytes, the arrows, Home and End as CSI sequences (SS3 while the
	# program has set cursor keys mode), Insert, Delete, Page Up and Page
	# Down and the function keys as xterm's numbered sequences, and a
	# Control chord as its control code, so Ctrl+C reaches the program as an
	# interrupt. Shift, Alt and Control on a named key are xterm's modifier
	# parameter, `CSI 1;m A` with m = 1 + shift + 2 alt + 4 control.
	#
	# A press the window system reports a character for sends that
	# character, whatever modifiers are held: AltGr, which GLFW reports as
	# Right Alt (and Windows as Control with Right Alt), composes @ { [ ~ \
	# and € on many layouts, and macOS's Option composes text as Terminal.app
	# sends it by default. Alt on a key that types and composes nothing is
	# xterm's meta prefix, ESC before the character the key types on a US
	# layout, shifted as Shift shifts it; on macOS Alt is never the prefix.
	#
	# Control with the window's keys (`, Tab, +, - and 0, by position) stays
	# the window's (Pane.window_keys) unless Right Alt is held with it, and so
	# does every Command or Super chord, but paste: Cmd+V on macOS,
	# Ctrl+Shift+V elsewhere, on the key that types v under the layout.
	#
	# roc-ray reports a key's press and release and never its repeat, so the
	# window repeats a held key itself: GNOME's default keyboard settings,
	# the first repeat 500 ms after the press and one every 30 ms after it.
	Mods : { shift : Bool, alt : Bool, ctrl : Bool, super : Bool, right_alt : Bool }

	# the key whose press last typed, what it typed, when it was pressed and
	# how many repeats have been sent since
	Held : [Nothing, Holding({ key : Keys.Key, bytes : List(U8), at : U64, sent : U64 })]

	# one frame's keys: the bytes for the terminal, the key held after it,
	# whether the paste chord was pressed, the pages it moves the history
	# and the letters learned by its end (Layout)
	Step : { bytes : List(U8), held : Held, paste : Bool, page : I64, learned : Learned }

	repeat_delay_ms : U64
	repeat_delay_ms = 500

	repeat_every_ms : U64
	repeat_every_ms = 30

	esc : U8
	esc = 27

	mods_of : Devices.Snapshot -> Mods
	mods_of = |d| {
		shift: d.is_key_down(KeyLeftShift) or d.is_key_down(KeyRightShift),
		alt: d.is_key_down(KeyLeftAlt) or d.is_key_down(KeyRightAlt),
		ctrl: d.is_key_down(KeyLeftControl) or d.is_key_down(KeyRightControl),
		super: d.is_key_down(KeyLeftSuper) or d.is_key_down(KeyRightSuper),
		right_alt: d.is_key_down(KeyRightAlt),
	}

	none : Mods
	none = { shift: Bool.False, alt: Bool.False, ctrl: Bool.False, super: Bool.False, right_alt: Bool.False }

	# Control as the window's own chords read it: not with Right Alt, which
	# is AltGr's Control on Windows
	window_ctrl : Mods -> Bool
	window_ctrl = |m| m.ctrl and !(m.right_alt)

	# a key that only changes what another key sends
	is_modifier : Keys.Key -> Bool
	is_modifier = |k| List.any([KeyLeftShift, KeyRightShift, KeyLeftControl, KeyRightControl, KeyLeftAlt, KeyRightAlt, KeyLeftSuper, KeyRightSuper, KeyCapsLock, KeyNumLock, KeyScrollLock], |m| Keys.key_code(m) == Keys.key_code(k))

	# xterm's modifier parameter
	param : Mods -> U64
	param = |m| 1 + (if (m.shift) 1 else 0) + (if (m.alt) 2 else 0) + (if (m.ctrl) 4 else 0)

	digits : U64 -> List(U8)
	digits = |n| Str.to_utf8(U64.to_str(n))

	# ESC [ then the parameters and the final byte; a parameter of 1 alone
	# is left out, as xterm leaves it
	csi : U64, U64, U8 -> List(U8)
	csi = |first, m, final|
		if (m > 1) List.join([[esc, '['], digits(first), [';'], digits(m), [final]])
		else if (first == 1) [esc, '[', final]
		else List.join([[esc, '['], digits(first), [final]])

	# the final byte of a key that moves the cursor
	cursor_final : Keys.Key -> Try(U8, [NotCursor])
	cursor_final = |k|
		match k {
			KeyUp => Ok('A')
			KeyDown => Ok('B')
			KeyRight => Ok('C')
			KeyLeft => Ok('D')
			KeyHome => Ok('H')
			KeyEnd => Ok('F')
			_ => Err(NotCursor)
		}

	# the number of a key xterm sends as `CSI n ~`
	tilde_number : Keys.Key -> Try(U64, [NotTilde])
	tilde_number = |k|
		match k {
			KeyInsert => Ok(2)
			KeyDelete => Ok(3)
			KeyPageUp => Ok(5)
			KeyPageDown => Ok(6)
			KeyF5 => Ok(15)
			KeyF6 => Ok(17)
			KeyF7 => Ok(18)
			KeyF8 => Ok(19)
			KeyF9 => Ok(20)
			KeyF10 => Ok(21)
			KeyF11 => Ok(23)
			KeyF12 => Ok(24)
			_ => Err(NotTilde)
		}

	# F1 to F4, which xterm sends as SS3 P to S
	pf_final : Keys.Key -> Try(U8, [NotPf])
	pf_final = |k|
		match k {
			KeyF1 => Ok('P')
			KeyF2 => Ok('Q')
			KeyF3 => Ok('R')
			KeyF4 => Ok('S')
			_ => Err(NotPf)
		}

	prefixed : Bool, List(U8) -> List(U8)
	prefixed = |meta, b| if (meta) List.prepend(b, esc) else b

	# What a key that types no text sends, given the modifiers held, the
	# program's modes and whether Alt is a meta prefix here.
	named : Keys.Key, Mods, TermGrid.Modes, Bool -> Try(List(U8), [NotNamed])
	named = |k, m, modes, meta| {
		p = param(m)
		match cursor_final(k) {
			Ok(f) => Ok(if (p > 1) csi(1, p, f) else if (modes.cursor_keys) [esc, 'O', f] else [esc, '[', f])
			Err(_) =>
				match tilde_number(k) {
					Ok(n) => Ok(List.join([[esc, '['], digits(n), (if (p > 1) List.concat([';'], digits(p)) else []), ['~']]))
					Err(_) =>
						match pf_final(k) {
							Ok(f) => Ok(if (p > 1) csi(1, p, f) else [esc, 'O', f])
							Err(_) =>
								match k {
									KeyEnter => Ok(prefixed(meta, [13]))
									KeyKpEnter => Ok(prefixed(meta, [13]))
									KeyTab => Ok(if (m.shift) [esc, '[', 'Z'] else prefixed(meta, [9]))
									KeyBackspace => Ok(prefixed(meta, if (m.ctrl) [8] else [127]))
									KeyEscape => Ok(prefixed(meta, [esc]))
									_ => Err(NotNamed)
								}
						}
				}
		}
	}

	# The control code a Control chord sends, given the character the key
	# types (char_of): Ctrl+A to Ctrl+Z are 1 to 26, and the characters
	# xterm maps to the other five codes and NUL, the US keys (2 to 8, [ \ ]
	# and /) and the marks a layout may type unshifted (^ _ @). A key outside
	# the table sends what it types.
	control : U64 -> Try(U8, [NoControl])
	control = |code|
		if code >= 'A' and code <= 'Z' {
			Ok(U64.to_u8_wrap(code - 64))
		} else {
			match code {
				32 => Ok(0)
				50 => Ok(0)
				51 => Ok(27)
				91 => Ok(27)
				52 => Ok(28)
				92 => Ok(28)
				53 => Ok(29)
				93 => Ok(29)
				54 => Ok(30)
				47 => Ok(31)
				55 => Ok(31)
				56 => Ok(127)
				94 => Ok(30)
				95 => Ok(31)
				64 => Ok(0)
				_ => Err(NoControl)
			}
		}

	# ── the keyboard layout ────────────────────────────────────────────────
	# roc-ray names a key by its position, as the character it types on a
	# US layout (a letter's code is its capital). What the athlete's own
	# layout types there comes from the helper, which asks the system and
	# sends the answer in each grid's header (`told`, term/src/protocol.zig):
	# macOS and Windows answer, Linux does not. A key the system names no
	# ASCII character for is its US key, so a Cyrillic layout keeps Ctrl+C,
	# but a key it marks `layout_none` (its US letter is on another key)
	# names no character a chord takes.
	#
	# Where the system tells nothing at all (every byte 0), the window learns
	# letters from the athlete's typing (`learned`, learn), and a key whose
	# US letter was learned on another key types no letter, so on AZERTY
	# Ctrl with the key that types a comma sends no Enter once m was learned
	# beside l. Learning asks for the same answer twice, so one stray
	# observation never moves a US keyboard's letters.
	Layout : { told : List(U8), learned : Learned }

	# The letters learned, a byte a key in layout_keys's order (0 for none),
	# and the letter each key was last seen typing, which a second sighting
	# confirms.
	Learned : { keys : List(U8), seen : List(U8) }

	no_learning : Learned
	no_learning = { keys: [], seen: [] }

	# the byte for a key that names no character a chord takes (protocol.zig's
	# layout_none)
	layout_none : U8
	layout_none = 127

	# the keys the tables name, in their order (protocol.zig's layout_keys)
	layout_keys : List(U8)
	layout_keys = Str.to_utf8("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789`-=[]\\;',./")

	# nothing told and nothing learned: every key types its US character
	us_keys : Layout
	us_keys = { told: [], learned: no_learning }

	is_letter : U64 -> Bool
	is_letter = |c| (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z')

	upper : U64 -> U64
	upper = |c| if (c >= 'a' and c <= 'z') c - 32 else c

	nth : List(U8), U64 -> U64
	nth = |l, i| U8.to_u64((List.get(l, i)) ?? 0)

	# The character the key at US position `code` types, a letter as its
	# capital, or 0 for a key that types none a chord can name.
	char_of : U64, Layout -> U64
	char_of = |code, keys|
		match List.find_first_index(layout_keys, |c| U8.to_u64(c) == code) {
			Err(_) => code
			Ok(i) => {
				learned = keys.learned.keys
				if List.any(keys.told, |b| b != 0) {
					if (nth(keys.told, i) == U8.to_u64(layout_none)) 0 else if (nth(keys.told, i) != 0) upper(nth(keys.told, i)) else code
				} else if nth(learned, i) != 0 {
					upper(nth(learned, i))
				} else if is_letter(code) and List.contains(learned, U64.to_u8_wrap(code + 32)) {
					0
				} else {
					code
				}
			}
		}

	# What a press teaches: `text` is what the key at US position `code`
	# typed, with the modifiers `m` held, in a frame where it was the only
	# press and the only text (`alone`), so the text is surely this key's.
	# One ASCII letter typed with no Control, Alt or Super is a sighting of
	# that key's letter, in lower case whatever Shift or Caps Lock did; a
	# second sighting of the same letter on the same key makes it that
	# key's, and the letter leaves any key it was learned on before.
	# Anything else teaches nothing: a dead key's accent comes before the
	# letter it could not compose, and a digit or a mark depends on Shift
	# and Caps Lock.
	learn : Learned, U64, Str, Mods, Bool -> Learned
	learn = |learned, code, text, m, alone| {
		bytes = Str.to_utf8(text)
		b = U8.to_u64((List.first(bytes)) ?? 0)
		if !alone or m.ctrl or m.alt or m.super or List.len(bytes) != 1 or !(is_letter(b)) {
			learned
		} else {
			match List.find_first_index(layout_keys, |c| U8.to_u64(c) == code) {
				Ok(i) => {
					lower = U64.to_u8_wrap(upper(b) + 32)
					sized = |l| if (List.len(l) == List.len(layout_keys)) l else List.repeat(0, List.len(layout_keys))
					if nth(learned.seen, i) == U8.to_u64(lower) {
						{ ..learned, keys: List.map_with_index(sized(learned.keys), |x, j| if (j == i) lower else if (x == lower) 0 else x) }
					} else {
						{ ..learned, seen: List.map_with_index(sized(learned.seen), |x, j| if (j == i) lower else x) }
					}
				}
				Err(_) => learned
			}
		}
	}

	# a key whose code is the ASCII character it types unshifted on a US
	# layout (a letter's code is its capital)
	printable : U64 -> Bool
	printable = |code| code >= 32 and code <= 96

	# the character a key types on a US layout under the meta prefix, where
	# no text arrives: a letter in lower case, and with Shift a letter in
	# upper case and a digit or punctuation mark as Shift turns it
	base : U64, Bool -> U8
	base = |code, shift|
		if code >= 'A' and code <= 'Z' {
			U64.to_u8_wrap(if (shift) code else code + 32)
		} else if shift {
			match List.find_first(us_shifted, |p| U8.to_u64(p.key) == code) {
				Ok(p) => p.shifted
				Err(_) => U64.to_u8_wrap(code)
			}
		} else {
			U64.to_u8_wrap(code)
		}

	us_shifted : List({ key : U8, shifted : U8 })
	us_shifted = [{ key: '1', shifted: '!' }, { key: '2', shifted: '@' }, { key: '3', shifted: '#' }, { key: '4', shifted: '$' }, { key: '5', shifted: '%' }, { key: '6', shifted: '^' }, { key: '7', shifted: '&' }, { key: '8', shifted: '*' }, { key: '9', shifted: '(' }, { key: '0', shifted: ')' }, { key: '-', shifted: '_' }, { key: '=', shifted: '+' }, { key: '[', shifted: '{' }, { key: ']', shifted: '}' }, { key: '\\', shifted: '|' }, { key: ';', shifted: ':' }, { key: '\'', shifted: '"' }, { key: ',', shifted: '<' }, { key: '.', shifted: '>' }, { key: '/', shifted: '?' }, { key: '`', shifted: '~' }]

	# the paste chord, on the key that types v under the layout (`c`, char_of)
	paste_chord : U64, Mods, Bool -> Bool
	paste_chord = |c, m, command| c == 'V' and (if (command) m.super and !(m.ctrl) else m.ctrl and m.shift and !(m.super))

	# the paste chord's name, as the hint line writes it
	paste_name : Bool -> Str
	paste_name = |command| if (command) "Cmd+V" else "Ctrl+Shift+V"

	# Whether the text reported for a press is a character the layout
	# composed, which the press sends in place of its chord: any text, but
	# with Control alone held the character the key types (`c`, char_of)
	# is the chord's, not a composition.
	composes : Str, U64, Mods -> Bool
	composes = |text, c, m|
		if text == "" {
			Bool.False
		} else if window_ctrl(m) {
			Str.to_utf8(text) != [base(c, Bool.False)] and Str.to_utf8(text) != [U64.to_u8_wrap(c)]
		} else {
			Bool.True
		}

	# What one press does, given the text the window system reports for it
	# (the next event's, "" when there is none) and what the layout types on
	# each key: the bytes it sends, whether that text is dropped (the press
	# was encoded here or belongs to the window; text after the next release
	# is not), and the key held after it.
	Press : { bytes : List(U8), swallow : Bool, held : Held, paste : Bool }

	press : Keys.Key, Str, Mods, Layout, TermGrid.Modes, Bool, U64, Held -> Press
	press = |k, text, m, keys, modes, command, now, held| {
		code = Keys.key_code(k)
		c = char_of(code, keys)
		composed = composes(text, c, m)
		meta = m.alt and !command
		hold = |b| { bytes: b, swallow: Bool.True, held: Holding({ key: k, bytes: b, at: now, sent: 0 }), paste: Bool.False }
		plain = { bytes: [], swallow: Bool.False, held: Holding({ key: k, bytes: [], at: now, sent: 0 }), paste: Bool.False }
		if is_modifier(k) {
			{ bytes: [], swallow: Bool.False, held, paste: Bool.False }
		} else if paste_chord(c, m, command) {
			{ bytes: [], swallow: Bool.True, held: Nothing, paste: Bool.True }
		} else if Pane.kept_code(window_ctrl(m), code) or m.super {
			{ bytes: [], swallow: Bool.True, held: Nothing, paste: Bool.False }
		} else if composed and printable(code) {
			plain
		} else {
			match named(k, m, modes, meta) {
				Ok(b) => hold(b)
				Err(_) =>
					match control(c) {
						Ok(x) if m.ctrl => hold(prefixed(meta, [x]))
						_ =>
							if (meta and printable(code)) hold([esc, base(code, m.shift)]) else plain
					}
			}
		}
	}

	# whether a key is held for repeat
	holding : Held -> Bool
	holding = |h|
		match h {
			Holding(_) => Bool.True
			Nothing => Bool.False
		}

	# repeats a key held since `at` owes by `now`
	repeats_due : U64, U64 -> U64
	repeats_due = |at, now| if (now < at + repeat_delay_ms) 0 else (now - at - repeat_delay_ms) // repeat_every_ms + 1

	# The frame's key and text events in the order the window system
	# delivered them. Scripted input (roc-ray's --host-keys and --host-text,
	# Keys.set_source! and Keys.set_text!) sets the key bits and the text and
	# records no event, so a frame with no key or text event is read from
	# those: the text, each key pressed, then each key released.
	key_events : Devices.Snapshot -> List(Devices.Event)
	key_events = |d| {
		keyed = List.keep_if(
			d.events,
			|e|
				match e {
					KeyPressed(_) => Bool.True
					KeyReleased(_) => Bool.True
					Text(_) => Bool.True
					_ => Bool.False
				},
		)
		if List.is_empty(keyed) {
			keys = List.keep_oks(List.map_with_index(d.keys, |_, i| Keys.from_code(i)), |k| k)
			pressed = List.map(List.keep_if(keys, |k| d.is_key_pressed(k)), |k| KeyPressed(k))
			released = List.map(List.keep_if(keys, |k| d.is_key_released(k)), |k| KeyReleased(k))
			text = if (d.text_input == "") [] else [Text(d.text_input)]
			List.join([text, pressed, released])
		} else {
			keyed
		}
	}

	# The page a press moves the history, when `history` is on and the press
	# is Shift with Page Up (back, -1) or Page Down (1)
	page_of : Keys.Key, Mods, Bool -> I64
	page_of = |k, m, history|
		if !history or !(m.shift) or m.ctrl or m.alt or m.super {
			0
		} else if Keys.key_code(k) == Keys.key_code(KeyPageUp) {
			-1
		} else if Keys.key_code(k) == Keys.key_code(KeyPageDown) {
			1
		} else {
			0
		}

	# a press of a key that is not a modifier
	is_press : Devices.Event -> Bool
	is_press = |e|
		match e {
			KeyPressed(k) => !(is_modifier(k))
			_ => Bool.False
		}

	is_text : Devices.Event -> Bool
	is_text = |e|
		match e {
			Text(_) => Bool.True
			_ => Bool.False
		}

	# a frame's keys with the history's page keys sent to the program, on a
	# US layout
	step : Devices.Snapshot, TermGrid.Modes, Bool, U64, Held -> Step
	step = |d, modes, command, now, held| frame(d, modes, us_keys, command, Bool.False, now, held)

	# One frame of the keyboard while the coach has it: its key and text
	# events with the modifiers held at the frame's end, then the repeats the
	# held key owes. Text that follows a press of its own key is what that
	# key repeats. With `history` on, Shift with Page Up or Page Down (and
	# no other modifier) pages the panel through the terminal's history,
	# as most terminals have it, and sends the program nothing; `page`
	# counts the pages, negative toward the oldest. The panel turns
	# `history` off on the alternate screen, which has no history, so a
	# full-screen program hears those keys. `keys` is what the layout types
	# on each key; each press that types a letter teaches it (learn).
	frame : Devices.Snapshot, TermGrid.Modes, Layout, Bool, Bool, U64, Held -> Step
	frame = |d, modes, keys, command, history, now, held0| {
		m = mods_of(d)
		evs = key_events(d)
		# one press and one text in the frame: the text is surely that press's
		alone = List.len(List.keep_if(evs, is_press)) == 1 and List.len(List.keep_if(evs, is_text)) == 1
		text_after = |i|
			match List.get(evs, i + 1) {
				Ok(Text(s)) => s
				_ => ""
			}
		folded = List.fold(
			List.map_with_index(evs, |e, i| { e, text: text_after(i) }),
			{ bytes: [], swallow: Bool.False, held: held0, paste: Bool.False, page: 0, learned: keys.learned },
			|acc, ev|
				match ev.e {
					KeyPressed(k) if page_of(k, m, history) != 0 => { ..acc, swallow: Bool.True, held: Nothing, page: acc.page + page_of(k, m, history) }
					KeyPressed(k) => {
						p = press(k, ev.text, m, { ..keys, learned: acc.learned }, modes, command, now, acc.held)
						{ ..acc, bytes: List.concat(acc.bytes, p.bytes), swallow: (if (is_modifier(k)) acc.swallow else p.swallow), held: p.held, paste: acc.paste or p.paste, learned: learn(acc.learned, Keys.key_code(k), ev.text, m, alone) }
					}
					KeyReleased(k) =>
						match acc.held {
							Holding(h) if Keys.key_code(h.key) == Keys.key_code(k) => { ..acc, held: Nothing, swallow: Bool.False }
							_ => { ..acc, swallow: Bool.False }
						}
					Text(s) =>
						if acc.swallow or m.super {
							acc
						} else {
							t = Str.to_utf8(s)
							held = match acc.held {
								Holding(h) if h.at == now => Holding({ ..h, bytes: List.concat(h.bytes, t) })
								other => other
							}
							{ ..acc, bytes: List.concat(acc.bytes, t), held }
						}
					_ => acc
				},
		)
		match folded.held {
			Holding(h) if d.is_key_down(h.key) and !(List.is_empty(h.bytes)) => {
				due = repeats_due(h.at, now)
				extra = if (due > h.sent) due - h.sent else 0
				{ bytes: List.concat(folded.bytes, List.join(List.repeat(h.bytes, extra))), held: Holding({ ..h, sent: U64.max(due, h.sent) }), paste: folded.paste, page: folded.page, learned: folded.learned }
			}
			Holding(h) if d.is_key_down(h.key) => { bytes: folded.bytes, held: folded.held, paste: folded.paste, page: folded.page, learned: folded.learned }
			_ => { bytes: folded.bytes, held: Nothing, paste: folded.paste, page: folded.page, learned: folded.learned }
		}
	}

	# ── the wheel ──────────────────────────────────────────────────────────
	# The mouse wheel over the panel goes where a terminal sends it. A
	# program that has asked for mouse reports hears each notch as a wheel
	# press at the cell under the pointer, in SGR's form when it asked for
	# that and X10's otherwise. On the alternate screen, where a full-screen
	# program draws and no history is kept, a program that has left
	# alternate scroll on hears each notch as `notch_rows` presses of the up
	# or down arrow. Anywhere else the wheel moves the panel through the
	# terminal's history, `notch_rows` rows a notch, and the program hears
	# nothing.
	#
	# The panel reads the wheel as whole notches (Notch.whole): a frame's
	# sum counts whole, so a fast turn brings several notches in one frame,
	# and the fraction short of a notch waits for the next frame, so a slow
	# trackpad drag moves a notch each time its fractions add up to one. A
	# turn the other way drops what was waiting, and so does the pointer
	# leaving the panel, so no notch lands from a movement the athlete has
	# undone. Each report is one notch, as a terminal that does not amplify
	# the wheel sends it; how far a report moves is the program's to decide
	# (Claude Code moves a few lines a report, times its own scroll speed,
	# and speeds up on a fast spin).
	Wheel : [History(I64), Send(List(U8))]

	# the rows a wheel notch moves, as most terminals move them
	notch_rows : U64
	notch_rows = 3

	# What `notches` of the wheel do, positive toward the user (down), over
	# the 1-based cell `at`.
	wheel : I64, TermGrid.Grid, { col : U64, row : U64 } -> Wheel
	wheel = |notches, g, at| {
		n = (I64.to_u64_try(if (notches < 0) 0 - notches else notches)) ?? 0
		up = notches < 0
		if notches == 0 {
			History(0)
		} else if g.modes.mouse {
			Send(List.join(List.repeat(report(if (up) 64 else 65, Bool.False, g.modes.sgr, at), n)))
		} else if g.alternate {
			if (g.modes.alt_scroll) Send(List.join(List.repeat((named(if (up) KeyUp else KeyDown, none, g.modes, Bool.False)) ?? [], n * notch_rows))) else History(0)
		} else {
			History(notches * U64.to_i64_wrap(notch_rows))
		}
	}

	# the whole notches a frame's wheel brings over the panel and the
	# fraction left waiting, at most `cap` a frame (Notch.whole)
	spin : F32, F32, U64 -> { notches : I64, rest : F32 }
	spin = |rest, wheel_y, cap| Notch.whole(rest, wheel_y, cap)

	# The most notches one frame takes over a screen of `rows`: the notches
	# whose `notch_rows` fill the screen, and at least one. No frame moves
	# the history more than a screen, which the eye follows from one frame
	# to the next, and a flick sends a program no more reports in a frame
	# than a screen's worth of rows at a terminal's usual three a notch.
	spin_cap : U64 -> U64
	spin_cap = |rows| U64.max(1, rows // notch_rows)

	# ── the left button ────────────────────────────────────────────────────
	# A left press over the grid's cells reaches a program that has asked
	# for mouse reports as a press at the cell under the pointer, in the
	# form it asked for, and the release of a press that went out follows
	# wherever the pointer is then, at the nearest cell, so the program
	# never holds a button the athlete has let go. A press anywhere else
	# (the panel's header and hint, the divider, outside the panel), while
	# the program has asked for no reports, or while the panel shows rows
	# of the history in place of the live screen, whose cells are not the
	# ones the program drew there, goes nowhere, and so does its release.
	# A program that turns reports off while the button is held hears no
	# release, since it has asked for none.
	#
	# Mouse reporting's four modes reach the window as one bit (the
	# helper's modes byte), so a program in X10 compatibility mode (9),
	# which asks for presses alone, hears the releases too, written as a
	# press of button 3, which a reader of the other modes' reports
	# parses. Motion with the button held, which modes 1002 and 1003 ask
	# for and a drag that selects text needs, is not sent: one bit cannot
	# tell those modes from 1000, whose program expects no motion.
	#
	# What a frame's input says of the left button: pressed and released
	# at least once in the frame, held at its end, whether the pointer is
	# over the grid's cells, whether the panel shows the live screen, and
	# the cell under the pointer or nearest it.
	Button : { pressed : Bool, released : Bool, down : Bool, over : Bool, live : Bool, at : { col : U64, row : U64 } }

	# The reports a frame's left button sends, and whether a press that
	# went out is held after it; `sent` says one was before the frame. A
	# press and its release inside one frame both go, the press first; a
	# release and a new press inside one frame send the old press's
	# release, then the new press.
	click : Bool, Button, TermGrid.Modes -> { bytes : List(U8), sent : Bool }
	click = |sent, p, m| {
		ends = sent and p.released
		held = sent and !(p.released)
		starts = !held and p.pressed and p.over and p.live and m.mouse
		bytes = List.join([
			if (ends and m.mouse) report(0, Bool.True, m.sgr, p.at) else [],
			if (starts) report(0, Bool.False, m.sgr, p.at) else [],
			if (starts and !(p.down)) report(0, Bool.True, m.sgr, p.at) else [],
		])
		{ bytes, sent: held or (starts and p.down) }
	}

	# What the pointer leaves between frames: whether a press that went to
	# the program is held, and the fraction of a wheel notch waiting.
	Pointer : { sent : Bool, rest : F32 }

	no_pointer : Pointer
	no_pointer = { sent: Bool.False, rest: 0.0 }

	# One mouse report: `button` (0 the left, 64 and 65 the wheel up and
	# down) pressed, or released, at the cell's column and row. SGR writes
	# the numbers in decimal and ends a release with `m` in place of `M`;
	# X10 writes each as one byte past 32, a release as button 3, so it
	# reaches column and row 223 at most.
	report : U64, Bool, Bool, { col : U64, row : U64 } -> List(U8)
	report = |button, released, sgr, at|
		if sgr {
			List.join([[esc, '[', '<'], digits(button), [';'], digits(at.col), [';'], digits(at.row), [if (released) 'm' else 'M']])
		} else {
			x10 = |v| U64.to_u8_wrap(32 + U64.min(223, v))
			[esc, '[', 'M', U64.to_u8_wrap(32 + (if (released) 3 else button)), x10(at.col), x10(at.row)]
		}

	# ── paste ──────────────────────────────────────────────────────────────
	# Pasted text as xterm sends it: the bytes xterm replaces with a space
	# in any pasted text (NUL, the editing and job-control characters and
	# ESC, so a paste cannot end its own bracket or interrupt the program),
	# then framed by ESC [200~ and ESC [201~ while the program has set
	# bracketed paste, and otherwise with each newline sent as Enter.
	stripped : List(U8)
	stripped = [0x00, 0x08, 0x05, 0x04, 0x1B, 0x7F, 0x03, 0x1C, 0x15, 0x1A, 0x11, 0x13, 0x17, 0x16, 0x12, 0x0F]

	paste_bytes : Str, Bool -> List(U8)
	paste_bytes = |text, bracketed| {
		clean = List.map(Str.to_utf8(text), |b| if (List.contains(stripped, b)) ' ' else b)
		if (bracketed) List.join([paste_open, clean, paste_close])
		else List.map(clean, |b| if (b == '\n') '\r' else b)
	}

	paste_open : List(U8)
	paste_open = [esc, '[', '2', '0', '0', '~']

	paste_close : List(U8)
	paste_close = [esc, '[', '2', '0', '1', '~']

	# ── the bytes on their way ─────────────────────────────────────────────
	# What the window has typed and the helper has not yet taken, and
	# whether the bytes sent so far leave a bracketed paste open. One
	# write is out at a time, so the terminal receives the bytes in the
	# order they were typed, and a write carries at most a chunk, well
	# under the largest frame the helper takes from a window.
	Out : { busy : Bool, queued : List(U8), open : Bool }

	idle_out : Out
	idle_out = { busy: Bool.False, queued: [], open: Bool.False }

	chunk : U64
	chunk = 16384

	# The keys `named` encodes, and the longest sequence any of them sends:
	# every modifier held, Alt as the meta prefix, cursor keys mode set.
	named_keys : List(Keys.Key)
	named_keys = [KeyUp, KeyDown, KeyRight, KeyLeft, KeyHome, KeyEnd, KeyInsert, KeyDelete, KeyPageUp, KeyPageDown, KeyF1, KeyF2, KeyF3, KeyF4, KeyF5, KeyF6, KeyF7, KeyF8, KeyF9, KeyF10, KeyF11, KeyF12, KeyEnter, KeyKpEnter, KeyTab, KeyBackspace, KeyEscape]

	longest_sequence : U64
	longest_sequence = {
		all = { ..none, shift: Bool.True, alt: Bool.True, ctrl: Bool.True }
		keys = List.fold(named_keys, 0, |n, k| U64.max(n, List.len(named(k, all, { ..TermGrid.modes_of(0), cursor_keys: Bool.True }, Bool.True) ?? [])))
		U64.max(keys, U64.max(List.len(paste_open), List.len(paste_close)))
	}

	# Where a write ends: a chunk, or before an ESC that starts within the
	# longest sequence's reach of a full chunk's end, so no paste bracket or
	# key sequence is split between two writes (pasted text holds no ESC
	# of its own).
	cut_at : List(U8) -> U64
	cut_at = |q|
		if List.len(q) <= chunk {
			List.len(q)
		} else {
			back = longest_sequence - 1
			tail = List.sublist(q, { start: chunk - back, len: back })
			match List.find_first_index(tail, |b| b == esc) {
				Ok(i) => chunk - back + i
				Err(_) => chunk
			}
		}

	# where a sequence starts in a list of bytes, the last place it does
	last_index : List(U8), List(U8) -> Try(U64, [NotFound])
	last_index = |l, pat| {
		n = List.len(pat)
		if List.len(l) < n {
			Err(NotFound)
		} else {
			List.fold(
				List.map_with_index(l, |_, i| i),
				Err(NotFound),
				|found, i| if (i + n <= List.len(l) and List.sublist(l, { start: i, len: n }) == pat) Ok(i) else found,
			)
		}
	}

	# whether a paste is open once these bytes follow the ones before
	opened : Bool, List(U8) -> Bool
	opened = |was, bytes|
		match (last_index(bytes, paste_open), last_index(bytes, paste_close)) {
			(Ok(o), Ok(c)) => o > c
			(Ok(_), Err(_)) => Bool.True
			(Err(_), Ok(_)) => Bool.False
			(Err(_), Err(_)) => was
		}

	# the bytes to send now, if any, and the queue after sending them
	next : Out -> { send : List(U8), out : Out }
	next = |o|
		if o.busy or List.is_empty(o.queued) {
			{ send: [], out: o }
		} else {
			n = cut_at(o.queued)
			send = List.take_first(o.queued, n)
			{ send, out: { busy: Bool.True, queued: List.drop_first(o.queued, n), open: opened(o.open, send) } }
		}

	# After a write that failed: the rest of the queue is dropped, since it
	# would land in a terminal that is not taking input, but a paste whose
	# opening bracket went out is closed, or the program would read every
	# later key as pasted. Whether a paste was cut short.
	failed : Out -> { out : Out, cut : Bool }
	failed = |o| {
		cut = o.open or last_index(o.queued, paste_close).is_ok()
		{ out: { busy: Bool.False, queued: (if (o.open) paste_close else []), open: Bool.False }, cut }
	}
}

# the key encoding table: each key that types no text, unmodified, in
# normal and in cursor keys mode
expect {
	n = TermGrid.modes_of(0)
	keys_mode = { ..n, cursor_keys: Bool.True }
	at = |k, modes| TermKeys.named(k, TermKeys.none, modes, Bool.False)
	at(KeyEnter, n) == Ok([13]) and at(KeyKpEnter, n) == Ok([13]) and at(KeyTab, n) == Ok([9]) and at(KeyBackspace, n) == Ok([127]) and at(KeyEscape, n) == Ok([27])
		and at(KeyUp, n) == Ok([27, '[', 'A']) and at(KeyDown, n) == Ok([27, '[', 'B']) and at(KeyRight, n) == Ok([27, '[', 'C']) and at(KeyLeft, n) == Ok([27, '[', 'D'])
		and at(KeyHome, n) == Ok([27, '[', 'H']) and at(KeyEnd, n) == Ok([27, '[', 'F'])
		and at(KeyUp, keys_mode) == Ok([27, 'O', 'A']) and at(KeyLeft, keys_mode) == Ok([27, 'O', 'D']) and at(KeyHome, keys_mode) == Ok([27, 'O', 'H']) and at(KeyEnd, keys_mode) == Ok([27, 'O', 'F'])
		and at(KeyInsert, n) == Ok([27, '[', '2', '~']) and at(KeyDelete, n) == Ok([27, '[', '3', '~']) and at(KeyPageUp, n) == Ok([27, '[', '5', '~']) and at(KeyPageDown, n) == Ok([27, '[', '6', '~'])
		and at(KeyPageUp, keys_mode) == Ok([27, '[', '5', '~'])
		and at(KeyF1, n) == Ok([27, 'O', 'P']) and at(KeyF4, n) == Ok([27, 'O', 'S']) and at(KeyF5, n) == Ok([27, '[', '1', '5', '~']) and at(KeyF6, n) == Ok([27, '[', '1', '7', '~']) and at(KeyF11, n) == Ok([27, '[', '2', '3', '~']) and at(KeyF12, n) == Ok([27, '[', '2', '4', '~'])
		and at(KeyA, n) == Err(NotNamed) and at(KeySpace, n) == Err(NotNamed)
}

# the modifiers xterm encodes: the parameter is 1 + shift + 2 alt + 4
# control, and a modified cursor key ignores cursor keys mode
expect {
	n = { ..TermGrid.modes_of(0), cursor_keys: Bool.True }
	m = TermKeys.none
	TermKeys.named(KeyUp, { ..m, shift: Bool.True }, n, Bool.False) == Ok([27, '[', '1', ';', '2', 'A'])
		and TermKeys.named(KeyLeft, { ..m, alt: Bool.True }, n, Bool.False) == Ok([27, '[', '1', ';', '3', 'D'])
		and TermKeys.named(KeyRight, { ..m, ctrl: Bool.True }, n, Bool.False) == Ok([27, '[', '1', ';', '5', 'C'])
		and TermKeys.named(KeyEnd, { ..m, ctrl: Bool.True, shift: Bool.True }, n, Bool.False) == Ok([27, '[', '1', ';', '6', 'F'])
		and TermKeys.named(KeyDelete, { ..m, ctrl: Bool.True }, n, Bool.False) == Ok([27, '[', '3', ';', '5', '~'])
		and TermKeys.named(KeyF1, { ..m, shift: Bool.True }, n, Bool.False) == Ok([27, '[', '1', ';', '2', 'P'])
		and TermKeys.named(KeyF5, { ..m, alt: Bool.True, ctrl: Bool.True, shift: Bool.True }, n, Bool.False) == Ok([27, '[', '1', '5', ';', '8', '~'])
		and TermKeys.named(KeyTab, { ..m, shift: Bool.True }, n, Bool.False) == Ok([27, '[', 'Z'])
		and TermKeys.named(KeyBackspace, { ..m, ctrl: Bool.True }, n, Bool.False) == Ok([8])
		and TermKeys.named(KeyBackspace, { ..m, alt: Bool.True }, n, Bool.True) == Ok([27, 127])
		and TermKeys.named(KeyEnter, { ..m, alt: Bool.True }, n, Bool.True) == Ok([27, 13])
}

# Control chords: the letters are 1 to 26, Space and 2 are NUL, and xterm's
# other five codes come from [ \ ] 6 / and the digits beside them
expect {
	List.map(['A', 'C', 'D', 'Z'], |c| TermKeys.control(c)) == [Ok(1), Ok(3), Ok(4), Ok(26)]
		and List.map([' ', '2', '[', '3', '\\', '4', ']', '5', '6', '/', '7', '8'], |c| TermKeys.control(c)) == [Ok(0), Ok(0), Ok(27), Ok(27), Ok(28), Ok(28), Ok(29), Ok(29), Ok(30), Ok(31), Ok(31), Ok(127)]
		and TermKeys.control('1') == Err(NoControl) and TermKeys.control(',') == Err(NoControl)
}

# A Control chord follows the layout the system names: on QWERTZ the key
# in Z's place types y and sends 25, the key in Y's place sends 26; on
# AZERTY the key in Q's place sends Ctrl+A, the key beside L sends Ctrl+M,
# and the key in M's place types a comma, which no chord names; on Dvorak
# the key in /'s place sends Ctrl+Z. A key the system names no ASCII
# character for is its US key, so Ctrl+[ is still ESC on QWERTZ, and where
# it names no letter at all on the letter keys Ctrl+C is still an
# interrupt. The tables are what the helper sends, written as what a layout
# types on each key in TermKeys.layout_keys's order, `~` for a key it names
# nothing for: the German, French and Dvorak tables are macOS's own
# answers (term/src/layout_macos.zig's test).
expect {
	told_of = |s| List.map(Str.to_utf8(s), |b| if (b == '~') 0 else b)
	ctrl_told = |told, k| (TermKeys.frame(Devices.none.with_key_down(KeyLeftControl).with_events([KeyPressed(k), KeyReleased(k)]), TermGrid.modes_of(0), { told, learned: TermKeys.no_learning }, Bool.False, Bool.False, 0, Nothing)).bytes
	qwertz = told_of("abcdefghijklmnopqrstuvwxzy0123456789<~~~+#~~,.-")
	azerty = told_of("qbcdefghijkl,noparstuvzxyw~&~\"'(~~!~<)-^$`m~;:=")
	dvorak = told_of("axje.uidchtnmbrl'poygk,qf;0123456789`[]/=\\s-wvz")
	russian = told_of("~~~~~~~~~~~~~~~~~~~~~~~~~~0123456789]-=~~~~~~~/")
	ctrl_told(qwertz, KeyZ) == [25] and ctrl_told(qwertz, KeyY) == [26] and ctrl_told(qwertz, KeyC) == [3] and ctrl_told(qwertz, KeyLeftBracket) == [27]
		and ctrl_told(azerty, KeyQ) == [1] and ctrl_told(azerty, KeyA) == [17] and ctrl_told(azerty, KeyW) == [26] and ctrl_told(azerty, KeyZ) == [23]
		and ctrl_told(azerty, KeySemicolon) == [13] and ctrl_told(azerty, KeyM) == []
		and ctrl_told(dvorak, KeySlash) == [26] and ctrl_told(dvorak, KeyI) == [3] and ctrl_told(dvorak, KeyC) == [10]
		and ctrl_told(russian, KeyC) == [3] and ctrl_told(russian, KeyD) == [4]
		and ctrl_told([], KeyY) == [25] and ctrl_told([], KeyZ) == [26]
}

# Where the system names no layout, the window learns it from typing: a key
# seen twice typing the same letter, each time the frame's only press and
# only text, with no Control, Alt or Super held, is that letter's key, in
# lower case whatever Shift did. One sighting teaches nothing, nor does a
# frame of two presses or of late text, so a stray observation never moves
# a US keyboard's letters. The letter leaves the key it was learned on
# before, so typing under another layout moves it back. A key whose US
# letter sits on another key names no letter. Control, a dead key's accent
# and a digit teach nothing.
expect {
	n = TermGrid.modes_of(0)
	tap = |learned, k, s, shift| (TermKeys.frame((if (shift) Devices.none.with_key_down(KeyLeftShift) else Devices.none).with_events([KeyPressed(k), Text(s), KeyReleased(k)]), n, { told: [], learned }, Bool.False, Bool.False, 0, Nothing))
	twice = |learned, k, s| (tap((tap(learned, k, s, Bool.False)).learned, k, s, Bool.False)).learned
	ctrl = |learned, k| (TermKeys.frame(Devices.none.with_key_down(KeyLeftControl).with_events([KeyPressed(k), KeyReleased(k)]), n, { told: [], learned }, Bool.False, Bool.False, 0, Nothing)).bytes
	none = TermKeys.no_learning
	once = (tap(none, KeyY, "z", Bool.False)).learned
	qwertz = twice(twice(none, KeyY, "z"), KeyZ, "y")
	shifted = (tap((tap(none, KeyY, "Z", Bool.True)).learned, KeyY, "z", Bool.False)).learned
	azerty = twice(none, KeySemicolon, "m")
	back = twice(qwertz, KeyY, "y")
	both = |l| (TermKeys.frame(Devices.none.with_events([KeyPressed(KeyC), KeyPressed(KeyJ), Text("j"), KeyReleased(KeyC), KeyReleased(KeyJ)]), n, { told: [], learned: l }, Bool.False, Bool.False, 0, Nothing)).learned
	late = |l| (TermKeys.frame(Devices.none.with_events([KeyPressed(KeyC), Text("j"), Text("c"), KeyReleased(KeyC)]), n, { told: [], learned: l }, Bool.False, Bool.False, 0, Nothing)).learned
	(tap(none, KeyY, "z", Bool.False)).bytes == ['z']
		and ctrl(once, KeyY) == [25]
		and ctrl(qwertz, KeyY) == [26] and ctrl(qwertz, KeyZ) == [25]
		and ctrl(shifted, KeyY) == [26]
		and ctrl(azerty, KeySemicolon) == [13] and ctrl(azerty, KeyM) == []
		and ctrl(back, KeyY) == [25] and ctrl(back, KeyZ) == [26]
		and ctrl(both(both(none)), KeyC) == [3] and ctrl(both(both(none)), KeyJ) == [10]
		and ctrl(late(late(none)), KeyC) == [3]
		and twice(none, KeyQ, "^") == none and twice(none, Key2, "2") == none
		and (TermKeys.frame(Devices.none.with_key_down(KeyLeftControl).with_events([KeyPressed(KeyY), Text("z"), KeyReleased(KeyY)]), n, { told: [], learned: once }, Bool.False, Bool.False, 0, Nothing)).learned == once
}

# A frame's keys: text is sent as typed, non-ASCII included; a named key
# and a Control chord are encoded, and any text the window system reports
# beside them is dropped; Ctrl+C is an interrupt
expect {
	n = TermGrid.modes_of(0)
	d = Devices.none.with_key_pressed(KeyE).with_events([KeyPressed(KeyE), Text("é"), KeyReleased(KeyE), KeyPressed(KeyEnter), KeyReleased(KeyEnter), Text("中")])
	s = TermKeys.step(d, n, Bool.False, 1000, Nothing)
	c = Devices.none.with_key_down(KeyLeftControl).with_events([KeyPressed(KeyLeftControl), KeyPressed(KeyC), Text("c"), KeyReleased(KeyC)])
	s.bytes == List.join([Str.to_utf8("é"), [13], Str.to_utf8("中")]) and s.held == Nothing and !(s.paste)
		and (TermKeys.step(c, n, Bool.False, 1000, Nothing)).bytes == [3]
}

# Alt on a key that types: the meta prefix where Alt sends no text, and
# the composed text on macOS
expect {
	n = TermGrid.modes_of(0)
	d = Devices.none.with_key_down(KeyLeftAlt).with_events([KeyPressed(KeyB), KeyReleased(KeyB)])
	option = Devices.none.with_key_down(KeyLeftAlt).with_events([KeyPressed(KeyE), Text("€"), KeyReleased(KeyE)])
	(TermKeys.step(d, n, Bool.False, 0, Nothing)).bytes == [27, 'b']
		and (TermKeys.step(d.with_key_down(KeyLeftShift), n, Bool.False, 0, Nothing)).bytes == [27, 'B']
		and (TermKeys.step(option, n, Bool.True, 0, Nothing)).bytes == Str.to_utf8("€")
}

# the window's keys stay the window's: Control with ` Tab + - 0 sends
# nothing, and neither does a Command chord, but paste: Cmd+V on macOS and
# Ctrl+Shift+V elsewhere, and Ctrl+V elsewhere is the control code
expect {
	n = TermGrid.modes_of(0)
	ctrl = Devices.none.with_key_down(KeyLeftControl)
	cmd = Devices.none.with_key_down(KeyLeftSuper)
	at = |d, k, command| TermKeys.step(d.with_events([KeyPressed(k), KeyReleased(k)]), n, command, 0, Nothing)
	List.all([KeyGrave, KeyTab, KeyEqual, KeyMinus, Key0], |k| (at(ctrl, k, Bool.False)).bytes == [])
		and (at(cmd, KeyC, Bool.True)).bytes == [] and !((at(cmd, KeyC, Bool.True)).paste)
		and (at(cmd, KeyV, Bool.True)).paste and !((at(cmd, KeyV, Bool.False)).paste)
		and (at(ctrl.with_key_down(KeyLeftShift), KeyV, Bool.False)).paste and !((at(ctrl.with_key_down(KeyLeftShift), KeyV, Bool.True)).paste)
		and (at(ctrl, KeyV, Bool.False)).bytes == [22] and !((at(ctrl, KeyV, Bool.False)).paste)
		and TermKeys.paste_name(Bool.True) == "Cmd+V" and TermKeys.paste_name(Bool.False) == "Ctrl+Shift+V"
}

# Key repeat: nothing until 500 ms after the press, then one repeat every
# 30 ms, each of what the press typed; a frame that stalls owes every
# repeat it missed, and a released key stops repeating
expect {
	n = TermGrid.modes_of(0)
	first = TermKeys.step(Devices.none.with_key_pressed(KeyX).with_events([KeyPressed(KeyX), Text("x")]), n, Bool.False, 1000, Nothing)
	held = Devices.none.with_key_down(KeyX)
	at = |h, now| TermKeys.step(held, n, Bool.False, now, h)
	early = at(first.held, 1499)
	one = at(early.held, 1500)
	more = at(one.held, 1561)
	gone = TermKeys.step(Devices.none.with_events([KeyReleased(KeyX)]), n, Bool.False, 1600, more.held)
	first.bytes == ['x'] and early.bytes == [] and one.bytes == ['x'] and more.bytes == ['x', 'x'] and gone.bytes == [] and gone.held == Nothing
		and TermKeys.repeats_due(0, 499) == 0 and TermKeys.repeats_due(0, 500) == 1 and TermKeys.repeats_due(0, 529) == 1 and TermKeys.repeats_due(0, 530) == 2 and TermKeys.repeats_due(0, 1490) == 34
}

# a held named key repeats its sequence; a key whose release was lost
# stops when it is no longer down
expect {
	n = TermGrid.modes_of(0)
	first = TermKeys.step(Devices.none.with_key_pressed(KeyBackspace).with_events([KeyPressed(KeyBackspace)]), n, Bool.False, 0, Nothing)
	rep = TermKeys.step(Devices.none.with_key_down(KeyBackspace), n, Bool.False, 530, first.held)
	lost = TermKeys.step(Devices.none, n, Bool.False, 560, rep.held)
	first.bytes == [127] and rep.bytes == [127, 127] and lost.bytes == [] and lost.held == Nothing
}

# paste: bracketed while the program asked for it, newlines as Enter
# otherwise, and ESC and the control characters xterm strips are spaces
expect {
	TermKeys.paste_bytes("a\nb", Bool.True) == List.join([[27, '[', '2', '0', '0', '~'], ['a', '\n', 'b'], [27, '[', '2', '0', '1', '~']])
		and TermKeys.paste_bytes("a\nb", Bool.False) == ['a', '\r', 'b']
		and TermKeys.paste_bytes("x\u(1b)[201~\u(3)é\t", Bool.False) == List.join([['x', ' ', '[', '2', '0', '1', '~', ' '], Str.to_utf8("é"), ['\t']])
}

# one write out at a time, in the order typed, at most a chunk each
expect {
	big = List.repeat('a', TermKeys.chunk + 5)
	a = TermKeys.next({ ..TermKeys.idle_out, queued: big })
	b = TermKeys.next(a.out)
	c = TermKeys.next({ ..a.out, busy: Bool.False })
	TermKeys.chunk == 16384 and List.len(a.send) == TermKeys.chunk and a.out.busy and b.send == [] and List.len(c.send) == 5 and c.out.queued == []
		and TermKeys.next(TermKeys.idle_out) == { send: [], out: TermKeys.idle_out }
}

# a frame of scripted input, which records no event, is read from the key
# bits and the text: the text, the presses, then the releases; a frame with
# events is read from them alone
expect {
	scripted = Devices.none.with_key_pressed(KeyEnter).with_text_input("ab")
	evented = scripted.with_events([Text("x")])
	n = TermGrid.modes_of(0)
	TermKeys.key_events(scripted) == [Text("ab"), KeyPressed(KeyEnter)]
		and TermKeys.key_events(evented) == [Text("x")]
		and (TermKeys.step(scripted, n, Bool.False, 0, Nothing)).bytes == ['a', 'b', 13]
}

# a request never splits a bracket: a full chunk whose last five bytes
# hold an ESC ends before it, and what it sent says whether a paste is
# open
expect {
	q = List.join([List.repeat('a', TermKeys.chunk - 3), TermKeys.paste_open, ['b']])
	a = TermKeys.next({ ..TermKeys.idle_out, queued: q })
	b = TermKeys.next({ ..a.out, busy: Bool.False })
	List.len(a.send) == TermKeys.chunk - 3 and !(a.out.open) and List.take_first(b.send, 6) == TermKeys.paste_open and b.out.open
		and TermKeys.opened(Bool.True, ['x']) and !(TermKeys.opened(Bool.True, TermKeys.paste_close)) and TermKeys.opened(Bool.False, List.concat(TermKeys.paste_close, TermKeys.paste_open))
}

# A request the helper did not take drops the rest of the queue, but a
# paste whose opening bracket went out is still closed and reported cut;
# a paste that never started is dropped whole and reported cut; plain
# typing is dropped and nothing is cut
expect {
	mid = TermKeys.failed({ busy: Bool.True, queued: List.concat(['b', 'c'], TermKeys.paste_close), open: Bool.True })
	whole = TermKeys.failed({ busy: Bool.True, queued: TermKeys.paste_bytes("x", Bool.True), open: Bool.False })
	keys = TermKeys.failed({ busy: Bool.True, queued: ['l', 's'], open: Bool.False })
	mid.out == { busy: Bool.False, queued: TermKeys.paste_close, open: Bool.False } and mid.cut
		and whole.out == TermKeys.idle_out and whole.cut
		and keys.out == TermKeys.idle_out and !(keys.cut)
}

# AltGr composes: a press the window system reports a character for
# sends that character, with Right Alt alone (Linux) or with Control
# (Windows); the text of Control's own letter is the chord's, not a
# composition
expect {
	n = TermGrid.modes_of(0)
	ralt = Devices.none.with_key_down(KeyRightAlt)
	win = ralt.with_key_down(KeyLeftControl)
	at = |d, evs| (TermKeys.step(d.with_events(evs), n, Bool.False, 0, Nothing)).bytes
	at(ralt, [KeyPressed(KeyQ), Text("@"), KeyReleased(KeyQ)]) == ['@']
		and at(win, [KeyPressed(KeyQ), Text("@"), KeyReleased(KeyQ)]) == ['@']
		and at(win, [KeyPressed(KeyE), Text("€"), KeyReleased(KeyE)]) == Str.to_utf8("€")
		and !(TermKeys.composes("c", 'C', { ..TermKeys.none, ctrl: Bool.True })) and !(TermKeys.composes("", 'Q', { ..TermKeys.none, alt: Bool.True }))
		and TermKeys.composes("@", 'Q', { ..TermKeys.none, ctrl: Bool.True, alt: Bool.True, right_alt: Bool.True }) and TermKeys.composes("@", 'Q', { ..TermKeys.none, ctrl: Bool.True })
}

# Control with Right Alt is AltGr's, not the window's: AltGr on a key
# Control alone makes the window's composes for the shell, and Control
# alone on it still sends nothing
expect {
	n = TermGrid.modes_of(0)
	win = Devices.none.with_key_down(KeyRightAlt).with_key_down(KeyLeftControl)
	at = |d, evs| (TermKeys.step(d.with_events(evs), n, Bool.False, 0, Nothing)).bytes
	at(win, [KeyPressed(Key0), Text("}"), KeyReleased(Key0)]) == ['}']
		and at(Devices.none.with_key_down(KeyLeftControl), [KeyPressed(Key0), KeyReleased(Key0)]) == []
		and !(TermKeys.window_ctrl({ ..TermKeys.none, ctrl: Bool.True, right_alt: Bool.True })) and TermKeys.window_ctrl({ ..TermKeys.none, ctrl: Bool.True })
}

# Alt with no character is the meta prefix before the key's US character,
# shifted as Shift shifts it
expect {
	n = TermGrid.modes_of(0)
	lalt = Devices.none.with_key_down(KeyLeftAlt)
	at = |d, evs| (TermKeys.step(d.with_events(evs), n, Bool.False, 0, Nothing)).bytes
	at(lalt, [KeyPressed(KeyQ), KeyReleased(KeyQ)]) == [27, 'q']
		and at(lalt.with_key_down(KeyLeftShift), [KeyPressed(Key1), KeyReleased(Key1)]) == [27, '!']
		and at(lalt.with_key_down(KeyLeftShift), [KeyPressed(KeySlash), KeyReleased(KeySlash)]) == [27, '?']
		and TermKeys.base('1', Bool.False) == '1' and TermKeys.base('A', Bool.True) == 'A' and TermKeys.base(' ', Bool.True) == ' '
}

# The longest key sequence is Ctrl+Shift on F5 to F12, `ESC [15;6~`, seven
# bytes; one queued a chunk's end away is sent whole in the next request,
# never split across two
expect {
	key = TermKeys.named(KeyF5, { ..TermKeys.none, ctrl: Bool.True, shift: Bool.True }, TermGrid.modes_of(0), Bool.False) ?? []
	q = List.join([List.repeat('a', TermKeys.chunk - 6), key, ['b']])
	a = TermKeys.next({ ..TermKeys.idle_out, queued: q })
	b = TermKeys.next({ ..a.out, busy: Bool.False })
	key == [27, '[', '1', '5', ';', '6', '~'] and TermKeys.longest_sequence == 7
		and List.len(a.send) == TermKeys.chunk - 6 and List.take_first(b.send, 7) == key
}

# Shift with Page Up or Page Down pages the history while the panel keeps
# one, and sends the program nothing; with Control, Alt or no Shift, or
# with the history off on the alternate screen, the program hears the key
expect {
	n = TermGrid.modes_of(0)
	tap = |d, k| d.with_events([KeyPressed(k), KeyReleased(k)])
	shift = Devices.none.with_key_down(KeyLeftShift)
	up = TermKeys.frame(tap(shift, KeyPageUp), n, TermKeys.us_keys, Bool.False, Bool.True, 0, Nothing)
	down = TermKeys.frame(tap(shift, KeyPageDown), n, TermKeys.us_keys, Bool.False, Bool.True, 0, Nothing)
	up.page == -1 and up.bytes == [] and down.page == 1 and down.bytes == []
		and (TermKeys.frame(tap(shift, KeyPageUp), n, TermKeys.us_keys, Bool.False, Bool.False, 0, Nothing)).bytes == [27, '[', '5', ';', '2', '~']
		and (TermKeys.frame(tap(Devices.none, KeyPageUp), n, TermKeys.us_keys, Bool.False, Bool.True, 0, Nothing)).bytes == [27, '[', '5', '~']
		and (TermKeys.frame(tap(shift.with_key_down(KeyLeftControl), KeyPageUp), n, TermKeys.us_keys, Bool.False, Bool.True, 0, Nothing)).page == 0
		and (TermKeys.step(tap(shift, KeyPageUp), n, Bool.False, 0, Nothing)).page == 0
}

# The wheel: through the history on the primary screen, three rows a
# notch; as mouse reports at the pointer's cell to a program that asked
# for them, in SGR's form or X10's; as arrows on the alternate screen
# while alternate scroll is on, and nowhere while it is off
expect {
	g = { ..TermGrid.empty, cols: 80, rows: 24, total: 100, top: 76 }
	at = { col: 5, row: 7 }
	sgr = { ..g, modes: { ..TermGrid.modes_of(0), mouse: Bool.True, sgr: Bool.True } }
	x10 = { ..g, modes: { ..TermGrid.modes_of(0), mouse: Bool.True } }
	alt = { ..g, alternate: Bool.True, total: 24, top: 0, modes: { ..TermGrid.modes_of(0), alt_scroll: Bool.True } }
	TermKeys.wheel(-1, g, at) == History(-3) and TermKeys.wheel(2, g, at) == History(6) and TermKeys.wheel(0, g, at) == History(0)
		and TermKeys.wheel(-1, sgr, at) == Send(Str.to_utf8("\u(1b)[<64;5;7M")) and TermKeys.wheel(2, sgr, at) == Send(Str.to_utf8("\u(1b)[<65;5;7M\u(1b)[<65;5;7M"))
		and TermKeys.wheel(-1, x10, at) == Send([27, '[', 'M', 96, 37, 39]) and TermKeys.wheel(1, x10, { col: 300, row: 1 }) == Send([27, '[', 'M', 97, 255, 33])
		and TermKeys.wheel(-1, alt, at) == Send(List.join(List.repeat([27, '[', 'A'], 3))) and TermKeys.wheel(1, { ..alt, modes: { ..alt.modes, cursor_keys: Bool.True } }, at) == Send(List.join(List.repeat([27, 'O', 'B'], 3)))
		and TermKeys.wheel(-1, { ..alt, modes: TermGrid.modes_of(0) }, at) == History(0)
		and TermKeys.wheel(-1, { ..alt, modes: { ..sgr.modes, alt_scroll: Bool.True } }, at) == Send(Str.to_utf8("\u(1b)[<64;5;7M"))
}

# The whole of a frame's wheel counts: a delta of three is three notches
# toward the user's opposite, ten deltas of 0.3 make three notches between
# them with nothing left over, a turn the other way drops the fraction
# waiting, and no frame takes more than the cap, dropping the rest
expect {
	three = TermKeys.spin(0.0, -3.0, 9)
	tenths = List.fold(
		List.repeat(-0.3, 10),
		{ n: 0, rest: 0.0 },
		|acc, w| {
			s = TermKeys.spin(acc.rest, w, 9)
			{ n: acc.n + s.notches, rest: s.rest }
		},
	)
	back = TermKeys.spin(0.7, 0.5, 9)
	flick = TermKeys.spin(0.4, -40.0, 9)
	three == { notches: 3, rest: 0.0 } and TermKeys.spin(0.0, 3.0, 9) == { notches: -3, rest: 0.0 }
		and tenths.n == 3 and tenths.rest == 0.0
		and back.notches == 0 and (back.rest + 0.5).abs() < 0.0001
		and (TermKeys.spin(-0.7, 0.5, 9)).notches == -1
		and flick == { notches: 9, rest: 0.0 } and TermKeys.spin(0.0, 40.0, 9) == { notches: -9, rest: 0.0 }
		and (TermKeys.spin(0.25, 0.0, 9)) == { notches: 0, rest: 0.25 }
}

# a frame moves at most a screen: the notches whose three rows fill the
# panel's rows, and one on a screen shorter than a notch
expect TermKeys.spin_cap(28) == 9 and TermKeys.spin_cap(24) == 8 and TermKeys.spin_cap(2) == 1 and TermKeys.spin_cap(0) == 1

# a press over the grid reaches a program that asked for reports, at the
# pointer's cell, in SGR's form with `m` for the release or X10's with
# button 3; a press and release in one frame send both
expect {
	sgr = { ..TermGrid.modes_of(0), mouse: Bool.True, sgr: Bool.True }
	x10 = { ..TermGrid.modes_of(0), mouse: Bool.True }
	at = { col: 5, row: 3 }
	press = { pressed: Bool.True, released: Bool.False, down: Bool.True, over: Bool.True, live: Bool.True, at }
	tap = { ..press, released: Bool.True, down: Bool.False }
	up = { ..press, pressed: Bool.False, released: Bool.True, down: Bool.False, at: { col: 1, row: 24 } }
	TermKeys.click(Bool.False, press, sgr) == { bytes: Str.to_utf8("\u(1b)[<0;5;3M"), sent: Bool.True }
		and TermKeys.click(Bool.True, up, sgr) == { bytes: Str.to_utf8("\u(1b)[<0;1;24m"), sent: Bool.False }
		and TermKeys.click(Bool.False, tap, sgr) == { bytes: Str.to_utf8("\u(1b)[<0;5;3M\u(1b)[<0;5;3m"), sent: Bool.False }
		and TermKeys.click(Bool.False, press, x10) == { bytes: [27, '[', 'M', 32, 37, 35], sent: Bool.True }
		and TermKeys.click(Bool.True, up, x10) == { bytes: [27, '[', 'M', 35, 33, 56], sent: Bool.False }
		and TermKeys.click(Bool.False, tap, x10) == { bytes: [27, '[', 'M', 32, 37, 35, 27, '[', 'M', 35, 37, 35], sent: Bool.False }
		and TermKeys.click(Bool.False, { ..press, at: { col: 300, row: 1000 } }, x10) == { bytes: [27, '[', 'M', 32, 255, 255], sent: Bool.True }
		and TermKeys.click(Bool.False, { ..press, at: { col: 300, row: 1000 } }, sgr) == { bytes: Str.to_utf8("\u(1b)[<0;300;1000M"), sent: Bool.True }
}

# Not sent: a press off the grid's cells, one while the program has asked
# for no reports, one while the panel shows the history, and the release
# of a press that was not sent. A held press stays held, and its release
# goes even off the grid and away from the live screen.
expect {
	sgr = { ..TermGrid.modes_of(0), mouse: Bool.True, sgr: Bool.True }
	at = { col: 5, row: 3 }
	press = { pressed: Bool.True, released: Bool.False, down: Bool.True, over: Bool.True, live: Bool.True, at }
	up = { ..press, pressed: Bool.False, released: Bool.True, down: Bool.False, over: Bool.False, live: Bool.False }
	still = { ..press, pressed: Bool.False, over: Bool.False }
	nothing = |s| { bytes: [], sent: s }
	TermKeys.click(Bool.False, { ..press, over: Bool.False }, sgr) == nothing(Bool.False)
		and TermKeys.click(Bool.False, press, TermGrid.modes_of(0)) == nothing(Bool.False)
		and TermKeys.click(Bool.False, { ..press, live: Bool.False }, sgr) == nothing(Bool.False)
		and TermKeys.click(Bool.False, up, sgr) == nothing(Bool.False)
		and TermKeys.click(Bool.True, still, sgr) == nothing(Bool.True)
		and TermKeys.click(Bool.True, up, sgr) == { bytes: Str.to_utf8("\u(1b)[<0;5;3m"), sent: Bool.False }
		and TermKeys.click(Bool.True, up, TermGrid.modes_of(0)) == nothing(Bool.False)
		and TermKeys.click(Bool.True, { ..press, released: Bool.True, at: { col: 7, row: 2 } }, sgr) == { bytes: Str.to_utf8("\u(1b)[<0;7;2m\u(1b)[<0;7;2M"), sent: Bool.True }
}

# xterm's codes for the marks a layout may type unshifted: ^ is 30, _ is
# 31 and @ is NUL, so on AZERTY Ctrl with the key that types ^ sends 30
# and Ctrl with the key that types _ sends 31
expect {
	azerty = List.map(Str.to_utf8("qbcdefghijkl,noparstuvzxyw~&~\"'(-~_~~)=^$*m~;:!"), |b| if (b == '~') 0 else b)
	at = |k| (TermKeys.frame(Devices.none.with_key_down(KeyLeftControl).with_events([KeyPressed(k), KeyReleased(k)]), TermGrid.modes_of(0), { ..TermKeys.us_keys, told: azerty }, Bool.False, Bool.False, 0, Nothing)).bytes
	TermKeys.control('^') == Ok(30) and TermKeys.control('_') == Ok(31) and TermKeys.control('@') == Ok(0)
		and at(KeyLeftBracket) == [30] and at(Key8) == [31]
}

# What the system told comes before anything learned: where it names any
# key, a key it names nothing for is its US key, whatever was learned
expect {
	told = List.map(Str.to_utf8("ab~defghijklmnopqrstuvwxyz0123456789`-=[]\\;',./"), |b| if (b == '~') 0 else b)
	learned = List.map_with_index(List.repeat(0, 47), |_, i| if (i == 2) 'j' else 0)
	TermKeys.char_of('C', { told, learned: { keys: learned, seen: [] } }) == 'C' and TermKeys.char_of('C', { told: [], learned: { keys: learned, seen: [] } }) == 'J'
}

# the paste chord follows the layout too: Ctrl+Shift with the key that
# types v pastes, so on Dvorak it is the key in .'s place
expect {
	dvorak = Str.to_utf8("axje.uidchtnmbrl'poygk,qf;0123456789`[]/=\\s-wvz")
	at = |k| TermKeys.frame(Devices.none.with_key_down(KeyLeftControl).with_key_down(KeyLeftShift).with_events([KeyPressed(k), KeyReleased(k)]), TermGrid.modes_of(0), { ..TermKeys.us_keys, told: dvorak }, Bool.False, Bool.False, 0, Nothing)
	(at(KeyPeriod)).paste and !((at(KeyV)).paste)
}

# a key the system marks as naming no character, whose US letter another
# key types, sends no chord: on a layout that types i on the key in ''s
# place and ı on the key in I's place, Ctrl with the latter sends nothing
expect {
	told = List.map_with_index(TermKeys.layout_keys, |c, i| if (i == 8) TermKeys.layout_none else if (c == '\'') 'i' else if (c >= 'A' and c <= 'Z') c + 32 else c)
	at = |k| (TermKeys.frame(Devices.none.with_key_down(KeyLeftControl).with_events([KeyPressed(k), KeyReleased(k)]), TermGrid.modes_of(0), { ..TermKeys.us_keys, told }, Bool.False, Bool.False, 0, Nothing)).bytes
	at(KeyI) == [] and at(KeyApostrophe) == [9] and TermKeys.char_of('I', { ..TermKeys.us_keys, told }) == 0
}
