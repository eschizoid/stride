<p align="center">
  <img src="img/stride.png" alt="The Stride logo" width="480" />
</p>

# Stride

[![CI](https://github.com/eschizoid/stride/actions/workflows/build.yml/badge.svg)](https://github.com/eschizoid/stride/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/eschizoid/stride)](https://github.com/eschizoid/stride/releases)
[![Platforms](https://img.shields.io/badge/platforms-macOS%20%7C%20Linux%20%7C%20Windows-informational)](https://github.com/eschizoid/stride/actions/workflows/build.yml)
[![Built with Roc](https://img.shields.io/badge/built%20with-Roc-7c4dff)](https://www.roc-lang.org)
[![Claude Code](https://img.shields.io/badge/Claude%20Code-skill-D97757?logo=claude&logoColor=white)](#a-coach-that-reads-your-numbers)
[![Codex](https://img.shields.io/badge/Codex-skill%20%2B%20plugin-000000?logo=openai&logoColor=white)](#a-coach-that-reads-your-numbers)
[![Antigravity](https://img.shields.io/badge/Antigravity-skill%20%2B%20plugin-5F6B7A)](#a-coach-that-reads-your-numbers)
[![License](https://img.shields.io/github/license/eschizoid/stride)](LICENSE)

Stride shows you how your training is going, from the runs, rides, walks, swims, rows and lifts you already record on
Strava. It works out your fitness, fatigue and form on your own computer, says in plain words what your training is
building, and lets an AI coach such as Claude Code or Codex plan your next weeks from those numbers. You don't need a
power meter, a heart rate strap or hard sessions for it to be useful, and when a number is missing it tells you why.

<p align="center">
  <img src="docs/img/tour.gif" alt="The Stride app on a beginner's training, one view after another: fitness, fatigue and form with the plan projected ahead, the health page, a run with walk breaks, the week's plan with its weather, the share of each run spent running month by month, and a world map of the places trained in" />
</p>

The pictures on this page show made-up athletes. Most show a beginner, five months into easy runs with walk breaks, easy
rides at home and some lifting. [Install](#install) takes two lines.

## Install

On a Mac or on Linux, open the Terminal app, paste these two lines, and press Return after each:

```bash
curl -fsSL https://raw.githubusercontent.com/eschizoid/stride/main/install.sh | sh
stride setup
```

On Windows, open PowerShell from the Start menu, not as administrator, and do the same with these:

```powershell
irm https://raw.githubusercontent.com/eschizoid/stride/main/install.ps1 | iex
stride setup
```

The first line installs the `stride` command and offers to install the desktop app. The second walks you through
connecting your Strava account, which includes creating your own Strava API app. It then asks for your time zone, metric
or imperial units, your town for the weather, your heart rate zones and one recent best effort for each sport, and then
brings in your history. You can skip the town and the best efforts. Your load and form are ready within the first few
minutes, and the rest of your history fills in behind them. Then open the Stride app.

Connecting to Strava needs an active Strava subscription. Without one, Stride can load the account export that Strava
emails you. [docs/install.md](docs/install.md) covers that, each setup step, updating, and installing from the release
page.

## What you see

### Where you stand

The first view shows your fitness, fatigue and form. Fitness is your training load averaged over six weeks, fatigue is
the same over one week, and form is how fresh you are after today's training. The dashed lines show where your written
plan takes all three. When you add an event, its card shows the fitness and form the plan gives you on the day.

![The form board for a beginner: fitness 15.8, fatigue 16.3 and form -0.5 over 90 days, dashed lines projecting two weeks of planned sessions, and a card for a 5 km event in 43 days with the fitness and form projected for its day](docs/img/form-board.png)

### What your training is building, and why a number is missing

The health view says whether your data is sound and what Stride can't tell yet. A beginner who never trains hard has no
threshold pace, and Stride does not make one up. It says what it found, and the one effort that would set the number.
Beside that, it shows what easy training is building, which is how much of each session you spend working, your speed
for each heartbeat, and how steady your heart rate stays on a long session.

![The health view for a beginner: data, zones and sync are sound, running and cycling have no threshold yet with the reason and the next step for each, and easy training shows 75% of each session working, 3% more speed per heartbeat and 2.3% heart rate drift](docs/img/health.png)

### Each session, and how run/walks grow

The trace view draws one session as pace or power, with heart rate on its own axis and the working blocks shaded. A run
with walk breaks shows how much of it you ran and your longest stretch without a walk. The career view shows that share
session by session, beside each sport's hours for every month since your first session.

| A run with walk breaks                                                                                                                                                                                              | The share of each run spent running                                                                                                                                                                               |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| ![A 40-minute run with three shaded running blocks and walk breaks between them, pace and heart rate drawn together, headed 60% running with a longest continuous run of 8 minutes](docs/img/session-trace-run.png) | ![The career view for running: the share of each session spent running climbs from about 30% to about 80% over five months, and the longest continuous run from a few minutes to 35 minutes](docs/img/career.png) |

### Your plan and the days ahead

The plan view shows the week and the days ahead, each day with its weather forecast. A finished session shows its target
beside what you did. The plan comes from your coach, or from you with `stride plan add`.

![The plan view: today is a rest day with its forecast, three sessions this week are done with each target beside what was recorded, and the coming days list an easy run with the weather for each day](docs/img/plan.png)

### Easy and hard, week by week

The weeks view splits each week's time into easy, moderate and hard by heart rate zone, against the line at 80% easy.
The lifts view takes one lift at a time, from the sets in your Strava strength log, which your coach brings in: its
heaviest weight a day, its estimated one-rep max and how that has moved over twelve weeks, and, for a lift Stride knows,
its movement on a 3D body with the muscles it works and the mistakes to watch for.

| Easy, moderate and hard time                                                                                                                                                                             | Lifts                                                                                                                                                                                                                                                                               |
| -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| ![Twelve weeks of training time as stacked bars of easy and moderate time against a dashed line at 80% easy, with each week's hours and easy share under it and no hard time at all](docs/img/zones.png) | ![The lifts view for a beginner: the goblet squat on a 3D body with its working muscles in green and three mistakes to watch for, its heaviest weight from 8 kg to 18 kg and its one-rep max rising from 17 to 24 kg in twelve weeks, beside the list of lifts](docs/img/lifts.png) |

### Where you trained

The map view draws every route with GPS on a street map, as lines, as a heat map, or replayed all at once. When you have
trained in more than one place, the `world map` button opens a map of all of them with a list you can search.

| Routes on the street map                                                                                                                                | Every place you trained in                                                                                                                                                                                   |
| ------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| ![Four running loops drawn over a dim street map of west Philadelphia, with a row of the four places the athlete has run in above it](docs/img/map.png) | ![A world map with a dot for each of four places, Philadelphia, Montréal, Lisboa and Ciudad de México, beside a list of them with the sessions in each and the date of the last one](docs/img/world-map.png) |

Map data © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors, as vector tiles from
[OpenFreeMap](https://openfreemap.org) in the [OpenMapTiles](https://openmaptiles.org) schema. The routes are invented
loops.

### If you train with power

A trained athlete gets more from the same views. The power view compares your best power at each duration with the 90
days before and fits your critical power, and a ride's trace shades each hard block it found.

| Best power at each duration                                                                                                                                                                                                               | A ride with its hard block                                                                                                                                          |
| ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| ![The power view for a trained cyclist: the last 90 days' best power from 5 seconds to an hour against the 90 days before, the FTP as a dashed line, and the bests in a table with the critical power under it](docs/img/power-curve.png) | ![The trace of a 45-minute ride with power: the 20-minute hard block Stride detected is shaded and heart rate is drawn on its own axis](docs/img/session-trace.png) |

## A coach that reads your numbers

Stride has no AI inside it. It gives the AI agent you already use, such as Claude Code, Codex or Google's Antigravity,
the numbers it worked out and a set of coaching instructions. The instructions tell the agent to read Stride's numbers
and never to do training math of its own. You talk to the agent about your training, and it does the following:

- It brings your data up to date, reads your form and your week, and starts with what went well.
- It asks how hard today's session felt when Stride can't score it another way, such as a lifting session or a class.
- It writes the coming days into your plan, with a target for each session on heart rate, pace, power or effort, and it
  moves an outdoor session when the forecast is bad.
- It shows where the plan takes your fitness and form on the day of your event.

The app can hold the coach in a panel beside the views. The `coach` button is there once Claude Code, Codex or
Antigravity is installed, nothing starts until you open the panel, and the agent runs on your own account. The panel
needs no extra install. [docs/install.md](docs/install.md#an-agent-for-the-coach-panel) lists each agent's installer.

To be coached from your own terminal, install the coaching instructions as a plugin:

- Claude Code: `/plugin marketplace add eschizoid/stride`, then install `stride`.
- Codex: `codex plugin marketplace add eschizoid/stride`, then `codex plugin add stride@stride`.
- Antigravity: `agy plugin install https://github.com/eschizoid/stride`.

Any other agent can read [`skills/stride/SKILL.md`](skills/stride/SKILL.md) as its instructions. Everything also works
without an agent, because the app and the command show the same numbers.

## It works with what you record

Stride scores each session on the best data it has, so a phone or a basic watch is enough.

| What you record                                           | What Stride scores the session on  |
| --------------------------------------------------------- | ---------------------------------- |
| A power meter, on a bike or a rower                       | power                              |
| A watch on a run or a swim, or a rowing machine's monitor | pace, adjusted for hills on runs   |
| A heart rate strap or watch                               | heart rate                         |
| Nothing, for lifting, yoga or a class                     | how hard you rate it, from 1 to 10 |

Power and pace are scored against a threshold, such as your FTP or your threshold pace. Stride works each one out from
your own hard efforts, so you never type it in. Until you have a hard effort, you can tell Stride one recent best, such
as `stride tell run 5k/25:00`, and it scores from that until a measured effort replaces it. With neither, your sessions
are scored on heart rate or on your own rating. [ADR 0003](docs/adr/0003-multi-sport-scoring.md) describes how each
sport is scored.

## Why you can trust the numbers

Stride works out every number from your raw activity data, with arithmetic that gives the same answer every time. When a
number can't be worked out, Stride shows a dash or says why, and never a made-up value. Each session records which
method scored it, and `stride doctor` shows the mix.

Your data stays on your computer. Everything Stride knows lives in one file, `~/.stride/db.sqlite`, which you can back
up by copying it. Stride has no server and no account, and it asks Strava for read access only. Besides your Strava
activities, it downloads street map tiles for the map and the weather forecast for the town you set.

## In a terminal

Every view has a command that prints the same numbers. The beginner's `stride summary` starts like this:

```terminaloutput
$ stride summary
── stride report (as of 2026-12-25) ──────────────────

  last 7 days: 4 sessions over 3.1 h, 81% of it easy; fitness 15.8, +0.5 in 7 days; form -0.5 after today's training, balanced
  next planned: 2026-12-25 rest
  running: no threshold pace — your best 20 minutes, 6:40 /km, spent no time above zone 3; a threshold pace needs a 20-minute best with 5:00 above zone 3; one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride mark <id> 5k`
  work share: running 75% of each running session, from 67% in September; longest continuous 35:01, from 25:00
  efficiency: +3% speed per heartbeat on steady running since September

  fitness (CTL): 15.8   fatigue (ATL): 16.3   form (TSB): -0.5
  fitness by sport: running 9.7, cycling 3.2, strength 2.5, rowing 0.3
```

The sample leaves out some lines. `stride --help` lists every command, and [docs/commands.md](docs/commands.md)
describes each one. The ones you use most:

| Command                | What it does                                                      |
| ---------------------- | ----------------------------------------------------------------- |
| `stride sync`          | brings your Strava activities up to date and analyzes them        |
| `stride summary`       | fitness, fatigue, form, load and your easy and hard split         |
| `stride doctor`        | whether your data is sound, and why a number is missing           |
| `stride plan`          | everything a coach needs to plan the next days, weather included  |
| `stride review`        | the week's sessions against their targets                         |
| `stride rate latest 7` | rates your last session's effort from 1 to 10                     |
| `stride events`        | the fitness and form your plan gives you on the day of each event |

## For developers

Stride is one command and one desktop app around one SQLite file, written in [Roc](https://www.roc-lang.org). The
command brings your data in and scores it, the app draws it, and the coach reads the same numbers and writes its plan
back. [docs/architecture.md](docs/architecture.md) has the shape on one page, and
[ADR 0000](docs/adr/0000-architecture.md) the decisions behind it and what the project will never do.

With `--json`, every query command answers `{"schema_version":4,"data":{…}}` on success, and on failure
`{"schema_version":4,"error":{"code":"…","message":"…"}}` with exit status 1. A missing value is flagged, never reported
as zero. `stride --json` lists every command with its arguments and error codes, and `schemas/v4/` describes every
payload. An agent can also switch the app's view and save a picture of it, which [docs/viz.md](docs/viz.md) explains.

To build from source you need `just` and the pinned Roc release, whose tag is the `roc-release` default in
`.github/actions/setup-roc/action.yml`.

```bash
git clone https://github.com/eschizoid/stride.git && cd stride
just install
```

`just install` builds the command and copies it into `~/.local/bin`, and `just test` runs the unit tests, a fresh build
and the offline end to end tests. [AGENTS.md](AGENTS.md) is the guide for contributors and lists the other checks CI
runs. Open work lives in [GitHub issues](https://github.com/eschizoid/stride/issues).
