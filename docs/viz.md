# The app window — `src/viz/`

A native window over the engine's PMC series, read at launch from `~/.stride/db.sqlite`. This is ADR 0015 made real:
pixels for the human, state for the coach, the database as the bus. The window is a *second consumer* of the SQLite — no
export step, no baked data, nothing the CLI has to prepare.

## What it shows

- **Fitness** (CTL, azure, filled), **fatigue** (ATL, violet), **form** (TSB, teal) over the selected range: the logo's
  three colours, drawn through the chart module (`src/viz/Chart.roc`).
- Daily load as a rug along the bottom, on its own scale, in the neutral grey.
- Y-axis ticks (mono, faint, right-aligned just left of the plot, the unit on the top tick only), current values at the
  line ends (each in the ink, beside a dot in its line's colour, which the legend names; fatigue's violet colours marks
  only, never text), and the next planned event: a dashed in-plot marker when its date is inside the plotted window, or
  the event tile's countdown (in the KPI row) when it is beyond it. A future event usually takes the tile form — the
  series ends on the last analyzed day, so there is rarely a column to mark.

Distance and pace surfaces (the career distance card, the km-family pace spine, the table's day-detail line) and the
lifts' weights render in the athlete's units — mi and /mi and lb under imperial — read at each load by the rule the CLI
resolves with (`core.Units.resolve` over the `units_evidence` view): the `units` config when it reads as metric or
imperial, else the unit the stored lifting weights show when enough of them agree, and metric otherwise. Storage stays
SI. Rowing and swim paces keep /500m and /100m in every unit culture.

## The athlete HUD

Every view carries a thin XP rail on the panel's left edge. Career hours set an athlete level (reaching level L takes
5·L·(L+1) hours, so each level costs ten hours more than the last), the rail fills with progress through the current
level, and the level number alone sits at its foot, centred on the meter and at least 4 points inside the pane. Hovering
the rail opens the sheet: the level and the hours trained, hours to the next level, and the current training streak in
consecutive Mon–Sun weeks with any load. The detail lives where it belongs — the career view wears the level chip, XP
bar and streak flame, and marks each sport's peak fitness in gold on its fitness line; the plan view turns the week into
a row of seven pips (one per weekday, Monday first, colored by what became of that day, gold when done, pulsing when
every session is done); and the form board wears the form verdict as a status chip naming the band `stride summary`
names for the same value, from the same TSB the teal line ends on (ADR 0030). The chip is too narrow for the CLI's
longer labels, so it carries each band's short form: very high fatigue / training-block fatigue / balanced / fresh /
fresh, as after a taper / fresh, fitness falling.

## What the form board shows

Big-number tiles carry the artifact's reading aids: fitness, fatigue and form with their one-line meanings, form's
saying it is read after the day's load (ADR 0030), plus an event slot that counts down to the next event, says
`done, 3d ago` under the event's name for up to seven days after one, and names the add command when none is planned. A
long event name wraps to two lines rather than losing its end. Its countdown reads the days and the day and month, "in
59 days, 28 Feb", "tomorrow" or "today" by name, with the year only from the same day and month a year on, where the two
alone could name two days. Under it the slot carries the projection. With an event ahead it is the fitness and form
`stride project` returns for the event's own date, however far away the event is ("that day: fitness 23.6, form 1.1",
"today" on the day itself), then how many of the days to it have no plan, which the forecast fills ("57 of the 59 days
have no plan; the forecast fills them"), with the days that have nothing to estimate from named; every day planned gives
no such line. With no event it is the projection to the written plan's last day ("12-15: fitness 54.9, form 1.3"),
called the "plan's last day", with the days estimated from the athlete's history, or "all from targets", or "all rest".

The plot draws part of the same projection. The window reads the `series` of one `stride project` call, the engine's
walk day by day to the later of the plan's last day and the next event, so the board and the command cannot disagree
about a day. Every projected day carries a load and names where it came from (ADR 0022): a session's target, an estimate
from the athlete's history for a session no target prices, the recent daily average on a day with no session, a rest
session, or nothing when the history is too thin. The plot draws the walk from its first day through the plan's last
open session, rest sessions included, and never past it: a day inside that span with no session carries the recent daily
average, and the days after it, which carry only that average, are left to `stride project`'s answer and the event tile.
It also draws no more than 7 projected days for every 30 the range shows (7 on 30d, 14 on 60d, 21 on 90d), whichever
ends first. The days share the plot's width evenly, so the forecast never takes more than its cap in days: a series that
fills its range keeps at least four fifths of the width, and a shorter one keeps less. Four to seven dates label the
days under the plot (every day on a board of a week or less), the same number of days apart, the last on the board's
last day and the first within two days of its first. With no session planned ahead the plot draws no forecast and the
key says "no sessions planned ahead, so the chart draws no forecast"; the event tile still states the event day's
projection from recent training. When a plan exists but the window could not read its projection, the key says the
forecast could not be worked out and names its step: asking the coach why beside a coach agent, and `stride project`,
which shows why, in a terminal without one. After the last measured day the fitness, fatigue and form lines continue
dashed over the drawn days. Each line's dashes are spaced evenly along its whole projected length. A drawn day gets a
hollow bar on the load rug's scale only when a planned session carries its load, from a target or an estimate; a day of
recent training, a rest day and a day with no estimate get none. The range control still counts measured days, and the
projected days follow them. The line-end values read the last drawn day, an event among the drawn days is marked where
it falls, and a key in a band of its own over the plot (no line the plot draws crosses it) says the dashed part is
projected and where the drawn days' loads came from, in the words `stride project` prints ("5 from targets, 2 from your
recent training"). Under the key a line says how close the forecast has been, the line `stride project` and
`stride doctor` print: the mean fitness error of forecasts made two weeks ahead, over the 8 weeks to the day it names,
beside the error of guessing no change ("past forecasts 2 weeks ahead were off by 2.1 fitness on average over the 8
weeks to 11-08; guessing no change was off by 2.1"), or that there is too little history yet to check it. Where the key
band has no room, the line gives way with the notes past the first. Its distance is the check's, the same on every
range, and not how far the dashed lines reach. It speaks for fitness only, and a check that could not run draws no line.
When the measured days the range draws hold sessions whose load the engine approximated (ADR 0003), a row under the
forecast check counts them over every sport: sessions filled from the athlete's usual load for their sport (load model
`imputed`, "includes 35 sessions scored from your usual load for the sport"), unrated lifts whose heart-rate load is
scaled by the athlete's own ratings (`calibrated_hr`, "includes 12 sessions scored from heart rate and your ratings"),
or both, counted together as one number that names both sources ("includes 47 sessions scored from your usual load for
the sport, or from your ratings"); with none, the row is not there. The career page's fitness panel and the weeks tab's
load mode carry the same note, counting the page's family over its whole arc and every sport from the first drawn week
on; on a narrow window the load mode writes it on the row under its key. When the measured days the range draws hold
sessions with no load yet, a line for each kind says how many of their sessions, by what gives them a load: those
analyze scored with no load, which a rating scores
(`2 of your 3 sessions have no load yet - rate how hard they felt on Strava, or tell the coach`), then those not scored
yet, which analyze scores (`1 of your 3 sessions is not scored yet - ask the coach to score it`), each with its command
in its place when no coach agent can answer. Each of their days with no load at all takes a faint outline at the foot of
the plot, never an empty slot that reads as rest, and the legend names that outline `no load yet`; the lines and the
outlines come from the one per-day read the notes on the table and the year grid come from (`Db.load_day_sessions!`).
The board writes those lines first among its notes, together, each on lines of its own. When the drawn weeks' load is
enough of an estimate to matter (core `Load.estimated_matters`, the rule `review`, `load` and `compare` read), the load
mode's note adds the share (`73% of this load is estimated; a rating on Strava scores a session from your effort`). When
the engine seeded fitness and fatigue (ADR 0029), the same row labels the seed after that count, or alone ("your history
starts on 2026-10-20, so fitness and fatigue start at 50.0, the average of its first four weeks"), the start
`stride summary` names, while the seed still moves the numbers the view draws: under 90 days from the history's first
day to the board's first drawn day, to the load mode's first drawn week, and to the oldest day on the log's page, whose
caption carries the label after the page's position. The career page draws every month from the first, so its fitness
chart labels a seeded start for as long as the history has one ("fitness starts on 2026-10-20 at the average of the
history's first four weeks"), on a page whose fitness line holds the history's first month. A start from zero writes
nothing. The legend's row, right of the legend inside the chart card, names each sport family with load on a measured
day the range draws beside its own fitness and fatigue, fittest first, and then every other family as the earlier sports
("fitness / fatigue by sport: cycling 34.0 / 40.1, strength 13.3 / 9.0, rowing 8.0 / 3.6, earlier sports 0.1 / 0.0"):
the same 42-day and 7-day load averages as the fitness and fatigue tiles, walked over each family's load alone, on the
series' last day, the values `stride summary` reports in `family_fitness`, read from `monthly_family_fitness`. The parts
sum to the tiles, so the line keeps a large riding base from hiding a small running one and says how much of the fatigue
each sport holds. The earlier sports are written while either of their readings is above 0.0, and a split of one part,
as for an athlete of one sport, writes no line. Form has no split: a family's fitness less its fatigue is only its share
of the form tile (ADR 0030). A window too narrow for the whole line writes as many whole parts as fit beside the legend
and ends it with "...", so a number is never written without its sport. The pointer and the arrow cursor read projected
days too: → walks on past the last measured day into them, one day a press, and past the last drawn one turns the cursor
off; the table, which shows measured days only, holds the latest of them instead. The day card opens below the band the
key and the check line take, and over a projected day it says "projected", names its load by its source ("Planned load",
"Estimated load", "Recent daily avg", "rest" or "no estimate"), and carries no line of what was done.

The lead always carries the as-of day. The TSB zero rule carries no caption, which a line would cross; the legend's Form
item says what it means, `Form (above 0 = fresh)`, and its last item, `daily load`, names the faint bars under the plot
by a square in their own ink, so they never read as negative form.

## The day tab: week, log and year

One nav pill, `plan`, holds three day-by-day modes, picked by a segmented control that ends on the header's right edge
in every mode, the week's pips and count left of it on the plan, so a click never moves it: `week` (the plan view below,
the default), `log` (the data table in one card under its position caption, its rows filling the card down to its foot
by their own heights, its fitness, fatigue, form and load right-aligned so the digits line up, walked a day at a time by
the left and right arrows, the up and down arrows or a wheel notch; a day under one point of load reads `unscored` when
it held a session and `rest` when it held none, as `stride load` prints it) and `year` (the heat view). Each mode keeps
its own view id on the bus - 4 for week, 3 for log, 5 for year - so a directive for any of them lands on this tab in
that mode, and a capture is named for its mode (`plan.png`, `data-table.png`, `heat.png`). Clicking the pill from
another view opens `week`; clicking it from inside the tab keeps the mode on screen.

## The plan view

The week mode answers "what do I do today" and "how did the week go" without asking anyone. A card holds today's
prescription and its rationale, or, once the day has an outcome, that outcome. The ladder below lists the whole
Monday-to-Sunday week and the six days after today, each row with its type chip, its prescription and its status: `done`
(with the day of the linked activity when it differs), `skipped`, `rested` (a rest day past its date with under 1.0
load, the rule `stride week` applies), `open`, or `>>` for today. An activity of the week that no session claims lists
on its day after that day's session, with its name, time and load and the status `unplanned` (`stride week` names it
`unlinked`), or `not matched yet` when a session still open stands on its day, which `stride complete` pairs it with,
its type chip naming its sport in plain words (`strength`, `running`) in the faint ink a chip with no session type
wears; it colours no pip and is never today's card. Under the prescription a second line says what happened: the linked
activity's name, time and load (`load unscored` for a session analyze scored with no load model, never a load of 0), and
for a session with a structured target its result on the target's own signal: for a power target, the detected power
work reps with their share of the target watts; for a heart-rate, zone, pace or RPE target, the result `stride complete`
stated for it (stored on the session by `complete`, and refreshed by `stride analyze` or `stride sync`, which rescore a
session after `stride rate`); or the skip reason and the substitute the athlete did instead. A time reads the window's
one way everywhere it shows: whole minutes under an hour (`45 min`), then hours and two-digit minutes (`1 h 30`), and
the hours alone on the hour (`2 h`). The pip strip carries the week's done count ("2 of 7 done") and one pip per weekday
colored by that day's status, with a substitute day distinct from a plain skip; the bottom strip states this week's load
beside last week's, over the same calendar week the ladder lists. While an activity of the week is not yet scored it
says so and names `stride analyze` instead of a number. A session analyze scored with no load model (an unrated lift,
say) adds nothing the sum can measure, so the strip counts it beside the sum
(`12 load this week, 1 session unscored (last 55)`), and when no session of the week has a load it names no number
(`1 session this week, load unscored (last 55)`). While no activity is on record the strip is absent and the card names
the first run; the coach corner shows the newest bus directive: no line until a coach has written one, and "last request
unreadable" when the bus cannot be read. The strip, the table's day detail and the year's day line all say load, never
TSS: a session scores in TSS or session-RPE load by its model, and a day's or a week's total blends both. Steerable like
everything else: a directive with view 4 opens it. "Today" here, and the week it lists, is the athlete's civil day
resolved the way the CLI resolves it (config `timezone`, then `utc_offset_minutes`, then UTC), not the machine clock, so
the window and `stride week` name the same Monday wherever the machine is set.

The ladder carries the weather beside the plan (ADR 0023). Each row is the day, the type chip, the session's
prescription taking all the width there is, a weather block of fixed width, and the status at the right margin. From
today on, each day's first row carries its forecast in that block: an icon for the sky, the high and low on the first
line with the scale's letter once after them, and the chance of rain and the wind, smaller and fainter, on the second,
in the athlete's `units` (degrees Fahrenheit and mph under imperial, degrees Celsius and km/h under metric), for example
`12° / 9° C` over `20% rain · 15 km/h`. Today's card carries the same block at its right, with the fetch time under it
once the stored forecast is more than a day old. Rows are top-aligned to their first line. A day gone by has no block,
so its words run to the status column: a forecast for a day gone by is not what happened. A day the forecast does not
cover says why in words, in the block's place: `no forecast fetched yet`, `could not fetch the forecast` (a place is set
and no fetch has succeeded), `before the forecast starts`, `beyond the forecast`, `no forecast stored for this day`. A
reason that holds for every day alike is said once, in today's card's block, and the ladder's rows leave their blocks
empty: `no weather place set`, `forecast is for another place` (fetched for other coordinates or another timezone than
config names now), and, when the forecast view or the clock does not answer, as on a database no engine has migrated,
that it could not read the weather forecast, with the step that fetches it: U with Strava connected, else the coach, or
`stride setup` in a terminal. The focus row's `weather` names what today's block says while the plan view shows it. The
window shows no credit line for the data. The degree sign and the middle dot are text in the data face, like the digits
beside them. The window reads the forecast from the `weather_forecast` view alone and never fetches it: `stride sync`
and `stride weather` do. The icons are Lucide's (ISC licence, its notice shipped as `ISC-Lucide.txt` beside the fonts'
licences), one per group of WMO codes: clear (0) a sun, mainly clear and partly cloudy (1, 2) a sun behind a cloud,
overcast (3) a cloud, fog (45 to 48), drizzle (51 to 57), rain and its showers (61 to 67, 80 to 82), snow and its
showers (71 to 77, 85, 86) and thunderstorms (95 to 99), each its own cloud. Each ships as a white PNG under
`img/weather/`, which every launcher seeds into `~/.stride/img/weather/`, and is tinted as it draws: the sun and the
partly cloudy sky gold, drizzle and rain the map's water blue, a storm the alarm red, overcast the muted ink, fog the
faint ink and snow the brightest. A code outside the table draws no icon; its numbers still show.

The ladder is one card under today's, its rows, scroll hints and scrollbar inside it and the load strip as its footer
line, and it fills the window's height, from under today's card down to the `more below` line over the load strip. Its
rows wrap to different heights, so it scrolls in pixels: a wheel notch moves it `Theme.scroll_step`, and the up and down
keys move it to the next or the previous row's top, clamped at both ends. The rows its edges cut draw clipped to the
list, never over the card or the footer.

## The heat view

The year mode is a year of training at a glance: a contributions-style calendar, one cell per day, Monday-started weeks
as columns, cell intensity scaled to the biggest load day in the shown window. It shows the whole period, up to a year,
its first week drawn from its first day even when that falls mid-week, in two stacked bands: the first half of the weeks
on top, the rest under them, newest at the lower band's right end, each band with its own weekday names and month ticks,
the block centred in the panel's content width. The square cells are as large as both the width leaves for a band's
columns inside the panel's right margin and the height leaves for both bands, the gap between them, the hover card and
the key, up to a cap. Month ticks name the month in words (Jan, Feb, ...) once each, over the month's first Monday, and
the grid's first column too when it starts a month earlier and its name fits, with the year on a January and on the
upper band's first tick. The calendar is one card, and its last row carries a load key, from "less" (a rest day's
socket, sunk in the panel's ground) through each intensity the grid draws to "more", beside the gold ring's "event day".
Event days already ridden wear a gold ring (the grid is history; the plan view carries the coming one). Hovering a cell
reads the day back on a line of its own in the card under the grid - date, load, and the session note when there is one.
A directive with view 5 opens it.

## The weeks tab: zones and load

One nav pill, `weeks`, holds the two twelve-week charts, picked by a segmented control on the header's right edge:
`zones` (the easy, moderate and hard split, the default) and `load` (the fitness each week gained or lost, and its
load). Both chart the same Monday weeks in the same slots, with the scale's labels in a gutter at the plot's left, so no
label shares a slot with a bar. Under every bar the week's date leads the rows the mode reads it by (in zones its hours
and easy share, in load its load). Each mode keeps its own view id on the bus, 6 for zones and 7 for load, so a
directive for either lands on this tab in that mode, and a capture is named for its mode (`zones.png`, `ramp.png`).
Clicking the pill from another view opens `zones`; clicking it from inside the tab keeps the mode on screen.

One week is in focus across both modes: the bar under the pointer, else the one last clicked (clicking it again drops
it). One line reads that week the same way in either mode: the hours of every session in it, the easy share of its split
and the hours its sessions carried no heart rate to split (`1.3 h, easy 100%, 0.8 h no heart rate`, or
`1.4 h, no heart rate` for a week with none), its load beside the load that would hold fitness ("340 holds fitness"),
the part of it the engine estimated at the athlete's median for the sport when it holds any
(`46 load, 30 of it estimated`), and the fitness it gained. In zones it is the header line under the chips, the headline
with no week in focus; in load it ends on the chart card's key row, the parts that fit beside the key, and is empty with
no week in focus.

The current week, until the series covers all seven of its days, is marked in both modes: in zones its bar is faded and
its hours read "so far"; in load its bar is faded too and "so far" sits over its change on a gain, or over the bar's top
at the line on a loss.

### Zones mode

Twelve Monday weeks of the polarized split as share bars on a short plot, a third the height of the load mode's band (at
most `Zones.plot_max`): every week with polarized time stands the plot's full height, its whole being 100% of that
week's split, stacked easy at the base, then moderate, then hard. The split comes from the `activity_intensity` view,
which classifies a session by heart-rate zones for every sport (easy Z1-Z2, moderate Z3, hard Z4-Z5, under the sport's
own zones where it has them) and by power or pace only when its heart rate cannot carry the split: no stream, or one
covering under half the session (ADR 0025). It carries the same per-activity split `stride summary` computes, so the
window and the CLI share one definition of easy and hard. The bar counts only the sessions the view marks `polarized`: a
lifting session adds nothing. Each class wears its intensity's colour, easy a deep azure, moderate the grey of a neutral
midpoint and hard the alarm coral, and each segment the bar gradient, drawn through the chart module
(`src/viz/Chart.roc`). The gutter reads the scale `0`, `80` and `100 %`, the percent once, on the top. A dashed
reference marks 80% of the plot, named `80% easy` in the key: a short muted tick at each side of every bar, meeting its
edge, and a faint dash in the gaps between bars, never across a bar's body. The picture gives the verdict: an easy
segment that reaches the line holds 80/20, one that falls short breaks it.

Over the chart a headline counts the full weeks with polarized time that held 80/20 and reads the newest full week:
`6 of your 11 full weeks were at least 80% easy. Last week was 73%: more moderate time than usual.` Below 80%, it names
the class whose share grew most against its usual share over the other full weeks. A newest full week whose endurance
sessions carried no heart rate says so and what splits them:
`Last week's 1.4 h had no heart rate, so none of it splits into easy, moderate or hard - a heart-rate strap on your sessions fills it.`
When heart rate classified the split under zones built from one number no test measured (core `ZoneSource`: an age
formula, or one heart rate given at setup), read sport by sport as analyze split them, each sport's own keys where set,
the headline adds that the easy/moderate boundary is an estimate and what the zones came from:
`The easy/moderate boundary is estimated: your zones come from an age formula, not a test.`, or, when some sports' zones
were set otherwise, `... is estimated for running and swimming: their zones come from ...`. The window reads those
inputs off the views `stride summary` reads them from: `hr_zone_overrides` for each sport's own keys, `hr_zone_tests`
for the tested threshold heart rates, `hr_split_sessions` for the sports heart rate split, and the age on
`hr_zone_config`. While a week is in focus, that week's header line stands in the headline's place.

Under the bars three rows, each named in the gutter: `week`, the date; `hours`, the moving time of every session in the
week to the tenth, with heart rate or without, lifting included, the time `stride review` counts, the running week's
`3.5 so far` (or, where its slot has no room, `so far` over its bar); and `easy`, the week's easy share, floored as the
CLI floors it, gold under 80% and muted for the running week. A week with no polarized time keeps an empty stub, its
hours (`0.0` for a week with no session) and `-`, or `no HR` when heart-rate zones are set and its endurance sessions
carried no heart-rate stream to split; its hours still count. When no week holds any, heart-rate zones are set, and
sessions in them carry an average heart rate and no heart-rate stream, which no time-in-zone split can be made of, the
chart's line says so: `these sessions have an average heart rate, not a second-by-second one, so no split`; when they
carry no heart rate at all, it gives their hours and the strap that splits them; a new athlete's line ends with what
fills it.

A session split by power or pace against a threshold that heart rate judged none of the bests behind, which no marked
test or told effort sets, holds no class (the view's `unjudged`, ADR 0025's update of 2026-12-26): that threshold may be
the easy output it was derived from, so how hard the session was is not known. The bars and shares cover the rest of the
week. A week whose share leaves such time out reads its share marked `*` (`90%*`), a week holding nothing else reads
`?`, and the note row says what the two marks mean (`? not known, * partly`). The headline gives the hours left out and
what settles which weeks, in words that need no term, naming the sports of those sessions:
`How hard 3.0 h of these weeks were is not known: stride knows of no hard rowing effort to compare them with. Telling it one recent best effort settles the last two months; a heart-rate strap on one hard session settles the two months after it.`
Older weeks stay not known. When that sentence would leave the plot under `Zones.plot_least`, the headline shortens the
hours to one clause, then leaves them to the tiles; the estimate after it stays. The newest week's tile and the
twelve-week share add the hours not known, and the week in focus names them. When no week holds any other split, the
card's line gives the hours and what settles them.

The key names the three classes and, with heart-rate zones set, the zones each spans: `easy, zones 1-2`,
`moderate, zone 3`, `hard, zones 4-5`, then the dashed line's `80% easy`. The row under it says which zones classified
the split, `HR zones for every sport`, naming the sports whose own `hr_z<n>_max_<sport>` keys make their zones differ
(`ride zones differ`). With zones set and no session in the twelve weeks split by heart rate, every bar is power and
pace: the row says `no heart rate in these 12 weeks - easy/moderate/hard from power and pace` and the key names the
classes alone. With no zones set it says `no heart-rate zones set - easy/moderate/hard from power and pace`, the key
names the classes alone, and the bars hold only sessions with power or pace; the `hr_zone_config` view is the one place
that decides whether zones are set. While any week holds strength, yoga or pilates, which the hours row counts and the
split leaves out, the row adds `hours include strength and mobility, which the split leaves out`, and the week in focus
gives those hours.

The key, the row under it, the scale, the bars and the three rows sit in one card under the headline, which stands bare
over it; with no week to chart, the line saying what fills it sits in that card. Under the card three tiles: the newest
week's hours by class (`this week so far` while it runs), the twelve weeks' easy share with the running week's time in
it, gold when it is short of 80/20, and why 80/20. A directive with view 6 opens it.

![The zones view](img/zones.png)

### Load mode

How fast fitness is moving, also one chart on one scale: each bar is the CTL that week gained, its end-of-week CTL (now,
for the running week) less the CTL it started from, drawn from a zero line named "holds fitness" in the gutter. A gain
grows up and a loss grows down, every bar on one scale in CTL points, so two weeks that moved fitness alike stand alike
whatever their load or how many days they have had. A bar wears the verdict's colour, drawn through the chart module:
the muted ink for a week that held or lost fitness, the fitness azure for one that gained, and gold for a fast build: a
week whose four weeks gained more than 7 CTL a week on average (`weekly_ramp`'s `ramp_4wk`, read by `Load.fast_build`,
ADR 0031), whatever its own change, so a single spike week is not one and the fourth week of a build is. A week whose
four weeks begin before the history is not judged. The key names the band, and a judged week's line gives its average
("+8.1 a week over 4 weeks, a fast build"). Every bar is on the bar gradient. The change is written bare at the bar's
end, over a gain and under a loss, in the ink at the value size. The row under each date is the week's load, named
`load` in the gutter beside it and never a measured-looking 0: `unscored` for a week whose sessions scored no load and
`rest` for one that held none, the week's line reading `load unscored` and `a rest week`; a week before the athlete's
history that held no session has its date alone, since nothing was measured. The chart, its key, its note, the week in
focus, its scale and both rows sit in one card, and two tiles above it read where fitness stands and how fast it is
moving, the second captioned with the span the change covers ("fitness since Monday 11-23" for the running week,
"fitness in the week of 11-16" for a finished one), since `stride summary`'s ramp counts a rolling seven days instead; a
view narrower than Full (`Theme.width`) keeps the first tile.

The scale runs from the lowest change of any week shown to the highest, rounded outward to whole points and always
holding zero, so gains alone put the line at the plot's foot and losses alone at its head; a span under four points
grows on the side of the larger change, so a flat history does not stretch a tenth of a point across the plot. The ends
then widen out to the smallest of 1, 2 and 5 times a power of ten that cuts the scale into at most four steps, so the
ticks above zero and below it stand one step apart. The gutter labels every step but zero in CTL points, the unit once,
on the top one (`-2`, `+2`, `+4`, `+6 fitness`), a faint grid rule at each, and the line's 0. The running week is faded,
still filling in, with "so far" over it. The weeks come from the `weekly_ramp` view - the one definition of weekly ramp;
a week's start is its end-of-week CTL less its ramp, except a week that begins on or before the first day of history,
which started where the engine started `daily_load`: from `load_start`'s seed when the history opened with training
under way, else from zero (ADR 0029). The first week of history counts its CTL less that start as its change, so a
history that opens mid-training does not read as a ramp. A week before the athlete's history, with no load and no CTL
yet, draws no bar and no change. A directive with view 7 opens it.

![The ramp view](img/ramp.png)

## The strength view

Strength's own tab, the `lifts` pill (view 9, captured as `lifts.png`), is a page about one lift at a time: the list of
lifts at the left, a stage in the middle, the open lift's numbers at the right, and under them two charts of all
lifting. Every card sits on one grid: content runs from x 36 to the window's width less 40, the cards are 16 apart with
16 inside, every card in a column shares its left and right edges with the card above or under it, and the gaps are 4
inside a block, 8 between blocks and 16 between cards. Text is 18 points for the lift's name (16 below Full), 15 for the
lead, 13 for list names and the stage's words, 13 for the footer, 12 for the numbers card's facts and 11 for every other
text. Nothing on the page is cut with three dots: a long line wraps at a word, a date stays whole, and a value too wide
beside its label goes to the next line, right-aligned.

`LiftPage` places the cards and `LiftFacts.page` sizes them. On a Full window the list (22% of the content, 240 to 320
wide), the stage and the numbers (25%, 280 to 360) stand side by side over a row 120 tall whatever the window's height,
in which the sessions chart spans the list's and the stage's columns and the monthly chart stands under the numbers; a
taller window gives its height to the cards, so to the body. Below Full the list is a column at the left (30% of the
content, 200 to 260 wide on a Half window and 124 to 160 on a Narrow one) and the stage stands over the numbers in the
column at its right. On a Half window the numbers card is as tall as its content needs, at least 150, and the stage
takes the rest, keeping a 120-point picture over its band; the charts' row stands under the columns, split at the same
x, while the cards keep the stage's least (that picture and its band, or 190 for a lift with no movement) over the
numbers card's 150, so the charts give way before the body does. On a Narrow window, as beside the coach panel at its
narrowest, the numbers card is 150 tall and there is no charts' row. The lead,
`lifts - what you lifted and how each lift moved` (`lifts - your strength sessions and their sets` before a lift is
logged), is 15 points at every width and wraps at a word, the cards moving down by its extra lines.

The list (`LiftList`) holds every lift ever logged, weighted or not: first the last session's lifts, in the order it
logged them, under a heading naming the session's day (`last session, Fri 25 Dec`, wrapping after its comma), its name,
the newer sessions with no sets logged and, for a session with none, why; then, under `other lifts, most recent first`,
the rest by their newest day, a tie going to the lift logged on more days, then to the name. A row is 41 tall: the
lift's name in the prose face and under it its sets the last time as their sources wrote them (`3x10 @ 18 kg`, a set
done per side as `3x8/side`), in the athlete's units, the ones `stride strength` prints with; each wraps, and each extra
line adds its pitch. On a card whose inside is at least 200 wide a lift with two weights or more ends its row in a
sparkline of its heaviest weight each day, ending 18 short of the inside's edge, and its direction mark at the edge: the
trend's direction where the lift has one (up rising, down falling, level flat or unclear), else its heaviest weights',
first against latest (a move of more than 2% either way). The open lift's row is lit 8 into the card's padding on each
side, the row under the pointer lifted. The rows scroll, a wheel notch a row; the hidden ones are counted at the
inside's top edge (`3 more above`) and 8 under the last row shown (`25 more below`), the room under it plain card,
beside a scrollbar 3 wide, 6 in from the card's edge, spanning the inside's height; a heading never ends the visible
part, so one whose next row does not fit goes below with it and is counted there. A slash opens a field over the rows,
`find a lift:`, and the letters typed into it keep the lifts whose names hold them, the map's list's matching
(`MapList.matches`): a name that starts with them first, then one with a word that does, then one that holds them; a
field that keeps none says so and counts the lifts logged.

A click on a row opens its lift; down or N opens the next lift in the list and up the one before it; while the field is
open a letter opens the best match, up and down step among the matches, backspace takes a letter back, ENTER closes the
field on the lift it opened and ESC closes it on the lift open before the slash, and the field takes every key, as a
settings field does, so ESC never quits (`UpdateLifts`). A lift opened by a key or a directive scrolls its row into
view. The open lift is kept by its name, so a reload keeps it, and with no lift named the list's first is open. A key
works whether or not the footer names it.

The page has two modes, picked by a segmented control at the right of the title row, `yours | suggested`, which stands
on the lead's line where both fit and on the line under it where they do not, the cards moving down with it. `yours` is
the athlete's own lifts, as above; `suggested` is the coach's picks for the athlete's last ask, stored by
`stride viz picks` in the bus's `viz_ask` and `viz_picks` tables (`LiftPicks`). It is one page: one state
(`StateLifts`), one layout (`LiftFacts.page`, a gate holding that no other module lays the page out), and one drawing
path for the body, the chips, the numbers card and the charts; only the list's rows and the lines named here differ. The
window always opens on `yours`. The lead reads `lifts - the coach's picks for what you asked`, or
`lifts - exercises the coach picks for you` before any ask, `lifts - every exercise in the library, by name` with no
coach set up. The list's heading, 11 and muted, names the day and the ask
(`the coach's picks, 30 Dec - you asked: "something for my legs"`), the day alone where the list is a Narrow column;
under it, when the coach left something out, `left out: <what>, because <why>` in the coach's words, 11 and faint,
wrapping, never dropped, since it says what hurts or what is missing. Then a row per pick in the coach's order: the
exercise's name, the athlete's own name for a lift they log (read by the rule the engine reads a logged name with,
`ExerciseWords.catalogue_id`), and under it `last logged 25 Dec` or `not logged yet`. The numbers card names the open
pick, then right under it `coach: <reason>`, wrapping and never cut, and what it needs (`needs: a barbell`,
`needs: no equipment`, or `needs: not known from its name`); a pick the athlete logs then shows that lift's numbers as
`yours` does, and one never logged says `not logged yet`, how to log it by the library's exact name, and the muscles it
works. No line under a pick names a weight, a set or a rep. Before any ask one card spans the top row with one line, the
coach's way with a coach (`no picks yet - ask the coach in your own words, ...`) and without one the find field's and
the terminal's
(`... press / to look through every exercise in the library by name, or in a terminal: stride exercises pull`); an ask
the coach answered with no pick shows the heading and the left-out line alone in that card.

In `suggested`, a click on a row or up and down open a pick; a slash opens the field over the whole library,
`find an exercise:` (`find:` on a Narrow window), whose letters keep every exercise whose name holds them and open the
best, which the numbers card marks `from the library, not a pick`; the picks list stays the coach's. A set of picks
unlike the last one the window read, which every bus poll reads, opens `suggested` on its first pick, whatever view is
open, and leaves the keyboard where it is, so an ask typed in the coach panel keeps it there; the set the window reads
first is where it starts, so a window opened after an ask shows `yours`. A directive's `exercise` opens that exercise in
`suggested`, a pick or not. Both wait while a field takes the athlete's typing (a settings value, the map's list, the
lifts find field) or a recording runs, and land on the first poll after (`UpdateLifts.steer_held`), so a steer never
turns typing into the window's keys. The movement of a pick comes from the library by its id, logged or not; an id the
window's library lacks says so on the stage.

The stage (`LiftStage`) is the open lift's movement on a 3D body while one is drawn for it (the lift demo, below). A
lift with no movement keeps the stage for words saying why (`no 3D movement matches this lift for certain`,
`no movement to show for this lift yet`, or the library's own reason) and, 16 under them, its history charted large
under `heaviest weight each day, kg`: from zero to a round step past its heaviest, the ticks right-aligned 28 past the
inside's edge and the plot from 34 past it to the inside's right, the months it spans named under it, or past two years
of span each year (its first and last days for a span under a month), the line straight from day to day in lifting's
colour with a dot on each day while they are few and the newest stated over its point in the bright ink. A lift logged
without a weight charts its most reps in a set each day (one side's for a set done per side), or its longest hold, and a
lift logged on one day is its one dot, with a line under the title saying the line starts with the second. While no lift
has its sets logged the stage gives its place to the numbers card (below).

The numbers (`LiftFacts`) name the open lift and state a fact a row, its label at the left in the faint ink and its
value at the right: `last time, 25 Dec` with its sets; `heaviest weight` with its first and latest heaviest weights and
the change between them (`8 to 18 kg, up 10 kg`, the unit once and a whole change without its `.0`, up in teal, down in
the loss pink, `about the same` within 2%) and, under it, `since 14 Aug, on 11 days`, the first weighted day and the
days that carry a weight, and where a day between the ends was heavier than both, that peak after them
(`heaviest 25 kg on 3 Nov`, on a line of its own where both do not fit), since the range names only the ends;
`one-rep max, est.`, the estimate of the newest day that gives one, by Epley on one side's reps for a set done per side,
with a `~` before one made from 11 or 12 reps (ADR 0018); `last 12 weeks`, that estimate's trend over the twelve weeks
to today by the rule `stride strength` reads (core.StrengthTrend), as where its line starts and ends and how it reads
(`17 to 24 kg, rising`), or `no clear change`; a note, `the most you could lift once, from your sets`, and
`~ means from 11 or 12 reps` only when a value carries one; and `next planned`: the first open strength session from
today whose detail holds the lift's name's words whole, case aside, and not inside a longer logged name (so
`Goblet Squat 3x10` names Goblet Squat and not Squat, and `Squats 5x5` names Squat), as `Tue 29 Dec mentions it`, since
an unlogged lift of the same words mentions it too; else the first open strength session, `Tue 29 Dec, a lifting day`,
which may hold the lift under other words and claims no more; else `no lifting day planned`. Any day in an earlier year
than today, or a year or more ahead, carries its year (`since 31 Dec 2025`). Every number a lift cannot have stands as
its reason in plain words (ADR 0009, ADR 0026): `18 kg, one day so far` for a lift logged once, with no line under it; a
lift logged without a weight states `most reps in a set` (`12 to 15`) or `longest hold` (`30 s to 45 s`) in the weight's
place, over the days that carry them (a peak between the ends as `most 18 reps on 3 Nov` or `longest 60 s on 3 Nov`),
and `none: no weight logged` for its one-rep max and its trend; `none: every set over 12 reps`, `none: holds only`, and
for sets stored before stride kept whether a set was done per side `none yet: press U to update, then R` (the window's
sync reads the sets again), or with no Strava connection `none yet: ask the coach to read your sets again, then press R`
beside a coach agent and `none yet - in a terminal: stride analyze, then press R` without one, for the estimate; and for
the trend `no trend yet: 1 day in 12 weeks, needs 4 over 8 weeks`, the same over a span too short, `too few in one half`
for an uneven spread, `no trend: last estimate 3 Oct, over 4 weeks ago`, and `no trend: no one-rep max to read`. While
the movement shows, the card also carries `shown: Dumbbell Goblet Squat` under the name when the exercise drawn has
another name (beside the coach panel it has no room for it), the lift's heaviest weight each day as a strip 22 tall with
its top tick and its zero (shrunk to 12 before anything drops), and `muscles it works, most first`, in two columns where
the card holds both (one otherwise), filled down the first, each a row of its name and a bar 36 long at most, from the
strip's left edge in the first column and 132 further in the second, square at its baseline and rounded at its value
end, scaled to the muscle that works most, in the body's muscle colour, all faint while a mistake is shown; a click on a
muscle's row shows that muscle alone. A card too short for all of it drops from the end, the muscles first, whole rows
from the end, the most working kept, while their heading and a row still fit, then the strip, then facts from the
bottom, and ends in `2 more below - make the window taller`, a block gap under the last block kept and wrapping where
the words do not fit on a line. While no lift has its sets logged one card spans the stage's and the numbers' columns
and says once, at 13 points, what stands there and what fills it: a set line such as `3 x 10 • 18 kg` pasted under the
lift's name in a session's description on Strava, then U to sync, since a description reaches stride only by a sync;
`press U` and the set line never break across lines.

Under the cards, `lifting sessions each week` charts twelve Monday-started weeks of strength sessions as stacks split
into sessions with sets logged and without, the current week faded, under a heading whose key puts a swatch in each
part's colour before its name (`sets logged`, `no sets logged`), naming only the parts some week holds, beside the
heading or under it where the card is narrow, on a count axis from zero: a tick right-aligned before the bars and a
faint rule at every round count (steps of 1, 2 or 5 sessions, at most five ticks), and the axis's ends named under the
bars (`12 weeks ago`, `this week so far`; the running week alone where both do not fit). Beside it,
`monthly weight moved - volume, not strength` runs its card's width, one equal slot per calendar month, newest on the
right, as many months (up to twelve) as leave each slot room for its texts; a month with no strength session keeps its
slot. Under each slot the axis names the month (`Sep`, the month in progress `Dec` too, held inside the card's edge),
and each plotted month states its total over its point (`1.2 t`, the month in progress `9.3 t so far`), on a scale from
zero; the slots keep 12 points between their texts. The total rises and falls with how many sessions had their sets
logged, so a finished month with at least half its sessions logged is whole: whole months wear a dot and join with a
smoothed line, and a month under half logged, like the month in progress, wears a hollow ring joined dashed in the
neutral grey. Whenever a month shown is under half logged, a row under the names says how many of each month's sessions
had their sets logged (`5 of 9 logged`) and the card's last row is the key: the ring alone, `under half, or so far`, and
on a card whose inside is at least 266 wide the dot's `half or more logged` before it on the same row; the plot gives
them the room. A month with no sets logged has no total, so it has no point and breaks the line, never a zero. The chart
draws from the second finished month: before it, the chart's place says
`no month finished yet; the chart starts once two have` (or `one month finished so far; ...`), and under the words a
line each names the last complete month and the month in progress "so far", each with its coverage
(`Dec 1.8 t so far, 1 of 1 logged`). With no month logged it says `no sets logged in any month yet, so no total`, never
a bare axis. The strength family is Sports' own, so Workout and WeightTraining read as one, and the career view leaves
the monthly totals to this tab.

The footer's hints stand 14 points apart from the content's left edge and end inside its right edge: with the body,
`drag turn`, `SPACE pause`, `, slower`, `1 2 3 watch for`, `W wrong/right`, `B body`, `up/down a lift`, the coach
panel's ``Ctrl+` coach``, `R reload`, `S screenshot` and `ESC quit`; without it, `click or up/down a lift`, `/ find`,
`TAB career` and the window's keys. Where they do not fit, they drop in every footer's order (design rule 10): the
window's first, then the TAB hint, then the tab's own, the coach panel's last.

Every chart on the tab draws through the chart module in lifting's one olive (the sessions without sets in the neutral
grey), and the direction marks teal up, coral down and muted level. With no strength session on record the tab is one
line, in one card, saying what fills it, and none of the charts above. The state the window publishes names the open
lift (`focus.lift` in `stride viz --json`), and a directive's `lift` opens one by its name as logged, case aside,
switching to the tab when it names no view; a name no logged lift has is refused by name, with up to three logged names
that hold it (core.Bus.lift_named).

## The lift demo

A lift's movement on a 3D body, drawn by the window itself (issue #1204), from the demo library in `assets/demo`
(docs/packaging.md). While the open lift has a movement, the lifts page's stage is the movement's (`DemoStage`): the
picture in a rectangle of its own, the stage card's width inside its rounded corners, from its top edge down to the band
at the card's foot (328 by 230 on the default window), so however far the body is zoomed it stays inside the card's
shape, with no word, number or chip inside it. The body is drawn into a picture of its own on a clear ground, so the
card's rounded corners show round it, and the camera fits the points the movement reaches with a twelfth to spare, so
the body never meets the edge. On a stage whose inside is at least 320 wide the band is three rows 22 tall, 4 apart:
`watch for` at the left with the clock's chips right-aligned beside it, the wrong and right switch while a mistake is
shown, pause (Lucide's pause while the movement plays and its play while it does not), speed and the body, a switch
between the woman and the man that the window remembers between launches (`viz_state`); then two rows of the mistakes'
chips, each its number and its words, flowing from the inside's edge, the shown one filled. Both rows are kept whatever
the lift, so the body does not jump, and every exercise in the catalogue fits them (GateLifts). On a narrower stage, as
beside the coach panel, the band is bottom-anchored: `watch for` with a chip of each mistake's number, a line naming the
mistake shown or under the pointer (the first when neither), and the clock's chips standing on the card's foot,
wrapping; a lift with no mistakes keeps only the rows its clock takes. The camera fits into the picture the points the
movement reaches over every frame of every form on either body (a sample of the skin, the box round what it holds or
rides, and the edge of each floor shadow) with the machine it stands in, by its tighter side, so a barbell lift is as
large as a goblet squat and a lying lift fills the width; the fit holds across the camera's sway, so the frame stays
still. A shown mistake eases the camera to its own guide view, which a still window shows settled; while it shows, wrong
or right, the body is drawn plain, a faint clay figure, its marked region whole in coral for the wrong form and in white
for the right one, so W changes only the mark's colour, and the muscles' relief returns when the mistake is cleared.

The light is worked out per skin point (`DemoPose.light`): a key above the clip's own view and to its left that wraps a
third of a right angle past a surface's terminator and falls off squared, a weaker fill from the right, the sky, and a
rim from behind the body as the camera sees it, which brightens each surface as it turns from the camera, so the outline
stands off the card; the rim follows the camera, at half while a mistake is shown, and the mark keeps most of its colour
in shade, so it stays the brightest. The body stands on soft shadows at the clip's soft spots on the floor, in the
window's own ground colour, darkest in the middle and gone at their outer ring. Equipment answers the light by its
material (`DemoPose.material_of`): bare metal mirrors the room with a sharp highlight, a machine's painted frame has a
broader one, padding a low sheen and a free weight's rubber none, and every face keeps a share of the light, so no piece
sinks into the card. While the movement plays with no mistake shown the camera sways slowly about the upright, little
enough that a back's angle and a squat's depth read the same through it, and eased in; it holds while paused, ends where
it stands when the athlete turns or zooms the body and waits a minute before it starts again, and a still window's
frames move no time, so a capture never sways (`DemoView.sway_step`).

The muscles and the lift's strip stand in the numbers card (`LiftFacts`). The picture is drawn at the display's own
pixels, up to twice across and down, laid into the stage smoothed, so its edges are smoothed whether or not the graphics
driver grants the window's 4x antialiasing, which reaches only the window itself. Every chip has a key, named in the
footer: 1, 2 and 3 show a mistake (again, the muscles), W turns its form between wrong and right, SPACE pauses, the
comma slows the clip to half and a quarter, B swaps the body; a drag over the body turns it and the wheel zooms; a chip
click does what its key does. A lift the name table joins to no exercise keeps the stage for its chart and says so, and
a library the window cannot read says why for every lift. `UpdateDemo` steps it and asks main.roc for the catalogue and
the clip, each read on a task. The window reads the library in place from the folder a package's launcher names with
`--demo=`, or from `assets/demo/data` under the launch directory in a checkout; `--check-demo` reads the catalogue, one
clip, its equipment and its skin without drawing, says what it read and ends, which packaging runs on each package. The
movement plays at 30 frames a second, at the window's full rate only while the body turns, zooms or eases to a mistake's
view. It rests a minute after the last sign of life on the page, a key, a click, the pointer over the stage or a
directive the window applied, focused or not, and the pause chip says so; minimised or on another tab it stops at once.
Only frames at the asked rate, each after another, decide the lighter body, and none while a recording paces the window.
A still window (`STRIDE_VIZ_STILL`) holds the first pose and waits for it before a capture. The modules:

- `DemoData` reads a body, a clip and a piece of equipment from their bytes. Every way a file can be missing, short or
  wrong is a stated reason (`DemoData.say`), never a crash. A joint's pivot and whether it carries its points in its own
  axes are read from the body's weights, so no body's numbers are written into the code. It reads the machine too: rigid
  parts that move as they are, simple shapes between two ends, a water surface, and the soft spots on the floor. A part
  it does not draw is named in the clip's `left_out`, never dropped in silence. It also reads the library's written form
  (`DemoPack`): poses as sixteen-bit quaternions and translations, equipment in sixteen and eight bits.
- `DemoPose` blends the pose at a place on the path (the arms and hands turn around their joints, so a limb keeps its
  thickness), moves the skin on the processor (dual quaternions for the arms, matrices for the rest), and folds the
  light, the muscle colour and a mistake's mark into one tint per skin point. The muscle colour is the catalogue's share
  and enters no number (ADR 0026).
- `DemoView` frames the clip's view in the stage the page passes, turns and zooms it with the pointer, sways it while
  the movement plays, eases to a mistake's own view, and walks the clip's frames at the speed asked.
- `DemoDraw` loads a demo on a task and draws it in a picture of its own. At most thirty poses a second: at the window's
  full rate a pose is worked out over two frames, the skin on one and the light and vertices on the next, and at the 30
  a second a playing movement asks, one a frame. Every colour it draws, the figure's tint and light, the floor and the
  equipment included, is the caller's, in `DemoDraw.Look`. It draws the whole body while the window holds its rate and
  the one-centimetre body once two seconds of frames at the asked rate have come slower than 24 a second, keeping it
  until the demo is opened again, so it never switches back and forth.
- `DemoLod` makes a lighter body for a slower machine: skin points gathered in cubes, a cube's drawn vertices kept apart
  by their place in the picture, so the geometry never opens at an edge and no triangle samples across the picture's
  islands.
- `DemoCatalog` reads the catalogue, so any of its exercises opens by id or name, logged or not; `DemoNames`, in core,
  is stride's own table from a logged lift's name to the exercise surely the same, with spelling folded, and
  `ExerciseWords.catalogue_id` finds the rest by the exercise's own words in any order and by the weight a name leaves
  out; a lift none of them finds shows no demo.

UpdateDemo passes DemoDraw a `DemoView.Ask` each frame: the stage's rectangle, the mistake shown and its form (wrong or
right), the muscles coloured (all, one, or none), whether it plays, and the speed. `GateDemo` holds the modules to a
nine-point body built in code, byte by byte, with every refusal tried.

## The career view

The `career` pill (view 8, captured as `career.png`) tells the whole story, one month at a time since the first session,
one page per sport. Four tiles count the sport on screen: moving time, distance, sessions and the months it was trained.
Under them one card holds the three panels, which label the sport's peak and latest fitness and its threshold's best on
the lines themselves, and at the foot a card of its own holds the strip, which splits every session by sport, widest
first, each sport in its own colour: cycling volt, running periwinkle, rowing green, swimming ultramarine, walking and
hiking pale sage, strength olive, yoga and pilates mauve, and any other sport the neutral grey. Under the strip a legend
lists every segment in the strip's order: a swatch in the sport's colour, the sport's name, and right-aligned its
session count and its share of every session to a tenth of a percent, so the thinnest segment reads as a sport and a
number (`elliptical 2 0.4%`) rather than a sliver to hunt for. The list runs down its columns and takes as many as the
width allows: five on a Full view, two on a Half one and one on a Narrow one, more where a long list would run past five
rows and a column fits, fewer where its widest entry does not fit, and the card grows a row at a time to hold it. On a
window shorter than the smallest, where a row per sport would leave the panels too short to label their axes, the legend
flows instead: each entry its swatch, name and count, side by side and wrapping to the width, in at most two rows; where
every sport would need more, the smallest fold into one `other` segment, on the strip as in its legend. Hovering a
segment shows its sport, sessions and share above the strip.

Three panels share one month axis, a hairline of the grid's ink where one year meets the next and the years named under
the last. The first is the sport's fitness at the close of each month: the same 42-day load average as the form board's
fitness, computed from that sport's sessions alone, whatever scored them (power, pace, heart rate or an effort rating),
so every sport with a session has a full line, on its own axis from zero, with its peak marked in gold and the latest
month named; a sport whose sessions carry no scored load (lifts unrated, runs with no heart rate) says so in the panel
and in no chip, never a peak and a now of 0. A month still running reads today's value. The second is the sport's
threshold on its own axis in the threshold's unit, watts or pace, a watts axis marked at round steps of 10, 20, 25 or 50
W by its range, or 100, 200, 250 or 500 W when the range is wider, a pace axis drawn in pace itself, the fastest at the
top, marked at round paces one step apart, as many as the panel's height holds (the steps and the height rule every pace
axis in the window takes). On a panel of its usual height that is three marks fitted to the months, starting on the
step's half when that is a multiple of five seconds (`2:15`, `2:45`, `3:15` by half minutes), the best a twentieth of
the axis below its top mark and the slowest no more than a twentieth past its bottom one; on a taller panel the marks
fall on the step's multiples with the fastest and slowest months clear of its end marks. The unit is in the panel's
title (`threshold pace /500m - rowing`). The threshold is a step line, since a threshold holds until a hard effort moves
it, with a dot in the highlight's ice at each new best, where the threshold changed, the highest named on its dot, its
label over or under the dot or, where the line drops a month after it, at its height just past the drop; and a dot in
the sport's colour at each month it resumes in after months with none. A month holding a marked test carries an ice dot
too, named for the test, and in the best's month the best's label names it (`best 247 W, ftp20 test`); a month with no
measured neighbour is a short level tick. Where months go unmeasured the value is carried as a faded dash, across a gap
between measured months and past the last measured one to the axis's end; a threshold not measured since an earlier
month names that month on the carry (`151 W, last measured Mar 2026`) and its title row says what would measure it again
(`no hard 20-minute row since Mar 2026 - row 20 minutes hard to update it`, unbroken for a pace, and for a swim the hard
400 m and faster 200 m its critical swim speed is read from). A threshold measured in fewer than two months is one line
of text instead, `measured once: 77 W in May 2025` or `not set -` followed by the engine's reason the sport has no
threshold today and what sets one (the `ftp_reason` and `ftp_next`, or `threshold_reason` and `threshold_next`, of the
page's `stride power-curve 60` or `stride pace-curve 60` answer), or `not measured yet` with what would measure one when
the engine gave no reason; a sport with no threshold at all, strength, walking, hiking or yoga, says so and suggests no
test, and strength's monthly tonnage is the lifts tab's. The third is the sport's moving hours each month as bars, on a
scale from zero marked at round steps of hours (1, 2, 5, 10, 20 and so on, at most three above zero, the busiest month
under the top), each mark carrying its unit (`0 h`, `10 h`, `20 h`, `30 h`) since the column holds the fitness axis's
numbers too, the month in progress fainter. Each panel names its quantity and the sport, as `fitness - cycling`. `F`
steps through every sport the athlete has sessions in. The sports with a threshold come first, the most months of it
first, and a sport that holds both a power and a pace threshold gets one page for each, with a segment per kind beside
the title. Then come the work pages below, the most told sessions first, then the running family's race times, and then
the sports with sessions and no threshold, the most sessions first, so an athlete with no threshold opens the view on
how much of her sessions was work. The cards and the heading name the sport in plain words; a name too long for a card
leaves the card's caption to the heading.

**How much of each session was work.** Every sport and place whose sessions `stride analyze` read as working and resting
with their share told gets a page of its own (`src/viz/CareerWork.roc`): a sport type and where it was recorded,
outdoors, indoors on a treadmill or a trainer, or on the water, the place core `Sports.place_sql` states for doctor's
work-share marker, so a hike stands apart from the walks and an indoor ride from the rides outside. Its first panel is
each session's share of work as a dot in the sport's colour at its day on the month axis, on an axis marked `0 %`,
`50 %` and `100 %` (`share of each session running`, with the place after it where it says more, as
`share of each session pedalling - indoor cycling`); its second each session's longest continuous working stretch, on an
axis from zero in round minutes, at most two steps (`longest continuous running`, `0:00`, `20:00`, `40:00`); its third
the family's hours per month, as on every page. A beginner's run/walks that grow from a third running and a minute's
longest run to three quarters and half an hour read as two clouds of dots rising left to right. A session of the sport
and place whose share is not told, or that was not read, draws no dot: the share panel's title row counts them and gives
the engine's reason for the most of them,
`3 of 38 sessions have no share - swimming or resting: can't tell - the recording's points are too far apart to read`,
or the longest panel's title row where the share panel's leaves too little room, cut with three dots to the plot's edge,
so no session reads as a measured 0 %. The family's segment beside the title reads `work share`, or the sport and place
where the family has more than one work page (`walking`, `hiking`), a sport type other than the family's head in its own
words where two would read alike (`running`, `trail run`, `virtual run`), which the share panel's title names too; and
its page without a threshold, which draws its fitness, reads `fitness`. The words are the engine's (core `WorkShare` and
`Sports.place_name`), so the page, `stride activity` and doctor name a session's work alike.

**Race times.** The running family gets a page of its own (`src/viz/CareerRaces.roc`) wherever a road run (sport type
`Run`, outdoors, the population `stride pace-curve N Run` reads) holds a row of the `activity_race_bests` view (ADR
0004). It lists, for each distance the athlete's units show (core `Races.shown`: the kilometre to a metric athlete and
the mile to an imperial one, beside 5 km, 10 km, the half marathon and the marathon), the fastest time of the whole
history, its pace in the athlete's unit, the day of the run it lies in and that run's distance. A distance without a
time says why in the time column, in core `Races.untimed_words`: `not scored yet`, `no distance stream`,
`run, not timed`, `4.88 km recorded, just short`, or `not run yet`. The table needs no month axis, so a history of one
month shows it. On a narrow view the columns leave in this order: the run's distance, the date, then the pace, so a
distance and its time always stay. A note under the table, when it fits whole, says each time is the fastest stretch of
its run and that a hard one, a quarter of it above zone 3, or a race the athlete marked predicts their times at the
distances near it, which the coach reads for them. Its segment reads `races`, between `work share` and `fitness`.

![The career view](img/career.png)

## The health view

The `health` pill (view 14, captured as `health.png`), the tab before settings, says what the engine knows about the
athlete's data, why a number is missing and what easy training is building. Every word and number on it is
`stride doctor --json`'s own, read from the payload's `areas` and `markers`, so the window holds no second copy of
doctor's rules. Doctor's text reaches the screen with a command's backticks dropped.

The window runs doctor through its `stride` grant in a task of its own, started each time a load lands (at launch, on R
and after a sync that brought something), so every other view draws as soon as its own load lands. A newer run
supersedes an older one, whose answer is dropped. Until the first answer lands the tab says it is reading; after that it
shows the latest answer while the next run is out. The run has a two-minute deadline. When doctor cannot be read the tab
says so, with what happened, and asks for R: the command ran past its deadline, `stride` is not installed where the
window looks, the window is running as many programs as it allows, doctor answered with an error (its message, such as
`database is locked`), `stride` could not be started, doctor answered nothing, its answer could not be read, the window
is closing, or a `stride` older than the areas answered without them.

Five tiles stand under the title, DATA, SCORING, THRESHOLDS, ZONES and SYNC, each with a dot in its verdict's colour
(teal for sound, gold for worth checking, coral for needs fixing), the verdict in words and the area's summary; DATA,
SCORING and SYNC also list what they found, each as its label and value (`unscored: 16 sessions`), and the unrated
sessions, a config that cannot be read and the sessions waiting to be scored again with their step after it
(`config: unreadable - ask the coach to fix it`). An area doctor's answer lacks is `not reported`, with a dot in the
faint ink. Under them, in a card at the left, `thresholds, by sport` gives each threshold doctor scores by: the sport,
then the threshold with a teal dot (`FTP 71 W`, `pace 4:52 /km`) and where it came from, or, with a gold dot, that none
is set (`no FTP`, `no pace`), doctor's reason and what sets one after `next:`. With no sport scored by a threshold the
list says so in doctor's words. In a card at the right, `what your easy training shows` gives four markers. The work
share leads them when doctor measured it (`markers.work_share`): the share of each session spent working in the later
half of 90 days, `swimming 71% of each session`, in the fitness azure, with the rest of doctor's own sentence on how it
and the longest continuous working stretch grew under it; when doctor could not measure it, it closes the list with
doctor's `reason` and, after `next:`, the sessions that would measure it. Then the efficiency trend, as power or speed
per heartbeat on the sport and place doctor read it on, with the span it is over
(`+6% power per heartbeat since September`, in the fitness azure), durability, as the heart-rate drift of the longest
steady session (teal when doctor's `held` says it is under the mark of an aerobic base, gold when not), and the zone
check, where zone 4 starts and what the recorded heart rate says of the zones, with what would set them when doctor
names it. A marker doctor could not measure says `not measured yet` and doctor's reason: the marker's own `reason`, or
the EASY WORK area's item for it with what sets it, or the area's summary when neither trend could be measured, and
`doctor gave no reason` when it gave none. A view narrower than Full (`Theme.width`) is too narrow for five tiles side
by side and has one list instead, as beside the coach panel: each area in a tile of its own as a row, the area and its
verdict at the left, then the thresholds' card and the easy training's card, every box card_gap from the next. Each list
scrolls a block at a time, and a box the scroll cuts ends at the list's edge: the wheel moves the list under the
pointer, the up and down keys the thresholds list, or the one list.

The health pill carries a gold dot at its corner while any area's verdict is not sound, so a problem shows from every
tab. A directive with view 14 opens the tab.

## The settings view

The `settings` pill (view 15, captured as `settings.png`), the last tab, shows every setting the engine reads, what each
does and where each value comes from, and changes the ones a person sets. Its title row's lead names the view and says
it shows where each value comes from, and the you card's note under its heading says what the last change did ("Your
units changed to imperial."), which entries the engine refused ("One entry was refused: age, below."), a write still on
its way, and that the engine checks every change. Seven cards hold the settings, the person's own at the left on a Full
view and the rest at the right; a narrower view has one list. Each list scrolls a block at a time inside its cards,
which run the column's full height, so the two columns share a bottom edge; the scrollbar and the counts of hidden
blocks stand inside them (design rule 10). Every field ends in one column, a 40-point slot after it for its unit, and
every row of a card stands its control beside its words or under them alike. A row names its config key beside its label
only where the two differ.

- **you**: `units` (metric or imperial, a choice), `timezone` (words), `utc_offset_minutes` (a whole number of minutes),
  `age` (whole years), `strength_log_weight` (per hand or total) and `workout_is_lifting` (a switch, off unless on).
- **heart-rate zones**: the tops of zones 1 to 4 (`hr_z1_max` to `hr_z4_max`), four fields side by side, two on a narrow
  card, then any per-sport zone a sport has stored (`hr_z2_max_ride`), then where the zones came from in
  `stride doctor`'s words and the test that sets them.
- **weather**: `weather_place` and the coordinates, `weather_lat` and `weather_lon`, a field each.
- **worked out by stride**: each threshold the engine derives, read only, as `stride doctor --json` states it: the
  sport, the value or that there is none, where it came from, and what changes it under `next:`, set apart from the
  reason as the health tab sets it.
- **coach**: `coach_panel` and `coach_resume` (switches) and `coach_agent` (auto, Claude Code, Codex, Antigravity or the
  shell; auto removes the key).
- **Strava**: connected or not connected, with Lucide's check in the form colour while connected. The window reads how
  many of the stored credentials the engine needs are there (`core.ConfigKeys.auth_keys`) and never a value: its config
  read names only the keys `core.ConfigKeys.readable` lists and the per-sport zone keys (`hr_z2_max_ride`), none of them
  secret, and refuses the secret suffixes besides (`DbSettings.values_sql`).
- **kept by stride**: the last sync, the day's Strava reads against the daily limit, and the trace's layers, as they
  stand.

The keys and their kinds are one definition both binaries import, `src/core/ConfigKeys.roc`, which
`src/cli/Config.roc`'s expects hold to the engine's own classes, so a key the engine accepts as settable is a key the
view offers. Every row names its key in the faint ink beside its label.

A change runs the engine's own command through the window's `Command("stride")` grant, as the update chip runs
`stride sync`: `stride --json config set <key> -- <value>`, or `stride --json config unset <key>` for an empty field or
the agent's auto (`Db.write_setting!`), in a task of its own. The window writes no config row itself (ADR 0015). A value
the engine stores reloads every view, as `R` does, and for a minute the control wears the ice of the highlight with
"saved just now, was metric" under its row. A value the engine refuses leaves the control in the alarm's red with the
engine's message under it and the value still stored.

A click on a field types into it, a click on an option picks it, a click on a switch turns it and a click on a row
selects it; up and down walk the rows, `ENTER` types into the selected field or turns its switch, and left and right
pick the option beside. While a field is typed into, the views see only the window's own chords: the field takes the
text, `BACKSPACE` takes its last character, `ENTER` writes it and `ESC` or a click elsewhere puts it down. A directive's
`setting` field does the same from the bus (The coach's seat), and the focus row's `setting` names the selected row, its
value and what became of its last write.

## The map view

The `map` pill opens the map tab, which draws every stored GPS route over a street map, in Web Mercator with north up.
Like the day tab it has modes, switched by a segmented control on its header's right edge, each its own view so a
directive or a capture names it: routes (view 10, captured as `map.png`), heat (11, `map-heat.png`) and play (12,
`map-play.png`). The routes are the answers `stride sync` stores, one per outdoor session, each decoded by `core.Route`,
the rule the engine uses to tell a route from the no-GPS marker, and they draw over the street map in their sports'
colours, each a chart line two pixels wide with round ends, drawn through the chart module.

The street map is OpenStreetMap's data as OpenFreeMap serves it: vector tiles in the OpenMapTiles schema, which the
window fetches itself as the view needs them. Water and parks (parks, nature reserves, grass and wood, but not private
gardens) are filled, opaque: water in the window's blue and parks in a muted green of their own, each laid faintly over
the map's ground. Rivers, streets, cycleways, arterials and motorways are dim lines. Water, arterials and motorways draw
at every zoom; streets and cycleways fade in as the view closes in on street level, where the grid stops reading as a
grey wash. The view asks for the tiles that cover it at the zoom its scale needs, each drawn 256 to 512 logical pixels
across, one zoom closer than a map styled for 512-pixel tiles, for more detail. It goes up to zoom 14, where the tiles'
detail stops and a closer view draws zoom 14 larger; a view that would need more than 48 tiles is drawn a zoom coarser,
its tiles larger too. It also asks for the one tile three zooms coarser over each, so a pan into new ground shows coarse
detail at once. A tile not yet drawn shows its nearest drawn coarser tile, scaled up and cut to its square, so the view
never shows an empty patch where a coarser tile is held. The tiles that land repaint the picture once no tile on screen
is still on its way, and every quarter second while some still are (`UpdateMap.sharpen_due`), so the view sharpens until
every tile on screen is its own. At most four tiles are read at once. Decoding (`Pbf`, `Mvt`, `Bands`) and the tile
maths and cache policy (`Tiles`) are pure modules with expects. A task reads a tile's bytes from the cache or the
network off the frame loop and does not decode them, since tasks run on the frame thread. The frames decode the tiles
that have come, one at a time, the coarse tiles over the view first and then the view's own nearest the pointer, or the
map's middle (`UpdateMap.decode_order`), each frame taking a share of a few milliseconds of the wall clock
(`decode_budget_ms` in `src/viz/main.roc`) in steps (`Mvt.step`: a layer opened, up to 256 of its fields read, or one
feature read), so no frame waits for a whole tile however slowly the build decodes, and a step is the most a frame runs
past its share. A waiting tile no view wants any more, as one of a place just left, is dropped, so it holds up none of
the fetches the view on screen needs. Bytes whose layers cannot be found are not a copy and are not fetched. A tile from
the network is stored only once it has decoded; one that does not decode is not stored, and the copy the cache holds, if
any, is drawn in its place. A cached copy that does not decode is deleted, and the tile is fetched again. Painting the
picture again is the one cost of a tile that still lands in a single frame. Every fetched tile that decodes is kept raw
in the `map_tiles` table, keyed by zoom, column and row alone, with the planet build it came from, when it was fetched
and when it was last used. OpenFreeMap rebuilds the planet about weekly, and its TileJSON
(`https://tiles.openfreemap.org/planet`) names the current build's tile URL; the window reads it once a tile needs the
network, never before. A 200 answer carries a tile and a 204 an empty one; a 200 with no body is a failed fetch, tried
again, never cached. A cached tile is drawn as it is until it is ninety days old, and is then fetched again by the build
of the day, the old copy drawn meanwhile and kept when the network does not answer. So panning back over ground already
seen needs no network, and works offline; the window holds the last 64 tiles it was asked for decoded, and one dropped
from those is read and decoded again from the cache. The table is held to 64 MB: after each store the most recently used
tiles are kept while their bytes fit, and every older one is deleted. A read marks a tile used, writing that mark at
most once an hour. A table without the last-use column gains it, its tiles kept. A tile that cannot be stored, or a trim
that fails, is still drawn, and the map names the failure in the colour of a failed read until a later store succeeds.
The window creates the table, is its only reader and writer, and fetches nothing but these tiles and that document, from
the one origin it declares. While no tile of the view can be drawn, the map says the street map is on its way while its
tiles are fetched, and that there is none here yet once nothing more is coming.

The street map names its places and streets from the tiles' `place` and `transportation_name` layers, read from the same
cached bytes, so names need no fetch of their own. Cities, towns, villages, suburbs and neighbourhoods are named at the
wide and middle zooms and the streets close in, each kind between zooms of its own (`MapNames.look`): cities and towns
give way to the streets at street level, and motorways, arterials, tertiary and minor roads come in one after another as
the view closes in. Larger places go before smaller and major roads before minor. Places wear the theme's muted ink and
streets a step below it (`MapNames.street_ink`), each on a plate of the map's ground the size of the room the placer
keeps for it, every plate laid before any name, so no street, river or neighbouring name runs through a name's letters.
A name takes its text from the first of `name`, `name:latin`, `name_en` and `name_int` whose every character the
window's faces draw (printable ASCII, Latin-1 and Latin Extended-A, which both faces carry, `Mvt.keeps`), so São Paulo,
Zürich and Avenida Coyoacán read as themselves; failing that, from the first that reads in letters without accents, each
marked letter as its base letter by its Unicode decomposition (`Mvt.plain`), so Nam Định reads Nam Dinh; and a feature
with neither, a name in a script the faces lack with no Latin form in the tile, is not named, so no name is ever drawn
with a box or a question mark. A name is cut, wherever the map cuts one, at whole letters (`Glyphs.head`,
`Glyphs.shorter`). A place tries its point, then above, below and beside it. A street is named on the part of it the
view shows, along the stretch nearest that part's middle that reads as straight, turned to the road's direction and kept
upright (near-vertical names all read top to bottom); a road bent at every stretch long enough for its name is not named
there. A name is placed again only where it lies at least `MapNames.repeat_px` in a straight line on screen from every
placing of the same name already chosen, so a long road crossing the view is named a few times and the grid does not
fill with one word. Names go through the window's one label placer, larger kinds first, held off every other name, the
view's own text and the chrome; no spot is taken where a route is drawn. They are part of the cached picture, painted
between the tiles and the routes, so they cost nothing between repaints, slide with the picture mid-drag, and sit under
the routes, heat and play's markers. A route's card, drawn over the picture, is held clear of them too: the picture is
repainted when the room a card takes changes, as it opens, moves, grows or closes, and the names make room for it and
take the room back. The text the view writes over the picture sits on a backing chip no name enters, sized to the text
it backs: the note in the map's top-left corner in every mode, or in playback with no note the clock there, sized for
the clock at the longest it reads; and in heat and playback, while a route is drawn, a key in the bottom-left corner:
heat's from "less" through the heat ramp's colours to "more", playback's from "slower" through the speed ramp's five
steps to "faster".

The map opens fitted to the routes, in the map's rectangle within the views' share of the window, so beside the open
coach panel it fits them to the narrower views. When they span more than the widest zoom shows, as a single trip abroad
makes them, it opens on where they gather instead: the routes starting in the 100 km cell (in projected metres, about 75
km on the ground at Chicago's latitude) that holds the most route starts or in a cell beside it, and, should even those
not fit, on the first route start in that cell at the widest zoom. A route that crosses the antimeridian is carried
across the seam rather than drawn back across the whole map. A drag that begins on the map pans it, and the wheel zooms
at the cursor by the size of its movement (`UpdateMap.wheel_step`): a mouse wheel's click zooms by 1.25 as it always
has, and a trackpad's two-finger swipe by its share of a click on every frame, so a slow swipe glides in and the same
swipe back returns to the same picture. No frame zooms more than a click and no swipe more than `Notch.swipe_notches`
clicks, the momentum a macOS trackpad reports after the fingers lift included, so a flick stops short of the map's
limits; the wheel turned the other way, or turned again after resting `Notch.settle_ticks`, starts a new swipe. roc-ray
0.15.0-rc.1 reports no pinch, so on macOS the two-finger swipe is the gesture; Windows reports a touchpad's pinch as the
wheel with Control held, which zooms the map too. `+` (the `=` key) and `-` zoom a click at the map's centre, and with
Control held stay the text size. `0` returns to the opening view; the coach panel opening or closing, or its divider
moving, returns to it too, since the views' share has changed under the map. A change of place, `0`, `+` and `-` glide
to their view over 300 ms (`Map.glide_ms`), eased as the map of the places eases its moves (`PlaceMap.tween`). Between
two views where the wider holds the other's middle and their scales are at most two clicks of the wheel apart
(`Map.glide_how`, `Map.slide_zoom`), and for every `+` and `-` however fast they are pressed, the picture slides and
scales with the camera as it does under a drag, painted again whenever the camera is a click from it, at most once on
the way for one press, and once the camera lands. Between any others, as from one place to the next across a country or
an ocean, or from a street to a whole region, a slide would cross ground no tile has reached yet or paint again and
again on its way, so the picture fades into the map's ground over the first half and the new view's picture, painted
once at the half, rises out of it over the second. A glide asks for the tiles of the view it goes to as it starts. A `+`
or `-` during a slide takes it on from the camera on screen to a notch past where it was going, the picture painted
again whenever the camera is a notch from it; any other press during a glide, a key, a click or the wheel, and `+` or
`-` during a fade, lands it at once and then acts, and the picture is painted in that frame whenever it no longer covers
the camera on screen (`UpdateMap.jump_paints`), the button held or not; a directive from the bus, a capture and a window
run with `STRIDE_VIZ_STILL` land at once, so every capture reads a view at rest. The window keeps the map as an
offscreen picture, repainted only when the camera, the window or the data changes; mid-drag the picture slides with the
cursor and the release repaints it, and mid-swipe it is laid back scaled to the zoom, repainted each time the zoom is a
click from it and once the wheel has rested, which is when the tiles of the zoom it rests at are asked for. The picture
is held in the framebuffer's own pixels, so on a HiDPI display its lines and names are as sharp as the text drawn
straight to the screen. The picture and heat's counting texture each hold the whole window, so they are painted and laid
back at the whole window's size whatever share the views hold; `just viz-pane` (`tools/viz-pane.sh`) captures every view
beside the open panel at the default split and the narrowest, and with it closed, and fails when the routes leave the
middle of the map, anything a view draws crosses the divider, the text is not the size it is with the panel closed, the
panel's real stride-term does not start the stand-in agent the run puts in place of a coach, or the lifts view does not
open the 3D body from the demo library it names with `--demo=`. CI runs it on the beginner fake athlete in her
`viz-shapes` job, under Xvfb. Each line keeps a dense point list for close zooms and a sparse one for wide zooms, since
a full backfill holds millions of points and every repaint walks the list it draws.

When the routes gather in more than one place, as a trip abroad makes them, the chip row left of the modes names every
place in a choice row of its own, ending beside them (`MapPlaces`, `Map.place_row`). The places are `Geo.focus`'s
clusters, the rule applied again to the routes no cluster holds yet (`Geo.places`), so the first place is the cluster
the map opens on and the map opens exactly where it did before. The first place stands first; the others follow the
newest first. Each reads its name, the routes that start there and the day the newest started, `Lakeside 4, Dec 14`, the
year added for a day before the newest route's year. Until a tile names it, a place is named by the two sport families
it holds the most routes of (`Ride/Run`), never by its coordinates. Two places the street map gives one name each take a
compass word from where their starts stand against the mean of theirs, `Portland west` and `Portland east`, before a
name is cut to 18 bytes with three dots, so the row, the list, the focus row and `stride viz` agree. A click on a place,
or `N`, which steps to the next and from the last back to the first, glides the map to that place, framed as the first
place is, and closes a card; `0` returns to the first. Heat and play follow the same camera. After the places stands the
button that opens the world map of them and their list, Lucide's globe and the words `world map`, the same however many
places the row leaves out. Where the row cannot hold every whole label beside the button, every place reads its name
alone; where it cannot hold those, it shows the first places by name, the open one among them; and where not even one
place fits beside it, the button stands alone, naming the open place cut with three dots to the room. The row stands on
the chip row, above the map, so it covers no route. An athlete whose routes gather in one place sees no row, no button,
and neither `N` nor `/` in the footer. The focus row names the open place (`place`) and every place (`places`, one to a
line), as the row writes them, while a map mode shows two places or more, and a directive's `place` opens a place by its
index there, whether or not the row gives it a tab, and its `map_id` opens the map on that session's route with its card
up; either switches to the routes when the directive names no view.

The button, or `/`, opens the list of places (`MapList`, `UpdateList`): a card hung under the chip row from the button,
moved left to stay inside the content's edge, 344 points wide on a Full or Half view and the content's width on a Narrow
one, its bottom held 12 points above the map card's. It holds a typing field, a header, a row per place (its whole name,
its sessions, its last day, and a faint `0` beside the first place), at most ten rows, scrolled a row at a time with a
scrollbar at its edge, and a footer line. Typed letters filter it, case and accents aside: a name that starts with them
ranks first, then a name with a word that does (words split at a space, `/` or `-`), then a name holding them anywhere,
then a place only another name of its town matches (the English or international form the tile gives beside the local
name it draws, so `mexico city` finds Ciudad de México and `munich` München), then a place only its sport families
match, each rank in the row's order, the matched letters underlined in the ink when the row shows them. The open place's
row is filled as a chosen segment is and the highlighted one lifted; the highlight opens on the open place, and the
arrows, the page keys and the pointer move it. Enter opens the highlighted place once the highlight has moved, a click
on a row opens its place, and either closes the list; Escape, the button or a click outside the list closes it, and a
click on a tab opens that place and closes it. While it is open every printable key types into the field and no view key
acts, the coach panel keeps its own keys, the wheel over it scrolls the rows rather than zooming the map, and Escape
never quits the window. Opening it closes a route's card and never moves the camera; its open state is not written to
the bus. The footer says the list is naming places from the street map, how many are still named by their sports, how
many a filter keeps (`3 of 20`), or the list's order. A filter that keeps nothing says so, with the slash's alternative:
`N` steps through every place.

A map of the athlete's own places stands with the list, and the two share one selection (`MapPicker`, `PlaceMap`). One
card holds both, from under the chip row to 12 points above the map card's bottom, and a faint rule divides it. One
rule, `MapPicker.arranged`, decides where the map stands, from the map card and the window's width. On a Full view (from
`Theme.full_w`) the map stands beside the list at any height: the list keeps its own left edge and its 344 points, and
its rows fill the card's height, and the map takes the wider side of the map card: the left when the list's centre lies
right of the middle of the span from the map card's left edge plus 12 to the content's right edge, else the right.
Narrower, as beside the coach panel at its default split and the default text size, the map stands above the list
wherever the card holds a map at least 200 points tall (`MapPicker.map_least`) over four rows of the list
(`MapPicker.min_rows`), the rule and the map's inset. The card then spans the map card from its left edge plus 12 to the
content's right edge, and the list takes the card's width and its bottom: as many rows as fit in the card's lower half
and at most ten, but never fewer than four; and no more than there are places, but never fewer than three, the room for
the lines that say why nothing matches. The map's height so follows the window and the places and never a typed filter.
Where the card holds less, as on a window too short for both, the list stands alone, as above. A panel that changes
shape under the open list, as when the window is resized or the coach panel opens or closes, fits its map afresh: its
own view to every place, the view on screen to the places a typed filter keeps, and any step into a group dropped.

The map draws the street map's water alone, filled over the card's ground, from the same tasks, cache and budget as the
map card. It reads one zoom coarser than `Tiles.zoom_for` gives its scale, since a map of water reads as well from those
tiles at a fraction of their weight, and it asks for no tile while it moves or while the wheel over it has yet to rest.
A tile not yet drawn shows its nearest drawn ancestor. With no tile at all, as offline, the dots stand on the plain
ground and the map writes nothing. The map opens fitted to every place, padded by 28 points and the largest dot's
radius, and never closer than 450 km of ground across at the places' mean latitude, so one city opens among its
neighbours and one country opens as that country. Each place is a dot whose radius is 3 plus 1.5 times the square root
of its sessions, in the volume ramp's third step. Dots that would overlap merge into a group, largest first, until none
do; a group sums its sessions, stands at their weighted mean, shows its count of places, and is redone for every camera.
The open place's dot or group wears an ink ring and the highlighted one a fainter ring, with an ink centre on a lone
place. The highlighted and open places are always labelled; at most three more labels follow, the largest dots or groups
whose label keeps clear of every dot, count and label, each cut between whole letters to the room it has. A group's
label names its largest member and counts the rest, `Lisbon +2`. The places a typed filter leaves out shrink to faint
small dots, and the map moves to fit the ones it keeps; clearing the field returns the map to the athlete's own view.
The arrows light the highlighted place's dot, and an arrow that carries the highlight off the map steps the map back out
to every place listed. Pointing at a dot highlights its row, and pointing at a group highlights its first member in the
list's order. A press on the map carries it with the pointer, from a dot or from the sea alike, and never carries the
box around the places off it (`PlaceMap.pan`); only a press let go where it began is a click. A click on a group zooms
into it, a click on the sea steps back out one view and with none to step out of does nothing, and Escape steps back out
one view at a time before it closes the list. A click on a lone dot opens its place as Enter does on its row: the map
carries the point to its centre while it zooms to about 80 km across, the card fades over the last 45% of the 340 ms
move, and the map card then glides to the place as any change of place does. The other moves take 260 ms, and 300 ms
into a group; each eases by smoothstep, its centre in a straight line and its scale geometric. The window reads no
reduced-motion setting from the system, so the moves are kept that short, and `STRIDE_VIZ_STILL` lands each at once. The
wheel over the map zooms it at the pointer as the map card's wheel does (`Notch.zoom`), between 450 km across and the
whole world, and over the list it scrolls the rows. The pointer shows the pointing hand over a dot or a group, since
roc-ray has no zoom cursor. Beside the list, the footer reads the list's keys with the drag, the click into a group and
Escape's step out; above it, where the footer has less room and a footer too wide drops keys from its end, it opens with
how a place is picked, a click on its dot or its row, then Escape's step back. The map card behind keeps its camera
throughout, and while the list is shut the map of the places costs nothing per frame.

`/` is read as the character the athlete's keyboard layout typed, not as a key: roc-ray names a key by where it sits on
a US keyboard (`KeySlash` is the key right of the full stop there, which types `-` on a German layout), while the text
it delivers is the layout's own character, so Shift and 7 on a German or Spanish keyboard opens the list as the US slash
does.

A place is named after the town its routes start in, from the city, town and village points of the street-map tiles the
window holds (`MapPlaces.near_m` and the rule beside it). Each town reaches a distance from its point: a city 12 km and
3 km more for each rank it stands above OpenMapTiles' eighth, so the largest cities reach across their suburbs; a town 6
km; a village 3 km, all in projected metres, which run longer than the ground by the secant of the latitude. Of the
cities and towns that reach the place's first start, the one the start lies deepest in, by its distance over the reach,
names the place, so a ride from Boulder reads Boulder though Denver is larger and near. A village names it only when no
city or town reaches the start, so a run in a big city's park takes the city's name, not that of a district the map
carries as a village; suburbs and neighbourhoods never name a place. Where no town reaches the start, as on a trip into
the hills, the largest town within 25 km of the place's routes names it, a city before a town and a town before a
village. The names are found when a tile lands or the routes are read, never per frame. A name, once shown, changes at
most once, and only to a better one, as when a coarse tile names a place after the largest town near it and a closer
tile then carries the town the routes start in; it is kept while the routes keep their origin. `src/viz/GatePlaces.roc`
holds the rule to towns decoded from real tiles, around Boulder, Annecy, Chamonix, Riva del Garda, Chicago and Mexico
City.

Most names come from the tiles a view already reads. The list asks for more: when it opens, every place still named by
its sports and not asked for before has the zoom-8 tiles that meet its routes widened by 25 km fetched
(`MapPlaces.naming_keys`, `UpdateList.naming_asked`). A zoom-8 tile is about 150 km across at the equator and less
toward the poles, so OpenFreeMap learns a region the athlete trained in, not a route; at zoom 8 the tiles carry every
city and town and the larger villages, so a small resort may keep its sports until it is opened. The tiles go through
the same tasks, cache and budget as the view's: a plan asks for at most four of them after the view's own, the 64 MB
cache keeps them, and one already held is not fetched again. Each place is asked for once, and its tiles are no longer
wanted once each has landed or failed; the rows redraw as the names land, keeping the query and the highlight. Offline,
or with OpenFreeMap refusing, the list works with the names it has and says how many are still named by sport.

A click on a route opens a card for its session over the map, beside where the click landed: the session's name, its
sport type and day, its distance and moving time in the athlete's units, and its effort as the sport reads it: the pace
a run, walk, swim or erg session is paced in; the average power of any session a meter measured, read as analyze reads
Strava's mark, so an unmarked row counts as measured and an estimate does not; "no power meter" for a ride without one;
and nothing for any other sport. The route draws white over a dark casing while its card is up, and the card stays
inside the map: a pan that carries the clicked point past the map's edge holds the card at that edge. A click is a press
and release that never strays more than a few pixels from where the press began; a press that strays further is a drag,
which pans and never clicks. The click picks the routes the zoom draws (the dense or the sparse list) that pass within a
few logical pixels of it, the same few at every zoom, and where several do the session that started last wins, by the
local start, the only start an activity row stores; a stretch of route the map's edge cuts off is never picked. Enter,
or a click on the card, opens the session on the trace view. The trace picker holds its newest sessions, so for an older
route the window first reads that session's picker row and places it where the picker's newest-first order puts it, the
card saying the trace is on its way; a session whose stream holds nothing the trace can plot says so on the card
instead. A card whose route is no longer loaded closes. Esc, or a click that picks no route, closes the card, and Esc
quits only while no card is up and the list of places is shut. Heat and play take the same click as routes mode, since
the hit test is geometry over the routes every mode draws, and the card and the highlight draw over the heat and over
playback alike. While a map mode shows a card, the focus row names its session (`map_id`); a window from before the
column writes none, so a row it updates keeps whatever map_id a newer window last wrote. Map.hit is the hit test, pure
and covered by expects.

The map loads in a task beside the other views, which open without waiting for it; on the first load the map says it is
being read until it lands, and it names a read that failed. One map load runs at a time: R pressed while one runs reads
the map once more after it lands, and keeps the tiles already drawn. A capture of the map view waits for the map and for
its tiles: each on screen drawn, failed, or waiting on a TileJSON that cannot be read. A database with no routes table
reads as having no routes yet. A map with no route says why, from the engine's `route_state` view (the activities a
route can be asked for, and whether each has been): nothing synced yet, routes the next `stride sync` fetches, answers
that would not read (which `stride sync --all` asks for again), or synced sessions that carry no GPS, as indoor sessions
never do. The window's SQLite binding refuses a query whose result passes a byte budget rather than returning part of
it, so routes are read in pages.

The window currently shows no attribution for its street map. OpenStreetMap's data is licensed under the Open Database
Licence (ODbL), which requires crediting OpenStreetMap contributors wherever the data is shown, and the OpenMapTiles and
OpenFreeMap terms require crediting OpenMapTiles and OpenFreeMap for the tiles; an attribution is required before the
window is distributed.

Heat sums what was drawn. Every route is drawn once into a texture of its own with added colours, each segment adding
one to every pixel it covers, so a pixel's count is the segments drawn over it: a road ridden out and back counts twice,
and a line's joins are covered once, so only its round ends add a little more. A shader tone-maps the count on a log
scale through the volume ramp, one azure hue rising from dark to light, a single segment faint and the busiest roads the
lightest (`Motion.heat_level`, saturating at `Motion.heat_top`; the shader's ramp, alpha and saturation come from the
same definitions). The texture is summed again only when the picture is repainted, so heat costs nothing while the map
sits still. A GPU that refuses the texture or the shader gets the routes drawn as routes mode draws them.

Play runs every route at once, each on its own clock from its own start, an hour of session in thirty seconds of play
(`Motion.speedup`), so a faster session's marker outruns a slower one's. Each route is coloured by its speed against its
own moving speed, slowest azure through teal and gold to coral red, a ramp of its own that only play wears, so a run and
a ride share one ramp; a stretch of one colour fewer than four segments long takes a neighbour's colour
(`Motion.min_run`), so a wide view is not flecked with single samples. The colours are worked out the first time play
shows a landed map, so the routes and the heat never pay for them, and the clock holds until they are. The cycle starts
over a little after the longest route ends. The coloured routes are the cached picture, and only the markers are drawn
each frame, so playback never repaints the map; `P` pauses and resumes, and the clock starts over each time the mode
opens.

## Controls

Each key or gesture below is followed by its effect.

The window reads the keys, the buttons and the pointer once a frame (`Frame.frame_rate`). It draws 60 frames a second
(`Frame.full_fps`) while anything on screen moves or the athlete is using it and for a second after, 12
(`Frame.rest_fps`) until ten seconds after the last input, and 5 (`Frame.idle_fps`) once it has rested longer, so a
press after a pause to read the screen is seen within a twelfth of a second and one after a longer rest within a fifth;
a window left alone costs what the idle rate costs. A press released before the frame that reads it still counts: on the
map such a quick click is a click where it was pressed, placed by the press's own event, unless its release strayed past
a few pixels, which makes it a flick; a press beside the open coach panel never reaches the map, and a window that has
not seen the pointer, as a still one never does, takes no click.

The wheel, or two fingers on a trackpad, is read one way everywhere in the window (`Notch`). A notch is the step a mouse
wheel's click reports; a trackpad reports fractions of one, a tenth of a point of the scroll macOS asks for, so ten
points of a macOS trackpad's movement count as one click. Nothing GLFW reports tells a mouse from a trackpad, so a click
and those ten points do the same thing. A list moves a whole row a notch: the fraction short of a row waits on the list
it was scrolled over, so a slow swipe moves a row each time its fractions add up to one, and a wheel over another list,
another view or a click drops it. A frame moves a list `Notch.frame_rows` rows at most, and a flick follows the momentum
macOS reports after the fingers lift by distance, slowing and stopping as it does. The map and the session trace zoom by
their step raised to the frame's notches, so a slow swipe glides and the same swipe back returns to the same view; no
frame zooms more than a click and no swipe more than `Notch.swipe_notches` clicks, so a flick stops short of a zoom's
limits.

- `Ctrl` + `+` / `-`: increase / decrease UI size in 25% steps, from 100% to 200%; the scale fits the window so
  navigation remains visible; on the map, `+` and `-` without Control zoom the map
- `Ctrl` + `0`: reset UI size to the 150% default; reloads preserve the chosen size until the app closes
- `1` / `2` / `3`: range 30 / 60 / 90 days (form board)
- `←` / `→`: walk the day cursor (form board; ← older, → newer and on into the projected days, past the last day drawn
  turns it off)
- `R`: reload everything from the database without reopening
- `U`: update: run `stride sync --json` from the window, the same sync a terminal runs, and reload every view when it
  brought anything; one run at a time, so a second `U` while one runs does nothing. The window also runs one by itself
  when it opens and the last sync is over an hour old (never on a database that has never synced). The chip right of the
  title says what it is doing (below)
- `G`: toggle the glow pass - the scene renders offscreen and its bright parts come back blurred and added on top; if
  the GPU refuses any of it, the app draws exactly as before the pass existed
- `V`: toggle a recording of the screen into `captures/` under the window's working directory (your home folder for the
  packaged app, whose launcher starts it there), named for the view it started on, a WebM on every system; FixedStep
  timing, so the same data replays to the same file. A badge at the footer's right end shows it running, and the place
  under the nav pills then says where it was saved or why it failed
- nav pills (top right; on a row of their own under the wordmark when the views are too narrow for one title row): click
  any view directly; the active one is lit in the ink, never a data colour - each wears its Lucide icon (Icons) in its
  pill's ink alone
- `TAB`: cycle the nav left to right, from today outward: form board / the day tab / the weeks tab / session trace / map
  / power view / lifts / career / health / settings; from any day mode it steps on to the weeks tab, from either weeks
  mode to the trace, and from any map mode to power. View ids do not follow this order: the coach steers by id
- `week` / `log` / `year` segments (day tab): switch the day tab between the plan, the data table and the heatmap
- `zones` / `load` segments (weeks tab): switch the weeks tab between the easy/moderate/hard split and weekly load
- click a week (weeks tab): keep that week in focus in both modes; click it again to drop it
- `routes` / `heat` / `play` segments (map tab): switch the map tab between the routes in their sports' colours, the
  summed segments as heat, and playback
- `P` (map playback): pause and resume playback
- wheel / `↑` / `↓` (health view): scroll the list under the pointer a block at a time; the arrows scroll the thresholds
  list
- click, `↑` / `↓`, `ENTER`, `←` / `→`, wheel (settings view): a click types into a field, picks an option, turns a
  switch or selects a row; the arrows walk the rows, `ENTER` types into the selected field or turns its switch, the side
  arrows pick the option beside, and the wheel scrolls the list under the pointer; while a field is typed into, `ENTER`
  writes it through `stride config set`, `BACKSPACE` edits and `ESC` puts it down (The settings view)
- `1` / `2` / `3` or the range segments (power view): re-window the rows and the top line to 30/60/90 days
- `shift+[` / `shift+]` (trace view): summon / walk the ghost overlay (the footer and its label call it "compare")
  through sessions of the live one's KIND - same sport, same unit; the walk skips the live session itself, and stepping
  past the last compatible one dismisses it
- `C` (trace view): clear the ghost in one press, from any state
- `X` (trace view): cycle the picker's sport filter (all / each sport the menu holds); the header names the active
  filter
- `B` / `H` / `W` or the `blocks` / `heart rate` / `W′ balance` segments (trace view): turn the blocks shaded behind the
  trace, or heart rate or W′ balance on the right-hand axis, on and off; heart rate and W′ balance share that axis, so
  turning one on turns the other off; each segment, and its key in the footer, shows only while the session can show
  that layer, and the choice is kept for every session and the next launch
- wheel or two-finger swipe / drag / `0` (trace view): zoom anchored at the cursor's moment by the movement's size, pan
  while held, reset - the window is [pan, pan+1/zoom] of the session
- wheel or two-finger swipe / `+` / `-` / drag / `0` (map view): zoom at the cursor by the movement's size, zoom a click
  in or out at the map's centre, pan while a drag that began on the map is held, return to the opening view; on Windows
  a touchpad's pinch zooms as the wheel does
- `N` or a place's segment (map tab, routes in two places or more): open the map on the next place, or on the place
  clicked, framed as the first place is; `0` returns to the first
- `/` or the row's `world map` button (map tab, routes in two places or more): open the world map and the list of
  places; while it is open, letters type into its field, `up` / `down` and `PageUp` / `PageDown` move its highlight,
  `ENTER` opens the highlighted place, a click opens the place clicked, the wheel scrolls its rows, and `ESC`, the
  button or a click outside it closes it; no other view key acts, and `Ctrl` chords still do
- click a route (map view, every mode): open its session's card and highlight the route; where routes overlap, the
  session that started last; a click on no route closes the card
- `Enter` / click the card (map view): open the card's session on the trace view
- click a row, `↓` or `N`, `↑`, wheel over the list (lifts tab): open the lift clicked, the next lift in the list or the
  one before it, and scroll the list a row a notch; `/` opens the `find a lift:` field, which takes every key until
  `ENTER` or `ESC` closes it (The strength view)
- click `yours` or `suggested` (lifts tab): the athlete's own lifts or the coach's picks; on the picks a click, `↓` or
  `N`, `↑` open a pick, and `/` opens the `find an exercise:` field over the whole library (The strength view)
- `1` / `2` / `3`, `W`, `SPACE`, `,`, `B`, drag and wheel over the body (lifts tab, while the open lift shows its
  movement): show a mistake (again, the muscles), turn it between wrong and right, pause, slow the clip to half and a
  quarter, swap the body between the woman and the man, turn the body, zoom (The lift demo)
- `[` / `]` (trace view): older / newer session among those the active sport filter admits - every one is cached at
  load, so a switch is a memory read, not a query
- `←` / `→`, `↑` / `↓` or the wheel (table view): scroll the window through the whole series (rows fill the window
  height)
- click a date (table view): open that day's detail panel, each session's time, distance in your units, load and
  normalized power, its intensity, heart rate and rating, and a zone bar; click the row again to close it
- window edges: drag to resize; every view reflows live (980x600 floor; beside the open coach panel the views reflow
  down to 400 points wide)
- `S`: save a PNG of the current view into `captures/` under the window's working directory; the place under the nav
  pills names the file, or why none was written, for a few seconds
- mouse hover: crosshair + per-day dots + a day card beside the crosshair (form board); a pointer that has not moved,
  pressed or scrolled since launch hovers nothing, since until then the host reports it at the window's centre
- `ESC`: quit; on the map with a card up, close the card, and with the list of places open, close the list
- `Ctrl` + `` ` `` or the `coach` chip (title row): while the window offers the coach panel, open the coach panel beside
  the views with the keyboard on the coach, and close it with the keyboard back on the views (the coach panel's
  section); not offered, nothing, and no chip is drawn
- `Ctrl` + `Tab`: with the coach panel open, move the keyboard between the views and the coach; a click on either panel
  does the same. While the coach has it, the views see no key but `Ctrl` + `` ` ``, `Ctrl` + `Tab` and `Ctrl` + `+` /
  `-` / `0`, so ESC quits only from the views, and every other key types into the shell (the coach panel's section)
- drag the gap between the panels: move the split between the views and the coach, down to 400 points of views or 320 of
  coach; a double click puts it back at half each

The trace picks each session's channel by what its stream carries: power when watts exist; PACE for a run, walk or swim
carrying distance and time (per-second speed differenced by the same `core.Series` discipline the engine scores with,
pauses emitting nothing); heart rate otherwise. Heart rate draws in its own red on every sport, lifting included; power
and pace draw in the session's sport colour, and the ghost in the neutral grey.

A pace trace is drawn in pace itself, the samples staying SI until they reach the plot: its gridlines sit at round
paces, evenly spaced, stepping by the smallest round step (`Chart.pace_steps`) that keeps the axis to a readable few,
and faster sits higher, so "up is better" holds on every channel. A watch's GPS distance moves in steps of a few metres,
one or two seconds apart, so one second's speed swings between nothing and twice the pace held. The line therefore draws
each second as the mean speed over a window of ten of the stream's own distance moves, centred on it: about half a
minute on a watch, ten seconds on an erg, whose distance moves every second, and never under 5 or over 60 seconds. The
line alone is smoothed; the splits and every number read the stream itself. The axis spans the line's own paces: of the
samples moving faster than a third of the median speed, from the 2nd to the 98th percentile of speed, widened a little
at each end. What counts as a pause follows the recording, by the bound the engine reads it by
(`Series.recording_bound`): a step between samples longer than 10 seconds, or, where a phone or a watch saving power
records every ten or twenty seconds, longer than twice its usual step, never past 30 seconds. The heart rate beside the
pace breaks by the same rule. A pause, a stop and a pace outside that range are not drawn: the line breaks there rather
than running along the plot's edge. The detector's blocks shade behind whichever channel draws, and the ghost's
same-kind rule compares channels, so a pace session ghosts only against pace. A pace session also carries its SPLITS
panel on the right — the same `core.Series` rows the CLI's activity screen prints, segmented at the athlete's split
length (km or mile) with each row's pace in their units; long runs cap at what fits and say how many rows they hold
back. The plot narrows to leave the column clear, and a line wider than the column is cut to it with three dots; the
session's name is cut the same way to the room right of the heading, and the rows under it to the panel's width.

A swim whose rests analyze read from its laps (the `rests_from` it stored, never a reading of its own) is drawn from its
laps instead: every second of an interval at that lap's pace, and every rest a gap. Each repeat is a short bar at its
pace, as wide as its time (`Marks.repeat`), and a rest is the gap between two bars; no block is shaded and the blocks
layer leaves the layers row and the footer. Every set (two or more swims of one distance in a row, `Laps.sets`) is named
above the plot in the muted ink under a thin bracket as wide as the set, `9 × 100 m`, or `500 m` for a single swim, a
name wider than its set left out; the names follow the zoom and the pan. With heart rate on, its line runs over the bars
and the key names the bars by a square. Its right column lists the sets in the splits' place, headed by the pool's
length when analyze read one (`laps (pool 25 yd)`): each set's name and the rest inside it, then every repeat's pace
five to a line; a single swim's distance and pace on one line; each rest between sets on a line of its own; and last,
what the paces are per (`pace per 100 m`). Sets that do not fit are counted (`+2 more sets`). A swim read from its
stream instead, because its laps are not stored, would not read or mark no rest, says so in its heading
(`rests from its stream`), as `stride activity`'s `rests_from` does.

## The update chip

The window brings its data up to date with the engine's own sync: it runs `stride sync --json` (the `stride` its
launcher puts first on PATH, the one `Command("stride")` grant it already holds) in a task, so every view keeps drawing
while the run lasts, and gives it 30 minutes before the host kills it (`Sync.timeout_ms`). A JSON sync never waits out
Strava's read windows; it stops and says why, and the chip says so. A run that stored anything the views read (a new or
pruned activity, streams, descriptions, routes, laps, or a rescore) reloads every view as `R` does; one that brought
nothing leaves them as they are and only moves the age.

`U` runs it any time; the window also runs one when its first load lands and the last sync on record (`last_sync_epoch`,
the value `stride plan` reports as `data_freshness.last_sync`) is more than an hour old. A database that has never
synced runs nothing on its own. One run at a time: `U` while one runs does nothing.

The chip sits on the title row right of the wordmark, in a slot that ends a gap short of the first nav pill, or of the
coach chip while the window offers the coach panel (the coach panel's section); its words are cut with three dots to
that slot, so no state reaches the pills at any width. It is status only, not a button. Each state is a dot and plain
words:

| state                                                                                                                        | chip                                                                                                             |
| ---------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| fresh (nothing run since opening)                                                                                            | grey `synced 2 h ago` (`just now`, `N min`, `N h`, `N d ago`); `not synced yet` with no sync on record           |
| running                                                                                                                      | white `syncing...`, the dot breathing                                                                            |
| finished with new activities                                                                                                 | teal `synced just now`, a drawn middle dot, `2 new`, for a minute; then grey                                     |
| finished, nothing new                                                                                                        | grey `synced just now`                                                                                           |
| Strava's 15-minute limit (`rate_limited`, `budget_reached`, `list_rate_limited`, or the `rate_limited` error)                | coral `Strava limit, try in ~15 min`                                                                             |
| Strava's daily limit (`daily_cap_reached`, `list_daily_cap_reached`)                                                         | coral `Strava daily limit, try tomorrow`                                                                         |
| no Strava login (`not_authenticated`)                                                                                        | coral `run stride auth in Terminal`, naming `stride auth`                                                        |
| another sync holding the database (`sync_running`, `sync_lock_lost`, or a `database_error` naming a busy or locked database) | grey `already syncing`, and `already syncing, clears by 14:15` when the engine names the time the hold clears by |
| the 30-minute deadline passed (the host killed the run)                                                                      | coral `update timed out`; the views reload anyway, since the run may have stored activities first                |
| the host already running as many programs as it allows                                                                       | coral `busy, try again`                                                                                          |
| no Strava app credentials (`missing_client_creds`)                                                                           | coral `run stride setup in Terminal`, naming `stride setup`                                                      |
| Strava answered with an error (`strava_error`)                                                                               | coral `Strava error, try later`                                                                                  |
| a sync stop no row above names                                                                                               | coral `sync stopped: <stop>`                                                                                     |
| no `stride` on the PATH, a host that refused to start it, or a run that answered no envelope                                 | coral, that the command is not installed, could not be started or gave no answer                                 |
| any other error                                                                                                              | coral, the error message's opening clause in plain ASCII (`no network, try later` for `network_unreachable`)     |

The focus row carries the state (`sync_state`, one of `core.Bus.sync_states`) and `sync_new`, and `stride viz --json`
serves them as `focus.sync` `{state, new, last_sync}`, `state` `none` when no window has reported one or the focus row
is not live (a window killed mid-run leaves `running` behind, so the state is served only from a live row); `last_sync`
is read from the engine's config, so it answers with the window closed. Every view's footer key list names `U update`
and `Ctrl +/- resize`, and for three seconds after a `Ctrl +/-` or `Ctrl 0` press the scale the window now draws at
(`125%`) stands beside the chip, inside its slot.

## The coach panel

The coach panel (#821) puts the athlete's own Claude Code, Codex or Antigravity beside the views, on a terminal that
`stride-term` holds (`term/`, ADR 0027). One setting decides whether the window offers it:

```sh
stride config set coach_panel on     # offered whatever is installed
stride config set coach_panel off    # never offered
stride config unset coach_panel      # the default: offered when the window finds an agent
```

With nothing set, which is never stored, the window offers the panel when it finds Claude Code, Codex or Antigravity on
its PATH and not otherwise (`core.Bus.coach_offered`, the one rule the window, its settings view, `stride config` and
the capabilities read). Offered is not opened: the chip and the key are there, the panel stays closed, and no helper or
agent starts until the athlete opens it; the agent then runs on the athlete's own account. The window looks for an agent
once at launch and again on `R`, as a task, so its first frame never waits and the chip can appear a moment after it.
The search is the one a start makes (below), so an agent it finds is one a start runs. A window opened from the desktop
inherits a short PATH, and each launcher widens it before the window starts: the macOS bundle puts its own folder, then
`~/.local/bin`, `/usr/local/bin` and `/opt/homebrew/bin` before launchd's `/usr/bin:/bin:/usr/sbin:/sbin`; the linux
launcher puts its `bin`, `~/.local/bin` and `/usr/local/bin` before the desktop session's PATH; the windows launcher
puts its `bin` before the PATH Windows gives every program, which holds `%APPDATA%\npm` where Node's installer put it.
Claude Code's own installer, Antigravity's, Homebrew and npm on a system or Homebrew Node land in those folders; an
agent installed by a Node version manager (nvm, fnm, Volta, asdf) or under a custom npm prefix is on the terminal's PATH
and not the launcher's, so the window does not find it and offers the panel only with `coach_panel on`. A setting the
window cannot read, or one it does not know, offers nothing.

The window reads the setting at launch and on `R`, and publishes in its capabilities whether it offers the panel as
`coach_panel` (`on` or `off`), which `stride viz` serves; it publishes once it knows, after the search has answered when
the setting is unset. Not offered, the window is exactly the window without the panel: ``Ctrl+` `` does nothing, the
title row has no coach chip, no hint names it, a directive naming view 13 is refused as `view 13 unknown`, and no helper
starts. The grants for the helper and its port are declared either way, since declaring a facility does not use it. The
settings view shows the setting as a switch, `on` or `off`, with `, default` after the word while nothing is stored.

The first time an agent starts in the panel, a line above its hint says which agent runs and that it runs on the
athlete's account (`Claude Code runs here on your own account.`), until the panel closes; the window records in its own
table (`viz_state`, key `coach_told`) that it said it, so it says it once.

Offered, ``Ctrl+` `` opens the panel beside the views and closes it, and so does a click on the `coach` chip on the
title row: it wears Lucide's whistle beside its word (Icons), sits between the update chip and the first nav pill, or at
the content's right edge when the pills take a row of their own, and is filled as the active nav pill is while the panel
is open. A Control chord reads Control as it was when its key went down, from the order of the frame's key events, not
as it is when the frame ends: an idle window reads its input only a few times a second, and a quick ``Ctrl+` `` can land
whole between two of its frames. A directive naming view 13 opens the panel beside the view showing
(`INSERT INTO viz_directives (view, capture) VALUES (13, 'png')`); view 13 is not a tab and is not among the views
`stride viz` publishes. The views take the left of the window and the coach the right, half the width between the
window's edges each at first, with a 12-point gap between the two panels. The gap is the divider: dragging it moves the
split, a double click puts it back, and it stops where the views would be narrower than 400 points or the coach narrower
than 320. Both minimums fit side by side in the narrowest window the window lays out (980 points), so every scale leaves
each side its minimum. Opening the panel keeps the scale asked for (150% unless `Ctrl +/-` changed it, fitted to the
window as with the panel closed), so text is the same size on both sides of a toggle, and `Ctrl +/-` scales the views
and the coach together. The views reflow to the width left to them: on the default window at 150% each side gets 468
points, about sixty columns of the coach's terminal, and dragging the divider to the views' minimum gives the coach
about seventy; `Ctrl+-` or a wider window gives both more room. On a share too narrow for the wordmark, the update chip
and the nav on one row, the pills take a row of their own under the wordmark and the views move down under it.

One side has the keyboard, and every launch starts with it on the views. Opening the panel gives it to the coach and
closing it gives it back to the views; ``Ctrl+Tab`` moves it between the two, and a click on either panel gives it to
that panel. A directive's `pane` field does the same from the bus: `coach` opens the panel with the keyboard on the
coach, `views` gives it back (`stride viz show view=6 pane=coach capture=png`); it is refused while the panel is not
offered, and any other value is refused by name. A ring in the lit ink round the panel shows which side has it, the
coach's name is in the bright ink while it has the keyboard, and the terminal's cursor is a solid block then and a
hollow box otherwise. While the coach has the keyboard the views see no key but the window's own: ``Ctrl+` ``,
``Ctrl+Tab`` and ``Ctrl +/- 0``, so TAB, F, R and ESC go to the terminal and ESC quits only from the views. From the
coach the window's ways back, ``Ctrl+Tab``, ``Ctrl+` ``, the coach chip and a click on the views, always work. The mouse
works on both sides whichever has the keyboard. The views' hint line names the panel's keys after the view's own
(`Ctrl+Tab coach   Ctrl+` hide coach`, or `Ctrl+` coach` while the panel is closed), and while the coach has the
keyboard it names only those ways back and the key that hides the panel; a line wider than the room drops whole hints in
the footer's order (design rule 10), the panel's last. The coach's own hint line names, while it has the keyboard, that
keys type into the coach and, once the terminal is live, the paste chord, then the same ways back, which a narrow panel
never drops.

``Ctrl+Tab`` reaches the window on every system, macOS included: AppKit takes the chord for its key-view loop unless the
view with the keyboard claims it first, and the GLFW in the roc-ray release the window names claims it (roc-ray
issue #305). Both hint lines name the same keys on every system.

The coach steers the views beside it through the bus ("The coach's seat" below), so it can show the athlete what it is
talking about: the weeks view on the week it is discussing, a session's trace. While the panel is open the window reads
the bus four times a second on the wall clock, so a directive closes `applied` within a second of its write whichever
side has the keyboard, and one poll is out at a time. A directive moves the keyboard only through its `pane` field: a
view, a day or a session it names changes what the views show and leaves the keyboard where it was, so the athlete keeps
typing to the coach. The focus row reports the side with the keyboard as `pane` (`coach` or `views`, empty while the
panel is closed), which `stride viz --json` serves in `focus`.

While the coach has the keyboard, every other key goes to the terminal as xterm sends it (`src/viz/TermKeys.roc`). Typed
text follows the keyboard layout and is sent as UTF-8, characters outside ASCII included. Enter, Tab, Backspace and ESC
send their control bytes; the arrows, Home and End send CSI sequences, or SS3 while the program has set cursor keys
mode; Insert, Delete, Page Up, Page Down and F1 to F12 send xterm's sequences; Shift, Alt and Control on those keys are
xterm's modifier parameter (`ESC [1;5C` for Ctrl+Right); and a Control chord sends its control code, so Ctrl+C
interrupts (the helper starts the shell with every signal at its default, whatever its own launcher ignored). A press
the window system reports a character for sends that character whatever modifiers are held, so AltGr (which GLFW reports
as Right Alt, and Windows as Control with Right Alt) types `@ { } [ ] \ | ~ €` on the layouts that put them there, and
Option on macOS composes text as it does in Terminal.app by default. Alt on a key that composes nothing sends ESC before
the character the key types on a US layout, shifted as Shift shifts it (`ESC !` for Alt+Shift+1); on macOS Alt is never
that prefix. A Control chord takes its code from the character the athlete's keyboard layout types on the key, as a
terminal does, so Ctrl with the key that types z sends 26 on QWERTZ as on QWERTY. roc-ray names a key only by its
position, so the helper asks the system for the active layout a few times a second and sends what it types on each key
in every grid's header (`term/src/protocol.zig`): macOS through its input sources, reading a letter key that types no
ASCII letter as its US letter when its Control layer names a letter and no other key types that one, and Windows through
the layout of the foreground window's thread, reading a letter key by its virtual key. A layout whose letters are
outside ASCII, as Cyrillic, Greek and Hebrew ones are, keeps the Latin letters there, so Ctrl+C still interrupts, and
any other key the system names no ASCII character for takes its US character. Linux answers nothing, since the layout
lives in the display server; there the window learns a key's letter from the athlete's typing once it has seen the key
type the same letter twice, each time the only press and the only text in its frame, and until then the key takes its US
letter. Command chords on macOS and Super chords elsewhere stay the window's, and so do Control with the window's keys
(by position) unless Right Alt is held with it, but for paste: Cmd+V on macOS and Ctrl+Shift+V elsewhere, on the key
that types v under the layout (so on macOS's Dvorak - QWERTY Command layout Cmd+V is the key that types v, not the one
that is V while Command is held), read the clipboard (the window's `ClipboardRead` grant) and send it as xterm pastes,
with ESC and the control characters a terminal acts on replaced by spaces, framed by `ESC [200~` and `ESC [201~` while
the program has asked for bracketed paste, and with each newline sent as Enter otherwise. The helper reports both modes,
bracketed paste and cursor keys, in its grid's header. roc-ray reports a key's press and release but never its repeat,
so the window repeats a held key itself at GNOME's default keyboard settings: the first repeat 500 ms after the press,
then one every 30 ms. Keys typed while the terminal starts wait for it, and what was typed goes to the helper one
request at a time, at most 16 KiB and never splitting a bracket or a key's sequence, so the shell receives it in order.
A request the helper does not take drops what was queued behind it, but a paste whose opening bracket went out is still
closed, so the program does not read later keys as pasted; the header's chip says `a paste was cut short` or
`typing was lost` and why until input lands again, and `nothing pasted` and why when the clipboard holds no text. Past
its two directories a launcher may name two test seams, and no packaged launcher passes either: `--paste-file=<path>`, a
file under the launch directory whose text, read at launch, paste sends in place of the clipboard, so a test pastes
without touching the system's clipboard; and `--pointer=<script>`, which puts the pointer over a cell of the coach's
grid on the host cycles it names, with the left button held or the wheel turned there (`UpdateCoach.pointer_script_of`),
so a test clicks and scrolls without a mouse. roc-ray passes on only the text an input method commits: composed input
arrives, but what is being composed is not shown while it is typed.

The helper keeps the terminal's history, at least `scrollback_lines` rows above the screen (`term/src/protocol.zig`),
and the panel scrolls back through it. The mouse wheel over the grid, whichever side has the keyboard, moves it three
rows a notch, and Shift+Page Up and Shift+Page Down a screen at a time while the coach has the keyboard; the rows shown
stay on the text being read while new output arrives, and any key, paste or click sent to the program brings the live
screen back, as Shift+Page Down or the wheel does on reaching it. A thin scrollbar in the gutter right of the grid shows
where the rows shown sit in the history once any row has scrolled off, and the hint line says how far back the panel is
and how to return. The wheel goes where a terminal sends it (`TermKeys.wheel`): a program that asked for mouse reports
hears it as wheel presses at the cell under the pointer, in SGR's form or X10's; a full-screen program on the alternate
screen, which keeps no history, hears it as three up or down arrows a notch unless it turned alternate scroll (mode
1007) off, and the hint line then says the wheel goes to the program and Shift+Page Up and Page Down go to it too. A
notch is one unit of the wheel's delta, the step a mouse wheel's click reports and the unit a trackpad reports fractions
of. The window reads the wheel once a frame as the sum of every scroll event since the frame before, and the whole sum
counts (`TermKeys.spin`): a fast turn brings several notches in one frame, the fraction short of a notch waits for the
next, and a turn the other way or the pointer leaving the panel drops it. One frame takes at most the notches whose
three rows fill the panel's screen, so no frame moves the history more than a screen and a flick sends a program no more
than a screen's worth of reports; past that, the rest of the turn is dropped. Each report is one notch, as a terminal
that does not amplify the wheel sends it; how far a report moves is the program's choice (Claude Code moves a few lines
a report, times its own `CLAUDE_CODE_SCROLL_SPEED`, and speeds up on a fast spin). The window asks the helper for the
rows it shows (a want names the scrollback row), and the helper reads them without moving its live screen.

A left click on the grid goes to a program that asked for mouse reports, whichever side has the keyboard
(`TermKeys.click`): the press at the cell under the pointer and the release where the pointer is when the button comes
up, at the nearest cell if it has left the grid, so the program never holds a button that was let go; SGR's form ends a
release with `m`, X10's writes it as button 3. A click that gives the coach the keyboard reaches the program in the same
frame, so a button the program draws works on the first click, and the hint line says the mouse goes to the program
while it has asked for reports. Nothing goes for a press on the header, the hint line, the padding or the divider, while
the program has asked for no reports, or while the panel shows rows of the history, whose cells are not the ones the
program drew there; nor for the release of such a press. Motion with the button held, which modes 1002 and 1003 ask for
and a drag that selects text in Claude Code needs, is not sent: the helper's modes byte carries the four mouse modes (9,
1000, 1002, 1003) as one bit, which cannot tell a program that wants motion from one in mode 1000, which reads none. For
the same reason a program in mode 9, which asks for presses alone, hears the releases too. The right and middle buttons
send nothing.

The window keeps whether the panel is open and where the split is in its own table, `viz_state` (keys `coach_open` and
`coach_split`), written in one transaction when the panel opens or closes and when a drag or a double click settles the
split, and read at launch; one save is in flight at a time, and a change made meanwhile is saved when it answers, so the
last change is the one kept. A save that fails leaves the layout on screen as it is, says `layout not saved` and why in
the header chip, and leaves its reason and time in the same table, which `stride viz` serves as
`coach_panel_error_known`, `coach_panel_error` and `coach_panel_error_at` until a later save succeeds. The table is the
athlete's layout, not training judgment, so it is not in `config`: deleting it, or a value it cannot read, opens the
panel closed at the default split next launch.

The first time the panel opens, the window starts the helper: `stride-term` from the PATH when the PATH holds one, which
it asks with `command -v` through the `sh` grant, and otherwise the build `just term` leaves at
`term/zig-out/bin/stride-term` under the launch directory. The macOS and linux launchers put the package's own helper
first on the PATH (docs/packaging.md), so a build left under the home, their launch directory, never shadows it. It
creates a 128-bit token from `/dev/urandom` (through the `sh` grant), passes it in the helper's environment, and
launches the helper with the sixteen loopback ports from 47821 to 47836 its `TcpConnect` grants name and the size the
panel's grid holds. The helper listens on the first of those ports no other program holds and names it in its ready line
and its session file, where the window reads it, so two windows from different homes, or a test run beside the athlete's
own window, each start a helper of their own; when all sixteen are held the panel says so. Setting `STRIDE_TERM_PORT` to
one of those ports where the window is launched pins the helper to it, for debugging with a port known in advance. A
session file another window left (`~/.stride/term-session`) is reused instead when it names this protocol and one of
those ports and the helper runs the very program this window would start, which the window that launched it records in
`~/.stride/term-program`. A helper running another program, or with no record of one, is sent nothing and left to exit,
and a new one is launched once it has; when it outlasts ten seconds, the window that started it still runs or another
window is still connected to it, and the panel says to close that window. So the chip never names one program while
another runs. Either way the window connects over TCP, sends a hello with a fresh nonce and without the token, and sends
the token, or anything else, only to a process that answers with HMAC-SHA256 of the nonce keyed by the token (`Digest`,
held to FIPS 180-4's and RFC 4231's vectors). It keeps that one connection while the terminal is live, open or closed: a
task waits on it for the helper's next frame, and the window keeps one want out for the rows it shows, which the helper
answers with a grid as soon as the terminal has changed, so a new screen arrives when it is made rather than when the
window next asks. Keys, wants and resizes go out one write at a time, in the order they were made. Resizing the window
or dragging the divider resizes the terminal to the rows and columns of the panel's cells once the new size has held for
200 ms, so a drag resizes it once, when it stops.

The helper lives as long as the window that started it, however long that window goes without sending anything
(`term/src/protocol.zig` states the rule). Frames stop or slow whenever the system says so: the window minimized,
covered or unfocused, macOS napping it, the machine asleep. The helper therefore does not count the window's silence: it
watches the window's process, the one that ran its launch, and ends only once that process has ended, no connection that
showed the token is open, and the last one closed its idle time ago (`idle_ms_default`), removing its session file and
ending the program on the terminal and everything it started. A window that quits or crashes closes its connection with
it. A second window that reuses the helper keeps it running by its open connection once the first has closed.

A terminal that fails to start says why in the panel, in the helper's own sentence when it gave one (every port held by
another program, say); when the program on the first port is a stride-term from another release, which answers this
window's hello with a refusal naming its own protocol, it names that helper's protocol and how to stop it. A helper lost
while the window runs (killed, or crashed) leaves the panel saying so in words: that the coach's terminal stopped and
why, and that hiding the panel and showing it again (``Ctrl+` `` twice, or the coach chip twice) starts it again, where
the coach picks up its last conversation unless `coach_resume` is off (`Term.lost_text`). The words are drawn in the
panel's ink and the pill says `stopped` beside its coral dot. Showing the panel on a stopped terminal starts a new
helper, reading `coach_agent` and `coach_resume` afresh, so the agent resumes as it does at a launch. `src/viz/Term.roc`
is the only code that talks to the helper.

The terminal runs the coach the athlete chose (`src/viz/Agent.roc`):

```sh
stride config set coach_agent claude   # Claude Code; codex for Codex, agy for Antigravity, shell for the system shell
stride config unset coach_agent        # whichever agent the window finds
```

`stride config set` takes `claude`, `codex`, `agy` or `shell` and refuses anything else. Each start of the terminal
reads the setting afresh and asks the window's PATH, with `command -v` through the `sh` grant, which of `claude`,
`codex` and `agy` it holds; the packaged launchers put `~/.local/bin`, `/usr/local/bin` and, on macOS,
`/opt/homebrew/bin` on that PATH, since an app opened from the desktop inherits a minimal one. With no setting the
window runs Claude Code when it finds it, then Codex, then Antigravity, and otherwise the system shell (`sh -i`), which
first prints how to install one of them or keep the shell. With `shell` it runs the shell and says nothing. An agent the
setting names and the PATH lacks starts nothing: the panel says so in its place, with the agent's install command and
how to choose another; closing and reopening the panel starts it again. The install commands are
`npm install -g @anthropic-ai/claude-code` for Claude Code, `npm install -g @openai/codex` for Codex, and for
Antigravity's CLI the installer its [getting started page](https://antigravity.google/docs/cli/getting-started) gives:
`curl -fsSL https://antigravity.google/cli/install.sh | bash` on macOS and linux, which puts `agy` in `~/.local/bin`,
and `irm https://antigravity.google/cli/install.ps1 | iex` in PowerShell on Windows, which puts it under
`%LOCALAPPDATA%\agy\bin`. A setting the window cannot read (the database refused the query, or the row holds no text) or
one it does not know starts nothing either and says why: only an absent setting lets the window choose, so a choice of
the shell is never replaced by an agent.

An agent starts in `~/.stride/coach`, created at its first start, so its own record of past sessions there belongs to
the coach and to no project. Its first prompt, held once in `Agent.first_prompt`, asks it to coach with the stride
skill, to run `stride doctor --json` and `stride summary --json`, and to greet the athlete in a few lines with where
their training stands. Antigravity takes it by `agy -i`, which its CLI reference describes as running "an initial prompt
interactively" and continuing the session. The coach reads the coaching skill of the window's own release, so the
window, its command and the coach's instructions always agree. Launched from a checkout (`just viz`), whose root holds
`.claude-plugin/plugin.json` and the skill, the window passes Claude Code `--plugin-dir <checkout>`, which loads the
plugin for that session only, and the first prompt names the skill's file for any agent to read. A package carries the
plugin of its release (the three manifests and `skills/stride/`), and its launcher replaces `~/.stride/plugin` with it
at every launch, removing any file an older release left (docs/packaging.md); launched from a package, the window passes
`--plugin-dir ~/.stride/plugin` and names `~/.stride/plugin/skills/stride/SKILL.md` the same way (`Agent.plugin_root`).
A checkout wins over the seeded copy. Both lie inside the folder every agent's line grants (below), so reading the skill
and its references asks nothing. Claude Code's
[plugin loading reference](https://code.claude.com/docs/en/plugins/loading) says a `--plugin-dir` plugin "replaces a
same-named installed marketplace plugin" silently for that session, so an athlete who also installed `stride` from the
marketplace gets the window's copy in the panel and keeps the marketplace's everywhere else; only managed settings that
name the plugin, or a settings entry `"stride@inline": false`, keep the marketplace copy. Codex and Antigravity read the
file the prompt names. A window with neither a checkout nor a seeded copy passes no plugin, and the agent uses the
plugin the athlete installed (`/plugin marketplace add eschizoid/stride` in Claude Code,
`codex plugin marketplace add eschizoid/stride` and `codex plugin add stride@stride` in Codex). Each agent signs in with
its own login in the athlete's home, as in a terminal; the window never reads those credentials. When an agent ends with
a code other than 0, the terminal keeps what it printed and adds how to choose another coach. The agent is the helper's
child on its terminal and never the window's, so the window declares no program for it; while the panel is not offered
nothing starts, and the window asks its PATH only whether an agent is there.

The pill right of the panel's `coach` names what runs (`claude code`, `codex`, `antigravity` or `shell`), and its dot
says how it is doing in the colours doctor's verdicts wear on the health view (`Health.verdict_c`): teal, doctor's
sound, while the agent runs and has drawn its screen; gold, attention, while stride-term or the agent is starting;
coral, a problem, once it has stopped. A problem is the state the athlete has to act on, so the pill also says it in
words after a drawn middle dot: `codex · stopped` when the terminal stopped, `codex · not installed` when the agent the
setting names is not on the PATH, `codex · exited with code 1` or `codex · ended on signal 9` when the agent ended.
Until input lands after a refusal the words say why it was lost instead (`typing was lost`), and the dot keeps the
state.

Every agent's start, fresh and resumed, lets the commands the coach runs write `~/.stride`, the folder that holds the
database and the coach folder, so they may write the database without the athlete widening the agent's sandbox. SQLite
keeps a WAL database's `-wal` and `-shm` files beside it and creates or writes them to open and to change it, so a
sandbox that lets the agent write only the coach folder leaves `stride` unable to open the database
(`unreadable_database`) or, once those files exist, unable to change it (`database_error`, `ReadOnly`), while the
window, outside the sandbox, reads it as usual. Each agent documents the one-folder grant:

- Codex's [command reference](https://developers.openai.com/codex/cli/reference) describes `--add-dir` as granting
  "additional directories write access alongside the main workspace", and advises it rather than
  `--sandbox danger-full-access`; a fresh start takes it. A resumed session restores the permissions it saved, and Codex
  replaces its saved writable folders only from the `sandbox_workspace_write.writable_roots` setting, which its
  [configuration reference](https://developers.openai.com/codex/config-reference) lists as the "additional writable
  roots" of `workspace-write`, and never from `--add-dir`. So `codex resume --last` takes
  `-c sandbox_workspace_write.writable_roots=['<folder>']`, the folder as a TOML literal string, which keeps Windows'
  backslashes. The grant applies under `workspace-write`, the sandbox the athlete's own setting chooses; the panel does
  not choose one. That sandbox keeps the network off unless config turns it on; the coach folder's rules, below, run
  stride outside it, so `stride sync` reaches Strava once the athlete trusts that folder.
- Claude Code takes the grant from the settings file the panel names by `--settings`, not from `--add-dir`: an
  interactive `--add-dir` for a folder its workspace trust does not cover asks the athlete to trust it first, at every
  start, since the answer holds for that session only. Its
  [settings reference](https://code.claude.com/docs/en/settings-reference) names `sandbox.filesystem.allowWrite`, the
  paths beyond the working directory its Bash sandbox, off until the athlete turns it on, lets commands write, with a
  leading `/` for an absolute path; the file gives it `~/.stride` and nothing else. Its
  [permissions page](https://code.claude.com/docs/en/permissions) writes an absolute path in a `Read` rule after `//`,
  and a Windows path in the POSIX form it matches (`C:\Users\a` as `/c/Users/a`), so the file allows `Read` of the
  plugin's folder and the window's captures folder. Claude Code's sandbox runs on macOS and linux; on Windows the file
  carries no sandbox setting. The panel never answers or suppresses a trust question and never writes Claude Code's own
  record of trusted folders, so the one question about the coach folder itself, asked at its first start, stays.
- Antigravity's [CLI reference](https://antigravity.google/docs/cli/reference) describes `--add-dir` as adding "a
  directory to the workspace", and its [terminal sandbox](https://antigravity.google/docs/sandbox) mounts the
  workspace's folders read-write. Both lines take it.

When the command sees the database and cannot open or change it, it asks whether it may create a file in that folder;
when it may not, the error says so and names the one-folder grant, never full access.

The coach runs stride's own commands without asking, and asks for everything else as the agent always does. No mode that
skips the agent's prompts is used, and the athlete's own settings files are never written: the window writes one file of
rules for the agent it starts, beneath the coach folder, before every start (`Agent.grant`), so a newer Stride's rules
replace an older one's. Three kinds of Stride command always ask, held once in `Agent.asked`: `stride auth` and
`stride setup`, which store the Strava credentials, and `stride config set` or `stride config unset` of one of them
(`ConfigKeys.credential_keys`, which the engine's own credential classes are held to). Each is asked behind a leading
`--json` or `--human` too, since Stride reads those before its command. Everything else Stride does, reads and the
coach's writes alike (`stride plan add`, `stride complete`, `stride skip`, `stride rate`, `stride sync`, a person's
`stride config set`), runs without a prompt. Steering the views is `stride viz show`, so it runs without one too; it
writes one row of the bus with every value checked first, and refuses a setting the settings view does not write, every
credential among them. A raw `INSERT` through `sqlite3` is not a Stride command, so it still asks. The rules match the
command as the agent writes it, so they are a convenience and not a boundary; each agent's documentation says so of its
own rules.

- Claude Code: `--settings <file>` names `~/.stride/coach/.claude/stride-permissions.json` on both lines. Its
  [CLI reference](https://code.claude.com/docs/en/cli-reference) says the file's lists merge with the athlete's own
  settings, and its [permissions page](https://code.claude.com/docs/en/permissions) that rules from every settings level
  and the command line combine, that only the allow rules in a folder's `.claude/settings.json` wait for workspace
  trust, and that ask rules win over allow rules. The file allows `Bash(stride *)`, which matches every stride command
  and the bare one, and asks before the commands above. On Windows it also names `stride.exe` and Claude Code's
  PowerShell tool, which is on by default there (`Platform.stride_names`, `Platform.claude_shells`). A plugin carries no
  permission rules, so `--plugin-dir` cannot.
- Codex: the [rules page](https://developers.openai.com/codex/rules) says Codex reads every `.rules` file under
  `.codex/rules` of a project it trusts, that an `allow` prefix rule runs the command outside its sandbox without
  prompting, and that `prompt` wins where both match. The window writes `~/.stride/coach/.codex/rules/stride.rules`: an
  allow for `stride`, and prompts for the commands above. Outside its sandbox stride can write the database and reach
  Strava and Open-Meteo, so `stride sync` needs no approval either. Codex asks once whether to trust the coach folder;
  until the athlete says yes it reads none of the folder's rules and asks as before. Its sandbox keeps `.codex`
  read-only to the commands it runs, so the coach cannot rewrite its own rules.
- Antigravity: its [permissions page](https://antigravity.google/docs/permissions) reads rules only from the athlete's
  own `~/.gemini/antigravity-cli/settings.json`, which covers every folder they run it in, and it has no flag or folder
  file for one session. The panel grants it nothing and it keeps asking. An athlete who wants stride to run without a
  prompt everywhere can add an allow rule for it there, such as `command(regex:stride( .*)?)` (Windows shells match a
  whole line, so the page advises a regex), with ask rules for the credential commands above.

The coach remembers. The first start of an agent in `~/.stride/coach` begins a new conversation with the first prompt
and leaves a marker there (`.started-claude`, `.started-codex`, `.started-agy`); every later start reopens the coach
folder's last conversation as it was left and sends it nothing, unless the coach's instructions changed since that
conversation read them (below). The athlete finds what they were reading, and the coach waits for their next message
without reading the skill or running a command again. The last conversation is each agent's own, and each keys it on the
folder the agent starts in, so it is the coach's and never a project's. None of the three needs a prompt to resume, and
each opens the conversation interactively:

- Claude Code: `claude --continue`, with the plugin and the settings file that holds its grants. Its
  [CLI reference](https://code.claude.com/docs/en/cli-reference) lists `claude -c` as continuing the "most recent
  conversation in current directory", beside `claude -c -p "query"` for a scripted turn, and its
  [sessions page](https://code.claude.com/docs/en/sessions) says `--continue` "reopens the most recent session in the
  current directory" and that `--plugin-dir`, `--add-dir` and `--settings` are not restored and are passed again.
  Finding none, it prints `No conversation found to continue` and exits with 1 instead of starting one. A resume that
  ends with a code other than 0 within 15 seconds of its start is taken for that, and the panel starts a new
  conversation with the first prompt, so the athlete is greeted, saying on the terminal that it
  `could not resume a conversation here` and the code; a resumed conversation that ends with an error later keeps its
  error on the terminal and is not replaced.
- Codex: `codex resume --last`, with the folder grant through `-c`. Its
  [command reference](https://developers.openai.com/codex/cli/reference) says `--last` skips the picker to "resume the
  most recent chat from the current working directory". Finding none, it starts a new session itself, which waits empty,
  without the greeting: nothing outside Codex tells the panel that it found none.
- Antigravity: `agy --continue`, with the folder grant. Its
  [resume guide](https://antigravity.google/docs/cli/commands/resume) says `--continue` resumes "the single most recent
  conversation associated with your active workspace", which it looks up by the absolute path of the folder it starts
  in, and that it "starts a fresh session for that workspace" when there is none or it was deleted; that session waits
  empty too. Its [CLI reference](https://antigravity.google/docs/cli/reference) gives a first prompt only through `-i`,
  and the resumed line passes none.

A first start that fails, ending with a code other than 0 within those 15 seconds, saved no conversation, so it removes
the marker it wrote and the next start begins a new conversation with the greeting.

A resumed conversation keeps the instructions it began with. Each agent reads the skill's file when it first uses it and
keeps that text in the conversation, and none reads it again because the conversation was reopened. So the marker holds
the mark of the skill the conversation last read (`Agent.skill_mark`: SHA-256 over `SKILL.md` and each reference file it
links), and the window computes the mark of the skill it hands the coach now. A resume never sends the conversation
anything, whether the two agree or not: reopening the panel after an update looks like reopening it on any other day.
The note travels in the engine's own answers instead. The window starts every agent, on every system, with three
variables: `STRIDE_COACH_SKILL`, the skill's file; `STRIDE_COACH_MARK`, its mark; and `STRIDE_COACH_MARKER`, the
marker's path (`core.Bus.coach_skill_var` and its neighbours). The commands an agent runs inherit them: Claude Code and
Antigravity run commands in the environment they were started with, and Codex's default `shell_environment_policy`
passes on every variable but those whose names hold `KEY`, `SECRET` or `TOKEN`. While the marker holds another mark,
every answer the engine gives the agent carries a `notice` beside `data` or `error` in its envelope, and the same
sentence on stderr, so an answer piped to a filter still shows it: the update changed the coaching instructions since
this conversation last read them; read the file it names again, and the files it links, before answering
(`Output.coach_notice!`). The agent therefore learns of the change in the first answer it reads from the engine, which
is when the instructions start to count, and an athlete who reopens the panel several times without asking anything
leaves the notice waiting. The first command that carries it records when, in a file beside the marker
(`.started-<agent>.notice`); every command for ten minutes after carries it again, so a turn that drops one answer sees
the next, and the first command after that writes the mark to the marker and carries none. The engine cannot see whether
the agent read the file, so an agent that ignored the notice for those ten minutes is not told again for that update: it
goes on coaching from the instructions its conversation already holds, as it would have without the notice, until it
reads the skill again of its own accord, its conversation is compacted, or a new conversation starts. The next update
that changes the instructions still reaches it, since its mark differs from the one the marker then holds and starts a
new notice. A fresh conversation's marker takes the mark it starts with, so it is never told. Because the mark is the
skill files' own, two builds that carry the same instructions share it whatever version they report, and an update that
leaves the skill alone tells nothing. A window that hands no skill knows no mark and never tells, and a command run
anywhere without the variables answers as it always has.

A new conversation the athlete starts inside an agent, with the agent's own command for one, is its last conversation
from then on, and so is one they start by hand in `~/.stride/coach` itself, since each agent finds the folder's most
recent conversation and not the panel's. To start every coach fresh instead:

```sh
stride config set coach_resume off     # each start begins a new conversation
stride config unset coach_resume       # resume again (the default)
```

`stride config set` takes `on` or `off` and refuses anything else; a value the window cannot read resumes, so a failed
read never loses a conversation. With resuming off the marker is still written, so turning it back on resumes the
conversation the coach last held. The marker is named for the agent, so choosing another agent and then the first again
reopens the first one's last conversation. A second window that opens the panel while a helper runs the coach reuses it,
as above, so the two windows show one running conversation and never start a second agent on it: the command line it
would start is the same whether the agent resumed or not, since the choice is made on the terminal at the agent's start.

On Windows the window asks its questions through its `powershell` grant, since Windows has no `sh` of its own. It tells
the systems apart by asking `uname -s` through `sh` (`Platform.system!`): Darwin is macOS; an answer from Git for
Windows' sh (MINGW, MSYS or CYGWIN) or busybox-w32 (Windows_NT), or no `sh` to run at all, is Windows; anything else is
linux. A `sh` that runs and fails, or answers too late, keeps the linux and macOS path, and a start that then fails says
so. On Windows the token and nonces come from Windows' random number generator; `Get-Command -CommandType Application`
answers whether the PATH holds a `stride-term`, which wins as it does elsewhere, and otherwise the window runs
`term/zig-out/bin/stride-term.exe` under the launch directory when there is one, each by the name its `Command` grant
gives it; `Get-Command` also finds the agents, an `.exe` or the `.cmd` an npm install leaves and never a `.ps1` an
execution policy may refuse. An agent runs through a PowerShell script that does what the `sh` script does elsewhere,
and runs an npm install's script with node itself, so cmd.exe never reads its arguments (a checkout path may hold `&`,
`^` or `%`); the shell is PowerShell; and a helper from another release is ended with `Stop-Process -Name stride-term`.
The helper holds the terminal on a ConPTY (`CreatePseudoConsole`) and runs the agent in a job that ends every process in
it when the helper hangs up or ends, as ADR 0027's update states.

The panel wears the views' chrome: the same rounded panel, a header with a prompt mark, the coach's name and a chip in
the update chip's style naming the terminal's state, and a hint line at its foot. The grid is drawn in JetBrains Mono,
one cell per character at 12 px on a 17 px line, in Theme's colours: the sixteen ANSI colours are Theme tokens
(`Theme.term_ansi`, held to its colours by an expect), text with no colour of its own is the muted ink, bold the bright
ink and faint the faint ink, on the panel. A 256-colour or truecolour value is drawn as sent. Inverse arrives swapped
from the helper. Underline and strike are lines under and through the cell, and bold is the face drawn twice half a
pixel apart, the face having one weight; italic draws upright. Printable ASCII and every character past it the window
loads (Typography, below) are text in the face, each in its cell. A box-drawing character (U+2500 to U+257F) is drawn as
line segments, light, heavy, double, dashed, rounded and diagonal, and a block element (U+2580 to U+259F) as filled
boxes and shades, so frames and bars meet across cells. Any other character is drawn as a hollow box, two cells wide for
a wide character, so a glyph the font lacks always shows.

An emoji is drawn in colour (`src/viz/Emoji.roc`). A character Twemoji has a picture of is drawn as that picture in the
cells the terminal gave it when it is wide, when the program followed it with U+FE0F, which asks for its emoji
presentation, or when the data face draws it neither itself nor through a stand-in (Typography, below). 📁 🧠 ⚡ 🔢 📊
💰 in a status line are six pictures in two cells each, ⚡ among them though the face carries it. ❤️ ☀️ ⛰️ ⏱️ 🏋️ in a
coach's line are pictures in the one cell each the terminal gives them, as is a bare ☀ the face lacks. A bare ❤ or ⏱,
which Claude Code prints as marks, keeps its stand-in, and ✔, © and the digits stay text. The text after a picture keeps
its column, since the picture's cells are spaces in the row's text. The picture is the largest square of whole device
pixels inside its cells, centred, so a wide emoji is as wide as its two cells and a narrow one as wide as its one cell,
centred on the line where the text's middle is, at every text size and display scale, never stretched and never smeared
across a pixel. The pictures are one atlas, `img/emoji.png`: every Twemoji picture of a single code point, private-use
ones left out, each at 48, 24 and 12 pixels square, a picture drawn from the smallest copy no smaller than the square it
fills, so no copy is shrunk to half its size or less. `tools/emoji-atlas.sh` builds it and its table,
`src/viz/EmojiSet.roc`, from the Twemoji release its header pins by commit and hash; the build and the window never
download it. The window reads the atlas from `img/` as it reads every image, on a task the panel's first start spawns,
so a window whose panel never opens never reads it and its frames never look for an emoji. Until it is read, and when it
cannot be, every emoji draws as it would without it.

A cell drawn as a picture keeps its background, its underline and its strike; the cursor's block lies under the picture
and the hollow cursor over it; a faint cell's picture is drawn at the dim opacity, and a hidden cell, its ink its
background, shows none. An emoji Twemoji lacks keeps the hollow box. The grid carries one code point per cell, the first
of what the program printed there, and flags a cell whose code points include U+FE0F (`term/src/protocol.zig`,
`Flag.emoji`). libghostty-vt, with grapheme clustering (mode 2027) off as programs leave it, gives each emoji of a
sequence its own cells and attaches the zero-width ones, keeping U+FE0F only after an emoji, so a family joined by
U+200D is its people side by side, a hand and its skin tone are the hand and the tone's swatch, a flag is its two
regional indicators' letters, a character followed by U+FE0F stays the one cell it was, and a keycap is its digit.
Nothing in a sequence moves the text after it, since every cell is drawn where the grid puts it.

Windows draws them the same: an agent's output passes through ConPTY to the helper unchanged, and
`tools/viz-emoji-windows.ps1` holds the cells the packaged helper serves for a status line, 🔥🔥, 中文, a hand and its
tone, a flag, a family and ❤️ printed by an npm stand-in there, and captures the panel through software OpenGL at 150%
and 100%. libghostty-vt, in a debug build for Windows, loses the second of two wide characters it prints from one run,
so a debug build of stride-term there hands the terminal each run in pieces that never hold two wide characters side by
side (`term/src/feed.zig`); the release build the packages carry prints them whole, and a test of the library in each
build fails the day either changes.

`sh tools/viz-term.sh <stride> <window> <stride-term> [capture dir]` (`just viz-term`) runs the real window against the
real helper in a fake home: on a PATH of the system's folders, the panel unset with no agent there and off with a
stand-in agent there refusing view 13 and starting nothing, and unset with the stand-in offering the panel and starting
nothing; a program holding one port hearing the challenge and never the token while the window's own helper starts on
another, a held port `STRIDE_TERM_PORT` pins the helper to starting none, the panel opened by a directive starting the
helper at its grid's size and keeping it past its idle time while the window runs, a shell on it (`coach_agent shell`)
running `ls --color`, `git log --color` and a printf of box drawing, blocks, the ANSI colours, a 256-colour bar and a
truecolour gradient, the window typing into the shell from scripted keys and text (non-ASCII text, a line edited with
Left and Backspace, Ctrl+C interrupting `sleep`, a held Backspace repeating, a two-line paste run as typed lines and
framed for a script that set bracketed paste), a window reopened at a wider split resizing the running terminal as
`stty size` reports, and the helper gone with its session file once the window is. It then runs the coach's agent with
the window's PATH narrowed to the system's directories and its own, where it stops if a real `claude`, `codex` or `agy`
sits, and stand-in agents in place of the real ones, so no AI program runs and nothing reaches the network: Codex named
and missing starting nothing, no agent found running the shell with its install note, a stand-in `claude` started in
`~/.stride/coach` with the plugin and the first prompt, running `stride doctor --json` and `stride summary --json`,
greeting and echoing a typed line, then started again resuming with `--continue` and no prompt, running nothing and
echoing the next typed line, over an empty marker and again after a reference file of the skill changes resuming with no
prompt, the stride command it runs carrying the notice that names the skill's file, and after the notice's time carrying
none, the same quiet resume after its helper is killed and the panel hidden and shown, a resume it refuses for want of a
conversation followed by a new one with the first prompt and the reason, a window launched outside a checkout handing it
the plugin seeded in `~/.stride/plugin` and naming that copy's skill, and `coach_resume off` starting a new one, a
stand-in `codex` chosen and opened at once after that window quits, starting a new helper once the one running Claude
Code has exited rather than reusing it, with the first prompt and no plugin flag, then started again resuming with
`resume --last` and no prompt, after an update with no prompt and the notice, and after its time with none, a stand-in
`agy` chosen, starting with its first prompt by `-i` and no plugin flag and started again resuming with `--continue` and
no prompt, after an update with no prompt, no `-i` and the notice, and after its time with none, an agent that fails at
its first start leaving its words, how to choose another and no marker, and a `coach_agent` row the window cannot read
starting nothing. With a capture directory the window runs on the display and writes a PNG of each state; without one it
runs headless. Paste reads a file the window's `--paste-file` argument names, so no run touches the system's clipboard,
and a program on the port answering as a protocol-1 helper proves the window asks it the challenge and sends it no
token. `just viz-bus` opens the window with the panel kept open, reads `coach_panel` back through `stride viz`, checks
the helper was asked for the panel's size, captures a view beside the panel, and, with the keyboard on the coach, writes
directives at different points of the window's poll and fails unless each closes `applied` within three quarters of a
second of its write, that a directive's day on the weeks view leaves its Monday in the focus row's `week`, and that the
keyboard is still the coach's. Headless, the window's frames are unpaced and the wait is the poll's period and the
database's busy waits, which three quarters of a second separates from a once-a-second poll; on a display the idle
frames add to it, and the expect under `bus_period_ms` holds that sum inside a second.

## Running it

```sh
just viz          # opens the window
just viz-check    # type-check only, no window
just viz-test     # the window's pure expects, the label gate among them
just viz-app      # installs ~/Applications/Stride.app
```

## Installing the released app

The one-line installers in the README install the app as well as the command: `install.sh` on macOS and linux x86_64,
`install.ps1` on windows. Each asks first, or takes `STRIDE_INSTALL_APP=1` (or `0`) in advance, checks the package
against the release's `SHA256SUMS.txt`, and puts it in a per-user folder: `~/Applications/Stride.app`,
`~/.local/share/stride-app` (under `$XDG_DATA_HOME` when it is set) or `%LOCALAPPDATA%\Programs\stride\stride-app`. On
linux and windows it then runs the package's install step, described below, without starting the window. Running the
installer again replaces the app with the newer release's in place: `install.sh` unpacks the new app beside the old one
and renames it over it. `install.ps1` first closes the programs running from the command's file and the app's folder, by
their path, except one it runs inside, such as the coach panel, and one started as administrator, which an ordinary
terminal cannot close; it names each. It then replaces the command and the app file by file as one change, renaming each
old file aside first, since Windows refuses to overwrite a running program but lets it be renamed; a file it cannot
rename puts every file back as it was, and once all are in place it removes what it renamed that nothing holds. The
folder the shortcuts and the menu entry name stays where it is, and `~/.stride` is never touched. `curl` and PowerShell
mark nothing they download as coming from the internet, so neither Gatekeeper nor SmartScreen stops the first start; CI
checks that no installed file carries macOS's quarantine attribute or Windows' Mark of the Web.

Releases attach `stride-app-macos-arm64.zip`, `stride-app-macos-x86_64.zip`, `stride-app-linux-x86_64.tar.gz` and
`stride-app-windows-x86_64.zip`, each built from the tagged commit. Every package carries the window's binary, the
`stride` command from the same release build, byte for byte the CLI asset the release attaches beside it, the brand
fonts with their licences, the splash's mark, the coach panel's emoji atlas and every icon the window draws
(`img/splash-mark.png`, `img/emoji.png`, `img/weather/*.png` and `img/icons/*.png`), the coaching plugin of the same
release (`plugin/`), the lift demo library (`demo/`), and a launcher that puts the package's own command first on the
PATH the window inherits, so the window runs the command from its own release before any other install of it, and seeds
the images into `~/.stride/img` and the plugin into `~/.stride/plugin` before it starts the window. The window draws in
the fonts compiled into it and reads none from disk. The window's grant names the program `stride`, which the platform
looks up on that PATH, so the grant needs no path of its own. Every package also carries `stride-term`, the coach
panel's helper, beside the command and first on the same PATH, built for the package's own target (docs/packaging.md).
On macOS the package is the whole `.app`, with the command at `Contents/MacOS/stride` and the helper at
`Contents/MacOS/stride-term`, verified for architecture, signature, command, helper, fonts and images before it is
packaged. An archive missing from a release means its build job failed; `just viz-app` builds the same bundle locally,
with a command built beside it. Unzip anywhere and launch.

A copy a browser downloaded carries macOS's quarantine flag, and only its binaries are ad-hoc signed — no Developer ID,
no notarization — so Gatekeeper refuses the first launch. System Settings, Privacy & Security, Open Anyway lets it start
(on macOS 14 and earlier, Control-click the app and choose Open), or the flag can be cleared once, pointing at wherever
you put it:

```sh
xattr -dr com.apple.quarantine "/Applications/Stride.app"
```

A bundle built locally or installed by `install.sh` was never marked, so it carries no such flag.

Linux and windows have no bundle format, so each package carries an install step beside its launcher. Run it once from
the unpacked folder: it puts Stride in the system's menu with its icon and the package's command on the PATH, then
starts the app; with `STRIDE_APP_START=0` it starts nothing, which is how the one-line installers run it. The menu entry
and the PATH name that folder, so run it again after moving the folder.

The linux tarball holds `stride-viz`, the command as `bin/stride`, the helper as `bin/stride-term`, the fonts, the
images, the plugin, the demo library, a `stride-app` launcher that widens PATH and seeds the images and the plugin, a
desktop entry (`stride.desktop`), the menu icon (`stride.png`, 256 px) and `install.sh`.

```sh
tar xzf stride-app-linux-x86_64.tar.gz
./stride-app/install.sh
```

`install.sh` writes the desktop entry to `~/.local/share/applications/stride.desktop` (under `$XDG_DATA_HOME` when it is
set), pointing at the launcher by its absolute path, and copies the icon to
`~/.local/share/icons/hicolor/256x256/apps/stride.png` (likewise under `$XDG_DATA_HOME`). It links `~/.local/bin/stride`
(or `$STRIDE_INSTALL_DIR/stride`) to the package's command when that name is free or already links into a `stride-app`
package, and keeps any other file or link there, since that is another install of the command; it says when that folder
is not on the PATH. The entry's `StartupWMClass` is the window's title, which X11 reports as the window's class, so a
dock or taskbar shows the menu icon on the running window as well. `./stride-app/stride-app` still starts the app
without touching the menu. The tarball is built on the current ubuntu runner, so it needs that runner's glibc or newer.
The roc-ray release the window names declares no arm64 linux host (its platform header lists x64mac, arm64mac,
x64v1glibc and x64win), so a build of the window for arm64musl or arm64glibc stops at roc's "unsupported target" and
there is no linux-arm64 app; `install.sh` offers the app on linux x86_64 only.

The windows zip holds `stride-viz.exe`, the command as `bin\stride.exe`, the coach panel's helper as
`bin\stride-term.exe`, the fonts, the images, the plugin, the demo library, a `stride-app.bat` launcher that seeds
`%USERPROFILE%\.stride\img` and `%USERPROFILE%\.stride\plugin` and starts the window, `shortcut.ps1`, the icon
(`stride.ico`: 16, 24, 32, 48 and 256 px) and `install.cmd`. Double-click `install.cmd`: through `shortcut.ps1` it
writes a `Stride` shortcut to the Start menu, creating that folder when it is absent, and to the Desktop when that
folder exists, adds the package's `bin` folder to the user's PATH once, keeping every `%VARIABLE%` in the stored value
as it is, then runs the launcher. A terminal opened afterwards runs the command by name; one already open does not see
the change. Each shortcut runs `stride-app.bat` through cmd with its window minimized, from the home directory, and
shows `stride.ico`. A Desktop that cannot take a shortcut is named and skipped; only a failed Start-menu shortcut stops
the install, and its message waits for a key only when the install runs in a console. `stride-viz.exe` is a console
program; the launcher starts it with no console window, whose close would end it, and sends its log to
`%USERPROFILE%\.stride\viz.log`, replaced each launch. The running window's title bar and taskbar button show the
generic program icon: roc-ray has no call that sets a window's icon, and the exe carries no icon resource.

All three packages show one icon and run one launcher. Every icon comes from `img/stride-icon.png`, the master: a 512 px
opaque square, the gradient frame drawn on a dark ground. Each is the frame alone: the master scaled so the frame's
taller side spans its platform's share of the canvas, centered, and masked at the target size to a rounded rectangle
just inside the frame's outer edge, so no dark ground shows outside the frame and no masked edge is scaled again.
Apple's macOS grid draws its tile at 824 of 1024 px and GNOME's app icon template its square keyline at 103 of 128, so
macOS and linux give the frame 80.5%; Windows' 48 px grid draws its square keyline at 42 of 48, so windows gives it
87.5%. Above 512 px the master is scaled up, as any 1024 px icon drawn from it must be. `img/make-icons.sh` states each
transform once. It builds `stride.ico`, the linux `stride.png` and the splash's mark, `img/splash-mark.png`, with
macOS's `sips` and pins the SHA-256 of the master, itself and the three outputs in `img/stride-icons.sha256`, beside
each Lucide icon under `img/weather/` and `img/icons/` and the SVG it is rendered from ("Icons" below). `--lucide`
renders them with a headless Chrome, since `sips` cannot read SVG, and is the one act that pins them, each by its name;
`--lucide icons` renders one folder; a bare run keeps their pins as they are. Those outputs are committed, so packaging
needs no image tool. The mark is the S-and-summit alone at the master's size, the frame, its dark ground and the contour
lines inside it left transparent, so the splash draws it straight onto its own clear with no tile edge around it.
`just viz-app` and the release build the macOS iconset through the script at each size, and packaging fails when
`tools/make-viz-app.sh` does otherwise. `sh img/make-icons.sh --check` renders every icon and the mark again and fails
when a committed image's pixels differ from its rendering (the mark, which nothing scales, byte for byte) or when an
icon from 48 px up or the mark carries an edge pixel lighter than the edge it borders, and when a Lucide icon is not the
one `--lucide` pinned under its own name (so an icon copied over another fails), or is not its folder's size square (44
px for the weather, 32 px for the rest), white wherever it shows, and visible; CI's macOS job runs it on every pull
request, so an image edited by hand or moved by 4 px fails. At 16 px the frame outweighs the S, which reads as a faint
line; from 24 px up the mark is clear. The three launchers carry the same steps, in order, each marked `step:` in the
launcher: `locate`, `path` (the package's own command first; the linux and macOS launchers also add the folders a
desktop launch leaves off a minimal PATH, which a program started from Explorer on windows already has), `log`
(`~/.stride/seed.log`), `seed-img`, `seed-plugin` (replace `~/.stride/plugin` with the package's plugin), `home` (change
to the athlete's home) and `start` (the athlete's directory first, the home second, then the package's lift demo library
as `--demo=`). The linux and macOS launchers match line for line in every step but `locate` and `path`; the windows
launcher does each step in cmd. Every package ships exactly the files in `assets/fonts`.

`tools/package-viz.sh` builds the linux and windows packages and proves each one, and verifies and proves the macOS
bundle, at release and on every pull request. Each package must carry the command it was given, byte for byte, reporting
the version `src/cli/main.roc` carries (and on macOS the bundle's own version), so a package that lacks the command or
carries one from another build fails. Each package must hold exactly the files in `assets/fonts`, byte for byte (none
missing, cut short, stale or extra), and every hash in `img/stride-icons.sha256` must match its file. The launchers must
carry the macOS launcher's steps as above, so a step added to the macOS launcher fails the build until the others carry
it. The archive must list the binary, the command, the launcher, every font file, every image (the splash's mark, the
emoji atlas, the weather icons and every icon under `img/icons/`), the helper, every file of the plugin, the lift demo
library, the install step and the icon, the windows archive `shortcut.ps1` and the linux archive the desktop entry. The
icon must be a well-formed icon file whose 256 px image is the linux icon byte for byte, and the desktop entry must
carry the keys the menu reads, with `StartupWMClass` equal to the title `src/viz/main.roc` sets. Each launcher, run with
its start line replaced by a lookup of `stride` and with another `stride` earlier on its PATH, must find the package's
own command; the macOS and linux launchers must likewise find the package's own `stride-term` before another, and that
helper must be built for the package's target and answer the window's protocol version. The launcher must seed every
image and the plugin into an empty home, write no `~/.stride/fonts`, repair a truncated image or skill file, and remove
a file the plugin does not carry. On linux, `install.sh` runs from a folder whose path needs every escape the entry's
`Exec` line has (a space, a double quote, a backtick, a dollar sign, a percent sign and a backslash); the entry must
hold the expected line, that line must read back, through the key file's string layer and then the quoting layer, as
exactly the launcher's path, the icon must be placed, `~/.local/bin/stride` must link to the package's command, and the
launcher must be started; with `STRIDE_APP_START=0` it must write the entry, start nothing and keep a `stride` already
in `~/.local/bin`. On windows, the launcher must start only the window, and `install.cmd` runs from a folder whose path
cmd splits when unquoted (`R&D (x) y`), once into a fake profile that has a Desktop folder and once into one that does
not. The first must get both shortcuts, the second the Start-menu one and a skipped-Desktop note; every shortcut must
run the launcher through cmd, minimized, from the home, and show the icon, and each install must seed the profile
through the launcher. After both, the user's PATH must name the package's `bin` once, and a shell that reads its PATH
from the registry, as a new terminal does, must run the package's command by name; with `STRIDE_APP_START=0` the install
writes the shortcut and starts nothing. The user's PATH is restored when the step ends. The prove step prints where each
profile's folders resolve. CI runs it on every pull request as well as at release.

`package-viz.sh linux start` proves the window starts. It initialises a database in a fresh home with the package's own
command, clears any focus row and any file at the capture's path, runs the launcher there, and reads the window's own
bus. The window has come up once its first poll has created `viz_directives`; its boot load has landed once a focus row
names a curve family, which the boot skeleton leaves unchosen; and it draws once a directive `(view 0, capture 'png')`
closes `applied` with a `result` naming `captures/form-board.png` under that home, a file written after the directive,
at least the window's minimum size and heavier than a frame of one colour. Because the home held no focus row and no
capture before the launch, only this run of the window can satisfy those checks. `stride viz --json` from the same
package must list the capture too; it reads the same `result` column, so it checks the command against the bus rather
than adding evidence. The waits share one deadline, `STRIDE_START_TIMEOUT` seconds. A window that ends, a capture
refused, or a wait that runs out fails the step, which prints what it ran, why the wait ended, the window's output and
the launcher's `seed.log`. The step needs `sqlite3`; `viz-link-linux` runs it on every pull request under `xvfb-run`,
with Mesa's llvmpipe rendering in software. The hosted macOS and windows runners have no OpenGL context, so no step
starts the window there; that the window starts on either is verified on a real machine. So every pull request proves,
on linux, the package, its install and the window's start; on macOS, the bundle's checks, its seeding and its install;
and on windows, the package, its seeding and its install.

`tools/install-check.sh` (macOS and linux, under `sh` and under `dash` where it is installed) and
`tools/install-check.ps1` (windows, under Windows PowerShell and PowerShell 7) prove the one-line installers in fake
homes. Against the published releases they cut the installer off at every line and check that nothing installs while the
whole file does, install the latest release and check the command starts and no app arrives unasked, check that a folder
where the command goes stops the install with nothing changed, then install an older release with the app, check that an
app failing its checksum leaves the older command and app in place, install the latest over it and check that the
command and the app are the latest's, replaced in place, that the athlete's directory is kept and that nothing installed
carries the quarantine attribute or the Mark of the Web. The latest release they install is the newest one with its
assets attached: a release is published minutes before its assets are, and CI runs on the release's own commit in
between. A release whose run has finished without attaching an asset still fails the check. `install.sh` must also end
with status 143 and leave nothing when a TERM arrives during a download. On windows they also check that a new terminal
runs the command by name, that the update replaces the command and the window while both are running, and that the next
install removes what it renamed aside. Against this checkout's own packages, built in the viz jobs, they install the
latest release and then the packages over it, twice, and check that the command and the app's command are the ones
built, that the menu entry or shortcut is written and kept and each PATH entry is there once. The script's `static`
mode, which needs only PowerShell, parses `install.ps1` cut off after every byte and checks that no cut parses to a
statement, and runs its download and file-replacing functions on local files.

On every launch the launcher copies an image when the athlete's directory lacks it or holds a copy of a different size,
so an interrupted copy is repaired on the next launch, and writes no `~/.stride/fonts`. Every launcher logs a failed
copy to `~/.stride/seed.log`. If the images cannot be seeded, the splash shows its words alone and the streak chip its
text.

Both binaries build on **one compiler** — the Roc release named by the `setup-roc` action's `roc-release` default — and
`tools/pin-check.sh` holds the justfile's local viz default to it, refuses any per-job override, and refuses a compiler
named in the app header. roc-ray names no compiler, so a viz build carries no mismatch warning. `tools/roc-viz.sh` runs
roc and holds a test run to the expects the source declares, each one reported passing, and passes roc's exit code
through otherwise, so a warning anywhere in a viz build, roc-ray's own source included, fails it.

## Typography

Quicksand (the wordmark's rounded face) carries prose — titles, legends, captions, hints. JetBrains Mono (the tagline's
voice) carries data surfaces — KPI digits, axis ticks, readouts and the table, mixed words included, so a data line
never switches face mid-string. Both live in `assets/fonts/` (OFL) and are compiled into the window (`Glyphs.shipped`),
so every window draws in them whatever its working directory or home holds. A face that does not decode into its own
atlas stops the window at startup with a line on stderr naming the face: raylib answers bytes it cannot read with its
own default face, which has other widths, so a window drawing in it would lay out and measure text the athlete never
sees (`Glyphs.is_face`).

roc-ray bakes a font's atlas with the printable ASCII characters and, when its loading call names them in `glyphs`, up
to `Draw.max_font_glyphs` more, leaving out any the file lacks. The window loads its two 24 px faces, the ones every
fresh text draws in, once at boot with `Glyphs.wanted` baked in (`src/viz/Glyphs.roc`), carries them across reloads, and
learns which of those characters each face carries from the loaded atlas's own glyph list, so a string draws as it is.
Every character in `Glyphs.wanted` is one JetBrains Mono carries, which an expect checks against the shipped file:
Latin-1 and Latin Extended-A (accented names, µ, °, ±, ×), the dashes, quotes, ellipsis, bullets, daggers, primes, ‖, ‰,
‹ › and ‼ of General Punctuation, the euro, № and ™, the arrows ← ↑ → ↓ ↔ ↕ ↖ ↗ ↘ ↙ ↩ ↪ ⇥ ⇧, the signs − ∙ √ ∞ ∴ ∵ ∷ ≈ ≠
≡ ≤ ≥ ⋮, the keys ⌃ ⌘ ⌥ ⌫ ⏎ and the power symbols, the squares, triangles, diamonds and circles of Geometric Shapes, and
⚠ ⚡ ✓ ✕ ✗ ✶ ❮ ❯ ➔ ➜. Quicksand carries the accented letters and most of the punctuation itself; a prose string is drawn
in runs, and a character Quicksand lacks, an arrow or a tick, is drawn in JetBrains Mono, placed by the same measure
that lays the string out. The larger atlases only prepare copies of titles and digits, and a prepared copy that holds a
character past ASCII is drawn as runs instead, so they bake nothing past ASCII. Box drawing and block elements are not
among the baked characters: the coach panel draws those as shapes. The symbols Claude Code, Codex and Antigravity print
that JetBrains Mono lacks (`Glyphs.coach_symbols`, with where each set was read) are drawn as the closest character the
window draws (`Glyphs.stand_ins`): ⏺ as ●, ⎿ as └, ✻ ✳ ✽ as *, ✢ as +, ✔ as ✓, and the braille spinner frames as dots.
In the coach panel a character the program followed with U+FE0F, which asks for its emoji presentation, is its Twemoji
picture rather than its stand-in, so ❤️ is a heart where a bare ❤ is ● (the coach panel, above). Only the drawing
changes: the terminal, its scrollback and copied text keep the program's own characters. Any other character, a CJK
ideograph or an emoji, draws as a question mark in the views and as a hollow box in the coach panel, where an emoji
Twemoji has a picture of draws as that picture instead (the coach panel, above), and the label gate fails a placed text
that holds one. Text an athlete or Strava wrote, a session's or a lift's name or a plan's detail, keeps every character
the faces draw, leaves an emoji out with the space that set it apart, so "Morning run 🏃" reads "Morning run", and shows
any other as that question mark, all before it is measured (`DbKit.drawn`), so what the gate reads is what is drawn. A
session whose name is emoji alone is named by its sport (`DbKit.named`); the street map's names never hold one, since a
name the faces cannot draw falls to another of its forms (the map view's section).

## Icons

Every icon the window draws is Lucide's (ISC licence, its notice shipped as `ISC-Lucide.txt` beside the fonts'
licences): each Lucide SVG is rendered to a white PNG by `img/make-icons.sh --lucide`, carried by every package and
seeded into `~/.stride/img/`, and tinted by its caller with a Theme colour as it draws (`Marks.icon!`). Nothing is drawn
from lines and boxes in an icon's place. The weather's are under `img/weather/` (the plan view's section); the rest are
under `img/icons/`, rendered at 32 px for a square of at most 16 points:

| where                              | icon                         | Lucide name          |
| ---------------------------------- | ---------------------------- | -------------------- |
| form tab                           | a spline chart               | `chart-spline`       |
| plan tab                           | a calendar                   | `calendar`           |
| weeks tab                          | a column chart               | `chart-column`       |
| trace tab                          | a pulse line                 | `activity`           |
| map tab                            | a map pin                    | `map-pin`            |
| power tab                          | a bolt                       | `zap`                |
| lifts tab                          | a dumbbell                   | `dumbbell`           |
| career tab                         | a mountain                   | `mountain`           |
| health tab                         | a heart                      | `heart`              |
| settings tab                       | sliders                      | `sliders-horizontal` |
| the coach chip                     | a whistle                    | `whistle`            |
| the career view's streak chip      | a flame, in the streak's ice | `flame`              |
| the settings view's read-only card | a lock                       | `lock`               |
| the settings view's Strava card    | a check, in the form colour  | `check`              |
| the map row's world map button     | a globe, in the muted ink    | `globe`              |

A tab's icon is 13 points square in the pill's ink, white on the lit pill and muted on the rest (`NavIcons`); a Narrow
view's tab bar shows the icons alone. The coach chip's whistle is as tall as its word, in the word's ink, and the chip
is as wide as the whistle, the word and a pill's label margin, as a pill is. An icon that did not load leaves its place
empty and its words standing.

## Boxes

The window boxes text by one rule, the power view's:

1. Text that frames the whole view sits bare on the panel: the wordmark, the view's title line, its headline verdict
   sentence and the key hints. Status and controls in the header rows are chips, never cards.
2. Every figure (a chart, a table, a calendar, a list of rows) sits in exactly one card with its own legend, caption,
   axis titles and empty note. No part of a figure is outside its card, and nothing else is in it.
3. Text that annotates a figure in place (ticks, value labels at points and bar ends, a reference line's name, a peak or
   now marker) is drawn bare inside the figure's card. Text laid over a picture (the map) sits on a translucent plate.
4. A single reading, one number with its label or one verdict with its reason, gets a tile of its own, and a tile holds
   one reading.
5. No box sits inside another. Groups inside a card are split by space or a hairline, a hover card floats above, and
   every card and tile has the same fill, corner radius and inner padding.

The Theme roles: every card and tile wears `Theme.card` with corners of `Theme.card_r`, its text and figure start
`Theme.card_pad` in from each edge, boxes stand `Theme.card_gap` apart, and a card that runs to the window's foot ends
`Theme.card_floor` above it, clear of the hint line. Chips keep `Theme.chip_r` and a tone colour's tint (`Marks.chip`).

`src/viz/Marks.roc` holds the helpers: `Marks.figure` names a figure's card, `Marks.tile` a reading's tile, `Marks.room`
is the room inside either, and `Marks.boxes` draws a view's list. A view that follows the rule lists its cards and tiles
in one `boxes` and draws them from it, so what the gate judges is what the window draws. The form board, the trace, the
day tab's three modes, both weeks modes, the career view, the lifts tab, the health tab and the settings view do; the
map's card is the map. The gates hold every fixture of those views to `Labels.nested`, which names any box inside or
over another, and prove the check on a board given a card inside its chart's card. A text inside a card names the card,
or a region inside it, as its region, so the label gate fails text that leaves its card, and an expect holds the power
view's card padding to `Theme.card_pad`.

## Widths

Every view takes its arrangement from the width it is handed, at two breakpoints defined once (`Theme.width`): Full from
980 points, the smallest window's width, where every view keeps the arrangement it is designed at; Half from 600, a
share beside the coach panel on a wide display or at 100%; and Narrow below 600, the views' share at half the default
window and at the narrowest share the panel allows. The shared helpers act on them, so a view does not keep a width of
its own:

- the tab bar shows each pill's icon alone on a Narrow view (`Chrome.labelled`), and the title row stacks when the
  update chip would have less than `Chrome.sync_min_w` beside the pills (`Chrome.stacked`); the weeks tab tightens below
  Full too, and the lifts tab stands its stage over its numbers;
- a row of tiles keeps at most two to a row on a Narrow view (`Theme.tile_cell`), or keeps its most needed tiles: the
  form board its three numbers, the career page moving time and distance, the zones mode its two readings;
- a card beside another stands under it on a Narrow view, the lifts tab's charts of all lifting giving way to the lift;
- the power view lays out by the narrow-window rule C2 (docs/design.md, rule 4): its lead sentence spans the content's
  width, whole, at the lead's size, one step down the type ladder below a Full view (`Theme.lead_size`); under it the
  chart and the bests card stand side by side with their tops and bottoms level wherever the chart keeps its least width
  beside the card (`Curve.chart_least_w`), as at the default split beside the coach panel, the card as wide as its table
  needs and widening where that lets its rows fit; only at the narrowest share does the chart stand over the card at the
  content's width, the card as tall as its rows and the chart giving up height down to its least (`Curve.chart_least`),
  and further where the card would keep less than its heading and a row (`Curve.card_least`), but never below what its
  key's rows and a plot need (`Curve.chart_need`); a card whose rows still outrun it keeps the note under its table and
  the curve's line after it, then scrolls, a whole row a wheel notch, its heading kept, a scrollbar at its edge and the
  rows it hides counted on its title row;
- a row of labels under an axis names the ticks it has room for (`Chart.roomy`, from the left, or `Chart.roomy_right`,
  from the newest week), every other week on a Narrow weeks tab; the load mode writes the changes its chips have room
  for, and a value label with no room inside its region gives way (`Chart.value_texts`);
- a long line wraps, or, outside the power view, ends in three dots where its box holds fewer lines: the plan's week
  load, the zones note and the career threshold note keep what their boxes hold; a title with no room beside the chip
  row's controls gives way, and the plan drops its weather column on a Narrow view.

The label gate holds every view to its boxes at every size it judges, which includes the views' share at half the
default window, at the narrowest share, at 100% and on a wide display (`GateKit.panel_windows`).

## Labels: one placer, and a gate

Every string the window draws goes through one label placer, `src/viz/Labels.roc`. A label is its measured size, the
spots it may take in order of preference, a priority and the region it must stay inside (the plot, a chip, a card, the
panel). Obstacles are what the view draws before any text: chips, tiles, cards, bars, dots and rings as boxes, the
plotted lines as segments. The placer takes labels in priority order and gives each the first spot inside its region
that clears every obstacle box and every label placed before it, preferring a spot no plotted line crosses. A label with
no clear spot is dropped, unless it is kept, in which case it takes its first spot and the gate below decides whether
that was clear.

`src/viz/Scene.roc` is the layer a view writes its strings through. Fixed text (titles, chips, tile and card text, axis
labels, legends, the career strip's legend among them, table cells, footers, and every string of the power view) keeps
one spot and never drops. Essential text with somewhere else to go keeps, trying its spots in order: the career view's
peak and latest fitness, the threshold's best and test kinds; the form board's line-end values, its event warning and
the projection's key; and the session trace's unit label and zoom note. Text that another surface also shows may drop:
the career view's year names, the form board's event marker name (the event tile). A footer drops whole hints in a fixed
order where its row is short (Chrome.foot). The map's place and street names may drop too, being the street map's own
detail rather than anything the engine measured. The view's own placement rules are the candidate lists.

Hover cards and tooltips (the form board's day card, the XP rail's sheet, the map's route card) draw over everything
through the same layer, as fixed text inside their card. The year's day line is fixed text in the calendar's own card,
under the grid.

The chrome every view shares (the wordmark, the update chip, the coach chip, the nav pills, the recording badge and the
XP rail's level) is defined once in `src/viz/Chrome.roc`. `main.roc` draws it from those definitions, and each view
registers it as fixed text and its pills and the XP rail as obstacles, so a view label can neither land on it nor drift
from where it is drawn. On the career view the kind control ends on the header row's right edge, and the level and
streak chips stand between the subtitle and it, yielding to the subtitle; the rail's hover sheet carries the level and
the streak either way. The day tab's and the weeks tab's mode controls draw their shapes under the view, and each mode
writes their labels as fixed text in its own scene.

Every row where the athlete picks one option of a group is a segmented control, laid out, drawn and hit-tested by one
module, `src/viz/Segmented.roc`: the form board's and the power view's range, the power view's sports, its power and
pace pair and its setting, the trace's layers, the career view's kinds, the settings view's choices, the lifts tab's
movement chips, and the modes of the day, weeks and map tabs. A control is one joined pill on the chip row with a thin
outline, one segment per option as wide as a chip for its label, the chosen segment filled in the fill the active nav
pill wears, and a thin divider between two unchosen neighbours that is gone beside the chosen one. Each segment's hit
box runs the row's full height and meets its neighbour's, so a click anywhere on the control picks exactly one option,
the one drawn under the pointer. The gate refuses a view that names a segment's width or the chosen or hovered fill
outside that module. Status pills, such as the form board's verdict, the update chip and the career view's level and
streak, show state rather than offer a choice and stay pills.

Text width comes from a measure passed in. The window measures with the fonts it draws with; the gate measures with
headless fonts that carry the shipped faces' advances as the window's 24 px atlas truncates them, so the gate needs no
font file and measures what the window measures.

**The gate** (`src/viz/Gate.roc` and a `Gate<View>` module per view beside it, run by `just viz-test` and so by CI's viz
job) lays every view out headless over fixture athletes at the minimum window, the default window at 100%, and a wide
display (the default window at the default scale is the minimum layout). Each `Gate<View>` module holds its view's
fixtures and expects, `GateKit` the athletes, faces, sizes and judges they share, and `Gate` the source guards and the
rules that read every view at once. The window imports none of them: roc works out the constants of every module a build
reaches, and the fixtures would cost each build gigabytes, so an expect that reads them stands in a `Gate` module,
`GateAll` is the root the runner reaches them from, and `tools/layer-check.sh` holds both. The athletes come from the
families in `core.Sports`: one per family, each pace family again in imperial units, and a mixed athlete with a single
session of a strength-like sport no family holds. The fixtures per view:

- power: every curve each athlete has, at 30, 60 and 90 days (a usable fit, a test due on a fit through steady efforts,
  a marked test that set the threshold), power curves of sports outside every family under long Strava names, and on
  each 90-day curve a new athlete (no threshold, nothing in the window before, no best ever past 5 minutes), a mix of a
  level row, a row only the window before has and one only this window has, too few bests for a fit with rows whose
  bests are older than both windows, and a test under the derivation, in the brand faces and in the built-in face;
- career: every page of every athlete, again with no threshold at all, an athlete with short runs and no running
  threshold beside a power trend, and one whose sports sit in no family under long Strava names, in the brand faces and
  in the built-in face;
- form board: every range, with an event ahead past the plan's last session (a two-line name, and a plan longer than the
  30d and 60d caps and shorter than the 90d one drawn on the plot), with the event-day story (the event marked on the
  plot, a ridden event, an unreadable event record and no plan ahead) and with an event on the plan's last day, over a
  steady series whose zero rule runs into the load rug and a building one, then a plan whose projection could not be
  read, a warning that takes the key band's first row and pushes the key and the forecast check under it, and the boards
  with a load error and with no data, in the brand faces and in the built-in face;
- session trace: every session in the athlete's picker, in its own channel (power, pace in the family's unit with its
  splits, heart rate with a lifting session's exercises line), at home with the default layers and zoomed and panned
  with a ghost and heart rate on beside power or pace, and the plot loading, empty and with no session;
- week: a planned week of sessions done, skipped with and without a substitute and two a day, a rest day, today's
  session open with a long prescription, and the days ahead, at the top and scrolled with the quest complete;
- log: the full series with session names long enough to wrap, at the top, scrolled with a day's detail open, and with a
  day loading;
- year: more weeks than the widest window holds, with and without event days, and with no history;
- zones and load: twelve weeks with the biggest first, a lifting week with no polarized time, a rest week that started
  from a high CTL for every other athlete, and the newest still running, with no week picked, on a picked week, with no
  history, at the load mode's edges (two weeks before history, a first week of history, and a running week two days in
  that has lost fitness so far), and with every week's change a gain, and a loss, in the brand faces and in the built-in
  face;
- lifts: more lifts than the widest window holds, some logged without a weight, and a last session of long names, in
  kilograms, scrolled in pounds with a lift far down open, with the find field open on letters some lifts hold and on
  letters none does, with a lift logged without a weight open, and a beginner's one session of three lifts, for every
  athlete who lifts, and the empty tab for every athlete who does not;
- the coach's picks: four picks, two of them lifts the athlete logs, the first open and moving, a logged pick with a
  mistake shown, a pick whose movement the library lacks, in pounds, the find field over the library finding and finding
  nothing, an exercise it opened that is no pick, an ask the coach answered with no pick, and nothing asked yet with a
  coach and without one;
- every view that can have nothing to draw (form, power, trace, week, log, year, zones, load and lifts) on a database
  with no activity, on one holding a single ride no plan claims that analyze has not scored, and on the same ride
  scored, in the brand faces and in the built-in face; each says in one line what fills it: the first run where there is
  no activity at all, `stride analyze` where a view reads scored days and none is scored, else the session the view is
  missing; the week tab lists the ride on its day;
- map: routes with their tiles on the way, drawn and offline, a route an ocean from the rest, heat, playback with and
  without routes and with a cache it cannot write, no routes, loading and a failed read; and a tile of names drawn on
  every cell of the view, at the opening, wide, at street level and in playback;
- the map's route card, at the default window in both faces: up for a route of each family's longest sport type and of a
  sport no family holds, its name as long as the cap lets one be, with a measured power and without, ready, waiting on
  its trace and with none, at the map's middle and at each corner, and in heat and play;
- the form board's day card the arrow cursor opens over every day, measured and projected, of every board that draws a
  projection, each measured day carrying a session note, in the brand faces and in the built-in face;
- the boot splash at every dot count, slow and not, and the XP rail's sheet.

**The shapes gate** (`src/viz/Shapes.roc`, run by `just viz-test` beside the gate above) lays out the form board, the
career view, the power tab, the lifts tab, the weeks tab's two modes, every session's trace, zoomed with a ghost and
heart rate on, and the settings view, over hand-built athletes of these data shapes: a new athlete, a cyclist with no
power meter and one month of indoor power, a phone-only runner, lifting alone, a rower, a flat history, a six-month
break, a long history of every sport, a swimmer in pools and open water, and four athletes who never train hard: a
beginner (once more with her recent runs on a treadmill), an easy swimmer, a walker and a gym-goer with heart rate alone
(ADR 0028 lays them out as a grid of sport by level). The health tab reads the answer `stride doctor --json` gave on the
databases of those shapes and of a history that opens mid-training, a lifter who runs once a week, an athlete whose
every session carries two signals, ramps at a low and a high fitness, and sports no load rung was checked on, kept as
`src/viz/fixtures/doctor-<shape>.json` and read through the window's own parser, beside an empty history, an athlete
with every area sound, one whose durability marker is absent with doctor's reason, and one who told stride two efforts,
each at the top of its lists and scrolled, and the tab before doctor's answer lands and when it cannot be read. Beside
the label gate, no axis may repeat a tick label, no value may be written twice over one point, no number may print as
NaN or infinity, and a view with nothing to draw must say so in its own words with no measured-looking 0% or 100%.
`tools/fake-athletes.sh` builds the same shapes as databases, and an easy indoor rider and rower with no heart rate
strap besides, which no gate fixture holds, synced by `stride` from the e2e mock serving each as Strava would, and
`tools/viz-shapes.sh` captures the real window over each through the bus (`just viz-shapes` on macOS; in CI,
`viz-shapes` jobs under Xvfb, each taking a group of athletes and uploading each one's PNGs as the
`viz-shapes-<athlete>` artifact).

**Still captures.** `tools/viz-shapes.sh` and `tools/viz-pane.sh` start the window with `STRIDE_VIZ_STILL=1`, so two
runs of one build over one database write the same PNG bytes for every view. A still window draws nothing that comes
from the moment: every frame draws at a tick where each animation (the XP rail's breathing head, the plan's done pips,
the loading and syncing dots) is at its first phase and the rail has finished arriving; its clock is the last sync on
record, so the chip reads "synced just now"; it reads no pointer, holds the map's playback at its start, starts no sync
when it opens, and masks the time of the newest directive in the plan view's coach corner, since a capture's own
directive is written as it is asked for. Its captures also wait for doctor's answer, which puts the gold dot on the
health pill, for the window to know whether it offers the coach panel and for the coach terminal to finish starting, on
the playback for its routes, and on the lifts tab for the lift's movement to land whole. Unset, as an athlete runs it,
none of this applies. The street map's tiles still come from OpenFreeMap, so a capture of the map tab matches another
taken while the same planet build is served.

For each scene the gate asserts that no two text boxes overlap, the chrome's included, that every box stays inside its
region, and that no text covers a shape other than the one it is written inside, the one its region is or holds its
region (a tick inside its chart's card). Each view lists the shapes it draws in its `marks`: the nav pills and the XP
rail on every view, the bars, chips, ticks, tiles and cards of the views that draw them, the power view's test card,
dots and legend dots, and the career view's tiles and cards, its peak and latest fitness dots, its threshold's best and
test dots, its hours bars and its composition strip. The boot splash, the XP rail's sheet, the form board's day card and
the map's card run the first two checks alone; the day card must also lie inside the plot and clear of the projection
key, and name its day, a measured day's with its note and a projected day's as projected, and the map's card must lie
inside the map. `roc test` reports only that the expect failed; `GateKit.failures` names each failure by fixture, size
and the texts and shapes involved, so `dbg` it inside the expect to read them.

## The coach's seat (ADR 0015's bus)

The window is steerable and observable through two tables it maintains in the same database — no sockets, no protocol,
just SQL.

A coach steers with `stride viz show`, which writes one row of `viz_directives` and nothing else: each field is a
`field=value` word (`stride viz show view=2 trace_id=20355183143`), any number in any order, every value bound. Before
the write it refuses, as `bad_directive` with the field and its vocabulary, every value the window would refuse by its
form alone: a view the window did not publish, a range other than 30, 60 or 90, a day that is not a date, an id that is
not a whole number, a family, layers, capture or pane outside core.Bus's words, a setting the settings view does not
show or write (every credential among them), an unknown field and a field given twice. A database no window has
published its views to answers `no_viz_capabilities`. What only the window's model can judge (a day not in the series, a
session not in the picker, a pane while the panel is not offered) is still the window's verdict, in the row's `error`.
`--wait` reads the row until the window closes it, for ten seconds at most, and answers at once when no window's focus
row is live, since the row then waits for a window on its own. Its payload is `schemas/v4/viz_show.json`. The SQL below
is the table it writes and the meaning of each column:

```sql
-- a coach writing before the window's first launch creates the table too
-- (the window runs the same DDL; IF NOT EXISTS makes the race harmless):
CREATE TABLE IF NOT EXISTS viz_directives (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  view INTEGER, range INTEGER, cursor_day TEXT, trace_day TEXT,
  ghost_day TEXT, trace_id INTEGER, ghost_id INTEGER,
  capture TEXT,                            -- png | webm_start | webm_stop
  consumed INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'pending',  -- applied | applied_partial | superseded | stale
  error TEXT, result TEXT, applied_at TEXT); -- result: the file a capture wrote, once it exists
-- the window and `stride viz show` both run the rest of the bus's DDL
-- first, which adds family, layers, setting, place, map_id, lift,
-- mistake, form, muscle, pane and short with ALTER TABLE; a row written by hand that names them needs
-- one of the two to have run on this database

-- steer: the window polls once a second, four times a second while the
-- coach panel is open, applies the newest unconsumed row, and consumes
-- everything up to it. NULL fields mean "leave that alone". One poll is
-- out at a time. No poll runs until the boot load has landed, so a row
-- written at launch waits for it and every field is judged against the
-- loaded window.
INSERT INTO viz_directives (view, range, cursor_day, trace_day, ghost_day)
VALUES (0, 30, '2026-09-02', NULL, NULL);
-- a session is named exactly by its activity id, or loosely by its day:
-- trace_id / ghost_id take precedence over trace_day / ghost_day when both
-- are given, and a day picks whichever of that day's sessions sorts first
-- (the newest). Read the id back from the trace picker's rows, or from
-- `stride activities --json`; `viz_focus` reports the ids of what is shown.
INSERT INTO viz_directives (trace_id, ghost_id) VALUES (20355183143, 20342052869);
-- a capture: 'png' writes the view the directive lands on, once it has
-- settled (its arrival animation over - the career view's whole sweep,
-- half a second elsewhere - and no trace fetch in flight), to
-- captures/<view>.png under the window's working directory
-- (your home folder for the app bundle, the repo for `just viz`);
-- 'webm_start' / 'webm_stop' begin and end a WebM recording of it. A row
-- written at launch waits for the boot load, so its capture shows the
-- loaded view and never the splash. The row stays pending until the host
-- answers - a PNG written, a recording running, a recording finished -
-- then the status closes, and `result` names a file by its absolute path
-- only once that file exists: a PNG the window found written by its shot,
-- a recording a stop finished with bytes in it. A started recording's
-- file is not written until the stop, so the start closes with no result
-- and the stop names the file. A refused start (one already running), a
-- refused stop (none running), a start the recorder rejected, a failed
-- write and a shot the host answered without writing a file land in
-- `error` with no result. Captures run one at a time: the bus is not
-- polled while one waits, so a row written meanwhile is applied once the
-- first has closed (of several, the newest wins and the older close
-- superseded).
-- `stride viz --json` lists them under `captures`.
INSERT INTO viz_directives (view, capture) VALUES (1, 'png');
-- the power view's curve: a sport family's head ('Ride', 'Rowing', 'Run',
-- ...) switches it to that family's power curve, record book and CP fit;
-- 'RowingOnWater' to the rows on the water's, a power population apart from
-- the rowing family's erg;
-- 'pace:' and a sport type ('pace:Run', 'pace:Swim', 'pace:Rowing') to that
-- sport's pace curve and critical-speed fit. Either may end in '@' and a
-- setting of its sport ('Ride@indoor', 'pace:Run@treadmill', 'Rowing@water',
-- 'pace:Swim@open water'), the curve of that setting alone. A value outside
-- that vocabulary is refused by name, and so is a valid one the athlete has
-- no data for.
INSERT INTO viz_directives (view, family) VALUES (1, 'pace:Run');
-- layers: the trace's layers, set exactly - 'blocks', and 'heart_rate' or
-- 'w_prime_balance' (never both: they share the right axis), joined by a
-- comma ('blocks,heart_rate'), or 'none'. They are kept for
-- the next launch, and a layer the shown session has no data for draws on
-- the next session that has it; anything else is refused by name.
INSERT INTO viz_directives (view, layers) VALUES (2, 'blocks,heart_rate');
-- setting: the settings view's row by its config key ('strava' for the
-- Strava connection). 'units' selects the row; 'units=imperial' writes the
-- value through `stride config set` exactly as the athlete's own edit
-- does, and 'units=' removes the key through `stride config unset`. The
-- engine judges the value, and the focus row's setting says what became
-- of it; a key the view does not show, and a value for strava, which is
-- read only, are refused by name.
INSERT INTO viz_directives (view, setting) VALUES (15, 'units=imperial');
-- place: the map's place by its index in the focus row's places (0 is the
-- place the map opens on); map_id: a session whose route the map holds,
-- opened with its card up. Either switches to the map's routes when no
-- view is named and no map mode shows; a place past the last, a session
-- with no route, and either while the map is still being read are refused
-- by name.
INSERT INTO viz_directives (place) VALUES (1);
-- lift: a lift by its name as logged, case aside, opened on the lifts tab,
-- which it switches to when no view is named; a name no logged lift has is
-- refused by name, with up to three logged names that hold it.
INSERT INTO viz_directives (lift) VALUES ('Goblet Squat');
-- exercise: an exercise of the library by its id, as `stride exercises`
-- gives it, opened on the lifts tab's coach's picks, a pick or not, which
-- it switches to when no view is named; an id the window's library lacks,
-- or one beside lift, is refused by name. A set of picks stored by
-- `stride viz picks` (viz_ask, viz_picks) opens the picks by itself.
INSERT INTO viz_directives (exercise) VALUES ('barbell-squat');
-- mistake, form, muscle: the open lift's movement on the stage's body, a
-- mistake by its catalogue label or id in the form wrong (the default)
-- or right, or one muscle alone, judged by the window against the
-- movement and refused by name with the lift's own when it has no such
-- one, or says it has no 3D movement; a form with no mistake is refused.
INSERT INTO viz_directives (lift, mistake, form) VALUES ('Goblet Squat', 'knees', 'right');
-- short: the power view shows no duration under 5 minutes, so any value is
-- refused by name ("short 1 refused: the power view shows no duration under 5 minutes");
-- the column stays so the request table keeps its shape, and `stride viz
-- --json` lists the field with that refusal as what it accepts
-- view: an id from the `views` list `stride viz --json` serves, which the
-- running binary publishes, so read the ids and their names there rather
-- than from this file. A view id is not the position of its tab in the nav:
-- the plan, weeks and map pills each hold several views, one per mode segment,
-- and the `view` field's `accepts` lists the tabs left to right with the id
-- and name of every view each shows, written by the window from the same
-- tables it draws its nav and mode controls from. `stride viz --json` names the
-- focused view and every directive's view in `view_name` beside the id.
-- A directive naming a view outside the
-- published range leaves the VIEW unchanged; its other fields still land,
-- because every directive field applies independently - NULL means leave
-- alone, and that contract does not change when one field is out of range. range 30|60|90 lands on the view the
-- directive lands on: named view if set, else the visible one — on the power
-- view it re-windows the ladder+fit, on every other view it sets the form board's
-- range.
-- cursor_day parks the crosshair on a measured day of the series, or, on
-- the form board alone, on one of the projected days it draws past the
-- last measured day; a projected day for any other view is refused, and
-- every refused day says why: before the series, past the projection's
-- last day, after the series with no plan projected, a projected day on a
-- view that draws no projection, or not a date. A view that draws no
-- projection holds the latest measured day in place of a projected one,
-- so the table never stands on, or reports, a day it does not show.
-- On the weeks tab (views 6 and 7) an admitted cursor_day also picks the
-- Monday week holding it, as a click on that week's bar does, and the
-- focus row names that Monday in week; a day before the twelve weeks the
-- tab draws is refused with where they start.
-- trace_day picks the session - and resets
-- the window's sport filter when the landed session sits outside it, so the
-- header never claims a filter the trace violates.
-- ghost_day overlays a second session on the trace view at reduced alpha
-- (same scale, same seconds-per-pixel), and only if it is the same KIND of
-- session as the one shown - same sport, same unit - and not the shown
-- session itself; a mismatch is refused with what differs spelled out.
-- The literal word 'none' dismisses the ghost. A database that predates
-- the column gains it on the window's first poll (ALTER TABLE,
-- failure-on-present discarded).

-- the window creates this too; a coach may pre-create it the same way:
CREATE TABLE IF NOT EXISTS viz_focus (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  updated_at TEXT NOT NULL,
  view INTEGER NOT NULL, range INTEGER NOT NULL,
  cursor_day TEXT, trace_day TEXT, ghost_day TEXT,
  trace_id INTEGER, ghost_id INTEGER,
  detail_day TEXT, sport TEXT, family TEXT,
  curve_family TEXT, curve_short INTEGER, map_id INTEGER, weather TEXT,
  sync_state TEXT, sync_new INTEGER, layers TEXT, pane TEXT, week TEXT,
  setting TEXT, text_size INTEGER, place TEXT, places TEXT, lift TEXT,
  demo TEXT, demo_mistake TEXT, demo_form TEXT, demo_muscle TEXT, demo_why TEXT);

-- observe: one row, upserted when what the human sees changes (throttled
-- ~2/s) and on a heartbeat every 30 seconds regardless. Beyond the session
-- it names the day whose detail panel is open on the table, the trace's
-- sport filter, the family the career view is on, the power view's curve
-- (curve_family), the session whose route the map's card is up for
-- (map_id), what the plan view's weather column says for today while the
-- plan view shows it (weather), each NULL when none, curve_short,
-- always NULL since the power view folds nothing, the window's own
-- sync: what its run is doing (sync_state, one of core.Bus.sync_states)
-- and the new activities its last finished run brought (sync_new), the
-- trace's layers the athlete has on (layers, in the directive's words),
-- the side with the keyboard while the coach panel is open (pane,
-- 'coach' or 'views' as a directive's pane names them, NULL while the
-- panel is closed), and the week picked on the weeks tab by its Monday
-- (week, NULL while another view shows or no week is picked; the bar under
-- the pointer is not a pick), and while the settings view shows, its
-- selected row as key=value with the value the window holds, then what
-- became of its last write: `units=imperial saved, was metric`,
-- `age=41 refused 210: age takes whole years from 1 to 120 — got '210'`,
-- `strava=connected` (setting, NULL while another view shows or no row
-- is selected; never a stored credential), and on every view the text
-- size Control with minus, equals or 0 asked for, as a percent from 100
-- to 200 (text_size; a window too small for that size draws at the
-- largest size it fits), and while a map mode shows two places or more
-- the open place and every place, one to a line, as the map's row writes
-- them (place, places), and while the lifts tab shows the lift open on it
-- as logged (lift) and what its stage shows: the exercise the body does
-- (demo), the mistake in view by its label and its form (demo_mistake,
-- demo_form), the muscle shown alone (demo_muscle), or why no movement
-- shows (demo_why)
SELECT view, range, cursor_day, trace_day, trace_id, ghost_day, ghost_id,
       detail_day, sport, family, curve_family, curve_short, map_id, weather,
       sync_state, sync_new, layers, pane, week, setting, text_size, place, places,
       lift, demo, demo_mistake, demo_form, demo_muscle, demo_why, updated_at
FROM viz_focus;

-- a focus write that failed: one row, in a table of its own because the
-- write that failed may be the focus row's. The window replaces it when a
-- failure has other words, and deletes it when a write lands after one it
-- recorded or when it quits by ESC.
CREATE TABLE IF NOT EXISTS viz_focus_error (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  failed_at TEXT NOT NULL,   -- datetime('now') when the record landed
  error TEXT NOT NULL);      -- SQLite's message, e.g. database is locked
```

The focus row has a liveness rule, and a reader must apply it: a row is **live** only while `updated_at` is younger than
the window's published `focus_staleness_seconds` (90 s, three missed heartbeats). A window closed by the OS button, or
crashed, leaves its last row behind, and without the rule that row reads as "the athlete is looking at this" forever.
Quitting with ESC deletes the row, so **no row** is the clean "nobody is looking"; if that last write fails (a locked
database), the row it leaves behind is retired by the same staleness rule, and a coach reading within the window sees a
stale-but-live row for at most 90 s. `stride viz --json` applies the rule for you: its `focus` object carries `present`,
`live` and `age_seconds` beside the fields, so an agent never computes the age itself, and `view_name` beside `view`:
the name the published `views` list gives that id, empty when the list names none. A view id is not the position of its
tab in the nav, so a reader names the screen the athlete has open by `view_name`, never by counting tabs.

A focus write can fail while the window runs: SQLite answers `database is locked` when another program holds a write on
the database past the window's busy wait. The window keeps drawing, retries on its usual schedule, and says so in its
header chip ("focus not saved - database is locked") for as long as its writes fail. A sync in flight keeps the chip,
since a sync is itself a writer and the athlete asked for it; the failure shows once the sync ends, if writes still
fail. The window also records the failure in `viz_focus_error`, and `stride viz --json` serves it in `focus` as
`write_error_known`, `write_error` and `write_error_at` while it is current: stamped at or after the row's `updated_at`,
or with no row at all. A reader that finds `live` false reads `write_error_known` before concluding the window is
closed. The record is a write too, so while every write is refused the chip is the only sign, and the record lands on
the first failed attempt whose second write gets through.

The same payload carries `history`: the last ten directives, newest first, each with its `status`, `error`, `applied_at`
and the `view_name` of its `view`, so verifying a directive is a read of the command, not a query on the table. It is
empty while no directive has been written. An id of -1 means the directive did not name that session, the value could
not be read as an integer, or the row predates the id columns.

The lifecycle those rows go through — stale, superseded, pending until the applying frame reports, applied — is one
definition in the pure `core.Bus` module, executed by the window every second and by `stride viz tick`, which runs one
poll-and-mark cycle (expire stale requests, set aside all but the newest, mark it applied) against the database without
a window (its `--no-ack` leaves the winner pending, the state a window crashed between apply and report leaves behind).
The e2e suite drives the tick, so every state above is tested where no window can open; the tick refuses a capture,
since it has no window to capture, and a family, short, layers or pane outside `core.Bus`'s words, and honours every
other field, since judging one needs the window's model. Unlike the window, which polls again a second later and lets a
missed write heal itself, the tick is one shot whose payload says `acked`: a sweep, supersede or mark that does not land
fails the command with an error envelope rather than reporting a cycle that did not happen.

Everything the two paragraphs above hand-list — the view numbers, the directive fields, the staleness window — is also
self-published by the window at every launch, and `stride viz --json` serves it. When this prose and the binary
disagree, the binary is the one telling the truth: discovery for a tool goes through the command, not this file.

The window publishes its capabilities (`viz_capabilities`, `viz_views` and `viz_fields`) at every launch and reload, in
one transaction, so a reader finds the last build's tables or this one's and never a mix. A publish that fails leaves
the tables as they were and says why in the header chip ("views not published - database is locked") unless a sync in
flight or a failed focus write holds it. It is tried again each second while the database is locked, and after any other
failure (a read-only file, a full disk) at waits that double up to a minute, until one lands. Every transaction the
window runs, this one and the coach panel's save, is sent to SQLite as one script, so it holds the write lock only while
SQLite works, however slowly the system draws a window it is not showing; one that stops part-way is rolled back, and
when the ROLLBACK cannot run its connection is closed, which rolls it back.

Run ONE window per database. Directives are consumed by whichever window polls first and `viz_focus` carries whichever
wrote last, so a second window silently takes half the directives and half the answers.

Every directive reaches a terminal state, readable back by id:

- `applied` — every field honoured; `applied_at` says when.
- `applied_partial` — the window took what it could; `error` names each refused field and why ("cursor_day 1999-01-01
  not in the series: before the series, which starts 2025-10-12").
- `superseded` — a newer directive arrived before this one was applied; newest wins.
- `stale` — older than 600 seconds when read. A directive written while no window was open must not seize the one that
  eventually launches.

While a field takes the athlete's typing (a settings value, the map's list of places, the lifts find field) or a
recording the athlete started with V runs, a directive that would move the page or the field typed in (a view other than
the one on screen, a lift, an exercise, a mistake or a muscle, a place or a session on the map, a settings row, the
keyboard's side; `Directive.steers`) is held whole: left `pending`, its `error` saying why
(`held while the athlete types in a settings value; it applies when they stop`), and applied by the first poll after. A
capture or a range goes through. One held past the freshness window goes `stale` with that note before
`older than 600 seconds when read`, and `viz show --wait` answers a held request with that note at its timeout.

The winning row stays `pending` until the frame that applied it reports back, so a window that crashes between reading
and applying leaves the directive retryable rather than silently lost — within the same 10-minute freshness window; a
crash retried tomorrow goes `stale`, by design. Rows consumed before the lifecycle existed read `unknown`: their outcome
was never recorded. "applied" means the frame accepted and acted; async work it started (a reload, a session fetch) may
still fail and recover by the window's own rules. Focus writes are throttled (~2/s at most) and only fire when what the
human sees actually changed.

One narrow race leaves a wrong history line behind a right final state: a directive the window applied, whose ack is
delayed by lock contention past the next poll, is swept to `superseded` by that poll if a newer row has arrived,
although the frame did act on it. The screen ends where the newest directive says, which is right; the older row's
status says it never landed, which is not. Telling the two apart needs a sequence number the window would carry from
read to ack, and this app does not need one: a reader who cares looks at focus, not at the losing row.

## Building on the window

The window is a second Roc app on the database the engine writes. It binds roc-ray where the engine binds basic-cli, and
builds on the repo's one compiler pin, since roc-ray names no compiler of its own; set `ROC_VIZ` to that release
locally.

**What the two apps share.** A shared package names no platform, so platform-bound effects live in each app and each
carries its own `Db`. A package can still hold effectful logic that takes the platform's function as an argument. Both
apps import two packages: `src/core`, where a definition both surfaces state goes (`Fmt`, `Sports`, `Units` and the
rest), and `src/net`, the HTTP handling both clients share: the loopback-only seam check (`Seam`), the send path a
refused seam stops (`Client.at!`), and the status, header and JSON body helpers. Each app hands `src/net` its send
function (the engine `|req| Http.send!(req, {})`, the window `|req| acc.io.http().send!(req)`) and keeps its own request
building and decoding per API. A definition only one binary uses stays in that binary. Query semantics both sides need
live in SQL views (every `CREATE VIEW` in `src/cli/Schema.roc`, ADR 0017): change the view, never copy its SQL into a
query.

**The window's own package.** `src/map` holds the street map's pure stack: the protocol buffer reader (`Pbf`), the
vector tile decoder (`Mvt`), the polygon fill (`Bands`), Web Mercator geometry (`Geo`) and the tile pyramid (`Tiles`).
Its header declares roc-ray, because a map point is roc-ray's `Math.Vec2`, the type every window module draws with, so
only the window can import it, and `tools/layer-check.sh` holds it to the same roc-ray release `src/viz/main.roc` names.
The map view (`Map`, `MapNames`, `MapPicker`, `MapPlaces`, `MapList`, `PlaceMap`, `Motion`, its frame's input and
update, `UpdateMap`, and its state, `StateMap`) stays in `src/viz`: it draws through the window's `Labels`, `Scene` and
`Theme`, and a package cannot import an app's modules. The layer check allows the package to be imported by the map
view's modules but `MapList` and `PlaceMap`, which import none of it, by its queries and tile cache (`DbMap`,
`DbTiles`), and by `main`, `Ui` and the label gate's modules (`Gate` and its `Gate<View>` modules), which hold every
view's wiring, model and expects.

**The coach terminal's boundary.** The coach panel's modules (`Term`, `TermGrid`, `TermKeys`, `TermView`, `Agent`, and
the frame's input and update for the panel, `UpdateCoach`) are the window's side of the protocol whose one source is
`term/src/protocol.zig`. They live in `src/viz`, because each reaches the window's `Labels`, `Theme`, `DisplayScale` or
`Platform`, which a package cannot import. `tools/layer-check.sh` holds the boundary instead: outside those modules,
only `main`, `StateCoach` (the panel's state, which holds the session) and the gate import them, and the rest of the
window reaches the panel through `Pane`, which only `Ui`, `Chrome`, `DbState`, `Load`, `Map` and `UpdateMap` import
beside those.

**Grants.** What the window may touch is declared in its own source and listed under "Boundaries this compiler imposes"
below. A new effect is a new declaration, and an undeclared facility stops the app rather than failing quietly. Every
launch path passes the athlete's directory and then the launch directory: the `viz` recipe, the macOS launcher in
`tools/make-viz-app.sh`, and the linux and windows launchers `tools/package-viz.sh` writes.

**Charts.** A chart is described to `src/viz/Chart.roc` rather than drawn. It owns the scales and ticks, the unit
formatter, each series kind's stroke, smoothing and fill, value labels and empty states, and every colour is a
`Chart.Role`, one per meaning, read from `Theme`'s palette. A view that imports Chart calls no Marks series primitive
itself (`Chart.findings`, run by the gate). The map is on Chart too: routes, heat passes and playback's strips are Chart
lines, and the two things it leaves to the frame, a painted picture laid into a box and a street tile's lines, go
through `Marks.picture!` and `Marks.street!`, with the street map's colours stated as Theme tokens of their own. Sport
colours live in `Theme`'s `sport_palette` (its rows are `sport_hues`); a new sport takes a row there, and the distance
expects under it decide whether its colour is allowed.

**The palette.** `src/viz/Theme.roc` is the one source of every colour, the Glacier palette: ice and steel inks on a
blue-black ground and card, the logo's azure, violet and teal for the load lines, gold for earned things, ice for the
streak, a coral red for a warning or a large loss and a soft pink for a small one. The highlight (`Theme.highlight_c`,
`Chart.Role`'s `Highlight`) is Glacier's ice accent, and marks a new best, a threshold change, a test result and, for a
minute, a setting changed on the settings view; no data series wears it. Theme's expects hold every colour it defines at
least `Theme.strava_apart` (CIEDE2000) from Strava's orange, every text colour to 4.5:1 on a card, and every sport
colour to the distance rule against every other sport and every meaning colour, the highlight among them.
`assets/design/tokens.json` carries the same palette and the two faces as W3C design tokens, held to Theme by its
expects, and [the design reference](design.md) shows each role and why, the rules a new view or mockup follows, and the
reference designs.

**A new module** joins `Gate.sources` in `src/viz/Gate.roc`, imported as text and listed, or `tools/layer-check.sh`
fails. A new assertion needs no other edit: `tools/roc-viz.sh` reads the expects from the source and matches each to the
runner's report, which its header explains.

**How it is tested.** Each level proves something the one before cannot:

- `just viz-test` runs the window's pure expects, the label and shapes gates among them, through `tools/roc-viz.sh`.
- The e2e suite cannot open a window, so its viz passes play the window's part by seeding exactly what the window would
  write.
- `just viz-bus` (`tools/viz-bus.sh`) runs the real window headless, drawing nothing, against a fake home with a series
  and a plan, writes directives and reads back what the window wrote. That is where the bus contract is proven.
- CI links the window on every OS and starts the packaged linux window under Xvfb (docs/packaging.md lists the jobs).
- A window-side change still needs a live `just viz` run before it is called working, because the start proof reads an
  empty database.

**Fake athletes.** Every view runs against fake athletes, one per data shape, laid out as a grid of sport by level with
edge cases beside it (ADR 0028). Each is a spec under `tests/athletes/`, checked against `schemas/athlete.json`, which
names the cells of the grid and the edge cases it fills (`tools/athlete-grid.sh` fails when one is left empty) and lists
the steps that build it; the e2e harness's athlete role (`E2E_MODE=athlete`) turns the steps into the files the mock
serves. `tools/fake-athletes.sh` builds each as a sandboxed home through the path an athlete's data takes: the e2e mock
(`E2E_MODE=mock` with `E2E_FIXTURE_DIR`) serves the shape as Strava's activity list, streams, routes and laps on a
loopback port, and `stride auth`, `sync`, `strength import`, `rate` and `analyze` store and score it, then `plan add`,
`complete` and `skip` write the planned sessions a spec lists (the beginner, rich and the swimmer each hold a week of
plan around the day they are built); the mock's token is deleted afterwards. The nopower shape is built by an older
stride release, so the window opens it on an older schema and must migrate before it reads. The shapes are listed under
"The shapes gate" above. Every trained shape but the flat one trains as most athletes do: sessions of 30 to 120 minutes,
most of them easy, a hard one or two a week with 5 to 20 minutes at threshold, some moderate; the flat one makes every
session hard. Four never train hard. The beginner: five months of three or four easy sessions a week, her heart rate
never above the zone 3 ceiling her zones set from Tanaka's age formula through `stride setup max_hr=`, runs and
run/walks from Couch to 5K recorded by a Garmin in Smart mode (samples mostly 8 to 20 s apart), indoor rides on a smart
bike with power, a few rows and rated and unrated lifts; her build fails unless her stored sessions hold no second in
zone 4 or 5 and her stored runs keep that spacing. The easy swimmer: easy pool repeats with long rests at the wall, a
strap on some swims, no test, and three lake swims recorded a sample every 150 s, which doctor names too sparse for a
best. The walker: walks and hikes on a phone's GPS, a strap on some, her zones from an age formula. The heart-rate
gym-goer: the elliptical, the stair machine, classes, lifting and yoga with a strap and no power or distance. Each of
those three fails its build if a stored heart-rate sample passes its zone 3 ceiling, a session holds a second in zone 4
or 5, or a session is scored against a derived threshold. The phone-only runner's runs are recorded as a phone's GPS
records them (samples 1 to 3 s apart, distance in 7 m steps, stops recorded and paused), some holding five repeats, and
its build fails unless `analyze` finds each threshold block and each repeat where it is and nothing in a steady run. The
swimmer swims in 25 m and 25 yd pools in sets with rests at the wall, one sample per length and a lap per interval and
per rest, and in open water on a wrist's sparse, jumpy GPS; the pool_swimmer recording in
`tests/E2eAthleteRecordings.roc` cites the source of each shape.

`tools/viz-shapes.sh` starts the real window on each home and captures views through the bus, every career page by
pressing F, the session trace on each family's newest session with a detected work interval, on each family's newest
session whose share of work is not told or that was not read, and on the newest open-water swim with a told share, and
the map's heat and play modes only for an athlete whose sessions hold a route; a directive that does not close `applied`
with a fresh PNG fails it. Each athlete's upload carries doctor's answer on the home as built, `doctor.json`, which the
health tab's fixtures under `src/viz/fixtures/` are refreshed from. `just viz-shapes` runs both scripts on macOS into
`captures/shapes/`; CI's `viz-shapes` matrix runs them under Xvfb, one job per group of athletes `viz-build-linux`
names, which must hold every athlete `tools/fake-athletes.sh --list` names, for every view the window publishes, and
uploads each athlete's PNGs as the `viz-shapes-<athlete>` artifact. A new view or mode joins both halves: its fixtures
in `src/viz/Shapes.roc` and its id in that capture step's view list; a new athlete joins a group in `viz-build-linux`'s
grouping step.

## Boundaries this compiler imposes

- What the window may touch is declared in its own source, and a declaration is matched against the text of a path. The
  athlete's directory sits under a home known only at run time, so it cannot be written there: the launcher resolves it
  and passes it as the first argument (the launch directory is the second), and the startup config is built from argv.
  The window declares that directory read-write, its working directory read-only (the checkout for `just viz`; the
  athlete's home for the packaged launchers, which change to it before they exec), the lift demo library's folder
  read-only when the launcher names it with `--demo=`, four programs, one network origin, sixteen loopback addresses,
  the clipboard's read and one environment variable. The programs are `stride` for the CP fit; `sh`, which asks `date`
  for the zone offset under the configured timezone, `pwd` for the working directory, `od` for the coach terminal's
  token, `uname` for whether the window runs on macOS, which decides the coach's paste chord, and `command -v` for
  whether the PATH holds `stride-term` and which of Claude Code, Codex and Antigravity it holds; `stride-term`, the
  coach terminal's helper, by name and as the build `just term` leaves in a dev checkout, which runs only when the PATH
  holds none, run only while the window offers the coach panel (see the coach terminal's section), whose child on its
  terminal is the coach's agent, so no declaration names that agent; and `powershell`, which asks Windows for that
  offset where there is no tz database to ask, after the zone's IANA name is mapped to its Windows id through CLDR's
  table (`core.Platform`). roc-ray names no operating system to grant by, so all of them are declared everywhere; the
  window runs `powershell` only when the `sh` script yields no offset for a name that table maps. The origin is
  OpenFreeMap's, for the map tab's street-map tiles; the addresses are TCP connections to 127.0.0.1, ports 47821 to
  47836, on the first free one of which the helper serves the coach terminal. The clipboard is read on the coach's paste
  chord and never written. The variable is `STRIDE_VIZ_STILL`, read once at start, which the capture tools set to 1 to
  run the window still (see "Still captures"). Captures need no declaration: the platform writes them beneath
  `captures/`, relative to the working directory, and a capture's status row names the file by that directory's absolute
  path. Nothing else: no other variable, no other origin, no other program, no clipboard write. Launched with no
  argument, the window opens and says it has no database.
- `has` is a reserved word; uppercase identifiers are types.

## The power view (TAB)

The screen that answers "am I getting stronger?": the power-duration curve, the athlete's best power at every duration
the curve's ladder has, in the window against the same-length window before it.

A headline under the chips says what changed, from the durations the table lists that both windows hold a best at: which
held (their change reads `same`), then what fell and what rose: one duration with both values, two by name with the one
that moved most given both values, and more by their count, each run that moved alike by how much,
`Your power is down at 6 of 8 durations: 11% at each from 5 seconds to 5 minutes, and 5% at 60 minutes. It is up at 10 minutes, 277 W against 251 W, and at 20 minutes, by 4%.`
(on a pace curve, `faster` and `slower`). With nothing to compare it says what the windows hold instead:
`Nothing in the 90 days before to compare with: your power runs from 320 W for 5 seconds to 262 W for 5 minutes.`, one
value said once when every duration holds it, or that this window holds no best. The engine reads how hard the sessions
behind each window's bests were (`bests_reading` in `stride power-curve` and `stride pace-curve`). When both windows'
bests stand on sessions the engine split and found easy, the bests are easy efforts, and a rise in them is no gain in
what the athlete can do; when one window held a hard session and the other only easy ones, the two windows' bests do not
compare. The headline says which, then reads what did change, the engine's power or speed per heartbeat on steady
sessions of the sport (`efficiency` in the same commands):
`No ride behind these bests, in the last 90 days or the 90 before, was hard, so they are easy efforts, not your limits. On steady cycling, your power per heartbeat is up 6% against the 90 days before.`,
or `The last 90 days held a hard ride and the 90 before did not, so their bests do not compare: ...`. Where the engine
compares the bests only because some sessions behind them carried no heart rate to split, neither window holding a
session it calls hard, the window reads them as easy efforts too, in the words of what it knows:
`No walk behind these bests, in the last 90 days or the 90 before, was hard where heart rate could tell, so they read as easy efforts, not your limits.`
Where the engine read no change on steady sessions, the headline ends on its `reason`: too few steady sessions in each
window, or a sport the trend never reads, as a walk. The engine counts such a session toward no threshold unless it is
marked as a test.

Under it, the chart's card at the left and the table's card at the right. The chart puts duration across on a log axis
from the ladder's shortest rung to its longest, 5 seconds to an hour on a power curve and 5 to 20 minutes on a pace
curve, so 5 to 15 seconds stands as far apart as 20 to 60 minutes, each rung named under the plot (`5s`, `1m`, `1h`).
This window's bests are a line in the sport's colour and the window before's a grey line; the threshold the engine
scores with is a dashed level in teal, named with its value in the key (`FTP 235 W`, `threshold 4:20 /km`), and drawn
only when the engine names one. The window's shortest and longest bests and its 5 and 20-minute ones carry their values
with their unit, each where it has room. The value axis reads round watts, the unit once on its top label; a pace
curve's reads round paces, the faster higher. A window before with no best at any duration is said once in the key
instead, naming what a best is read from (`the 90 days before: no rides with a power meter`,
`no runs with a recorded pace`).

The table reads every rung the chart draws but the 15-minute power best (`Curve.card_skips`): `effort`, `now`, `before`
and `change`. Beside the coach panel, at 650 by 494 points, the card holds the other eight power rungs with its note's
status line in view, and a ninth row would push that line out of it; the 15-minute best stays a point on the curve, and
a row of `stride power-curve`'s table and JSON. A power cell carries its unit (`320 W`); a pace cell leaves it to the
card's title, which names it once (`your bests /km`). The change is the percent a power best moved, whole (`-25 %`), or
the seconds a pace moved, with its direction (`10 s faster`), teal for a gain, coral for a loss and `same` in grey when
it rounds to nothing; a best only one window holds shows `-`.

Under the table, in the muted ink, one sentence on what the curve shows and why, never what would move it (ADR 0012): a
curve level from its shortest rung says no shorter effort went past that best
(`No effort under 5 minutes in the last 90 days went above 277 W, so the curve is flat from 5 seconds to 5 minutes.`), a
curve level at every duration says so, a duration with no best says the window holds none there, and with an earlier
window to compare, how many durations fell against it, or `Nothing fell against the 90 days before.`. Over bests the
engine reads as easy efforts in both windows, the sentence says what the curve shows:
`These bests come from easy walks: the curve shows the pace your easy walks hold at each duration, not a limit.`

Under a hairline, the note on the threshold (`src/viz/BestsNote.roc`), in three levels that read apart. A status line in
the bright ink behind a dot in the health tab's verdict colours: teal for a threshold that is set, gold for one that
needs attention (none yet, an unjudged threshold, a test due, an answer that could not be read), grey for a sport that
uses none (`No threshold pace for walking`). Then at most two bullets in the muted ink: why, then what would set it,
each the engine's sentence or the view's own split where the lines below join them, the first letter raised:
`Best 20 minutes 96 W, with 0:00 above zone 3 at most; an FTP needs 5:00 there in one of them.`, then the engine's
`ftp_next`, ending in its marked test's command (`stride mark <id> ftp20`). A command the engine marks with backticks,
and a value (a time such as `6:40`, a number with its unit such as `96 W`), are drawn in the data face. A bullet left
free takes the critical power or pace the window's 5 to 20-minute bests give with a usable fit
(`Critical power 252 W, from your 5, 10 and 20-minute bests.`), or what would set one. Last, in the faint ink, the data
note: the engine's sentence on bests covering more time than their duration, read between a sparse recording's samples
or inside a swim's longer lap (`bests_span_note`). No text in the card wears gold; the dot carries the attention.
Nothing is cut: a card with no room for all its rows scrolls (Widths).

The threshold is the engine's own, the number it scores with and `stride zones` reports for rides: `stride power-curve`
names it as `ftp_w` (`stride pace-curve` as `threshold_speed`), the 60-day derivation (the best 20 minutes of the last
60 days times 0.95, once two sessions carry one; for a swim, critical swim speed through the fastest 400 m and a
separate faster 200 m of two swims whose heart rate shows a hard effort) raised to a marked test in force, with
`ftp_source` (`threshold_source`) saying which of the two set it. Whether a test is due is the engine's answer, the
command's `test_due` with its reason and next step, read over the engine's fixed 90 days whatever window the tab shows,
the answer the health and settings tabs show too (ADR 0020's update of 2026-12-30); the note's dot then wears gold. The
engine calls a test due when its critical power fit (critical speed on a pace curve) over those days is not usable and
no marked test is in force. A usable fit is one the engine published with W' between 5 and 40 kJ (D' inside the sport's
own band on a pace curve: 5-100 m swimming, 50-400 m on foot, and an erg's speed fit standing with its power fit), and a
marked test stays in force for the engine's 90 days. The bands are core Fit's, the rule the engine refuses a fit by, so
the tab never shows a model the engine would not spend, and a fit's r2 never refuses it (ADR 0013). The engine also
refuses a fit with a best more than 3% above its curve, which then reaches the tab as no fit. The note's cases, each
written as its status, then a dash and its bullets:

- due, with the engine's reason:
  `Test due: FTP now 241 W - your 5, 10 and 20-minute bests of the last 90 days were not flat out by heart rate - a 20-minute ride as hard as you can hold sets a new FTP`
  when fewer than two of the bests were hard by heart rate, naming the durations heart rate judged not hard apart from
  those that `had too little heart rate to judge them`; that the hard bests `don't fit one curve` when they fall on no
  curve, or are `too far apart for both to have been flat out` when the curve through them leaves a reserve no athlete
  holds, each naming only the bests the fit read; that it has
  `fewer than two of your 5, 10 and 20-minute bests from the last 90 days, so it can't check your FTP yet` when fewer
  than two durations hold a best. A pace curve asks for 20 minutes as hard as you can without stopping and names the
  threshold pace; a swim's reason reads its 400 m and 200 m efforts, and its step says
  `a 400 m and a 200 m swum flat out set a new one`;
- a threshold a told effort set (ADR 0032): `told FTP 200 W`, teal, with doctor's words for the told effort;
- a derived threshold no heart rate judged: `FTP 114 W, not confirmed`, gold, with why it may stand on easy sessions and
  what settles it (`Curve.unjudged_words`), or doctor's words when a told effort is on record;
- a marked test that set the threshold (it is at least the derivation): `FTP 246 W - set by your test on 10-27`;
- a marked test under the derivation, which then sets the threshold:
  `FTP 241 W - from your best 20 minutes of the last 60 days, higher than your test on 11-14` (`faster than` on a pace
  curve, and `from your 400 m and 200 m efforts` on a swim's);
- a usable fit and no test: `FTP 241 W, no test due`, with the critical power from the fit as its bullet;
- no critical power because too few of the window's 5 to 20-minute bests were all-out efforts (the engine's `fit_status`
  `no_hard_effort`): the line adds
  `No critical power yet: too few of your 5, 10 and 20-minute bests of the last 90 days were all-out efforts. A 3-minute and a 12-minute all-out effort in one ride would set it.`,
  the effort named for the curve's sport; a walk's or a hike's pace curve, whose speed never scores, asks for none;
- no threshold, by the engine's own answer: `No FTP yet -` followed by the engine's reason and what sets one
  (`ftp_reason` and `ftp_next`, or `threshold_reason` and `threshold_next`), for example
  `your best 20 minutes, 96 W, spent no time above zone 3; an FTP needs a 20-minute best with 5:00 above zone 3`; an
  engine that gives no reason leaves `No FTP yet - ride 20 minutes hard twice within 60 days to set one`, and on foot it
  adds the other way in, `or run 5 km as fast as you can and mark it as a test` (`stride mark <activity_id> 5k`); a
  swim's names what sets its critical swim speed,
  `No threshold pace yet - a hard 400 m and a faster 200 m between rests in two swims within 60 days, or a CSS test, sets one`
  (`stride mark <activity_id> css`), the text every surface that reports a swim's missing threshold uses
  (`Sports.css_how`); a swimming page with no threshold says its unrated swims without heart rate go unscored, with the
  same text;
- an answer that could not be read (the command failed, or a `stride` that predates `ftp_w` answered without it):
  `Your FTP could not be read from stride - press R to try again, or update stride`, which asks for no test and names no
  number.

The tab draws one curve at a time, named by a curve key: a sport family's head for that family's POWER curve, or
`pace:<sport_type>` for that sport's SPEED curve. Speed is keyed by the exact sport type because critical speed is
fitted per sport, a pool swim and an open-water swim sharing no speed model, and only the sports whose effort is their
pace (the run, walk, swim and rowing families) take a pace curve: a ride's speed follows the terrain. A sport whose
sessions on record were done at both of its settings (a ride outdoors and indoors, a run outdoors and on a treadmill, a
row on an erg and on the water, a swim in a pool and in open water) keeps one pill and gains a setting toggle beside the
pair, in the sport's own words, which narrows every block of the view to that setting (ADR 0003); the view opens on the
setting of the sport's latest session, and a sport with one setting on record shows no toggle. A curve at a setting with
no best in its window while the other setting holds some says where the sessions were and which toggle draws them.

The chip row's controls come from the data. Left of the range control, right-aligned, the sport control lists the curves
the athlete has on record, never a fixed list, in one order on every page (bike, row, run, then every other sport the
athlete has, most-used first), as many as fit beside the title, the one on screen always among them: in power mode every
power family (a family whose only watts are Strava's estimate included: its page says "cycling: estimated power only (no
power meter)", the words `stride doctor` and `stride power-curve` use), then each pace sport whose family has no power
curve; in pace mode the reverse, so every curve is one click away. An athlete with swims gets a swim segment, one with
no rows gets no row segment. With one sport in the mode on screen there is nothing to pick and the title already names
it, so the sport control is not drawn; with no curve on record it is not drawn either. A family's segment carries its
own short word (`bike`, `row`, `run`, `walk`, and `hike` beside it), and a sport outside every family its name in plain
words, the career view's `sport_word` (`stand up paddling`), the segment widening to hold it; the title names the sport
the same way (`your best cycling power`, `your best trail run pace`). Left of the sport control, a power and pace
control switches between the two curves of the sport on screen, shown only when that sport has both: a ride has no pace
curve, so a bike curve shows none. The range and the sport control keep their places whether the pair shows or not. Each
switch reloads the curve, the window before, the record book and the fit. Until they land, the view keeps drawing the
curve it shows, whole: its segment and range lit, its title, colour, units, threshold and values, with `loading...` on
the table's card. One curve's numbers never stand under another's name, however long the engine takes to answer. At
launch the tab opens on the athlete's most-trained family of the last 90 days: its power curve when it has one, else its
most-used pace sport, else the first curve on record. With no curve on record it opens on that family's own: its pace
for a pace sport, whose note says why it is empty
(`none of your 47 swims holds 5 minutes of swimming without a rest at the wall, the shortest best this view reads - ...`
when every recorded session of it rests or stops before the shortest rung), its power for cycling; and an athlete who
trains no sport the tab reads, lifting or the gym alone, gets no curve, titled `your best power and pace`, with
`none of the sports you train records power or pace - ...`, never another sport's empty curve. A directive's `family`
field steers the same switch, and the focus row reports the curve asked for as `curve_family`, in the same vocabulary,
`none` for no curve, a name no family or pace sport has, which a directive cannot ask for; it is on screen once its data
lands. R, and a sync that changes the data, choose again while no curve is shown.

A pace curve plots pace up the value axis, the fastest highest, so the faster effort is the higher point and equal steps
of pace are equal heights. It reads pace in the sport's own unit: per 500m for rowing, per 100m for swimming, per
kilometre or mile (as `units` says) for the foot sports. Its axis's ends and every label between stand at round paces,
stepping by one of the round steps every pace axis in the window takes (5, 10, 15 or 30 seconds, or 1, 2, 5 or 10
minutes), with the fastest and slowest bests a quarter step or more clear of the ends. Its changes (seconds per unit,
negative when the window got faster) speak pace, and a pace in the source line reads with its unit spaced
(`now 1:21 /100m`).

The ladder itself - which columns, which family, that zero and NULL both mean unrecorded - is the
`activity_power_ladder` view's, shared with the record book and the CLI's health report; the speed ladder is the
`activity_pace_ladder` view's, shared with `stride pace-curve`, with its rung list in `pace_ladder_rungs`. A rung the
rung list calls not `scored`, a column analyze has filled on no row yet, has no row in the record book, the curve or the
table, so the view says nothing about a best the history may hold. The bests the critical power line is said to come
from are those at the durations the engine's fit reads (core `Fit.fit_secs`: 5, 10 and 20 minutes), never the 15-minute
best the curve draws.

The **values** come from the stored per-activity bests (`activity_metrics.best_*_w`), maxed over the window.
`CAST(ROUND(...))` matters — a bare `CAST` truncates and prints the whole row a watt low; rounded, every value matches
`stride power-curve 90 Ride --json`.

**CP, W′ and r2 come from the engine**, not from a second regression here. The fit is `Curves.hyperbolic_fit`'s job and
a copy in the viz would drift from it, so the view runs `stride power-curve --json` directly — no shell between, so the
window declares that program by name, beside the two it runs for the zone offset under the configured timezone (`sh` for
`date`, and `powershell` where Windows has no tz database) — and extracts each field independently, so key ORDER cannot
silently break the parse, and a missing field reads as an answer that could not be read, which asks for no test and
names no number.

## Session trace view (TAB)

The trace tab: one session drawn as its measured trace, with the detector's blocks shaded behind it when the detector
found any: a work interval in the session's sport colour, faded so every sport's block stands out about as much
(`Theme.work_alpha`), and a recovery, a warm-up and a cool-down in the same faint grey. The picker offers the last 120
sessions carrying a stream this window can plot, whatever their sport; the plotted channel is chosen per session by what
the stream actually holds, watts where a power meter recorded them and heart rate otherwise, and the y axis names its
unit once, on its top tick (`300 W`, `150 bpm`, `4:10 /km`), so the two can never be confused. Heart rate is drawn in
the heart-rate red on every sport, power and pace in the sport's colour, and a compared session in the neutral grey.
Both axes carry labelled gridlines, and the x step follows the VISIBLE span, so zooming in earns finer ticks.

Beside its primary signal the trace draws three layers the athlete turns on and off, from one segmented control on the
title row, right-aligned before the session's name, or with `B`, `H` and `W`: `blocks`, the detector's blocks shaded
behind the trace; `heart rate`, the session's heart rate as a thinner red line on an axis of its own at the right, in
bpm from its lowest beat rounded down to 25 with round ticks and no gridlines of its own, as a heart-rate trace's own
axis starts; and `W′ balance`, the capacity above critical power left through the session, as a thinner line in
fatigue's violet on the same right-hand axis, in kJ from zero to a tenth over the W′ it is read against. Heart rate and
W′ balance share that axis, so turning one on turns the other off. Each segment shows only while the session can show
that layer: blocks where the detector found any, heart rate where the stream carries it and the primary signal is power
or pace (a heart-rate trace, lifting included, offers no second heart-rate line), and W′ balance on every power trace.
Blocks start on and the right axis empty; the choice holds from one session to the next and is kept in config as
`trace_layers` for the next launch. With blocks off the heading still counts them. While heart rate or W′ balance is
drawn a key in the card names both lines, their units and the side each axis reads on: `power (W, left)` and
`heart rate (bpm, right)` or `W′ balance (kJ, right)`. A compared session's ghost is its primary signal only, and the
right-hand line is the shown session's alone, so the plot never carries more than three lines; the comparison row then
says so, `compare, power only: <name>  <date>`, after a line in the compared session's own ink.

W′ balance is the engine's: `stride activity` decides whether the session has one, by the rule core `WPrime` states (the
CP fit of the 90 days before the session is `fitted`, the watts are a meter's, and the balance never falls below zero),
and gives the fit's CP and W′ and the lowest balance. The window computes the line from the same module over the
session's stored power stream, so its lowest and last points are the payload's `min_j` and `end_j`, and draws it at the
samples the power trace keeps, with a dashed violet level at W′ labelled `W′ 7.8 kJ` in the muted ink, a violet dot on
the lowest point labelled with the payload's `min_j` in the bright ink (`2.4 kJ left`, while that point is in view), and
the unit on the right axis's top tick (`8 kJ`). With the layer on and no balance known, nothing is drawn on the right
axis. The key keeps its second item beside a gold dot, the health tab's verdict worth checking, saying which absence it
is: `W′ balance: not known` without a usable fit, `W′ balance: past the fit` for a ride the fit does not describe
(`model_exceeded`). Under it, drawn as the bests note is (`src/viz/BestsNote.roc`), the engine's `reason` splits at its
"; " into at most two bullets in the muted ink, why and then what would set it, each up to three lines, the last cut
with "..." when it runs on; a value (`3.1 kJ`) and a command the reason quotes are in the data face, no text is gold,
and the plot starts under the rows. The model is Skiba's 2012 integral form, with its formula and source in
`src/core/WPrime.roc`.

A lifting session (the WeightTraining family, the gate the engine's `strength_sets` rebuild uses) has no power or pace
for the detector, so its heading names the channel only. Its sets carry no times, so none can be tied to a rise in heart
rate, and the lifts tab lists them: the trace's card keeps the full width, and one line on its first row, after the key
when there is one, counts the exercises stored and points there (`4 exercises - sets on the lifts tab`), the picker row
taking the room right of it. With nothing stored, the line says which absence it is: "no sets logged", or "no sets read"
when the description holds text no adapter parsed (what `stride strength` counts as `pasted_unparsed`).

**How much of the session was work.** A session `stride analyze` read as working and resting states its work share in
the trace's card, on rows of its own under the key's row, the comparison row and the plot moving down to make room, in
the words and units of `stride activity`'s work line (core `WorkShare`): the share of the session that was work, give or
take its error, what the work was called and its working time of the time read, in the bright ink, then the longest
continuous working stretch and the working stretches' pace, or a ride's watts, in the muted ink:
`27% ± 9 running (8:00 of 30:00) - longest continuous 1:00 ± 0:38 - pace 7:15 /km`. Each phrase follows the one before
it on its row and starts the next row where the card has no room for it, and a phrase wider than a whole row wraps at
its words, so beside the coach panel the reading takes two or three rows and is never cut. A walk reads
`93% walking (45:00 of 48:20)`, an open-water swim `97% ± 2 swimming (29:10 of 30:00)`. A session whose share is not
told, or that was not read, says why as every note on a missing number does (docs/design.md, rule 8): a status behind
the gold dot, what stride can't tell (`Running or walking: can't tell`), and the engine's cause as its bullet,
`Its speeds don't split into running and walking: they sit between a walk and a jog, where speed alone can't place them.`,
`The recording's points are too far apart to read.`, `No cadence or distance stream.`; it writes no percent. A session
of a sport the reader does not read, lifting among them, and one with no reading stored have no rows, the lifting
session's exercises line standing as before.

**Cadence.** A ride's cadence, a row's stroke rate and a run's steps stand on rows of their own under the work share's
rows or note, in the words and units of `stride activity`'s cadence line (core `Cadence`), each phrase after the one
before it as the work share's are: the session's rate while moving in the bright ink, then a row's work a stroke and the
work blocks' rates in the muted ink:
`stroke rate 24 strokes/min while rowing - 480 J of work a stroke - work blocks 28 · 29 · 30 strokes/min`. Each block
reads every second from its start to the next block's, a block without a rate keeps its place as `-`, and past six
blocks the row gives their count and range instead (`30 work blocks, 158 to 164 steps/min`), so a long run/walk takes no
more rows than a short one. The window reads them from the session's stored stream by the rule the engine prints, so the
numbers are the engine's. A session whose stored streams hold no cadence, or read 0 throughout, and a sport with none,
has no rows: a ride without a cadence sensor is common and says nothing of the session, so its absence is not a note;
`stride activity` says what is known of it.

The ghost overlay compares the live session against another of the same KIND — same sport, same unit — because an honest
axis is not yet a meaningful comparison: a workout and a ride both plot bpm and still answer no question side by side.
The pair is re-judged whenever the live session changes, so a ghost cannot outlive a switch to a session of another
kind.

This is the auditable view. A table of segments can tell you the detector found seven work blocks; only the overlay
tells you whether a block started before the power did.

The trace is **downsampled in SQL** to about `trace_points` (800) samples, every kth one, about one per pixel of plot: a
long session carries several samples per pixel, and drawing them all shows nothing more. `json_each` reads the stored
stream inside SQLite, which keeps every kth sample before the window reads any.

Both axes divide by the SAME duration, taken from the stream's last timestamp. Deriving it from the segments instead
would stretch partial detector coverage across the full width, and the two can differ by less than a pixel, which hides
the error instead of showing it.

## Screenshots (S)

`S` writes a PNG of the current view into `captures/` under the window's working directory, named for the view.
Reference captures live in `docs/img/`.

These are how the agent reviews its own rendering. Every value drawn derives from JSON the coach already reads
losslessly, so a frame is worthless for judging TRAINING — but it is the only way to see whether the drawing itself is
right. Code can type-check and have every data path diffed against the engine and still overprint one label on another,
render a glyph the font lacks as `?`, format a count as `3.0`, or describe a line in a comment it never draws. The label
gate catches the overlaps and a load named TSS; a capture is how the rest is seen.

![app window](img/form-board.png)

![Power view](img/power-curve.png)

![Session trace](img/session-trace.png)
