import rr.App
import rr.Cmd
import core.Bus
import core.Platform as Shared

Platform :: [].{
	# ── the window's operating systems ─────────────────────────────────────
	# Every way the window behaves differently on macOS, Linux and Windows is
	# here, the way Theme holds every colour, and no other window module
	# names a system (tools/platform-check.sh): which system the window runs
	# on, where its random bytes come from, how it searches the PATH, waits
	# for a file to go and names its programs, how the coach's agent and
	# shell start and which commands its grants name, which keyboard's
	# paste chord it reads, and how it asks a zone's offset. The other
	# modules hold a System and pass it here.
	#
	# roc-ray names no operating system, so the window asks `uname -s`
	# through its `sh` grant: macOS answers Darwin; Git for Windows' sh
	# answers MINGW, MSYS or CYGWIN, and busybox-w32's Windows_NT; and a
	# Windows with no sh on its PATH has no `sh` to run. Only that last, a
	# command not found, is taken for Windows without an answer. A `sh` that
	# ran and failed, or did not answer in time, is a macOS or linux one under
	# load, so the window keeps their path and carries why in `note`, which a
	# start that fails names.
	System : [Mac, Posix, Windows]

	# every system, for a check that holds on each
	systems : List(System)
	systems = [Mac, Posix, Windows]

	Uname : [Answered(Str), NoShell, Failed(Str)]

	system_of : Uname -> { system : System, note : Str }
	system_of = |uname|
		match uname {
			NoShell => { system: Windows, note: "" }
			Failed(why) => { system: Posix, note: why }
			Answered(out) => {
				name = Str.trim(out)
				windows = name == "Windows_NT" or Str.starts_with(name, "MINGW") or Str.starts_with(name, "MSYS") or Str.starts_with(name, "CYGWIN")
				{ system: if (name == "Darwin") Mac else if (windows) Windows else Posix, note: "" }
			}
		}

	system! : App.Io => { system : System, note : Str }
	system! = |io|
		system_of(
			match io.commands().run_utf8!({ program: "sh", args: ["-c", "uname -s"], timeout_ms: 5000 }) {
				Ok(o) if o.status == Exited(0) => Answered(o.stdout)
				Ok(_) => Failed("`uname -s` through sh ended with an error")
				Err(CommandNotFound) => NoShell
				Err(Timeout(_)) => Failed("`uname -s` through sh did not answer within 5 seconds")
				Err(_) => Failed("`uname -s` through sh could not be run")
			},
		)

	# a start's failure with why the window could not tell its system, when
	# it could not
	noted : Try(a, Str), Str -> Try(a, Str)
	noted = |result, note|
		match result {
			Err(why) if note != "" => Err("${why} (the window took this for macOS or linux because ${note})")
			other => other
		}

	# Whether the system's keyboard is the Command one: Command, not Control,
	# holds the paste chord, and Option composes text rather than sending the
	# meta prefix.
	command_keys : System -> Bool
	command_keys = |system| system == Mac

	# The format a recording is written in, named by its file's extension:
	# WebM on every system. tools/viz-keys-windows.ps1 holds the window on
	# Windows to it: V starts a WebM recording, the window keeps running and
	# the file is written.
	recording_ext : System -> Str
	recording_ext = |_| "webm"

	# ── programs and scripts ─────────────────────────────────────────────

	# The programs the window runs for what its system offers, which its
	# Command grants name: `sh` on macOS and linux, and PowerShell on
	# Windows, which has no sh of its own. roc-ray names no operating system
	# to grant by, so both are declared on every system.
	programs : List(Str)
	programs = ["sh", powershell]

	# PowerShell, by the name the window's grant gives it (core.Platform).
	powershell : Str
	powershell = Shared.powershell

	# PowerShell with a script. Data reaches a script through the
	# environment, never as script text, and no script holds a double quote,
	# so Windows passes each one to PowerShell as one argument with nothing to
	# unquote.
	ps : Str -> { program : Str, args : List(Str) }
	ps = |script| { program: powershell, args: ["-NoProfile", "-NonInteractive", "-Command", script] }

	# How long a PowerShell script may take: Windows starts PowerShell in
	# seconds, more on a first run.
	windows_ms : U64
	windows_ms = 30000

	# How long a `sh` script may take beyond its own wait.
	sh_ms : U64
	sh_ms = 5000

	# what a PowerShell script printed when it ran and exited 0, and Failed
	# otherwise
	ps_out! : App.Io, Str => Try(Str, [Failed])
	ps_out! = |io, script| {
		p = ps(script)
		match io.commands().run_utf8!({ program: p.program, args: p.args, timeout_ms: windows_ms }) {
			Ok(o) if o.status == Exited(0) => Ok(o.stdout)
			_ => Err(Failed)
		}
	}

	# ── random bytes ─────────────────────────────────────────────────────

	random_script : Str
	random_script = "$b=New-Object byte[] 16;[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b);-join($b|ForEach-Object{$_.ToString('x2')})"

	# where a system's random bytes come from, as a failure names it
	random_source : System -> Str
	random_source = |system| if (system == Windows) "Windows' random number generator" else "/dev/urandom"

	# 16 random bytes from the operating system, as the text its source
	# printed: od's spaced hexadecimal on macOS and linux, PowerShell's line
	# on Windows
	random_text! : App.Io, System => Try(Str, [Failed])
	random_text! = |io, system|
		match system {
			Windows => ps_out!(io, random_script)
			_ =>
				match io.commands().run_utf8!({ program: "sh", args: ["-c", "od -An -tx1 -N16 /dev/urandom"], timeout_ms: sh_ms }) {
					Ok(o) if o.status == Exited(0) => Ok(o.stdout)
					_ => Err(Failed)
				}
		}

	# ── the coach terminal's helper ──────────────────────────────────────

	path_script : Str
	path_script = "command -v stride-term >/dev/null 2>&1 && echo stride-term; true"

	# `command -v`'s question on Windows, for a program Windows can start
	path_windows_script : Str
	path_windows_script = "if(Get-Command -Name stride-term -CommandType Application -ErrorAction SilentlyContinue){'stride-term'}"

	# what the search for stride-term on the window's PATH printed; a search
	# that cannot run prints nothing
	helper_search! : App.Io, System => Str
	helper_search! = |io, system|
		match system {
			Windows => ps_out!(io, path_windows_script) ?? ""
			_ =>
				match io.commands().run_utf8!({ program: "sh", args: ["-c", path_script], timeout_ms: sh_ms }) {
					Ok(o) if o.status == Exited(0) => o.stdout
					_ => ""
				}
		}

	# the file a build leaves for a program: an .exe on Windows
	program_file : System, Str -> Str
	program_file = |system, path| if (system == Windows) "${path}.exe" else path

	# Waits until the file at a path is gone, for `wait_ms` at most, polling
	# every 100 ms. The path reaches the script as its $1 on macOS and linux
	# and through `path_env` on Windows.
	wait_script : U64 -> Str
	wait_script = |wait_ms| "i=0; while [ -e \"$1\" ]; do [ \"$i\" -lt ${U64.to_str(wait_ms // 100)} ] || exit 1; sleep 0.1; i=$((i + 1)); done"

	wait_windows_script : U64 -> Str
	wait_windows_script = |wait_ms| "$i=0;while(Test-Path -LiteralPath $env:${path_env}){if($i -ge ${U64.to_str(wait_ms // 100)}){exit 1};Start-Sleep -Milliseconds 100;$i++};exit 0"

	path_env : Str
	path_env = "STRIDE_TERM_SESSION_PATH"

	# whether the file at `path` was gone within `wait_ms`
	gone! : App.Io, System, Str, U64 => Bool
	gone! = |io, system, path, wait_ms| {
		out = match system {
			Windows => {
				p = ps(wait_windows_script(wait_ms))
				io.commands().run_utf8!({ program: p.program, args: p.args, envs: [{ name: path_env, value: path }], timeout_ms: wait_ms + windows_ms })
			}
			_ => io.commands().run_utf8!({ program: "sh", args: ["-c", wait_script(wait_ms), "sh", path], timeout_ms: wait_ms + sh_ms })
		}
		match out {
			Ok(o) => o.status == Exited(0)
			Err(_) => Bool.False
		}
	}

	# how the athlete ends every stride-term by hand
	stop_command : System -> Str
	stop_command = |system| if (system == Windows) "Stop-Process -Name stride-term" else "pkill -f stride-term"

	# ── the coach's agent ────────────────────────────────────────────────

	find_script : Str
	find_script = "for a in claude codex agy; do command -v \"$a\" >/dev/null 2>&1 && echo \"$a\"; done; true"

	# On Windows the search is PowerShell's, for programs Windows can start:
	# an .exe, or the .cmd an npm install leaves, and never a .ps1, which
	# PowerShell's execution policy may refuse to run.
	find_windows_script : Str
	find_windows_script = "foreach($a in 'claude','codex','agy'){if(Get-Command -Name $a -CommandType Application -ErrorAction SilentlyContinue){$a}}"

	# what the search for the agents on the window's PATH printed, one name
	# per line; a search that cannot run prints nothing
	agent_search! : App.Io, System => Str
	agent_search! = |io, system|
		match system {
			Windows => ps_out!(io, find_windows_script) ?? ""
			_ =>
				match io.commands().run_utf8!({ program: "sh", args: ["-c", find_script], timeout_ms: sh_ms }) {
					Ok(o) if o.status == Exited(0) => o.stdout
					_ => ""
				}
		}

	# The command that installs Antigravity's CLI, `agy`, as its getting
	# started page gives it for each system: a shell script on macOS and
	# linux, which puts `agy` in ~/.local/bin, and a PowerShell script on
	# Windows, which puts it under %LOCALAPPDATA%\agy\bin.
	agy_install : System -> Str
	agy_install = |system| if (system == Windows) "irm https://antigravity.google/cli/install.ps1 | iex" else "curl -fsSL https://antigravity.google/cli/install.sh | bash"

	# The names a command line calls stride by: `stride`, and on Windows,
	# where the installed program is an .exe, `stride.exe` too. An agent's
	# rule matches the program's name as the command line writes it, so the
	# coach's grants name each (Agent.claude_settings, Agent.codex_rules).
	stride_names : System -> List(Str)
	stride_names = |system| if (system == Windows) ["stride", "stride.exe"] else ["stride"]

	# A folder as Claude Code's settings match it: the path as it is on
	# macOS and linux, and on Windows the POSIX form Claude Code turns a
	# path into before it matches (`C:\Users\a` is `/c/Users/a`).
	claude_path : System, Str -> Str
	claude_path = |system, p|
		if system == Windows {
			slashed = Str.replace_each(p, "\\", "/")
			match Str.to_utf8(slashed) {
				[d, ':', .. as rest] if (d >= 'A' and d <= 'Z') or (d >= 'a' and d <= 'z') => Str.concat("/", Str.from_utf8_lossy(List.concat([if (d <= 'Z') d + 32 else d], rest)))
				_ => slashed
			}
		} else {
			p
		}

	# Whether Claude Code's sandbox runs on the system: on macOS and linux;
	# native Windows has none, so a sandbox setting means nothing there.
	claude_sandboxed : System -> Bool
	claude_sandboxed = |system| system != Windows

	# The tools Claude Code runs a command line through, as its permission
	# rules name them: Bash on every system, and on Windows its PowerShell
	# tool too, which it turns on by default there and runs commands through
	# when Git Bash is absent. Elsewhere the PowerShell tool is off unless
	# the athlete opts in, so no rule names it.
	claude_shells : System -> List(Str)
	claude_shells = |system| if (system == Windows) ["Bash", "PowerShell"] else ["Bash"]

	# How an agent starts in the coach's directory: `fresh` is the command
	# line that begins a new conversation, and `last` the one that picks up
	# the directory's last conversation, or none when the panel is not to
	# resume. `marker`, a file in the directory, says an agent started there
	# before and holds the mark of the skill the conversation last read;
	# `mark` is the mark of the skill the window hands the coach now and
	# `skill` that skill's file, both "" when it hands none. Until the
	# marker exists the agent starts fresh, as an agent with no earlier
	# conversation must, and the marker takes `mark`; once it exists the
	# agent resumes by `last` and the marker is left as it is. Nothing is
	# ever sent to a resumed conversation: the agent runs with the skill,
	# the mark and the marker's path in core Bus.coach_skill_var and its
	# neighbours, and the stride commands it runs say the instructions
	# changed while the marker holds another mark (cli
	# Output.coach_notice!). A fresh start that ends with a code other than
	# 0 within `resume_window_s` failed to start and read nothing, so the
	# marker it created is removed. `retry` is for an agent that refuses to
	# resume when it finds no conversation, rather than starting a new one
	# itself: a resume it ends with a code other than 0 within
	# `resume_window_s` of starting is followed by a fresh start, and the
	# terminal says why.
	Start : { fresh : List(Str), last : List(Str), retry : Bool, marker : Str, mark : Str, skill : Str }

	# How long after its start an agent that ends with an error is taken for
	# one that never started: a resume refused for want of a conversation,
	# or a fresh start that failed. An agent refuses within seconds of
	# starting, before it reads any input; one that ends with an error later
	# ended a conversation, and its error stays on the terminal.
	resume_window_s : U64
	resume_window_s = 15

	# Runs an agent in its directory. The arguments are that directory, the
	# agent's name, its Start's marker, 1 when it retries, the count of its
	# fresh arguments, its command, its mark and its skill, then the fresh
	# arguments and the last ones. `go` runs the command with one of the two
	# lists; which one, and what the marker holds after, is Start's rule.
	# When the agent ends with a code other than 0, the terminal says how to
	# choose another, under whatever the agent printed.
	run_script : Str
	run_script = "mkdir -p \"$1\" && cd \"$1\" || exit 1\nn=$2 m=$3 r=$4 k=$5 c=$6 f=$7\n${Bus.coach_skill_var}=$8 ${Bus.coach_mark_var}=$7 ${Bus.coach_marker_var}=\"$1/$3\"\nexport ${Bus.coach_skill_var} ${Bus.coach_mark_var} ${Bus.coach_marker_var}\nshift 8\ngo() {\n\tw=$1\n\tshift\n\ti=0\n\tfor a do\n\t\tshift\n\t\tcase $w in fresh) [ \"$i\" -lt \"$k\" ] ;; *) [ \"$i\" -ge \"$k\" ] ;; esac && set -- \"$@\" \"$a\"\n\t\ti=$((i + 1))\n\tdone\n\t\"$c\" \"$@\"\n}\nif [ $(($# - k)) -gt 0 ] && [ -e \"$m\" ]; then\n\tt=$(date +%s)\n\tgo last \"$@\"\n\ts=$?\n\tif [ \"$s\" -ne 0 ] && [ \"$r\" = 1 ] && [ $(($(date +%s) - t)) -lt ${U64.to_str(resume_window_s)} ]; then\n\t\twas=$(cat \"$m\")\n\t\tprintf '\\n%s ${retry_text}\\n\\n' \"$n\" \"$s\"\n\t\tprintf '%s' \"$f\" >\"$m\"\n\t\trm -f \"$m${Bus.notice_suffix}\"\n\t\tt=$(date +%s)\n\t\tgo fresh \"$@\"\n\t\ts=$?\n\t\t[ \"$s\" -eq 0 ] || [ $(($(date +%s) - t)) -ge ${U64.to_str(resume_window_s)} ] || printf '%s' \"$was\" >\"$m\"\n\tfi\nelse\n\tprintf '%s' \"$f\" >\"$m\"\n\trm -f \"$m${Bus.notice_suffix}\"\n\tt=$(date +%s)\n\tgo fresh \"$@\"\n\ts=$?\n\t[ \"$s\" -eq 0 ] || [ $(($(date +%s) - t)) -ge ${U64.to_str(resume_window_s)} ] || rm -f \"$m\"\nfi\n[ \"$s\" -eq 0 ] || printf '\\n%s ended with code %s. Run it in a terminal to see why, or choose another coach with `stride config set coach_agent claude`, `codex`, `agy` or `shell` and reopen Stride.\\n' \"$n\" \"$s\"\nexit \"$s\""

	# what the terminal says after the agent's name when a refused resume
	# starts a new conversation, its code where the `%s` is
	retry_text : Str
	retry_text = "could not resume a conversation here (it ended with code %s), so a new one starts."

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
	# finds by that name with its fresh or last arguments and the coach's
	# variables (core Bus.coach_skill_var and its neighbours), keep the
	# marker by Start's rule as run_script does, start it fresh after a
	# refused resume, and when it ends with a code other than 0, say how to
	# choose another under whatever it printed. An npm install leaves the
	# agent as a .cmd shim,
	# and Windows runs a .cmd through cmd.exe, which reads the arguments
	# again and acts on & | < > ^ % and ! in them, as a checkout path may
	# hold. So the script reads the shim for the JavaScript file it starts
	# and runs node on that file with the arguments itself; a batch file it
	# cannot read that way runs only when no argument holds one of those
	# characters, and otherwise it says why. The marker is read and written
	# by its full path, since .NET's working directory is not PowerShell's
	# location.
	windows_run : Str, Str, Str, Start -> Str
	windows_run = |d, n, cmd, start| {
		listed = |args| Str.join_with(List.map(args, ps_quote), ",")
		retry = if (start.retry) "$true" else "$false"
		said = Str.replace_each(retry_text, "%s", "'+$s+'")
		w = U64.to_str(resume_window_s)
		pending = "Remove-Item -LiteralPath ($path+${ps_quote(Bus.notice_suffix)}) -Force -ErrorAction SilentlyContinue"
		"$d=${ps_quote(d)};$n=${ps_quote(n)};$mark=${ps_quote(start.marker)};$f=${ps_quote(start.mark)};$sk=${ps_quote(start.skill)};$retry=${retry};$fresh=@(${listed(start.fresh)});$last=@(${listed(start.last)});[IO.Directory]::CreateDirectory($d)|Out-Null;Set-Location -LiteralPath $d;$c=Get-Command -Name ${ps_quote(cmd)} -CommandType Application -ErrorAction Stop|Select-Object -First 1;$path=(Join-Path $d $mark);$env:${Bus.coach_skill_var}=$sk;$env:${Bus.coach_mark_var}=$f;$env:${Bus.coach_marker_var}=$path;$a=$fresh;$t=$null;$u=$null;$v=$null;$was='';if($last.Count -gt 0 -and (Test-Path -LiteralPath $path)){$was=[IO.File]::ReadAllText($path);$a=$last;$t=[DateTime]::UtcNow}else{[IO.File]::WriteAllText($path,$f);${pending};$u=[DateTime]::UtcNow};while($true){$p=$c.Source;${shim_script}& $p @a;$s=$LASTEXITCODE;if($s -ne 0 -and $null -ne $t -and $retry -and ([DateTime]::UtcNow-$t).TotalSeconds -lt ${w}){Write-Host '';Write-Host ($n+' ${said}');Write-Host '';[IO.File]::WriteAllText($path,$f);${pending};$a=$fresh;$t=$null;$v=[DateTime]::UtcNow}else{break}};if($s -ne 0 -and $null -ne $v -and ([DateTime]::UtcNow-$v).TotalSeconds -lt ${w}){[IO.File]::WriteAllText($path,$was)};if($s -ne 0 -and $null -ne $u -and ([DateTime]::UtcNow-$u).TotalSeconds -lt ${w}){Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue};if($s -ne 0){Write-Host '';Write-Host ($n+' ended with code '+$s+'. Run it in a terminal to see why, or choose another coach with `stride config set coach_agent claude`, `codex`, `agy` or `shell` and reopen Stride.')};exit $s"
	}

	# The part of windows_run that turns a batch file in $p, with the
	# arguments in $a, into node and its script, or stops.
	shim_script : Str
	shim_script = "if($p -match '[.](cmd|bat)$'){$q=[char]34;$m=[regex]::Match([IO.File]::ReadAllText($p),$q+'%dp0%[\\\\]([^'+$q+']+[.][cm]?js)'+$q);if($m.Success){$h=Split-Path -Parent $p;$a=@(Join-Path $h $m.Groups[1].Value)+$a;$p=Join-Path $h 'node.exe';if(-not(Test-Path -LiteralPath $p)){$p=(Get-Command -Name 'node' -CommandType Application -ErrorAction Stop|Select-Object -First 1).Source}}elseif(@($a|Where-Object{$_ -match '[&|<>^%!]'}).Count -gt 0){Write-Host ($n+' is a batch file that cmd.exe would read its arguments through, and one of them holds a character cmd.exe acts on (& | < > ^ % !). Install it with npm, or move the stride checkout to a path without them.');exit 1}};"

	# The command line that runs an agent named `n` by its command `cmd` in
	# the directory `d`, as its Start says: run_script through `sh`, and on
	# Windows, which has no sh, windows_run through PowerShell.
	agent_line : System, Str, Str, Str, Start -> List(Str)
	agent_line = |system, d, n, cmd, start|
		if system == Windows {
			[powershell, "-NoLogo", "-NoProfile", "-Command", windows_run(d, n, cmd, start)]
		} else {
			List.concat(["sh", "-c", run_script, "sh", d, n, start.marker, if (start.retry) "1" else "0", U64.to_str(List.len(start.fresh)), cmd, start.mark, start.skill], List.concat(start.fresh, start.last))
		}

	# the system's interactive shell
	shell_line : System -> List(Str)
	shell_line = |system| if (system == Windows) [powershell, "-NoLogo"] else ["sh", "-i"]

	# the interactive shell, after it prints `note` and a blank line
	bare_line : System, Str -> List(Str)
	bare_line = |system, note| if (system == Windows) [powershell, "-NoLogo", "-NoExit", "-Command", "Write-Host ${ps_quote(note)};Write-Host ''"] else ["sh", "-c", "printf '%s\\n\\n' \"$1\"; exec sh -i", "sh", note]

	# ── time zones ───────────────────────────────────────────────────────

	# The zone's offset right now, asked of the operating system as the CLI
	# asks it. The window cannot name its system before the coach panel asks
	# uname, so it tries the POSIX way first: the system tz db has the DST
	# rules, and `date +%z` under TZ reports the offset in force, the zone
	# name travelling as a positional argument so a hostile string cannot
	# break out of the quoting (core.Platform). When that yields nothing (no
	# `sh`, or no tz db, as on Windows) it asks Windows through core.Platform:
	# a name CLDR does not map runs nothing, so a misspelt zone stays unknown
	# on every system.
	zone_offset_now! : Cmd.Runner, Str => Try(I64, [BadTz])
	zone_offset_now! = |runner, tz| {
		posix = match runner.run_utf8!({ program: "sh", args: ["-c", Shared.offset_script, "sh", tz] }) {
			Ok(out) => parse_utc_offset(out.stdout)
			Err(_) => Err(BadTz)
		}
		match posix {
			Ok(off) => Ok(off)
			Err(_) => windows_zone_offset!(runner, tz)
		}
	}

	# only exit 0 with a readable number is an offset; PowerShell's error for
	# an id this Windows lacks stays in the captured stderr
	windows_zone_offset! : Cmd.Runner, Str => Try(I64, [BadTz])
	windows_zone_offset! = |runner, tz| {
		id = Shared.windows_id(tz).map_err(|_| BadTz)?
		match runner.run_utf8!({ program: Shared.powershell, args: Shared.powershell_args, envs: [{ name: Shared.id_variable, value: id }] }) {
			Ok(out) =>
				match out.status {
					Exited(0) => Shared.parse_minutes(out.stdout).map_err(|_| BadTz)
					_ => Err(BadTz)
				}
			Err(_) => Err(BadTz)
		}
	}

	# "+HHMM" / "-HHMM", what `date +%z` prints, to minutes east of UTC
	parse_utc_offset : Str -> Try(I64, [BadTz])
	parse_utc_offset = |raw|
		match Str.trim(raw).to_utf8() {
			[sign, h1, h2, m1, m2] => {
				digit = |b| if (b >= 48 and b <= 57) Ok(b.to_i64() - 48) else Err(BadTz)
				hh = (digit(h1)? * 10) + digit(h2)?
				mm = (digit(m1)? * 10) + digit(m2)?
				mag = (hh * 60) + mm
				if (sign == 45) Ok(-mag) else if (sign == 43) Ok(mag) else Err(BadTz)
			}
			_ => Err(BadTz)
		}
}

# uname names the system: Darwin is macOS; Git for Windows' sh names
# MINGW, MSYS or CYGWIN and busybox-w32 Windows_NT; no sh at all is
# Windows; any other answer is a POSIX system. A sh that failed or timed
# out keeps the POSIX path, with why, which a failed start then names.
expect {
	sys = |u| Platform.system_of(u).system
	sys(Answered("Darwin\n")) == Mac and sys(Answered("Linux\n")) == Posix and sys(Answered("FreeBSD\n")) == Posix
		and sys(Answered("MINGW64_NT-10.0-26100\n")) == Windows and sys(Answered("MSYS_NT-10.0\n")) == Windows and sys(Answered("CYGWIN_NT-10.0\n")) == Windows
		and sys(Answered("Windows_NT\r\n")) == Windows
		and sys(NoShell) == Windows and sys(Answered("")) == Posix
		and Platform.system_of(Failed("it timed out")) == { system: Posix, note: "it timed out" }
		and Platform.system_of(NoShell).note == "" and Platform.system_of(Answered("Darwin")).note == ""
		and Platform.noted(Err("no helper"), "it timed out") == Err("no helper (the window took this for macOS or linux because it timed out)")
		and Platform.noted(Err("no helper"), "") == Err("no helper")
		and Platform.noted(Ok(1), "it timed out") == Ok(1)
}

# every PowerShell script runs through the grant's program, holds no
# double quote, and takes its data from the environment; the PATH search
# asks for a program Windows can start, a build there is an .exe, and the
# Command keyboard is macOS's alone
expect {
	ps = Platform.ps(Platform.random_script)
	scripts = [Platform.random_script, Platform.wait_windows_script(10000), Platform.path_windows_script]
	ps.program == "powershell" and List.last(ps.args) == Ok(Platform.random_script) and Platform.programs == ["sh", "powershell"]
		and List.all(scripts, |s| !(Str.contains(s, "\"")))
		and Str.contains(Platform.wait_windows_script(10000), "$env:${Platform.path_env}") and Str.contains(Platform.wait_windows_script(10000), "if($i -ge 100)")
		and Str.contains(Platform.wait_script(10000), "[ \"$i\" -lt 100 ]")
		and Str.contains(Platform.path_windows_script, "-Name stride-term -CommandType Application")
		and Platform.program_file(Windows, "term/zig-out/bin/stride-term") == "term/zig-out/bin/stride-term.exe" and Platform.program_file(Mac, "a/b") == "a/b" and Platform.program_file(Posix, "a/b") == "a/b"
		and Platform.command_keys(Mac) and !(Platform.command_keys(Posix)) and !(Platform.command_keys(Windows))
}

# a recording is a WebM on every system
expect List.all(Platform.systems, |s| Platform.recording_ext(s) == "webm")

# every stride-term ends by `pkill` on macOS and linux and by
# Stop-Process on Windows
expect Platform.stop_command(Mac) == "pkill -f stride-term" and Platform.stop_command(Posix) == "pkill -f stride-term" and Platform.stop_command(Windows) == "Stop-Process -Name stride-term"

# On macOS and linux an agent runs through run_script with its directory,
# name, marker, whether it retries, the count of its fresh arguments, its
# command, its mark and its skill, then the fresh and last arguments; the
# agent runs with the skill, the mark and the marker's path in the coach's
# variables; a fresh start writes the mark to the marker and removes a
# notice standing for an older one, and a resume writes nothing and sends
# nothing; a fresh start that fails within the window removes the marker,
# and a refused resume retried fresh puts it back; the shell is sh's
expect {
	claude = { fresh: ["hi", "--plugin-dir", "/src/stride"], last: ["--continue", "--plugin-dir", "/src/stride"], retry: Bool.True, marker: ".started-claude", mark: "42", skill: "/src/stride/skills/stride/SKILL.md" }
	codex = { fresh: ["hi"], last: [], retry: Bool.False, marker: ".started-codex", mark: "", skill: "" }
	s = Platform.run_script
	Platform.agent_line(Posix, "/h/.stride/coach", "claude code", "claude", claude) == ["sh", "-c", s, "sh", "/h/.stride/coach", "claude code", ".started-claude", "1", "3", "claude", "42", "/src/stride/skills/stride/SKILL.md", "hi", "--plugin-dir", "/src/stride", "--continue", "--plugin-dir", "/src/stride"]
		and Platform.agent_line(Mac, "/h/.stride/coach", "codex", "codex", codex) == ["sh", "-c", s, "sh", "/h/.stride/coach", "codex", ".started-codex", "0", "1", "codex", "", "", "hi"]
		and Platform.shell_line(Posix) == ["sh", "-i"] and Platform.shell_line(Mac) == ["sh", "-i"]
		and Platform.bare_line(Posix, "note") == ["sh", "-c", "printf '%s\\n\\n' \"$1\"; exec sh -i", "sh", "note"]
		and Str.contains(s, "STRIDE_COACH_SKILL=$8 STRIDE_COACH_MARK=$7 STRIDE_COACH_MARKER=\"$1/$3\"\nexport STRIDE_COACH_SKILL STRIDE_COACH_MARK STRIDE_COACH_MARKER\nshift 8\n")
		and Str.contains(s, "if [ $(($# - k)) -gt 0 ] && [ -e \"$m\" ]; then\n\tt=$(date +%s)\n\tgo last \"$@\"\n")
		and Str.contains(s, "else\n\tprintf '%s' \"$f\" >\"$m\"\n\trm -f \"$m.notice\"\n") and Str.contains(s, "-ge 15 ] || rm -f \"$m\"\nfi\n") and Str.contains(s, "-ge 15 ] || printf '%s' \"$was\" >\"$m\"\n")
		and Str.contains(s, "'\\n%s could not resume a conversation here (it ended with code %s), so a new one starts.\\n\\n'")
		and List.len(Str.split_on(s, ">\"$m\"")) == 4
}

# On Windows the agent runs through PowerShell, its directory, name,
# marker, mark, skill, command and two argument lists written into the
# script as single-quoted literals, a quote inside one doubled; the coach's
# variables are set before the agent starts; a resume writes nothing, a
# refused resume is retried fresh and a failed start's marker removed or
# put back within the same window as on sh; the shell is PowerShell's, and
# the bare shell prints the note first. The search finds programs Windows
# can start.
expect {
	prompt = "You are my training coach, in the coach panel of Stride's window."
	start = { fresh: [prompt, "--plugin-dir", "C:\\src\\stride"], last: ["--continue", "--plugin-dir", "C:\\src\\stride"], retry: Bool.True, marker: ".started-claude", mark: "42", skill: "C:\\src\\stride/skills/stride/SKILL.md" }
	claude = Platform.agent_line(Windows, "C:\\Users\\A B\\.stride/coach", "claude code", "claude", start)
	script = Platform.windows_run("C:\\Users\\A B\\.stride/coach", "claude code", "claude", start)
	codex = { fresh: ["hi"], last: [], retry: Bool.False, marker: ".started-codex", mark: "", skill: "" }
	claude == ["powershell", "-NoLogo", "-NoProfile", "-Command", script]
		and Str.contains(script, "$d='C:\\Users\\A B\\.stride/coach'") and Str.contains(script, "-Name 'claude' -CommandType Application")
		and Str.contains(script, "Stride''s window") and Str.contains(script, "$fresh=@('You are") and Str.contains(script, "$last=@('--continue','--plugin-dir'") and Str.contains(script, "'--plugin-dir','C:\\src\\stride');")
		and Str.contains(script, "$mark='.started-claude';$f='42';$sk='C:\\src\\stride/skills/stride/SKILL.md';$retry=$true;") and Str.contains(script, "$path=(Join-Path $d $mark);$env:STRIDE_COACH_SKILL=$sk;$env:STRIDE_COACH_MARK=$f;$env:STRIDE_COACH_MARKER=$path;")
		and Str.contains(script, "{$was=[IO.File]::ReadAllText($path);$a=$last;$t=[DateTime]::UtcNow}else{[IO.File]::WriteAllText($path,$f);Remove-Item -LiteralPath ($path+'.notice') -Force -ErrorAction SilentlyContinue;$u=[DateTime]::UtcNow}")
		and Str.contains(script, "if($s -ne 0 -and $null -ne $u -and ([DateTime]::UtcNow-$u).TotalSeconds -lt 15){Remove-Item -LiteralPath $path")
		and Str.contains(script, "$retry -and ([DateTime]::UtcNow-$t).TotalSeconds -lt 15){") and Str.contains(script, "($n+' could not resume a conversation here (it ended with code '+$s+'), so a new one starts.')")
		and Str.contains(script, Platform.shim_script) and Str.contains(script, "& $p @a") and !(Str.contains(script, "\""))
		and Str.contains(Platform.windows_run("C:\\h/coach", "codex", "codex", codex), "$f='';$sk='';$retry=$false;$fresh=@('hi');$last=@();")
		and Platform.agent_line(Windows, "C:\\h/coach", "codex", "codex", codex) == ["powershell", "-NoLogo", "-NoProfile", "-Command", Platform.windows_run("C:\\h/coach", "codex", "codex", codex)]
		and Platform.shell_line(Windows) == ["powershell", "-NoLogo"]
		and Platform.bare_line(Windows, "note") == ["powershell", "-NoLogo", "-NoExit", "-Command", "Write-Host ${Platform.ps_quote("note")};Write-Host ''"]
		and Str.contains(Platform.find_windows_script, "-CommandType Application") and !(Str.contains(Platform.find_windows_script, "\""))
}

# a PowerShell literal doubles every quote PowerShell reads as one, the
# typographic ones included, and leaves the rest as they are
expect {
	right = Str.from_utf8_lossy([0xe2, 0x80, 0x99])
	Platform.ps_quote("it's") == "'it''s'" and Platform.ps_quote("") == "''" and Platform.ps_quote("a`b\"c$d") == "'a`b\"c$d'"
		and Platform.ps_quote("it${right}s") == "'it${right}${right}s'"
}

# An agent installed as a batch file never has its arguments read by
# cmd.exe: the script runs node on the JavaScript file an npm shim names,
# with node.exe beside the shim when there is one, and otherwise refuses a
# batch file when an argument holds a character cmd.exe acts on
expect {
	s = Platform.shim_script
	Str.contains(s, "-match '[.](cmd|bat)$'") and Str.contains(s, "%dp0%") and Str.contains(s, "'node.exe'")
		and Str.contains(s, "-Name 'node' -CommandType Application") and Str.contains(s, "'[&|<>^%!]'") and Str.contains(s, "exit 1")
		and !(Str.contains(s, "\"")) and !(Str.contains(Platform.windows_run("C:\\h", "codex", "codex", { fresh: ["a&b"], last: ["resume", "a&b"], retry: Bool.False, marker: ".m", mark: "1", skill: "C:\\s&k" }), "\""))
}

# `date +%z`'s offsets, and anything else is no offset
expect Platform.parse_utc_offset("-0500") == Ok(-300)
expect Platform.parse_utc_offset("+0530") == Ok(330)
expect Platform.parse_utc_offset("+0000") == Ok(0)
expect Platform.parse_utc_offset("INVALID") == Err(BadTz)

# stride is called `stride` everywhere and `stride.exe` too on Windows, and
# Claude Code's commands run through Bash everywhere and its PowerShell tool
# too on Windows
expect Platform.stride_names(Windows) == ["stride", "stride.exe"] and Platform.stride_names(Mac) == ["stride"] and Platform.stride_names(Posix) == ["stride"]
	and Platform.claude_shells(Windows) == ["Bash", "PowerShell"] and Platform.claude_shells(Mac) == ["Bash"] and Platform.claude_shells(Posix) == ["Bash"]

# the agent search asks for each of the three agents on every system, and
# Antigravity installs by its own script for each
expect {
	Str.contains(Platform.find_script, "for a in claude codex agy;") and Str.contains(Platform.find_windows_script, "foreach($a in 'claude','codex','agy')")
		and Platform.agy_install(Windows) == "irm https://antigravity.google/cli/install.ps1 | iex"
		and Platform.agy_install(Mac) == "curl -fsSL https://antigravity.google/cli/install.sh | bash" and Platform.agy_install(Posix) == Platform.agy_install(Mac)
		and Str.contains(Platform.run_script, "`stride config set coach_agent claude`, `codex`, `agy` or `shell`")
}

# Claude Code matches a Windows path in its POSIX form, the drive in lower
# case, and every other system's path as it is; its sandbox runs on macOS
# and linux only
expect Platform.claude_path(Windows, "C:\\Users\\A B\\.stride") == "/c/Users/A B/.stride" and Platform.claude_path(Windows, "d:/x") == "/d/x" and Platform.claude_path(Mac, "/Users/a/.stride") == "/Users/a/.stride" and Platform.claude_path(Posix, "/home/a") == "/home/a"
	and Platform.claude_sandboxed(Mac) and Platform.claude_sandboxed(Posix) and !(Platform.claude_sandboxed(Windows))
