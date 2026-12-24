# Offline checks of init, config, auth, the first run, zones and credential safety.

import E2eKit exposing [Ctx, check!, check_near!, exit_status!, need, sfloat, sh!, sql!, stride!, stride_env!, stride_human!, stride_status!, strjq!]

E2eSetup :: [].{
	# ── init + config ────────────────────────────────────────────────────
	b_init_config! : Ctx => Try({}, _)
	b_init_config! = |ctx| {
		check!("init reports its database", Str.contains(stride!(ctx.bin, ctx.home, ["init"]), "\"database_path\""))?
		# bumped to 2 when doctor renamed ftp_configured -> ftp_derived_sports: a renamed field
		# IS a shape change, and the envelope version is how a caller detects one
		check!("summary envelope is versioned", strjq!(ctx, ["summary"], ".schema_version") == "4")?
		check!("missing-config error code", Str.contains(stride!(ctx.bin, ctx.home, ["summary"]), "missing_config"))?
		# the MACHINE message must carry the same onboarding content the human help
		# does: an agent-driven install sees only this string. It points to setup,
		# which proposes the zones, and names the two keys that store them from one
		# number, as placeholders: a number here reads as advice
		mc_out = stride!(ctx.bin, ctx.home, ["summary"])
		check!("missing-config envelope points to setup and names the keys that store the zones", Str.contains(mc_out, "run `stride setup`") and Str.contains(mc_out, "stride setup threshold_hr=<bpm>") and Str.contains(mc_out, "stride setup max_hr=<bpm>"))?
		# ...and the HUMAN help says the same, offering no number to copy
		mc_human = stride_human!(ctx.bin, ctx.home, ["summary"])
		check!("human zone help points to setup and names the keys with placeholders", Str.contains(mc_human, "Run `stride setup`") and Str.contains(mc_human, "stride setup threshold_hr=<bpm>") and Str.contains(mc_human, "stride setup max_hr=<bpm>"))?
		check!("...and offers no example value", no_example_value(mc_human) and no_example_value(mc_out))?
		# doctor's MissingConfig arm, reached here because the harness is already in exactly
		# that state — no zones set. This is the first screen a new user sees, and this check
		# is the only thing holding its wording. Pinned at the FIELD, not the
		# bare phrase: the missing_config envelope opens with the same words, so a phrase-level
		# match could be satisfied by the wrong surface.
		check!("doctor names the absent zone bounds rather than reporting a count, and the command that sets them", Str.contains(stride!(ctx.bin, ctx.home, ["doctor"]), "\"config_error\":\"hr zone bounds are not set — run `stride setup`"))?
		# ── platform failures reach the caller as the contract ────────
		#
		# A query before `stride init` must answer with an envelope and a code, not
		# a `Program exited with error: SqliteErr(CanNotOpen, …)` banner on stderr
		# and EMPTY stdout: it is the first thing a new user meets. These run
		# against throwaway HOMEs so the suite's own db is untouched.
		nodb = "${ctx.home}/nodb-probe"
		_ = sh!("rm -rf '${nodb}' && mkdir -p '${nodb}'")
		check!("a missing database is an envelope, not a banner", Str.contains(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>/dev/null"), "\"code\":\"no_database\""))?
		check!("...and says nothing on stderr", Str.trim(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>&1 >/dev/null")) == "")?
		check!("...and exits 1", stride_status!(ctx.bin, nodb, ["summary"]) == 1)?
		check!("...and humans get the same guidance in prose", Str.contains(sh!("HOME='${nodb}' '${ctx.bin}' summary 2>/dev/null"), "run `stride setup`"))?
		corrupt = "${ctx.home}/corrupt-probe"
		_ = sh!("rm -rf '${corrupt}' && mkdir -p '${corrupt}/.stride' && printf 'definitely not sqlite' > '${corrupt}/.stride/db.sqlite'")
		check!("a corrupt database is an envelope too", Str.contains(sh!("HOME='${corrupt}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>/dev/null"), "\"code\":\"corrupt_database\""))?
		check!("...naming the database it could not read", Str.contains(sh!("HOME='${corrupt}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>/dev/null"), "${corrupt}/.stride/db.sqlite is not"))?
		# A directory where the database should be is present and unopenable in
		# a folder this process may write, so the remedy is the permissions one
		# and names no sandbox, and asking whether the folder is writable leaves
		# no file in it. A folder this process may not write is the viz-link-linux
		# step headed "The command says why it cannot open a database in a
		# folder it may not write" in build.yml.
		unopenable = "${ctx.home}/unopenable-probe"
		_ = sh!("rm -rf '${unopenable}' && mkdir -p '${unopenable}/.stride/db.sqlite'")
		unopenable_out = sh!("HOME='${unopenable}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>/dev/null")
		check!("a directory at the database path is unreadable_database", Str.contains(unopenable_out, "\"code\":\"unreadable_database\""))?
		check!("...with the permissions remedy in a folder this process may write", Str.contains(unopenable_out, "check its permissions and the ownership of its directory") and !(Str.contains(unopenable_out, "sandbox")))?
		check!("...and asking whether it may write the folder leaves no file there", Str.trim(sh!("ls -A '${unopenable}/.stride'")) == "db.sqlite")?
		# the home rule off Windows: HOME decides alone, and doctor names the
		# database it opened and the variable that placed it. Windows, where
		# USERPROFILE decides, is proven by the viz-link-windows step headed
		# "The command keeps its home where the window does" in build.yml.
		check!("doctor names the database it opened", strjq!(ctx, ["doctor"], ".data.database_path") == ctx.db)?
		check!("...and the variable its home came from", strjq!(ctx, ["doctor"], ".data.home_variable") == "HOME")?
		check!("...and off Windows names no other database", strjq!(ctx, ["doctor"], ".data.other_database_path") == "")?
		check!(
			"off Windows a USERPROFILE does not move the home",
			Str.trim(sh!("HOME='${ctx.home}' USERPROFILE='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' doctor | jq -r '.data.database_path' 2>/dev/null")) == ctx.db,
		)?
		check!(
			"no HOME is the no_home envelope naming the variable, exiting 1",
			Str.trim(sh!("env -u HOME USERPROFILE='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>/dev/null | jq -r '.error.code + \" \" + .error.message'; env -u HOME '${ctx.bin}' summary >/dev/null 2>&1; echo \"exit=$?\"")) == "no_home HOME is not set; set HOME to your home directory\nexit=1",
		)?
		# the boundary must not swallow stride's OWN in-band errors, which have
		# already printed their envelope and raised Exit
		# Err(Exit(_)) MUST pass through the boundary untouched: err_out! already
		# printed the envelope and raised it, so converting it would print a second.
		# Asserting the code alone is vacuous — with the pass-through arm deleted the
		# doubled output still CONTAINS the code. Count the envelopes instead.
		_ = sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' init >/dev/null 2>&1")
		inband = sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' sync 2>/dev/null")
		check!("in-band errors still arrive as themselves", Str.contains(inband, "not_authenticated"))?
		check!("...exactly once — the boundary must not re-wrap Exit", Str.trim(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' sync 2>/dev/null | grep -c schema_version")) == "1")?
		# `backfill` is retired — `sync` is the only command that pulls data, and
		# it answers `--json` with an envelope on every path including refusal. Asserting the
		# command is GONE rather than merely unused: a dispatch left behind would still run.
		bf_gone = Str.trim(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' backfill 2>/dev/null"))
		check!("the retired backfill command is refused, with a pointer at its replacement", Str.contains(bf_gone, "usage") and Str.contains(bf_gone, "`stride sync` drains all missing streams"))?
		check!("...and it is absent from the machine command list", !(Str.contains(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' --help 2>/dev/null"), "\"backfill\"")))?
		# `basemap` is retired the same way: the window's map tab fetches its own
		# street map, so the verb answers with that pointer, at exit 1, and is
		# neither listed nor dispatched.
		bm_gone = Str.trim(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' basemap 2>/dev/null"))
		check!("the retired basemap command is refused, with a pointer at the map tab", Str.contains(bm_gone, "\"code\":\"usage\"") and Str.contains(bm_gone, "the map tab fetches its own street map") and stride_status!(ctx.bin, nodb, ["basemap"]) == 1)?
		check!("...and it is absent from the machine and human command lists", !(Str.contains(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' --help 2>/dev/null"), "\"basemap\"")) and !(Str.contains(sh!("HOME='${nodb}' '${ctx.bin}' --help 2>/dev/null"), "basemap")))?
		sync_unauth = Str.trim(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' sync 2>/dev/null"))
		check!("sync refuses in-band, as one envelope", Str.contains(sync_unauth, "not_authenticated") and List.len(Str.split_on(sync_unauth, "\n")) == 1)?
		check!("...and exits non-zero", stride_status!(ctx.bin, nodb, ["sync"]) == 1)?
		_ = sh!("mkdir -p '${ctx.home}/freshinit'")
		check!("...and init on a fresh home still succeeds", stride_status!(ctx.bin, "${ctx.home}/freshinit", ["init"]) == 0)?
		_ = sh!("rm -rf '${nodb}' '${corrupt}' '${ctx.home}/freshinit'")
		# ── exit status: the envelope is unchanged, the STATUS now carries
		# success/failure so shell callers stop reading errors as success.
		check!("an error envelope exits non-zero", stride_status!(ctx.bin, ctx.home, ["summary"]) == 1)?
		check!("an unknown command is an invocation error", stride_status!(ctx.bin, ctx.home, ["wat"]) == 1)?
		check!("...and machines get an envelope, not help text", Str.contains(stride!(ctx.bin, ctx.home, ["wat"]), "unknown_command"))?
		check!("a bare invocation asks for help, which is not an error", stride_status!(ctx.bin, ctx.home, []) == 0)?
		# ...and neither is asking for it by name — the catch-all this change
		# replaced was silently serving --help, and deleting it made help an error
		check!("--help is not an error", stride_status!(ctx.bin, ctx.home, ["--help"]) == 0)?
		check!("-h and bare help are not errors either", stride_status!(ctx.bin, ctx.home, ["-h"]) == 0 and stride_status!(ctx.bin, ctx.home, ["help"]) == 0)?
		# a REAL command with wrong arguments must not claim the command is unknown
		argerr = stride!(ctx.bin, ctx.home, ["sync", "extra"])
		check!("wrong arity on a real command is a usage error, not 'unknown'", Str.contains(argerr, "sync") and !(Str.contains(argerr, "unknown_command")))?
		# ── every machine response is an envelope ─────────────────────
		# These were the last two paths that handed a tool caller bare prose: a
		# usage error printed `usage: stride ...` as text, and a bare invocation
		# printed the whole human help screen.
		# `config get` with no key, not bare `config`, which is now the listing. The
		# form still has to exist for this to test anything, so both halves moved together.
		check!("a usage error is an envelope for machines", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get"]), "\"code\":\"usage\""))?
		check!("...and stays a plain line for humans", Str.contains(stride_human!(ctx.bin, ctx.home, ["config", "get"]), "usage: stride config") and !(Str.contains(stride_human!(ctx.bin, ctx.home, ["config", "get"]), "schema_version")))?
		# asking what stride can do is a QUESTION, not a failure: same exit 0 in
		# both modes, answered as data for machines and as the help screen for
		# humans — and `--help` is the same request, so it gets the same answer
		check!("a bare call answers with the command list, as data", strjq!(ctx, [], "[.data.commands[].name] | index(\"summary\") != null") == "true")?
		check!("--help answers identically for machines", strjq!(ctx, ["--help"], "[.data.commands[].name] | index(\"plan\") != null") == "true")?

		# ── the command table describes, it does not merely name ─────
		# A name list lets an agent enumerate and nothing more. These pin the four facts
		# it needs to CALL, and — more importantly — pin them against something other
		# than the table itself, because a table checked only against itself is a
		# restatement, not a test.
		cmdq! = |q| Str.trim(strjq!(ctx, [], q))
		check!("every form carries an argument shape", cmdq!("[.data.commands[] | select(.args == null)] | length") == "0")?
		check!("...and a schema or an explicit blank", cmdq!("[.data.commands[] | select(.schema == null)] | length") == "0")?
		# `plan add` writes and `plan` reads, which is the whole reason entries are per
		# callable FORM rather than per verb. If these ever collapse into one entry, the
		# payload starts answering `mutates` wrongly for one of them.
		check!("a verb with two forms is two entries", cmdq!("[.data.commands[].name] | (index(\"plan\") != null) and (index(\"plan add\") != null)") == "true")?
		check!("...that disagree about mutation, which is why they are separate", cmdq!("[.data.commands[] | select(.name == \"plan\") | .mutates] == [false] and [.data.commands[] | select(.name == \"plan add\") | .mutates] == [true]") == "true")?

		# Every schema a form names must EXIST. Read from the directory, so deleting a
		# schema file without updating the table fails here rather than at some caller.
		missing_schemas = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[].schema | select(. != \"\")' | sort -u | while read -r f; do [ -f schemas/v4/\"$f\" ] || echo \"$f\"; done"))
		check!("every schema a form names exists in schemas/v4", missing_schemas == "")?
		# ...and the reverse: a schema nobody claims is a payload no agent can find its
		# way to. envelope.json is the wrapper every response shares, so it is claimed by
		# all of them and named by none.
		unclaimed = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[].schema' | sort -u > /tmp/e2e-claimed.$$; ls schemas/v4 | grep -v '^envelope.json$' | while read -r f; do grep -qx \"$f\" /tmp/e2e-claimed.$$ || echo \"$f\"; done; rm -f /tmp/e2e-claimed.$$"))
		# Pinned as a VALUE, not waved through by an exclusion list: these two are reached
		# by flag rather than by subcommand — `--version` is listed under `flags`, and
		# commands.json is the schema of this very payload — so no command form names
		# them. Stating the exact set means a genuinely unclaimed schema changes the
		# string and fails, where an exclusion list would quietly absorb it.
		check!("the only schemas no command form claims are the two no SUBCOMMAND claims", unclaimed == "commands.json\nversion.json")?
		# The guard that makes the two lines above non-vacuous: if the jq produced nothing
		# at all, both comparisons are "" == "" and pass on an empty payload.
		check!("...and that pair was not comparing two empty lists", cmdq!("[.data.commands[] | select(.schema != \"\")] | length > 20") == "true")?

		# THE acceptance check: adding a command without describing it fails here.
		# Read from the PARSER, so the two are compared against each other instead of
		# the table against itself. Every arm yielding a real command contributes its
		# verb. The extraction is yield-blind, so Err(Usage) arms come along too:
		# arity-hint verbs coincide with their command's advertised verb and land in the
		# overlap, and the retired names are excluded by the value pin below — retiring
		# a command is a stated act. Verb level; the FORM level is the separate
		# comparison below, needed in both directions.
		#
		# NO PROCESS SUBSTITUTION: `sh!` spawns /bin/sh = bash 3.2 POSIX, where `<(...)`
		# is a syntax error — a `comm` written that way never runs and both comparisons
		# are "" == "", never executing once. Temp files.
		#
		# The extraction takes the FIRST LITERAL of every arm and ignores the yield:
		# keying on `=> Ok(` cannot see an arm that VALIDATES its argument (yields an
		# `if`, spans lines) — `reps` is written exactly that way and only survives
		# because a second arm contributes the same verb. Yield-blind extraction brings
		# retired names back, so the deliberately unadvertised names are pinned as a
		# VALUE below: retiring a command is a stated act, not a silent one.
		#
		# A match arm OPENS its line with the pattern's `[`, which is what separates it
		# from the `Command.parse([...])` calls in the expects further down the same
		# file — anchoring is the whole reason those hundreds of probe invocations do
		# not read as parser arms. Comments are stripped first, so a commented-out arm
		# cannot feed a verb in either. The character class is [A-Za-z0-9_-], not
		# [a-z-], so an arm named `zone2` or `power_curve` is visible. Whitespace inside
		# the pattern is tolerated, so the scan does not depend on how an arm is laid
		# out. LC_ALL=C for collation.
		verbs_dir = "${ctx.home}/.verbs"
		parser_verbs = "sed 's/#.*//' src/cli/Command.roc | grep -oE '^[[:space:]]*\\[[[:space:]]*\"[A-Za-z0-9_-]+\"' | sed 's/.*\"\\([A-Za-z0-9_-]*\\)\"/\\1/' | grep -v '^-' | grep -vx help | LC_ALL=C sort -u"
		spec_verbs = "HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[].name | split(\" \")[0]' | LC_ALL=C sort -u"
		_ = sh!("rm -rf '${verbs_dir}' && mkdir -p '${verbs_dir}' && ${parser_verbs} > '${verbs_dir}/parser' && ${spec_verbs} > '${verbs_dir}/spec'")
		# `backfill` and `basemap` and nothing else. They are the arms that answer a name
		# with a pointer instead of a command, so they must NOT be advertised — and
		# pinning them as a value means another undescribed command changes this string
		# and fails, where a filter rule would have quietly absorbed it.
		undescribed = Str.trim(sh!("LC_ALL=C comm -23 '${verbs_dir}/parser' '${verbs_dir}/spec' | tr '\\n' ' '"))
		check!("the parser accepts nothing the table omits, beyond deliberately retired names (got: ${undescribed})", undescribed == "backfill basemap")?
		unparsed = Str.trim(sh!("LC_ALL=C comm -13 '${verbs_dir}/parser' '${verbs_dir}/spec' | tr '\\n' ' '"))
		check!("...and every described command is one the parser accepts (extra: ${unparsed})", unparsed == "")?
		# The two empty answers above hold on two empty lists too, so the lists are
		# compared with each other: every verb the table declares is in the overlap,
		# and the table declares at least one.
		overlap = Str.trim(sh!("LC_ALL=C comm -12 '${verbs_dir}/parser' '${verbs_dir}/spec' | wc -l | tr -d ' '"))
		spec_verbs_n = Str.trim(sh!("wc -l < '${verbs_dir}/spec' | tr -d ' '"))
		check!("...and the two lists genuinely overlap on every verb the table declares (overlap ${overlap}, table ${spec_verbs_n})", overlap == spec_verbs_n and spec_verbs_n != "0")?
		_ = sh!("rm -rf '${verbs_dir}'")

		# ...and the HUMAN help names every command the table declares. `help_text`
		# is a hand-maintained string literal in main.roc while the JSON help is
		# generated from `Command.specs`, so nothing structural keeps them together:
		# a command can reach the parser and the JSON help while the human help
		# omits it. Matched on the command as a WHOLE WORD, not the whole usage
		# line: the help spells its arguments differently, and a SUBSTRING match is
		# vacuous for a short name that another word contains.
		help_dir = "${ctx.home}/.helpnames"
		spec_names = "HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' --help 2>/dev/null | jq -r '.data.commands[].name' | LC_ALL=C sort -u"
		human_help = "HOME='${ctx.home}' '${ctx.bin}' --help 2>/dev/null"
		_ = sh!("rm -rf '${help_dir}' && mkdir -p '${help_dir}' && ${spec_names} > '${help_dir}/spec' && ${human_help} > '${help_dir}/human'")
		# Fail-closed: an empty extraction on either side would make the loop below vacuous.
		help_sizes = Str.trim(sh!("wc -l < '${help_dir}/spec' | tr -d ' '"))
		help_forms = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' --help 2>/dev/null | jq -r '.data.commands | length'"))
		check!("the help-name probe read every form of a non-empty command table (read ${help_sizes}, table ${help_forms})", help_sizes == help_forms and help_sizes != "0")?
		missing_from_help = Str.trim(sh!("while IFS= read -r c; do [ \"\$c\" = 'viz tick' ] && continue; grep -qw -- \"\$c\" '${help_dir}/human' || printf '%s ' \"\$c\"; done < '${help_dir}/spec'"))
		check!("every command in the table but the test seam viz tick is named in `stride --help` (missing: ${missing_from_help})", missing_from_help == "")?
		_ = sh!("rm -rf '${help_dir}'")

		# The sub-form direction. `unknown_command` was the wrong discriminator (only an
		# unknown FIRST token produces it), so renaming a sub-form went undetected —
		# invoke each multi-word form WITH its declared required arguments and require
		# an answer that is not `usage`.
		# Run against a DISCARDED COPY: two of the three forms write, and probing
		# ctx.home inserted the suite's first planned_sessions row, colliding with a
		# stray-write guard far below (it passed by luck — the probe landed on a
		# date the next add revised in place). An INITIALISED copy, not a bare temp dir:
		# an empty HOME answers `no_database` to everything, which is also not usage,
		# and the check would pass on nothing.
		sub_probe = "${ctx.home}/.sub-probe"
		_ = sh!("rm -rf '${sub_probe}' && mkdir -p '${sub_probe}' && cp -R '${ctx.home}/.stride' '${sub_probe}/.stride'")
		subform_cmds = "jq -r '.data.commands[] | select(.name | test(\" \")) | [.name] + [.args[] | select(.required) | .name | if test(\"YYYY-MM-DD\") then \"${ctx.d1}\" else \"1\" end] | join(\" \")'"
		bad_forms = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | ${subform_cmds} | { while read -r line; do code=$(HOME='${sub_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] && echo \"$line\"; done; true; } | tr '\\n' ' '"))
		check!("every multi-word form the table names is one the parser reaches (bad: ${bad_forms})", bad_forms == "")?
		n_multi = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[].name | select(test(\" \"))] | length'"))
		n_probed = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | ${subform_cmds} | wc -l | tr -d ' '"))
		check!("...and every multi-word form was probed (${n_probed} of ${n_multi})", n_probed == n_multi and n_multi != "0")?
		_ = sh!("rm -rf '${sub_probe}'")

		# parser->table at the FORM level: every two-literal arm the parser has must be
		# accounted for — as a multi-word form name, or as a literal argument of its
		# verb (the table models `week all` as `week`'s optional literal and `plan add`
		# as its own form, so no rule guesses). The leftover is pinned as a VALUE: a new
		# entry there means a real sub-form was added without a table entry.
		pair_dir = "${ctx.home}/.pairs"
		# The arm's FULL leading literal run, not its first two: a capture fixed at two
		# literals sets the depth rather than removing it, so an arm like
		# `["plan", "add", "bulk", p]` would contribute only `plan add` — already
		# accounted for — and hide a real three-token form. Anchored at the line's
		# opening `[` for the same reason the verb extraction above is.
		parser_pairs = "sed 's/#.*//' src/cli/Command.roc | grep -oE '^[[:space:]]*\\[[[:space:]]*\"[A-Za-z0-9_-]+\"([[:space:]]*,[[:space:]]*\"[A-Za-z0-9_-]+\")+' | sed 's/^[[:space:]]*\\[[[:space:]]*//; s/\"//g; s/[[:space:]]*,[[:space:]]*/ /g' | grep ' ' | LC_ALL=C sort -u"
		# Enum placeholders are EXPANDED, so `<asc|desc>` accounts for `progress asc` and
		# `progress desc`. Without that they landed in the leftover list and the comment called
		# them "not commands" — but `["progress", "asc"] => Ok(...)` dispatches, so they are
		# commands the jq simply could not match. The list was conflating "not a command" with
		# "a command this extraction cannot see", and hard-coding the second as excused.
		table_pairs = "HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '(.data.commands[] | select(.name|test(\" \")) | .name), (.data.commands[] | . as $c | .args[]? | .name | (if test(\"^<\") then (if test(\"[|]\") then (ltrimstr(\"<\")|rtrimstr(\">\")|split(\"|\")[]) else empty end) else . end) | select(test(\"^[A-Za-z0-9_-]+$\")) | \"\\($c.name) \\(.)\")' | LC_ALL=C sort -u"
		_ = sh!("rm -rf '${pair_dir}' && mkdir -p '${pair_dir}' && ${parser_pairs} > '${pair_dir}/parser' && ${table_pairs} > '${pair_dir}/table'")
		unaccounted = Str.trim(sh!("LC_ALL=C comm -23 '${pair_dir}/parser' '${pair_dir}/table' | tr '\\n' '|'"))
		# One leftover: the `plan all` arm, which is not a command — it answers with a
		# pointer to `week all`. The enum expansion accounts for the sort hints.
		check!("every sub-form the parser has is accounted for, bar the `plan all` pointer (got: ${unaccounted})", unaccounted == "plan all|")?
		# Non-zero, not a literal count: a literal moves whenever the accounting does, and its
		# failure cannot say which direction to look. What this guards is that the accounted side produced
		# SOMETHING, so the comm above is not comparing against an empty file.
		check!("...and the table accounted for some of them, so that was not a comparison against nothing", Str.trim(sh!("wc -l < '${pair_dir}/table' | tr -d ' '")) != "0")?
		# The REVERSE direction. `comm -23` is parser-minus-table, so a token the
		# TABLE invents is invisible to it: giving `week` an `opt("recent")`
		# advertises a literal a user is told to type verbatim and the parser
		# refuses, with nothing failing. This pins that set as empty, names the
		# offender, and needs no bump when a command is added.
		_ = sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | . as $c | .args[]? | select(.name|test(\"^<\")|not) | \"\\($c.name) \\(.name)\"' | LC_ALL=C sort -u > '${pair_dir}/literals'")
		unaccepted = Str.trim(sh!("LC_ALL=C comm -23 '${pair_dir}/literals' '${pair_dir}/parser' | tr '\\n' '|'"))
		check!("every literal argument the table advertises is one the parser accepts (got: ${unaccepted})", unaccepted == "")?
		check!("...and there were literal arguments to check", Str.trim(sh!("wc -l < '${pair_dir}/literals' | tr -d ' '")) != "0")?
		_ = sh!("rm -rf '${pair_dir}'")

		_ = sh!("rm -rf '${pair_dir}'")
		# The fixture must be untouched by the probe above — that is the property the earlier
		# version broke, so it is asserted rather than assumed.
		check!("...leaving the fixture's session log empty, as it was", Str.trim(sql!(ctx.db, "SELECT count(*) FROM planned_sessions;")) == "0")?

		# `mutates` CHECKED AGAINST BEHAVIOUR, not trusted: every form declaring
		# mutates:false runs against a copy and the database CONTENTS must not move.
		# Contents, not file bytes — WAL mode lets a committed write leave db.sqlite
		# byte-identical and land in the -wal sidecar, so hash `sqlite3 .dump`.
		#
		# Arguments come from the TABLE'S OWN `args`, one filler per required
		# argument: a blanket filler makes most forms a wrong arity, rejected before
		# dispatch, and the hash comparison then measures nothing. A wrong-TYPE
		# filler is rejected like an arity error (`reps 1` answers "not a date"); a
		# wrong-VALUE one still exercises the handler (`activity 1` reaching
		# activity_not_found has run it, which is the point).
		#
		# The probe database is SEEDED, not just copied: this block runs before the
		# fixture scenarios, and a command that writes only when there is data
		# cannot be caught on an empty database (`rate` finds no activity there and
		# returns). One activity closes that.
		ro_probe = "${ctx.home}/.ro-probe"
		_ = sh!("rm -rf '${ro_probe}' && mkdir -p '${ro_probe}' && cp -R '${ctx.home}/.stride' '${ro_probe}/.stride'")
		_ = sql!("${ro_probe}/.stride/db.sqlite", "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr) VALUES (1,'ro probe','Ride','${ctx.d1}T10:00:00Z',3600,20000,180,180,140);")
		# FROM THE TABLE, not from the placeholder TEXT: re-deriving a value per
		# shape here disagreed with `just schema-check`, so the safety proof and the
		# executed invocation were not the same call — the whole point.
		# `select(.example != "")` on required args: an empty example is `<activity_id>`,
		# whose value comes from the data; those forms drop out of the sweep rather than
		# being invoked with a guess — the boundary the type records.
		fillers = "jq -r '.data.commands[] | select(.mutates == false) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | [.name] + [.args[] | select(.required) | .example] | join(\" \")'"
		dirty = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | ${fillers} | while read -r line; do before=$(sqlite3 '${ro_probe}/.stride/db.sqlite' .dump | shasum | cut -d' ' -f1); HOME='${ro_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line >/dev/null 2>&1; after=$(sqlite3 '${ro_probe}/.stride/db.sqlite' .dump | shasum | cut -d' ' -f1); [ \"$before\" = \"$after\" ] || echo \"$line\"; done; true"))
		check!("every form declaring mutates:false leaves the database contents unmoved", dirty == "")?
		# The guard that matters: how many forms REACHED their handler — counting the jq
		# list reports green on a sweep where every invocation bounced off the parser.
		# Compared to the OTHER COUNT from the same run, not a literal: a literal's natural
		# repair (edit the number) removes the guard. Two counts
		# cannot be reconciled that way, and a new read-only command needs no edit. The
		# loop names the forms that did not arrive.
		stalled = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | ${fillers} | { while read -r line; do code=$(HOME='${ro_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] && echo \"$line\"; done; true; } | tr '\\n' ' '"))
		declared_ro = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[] | select(.mutates == false)] | length'"))
		check!("...and every read-only form actually reached its handler (stalled: ${stalled})", stalled == "")?
		check!("...with ${declared_ro} of them declared, and at least one to sweep", declared_ro != "0")?

		# COMMENTS STRIPPED FIRST: these grep the source, and a doc comment naming
		# `Http.send!` would make a module read as one that reaches the network.
		# `network` against the SOURCE, not against itself: Http.send! is the only way
		# out of the machine. It lives in three functions: two in Strava.roc (token
		# exchange, bearer GET), reachable from auth, setup (a code exchange, and the
		# bare walk's first sync) and sync, and one in OpenMeteo.roc (the forecast and
		# the place search), reachable from sync, setup's place step, `weather` and
		# `weather place` — so that is what the table must say. Each is handed to
		# src/net's Client.at! rather than called, so every request passes the seam
		# check that refuses a non-loopback test base before anything is sent.
		check!("the network set is exactly auth, setup, sync and the two weather forms", cmdq!("[.data.commands[] | select(.network) | .name] | sort") == "[\n  \"auth\",\n  \"setup\",\n  \"sync\",\n  \"weather\",\n  \"weather place\"\n]")?
		check!("...and Strava is still reachable from exactly two call sites", Str.trim(sh!("sed 's/#.*//' src/cli/Strava.roc | grep -c 'Http.send!'")) == "2")?
		check!("...and Open-Meteo from exactly one", Str.trim(sh!("sed 's/#.*//' src/cli/OpenMeteo.roc | grep -c 'Http.send!'")) == "1")?
		check!("...each handed to Client.at!, the seam check, rather than called", Str.trim(sh!("for f in src/cli/Strava.roc src/cli/OpenMeteo.roc; do printf '%s/%s/%s ' $(sed 's/#.*//' $f | grep -c 'Http.send!') $(sed 's/#.*//' $f | grep -cF '|req| Http.send!(req, {})') $(sed 's/#.*//' $f | grep -c 'Client.at!('); done")) == "2/2/2 1/1/1")?
		check!("...with no other module able to reach one", Str.trim(sh!("for f in src/cli/*.roc; do sed 's/#.*//' $f | grep -q 'Http.send!' && printf '%s ' $f; done")) == "src/cli/OpenMeteo.roc src/cli/Strava.roc")?
		# `interactive` the same way: Stdin is what blocking on a human looks like. It is
		# read in three places. The auth flow reads a pasted code from whoever is at the
		# terminal, and bare `setup` reads its prompts the same way. `strength import -`
		# reads stdin only because its caller passed `-`, so what arrives there is what
		# the caller piped, and the form is not interactive. All three reads are pinned,
		# so a fourth is a deliberate edit here and a decision about the `interactive`
		# column.
		check!("the interactive set is exactly auth and setup", cmdq!("[.data.commands[] | select(.interactive) | .name] | sort") == "[\n  \"auth\",\n  \"setup\"\n]")?
		check!("...and stdin is read from exactly one place in each of three modules", Str.trim(sh!("for f in src/cli/Strava.roc src/cli/Import.roc src/cli/Setup.roc; do sed 's/#.*//' $f | grep -c 'Stdin\\.'; done | tr '\\n' ' '")) == "1 1 1")?
		check!("...which are the only modules that read it", Str.trim(sh!("for f in src/cli/*.roc; do sed 's/#.*//' $f | grep -q 'Stdin\\.' && printf '%s ' $f; done")) == "src/cli/Import.roc src/cli/Setup.roc src/cli/Strava.roc")?
		# The mutation-proof for the sweep itself: a form that DOES write, run the same way,
		# must be caught. `plan add` is declared mutates:true so it is not in the sweep, and
		# it is chosen over `rate` because it writes unconditionally — `rate` depends on the
		# fixture holding the activity id it is given, which makes a silent no-op possible
		# and would leave this proof asserting nothing.
		rate_before = Str.trim(sh!("sqlite3 '${ro_probe}/.stride/db.sqlite' .dump | shasum | cut -d' ' -f1"))
		_ = sh!("HOME='${ro_probe}' STRIDE_FORMAT=json '${ctx.bin}' plan add '${ctx.d2}' endurance 'ro probe' 'ro probe' >/dev/null 2>&1")
		rate_after = Str.trim(sh!("sqlite3 '${ro_probe}/.stride/db.sqlite' .dump | shasum | cut -d' ' -f1"))
		check!("...and the sweep's method detects a write, so passing it means something", rate_before != rate_after)?
		_ = sh!("rm -rf '${ro_probe}'")

		check!("-h and help answer the same way", strjq!(ctx, ["-h"], ".data.commands | length > 0") == "true" and strjq!(ctx, ["help"], ".data.commands | length > 0") == "true")?
		check!("...and all four stay exit 0", stride_status!(ctx.bin, ctx.home, []) == 0 and stride_status!(ctx.bin, ctx.home, ["--help"]) == 0 and stride_status!(ctx.bin, ctx.home, ["-h"]) == 0 and stride_status!(ctx.bin, ctx.home, ["help"]) == 0)?
		check!("humans still get the help screen", Str.contains(stride_human!(ctx.bin, ctx.home, []), "USAGE") and !(Str.contains(stride_human!(ctx.bin, ctx.home, []), "schema_version")))?
		check!("...and still exits non-zero", stride_status!(ctx.bin, ctx.home, ["sync", "extra"]) == 1)?
		# the FLAG path owns the exit code too (the re-exec wrapper): without
		# Err(Exit(child_code)) the parent collapses every child status to 1 and
		# stacks a platform banner on the child's own message. This check is the
		# only guard on that arm.
		check!("an error through --json propagates the child's status", stride_status!(ctx.bin, ctx.home, ["--json", "activity", "99999999"]) == 1)?
		# (a db-free success: at this point in the fixture almost every query is
		# legitimately an error, and --version exercises the same re-exec path)
		check!("...and success through --json still exits 0", stride_status!(ctx.bin, ctx.home, ["--json", "--version"]) == 0)?
		check!("...with no platform banner stacked on the envelope", Str.contains(stride!(ctx.bin, ctx.home, ["--json", "activity", "99999999"]), "activity_not_found"))?
		_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z1_max", "123"])
		_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z2_max", "153"])
		_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z3_max", "168"])
		_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z4_max", "183"])
		# the "" arm: no activities yet, so TSB is unknown and analyze must say so
		# honestly — form_state "" (absent), never a fabricated band id
		check!("analyze form_state is honestly empty pre-data", strjq!(ctx, ["analyze"], ".data.form_state == \"\" and .data.tsb_known == false") == "true")?
		Ok({})
	}

	# ── auth without creds: setup guidance, not a raw MissingEnv crash ────
	b_auth! : Ctx => Try({}, _)
	b_auth! = |ctx| {
		# mirror the bash: unset any real creds (env -u) and feed EOF on stdin
		out = sh!("env -u STRAVA_CLIENT_ID -u STRAVA_CLIENT_SECRET HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' auth < /dev/null")
		check!("credless auth gives setup guidance, naming `stride setup`", Str.contains(out, "missing_client_creds") and Str.contains(out, "run `stride setup`"))?
		# ...and SYNC does too: `MissingEnv` surfaces from `get_valid_token!`'s
		# refresh branch, and credless sync must answer with the same remedy as
		# `auth!`, not `internal_error … please open an issue` for a state one
		# `stride setup` fixes. (`internal_error` is universal, so that envelope
		# would validate.) Asserted on the CODE explicitly — the remedy text
		# is shared with the auth arm, so wording alone would pass if the catch-all
		# quoted it. Staged, because the path needs tokens PRESENT and creds ABSENT:
		# with no tokens sync short-circuits at not_authenticated and never reaches
		# the refresh. An EXPIRED token is what forces it. Reachable state: a db
		# authed before the creds were persisted, or a partial restore.
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_access_token','stale'),('strava_refresh_token','r'),('strava_expires_at','1'); DELETE FROM config WHERE key IN ('strava_client_id','strava_client_secret');")
		sync_out = sh!("env -u STRAVA_CLIENT_ID -u STRAVA_CLIENT_SECRET STRIDE_API_BASE=http://127.0.0.1:1 HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' sync")
		check!("credless sync gives the same setup guidance, not internal_error", Str.contains(sync_out, "\"code\":\"missing_client_creds\"") and !(Str.contains(sync_out, "internal_error")))?
		# ...and names WHICH credential — the property the boundary arm depends on.
		# `"STRAVA_CLIENT_ID not set"`, not the bare name: the space before `not set`
		# ties the match to the interpolated name rather than to any mention of it.
		# Independent of the code check above: under arm-removal the message carries no
		# `... not set`, so this fails on its own. (`check!` is ?-chained — the first
		# failure aborts, so the two mutations each report exactly one FAIL.)
		check!("...and names the variable the caller has to set", Str.contains(sync_out, "STRAVA_CLIENT_ID not set"))?
		# ...and `sync` DECLARES the code it can now raise. Same construct as `load`'s
		# guard, because nothing else catches it: dropping `missing_client_creds`
		# from sync's `error_codes` left `just test`, `just command-claims` and `just
		# schema-check` all green. The two schema directions are DECLARED->CONTRACT and
		# CONTRACT->DECLARED, and the code stays attributed via `auth`, so both remain satisfied
		# while `sync` emits something it does not declare.
		check!("...and `sync` DECLARES the code it can raise", Str.contains(strjq!(ctx, ["--help"], "[.data.commands[] | select(.name == \"sync\") | .error_codes[]]"), "missing_client_creds"))?
		_ = sql!(ctx.db, "DELETE FROM config WHERE key IN ('strava_access_token','strava_refresh_token','strava_expires_at');")
		# ── with creds present, auth reaches the paste prompt and then hits EOF —
		# `stdin_closed`, the code whose purpose is telling an UNATTENDED caller there
		# was no terminal, so the one most likely to be parsed rather than read.
		# stdout ALONE, deliberately: `sh!` merges streams elsewhere in this file, which
		# would hide the defect (the bytes were always present, on the wrong channel).
		# 2>/dev/null is what makes this check able to fail.
		creds = "env STRAVA_CLIENT_ID=e2e-id STRAVA_CLIENT_SECRET=e2e-secret STRIDE_API_BASE=http://127.0.0.1:1 HOME='${ctx.home}'"
		auth_stdout = Str.trim(sh!("${creds} STRIDE_FORMAT=json '${ctx.bin}' auth < /dev/null 2>/dev/null"))
		check!("auth --json puts nothing but the envelope on stdout", Str.starts_with(auth_stdout, "{") and Str.ends_with(auth_stdout, "}"))?
		# ...and it is ONE line, which `starts_with {` alone does not establish: a
		# prompt written without a newline puts the envelope on its row and the
		# whole thing still ends in `}`. This is what `| tail -1 | jq` depends on.
		check!("...on one line, so `tail -1 | jq` parses it", Str.trim(sh!("${creds} STRIDE_FORMAT=json '${ctx.bin}' auth < /dev/null 2>/dev/null | wc -l | tr -d ' '")) == "1")?
		check!("...carrying the code that says why", Str.contains(auth_stdout, "stdin_closed"))?
		check!("...and it survives jq, which is the whole point", Str.trim(sh!("${creds} STRIDE_FORMAT=json '${ctx.bin}' auth < /dev/null 2>/dev/null | tail -1 | jq -r '.error.code' 2>&1")) == "stdin_closed")?
		# the prose is not DELETED, only moved — a human running --json still needs to know
		# what to paste. Asserting its presence on stderr is what separates "moved" from
		# "suppressed", and a fix that just dropped the lines would pass every check above.
		auth_stderr = sh!("${creds} STRIDE_FORMAT=json '${ctx.bin}' auth < /dev/null 2>&1 1>/dev/null")
		check!("...while the paste instructions moved to stderr rather than vanishing", Str.contains(auth_stderr, "Copy the whole address") and Str.contains(auth_stderr, "code:"))?
		# HUMAN mode is unchanged: the instructions are this command's primary output there,
		# so they stay on stdout. Without this, "move the prose to stderr" unconditionally
		# would pass everything above and leave `stride auth` printing nothing to a human.
		auth_human = sh!("${creds} STRIDE_FORMAT=human '${ctx.bin}' auth < /dev/null 2>/dev/null")
		check!("...and human mode still prints the instructions on stdout", Str.contains(auth_human, "Copy the whole address"))?
		# ...as LINES, which `Str.contains` cannot see. Writing human mode with
		# `Stdout.write!` instead of `Stdout.line!` welds the whole screen into one
		# string — the authorize URL fused to the `2)` that follows it, so the
		# manual fallback the flow depends on is not even selectable as a URL.
		# Presence on a channel and legibility are different properties.
		#
		# EXACT, not a floor: a floor leaves mutants alive in the slack. Welding
		# only the second instruction block gives one line fewer, and turning
		# `human_write!`'s human branch into `Stdout.line!` — which takes the prompt
		# off the row the user types on — gives one more. This is a fixed block of
		# prose, not a growing tally, so the count changes only when someone edits
		# the screen, which is exactly when a look is wanted.
		check!("...as separate lines, not one welded string, and not one line more", Str.trim(sh!("${creds} STRIDE_FORMAT=human '${ctx.bin}' auth < /dev/null 2>/dev/null | wc -l | tr -d ' '")) == "8")?
		check!("...with the authorize URL alone on its own line, since it is the manual fallback", Str.trim(sh!("${creds} STRIDE_FORMAT=human '${ctx.bin}' auth < /dev/null 2>/dev/null | grep -c '^   https://www.strava.com/oauth/authorize' | tr -d ' '")) == "1")?
		# ...and the instruction numbered 1 comes first. The exact line count pins welding and
		# splitting and says nothing about ORDER: swapping the two numbered blocks keeps it at
		# 8, keeps the URL alone on its line, keeps every `contains` true — and puts "Click
		# Authorize in the browser tab that just opened (URL below if it didn't)" BELOW the URL
		# it points at.
		check!("...and the steps are in order, which a line count cannot see", Str.starts_with(Str.trim(sh!("${creds} STRIDE_FORMAT=human '${ctx.bin}' auth < /dev/null 2>/dev/null | head -1")), "1) "))?
		# ── the browser gate itself, in BOTH directions: `just test` must
		# open no browser tab, and a real user must get one.
		#
		# A stub `open` on PATH in a throwaway dir, touching a marker. `open` is
		# what `open_browser!` tries first and it succeeds, so `xdg-open` is never
		# reached.
		stub = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		_ = sh!("printf '#!/bin/sh\\ntouch \"${stub}/opened\"\\n' > '${stub}/open'; chmod +x '${stub}/open'")
		# Each probe reports the marker AND a word proving the binary actually ran, because
		# "no browser opened" is also what a command that never started looks like. The first
		# cut single-quoted `PATH="${stub}:$PATH"`, so sh took `$PATH` literally, `env` was not
		# on the path, the invocation failed — and the loopback probe passed anyway, on exactly
		# that vacuity. The real-base probe failing is the only reason it was noticed.
		check!("a loopback token endpoint opens no browser — nothing on this machine is authorizing", Str.trim(sh!("rm -f '${stub}/opened'; PATH=\"${stub}:$PATH\" ${creds} '${ctx.bin}' auth < /dev/null 2>&1 | grep -qi 'stdin closed' && { [ -e '${stub}/opened' ] && echo opened || echo quiet; } || echo 'auth did not run'")) == "quiet")?
		# ...and `localhost`, the OTHER spelling the gate accepts. Every other base the
		# suite uses is `127.0.0.1`, the mock instances in the justfile and the one above,
		# so this check is the only guard on the `localhost` disjunct: without it, a mock
		# base spelled `localhost`, which `api_base_allowed` permits, opens a browser tab
		# per run.
		check!("...and the localhost spelling of loopback too, which no fixture otherwise uses", Str.trim(sh!("rm -f '${stub}/opened'; PATH=\"${stub}:$PATH\" env STRAVA_CLIENT_ID=e2e-id STRAVA_CLIENT_SECRET=e2e-secret STRIDE_API_BASE=http://localhost:1 HOME='${ctx.home}' '${ctx.bin}' auth < /dev/null 2>&1 | grep -qi 'stdin closed' && { [ -e '${stub}/opened' ] && echo opened || echo quiet; } || echo 'auth did not run'")) == "quiet")?
		# ...and the half that matters more, because the inversion passed everything else: a
		# REAL base must still open one. Without this, "never open a browser" is green.
		check!("...while a real base still does, which is the whole flow", Str.trim(sh!("rm -f '${stub}/opened'; PATH=\"${stub}:$PATH\" env STRAVA_CLIENT_ID=e2e-id STRAVA_CLIENT_SECRET=e2e-secret HOME='${ctx.home}' '${ctx.bin}' auth < /dev/null 2>&1 | grep -qi 'stdin closed' && { [ -e '${stub}/opened' ] && echo opened || echo quiet; } || echo 'auth did not run'")) == "opened")?
		# ...and the xdg-open FALLBACK. The b_auth! invocations all use the loopback base,
		# so the gate returns early for them, and probe 2 supplies a working `open`, so
		# nothing else in the suite reaches this arm on any platform, and it is the arm
		# carrying the documented hang hazard.
		#
		# A stub `open` that EXITS 1 drives it, with no PATH surgery beyond what is already
		# here — `open_browser!` tries `open` first and falls through on Err.
		_ = sh!("printf '#!/bin/sh\\nexit 1\\n' > '${stub}/open'; printf '#!/bin/sh\\ntouch \"${stub}/xdg\"\\n' > '${stub}/xdg-open'; chmod +x '${stub}/open' '${stub}/xdg-open'")
		# The stub is touched by a process this command SPAWNS, so its appearance
		# is concurrent with the command's own exit: a fixed sleep is a race whose
		# margin any change to startup cost can erase. Poll to a ceiling instead -
		# the assertion is unchanged, only the waiting is.
		check!("...and a failing `open` falls through to xdg-open, the arm nothing else reaches", Str.trim(sh!("rm -f '${stub}/xdg'; PATH=\"${stub}:$PATH\" env STRAVA_CLIENT_ID=e2e-id STRAVA_CLIENT_SECRET=e2e-secret HOME='${ctx.home}' '${ctx.bin}' auth < /dev/null 2>&1 | grep -qi 'stdin closed' && { i=0; while [ $i -lt 50 ] && [ ! -e '${stub}/xdg' ]; do sleep 0.1; i=$((i+1)); done; [ -e '${stub}/xdg' ] && echo fellthrough || echo quiet; } || echo 'auth did not run'")) == "fellthrough")?
		_ = sh!("rm -rf '${stub}'")
		Ok({})
	}

	# ── power zones: watt ranges from the DERIVED ride FTP (190, from b_seed_analyze!'s
	# 200W stream). Runs after seed+analyze so a derived FTP exists. ──────────────────────
	# ── the first run: every message a new athlete meets before setup has run
	# points to `stride setup`. Each state lives in a throwaway HOME: no database
	# at all, a database with nothing in it, and one holding a single ride. A
	# ride stored with no Strava account connected is what `stride import`
	# leaves, so there the zones remedy names the one heart rate setup takes
	# at any step rather than bare setup, whose first steps are Strava's. No
	# Strava client credential is in the environment, and the API base is a port
	# nothing listens on, so no check can reach the network.
	b_first_run! : Ctx => Try({}, _)
	b_first_run! = |ctx| {
		run = |home, args| "env -u STRAVA_CLIENT_ID -u STRAVA_CLIENT_SECRET HOME='${home}' STRIDE_API_BASE=http://127.0.0.1:1 STRIDE_FORMAT=human '${ctx.bin}' ${args}"
		none = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		nodb = sh!("${run(none, "summary")} 2>/dev/null")
		check!("no database: the message points to `stride setup`, which creates it", Str.contains(nodb, "run `stride setup`: it creates the database"))?
		check!("...and the envelope keeps its code", Str.contains(sh!("${run(none, "summary --json")} 2>/dev/null"), "\"code\":\"no_database\""))?
		help = sh!("${run(none, "--help")} 2>/dev/null")
		check!("the help's first-run stanza names `stride setup`, not a hand-run auth", Str.contains(help, "Run `stride setup` in a terminal") and !(Str.contains(help, "STRAVA_CLIENT_ID=")))?
		_ = sh!("rm -rf '${none}'")
		empty = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		_ = stride!(ctx.bin, empty, ["init"])
		one = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		_ = stride!(ctx.bin, one, ["init"])
		_ = sql!("${one}/.stride/db.sqlite", "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr,max_hr) VALUES (7590,'first ride','Ride','${ctx.d1}T07:00:00Z',3600,30000.0,140,176);")
		state! = |label, home| {
			sync = sh!("${run(home, "sync")} 2>/dev/null")
			check!("${label}: sync before Strava is connected points to `stride setup`", Str.contains(sync, "run `stride setup`") and !(Str.contains(sync, "`stride auth`")))?
			check!("${label}: ...and keeps the code not_authenticated", Str.contains(sh!("${run(home, "sync --json")} 2>/dev/null"), "\"code\":\"not_authenticated\""))?
			zones_said = if (label == "one ride") "Give one heart rate" else "Run `stride setup`"
			summary = sh!("${run(home, "summary")} 2>/dev/null")
			check!("${label}: summary with no zones points to `stride setup`, offering no example value", Str.contains(summary, zones_said) and no_example_value(summary))?
			plan = sh!("${run(home, "plan")} 2>/dev/null")
			check!("${label}: plan with no zones says the same", Str.contains(plan, zones_said) and no_example_value(plan))?
			said = sh!("${run(home, "setup")} </dev/null 2>&1")
			rc = exit_status!("${run(home, "setup")} </dev/null >/dev/null 2>&1")
			check!("${label}: setup with no terminal exits non-zero (${rc}) and says how to run it", rc != "0" and Str.contains(said, "Run it in a terminal window") and Str.contains(said, "`stride setup --json`") and !(Str.contains(said, "`stride auth`")))?
			closed = sh!("${run(home, "setup")} <&- 2>&1")
			closed_rc = exit_status!("${run(home, "setup")} <&- >/dev/null 2>&1")
			check!("${label}: ...and with stdin closed outright, the same rather than internal_error (${closed_rc})", closed_rc != "0" and Str.contains(closed, "Run it in a terminal window") and !(Str.contains(closed, "unhandled failure")))?
			Ok({})
		}
		state!("empty database", empty)?
		state!("one ride", one)?
		# the help's one-number form stores the zones with no Strava connection
		# at all, which is the state an athlete who loaded an export is in
		keyed = sh!("${run(empty, "setup max_hr=180 --json")} 2>/dev/null | jq -r '.data.next_step'")
		check!("the zone help's own command stores the zones before any Strava step", Str.trim(keyed) == "strava_app" and Str.trim(sql!("${empty}/.stride/db.sqlite", "SELECT value FROM config WHERE key='hr_z4_max';")) != "")?
		# the walk stopped mid-way, at the zones it proposes from the ride, meets
		# the same end of input
		_ = sql!("${one}/.stride/db.sqlite", "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','1'),('strava_client_secret','shh'),('strava_access_token','a'),('strava_refresh_token','r'),('strava_expires_at','9999999999'),('timezone','America/Chicago'),('last_sync_epoch','1');")
		mid = sh!("${run(one, "setup")} </dev/null 2>&1")
		mid_rc = exit_status!("${run(one, "setup")} </dev/null >/dev/null 2>&1")
		check!("one ride: setup at the zones step with no terminal exits non-zero (${mid_rc}) and says how to run it", mid_rc != "0" and Str.contains(mid, "heart rate") and Str.contains(mid, "Run it in a terminal window") and !(Str.contains(mid, "`stride auth`")))?
		_ = sh!("rm -rf '${empty}' '${one}'")
		# at the authorize step the walk would open the browser and wait on a
		# loopback listener for the redirect: with no terminal it stops before
		# either. The API base is Strava's own, since a loopback one opens no
		# browser at all, but nothing reaches it: no step before the code makes
		# a request, and `open` and `xdg-open` are stubs that record a call.
		auth = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		_ = stride!(ctx.bin, auth, ["init"])
		_ = sql!("${auth}/.stride/db.sqlite", "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','e2e-id'),('strava_client_secret','e2e-secret');")
		_ = sh!("mkdir -p '${auth}/stub'; for p in open xdg-open; do printf '#!/bin/sh\\ntouch \"${auth}/opened\"\\n' > '${auth}/stub/'$p; chmod +x '${auth}/stub/'$p; done")
		at_auth = "env -u STRAVA_CLIENT_ID -u STRAVA_CLIENT_SECRET -u STRIDE_API_BASE -u SSH_CONNECTION -u SSH_TTY PATH=\"${auth}/stub:$PATH\" HOME='${auth}' STRIDE_FORMAT=human perl -e 'alarm 30; exec @ARGV' '${ctx.bin}' setup"
		auth_rc = exit_status!("${at_auth} </dev/null >'${auth}/out' 2>&1")
		auth_out = sh!("cat '${auth}/out'; [ -e '${auth}/opened' ] && echo BROWSER-OPENED")
		check!("setup at the authorize step with no terminal exits 1 (${auth_rc}) before opening a browser", auth_rc == "1" and Str.contains(auth_out, "Run it in a terminal window") and !(Str.contains(auth_out, "BROWSER-OPENED")))?
		# ...and the human screen a key=value call prints there names no payload field
		keyed_human = sh!("${run(auth, "setup threshold_hr=150")} 2>/dev/null")
		check!("a human setup call answers in plain words, naming no payload field", Str.contains(keyed_human, "next: authorize") and Str.contains(keyed_human, "Run `stride setup` in a terminal") and !(Str.contains(keyed_human, "authorize_url")))?
		_ = sh!("rm -rf '${auth}'")
		Ok({})
	}

	# true when no zone key or setup key in `s` is followed by a number: a value
	# printed beside a key reads as advice
	no_example_value : Str -> Bool
	no_example_value = |s| {
		keys = ["threshold_hr=", "max_hr=", "hr_z1_max ", "hr_z2_max ", "hr_z3_max ", "hr_z4_max "]
		digits = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"]
		!(List.any(keys, |k| List.any(digits, |d| Str.contains(s, "${k}${d}"))))
	}

	b_pz! : Ctx => Try({}, _)
	b_pz! = |ctx| {
		check!("zones has 7 power zones", strjq!(ctx, ["zones"], ".data.zones | length") == "7")?
		check_near!("zones z4 lo ~173 (FTP 190)", sfloat(strjq!(ctx, ["zones"], ".data.zones[3].lo_w")), 172.9, 1.0)?
		check_near!("zones z4 hi ~200 (FTP 190)", sfloat(strjq!(ctx, ["zones"], ".data.zones[3].hi_w")), 199.5, 1.0)?
		check!("zones z1 opens at 0", strjq!(ctx, ["zones"], ".data.zones[0].lo_w") == "0")?
		check!("zones z7 open above (hi 0)", strjq!(ctx, ["zones"], ".data.zones[6].hi_w") == "0")?
		Ok({})
	}

	# ── config set/get: local key-value store. FTP keys are REFUSED (ADR 0005 — derived from
	# power history, never configured). Everything else round-trips except two classes:
	# validated keys reject malformed values (exponent zone bounds, an out-of-range or signed
	# utc_offset_minutes), asserted in this function; and secret keys store but read back
	# redacted, asserted in b_cred_safety! rather than here. ──────────────────────────────
	b_config_ftp! : Ctx => Try({}, _)
	b_config_ftp! = |ctx| {
		# FTP is DERIVED (ADR 0005): setting it must be refused, not silently
		# stored. A confirmation such as "ftp_ride = 195" would confirm a value the
		# engine never reads.
		set_out = stride!(ctx.bin, ctx.home, ["config", "set", "ftp_ride", "195"])
		check!("setting a derived key is refused", Str.contains(set_out, "derived_key"))?
		check!("refusal explains where FTP comes from", Str.contains(set_out, "power history"))?
		check!("reading a derived key is refused too", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "ftp_ride"]), "derived_key"))?
		# a numeric key is validated at the WRITE. Narrowing only the READ made
		# `config set hr_z1_max 1.18e2` succeed, echo back, and then report missing_config --
		# a stored value that parses nowhere, which is the same trap as one read nowhere.
		# `utc_offset_minutes +330` is the silent version: read back as UTC instead of +05:30.
		check!("a numeric key refuses exponent notation at set time", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "hr_z1_max", "1.18e2"]), "bad_value"))?
		# "+330" parses as an integer elsewhere but the READ in Db.roc does not accept it,
		# which is why the refusal has to live at the write.
		# the write gate must accept exactly what the READ can parse. It checked syntax only,
		# so an overflowing but well-formed integer stored fine and then failed every read --
		# a value permanently ignored, which is the trap this gate exists to prevent. Only the
		# INT side is pinned: I64 overflows at 19 digits, which a human can fat-finger, while
		# F64 needs 300+ and a literal that long says nothing a reader would learn from.
		check!("a value too large for the reader is refused at the write", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "utc_offset_minutes", "99999999999999999999"]), "bad_value"))?
		check!("...and refuses a leading +, which this narrowing would otherwise coalesce to 0", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "utc_offset_minutes", "+330"]), "bad_value"))?
		check!("...while the plain forms still store", strjq!(ctx, ["config", "set", "hr_z1_max", "118.5"], ".data.value") == "118.5")?
		check!("...and a free-text key is untouched by the rule", strjq!(ctx, ["config", "set", "timezone", ctx.tz], ".data.value") == ctx.tz)?
		# what the coach panel runs takes one of its four programs, by name
		check!("coach_agent refuses a program it does not name", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "coach_agent", "gemini"]), "bad_value"))?
		check!("...and stores one it does", strjq!(ctx, ["config", "set", "coach_agent", "codex"], ".data.value") == "codex")?
		check!("...Antigravity's among them, by its command", strjq!(ctx, ["config", "set", "coach_agent", "agy"], ".data.value") == "agy")?
		_ = stride!(ctx.bin, ctx.home, ["config", "unset", "coach_agent"])
		# whether the coach resumes its last conversation is on or off
		check!("coach_resume refuses a value but on and off", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "coach_resume", "no"]), "bad_value"))?
		check!("...and stores off", strjq!(ctx, ["config", "set", "coach_resume", "off"], ".data.value") == "off")?
		_ = stride!(ctx.bin, ctx.home, ["config", "unset", "coach_resume"])
		# whether the athlete's Workouts are lifting is on or off
		check!("workout_is_lifting refuses a value but on and off", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "workout_is_lifting", "yes"]), "bad_value"))?
		check!("...and stores on", strjq!(ctx, ["config", "set", "workout_is_lifting", "on"], ".data.value") == "on")?
		_ = stride!(ctx.bin, ctx.home, ["config", "unset", "workout_is_lifting"])
		# a LEGACY row -- written by SQL, as one written before the write-side
		# validation existed would be -- must be reported, not coalesced. `+330` parsed fine
		# on both compiler pins, so this is exactly what an athlete could have stored.
		_ = sql!(ctx.db, "DELETE FROM config WHERE key='timezone'; INSERT OR REPLACE INTO config VALUES ('utc_offset_minutes','+330');")
		check!("an unreadable stored offset is named, not silently UTC", Str.contains(strjq!(ctx, ["doctor"], ".data.time"), "not a whole number"))?
		check!("...and it fails time_ok rather than passing as a UTC setting", strjq!(ctx, ["doctor"], ".data.time_ok") == "false")?
		_ = sql!(ctx.db, "UPDATE config SET value='-300' WHERE key='utc_offset_minutes';")
		check!("...while a readable one still resolves", Str.contains(strjq!(ctx, ["doctor"], ".data.time"), "fixed offset -05:00"))?
		# an unreadable HR zone is NOT missing_config: the key is present and config get
		# echoes it, so telling the athlete to set it sends them to the wrong place
		_ = sql!(ctx.db, "DELETE FROM config WHERE key='utc_offset_minutes'; UPDATE config SET value='1.18e2' WHERE key='hr_z1_max';")
		check!("an unreadable zone bound says unreadable, not missing", Str.contains(stride!(ctx.bin, ctx.home, ["analyze"]), "unreadable_config"))?
		# ...and doctor's GLOBAL-key arm, the third of its three, reached from the same state.
		# `plan` exits 1 here; doctor degrades and names the key, which is the asymmetry the
		# schema describes.
		check!("doctor degrades on an unreadable GLOBAL zone key too", Str.contains(stride!(ctx.bin, ctx.home, ["doctor"]), "hr_z1_max is set to '1.18e2'"))?
		_ = sql!(ctx.db, "UPDATE config SET value='118' WHERE key='hr_z1_max';")
		# the PER-SPORT variant: an unreadable override silently used the global ceiling, so
		# the athlete's sport zones were ignored with nothing to see. Absent still falls back
		# -- that is designed -- so the next two lines pin both halves.
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO config VALUES ('hr_z2_max_soccer','1.5e2');")
		check!("an unreadable per-sport zone is refused, not silently globalised", Str.contains(stride!(ctx.bin, ctx.home, ["analyze"]), "unreadable_config"))?
		_ = sql!(ctx.db, "DELETE FROM config WHERE key='hr_z2_max_soccer';")
		check!("...while an ABSENT per-sport zone still falls back to the global", Str.contains(stride!(ctx.bin, ctx.home, ["analyze"]), "\"computed\":"))?
		_ = stride!(ctx.bin, ctx.home, ["config", "set", "timezone", ctx.tz])

		# the trap this closes: a db from before FTP was derived still holds an ftp_ride row.
		# Setting is refused, so only a LEGACY row can exist — and it must not be echoed back.
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('ftp_ride','999');")
		legacy = stride!(ctx.bin, ctx.home, ["config", "get", "ftp_ride"])
		check!("a LEGACY stored value is not echoed", !(Str.contains(legacy, "999")))?
		check!("legacy read explains why", Str.contains(legacy, "derived_key"))?
		_ = sql!(ctx.db, "DELETE FROM config WHERE key='ftp_ride';")

		# a configurable key still round-trips normally
		# config set success is now a JSON envelope for tools (matching the refusal path) —
		# assert the envelope, and the human line separately
		check!("config set emits the JSON envelope", strjq!(ctx, ["config", "set", "timezone", ctx.tz], ".data.value") == ctx.tz)?
		check!("config set human line", Str.contains(stride_human!(ctx.bin, ctx.home, ["config", "set", "timezone", ctx.tz]), "timezone = ${ctx.tz}"))?
		check!("value stored + read back (human)", Str.trim(stride_human!(ctx.bin, ctx.home, ["config", "get", "timezone"])) == ctx.tz)?
		# ── explicit format flags: the flag beats the environment, works in
		# any argv position, last flag wins. stride_env! pins STRIDE_FORMAT so each
		# check is a real precedence fight. STRIDE_FORMAT is the ONLY
		# environment input to the mode — no other variable, whatever a harness
		# exports, may produce machine output.
		#
		# `env -u`, not the stride_env! helper: Cmd.env can only SET, and
		# STRIDE_FORMAT="" lands in the Ok arm of json_mode! and short-circuits
		# before any fallback, so a fallback on another variable (AGENT, which this
		# check sets) could not fail the check.
		ambient_sh = "env -u STRIDE_FORMAT AGENT=1 CI=true TERM=dumb CLAUDECODE=1 HOME='${ctx.home}' '${ctx.bin}' config get timezone"
		check!("no ambient variable selects JSON", !(Str.contains(sh!(ambient_sh), "schema_version")))?
		check!("...only the flag does, with the environment saying nothing", Str.contains(sh!("${ambient_sh} --json"), "schema_version"))?
		check!("--json beats STRIDE_FORMAT=human", Str.contains(stride_env!(ctx.bin, ctx.home, ["config", "get", "timezone", "--json"], [("STRIDE_FORMAT", "human")]), "schema_version"))?
		check!("--human beats STRIDE_FORMAT=json", !(Str.contains(stride_env!(ctx.bin, ctx.home, ["config", "get", "timezone", "--human"], [("STRIDE_FORMAT", "json")]), "schema_version")))?
		check!("flag position is free (before the subcommand)", Str.contains(stride_env!(ctx.bin, ctx.home, ["--json", "config", "get", "timezone"], [("STRIDE_FORMAT", "human")]), "schema_version"))?
		check!("last flag wins", Str.contains(stride_env!(ctx.bin, ctx.home, ["config", "get", "timezone", "--human", "--json"], [("STRIDE_FORMAT", "human")]), "schema_version"))?
		check!("args survive the strip (value intact)", Str.contains(stride_env!(ctx.bin, ctx.home, ["config", "get", "timezone", "--json"], [("STRIDE_FORMAT", "human")]), ctx.tz))?
		# `--` ends flag parsing, proven by ROUND TRIP rather than by absence: the
		# literal "--json" must land in the database as the skip reason, and the
		# requested format must survive the escape. Asserting only that the output is
		# neither JSON nor the config value passes against help text, and would pass
		# with `--` unimplemented.
		term_sess = Str.trim(strjq!(ctx, ["plan", "add", "2099-06-06", "endurance", "terminator probe", "r"], ".data.id"))
		term_out = stride_env!(ctx.bin, ctx.home, ["--json", "skip", term_sess, "--", "--json"], [("STRIDE_FORMAT", "human")])
		check!("`--` protects a literal flag argument", Str.trim(sql!(ctx.db, "SELECT COALESCE(skipped_reason,'') FROM planned_sessions WHERE id = ${term_sess};")) == "--json")?
		check!("...and the requested format still wins", Str.contains(term_out, "schema_version"))?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${term_sess};")
		check!("config get json value", strjq!(ctx, ["config", "get", "timezone"], ".data.value") == ctx.tz)?
		# `nope` is not a key stride reads, and that is a different fact from
		# "this key is empty". Answering `not_set` for both would read as "the key
		# is fine, just empty" and send the reader to `config set nope <value>` — a
		# write nothing ever reads back. The pair below separates them, and BOTH
		# halves are load-bearing: the `unknown_key` check alone passes if
		# `known_key` returns False for everything, and the `not_set` check alone
		# passes if it returns True for everything.
		check!("config get unknown_key error on a key stride does not read", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "nope"]), "unknown_key"))?
		# ...and a key it DOES read, spelled right, is not swept in with it. `strava_reads_day`
		# is recognised and unwritten on this fixture, so this is the recognised-but-unset half
		# with no setup of its own.
		check!("...while a recognised key with no value is still not_set", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "strava_reads_day"]), "not_set"))?
		# the per-sport zone family is a PATTERN, not a listed name — `hr_z2_max_ride` is never
		# written anywhere in the source, so a known-key set built by grepping for literals
		# would reject it and break a form the engine actually supports (ReportHealth counts
		# these with `key GLOB 'hr_z[1-4]_max_?*'`).
		check!("...and a per-sport zone override is recognised, not unknown", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "hr_z2_max_ride"]), "not_set"))?
		# a secret has to be recognised too: the read path REDACTS it, and it can only redact a
		# key it admits exists. Answering unknown_key here would leak that judgement instead.
		check!("...and a secret is recognised (redaction needs the key to exist)", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "strava_access_token"]), "not_set"))?
		# ...but a TYPO of one is not. `known_key` borrowing `is_secret` fails here:
		# that `_token`/`_secret` suffix rule is deliberately fail-OPEN so an
		# unlisted future secret is still redacted — so every misspelling of a credential key
		# would answer "(not set)", the case this pins, in the family where
		# following that advice means pasting a real secret under a key nothing reads.
		check!("...while a TYPO of a secret is not recognised", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "strava_acess_token"]), "unknown_key"))?
		# ...and the same for the zone family, whose pattern must be exactly
		# `hr_z[1-4]_max_?*`; a looser `starts_with("hr_z") and contains("_max")` lets typos in.
		check!("...and a mistyped zone key is not recognised either", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "hr_z1_maxx"]), "unknown_key") and Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "hr_z9_max"]), "unknown_key"))?
		# ── the WRITE half. Guarding only `config get` is worse than guarding neither: the
		# CLI would confirm a write and then deny the key existed. Both verbs, one predicate.
		check!("config set refuses an unknown key rather than storing it", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "timezon", "America/Chicago"]), "unknown_key"))?
		check!("...and stores nothing, so get and set cannot disagree", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM config WHERE key = 'timezon';")) == "0")?
		check!("...while a real key still writes", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "hr_z2_max_ride", "155"]), "hr_z2_max_ride"))?
		# ...and it can be REMOVED, which is the case this pins: `config set
		# hr_z2_max_ride ""` answered `bad_value` (numeric_key calls `hr_z*` Decimal),
		# so sqlite3 was the only way to drop a per-sport override — and setting it to
		# the global value instead PINS the number, stopping later global changes from
		# propagating.
		# The MESSAGE is asserted on the branch that distinguishes it from a global
		# bound: both are zone keys, and one sentence for both ("stride will fall back
		# to its default") is true for one and false for the other.
		unset_out = stride!(ctx.bin, ctx.home, ["config", "unset", "hr_z2_max_ride"])
		check!("a per-sport override can be REMOVED, which `config set <key> \"\"` could not do", Str.contains(unset_out, "\"removed\":true"))?
		check!("...and the row is gone, not emptied", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM config WHERE key = 'hr_z2_max_ride';")) == "0")?
		# Stored first: an absent key takes the not-stored branch, so the message under
		# test would never render and the check would assert the global-bound wording
		# against "was not stored".
		_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z3_max_ride", "165"])
		check!("...and it says the global applies again, not that a default does", Str.contains(stride_human!(ctx.bin, ctx.home, ["config", "unset", "hr_z3_max_ride"]), "global bound applies"))?
		# ...and the CLIENT-credential branch: `strava_client_id` must not fall to
		# the catch-all, whose "will re-fetch it as needed" is false for it — the
		# next sync asks the user to supply it by hand — and must say what its
		# sibling says. Both members are asserted, because the two are routed
		# separately.
		_ = stride!(ctx.bin, ctx.home, ["config", "set", "strava_client_id", "probe-id"])
		check!("removing a client credential says the user must supply it, not that stride will", Str.contains(stride_human!(ctx.bin, ctx.home, ["config", "unset", "strava_client_id"]), "until you supply it again"))?
		_ = stride!(ctx.bin, ctx.home, ["config", "set", "strava_client_secret", "probe-secret"])
		check!("...and its sibling says the same thing", Str.contains(stride_human!(ctx.bin, ctx.home, ["config", "unset", "strava_client_secret"]), "until you supply it again"))?
		# ...and the SESSION credential that is not a secret: `strava_expires_at` is
		# the third member of the trio `auth` writes in one statement, but
		# `secret_keys` holds two (a timestamp is deliberately not redacted), and that
		# gap put it on the catch-all. `Strava.roc` reads it through the same
		# `token_field!` that maps a missing row to NotAuthed, so removing it breaks
		# sync exactly as removing the token does.
		# Probed in a scratch HOME: dropping this key in the shared fixture would leave
		# the suite's auth state at whatever the probe ended on.
		expires_msg = Str.trim(sh!("h=$(mktemp -d); mkdir -p $h/.stride; HOME=$h '${ctx.bin}' config set strava_expires_at 1 >/dev/null 2>&1; HOME=$h '${ctx.bin}' config unset strava_expires_at 2>&1 | head -1"))
		check!("removing the session expiry says stride is no longer authenticated, as removing the token does", Str.contains(expires_msg, "no longer authenticated"))?
		# ...and the per-sport branch's OTHER half. "the global bound applies to this sport
		# again" is true only when a global bound exists; with none set, `summary` and `analyze`
		# answer `missing_config`, which is the opposite of a fallback. The check above pins the
		# PRESENT case against the fixture, which sets all four globals; a fresh HOME has none,
		# so the two together cover both sides of the condition rather than one.
		no_global_msg = Str.trim(sh!("h=$(mktemp -d); mkdir -p $h/.stride; HOME=$h '${ctx.bin}' config set hr_z2_max_ride 155 >/dev/null 2>&1; HOME=$h '${ctx.bin}' config unset hr_z2_max_ride 2>&1 | head -1"))
		check!("...and with no global set it says so, instead of promising a fallback that is not there", Str.contains(no_global_msg, "no global bound is set"))?
		# ── The routing table itself, ENUMERATED from `Config.plain_keys` +
		# `core.ConfigKeys.secret_keys` rather than named here: a hand-written check can only
		# name keys its author thought of, and the member that is missed is by
		# definition the one nobody thought of.
		#
		# `probed` is asserted, not just `unrouted`: if the awk range stops
		# matching, the loop runs zero times and `unrouted=0` is the same answer a
		# fully-routed build gives. The extraction is `"[^\"]*"`, which has no
		# alphabet to be wrong about: a character class without digits would drop a
		# member carrying one before `probed` counted it, and dropping one while
		# adding none leaves the count where it was. `config set` discards its exit
		# code, and a key never stored answers "was not stored, so there was nothing
		# to remove" — no routing sentence, scored as ROUTED — so `unseeded` is
		# asserted at 0: the probe must prove it could speak before its silence
		# counts.
		unset_sweep = Str.trim(sh!("h=$(mktemp -d); mkdir -p $h/.stride; { awk '/plain_keys = \\[/,/\\]/' src/cli/Config.roc; awk '/secret_keys = \\[/,/\\]/' src/core/ConfigKeys.roc; } | grep -o '\"[^\"]*\"' | tr -d '\"' > $h/keys; n=0; u=0; z=0; while read -r k; do n=$((n+1)); case \"$k\" in units) v=metric;; strength_log_weight) v=total;; trace_layers) v=none;; coach_panel) v=on;; coach_agent) v=shell;; coach_resume) v=off;; workout_is_lifting) v=on;; *) v=7;; esac; HOME=$h '${ctx.bin}' config set \"$k\" \"$v\" >/dev/null 2>&1; m=$(HOME=$h '${ctx.bin}' config unset \"$k\" 2>&1 | head -1); case \"$m\" in *'starts refusing'*) u=$((u+1));; esac; case \"$m\" in *'was not stored'*) z=$((z+1));; esac; done < $h/keys; echo \"probed=$n unrouted=$u unseeded=$z\""))
		check!("every LISTED config key reaches a routed `config unset` branch, enumerated from Config.roc", unset_sweep == "probed=30 unrouted=0 unseeded=0")?
		_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z2_max_ride", "155"])
		# ── bare `config` lists what is set. Its first job is answering "which config do I
		# have?", which nothing did; its second is being the source `just schema-check` fills
		# `config get <key>` from, so that recipe can no longer skip on a stale literal.
		conf_list = strjq!(ctx, ["config"], "[.data.keys[].key] | join(\",\")")
		check!("bare config lists the key just written", Str.contains(conf_list, "hr_z2_max_ride"))?
		check!("...and the timezone the harness set", Str.contains(conf_list, "timezone"))?
		# a listing that returns every key regardless of value would pass the two checks above
		check!("...but not a key with no row", !(Str.contains(conf_list, "last_sync_epoch")))?
		# ...and not a key whose ROW EXISTS but is empty, which is a different
		# filter (`WHERE COALESCE(value,'') <> ''`) and the only check on it: every
		# other key here is either present-with-a-value or absent entirely. An empty
		# row is exactly what `config get` calls `not_set`, so listing it would make
		# the two commands contradict each other.
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('utc_offset_minutes', '');")
		check!("...nor a key whose row exists but holds no value", !(Str.contains(strjq!(ctx, ["config"], "[.data.keys[].key] | join(\",\")"), "utc_offset_minutes")))?
		check!("...which is the same key config get calls not_set, so the two agree", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "utc_offset_minutes"]), "not_set"))?
		_ = sql!(ctx.db, "DELETE FROM config WHERE key = 'utc_offset_minutes';")
		# VALUES are never in the listing — a listing that carried them would be one command
		# dumping every secret, going around the redaction `config get` enforces per key
		conf_raw = stride!(ctx.bin, ctx.home, ["config"])
		check!("...and no values, so it cannot become a credential dump", !(Str.contains(conf_raw, "America/")))?
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('strava_access_token', 'sekrit-e2e');")
		conf_sec = stride!(ctx.bin, ctx.home, ["config"])
		check!("...naming a set secret without printing it", Str.contains(conf_sec, "strava_access_token") and Str.contains(conf_sec, "\"redacted\":true") and !(Str.contains(conf_sec, "sekrit-e2e")))?
		# ── rows the binary does not read are MARKED, not hidden. Filtering them instead
		# makes a leftover (`config set timezon x` once succeeded) unreadable,
		# unwritable AND unlistable — visible only to sqlite3. For an issue about a row nothing
		# reads, turning a visible dead row into an invisible one is the wrong direction.
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('timezon', 'left over from before #254'), ('ftp_ride', '243');")
		check!("...while a row for a key stride does not read is SHOWN, marked unrecognised", strjq!(ctx, ["config"], "[.data.keys[] | select(.key == \"timezon\") | .status] | join(\",\")") == "unrecognised")?
		# ...and the derived family gets its own marker rather than being lumped in. These are
		# the rows most likely to be on a real database, and `config get` has a better answer
		# for them than "unrecognised" — this is the listing agreeing with that answer.
		check!("...and a derived key is marked derived, not unrecognised", strjq!(ctx, ["config"], "[.data.keys[] | select(.key == \"ftp_ride\") | .status] | join(\",\")") == "derived")?
		check!("...while a key the user sets is marked settable", strjq!(ctx, ["config"], "[.data.keys[] | select(.key == \"timezone\") | .status] | join(\",\")") == "settable")?
		# ...and stride's OWN bookkeeping is a fourth state, not lumped in with the user's.
		# The listing marked all twelve read keys the same, so a reader could not tell which
		# four were theirs — while the `unknown_key` refusal beside it drew exactly that line.
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('last_sync_epoch', '1700000000');")
		check!("...and stride's own bookkeeping is marked managed, not settable", strjq!(ctx, ["config"], "[.data.keys[] | select(.key == \"last_sync_epoch\") | .status] | join(\",\")") == "managed")?
		# ...and the human line carries the marker too, so the terminal reader sees
		# it. THREE arms: with only two, swapping the un-marked branch from
		# `settable` to `derived` passes while the derived rows lose their marker
		# and every settable key gains a noise suffix.
		conf_human = stride_human!(ctx.bin, ctx.home, ["config"])
		check!("...and the human listing marks an unrecognised row", Str.contains(conf_human, "timezon  (unrecognised, stride does not read it)"))?
		check!("...and a derived one", Str.contains(conf_human, "ftp_ride  (derived from your power history)"))?
		check!("...and leaves a settable key unmarked, which is what makes a marker mean anything", Str.contains(conf_human, "\ntimezone\n") or Str.starts_with(conf_human, "timezone\n"))?
		# ...and a marked row can be REMOVED, which is what makes marking honest:
		# refusing every write left a leftover unreachable — unreadable, unwritable,
		# unlistable — with sqlite3 the only way out.
		#
		# `config unset`, not `config set <key> ""`: that gesture meant THREE things by
		# key class (removal / bad_value / an empty WRITE that left a token row reading
		# as SET, costing sync a request to be told 401), and its removal payload
		# failed config.json's required `value`. One verb, one shape, own schema.
		# It DELETES rather than storing "": `numeric_key` calls `hr_z*` Decimal so an
		# empty value was refused, and `Analyze.load_config!` requires every `hr_z*`
		# key to parse as F64, so an empty row does not sit inert — it kills analyze.
		check!("...and clearing an unrecognised row is allowed", Str.contains(stride!(ctx.bin, ctx.home, ["config", "unset", "timezon"]), "\"removed\":true"))?
		check!("...which DELETES it rather than emptying it, so nothing can choke on the row", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM config WHERE key = 'timezon';")) == "0")?
		check!("...and it reaches the zone misspellings, which an empty write could not", Str.contains(stride!(ctx.bin, ctx.home, ["config", "unset", "hr_z1_maxx"]), "\"removed\""))?
		# ...and the DERIVED family, which `is_derived` refuses on set but unset must
		# reach. Those are the rows the schema itself calls most likely to be on a real
		# database.
		check!("...and a derived row, which derived_key refused before it", Str.contains(stride!(ctx.bin, ctx.home, ["config", "unset", "ftp_ride"]), "\"removed\":true"))?
		check!("...leaving it gone rather than emptied", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM config WHERE key = 'ftp_ride';")) == "0")?
		# ...while it is not an ENTRANCE. An empty write was `INSERT OR REPLACE`, so
		# `config set qwertyuiop ""` CREATED a row for a key that never existed — invisible in
		# the listing, unreadable by `config get`. The CLI could manufacture exactly the class
		# of row the marking exists to expose.
		check!("...and removing a key that was never there creates nothing", Str.contains(stride!(ctx.bin, ctx.home, ["config", "unset", "qwertyuiop"]), "\"removed\":false"))?
		check!("...and really creates nothing", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM config WHERE key = 'qwertyuiop';")) == "0")?
		check!("...while a NON-empty write to an unrecognised key is still refused", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "timezon", "again"]), "unknown_key"))?
		# ...and an empty value is refused for EVERY key class, not just the ones stride
		# reads.
		check!("...and an empty value is refused for EVERY key class now, pointing at the verb that removes", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "hr_z1_max", ""]), "config unset hr_z1_max") and Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "timezon", ""]), "config unset timezon"))?
		# `SELECT value`, not `COUNT(*)`. The count cannot see a VALUE, so it passes
		# on a build where the refusal ALSO writes `value=''`, leaving the row
		# reading `hr_z1_max|`.
		check!("...and it leaves the row it refused to write alone, value intact", Str.trim(sql!(ctx.db, "SELECT COALESCE(value,'(null)') FROM config WHERE key = 'hr_z1_max';")) != "" and Str.trim(sql!(ctx.db, "SELECT COALESCE(value,'(null)') FROM config WHERE key = 'hr_z1_max';")) != "(null)")?
		# ── the two cell shapes `Sqlite.str` cannot decode, both reachable because
		# `value` is TEXT with no NOT NULL and TEXT affinity converts INTEGER and REAL
		# but not blobs. Each answered `internal_error` about a fault that is entirely
		# the data, and each made `config get` disagree with the listing.
		# NULL is the half the first CAST missed: `CAST(NULL AS TEXT)` is still NULL,
		# so only the COALESCE closes it — dropping it from Db.config_get! was green.
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('utc_offset_minutes', NULL);")
		check!("a NULL config cell reads as not_set, not as an engine bug", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "utc_offset_minutes"]), "not_set"))?
		check!("...and the listing agrees it is not set", strjq!(ctx, ["config"], "[.data.keys[] | select(.key == \"utc_offset_minutes\")] | length") == "0")?
		_ = sql!(ctx.db, "UPDATE config SET value = X'00FF' WHERE key = 'utc_offset_minutes';")
		check!("...and a BLOB cell reports as data rather than an unhandled failure", !(Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "utc_offset_minutes"]), "internal_error")))?
		check!("...which the listing also shows, so the two cannot disagree", strjq!(ctx, ["config"], "[.data.keys[] | select(.key == \"utc_offset_minutes\")] | length") == "1")?
		_ = sql!(ctx.db, "DELETE FROM config WHERE key = 'utc_offset_minutes';")
		# SORTED, which the schema states in prose and only this check validates.
		# schema-check takes the first settable-or-managed entry as its filler, so
		# an unsorted listing makes that filler depend on SQLite's rowid order. This
		# is the only guard on `ORDER BY key`.
		check!("...and the listing is sorted, which schema-check's filler choice depends on", strjq!(ctx, ["config"], "[.data.keys[].key] == ([.data.keys[].key] | sort)") == "true")?
		_ = sql!(ctx.db, "DELETE FROM config WHERE key IN ('hr_z2_max_ride', 'strava_access_token', 'timezon', 'ftp_ride', 'last_sync_epoch', 'hr_z1_maxx');")
		# delete the row rather than storing "" — not because they differ (Db.roc collapses
		# both to NoTz, and doctor reports the same UTC fallback for each; that equivalence
		# is pinned in b_doctor!) but because an absent row is the state a fresh install is
		# actually in.
		_ = sql!(ctx.db, "DELETE FROM config WHERE key='timezone';")
		# ...and ASSERT the absent path, which nothing did before: the DELETE sat as the last
		# statement of this function with no observation of its effect, so it proved nothing
		# while still changing the clock for every check that followed. With no timezone and
		# no utc_offset_minutes, doctor must report the UTC fallback rather than an error.
		check!("absent timezone falls back to UTC, not an error", Str.contains(strjq!(ctx, ["doctor"], ".data.time"), "UTC") and strjq!(ctx, ["doctor"], ".data.time_ok") == "true")?
		# ...then put it back, because the harness is anchored to ${tz}: an absent row
		# leaves the binary on UTC and the two disagree for the rest of the run.
		_ = stride!(ctx.bin, ctx.home, ["config", "set", "timezone", ctx.tz])
		Ok({})
	}

	# ── credential safety: secrets never surface, db is owner-only ────────
	b_cred_safety! : Ctx => Try({}, _)
	b_cred_safety! = |ctx| {
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_access_token','SECRETVAL123');")
		sec_out = stride!(ctx.bin, ctx.home, ["config", "get", "strava_access_token"])
		check!("secret key reports redacted", Str.contains(sec_out, "\"redacted\":true"))?
		check!("secret VALUE never appears", !(Str.contains(sec_out, "SECRETVAL123")))?
		# the SET path must not leak either: it must not echo the raw value back
		set_sec = stride!(ctx.bin, ctx.home, ["config", "set", "strava_client_secret", "SETSECRET456"])
		check!("set never echoes a secret", !(Str.contains(set_sec, "SETSECRET456")))?
		check!("set reports redacted", Str.contains(set_sec, "redacted"))?
		check!("secret was still stored", Str.trim(sql!(ctx.db, "SELECT value FROM config WHERE key='strava_client_secret';")) == "SETSECRET456")?
		perms = Str.trim(sh!("stat -c '%a' '${ctx.db}' 2>/dev/null || stat -f '%Lp' '${ctx.db}' 2>/dev/null"))
		check!("db is chmod 600", perms == "600")?
		# The WAL sidecar holds recently written pages, and the write just above put the Strava
		# client secret in one of them — so it needs the same protection as the db itself. The
		# directory is the real guarantee (nobody else can traverse into 0700), which is why it
		# is hardened BEFORE the schema runs and can create these files.
		dperms = Str.trim(sh!("stat -c '%a' '${ctx.home}/.stride' 2>/dev/null || stat -f '%Lp' '${ctx.home}/.stride' 2>/dev/null"))
		check!("the .stride directory is chmod 700", dperms == "700")?
		# "absent" is a real, correct outcome: SQLite removes the -wal file when the
		# last connection closes cleanly, so this cannot demand the file exist. Say
		# which case ran rather than defaulting a missing file to "600", which would
		# pass while checking nothing.
		wperms = Str.trim(sh!("if [ -f '${ctx.db}-wal' ]; then stat -c '%a' '${ctx.db}-wal' 2>/dev/null || stat -f '%Lp' '${ctx.db}-wal' 2>/dev/null; else echo absent; fi"))
		check!("the WAL sidecar is chmod 600 when present", wperms == "600" or wperms == "absent")?
		Ok({})
	}
}
