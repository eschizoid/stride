## The lift demo library written smaller (DemoPack), run by
## tools/demo-library.sh in a hidden window: from the working directory, it
## reads `pack-list.txt`, one path under `source/` a line, and writes each
## file under `packed/`: a clip with its poses packed, a piece of equipment
## with its points packed, every other file as it is. It prints one line a
## clip with the worst error a skin point sees and one a piece of equipment
## with the worst error a point sees, refuses any over the limit
## (DemoPack.limit), and exits 0 only when every file was written.
app [Model, program] { rr: platform "https://github.com/lukewilliamboswell/roc-ray/releases/download/0.15.0-rc.1/default-57XMBNWkMbrJugagk7AmwncFSxomvjf2SpJX8uhtQkym.tar.zst" }

import rr.App
import rr.Draw
import rr.Files
import rr.Task
import DemoData
import DemoPack

Msg : [Done(List(Str))]

Model : { files : List(Str), at : U64, cycle : U64, failed : U64, worst : F32, written : U64 }

program = { init!, update!, render! }

config : App.Config
config = {
	title: "stride demo pack",
	size: { width: 64, height: 64 },
	frame_pacing: Capped(60),
	antialiasing: PreferMsaa4x,
	output_dir: ".",
	permissions: [WorkingDirectory(ReadWrite)],
}

init! : App.Init(Model, [])
init! = App.init(
	config,
	|io| {
		files =
			match io.files().open_working_directory_read!() {
				Ok(dir) =>
					match read!(dir, "pack-list.txt") {
						Ok(b) => List.keep_if(List.map(Str.split_on(Str.from_utf8_lossy(b), "\n"), Str.trim), |l| l != "")
						Err(_) => []
					}
				Err(_) => []
			}
		Ok({ files, at: 0, cycle: 0, failed: 0, worst: 0, written: 0 })
	},
)

read! : Files.ReadDir, Str => Try(List(U8), DemoData.Why)
read! = |dir, name| {
	path = Files.RelativePath.from_str(name) ? |_| NoFile(name)
	match dir.read_bytes!(path) {
		Ok(b) => Ok(b)
		Err(NotFound) => Err(NoFile(name))
		Err(_) => Err(Corrupt("${name} could not be read"))
	}
}

write! : Files.Dir, Str, List(U8) => Try({}, DemoData.Why)
write! = |dir, name, bytes| {
	path = Files.RelativePath.from_str(name) ? |_| NoFile(name)
	dir.write_bytes!({ path, contents: bytes }).map_err(|_| Corrupt("${name} could not be written"))
}

# One file: what it was, and the line to print.
one! : Files.Dir, Files.ReadDir, Str => Try(Str, DemoData.Why)
one! = |out, src, name|
	if Str.starts_with(name, "clips/") {
		b = read!(src, name)?
		rig_name = DemoData.clip_rig(b, name)?
		head = Str.from_utf8_lossy(List.map(read!(src, "rigs/${rig_name}.json")?, |x| x))
		rig = DemoData.read_rig(head, read!(src, "rigs/${rig_name}.bin")?, rig_name)?
		packed = DemoPack.pack_clip(b, rig, name)?
		write!(out, name, packed.bytes)?
		Ok("CLIP ${name} ${F32.to_str(packed.worst * 1000)} mm")
	} else if Str.starts_with(name, "equipment/") and Str.ends_with(name, ".bin") {
		json = Str.concat(Str.drop_suffix(name, ".bin"), ".json")
		head = Str.from_utf8_lossy(List.map(read!(src, json)?, |x| x))
		packed = DemoPack.pack_kit(head, read!(src, name)?, name)?
		write!(out, name, packed.bytes)?
		write!(out, json, Str.to_utf8(packed.head))?
		Ok("KIT ${name} ${F32.to_str(packed.worst * 1000)} mm")
	} else if Str.starts_with(name, "equipment/") and Str.ends_with(name, ".json") and !(Str.contains(name, "LICENSE")) {
		# written with its .bin
		Ok("SKIP ${name}")
	} else {
		write!(out, name, read!(src, name)?)?
		Ok("COPY ${name}")
	}

dirs! : App.Io => Try((Files.Dir, Files.ReadDir), DemoData.Why)
dirs! = |io| {
	wd = io.files().open_working_directory!() ? |_| NoFile(".")
	src = io.files().open_working_directory_read!() ? |_| NoFile(".")
	p = Files.RelativePath.from_str("packed") ? |_| NoFile("packed")
	s = Files.RelativePath.from_str("source") ? |_| NoFile("source")
	Ok((wd.subdir(p), src.subdir(s)))
}

update! : Model, App.Input(Msg), App.Io => Try(Model, [Exit(I64)])
update! = |model, input, io| {
	cycle = model.cycle + 1
	spawn! = |i| {
		name = List.get(model.files, i).ok_or("")
		Task.spawn!(
			input,
			|| {
				dirs = dirs!(io)
				line =
					match dirs {
						Ok((out, src)) =>
							match one!(out, src, name) {
								Ok(l) => l
								Err(why) => "REFUSED ${name} ${DemoData.say(why)}"
							}
						Err(why) => "REFUSED ${name} ${DemoData.say(why)}"
					}
				Done([line])
			},
		)
	}
	if cycle == 1 and !(List.is_empty(model.files)) {
		spawn!(0)
	}
	var $m = { ..model, cycle }
	for msg in input.messages {
		match msg {
			Done(lines) => {
				for l in lines {
					_ = io.stdout().line!(l)
				}
				refused = List.count_if(lines, |l| Str.starts_with(l, "REFUSED"))
				worst = List.fold(
					lines,
					$m.worst,
					|w, l| match Str.split_first(l, " mm") {
						Ok(cut) => F32.max(w, F32.from_str(List.last(Str.split_on(cut.before, " ")).ok_or("0")).ok_or(0))
						Err(_) => w
					},
				)
				$m = { ..$m, at: $m.at + 1, failed: $m.failed + refused, worst, written: $m.written + List.len(lines) - refused }
			}
		}
	}
	if $m.at >= List.len($m.files) {
		_ = io.stdout().line!("PACKED ${U64.to_str($m.written)} files, ${U64.to_str($m.failed)} refused, worst ${F32.to_str($m.worst)} mm")
		return Err(Exit(if ($m.failed == 0 and $m.written > 0) 0 else 1))
	}
	if $m.at != model.at {
		spawn!($m.at)
	}
	Ok($m)
}

render! : Model, Draw.Frame => Try({}, [Exit(I64), ScopeLimit])
render! = |_model, _frame| Ok({})
