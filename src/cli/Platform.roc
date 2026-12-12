import pf.Cmd
import pf.Env
import pf.OsStr
import pf.Path
import pf.System
import pf.Duration
import Config
import Metrics
import core.Platform as Shared

# ── the engine's operating systems ─────────────────────────────────────────
# Every way the engine behaves differently on macOS, Linux and Windows is
# here, and no other engine module names a system (tools/platform-check.sh):
# which system the binary was built for, the home folder `.stride` sits
# under, a zone's offset now, the system's own zone, whether a browser can
# take a loopback redirect, how one is opened, and where random bytes come
# from. The other modules call these and never ask which system they run on.
Platform :: [].{
	# Whether this binary was built for Windows: the host's target, which no
	# variable or shell can change, so a Unix-style shell on Windows cannot
	# make the engine take the POSIX path.
	windows! : {} => Bool
	windows! = |{}|
		match System.target!().os() {
			Windows(_) => Bool.True
			_ => Bool.False
		}

	# ── the home folder ──────────────────────────────────────────────────

	# The home every path hangs from, by `home_rule`. A variable the host
	# reports as absent is unset; one it cannot read as text is reported to
	# the rule as unreadable, never as unset, so it cannot hand the decision
	# to the other variable unseen.
	home! : {} => Try({ dir : Str, variable : Str, sep : Str, other : Str }, [NoHome(Str)])
	home! = |{}| {
		read! = |name|
			match Env.var_str!(OsStr.from_str(name)) {
				Ok(v) => Set(v)
				Err(VarNotFound(_)) => Unset
				Err(_) => Unreadable
			}
		home_rule({ windows: windows!({}), home: read!("HOME"), userprofile: read!("USERPROFILE") })
	}

	# The directory `.stride` sits under, the variable that named it, the
	# separator its paths join with, and `other`: the directory HOME names when
	# USERPROFILE decided over a different one, "" otherwise. The window's
	# Windows launcher opens `%USERPROFILE%\.stride`, so on Windows USERPROFILE
	# decides and HOME is read only when USERPROFILE is unset. MSYS2 and Git for
	# Windows shells export HOME as `/c/Users/x`, which no native Windows program
	# can open; `windows_path` turns it into `C:\Users\x`, and holds USERPROFILE
	# to the same test. Elsewhere HOME decides alone. An empty variable reads as
	# an unset one; an unreadable one, or a Windows value that is no absolute
	# path, is refused with a message naming the variable and its value.
	home_rule : { windows : Bool, home : EnvValue, userprofile : EnvValue } -> Try({ dir : Str, variable : Str, sep : Str, other : Str }, [NoHome(Str)])
	home_rule = |env| {
		home = if (env.home == Set("")) Unset else env.home
		userprofile = if (env.userprofile == Set("")) Unset else env.userprofile
		if env.windows {
			set_up = "set USERPROFILE to your profile folder, such as C:\\Users\\you"
			match userprofile {
				Unreadable => Err(NoHome("USERPROFILE is set but its value is not readable text; ${set_up}"))
				Set(v) =>
					match windows_path(v) {
						Ok(dir) => {
							other =
								match home {
									Set(h) =>
										match windows_path(h) {
											Ok(hd) if !(same_windows_dir(hd, dir)) => hd
											_ => ""
										}
									_ => ""
								}
							Ok({ dir, variable: "USERPROFILE", sep: "\\", other })
						}
						Err(_) => Err(NoHome("USERPROFILE is '${v}', which is not an absolute Windows path (a drive path such as C:\\Users\\you, or \\\\host\\share); ${set_up}"))
					}
				Unset =>
					match home {
						Unreadable => Err(NoHome("USERPROFILE is unset and HOME is set but its value is not readable text; ${set_up}"))
						Unset => Err(NoHome("neither USERPROFILE nor HOME is set; ${set_up}"))
						Set(h) =>
							match windows_path(h) {
								Ok(dir) => Ok({ dir, variable: "HOME", sep: "\\", other: "" })
								Err(_) => Err(NoHome("USERPROFILE is unset and HOME is '${h}', which names no Windows folder; ${set_up}"))
							}
					}
			}
		} else {
			match home {
				Set(h) => Ok({ dir: h, variable: "HOME", sep: "/", other: "" })
				Unreadable => Err(NoHome("HOME is set but its value is not readable text; set HOME to your home directory"))
				Unset => Err(NoHome("HOME is not set; set HOME to your home directory"))
			}
		}
	}

	# An environment variable as the home rule reads it.
	EnvValue : [Set(Str), Unset, Unreadable]

	# Windows compares paths without regard to ASCII case, to which slash
	# separates them, to a run of separators, or to a trailing one.
	same_windows_dir : Str, Str -> Bool
	same_windows_dir = |a, b| {
		norm = |s| Str.join_with(List.keep_if(Str.split_on(Str.with_ascii_lowercased(Str.replace_each(s, "/", "\\")), "\\"), |part| !(Str.is_empty(part))), "\\")
		norm(a) == norm(b)
	}

	# A variable's value as a native Windows path. `/c/Users/x` and
	# `/cygdrive/c/Users/x` become `C:\Users\x`; a drive path (`C:\Users\x`,
	# `C:/Users/x`) or a UNC path (`\\host\share`) keeps its text with every
	# slash a backslash. Anything else names no directory a native program can
	# open: a relative path, a bare `C:` (the current folder on that drive), an
	# MSYS root path like `/home/x`, or a value holding `"`, which no Windows
	# path can contain and which a shell's quoting leaves behind.
	windows_path : Str -> Try(Str, [NotNative])
	windows_path = |raw| {
		fwd = Str.replace_each(raw, "\\", "/")
		p = if (Str.starts_with(fwd, "/cygdrive/")) Str.drop_prefix(fwd, "/cygdrive") else fwd
		back = |s| Str.replace_each(s, "/", "\\")
		letter = |b| (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
		bytes = Str.to_utf8(p)
		n = List.len(bytes)
		b0 = List.get(bytes, 0) ?? 0
		b1 = List.get(bytes, 1) ?? 0
		b2 = List.get(bytes, 2) ?? 0
		if Str.contains(p, "\"") {
			Err(NotNative)
		} else if Str.starts_with(p, "//") and n > 2 {
			Ok(back(p))
		} else if b0 == 47 {
			# `/x` or `/x/...`, where x must be a single drive letter
			if letter(b1) and (n == 2 or b2 == 47) {
				drive = (Str.from_utf8([if (b1 >= 97) b1 - 32 else b1, 58])) ?? ""
				rest = (Str.drop_first_bytes(p, 2)) ?? ""
				Ok(if (Str.is_empty(rest)) "${drive}\\" else "${drive}${back(rest)}")
			} else {
				Err(NotNative)
			}
		} else if letter(b0) and b1 == 58 and b2 == 47 {
			Ok(back(p))
		} else {
			Err(NotNative)
		}
	}

	# What to say when USERPROFILE's folder holds no database and the folder HOME
	# names, `other`, holds one: an earlier stride, which read HOME first, kept
	# it there. Names both files and the one PowerShell command that moves the
	# database and its journal files; "" in every other case. Nothing is moved
	# for the athlete.
	elsewhere_note : { dir : Str, other : Str, db_exists : Bool, other_exists : Bool } -> Str
	elsewhere_note = |w|
		if Str.is_empty(w.other) or w.db_exists or !(w.other_exists) {
			""
		} else {
			q = |s| Str.replace_each(s, "'", "''")
			mine = Config.join_path(w.dir, "\\", ".stride")
			theirs = Config.join_path(w.other, "\\", ".stride")
			"no database at ${mine}\\db.sqlite, where USERPROFILE places it, but one exists at ${theirs}\\db.sqlite, under the folder HOME names, where earlier versions of stride kept it. Close the Stride app, then move it in PowerShell: Get-ChildItem -LiteralPath '${q(theirs)}' -Filter 'db.sqlite*' | Move-Item -Destination (New-Item -ItemType Directory -Force -Path '${q(mine)}').FullName"
		}

	# ── time zones ───────────────────────────────────────────────────────

	# The current DST-correct offset (minutes east of UTC) of an IANA zone. On
	# macOS and Linux the name must be a file in the system tz database, and
	# `date +%z` under TZ reports the offset. Windows has neither, so there the
	# name is mapped to its Windows id and PowerShell asked (core.Platform). An
	# unknown name yields Err on both: a typo never silently becomes +0000 (UTC).
	zone_offset_now! : Str => Try(I64, [BadTz])
	zone_offset_now! = |tz|
		if windows!({}) {
			windows_zone_offset!(tz)
		} else {
			match Cmd.new(OsStr.from_str("sh")).args(List.map(["-c", Shared.offset_script, "sh", tz], OsStr.from_str)).capture!() {
				Ok(out) => Metrics.parse_utc_offset(out).map_err(|_| BadTz)
				Err(_) => Err(BadTz)
			}
		}

	# A name CLDR does not map runs nothing. PowerShell's error for an id this
	# Windows lacks goes to the captured stderr, not the athlete's terminal, and
	# exits nonzero; only exit 0 with a readable number is an offset.
	windows_zone_offset! : Str => Try(I64, [BadTz])
	windows_zone_offset! = |tz| {
		id = Shared.windows_id(tz).map_err(|_| BadTz)?
		ran =
			Cmd.new(OsStr.from_str(Shared.powershell))
				.args(List.map(Shared.powershell_args, OsStr.from_str))
				.env(OsStr.from_str(Shared.id_variable), OsStr.from_str(id))
				.timeout(Duration.seconds(30))
				.run!()
		match ran {
			Ok(out) =>
				match out.status {
					Exited(0) => Shared.parse_minutes(out.stdout_utf8_lossy()).map_err(|_| BadTz)
					_ => Err(BadTz)
				}
			Err(_) => Err(BadTz)
		}
	}

	# a zone the engine can resolve: on Windows the test is the engine's own
	# offset read (zone_offset_now!); elsewhere the system zone database
	# names it (zone_in_database)
	zone_known! : Str => Bool
	zone_known! = |name|
		if windows!({}) {
			match zone_offset_now!(name) {
				Ok(_) => True
				Err(_) => False
			}
		} else {
			zone_in_database(name, zone_entry!("UTC"), zone_entry!(name))
		}

	# Whether the system zone database names a zone, from its entries at the
	# name and at UTC. A link is a zone as a file is: Debian's and Ubuntu's
	# tzdata keep UTC and every alias as links (UTC to Etc/UTC). With no entry
	# at UTC there is no database to ask, and any name of the IANA shape passes.
	zone_in_database : Str, [File, Link, Absent], [File, Link, Absent] -> Bool
	zone_in_database = |name, at_utc, at_name| {
		present = |entry|
			match entry {
				Absent => False
				_ => True
			}
		if name == "UTC" {
			True
		} else if !(Str.contains(name, "/")) or Str.contains(name, "..") {
			False
		} else if present(at_utc) {
			present(at_name)
		} else {
			True
		}
	}

	# what the zone database holds at a name; Path.is_file! answers False for
	# a link, so a link is asked for on its own
	zone_entry! : Str => [File, Link, Absent]
	zone_entry! = |rel| {
		p = Path.utf8("/usr/share/zoneinfo/${rel}")
		if (Path.is_file!(p)) ?? False {
			File
		} else if (Path.is_sym_link!(p)) ?? False {
			Link
		} else {
			Absent
		}
	}

	# the system's own zone, when the engine can resolve it: TZ, else the
	# /etc/localtime link, else Windows' `tzutil /g`; "" when none names one
	system_zone! : {} => Str
	system_zone! = |{}| {
		from_env = match Env.var_str!(OsStr.from_str("TZ")) {
			Ok(v) => Config.tz_from_env(v)
			Err(_) => Err(NoZone)
		}
		from_link! = |_|
			match Path.read_link!(Path.utf8("/etc/localtime")) {
				Ok(target) => Config.tz_from_link(Path.display(target))
				Err(_) => Err(NoZone)
			}
		found = match from_env {
			Ok(z) => Ok(z)
			Err(_) =>
				match from_link!({}) {
					Ok(z) => Ok(z)
					Err(_) =>
						match Cmd.new(OsStr.from_str("tzutil")).arg(OsStr.from_str("/g")).capture!() {
							Ok(out) => tz_from_windows(out)
							Err(_) => Err(NoZone)
						}
				}
		}
		match found {
			Ok(z) if zone_known!(z) => z
			_ => ""
		}
	}

	# The IANA zone for a Windows time zone name (`tzutil /g`), for the zones
	# Windows names most often; any other answers NoZone and setup asks.
	windows_zones : List({ windows : Str, iana : Str })
	windows_zones = [
		{ windows: "UTC", iana: "UTC" },
		{ windows: "GMT Standard Time", iana: "Europe/London" },
		{ windows: "W. Europe Standard Time", iana: "Europe/Berlin" },
		{ windows: "Romance Standard Time", iana: "Europe/Paris" },
		{ windows: "Central Europe Standard Time", iana: "Europe/Budapest" },
		{ windows: "E. Europe Standard Time", iana: "Europe/Chisinau" },
		{ windows: "FLE Standard Time", iana: "Europe/Kiev" },
		{ windows: "Eastern Standard Time", iana: "America/New_York" },
		{ windows: "Central Standard Time", iana: "America/Chicago" },
		{ windows: "Mountain Standard Time", iana: "America/Denver" },
		{ windows: "US Mountain Standard Time", iana: "America/Phoenix" },
		{ windows: "Pacific Standard Time", iana: "America/Los_Angeles" },
		{ windows: "Alaskan Standard Time", iana: "America/Anchorage" },
		{ windows: "Hawaiian Standard Time", iana: "Pacific/Honolulu" },
		{ windows: "Central Standard Time (Mexico)", iana: "America/Mexico_City" },
		{ windows: "E. South America Standard Time", iana: "America/Sao_Paulo" },
		{ windows: "Argentina Standard Time", iana: "America/Buenos_Aires" },
		{ windows: "SA Pacific Standard Time", iana: "America/Bogota" },
		{ windows: "Tokyo Standard Time", iana: "Asia/Tokyo" },
		{ windows: "China Standard Time", iana: "Asia/Shanghai" },
		{ windows: "India Standard Time", iana: "Asia/Calcutta" },
		{ windows: "AUS Eastern Standard Time", iana: "Australia/Sydney" },
		{ windows: "New Zealand Standard Time", iana: "Pacific/Auckland" },
		{ windows: "South Africa Standard Time", iana: "Africa/Johannesburg" },
	]

	tz_from_windows : Str -> Try(Str, [NoZone])
	tz_from_windows = |name| {
		n = Str.trim(name)
		(List.first(List.keep_if(windows_zones, |z| z.windows == n))).map_ok(|z| z.iana).map_err(|_| NoZone)
	}

	# ── the browser and random bytes ─────────────────────────────────────

	# no browser on this machine to receive a loopback redirect: an SSH
	# session, or Linux with no display server
	headless! : {} => Bool
	headless! = |{}| {
		set! = |name|
			match Env.var_str!(OsStr.from_str(name)) {
				Ok(v) => Str.trim(v) != ""
				Err(_) => Bool.False
			}
		linux = ((Path.is_dir!(Path.utf8("/proc"))) ?? Bool.False)
		set!("SSH_CONNECTION") or set!("SSH_TTY") or (linux and !(set!("DISPLAY")) and !(set!("WAYLAND_DISPLAY")))
	}

	# Best-effort browser launch: macOS `open`, then Linux `xdg-open`. Silent on
	# failure, since the caller prints the URL as the manual fallback. capture!
	# so a failing launcher can't spew stderr into the auth instructions or hand
	# the TTY to a console browser on a headless box.
	open_browser! : Str => {}
	open_browser! = |url|
		match Cmd.new(OsStr.from_str("open")).arg(OsStr.from_str(url)).capture!() {
			Ok(_) => {}
			Err(_) =>
			# detach xdg-open: exec waits for the child, and xdg-open can resolve to
			# a FOREGROUND handler (console browser) that would block auth forever
				match Cmd.new(OsStr.from_str("sh")).args(List.map(["-c", "xdg-open \"$1\" >/dev/null 2>&1 &", "sh", url], OsStr.from_str)).capture!() {
					Ok(_) => {}
					Err(_) => {}
				}
		}

	# 16 random bytes as 32 hexadecimal characters, from /dev/urandom
	random_hex! : {} => Try(Str, [NoRandom])
	random_hex! = |{}|
		match Cmd.new(OsStr.from_str("sh")).args(List.map(["-c", "od -An -N16 -tx1 /dev/urandom | tr -d ' \\n'", "sh"], OsStr.from_str)).capture!() {
			Ok(out) if Str.count_utf8_bytes(Str.trim(out)) == 32 => Ok(Str.trim(out))
			_ => Err(NoRandom)
		}
}

# the timezone from Windows' own name for it
expect Platform.tz_from_windows("Central Standard Time") == Ok("America/Chicago")
expect Platform.tz_from_windows("W. Europe Standard Time") == Ok("Europe/Berlin")
expect Platform.tz_from_windows("Martian Standard Time") == Err(NoZone)

# the zone database: a link is a zone as a file is, so where UTC is a link a
# name with no entry is refused and an alias kept as a link is known
expect Platform.zone_in_database("Not/AZone", Link, Absent) == False
expect Platform.zone_in_database("US/Central", Link, Link) == True
expect Platform.zone_in_database("US/Central", File, Link) == True
expect Platform.zone_in_database("America/Chicago", File, File) == True
expect Platform.zone_in_database("Not/AZone", File, Absent) == False
expect Platform.zone_in_database("Any/Name", Absent, Absent) == True
expect Platform.zone_in_database("UTC", Absent, Absent) == True
expect Platform.zone_in_database("Chicago", File, File) == False
expect Platform.zone_in_database("../etc/passwd", File, File) == False

# the home rule: on Windows USERPROFILE wins over any HOME, the window's launcher
# opening `%USERPROFILE%\.stride`, and a HOME naming another folder is kept as
# `other` so a database left there can be found
expect Platform.home_rule({ windows: True, home: Set("/c/Users/msys"), userprofile: Set("C:\\Users\\ath") }) == Ok({ dir: "C:\\Users\\ath", variable: "USERPROFILE", sep: "\\", other: "C:\\Users\\msys" })
expect Platform.home_rule({ windows: True, home: Set("H:\\"), userprofile: Set("C:\\Users\\ath") }) == Ok({ dir: "C:\\Users\\ath", variable: "USERPROFILE", sep: "\\", other: "H:\\" })
expect Platform.home_rule({ windows: True, home: Unset, userprofile: Set("C:\\Users\\ath") }) == Ok({ dir: "C:\\Users\\ath", variable: "USERPROFILE", sep: "\\", other: "" })
# ...a HOME naming the same folder in another spelling, or no Windows folder, is no other
expect Platform.home_rule({ windows: True, home: Set("/c/users/ath/"), userprofile: Set("C:\\Users\\ath") }) == Ok({ dir: "C:\\Users\\ath", variable: "USERPROFILE", sep: "\\", other: "" })
expect Platform.home_rule({ windows: True, home: Set("/home/ath"), userprofile: Set("C:\\Users\\ath") }) == Ok({ dir: "C:\\Users\\ath", variable: "USERPROFILE", sep: "\\", other: "" })
# ...with USERPROFILE unset or empty, an MSYS HOME is read as the Windows path it names
expect Platform.home_rule({ windows: True, home: Set("/c/Users/ath"), userprofile: Unset }) == Ok({ dir: "C:\\Users\\ath", variable: "HOME", sep: "\\", other: "" })
expect Platform.home_rule({ windows: True, home: Set("C:/Users/ath"), userprofile: Set("") }) == Ok({ dir: "C:\\Users\\ath", variable: "HOME", sep: "\\", other: "" })
# ...and every refusal names the variable and the value it rejected
expect Platform.home_rule({ windows: True, home: Unset, userprofile: Unset }) == Err(NoHome("neither USERPROFILE nor HOME is set; set USERPROFILE to your profile folder, such as C:\\Users\\you"))
expect Platform.home_rule({ windows: True, home: Set("/home/ath"), userprofile: Unset }) == Err(NoHome("USERPROFILE is unset and HOME is '/home/ath', which names no Windows folder; set USERPROFILE to your profile folder, such as C:\\Users\\you"))
expect Platform.home_rule({ windows: True, home: Unreadable, userprofile: Unset }) == Err(NoHome("USERPROFILE is unset and HOME is set but its value is not readable text; set USERPROFILE to your profile folder, such as C:\\Users\\you"))
# ...USERPROFILE is held to the same test as HOME, and an unreadable one never falls back
expect Platform.home_rule({ windows: True, home: Set("C:\\Users\\ath"), userprofile: Set("Users\\ath") }) == Err(NoHome("USERPROFILE is 'Users\\ath', which is not an absolute Windows path (a drive path such as C:\\Users\\you, or \\\\host\\share); set USERPROFILE to your profile folder, such as C:\\Users\\you"))
expect Platform.home_rule({ windows: True, home: Unset, userprofile: Set("\"C:\\Users\\ath\"") }) == Err(NoHome("USERPROFILE is '\"C:\\Users\\ath\"', which is not an absolute Windows path (a drive path such as C:\\Users\\you, or \\\\host\\share); set USERPROFILE to your profile folder, such as C:\\Users\\you"))
expect Platform.home_rule({ windows: True, home: Set("C:\\Users\\ath"), userprofile: Unreadable }) == Err(NoHome("USERPROFILE is set but its value is not readable text; set USERPROFILE to your profile folder, such as C:\\Users\\you"))
# elsewhere HOME decides alone, kept exactly as given
expect Platform.home_rule({ windows: False, home: Set("/Users/ath"), userprofile: Set("C:\\Users\\ath") }) == Ok({ dir: "/Users/ath", variable: "HOME", sep: "/", other: "" })
expect Platform.home_rule({ windows: False, home: Set("/c/Users/ath"), userprofile: Unset }) == Ok({ dir: "/c/Users/ath", variable: "HOME", sep: "/", other: "" })
expect Platform.home_rule({ windows: False, home: Unset, userprofile: Set("C:\\Users\\ath") }) == Err(NoHome("HOME is not set; set HOME to your home directory"))
expect Platform.home_rule({ windows: False, home: Unreadable, userprofile: Unset }) == Err(NoHome("HOME is set but its value is not readable text; set HOME to your home directory"))
# the MSYS, Cygwin, drive, UNC and refused shapes of a Windows path
expect Platform.windows_path("/c/Users/ath") == Ok("C:\\Users\\ath")
expect Platform.windows_path("/d") == Ok("D:\\") and Platform.windows_path("/d/") == Ok("D:\\")
expect Platform.windows_path("/cygdrive/e/home/ath") == Ok("E:\\home\\ath")
expect Platform.windows_path("C:\\Users\\ath") == Ok("C:\\Users\\ath") and Platform.windows_path("H:\\") == Ok("H:\\")
expect Platform.windows_path("\\\\host\\share\\ath") == Ok("\\\\host\\share\\ath")
expect Platform.windows_path("/home/ath") == Err(NotNative) and Platform.windows_path("/") == Err(NotNative)
expect Platform.windows_path("ath") == Err(NotNative) and Platform.windows_path("") == Err(NotNative)
expect Platform.windows_path("C:") == Err(NotNative) and Platform.windows_path("\\\\") == Err(NotNative)
expect Platform.windows_path("\"C:\\Users\\ath\"") == Err(NotNative) and Platform.windows_path("C:\\Users\\ath\"") == Err(NotNative)
# a database under HOME's folder, none under USERPROFILE's: both files named and
# one command that moves it, a quote in a path doubled for PowerShell
expect Platform.elsewhere_note({ dir: "C:\\Users\\ath", other: "H:\\", db_exists: False, other_exists: True }) == "no database at C:\\Users\\ath\\.stride\\db.sqlite, where USERPROFILE places it, but one exists at H:\\.stride\\db.sqlite, under the folder HOME names, where earlier versions of stride kept it. Close the Stride app, then move it in PowerShell: Get-ChildItem -LiteralPath 'H:\\.stride' -Filter 'db.sqlite*' | Move-Item -Destination (New-Item -ItemType Directory -Force -Path 'C:\\Users\\ath\\.stride').FullName"
expect Str.contains(Platform.elsewhere_note({ dir: "C:\\Users\\O'Neil", other: "H:\\x", db_exists: False, other_exists: True }), "-Path 'C:\\Users\\O''Neil\\.stride'")
# ...and nothing to say when USERPROFILE's folder has one, HOME's has none, or there is no other
expect Platform.elsewhere_note({ dir: "C:\\Users\\ath", other: "H:\\", db_exists: True, other_exists: True }) == ""
expect Platform.elsewhere_note({ dir: "C:\\Users\\ath", other: "H:\\", db_exists: False, other_exists: False }) == ""
expect Platform.elsewhere_note({ dir: "C:\\Users\\ath", other: "", db_exists: False, other_exists: True }) == ""
# ...a folder with `[` or `]` in its name is read literally, never as a wildcard
expect Str.contains(Platform.elsewhere_note({ dir: "C:\\Users\\ath", other: "H:\\[old]", db_exists: False, other_exists: True }), "Get-ChildItem -LiteralPath 'H:\\[old]\\.stride' -Filter 'db.sqlite*' | Move-Item")
# one folder however its separators and case are written, and a space is no separator
expect Platform.same_windows_dir("C:/Users//Ath\\", "c:\\users\\ath")
expect !(Platform.same_windows_dir("C:\\a b", "C:\\a\\b")) and !(Platform.same_windows_dir("C:\\ab", "C:\\a\\b"))
