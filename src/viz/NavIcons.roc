import rr.Color
import rr.Draw
import Chrome
import Theme

NavIcons :: [].{

	# 12x12 vector marks, one per view: iconography drawn from primitives -
	# no sprite sheet to ship, crisp at any DPI. Every part of a mark is drawn
	# in the ink its pill hands it, whole or faded by a Theme opacity, so a tab
	# wears no data colour: red stays heart rate's. Strokes are 1.5 wide. The
	# line icons (form, power, trace, map) are outlines and the rest are filled.
	# Each arm tests for its own view number and a view with no arm gets no
	# parts: the caller paints and labels every pill, so that view shows a
	# labelled pill with an empty mark slot.
	NavPart : [
		Seg({ x0 : F32, y0 : F32, x1 : F32, y1 : F32, ink : Color.Rgba }),
		Strip({ pts : List({ x : F32, y : F32 }), ink : Color.Rgba }),
		Box({ x : F32, y : F32, w : F32, h : F32, ink : Color.Rgba }),
		Page({ x : F32, y : F32, w : F32, h : F32, ink : Color.Rgba }),
		Dot({ x : F32, y : F32, r : F32, ink : Color.Rgba }),
	]

	nav_parts : U8, Color.Rgba -> List(NavPart)
	nav_parts = |v, c| {
		if v == 0 {
			# form: a spark line
			[
				Seg({ x0: 0.0, y0: 9.0, x1: 4.0, y1: 3.0, ink: c }),
				Seg({ x0: 4.0, y0: 3.0, x1: 8.0, y1: 7.0, ink: c }),
				Seg({ x0: 8.0, y0: 7.0, x1: 12.0, y1: 1.0, ink: c }),
			]
		} else if v == 1 {
			# power: a bolt
			[
				Seg({ x0: 8.0, y0: 0.0, x1: 3.0, y1: 7.0, ink: c }),
				Seg({ x0: 3.0, y0: 7.0, x1: 8.0, y1: 7.0, ink: c }),
				Seg({ x0: 8.0, y0: 7.0, x1: 4.0, y1: 12.0, ink: c }),
			]
		} else if v == 2 {
			# trace: a square pulse, low, up, across, down and low again
			[
				Seg({ x0: 0.0, y0: 9.0, x1: 4.0, y1: 9.0, ink: c }),
				Seg({ x0: 4.0, y0: 9.0, x1: 4.0, y1: 2.0, ink: c }),
				Seg({ x0: 4.0, y0: 2.0, x1: 8.0, y1: 2.0, ink: c }),
				Seg({ x0: 8.0, y0: 2.0, x1: 8.0, y1: 9.0, ink: c }),
				Seg({ x0: 8.0, y0: 9.0, x1: 12.0, y1: 9.0, ink: c }),
			]
		} else if v == 3 {
			# table: three rows
			[
				Box({ x: 0.0, y: 1.0, w: 12.0, h: 2.0, ink: c }),
				Box({ x: 0.0, y: 5.0, w: 12.0, h: 2.0, ink: c }),
				Box({ x: 0.0, y: 9.0, w: 12.0, h: 2.0, ink: c }),
			]
		} else if v == 4 {
			# plan: a calendar - a faint page under a solid header bar
			[
				Page({ x: 0.0, y: 1.0, w: 12.0, h: 11.0, ink: Color.with_alpha(c, Theme.a_track) }),
				Box({ x: 0.0, y: 1.0, w: 12.0, h: 3.0, ink: c }),
			]
		} else if v == 5 {
			# heat: four cells
			[
				Box({ x: 1.0, y: 1.0, w: 4.5, h: 4.5, ink: c }),
				Box({ x: 6.5, y: 1.0, w: 4.5, h: 4.5, ink: Color.with_alpha(c, 120) }),
				Box({ x: 1.0, y: 6.5, w: 4.5, h: 4.5, ink: Color.with_alpha(c, 120) }),
				Box({ x: 6.5, y: 6.5, w: 4.5, h: 4.5, ink: c }),
			]
		} else if v == 6 {
			# zones: three stacked bars
			[
				Box({ x: 1.0, y: 7.0, w: 3.0, h: 5.0, ink: c }),
				Box({ x: 5.0, y: 3.0, w: 3.0, h: 9.0, ink: Color.with_alpha(c, Theme.a_dim) }),
				Box({ x: 9.0, y: 5.0, w: 3.0, h: 7.0, ink: c }),
			]
		} else if v == 7 {
			# ramp: the climb and its rider
			[
				Seg({ x0: 0.0, y0: 11.0, x1: 12.0, y1: 2.0, ink: c }),
				Dot({ x: 9.0, y: 4.0, r: 2.0, ink: c }),
			]
		} else if v == 8 {
			# career: a flag on its pole, the only mark that pairs one off-centre
			# block with a stem
			[
				Seg({ x0: 2.5, y0: 12.0, x1: 2.5, y1: 1.0, ink: c }),
				Box({ x: 3.5, y: 1.5, w: 6.5, h: 5.0, ink: c }),
			]
		} else if v == 9 {
			# strength: a dumbbell, two plates on a bar
			[
				Seg({ x0: 2.0, y0: 6.5, x1: 10.0, y1: 6.5, ink: c }),
				Box({ x: 0.0, y: 3.0, w: 3.0, h: 7.0, ink: c }),
				Box({ x: 9.0, y: 3.0, w: 3.0, h: 7.0, ink: c }),
			]
		} else if v == 10 {
			# map: a map pin, a teardrop's outline from its point with a dot at
			# its centre, so it shares no shape with form's spark line
			[
				Strip({ pts: pin_outline, ink: c }),
				Dot({ x: 6.0, y: 4.5, r: 1.3, ink: c }),
			]
		} else if v == 14 {
			# health: a cross, two bars crossing at their middles
			[
				Box({ x: 4.5, y: 1.0, w: 3.0, h: 10.0, ink: c }),
				Box({ x: 1.0, y: 4.5, w: 10.0, h: 3.0, ink: c }),
			]
		} else {
			[]
		}
	}

	# the ink a pill hands its mark: white on the lit pill, muted on the rest
	nav_ink : Bool -> Color.Rgba
	nav_ink = |on| if (on) Color.white else Theme.ink_muted

	nav_part_ink : NavPart -> Color.Rgba
	nav_part_ink = |p|
		match p {
			Seg(s) => s.ink
			Strip(s) => s.ink
			Box(b) => b.ink
			Page(b) => b.ink
			Dot(d) => d.ink
		}

	nav_icon! : Draw.Frame, U8, F32, F32, Color.Rgba => {}
	nav_icon! = |frame, v, x, y, c| {
		List.for_each!(
			nav_parts(v, c),
			|p|
				match p {
					Seg(s) => frame.line!({ start: { x: x + s.x0, y: y + s.y0 }, end: { x: x + s.x1, y: y + s.y1 }, stroke: Draw.stroke(s.ink, 1.5) })
					Strip(s) => frame.line_strip!({ points: List.map(s.pts, |q| { x: x + q.x, y: y + q.y }), stroke: Draw.stroke(s.ink, 1.5) })
					Box(b) => frame.rectangle!({ x: x + b.x, y: y + b.y, width: b.w, height: b.h, style: Draw.filled(b.ink) })
					Page(b) => frame.rounded_rectangle!({ x: x + b.x, y: y + b.y, width: b.w, height: b.h, radius: 2.0, segments: 3, style: Draw.filled(b.ink) })
					Dot(d) => frame.circle!({ center: { x: x + d.x, y: y + d.y }, radius: d.r, style: Draw.filled(d.ink) })
				},
		)
	}

	# the map icon's pin in its 12x12 box: a circle of radius 3.5 about
	# (6, 4.5) from where the lines from the point at (6, 11.5) meet it,
	# thirty degrees a step over the top
	pin_outline : List({ x : F32, y : F32 })
	pin_outline = [{ x: 6.0, y: 11.5 }, { x: 2.97, y: 6.25 }, { x: 2.5, y: 4.5 }, { x: 2.97, y: 2.75 }, { x: 4.25, y: 1.47 }, { x: 6.0, y: 1.0 }, { x: 7.75, y: 1.47 }, { x: 9.03, y: 2.75 }, { x: 9.5, y: 4.5 }, { x: 9.03, y: 6.25 }, { x: 6.0, y: 11.5 }]
}

# the pin closes on its point
expect List.first(NavIcons.pin_outline) == List.last(NavIcons.pin_outline)

# every tab has a mark, and every part of it is in its pill's ink, whole or
# faded, lit or not
expect List.all(Chrome.nav_views, |v| !List.is_empty(NavIcons.nav_parts(v, NavIcons.nav_ink(Bool.True))))
expect List.all([Bool.True, Bool.False], |on| List.all(Chrome.nav_views, |v| List.all(NavIcons.nav_parts(v, NavIcons.nav_ink(on)), |p| Color.with_alpha(NavIcons.nav_part_ink(p), 255) == Color.with_alpha(NavIcons.nav_ink(on), 255))))

# the trace's mark wears no heart-rate red, lit or not
expect List.all([Bool.True, Bool.False], |on| List.all(NavIcons.nav_parts(2, NavIcons.nav_ink(on)), |p| Color.with_alpha(NavIcons.nav_part_ink(p), 255) != Color.with_alpha(Theme.hr_c, 255)))

# the trace's mark is a stepped wave: five strokes, each level or upright,
# each starting where the last one ended
expect {
	steps = List.keep_oks(
		NavIcons.nav_parts(2, Theme.ink_muted),
		|p| match p {
			Seg(s) => Ok(s)
			_ => Err(NotSeg)
		},
	)
	List.len(steps) == 5
		and List.all(steps, |s| s.x0 == s.x1 or s.y0 == s.y1)
		and List.all(List.map2(List.drop_last(steps, 1), List.drop_first(steps, 1), |a, b| a.x1 == b.x0 and a.y1 == b.y0), |joined| joined)
}
