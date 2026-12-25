# stride-core: whether a critical power or critical speed fit describes an
# athlete, the one rule the engine and the window both read.
#
# Two properties of a fit say whether it describes the athlete rather than
# the efforts it was fitted to, and how well its line fits its points (r²)
# is neither: r² measures precision, not plausibility, and the least
# plausible fits are often the most precise (ADR 0013).
#
# Its capacity above the ceiling, W' for power and D' for speed, has a
# physiological size. Bests from steady riding rather than maximal efforts
# sit on a near-flat line whose W' is a few kJ, and a model that spends such
# a W' predicts minutes the athlete has already held for longer.
#
# Its curve must not sit below a best it was fitted to by more than the
# bests' own scatter. The model is the most an athlete can hold for each
# duration, so a best well above the model's value at that duration
# refutes it: the best outlasts the model's prediction at its own power,
# the failure `tte` reports as `contradicts_model`. A line through one
# all-out effort and two submaximal ones can keep a plausible capacity and
# a high r² while leaving a longer best 5% above it, so this is the check
# that catches it.
#
# The numbers are labelled best approximations (ADR 0026), not published
# limits:
#   W' 5 to 40 kJ      spans the 15 to 25 kJ ADR 0013 records as normal for
#                      a trained cyclist, with room below for a beginner and
#                      above for a strong rider.
#   D' on foot         50 to 400 m, widening the 100 to 250 m commonly
#                      reported for runners the same way.
#   D' in the water    5 to 100 m, a swim's capacity being tens of metres.
#   D' on the erg      an erg has one threshold, its FTP (ADR 0003), so its
#                      D' must restate a W' in the band through Concept2's
#                      watts = 2.80 v^3, whose slope at critical speed CS
#                      is 8.4 CS^2 W per m/s: W' is about 8.4 CS^2 D'. The
#                      erg's own scale (measured over Concept2 watts) is
#                      left out, well inside the band's width.
#                      The engine also refuses an erg's speed fit while its
#                      power fit is absent.
#   tolerance 3%       what per-best error leaves. A meter's constant offset
#                      scales every best alike and leaves no residual, so
#                      only each best's own error counts: how far one
#                      all-out effort falls from the athlete's true curve,
#                      taken here as about 1.5% (one sd). A line through
#                      three such bests leaves the 10-minute one about 0.8
#                      of that sd off it, so 3% is about 2.5 sd: a 2% cut
#                      would refuse about one real all-out fit in 20 at
#                      1.5% and about one in 8 at 2%, while 3% still refuses
#                      a best 5% above the curve.
import Sports

Fit :: [].{
	# The durations, in seconds, whose bests a critical power or critical
	# speed fit reads: 5, 10 and 20 minutes. A power curve's 15-minute best
	# is not among them: an athlete who rides 20 minutes all-out holds, as
	# her best 15 minutes, a stretch of that effort under her limit for 15,
	# which heart rate cannot tell from an effort of its own (ADR 0004's
	# update of 2026-12-24).
	fit_secs : List(U64)
	fit_secs = [300, 600, 1200]

	# W' in joules: the lowest and highest a usable power fit may carry
	w_prime_lo : F64
	w_prime_lo = 5000.0

	w_prime_hi : F64
	w_prime_hi = 40000.0

	# D' in metres for a sport: the band a usable speed fit's D' sits in;
	# an erg's is read through the W' it restates instead (usable_speed)
	d_prime_band : Str -> { lo : F64, hi : F64 }
	d_prime_band = |sport| {
		fam = Sports.canonical(sport)
		if (fam == "Swim") ({ lo: 5.0, hi: 100.0 })
		else if (fam == "Rowing") ({ lo: 10.0, hi: 300.0 })
		else { lo: 50.0, hi: 400.0 }
	}

	# whether a power fit's W' (J) is one an athlete holds
	usable_power : F64 -> Bool
	usable_power = |w_prime| w_prime >= w_prime_lo and w_prime <= w_prime_hi

	# whether a speed fit's D' (m), at critical speed `cs` (m/s), is one an
	# athlete of the sport holds; an erg's is the W' it restates
	usable_speed : Str, F64, F64 -> Bool
	usable_speed = |sport, cs, d_prime|
		if Sports.erg_paced(Sports.family_head(sport)) {
			usable_power(8.4 * cs * cs * d_prime)
		} else {
			band = d_prime_band(sport)
			d_prime >= band.lo and d_prime <= band.hi
		}

	# the most a best at one of the fit's rungs may sit above the model's
	# value at its duration, as a share of that value
	tolerance : F64
	tolerance = 0.03

	# The best among `bests` the model underpredicts by more than the
	# tolerance, the one most above it, with how far above as a share of the
	# model's value: ceiling + capacity / duration is the model's power (or
	# speed) at that best's duration, and a best above it outlasts the
	# model's prediction at the best's own power. A caller passes every best
	# at the fit's rungs, whether it qualified to place the curve or not
	# (Curves.gated_fit): a best that may be submaximal cannot place the
	# curve, and held above it still refutes it.
	contradiction : F64, F64, List({ dur_s : F64, y : F64 }) -> Try({ dur_s : F64, over : F64 }, [Consistent])
	contradiction = |ceiling, capacity, bests| {
		worst = List.fold(
			bests,
			{ dur_s: 0.0, over: 0.0 },
			|acc, b| {
				model = if (b.dur_s > 0.0) ceiling + capacity / b.dur_s else 0.0
				over = if (model > 0.0) b.y / model - 1.0 else 0.0
				if (over > acc.over) { dur_s: b.dur_s, over } else acc
			},
		)
		if (worst.over > tolerance) Ok(worst) else Err(Consistent)
	}
}

# the bands' edges are inside, and a few kJ from steady riding is outside
expect Fit.usable_power(5000.0) and Fit.usable_power(15000.0) and Fit.usable_power(40000.0)
expect !(Fit.usable_power(2980.0)) and !(Fit.usable_power(4999.0)) and !(Fit.usable_power(40001.0))

# D' reads each sport's scale: 30 m is a swim's and too little for a run
expect Fit.usable_speed("Swim", 1.3, 30.0) and !(Fit.usable_speed("Run", 4.0, 30.0)) and Fit.usable_speed("Run", 4.0, 150.0) and !(Fit.usable_speed("Swim", 1.3, 150.0))
expect Fit.usable_speed("TrailRun", 3.5, 50.0) and !(Fit.usable_speed("Run", 4.0, 401.0))

# A line through an all-out 5 minutes and two submaximal longer bests,
# 340, 256 and 255 W, has CP 213 W and W' 36.3 kJ, inside the band, and
# sits 4.8% under the 20-minute best: refused, naming that best
expect
	match Fit.contradiction(213.0, 36343.0, [{ dur_s: 300.0, y: 340.0 }, { dur_s: 600.0, y: 256.0 }, { dur_s: 1200.0, y: 255.0 }]) {
		Ok(c) => c.dur_s == 1200.0 and c.over > 0.04 and c.over < 0.06
		Err(_) => Bool.False
	}

# a curve its bests sit on is consistent, and 2.9% above it is inside the
# tolerance where 3.1% is not
expect Fit.contradiction(250.0, 20000.0, [{ dur_s: 300.0, y: 316.6 }, { dur_s: 600.0, y: 283.3 }, { dur_s: 1200.0, y: 266.7 }]) == Err(Consistent)
expect Fit.contradiction(250.0, 20000.0, [{ dur_s: 1200.0, y: 266.6667 * 1.029 }]) == Err(Consistent)
expect
	match Fit.contradiction(250.0, 20000.0, [{ dur_s: 1200.0, y: 266.6667 * 1.031 }]) {
		Ok(c) => c.dur_s == 1200.0
		Err(_) => Bool.False
	}

# an erg's D' restates a W': at CS 4.1 m/s, 100 m is about 14 kJ, inside
# the band, and the 4.5 m a flat run of noisy distance gives is about 0.6 kJ,
# outside it, whatever band a run would read
expect Fit.usable_speed("Rowing", 4.1, 100.0) and !(Fit.usable_speed("VirtualRow", 4.1, 4.5)) and !(Fit.usable_speed("Rowing", 4.1, 300.0))
