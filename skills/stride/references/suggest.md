# Suggesting an exercise

The athlete asks for an exercise in their own words: `suggest "some exercise for pulls"`, or plainly, "what can I do for
my back with dumbbells?". Stride finds what matches in its library; you choose. Choosing is yours alone (ADR 0012):
never say Stride picked or ranked an exercise.

The athlete asks in plain words in any agent, or names the skill: `/stride suggest "<words>"` in Claude Code and
Antigravity, `$stride:stride suggest "<words>"` in Codex. Everything after `suggest` is the ask.

## 1. Search

Turn what the athlete said into the library's words, and search with those, never with their sentence: what they want (a
movement, a muscle or body part, what they own, an exercise's name) as the words, and what to leave out as `without=`:

- "some exercise for pulls, I only have dumbbells": `stride exercises pull with dumbbells --json`;
- "legs, but no squats, and I have no bench": `stride exercises legs without=squats without=bench --json`;
- "something for my back at home": `stride exercises back no equipment --json`, and ask what they own.

The words you write are the library's own (`pull`, `push`, `squat`, `lunge`, `hinge`, `carry`, `core`, `power`,
`mobility`, `cardio`; `lats`, `back`, `legs`, `glutes`, `lower back`; `dumbbell`, `band`, `bench`, `no equipment`;
`one side`; an exercise's name, `split squat`, `bench press`). Words of one kind widen, words of different kinds narrow.
Each `without=` value is one movement, muscle, thing or name, and also leaves out every exercise named with it
(`without=squats` leaves out a pistol squat). Never put "no", "not", "without", "except", "avoid" or a word of pain in
the words: the search refuses them (`negation_in_words`, `pain_in_words`), and a `without=` it cannot read is
`bad_without`. Read `words` and `without` in the answer: they say how each was read.

- `unread` holds the words the search did not read. Search again with the library's words for what you meant. Before any
  pick, check an answer that still has words in `unread` against what the athlete said: the search refuses the words it
  knows say what not to do or speak of pain, but you are the first guard and the list the second. `cut: true` means the
  ask was longer than the search reads; the rest is in `unread`.
- `none_reason_code: no_match` means the words were read but nothing matches them together: search with fewer words (the
  movement alone) and say which condition left nothing. `nothing_read` means no word was read.
- The order is the library's, never a ranking. Each match carries `movements`, `muscles` with each one's `share` of its
  lead muscle, `needs` (with `needs_known`; `needs_words` says it in words), `one_side`, `mistakes`, `reasons`,
  `matched_by`, and the athlete's log of it: `logged`, `last_logged`, `sessions`, `logged_as` (the names they logged it
  under) and `maybe_logged_as`. `not_in_library` lists the names they log that no exercise of the library is. Where one
  carries `closest_known: true`, name `closest_name` as the closest in the library and say in the same breath that it is
  not the same lift, with `closest_differs`; never call it their lift, never give its mistakes or muscle shares as
  theirs, and never count it as logged.

## 2. Weigh what you know

Before you pick, read what bears on the choice:

- **Their log.** `stride strength --json`, and each match's `logged`: a lift they already log is a known quantity, and
  its variants are the natural next step for a trained lifter. A lift logged under another name shows it in `logged_as`;
  call it by their name. A match with `maybe_logged_as` may be a lift they log under a name that fits several exercises
  ("Dumbbell Row"): ask which one they do before you call it new.

- **Their plan and load.** `stride plan --json`: a hard session of the same muscles tomorrow, or form deep in
  `high_modeled_fatigue`, bears on what you add.

- **What hurts.** For a part the athlete says hurts, first ask what makes it hurt, with the questions below. Never pass
  a joint as `without=<joint>` and trust the result: the library knows muscles, not joints. From their answer, name the
  movements and kinds of exercise that loaded it (for a knee, perhaps squat, lunge, power), pass those to `without=`,
  read every pick against what they said, and say on the page what was left out and why, in one sentence of about 110
  characters at most (`left out: squats, lunges and jumps, because your knee hurts when you bend it under weight`). When
  you cannot tell what loads it, pick nothing for that part, and say so:
  `left out: everything for your legs, until you tell the coach what makes your knee hurt`. Stride judges nothing about
  a hurt, and neither do you: never name a cause or an injury. Pain that came on suddenly or is severe, that comes with
  swelling, numbness, tingling, heat or a changed shape, or that stops you moving the part or putting weight on it,
  needs urgent medical advice. Pain that has not eased after about two weeks is for a doctor or a physiotherapist. Say
  so plainly, once, and pick nothing that loads that part until they have seen it.

  The questions to ask; they are questions, not safety rules, and the athlete's answer decides:

  - knee: does it hurt when you bend it under weight (squats, lunges, stairs), when you land from a jump or a run, or
    when you kneel?
  - shoulder: does it hurt when you lift your arm overhead, push away from you, pull towards you, or lie on it?
  - elbow: does it hurt when you grip, twist your forearm, or bend and straighten it under weight?
  - wrist: does it hurt when you grip, put weight on your hands (push-ups, planks), or bend it back?
  - hip: does it hurt when you walk, carry something heavy, sit deep (a low chair, a deep squat), or lie on that side?
  - ankle: does it hurt when you walk or stand for long, run or jump, or rise onto your toes?
  - neck: does it hurt when you turn or tilt your head, hold it still for long, or carry a weight on your shoulders?
  - lower back: does it hurt when you bend forward, lift from the floor, twist, or hold a weight on your back?

  The urgent and see-a-doctor signs follow the NHS symptom pages (nhs.uk: knee, shoulder, hip, wrist, ankle pain; back
  pain; neck pain; tennis elbow), which also name most of these triggers; the shoulder, wrist weight-bearing and
  lower-back questions are common coaching practice, with no published source.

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

## 4. Answer, and show them

For each pick: its name as the library writes it, your reason, what it needs (`needs_words`), and one or two of its
`mistakes` to watch for, by their `label`. A pick never logged has no numbers yet. To log it, the athlete writes the
library's exact name on one line of the session's Strava description, the sets under it as sets × reps • weight, then
syncs ([strength](strength.md)); a name the library writes the same way is read as that exercise.

Store the set, so the window shows it and you can read it back. Write the JSON with your file tool, never through a
shell's words, to a file under `~/.stride`, for example `~/.stride/coach/picks.json`:

```json
{
  "asked": "some exercise for pulls",
  "left_out": "pull-ups because you said they are out of reach yet",
  "picks": [
    { "id": "lat-pulldown", "reason": "a machine guides the pull" },
    { "id": "chest-supported-dumbbell-row", "reason": "you have dumbbells and a bench" },
    { "id": "band-row", "reason": "a band you said you own" }
  ]
}
```

The ask is the athlete's words as they said them; `left_out` is the one sentence of section 2 or 3, without the words
`left out:`, or empty; three to five picks in your order, each with its reason (about 90 characters; stride refuses a
reason past 110), or none with `left_out` saying why. Then run `stride viz picks ~/.stride/coach/picks.json --json`.
`bad_picks` says what to fix. `shown_code: steered` means the lifts tab now shows the picks, the first open on the 3D
body; say so in a line. `no_window` means no window is running: answer in words alone; the set waits behind the lifts
tab's `suggested` switch, since a window opens on the athlete's own lifts. With no pick (`no_picks`), a running window
still opens the picks on your `left_out` line. When the athlete asks for another pick ("show me the second one"), run
`stride viz show exercise=<its id> --json`. A new ask replaces the set. `stride viz picks --json` reads back the last
set.

Never name an exercise the payload did not return, and never invent a weight, a set or a rep count for a pick.
