import rr.App
import rr.Files
import Term

Agent :: [].{
	# ── the program the coach panel runs ───────────────────────────────────
	# The athlete's own Claude Code or Codex, found on the PATH the window
	# was started with, or the system shell. Config `coach_agent` (core
	# Bus.agent_key) names one; absent, the window runs whichever agent it
	# finds, Claude Code first, and the shell when it finds neither, with a
	# note on the terminal saying how to install one. An agent named but not
	# found starts nothing: the panel says how to install it or choose
	# another.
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
	# that no agent was found, or an agent the setting names and the PATH
	# lacks
	Choice : [Run(Kind), Bare, Missing(Kind)]

	# which of the two agents the PATH holds
	Found : { claude : Bool, codex : Bool }

	choose : Str, Found -> Choice
	choose = |setting, found|
		if setting == "claude" {
			if (found.claude) Run(Claude) else Missing(Claude)
		} else if setting == "codex" {
			if (found.codex) Run(Codex) else Missing(Codex)
		} else if setting == "shell" {
			Run(Shell)
		} else if found.claude {
			Run(Claude)
		} else if found.codex {
			Run(Codex)
		} else {
			Bare
		}

	# the name the panel's chip gives what runs, and an agent named but
	# missing is called by its own name
	name : Choice -> Str
	name = |c|
		match c {
			Run(k) => kind_name(k)
			Missing(k) => kind_name(k)
			Bare => "shell"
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

	# the agents on the PATH; a search that cannot run finds none
	found! : App.Io => Found
	found! = |io|
		match io.commands().run_utf8!({ program: "sh", args: ["-c", find_script], timeout_ms: 5000 }) {
			Ok(o) if o.status == Exited(0) => found_of(o.stdout)
			_ => { claude: Bool.False, codex: Bool.False }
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

	# The program the terminal runs for a choice, given the athlete's
	# directory and the checkout root that holds the stride plugin ("" when
	# the window was launched outside one), or why nothing runs.
	program : Choice, Str, Str -> Try(List(Str), Str)
	program = |c, dir, root| {
		skill = if (root == "") "" else "${root}/${skill_file}"
		prompt = first_prompt(skill)
		agent = |n, line| List.concat(["sh", "-c", run_script, "sh", workdir(dir), n], line)
		match c {
			Run(Claude) => Ok(agent(name(c), List.concat(["claude", prompt], if (root == "") [] else ["--plugin-dir", root])))
			Run(Codex) => Ok(agent(name(c), ["codex", prompt]))
			Run(Shell) => Ok(["sh", "-i"])
			Bare => Ok(["sh", "-c", "printf '%s\\n\\n' \"$1\"; exec sh -i", "sh", none_note])
			Missing(k) => Err(missing_text(k))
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
	start! : App.Io, Str, Str, Str, Term.Size => { started : Try(Term.Session, Str), who : Str }
	start! = |io, dir, cwd, setting, size| {
		c = choose(setting, found!(io))
		match program(c, dir, plugin_root!(io, cwd)) {
			Ok(line) => { started: Term.start!(io, dir, size, line), who: name(c) }
			Err(why) => { started: Err(why), who: name(c) }
		}
	}

}

# The setting names the program, found or not; unset, Claude Code wins,
# then Codex, then the shell with its note
expect {
	both = { claude: Bool.True, codex: Bool.True }
	none = { claude: Bool.False, codex: Bool.False }
	only_codex = { claude: Bool.False, codex: Bool.True }
	Agent.choose("claude", both) == Run(Claude) and Agent.choose("claude", only_codex) == Missing(Claude)
		and Agent.choose("codex", both) == Run(Codex) and Agent.choose("codex", none) == Missing(Codex)
		and Agent.choose("shell", both) == Run(Shell) and Agent.choose("shell", none) == Run(Shell)
		and Agent.choose("", both) == Run(Claude) and Agent.choose("", only_codex) == Run(Codex) and Agent.choose("", none) == Bare
		and Agent.choose("", { claude: Bool.True, codex: Bool.False }) == Run(Claude) and Agent.choose("gemini", only_codex) == Run(Codex)
}

# the search's output names the agents it printed and no other
expect Agent.found_of("claude\ncodex\n") == { claude: Bool.True, codex: Bool.True } and Agent.found_of("codex\n") == { claude: Bool.False, codex: Bool.True } and Agent.found_of("") == { claude: Bool.False, codex: Bool.False } and Agent.found_of("claudex\n") == { claude: Bool.False, codex: Bool.False }

# Claude Code starts in the coach's directory with the first prompt and,
# from a checkout, the plugin its root holds; Codex with the first prompt
# naming the skill's one copy; each through the script that says how to
# choose another when it fails
expect {
	claude = Agent.program(Run(Claude), "/h/.stride", "/src/stride")
	codex = Agent.program(Run(Codex), "/h/.stride", "/src/stride")
	prompt = Agent.first_prompt("/src/stride/skills/stride/SKILL.md")
	claude == Ok(["sh", "-c", Agent.run_script, "sh", "/h/.stride/coach", "claude code", "claude", prompt, "--plugin-dir", "/src/stride"])
		and codex == Ok(["sh", "-c", Agent.run_script, "sh", "/h/.stride/coach", "codex", "codex", prompt])
		and Agent.program(Run(Claude), "/h/.stride", "") == Ok(["sh", "-c", Agent.run_script, "sh", "/h/.stride/coach", "claude code", "claude", Agent.first_prompt("")])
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
	Agent.program(Run(Shell), "/h/.stride", "/src/stride") == Ok(["sh", "-i"])
		and Agent.program(Bare, "/h/.stride", "") == Ok(["sh", "-c", "printf '%s\\n\\n' \"$1\"; exec sh -i", "sh", Agent.none_note])
		and Agent.program(Missing(Codex), "/h/.stride", "") == Err(Agent.missing_text(Codex))
		and Str.contains(Agent.missing_text(Codex), "npm install -g @openai/codex") and Str.contains(Agent.missing_text(Codex), "coach_agent claude")
		and Str.contains(Agent.missing_text(Claude), "npm install -g @anthropic-ai/claude-code") and Str.contains(Agent.missing_text(Claude), "coach_agent codex")
		and Str.contains(Agent.none_note, "coach_agent shell")
}

# the chip names what runs
expect Agent.name(Run(Claude)) == "claude code" and Agent.name(Run(Codex)) == "codex" and Agent.name(Run(Shell)) == "shell" and Agent.name(Bare) == "shell" and Agent.name(Missing(Codex)) == "codex"
