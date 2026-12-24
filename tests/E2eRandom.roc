# The random athlete role (E2E_MODE=random-athlete): draws a fake athlete's
# spec from a seed (E2E_SEED, a whole number) and prints it, so the same seed
# always prints the same athlete and tools/random-athletes.sh builds it as
# tools/fake-athletes.sh builds the athletes of tests/athletes.
#
# An athlete trains one to three sports for 8 to 30 weeks, each a series of
# the generic steps of tests/E2eAthleteSql.roc in the shapes the fixed
# athletes use them: rides with power, a heart rate or both, runs with a
# 1 Hz distance or a phone's GPS, erg rows with power, pool swims with a
# distance, lifts with a strap, logs and ratings, strapless walks on a phone
# and yoga with a strap. One athlete in three never trains hard: every
# session easy, every sport but the walks with a heart rate, the first a
# sport whose stream carries it, and each sport's grid cell declared
# never-hard, which holds the build to reading none as hard. Her heart rate
# is what lets the engine read her bests as easy: a power window with no
# heart rate in it is unjudged, and a threshold derives from its bests
# whatever their effort (the paragraph on evidence in src/cli/Thresholds.roc).
#
# The draws come from SplitMix64 (Steele, Lea and Flood 2014, "Fast
# splittable pseudorandom number generators", doi.org/10.1145/2714064.2660195,
# in Vigna's reference form at prng.di.unimi.it/splitmix64.c): a state that
# grows by 0x9E3779B97F4A7C15 a draw and a mix of it. A draw's 64 bits are
# reduced modulo the range it picks from, which favours the low values of a
# range by at most one part in 2^57 for the ranges below.

import pf.Stdout
import pf.Stderr
import E2eKit exposing [env_or!]

E2eRandom :: [].{
	run_random_athlete! : {} => Try({}, [RandomFailed])
	run_random_athlete! = |{}|
		match U64.from_str(env_or!("E2E_SEED", "")) {
			Ok(seed) => {
				_ = Stdout.write!(random_spec(seed))
				Ok({})
			}
			Err(_) => {
				_ = Stderr.line!("the random athlete role needs E2E_SEED, a whole number")
				Err(RandomFailed)
			}
		}

	# the next draw and the state after it
	splitmix : U64 -> { draw : U64, state : U64 }
	splitmix = |state| {
		s = state.plus_wrap(0x9E3779B97F4A7C15)
		z1 = s.bitwise_xor(s // 0x40000000).times_wrap(0xBF58476D1CE4E5B9)
		z2 = z1.bitwise_xor(z1 // 0x8000000).times_wrap(0x94D049BB133111EB)
		{ draw: z2.bitwise_xor(z2 // 0x80000000), state: s }
	}

	# a whole number from lo to hi, both included, and the state after it
	draw_in : U64, U64, U64 -> { n : U64, state : U64 }
	draw_in = |state, lo, hi| {
		d = splitmix(state)
		{ n: lo + d.draw % (hi - lo + 1), state: d.state }
	}

	# the sports an athlete may train, each with its grid sport
	random_sports : List({ sport : Str, grid : Str })
	random_sports = [
		{ sport: "Ride", grid: "cycling" },
		{ sport: "Run", grid: "running" },
		{ sport: "Rowing", grid: "rowing" },
		{ sport: "Swim", grid: "swimming" },
		{ sport: "WeightTraining", grid: "strength" },
		{ sport: "Walk", grid: "walking-hiking" },
		{ sport: "Yoga", grid: "" },
	]

	random_spec : U64 -> Str
	random_spec = |seed| {
		level = draw_in(seed, 0, 2)
		easy = level.n == 0
		weeks = draw_in(level.state, 8, 30)
		count = draw_in(weeks.state, 1, 3)
		first = draw_in(count.state, 0, if (easy) 4 else 6)
		picked = pick_sports(first.state, [first.n], count.n)
		drawn = List.fold(
			picked.sports,
			{ state: picked.state, steps: [], k: 0 },
			|acc, i| {
				sport = List.get(random_sports, i).ok_or({ sport: "Ride", grid: "cycling" })
				made = sport_steps(acc.state, sport.sport, 1000 * (acc.k + 1), weeks.n, easy)
				{ state: made.state, steps: List.concat(acc.steps, made.steps), k: acc.k + 1 }
			},
		)
		names = List.map(picked.sports, |i| List.get(random_sports, i).ok_or({ sport: "Ride", grid: "cycling" }))
		cells = List.keep_if(names, |s| !(Str.is_empty(s.grid)))
		lvl = if (easy) "never-hard" else "trained"
		grid = Str.join_with(List.map(cells, |s| "{ \"sport\": \"${s.grid}\", \"level\": \"${lvl}\" }"), ", ")
		about = if (easy) "never trains hard" else "trains as most athletes do"
		sports = Str.join_with(List.map(names, |s| s.sport), ", ")
		s = U64.to_str(seed)
		w = U64.to_str(weeks.n)
		steps = Str.join_with(List.map(drawn.steps, |st| "    ${st}"), ",\n")
		"{\n  \"name\": \"random-${s}\",\n  \"seed\": ${s},\n  \"about\": [\"An athlete drawn from seed ${s} by the e2e harness's random athlete role: ${w} weeks of ${sports}; the athlete ${about}.\"],\n  \"grid\": [${grid}],\n  \"config\": { \"hr_z1_max\": 125, \"hr_z2_max\": 145, \"hr_z3_max\": 158, \"hr_z4_max\": 168 },\n  \"steps\": [\n${steps}\n  ]\n}\n"
	}

	# `want` sports, each drawn until it is one not drawn before
	pick_sports : U64, List(U64), U64 -> { sports : List(U64), state : U64 }
	pick_sports = |state, have, want|
		if List.len(have) >= want {
			{ sports: have, state }
		} else {
			d = draw_in(state, 0, 6)
			if (List.contains(have, d.n)) pick_sports(d.state, have, want) else pick_sports(d.state, List.append(have, d.n), want)
		}

	# A sport's steps: its series, its streams and what it carries beside
	# A sport's steps: its series, its streams and what it carries beside
	# them. Every sport of an athlete who never trains hard carries a heart
	# rate whatever its draws, as the header says.
	sport_steps = |state, sport, id0, weeks, easy| {
		step = draw_in(state, 2, 7)
		from = draw_in(step.state, 1, 6)
		hr_draw = draw_in(from.state, 0, 2)
		hr = easy or hr_draw.n > 0
		v_draw = draw_in(hr_draw.state, 0, 100)
		n = (weeks * 7) // step.n
		mode = if (easy) "easy" else if (step.n >= 7) "sparse" else "mixed"
		id = U64.to_str(id0)
		hr_s = if (hr) "true" else "false"
		head = "{ \"do\": \"series\", \"id0\": ${id}, \"sport\": \"${sport}\", \"n\": ${U64.to_str(n)}, \"from\": ${U64.to_str(from.n)}, \"step\": ${U64.to_str(step.n)}, \"hr\": ${hr_s}, \"mode\": \"${mode}\""
		range = "id BETWEEN ${id} AND ${U64.to_str(id0 + 999)}"
		hr_kind = if (hr) ", \"hr\"" else ""
		after = v_draw.state
		steps =
			match sport {
				"Ride" =>
					if v_draw.n < 70 {
						[
							"${head}, \"cruise\": 8.0, \"p\": \"${U64.to_str(160 + v_draw.n * 2)}\" }",
							"{ \"do\": \"streams\", \"where\": \"${range}\", \"kinds\": [\"watts\"${hr_kind}, \"moving\", \"cadence\"] }",
						]
					} else {
						[
							"${head}, \"v\": \"7.${U64.to_str(v_draw.n % 9)}\" }",
							"{ \"do\": \"streams\", \"where\": \"${range}\", \"kinds\": [\"dist\"${hr_kind}, \"moving\", \"grade\"] }",
						]
					}

				"Run" =>
					if v_draw.n < 60 or hr {
						[
							"${head}, \"v\": \"${speed(300, v_draw.n)}\" }",
							"{ \"do\": \"streams\", \"where\": \"${range}\", \"kinds\": [\"dist\"${hr_kind}, \"moving\", \"grade\", \"cadence\"] }",
						]
					} else {
						[
							"${head}, \"v\": \"${speed(300, v_draw.n)}\" }",
							"{ \"do\": \"gps_streams\", \"where\": \"${range}\" }",
						]
					}

				"Rowing" =>
					[
						"${head}, \"cruise\": 3.5, \"p\": \"${U64.to_str(150 + v_draw.n)}\" }",
						"{ \"do\": \"streams\", \"where\": \"${range}\", \"kinds\": [\"watts\"${hr_kind}, \"moving\", \"cadence\"] }",
					]

				"Swim" =>
					[
						"${head}, \"v\": \"${speed(110, v_draw.n // 3)}\" }",
						"{ \"do\": \"streams\", \"where\": \"${range}\", \"kinds\": [\"dist\"${hr_kind}, \"moving\"] }",
					]

				"WeightTraining" =>
					List.concat(
						[
							head.concat(" }"),
							"{ \"do\": \"set\", \"set\": { \"hro\": -25 }, \"where\": \"${range}\" }",
						],
						List.concat(
							if (hr) ["{ \"do\": \"streams\", \"where\": \"${range}\", \"kinds\": [\"hr\", \"moving\"] }"] else [],
							[
								"{ \"do\": \"logs\", \"id0\": ${id}, \"n\": ${U64.to_str(n)}, \"rise\": ${U64.to_str(v_draw.n % 2)} }",
								"{ \"do\": \"rate\", \"where\": \"${range} AND id % 2 = 0\" }",
							],
						),
					)

				"Walk" =>
					[
						"{ \"do\": \"series\", \"id0\": ${id}, \"sport\": \"Walk\", \"n\": ${U64.to_str(n)}, \"from\": ${U64.to_str(from.n)}, \"step\": ${U64.to_str(step.n)}, \"v\": \"2.06\", \"mode\": \"easy\" }",
						"{ \"do\": \"gps_streams\", \"where\": \"${range}\" }",
					]

				_ =>
					if hr {
						["${head} }", "{ \"do\": \"set\", \"set\": { \"secs\": 3600 }, \"where\": \"${range}\" }"]
					} else {
						[
							"{ \"do\": \"series\", \"id0\": ${id}, \"sport\": \"${sport}\", \"n\": ${U64.to_str(n)}, \"from\": ${U64.to_str(from.n)}, \"step\": ${U64.to_str(step.n)}, \"hr\": true, \"mode\": \"easy\" }",
							"{ \"do\": \"set\", \"set\": { \"secs\": 3600 }, \"where\": \"${range}\" }",
						]
					}
			}
		rated = draw_in(after, 0, 3)
		{
			steps: if (rated.n == 0 and sport != "WeightTraining") List.append(steps, "{ \"do\": \"rate\", \"where\": \"${range} AND id % 3 = 0\" }") else steps,
			state: rated.state,
		}
	}

	# a speed in m/s, `base` hundredths and `extra` more, as the two places
	# a threshold speed is written in
	speed : U64, U64 -> Str
	speed = |base, extra| {
		c = base + extra
		whole = c // 100
		frac = c % 100
		if (frac < 10) "${U64.to_str(whole)}.0${U64.to_str(frac)}" else "${U64.to_str(whole)}.${U64.to_str(frac)}"
	}
}
