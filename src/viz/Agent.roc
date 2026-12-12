import rr.App
import rr.Files
import core.Zone
import Term

Agent :: [].{
	# ── the program the coach panel runs ───────────────────────────────────
	# The athlete's own Claude Code or Codex, found on the PATH the window
	# was started with, or the system shell. Config `coach_agent` (core
	# Bus.agent_key) names one; absent, the window runs whichever agent it
	# finds, Claude Code first, and the shell when it finds neither, with a
	# note on the terminal saying how to install one. An agent named but not
	# found starts nothing, nor does a setting the window cannot read or
	# does not know: the panel says why and how to choose.
	#
	# An agent starts in `coach` under the athlete's directory, so its own
	# record of past sessions there is the coach's and no project's, with
	# the first prompt below. The stride skill reaches it without a copy:
	# Claude Code loads a plugin for one session from the directory
	# `--plugin-dir` names, which the checkout's root is (its
	# `.claude-plugin/plugin.json` and `skills/stride/SKILL.md`), and the
	# first prompt names the canonical SKILL.md for any agent to read. A
	# window launched outside a checkout passes neither, and the agent uses
	# the plugin the athlete installed. The agent runs under stride-term,
	# never the window, so the window declares no program for it.
	Kind : [Claude, Codex, Shell]

	# what the panel runs: an agent or the shell, the shell with the note
	# that no agent was found, an agent the setting names and the PATH
	# lacks, a setting that names no program the panel runs, or a setting
	# the window could not read, with why
	Choice : [Run(Kind), Bare, Missing(Kind), Unknown(Str), Unread(Str)]

	# which of the two agents the PATH holds
	Found : { claude : Bool, codex : Bool }

	# The setting as read: Ok("") when config holds none, and Err with why
	# when the read failed. Only an absent setting lets the window pick an
	# agent itself; a value it does not know, or a read that failed, starts
	# nothing, so a choice of the shell is never replaced by an agent.
	choose : Try(Str, Str), Found -> Choice
	choose = |read, found|
		match read {
			Err(why) => Unread(why)
			Ok(setting) =>
				if setting == "claude" {
					if (found.claude) Run(Claude) else Missing(Claude)
				} else if setting == "codex" {
					if (found.codex) Run(Codex) else Missing(Codex)
				} else if setting == "shell" {
					Run(Shell)
				} else if setting != "" {
					Unknown(setting)
				} else if found.claude {
					Run(Claude)
				} else if found.codex {
					Run(Codex)
				} else {
					Bare
				}
		}

	# the name the panel's chip gives what runs, and an agent named but
	# missing is called by its own name
	name : Choice -> Str
	name = |c|
		match c {
			Run(k) => kind_name(k)
			Missing(k) => kind_name(k)
			Bare => "shell"
			_ => "coach"
		}

	kind_name : Kind -> Str
	kind_name = |k|
		match k {
			Claude => "claude code"
			Codex => "codex"
			Shell => "shell"
		}

	# the command each agent installs, which the PATH is searched for
	command : Kind -> Str
	command = |k|
		match k {
			Claude => "claude"
			Codex => "codex"
			Shell => "sh"
		}

	install : Kind -> Str
	install = |k|
		match k {
			Claude => "npm install -g @anthropic-ai/claude-code"
			Codex => "npm install -g @openai/codex"
			Shell => ""
		}

	# Which agents the PATH holds, from the names the search printed, one
	# per line.
	found_of : Str -> Found
	found_of = |out| {
		lines = List.map(Str.split_on(out, "\n"), Str.trim)
		{ claude: List.contains(lines, "claude"), codex: List.contains(lines, "codex") }
	}

	find_script : Str
	find_script = "for a in claude codex; do command -v \"$a\" >/dev/null 2>&1 && echo \"$a\"; done; true"

	# On Windows the search is PowerShell's, for programs Windows can start:
	# an .exe, or the .cmd an npm install leaves, and never a .ps1, which
	# PowerShell's execution policy may refuse to run.
	find_windows_script : Str
	find_windows_script = "foreach($a in 'claude','codex'){if(Get-Command -Name $a -CommandType Application -ErrorAction SilentlyContinue){$a}}"

	# the agents on the PATH; a search that cannot run finds none
	found! : App.Io, Term.System => Found
	found! = |io, system| {
		ps = Term.powershell(find_windows_script)
		out = match system {
			Windows => io.commands().run_utf8!({ program: ps.program, args: ps.args, timeout_ms: Term.windows_ms })
			_ => io.commands().run_utf8!({ program: "sh", args: ["-c", find_script], timeout_ms: 5000 })
		}
		match out {
			Ok(o) if o.status == Exited(0) => found_of(o.stdout)
			_ => { claude: Bool.False, codex: Bool.False }
		}
	}

	# The first thing the coach is asked, with where the stride skill's
	# instructions are when the window knows.
	first_prompt : Str -> Str
	first_prompt = |skill| {
		use = if (skill == "") "Use the stride skill." else "Use the stride skill, whose instructions are in ${skill}."
		"You are my training coach, in the coach panel of Stride's window. ${use} Run `stride doctor --json` and `stride summary --json`, then greet me in a few short lines with where my training stands and anything doctor says needs attention."
	}

	# the skill's one copy under a checkout's root
	skill_file : Str
	skill_file = "skills/stride/SKILL.md"

	plugin_manifest : Str
	plugin_manifest = ".claude-plugin/plugin.json"

	# The directory an agent starts in, under the athlete's directory.
	workdir : Str -> Str
	workdir = |dir| "${dir}/coach"

	# Runs an agent in its directory: the arguments are that directory, the
	# agent's name, then its command line. When the agent ends with a code
	# other than 0, the terminal says how to choose another, under whatever
	# the agent printed.
	run_script : Str
	run_script = "mkdir -p \"$1\" && cd \"$1\" || exit 1\nn=$2\nshift 2\n\"$@\"\ns=$?\n[ \"$s\" -eq 0 ] || printf '\\n%s ended with code %s. Run it in a terminal to see why, or choose another coach with `stride config set coach_agent claude`, `codex` or `shell` and reopen Stride.\\n' \"$n\" \"$s\"\nexit \"$s\""

	# what the shell says first when no agent was found
	none_note : Str
	none_note = "No Claude Code or Codex is on the PATH, so the coach panel runs a shell. Install Claude Code (${install(Claude)}) or Codex (${install(Codex)}) and reopen Stride, or keep the shell with `stride config set coach_agent shell`."

	# why an agent the setting names does not start
	missing_text : Kind -> Str
	missing_text = |k| {
		label = if (k == Claude) "Claude Code" else "Codex"
		other = if (k == Claude) "codex" else "claude"
		"The coach is set to ${label} (coach_agent ${command(k)}), and no `${command(k)}` is on the PATH. Install it with `${install(k)}`, or choose another coach with `stride config set coach_agent ${other}` or `shell`, then close and reopen the panel."
	}

	# why a setting that names no program the panel runs starts nothing
	unknown_text : Str -> Str
	unknown_text = |s| "The coach is set to `${s}` (coach_agent), which names no coach the panel runs, so nothing was started. Choose one with `stride config set coach_agent claude`, `codex` or `shell`, then close and reopen the panel."

	# why a setting the window could not read starts nothing
	unread_text : Str -> Str
	unread_text = |why| "The window could not read which coach to run (coach_agent): ${why}. Nothing was started; close and reopen the panel to try again."

	# A PowerShell string literal holding `s`. Inside single quotes nothing
	# is expanded, and a quote is written twice; PowerShell takes the
	# typographic single quotes for quotes too, so they are doubled as well.
	ps_quote : Str -> Str
	ps_quote = |s| {
		typographic = List.map([0x98, 0x99, 0x9a, 0x9b], |b| Str.from_utf8_lossy([0xe2, 0x80, b]))
		doubled = List.fold(List.append(typographic, "'"), s, |acc, q| Str.replace_each(acc, q, Str.concat(q, q)))
		"'${doubled}'"
	}

	# run_script's work on Windows, as one PowerShell script with its data
	# in literals: make the directory and start there, run the agent Windows
	# finds by that name, and when it ends with a code other than 0, say how
	# to choose another under whatever it printed. An npm install leaves the
	# agent as a .cmd shim, and Windows runs a .cmd through cmd.exe, which
	# reads the arguments again and acts on & | < > ^ % and ! in them, as a
	# checkout path may hold. So the script reads the shim for the
	# JavaScript file it starts and runs node on that file with the
	# arguments itself; a batch file it cannot read that way runs only when
	# no argument holds one of those characters, and otherwise it says why.
	windows_run : Str, Str, Str, List(Str) -> Str
	windows_run = |d, n, cmd, args| {
		listed = Str.join_with(List.map(args, ps_quote), ",")
		"$d=${ps_quote(d)};$n=${ps_quote(n)};[IO.Directory]::CreateDirectory($d)|Out-Null;Set-Location -LiteralPath $d;$c=Get-Command -Name ${ps_quote(cmd)} -CommandType Application -ErrorAction Stop|Select-Object -First 1;$p=$c.Source;$a=@(${listed});${shim_script}& $p @a;$s=$LASTEXITCODE;if($s -ne 0){Write-Host '';Write-Host ($n+' ended with code '+$s+'. Run it in a terminal to see why, or choose another coach with `stride config set coach_agent claude`, `codex` or `shell` and reopen Stride.')};exit $s"
	}

	# The part of windows_run that turns a batch file in $p, with the
	# arguments in $a, into node and its script, or stops.
	shim_script : Str
	shim_script = "if($p -match '[.](cmd|bat)$'){$q=[char]34;$m=[regex]::Match([IO.File]::ReadAllText($p),$q+'%dp0%[\\\\]([^'+$q+']+[.][cm]?js)'+$q);if($m.Success){$h=Split-Path -Parent $p;$a=@(Join-Path $h $m.Groups[1].Value)+$a;$p=Join-Path $h 'node.exe';if(-not(Test-Path -LiteralPath $p)){$p=(Get-Command -Name 'node' -CommandType Application -ErrorAction Stop|Select-Object -First 1).Source}}elseif(@($a|Where-Object{$_ -match '[&|<>^%!]'}).Count -gt 0){Write-Host ($n+' is a batch file that cmd.exe would read its arguments through, and one of them holds a character cmd.exe acts on (& | < > ^ % !). Install it with npm, or move the stride checkout to a path without them.');exit 1}};"

	# The program the terminal runs for a choice, given the athlete's
	# directory, the checkout root that holds the stride plugin ("" when
	# the window was launched outside one) and the window's system, or why
	# nothing runs. Windows has no sh, so there the agent and the shell are
	# PowerShell's.
	program : Choice, Str, Str, Term.System -> Try(List(Str), Str)
	program = |c, dir, root, system| {
		skill = if (root == "") "" else "${root}/${skill_file}"
		prompt = first_prompt(skill)
		on_windows = system == Windows
		agent = |n, cmd, args|
			if on_windows {
				[Zone.powershell, "-NoLogo", "-NoProfile", "-Command", windows_run(workdir(dir), n, cmd, args)]
			} else {
				List.concat(["sh", "-c", run_script, "sh", workdir(dir), n, cmd], args)
			}
		match c {
			Run(Claude) => Ok(agent(name(c), "claude", List.concat([prompt], if (root == "") [] else ["--plugin-dir", root])))
			Run(Codex) => Ok(agent(name(c), "codex", [prompt]))
			Run(Shell) => Ok(if (on_windows) [Zone.powershell, "-NoLogo"] else ["sh", "-i"])
			Bare => Ok(if (on_windows) [Zone.powershell, "-NoLogo", "-NoExit", "-Command", "Write-Host ${ps_quote(none_note)};Write-Host ''"] else ["sh", "-c", "printf '%s\\n\\n' \"$1\"; exec sh -i", "sh", none_note])
			Missing(k) => Err(missing_text(k))
			Unknown(s) => Err(unknown_text(s))
			Unread(why) => Err(unread_text(why))
		}
	}

	# the launch directory's root when it holds the stride plugin, as the
	# window's working directory `cwd`, and "" otherwise
	plugin_root! : App.Io, Str => Str
	plugin_root! = |io, cwd|
		match io.files().open_working_directory_read!() {
			Ok(d) if cwd != "" => {
				holds! = |rel|
					match Files.RelativePath.from_str(rel) {
						Ok(p) =>
							match d.stat!(At(p)) {
								Ok(md) => md.kind == File
								Err(_) => Bool.False
							}
						Err(_) => Bool.False
					}
				if (holds!(skill_file) and holds!(plugin_manifest)) cwd else ""
			}
			_ => ""
		}

	# Starts the coach's terminal: reads which agent to run, finds it, and
	# starts stride-term with it (Term.start!), or says why nothing starts.
	# The name is what the chip calls what runs.
	start! : App.Io, Str, Str, Try(Str, Str), Term.Size => { started : Try(Term.Session, Str), who : Str }
	start! = |io, dir, cwd, setting, size| {
		known = Term.system!(io)
		system = known.system
		c = choose(setting, found!(io, system))
		match program(c, dir, plugin_root!(io, cwd), system) {
			Ok(line) => { started: Term.noted(Term.start!(io, system, dir, size, line), known.note), who: name(c) }
			Err(why) => { started: Err(why), who: name(c) }
		}
	}

}

# The setting names the program, found or not; unset, Claude Code wins,
# then Codex, then the shell with its note. A value the panel does not
# know, or a read that failed, starts nothing, whatever the PATH holds.
expect {
	both = { claude: Bool.True, codex: Bool.True }
	none = { claude: Bool.False, codex: Bool.False }
	only_codex = { claude: Bool.False, codex: Bool.True }
	Agent.choose(Ok("claude"), both) == Run(Claude) and Agent.choose(Ok("claude"), only_codex) == Missing(Claude)
		and Agent.choose(Ok("codex"), both) == Run(Codex) and Agent.choose(Ok("codex"), none) == Missing(Codex)
		and Agent.choose(Ok("shell"), both) == Run(Shell) and Agent.choose(Ok("shell"), none) == Run(Shell)
		and Agent.choose(Ok(""), both) == Run(Claude) and Agent.choose(Ok(""), only_codex) == Run(Codex) and Agent.choose(Ok(""), none) == Bare
		and Agent.choose(Ok(""), { claude: Bool.True, codex: Bool.False }) == Run(Claude)
		and Agent.choose(Ok("gemini"), both) == Unknown("gemini") and Agent.choose(Err("database is locked"), both) == Unread("database is locked")
}

# a setting the panel does not know, or could not read, says so in the
# panel and runs nothing
expect {
	Agent.program(Unread("database is locked"), "/h/.stride", "", Posix) == Err(Agent.unread_text("database is locked"))
		and Agent.program(Unknown("gemini"), "/h/.stride", "", Posix) == Err(Agent.unknown_text("gemini"))
		and Str.contains(Agent.unread_text("database is locked"), "database is locked") and Str.contains(Agent.unknown_text("gemini"), "`gemini`")
}

# the search's output names the agents it printed and no other
expect Agent.found_of("claude\ncodex\n") == { claude: Bool.True, codex: Bool.True } and Agent.found_of("codex\n") == { claude: Bool.False, codex: Bool.True } and Agent.found_of("") == { claude: Bool.False, codex: Bool.False } and Agent.found_of("claudex\n") == { claude: Bool.False, codex: Bool.False }

# Claude Code starts in the coach's directory with the first prompt and,
# from a checkout, the plugin its root holds; Codex with the first prompt
# naming the skill's one copy; each through the script that says how to
# choose another when it fails
expect {
	claude = Agent.program(Run(Claude), "/h/.stride", "/src/stride", Posix)
	codex = Agent.program(Run(Codex), "/h/.stride", "/src/stride", Posix)
	prompt = Agent.first_prompt("/src/stride/skills/stride/SKILL.md")
	claude == Ok(["sh", "-c", Agent.run_script, "sh", "/h/.stride/coach", "claude code", "claude", prompt, "--plugin-dir", "/src/stride"])
		and codex == Ok(["sh", "-c", Agent.run_script, "sh", "/h/.stride/coach", "codex", "codex", prompt])
		and Agent.program(Run(Claude), "/h/.stride", "", Posix) == Ok(["sh", "-c", Agent.run_script, "sh", "/h/.stride/coach", "claude code", "claude", Agent.first_prompt("")])
}

# the first prompt asks for doctor and summary, and names the skill's file
# when there is one
expect {
	p = Agent.first_prompt("/src/stride/skills/stride/SKILL.md")
	Str.contains(p, "`stride doctor --json`") and Str.contains(p, "`stride summary --json`") and Str.contains(p, "in /src/stride/skills/stride/SKILL.md.") and !(Str.contains(Agent.first_prompt(""), "SKILL.md"))
}

# the shell runs bare when chosen, with the install note when no agent was
# found, and an agent named but missing starts nothing and says how to
# install it or choose another
expect {
	Agent.program(Run(Shell), "/h/.stride", "/src/stride", Posix) == Ok(["sh", "-i"])
		and Agent.program(Bare, "/h/.stride", "", Posix) == Ok(["sh", "-c", "printf '%s\\n\\n' \"$1\"; exec sh -i", "sh", Agent.none_note])
		and Agent.program(Missing(Codex), "/h/.stride", "", Posix) == Err(Agent.missing_text(Codex))
		and Str.contains(Agent.missing_text(Codex), "npm install -g @openai/codex") and Str.contains(Agent.missing_text(Codex), "coach_agent claude")
		and Str.contains(Agent.missing_text(Claude), "npm install -g @anthropic-ai/claude-code") and Str.contains(Agent.missing_text(Claude), "coach_agent codex")
		and Str.contains(Agent.none_note, "coach_agent shell")
}

# the chip names what runs
expect Agent.name(Run(Claude)) == "claude code" and Agent.name(Run(Codex)) == "codex" and Agent.name(Run(Shell)) == "shell" and Agent.name(Bare) == "shell" and Agent.name(Missing(Codex)) == "codex" and Agent.name(Unread("x")) == "coach"

# PowerShell prints its search's names with CRLF line ends, which read the
# same
expect Agent.found_of("claude\r\ncodex\r\n") == { claude: Bool.True, codex: Bool.True } and Agent.found_of("codex\r\n") == { claude: Bool.False, codex: Bool.True }

# On Windows the agent runs through PowerShell, its directory, name, command
# and arguments written into the script as single-quoted literals, a quote
# inside one doubled; the shell is PowerShell's, and the bare shell prints
# the install note first. The search finds programs Windows can start.
expect {
	prompt = Agent.first_prompt("C:\\src\\stride/skills/stride/SKILL.md")
	claude = Agent.program(Run(Claude), "C:\\Users\\A B\\.stride", "C:\\src\\stride", Windows)
	script = Agent.windows_run("C:\\Users\\A B\\.stride/coach", "claude code", "claude", [prompt, "--plugin-dir", "C:\\src\\stride"])
	claude == Ok(["powershell", "-NoLogo", "-NoProfile", "-Command", script])
		and Str.contains(script, "$d='C:\\Users\\A B\\.stride/coach'") and Str.contains(script, "-Name 'claude' -CommandType Application")
		and Str.contains(script, "Stride''s window") and Str.contains(script, "'--plugin-dir','C:\\src\\stride')") and Str.contains(script, Agent.shim_script) and Str.contains(script, "& $p @a")
		and Agent.program(Run(Codex), "C:\\h", "", Windows) == Ok(["powershell", "-NoLogo", "-NoProfile", "-Command", Agent.windows_run("C:\\h/coach", "codex", "codex", [Agent.first_prompt("")])])
		and Agent.program(Run(Shell), "C:\\h", "", Windows) == Ok(["powershell", "-NoLogo"])
		and Agent.program(Bare, "C:\\h", "", Windows) == Ok(["powershell", "-NoLogo", "-NoExit", "-Command", "Write-Host ${Agent.ps_quote(Agent.none_note)};Write-Host ''"])
		and Agent.program(Missing(Claude), "C:\\h", "", Windows) == Err(Agent.missing_text(Claude))
		and Str.contains(Agent.find_windows_script, "-CommandType Application") and !(Str.contains(Agent.find_windows_script, "\""))
}

# a PowerShell literal doubles every quote PowerShell reads as one, the
# typographic ones included, and leaves the rest as they are
expect {
	right = Str.from_utf8_lossy([0xe2, 0x80, 0x99])
	Agent.ps_quote("it's") == "'it''s'" and Agent.ps_quote("") == "''" and Agent.ps_quote("a`b\"c$d") == "'a`b\"c$d'"
		and Agent.ps_quote("it${right}s") == "'it${right}${right}s'"
}

# An agent installed as a batch file never has its arguments read by
# cmd.exe: the script runs node on the JavaScript file an npm shim names,
# with node.exe beside the shim when there is one, and otherwise refuses a
# batch file when an argument holds a character cmd.exe acts on
expect {
	s = Agent.shim_script
	Str.contains(s, "-match '[.](cmd|bat)$'") and Str.contains(s, "%dp0%") and Str.contains(s, "'node.exe'")
		and Str.contains(s, "-Name 'node' -CommandType Application") and Str.contains(s, "'[&|<>^%!]'") and Str.contains(s, "exit 1")
		and !(Str.contains(s, "\"")) and !(Str.contains(Agent.windows_run("C:\\h", "codex", "codex", ["a&b"]), "\""))
}
