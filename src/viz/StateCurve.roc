import rr.Text
import Db

StateCurve :: [].{
	# The power view's state, one field of the window's model (Ui.Model's
	# `curve`): its type and what a finished reload keeps of it. UpdateCurve
	# steps the window it asks for and Curve draws it.

	State : {
		# the curve's points over the visible window, and the same rungs over
		# the window immediately BEFORE it - what each row's change is
		# measured from
		pts : List(Db.CurvePt),
		prev : List(Db.CurvePt),
		title : Text.Prepared,
		hint : Text.Prepared,
		empty : Text.Prepared,
		# the window, in days, and the curve the view draws, a Bus curve key:
		# a family head for that family's power, or pace:<sport_type> for that
		# sport's speed
		days : I64,
		family : Str,
		# The curve key and window the view's data was read for: the curve,
		# the window before, the records, the engine's fit and the title belong
		# to this key. `family` and `days` are the curve asked for, which a
		# chip, a key or a directive moves at once while its data loads; the
		# view draws its pills, title, units, colour, threshold and data from
		# this key alone, so one frame never shows two curves at once.
		shown : { fam : Str, days : I64 },
		# the curves the athlete has data for: the power families and the pace
		# keys the chips offer
		keys : Db.CurveKeys,
		# the power families whose only watts are Strava's estimate
		est_power : List(Str),
		# the sports a told effort could still set a threshold for, by the word
		# `stride test report` takes (Db.load_told_owed!, setup's rule)
		owed : List(Str),
		# the sessions of the pace curve's sport that hold a recording and no
		# best on its ladder (Db.load_unbested!), 0 for any other curve
		unbested : I64,
		# what the top line reads: the window's fit, a marked test in force,
		# and the engine's newest threshold for the curve
		info : Db.CurveInfo,
		# the records the bests card lists
		prs : List(Db.PrRung),
		# the first row drawn under the bests card's heading, when its rows
		# outrun the card at its smallest (Scroll)
		bests_off : U64,
	}

	# Whether a finished reload keeps the curve on screen rather than the
	# one it read. R reads the curve it was pressed on, and it is the slow
	# path: a chip clicked while it ran has since moved `days` or `family`
	# and landed its own curve, and when the two disagree that curve is the
	# newer answer. A model still booting has chosen no curve yet, and one
	# showing no curve offers no chip to click, so each takes the one the
	# load chose.
	keeps_asked : State, State -> Bool
	keeps_asked = |kept, fresh| !(kept.family == "" or kept.family == Db.no_curve or (fresh.days == kept.days and fresh.family == kept.family))

	# What a finished reload leaves of the power view: the load's, or, when
	# the curve on screen is the newer answer (keeps_asked), that curve with
	# everything read for it, beside the load's keys, words and offsets.
	on_reload : State, State -> State
	on_reload = |kept, fresh|
		if (keeps_asked(kept, fresh)) { ..fresh, family: kept.family, shown: kept.shown, prs: kept.prs, unbested: kept.unbested, pts: kept.pts, prev: kept.prev, title: kept.title, days: kept.days, info: kept.info }
		else fresh
}
