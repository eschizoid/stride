import rr.App
import rr.Files
import core.Bus
import core.ConfigKeys
import Platform
import Term
import Digest

Agent :: [].{
	# ── the program the coach panel runs ───────────────────────────────────
	# The athlete's own Claude Code, Codex or Antigravity, found on the PATH
	# the window was started with, or the system shell. Config `coach_agent`
	# (core Bus.agent_key) names one; absent, the window runs whichever
	# agent it finds, Claude Code first, then Codex, then Antigravity, and
	# the shell when it finds none, with a note on the terminal saying how
	# to install one. An agent named but not found starts nothing, nor does
	# a setting the window cannot read or does not know: the panel says why
	# and how to choose.
	#
	# An agent starts in `coach` under the athlete's directory, so its own
	# record of past sessions there is the coach's and no project's. The
	# first start there begins a new conversation with the first prompt
	# below; every later one reopens the directory's last conversation as
	# it was left and sends it nothing, so the coach waits for the athlete,
	# unless config `coach_resume` (core Bus.resume_key) is off (Start).
	# When the skill the window hands the coach is not the one that
	# conversation last read (skill_mark), as after an update, the reopened
	# conversation is sent one short message to use the skill again, and
	# only that once (update_prompt, Platform.Start). The
	# stride skill reaches it from the window's own release: Claude Code
	# loads a plugin for one session from the directory `--plugin-dir`
	# names, the plugin root (plugin_root!), and the first prompt names that
	# root's SKILL.md for any agent to read. Launched from a checkout, the
	# root is the checkout's; launched from a package, it is the copy of the
	# package's plugin its launcher seeds into the athlete's directory, so
	# the window, its command and the coach's instructions are one release.
	# Only a window with neither passes no root, and the agent then uses the
	# plugin the athlete installed. The agent runs under stride-term, never
	# the window, so the window declares no program for it.
	Kind : [Claude, Codex, Agy, Shell]

	# what the panel runs: an agent or the shell, the shell with the note
	# that no agent was found, an agent the setting names and the PATH
	# lacks, a setting that names no program the panel runs, or a setting
	# the window could not read, with why
	Choice : [Run(Kind), Bare, Missing(Kind), Unknown(Str), Unread(Str)]

	# which of the three agents the PATH holds
	Found : { claude : Bool, codex : Bool, agy : Bool }

	# the agents, in the order an absent setting picks them
	agents : List(Kind)
	agents = [Claude, Codex, Agy]

	# whether the PATH holds an agent
	holds : Found, Kind -> Bool
	holds = |found, k|
		match k {
			Claude => found.claude
			Codex => found.codex
			Agy => found.agy
			Shell => Bool.True
		}

	# The setting as read: Ok("") when config holds none, and Err with why
	# when the read failed. Only an absent setting lets the window pick an
	# agent itself; a value it does not know, or a read that failed, starts
	# nothing, so a choice of the shell is never replaced by an agent.
	choose : Try(Str, Str), Found -> Choice
	choose = |read, found|
		match read {
			Err(why) => Unread(why)
			Ok("") =>
				match List.first(List.keep_if(agents, |k| holds(found, k))) {
					Ok(k) => Run(k)
					Err(_) => Bare
				}
			Ok("shell") => Run(Shell)
			Ok(setting) =>
				match List.first(List.keep_if(agents, |k| command(k) == setting)) {
					Ok(k) => if (holds(found, k)) Run(k) else Missing(k)
					Err(_) => Unknown(setting)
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
			Agy => "antigravity"
			Shell => "shell"
		}

	# the agent's name in a sentence
	label : Kind -> Str
	label = |k|
		match k {
			Claude => "Claude Code"
			Codex => "Codex"
			Agy => "Antigravity"
			Shell => "the shell"
		}

	# the command each agent installs, which the PATH is searched for and
	# config `coach_agent` names
	command : Kind -> Str
	command = |k|
		match k {
			Claude => "claude"
			Codex => "codex"
			Agy => "agy"
			Shell => "sh"
		}

	# the command that installs an agent on the window's system
	install : Kind, Platform.System -> Str
	install = |k, system|
		match k {
			Claude => "npm install -g @anthropic-ai/claude-code"
			Codex => "npm install -g @openai/codex"
			Agy => Platform.agy_install(system)
			Shell => ""
		}

	# Which agents the PATH holds, from the names the search printed, one
	# per line.
	found_of : Str -> Found
	found_of = |out| {
		lines = List.map(Str.split_on(out, "\n"), Str.trim)
		{ claude: List.contains(lines, "claude"), codex: List.contains(lines, "codex"), agy: List.contains(lines, "agy") }
	}

	# the agents on the PATH; a search that cannot run finds none
	found! : App.Io, Platform.System => Found
	found! = |io, system| found_of(Platform.agent_search!(io, system))

	# whether the PATH holds any of the three agents, which offers the panel
	# when its flag is unset (core Bus.coach_offered)
	any : Found -> Bool
	any = |f| f.claude or f.codex or f.agy

	# The line the panel says the first time an agent starts in it: which
	# agent runs, and that it runs on the athlete's own account, as it would
	# in their terminal. The shell, and a start that runs no agent, say
	# nothing.
	told_text : Choice -> Str
	told_text = |c|
		match c {
			Run(Shell) => ""
			Run(k) => "${label(k)} runs here on your own account."
			_ => ""
		}

	# The first thing the coach is asked, with where the stride skill's
	# instructions are when the window knows.
	first_prompt : Str -> Str
	first_prompt = |skill| "You are my training coach, in the coach panel of Stride's window. ${use_skill(skill)} Run `stride doctor --json` and `stride summary --json`, then greet me in a few short lines with where my training stands and anything doctor says needs attention."

	use_skill : Str -> Str
	use_skill = |skill| if (skill == "") "Use the stride skill." else "Use the stride skill, whose instructions are in ${skill}."

	# The one message a resumed conversation is sent when the skill the
	# window hands the coach is not the one the conversation last read: use
	# the skill again, run nothing, answer in one short line. Claude Code
	# appends a skill's whole text again when it is invoked with content
	# that differs from the copy already in the conversation; Codex and
	# Antigravity read the file the message names.
	update_prompt : Str -> Str
	update_prompt = |skill| {
		place = if (skill == "") "" else ", whose instructions are in ${skill},"
		"Stride was updated since we last talked, and its coaching instructions changed. Use the stride skill again${place} and follow it from now on. Run no command now; answer in one short line."
	}

	# How an agent starts (Platform.Start), given the athlete's directory,
	# the root of the stride plugin the coach is handed (plugin_root!, ""
	# when there is none), the mark of its skill and whether it resumes. The
	# coach directory's last conversation is each agent's own: Claude Code's
	# `--continue` reopens the most recent conversation in the directory and
	# refuses when it finds none, so it retries fresh; Codex's `resume
	# --last` takes the most recent session recorded in the directory and
	# starts a new one when it finds none, and so does Antigravity's
	# `--continue`, by the conversation its cache records for the directory.
	# A resumed line carries no prompt, which none of the three needs: each
	# opens the conversation interactively and waits for the athlete's next
	# message, so nothing is asked again and nothing is written over what
	# the athlete was reading. A new conversation that Codex or Antigravity
	# starts for want of one to resume therefore starts empty, with no
	# greeting. The told line is the resumed one with the update prompt in
	# the place each agent takes a prompt on a resume: Claude Code's after
	# `--continue`, Codex's after `resume --last`, Antigravity's by `-i`.
	# Antigravity takes its first prompt interactively by `-i` too, since a
	# bare prompt is not among its documented arguments. The marker is named
	# for the command, so a change of agent starts the new one fresh.
	#
	# Every line lets the agent's commands write the athlete's directory
	# `dir`, the stride folder that holds the database and the coach's
	# directory. Codex's sandbox lets the commands it runs write only the
	# working directory unless more are added, Claude Code's and
	# Antigravity's do the same when the athlete turns theirs on, and SQLite
	# writes a WAL database's -wal and -shm files beside it, so without the
	# grant the coach's `stride` cannot open the database, nor change it.
	# The grant is the one folder, never a wider sandbox setting. Claude
	# Code takes it from the settings file `--settings` names (grant,
	# claude_settings), as its sandbox's write access to the folder, and not
	# from `--add-dir`, which asks the athlete to trust the folder at every
	# start and remembers the answer for that session only. Antigravity
	# takes `--add-dir` on both lines. Codex takes `--add-dir` on a fresh
	# line, but a resumed session restores the writable folders it saved
	# and replaces them only from `sandbox_workspace_write.writable_roots`,
	# so its resume line sets that through `-c` (codex_roots).
	#
	# Claude Code's lines name, by `--settings`, the file of permission
	# rules and sandbox settings the window writes before it starts (grant),
	# which lets it run stride's own commands without asking.
	start_of : Kind, Str, Str, Str, Bool -> Platform.Start
	start_of = |k, dir, root, mark, resume| {
		skill = if (root == "") "" else "${root}/${skill_file}"
		plugin = if (root == "") [] else ["--plugin-dir", root]
		resumed = |args| if (resume) args else []
		data = ["--add-dir", dir]
		marker = ".started-${command(k)}"
		told = update_prompt(skill)
		match k {
			Claude => {
				granted = ["--settings", "${dir}/${claude_settings_file}"]
				{ fresh: List.concat(List.concat([first_prompt(skill)], plugin), granted), last: resumed(List.concat(List.concat(["--continue"], plugin), granted)), told: resumed(List.concat(List.concat(["--continue", told], plugin), granted)), retry: Bool.True, marker, mark }
			}
			Codex => { fresh: List.concat([first_prompt(skill)], data), last: resumed(["resume", "--last", "-c", codex_roots(dir)]), told: resumed(["resume", "--last", told, "-c", codex_roots(dir)]), retry: Bool.False, marker, mark }
			Agy => { fresh: List.concat(["-i", first_prompt(skill)], data), last: resumed(List.concat(["--continue"], data)), told: resumed(List.concat(["--continue", "-i", told], data)), retry: Bool.False, marker, mark }
			Shell => { fresh: [], last: [], told: [], retry: Bool.False, marker, mark }
		}
	}

	# Codex's `-c` override that makes `dir` its one extra writable folder.
	# Codex reads the value as TOML, so the folder is a literal string, in
	# which a backslash is itself, and the multi-line literal form when the
	# folder holds a single quote, which the one-line form cannot.
	codex_roots : Str -> Str
	codex_roots = |dir| {
		quoted = if (Str.contains(dir, "'")) "'''${dir}'''" else "'${dir}'"
		"sandbox_workspace_write.writable_roots=[${quoted}]"
	}

	# ── what the coach runs without asking ───────────────────────────────
	# The panel lets the agent run stride's own commands without a
	# permission prompt, and nothing else: every other program, an edit
	# outside the agent's folders and any network stride does not reach keep
	# the agent's own prompts, and no mode that skips them is used. Each
	# agent takes the grant its documentation gives for one session or one
	# folder, and the athlete's own settings files are never written:
	#
	# - Claude Code reads `--settings <file>`, whose permission lists merge
	#   with the athlete's own. Its allow rule `Bash(stride *)` covers every
	#   stride command, and its ask rules, which win over any allow, keep
	#   the commands `asked` lists asking (claude_settings).
	# - Codex reads the `.rules` files under `.codex/rules` of a folder it
	#   trusts. An `allow` prefix rule runs a stride command outside its
	#   sandbox without asking, so stride can write the database and reach
	#   Strava, and a `prompt` rule, the more restrictive when both match,
	#   keeps the commands `asked` lists asking (codex_rules). Codex asks the
	#   athlete once whether to trust the coach folder, and reads none of its
	#   rules until they do.
	# - Antigravity reads permission rules only from the athlete's own
	#   settings file, which covers every folder they run it in, so the
	#   panel grants it nothing and it keeps asking.
	#
	# The window writes the file before every start, so a newer Stride's
	# rules replace an older one's.

	# The stride commands an agent always asks before running, as patterns
	# of alternatives after the program's name: `auth` and `setup`, which
	# store the Strava credentials, and `config set` or `config unset` of
	# one (core ConfigKeys.credential_keys). Each is asked behind a flag
	# stride reads before its command too (lead_flags).
	asked : List(List(List(Str)))
	asked = [[["auth", "setup"]], [["config"], ["set", "unset"], ConfigKeys.credential_keys]]

	# the flags stride reads before its command as well as after it
	lead_flags : List(Str)
	lead_flags = ["--json", "--human"]

	# every word sequence a pattern of alternatives matches, in order
	spelled : List(List(Str)) -> List(List(Str))
	spelled = |pattern| List.fold(pattern, [[]], |seqs, alts| List.join(List.map(seqs, |s| List.map(alts, |a| List.append(s, a)))))

	# Claude Code's rules: one allow per shell tool and name stride is called
	# by, and an ask for every command `asked` lists, by each of them, alone
	# or behind a lead flag. A trailing ` *` also matches the bare command.
	claude_rules : Platform.System -> { allow : List(Str), ask : List(Str) }
	claude_rules = |system| {
		heads = List.join(List.map(Platform.claude_shells(system), |tool| List.map(Platform.stride_names(system), |called| "${tool}(${called}")))
		leads = List.join(List.map(heads, |h| List.concat([h], List.map(lead_flags, |f| "${h} ${f}"))))
		words = List.join(List.map(asked, spelled))
		{
			allow: List.map(heads, |h| "${h} *)"),
			ask: List.join(List.map(leads, |l| List.map(words, |w| "${l} ${Str.join_with(w, " ")} *)"))),
		}
	}

	# The settings file Claude Code's `--settings` names: its permission
	# lists, a read rule for each folder in `reads` (the stride plugin the
	# coach is handed and the window's captures), and on a system where
	# its sandbox runs, the sandbox's write access to the stride folder
	# `dir`. A path is written as Claude Code matches it
	# (Platform.claude_path): a read rule's absolute folder after `//`, the
	# sandbox's after `/`. A path is JSON-escaped; no Bash rule holds a
	# quote or a backslash, so each is a JSON string as written.
	claude_settings : Platform.System, Str, List(Str) -> Str
	claude_settings = |system, dir, reads| {
		r = claude_rules(system)
		esc = |s| Str.replace_each(Str.replace_each(s, "\\", "\\\\"), "\"", "\\\"")
		read_rules = List.map(reads, |p| "Read(/${esc(Platform.claude_path(system, p))}/**)")
		listed = |rules| Str.join_with(List.map(rules, |x| "      \"${x}\""), ",\n")
		sandbox = if (Platform.claude_sandboxed(system)) ",\n  \"sandbox\": {\n    \"filesystem\": {\n      \"allowWrite\": [\n        \"${esc(Platform.claude_path(system, dir))}\"\n      ]\n    }\n  }" else ""
		"{\n  \"permissions\": {\n    \"allow\": [\n${listed(List.concat(r.allow, read_rules))}\n    ],\n    \"ask\": [\n${listed(r.ask)}\n    ]\n  }${sandbox}\n}\n"
	}

	# Codex's rules file: an allow for every name stride is called by, and a
	# prompt for each pattern `asked` lists, alone and behind a lead flag. A
	# position with one word is that word, and one with several is the list
	# of alternatives Codex's prefix rules take.
	codex_rules : Platform.System -> Str
	codex_rules = |system| {
		names = Platform.stride_names(system)
		quoted = |w| "\"${w}\""
		token = |alts|
			match alts {
				[one] => quoted(one)
				_ => "[${Str.join_with(List.map(alts, quoted), ", ")}]"
			}
		rule = |pattern, decision, why| "prefix_rule(\n    pattern = [${Str.join_with(List.map(pattern, token), ", ")}],\n    decision = \"${decision}\",\n    justification = \"${why}\",\n)\n"
		asks = List.join(List.map(asked, |p| [rule(List.concat([names], p), "prompt", credential_why), rule(List.concat([names, lead_flags], p), "prompt", credential_why)]))
		Str.join_with(List.concat([codex_header, rule([names], "allow", "Stride's own command, which the coach panel runs without asking")], asks), "")
	}

	codex_header : Str
	codex_header = "# Stride's window writes this file at every start of Codex in its coach\n# panel, so an edit here is replaced at the next one.\n"

	credential_why : Str
	credential_why = "It writes the Strava credentials every later sync uses"

	# the files the grants are written to, beneath the athlete's directory
	claude_settings_file : Str
	claude_settings_file = "coach/.claude/stride-permissions.json"

	codex_rules_file : Str
	codex_rules_file = "coach/.codex/rules/stride.rules"

	# the file the window writes beneath the athlete's directory before an
	# agent starts, and what it holds; Antigravity and the shell take none
	Grant : [Write({ path : Str, contents : Str }), NoGrant]

	# what the grant reads beyond the stride folder `dir`: the folders in
	# `reads` (claude_settings)
	grant : Kind, Platform.System, Str, List(Str) -> Grant
	grant = |k, system, dir, reads|
		match k {
			Claude => Write({ path: claude_settings_file, contents: claude_settings(system, dir, reads) })
			Codex => Write({ path: codex_rules_file, contents: codex_rules(system) })
			Agy => NoGrant
			Shell => NoGrant
		}

	# why nothing starts when the grant cannot be written
	grant_text : Str, Str -> Str
	grant_text = |dir, path| "The window could not write ${dir}/${path}, the file that lets the coach run stride's own commands without asking, so nothing was started. Check that the window may write ${dir}, then close and reopen the panel."

	# writes the grant of what runs, or says why it could not
	granted! : App.Io, Str, List(Str), Choice, Platform.System => Try({}, Str)
	granted! = |io, dir, reads, c, system|
		match c {
			Run(k) =>
				match grant(k, system, dir, reads) {
					Write(g) =>
						match (io.files().open_dir!(dir), Files.RelativePath.from_str(g.path)) {
							(Ok(d), Ok(p)) =>
								match d.write_text!({ path: p, contents: g.contents }) {
									Ok({}) => Ok({})
									Err(_) => Err(grant_text(dir, g.path))
								}
							_ => Err(grant_text(dir, g.path))
						}
					NoGrant => Ok({})
				}
			_ => Ok({})
		}

	# the skill's file under a plugin root
	skill_file : Str
	skill_file = "skills/stride/SKILL.md"

	# the skill's folder under a plugin root, which its reference files sit in
	skill_dir : Str
	skill_dir = "skills/stride"

	plugin_manifest : Str
	plugin_manifest = ".claude-plugin/plugin.json"

	# the folder under the athlete's directory where a package's launcher
	# seeds the stride plugin of its own release, replaced whole at every
	# launch (tools/package-viz.sh, tools/make-viz-app.sh)
	seeded_plugin : Str
	seeded_plugin = "plugin"

	# The directory an agent starts in, under the athlete's directory.
	workdir : Str -> Str
	workdir = |dir| "${dir}/coach"

	# what the shell says first when no agent was found
	none_note : Platform.System -> Str
	none_note = |system| "No Claude Code, Codex or Antigravity is on the PATH, so the coach panel runs a shell. Install Claude Code (`${install(Claude, system)}`), Codex (`${install(Codex, system)}`) or Antigravity (`${install(Agy, system)}`) and reopen Stride, or keep the shell with `stride config set coach_agent shell`."

	# why an agent the setting names does not start, naming the two others
	missing_text : Kind, Platform.System -> Str
	missing_text = |k, system| {
		others = List.map(List.drop_if(agents, |a| a == k), command)
		first = (List.get(others, 0)) ?? ""
		second = (List.get(others, 1)) ?? ""
		"The coach is set to ${label(k)} (coach_agent ${command(k)}), and no `${command(k)}` is on the PATH. Install it with `${install(k, system)}`, or choose another coach with `stride config set coach_agent ${first}`, `${second}` or `shell`, then close and reopen the panel."
	}

	# the settings that name a coach, as the panel's sentences list them
	choices_text : Str
	choices_text = "`stride config set coach_agent claude`, `codex`, `agy` or `shell`"

	# why a setting that names no program the panel runs starts nothing
	unknown_text : Str -> Str
	unknown_text = |s| "The coach is set to `${s}` (coach_agent), which names no coach the panel runs, so nothing was started. Choose one with ${choices_text}, then close and reopen the panel."

	# why a setting the window could not read starts nothing
	unread_text : Str -> Str
	unread_text = |why| "The window could not read which coach to run (coach_agent): ${why}. Nothing was started; close and reopen the panel to try again."

	# The program the terminal runs for a choice, given the athlete's
	# directory, the root of the stride plugin the coach is handed
	# (plugin_root!, "" when there is none), the mark of its skill, whether
	# an agent resumes its last conversation and the window's system, or why
	# nothing runs. The command line for an agent and for the shell is the
	# system's (Platform.agent_line, Platform.shell_line).
	program : Choice, Str, Str, Str, Bool, Platform.System -> Try(List(Str), Str)
	program = |c, dir, root, mark, resume, system|
		match c {
			Run(Shell) => Ok(Platform.shell_line(system))
			Run(k) => Ok(Platform.agent_line(system, workdir(dir), name(c), command(k), start_of(k, dir, root, mark, resume)))
			Bare => Ok(Platform.bare_line(system, none_note(system)))
			Missing(k) => Err(missing_text(k, system))
			Unknown(s) => Err(unknown_text(s))
			Unread(why) => Err(unread_text(why))
		}

	# The stride plugin the coach is handed and the mark of its skill
	# (skill_mark): the launch directory's root when it holds the plugin, as
	# the window's working directory `cwd` does in a checkout; otherwise the
	# copy a package's launcher seeds under the athlete's directory `dir`
	# (seeded_plugin) when it holds the plugin; and "" with no mark when
	# neither does. A checkout wins, so a window run from one hands the
	# coach the instructions beside its own source.
	Plugin : { root : Str, mark : Str }

	plugin_root! : App.Io, Str, Str => Plugin
	plugin_root! = |io, dir, cwd| {
		in_checkout =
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
					read! = |rel|
						match Files.RelativePath.from_str(rel) {
							Ok(p) => d.read_bytes!(p) ?? []
							Err(_) => []
						}
					if holds!(skill_file) and holds!(plugin_manifest) {
						core = read!(skill_file)
						var $refs = []
						for rel in skill_refs(Str.from_utf8_lossy(core)) {
							$refs = List.append($refs, { rel, bytes: read!("${skill_dir}/${rel}") })
						}
						Ok(skill_mark(core, $refs))
					} else {
						Err(Absent)
					}
				}
				_ => Err(Absent)
			}
		match in_checkout {
			Ok(mark) => { root: cwd, mark }
			Err(_) =>
				match io.files().open_dir!(dir) {
					Ok(d) if dir != "" => {
						holds! = |rel|
							match Files.RelativePath.from_str("${seeded_plugin}/${rel}") {
								Ok(p) =>
									match d.stat!(At(p)) {
										Ok(md) => md.kind == File
										Err(_) => Bool.False
									}
								Err(_) => Bool.False
							}
						read! = |rel|
							match Files.RelativePath.from_str("${seeded_plugin}/${rel}") {
								Ok(p) => d.read_bytes!(p) ?? []
								Err(_) => []
							}
						if holds!(skill_file) and holds!(plugin_manifest) {
							core = read!(skill_file)
							var $refs = []
							for rel in skill_refs(Str.from_utf8_lossy(core)) {
								$refs = List.append($refs, { rel, bytes: read!("${skill_dir}/${rel}") })
							}
							{ root: "${dir}/${seeded_plugin}", mark: skill_mark(core, $refs) }
						} else {
							{ root: "", mark: "" }
						}
					}
					_ => { root: "", mark: "" }
				}
		}
	}

	# the reference files a skill's core links, `references/<name>.md`,
	# each once, in the order the core first links them
	skill_refs : Str -> List(Str)
	skill_refs = |core|
		List.fold(
			List.drop_first(Str.split_on(core, "](references/"), 1),
			[],
			|acc, piece|
				match List.first(Str.split_on(piece, ")")) {
					Ok(file) if file != "" => {
						rel = "references/${file}"
						if (List.contains(acc, rel)) acc else List.append(acc, rel)
					}
					_ => acc
				},
		)

	# The mark of a skill: SHA-256 over its core and then each reference
	# file the core links, each after its path, as lowercase hexadecimal.
	# Any change to any of those files changes it, and two builds that carry
	# the same files share it, whatever version they report.
	skill_mark : List(U8), List({ rel : Str, bytes : List(U8) }) -> Str
	skill_mark = |core, refs| Digest.hex(Digest.digest(List.concat(core, List.join_map(refs, |r| List.concat(Str.to_utf8("\n${r.rel}\n"), r.bytes)))))

	# How a start began, which the panel's pill says once the terminal has
	# stopped: a program run, an agent the setting names and the PATH
	# lacks, or nothing run because the setting names no coach or could not
	# be read.
	Began : [Ran, NotInstalled, NotRun]

	began : Choice -> Began
	began = |c|
		match c {
			Run(_) => Ran
			Bare => Ran
			Missing(_) => NotInstalled
			Unknown(_) => NotRun
			Unread(_) => NotRun
		}

	# the folders beyond the stride folder the coach reads without asking:
	# the stride plugin it is handed and the window's captures, each when
	# there is one
	reads_of : Str, Str -> List(Str)
	reads_of = |root, captures| List.keep_if([root, captures], |p| p != "")

	# Starts the coach's terminal: reads which agent to run and whether it
	# resumes, finds it, writes its grant (granted!) and starts stride-term
	# with it (Term.start!), or says why nothing starts. The name is what
	# the chip calls what runs, `began` how the start began, and `told` the
	# line that says which agent runs (told_text) once the terminal has
	# started, "" when nothing started.
	start! : App.Io, Str, Str, Str, { agent : Try(Str, Str), resume : Try(Str, Str) }, Term.Size => { started : Try(Term.Session, Str), who : Str, began : Began, told : Str }
	start! = |io, dir, cwd, captures, settings, size| {
		known = Platform.system!(io)
		system = known.system
		c = choose(settings.agent, found!(io, system))
		plugin = plugin_root!(io, dir, cwd)
		match program(c, dir, plugin.root, plugin.mark, Bus.resume_on(settings.resume), system) {
			Ok(line) =>
				match granted!(io, dir, reads_of(plugin.root, captures), c, system) {
					Ok({}) => {
						started = Platform.noted(Term.start!(io, system, dir, size, line), known.note)
						{ started, who: name(c), began: began(c), told: if (started.is_ok()) told_text(c) else "" }
					}
					Err(why) => { started: Err(why), who: name(c), began: began(c), told: "" }
				}
			Err(why) => { started: Err(why), who: name(c), began: began(c), told: "" }
		}
	}

}

# The setting names the program, found or not; unset, Claude Code wins,
# then Codex, then Antigravity, then the shell with its note. A value the
# panel does not know, or a read that failed, starts nothing, whatever the
# PATH holds.
expect {
	all = { claude: Bool.True, codex: Bool.True, agy: Bool.True }
	none = { claude: Bool.False, codex: Bool.False, agy: Bool.False }
	only_codex = { ..none, codex: Bool.True }
	only_agy = { ..none, agy: Bool.True }
	Agent.choose(Ok("claude"), all) == Run(Claude) and Agent.choose(Ok("claude"), only_codex) == Missing(Claude)
		and Agent.choose(Ok("codex"), all) == Run(Codex) and Agent.choose(Ok("codex"), none) == Missing(Codex)
		and Agent.choose(Ok("agy"), all) == Run(Agy) and Agent.choose(Ok("agy"), only_codex) == Missing(Agy)
		and Agent.choose(Ok("shell"), all) == Run(Shell) and Agent.choose(Ok("shell"), none) == Run(Shell)
		and Agent.choose(Ok(""), all) == Run(Claude) and Agent.choose(Ok(""), { ..all, claude: Bool.False }) == Run(Codex) and Agent.choose(Ok(""), only_agy) == Run(Agy) and Agent.choose(Ok(""), none) == Bare
		and Agent.choose(Ok("gemini"), all) == Unknown("gemini") and Agent.choose(Ok("sh"), all) == Unknown("sh") and Agent.choose(Ok("antigravity"), all) == Unknown("antigravity")
		and Agent.choose(Err("database is locked"), all) == Unread("database is locked")
}

# a setting the panel does not know, or could not read, says so in the
# panel and runs nothing, on every system, and names every coach it runs
expect {
	List.all(Platform.systems, |s| Agent.program(Unread("database is locked"), "/h/.stride", "", "", Bool.True, s) == Err(Agent.unread_text("database is locked")) and Agent.program(Unknown("gemini"), "/h/.stride", "", "", Bool.True, s) == Err(Agent.unknown_text("gemini")))
		and Str.contains(Agent.unread_text("database is locked"), "database is locked") and Str.contains(Agent.unknown_text("gemini"), "`gemini`")
		and Str.contains(Agent.unknown_text("gemini"), "`stride config set coach_agent claude`, `codex`, `agy` or `shell`")
}

# the search's output names the agents it printed and no other
expect {
	none = { claude: Bool.False, codex: Bool.False, agy: Bool.False }
	Agent.found_of("claude\ncodex\nagy\n") == { claude: Bool.True, codex: Bool.True, agy: Bool.True } and Agent.found_of("codex\n") == { ..none, codex: Bool.True } and Agent.found_of("agy\n") == { ..none, agy: Bool.True }
		and Agent.found_of("") == none and Agent.found_of("claudex\nagyx\n") == none
}

# Claude Code starts in the coach's directory with the first prompt and,
# from a checkout, the plugin its root holds, and resumes with
# `--continue` and the plugin, retrying fresh when it refuses; Codex
# starts with the first prompt naming the skill's file and resumes with
# `resume --last`; Antigravity starts with `-i` and the first prompt and
# resumes with `--continue`; each told line is its resume with the update
# prompt where that agent takes a prompt; Claude Code's lines name its
# permission file by `--settings`; every line of each, fresh, resumed and
# told, ends by letting it write the athlete's directory, which holds the
# coach's: `--add-dir` for Codex and Antigravity, except Codex's resume,
# which sets its writable folders through `-c`, and Claude Code's settings
# file for Claude Code, whose lines carry no `--add-dir`; each runs through the system's line that
# says how to choose another when it fails (Platform.agent_line), and with
# resuming off none has a last or told line
expect {
	skill = "/src/stride/skills/stride/SKILL.md"
	settings = "/h/.stride/coach/.claude/stride-permissions.json"
	claude = { fresh: [Agent.first_prompt(skill), "--plugin-dir", "/src/stride", "--settings", settings], last: ["--continue", "--plugin-dir", "/src/stride", "--settings", settings], told: ["--continue", Agent.update_prompt(skill), "--plugin-dir", "/src/stride", "--settings", settings], retry: Bool.True, marker: ".started-claude", mark: "" }
	codex = { fresh: [Agent.first_prompt(skill), "--add-dir", "/h/.stride"], last: ["resume", "--last", "-c", "sandbox_workspace_write.writable_roots=['/h/.stride']"], told: ["resume", "--last", Agent.update_prompt(skill), "-c", "sandbox_workspace_write.writable_roots=['/h/.stride']"], retry: Bool.False, marker: ".started-codex", mark: "" }
	agy = { fresh: ["-i", Agent.first_prompt(skill), "--add-dir", "/h/.stride"], last: ["--continue", "--add-dir", "/h/.stride"], told: ["--continue", "-i", Agent.update_prompt(skill), "--add-dir", "/h/.stride"], retry: Bool.False, marker: ".started-agy", mark: "" }
	List.all(
		Platform.systems,
		|s| Agent.program(Run(Claude), "/h/.stride", "/src/stride", "", Bool.True, s) == Ok(Platform.agent_line(s, "/h/.stride/coach", "claude code", "claude", claude))
			and Agent.program(Run(Codex), "/h/.stride", "/src/stride", "", Bool.True, s) == Ok(Platform.agent_line(s, "/h/.stride/coach", "codex", "codex", codex))
			and Agent.program(Run(Agy), "/h/.stride", "/src/stride", "", Bool.True, s) == Ok(Platform.agent_line(s, "/h/.stride/coach", "antigravity", "agy", agy))
			and Agent.program(Run(Claude), "/h/.stride", "", "", Bool.True, s) == Ok(Platform.agent_line(s, "/h/.stride/coach", "claude code", "claude", { fresh: [Agent.first_prompt(""), "--settings", settings], last: ["--continue", "--settings", settings], told: ["--continue", Agent.update_prompt(""), "--settings", settings], retry: Bool.True, marker: ".started-claude", mark: "" }))
			and Agent.program(Run(Codex), "/h/.stride", "/src/stride", "", Bool.False, s) == Ok(Platform.agent_line(s, "/h/.stride/coach", "codex", "codex", { ..codex, last: [], told: [] }))
			and Agent.program(Run(Agy), "/h/.stride", "/src/stride", "", Bool.False, s) == Ok(Platform.agent_line(s, "/h/.stride/coach", "antigravity", "agy", { ..agy, last: [], told: [] }))
			and Agent.program(Run(Claude), "/h/.stride", "/src/stride", "", Bool.False, s) == Ok(Platform.agent_line(s, "/h/.stride/coach", "claude code", "claude", { ..claude, last: [], told: [] })),
	)
}

# the stride folder reaches Codex's and Antigravity's fresh, resumed and
# told lines as one argument, a space in it included: after `--add-dir`,
# or in Codex's
# resume as the one entry of its writable folders, a TOML literal string
# that keeps Windows' backslashes and, in the multi-line form, a single
# quote; on Windows each is one PowerShell literal
expect {
	dir = "C:\\Users\\A B\\.stride"
	grant = ["--add-dir", dir]
	List.all(
		[Agy],
		|k| {
			st = Agent.start_of(k, dir, "", "", Bool.True)
			List.take_last(st.fresh, 2) == grant and List.take_last(st.last, 2) == grant and List.take_last(st.told, 2) == grant
		},
	)
		and !(List.any(List.join([(Agent.start_of(Claude, dir, "", "", Bool.True)).fresh, (Agent.start_of(Claude, dir, "", "", Bool.True)).last, (Agent.start_of(Claude, dir, "", "", Bool.True)).told]), |a| a == "--add-dir"))
		and List.take_last(Agent.start_of(Codex, dir, "", "", Bool.True).fresh, 2) == grant
		and List.take_last(Agent.start_of(Codex, dir, "", "", Bool.True).last, 2) == ["-c", "sandbox_workspace_write.writable_roots=['C:\\Users\\A B\\.stride']"]
		and Agent.codex_roots("C:\\Users\\O'Neil\\.stride") == "sandbox_workspace_write.writable_roots=['''C:\\Users\\O'Neil\\.stride''']"
		and Str.contains(Platform.windows_run("${dir}/coach", "codex", "codex", Agent.start_of(Codex, dir, "", "", Bool.True)), "$fresh=@('You are my training coach") and Str.contains(Platform.windows_run("${dir}/coach", "codex", "codex", Agent.start_of(Codex, dir, "", "", Bool.True)), ",'--add-dir','C:\\Users\\A B\\.stride');")
		and Str.contains(Platform.windows_run("${dir}/coach", "codex", "codex", Agent.start_of(Codex, dir, "", "", Bool.True)), ",'-c','sandbox_workspace_write.writable_roots=[''C:\\Users\\A B\\.stride'']');")
}

# a package's plugin, seeded under the athlete's directory, is handed to
# Claude Code by `--plugin-dir` and named in every agent's first prompt,
# and both lie inside the stride folder; Claude Code's line ends with the
# settings file that grants it
expect {
	dir = "/h/.stride"
	root = "${dir}/${Agent.seeded_plugin}"
	skill = "${root}/skills/stride/SKILL.md"
	claude = Agent.start_of(Claude, dir, root, "", Bool.True)
	List.all([Claude, Codex, Agy], |k| List.any(Agent.start_of(k, dir, root, "", Bool.True).fresh, |a| Str.contains(a, "instructions are in ${skill}.")))
		and List.contains(claude.fresh, root) and List.contains(claude.last, root)
		and Str.starts_with(root, "${dir}/") and List.take_last(claude.fresh, 2) == ["--settings", "${dir}/coach/.claude/stride-permissions.json"]
		and Agent.seeded_plugin == "plugin"
}

# a resume after an update sends exactly one message, the update prompt,
# where each agent takes a prompt on a resume, naming the skill's file,
# asking for no command and one short line, and no first prompt; the mark
# reaches the start unchanged; with resuming off there is no told line
expect {
	root = "/src/stride"
	skill = "${root}/skills/stride/SKILL.md"
	u = Agent.update_prompt(skill)
	told = |k| (Agent.start_of(k, "/h/.stride", root, "abc", Bool.True)).told
	List.all(
		[Claude, Codex, Agy],
		|k| {
			st = Agent.start_of(k, "/h/.stride", root, "abc", Bool.True)
			List.len(List.keep_if(st.told, |a| a == u)) == 1 and st.mark == "abc" and !(List.any(st.told, |a| Str.contains(a, "training coach")))
		},
	)
		and List.take_first(told(Claude), 2) == ["--continue", u] and List.take_first(told(Codex), 3) == ["resume", "--last", u] and List.take_first(told(Agy), 3) == ["--continue", "-i", u]
		and Str.contains(u, "in ${skill},") and Str.contains(u, "Run no command now") and Str.contains(u, "one short line")
		and !(Str.contains(Agent.update_prompt(""), "SKILL.md"))
		and (Agent.start_of(Codex, "/h/.stride", root, "abc", Bool.False)).told == []
}

# a skill's core links each reference file once, in order, and its mark
# moves with any byte of the core or of a reference
expect {
	core = Str.to_utf8("see [a](references/a.md), [b](references/b.md) and [a](references/a.md) again")
	refs = [{ rel: "references/a.md", bytes: [1] }, { rel: "references/b.md", bytes: [2] }]
	Agent.skill_refs(Str.from_utf8_lossy(core)) == ["references/a.md", "references/b.md"]
		and Agent.skill_refs("no links") == []
		and Agent.skill_mark(core, refs) == Agent.skill_mark(core, refs)
		and Agent.skill_mark(core, refs) != Agent.skill_mark(core, [{ rel: "references/a.md", bytes: [1] }, { rel: "references/b.md", bytes: [3] }])
		and Agent.skill_mark(core, refs) != Agent.skill_mark(List.append(core, 32), refs)
		and List.len(Str.to_utf8(Agent.skill_mark(core, refs))) == 64
}

# the first prompt asks for doctor and summary and names the skill's file
# when there is one; a resumed line carries no prompt at all, only the
# agent's resume flags and the grants, so a reopened conversation waits
# for the athlete
expect {
	p = Agent.first_prompt("/src/stride/skills/stride/SKILL.md")
	quiet = |args| !(List.any(args, |a| Str.contains(a, "training coach") or Str.contains(a, "stride doctor") or Str.contains(a, "SKILL.md") or a == "-i"))
	Str.contains(p, "`stride doctor --json`") and Str.contains(p, "`stride summary --json`") and Str.contains(p, "in /src/stride/skills/stride/SKILL.md.")
		and !(Str.contains(Agent.first_prompt(""), "SKILL.md"))
		and List.all([Claude, Codex, Agy], |k| quiet(Agent.start_of(k, "/h/.stride", "/src/stride", "", Bool.True).last) and quiet(Agent.start_of(k, "/h/.stride", "", "", Bool.True).last))
}

# the shell runs bare when chosen, with the install note when no agent was
# found, and an agent named but missing starts nothing and says how to
# install it on the window's system or choose one of the two others
expect {
	List.all(
		Platform.systems,
		|s| Agent.program(Run(Shell), "/h/.stride", "/src/stride", "", Bool.True, s) == Ok(Platform.shell_line(s)) and Agent.program(Bare, "/h/.stride", "", "", Bool.True, s) == Ok(Platform.bare_line(s, Agent.none_note(s)))
			and List.all(Agent.agents, |k| Agent.program(Missing(k), "/h/.stride", "", "", Bool.True, s) == Err(Agent.missing_text(k, s)) and Str.contains(Agent.missing_text(k, s), "`${Agent.install(k, s)}`"))
			and Str.contains(Agent.none_note(s), Agent.install(Agy, s)) and Str.contains(Agent.none_note(s), "coach_agent shell")
			and Str.contains(Agent.missing_text(Codex, s), "npm install -g @openai/codex") and Str.contains(Agent.missing_text(Codex, s), "`stride config set coach_agent claude`, `agy` or `shell`")
			and Str.contains(Agent.missing_text(Claude, s), "npm install -g @anthropic-ai/claude-code") and Str.contains(Agent.missing_text(Claude, s), "`stride config set coach_agent codex`, `agy` or `shell`")
			and Str.contains(Agent.missing_text(Agy, s), "The coach is set to Antigravity (coach_agent agy)") and Str.contains(Agent.missing_text(Agy, s), "`stride config set coach_agent claude`, `codex` or `shell`"),
	)
}

# the chip names what runs
expect Agent.name(Run(Claude)) == "claude code" and Agent.name(Run(Codex)) == "codex" and Agent.name(Run(Agy)) == "antigravity" and Agent.name(Run(Shell)) == "shell" and Agent.name(Bare) == "shell" and Agent.name(Missing(Codex)) == "codex" and Agent.name(Missing(Agy)) == "antigravity" and Agent.name(Unread("x")) == "coach"

# PowerShell prints its search's names with CRLF line ends, which read the
# same
expect Agent.found_of("claude\r\ncodex\r\nagy\r\n") == { claude: Bool.True, codex: Bool.True, agy: Bool.True } and Agent.found_of("codex\r\n") == { claude: Bool.False, codex: Bool.True, agy: Bool.False }

# an agent the PATH lacks is not installed, a setting that names no coach
# or could not be read runs nothing, and every other choice runs a program
expect Agent.began(Run(Codex)) == Ran and Agent.began(Run(Shell)) == Ran and Agent.began(Bare) == Ran
	and Agent.began(Missing(Claude)) == NotInstalled and Agent.began(Unknown("gemini")) == NotRun and Agent.began(Unread("x")) == NotRun

# On every system Claude Code allows stride by each shell tool and each name
# the system calls it by (Platform.claude_shells, Platform.stride_names),
# and asks before `auth`, `setup` and a write or removal of each Strava
# credential by every one of them, alone and behind `--json` or `--human`;
# no person's setting is asked, and no rule holds a quote or a backslash
expect {
	words = 2 + (2 * List.len(ConfigKeys.credential_keys))
	clean = |r| !(Str.contains(r, "\"")) and !(Str.contains(r, "\\"))
	List.all(
		Platform.systems,
		|s| {
			r = Agent.claude_rules(s)
			heads = List.join(List.map(Platform.claude_shells(s), |t| List.map(Platform.stride_names(s), |n| "${t}(${n}")))
			r.allow == List.map(heads, |h| "${h} *)")
				and List.len(r.ask) == List.len(heads) * 3 * words
				and List.all(heads, |h| List.all(["auth *)", "setup *)", "--json setup *)", "--human auth *)", "config set strava_client_secret *)", "config unset strava_refresh_token *)", "--json config set strava_client_id *)", "--human config unset strava_expires_at *)"], |w| List.contains(r.ask, "${h} ${w}")))
				and !(List.any(r.ask, |x| Str.contains(x, " units ") or Str.contains(x, " hr_z") or Str.contains(x, " week ") or Str.contains(x, " rate ")))
				and List.all(List.concat(r.allow, r.ask), clean)
		},
	)
}

# Where stride has one name and Claude Code one shell, the settings file is
# its Bash allow, a read rule for each folder it is handed, the asks in
# order and its sandbox's write access to the stride folder, and nothing
# else; on Windows, which has no sandbox, a folder is matched in its POSIX
# form and no sandbox setting is written
expect {
	plain = List.keep_if(Platform.systems, |s| Platform.stride_names(s) == ["stride"] and Platform.claude_shells(s) == ["Bash"])
	!(List.is_empty(plain))
		and List.all(
			plain,
			|s| {
				f = Agent.claude_settings(s, "/h/.stride", ["/src/stride", "/w/captures"])
				Str.starts_with(f, "{\n  \"permissions\": {\n    \"allow\": [\n      \"Bash(stride *)\",\n      \"Read(//src/stride/**)\",\n      \"Read(//w/captures/**)\"\n    ],\n    \"ask\": [\n      \"Bash(stride auth *)\",\n      \"Bash(stride setup *)\",\n      \"Bash(stride config set strava_client_id *)\",\n")
					and Str.ends_with(f, ",\n      \"Bash(stride --human config unset strava_expires_at *)\"\n    ]\n  },\n  \"sandbox\": {\n    \"filesystem\": {\n      \"allowWrite\": [\n        \"/h/.stride\"\n      ]\n    }\n  }\n}\n")
			},
		)
		and !(List.is_empty(List.drop_if(Platform.systems, Platform.claude_sandboxed)))
		and List.all(
			List.drop_if(Platform.systems, Platform.claude_sandboxed),
			|s| {
				w = Agent.claude_settings(s, "C:\\Users\\A B\\.stride", ["C:\\Users\\A B\\.stride\\plugin"])
				Str.contains(w, "\"Read(//c/Users/A B/.stride/plugin/**)\"") and !(Str.contains(w, "sandbox")) and !(Str.contains(w, "\\")) and Str.ends_with(w, "\n    ]\n  }\n}\n")
			},
		)
		and List.all(plain, |s| Str.contains(Agent.claude_settings(s, "/h/a\"b", []), "\"/h/a\\\"b\""))
}

# Codex allows stride by every name the system calls it by, and prompts
# before `auth`, `setup` and a write or removal of each Strava credential,
# alone and behind a lead flag; where stride has one name the file is
# exactly that
expect {
	creds = Str.join_with(List.map(ConfigKeys.credential_keys, |k| "\"${k}\""), ", ")
	why = "    justification = \"It writes the Strava credentials every later sync uses\",\n)\n"
	plain = "# Stride's window writes this file at every start of Codex in its coach\n# panel, so an edit here is replaced at the next one.\nprefix_rule(\n    pattern = [\"stride\"],\n    decision = \"allow\",\n    justification = \"Stride's own command, which the coach panel runs without asking\",\n)\nprefix_rule(\n    pattern = [\"stride\", [\"auth\", \"setup\"]],\n    decision = \"prompt\",\n${why}prefix_rule(\n    pattern = [\"stride\", [\"--json\", \"--human\"], [\"auth\", \"setup\"]],\n    decision = \"prompt\",\n${why}prefix_rule(\n    pattern = [\"stride\", \"config\", [\"set\", \"unset\"], [${creds}]],\n    decision = \"prompt\",\n${why}prefix_rule(\n    pattern = [\"stride\", [\"--json\", \"--human\"], \"config\", [\"set\", \"unset\"], [${creds}]],\n    decision = \"prompt\",\n${why}"
	List.all(
		Platform.systems,
		|s| {
			names = Platform.stride_names(s)
			head = if (List.len(names) == 1) "\"stride\"" else "[${Str.join_with(List.map(names, |n| "\"${n}\""), ", ")}]"
			Str.replace_each(plain, "[\"stride\"", "[${head}") == Agent.codex_rules(s)
		},
	)
}

# Claude Code's and Codex's grants are written in the coach folder, the one
# Claude Code's `--settings` names; Antigravity and the shell take none
expect List.all(
	Platform.systems,
	|s| Agent.grant(Claude, s, "/h/.stride", ["/w/captures"]) == Write({ path: "coach/.claude/stride-permissions.json", contents: Agent.claude_settings(s, "/h/.stride", ["/w/captures"]) })
		and Agent.grant(Codex, s, "/h/.stride", []) == Write({ path: "coach/.codex/rules/stride.rules", contents: Agent.codex_rules(s) })
		and Agent.grant(Agy, s, "/h/.stride", []) == NoGrant and Agent.grant(Shell, s, "/h/.stride", []) == NoGrant,
)
	and List.contains(Agent.start_of(Claude, "/h/.stride", "", "", Bool.True).fresh, "${Agent.workdir("/h/.stride")}/.claude/stride-permissions.json")
	and Str.contains(Agent.grant_text("/h/.stride", "coach/.codex/rules/stride.rules"), "/h/.stride/coach/.codex/rules/stride.rules")

# any agent the search found offers an unset panel, and none does not; the
# first-open line names the agent that runs and the athlete's own account
# in one short sentence, and the shell or a start that runs nothing says
# nothing
expect {
	none = { claude: Bool.False, codex: Bool.False, agy: Bool.False }
	!(Agent.any(none)) and Agent.any({ ..none, claude: Bool.True }) and Agent.any({ ..none, codex: Bool.True }) and Agent.any({ ..none, agy: Bool.True })
		and Agent.any(Agent.found_of("agy\n")) and !(Agent.any(Agent.found_of("")))
		and Agent.told_text(Run(Claude)) == "Claude Code runs here on your own account." and Agent.told_text(Run(Codex)) == "Codex runs here on your own account." and Agent.told_text(Run(Agy)) == "Antigravity runs here on your own account."
		and Agent.told_text(Run(Shell)) == "" and Agent.told_text(Bare) == "" and Agent.told_text(Missing(Claude)) == "" and Agent.told_text(Unread("x")) == ""
}

# the coach reads without asking the plugin it is handed and the window's
# captures, each when there is one
expect Agent.reads_of("/src/stride", "/w/captures") == ["/src/stride", "/w/captures"] and Agent.reads_of("", "/w/captures") == ["/w/captures"] and Agent.reads_of("", "") == []
