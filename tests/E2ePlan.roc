# Offline checks of planning: complete latest, the week plan, the plan lifecycle,
# relabel, targets, threshold tests and events.

import E2eKit exposing [Ctx, check!, jq_file!, lacks!, need, payload_conforms!, run_to_file!, sfloat, sh!, sql!, str_to_i64, stride!, stride_human!, strjq!, validate_file!, validate_schema!]

E2ePlan :: [].{
	# `week` and `plan` read the same two tables and answer the same question about them, and
	# they are DELIBERATELY allowed to disagree in exactly one place. Nothing tested that.
	#
	# The assertion is not "they agree". It is: for every session in the shared window they
	# classify identically, EXCEPT that an activity whose skip tombstone was superseded is
	# `unplanned` to `week` and is not counted as unplanned by `plan`. Plan.roc states the
	# divergence in a comment and gives the reason — for adherence, counting it would make one
	# ride both substituted and unplanned.
	#
	# Its OWN scenario rather than a leg of the agent loop, which is the right home for it:
	# that loop's thesis is that ONE payload is self-consistent, and a cross-command
	# red there would be ambiguous between "plan drifted", "week drifted", and "the sanctioned
	# difference moved".
	#
	# Runs AFTER b_agent_loop! and before the database rebuilds, for the same reason it does:
	# the comparison needs a populated adherence window, and an empty one would make every set
	# equality below true.
	# ── `complete latest` resolves BOTH ids - the latest activity and the
	# open session on that activity's own day - and hands them to the unchanged
	# completion path. The checks below pin the resolution, not the completion:
	# that it picks the right pair, refuses by name when the day holds no open
	# session, and still carries the date guards `latest` has always carried.
	b_complete_latest! : Ctx => Try({}, _)
	b_complete_latest! = |ctx| {
		# An EMPTY database first, in its own sandbox: a first run is the state most
		# likely to meet these commands, and both must name it. No other check runs
		# either command against an empty database, and `internal_error` validates
		# against the envelope like any other code - so these two are the only gate
		# standing between a named refusal and the catch-all.
		ehome = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		ini = run_to_file!({ ..ctx, home: ehome }, "init")
		check!("init's payload, creating the database, conforms to its schema", validate_file!(ini, "init") == "")?
		_ = sh!("rm -f '${ini}'")
		empty_rate = Str.trim(sh!("HOME='${ehome}' STRIDE_FORMAT=json '${ctx.bin}' rate latest 5 | jq -r '.error.code'"))
		empty_done = Str.trim(sh!("HOME='${ehome}' STRIDE_FORMAT=json '${ctx.bin}' complete latest | jq -r '.error.code'"))
		check!("rate latest names an empty database rather than failing internally (${empty_rate})", empty_rate == "no_activities")?
		check!("...and so does complete latest (${empty_done})", empty_done == "no_activities")?
		_ = sh!("rm -rf '${ehome}'")

		# seeded on its own far-future day so nothing else in the run competes for
		# "latest", and removed at the end so later passes see the fixture as found
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) VALUES (9601,'resolver ride','Ride','2097-04-02T09:00:00Z',3600,30000,0);")
		check!("complete latest refuses by name when that day holds no open session", strjq!(ctx, ["complete", "latest"], ".error.code") == "no_open_session")?
		_ = stride!(ctx.bin, ctx.home, ["plan", "add", "2097-04-02", "endurance", "Z2 60min", "resolver probe"])
		sid = Str.trim(sql!(ctx.db, "SELECT id FROM planned_sessions WHERE target_date='2097-04-02';"))
		cl = run_to_file!(ctx, "complete latest")
		check!("...and links that day's open session to that day's activity", jq_file!(cl, ".data.activity_id | tostring") == "9601")?
		check!("complete latest's payload conforms to its schema", validate_file!(cl, "complete") == "")?
		_ = sh!("rm -f '${cl}'")
		check!("...the session it closed is the one seeded on the activity's day", Str.trim(sql!(ctx.db, "SELECT COALESCE(completed_activity_id,0) FROM planned_sessions WHERE id=${sid};")) == "9601")?
		# a second run finds nothing open on that day - the same refusal, which is
		# also what makes the command safe to re-run
		check!("...and a re-run refuses rather than re-linking", strjq!(ctx, ["complete", "latest"], ".error.code") == "no_open_session")?
		# the date guards travel with the resolver: one malformed row anywhere
		# refuses the whole resolution rather than ranking around it
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) VALUES (9602,'bad clock','Ride','2097-04-03T37:00:00Z',3600,30000,0);")
		check!("complete latest carries the same date guard rate latest carries", strjq!(ctx, ["complete", "latest"], ".error.code") == "unreadable_activity_date")?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE target_date='2097-04-02'; DELETE FROM activities WHERE id IN (9601,9602);")
		Ok({})
	}

	b_week_plan! : Ctx => Try({}, _)
	b_week_plan! = |ctx| {
		pj! = |q| Str.trim(strjq!(ctx, ["plan"], q))
		# ── half one: they agree everywhere else ────────────────────────────
		#
		# SEEDED, not borrowed. At this point in the run `plan_history_28d` holds
		# TWO rows, both skipped with neither link set — so a comparison over the
		# fixture as found would never exercise a `done` row, a
		# `completed_activity_id`, or a substitute link, which is three quarters of
		# what the two commands have to agree about.
		#
		# One session per classification, each on its OWN day: `plan add` revises
		# rather than inserts when the date already holds an open session, so two
		# probes sharing a date collapse into one row and the set silently shrinks.
		# The highest id BEFORE this scenario builds anything is read, so the check
		# below can tell an INSERT from a revision of a foreign row: the three probe
		# dates are not this scenario's to reserve (wpa is today-3, which is
		# b_agent_loop!'s ctx.d1, and wpc is today-5, its bystander's day).
		# Comparing the three ids to EACH OTHER cannot see a revision — a foreign id
		# is still distinct from the other two — and the cleanup sweep at the end
		# would then DELETE another scenario's row.
		wp_max_before = str_to_i64(Str.trim(sql!(ctx.db, "SELECT COALESCE(MAX(id),0) FROM planned_sessions;")))
		wpa = Str.trim(sh!("TZ=${ctx.tz} date -v-3d +%F 2>/dev/null || TZ=${ctx.tz} date -d '3 days ago' +%F"))
		wpb = Str.trim(sh!("TZ=${ctx.tz} date -v-4d +%F 2>/dev/null || TZ=${ctx.tz} date -d '4 days ago' +%F"))
		wpc = Str.trim(sh!("TZ=${ctx.tz} date -v-5d +%F 2>/dev/null || TZ=${ctx.tz} date -d '5 days ago' +%F"))
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_watts,avg_hr) VALUES (9251,'wp done ride','Ride','${wpb}T07:00:00Z',3600,25000,190,145),(9252,'wp sub ride','Ride','${wpc}T07:00:00Z',3600,25000,190,145);")
		wp_open = Str.trim(strjq!(ctx, ["plan", "add", "${wpa}", "endurance", "wp open", "stays open"], ".data.id"))
		wp_done = Str.trim(strjq!(ctx, ["plan", "add", "${wpb}", "endurance", "wp done", "gets completed"], ".data.id"))
		_ = strjq!(ctx, ["complete", wp_done, "9251"], ".data.id")
		wp_skip = Str.trim(strjq!(ctx, ["plan", "add", "${wpc}", "endurance", "wp skipped", "gets substituted"], ".data.id"))
		_ = strjq!(ctx, ["skip", wp_skip, "swapped", "9252"], ".data.id")
		check!("the three probe sessions are distinct rows, not one revised three times", wp_open != wp_done and wp_done != wp_skip and wp_open != wp_skip and wp_open != "" and wp_done != "" and wp_skip != "")?
		check!("...and all three are rows this scenario INSERTED, not foreign rows it revised", str_to_i64(wp_open) > wp_max_before and str_to_i64(wp_done) > wp_max_before and str_to_i64(wp_skip) > wp_max_before)?
		check!("...and they cover the two classifications with LINKS, which the fixture had none of", pj!("[.data.plan_history_28d[] | select(.id == ${wp_done}) | .status] | join(\",\")") == "done" and pj!("[.data.plan_history_28d[] | select(.id == ${wp_skip}) | .status] | join(\",\")") == "skipped")?
		# Compared as SETS through jq over both payloads at once, rather than field by field in
		# Roc. Two `strjq!` calls could not do it: `week all` covers the whole log while
		# `plan_history_28d` covers 28 days, so one side is a superset and the assertion is
		# "every plan row appears in week, unchanged" — a lookup per row, not a string equality.
		pf = Str.trim(sh!("mktemp"))
		wf = Str.trim(sh!("mktemp"))
		_ = sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' plan > '${pf}' 2>/dev/null")
		_ = sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' week all > '${wf}' 2>/dev/null")
		# `// 0` on all three link fields, on both sides, because null and absent must compare equal
		# here. Neither payload ever emits null — both queries COALESCE the links to 0 —
		# so this is a harmless no-op kept for the shape, not a fix for an observed
		# mismatch.
		mismatched = Str.trim(sh!("jq -rn --slurpfile p '${pf}' --slurpfile w '${wf}' '[$p[0].data.plan_history_28d[] | . as $s | (($w[0].data | map(select(.id == $s.id)) | first) // null) as $x | select($x == null or $x.status != $s.status or (($x.completed_activity_id // 0) != ($s.completed_activity_id // 0)) or (($x.substitute_activity_id // 0) != ($s.substitute_activity_id // 0)) or (($x.superseded_activity_id // 0) != ($s.superseded_activity_id // 0))) | ($s.id | tostring)] | join(\",\")'"))
		compared = Str.trim(sh!("jq -rn --slurpfile p '${pf}' '$p[0].data.plan_history_28d | length'"))
		# NON-EMPTY first: an empty history makes the set equality below vacuously
		# true. The floor is what this fixture actually holds at this point, not a
		# round number. BOTH payloads measured, not just the left one. `sh!` returns
		# stdout and discards the exit code, so if `wf` ends up without a `.data`
		# array — empty file, crash, or an error envelope — the jq expression fails
		# at `null | map(...)`, prints nothing, and `mismatched == ""` reads as
		# PERFECT AGREEMENT. `compared` reads only `pf`, so it alone would leave the
		# side the check is actually about unmeasured.
		week_rows = Str.trim(sh!("jq -rn --slurpfile w '${wf}' '$w[0].data | length'"))
		_ = sh!("rm -f '${pf}' '${wf}'")
		check!("the two commands have a shared window to disagree about", str_to_i64(compared) >= 5)?
		check!("...and both payloads were actually read, not just the left one", str_to_i64(week_rows) >= str_to_i64(compared))?
		check!("week and plan classify every session in it identically", mismatched == "")?

		# ── half two: the one sanctioned disagreement, in exactly its direction ──
		#
		# Built rather than borrowed. A superseded tombstone needs two sessions on ONE date: the
		# first skipped WITH a substitute, the second alive. `plan add` revises rather than
		# inserts when the date already holds an OPEN session, so the order is load-bearing —
		# the first must be skipped BEFORE the second is added, or the second silently becomes a
		# revision of the first and there is only ever one row.
		# Read BEFORE the probe exists, so the restore check at the end compares against the
		# state to return TO rather than against a mid-probe number. Getting that wrong gives a
		# cleanup assertion that is satisfied by the probe still being linked — it would read
		# `base_unplanned - 1` either way, and could not tell a restored window from a leaked
		# one. The agent-loop scenario above records the same trap, in the same words.
		pre_unplanned = str_to_i64(pj!(".data.adherence_28d.unplanned_activities"))
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_watts,avg_hr) VALUES (9250,'divergence probe','Ride','${ctx.today}T07:00:00Z',3600,25000,190,145);")
		base_unplanned = str_to_i64(pj!(".data.adherence_28d.unplanned_activities"))
		check!("the probe activity starts out unplanned to plan, so the divergence is a CHANGE", base_unplanned == pre_unplanned + 1)?
		dsid1 = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.today}", "endurance", "divergence probe session", "the one that will be skipped"], ".data.id"))
		_ = strjq!(ctx, ["skip", dsid1, "swapped for the probe ride", "9250"], ".data.id")
		dsid2 = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.today}", "endurance", "divergence successor", "supersedes the tombstone above"], ".data.id"))
		# `dsid1` gets the same INSERT-not-revision term the three agreement probes got, and it
		# needs it more than they do: it is added on ctx.today, a date that already holds two
		# rows, and it inserts only because both are SKIPPED. The moment an earlier scenario
		# leaves an OPEN session on today, `plan add` revises it — `dsid1` becomes a foreign id,
		# `dsid1 != dsid2` still passes, and the cleanup sweep below deletes another scenario's
		# row. `dsid2` needs no term: `dsid1` is skipped by the time it is added, so it always
		# inserts.
		check!("the fixture really made two sessions on one date, not one revised twice", dsid1 != dsid2 and dsid1 != "" and dsid2 != "" and str_to_i64(dsid1) > wp_max_before)?
		# `week`, not `week all`: the unplanned merge is scoped to the current week by
		# construction (`WHERE :all = 0`), so `week all` never carries these rows at all.
		check!("`week` calls the superseded substitute unplanned", Str.trim(strjq!(ctx, ["week"], "[.data[] | select(.activity_id == 9250) | .status] | join(\",\")")) == "unplanned")?
		check!("...while `plan` does NOT count it, which is the sanctioned divergence", str_to_i64(pj!(".data.adherence_28d.unplanned_activities")) == base_unplanned - 1)?
		# BOTH directions of that one row. Without this, `plan` dropping the activity for any
		# unrelated reason would satisfy the check above — the count falling by one is also what
		# a lost row looks like. The link is what makes it a substitution rather than an absence.
		check!("...because it is still linked as the substitution it was", pj!("[.data.plan_history_28d[] | select(.substitute_activity_id == 9250) | .status] | join(\",\")") == "skipped")?
		# Everything this scenario created, in one sweep: the divergence pair AND the three
		# agreement probes. Split across two cleanups earlier, and the second one silently did
		# not run when the first check failed — leaving five sessions and three activities for
		# every scenario after this to inherit. One `?` short-circuits the rest of the function.
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (${dsid1}, ${dsid2}, ${wp_open}, ${wp_done}, ${wp_skip}); DELETE FROM activity_metrics WHERE activity_id IN (9250,9251,9252); DELETE FROM activities WHERE id IN (9250,9251,9252);")
		check!("the divergence probe left the window as it found it", str_to_i64(pj!(".data.adherence_28d.unplanned_activities")) == pre_unplanned)?
		# Negative membership, so it needs the companion: `length == "0"` is also what an
		# EMPTIED history returns, which is the degeneracy the agent-loop scenario documents at
		# its bystander. History holds b_plan!'s two rows at this moment, so the companion is
		# free.
		check!("...and no probe session survived it", pj!("[.data.plan_history_28d[] | select(.id == ${wp_open} or .id == ${wp_done} or .id == ${wp_skip} or .id == ${dsid1} or .id == ${dsid2})] | length") == "0" and str_to_i64(pj!(".data.plan_history_28d | length")) > 0)?
		Ok({})
	}

	# ── plan lifecycle: revise-in-place, skip, re-plan, done ─────────────
	b_plan! : Ctx => Try({}, _)
	b_plan! = |ctx| {
		# a bad date is refused at the door — planned_sessions is judgment tier,
		# so a typo there cannot be re-derived and would belong to no training week.
		# The rejects below include shapes that PARSE — the last two would be silently
		# normalized to a different day than the one typed.
		# Apostrophes must round-trip byte-for-byte: they guard against any code path that
		# splices text into SQL, and against ever reaching for a
		# splice again — a broken round trip either corrupts the text or fails the
		# INSERT loudly. stride! (direct exec) rather than strjq!: the sh-based jq
		# wrapper single-quotes its args, so an apostrophed arg breaks the TEST's own
		# quoting before stride ever sees it.
		apo_detail = "coach's 3x12' @ FTP — don''t skip; O'Brien's rule"
		apo_out = stride!(ctx.bin, ctx.home, ["plan", "add", "2099-03-01", "threshold", apo_detail, "it's the plan"])
		check!("a detail full of apostrophes inserts", Str.contains(apo_out, "\"target_date\":\"2099-03-01\""))?
		apo_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions WHERE target_date = '2099-03-01';"))
		stored = Str.trim(sql!(ctx.db, "SELECT detail FROM planned_sessions WHERE id = ${apo_id};"))
		check!("...and round-trips byte-for-byte", stored == apo_detail)?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${apo_id};")

		check!("a non-date is refused", Str.contains(stride!(ctx.bin, ctx.home, ["plan", "add", "tomorrow", "vo2max", "d", "r"]), "bad_date"))?
		check!("an unpadded date is refused", Str.contains(stride!(ctx.bin, ctx.home, ["plan", "add", "2099-1-2", "vo2max", "d", "r"]), "bad_date"))?
		check!("an impossible day is refused", Str.contains(stride!(ctx.bin, ctx.home, ["plan", "add", "2099-02-30", "vo2max", "d", "r"]), "bad_date"))?
		check!("a timestamp is refused", Str.contains(stride!(ctx.bin, ctx.home, ["plan", "add", "2099-01-01T06:00:00Z", "vo2max", "d", "r"]), "bad_date"))?
		# refused means NOT WRITTEN — the guard runs before the db is opened, so the very
		# next add must still be id 1. Without that, this check would read id 5.
		check!("plan add id 1", strjq!(ctx, ["plan", "add", "2099-01-01", "vo2max", "d", "r"], ".data.id") == "1")?
		# re-planning an open date REVISES it in place (same id 1), not a refuse + tombstone
		check!("re-plan revises open in place", strjq!(ctx, ["plan", "add", "2099-01-01", "threshold", "d", "r"], ".data.id") == "1")?
		check!("skip session", Str.contains(stride!(ctx.bin, ctx.home, ["skip", "1", "sick"]), "\"session_id\""))?
		check!("re-plan after skip id 2", strjq!(ctx, ["plan", "add", "2099-01-01", "threshold", "d2", "r2"], ".data.id") == "2")?
		check!("complete session", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "2", "101"]), "\"session_id\""))?
		check!("session 1 skipped with reason", strjq!(ctx, ["week", "all"], ".data[] | select(.id==1) | .skipped_reason") == "sick")?
		check!("session 1 status skipped", strjq!(ctx, ["week", "all"], ".data[] | select(.id==1) | .status") == "skipped")?
		check!("session 2 done", strjq!(ctx, ["week", "all"], ".data[] | select(.id==2) | .status") == "done")?
		check!("session 2 completed activity 101", strjq!(ctx, ["week", "all"], ".data[] | select(.id==2) | .completed_activity_id") == "101")?
		check!("complete nonexistent session", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "999", "101"]), "session_not_found"))?
		# complete_rest! is a SEPARATE parse from the two-argument form above
		check!("an exponent id is refused by the rest-day complete", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "2e0"]), "bad_id"))?
		# The strict id parse on the OTHER judgment-tier writes. `2e0` is session 2 and `3e2` is
		# activity 300 under the widened stdlib -- both real rows here, so these
		# fail if the narrowing goes instead of trading one error for another. NOT
		# `1.01e2`: a fractional mantissa does not parse either way, so that form
		# returns bad_id with or without the narrowing and proves nothing.
		check!("an exponent session id is refused by complete", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "2e0", "101"]), "bad_id"))?

		check!("complete nonexistent activity", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "2", "88888"]), "activity_not_found"))?
		check!("skip nonexistent session", Str.contains(stride!(ctx.bin, ctx.home, ["skip", "999", "x"]), "session_not_found"))?
		# ── substitutions: a skip can name the activity that replaced the plan ──
		# today-dated so the ThisWeek window sees both the session and the activity
		today_sess = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.today}", "threshold", "sub test", "r"], ".data.id"))
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (300,'unplanned spin','Ride','${ctx.today}T08:00:00Z',3600,20000,120);")
		# 3e2 addresses a REAL id (300), not 1e1: that resolves to 10, absent from the
		# fixture, so both the narrowed and the widened binary answer activity_not_found
		# and the check proves nothing.
		check!("an exponent activity id is refused", Str.contains(stride!(ctx.bin, ctx.home, ["--json", "activity", "3e2"]), "activity_not_found"))?
		# `complete!` validates the SESSION before the activity, so this needs a session that
		# EXISTS as well as activity 300. Placed earlier with session 3 absent, it returned
		# session_not_found and killed its mutant by accident, proving nothing about the
		# activity-id parse.
		ex_sess = Str.trim(sql!(ctx.db, "SELECT id FROM planned_sessions WHERE status='open' ORDER BY id LIMIT 1;"))
		check!("an exponent activity id is refused by complete", Str.contains(stride!(ctx.bin, ctx.home, ["complete", ex_sess, "3e2"]), "bad_id"))?
		check!("...while the id it would have meant does resolve", Str.contains(stride!(ctx.bin, ctx.home, ["--json", "activity", "300"]), "\"id\":300"))?
		# before any link: the activity surfaces as an UNPLANNED row in week
		check!("unlinked activity shows as unplanned", strjq!(ctx, ["week"], "[.data[] | select(.status == \"unplanned\" and .activity_id == 300)] | length") == "1")?
		# The label the athlete reads is `unlinked`, in the JSON `status_shown` and in the
		# table, while `status` keeps the v3 contract value `unplanned`. The table check
		# finds the activity's own line by its name and requires the label ON that line,
		# so a label printed elsewhere in the week cannot satisfy it.
		check!("an unclaimed activity reads unlinked in status_shown while status stays unplanned", strjq!(ctx, ["week"], "[.data[] | select(.activity_id == 300) | .status + \"/\" + .status_shown] | join(\",\")") == "unplanned/unlinked")?
		unlinked_lines = List.keep_if(Str.split_on(stride_human!(ctx.bin, ctx.home, ["week"]), "\n"), |l| Str.contains(l, "unplanned spin"))
		check!("...and the human week table labels its row unlinked", List.len(unlinked_lines) == 1 and List.all(unlinked_lines, |l| Str.contains(l, " unlinked ")))?
		# anti-stable-sort regression pin: today's SESSION row precedes today's
		# unplanned row — ties must order sessions first, never reversed
		check!("session precedes unplanned on the same day", strjq!(ctx, ["week"], "[.data[] | select(.target_date == \"${ctx.today}\") | .status] | index(\"unplanned\") > 0") == "true")?
		check!("skip with substitute refuses a bogus activity", Str.contains(stride!(ctx.bin, ctx.home, ["skip", today_sess, "x", "88888"]), "activity_not_found"))?
		# The strict id parse on skip's SUBSTITUTE id: 3e2 is activity 300, which the next line
		# links for real, so this fails if the narrowing goes rather than trading
		# one not-found for another.
		check!("skip refuses an exponent substitute id", Str.contains(stride!(ctx.bin, ctx.home, ["skip", today_sess, "x", "3e2"]), "bad_id"))?
		check!("skip with substitute links the activity", Str.contains(stride!(ctx.bin, ctx.home, ["skip", today_sess, "rode easy instead", "300"]), "\"substitute_activity_id\""))?
		check!("week carries the substitute id", strjq!(ctx, ["week"], "[.data[] | select(.substitute_activity_id == 300)] | length") == "1")?
		# once linked, the activity is no longer unplanned — one row, not two
		check!("linked substitute leaves no unplanned row", strjq!(ctx, ["week"], "[.data[] | select(.status == \"unplanned\" and .activity_id == 300)] | length") == "0")?
		# the HUMAN table renders the link as an arrow and unplanned ids as "-"
		human_week = stride_human!(ctx.bin, ctx.home, ["week"])
		check!("human week renders the substitute arrow", Str.contains(human_week, "→ 300"))?
		# one activity, one story: a LIVE claim (the visible skip on today) refuses a
		# second claim from another date, and the error names the blocking session
		extra_sess = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d1}", "endurance", "double claim probe", "r"], ".data.id"))
		dc_out = stride!(ctx.bin, ctx.home, ["skip", extra_sess, "x", "300"])
		check!("double-claiming a linked activity is refused", Str.contains(dc_out, "activity_already_linked"))?
		check!("...naming the blocking session", Str.contains(dc_out, "#${today_sess}"))?
		_ = stride!(ctx.bin, ctx.home, ["skip", extra_sess, "cleanup"])
		# re-planning the day must NOT hide the substitute: the superseded tombstone
		# keeps its reference invisible, so the activity RETURNS as an unplanned row
		# rather than vanishing from the week entirely
		replan = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.today}", "threshold", "re-planned", "r"], ".data.id"))
		check!("superseded substitute resurfaces as unplanned", strjq!(ctx, ["week"], "[.data[] | select(.status == \"unplanned\" and .activity_id == 300)] | length") == "1")?
		# ...and acting on the advertised-free activity SUCCEEDS: the claim steals
		# the display-dead tombstone link instead of refusing what week just
		# offered. ...and complete it ONCE first with a different activity, so the
		# steal lands on an already-done session — the only payload in the suite
		# carrying non-zero `replaced_activity` and `released_substitute_of`
		# together, the ReleasedFrom arm, and the only check on that arm.
		# TWO scenarios, not one fused: the fused state is UNREACHABLE through the
		# CLI — every write setting `completed_activity_id` NULLs
		# `substitute_activity_id` in the same statement, and `skip`'s Sub arm
		# refuses a done row — so `replaced_activity` and `dropped_substitute` are
		# mutually exclusive, and a check needing both would probe a hand-edited
		# database, exercising the arm only against impossible input. Scenario A: an
		# already-DONE victim, claimed by a tombstone-held activity — reports
		# `replaced_activity` + `released_substitute_of`.
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (302,'first claim','Ride','${ctx.today}T05:00:00Z',1800,9000);")
		_ = stride!(ctx.bin, ctx.home, ["complete", replan, "302"])
		steal_json = stride!(ctx.bin, ctx.home, ["complete", replan, "300"])
		check!("claiming a tombstone-held activity steals the link", Str.contains(steal_json, "\"session_id\""))?
		check!("...and the SAME payload names the completion it erased", Str.contains(steal_json, "\"replaced_activity\":302"))?
		check!("...alongside the session it stole the link from", Str.contains(steal_json, "\"released_substitute_of\""))?
		check!("...while dropping no substitute, which that row cannot hold", Str.trim(sh!("printf '%s' '${steal_json}' | jq -r '.data.dropped_substitute | tojson'")) == "0")?
		# ...and a steal payload is the one the schema has to admit. The four
		# conformance lines in the action block all land on non-steal arms, so this
		# is the only check of `released_substitute_of` against complete.json.
		check!("...and a steal payload conforms to complete.json", payload_conforms!("complete, held in steal_json", "printf '%s' '${steal_json}'", ".data", "complete"))?
		# ...and the human sentence carries BOTH clauses. The arm builds one string from two
		# independent notes, so a clause dropped there is invisible to any JSON assertion.
		# ...re-staged rather than re-read, because the steal CONSUMED the tombstone link: a
		# second `complete replan 300` takes the NothingReleased arm and would assert the
		# two-clause sentence against a one-clause one. Put 300 back on the tombstone and hand
		# `replan` back to 302, so the human run sees the same state the JSON run did.
		_ = stride!(ctx.bin, ctx.home, ["complete", replan, "302"])
		_ = sql!(ctx.db, "UPDATE planned_sessions SET substitute_activity_id = 300 WHERE id = ${today_sess};")
		steal_human = stride_human!(ctx.bin, ctx.home, ["complete", replan, "300"])
		check!("...and the human line carries both clauses at once", Str.contains(steal_human, "replacing activity 302") and Str.contains(steal_human, "released its old substitute link on session #${today_sess}"))?
		# ...and the REMEDY the note prints is asserted by RUNNING it, not by matching its text.
		# Swapping the two ids in that sentence — `stride complete <activity> <session>` — was
		# fully green and printed confidently wrong advice that answers `session_not_found`.
		# Running it is the stronger claim anyway: the overwrite is exactly invertible on this
		# row, because a row holding a completion cannot also hold a substitute (the
		# mutual-exclusivity note above), so nothing else on it is left un-restored.
		check!("...and the remedy it prints names the right two ids in the right order", Str.contains(steal_human, "`stride complete ${replan} 302`"))?
		# ...and separately, that its pronoun is SCOPED. Bundled into one check, a harmless
		# reword failed under a label about ids, pointing the next reader at ids that are fine.
		# This half is not decoration: the unscoped "puts it back" over-promised, because on
		# this arm the same call also clears a substitute link on a DIFFERENT session and
		# re-running does not bring that back.
		check!("...with the pronoun scoped, since the cross-session damage is NOT undone by it", Str.contains(steal_human, "puts this session's completion back"))?
		_ = stride!(ctx.bin, ctx.home, ["complete", replan, "302"])
		check!("...and running it verbatim restores the completion it named", Str.trim(sql!(ctx.db, "SELECT COALESCE(completed_activity_id,0) FROM planned_sessions WHERE id = ${replan};")) == "302")?
		_ = stride!(ctx.bin, ctx.home, ["complete", replan, "300"])
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 302;")
		check!("the tombstone link was released", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM planned_sessions WHERE substitute_activity_id = 300;")) == "0")?
		# ── Scenario B: a victim SKIPPED WITH A SUBSTITUTE, claimed by a
		# tombstone-held activity. Reports `dropped_substitute` +
		# `released_substitute_of` — the arm nothing reached: a mutant reporting
		# `dropped_substitute` only when `replaced != 0` was fully green, because the
		# only test touching this arm used a hand-edited row holding both. Built with
		# ordinary commands end to end, because the point is that a user gets here in
		# four steps.
		# TWO trios, not one re-staged: the steal consumes both links and the victim
		# ends `done`, so `skip` refuses to re-stage — no CLI way, and raw SQL is what
		# produced the impossible fixture above. The victim and holder are on
		# DIFFERENT dates: `plan add` on a date with a session supersedes it, which is
		# how the holder's tombstone is made; on the victim's date it would supersede
		# the victim.
		bstage! = |vday, hday, sub_act, claim_act| {
			vic = Str.trim(strjq!(ctx, ["plan", "add", vday, "endurance", "B victim", "r"], ".data.id"))
			hold = Str.trim(strjq!(ctx, ["plan", "add", hday, "endurance", "B holder", "r"], ".data.id"))
			_ = stride!(ctx.bin, ctx.home, ["skip", vic, "did ${sub_act} instead", sub_act])
			_ = stride!(ctx.bin, ctx.home, ["skip", hold, "did ${claim_act} instead", claim_act])
			# ...and supersede the holder, so the claimant's link is display-dead and stealable
			sup = Str.trim(strjq!(ctx, ["plan", "add", hday, "endurance", "B supersedes holder", "r"], ".data.id"))
			Ok({ vic, hold, sup })
		}
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (306,'B victim substitute','Ride','2099-10-01T07:00:00Z',1800,9000),(307,'B claimant','Ride','2099-10-02T08:00:00Z',1800,9000),(308,'B2 victim substitute','Ride','2099-10-03T07:00:00Z',1800,9000),(309,'B2 claimant','Ride','2099-10-04T08:00:00Z',1800,9000);")
		b1 = bstage!("2099-10-01", "2099-10-02", "306", "307")?
		b_json = stride!(ctx.bin, ctx.home, ["complete", b1.vic, "307"])
		check!("a claim on a substituted session names the substitute it destroyed", Str.contains(b_json, "\"dropped_substitute\":306"))?
		check!("...alongside the session it stole the claimant's link from", Str.contains(b_json, "\"released_substitute_of\":${b1.hold}"))?
		# ...and `replaced_activity` is 0 here, which is not a weaker assertion but the one that
		# proves the two fields are independent: a `dropped_substitute` wired to fire only when
		# `replaced_activity` does would report 0 on this payload, and that mutant was green.
		check!("...while replacing no completion, because a skipped row holds none", Str.trim(sh!("printf '%s' '${b_json}' | jq -r '.data.replaced_activity | tojson'")) == "0")?
		check!("...and the substitute link really is gone from the row", Str.trim(sql!(ctx.db, "SELECT COALESCE(substitute_activity_id,0) FROM planned_sessions WHERE id = ${b1.vic};")) == "0")?
		check!("...and this payload conforms too", payload_conforms!("complete, held in b_json", "printf '%s' '${b_json}'", ".data", "complete"))?
		b2 = bstage!("2099-10-03", "2099-10-04", "308", "309")?
		b_human = stride_human!(ctx.bin, ctx.home, ["complete", b2.vic, "309"])
		check!("...and the human line names both, on a fresh instance of the same state", Str.contains(b_human, "dropping substitute activity 308") and Str.contains(b_human, "released its old substitute link on session #${b2.hold}"))?
		check!("...without claiming a completion was replaced", lacks!(b_human, "replacing activity"))?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE target_date LIKE '2099-10-%'; DELETE FROM activities WHERE id IN (306, 307, 308, 309);")
		# a bare re-skip PRESERVES a substitute link (judgment-tier survives wording fixes)
		resess = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d1}", "endurance", "reskip probe", "r"], ".data.id"))
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (303,'probe spin','Ride','${ctx.d1}T09:00:00Z',1800,9000),(3050,'promotion probe act','Ride','${ctx.d2}T09:00:00Z',1800,9000),(3051,'promotion probe act 2','Ride','${ctx.d1}T10:00:00Z',1800,9000);")
		_ = stride!(ctx.bin, ctx.home, ["skip", resess, "first wording", "303"])
		reskip_out = stride!(ctx.bin, ctx.home, ["skip", resess, "second wording"])
		check!("bare re-skip keeps the substitute link", Str.trim(sql!(ctx.db, "SELECT COALESCE(substitute_activity_id,0) FROM planned_sessions WHERE id = ${resess};")) == "303")?
		check!("...and says so in the output", Str.contains(reskip_out, "kept_substitute"))?
		# completing a substituted session clears the arrow — the completion IS the story
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (304,'real evidence','Ride','${ctx.d1}T18:00:00Z',1800,9000);")
		comp_sub = stride!(ctx.bin, ctx.home, ["complete", resess, "304"])
		check!("completion clears the substitute link", Str.trim(sql!(ctx.db, "SELECT COALESCE(substitute_activity_id,0) FROM planned_sessions WHERE id = ${resess};")) == "0")?
		# ...and SAYS which link it destroyed. The clearing alone can pass while nothing
		# reports it, and reading only `completed_activity_id` makes that
		# worse rather than better: this call — which erases the only record that the athlete
		# did 303 in place of this session — answers `replaced_activity: 0`, an affirmative
		# "nothing was replaced". `skip` treats the same column as worth reporting in both
		# directions (`kept_substitute`, `released_substitute`) and calls it judgment-tier data
		# that is never silently destroyed by a wording fix; `complete` destroys it outright.
		check!("...and names the substitute it destroyed doing so", Str.contains(comp_sub, "\"dropped_substitute\":303"))?
		# re-staged like the steal above: the completion CONSUMED the link, so a bare
		# re-run asserts against a state with nothing to drop. The asymmetry is why
		# every negative check below needs its own re-stage while the
		# `replaced_activity` ones do not: a same-activity re-complete REWRITES
		# `completed_activity_id` to the same value (prior.p survives) but NULLs
		# `substitute_activity_id` (prior.s does not) — copying the shape one field
		# over without the re-stage yields an assertion that holds for every
		# implementation.
		# STAGED, not hand-edited: bolting `substitute_activity_id` onto a done row
		# creates the exact pairing Plan.roc declares impossible — the only place in
		# the suite creating the pair was a test asserting the code never creates it.
		# Its own session and activity: 304 and 300 are both taken
		# (`activity_already_linked`); 303 is free, consumed above as a substitute
		# rather than linked.
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (3055,'human line drop probe','Ride','2099-11-02T07:00:00Z',1800,9000);")
		hsess = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d2}", "endurance", "human line drop probe", "r"], ".data.id"))
		_ = stride!(ctx.bin, ctx.home, ["skip", hsess, "did 303 instead", "303"])
		check!("...in the human line too", Str.contains(stride_human!(ctx.bin, ctx.home, ["complete", hsess, "3055"]), "dropping substitute activity 303"))?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${hsess}; DELETE FROM activities WHERE id = 3055;")
		# ...while a completion that destroyed no substitute says 0 rather than
		# going silent — the always-present half, without which a constant-303 field
		# passes the check above. `strjq!` with tojson, not a contains:
		# `"dropped_substitute":0` is a PREFIX of `:0.0`, so it accepts the float an
		# untyped literal produces, and the validator's floor($v) == $v accepts it
		# too — two gates aimed at one field, both blind to a float under an integer
		# key.
		check!("...while a completion with no substitute to drop reports integer 0", strjq!(ctx, ["complete", resess, "304"], ".data.dropped_substitute | tojson") == "0")?
		# ...and completing WITH the substitute is a promotion, not a loss: the caller
		# still holds the link, so naming it released would report a destruction that
		# did not happen. That is the whole content of `prior.s != activity_id`, and
		# the only input separating it from a bare `prior.s` — `released = prior.s`
		# survived both other checks. Staged through `skip`, NOT by bolting a
		# substitute onto this done row: a promotion is reachable in two commands,
		# and hand-editing probes the impossible pair one block below the comment
		# declaring it impossible.
		promosess = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d2}", "endurance", "promotion probe", "r"], ".data.id"))
		_ = stride!(ctx.bin, ctx.home, ["skip", promosess, "did 305p instead", "3050"])
		# ...and the payload is read from the run that HAD the substitute. `strjq!` re-invokes
		# the command, so using it here measured a SECOND run — by which time the first had
		# NULLed the link, making `dropped_substitute` 0 under every implementation. That is the
		# third vacuous check this file has grown while closing the previous one, and all three
		# were in EDITED assertions rather than new ones: a rewritten check carries the label
		# and comment of the one that worked, which is what makes it invisible.
		promo = stride!(ctx.bin, ctx.home, ["complete", promosess, "3050"])
		check!("...and promoting the substitute to the completion drops nothing", Str.trim(sh!("printf '%s' '${promo}' | jq -r '.data.dropped_substitute | tojson'")) == "0")?
		# ...and the HUMAN line needs its own staging for the same reason: after the
		# line above the substitute is NULL, so a re-run asserts nothing. The note's
		# guard and its value must both read `released`, or it prints "dropping
		# substitute activity 0".
		promo2 = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d1}", "endurance", "promotion probe 2", "r"], ".data.id"))
		_ = stride!(ctx.bin, ctx.home, ["skip", promo2, "did 3051 instead", "3051"])
		check!("...nor says so in the human line", lacks!(stride_human!(ctx.bin, ctx.home, ["complete", promo2, "3051"]), "dropping substitute"))?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (${promosess}, ${promo2}); DELETE FROM activities WHERE id IN (3050, 3051);")
		# the COMPLETION arm of the claim guard: an activity that already completed a
		# session refuses a second claim, naming the session and the permanence
		dc2sess = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d2}", "endurance", "completion claim probe", "r"], ".data.id"))
		dc2 = stride!(ctx.bin, ctx.home, ["skip", dc2sess, "try to reclaim", "304"])
		check!("a completing activity refuses a second claim", Str.contains(dc2, "activity_already_linked") and Str.contains(dc2, "completions are permanent"))?
		_ = stride!(ctx.bin, ctx.home, ["skip", dc2sess, "cleanup"])
		# `none` is the explicit release path the refusal message points at
		relsess = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d1}", "endurance", "release probe", "r"], ".data.id"))
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (305,'to be released','Ride','${ctx.d1}T06:00:00Z',1800,9000);")
		_ = stride!(ctx.bin, ctx.home, ["skip", relsess, "with sub", "305"])
		rel_out = stride!(ctx.bin, ctx.home, ["skip", relsess, "changed my mind", "none"])
		check!("skip none releases the link", Str.trim(sql!(ctx.db, "SELECT COALESCE(substitute_activity_id,0) FROM planned_sessions WHERE id = ${relsess};")) == "0")?
		check!("...and reports WHICH id it released, as a number", Str.contains(rel_out, "\"released_substitute\":305"))?
		# releasing when nothing is linked must not claim otherwise
		norel = stride!(ctx.bin, ctx.home, ["skip", relsess, "third wording", "none"])
		check!("none on an unlinked session claims nothing", lacks!(norel, "released_substitute"))?
		# a steal is SURFACED, never silent: re-link 305, supersede, claim it elsewhere
		_ = stride!(ctx.bin, ctx.home, ["skip", relsess, "with sub again", "305"])
		relsup = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d1}", "endurance", "supersedes release probe", "r"], ".data.id"))
		steal_out = stride!(ctx.bin, ctx.home, ["skip", relsup, "did 305 instead", "305"])
		check!("a steal names the session it released", Str.contains(steal_out, "released_substitute_of"))?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (${relsess}, ${relsup}, ${dc2sess}); DELETE FROM activities WHERE id = 305;")

		# a DONE session refuses skip: flipping it would leave a skipped row
		# displaying a completion — falsified adherence, guarded at the mechanism
		done_skip = stride!(ctx.bin, ctx.home, ["skip", resess, "trying to unskip history"])
		check!("skipping a done session is refused, naming the activity", Str.contains(done_skip, "session_done") and Str.contains(done_skip, "activity 304"))?
		check!("...and the row is untouched", Str.trim(sql!(ctx.db, "SELECT status || '|' || COALESCE(completed_activity_id,0) FROM planned_sessions WHERE id = ${resess};")) == "done|304")?
		check!("skip none on a done session is refused too", Str.contains(stride!(ctx.bin, ctx.home, ["skip", resess, "x", "none"]), "session_done"))?

		# a rest day completed bare clears any lingering substitute the same way
		restsess = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d1}", "rest", "rest probe", "r"], ".data.id"))
		_ = sql!(ctx.db, "UPDATE planned_sessions SET substitute_activity_id = 303 WHERE id = ${restsess};")
		rest_out = stride!(ctx.bin, ctx.home, ["complete", restsess])
		check!("bare rest completion clears the substitute link", Str.trim(sql!(ctx.db, "SELECT COALESCE(substitute_activity_id,0) FROM planned_sessions WHERE id = ${restsess};")) == "0")?
		# ...and reports the same two fields as the activity form, because it is the SAME
		# command under the same schema. `replaced_activity` is honestly 0 here — a bare rest
		# completion links no activity — but `dropped_substitute` is not: this arm runs the
		# identical `substitute_activity_id = NULL`, so it destroys the link the same way.
		check!("...and reports the substitute it dropped", Str.contains(rest_out, "\"dropped_substitute\":303"))?
		check!("...with replaced_activity an INTEGER 0, a rest completion linking nothing", strjq!(ctx, ["complete", restsess], ".data.replaced_activity | tojson") == "0")?
		# the NULL-link arm: a completed rest day refuses skip with its own wording —
		# this also pins the COALESCE that keeps a NULL from hard-failing the decoder
		check!("a completed rest day refuses skip in the NULL-link wording", Str.contains(stride!(ctx.bin, ctx.home, ["skip", restsess, "x"]), "completed rest day"))?
		# ...and the INVARIANT the whole scenario leans on, measured rather than
		# claimed: a row cannot hold both a completion and a substitute (Plan.roc),
		# which is what makes the replace-and-restore remedy exactly invertible.
		#
		# The pairing count ALONE is not a measurement: every scenario above clears
		# the substitute link as it goes, so "none paired" over an empty half is true
		# of any implementation (comp=3, sub=0, pairs=0). So stage one
		# substitute-holding row reachably (`plan add` + `skip`, no hand edit) and
		# assert all three numbers: both kinds present, none paired. `sub > 0` is
		# STAGED, so it only goes red if the staging breaks; `comp > 0` is INHERITED
		# from rows other scenarios left — if a cleanup upstream drops it, stage a
		# completed row, don't weaken the check.
		#
		# Activity 303, not 306: the B-scenario deletes 306-309 at its cleanup, and a
		# skip naming a deleted activity links nothing — exactly how the first staging
		# left sub=0 while looking staged. Whole-table scope: a later fixture that
		# legitimately hand-edits a paired row would trip this naming the plan
		# scenario — the cheap direction to be wrong in.
		inv_sub = Str.trim(strjq!(ctx, ["plan", "add", "2099-10-09", "endurance", "invariant substitute holder", "r"], ".data.id"))
		_ = stride!(ctx.bin, ctx.home, ["skip", inv_sub, "did 303 instead", "303"])
		inv_counts = Str.trim(sql!(ctx.db, "SELECT 'comp=' || SUM(c) || ' sub=' || SUM(s) || ' pairs=' || SUM(c*s) FROM (SELECT (COALESCE(completed_activity_id,0) <> 0) AS c, (COALESCE(substitute_activity_id,0) <> 0) AS s FROM planned_sessions);"))
		check!("no row holds both a completion and a substitute, over rows of both kinds (${inv_counts})", !(Str.contains(inv_counts, "comp=0 ")) and !(Str.contains(inv_counts, "sub=0 ")) and Str.ends_with(inv_counts, "pairs=0"))?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${inv_sub};")
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (${today_sess}, ${extra_sess}, ${replan}, ${resess}, ${restsess}); DELETE FROM activities WHERE id IN (300, 303, 304);")

		# ── plan history + adherence: planned-vs-actual from ONE call.
		# Self-contained probes on in-window dates (the 2099 lifecycle sessions
		# above sit outside the 28d window on purpose), cleaned up after.
		ph1 = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d1}", "endurance", "history probe skip", "r"], ".data.id"))
		ph2 = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d2}", "threshold", "history probe sub", "r"], ".data.id"))
		_ = stride!(ctx.bin, ctx.home, ["skip", ph1, "weather"])
		_ = stride!(ctx.bin, ctx.home, ["skip", ph2, "did the row instead", "102"])
		check!("history row carries the skip reason", strjq!(ctx, ["plan"], ".data.plan_history_28d[] | select(.id == ${ph1}) | .status == \"skipped\" and .skipped_reason == \"weather\"") == "true")?
		check!("history row carries the substitute link AND its date", strjq!(ctx, ["plan"], ".data.plan_history_28d[] | select(.id == ${ph2}) | (.substitute_activity_id == 102) and (.activity_date | length == 10)") == "true")?
		# the adherence identity: every in-window session is exactly one of
		# completed / skipped / rested / still_open — leftover-proof, no magic totals
		check!("adherence counts partition the planned set", strjq!(ctx, ["plan"], ".data.adherence_28d | .planned == (.completed + .skipped + .rested + .still_open)") == "true")?
		check!("substituted is a subset of skipped", strjq!(ctx, ["plan"], ".data.adherence_28d | .substituted <= .skipped and .substituted >= 1") == "true")?
		check!("completion_pct is a raw number", strjq!(ctx, ["plan"], ".data.adherence_28d.completion_pct | type") == "number")?
		# 101 and 102 are both LINKED at this point (completion + substitute), so an
		# unplanned probe activity proves the counter counts only unreferenced work
		before_unplanned = Str.trim(strjq!(ctx, ["plan"], ".data.adherence_28d.unplanned_activities"))
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (399,'unplanned probe','Ride','${ctx.d2}T12:00:00Z',1800);")
		after_unplanned = Str.trim(strjq!(ctx, ["plan"], ".data.adherence_28d.unplanned_activities"))
		check!("an unreferenced activity raises the unplanned count by one", sfloat(after_unplanned) == sfloat(before_unplanned) + 1.0)?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 399; DELETE FROM planned_sessions WHERE id IN (${ph1}, ${ph2});")

		check!("complete non-numeric id", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "abc", "101"]), "bad_id"))?
		check!("plan add rest id 3", strjq!(ctx, ["plan", "add", "2099-01-02", "rest", "planned rest", "recovery"], ".data.id") == "3")?
		check!("plan add vo2max id 4", strjq!(ctx, ["plan", "add", "2099-01-03", "vo2max", "intervals", "stimulus"], ".data.id") == "4")?
		check!("non-rest bare complete refused", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "4"]), "activity_required"))?
		# Refusing is not enough — the id lives in the database, and a message that names the
		# rule without naming the ids leaves the reader with no way forward short of opening
		# SQLite. The refusal must show the exact command AND the candidate activities.
		bare_refusal = stride!(ctx.bin, ctx.home, ["complete", "4"])
		check!("...and shows the command to run", Str.contains(bare_refusal, "stride complete 4 <activity_id>"))?
		# session 4 is 2099-01-03 and the fixture activity 101 is not within a day of it, so
		# this exercises the EMPTY branch — which must still hand the reader a next step
		check!("...and says what to do when nothing is near", Str.contains(bare_refusal, "No activities recorded within a day"))?
		# ...and the NON-empty branch, which is the whole point of the change: the
		# two checks above assert text that BOTH branches emit, so they cannot tell
		# a working lookup from a dead one that returns [] every time.
		near_date = Str.trim(sql!(ctx.db, "SELECT substr(start_local,1,10) FROM activities WHERE id=101;"))
		_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','${near_date}','endurance','needs an id','r','open');")
		near_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions;"))
		near_refusal = stride!(ctx.bin, ctx.home, ["complete", near_id])
		check!("a refusal lists the activity ids actually near that date", Str.contains(near_refusal, "Activities near that date"))?
		check!("...naming the real activity, not a placeholder", Str.contains(near_refusal, "101"))?
		# ...and an UNRANKABLE timestamp cannot be candidate #1: this list is
		# the write path's shortlist — the pick becomes `completed_activity_id` — so
		# a valid date with an impossible time (`T37:00:00`) must not sort above
		# every real row. The guard's domain must equal its
		# consumer's — and unrankable rows sort LAST rather than being excluded: a
		# row that needs repair must stay visible.
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (7701,'impossible time','Ride','${near_date}T37:00:00Z',3600,20000);")
		# Which id appears FIRST in the hint, read through the shell — the file has no
		# string-index helper and adding one for a single comparison is more surface than the
		# assertion is worth.
		first_cand = Str.trim(sh!("HOME='${ctx.home}' '${ctx.bin}' complete ${near_id} 2>&1 | grep -oE '^  (101|7701)  ' | head -1 | tr -d ' '"))
		check!("...ranking a real timestamp above an unrankable one", first_cand == "101")?
		check!("...while still LISTING the unrankable row, which needs repair rather than hiding", Str.contains(stride!(ctx.bin, ctx.home, ["complete", near_id]), "7701"))?
		# ...and a bad DATE with a fine time — the other half of the rule, which the
		# time half cannot subsume: `datetime('2026-02-30T09:00:00')` is non-NULL on
		# BOTH sqlite versions in play, so the row is rankable either way and only the
		# round-trip date test catches it.
		# ITS OWN SESSION, on a month boundary, or the probe is INERT:
		# candidate_activities! filters the window BEFORE it orders, so a `1000-02-30`
		# row planted against a 2026 session was discarded lexically and the assertion
		# could only ever see the real activity. A 2026-02-28 target gives the window
		# ['2026-02-27','2026-03-02'), which an impossible 2026-02-30 lands inside.
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 7701;")
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (7702,'impossible date','Ride','2026-02-30T09:00:00Z',3600,20000),(7703,'real feb ride','Ride','2026-02-28T09:00:00Z',3600,20000);")
		_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('2026-02-28T00:00:00Z','2026-02-28','endurance','feb boundary probe','r','open');")
		feb_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions;"))
		check!("...and BOTH candidates reach the ranker, so the next check is not vacuous", Str.contains(stride!(ctx.bin, ctx.home, ["complete", feb_id]), "7702") and Str.contains(stride!(ctx.bin, ctx.home, ["complete", feb_id]), "7703"))?
		check!("...with an unreadable DATE losing to a real one, not only an unreadable time", Str.trim(sh!("HOME='${ctx.home}' '${ctx.bin}' complete ${feb_id} 2>&1 | grep -oE '^  (7702|7703)  ' | head -1 | tr -d ' '")) == "7703")?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${feb_id};")
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (7702, 7703);")
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${near_id};")
		check!("rest bare complete", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "3"]), "\"rest\":true"))?
		check!("rest is done in db", Str.trim(sql!(ctx.db, "SELECT status FROM planned_sessions WHERE id=3;")) == "done")?
		_ = stride!(ctx.bin, ctx.home, ["skip", "4", "cleanup"])
		check!("pending_sessions 0", strjq!(ctx, ["summary"], ".data.pending_sessions") == "0")?
		check!("plan open_sessions empty", strjq!(ctx, ["plan"], ".data.open_sessions | length") == "0")?
		check!("bare week is week-scoped (no far-future 2099 sessions)", strjq!(ctx, ["week"], "[.data[].target_date] | map(select(. >= \"2099\")) | length") == "0")?
		# a day that ends up FULLY skipped shows only its FINAL tombstone. With no live session on
		# the date, supersession falls to the "is there a LATER row?" arm — without it every earlier
		# draft leaked through and a re-planned-then-missed day rendered as near-identical duplicate
		# rows. Dated ctx.today because the bare `week` view is scoped to the current week — and
		# ctx.today is the suite's ONE time source (captured once at startup), so these assertions
		# can't straddle a midnight boundary the way a freshly-sampled clock could.
		check!("today draft id 5", strjq!(ctx, ["plan", "add", ctx.today, "strength", "draft", "r"], ".data.id") == "5")?
		_ = stride!(ctx.bin, ctx.home, ["skip", "5", "re-tag as upper body"])
		check!("today final id 6", strjq!(ctx, ["plan", "add", ctx.today, "strength", "final", "r"], ".data.id") == "6")?
		_ = stride!(ctx.bin, ctx.home, ["skip", "6", "exhausted"])
		check!("fully-skipped day shows ONE row", strjq!(ctx, ["week"], "[.data[] | select(.target_date==\"${ctx.today}\")] | length") == "1")?
		check!("fully-skipped day shows the FINAL tombstone", strjq!(ctx, ["week"], ".data[] | select(.target_date==\"${ctx.today}\") | .id") == "6")?
		check!("week all keeps every draft", strjq!(ctx, ["week", "all"], "[.data[] | select(.target_date==\"${ctx.today}\")] | length") == "2")?
		# A session completed by an activity from ANOTHER day must not render exactly
		# like one completed on time, or the plan implies the work happened on the date
		# it was prescribed for. The completing activity's own day is shown when they differ.
		# Activity 101 lives on ctx.d1, so target a fixed date it cannot coincide with.
		_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','2025-01-15','endurance','early ride','r','open');")
		early_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions;"))
		date_101 = Str.trim(sql!(ctx.db, "SELECT substr(start_local,1,10) FROM activities WHERE id=101;"))
		# 101 already completes session 2, and one activity tells one story:
		# the early session completes with its own activity on 101's date
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (302,'early evidence','Ride','${date_101}T08:00:00Z',1800,10000);")
		_ = stride!(ctx.bin, ctx.home, ["complete", early_id, "302"])
		# The control has to be an ON-TIME session checked BY ID. Asserting the output merely
		# contains "│ done " is a false positive: it is a prefix of "│ done (Fri ...", so the
		# check passed even when every row carried a date.
		_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','${date_101}','endurance','same day ride','r','open');")
		ontime_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions;"))
		# 101 already completes early_id, and one activity tells one story now
		# — the on-time control gets its own same-day activity
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (301,'same day spin','Ride','${date_101}T12:00:00Z',1800,10000);")
		_ = stride!(ctx.bin, ctx.home, ["complete", ontime_id, "301"])
		ontime_status = strjq!(ctx, ["week", "all"], ".data[] | select(.id==${ontime_id}) | .status_shown")
		early_status = strjq!(ctx, ["week", "all"], ".data[] | select(.id==${early_id}) | .status_shown")
		# Every assertion selects its OWN row by id. Matching the whole plan output for
		# "done (" proved nothing: session 2 is completed with activity 101 earlier in this
		# scenario, so that string is already present regardless of what this row renders.
		check!("an on-time session renders exactly done", ontime_status == "done")?
		check!("the early one carries its real completion date", Str.starts_with(early_status, "done (") and Str.contains(early_status, date_101))?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${ontime_id}; DELETE FROM activities WHERE id IN (301, 302);")
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${early_id};")
		# `week all` sections. Partition is by WEEK so no row appears twice, and rows
		# older than last week are COUNTED rather than silently dropped — `week all` still
		# means all, and the JSON payload keeps every row.
		_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','2099-06-01','vo2max','far future session','r','open');")
		fut_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions;"))
		_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','2020-01-06','rest','ancient session','r','skipped');")
		old_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions;"))
		all_h = stride_human!(ctx.bin, ctx.home, ["week", "all"])
		check!("week all has the three sections", Str.contains(all_h, "── upcoming ──") and Str.contains(all_h, "── this week ──") and Str.contains(all_h, "── last week ──"))?
		# Both ids are visible, because they are different things and the table was the only
		# place either appeared. Session 2 was completed by activity 101 above; asserting the
		# ACTIVITY id proves the new column carries a real value rather than a placeholder,
		# and the header proves the column exists at all even if no row happens to be done.
		check!("the week table has an activity column", Str.contains(all_h, "activity"))?
		check!("...showing the linked activity for a done session", Str.contains(all_h, "101"))?
		# anchor on the seeded target_date, not the detail text: `date` is its own
		# non-wrapping column, and 2099/2020 are sentinels that cannot appear by accident.
		# (The bare id would be worse than either — a 2-3 digit number matches digits in the
		# date and load cells of unrelated rows, so the negative check would go flaky.)
		check!("a future session lands in the table", Str.contains(all_h, "2099-06-01"))?
		check!("an ancient session is not rendered", lacks!(all_h, "2020-01-06"))?
		check!("but it is counted, not dropped", Str.contains(all_h, "older session not shown"))?
		# sections partition by DATE ALONE. An open-only `upcoming` would leave a future-dated
		# skipped row in no section AND outside the hidden count — silently gone, which is the
		# one thing `week all` must never do. Skipping next week in advance is ordinary use.
		_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','2099-06-02','rest','future skip','r','skipped');")
		skip_h = stride_human!(ctx.bin, ctx.home, ["week", "all"])
		check!("a future-dated skipped session still renders", Str.contains(skip_h, "2099-06-02"))?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE target_date = '2099-06-02';")
		# JSON stays a FLAT array carrying every row — sections are presentation only
		# an unparseable target_date belongs to no week. `plan add` stores the date string
		# verbatim, so a typo reaches this code path; collapsing it to day 0 would count it
		# as "older" and claim it was in the past. It must be named as undated instead.
		_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','tomorrow','vo2max','typo date','r','open');")
		undated_h = stride_human!(ctx.bin, ctx.home, ["week", "all"])
		check!("an undated session is counted as undated, not as older", Str.contains(undated_h, "1 undated"))?
		check!("and it is not silently filed under a week", lacks!(undated_h, "typo date"))?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE target_date = 'tomorrow';")
		check!("json still carries the ancient row", strjq!(ctx, ["week", "all"], "[.data[] | select(.id==${old_id})] | length") == "1")?
		check!("json carries the future row too", strjq!(ctx, ["week", "all"], "[.data[] | select(.id==${fut_id})] | length") == "1")?
		check!("bare week is unsectioned", lacks!(stride_human!(ctx.bin, ctx.home, ["week"]), "── upcoming ──"))?
		# `week all` must mean ALL — the older-count and its "json has every row"
		# pointer are both lies if the query truncates. Seed past 100 rows and check
		# nothing is dropped. A recursive CTE, not INSERT..SELECT FROM
		# planned_sessions: that only adds as many rows as already exist (~30 here),
		# never crosses 100, and the check would pass against a capped build.
		_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM c WHERE x<150) SELECT '0','2019-03-04','rest','bulk filler','r','skipped' FROM c;")
		total = Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM planned_sessions;"))
		check!("week all returns every row past the old 100 cap", strjq!(ctx, ["week", "all"], ".data | length") == total)?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE target_date = '2019-03-04';")
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (${fut_id}, ${old_id});")
		Ok({})
	}

	# ── relabel: label-only edit of a session in ANY status ─────────────────────
	# The frozen case: a done session's label was uneditable — `plan add` only revises OPEN
	# dates, so a day-swap left "endurance / long easy ride" on a completed threshold and the
	# only fixes were a duplicate row plus a skip tombstone, or hand-run SQL. Everything here
	# is self-contained: the session id is CAPTURED from plan add (never assumed), and every
	# inserted row is deleted at the end per the positional-id rule.
	b_relabel! : Ctx => Try({}, _)
	b_relabel! = |ctx| {
		rid = Str.trim(strjq!(ctx, ["plan", "add", "2099-05-05", "endurance", "long easy ride", "base"], ".data.id"))
		check!("the relabel fixture got a session id at all", !(Str.is_empty(rid)) and rid != "null")?
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,device_watts) VALUES (9330,'relabel evidence','Ride','2099-05-05T09:00:00Z',3600,30000,200,200,1);")
		_ = stride!(ctx.bin, ctx.home, ["complete", rid, "9330"])
		check!("...and it really is DONE before the label edit, or this block tests plan add", Str.trim(sql!(ctx.db, "SELECT CAST(status AS TEXT) FROM planned_sessions WHERE id = ${rid};")) == "done")?
		# drain pending scoring FIRST, so the computed: 0 check below measures the relabel
		# and not the fixture's own arrival
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("relabel edits a DONE session's label and echoes the same id", strjq!(ctx, ["relabel", rid, "threshold", "3x12min @ 230W"], ".data.id") == rid)?
		check!("...and reports the untouched status, the proof the edit was cosmetic", strjq!(ctx, ["relabel", rid, "threshold", "3x12min @ 230W"], ".data.status") == "done")?
		check!("relabel's payload, its rationale omitted, conforms to its schema", validate_schema!(ctx, "relabel ${rid} threshold \"3x12min @ 230W\"", "relabel") == "")?
		check!("...and the new detail landed in the row", Str.trim(sql!(ctx.db, "SELECT CAST(detail AS TEXT) FROM planned_sessions WHERE id = ${rid};")) == "3x12min @ 230W")?
		# from the ROW, not the payload: the echoed type is read back now, but this check
		# must hold even if that echo ever regresses to echoing the input — a neutered
		# type-write passed all eleven original checks while the JSON claimed the edit
		check!("...and the new TYPE landed in the row — the edit this command exists for", Str.trim(sql!(ctx.db, "SELECT CAST(session_type AS TEXT) FROM planned_sessions WHERE id = ${rid};")) == "threshold")?
		check!("...and the completion link survived the edit", Str.trim(sql!(ctx.db, "SELECT COALESCE(completed_activity_id, 0) FROM planned_sessions WHERE id = ${rid};")) == "9330")?
		check!("...and an OMITTED rationale keeps the stored one", Str.trim(sql!(ctx.db, "SELECT CAST(rationale AS TEXT) FROM planned_sessions WHERE id = ${rid};")) == "base")?
		check!("relabel's payload, its rationale given, conforms to its schema", validate_schema!(ctx, "relabel ${rid} threshold \"3x12min @ 230W\" \"day-swapped with Sunday\"", "relabel") == "")?
		check!("...and a GIVEN rationale replaces it", Str.trim(sql!(ctx.db, "SELECT CAST(rationale AS TEXT) FROM planned_sessions WHERE id = ${rid};")) == "day-swapped with Sunday")?
		# cosmetic by construction: the UPDATE names three descriptive columns and nothing
		# else, so there is nothing for analyze to rescore
		check!("relabel triggers no recompute — analyze after it reports computed: 0", strjq!(ctx, ["analyze"], ".data.computed") == "0")?
		check!("an unknown id is refused, same code as complete/skip", strjq!(ctx, ["relabel", "99999", "endurance", "x"], ".error.code") == "session_not_found")?
		check!("...and a non-numeric id is bad_id, not a crash or a silent no-op", strjq!(ctx, ["relabel", "abc", "endurance", "x"], ".error.code") == "bad_id")?
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 9330; DELETE FROM activities WHERE id = 9330; DELETE FROM planned_sessions WHERE id = ${rid};")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		Ok({})
	}

	# ── structured prescription targets (ADR 0014) ────────────────────────────────
	# Self-contained and LAST among the planned-session scenarios: every session id is
	# CAPTURED from plan add, every inserted row deleted at the end. Activity 977 gets its
	# work segments inserted directly (the reps fixtures' pattern) and analyze is
	# deliberately NOT run while they must survive — analyze deletes and re-detects
	# segments for rows it scores, and 977 has no stream to re-detect from.
	b_targets! : Ctx => Try({}, _)
	b_targets! = |ctx| {
		tid = Str.trim(strjq!(ctx, ["plan", "add", "2099-09-04", "threshold", "3x12 for match", "build", "3x12:00@230W"], ".data.id"))
		check!("a targeted plan add echoes target_known", strjq!(ctx, ["plan", "add", "2099-09-04", "threshold", "3x12 for match", "build", "3x12:00@230W"], ".data.target_known") == "true")?
		check!("...with the parsed magnitudes, not the literal", strjq!(ctx, ["plan", "add", "2099-09-04", "threshold", "3x12 for match", "build", "3x12:00@230W"], "[.data.target_reps, .data.target_dur_s, .data.target_watts] | join(\",\")") == "3,720,230")?
		# a revise REPLACES the prescription wholesale — omitting the target clears
		# it. Asserted from the ROW, not the echo: plan_echo reports the INPUT
		# (target_known false because none was passed), which is true of a correct
		# binary and still true of one whose UPDATE quietly keeps the old numbers.
		# The row is the evidence.
		check!("re-planning the date without a target CLEARS it (echo)", strjq!(ctx, ["plan", "add", "2099-09-04", "threshold", "revised prose only", "r"], ".data.target_known") == "false")?
		check!("...and the ROW really lost the numbers, not just the echo", Str.trim(sql!(ctx.db, "SELECT COALESCE(target_reps, 0) FROM planned_sessions WHERE id = ${tid};")) == "0")?
		_ = stride!(ctx.bin, ctx.home, ["plan", "add", "2099-09-04", "threshold", "3x12 for match", "build", "3x12:00@230W"])
		check!("a malformed literal is refused at the door", strjq!(ctx, ["plan", "add", "2099-09-05", "vo2max", "bad", "r", "5x3:00@nonsense"], ".error.code") == "bad_target")?
		check!("plan's open sessions carry the standing target", strjq!(ctx, ["plan"], "[.data.open_sessions[] | select(.id == ${tid})][0] | [.target_known, (.target_reps|tostring)] | join(\",\")") == "true,3")?
		# past the forecast's 16 days the weather rows are the open sessions' dates
		# alone, so a session decades out costs one row
		check!("...and plan's weather names the far session in one row, with no row for each day before it", strjq!(ctx, ["plan"], "[.data.weather.days[].date] as $d | [(($d - [.data.open_sessions[].target_date]) | length) <= 16, ($d | any(.[]; . == \"2099-09-04\"))] | map(tostring) | join(\",\")") == "true,true")?
		# the actual side: three power work reps at 236/233/230 W, ~12:00 each
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (977,'match probe','Ride','2099-09-04T10:00:00Z',3600,30000),(978,'segmentless','Ride','2099-09-05T10:00:00Z',3600,30000);")
		_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (977,0,'warmup',0,300,120,'power'),(977,1,'work',300,720,236,'power'),(977,2,'recovery',1020,240,100,'power'),(977,3,'work',1260,715,233,'power'),(977,4,'recovery',1975,240,100,'power'),(977,5,'work',2215,725,230,'power');")
		check!("completing a targeted session reports both sides known", strjq!(ctx, ["complete", tid, "977"], "[.data.target_known, .data.detected_known] | join(\",\")") == "true,true")?
		check!("...reps_delta is arithmetic on the two rep counts", strjq!(ctx, ["complete", tid, "977"], ".data.reps_delta") == "0")?
		check!("...watts_pct is the detected mean against the target", strjq!(ctx, ["complete", tid, "977"], ".data.watts_pct | floor") == "101")?
		check!("...and the detected mean duration is the work-rep average", strjq!(ctx, ["complete", tid, "977"], ".data.detected_mean_dur_s") == "720")?
		check!("...and the human line states both sides as numbers", Str.contains(stride_human!(ctx.bin, ctx.home, ["complete", tid, "977"]), "(target 3x12:00@230W; detected 3×~12:00 @ 233W)"))?
		# a target with nothing to compare against says so instead of inventing zeros
		tid2 = Str.trim(strjq!(ctx, ["plan", "add", "2099-09-06", "threshold", "another", "r", "4x8:00@250W"], ".data.id"))
		check!("a targeted session against a segment-less activity flags the absent side", strjq!(ctx, ["complete", tid2, "978"], "[.data.target_known, .data.detected_known, (.data.watts_pct|tostring)] | join(\",\")") == "true,false,0")?
		# ...and an untargeted completion carries no phantom numbers in either direction
		tid3 = Str.trim(strjq!(ctx, ["plan", "add", "2099-09-07", "endurance", "plain", "r"], ".data.id"))
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (979,'plain ride','Ride','2099-09-07T10:00:00Z',3600,30000);")
		check!("an untargeted completion reports both flags false", strjq!(ctx, ["complete", tid3, "979"], "[.data.target_known, .data.detected_known] | join(\",\")") == "false,false")?
		# ── every other signal (ADR 0019): a heart-rate band, an HR zone and a pace,
		# each scored on completion against the linked activity's own signal. Ids are
		# captured and every row this leg inserts is deleted with the rest below.
		hid = Str.trim(strjq!(ctx, ["plan", "add", "2099-09-08", "endurance", "z2 by heart rate", "base", "1x60:00@HR125-147"], ".data.id"))
		check!("an HR-band target echoes its kind and canonical literal", strjq!(ctx, ["plan", "add", "2099-09-08", "endurance", "z2 by heart rate", "base", "1x60:00@HR125-147"], "[.data.target_known, .data.target_kind, .data.target_literal, .data.target_hr_lo, .data.target_hr_hi, .data.target_watts] | map(tostring) | join(\",\")") == "true,hr,1x1:00:00@HR125-147,125,147,0")?
		check!("...and stores the literal while the power columns stay empty", Str.trim(sql!(ctx.db, "SELECT CAST(target_literal AS TEXT) || ',' || COALESCE(target_reps, 0) || ',' || COALESCE(target_watts, 0) FROM planned_sessions WHERE id = ${hid};")) == "1x1:00:00@HR125-147,0,0")?
		check!("plan's open sessions carry an HR target's kind and band", strjq!(ctx, ["plan"], "[.data.open_sessions[] | select(.id == ${hid})][0] | [.target_kind, .target_hr_lo, .target_hr_hi] | map(tostring) | join(\",\")") == "hr,125,147")?
		check!("...and the week view carries its literal", strjq!(ctx, ["week", "all"], "[.data[] | select(.id == ${hid})][0].target_literal") == "1x1:00:00@HR125-147")?
		check!("a zone target is refused unless it is a real zone", strjq!(ctx, ["plan", "add", "2099-09-09", "endurance", "bad zone", "r", "1x90:00@Z7"], ".error.code") == "bad_target")?
		check!("...and a pace written in a unit no sport reads over", strjq!(ctx, ["plan", "add", "2099-09-09", "endurance", "bad unit", "r", "5x4:00@4:10/furlong"], ".error.code") == "bad_target")?
		# the HR stream: t 0..40 at 120,130,140,150,150 bpm. The first sample only anchors
		# the clock, so 130 and 140 credit 10 s each inside 125-147 and the two 150s 10 s
		# each above it; the mean is over all five samples
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9801,'hr probe','Ride','2099-09-08T10:00:00Z',3600,30000),(9802,'no stream','Ride','2099-09-10T10:00:00Z',3600,30000);")
		_ = sql!(ctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (9801, '{\"time\":{\"data\":[0,10,20,30,40]},\"heartrate\":{\"data\":[120,130,140,150,150]}}');")
		check!("completing an HR target reports seconds under, inside and over the band", strjq!(ctx, ["complete", hid, "9801"], "[.data.exec_known, .data.hr_under_s, .data.hr_in_s, .data.hr_over_s, (.data.hr_mean | round)] | map(tostring) | join(\",\")") == "true,0,20,20,138")?
		check!("...leaving the power comparison at its flagged zeros", strjq!(ctx, ["complete", hid, "9801"], "[.data.target_known, .data.reps_delta, .data.watts_pct] | map(tostring) | join(\",\")") == "true,0,0")?
		check!("...and the human line states the band's seconds", Str.contains(stride_human!(ctx.bin, ctx.home, ["complete", hid, "9801"]), "(target 1x1:00:00@HR125-147; HR in band 0:20, over 0:20, under 0:00, mean 138 bpm)"))?
		check!("...and stores that result on the session for the window's plan view", Str.trim(sql!(ctx.db, "SELECT CAST(target_result AS TEXT) FROM planned_sessions WHERE id = ${hid};")) == "HR in band 0:20, over 0:20, under 0:00, mean 138 bpm")?
		hid2 = Str.trim(strjq!(ctx, ["plan", "add", "2099-09-10", "endurance", "hr, no strap", "r", "1x60:00@HR125-147"], ".data.id"))
		check!("an HR target on an activity with no HR stream names the gap", strjq!(ctx, ["complete", hid2, "9802"], "[.data.exec_known, .data.exec_reason_code, .data.hr_in_s] | map(tostring) | join(\",\")") == "false,no_hr_stream,0")?
		# the zone split comes from activity_metrics, as analyze stored it
		zid = Str.trim(strjq!(ctx, ["plan", "add", "2099-09-11", "endurance", "z2", "r", "1x90:00@Z2"], ".data.id"))
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9803,'zone probe','Ride','2099-09-11T10:00:00Z',3600,30000); INSERT INTO activity_metrics (activity_id,z1_s,z2_s,z3_s,z4_s,z5_s,hr_samples_total,metrics_rev) VALUES (9803,100,200,300,50,10,660,1);")
		check!("completing a zone target splits time below, inside and above the zone", strjq!(ctx, ["complete", zid, "9803"], "[.data.exec_known, .data.target_zone, .data.zone_below_s, .data.zone_in_s, .data.zone_above_s] | map(tostring) | join(\",\")") == "true,2,100,200,360")?
		# `rate` invalidates the activity's metrics and segments; the stored result
		# must not be rebuilt from those emptied tables, only by the analyze that
		# recomputes them
		zone_result = Str.trim(sql!(ctx.db, "SELECT CAST(target_result AS TEXT) FROM planned_sessions WHERE id = ${zid};"))
		_ = stride!(ctx.bin, ctx.home, ["rate", "9803", "5"])
		check!("rating a completed activity leaves its stored target result for analyze to refresh (got ${zone_result})", Str.trim(sql!(ctx.db, "SELECT CAST(target_result AS TEXT) FROM planned_sessions WHERE id = ${zid};")) == zone_result and Str.starts_with(zone_result, "in zone"))?
		_ = sql!(ctx.db, "DELETE FROM ratings WHERE activity_id = 9803; INSERT OR REPLACE INTO activity_metrics (activity_id,z1_s,z2_s,z3_s,z4_s,z5_s,hr_samples_total,metrics_rev) VALUES (9803,100,200,300,50,10,660,1);")
		# pace: a run with no detected reps reads its whole moving portion (10 km in
		# 2500 s is 4.0 m/s, 4:10/km). A hill-rep run is the other basis: the detector's
		# segments carry GRADE-ADJUSTED speed (4.0 m/s, 4:10/km), while the distance
		# stream covers 1000 m in each 280 s rep, an actual 4:40/km. The detected basis
		# must report the actual pace, so 280 s/km and 89% of the target's speed.
		pid = Str.trim(strjq!(ctx, ["plan", "add", "2099-09-12", "threshold", "tempo", "r", "5x4:00@4:10/km"], ".data.id"))
		pid2 = Str.trim(strjq!(ctx, ["plan", "add", "2099-09-13", "threshold", "reps", "r", "5x4:00@4:10/km"], ".data.id"))
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9804,'tempo run','Run','2099-09-12T10:00:00Z',2500,10000),(9805,'hill reps','Run','2099-09-13T10:00:00Z',2500,8000),(9806,'pool','Swim','2099-09-14T10:00:00Z',2000,2000),(9807,'easy run','Run','2099-09-15T10:00:00Z',1800,5000);")
		_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (9805,0,'work',300,280,4.0,'pace'),(9805,1,'work',700,280,4.0,'pace'),(9805,2,'work',1100,280,4.0,'pace'),(9805,3,'work',1500,280,4.0,'pace'),(9805,4,'work',1900,280,4.0,'pace');")
		_ = sql!(ctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (9805, '{\"time\":{\"data\":[0,300,580,700,980,1100,1380,1500,1780,1900,2180,2500]},\"distance\":{\"data\":[0,1000,2000,2300,3300,3600,4600,4900,5900,6200,7200,8000]}}');")
		check!("a pace target with no detected reps reads the whole moving portion", strjq!(ctx, ["complete", pid, "9804"], "[.data.exec_known, .data.pace_basis, (.data.pace_actual_s | round), (.data.pace_pct | round), .data.pace_reps] | map(tostring) | join(\",\")") == "true,whole,250,100,0")?
		check!("...and detected hill reps report their ACTUAL pace, not the grade-adjusted one", strjq!(ctx, ["complete", pid2, "9805"], "[.data.pace_basis, (.data.pace_actual_s | round), (.data.pace_pct | round), .data.pace_reps, .data.pace_reps_delta] | map(tostring) | join(\",\")") == "detected,280,89,5,0")?
		# a swim set by distance against a pool session: 2000 m in 2000 s is 1:40/100m
		sid = Str.trim(strjq!(ctx, ["plan", "add", "2099-09-14", "threshold", "swim set", "r", "10x100m@1:40/100m"], ".data.id"))
		check!("a distance-rep swim target echoes its rep length", strjq!(ctx, ["plan"], "[.data.open_sessions[] | select(.id == ${sid})][0] | [.target_dist_m, .target_dur_s, .target_pace_unit] | map(tostring) | join(\",\")") == "100,0,/100m")?
		check!("...and scores per 100 m against the pool session", strjq!(ctx, ["complete", sid, "9806"], "[.data.exec_known, (.data.pace_actual_s | round)] | map(tostring) | join(\",\")") == "true,100")?
		# a pace unit read over another sport family compares nothing, and says why
		sid2 = Str.trim(strjq!(ctx, ["plan", "add", "2099-09-15", "threshold", "row split on a run", "r", "6x500m@1:55/500m"], ".data.id"))
		check!("a rowing split completed by a run names the unit mismatch", strjq!(ctx, ["complete", sid2, "9807"], "[.data.exec_known, .data.exec_reason_code] | map(tostring) | join(\",\")") == "false,pace_unit_mismatch")?
		# an RPE target is judged on the session's own rating: absent until `stride
		# rate` stores one, then reported beside the target. Strength has no stream, so
		# this is the one target a lifting day can carry.
		rid = Str.trim(strjq!(ctx, ["plan", "add", "2099-09-16", "strength", "full body", "r", "1x45:00@RPE6"], ".data.id"))
		check!("an RPE target echoes its kind, literal and rating", strjq!(ctx, ["plan"], "[.data.open_sessions[] | select(.id == ${rid})][0] | [.target_kind, .target_literal, .target_rpe, .target_watts] | map(tostring) | join(\",\")") == "rpe,1x45:00@RPE6,6,0")?
		check!("...and a rating outside 1-10 is refused", strjq!(ctx, ["plan", "add", "2099-09-17", "strength", "bad", "r", "1x45:00@RPE11"], ".error.code") == "bad_target")?
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (9808,'lift','WeightTraining','2099-09-16T10:00:00Z',2700);")
		check!("completing an RPE target before a rating names the gap", strjq!(ctx, ["complete", rid, "9808"], "[.data.exec_known, .data.exec_reason_code, .data.rpe_known, .data.rpe_actual] | map(tostring) | join(\",\")") == "false,no_rating,false,0")?
		_ = stride!(ctx.bin, ctx.home, ["rate", "9808", "7"])
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("the analyze after a rating refreshes the session's stored result", Str.trim(sql!(ctx.db, "SELECT CAST(target_result AS TEXT) FROM planned_sessions WHERE id = ${rid};")) == "rated 7.0")?
		check!("...and once rated, reports the stored rating", strjq!(ctx, ["complete", rid, "9808"], "[.data.exec_known, .data.rpe_known, .data.rpe_actual, .data.target_rpe] | map(tostring) | join(\",\")") == "true,true,7,6")?
		check!("...and the human line states it", Str.contains(stride_human!(ctx.bin, ctx.home, ["complete", rid, "9808"]), "(target 1x45:00@RPE6; rated 7.0)"))?
		check!("the complete payload conforms to its schema with an RPE target", validate_schema!(ctx, "complete ${rid} 9808", "complete") == "")?
		_ = sql!(ctx.db, "DELETE FROM ratings WHERE activity_id = 9808; DELETE FROM activity_metrics WHERE activity_id = 9808; DELETE FROM activities WHERE id = 9808; DELETE FROM planned_sessions WHERE id = ${rid};")
		_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id = 9805; DELETE FROM streams WHERE activity_id IN (9801, 9805); DELETE FROM activity_metrics WHERE activity_id = 9803; DELETE FROM activities WHERE id IN (9801, 9802, 9803, 9804, 9805, 9806, 9807); DELETE FROM planned_sessions WHERE id IN (${hid}, ${hid2}, ${zid}, ${pid}, ${pid2}, ${sid}, ${sid2});")
		_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id = 977; DELETE FROM activities WHERE id IN (977, 978, 979); DELETE FROM planned_sessions WHERE id IN (${tid}, ${tid2}, ${tid3});")
		Ok({})
	}

	# ── threshold tests (ADR 0020) ─────────────────────────────────
	# Three sessions dated d1, deleted at the end with every row and config key the
	# scenario writes: a Ride of one minute at 500 W then 100 W, at 160 bpm, for 1300 s;
	# a Ride with no stream; and a Run that covers 5 km in 1000 s and then jogs for 400 s.
	# The ride's ramp test is 75% of its best minute, 375 W, while its 20-minute best
	# adds only 114 W to the derivation, so the test sits above every derived FTP the
	# fixture holds and must set the ride's own ftp_used, the summary estimate, the zones
	# and the power curve's test fields; unmarking must hand every one back to the
	# derivation. The run's 5k test, 4.650 m/s, the hour's speed Riegel's equation reads
	# from 5 km in 1000 s, sits above what its 20-minute best adds to the derived
	# threshold pace the same way.
	b_threshold_tests! : Ctx => Try({}, _)
	b_threshold_tests! = |ctx| {
		secs = |n| Iter.fold((0.I64..<n).iter(), [], |acc, t| List.append(acc, I64.to_str(t)))
		same = |n, v| Iter.fold((0.I64..<n).iter(), [], |acc, _| List.append(acc, v))
		watts = Iter.fold((0.I64..<1300).iter(), [], |acc, t| List.append(acc, if (t < 60) "500" else "100"))
		ride_json = "{\"time\":{\"data\":[${Str.join_with(secs(1300), ",")}]},\"watts\":{\"data\":[${Str.join_with(watts, ",")}]},\"heartrate\":{\"data\":[${Str.join_with(same(1300, "160"), ",")}]}}"
		run_dist = Iter.fold((0.I64..<1400).iter(), [], |acc, t| List.append(acc, I64.to_str(if (t <= 1000) t * 5 else 5000 + (t - 1000))))
		run_json = "{\"time\":{\"data\":[${Str.join_with(secs(1400), ",")}]},\"distance\":{\"data\":[${Str.join_with(run_dist, ",")}]}}"
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9901,'ftp test','Ride','${ctx.d1}T06:00:00Z',1300,10000),(9902,'no stream ride','Ride','${ctx.d1}T07:00:00Z',1300,10000),(9903,'5k test','Run','${ctx.d1}T08:00:00Z',1400,5400);")
		_ = sql!(ctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (9901, '${ride_json}'), (9903, '${run_json}');")
		# the ride's derived FTP before any test, the value unmarking the test must restore
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		before = Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(ftp_used) AS INTEGER) FROM activity_metrics WHERE activity_id = 9901;"))
		marked = strjq!(ctx, ["mark", "9901", "ramp"], "[.data.signal, (.data.value | round), .data.unit, .data.zones_applied, (.data.zone_sports | length)] | map(tostring) | join(\",\")")
		check!("a ramp test sets a power threshold of 75% of its best minute (got ${marked})", marked == "power,375,W,false,0")?
		until = Str.trim(sh!("TZ=${ctx.tz} date -j -v+90d -f %F ${ctx.d1} +%F 2>/dev/null || TZ=${ctx.tz} date -d '${ctx.d1} +90 days' +%F"))
		check!("...and is in force for 90 days from its own date", strjq!(ctx, ["mark", "9901", "ramp"], ".data.in_force_until") == until)?
		check!("mark's payload, marking a power test, conforms to its schema", validate_schema!(ctx, "mark 9901 ramp", "mark") == "")?
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("analyze scores the test ride against its own test", Str.trim(sql!(ctx.db, "SELECT CAST(ftp_used AS INTEGER) FROM activity_metrics WHERE activity_id = 9901;")) == "375")?
		check!("summary's FTP is the test's, and says so", strjq!(ctx, ["summary"], ".data.ftp | [(.estimated_ftp_w | round), .source, .test_known, .test_kind, .test_date] | map(tostring) | join(\",\")") == "375,test,true,ramp,${ctx.d1}")?
		check!("...while the derivation it beat stays visible beside it", sfloat(strjq!(ctx, ["summary"], ".data.ftp.derived_ftp_w")) < 375.0)?
		check!("the power zones read the test's FTP", strjq!(ctx, ["zones"], ".data | [.ftp_w, .source, .test_kind] | map(tostring) | join(\",\")") == "375,test,ramp")?
		check!("the ride power curve carries the test in force", strjq!(ctx, ["power-curve", "90", "Ride"], ".data | [.test_known, (.test_value | round), .test_kind] | map(tostring) | join(\",\")") == "true,375,ramp")?
		check!("...and a curve over no named sport carries none", strjq!(ctx, ["power-curve"], ".data.test_known") == "false")?
		# the curve carries the family's FTP today and what set it, the very
		# number and source `zones` reports, which the window prints
		check!("the ride power curve's FTP and its source are the zones' own", strjq!(ctx, ["power-curve", "90", "Ride"], ".data | [.ftp_w, .ftp_source] | map(tostring) | join(\",\")") == strjq!(ctx, ["zones"], ".data | [.ftp_w, .source] | map(tostring) | join(\",\")"))?
		check!("the human summary names the test", Str.contains(stride_human!(ctx.bin, ctx.home, ["summary"]), "from your ramp test on ${ctx.d1}"))?
		tr = run_to_file!(ctx, "unmark 9901")
		check!("unmark unmarks the session", jq_file!(tr, "[.data.activity_id, .data.unmarked] | map(tostring) | join(\",\")") == "9901,true")?
		check!("unmark's payload conforms to its schema", validate_file!(tr, "unmark") == "")?
		_ = sh!("rm -f '${tr}'")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		after = Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(ftp_used) AS INTEGER) FROM activity_metrics WHERE activity_id = 9901;"))
		check!("...and analyze hands the ride back to its derived FTP (before ${before}, after ${after})", after == before and after != "375")?
		check!("...as summary does", strjq!(ctx, ["summary"], ".data.ftp | [.source, .test_known] | map(tostring) | join(\",\")") == "derived,false")?
		# the fixture's recent rides hold heart rate and no hard 20 minutes (the test
		# ride sits in Z3), so without the test the family has no derived FTP (ADR 0024),
		# and the power curve and the zones both say so; the zones show the heart-rate
		# zones and no power zones, with a reason that is not a want of power, since
		# those rides carry power and none was hard
		check!("...and the ride power curve's FTP is the absent one zones reports", strjq!(ctx, ["power-curve", "90", "Ride"], ".data | [.ftp_w, .ftp_source] | map(tostring) | join(\",\")") == "0,derived" and strjq!(ctx, ["zones"], ".data | [.ftp_known, (.power_reason_code | IN(\"\", \"no_power\", \"no_sessions\") | not), .hr_zones.set] | map(tostring) | join(\",\")") == "false,true,true")?
		check!("a curve over no named sport carries no FTP and no threshold speed", strjq!(ctx, ["power-curve"], ".data | [.ftp_w, .ftp_source] | map(tostring) | join(\",\")") == "0,derived" and strjq!(ctx, ["pace-curve"], ".data | [.threshold_speed, .threshold_source] | map(tostring) | join(\",\")") == "0,derived")?
		check!("unmarking a session that is no test is refused by name", strjq!(ctx, ["unmark", "9901"], ".error.code") == "test_not_found")?
		# a told effort (ADR 0032): 20 minutes at 230 W sets 95% of it, kept in the
		# athlete's words; the fixture's rides have no derived FTP and no power
		# test, so analyze scores the test ride against it, labelled
		told = run_to_file!(ctx, "tell ride 20m/230W")
		check!("a told ride of 20 minutes at 230 W sets an FTP of 218.5 W in the rider's words", jq_file!(told, "[.data.sport, .data.relation, .data.seconds, .data.watts, .data.threshold, .data.unit, .data.declined, .data.replaced, .data.effort] | map(tostring) | join(\",\")") == "ride,ftp20,1200,230,218.5,W,false,false,20 minutes at 230 W")?
		check!("tell's payload conforms to its schema", validate_file!(told, "tell") == "")?
		_ = sh!("rm -f '${told}'")
		check!("a told run is kept beside it", strjq!(ctx, ["tell", "run", "5k/25:00"], "[.data.relation, (.data.threshold * 1000 | round)] | map(tostring) | join(\",\")") == "riegel_hour,3172")?
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("analyze scores a ride no derivation and no test sets against the told FTP, labelled", Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(ftp_used) AS INTEGER) || ',' || ftp_source_used FROM activity_metrics WHERE activity_id = 9901;")) == "219,self_reported")?
		# every surface that shows the FTP names a told one, with the words
		check!("summary's FTP is the told one, and says so", strjq!(ctx, ["summary"], ".data.ftp | [(.estimated_ftp_w * 10 | round), .source, .told_effort] | map(tostring) | join(\",\")") == "2185,self_reported,20 minutes at 230 W")?
		check!("summary's payload, with a told FTP, conforms to its schema", validate_schema!(ctx, "summary", "summary") == "")?
		check!("the power zones, the ride power curve and doctor's cycling row name it self_reported", strjq!(ctx, ["zones"], ".data.source") == "self_reported" and strjq!(ctx, ["power-curve", "90", "Ride"], ".data.ftp_source") == "self_reported" and strjq!(ctx, ["doctor"], "[.data.thresholds[] | select(.signal == \"power\" and .sport == \"Ride\") | .source, .told_effort] | join(\",\")") == "self_reported,20 minutes at 230 W")?
		check!("doctor's payload, with a told FTP, conforms to its schema", validate_schema!(ctx, "doctor", "doctor") == "")?
		check!("activity names the told threshold its load was scored against", strjq!(ctx, ["activity", "9901"], ".data.threshold_source") == "self_reported" and Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "9901"]), "from what you told stride"))?
		check!("telling a sport again replaces what was kept", strjq!(ctx, ["tell", "ride", "60m/210W"], "[.data.relation, .data.threshold, .data.replaced] | map(tostring) | join(\",\")") == "ftp60,210,true")?
		declined = run_to_file!(ctx, "tell swim none")
		check!("`none` keeps a declined sport, which sets nothing", jq_file!(declined, "[.data.declined, .data.relation, .data.threshold, .data.effort_date, .data.scores_from] | map(tostring) | join(\",\")") == "true,declined,0,,")?
		check!("tell's payload, declining, conforms to its schema", validate_file!(declined, "tell") == "")?
		_ = sh!("rm -f '${declined}'")
		check!("a 2,000 m erg piece is out of the rowing relation's range", strjq!(ctx, ["tell", "row", "2000m/8:10"], ".error.code") == "effort_out_of_range")?
		check!("a 5 km faster than the world record is refused", strjq!(ctx, ["tell", "run", "5k/11:00"], ".error.code") == "effort_implausible")?
		check!("words in no sport's form are refused by name", strjq!(ctx, ["tell", "run", "fast"], ".error.code") == "bad_effort")?
		check!("a sport no question asks is refused", strjq!(ctx, ["tell", "walk", "5k/50:00"], ".error.code") == "bad_sport")?
		check!("an effort dated after today is refused", strjq!(ctx, ["tell", "run", "5k/25:00", "--date=2099-01-01"], ".error.code") == "bad_date")?
		forgot = run_to_file!(ctx, "untell ride")
		check!("untell forgets a told effort", jq_file!(forgot, "[.data.sport, .data.untold] | map(tostring) | join(\",\")") == "ride,true")?
		check!("untell's payload conforms to its schema", validate_file!(forgot, "untell") == "")?
		_ = sh!("rm -f '${forgot}'")
		check!("...and a sport with none kept is refused by name", strjq!(ctx, ["untell", "ride"], ".error.code") == "told_effort_not_found")?
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("...and analyze hands the ride back to no FTP", Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(ftp_used) AS INTEGER) || ',' || COALESCE(ftp_source_used, '') FROM activity_metrics WHERE activity_id = 9901;")) == "0,")?
		_ = sql!(ctx.db, "DELETE FROM told_efforts;")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		# doctor's told-effort checks (ADR 0032 §5), on a home of their own whose
		# scored rows are written as analyze stores them: a ride the heart rate
		# calls hard, its best 20 minutes under 91% of a told FTP, says the told
		# FTP is set too high; once a measured FTP replaces it, doctor names the
		# replacement instead
		dhome = Str.trim(sh!("mktemp -d"))
		dctx = { ..ctx, home: dhome, db: "${dhome}/.stride/db.sqlite" }
		_ = stride!(ctx.bin, dhome, ["init"])
		_ = stride!(ctx.bin, dhome, ["tell", "ride", "20m/250W", "--date=${ctx.d1}"])
		_ = sql!(dctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (71,'hard ride','Ride','${ctx.d1}T07:00:00Z',3600,30000); INSERT INTO activity_metrics (activity_id,tss,ftp_used,ftp_source_used,best_20min_w,best_20min_z4_s,metrics_rev,load_model) VALUES (71,60.0,238.0,'self_reported',200.0,600,1,'power_stream');")
		told_codes! = |c| strjq!(c, ["doctor"], "[.data.areas[] | select(.area == \"THRESHOLDS\") | .items[] | select(.label == \"told cycling effort\") | .reason_code] | join(\",\")")
		check!("doctor says a told FTP a ride the heart rate calls hard sits well under is set too high", told_codes!(dctx) == "told_above_effort")?
		check!("...and marks THRESHOLDS for attention", strjq!(dctx, ["doctor"], "[.data.areas[] | select(.area == \"THRESHOLDS\") | .state] | join(\",\")") == "check")?
		_ = sql!(dctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (72,'tested ride','Ride','${ctx.d1}T18:00:00Z',3600,30000); INSERT INTO activity_metrics (activity_id,tss,ftp_used,ftp_source_used,best_20min_w,best_20min_z4_s,metrics_rev,load_model) VALUES (72,70.0,214.0,'derived',225.0,600,1,'power_stream');")
		check!("once a measured FTP replaces it, doctor names the replacement and the sessions the told one scored", told_codes!(dctx) == "told_retired" and Str.contains(strjq!(dctx, ["doctor"], "[.data.areas[] | select(.area == \"THRESHOLDS\") | .items[] | select(.reason_code == \"told_retired\") | .evidence] | join(\"\")"), "replaced on ${ctx.d1} by a measured one of 214 W, 9.9% lower; the 1 session before it"))?
		_ = sh!("rm -rf '${dhome}'")
		# A strapless athlete who trains easy, on a home of her own (ADR 0032's
		# update for unjudged thresholds): indoor rides at 120 W, two 62 and 61
		# days ago, so each ride on d1 reads a trailing window of its own, and two
		# on d1, and two erg rows at 108 W on d1, none with heart rate, derive an unjudged FTP of
		# 114 W and 103 W, labelled and still asking for a told effort. Told 20
		# minutes at 200 W (an FTP of 190 W) and 6 km in 24:00 (192 W), the told
		# ones outrank them; a ride on d2 at 230 W derives 219 W, above the told
		# FTP, and replaces it from d2 on while d1's rides keep the told one.
		uhome = Str.trim(sh!("mktemp -d"))
		uctx = { ..ctx, home: uhome, db: "${uhome}/.stride/db.sqlite" }
		_ = stride!(ctx.bin, uhome, ["init"])
		_ = stride!(ctx.bin, uhome, ["config", "set", "timezone", ctx.tz])
		_ = stride!(ctx.bin, uhome, ["setup", "max_hr=185"])
		ago_d! = |n| Str.trim(sh!("TZ=${ctx.tz} date -v-${n}d +%F 2>/dev/null || TZ=${ctx.tz} date -d '${n} days ago' +%F"))
		power_json = |n, w| "{\"time\":{\"data\":[${Str.join_with(secs(n), ",")}]},\"watts\":{\"data\":[${Str.join_with(same(n, w), ",")}]}}"
		_ = sql!(uctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,trainer,device_watts) VALUES (9909,'easy spin','VirtualRide','${ago_d!("62")}T06:00:00Z',1500,15000,1,1),(9910,'easy spin','VirtualRide','${ago_d!("61")}T06:00:00Z',1500,15000,1,1),(9911,'easy spin','VirtualRide','${ctx.d1}T06:00:00Z',1500,15000,1,1),(9912,'easy spin','VirtualRide','${ctx.d1}T18:00:00Z',1500,15000,1,1),(9914,'easy row','Rowing','${ctx.d1}T07:00:00Z',1500,5000,1,1),(9915,'easy row','Rowing','${ctx.d1}T19:00:00Z',1500,5000,1,1);")
		_ = sql!(uctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (9909, '${power_json(1500, "120")}'), (9910, '${power_json(1500, "120")}'), (9911, '${power_json(1500, "120")}'), (9912, '${power_json(1500, "120")}'), (9914, '${power_json(1500, "108")}'), (9915, '${power_json(1500, "108")}');")
		_ = stride!(ctx.bin, uhome, ["analyze"])
		scored! = |ids| Str.trim(sql!(uctx.db, "SELECT group_concat(v, ';') FROM (SELECT CAST(ROUND(ftp_used) AS INTEGER) || ',' || COALESCE(ftp_source_used, '') AS v FROM activity_metrics WHERE activity_id IN (${ids}) ORDER BY activity_id);"))
		check!("easy strapless rides and erg rows score against the FTP their bests derive, labelled unjudged (${scored!("9911,9912,9914,9915")})", scored!("9911,9912,9914,9915") == "114,unjudged;114,unjudged;103,unjudged;103,unjudged")?
		check!("doctor names the cycling FTP unjudged and says what settles it", strjq!(uctx, ["doctor"], "[.data.thresholds[] | select(.signal == \"power\" and .sport == \"Ride\") | (.source, (.next | contains(\"settles it\") | tostring))] | join(\",\")") == "unjudged,true")?
		check!("...as summary, zones and the rowing power curve do", strjq!(uctx, ["summary"], ".data.ftp.source") == "unjudged" and strjq!(uctx, ["zones"], ".data.source") == "unjudged" and strjq!(uctx, ["power-curve", "90", "Rowing"], ".data.ftp_source") == "unjudged" and strjq!(uctx, ["activity", "9914"], ".data.threshold_source") == "unjudged")?
		check!("doctor's payload, with an unjudged FTP, conforms to its schema", validate_schema!(uctx, "doctor", "doctor") == "")?
		check!("setup still asks for an effort", strjq!(uctx, ["setup"], "[.data.steps[] | select(.step == \"efforts\") | .done] | map(tostring) | join(\",\")") == "false")?
		# Her easy sessions split against those FTPs sit near or above the hard
		# line, so the split is not known (ADR 0025's update for unjudged FTPs):
		# no surface reads them as easy, moderate or hard, and each says what
		# it leaves out.
		split_of! = |ids| Str.trim(sql!(uctx.db, "SELECT group_concat(split_by, ',') FROM (SELECT split_by FROM activity_intensity WHERE activity_id IN (${ids}) ORDER BY activity_id);"))
		check!("a power split against an unjudged FTP is not known (${split_of!("9911,9912,9914,9915")})", split_of!("9911,9912,9914,9915") == "unjudged,unjudged,unjudged,unjudged")?
		# A row scored before split_source_used existed holds it NULL until
		# analyze rescores it; the view reads such a row's split by the FTP's
		# source it stored, so the rides and erg rows still read as not known.
		_ = sql!(uctx.db, "UPDATE activity_metrics SET split_source_used = NULL WHERE activity_id IN (9911,9912,9914,9915);")
		check!("a row scored before the split's source was stored reads its stored FTP's source (${split_of!("9911,9912,9914,9915")})", split_of!("9911,9912,9914,9915") == "unjudged,unjudged,unjudged,unjudged")?
		_ = sql!(uctx.db, "UPDATE activity_metrics SET split_source_used = 'unjudged' WHERE activity_id IN (9911,9912,9914,9915);")
		check!("summary holds no share for a week split against unjudged FTPs alone and counts what it leaves out", strjq!(uctx, ["summary"], "[.data.last_7d, .data.last_28d] | map([.polarization_known, .split_unjudged_sessions, .split_unjudged_s] | map(tostring) | join(\"/\")) | join(\",\")") == "false/4/6000,false/4/6000")?
		check!("...and calls none of those sessions hard", strjq!(uctx, ["summary"], "[.data.hard_days.d28, .data.last_hard_session_date] | map(tostring) | join(\",\")") == "0,")?
		check!("summary's human screen says the polarization is not known and what it leaves out", Str.contains(stride_human!(ctx.bin, uhome, ["summary"]), "polarization: not known\n    4 sessions (1.7 h) left out of the split, since stride can't tell how hard they were: it knows no hard cycling or rowing effort to compare them with"))?
		check!("compare and review hold no share for them either", strjq!(uctx, ["compare", "7d"], "[.data.current.polarization_known, .data.current.split_unjudged_sessions] | map(tostring) | join(\",\")") == "false,4" and strjq!(uctx, ["review", ctx.d1], "[.data.intensity.polarization_known, .data.intensity.split_unjudged_sessions] | map(tostring) | join(\",\")") == "false,4")?
		check!("season's blocks count the sessions their shares leave out", strjq!(uctx, ["season"], "[.data.blocks[].split_unjudged_sessions] | add >= 4 | tostring") == "true")?
		check!("activities marks each such session's hard time not known", strjq!(uctx, ["activities", "10"], "[.data[] | select(.id == 9911 or .id == 9912 or .id == 9914 or .id == 9915) | \"\\(.split_unjudged)/\\(.hard_known)\"] | unique | join(\",\")") == "true/false")?
		check!("activity reads the session's power split as not known, never as hard", strjq!(uctx, ["activity", "9914"], "[.data.split_unjudged, .data.hard_by_power_s, .data.power_intensity.hard_s] | map(tostring) | join(\",\")") == "true,0,0" and Str.contains(stride_human!(ctx.bin, uhome, ["activity", "9911"]), "hard   stride can't tell how hard it was: it knows no hard cycling effort to compare it with"))?
		check!("doctor gives the unjudged FTPs the code that marks THRESHOLDS for attention", strjq!(uctx, ["doctor"], "[(.data.areas[] | select(.area == \"THRESHOLDS\") | .state), ([.data.areas[] | select(.area == \"THRESHOLDS\") | .items[] | select(.reason_code == \"unjudged\")] | length | tostring)] | join(\",\")") == "check,2")?
		check!("...and calls none of her sessions steady, saying why", strjq!(uctx, ["doctor"], "[.data.markers.efficiency.reason_code, .data.markers.durability.reason_code] | join(\",\")") == "split_unjudged,split_unjudged")?
		check!("each surface's payload with unknown splits conforms to its schema", validate_schema!(uctx, "summary", "summary") == "" and validate_schema!(uctx, "compare 7d", "compare") == "" and validate_schema!(uctx, "review ${ctx.d1}", "review") == "" and validate_schema!(uctx, "season", "season") == "" and validate_schema!(uctx, "activities 10", "activities") == "" and validate_schema!(uctx, "activity 9914", "activity") == "" and validate_schema!(uctx, "plan", "plan") == "")?
		_ = stride!(ctx.bin, uhome, ["tell", "ride", "20m/200W", "--date=${ctx.d1}"])
		_ = stride!(ctx.bin, uhome, ["tell", "row", "6000m/24:00", "--date=${ctx.d1}"])
		_ = stride!(ctx.bin, uhome, ["analyze"])
		check!("told efforts outrank the unjudged FTPs they stand above (${scored!("9911,9912,9914,9915")})", scored!("9911,9912,9914,9915") == "190,self_reported;190,self_reported;192,self_reported;192,self_reported")?
		check!("a told effort settles the split, which reads easy again (${split_of!("9911,9912,9914,9915")})", split_of!("9911,9912,9914,9915") == "power_pace,power_pace,power_pace,power_pace" and strjq!(uctx, ["summary"], "[.data.last_7d.polarization_known, .data.last_7d.split_unjudged_sessions, .data.last_7d.easy_pct] | map(tostring) | join(\",\")") == "true,0,100")?
		check!("...on every surface that shows the FTP", strjq!(uctx, ["summary"], ".data.ftp.source") == "self_reported" and strjq!(uctx, ["power-curve", "90", "Rowing"], ".data.ftp_source") == "self_reported" and strjq!(uctx, ["doctor"], "[.data.thresholds[] | select(.signal == \"power\" and .sport == \"Ride\") | .source] | join(\",\")") == "self_reported")?
		_ = sql!(uctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,trainer,device_watts) VALUES (9913,'hard spin','VirtualRide','${ctx.d2}T06:00:00Z',1500,15000,1,1);")
		_ = sql!(uctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (9913, '${power_json(1500, "230")}');")
		_ = stride!(ctx.bin, uhome, ["analyze"])
		check!("an unjudged FTP above the told one replaces it from its day on, and the days before keep the told one (${scored!("9911,9912,9913")})", scored!("9911,9912,9913") == "190,self_reported;190,self_reported;219,unjudged")?
		check!("untell says stride forgot the effort, which sets nothing now", Str.contains(stride_human!(ctx.bin, uhome, ["untell", "row"]), "stride forgot the rowing effort you told it: it sets nothing now"))?
		_ = sh!("rm -rf '${uhome}'")
		# tt30 is the best 20-minute heart rate; --apply-zones writes Friel's ceilings
		# (85/89/94/99% of 160) to every sport type of the ride family
		lthr = strjq!(ctx, ["mark", "9901", "tt30", "--apply-zones"], "[.data.signal, (.data.value | round), .data.zones_applied, .data.zones.z1_max, .data.zones.z2_max, .data.zones.z3_max, .data.zones.z4_max, (.data.zone_sports | join(\"/\"))] | map(tostring) | join(\",\")")
		check!("a tt30 test with --apply-zones sets the family's zones from its LTHR (got ${lthr})", lthr == "hr,160,true,136,142,150,158,Ride/VirtualRide/GravelRide/MountainBikeRide")?
		check!("...writing the per-sport keys analyze reads", Str.trim(sql!(ctx.db, "SELECT value FROM config WHERE key = 'hr_z2_max_virtualride';")) == "142")?
		check!("mark's payload, applying zones, conforms to its schema", validate_schema!(ctx, "mark 9901 tt30 --apply-zones", "mark") == "")?
		check!("a heart-rate test moves no power threshold", strjq!(ctx, ["summary"], ".data.ftp.source") == "derived")?
		check!("the flag belongs to tt30 alone", strjq!(ctx, ["mark", "9901", "ftp20", "--apply-zones"], ".error.code") == "zones_need_lthr")?
		check!("a swim protocol on a ride is refused", strjq!(ctx, ["mark", "9901", "css"], ".error.code") == "test_wrong_sport")?
		check!("...as is a run protocol", strjq!(ctx, ["mark", "9901", "5k"], ".error.code") == "test_wrong_sport")?
		check!("an unknown kind is refused by name", strjq!(ctx, ["mark", "9901", "ftp30"], ".error.code") == "bad_test_kind")?
		check!("a power test on a ride with no stream names the gap", strjq!(ctx, ["mark", "9902", "ftp20"], ".error.code") == "test_needs_power")?
		check!("an id no activity holds is refused", strjq!(ctx, ["mark", "424242", "ftp20"], ".error.code") == "activity_not_found")?
		# the 5k test: 5 km in 1,000 s carried to an hour by Riegel's equation
		# (Thresholds.run_hour_speed), 0.930 of 5 m/s, scored on the run itself
		check!("a 5k test sets the hour's speed Riegel's equation reads from the trial", strjq!(ctx, ["mark", "9903", "5k"], "[.data.signal, .data.unit, (.data.value * 1000 | round)] | map(tostring) | join(\",\")") == "pace,m/s,4650")?
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("...and analyze scores the run against it", Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(threshold_pace_used * 1000) AS INTEGER) FROM activity_metrics WHERE activity_id = 9903;")) == "4650")?
		check!("the run pace curve carries it", strjq!(ctx, ["pace-curve", "90", "Run"], ".data | [.test_known, .test_kind] | map(tostring) | join(\",\")") == "true,5k")?
		# a rower's threshold test is ftp20 on an erg row: a 6,000 m in 1300 s at
		# 275 W, the Concept2 watts of its pace, holds a 20-minute best and sets the
		# rowing FTP at 95% of it, the FTP its row is then scored against; an erg
		# with no known scale scores a row with distance on the Concept2 watts its
		# pace restates (ADR 0003); a 6,000 m in 1150 s holds no 20 minutes of power
		row = |n, w| {
			d = Iter.fold((0.I64..<n).iter(), [], |acc, t| List.append(acc, I64.to_str(t * 6000 // (n - 1))))
			"{\"time\":{\"data\":[${Str.join_with(secs(n), ",")}]},\"distance\":{\"data\":[${Str.join_with(d, ",")}]},\"watts\":{\"data\":[${Str.join_with(same(n, w), ",")}]}}"
		}
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,trainer) VALUES (9904,'6k erg','Rowing','${ctx.d1}T09:00:00Z',1300,6000,1),(9905,'fast 6k erg','Rowing','${ctx.d1}T10:00:00Z',1150,6000,1);")
		_ = sql!(ctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (9904, '${row(1300, "275")}'), (9905, '${row(1150, "300")}');")
		rowed = strjq!(ctx, ["mark", "9904", "ftp20"], "[.data.sport, .data.signal, (.data.value | round), .data.unit] | map(tostring) | join(\",\")")
		check!("an ftp20 test on a 6,000 m erg row of over 20 minutes sets a power threshold of 95% of its best 20 minutes (got ${rowed})", rowed == "Rowing,power,261,W")?
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("...and analyze scores the row against it, on the Concept2 watts its pace restates", Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(ftp_used) AS INTEGER) || ',' || load_model FROM activity_metrics WHERE activity_id = 9904;")) == "261,erg_pace")?
		check!("...which the rowing power curve carries", strjq!(ctx, ["power-curve", "90", "Rowing"], ".data | [.test_known, (.test_value | round), .test_kind] | map(tostring) | join(\",\")") == "true,261,ftp20")?
		check!("a 6,000 m erg row of under 20 minutes is refused, naming the missing 20 minutes of power", strjq!(ctx, ["mark", "9905", "ftp20"], ".error.code") == "test_needs_power")?
		# a marked test in force wins over a told effort of its population
		_ = stride!(ctx.bin, ctx.home, ["tell", "run", "5k/25:00"])
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("a marked test in force wins over a told run", Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(threshold_pace_used * 1000) AS INTEGER) || ',' || pace_source_used FROM activity_metrics WHERE activity_id = 9903;")) == "4650,test")?
		_ = sql!(ctx.db, "DELETE FROM told_efforts;")
		_ = sql!(ctx.db, "DELETE FROM threshold_tests WHERE activity_id IN (9901,9902,9903,9904,9905); DELETE FROM config WHERE key GLOB 'hr_z[1-4]_max_*ride'; DELETE FROM activity_segments WHERE activity_id IN (9901,9902,9903,9904,9905); DELETE FROM activity_metrics WHERE activity_id IN (9901,9902,9903,9904,9905); DELETE FROM streams WHERE activity_id IN (9901,9902,9903,9904,9905); DELETE FROM activities WHERE id IN (9901,9902,9903,9904,9905);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		Ok({})
	}

	# ── event targets and the CTL/ATL/TSB projection (ADR 0010) ───────────────────
	# Self-contained: event ids and session ids are captured, every inserted row deleted.
	# The decay leg is pinned against the CLOSED FORM — ctl_n = ctl_0·(1-α)^n computed by
	# sqlite's power() from the same daily_load row the projection starts from — so the
	# recurrence cannot drift from the arithmetic it claims to be. Runs after b_targets!
	# (needs the target columns) and before the two db-rebuilding blocks.
	b_events! : Ctx => Try({}, _)
	b_events! = |ctx| {
		check!("event add refuses a past date", strjq!(ctx, ["event", "add", "2020-01-01", "long gone"], ".error.code") == "bad_date")?
		check!("...and a malformed one", strjq!(ctx, ["event", "add", "not-a-date", "x"], ".error.code") == "bad_date")?
		ea = run_to_file!(ctx, "event add 2099-12-01 \"Terminal Century\"")
		eid = jq_file!(ea, ".data.id")
		check!("the add echoes a real id", !(Str.is_empty(eid)) and eid != "null")?
		check!("event add's payload conforms to its schema", validate_file!(ea, "event_add") == "")?
		_ = sh!("rm -f '${ea}'")
		# the RECENT-TRAINING leg: no open session between the baseline and today+10
		# (every 2099-01 fixture row is outside a +10d window, and b_week_plan/b_targets
		# cleaned theirs), so every projected day carries the mean daily load of the 28
		# days ending on the baseline (ADR 0022), and the projection must equal that
		# constant load's closed form from the SAME baseline row, h + (ctl - h)(1-a)^10.
		# A hypothetical plan is taken as written, so the pure decay ctl(1-a)^10 is
		# pinned below for it.
		eid10 = Str.trim(strjq!(ctx, ["event", "add", ten_days_out!(ctx), "Decay Probe"], ".data.id"))
		# the closed forms as TEN explicit multiplications, not power(): macOS CI's system
		# sqlite3 ships without the math functions and the check failed closed there —
		# "6.78 vs " with the fixture-error report naming `no such function: power`
		r10 = "(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)"
		expected_ctl = Str.trim(sql!(ctx.db, "SELECT round(ctl * ${r10}, 2) FROM daily_load ORDER BY day DESC LIMIT 1;"))
		expected_hab = Str.trim(sql!(ctx.db, "WITH b AS (SELECT day, ctl FROM daily_load ORDER BY day DESC LIMIT 1), h AS (SELECT AVG(COALESCE(dl.tss, 0)) AS m FROM daily_load dl, b WHERE dl.day >= date(b.day, '-27 days') AND dl.day <= b.day) SELECT round(h.m + (b.ctl - h.m) * ${r10}, 2) FROM b, h;"))
		got_ctl = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' events | jq -r '[.data.events[] | select(.id == ${eid10})][0].ctl * 100 | round / 100'"))
		check!("a windowless projection IS the closed form of the recent daily mean (${got_ctl} vs ${expected_hab})", got_ctl == expected_hab)?
		check!("...and every one of its days says it came from recent training", strjq!(ctx, ["events"], "[.data.events[] | select(.id == ${eid10})][0].load_sources | (.habit > 0 and .habit == .target + .estimate + .habit + .rest + .none)") == "true")?
		check!("...projected from a computed baseline, and it says so", strjq!(ctx, ["events"], ".data.baseline_known") == "true")?
		# the TARGET leg: a targeted session inside the window takes its day's load
		# from its target iff an FTP exists, and from the athlete's history otherwise —
		# pin the fixture's actual ftp_known and the count with it
		tsid = Str.trim(strjq!(ctx, ["plan", "add", five_days_out!(ctx), "threshold", "3x12 for projection", "build", "3x12:00@230W"], ".data.id"))
		fknown = Str.trim(strjq!(ctx, ["events"], ".data.ftp_known"))
		counted = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' events | jq -r '[.data.events[] | select(.id == ${eid10})][0] | \"\\(.planned_in_window),\\(.sessions_projected)\"'"))
		check!("the projection counts the window's plan and its own coverage (ftp_known ${fknown}, got ${counted})", if (fknown == "true") counted == "1,1" else counted == "1,0")?
		ctl2 = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' events | jq -r '[.data.events[] | select(.id == ${eid10})][0].ctl * 100 | round / 100'"))
		tsrc = strjq!(ctx, ["project", ten_days_out!(ctx)], ".data.series[] | select(.date == \"${five_days_out!(ctx)}\") | .load_source")
		check!("a session replaces its day's recent-training load, priced by its target when it can be (${tsrc}, ${ctl2} vs ${expected_hab})", ctl2 != expected_hab and (if (fknown == "true") tsrc == "target" else tsrc != "target"))?
		# ...and a DONE session's target must stop contributing, or the projection
		# double-counts: completed load is already inside the measured baseline.
		# Every non-open fixture row carries NULL targets, so the fixture alone
		# cannot see the status filter; this check stages the case it cannot.
		_ = sql!(ctx.db, "UPDATE planned_sessions SET status = 'done' WHERE id = ${tsid};")
		ctl3 = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' events | jq -r '[.data.events[] | select(.id == ${eid10})][0].ctl * 100 | round / 100'"))
		counted3 = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' events | jq -r '[.data.events[] | select(.id == ${eid10})][0] | \"\\(.planned_in_window),\\(.sessions_projected)\"'"))
		check!("a DONE session's target stops contributing — the projection never double-counts", ctl3 == expected_hab and counted3 == "0,0")?
		check!("the events payload conforms to its schema", validate_schema!(ctx, "events", "events") == "")?
		check!("event remove refuses an unknown id", strjq!(ctx, ["event", "remove", "99999"], ".error.code") == "event_not_found")?
		check!("...and a non-numeric one", strjq!(ctx, ["event", "remove", "abc"], ".error.code") == "bad_id")?
		check!("event remove's payload conforms to its schema", validate_schema!(ctx, "event remove ${eid}", "event_remove") == "")?
		_ = stride!(ctx.bin, ctx.home, ["event", "remove", eid10])
		check!("removal really removes — the listing is empty again", strjq!(ctx, ["events"], ".data.events | length") == "0")?
		# ── taper projection rides the same fixtures. tsid is DONE here (the
		# double-count check above marked it), so the +10d window holds no live target:
		# a bare project must equal the SAME closed form events was pinned against —
		# two commands, one arithmetic, cross-pinned through one expected value.
		p_ctl = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' project ${ten_days_out!(ctx)} | jq -r '.data.ctl * 100 | round / 100'"))
		check!("bare project agrees with events' closed form (${p_ctl} vs ${expected_hab})", p_ctl == expected_hab)?
		# re-open the targeted session: the recorded plan moves a bare project again...
		_ = sql!(ctx.db, "UPDATE planned_sessions SET status = 'open' WHERE id = ${tsid};")
		p_rec = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' project ${ten_days_out!(ctx)} | jq -r '.data.ctl * 100 | round / 100'"))
		check!("...a re-opened recorded session moves the bare projection", p_rec == ctl2)?
		# ...and a hypothetical plan REPLACES it and is taken as written: one pair
		# BEYOND the horizon carries no load and no day is filled from history, so the
		# projection must fall back to pure decay DESPITE the open recorded target —
		# proof the recorded plan left the walk entirely
		# the pair list probes BOTH window edges: one pair beyond the horizon, one ON the
		# base day. The walk starts at base+1 and stops at the horizon, so neither can
		# contribute ctl — the counts are each edge's only observable, and each edge has
		# had its own near-equivalent mutant (dropping `<= horizon`, then `>` -> `>=`)
		p_hyp = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' project ${ten_days_out!(ctx)} \"2099-12-25=3x12:00@230W,${ctx.today}=1x30:00@200W\" | jq -r '.data.ctl * 100 | round / 100'"))
		check!("a hypothetical plan REPLACES the recorded one in the walk", p_hyp == expected_ctl)?
		# ...and the beyond-horizon pair is OUTSIDE the window by the counts too. The ctl
		# check alone cannot see the window filter: the walk never reaches a day beyond
		# the horizon, so a filter-less binary produces the same arithmetic and differs
		# only here — a mutant dropping `<= horizon` survived every other check.
		check!("...and the window counts exclude BOTH edges", strjq!(ctx, ["project", ten_days_out!(ctx), "2099-12-25=3x12:00@230W,${ctx.today}=1x30:00@200W"], "[.data.sessions_considered, .data.sessions_projected] | join(\",\")") == "0,0")?
		check!("...and is echoed back verbatim, never stored", strjq!(ctx, ["project", ten_days_out!(ctx), "2099-12-25=3x12:00@230W"], ".data.hypothetical[0].date") == "2099-12-25" and Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM planned_sessions WHERE target_date = '2099-12-25';")) == "0")?
		check!("a malformed pair date refuses with the date's own code", strjq!(ctx, ["project", ten_days_out!(ctx), "junk=3x12:00@230W"], ".error.code") == "bad_date")?
		check!("...and a malformed pair target with the target's", strjq!(ctx, ["project", ten_days_out!(ctx), "2099-12-25=junk"], ".error.code") == "bad_target")?
		check!("the project payload conforms to its schema", validate_schema!(ctx, "project ${ten_days_out!(ctx)}", "project") == "")?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${tsid};")
		# ── every target kind is priced (ADR 0019). A run at 6.0 m/s beside an easy
		# one at 4.0 inside the 60-day window, neither with heart rate, gives the run
		# family a threshold of 6.0 × 0.95 = 5.7 m/s, the easy run what makes the
		# faster one a hard effort (Thresholds.pace_contrast), so 2:55/km
		# (1000/175 m/s) is intensity ~1.0: about 100 load for the hour. The
		# fixture's zones put an HR125-147 band's midpoint (136) in zone 2, 55 an hour,
		# and 45 minutes at RPE 6 is 45. One session at a time, the projection must
		# order exactly as those loads do, each above pure decay.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9811,'threshold run a','Run','${ctx.today}T06:00:00Z',1800,9000),(9812,'easy run b','Run','${ctx.today}T07:00:00Z',1800,7200); INSERT INTO activity_metrics (activity_id,best_20min_speed,metrics_rev) VALUES (9811,6.0,1),(9812,4.0,1);")
		five = five_days_out!(ctx)
		ten = ten_days_out!(ctx)
		hyp_ctl! = |tgt| Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' project ${ten} \"${five}=${tgt}\" | jq -r '.data.ctl'"))
		c_pace = hyp_ctl!("1x1:00:00@2:55/km")
		c_hr = hyp_ctl!("1x1:00:00@HR125-147")
		c_rpe = hyp_ctl!("1x45:00@RPE6")
		check!("a pace, an HR-band and an RPE target each raise the projection, ordered as their loads (${c_pace} > ${c_hr} > ${c_rpe} > ${expected_ctl})", sfloat(c_pace) > sfloat(c_hr) and sfloat(c_hr) > sfloat(c_rpe) and sfloat(c_rpe) > sfloat(expected_ctl))?
		check!("...and each counts as projected", strjq!(ctx, ["project", ten, "${five}=1x1:00:00@2:55/km"], "[.data.sessions_considered, .data.sessions_projected, (.data.unprojected | length)] | map(tostring) | join(\",\")") == "1,1,0")?
		check!("...and the hypothetical echoes each target's kind and literal", strjq!(ctx, ["project", ten, "${five}=1x45:00@RPE6"], ".data.hypothetical[0] | [.target_kind, .target_literal] | join(\",\")") == "rpe,1x45:00@RPE6")?
		# the recorded plan: three targeted kinds and one untargeted session in the
		# window — three projected, and the untargeted one listed with its reason
		d2 = Str.trim(sh!("TZ='${ctx.tz}' date -v+2d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '+2 days' +%F"))
		d3 = Str.trim(sh!("TZ='${ctx.tz}' date -v+3d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '+3 days' +%F"))
		d4 = Str.trim(sh!("TZ='${ctx.tz}' date -v+4d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '+4 days' +%F"))
		r1 = Str.trim(strjq!(ctx, ["plan", "add", d2, "endurance", "z2", "r", "1x1:00:00@HR125-147"], ".data.id"))
		r2 = Str.trim(strjq!(ctx, ["plan", "add", d3, "threshold", "tempo", "r", "1x1:00:00@2:55/km"], ".data.id"))
		r3 = Str.trim(strjq!(ctx, ["plan", "add", d4, "strength", "lift", "r", "1x45:00@RPE6"], ".data.id"))
		r4 = Str.trim(strjq!(ctx, ["plan", "add", five, "endurance", "untargeted", "r"], ".data.id"))
		check!("the recorded plan prices every targeted kind and names the untargeted day", strjq!(ctx, ["project", ten], "[.data.sessions_considered, .data.sessions_projected, (.data.unprojected | map(.date + \":\" + .reason_code) | join(\";\"))] | map(tostring) | join(\",\")") == "4,3,${five}:no_target")?
		kid = Str.trim(strjq!(ctx, ["event", "add", ten, "Kinds Probe"], ".data.id"))
		check!("...and events counts the same coverage", strjq!(ctx, ["events"], "[.data.events[] | select(.id == ${kid})][0] | [.planned_in_window, .sessions_projected] | map(tostring) | join(\",\")") == "4,3")?
		check!("the project payload conforms to its schema with every kind priced", validate_schema!(ctx, "project ${ten}", "project") == "")?
		# the series: the walk day by day from the day after the baseline through
		# the horizon, every day carrying a load and its source
		ends = strjq!(ctx, ["project", ten], "[(.data.projected_from | strptime(\"%Y-%m-%d\") | mktime + 86400 | strftime(\"%Y-%m-%d\")) == .data.series[0].date, .data.series[-1].date] | map(tostring) | join(\",\")")
		check!("the series runs from the day after the baseline to the horizon (got ${ends})", ends == "true,${ten}")?
		# the untargeted session is estimated from the athlete's history, which the
		# fixture holds enough scored sessions to estimate from; skipped, its day is
		# an empty one and carries the recent daily mean
		five_src = strjq!(ctx, ["project", ten], ".data.series[] | select(.date == \"${five}\") | \"\\(.load_source):\\(.load_known)\"")
		check!("the untargeted session's day is estimated from the fixture's scored history (got ${five_src})", five_src == "estimate:true")?
		_ = sql!(ctx.db, "UPDATE planned_sessions SET status = 'skipped' WHERE id = ${r4};")
		skipped_src = strjq!(ctx, ["project", ten], ".data.series[] | select(.date == \"${five}\") | .load_source")
		_ = sql!(ctx.db, "UPDATE planned_sessions SET status = 'open' WHERE id = ${r4};")
		check!("...and with the session skipped, the empty day carries recent training (got ${skipped_src})", skipped_src == "habit")?
		# every row is what `project` returns for its own date, so the series and
		# the command share one walk
		row_of = "\"\\(.date) \\(.load) \\(.load_known) \\(.load_source) \\(.ctl) \\(.atl) \\(.tsb)\""
		rows = Str.split_on(Str.trim(strjq!(ctx, ["project", ten], ".data.series[] | ${row_of} + \"|\\(.date) \\(.ctl) \\(.atl) \\(.tsb)\"")), "\n")
		answers = List.map_try!(
			rows,
			|row| {
				date = (List.first(Str.split_on(row, " "))) ?? ""
				Ok({ row, got: Str.trim(strjq!(ctx, ["project", date], "(.data.series[-1] | ${row_of}) + \"|\" + (.data | \"\\(.target_date) \\(.ctl) \\(.atl) \\(.tsb)\")")) })
			},
		)?
		mismatched = List.map(List.keep_if(answers, |a| a.got != a.row), |a| "${a.row} vs ${a.got}")
		check!("each of the ${U64.to_str(List.len(rows))} series days equals what project returns for that date (mismatched: ${Str.join_with(mismatched, "; ")})", List.len(rows) >= 4 and List.is_empty(mismatched))?
		check!("...and no day says its load is not known, every one carrying a load", strjq!(ctx, ["project", ten], "[.data.series[] | select(.load_known | not) | .date] | join(\",\") | tojson") == "\"\"")?
		_ = sql!(ctx.db, "DELETE FROM events WHERE name = 'Kinds Probe'; DELETE FROM planned_sessions WHERE id IN (${r1}, ${r2}, ${r3}, ${r4}); DELETE FROM activity_metrics WHERE activity_id IN (9811, 9812); DELETE FROM activities WHERE id IN (9811, 9812);")
		# a planned session names no sport: a power target is priced at the FTP of the
		# power family the athlete trains most. A rower with no ride power still gets
		# their power targets projected, at the rowing FTP.
		rhome = Str.trim(sh!("mktemp -d"))
		rdb = "${rhome}/.stride/db.sqlite"
		_ = stride!(ctx.bin, rhome, ["init"])
		_ = sql!(rdb, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9821,'row a','Rowing','${ctx.today}T06:00:00Z',3600,12000),(9822,'row b','Rowing','${ctx.today}T07:00:00Z',3600,12000); INSERT INTO activity_metrics (activity_id,best_20min_w,metrics_rev) VALUES (9821,231.6,1),(9822,231.6,1);")
		rowed = Str.trim(sh!("HOME='${rhome}' STRIDE_FORMAT=json '${ctx.bin}' project ${ten} \"${five}=4x8:00@200W\" | jq -r '[.data.sessions_projected, (.data.unprojected | length)] | map(tostring) | join(\",\")'"))
		check!("a rower's power target is priced at the rowing FTP, not left without one (got ${rowed})", rowed == "1,0")?
		_ = sh!("rm -rf '${rhome}'")
		Ok({})
	}

	# ten/five days past the LOCAL today the binary anchors on — computed the same way the
	# fixture's other relative dates are, so the window arithmetic cannot straddle midnight
	ten_days_out! : Ctx => Str
	ten_days_out! = |ctx| Str.trim(sh!("TZ='${ctx.tz}' date -v+10d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '+10 days' +%F"))

	five_days_out! : Ctx => Str
	five_days_out! = |ctx| Str.trim(sh!("TZ='${ctx.tz}' date -v+5d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '+5 days' +%F"))
}
