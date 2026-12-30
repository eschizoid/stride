# stride-core: W' balance, what is left through a ride of the capacity an
# athlete holds above critical power, and the one rule for when it is
# known. The engine publishes its lowest and last values (`stride
# activity`) and the window draws it on the session trace, both from this
# module over the same power stream.
#
# The model is Skiba's integral form (Skiba, Chidnok, Vanhatalo and Jones,
# "Modeling the expenditure and reconstitution of work capacity above
# critical power", Med Sci Sports Exerc 44(8), 2012, doi
# 10.1249/MSS.0b013e3182517a80), evaluated second by second:
#
#   above CP   W'bal(t) = W'bal(t-1) - (P - CP) dt
#   at or under CP
#              W'bal(t) = W' - (W' - W'bal(t-1)) e^(-dt / tau)
#              tau = 546 e^(-0.01 DCP) + 316 s, DCP = CP - P
#
# Skiba fitted tau against the ride's mean power under CP; here DCP is each
# sample's own, a variant that moves W' balance by a few percent on real
# rides. It is not the differential form (Skiba 2015), which carries no tau
# and reconstitutes nothing at exactly CP: the two can land far apart on a
# real session.
#
# CP and W' are the athlete's fit as `stride power-curve` publishes it, as it
# stood over the 90 days before the ride. A balance is known only when that
# fit passes the rule core Fit states, the watts are a meter's, and the ride
# never takes the balance below zero: a balance below zero is the ride doing
# more work above CP than the fit's W' holds, so the fit does not describe
# that ride, the same ground on which Fit refuses a fit that a best outlasts.
import Fmt
import Series

WPrime :: [].{
	# e^(-x) for x >= 0. There is no `.exp()` on this compiler, the method
	# does not exist on F64 at all, so the CTL/ATL factors in core.Load are
	# literals; `.pow()` does exist and is correct to full double precision,
	# which is what the balance needs (tau varies with how far below CP each
	# sample sits, so no lookup table covers the range). Negative input would
	# be e^(+x); callers pass magnitudes, and the guard keeps a sign slip
	# from returning a plausible number.
	exp_neg : F64 -> F64
	exp_neg = |x|
		if (x < 0.0) 1.0 else e_const.pow(0.0 - x)

	e_const : F64
	e_const = 2.718281828459045

	# The balance AFTER each sample of a 1 Hz series, so the minimum over the
	# list is the deepest the athlete went. Pauses are bridged at
	# Series.max_sample_gap_s like every other time-weighted sum: an
	# unrecorded hour is not an hour of recovery.
	#
	# The balance is not floored at zero. A balance below zero is the model
	# saying it does not fit the rider; clamping would turn "the fit is
	# wrong" into "the tank emptied and refilled", and because a clamp resets
	# the deficit, every sample after it would be wrong too.
	balance : List({ t : I64, v : F64 }), { cp : F64, w_prime : F64 } -> List(F64)
	balance = |pairs, fit|
		(
			List.fold(
				pairs,
				{ bal: fit.w_prime, prev_t: Err({}), out: [] },
				|acc, p| {
					dt =
						match acc.prev_t {
							Ok(pt) => {
								raw = p.t - pt
								if (raw > Series.max_sample_gap_s) Series.max_sample_gap_s else if (raw < 0) 0 else raw
							}
							Err(_) => 0
						}
					dtf = (dt).to_f64()
					over = p.v - fit.cp
					next =
						if over > 0.0 {
							acc.bal - over * dtf
						} else {
							# DCP is how far below CP this sample sits; deeper recovery
							# refills faster, which is what the exponent encodes
							dcp = fit.cp - p.v
							tau = 546.0 * exp_neg(0.01 * dcp) + 316.0
							deficit = fit.w_prime - acc.bal
							acc.bal + deficit * (1.0 - exp_neg(dtf / tau))
						}
					# The clock never runs backwards. A stamp EARLIER than the last
					# charges dt = 0 above, and the last stamp stays the anchor, so
					# the next stamp does not re-charge the span already covered:
					# t = 0, 10, 5, 20 bills 20 s, not 25.
					latest = match acc.prev_t {
						Ok(pt) => if (p.t > pt) p.t else pt
						Err(_) => p.t
					}
					{ bal: next, prev_t: Ok(latest), out: List.append(acc.out, next) }
				},
			)
		).out

	# The balance through a power stream as it was recorded, (elapsed second,
	# watts) samples in any order: impossible samples dropped
	# (Series.valid_watts), the rest held to 1 Hz (Series.resample_1s_pairs),
	# each second paired with the balance after it.
	series : List({ t : I64, v : F64 }), { cp : F64, w_prime : F64 } -> List({ t : I64, v : F64 })
	series = |watts, fit| {
		held = Series.resample_1s_pairs(List.keep_if(watts, |p| Series.valid_watts(p.v)), Hold)
		List.map2(held, balance(held, fit), |p, b| { t: p.t, v: b })
	}

	# What a ride's W' balance is: `known` with its lowest and last values,
	# or absent with the reason, the first that applies of
	#   the fit           no usable fit stood before the ride: `fit_reason`,
	#                     the fit's own reason (Curves.gated_fit's status)
	#   estimated watts   the watts are Strava's estimate, not a meter's
	#   no power stream   no valid watt sample to spend W' against
	#   exceeded          the balance went below zero: the ride did more
	#                     work above CP than the fit's W' holds
	# `exceeded` says the last, where `min_j` and `end_j` keep what the model
	# computed; every other absence leaves them at 0.
	Reading : { known : Bool, min_j : F64, end_j : F64, exceeded : Bool, reason : Str }

	Basis : { usable : Bool, fit_reason : Str, cp : F64, w_prime : F64, measured : Bool }

	read : Basis, List({ t : I64, v : F64 }) -> Reading
	read = |b, watts| {
		absent = |reason| { known: Bool.False, min_j: 0.0, end_j: 0.0, exceeded: Bool.False, reason }
		if !(b.usable) or b.cp <= 0.0 or b.w_prime <= 0.0 {
			absent(b.fit_reason)
		} else if !(b.measured) {
			absent(estimated_reason)
		} else {
			bal = series(watts, { cp: b.cp, w_prime: b.w_prime })
			if List.is_empty(bal) {
				absent(no_stream_reason)
			} else {
				lowest = List.fold(bal, b.w_prime, |acc, p| if (p.v < acc) p.v else acc)
				last = (List.last(bal)).map_ok(|p| p.v) ?? b.w_prime
				if lowest < 0.0 {
					{ known: Bool.False, min_j: lowest, end_j: last, exceeded: Bool.True, reason: exceeded_reason(0.0 - lowest, b.w_prime) }
				} else {
					{ known: Bool.True, min_j: lowest, end_j: last, exceeded: Bool.False, reason: "" }
				}
			}
		}
	}

	estimated_reason : Str
	estimated_reason = "this ride's watts are Strava's estimate, not a power meter's, so they measure no W′"

	no_stream_reason : Str
	no_stream_reason = "this ride has no power stream to spend W′ against"

	# how far past empty a ride went, against the W' it went past, in kJ to a
	# tenth, and what would set a fit that describes it
	exceeded_reason : F64, F64 -> Str
	exceeded_reason = |past_j, w_prime_j| {
		kj = |j| Fmt.tenths((j / 100.0).round_to_i64_try() ?? 0)
		"this ride did ${kj(past_j)} kJ more work above critical power than the ${kj(w_prime_j)} kJ reserve (W′) the fit before it allows, so that fit does not describe it; a 3-minute and a 12-minute all-out effort in one session, marked as a test (`stride mark <id> cp3-12`), sets one that does"
	}
}

# `n` seconds held at `w` watts from second `from`
steady : I64, I64, F64 -> List({ t : I64, v : F64 })
steady = |from, n, w| Iter.fold((0.I64..<n).iter(), [], |acc, i| List.append(acc, { t: from + i, v: w }))

# 100 s at 100 W over CP spends 10 kJ, half of a 20 kJ W'; easy riding after
# it puts some back and never more than W'
expect {
	fit = { cp: 250.0, w_prime: 20000.0 }
	hard = steady(0, 100, 350.0)
	spent = match List.last(WPrime.balance(hard, fit)) {
		Ok(b) => (b - 10000.0).abs() < 200.0
		Err(_) => Bool.False
	}
	rest = List.concat(hard, steady(100, 300, 150.0))
	recovered = match List.last(WPrime.balance(rest, fit)) {
		Ok(b) => b > 10000.0 and b <= 20000.0
		Err(_) => Bool.False
	}
	spent and recovered
}

# past the capacity the balance goes below zero and keeps falling: 1000 s at
# 150 W over CP is 150 kJ against 20 kJ, 130 kJ past empty, where a floor
# would report 0
expect {
	fit = { cp: 250.0, w_prime: 20000.0 }
	epic = WPrime.balance(steady(0, 1000, 400.0), fit)
	overdrawn = match List.last(epic) {
		Ok(b) => (b + 130000.0).abs() < 500.0
		Err(_) => Bool.False
	}
	never_refills = match (List.first(epic), List.last(epic)) {
		(Ok(f), Ok(l)) => l < f
		_ => Bool.False
	}
	overdrawn and never_refills
}

# the clock never runs backwards: 0, 10, 5, 20 spans 20 s at 100 W over CP,
# 2000 J, exactly as the sorted stamps do
expect {
	fit = { cp: 250.0, w_prime: 20000.0 }
	p = |t, v| { t, v }
	last = |xs| (List.last(xs)) ?? 0.0
	(last(WPrime.balance([p(0, 350.0), p(10, 350.0), p(5, 350.0), p(20, 350.0)], fit)) - 18000.0).abs() < 0.001
		and (last(WPrime.balance([p(0, 350.0), p(5, 350.0), p(10, 350.0), p(20, 350.0)], fit)) - 18000.0).abs() < 0.001
}

# a pause longer than the sample gap bound recovers for that bound alone
expect {
	fit = { cp: 250.0, w_prime: 20000.0 }
	b = WPrime.balance([{ t: 0, v: 350.0 }, { t: 100, v: 350.0 }, { t: 3700, v: 0.0 }], fit)
	# the 3600 s gap at 0 W reconstitutes over 30 s with tau = 546 e^-2.5 + 316
	tau = 546.0 * WPrime.exp_neg(2.5) + 316.0
	want = 20000.0 - 3000.0 * WPrime.exp_neg(30.0 / tau)
	match List.last(b) {
		Ok(v) => (v - want).abs() < 0.01
		Err(_) => Bool.False
	}
}

# exp_neg against known values, and a sign slip reads as 1, not as a decay
expect {
	near = |a, b| (a - b).abs() < 0.000001
	near(WPrime.exp_neg(0.0), 1.0) and near(WPrime.exp_neg(1.0), 0.3678794412) and near(WPrime.exp_neg(3.0), 0.0497870684) and near(WPrime.exp_neg(-1.0), 1.0)
}

# the series drops impossible samples and holds a short gap at 1 Hz: a
# glitch at 9999 W spends nothing, and the second it would have held is
# filled from the sample before it
expect {
	fit = { cp: 250.0, w_prime: 20000.0 }
	s = WPrime.series([{ t: 0, v: 350.0 }, { t: 1, v: 9999.0 }, { t: 2, v: 350.0 }], fit)
	List.map(s, |p| p.t) == [0, 1, 2] and ((List.last(s)).map_ok(|p| p.v) ?? 0.0) == 19800.0
}

# The rule, one absence at a time. A fit that is not usable gives its own
# reason and no number, whatever CP, W' and stream it carries.
expect {
	hard = steady(0, 100, 350.0)
	r = WPrime.read({ usable: Bool.False, fit_reason: "no fit", cp: 250.0, w_prime: 20000.0, measured: Bool.True }, hard)
	r == { known: Bool.False, min_j: 0.0, end_j: 0.0, exceeded: Bool.False, reason: "no fit" }
}

# a usable fit and estimated watts: absent, and said so
expect {
	hard = steady(0, 100, 350.0)
	r = WPrime.read({ usable: Bool.True, fit_reason: "", cp: 250.0, w_prime: 20000.0, measured: Bool.False }, hard)
	!(r.known) and r.reason == WPrime.estimated_reason and r.min_j == 0.0
}

# a usable fit and no valid sample: absent, and said so
expect {
	r = WPrime.read({ usable: Bool.True, fit_reason: "", cp: 250.0, w_prime: 20000.0, measured: Bool.True }, [{ t: 0, v: -5.0 }, { t: 1, v: 9999.0 }])
	!(r.known) and r.reason == WPrime.no_stream_reason
}

# a ride inside the fit's W': known, with its lowest and last values and no
# reason
expect {
	hard = steady(0, 100, 350.0)
	r = WPrime.read({ usable: Bool.True, fit_reason: "", cp: 250.0, w_prime: 20000.0, measured: Bool.True }, hard)
	r.known and !(r.exceeded) and r.reason == "" and (r.min_j - 10100.0).abs() < 1.0 and r.min_j == r.end_j
}

# A ride that goes below zero is no balance of this fit: absent, flagged as
# exceeded, keeping the depth, and the reason says by how much. 300 s at
# 100 W over a CP whose W' is 20 kJ is 30 kJ of work, 10 kJ past empty.
expect {
	hard = steady(0, 301, 350.0)
	r = WPrime.read({ usable: Bool.True, fit_reason: "", cp: 250.0, w_prime: 20000.0, measured: Bool.True }, hard)
	!(r.known) and r.exceeded and (r.min_j + 10000.0).abs() < 1.0
		and Str.starts_with(r.reason, "this ride did 10.0 kJ more work above critical power than the 20.0 kJ reserve (W′)")
}
