# Design reference

This page is stride's design reference. It lists the palette and the type by role, the rules that every new view and
every mockup follows, and the reference designs. The window draws from `src/viz/Theme.roc`. Design work done outside the
window reads `assets/design/tokens.json`, which holds the same values in the W3C design tokens format. An expect in
`Theme.roc` fails when the two files disagree, so neither can change without the other. Each rule below names the gate
or expect that enforces it, or says that it is reviewed by eye. How the window lays itself out is in docs/viz.md.

## Tokens

Every colour token has the role named in its path. Its `$description` in `tokens.json` says where the colour is used.
Each list below gives a token, its colour (or, for type, its face) and why the role has it. `just viz-test` runs the
expects named in this section.

- **The file and Theme agree.** In `src/viz/Theme.roc`, `Theme.design_colors` maps each token to the Theme colour it
  holds. One expect requires the file's colour tokens to be that list, in the same order, each with the same value and a
  description. A second expect requires every colour that Theme defines (`Theme.palette_all`) to have a token. Changing
  a colour in only one of the two files fails the first expect. Adding a colour to Theme without a token fails the
  second.
- **The fonts agree.** An expect in `src/viz/Glyphs.roc` holds the two font tokens to the files the window compiles in.
- **Format.** The file keeps one token per line, the form `Theme.token_lines` reads. A colour is written as a hash and
  six lowercase hex digits.
- **This page names every token.** A gate in `src/viz/Gate.roc` requires this page to name every token in `tokens.json`,
  so a new token is shown and explained here.

### Surface and ink

The ground is near-black with a blue cast. Steel cards sit on it, and ice-white inks are drawn on the cards.

- `color.surface.ground` (`#090c11`): The darkest step, so panels and cards stand out from it without any outline.
- `color.surface.panel` (`#10151c`): Holds the bare text that frames a view. Every text colour clears 4.5:1 on it.
- `color.surface.card` (`#172029`): The one fill for every card and tile (docs/viz.md, Boxes). It is the lightest
  ground, so the contrast rule is measured against it.
- `color.surface.glow` (`#1c2733`): A faint steel at the top of the backdrop. It gives depth and carries no meaning.
- `color.ink.bright` (`#ffffff`): Headlines and values: what to read first.
- `color.ink.muted` (`#b3c1d1`): Body text and legends: a value with no verdict.
- `color.ink.faint` (`#8a9bb0`): Ticks, captions, hints and comparison series. It is also the grey for a sport with no
  colour, so it borrows no meaning.

### Load and meaning

- `color.load.fitness` (`#3cb6f5`): The logo's azure, from the middle of the S.
- `color.load.fatigue` (`#8c6cf8`): The logo's violet, from the summit arrow. It also draws W′ balance on the session
  trace, the capacity above critical power a session spends as it tires. At 4.4:1 on a card it is a line colour and
  never text.
- `color.load.form` (`#19e3c4`): The logo's teal, from the foot of the S.
- `color.meaning.gain` (`#19e3c4`): Anything that improved wears form's teal, so better reads as one colour everywhere.
- `color.meaning.warning` (`#ff5470`): A coral red that leans toward rose: a warm warning that stays far from Strava's
  orange.
- `color.meaning.loss` (`#ff9db0`): A soft pink for a drop too small to warn about.
- `color.meaning.heart-rate` (`#d81b60`): A crimson set apart from the warning, so a heart-rate line never reads as
  "worse". It is a line, never text.
- `color.meaning.earned` (`#f7d36f`): Gold for things that were earned: a peak, a level, a plan's done day. It is also
  the dot beside a verdict worth checking (the health tab's attention, a trace layer with nothing known).
- `color.meaning.streak` (`#9ff0ff`): Glacier's ice accent, for the training streak.
- `color.meaning.highlight` (`#9ff0ff`): The same ice, kept for the rare moments (rule 2).

### Intensity

- `color.intensity.easy` (`#2b6fa8`): A deep azure step for easy time: the calm bulk of 80/20 training.
- `color.intensity.moderate` (`#8a8f99`): A neutral grey for the moderate middle.
- `color.intensity.hard` (`#ff5470`): The warning's coral red, so hard time stands out.

### Sports

Every sport colour stays at least 12 CIEDE2000 from every other sport colour and every meaning colour in normal vision.
It also stays at least 6 apart under simulated protanopia, deuteranopia and tritanopia. Each one clears 3:1 on the
panel, the minimum for a 2 px line. The expects under the rule in `src/viz/Theme.roc` check all of this.

A sport colour means "this sport" wherever it is drawn: its line on the session trace, and also the work intervals
shaded behind that line. An interval wears its sport's colour, not form's teal, because teal means form or a gain and an
interval is neither. Recoveries, warm-ups and cool-downs are all the same faint grey. The sport colours range from a
dark blue to a pale sage, so one opacity would not make their blocks equally strong. Each block instead takes the least
opacity that lifts it `Theme.block_step` (1.4:1) above the card (`Theme.work_alpha`), but never more than
`Theme.block_ceiling`, the opacity the neutral grey needs for that step. Only the swim blue reaches the ceiling. A dark,
saturated blue gains lightness slowly and hue fast, so lifted all the way to the step it would read as a wall of blue,
louder than any other sport. At the ceiling its block stays a little darker and sits as quietly as the others, and its
line stands out more. The ceiling leaves cycling, running and rowing at the opacities the step gives them. Theme's
expects check, for every sport and the grey: each block is that bright and less than 0.03 brighter, except the swim
block, which is held under the step; each block stands further from a recovery than a recovery stands from the card
(CIEDE2000), so a recovery reads as a gap; the sport's line keeps 3:1 on its own block; and W′ balance's violet keeps
3:1 on every block. Two colours fall short. The swim blue is already under 3:1 on the bare card, so its line keeps 2.4:1
on its block. Heart rate's crimson is under 3:1 even on the plain grey block, so it keeps 2.3:1 on every work block.

- `color.sport.cycling` (`#c3eb00`): A deep volt: hi-vis, and dark enough that a screen that is mostly cycling does not
  glare.
- `color.sport.running` (`#a78fcc`): A cool periwinkle that fits the ice and steel.
- `color.sport.rowing` (`#6ecf8b`): Green, like water and grass.
- `color.sport.swimming` (`#4354ea`): Ultramarine. It is too dark for text, so a swimming name is drawn in the muted ink
  (`Theme.as_text`).
- `color.sport.walking` (`#dbe6b3`): A pale sage for walking and hiking, the gentlest sport.
- `color.sport.strength` (`#acac53`): Olive. Lifting has one colour on every view.
- `color.sport.yoga` (`#debadc`): A pale mauve for yoga and pilates.

### The body

- `color.body.muscle` (`#2db84d`): A full green for a working muscle on a lift's demo body and for the bars beside it
  that list the muscles the lift works, and for nothing else. It may sit near rowing's green because it appears only on
  the lifts page, where rowing's colour never shows, and a mistake's mark never shows beside it.

### Ramps and the map

- `color.ramp.volume-1` (`#2c5a86`): How much was done, as one azure rising in lightness: the least.
- `color.ramp.volume-2` (`#3384c6`): The second step of volume, light enough to be the terminal's blue.
- `color.ramp.volume-3` (`#3cb6f5`): The third step of volume, fitness's azure.
- `color.ramp.volume-4` (`#a6e2fb`): The most volume, the lightest azure.
- `color.ramp.speed-1` (`#3cb6f5`): Playback's slowest stretch. The speed ramp runs cool to warm and is the one data
  colour that names no meaning.
- `color.ramp.speed-2` (`#3eb1db`): An azure leaning teal.
- `color.ramp.speed-3` (`#19e3c4`): Teal, the middle speed.
- `color.ramp.speed-4` (`#f7d36f`): Gold, faster.
- `color.ramp.speed-5` (`#ff5470`): Coral red, the fastest stretch.
- `color.ramp.zone-1` (`#4d5a68`): Heart-rate zone 1, recovery, in a grey.
- `color.ramp.zone-2` (`#2b6fa8`): Zone 2, the easy azure.
- `color.ramp.zone-3` (`#8a8f99`): Zone 3, the moderate grey.
- `color.ramp.zone-4` (`#c47284`): Zone 4, a step between moderate and hard.
- `color.ramp.zone-5` (`#ff5470`): Zone 5, the hard coral red.
- `color.map.water` (`#5b7c99`): The street map's water, a steel blue kept apart from every data colour.
- `color.map.park` (`#6abf69`): The street map's parks, a green kept apart from every data colour.
- `color.map.water-fill` (`#293846`): Water laid over the card at a fixed strength, so tiles meet without a seam.
- `color.map.park-fill` (`#233632`): Parks laid over the card at a fixed strength.

### The coach terminal and identity

Each ANSI colour is a palette colour of the same hue, so a program's output reads in the window's palette. Every one
except black clears 4.5:1 on the panel.

- `color.terminal.black` (`#172029`): The card, so black reads as a ground.
- `color.terminal.red` (`#ff5470`): The warning.
- `color.terminal.green` (`#6ecf8b`): Rowing's green.
- `color.terminal.yellow` (`#f7d36f`): The earned gold.
- `color.terminal.blue` (`#3384c6`): The second volume step, since swimming's blue is too dark for text.
- `color.terminal.magenta` (`#ef6cd5`): A pink that only the terminal uses, so magenta stays magenta.
- `color.terminal.cyan` (`#19e3c4`): Form's teal.
- `color.terminal.white` (`#b3c1d1`): The muted ink.
- `color.terminal.bright-black` (`#8a9bb0`): The faint ink.
- `color.terminal.bright-red` (`#ff9db0`): The loss pink.
- `color.terminal.bright-green` (`#dbe6b3`): Walking's sage.
- `color.terminal.bright-yellow` (`#f7d36f`): The earned gold.
- `color.terminal.bright-blue` (`#3cb6f5`): Fitness's azure.
- `color.terminal.bright-magenta` (`#debadc`): Yoga's mauve.
- `color.terminal.bright-cyan` (`#a6e2fb`): The lightest volume step.
- `color.terminal.bright-white` (`#ffffff`): The bright ink.
- `color.identity.strava-orange` (`#fc4c02`): Strava's orange. It is never drawn, and every other token stays far from
  it (rule 6).

### Type

- `font.prose` (Quicksand, `Quicksand-Medium.ttf`): The wordmark's rounded face, for titles, legends, captions and
  hints.
- `font.data` (JetBrains Mono, `JetBrainsMono-Regular.ttf`): A monospaced face for numbers, tables, axis ticks and the
  coach terminal. Digits line up in columns, and a data line never changes face partway through.

## Rules

### 1. An empty state says what, why and what fills it

A view with nothing to draw says three things:

- what it will show;
- why it is empty for this athlete;
- the one action that fills it.

It never writes a bare "no data", and it never shows a zero where a value is absent (ADR 0009). The engine flags absence
and gives the reason. The window passes both through.

**Enforced by** the empty views' gate in `src/viz/GateEmpty.roc`, run by `just viz-test`. In every state a new athlete
passes through, each empty view must write the one line its state calls for, and must not write a zero tile, a legend
over nothing or an as-of with no day. Whether that line names the right action is reviewed by eye.

### 2. The highlight is rare

The ice highlight (`Theme.highlight_c`, `Chart.Role`'s `Highlight`) marks three things on the career view, and one on
the settings view, and nothing else:

- a new best;
- a threshold change;
- a test result;
- a setting changed from the window, for one minute after the engine stored it.

It stands out because it is rare. A peak is gold, a gain is teal, and no data series wears ice.

**Enforced by:**

- a gate in `src/viz/Gate.roc` that requires the only modules naming the highlight to be Theme, which defines it, Chart,
  which maps the role, and Career and Settings, which draw it;
- Chart's expects, which require a best's dot to be the highlight;
- Theme's distance rule, which holds the highlight apart from every sport colour.

### 3. One box per figure

Text that frames a view is drawn straight on the panel. Every figure sits in exactly one card. Text that annotates a
figure is drawn inside that figure's card. A single reading gets a tile of its own. No box sits inside another box.

The full rule and its Theme roles are in [the Boxes section of the window's notes](viz.md#boxes).

**Enforced by** the label gate's `Labels.nested`, which judges every view the rule covers and is run by `just viz-test`.

### 4. Layout follows the width, and text keeps its size

A view takes its layout from the width it is given, at the breakpoints defined in `Theme.width`:

- **Full**, from 980 points, keeps the designed arrangement.
- **Half**, from 600 points, stacks the title row.
- **Narrow**, below 600 points:
  - the tab bar shows icons only;
  - a row of cards stacks, but a C2 view (below) keeps its chart and card side by side while the chart has room;
  - a table drops columns, least needed first;
  - a long line wraps at a word (rule 10); a table cell held to one line may end in three dots on a view outside the
    shared-look gate's `held` list.

**The type ladder.** Text is drawn at the sizes of `Theme.type_ladder`, in logical points: 30, 18, 16, 15, 14, 13, 12,
11 and 10. One size changes with the width: a view's lead sentence is 18 points on a Full view and one fixed step down
the ladder, 16, below it, as beside the coach panel (`Theme.lead_size`; the design canvas draws the same step as 24 to
22 px). The lead never shrinks further, and no other text shrinks to fit: every other size is the same beside the coach
panel as without it. The full list is in
[Widths](viz.md#widths).

**C2: a lead over a chart and its card.** A view whose lead sentence stands over a chart with a card beside it, which
today is the power view (the trace's splits column already shares its chart's top and height, and the weeks and career
views keep their cards in a row above their charts), lays out as the canvas's NarrowWindow artboard, option C2:

- the lead spans the content's full width, and is whole: it never ends in "…" or three dots;
- the chart stands at the left and the card at the right, their top edges and their bottom edges level, wherever the
  chart keeps its least width beside the card (`Curve.chart_least_w`), the views' share beside the coach panel at the
  default split included. The card is as wide as its table needs, and widens where that lets its rows fit: the chart
  gives up width and height first;
- only where the chart cannot keep that width beside the card does the chart stand over the card, both at the content's
  width, the card as tall as its rows and the chart giving up height down to its floor;
- a card whose rows still outrun it keeps the note right under its table and the curve's line after it, so the note's
  status shows first, and then scrolls, a whole row at a time, its heading kept, a scrollbar inside its edge and the
  rows it hides counted at its left (rule 10).

**Enforced by:**

- Theme's expects, which hold the breakpoints, the ladder's order and the lead's one step;
- the power view's gate in `src/viz/GateCurve.roc`, which holds every fixture at every gate size in both faces to the
  lead at its size and whole, to the two arrangements, to no text ending in three dots, and to every row of the card
  being reachable, and every curve in the canvas's 650 by 494 view and in the views' share at the default split to the
  pair side by side with the note's status on screen;
- the label gate, which judges every view at half the default window, at the narrowest panel share, at 100% and on a
  wide display;
- the lifts view's gate in `src/viz/Shapes.roc`, which holds every lifter in the shapes, at every gate size and in both
  faces, with the movement showing and not, to no text ending in three dots;
- `tools/viz-pane.sh` (`just viz-pane`), which checks that every view's wordmark measures the same beside the open panel
  as with the panel closed.

The tab bar keeps every tab reachable at every width: the pills are the tabs in their order, inside the content's width
and clear of each other, a click picks the pill under it, and the health tab's gold dot is drawn only on the health
pill's top right corner. **Enforced by** the expect at the end of `src/viz/GateChrome.roc`, which checks the gate sizes
and widths from 400 to 1512 points, a coarse step apart and at both sides of the breakpoints and of every width where
the title row stacks, with the coach panel's flag off and on and the panel closed and open.

### 5. Two faces, compiled in

Quicksand carries prose. JetBrains Mono carries numbers, tables and the terminal. Both are compiled into the binary, and
the window stops rather than draw in another face.

**Enforced by:**

- Glyphs' expects (`src/viz/Glyphs.roc`), which hold the compiled faces to the files in `assets/fonts/` and to the two
  font tokens;
- the label gate, which measures text in both faces.

### 6. Nothing near Strava's orange

The window wears no colour of Strava's. No colour it draws comes within `Theme.strava_apart`, 20 CIEDE2000, of Strava's
`#fc4c02`. The nearest is the warning, at 21.3.

**Enforced by** an expect in `src/viz/Theme.roc` that measures every colour Theme defines. A second expect requires that
an ember orange, a ride orange, an orange coral and a salmon all fail the same distance.

### 7. Every icon is Lucide's

Every icon the window draws is a [Lucide](https://lucide.dev) icon (ISC licence, shipped as
`assets/fonts/ISC-Lucide.txt`): its SVG is rendered to a white PNG under `img/weather/` or `img/icons/` by
`img/make-icons.sh --lucide`, and the caller tints it with a Theme colour as it draws (`Marks.icon!`). No icon is drawn
from lines, boxes or circles. The tab bar's icons are listed with their Lucide names in
[the window's notes](viz.md#icons). The coach panel's emoji are not icons: they are the pictures a program's text holds,
drawn in their own colours from Twemoji's atlas (`Marks.cutouts!`, docs/viz.md, the coach panel).

**Enforced by:**

- `img/make-icons.sh --check`, which holds every icon to the hash its render pinned and to its shape: its size, every
  visible pixel pure white;
- the marks guard in `src/viz/Gate.roc`, under which a module draws a texture only through `Marks.icon!`, tinted by a
  Theme colour, or `Marks.cutouts!`, the one image drawn in its own colours;
- NavIcons' and Chrome's expects, which give every tab an icon file of its own;
- `tools/package-viz.sh`, which carries every icon in every package and checks each one's hash.

### 8. A note on a missing number is a status, bullets and a data note

A note that says why a number is missing, or how it was set, is said in three levels, as the canvas's BestsNote artboard
draws it, and every view draws it through the same code (`src/viz/BestsNote.roc`): under a card of bests, the threshold;
under the session trace's key, why W′ balance is not known, the key's item beside its gold dot standing as the status.

- one status line in the bright ink, behind a dot in the health tab's verdict colour: teal for set, gold for needs
  attention, grey for not used;
- at most two bullets in the muted ink: why, then what would set it. The words are the engine's and the view's own
  sentences, split where they join, never new ones. A command and a value are drawn in the data face. Where the note
  pushes a plot down rather than scrolling in a card, each bullet keeps to three lines, the last cut with "...";
- last, only when the recording needs one, a data note in the faint ink.

No text in the note wears gold: gold stays on the dot, so it still means "look here", as it does on the health tab.

**Enforced by** BestsNote's expects, which hold the split, the faces, the cut and that wrapping keeps every word; the
power view's gate in `src/viz/GateCurve.roc`, which holds every fixture at every size in both faces to no gold text in
the card, the status's dot in its tone's colour and at most two bullets; and the trace's gate in
`src/viz/GateTrace.roc`, which holds the W′ note's bullets, faces and cut.

### 9. Every filled mark has one style

Every bar, stack, cell, pill and key is drawn by `src/viz/Marks.roc` with the sizes named in `src/viz/Theme.roc`. A
chart reaches the bar and stack helpers through `src/viz/Chart.roc`'s series. A difference between two marks always
means something:

- A bar is `Marks.bar` (Chart's `Bars` or `Columns`): rounded by `bar_r` at its value end and square at its baseline, so
  a bar below zero is rounded at its lower end. It wears the one bar gradient. A planned bar is `Marks.bar_outline`, the
  same outline unfilled, and an unfinished one is fainter (`RunningBars`, or a `Running` stress).
- A stack is `Marks.stack` (Chart's `Stacks` or `Stacked`): its parts stand `stack_gap` apart and are rounded by `seg_r`
  where they meet a gap. Its last part ends in `bar_r`, as a whole bar does.
- An interval block is `Marks.shade` (Chart's `Blocks`): a flat, square ground behind a line, not a bar.
- A repeat is `Marks.repeat` at the box `Marks.repeat_box` gives (Chart's `Repeats`): one effort floating at its level,
  as a pool swim's repeat at its pace. It is a stack part standing alone: `rep_h` tall, `stack_gap / 2` short of its
  span at each end, so repeats that meet stand `stack_gap` apart, rounded by `seg_r` and filled flat, since it has no
  baseline. It is never narrower than `rep_min`. A plot that draws repeats shades no blocks. A set of them is named
  under `Marks.bracket` (Chart's `Brackets`), a hair rule in the baseline's ink.
- A heat cell is rounded by `cell_r`, and a pill or chip behind a word by `chip_r`. A pip, a rail and a switch are
  `Marks.capsule`.
- A key square is `Marks.swatch_bar` at the box `Marks.swatch_box` gives: `swatch` wide, rounded by `swatch_r` and
  filled flat, whatever it names. Every key mark, square, line (`Marks.swatch_line_box`) or dot, is centred on its
  label's line, and its label starts `key_gap` after it (`Marks.label_x`). A ramp's squares are `Marks.swatch_run`,
  `stack_gap` apart.

**Enforced by** the marks guard in `src/viz/Gate.roc` (`Marks.findings`): a view gives `Marks.round` its radius only as
a Theme token, sets no corner of its own and names none of a key's sizes, so every key comes from Marks. Marks' expects
hold the bar, stack and key geometry. Whether a new kind of mark takes the right corner is reviewed by eye.

### 10. Every page shares one title row, one footer and one right edge

The parts every page has are drawn by one helper each, so the pages line up:

- **The title row** (`Chrome.title_row`). The lead starts at x 36, in the prose face at `Theme.lead_size`, muted, its
  top centred on the chip row. The row's controls are right-aligned to end at width − 40, in the view's order,
  `group_gap` apart, a status pill the last, and a mode switch the last of all, so it stands still as its modes change.
  Where the lead and the controls fit between the edges the row is one line; else the lead takes its line, wrapping at a
  word, the controls take the line under it, 22 high and `row_gap` below, and the cards start that much lower.
- **The footer** (`Chrome.foot`). Prose 13, faint, each hint its key and its words one space apart, 14 points apart from
  x 36, never past width − 40. A line too wide drops whole hints: the window's (resize, glow, record, screenshot,
  update, reload, quit), then the TAB hint, then the view's own from the end down to its first three, then the coach
  panel's but its first, then those three, and the coach panel's first key last. Its baseline stands at least 6 above
  the pane's inside foot.
- **Notes** (`Wrap.to_room`, `Wrap.items`). A note wraps at a word and never ends in three dots; a date stays whole, a
  number stays with its unit, and a list wraps between its items.
- **A scrolling card** (`Scroll.card_at`, `Scroll.hints`). The list scrolls inside its card, which runs its column's
  full height. The scrollbar is 3 wide, 6 in from the card's right edge, from the list's first row to its last. "N more
  below" is 11, faint, at the card's inside left, on a line of its own 8 under the last whole row, and "N more above"
  takes the first line the same way while the list is scrolled.
- **A chart's key** (`Marks.key_row`, `Chrome.key_texts`). Prose 13, muted, each item its mark from Marks then its name;
  every mark a chart draws has an item, and an item names only what is drawn. A key is one row. When it does not fit,
  kinds of the same mark join one group under its noun, the first kind shown by its swatch alone (load, its filled
  square, then none yet and planned), then a long label shortens to its name and its meaning stays on the axis line it
  explains ("Form (above 0 = fresh)" becomes "Form", the zero rule keeping its "fresh above"); a second row is the last
  resort. On the form board a projected day's load bar is a dashed outline named planned, and a plain outline means only
  no load yet.
- **When a page does not fit** (a short narrow window, as 432 x 566 and 500 x 566 beside the coach panel). These go
  first, in this order. Notes after the first drop whole, from the end of their order, into "N more notes - make the
  window taller"; the first note, the no-load note where there is one, never drops, it wraps. The form board's tiles
  stand in one compact row of four, the event card reading the days to the event over "to" and its name ("59 days", "to
  Spring ride"), the name wrapping at a word to three lines at most, never cut, and past them reading "to your event";
  the event's date and projection stay on the Full card. A chart gives way once its plot cannot keep its least height
  (140 points on form, 40 elsewhere); key and plot go together, and one line takes the chart's place: "the curve is
  hidden - make the window taller", or "the chart is hidden - make the window taller" for bars. A card's rows go into
  its count, whole rows only. A card that cannot show one row and its count is not drawn, and a line names what it
  holds: "your bests, N durations - make the window taller". Never dropped: the title row with its controls, the lead,
  the first note, a count line, a threshold's status with its next step, and on lifts in suggested mode the "left out:"
  line, which wraps. At the default window with the coach open at the default split (views 500 x 566) and on anything
  larger, no chart hides and no card gives way whole: the plot keeps 100 points there, 140 staying the goal at Full, and
  hiding starts only below that size.
- **The right edge.** Every card, the map and every right-aligned title item ends at width − 40, and cards side by side
  share a bottom edge.

**Enforced by** the shared-look gate in `src/viz/GateLook.roc`, run by `just viz-test`: over every fixture athlete of
the views it holds, at every gate size and in both faces, no text stands past the content's edges, none ends in three
dots, no line opens with a unit its number left behind, every count of hidden rows stands inside a card, the title row's
controls end on the right edge and its lead starts on the left, and cards side by side share a bottom edge where both
end their columns or both stand over one card. Its own expects prove each check by a scene that breaks it.

## Reference designs

These are the artboards from the design canvas, exported so that later work does not need access to the canvas. The
palette proposal is the source of the colours above. The other five artboards show layout and content and use the
palette that came before it, so take their colours from the tokens.

**Health view in the window.** Five verdict tiles show what the engine knows: data, scoring, thresholds, zones and sync.
Under them, each sport's threshold has its reason and the one next step, and a card shows what easy training reveals
(efficiency, durability, a zone check).

![Health view](img/design/main.png)

**Power tab: the power-duration curve.** The last 90 days' best power at each duration is drawn against the 90 days
before, on a log time axis, with the FTP as a dashed level. A table of bests shows each change. One sentence says what
moved, and one suggests what would lift the curve.

![Power tab](img/design/power.png)

**Weeks: easy and harder.** Each week's time is split by heart-rate zone into easy, moderate and hard, against an 80%
easy line. The weeks that fall short of 80/20 are marked in gold. Three tiles give this week, the 12-week share, and why
80/20.

![Weeks, easy and harder](img/design/weeks.png)

**Coach panel reading doctor.** The coach sits beside the window and explains `stride doctor --json` in plain words. The
row it is talking about is lit in the view, so the athlete reads along.

![Coach panel](img/design/coach.png)

**`stride doctor` in a terminal.** The CLI reports the same areas and verdicts as the window, each with its next action.
The JSON form gives the coach the same report with a reason code per row: one source feeds all three surfaces.

![The doctor report in a terminal](img/design/cli.png)

**Palette proposal.** The palette before this one is shown beside three alternatives, and Glacier was chosen. Its ice
and steel carry the chrome, and no colour comes near Strava's orange. Two changes were made from the proposal: running
became a cool periwinkle and cycling a deeper volt, and Glacier's ice accent became the highlight.

![Palette proposal](img/design/palette.png)
