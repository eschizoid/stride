# The demo library's catalogue, read from its one file, catalog.json: every
# exercise's id and name, the muscles that work with each one's share, the
# implement its name names, and its usual mistakes. Any exercise can be
# opened from here by its id or its name, whether or not the athlete ever
# logged it. The shares colour the body and enter no number (ADR 0026). Pure.
import core.DemoNames
import core.ExerciseWords

DemoCatalog :: [].{
	Muscle : { name : Str, share : F32 }
	Mistake : { id : Str, label : Str, region : Str }
	Entry : { id : Str, name : Str, muscles : List(Muscle), mistakes : List(Mistake), implement : Str }

	Row : { id : Str, name : Str, muscles : List(Muscle), mistakes : List(Mistake) }

	# The catalogue's entries, or a stated reason when the file is not one.
	read : Str -> Try(List(Entry), [Corrupt(Str)])
	read = |text| {
		parsed : Try(List(Row), _)
		parsed = Json.parse(text)
		match parsed {
			Ok(rows) =>
				if List.is_empty(rows) {
					Err(Corrupt("catalog.json lists no exercise"))
				} else {
					Ok(List.map(rows, |r| { id: r.id, name: r.name, muscles: r.muscles, mistakes: r.mistakes, implement: implement_of(r.name) }))
				}
			Err(_) => Err(Corrupt("catalog.json is not the demo catalogue"))
		}
	}

	# The implement an exercise's name names, longest name first so "Smith
	# Machine" is not read as "Machine"; "" when the name names none.
	implement_of : Str -> Str
	implement_of = |name| {
		words = Str.with_ascii_lowercased(name)
		List.find_first(implement_names, |i| Str.contains(words, Str.with_ascii_lowercased(i))).ok_or("")
	}

	implement_names : List(Str)
	implement_names = ["Smith Machine", "Trap Bar", "EZ Bar", "Stability Ball", "Medicine Ball", "Barbell", "Dumbbell", "Kettlebell", "Landmine", "Cable", "Machine", "Band", "Suspension", "Plate", "Bodyweight"]

	# An exercise by its id, or by its name as any spelling writes it.
	find : List(Entry), Str -> Try(Entry, [NotInCatalogue])
	find = |entries, wanted| {
		k = DemoNames.key(wanted)
		match List.find_first(entries, |e| e.id == wanted) {
			Ok(e) => Ok(e)
			Err(_) =>
				match List.find_first(entries, |e| DemoNames.key(e.name) == k) {
					Ok(e) => Ok(e)
					Err(_) => Err(NotInCatalogue)
				}
		}
	}

	# The exercise a logged lift is surely the same as, by the rule the
	# engine reads a logged lift with (core ExerciseWords.catalogue_id):
	# stride's table of names, the exercise whose own name it is, or the one
	# exercise its words fit.
	for_lift : List(Entry), Str -> Try(Entry, [NoSureMatch, NotInCatalogue])
	for_lift = |entries, lift| {
		id = ExerciseWords.catalogue_id(lift) ? |_| NoSureMatch
		match List.find_first(entries, |e| e.id == id) {
			Ok(e) => Ok(e)
			Err(_) => Err(NotInCatalogue)
		}
	}

	# The clip of an exercise on a body: `female` or `male`.
	clip_file : Entry, Str -> Str
	clip_file = |e, body| "${e.id}-${body}.bin"
}

sample : Str
sample = "[{\"id\":\"dumbbell-goblet-squat\",\"name\":\"Dumbbell Goblet Squat\",\"muscles\":[{\"name\":\"Quads\",\"share\":1.0},{\"name\":\"Glutes\",\"share\":0.85}],\"mistakes\":[{\"id\":\"knees\",\"label\":\"Knees cave in\",\"region\":\"knees\"}],\"frames\":120,\"fps\":30,\"set\":\"a_squat\"},{\"id\":\"smith-machine-squat\",\"name\":\"Smith Machine Squat\",\"muscles\":[],\"mistakes\":[]}]"

expect match DemoCatalog.read(sample) {
	Ok([a, b]) => a.implement == "Dumbbell" and b.implement == "Smith Machine" and List.len(a.mistakes) == 1 and List.is_empty(b.mistakes)
	_ => Bool.False
}

# an exercise opens by its id or its name in any spelling, logged or not
expect match DemoCatalog.read(sample) {
	Ok(entries) =>
		(DemoCatalog.find(entries, "smith-machine-squat")).is_ok()
			and (DemoCatalog.find(entries, "dumbbell goblet squats")).is_ok()
			and DemoCatalog.find(entries, "Jefferson Curl") == Err(NotInCatalogue)
	Err(_) => Bool.False
}

# a logged lift reaches its exercise through the table, or by the
# exercise's own name in any spelling
expect match DemoCatalog.read(sample) {
	Ok(entries) => (DemoCatalog.for_lift(entries, "Goblet Squat")).is_ok() and (DemoCatalog.for_lift(entries, "smith machine squats")).is_ok() and DemoCatalog.for_lift(entries, "Dumbbell Row") == Err(NoSureMatch) and DemoCatalog.for_lift(entries, "Bench Press") == Err(NotInCatalogue)
	Err(_) => Bool.False
}

expect DemoCatalog.read("[]") == Err(Corrupt("catalog.json lists no exercise"))
expect DemoCatalog.read("<html>") == Err(Corrupt("catalog.json is not the demo catalogue"))
expect DemoCatalog.implement_of("Push Up") == ""
