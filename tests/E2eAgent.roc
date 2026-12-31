# Offline checks of every command's payload against its schema, and of the coach's
# loop through plan, complete and adherence.

import E2eKit exposing [Ctx, check!, lacks!, sh!, sql!, str_to_i64, stride!, stride_human!, strjq!]

E2eAgent :: [].{

	## The `schema` field's VALUE, checked by running each form. Its own scenario, and
	## registered LATE, because it has to run where the fixture has data: sitting inside
	## b_init_config! it validated only the seven commands that succeed on an empty database,
	## and neither `zones` nor `stats` was among them — so pointing either at the wrong existing
	## schema passed.
	b_command_schemas! : Ctx => Try({}, _)
	b_command_schemas! = |ctx| {
		# Not merely that the file exists — both prior checks pass with `zones` pointed at
		# activities.json. Of the six fields, `schema` was the purely asserted one, and
		# a wrong-but-existing filename looks exactly like a right one.
		# Driven from the TABLE, so the value is verified by the same act that
		# validates the payload; only argument-free forms that succeed are validated
		# (an error envelope conforms to no success schema).
		# READ-ONLY and OFFLINE, both stated: filtering on `mutates` alone excludes the
		# networked forms only because auth and sync both write today — and the first
		# version swept in `init` and `sync`, one writing to the fixture, one reaching
		# for the network from the offline driver.
		schema_mismatch = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.schema != \"\") | select(.mutates == false) | select(.network == false) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | \"\\([.name] + [.args[] | select(.required) | .example] | join(\" \"))\\t\\(.schema)\"' | while IFS=$'\\t' read -r n sc; do out=$(HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' $n 2>/dev/null); echo \"$out\" | jq -e '.data' >/dev/null 2>&1 || continue; bad=$(echo \"$out\" | jq '.data' | jq -n -r --slurpfile schema schemas/v4/$sc -f tools/validate.jq 2>&1 | head -1); [ -z \"$bad\" ] || echo \"$n->$sc\"; done | tr '\\n' ' '"))
		check!("every form's payload conforms to the schema the TABLE names for it (bad: ${schema_mismatch})", schema_mismatch == "")?
		# ...and that loop validated a real number of forms rather than skipping them
		# all: `validated != "0"` cannot see 15 selected vs 13 validated, and the
		# `|| continue` drops any erroring form, so its schema goes unverified. FOUR
		# legitimate skips, pinned by NAME rather than absorbed into a count: `viz`
		# (its payload exists only after a window publish, and b_viz_caps! drops its
		# seeded tables so this driver stays in the window-never-ran state), `reps`
		# (no detected intervals here), `tte 300` (no CP fit) and `tte pace 4:10/km
		# Run` (no CS fit). Both tte forms are validated with a fit by b_tte_families!.
		schema_skipped = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.schema != \"\") | select(.mutates == false) | select(.network == false) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | ([.name] + [.args[] | select(.required) | .example] | join(\" \"))' | while read -r n; do HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' $n 2>/dev/null | jq -e '.data' >/dev/null 2>&1 || printf '%s ' \"$n\"; done"))
		check!("...and the only forms with no payload to validate are the four that legitimately have none (got: ${schema_skipped})", schema_skipped == "viz tte 300 tte pace 4:10/km Run reps")?

		# ── args arity, both bounds — the only dimension of the six with no
		# derivation check. Both probes run against a THROWAWAY COPY (`plan add`
		# writes). Networked forms are excluded — filling `sync`'s arguments would
		# reach Strava from the OFFLINE driver; their arity is unchecked here. UPPER
		# bound: filling every declared argument must not be a usage error —
		# otherwise the table can advertise an argument the parser refuses.
		arity_probe = "${ctx.home}/.arity-probe"
		_ = sh!("rm -rf '${arity_probe}' && mkdir -p '${arity_probe}' && cp -R '${ctx.home}/.stride' '${arity_probe}/.stride'")
		# A LITERAL argument is passed verbatim, and that is now `example_of`'s job rather than
		# this jq's: a literal is its own example, so `sync --all` and `week all` come
		# back as themselves without a literal-vs-placeholder branch here.
		fill = "| .example"
		over = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | [.name] + [.args[] | select(.example != \"\") ${fill}] | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] && echo \"$line\"; done; true; } | tr '\\n' '|'"))
		check!("filling every argument the table declares is never a usage error (bad: ${over})", over == "")?
		# ...and the line it built really did fill EVERY declared argument, pinned
		# by name where it legitimately cannot: the filter drops args with an empty
		# example, so a declared argument can vanish from the invocation silently
		# and a phantom argument would go unnoticed. An explicit exception list
		# rather than a silent drop: `progress` and `reps` are the two legitimate
		# ones (optional `<YYYY-MM-DD>`, not statically knowable).
		dropped = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | select([.args[] | select(.example == \"\")] | length > 0) | .name' | sort | tr '\\n' ' '"))
		check!("...and only two forms have an argument the fill must drop (got: ${dropped})", dropped == "progress reps")?
		# ── the ARITY bounds for EVERY non-network form, using a junk token.
		# The tension dissolves on one observation: `usage` is an ARITY verdict, not a
		# VALUE verdict — a token satisfying nothing still separates the bounds
		# (`activity x` -> activity_not_found; `activity x x` -> usage; likewise
		# complete/rate/skip/import). `usage` appears at declared-arity+1 and never at
		# or below it, so both bounds AND phantom protection are recoverable without
		# inventing a satisfying value; the requirement that a value SATISFY its
		# argument belongs to `badex`, the schema sweep and the mutation sweep.
		# Without this, a phantom optional argument on the five unknowable-arg forms
		# was invisible to every check in this file — the declared argument list not
		# corresponding to the parser.
		junk = "| .name | \"x\""
		phantom = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | select([.args[-1:][] | .repeats] != [true]) | [.name] + [.args[] ${junk}] + [\"x\"] | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] || echo \"$line\"; done; true; } | tr '\\n' '|'"))
		check!("one argument PAST what the table declares is always a usage error (bad: ${phantom})", phantom == "")?
		# ...the one exception, a form whose last argument repeats (Arg.repeats),
		# held the other way: two words past its count are never a usage error,
		# so a form marked repeating that refuses them fails here
		repeated = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | select([.args[-1:][] | .repeats] == [true]) | [.name] + [.args[] ${junk}] + [\"x\", \"x\"] | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] && echo \"bad:$line\" || echo \"$line\"; done; true; } | tr '\\n' '|'"))
		check!("...except a form whose last argument repeats, which takes two words past its count (got: ${repeated})", repeated == "exercises x x x x|")?
		# ...and the LOWER bound, which is what actually catches a phantom: exactly the declared
		# count must NOT be a usage error. Without it, declaring one argument too many just
		# shifts both probes up together — `complete <session_id> <activity_id> <since>` makes
		# this build `complete x x x x`, still usage, still green, while `complete x x x` (the
		# arity the table now advertises) answers usage and nothing asks.
		shortfall = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | [.name] + [.args[] ${junk}] | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] && echo \"$line\"; done; true; } | tr '\\n' '|'"))
		# Named exceptions, because for these the parser validates the VALUE at parse
		# time, so `usage` there is a value verdict rather than an arity one — which is the
		# limit of the observation this whole block rests on. `viz tick` declares the literal
		# `--no-ack` and refuses anything else; `mark` declares the literal `--apply-zones`
		# the same way, and `tell` the literal `--open-water` and a `--date=` value;
		# `week` declares the literal `all`; `reps` and `review` refuse a non-date;
		# `progress` has dedicated `asc`/`desc` arms and refuses a second token that is
		# neither. Pinned by name so another is a line in the diff rather than a silent
		# member.
		check!("...and exactly what the table declares is never one, bar the seven that parse-check their value (got: ${shortfall})", shortfall == "mark x x x|tell x x x x|viz tick x|review x|progress x x|reps x|week x|")?
		# ...and one REQUIRED argument short is always a usage error, which the total-
		# driven bounds cannot see: flipping an optional to required leaves both
		# unmoved — and declaring `complete <activity_id>` required erases
		# `CompleteRest`, a named constructor with its own parse arm and declared
		# code. NO exception list: every form with a required argument answers
		# `usage` one short — being one shy is unambiguously an arity fact in a way
		# that being one over is not.
		required_short = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | select([.args[] | select(.required)] | length > 0) | [.name] + [.args[] | select(.required) ${junk}][1:] | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] || echo \"$line\"; done; true; } | tr '\\n' '|'"))
		check!("one REQUIRED argument short is always a usage error (bad: ${required_short})", required_short == "")?
		# ...and exactly R required arguments is NEVER a usage error — the other
		# half: `usage@R-1` pins only "the minimum is at least R", so
		# UNDER-declaring R moves the probe away from the boundary. Flipping skip's
		# `req(<reason>)` to opt leaves the total at 3 (both total-driven bounds
		# unmoved) and drops R to 1, so without this half the table could publish
		# exactly the shape whose consequence is recording an activity id as the
		# REASON. Bracketing R from both sides is also the only derived statement
		# that the R-arity form is REACHABLE (`CompleteRest`, `Skip`) — .args
		# records counts, not which arity belongs to which constructor.
		#
		# No exception list: at exactly R every non-network form answers a VALUE
		# verdict, not an arity one. The safety against mutating commands is NOT the
		# junk token alone: R=0 forms run bare, and `analyze` DOES write — those are
		# covered by the SANDBOX. A future mutating command with no required args
		# gets run for real. Endpoint-bracketing suffices only because every
		# accepted-arity set is CONTIGUOUS; nothing here asserts contiguity.
		required_exact = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | [.name] + [.args[] | select(.required) ${junk}] | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] && echo \"$line\"; done; true; } | tr '\\n' '|'"))
		check!("...and exactly its required arguments is never a usage error (bad: ${required_exact})", required_exact == "")?
		check!("...and there were forms to test it on", Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[] | select(.network == false)] | length'")) != "0")?
		# ...and every declared example is a value the binary ACCEPTS, which the checks
		# above cannot tell (they assert not-usage, and every `bad_*` rejection passes
		# that): three examples corrupted at once left `just test` and `schema-check`
		# green while the binary refused the published value. The `example_of` expects
		# pin the DERIVED half; ten of twelve examples are hand-written and were
		# pinned by nothing — one already wrong (`<export.zip|dir>` derived to a
		# relative path this sweep would have executed against a probe db).
		# The rejected set, not just `usage`: a rejection is a rejection whichever
		# code carries it, and the import codes are here by measurement.
		# HAND-MAINTAINED — the one non-derived thing here: telling "argument
		# unusable" from "database has nothing to say" would need a `kind` per declared
		# error code, which the contract does not carry.
		badex = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | [.name] + [.args[] | select(.example != \"\") | .example] | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); case \"$code\" in usage|bad_*|unknown_command|unknown_key|derived_key|unzip_failed|empty_csv|no_activities_csv) echo \"$line -> $code\" ;; esac; done; true; } | tr '\\n' '|'"))
		check!("every example the table declares is a value the binary accepts (bad: ${badex})", badex == "")?
		# LOWER bound: one FEWER than the declared required count must BE a usage error.
		# Declaring an optional argument required is the mutation this catches — and it is
		# worse than it looks, because the schema loop selects on "no required args", so
		# marking one required drops a form out of validation entirely and `schema_skipped`
		# never mentions it, since that only reports forms selected and then errored.
		under = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | select([.args[] | select(.required)] | length > 0) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | [.name] + ([.args[] | select(.required) ${fill}] | .[0:-1]) | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] || echo \"$line\"; done; true; } | tr '\\n' '|'"))
		check!("...and one short of the required count always is (bad: ${under})", under == "")?
		check!("...with forms on both sides of that, so neither swept nothing", Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[] | select([.args[] | select(.required)] | length > 0) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0)] | length'")) != "0")?
		# The NETWORK forms, which both probes skip, are pinned as a value rather than probed:
		# reaching them couples this check to the mock and loses the purely-offline property.
		# `sync --all` and `weather --refresh` are parser paths the literal-argument check
		# above verifies, `auth` takes nothing, `setup`'s one placeholder (`<key=value>`) is
		# walked against the mock by the sync driver, and `weather place`'s name and pick
		# against the weather mocks by the weather driver. A new placeholder on any of them
		# changes this string.
		netargs = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[] | select(.network) | \"\\(.name)[\\([.args[].name] | join(\",\"))]\"] | sort | join(\"|\")'"))
		check!("the networked forms declare exactly their pinned arguments (got: ${netargs})", netargs == "auth[]|setup[<key=value>]|sync[--all]|weather place[<name>,--pick,<n>]|weather[--refresh]")?
		# ORDERING: required arguments must form a PREFIX. Both probes verify the
		# required COUNT, neither its position, so swapping a required and an optional
		# preserves both counts and passes. Not only a contract lie:
		# schemas/v4/commands.json states "required ones first" and THREE probes build
		# command lines with `select(.required)`, which silently drops an optional
		# sitting between required ones — asserting it makes those three sound rather
		# than lucky.
		# `!= (sort | reverse)` IS "required ones form a prefix". Asking whether the
		# first optional precedes the first required misses
		# `[req, opt, req]` — the one arg mutation whose consequence is a silent WRONG
		# WRITE: declaring skip's reason optional makes `stride skip 1 12345` record
		# 12345 as the REASON at exit 0 with no substitute link. jq orders false <
		# true, so this is locale-independent.
		misordered = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[] | select([.args[].required] | . != (sort | reverse)) | .name] | join(\"|\")'"))
		check!("required arguments form a prefix — no optional one precedes a required one (bad: ${misordered})", misordered == "")?
		check!("...and there were forms with required arguments to order", Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[] | select([.args[] | select(.required)] | length > 0)] | length'")) != "0")?
		# The OTHER array: every field of `commands` is derived, and `flags` sits
		# beside it — same .data, same schema, same agent — so it is checked too: a
		# listed flag that answers unknown_command would otherwise pass. A listed
		# flag must be EITHER accepted bare OR a literal argument of some form;
		# literal arguments are already verified against the parser above, so this
		# leans on that. `--all` is the second case. No exception list.
		flag_dir = "${ctx.home}/.flags"
		_ = sh!("rm -rf '${flag_dir}' && mkdir -p '${flag_dir}' && HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | . as $c | .args[]? | select(.name|test(\"^<\")|not) | .name' | LC_ALL=C sort -u > '${flag_dir}/literals'")
		unaccounted_flags = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.flags[]' | while read -r fl; do code=$(HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' $fl 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" != \"unknown_command\" ] && continue; grep -qx -- \"$fl\" '${flag_dir}/literals' && continue; printf '%s ' \"$fl\"; done"))
		check!("every flag the table advertises is one the binary accepts (bad: ${unaccounted_flags})", unaccounted_flags == "")?
		check!("...and there were flags to check", Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.flags | length'")) != "0")?
		_ = sh!("rm -rf '${flag_dir}'")
		_ = sh!("rm -rf '${arity_probe}'")
		Ok({})
	}

	## The coach's notice: a command run with the coach panel's variables and
	## a marker holding another mark carries the notice in its envelope, beside
	## `data` or `error`, and on stderr, and again within its time; once its
	## time is over the next command writes the mark to the marker and carries
	## none. A marker that holds the mark, or a command run without the
	## variables, changes nothing. The marker and its pending file live in a
	## scratch folder, never the fixture's coach folder.
	b_coach_notice! : Ctx => Try({}, _)
	b_coach_notice! = |ctx| {
		dir = Str.trim(sh!("mktemp -d"))
		skill = "${dir}/skills/stride/SKILL.md"
		marker = "${dir}/.started-claude"
		_ = sh!("mkdir -p '${dir}/skills/stride' && : > '${skill}' && printf old > '${marker}'")
		vars = "STRIDE_COACH_SKILL='${skill}' STRIDE_COACH_MARK=new STRIDE_COACH_MARKER='${marker}'"
		notice = "Stride was updated, and its coaching instructions changed since this conversation last read them: read ${skill} again, and the files it links, before you answer. Once is enough, even if this line shows again."
		run = |cmd| "HOME='${ctx.home}' ${vars} '${ctx.bin}' ${cmd}"
		first = sh!("${run("doctor --json")} 2>/dev/null | jq -r '(.notice // \"none\") + \"|\" + (has(\"data\") | tostring)'")
		check!("a coach's command after an update carries the notice naming the skill's file, beside data", Str.trim(first) == "${notice}|true")?
		err = sh!("${run("config get not_a_key --json")} 2>/dev/null | jq -r '(.notice // \"none\") + \"|\" + .error.code'")
		check!("...and beside an error, within its time", Str.trim(err) == "${notice}|unknown_key")?
		said = sh!("${run("summary --json")} 2>&1 >/dev/null")
		check!("...and on stderr, for an answer piped to a filter", Str.contains(said, "read ${skill} again"))?
		pending = Str.trim(sh!("head -n 1 '${marker}.notice'"))
		check!("...and the pending file names the mark it stands for", pending == "new")?
		_ = sh!("printf 'new\\n0\\n' > '${marker}.notice'")
		after = sh!("${run("doctor --json")} 2>/dev/null | jq -r '.notice // \"none\"'")
		check!("once its time is over the next command carries none", Str.trim(after) == "none")?
		check!("...and writes the mark to the marker and removes the pending file", Str.trim(sh!("cat '${marker}'; [ -e '${marker}.notice' ] && echo pending || true")) == "new")?
		quiet = sh!("${run("doctor --json")} 2>&1 | jq -r '.notice // \"none\"' 2>/dev/null")
		check!("a marker that holds the mark changes nothing", Str.trim(quiet) == "none")?
		_ = sh!("printf old > '${marker}'")
		bare = sh!("HOME='${ctx.home}' '${ctx.bin}' doctor --json 2>&1 | jq -r '.notice // \"none\"' 2>/dev/null")
		check!("a command run without the variables carries none, whatever the marker holds", Str.trim(bare) == "none")?
		_ = sh!("rm -rf '${dir}'")
		Ok({})
	}

	## The closed agent loop: observe state, write intent, reconcile against real
	## training, observe again — with the reconciliation reflected.
	##
	## Every leg of this is already covered by a per-command check. What is NOT covered, and
	## what this exists for, is that the legs COMPOSE: that completing a session moves
	## adherence in the direction it should, that the history row and the open-session list
	## agree afterwards, and that a count derived from a DIFFERENT query moves with them. A
	## per-command test cannot see a break there, because each payload is individually
	## correct while the pair contradicts.
	##
	## Every expectation is computed from a baseline read at the top rather than hardcoded,
	## so the scenario asserts DELTAS. Hardcoding would make it a second, weaker copy of the
	## per-command checks and would rot the first time an earlier scenario adds a session.
	b_agent_loop! : Ctx => Try({}, _)
	b_agent_loop! = |ctx| {
		pj! = |q| Str.trim(strjq!(ctx, ["plan"], q))
		# The loop needs an activity NOT already telling another session's story: a completion
		# is permanent, and the fixture's 101 is linked by an earlier scenario. Seeded here
		# rather than borrowed, so this scenario does not depend on which activities earlier
		# ones happened to leave free — that dependency is invisible until it breaks, and it
		# broke on the first run of this test. Dated d2, one day AFTER the session it will be
		# completed against, so `activity_date` can be told apart from `target_date`.
		# Id 9220 is clear of the fixture's range and is deleted at the end.
		#
		# Dated d2 while the session below targets d1 — DELIBERATELY different days. With both
		# on the same date, `activity_date` could not tell "the date of the activity it was
		# completed against" from "the session's own target date", and the assertion that it
		# comes from the activity would have passed against either. Found by asking what
		# mutation it would catch, which was none.
		# Read BEFORE the seed as well as after: the cleanup deletes the probe activity, so
		# the state to return to is the one from before it existed, not the baseline the
		# deltas are measured against. Getting that wrong is a check that fails on its own
		# tidying rather than on anything the loop did.
		pre_unplanned = str_to_i64(Str.trim(strjq!(ctx, ["plan"], ".data.adherence_28d.unplanned_activities")))
		# ...and the same for planned, read before the BYSTANDER below exists. `base_planned`
		# is read after it, so it cannot answer "did this scenario put the plan back": the
		# bystander is a row this scenario created and must therefore remove. The end-state
		# check compares against this.
		pre_planned = str_to_i64(Str.trim(strjq!(ctx, ["plan"], ".data.adherence_28d.planned")))
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr) VALUES (9220,'agent loop ride','Ride','${ctx.d2}T07:00:00Z',3600,25000,190,190,145);")
		# A BYSTANDER open session, created before the baselines so every delta
		# below is unaffected by it. It exists for one assertion, after the
		# completion: that the list still holds it.
		#
		# Without it the loop's own session is the ONLY open one when it completes,
		# and the check that it disappeared is `index(sid) == null` — which is also
		# what an EMPTY list returns, so filtering every row out of `open_p` once a
		# session is done would pass. An agent reading `plan` would see no open
		# sessions and conclude the week was finished.
		#
		# This failure shape is specific to negative membership. The plan_history
		# checks compare against non-empty expected values, so an emptied history
		# fails on its own. `index(...) == null` is the one that degenerates, and it
		# degenerates silently.
		#
		# Its OWN day, five back. `plan add` revises rather than inserts when the
		# date already has an OPEN session — `plan_add_checked!` looks up `WHERE
		# target_date = :date AND status = 'open'` and takes the existing id — so
		# the bystander cannot share d1 with the session under test, and cannot
		# share d2 either, where an earlier scenario leaves one open. Sharing a date
		# would make `sid_other == sid`, and "leaves the OTHER session alone" would
		# mean "leaves itself alone", which passes by construction. Changing the
		# TYPE does not help, because the lookup keys on the date alone.
		#
		# Computed here rather than borrowed from an earlier scenario's leftovers,
		# for the reason the probe activity above is seeded rather than borrowed:
		# that dependency is invisible until it breaks.
		d5 = Str.trim(sh!("TZ=${ctx.tz} date -v-5d +%F 2>/dev/null || TZ=${ctx.tz} date -d '5 days ago' +%F"))
		sid_other = Str.trim(strjq!(ctx, ["plan", "add", "${d5}", "endurance", "agent loop bystander", "not the session under test"], ".data.id"))
		check!("the bystander session exists, so the removal check below has something to survive it", sid_other != "" and sid_other != "null")?
		# ── leg 0: observe ──────────────────────────────────────────────────
		# Baselines read AFTER the seed, so the deltas below are the loop's own and not the
		# seed's — unplanned_activities in particular counts this new row.
		base_planned = str_to_i64(pj!(".data.adherence_28d.planned"))
		base_completed = str_to_i64(pj!(".data.adherence_28d.completed"))
		base_open = str_to_i64(pj!(".data.adherence_28d.still_open"))
		base_unplanned = str_to_i64(pj!(".data.adherence_28d.unplanned_activities"))
		base_open_len = str_to_i64(pj!(".data.open_sessions | length"))
		base_skipped_plain = str_to_i64(pj!(".data.adherence_28d.skipped")) - str_to_i64(pj!(".data.adherence_28d.substituted"))
		base_hist_len = str_to_i64(pj!(".data.plan_history_28d | length"))
		# The invariant SKILL.md states to the coach, asserted before anything moves so a
		# later failure is attributable to this scenario rather than inherited.
		check!("the adherence identity holds at the start", base_planned == base_completed + str_to_i64(pj!(".data.adherence_28d.skipped")) + str_to_i64(pj!(".data.adherence_28d.rested")) + base_open)?

		# ── leg 1: write intent ─────────────────────────────────────────────
		# Dated d1: inside the 28-day adherence window, and a DIFFERENT day from the probe
		# activity above, which is what lets `activity_date` prove it comes from the activity
		# rather than from the session's own target.
		sid = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d1}", "endurance", "agent loop probe", "closing the loop"], ".data.id"))
		check!("the loop's session was created", sid != "" and sid != "null")?
		check!("...and appears in open_sessions", pj!("[.data.open_sessions[].id] | index(${sid}) != null") == "true")?
		check!("...and in plan_history_28d, as open", pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .status]") == "[\n  \"open\"\n]")?
		check!("...raising planned by exactly one", str_to_i64(pj!(".data.adherence_28d.planned")) == base_planned + 1)?
		check!("...and still_open by exactly one", str_to_i64(pj!(".data.adherence_28d.still_open")) == base_open + 1)?
		check!("...while completed did not move — planning is not completing", str_to_i64(pj!(".data.adherence_28d.completed")) == base_completed)?
		check!("...and both lists grew by one", str_to_i64(pj!(".data.open_sessions | length")) == base_open_len + 1 and str_to_i64(pj!(".data.plan_history_28d | length")) == base_hist_len + 1)?
		# The identity asserted where `still_open` is at its highest (4/0/2/2). Not
		# all four terms — `completed` is necessarily 0 in leg 1, and no point in this
		# scenario has all four non-zero. Correct and cheap, NOT load-bearing: every
		# delta check fires first. (An earlier claim that this was "the ONLY moment
		# still_open is non-zero" went stale when the bystander session moved all
		# three measurement points — a comment describing which assertions are weak
		# must be re-derived when the fixture moves.)
		check!("...and the adherence identity holds with still_open actually non-zero", str_to_i64(pj!(".data.adherence_28d.still_open")) > 0 and str_to_i64(pj!(".data.adherence_28d.planned")) == str_to_i64(pj!(".data.adherence_28d.completed")) + str_to_i64(pj!(".data.adherence_28d.skipped")) + str_to_i64(pj!(".data.adherence_28d.rested")) + str_to_i64(pj!(".data.adherence_28d.still_open")))?

		# ── leg 2: reconcile against real training ──────────────────────────
		# Asserted, not fired and forgotten: if the link is REFUSED — the activity already told another
		# session's story, say — every delta below would compare against an unchanged payload
		# and the failures would point at the assertions rather than at the cause.
		done_out = stride!(ctx.bin, ctx.home, ["complete", sid, "9220"])
		# ...and it reports having replaced NOTHING, which is the zero direction of the replaced-activity report. Both
		# directions are needed in one place, because a field that is always 0 — or always the
		# activity — satisfies exactly one of them. The re-complete below is the other half.
		check!("...reporting that this first completion replaced nothing, as an INTEGER 0", strjq!(ctx, ["complete", "${sid}", "9220"], ".data.replaced_activity | tojson") == "0")?
		check!("the session completes against a real activity (got ${Str.trim(done_out)})", Str.contains(done_out, "\"activity_id\":9220") and Str.contains(done_out, "\"session_id\":${sid}"))?
		# The assertions a per-command test cannot make, because each of these
		# payload fields is computed by a DIFFERENT query and only their agreement is the
		# contract.
		check!("completing removes the session from open_sessions", pj!("[.data.open_sessions[].id] | index(${sid})") == "null")?
		# ...and removes ONLY it. The line above cannot tell "sid was removed" from "the list
		# is empty" — `index()` returns null for both — and the loop's session would be the
		# only open one without the bystander seeded above.
		check!("...and leaves the OTHER open session alone, so an emptied list is not mistaken for a removal", pj!("[.data.open_sessions[].id] | index(${sid_other}) != null") == "true")?
		# ...and the two really are distinct rows. Without this the check above degrades to
		# "the session is still there" the moment anything makes `plan add` return an existing
		# id, which is exactly what it did on the first attempt.
		check!("...which is a DIFFERENT session from the one just completed", sid_other != sid)?
		# `done`, not `completed` — the status enum is open|done|skipped. Pinned against the
		# schema's own vocabulary, which is what a coach branches on.
		check!("...but keeps it in plan_history_28d, now done", pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .status]") == "[\n  \"done\"\n]")?
		# ...and the completion REPORTS what it replaced: `complete` on an
		# already-done session overwrites, so a mistyped SESSION id must not report
		# plain success while rewriting real history. Both directions in one place,
		# because either alone is satisfied by a constant: 0 on a first completion
		# here, the prior id on the re-complete below.
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr) VALUES (9222,'recomplete probe','Ride','${ctx.d2}T09:00:00Z',3600,21000,185,185,142);")
		recomp = strjq!(ctx, ["complete", "${sid}", "9222"], ".data.replaced_activity")
		check!("...and a RE-complete names the activity whose completion it just erased", recomp == "9220")?
		# ...and the erased id is RECORDED, not just reported — the whole point: the
		# payload named it and the human line printed the restore command, but the
		# record lived in one line of stdout, once. Asserted on the COLUMN and the
		# PAYLOAD, because they fail apart: a written-but-unpublished column is
		# unreachable by any consumer; a published-but-unwritten field reports 0
		# forever.
		check!("...and records it on the row rather than only in the payload", Str.trim(sql!(ctx.db, "SELECT COALESCE(superseded_activity_id,0) FROM planned_sessions WHERE id = ${sid};")) == "9220")?
		check!("...and publishes it, so a consumer can read it back a week later", strjq!(ctx, ["week", "all"], "[.data[] | select(.id == ${sid}) | .superseded_activity_id] | join(\",\")") == "9220")?
		# ...and a FIRST completion records nothing, which is what NULLIF is for: an
		# unset completion reads as 0 through COALESCE, and storing 0 would claim a
		# completion was erased when there was none. Its own session — `sid` is
		# completed twice by now, so it can only show the overwrite direction. Its
		# OWN activity, which exists at this point: completing with a missing one is
		# refused and writes nothing, so the check would pass on a never-completed
		# session. Asserted on the COLUMN with `typeof`, not the payload: the
		# payload publishes COALESCE(...,0), so a payload check erases exactly the
		# distinction under test.
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9231,'first-completion probe','Ride','${ctx.d2}T06:30:00Z',1800,9000);")
		fresh_sid = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d2}", "endurance", "first-completion probe", "r"], ".data.id"))
		fresh_out = stride!(ctx.bin, ctx.home, ["complete", fresh_sid, "9231"])
		check!("...and the probe session really completed (got ${Str.trim(fresh_out)})", Str.contains(fresh_out, "\"activity_id\":9231"))?
		check!("...while a session completed once has NULL superseded, not 0", Str.trim(sql!(ctx.db, "SELECT typeof(superseded_activity_id) FROM planned_sessions WHERE id = ${fresh_sid};")) == "null")?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${fresh_sid}; DELETE FROM activities WHERE id = 9231;")
		# ...and re-completing with the SAME activity replaces nothing, which is the
		# whole content of the `prior != activity_id` clause and the only case that
		# separates it from a bare `prior`: on a FIRST completion `prior` is already
		# 0, so the zero direction cannot tell the two apart. This is the input
		# where they differ — without the clause, re-running the same command
		# reports the activity as having replaced ITSELF, which reads as history
		# lost when nothing changed.
		check!("...while re-completing with the SAME activity replaces nothing", strjq!(ctx, ["complete", "${sid}", "9222"], ".data.replaced_activity") == "0")?
		# ...and the RECORD that re-run did not make still stands: the COLUMN, not
		# the payload, is what a no-op re-run could damage. An unconditional write
		# would overwrite the genuine erased id with the current one, so the record
		# would survive a week of scrollback and die to a repeated command. This is
		# the only read of the column after that call.
		check!("...and the record that re-run did not make still stands", Str.trim(sql!(ctx.db, "SELECT COALESCE(superseded_activity_id,0) FROM planned_sessions WHERE id = ${sid};")) == "9220")?
		# ...on the HUMAN line as well, which the JSON assertion above does not
		# reach. The note's guard and its VALUE must both read `replaced`: guarding
		# on `prior != 0` while printing `replaced` keeps the payload correct and
		# makes the sentence read "(replacing activity 0, whose completion of this
		# session is now gone)". The other human assertion here fires on the
		# different-activity case, so this branch needs its own check.
		check!("...and the human line stays silent about it too", lacks!(stride_human!(ctx.bin, ctx.home, ["complete", "${sid}", "9222"]), "replacing activity"))?
		check!("...while the human line says so too, not just the payload", Str.contains(stride_human!(ctx.bin, ctx.home, ["complete", "${sid}", "9220"]), "replacing activity 9222"))?
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 9222; DELETE FROM activities WHERE id = 9222;")
		check!("...linked to the activity it was completed against", pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .completed_activity_id]") == "[\n  9220\n]")?
		check!("...and dated by that activity, not by the session's target", pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .activity_date]") == "[\n  \"${ctx.d2}\"\n]")?
		check!("...which is a different day from the target, so that check can tell them apart", pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .target_date]") == "[\n  \"${ctx.d1}\"\n]")?
		# ...and its own CONTENTS: `open_sessions` has its session_type and detail
		# pinned, and `plan_history_28d` needs the same, or a bogus type and detail
		# on every history row would pass. These are the two fields an agent
		# branches on to describe what was actually done.
		check!("...carrying the type and detail it was created with, which nothing read before", pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .session_type]") == "[\n  \"endurance\"\n]" and pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .detail]") == "[\n  \"agent loop probe\"\n]")?
		# `d1` is today-3 and `d2` today-1 by construction, so they can never
		# coincide, and asserting that they differ could not fail. What makes the
		# check above discriminating is that activity_date is d2 while target_date is
		# d1.
		check!("...moving completed up by one", str_to_i64(pj!(".data.adherence_28d.completed")) == base_completed + 1)?
		check!("...and still_open back down to where it started", str_to_i64(pj!(".data.adherence_28d.still_open")) == base_open)?
		check!("...while planned stays put — a completion is not a new plan", str_to_i64(pj!(".data.adherence_28d.planned")) == base_planned + 1)?
		# The strongest coherence assertion here: unplanned_activities comes from an entirely
		# separate query over `activities`, counting those NOT linked to any session. Linking
		# 9220 has to move it, and nothing in a per-command test relates the two.
		check!("...and the activity stops counting as unplanned, a fact from another query", str_to_i64(pj!(".data.adherence_28d.unplanned_activities")) == base_unplanned - 1)?
		# ...and the OTHER link. `Plan.roc`'s unplanned query excludes activities
		# referenced by EITHER link, and this is the only check on the substitute half.
		# A substitution is `skip <id> "<reason>" <activity>`: the session did not happen, the
		# activity did, and it stops being unplanned just the same.
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr) VALUES (9221,'agent loop substitute','Ride','${ctx.d2}T08:00:00Z',3600,20000,180,180,140);")
		sub_unplanned = str_to_i64(pj!(".data.adherence_28d.unplanned_activities"))
		sid2 = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d1}", "endurance", "agent loop substitute probe", "closing the other half"], ".data.id"))
		# Asserted, for the same reason the completion above is: `skip` has five refusal paths,
		# and every one of them leaves `unplanned` unchanged — so the next check would fail
		# pointing at the assertion rather than at the cause, which is what the comment twenty
		# lines above forbids. Fired and forgotten is house style elsewhere in this file; the
		# block that sets the stricter standard should not be the one breaking it.
		sub_out = stride!(ctx.bin, ctx.home, ["skip", sid2, "did something else instead", "9221"])
		check!("...the substitution is accepted, not refused (got ${Str.trim(sub_out)})", Str.contains(sub_out, "\"substitute_activity_id\":9221") and Str.contains(sub_out, "\"session_id\":${sid2}"))?
		# ...and a SKIPPED session is not in the actionable list: the removal check
		# bounds `open_sessions` from BELOW, this bounds it from above. The gap: one
		# token (`= 'open'` -> `<> 'done'`) puts every skipped session back in the
		# list an agent branches on, and nothing noticed — base_open_len absorbed the
		# phantoms, leg 1's +1 held, still_open comes from a different query.
		# Negative membership is safe only because the bystander keeps the list
		# non-empty; without it, `index == null` passes on an emptied list too. The
		# two checks hold each other up.
		check!("...and the skipped session is NOT in the actionable list", pj!("[.data.open_sessions[].id] | index(${sid2})") == "null")?
		# ...and the rows carry their own CONTENTS, not just the right ids: across the
		# suite `open_sessions` was only ever read as `[].id` or `| length`, and the
		# schema pins types without patterns — replacing every row's target_date,
		# session_type and detail with garbage was exit 0. Those fields are exactly
		# what an agent branches on to decide what to do today.
		check!("...and the open row carries its own fields, not just its id", pj!("[.data.open_sessions[] | select(.id == ${sid_other}) | .target_date]") == "[\n  \"${d5}\"\n]")?
		check!("...including the type and detail it was created with", pj!("[.data.open_sessions[] | select(.id == ${sid_other}) | .session_type]") == "[\n  \"endurance\"\n]" and pj!("[.data.open_sessions[] | select(.id == ${sid_other}) | .detail]") == "[\n  \"agent loop bystander\"\n]")?
		check!("...and a SUBSTITUTED activity stops counting as unplanned too", str_to_i64(pj!(".data.adherence_28d.unplanned_activities")) == sub_unplanned - 1)?
		# Named for what it asserts: that the PLAIN-skip count did not move. The new
		# skip is a substitution, so `skipped` and `substituted` must rise together.
		# The completed half is pinned by the checks above.
		check!("...and the plain-skip count is unmoved, so the new skip is a substitution", str_to_i64(pj!(".data.adherence_28d.skipped")) == str_to_i64(pj!(".data.adherence_28d.substituted")) + base_skipped_plain)?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${sid2}; DELETE FROM activity_metrics WHERE activity_id = 9221; DELETE FROM activities WHERE id = 9221;")
		check!("...with the identity still holding after all of it", str_to_i64(pj!(".data.adherence_28d.planned")) == str_to_i64(pj!(".data.adherence_28d.completed")) + str_to_i64(pj!(".data.adherence_28d.skipped")) + str_to_i64(pj!(".data.adherence_28d.rested")) + str_to_i64(pj!(".data.adherence_28d.still_open")))?
		# completion_pct is derived from the counts above; asserted against them rather
		# than against a literal, so it cannot drift from its own inputs. The denominator
		# is planned MINUS rested — a rest day that passed with no load required no
		# action, so it is neutral to the ratio.
		check!("...and completion_pct agrees with the counts it is derived from", str_to_i64(pj!(".data.adherence_28d.completion_pct")) == ((str_to_i64(pj!(".data.adherence_28d.completed"))).to_f64() / (str_to_i64(pj!(".data.adherence_28d.planned")) - str_to_i64(pj!(".data.adherence_28d.rested"))).to_f64() * 100.0).round_to_i64_try().ok_or(-1))?

		# ── leg 2.5: an aged rest day the athlete in fact rested ─────
		# Rest is the one session type whose prescription is the absence of evidence,
		# so an open rest row whose date passed with no load on the day is resolved
		# in fact — the payload counts it `rested`, out of still_open and out of
		# completion_pct's denominator, and `week` shows `rested` while `status`
		# stays `open`. A rest day WITH load, and a rest day dated today, both stay
		# open: one is a deviation, the other is not over yet.
		# Ground truth measured, not assumed: the predicate reads daily_load, so the
		# dates chosen must actually differ on it. The empty day is d2 minus one
		# (today-2) — no scenario in this file puts an activity there — and the
		# loaded day is d2, which carries 9220. Both facts are asserted before the
		# deltas, so a future fixture landing on either date fails HERE, naming the
		# cause, not downstream in a delta.
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		d_empty = Str.trim(sql!(ctx.db, "SELECT date('${ctx.d2}', '-1 day');"))
		check!("rested ground truth: today-2 carries no load and d2 does", Str.trim(sql!(ctx.db, "SELECT (COALESCE((SELECT tss FROM daily_load WHERE day='${d_empty}'),0) < 1.0) AND (COALESCE((SELECT tss FROM daily_load WHERE day='${ctx.d2}'),0) >= 1.0);")) == "1")?
		pct_r = str_to_i64(pj!(".data.adherence_28d.completion_pct"))
		open_r = str_to_i64(pj!(".data.adherence_28d.still_open"))
		rested_r = str_to_i64(pj!(".data.adherence_28d.rested"))
		planned_r = str_to_i64(pj!(".data.adherence_28d.planned"))
		rid = Str.trim(strjq!(ctx, ["plan", "add", "${d_empty}", "rest", "off", "recovery"], ".data.id"))
		check!("an aged zero-load rest row counts as rested", str_to_i64(pj!(".data.adherence_28d.rested")) == rested_r + 1)?
		check!("...never entering still_open", str_to_i64(pj!(".data.adherence_28d.still_open")) == open_r)?
		check!("...while planned still counts it", str_to_i64(pj!(".data.adherence_28d.planned")) == planned_r + 1)?
		# the sharp consequence: an aged zero-load rest row is excluded from
		# the denominator, so it cannot drag the pct down
		check!("...and completion_pct does not move — the rest owed nothing", str_to_i64(pj!(".data.adherence_28d.completion_pct")) == pct_r)?
		check!("...with the identity holding while rested is non-zero", str_to_i64(pj!(".data.adherence_28d.rested")) > 0 and str_to_i64(pj!(".data.adherence_28d.planned")) == str_to_i64(pj!(".data.adherence_28d.completed")) + str_to_i64(pj!(".data.adherence_28d.skipped")) + str_to_i64(pj!(".data.adherence_28d.rested")) + str_to_i64(pj!(".data.adherence_28d.still_open")))?
		# the week surface: display says rested, the lifecycle stays open
		check!("week shows the row as rested while status stays open", strjq!(ctx, ["week", "all"], "[.data[] | select(.id == ${rid}) | .status + \"/\" + .status_shown] | join(\",\")") == "open/rested")?
		check!("...on the human table too", Str.contains(stride_human!(ctx.bin, ctx.home, ["week", "all"]), "rested"))?
		# the two rows that must NOT reframe: a rest day the athlete trained through,
		# and a rest day still in progress
		rid2 = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d2}", "rest", "off", "recovery"], ".data.id"))
		check!("a rest day WITH load on it stays open — training through rest is a deviation", str_to_i64(pj!(".data.adherence_28d.rested")) == rested_r + 1 and str_to_i64(pj!(".data.adherence_28d.still_open")) == open_r + 1)?
		check!("...and week does not reframe it", strjq!(ctx, ["week", "all"], "[.data[] | select(.id == ${rid2}) | .status_shown] | join(\",\")") == "open")?
		rid3 = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.today}", "rest", "off", "recovery"], ".data.id"))
		check!("a rest day dated today is not aged, so it stays open", str_to_i64(pj!(".data.adherence_28d.rested")) == rested_r + 1 and str_to_i64(pj!(".data.adherence_28d.still_open")) == open_r + 2)?
		check!("...and week does not reframe it either", strjq!(ctx, ["week", "all"], "[.data[] | select(.id == ${rid3}) | .status_shown] | join(\",\")") == "open")?
		# an UNKNOWN day is not a rested day: a date daily_load has not covered has no
		# row, and the COALESCEd 0 behind it means "the engine has not looked" — the
		# athlete may have trained hard there. daily_load is computed tier, so deleting
		# the row IS the uncovered state, not a simulation of it. Both surfaces must
		# refuse the reframe: week's day_load_known flag and the bundle's EXISTS clause
		# fail independently (one is a decoded column, the other is inside rested_sql).
		_ = sql!(ctx.db, "DELETE FROM daily_load WHERE day = '${d_empty}';")
		check!("a day the load series has not covered stays open in week — unknown is not rested", strjq!(ctx, ["week", "all"], "[.data[] | select(.id == ${rid}) | .status_shown] | join(\",\")") == "open")?
		check!("...and leaves the bundle's rested count, from its own EXISTS clause", str_to_i64(pj!(".data.adherence_28d.rested")) == rested_r and str_to_i64(pj!(".data.adherence_28d.still_open")) == open_r + 3)?
		# analyze rebuilds the computed tier, which restores the measured zero
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("...and analyze restores the measured zero, so the row reads rested again", str_to_i64(pj!(".data.adherence_28d.rested")) == rested_r + 1)?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (${rid}, ${rid2}, ${rid3});")
		check!("...and the leg cleans up after itself", str_to_i64(pj!(".data.adherence_28d.rested")) == rested_r and str_to_i64(pj!(".data.adherence_28d.still_open")) == open_r)?

		# ── leg 3: the machine-mode error invariant ─────────────────────────
		# `run_command!` is the single boundary converting platform failures into
		# envelopes; in machine mode no handled failure may exit non-zero with empty
		# stdout — the shape an agent cannot branch on.
		# The EXPECTED CODE, not merely that one exists: shape-only cannot tell
		# "reached the failure this probe names" from "fell off the command table":
		# through a non-word-splitting shell every probe comes back `unknown_command`,
		# which a shape-only check accepts. The harness splices `${args}` unquoted, so a
		# future argument with a space would reroute a probe the same way, silently.
		err_probe! = |args, want, label| {
			out = "${ctx.home}/.err-probe.out"
			st = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' ${args} > '${out}' 2>/dev/null; echo $?"))
			code = Str.trim(sh!("jq -r '.error.code // \"\"' '${out}' 2>/dev/null"))
			check!("${label}: exits non-zero with `${want}` on stdout (exit ${st}, code '${code}')", st != "0" and code == want)
		}
		# OBSERVED -> DECLARED: every code a probe gets back must be one the
		# command table says that form can return — universal, or declared on the
		# form. The direction the schema-level checks cannot reach: nothing in a
		# static file knows what a command produces at runtime, so wiring it to the
		# probes makes completeness evidence grow with the suite. Takes the VERB,
		# because the table keys on the form name and a two-word form must match on
		# two words.
		declared_probe! = |args, want, label| {
			err_probe!(args, want, label)?
			# The form is resolved AGAINST THE TABLE by longest matching prefix — not an
			# awk hardcoding which verbs are two words. The awk version degraded silently:
			# when the extracted name matched nothing, jq yielded [] and `codes` fell back
			# to the six universal codes, so the check became "is `want` universal?".
			# `plan` makes that live: a one-word form that appears in the two-word list
			# because `plan add` exists, so every bare `plan` probe would resolve to nothing.
			form = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' --help | jq -r --arg a '${args}' '[.data.commands[].name | . as $n | select(($a + \" \") | startswith($n + \" \"))] | (sort_by(length) | last) // \"\"'"))
			check!("...the probed form `${form}` for ${label} is one the command table declares", form != "")?
			codes = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' --help | jq -r --arg f '${form}' '((.data.universal_error_codes // []) + ([.data.commands[] | select(.name == $f) | .error_codes // []] | flatten)) | unique | join(\" \")'"))
			check!("...and `${want}` is declared for `${form}` (declared: ${codes})", Str.contains(" ${codes} ", " ${want} "))
		}
		declared_probe!("activity 99999999", "activity_not_found", "unknown activity")?
		declared_probe!("tte notanumber", "bad_watts", "unparseable watts")?
		declared_probe!("config get nosuchkey", "unknown_key", "unrecognised config key")?
		# both codes `config get` can reach on an absent value, because they are now different
		# facts and the table has to attribute each. `strava_reads_day` is recognised and
		# unwritten on this fixture; `nosuchkey` is neither.
		declared_probe!("config get strava_reads_day", "not_set", "recognised but unset config key")?
		declared_probe!("top notametric", "bad_metric", "unknown metric")?
		declared_probe!("reps notadate", "usage", "unparseable date")?
		err_probe!("frobnicate", "unknown_command", "unknown command")?
		# The code alone does not pin the MESSAGE, and for `reps` the value is the
		# point: the arm exists because `reps asc` once answered "no detected interval
		# structure on asc" — a data fact about a date that does not exist. What this
		# catches is a message that still says "not a date" but drops the VALUE (the
		# Command.roc expects pin the phrase). `usage` is one code fed by dozens of distinct
		# raises, so `code == "usage"` proves only that SOME malformed invocation was
		# refused; the token is the only thing separating the date arm from the rest.
		check!("...and the date-refusal message names what it refused", Str.contains(stride!(ctx.bin, ctx.home, ["reps", "notadate"]), "notadate"))?
		_ = sh!("rm -f '${ctx.home}/.err-probe.out'")

		# ── the rows this scenario did NOT create ───────────────────────────
		#
		# Everything above pins facts about three known ids, leaving the payload
		# unconstrained wherever the loop did not put something: membership
		# pinned by naming ids cannot see a phantom that is none of them, so
		# `open_p` could serve skipped sessions and an agent would plan against a
		# session the athlete already skipped.
		#
		# BEFORE the cleanup: after it the loop's own open rows are gone,
		# `open_sessions` is empty, and the overlap is trivially zero — the check
		# passes having compared nothing.
		#
		# AGAINST THE TABLE, not the other array: `plan_history_28d` is windowed on
		# BOTH sides, so restricting to ids it mentions excludes every phantom
		# outside the window, such as one dated 2099. `planned_sessions` has no
		# window and is the thing the payload claims about, so the assertion is the
		# invariant itself: nothing `open_sessions` offers may be anything but open
		# in the table. That constrains rows nobody named without inheriting a
		# second query's date bounds.
		open_ids = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' plan 2>/dev/null | jq -r '[.data.open_sessions[].id] | join(\",\")'"))
		# THREE conjuncts, and the third is not a spare: `id IN (…)` is silent about an
		# offered id resolving to NO row (999999 matches nothing, COUNT stays 0).
		# Named-id checks close TRANSFORMATION; they structurally cannot close
		# ADDITION — a fabricated id is a phantom with no row behind it, and a
		# synthesised `UNION ALL SELECT 999999, …` row passed the whole suite while
		# producing an id the agent will try to `complete` and cannot.
		# The count equality closes DROPPED open rows too; both sides read live state
		# in the same breath, so nothing rots when a fixture edit adds a session.
		# Between them: promotion, fabrication, duplication, thinning. One residual
		# left alone: dropping one open row AND adding one fabricated id keeps the
		# count equal — no constructible mutation loses one and gains one, so that
		# term is deleted where the fabrication term is not.
		check!("nothing `open_sessions` offers is anything but open in planned_sessions, and it offers every one of them", open_ids != "" and Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM planned_sessions WHERE id IN (${open_ids}) AND COALESCE(status,'open') <> 'open';")) == "0" and str_to_i64(pj!(".data.open_sessions | length")) == str_to_i64(Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM planned_sessions WHERE COALESCE(status,'open') = 'open';"))))?
		# The guard measures the population the CHECK depends on — the table, not
		# `plan_history_28d`, which is windowed both sides while the table is not.
		# What disarms this check is a table with nothing to promote, and that is
		# what is asserted (7 non-open rows at this point). No overlap conjunct:
		# after cleanup `open_sessions` is empty and `open_ids != ""` inside the
		# check already goes red.
		check!("...over a non-empty offer, against a table holding non-open rows to promote", open_ids != "" and str_to_i64(Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM planned_sessions WHERE COALESCE(status,'open') <> 'open';"))) > 0)?

		# ── cleanup: the loop leaves no trace ───────────────────────────────
		# Deleted by id, and the deletion asserted — every counter this scenario moved has to
		# come back, or a later scenario inherits a session it never created.
		# The BYSTANDER goes too, and it is compared against `pre_planned` rather than
		# `base_planned` for the same reason `pre_unplanned` exists: the state to return to is
		# the one from before this scenario built anything, not the baseline the deltas are
		# measured against. `base_planned` is read AFTER the bystander, so comparing against it
		# let the bystander leak while the check reported the plan restored — measured, one row
		# and one open session inherited by every scenario after this one.
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${sid}; DELETE FROM planned_sessions WHERE id = ${sid_other}; DELETE FROM activity_metrics WHERE activity_id = 9220; DELETE FROM activities WHERE id = 9220;")
		check!("the loop left the plan exactly as it found it", str_to_i64(pj!(".data.adherence_28d.planned")) == pre_planned and str_to_i64(pj!(".data.adherence_28d.completed")) == base_completed and str_to_i64(pj!(".data.adherence_28d.unplanned_activities")) == pre_unplanned)?
		check!("...leaving no open session behind either, bystander included", str_to_i64(pj!(".data.open_sessions | length")) == base_open_len - 1)?
		Ok({})
	}
}
