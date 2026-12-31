# `stride viz picks <file|->`: the coach's picks for an ask, as JSON, read
# and judged before anything is stored. The picks are the coach's: the
# engine checks only that each names an exercise of the library and that
# the words fit where the window shows them, and stores them as written.
# Pure.
import core.ExerciseCatalog

Picks :: [].{
	Pick : { id : Str, reason : Str }

	Given : { asked : Str, left_out : Str, picks : List(Pick) }

	# the fewest and the most picks a set holds, and the most characters a
	# reason or the left-out sentence holds: the lifts tab shows every pick
	# without scrolling and each sentence whole. A set may hold no pick when
	# its left-out sentence says why (nothing for a part that hurts until the
	# athlete says what makes it hurt)
	fewest : U64
	fewest = 3

	most : U64
	most = 5

	reason_at_most : U64
	reason_at_most = 110

	left_out_at_most : U64
	left_out_at_most = 110

	shape : Str
	shape = "{\"asked\": \"<the athlete's words>\", \"left_out\": \"<what you left out and why, or empty>\", \"picks\": [{\"id\": \"<exercise id>\", \"reason\": \"<why>\"}]}"

	# characters as a reader counts them: every byte that starts one
	chars : Str -> U64
	chars = |s| List.count_if(Str.to_utf8(s), |b| b < 0x80 or b >= 0xC0)

	# The set the text holds, its words trimmed, or the sentence that says
	# what to fix.
	read : Str -> Try(Given, Str)
	read = |text| {
		parsed : Try(Given, _)
		parsed = Json.parse(text)
		match parsed {
			Err(_) => Err("the picks are not JSON of the shape ${shape}")
			Ok(g0) => {
				g = { asked: Str.trim(g0.asked), left_out: Str.trim(unlabelled(Str.trim(g0.left_out))), picks: List.map(g0.picks, |p| { id: Str.trim(p.id), reason: Str.trim(p.reason) }) }
				n = List.len(g.picks)
				# each pick is judged only once the count is one a set holds, so a
				# file of thousands is refused at its count
				wrong = |{}| List.keep_oks(
					List.map_with_index(g.picks, |p, i| { p, k: i + 1 }),
					|x| match pick_refusal(g.picks, x.p, x.k) {
						"" => Err(Fine)
						why => Ok(why)
					},
				)
				if g.asked == "" {
					Err("asked is empty: give the athlete's words as they asked")
				} else if n == 0 and g.left_out == "" {
					Err("no picks and no left_out: a set with no pick says in left_out why, e.g. \"left out: everything for your legs, until you tell the coach what makes your knee hurt\"")
				} else if n > 0 and (n < fewest or n > most) {
					Err("give ${fewest.to_str()} to ${most.to_str()} picks, or none with left_out saying why, not ${n.to_str()}")
				} else if chars(g.left_out) > left_out_at_most {
					Err("left_out is ${(chars(g.left_out)).to_str()} characters: keep it to ${left_out_at_most.to_str()}")
				} else {
					match List.first(wrong({})) {
						Ok(why) => Err(why)
						Err(_) => Ok(g)
					}
				}
			}
		}
	}

	# what is wrong with the k-th pick, or ""
	pick_refusal : List(Pick), Pick, U64 -> Str
	pick_refusal = |all, p, k|
		if (!(List.any(ExerciseCatalog.entries, |e| e.id == p.id))) "pick ${k.to_str()}: \"${p.id}\" is no exercise of the library; `stride exercises` gives each one's id"
		else if ((List.find_first_index(all, |q| q.id == p.id)).map_ok(|i| i + 1 != k).ok_or(Bool.False)) "pick ${k.to_str()} repeats \"${p.id}\""
		else if (p.reason == "") "pick ${k.to_str()} (${p.id}) has no reason: say why you picked it"
		else if (chars(p.reason) > reason_at_most) "pick ${k.to_str()} (${p.id}): its reason is ${(chars(p.reason)).to_str()} characters; keep it to ${reason_at_most.to_str()}"
		else ""

	# the left-out sentence without a "left out:" of its own, which the
	# window writes before it
	unlabelled : Str -> Str
	unlabelled = |s| if (Str.starts_with(Str.with_ascii_lowercased(s), "left out:")) Str.from_utf8_lossy(List.drop_first(Str.to_utf8(s), 9)) else s

	# an exercise's name by its id, "" for none
	name_of : Str -> Str
	name_of = |id| (List.find_first(ExerciseCatalog.entries, |e| e.id == id)).map_ok(|e| e.name).ok_or("")
}

good : Str
good = "{\"asked\": \"some exercise for pulls\", \"left_out\": \"\", \"picks\": [{\"id\": \"lat-pulldown\", \"reason\": \"a machine guides the pull\"}, {\"id\": \"chest-supported-dumbbell-row\", \"reason\": \"you have dumbbells and a bench\"}, {\"id\": \"band-row\", \"reason\": \"a band you said you own\"}]}"

expect match Picks.read(good) {
	Ok(g) => g.asked == "some exercise for pulls" and List.map(g.picks, |p| p.id) == ["lat-pulldown", "chest-supported-dumbbell-row", "band-row"]
	Err(_) => Bool.False
}

# each refusal says what to fix
expect {
	why = |text| match Picks.read(text) {
		Err(w) => w
		Ok(_) => ""
	}
	pick = |id, reason| "{\"id\": \"${id}\", \"reason\": \"${reason}\"}"
	set = |ask, out, ps| "{\"asked\": \"${ask}\", \"left_out\": \"${out}\", \"picks\": [${Str.join_with(ps, ", ")}]}"
	three = [pick("lat-pulldown", "a"), pick("band-row", "b"), pick("inverted-row", "c")]
	why("pulls") == "the picks are not JSON of the shape ${Picks.shape}"
		and why(set(" ", "", three)) == "asked is empty: give the athlete's words as they asked"
		and why(set("pulls", "", List.take_first(three, 2))) == "give 3 to 5 picks, or none with left_out saying why, not 2"
		and why(set("pulls", "", List.concat(three, [pick("seal-row", "d"), pick("pendlay-row", "e"), pick("yates-row", "f")]))) == "give 3 to 5 picks, or none with left_out saying why, not 6"
		and why(set("pulls", "", [pick("lat-pulldown", "a"), pick("Lat Pulldown", "b"), pick("band-row", "c")])) == "pick 2: \"Lat Pulldown\" is no exercise of the library; `stride exercises` gives each one's id"
		and why(set("pulls", "", [pick("lat-pulldown", "a"), pick("band-row", "b"), pick("lat-pulldown", "c")])) == "pick 3 repeats \"lat-pulldown\""
		and why(set("pulls", "", [pick("lat-pulldown", "a"), pick("band-row", " "), pick("inverted-row", "c")])) == "pick 2 (band-row) has no reason: say why you picked it"
		and why(set("pulls", "", [pick("lat-pulldown", Str.repeat("x", 111)), pick("band-row", "b"), pick("inverted-row", "c")])) == "pick 1 (lat-pulldown): its reason is 111 characters; keep it to 110"
		and why(set("pulls", Str.repeat("é", 111), three)) == "left_out is 111 characters: keep it to 110"
		and why(set("pulls", Str.repeat("é", 110), three)) == ""
		and why(set("legs", "left out: everything for your legs, until you tell the coach what makes your knee hurt", [])) == ""
		and Str.starts_with(why(set("legs", "", [])), "no picks and no left_out")
}

# a left-out sentence is stored without a "left out:" of its own
expect match Picks.read("{\"asked\": \"legs\", \"left_out\": \"Left out: squats, because your knee hurts\", \"picks\": []}") {
	Ok(g) => g.left_out == "squats, because your knee hurts"
	Err(_) => Bool.False
}

# a set of thousands of picks is refused at its count, before any pick is
# judged against the library
expect {
	many = Str.join_with(List.repeat("{\"id\": \"push-up\", \"reason\": \"r\"}", 20000), ", ")
	Picks.read("{\"asked\": \"pulls\", \"left_out\": \"\", \"picks\": [${many}]}") == Err("give 3 to 5 picks, or none with left_out saying why, not 20000")
}
