# stride-core: what both binaries share of the operating systems they run
# on, which is how each asks its system for an IANA zone's offset now. Each
# app's own Platform module runs these commands through its platform's
# process effect; no other module names a system (tools/platform-check.sh).
#
# macOS and Linux keep the tz database as files, so `date +%z` under TZ
# reports a zone's offset in force. Windows keeps no tz database files and
# names its zones by its own ids, such as "Central Standard Time". Windows
# PowerShell 5.1's TimeZoneInfo accepts those ids and refuses IANA names, so
# a configured name is first mapped to its Windows id through CLDR's table
# (WindowsZones) and PowerShell is then asked for that id's offset at this
# moment, which carries the daylight-saving rule. A name the table lacks is
# Unmapped and runs nothing, so a misspelt zone is reported unknown rather
# than read as UTC.
import WindowsZones

Platform :: [].{
	# The `sh` script that prints a zone's offset as `date +%z` writes it, or
	# INVALID for a name the tz database lacks. The name is the script's
	# positional $1, never script text, so no name can break out of the
	# quoting.
	offset_script : Str
	offset_script = "if [ -f \"/usr/share/zoneinfo/$1\" ]; then TZ=\"$1\" date +%z; else echo INVALID; fi"

	# the Windows time zone id CLDR maps an IANA name to
	windows_id : Str -> Try(Str, [Unmapped])
	windows_id = |name|
		match List.first(List.keep_if(WindowsZones.table, |z| z.iana == name)) {
			Ok(z) => Ok(z.windows)
			Err(_) => Err(Unmapped)
		}

	expect windows_id("America/Chicago") == Ok("Central Standard Time")
	expect windows_id("Europe/Madrid") == Ok("Romance Standard Time")
	expect windows_id("Asia/Kolkata") == Ok("India Standard Time")
	expect windows_id("Asia/Calcutta") == Ok("India Standard Time")
	expect windows_id("Asia/Kathmandu") == Ok("Nepal Standard Time")
	expect windows_id("America/Mexico_City") == Ok("Central Standard Time (Mexico)")
	expect windows_id("UTC") == Ok("UTC")
	expect windows_id("America/Chicag") == Err(Unmapped)
	expect windows_id("america/chicago") == Err(Unmapped)
	expect windows_id("") == Err(Unmapped)

	# every row names both sides and no IANA name has two rows, so a lookup has
	# one answer
	expect {
		names = List.map(WindowsZones.table, |z| z.iana)
		List.all(WindowsZones.table, |z| z.windows != "" and z.iana != "")
			and List.all(names, |n| List.len(List.keep_if(names, |m| m == n)) == 1)
	}

	# The program both binaries run and its arguments. The Windows id reaches
	# the script through the environment variable `id_variable` names, never as
	# script text. The script holds no space and no quote, so Windows passes it
	# to PowerShell as one argument with nothing to unquote. TotalMinutes is a
	# whole number of minutes for every zone in force today, and the invariant
	# culture prints it with an ASCII minus whatever the machine's locale.
	powershell : Str
	powershell = "powershell"

	id_variable : Str
	id_variable = "STRIDE_ZONE_ID"

	powershell_args : List(Str)
	powershell_args = ["-NoProfile", "-NonInteractive", "-Command", "[System.TimeZoneInfo]::FindSystemTimeZoneById($env:${id_variable}).GetUtcOffset([DateTime]::UtcNow).TotalMinutes.ToString([System.Globalization.CultureInfo]::InvariantCulture)"]

	expect List.all(powershell_args, |a| !(Str.contains(a, " ")) and !(Str.contains(a, "\"")) and !(Str.contains(a, "'")))

	# PowerShell's answer, minutes east of UTC, to the offset. Only the
	# integer's own spelling reads, an optional minus and digits with no leading
	# zero, so the `date +%z` shape "-0500" cannot pass as -500 minutes; and
	# TimeZoneInfo holds every offset within 14 hours of UTC, so a number
	# beyond that is unreadable too.
	parse_minutes : Str -> Try(I64, [BadMinutes])
	parse_minutes = |raw| {
		s = Str.trim(raw)
		match I64.from_str(s) {
			Ok(n) if n >= -840 and n <= 840 and I64.to_str(n) == s => Ok(n)
			_ => Err(BadMinutes)
		}
	}

	expect parse_minutes("-360\r\n") == Ok(-360)
	expect parse_minutes("-300") == Ok(-300)
	expect parse_minutes("60") == Ok(60)
	expect parse_minutes("0") == Ok(0)
	expect parse_minutes("330") == Ok(330)
	expect parse_minutes("345") == Ok(345)
	expect parse_minutes("-570") == Ok(-570)
	expect parse_minutes("840") == Ok(840)
	expect parse_minutes("-720") == Ok(-720)
	expect parse_minutes("841") == Err(BadMinutes)
	expect parse_minutes("-841") == Err(BadMinutes)
	expect parse_minutes("") == Err(BadMinutes)
	expect parse_minutes("-") == Err(BadMinutes)
	expect parse_minutes("-0") == Err(BadMinutes)
	expect parse_minutes("+330") == Err(BadMinutes)
	expect parse_minutes("330.5") == Err(BadMinutes)
	expect parse_minutes("-0500") == Err(BadMinutes)
	expect parse_minutes("−360") == Err(BadMinutes)
	expect parse_minutes("-360 -300") == Err(BadMinutes)
	expect parse_minutes("INVALID") == Err(BadMinutes)
	expect parse_minutes("FindSystemTimeZoneById : The time zone ID was not found") == Err(BadMinutes)
}
