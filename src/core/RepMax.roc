# stride-core: a stored strength set as both binaries state it, its shape
# as logged and the estimated one-rep max it gives.
#
# Epley's equation (Epley 1985, a poundage chart): 1RM = w x (1 + reps / 30).
# A single is its own one-rep max, so one rep returns the weight itself
# rather than Epley's 3% markup. Rep-max equations lose accuracy as the rep
# count rises, and the accuracy studies advise sets of 10 reps or fewer
# (Reynolds et al. 2006). A set of up to `max_reps` gives an estimate; one of
# more than `reliable_reps` is past that advice, so its estimate is an
# approximation and says so (`approx`); a set above `max_reps` gives none. A
# set that moved no weight gives none either: a bodyweight move stored at
# 0 kg would otherwise estimate a 0 kg max.
#
# A per-side set's stored reps count both sides, and each side lifted the
# weight its own reps, so the estimate reads one side's reps (`side_reps`),
# and a printed set shows that count marked per side (`logged_shape`). The
# equation is a ratio on the weight, so the estimate is in the unit and on
# the per-hand convention of the weight it is given.
RepMax :: [].{
	max_reps : I64
	max_reps = 12

	reliable_reps : I64
	reliable_reps = 10

	epley : F64, I64 -> Try(F64, [NoWeight, NoReps, TooManyReps])
	epley = |weight_kg, reps|
		if !(weight_kg > 0.0) {
			Err(NoWeight)
		} else if reps < 1 {
			Err(NoReps)
		} else if reps > max_reps {
			Err(TooManyReps)
		} else if reps == 1 {
			Ok(weight_kg)
		} else {
			Ok(weight_kg * (1.0 + reps.to_f64() / 30.0))
		}

	# one side's reps of a set whose stored reps count both sides
	side_reps : I64, Bool -> I64
	side_reps = |reps, per_side| if (per_side) reps // 2 else reps

	# A stored set's shape as its source wrote it: sets x reps, or sets x
	# seconds for a hold, with `/side` on a set done per side. A per-side
	# set is stored with both sides counted (its reps doubled, a hold's sets
	# doubled), so the shape halves that count back to one side's.
	logged_shape : I64, I64, I64, Bool -> Str
	logged_shape = |sets, reps, hold_s, per_side| {
		side = if (per_side) "/side" else ""
		if hold_s > 0 {
			"${I64.to_str(side_reps(sets, per_side))}x${I64.to_str(hold_s)}s${side} hold"
		} else {
			"${I64.to_str(sets)}x${I64.to_str(side_reps(reps, per_side))}${side}"
		}
	}

	# A stored set: its reps as stored, its weight, and whether those reps
	# are split over two sides, Unknown when the row predates the flag.
	Logged : { reps : I64, weight_kg : F64, per_side : [Yes, No, Unknown] }

	Best : { kg : F64, reps : I64, approx : Bool }

	# A day's estimate is the highest any one of its sets gives, with the
	# reps it was estimated from and whether those reps are past
	# `reliable_reps`. A set whose sides are Unknown gives none, since its
	# reps could be either count. No set giving one is Err, never a 0 that
	# reads as a measurement.
	best : List(Logged) -> Try(Best, [NoReliableSet])
	best = |sets|
		List.fold(
			sets,
			Err(NoReliableSet),
			|acc, s| {
				reps =
					match s.per_side {
						Yes => Ok(side_reps(s.reps, Bool.True))
						No => Ok(s.reps)
						Unknown => Err(Unknown)
					}
				match reps {
					Ok(r) =>
						match epley(s.weight_kg, r) {
							Ok(e) =>
								match acc {
									Ok(b) if b.kg >= e => acc
									_ => Ok({ kg: e, reps: r, approx: r > reliable_reps })
								}
							Err(_) => acc
						}
					Err(_) => acc
				}
			},
		)
}

# Epley at 5 reps adds a sixth, at 10 a third and at 12 two fifths; a single
# is the weight itself
expect {
	near = |t, v|
		match t {
			Ok(x) => (x - v).abs() < 0.001
			Err(_) => False
		}
	near(RepMax.epley(100.0, 5), 116.6667) and near(RepMax.epley(100.0, 1), 100.0) and near(RepMax.epley(60.0, 10), 80.0) and near(RepMax.epley(50.0, 12), 70.0)
}

# the ceiling: 12 reps gives an estimate, 13 none; so do 0 kg and 0 reps
expect RepMax.epley(60.0, 13) == Err(TooManyReps) and RepMax.epley(60.0, 12).is_ok()
expect RepMax.epley(0.0, 8) == Err(NoWeight) and RepMax.epley(40.0, 0) == Err(NoReps)

# a per-side set is read on one side's reps: 8 a side, stored as 16, is
# estimated at 8 and so has an estimate, where 16 would have none
expect RepMax.side_reps(16, Bool.True) == 8 and RepMax.side_reps(16, Bool.False) == 16
expect {
	match RepMax.best([{ reps: 16, weight_kg: 30.0, per_side: Yes }]) {
		Ok(b) => b.reps == 8 and (b.kg - 38.0).abs() < 0.001 and !(b.approx)
		Err(_) => False
	}
}
expect RepMax.best([{ reps: 16, weight_kg: 30.0, per_side: No }]) == Err(NoReliableSet)

# the day's best set is the one with the highest estimate, not the heaviest
# weight or the most reps: 85 kg x 3 (93.5) beats 80 kg x 5 (93.33), and the
# 13-rep set gives nothing at all
expect {
	match RepMax.best([{ reps: 13, weight_kg: 70.0, per_side: No }, { reps: 5, weight_kg: 80.0, per_side: No }, { reps: 3, weight_kg: 85.0, per_side: No }]) {
		Ok(b) => (b.kg - 93.5).abs() < 0.001 and b.reps == 3 and !(b.approx)
		Err(_) => False
	}
}

# an estimate from 11 or 12 reps is flagged an approximation; 10 is not
expect {
	flag = |reps|
		match RepMax.best([{ reps, weight_kg: 50.0, per_side: No }]) {
			Ok(b) => Ok(b.approx)
			Err(e) => Err(e)
		}
	flag(10) == Ok(Bool.False) and flag(11) == Ok(Bool.True) and flag(12) == Ok(Bool.True) and flag(13) == Err(NoReliableSet)
}

# a bodyweight day, a day over the ceiling, a set whose sides are unknown and
# no sets at all have no estimate
expect RepMax.best([{ reps: 8, weight_kg: 0.0, per_side: No }]) == Err(NoReliableSet)
expect RepMax.best([{ reps: 15, weight_kg: 20.0, per_side: No }, { reps: 20, weight_kg: 10.0, per_side: No }]) == Err(NoReliableSet)
expect RepMax.best([{ reps: 8, weight_kg: 20.0, per_side: Unknown }]) == Err(NoReliableSet)
expect RepMax.best([]) == Err(NoReliableSet)

# a set prints as its source wrote it: 3 × 8 reps/side, stored as 3 sets of
# 16, prints 3x8/side; 3 × 30 sec/side, stored as 6 holds of 30 s, prints
# 3x30s/side hold; a plain set and a plain hold print as stored
expect RepMax.logged_shape(3, 16, 0, Bool.True) == "3x8/side" and RepMax.logged_shape(6, 0, 30, Bool.True) == "3x30s/side hold"
expect RepMax.logged_shape(3, 16, 0, Bool.False) == "3x16" and RepMax.logged_shape(3, 0, 60, Bool.False) == "3x60s hold"
