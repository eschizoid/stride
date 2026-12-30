# Suggesting an exercise

The athlete asks for an exercise in their own words: `suggest "some exercise for pulls"`, or plainly, "what can I do for
my back with dumbbells?". Stride finds what matches in its library; you choose. Choosing is yours alone (ADR 0012):
never say Stride picked or ranked an exercise.

The athlete asks in plain words in any agent, or names the skill: `/stride suggest "<words>"` in Claude Code and
Antigravity, `$stride:stride suggest "<words>"` in Codex. Everything after `suggest` is the ask.

## 1. Search

Pass the athlete's words as they wrote them, on stdin, so no shell reads them: a quote, a backtick or `$(...)` in an ask
stays text. Run exactly this, with their words on the middle line:

```sh
stride exercises - --json <<'ASK'
some exercise for pulls
ASK
```

A line of theirs that reads `ASK` alone would end the words early; drop that line. Never put their words inside the
command's own quotes.

The search reads each word as a movement (`pull`, `push`, `squat`, `lunge`, `hinge`, `carry`, `core`, `power`,
`mobility`, `cardio`), a muscle or body part (`lats`, `back`, `legs`, `glutes`), equipment (`dumbbell`, `band`, `bench`,
`no equipment`), one side at a time, or words of exercises' names (`split squat`, `bench press`). Words of one kind
widen, words of different kinds narrow, and `no`, `not`, `without`, `except` or `avoid` leaves out what follows. Read
`words` first: it says how each word was read, `left_out: true` on what was left out.

- `unread` holds the words the search did not read. A condition the athlete states is one (`easy`, `home`, `beginner`):
  weigh it yourself; never drop it. When they say where they train but not what they own, ask, or search again with what
  they said they own (`pull with dumbbells`, `pull no equipment`). `cut: true` means the ask was longer than the search
  reads; the rest is in `unread`.
- `hurts` holds a part they said hurts (`knee` in "my knee hurts"). The search never uses it; section 2 says what you
  do.
- `none_reason_code: no_match` means the words were read but nothing matches them together: search with fewer words (the
  movement alone) and say which condition left nothing. `nothing_read` means no word was read: ask what they want to
  work, or search the movement they meant.
- The order is the library's, never a ranking. Each match carries `movements`, `muscles` with each one's `share` of its
  lead muscle, `needs` (with `needs_known`; `needs_words` says it in words), `one_side`, `mistakes`, `reasons`,
  `matched_by`, and the athlete's log of it: `logged`, `last_logged`, `sessions`, `logged_as` (the names they logged it
  under) and `maybe_logged_as`. `not_in_library` lists the names they log that no exercise of the library is.

## 2. Weigh what you know

Before you pick, read what bears on the choice:

- **Their log.** `stride strength --json`, and each match's `logged`: a lift they already log is a known quantity, and
  its variants are the natural next step for a trained lifter. A lift logged under another name shows it in `logged_as`;
  call it by their name. A match with `maybe_logged_as` may be a lift they log under a name that fits several exercises
  ("Dumbbell Row"): ask which one they do before you call it new.
- **Their plan and load.** `stride plan --json`: a hard session of the same muscles tomorrow, or form deep in
  `high_modeled_fatigue`, bears on what you add.
- **What hurts.** For a part in `hurts`, or one they name another way, first ask what makes it hurt. Until you know,
  leave out every exercise that loads it, read from its `muscles` and from its `mistakes`, whose `region` names where a
  fault shows, and say so once in the picks' `left out:` line
  (`left out: 3 that load your knee, because you said it hurts`). Stride judges nothing about a hurt, and neither do
  you: never name a cause or an injury. Pain that is sharp, comes with swelling, or has lasted more than a week or two
  is for a doctor or a physiotherapist: say so plainly, once, and pick nothing that loads that part until they have seen
  it. Keep the left-out line short: one sentence, about 110 characters at most.
- **What they own.** Pick only from what they own; an exercise with `needs_known: false` needs what is not known from
  its name, so ask before you pick it.
- **Their level.** An athlete with no strength sessions, or who says they are starting out, is a beginner.

## 3. Pick three to five

Each pick gets one reason of about 90 characters that names the fact it stands on: what they own, logged, said hurts or
want. For example `you have dumbbells and a bench`, `the same pull as your Barbell Row, with your chest supported`,
`you said pull-ups are out of reach yet`.

- A reason never says "safe", "best", "will build" or "fixes". It names no load, sets or reps, and no Stride number
  dressed as a verdict.
- For a beginner, pick supported or guided moves with equipment they said they own: no `power` exercise, no Olympic
  lift, no high-skill move (a muscle up, a pistol squat, weighted pull-ups, a Nordic curl). Say why the picks are the
  easier ones, in their facts: a machine guides the path, a chest-supported row takes the back out of it.
- For a trained lifter, pick variants of what they log, and say how each differs.
- When something hurts, follow section 2. When equipment is missing, pick from what they have and say once what you left
  out and why, in the same one sentence.

## 4. Answer

For each pick: its name as the library writes it, your reason, what it needs (`needs_words`), and one or two of its
`mistakes` to watch for, by their `label`. A pick never logged has no numbers yet. To log it, the athlete writes the
library's exact name on one line of the session's Strava description, the sets under it as sets × reps • weight, then
syncs ([strength](strength.md)); a name the library writes the same way is read as that exercise.

Never name an exercise the payload did not return, and never invent a weight, a set or a rep count for a pick.
