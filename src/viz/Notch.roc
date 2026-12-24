Notch :: [].{
	# The window's one reading of the scroll wheel. A notch is one unit of
	# the wheel's delta: the step a mouse wheel's click reports, and the unit
	# a trackpad reports fractions of. GLFW, which roc-ray's window sits on,
	# reports a mouse wheel's click as one notch on every system; a trackpad
	# on macOS as a tenth of the points the system scrolled by, its momentum
	# after the fingers lift included; a touchpad on Windows in 120ths of a
	# notch, and its pinch as the wheel with Control held; and a touchpad on
	# X11 as whole clicks. The window reads the sum of every report since the
	# frame before, positive away from the user.
	#
	# Nothing GLFW reports tells a mouse from a trackpad: its scroll callback
	# carries the two offsets alone, the flag macOS sets on a trackpad's
	# precise deltas is read inside GLFW and not passed on, and on Windows a
	# fine-resolution wheel reports fractions of 120 as a touchpad does. So a
	# notch is one row of a list or one step of a zoom whatever reported it.

	# ── whole notches ──────────────────────────────────────────────────────
	# The whole notches a frame's wheel brings, positive toward the user
	# (down), and the fraction it leaves for the next frame: `rest` is what
	# the frame before left, `wheel_y` this frame's delta as the window reads
	# it (positive away from the user), and `cap` the most notches one frame
	# takes. The fraction short of a whole notch waits, so small deltas add
	# up to a notch; a turn the other way drops what was waiting, so no notch
	# lands from a movement the athlete has undone. A sum within a thousandth
	# of a whole notch is that notch, so fractions that add up to one in
	# floating point make one. A turn past the cap moves the cap and leaves
	# nothing waiting, so what scrolls stops when the hand does.
	whole : F32, F32, U64 -> { notches : I64, rest : F32 }
	whole = |rest, wheel_y, cap| {
		d = 0.0 - wheel_y
		kept = if ((rest > 0.0 and d < 0.0) or (rest < 0.0 and d > 0.0)) 0.0 else rest
		total = kept + d
		near = (F32.round_to_i64_try(total)) ?? 0
		count = if ((total - I64.to_f32(near)).abs() < 0.001) near else (F32.to_i64_try(total)) ?? 0
		lim = U64.to_i64_wrap(cap)
		left = total - I64.to_f32(count)
		if (count > lim) { notches: lim, rest: 0.0 }
		else if (count < 0 - lim) { notches: 0 - lim, rest: 0.0 }
		else { notches: count, rest: if (left.abs() < 0.001) 0.0 else left }
	}

	# ── a list's rows ──────────────────────────────────────────────────────
	# A list moves a whole row a notch, down for a notch toward the user.
	# The fraction waiting belongs to the list it was scrolled over, named by
	# `key`: a wheel over another list, a view's list being another list,
	# drops it, and so does a left press. A frame moves at most `frame_rows`,
	# a pace the eye follows from one frame to the next; a flick on macOS
	# brings the system's own momentum, which slows to a stop, so the list
	# follows it by distance and stops where it stops.
	Rest : { key : U64, rest : F32 }

	no_rest : Rest
	no_rest = { key: 0, rest: 0.0 }

	frame_rows : U64
	frame_rows = 4

	# the rows a frame's wheel delta moves the list `key` by, and the rest
	# after it; `press` is a left press this frame
	rows : Rest, U64, F32, Bool -> { rows : I64, rest : Rest }
	rows = |r, key, wheel_y, press| {
		base = if (press or key != r.key) 0.0 else r.rest
		if wheel_y == 0.0 {
			{ rows: 0, rest: { key: r.key, rest: if (press) 0.0 else r.rest } }
		} else {
			w = whole(base, wheel_y, frame_rows)
			{ rows: w.notches, rest: { key, rest: w.rest } }
		}
	}

	# ── a zoom ─────────────────────────────────────────────────────────────
	# A zoom moves by its step raised to the frame's notches (`factor`), so a
	# movement zooms by the same factor however the frames cut it, a few
	# hundredths of a notch zoom by their share, and the same movement back
	# returns to the same view. No frame zooms more than `frame_notches`, one
	# mouse-wheel click's step, and no swipe more than `swipe_notches`. A
	# swipe is the wheel moving one way with no rest as long as
	# `settle_ticks`, so it holds a macOS trackpad's momentum, and a flick
	# stops short of a zoom's limits however long its momentum runs; a turn
	# the other way starts a new swipe at once. A zoom's view settles once
	# the wheel has rested `settle_ticks` (`settled`).
	Swipe : { at : U64, notches : F32 }

	# no swipe: the wheel has never moved
	no_swipe : Swipe
	no_swipe = { at: 0, notches: 0.0 }

	frame_notches : F32
	frame_notches = 1.0

	swipe_notches : F32
	swipe_notches = 10.0

	# a tenth of a second of Frame's ticks, sixty to the second
	settle_ticks : U64
	settle_ticks = 6

	# the factor `n` notches of `step` zoom by, above 1 closer
	factor : F32, F32 -> F32
	factor = |step, n| if (n == 0.0) 1.0 else F32.pow(step, n)

	# whether the wheel has rested for settle_ticks, or never moved
	settled : Swipe, U64 -> Bool
	settled = |s, tick| s.at == 0 or tick >= s.at + settle_ticks

	# The notches a frame's wheel delta `y`, positive away from the user,
	# which zooms in, takes on the frame at `tick`, and the swipe after it.
	zoom : Swipe, F32, U64 -> { notches : F32, swipe : Swipe }
	zoom = |s, y, tick|
		if y == 0.0 {
			{ notches: 0.0, swipe: s }
		} else {
			going = !(settled(s, tick)) and ((y > 0.0 and s.notches >= 0.0) or (y < 0.0 and s.notches <= 0.0))
			base = if (going) s.notches else 0.0
			want = F32.max(0.0 - frame_notches, F32.min(frame_notches, y))
			took = if (want > 0.0) F32.min(want, F32.max(0.0, swipe_notches - base)) else F32.max(want, F32.min(0.0, 0.0 - swipe_notches - base))
			{ notches: took, swipe: { at: U64.max(tick, 1), notches: base + took } }
		}
}

# what a run of frames' deltas moves a list by, in total and frame by
# frame, from one list and no rest, the pointer staying over it
moved : List(F32) -> { total : I64, frames : List(I64) }
moved = |ys| {
	walk = List.fold(
		ys,
		{ rest: Notch.no_rest, total: 0, frames: [] },
		|acc, y| {
			r = Notch.rows(acc.rest, 7, y, Bool.False)
			{ rest: r.rest, total: acc.total + r.rows, frames: List.append(acc.frames, r.rows) }
		},
	)
	{ total: walk.total, frames: walk.frames }
}

# A slow two-finger swipe on a macOS trackpad, half a point a report and a
# report a frame, which GLFW scales to five hundredths of a notch: the list
# moves a row each twenty frames, up for a swipe away from the user
expect {
	slow = moved(List.repeat(0.05, 40))
	slow.total == -2 and List.len(List.keep_if(slow.frames, |n| n != 0)) == 2 and (moved(List.repeat(-0.05, 20))).total == 1
}

# One notch of a mouse wheel moves a row, down for a notch toward the user;
# three notches in one frame move three rows
expect Notch.rows(Notch.no_rest, 7, -1.0, Bool.False) == { rows: 1, rest: { key: 7, rest: 0.0 } } and (Notch.rows(Notch.no_rest, 7, 1.0, Bool.False)).rows == -1 and (Notch.rows(Notch.no_rest, 7, -3.0, Bool.False)).rows == 3

# A flick on a macOS trackpad: four frames of the fingers' fast movement,
# then the momentum the system reports after they lift, falling by a
# thirtieth a frame for two seconds. No frame moves more than frame_rows,
# the list slows as the momentum does, and it stops when the momentum ends
expect {
	tail = List.map_with_index(List.repeat(0.0, 120), |_, i| 0.0 - 6.0 * F32.pow(0.967, U64.to_f32(i)))
	flick = moved(List.concat([-3.0, -8.0, -12.0, -9.0], tail))
	last_moving = List.fold(List.map_with_index(flick.frames, |n, i| { n, i }), 0, |acc, e| if (e.n != 0) e.i else acc)
	List.all(flick.frames, |n| n >= 0 and n <= 4)
		and List.take_first(flick.frames, 13) == List.concat([3], List.repeat(4, 12))
		and ((List.get(flick.frames, 100)) ?? 9) <= 1
		and last_moving > 100
		and flick.total > 100 and flick.total < 200
}

# a turn the other way, a press and another list each drop the fraction
# waiting, so no row lands from what they left
expect {
	r0 = (Notch.rows(Notch.no_rest, 7, -0.6, Bool.False)).rest
	two = Notch.rows(r0, 7, -0.6, Bool.False)
	two.rows == 1 and two.rest.key == 7 and (two.rest.rest - 0.2).abs() < 0.0001
		and (Notch.rows(r0, 7, 0.3, Bool.False)).rows == 0 and ((Notch.rows(r0, 7, 0.3, Bool.False)).rest.rest + 0.3).abs() < 0.0001
		and (Notch.rows(r0, 7, -0.6, Bool.True)).rows == 0
		and (Notch.rows(r0, 8, -0.6, Bool.False)).rows == 0
		and Notch.rows(r0, 9, 0.0, Bool.True) == { rows: 0, rest: { key: 7, rest: 0.0 } }
		and Notch.rows(r0, 9, 0.0, Bool.False) == { rows: 0, rest: r0 }
}

# whole notches: a frame's sum counts whole, the fraction waits, a sum a
# hair short of a notch is that notch, and a turn past the cap moves the
# cap and leaves nothing waiting
expect Notch.whole(0.0, -3.0, 9) == { notches: 3, rest: 0.0 } and Notch.whole(0.0, 0.25, 9) == { notches: 0, rest: -0.25 } and (Notch.whole(0.9995, 0.0, 9)).notches == 1 and Notch.whole(0.4, -40.0, 9) == { notches: 9, rest: 0.0 }

# A zoom: one notch is the zoom's step exactly; no frame takes more than a
# notch; a swipe stops at swipe_notches and starts again once the wheel has
# rested settle_ticks, or at once the other way
expect {
	spin = List.fold(
		List.map_with_index(List.repeat(0, 14), |_, i| i),
		{ s: Notch.no_swipe, sum: 0.0, top: 0.0 },
		|acc, i| {
			z = Notch.zoom(acc.s, 1.0, 100 + i)
			{ s: z.swipe, sum: acc.sum + z.notches, top: F32.max(acc.top, z.notches) }
		},
	)
	big = Notch.zoom(Notch.no_swipe, 12.0, 100)
	Notch.factor(1.25, 1.0) == 1.25 and Notch.factor(1.25, -1.0) == 0.8 and Notch.factor(1.15, 0.0) == 1.0
		and big.notches == 1.0
		and spin.sum == Notch.swipe_notches and spin.top == 1.0
		and (Notch.zoom(spin.s, 1.0, 113 + Notch.settle_ticks)).notches == 1.0
		and (Notch.zoom(spin.s, -0.5, 114)).notches == -0.5
		and Notch.settled(Notch.no_swipe, 0) and !(Notch.settled({ at: 100, notches: 1.0 }, 105)) and Notch.settled({ at: 100, notches: 1.0 }, 106)
}
