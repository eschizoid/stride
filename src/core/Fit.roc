# stride-core: whether a critical power or critical speed fit describes an
# athlete, the one rule the engine and the window both read.
#
# The two-parameter model's capacity above its ceiling, W' for power and D'
# for speed, has a physiological size. A fit whose capacity falls outside it
# describes the efforts it was fitted to rather than the athlete: bests from
# steady riding rather than maximal efforts sit on a near-flat line whose W'
# is a few kJ, and a model that spends such a W' predicts minutes the athlete
# has already held for longer (ADR 0013). How well the line fits its points
# (r²) is not part of the rule: it measures precision, not plausibility, and
# the least plausible fits are often the most precise (ADR 0013).
#
# The bands are labelled best approximations (ADR 0026), not published
# limits. W' from 5 to 40 kJ spans the 15 to 25 kJ ADR 0013 records as normal
# for a trained cyclist, with room below for a beginner and above for a strong
# rider. D' takes each sport's scale: tens of metres in the water, low
# hundreds on the erg, up to several hundred on foot.
import Sports

Fit :: [].{
	# W' in joules: the lowest and highest a usable power fit may carry
	w_prime_lo : F64
	w_prime_lo = 5000.0

	w_prime_hi : F64
	w_prime_hi = 40000.0

	# D' in metres for a sport: the band a usable speed fit's D' sits in
	d_prime_band : Str -> { lo : F64, hi : F64 }
	d_prime_band = |sport| {
		fam = Sports.canonical(sport)
		if (fam == "Swim") ({ lo: 5.0, hi: 100.0 })
		else if (fam == "Rowing") ({ lo: 10.0, hi: 300.0 })
		else { lo: 10.0, hi: 600.0 }
	}

	# whether a power fit's W' (J) is one an athlete holds
	usable_power : F64 -> Bool
	usable_power = |w_prime| w_prime >= w_prime_lo and w_prime <= w_prime_hi

	# whether a speed fit's D' (m) is one an athlete of the sport holds
	usable_speed : Str, F64 -> Bool
	usable_speed = |sport, d_prime| {
		band = d_prime_band(sport)
		d_prime >= band.lo and d_prime <= band.hi
	}
}

# the bands' edges are inside, and a few kJ from steady riding is outside
expect Fit.usable_power(5000.0) and Fit.usable_power(15000.0) and Fit.usable_power(40000.0)
expect !(Fit.usable_power(2980.0)) and !(Fit.usable_power(4999.0)) and !(Fit.usable_power(40001.0))

# D' reads each sport's scale: 30 m is a swim's and too little for a run
expect Fit.usable_speed("Swim", 30.0) and !(Fit.usable_speed("Run", 5.0)) and Fit.usable_speed("Run", 150.0) and !(Fit.usable_speed("Swim", 150.0))
expect Fit.usable_speed("Rowing", 53.0) and !(Fit.usable_speed("Rowing", 400.0))
