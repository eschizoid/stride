<p align="center">
  <img src="img/stride.png" alt="The Stride logo" width="640" />
</p>

# stride

[![CI](https://github.com/eschizoid/stride/actions/workflows/build.yml/badge.svg)](https://github.com/eschizoid/stride/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/eschizoid/stride)](https://github.com/eschizoid/stride/releases)
[![Platforms](https://img.shields.io/badge/platforms-macOS%20%7C%20Linux%20%7C%20Windows-informational)](https://github.com/eschizoid/stride/actions/workflows/build.yml)
[![Built with Roc](https://img.shields.io/badge/built%20with-Roc-7c4dff)](https://www.roc-lang.org)
[![Claude Code](https://img.shields.io/badge/Claude%20Code-skill-D97757?logo=claude&logoColor=white)](#coaching-with-an-ai-agent)
[![Codex](https://img.shields.io/badge/Codex-skill%20%2B%20plugin-000000?logo=openai&logoColor=white)](#coaching-with-an-ai-agent)
[![Antigravity](https://img.shields.io/badge/Antigravity-skill%20%2B%20plugin-5F6B7A)](#coaching-with-an-ai-agent)
[![License](https://img.shields.io/github/license/eschizoid/stride)](LICENSE)

Stride shows your fitness, fatigue and form across every sport you log on Strava, from rides and runs to rows, swims,
lifting and yoga, and lets the AI agent you already use, such as Claude Code or Codex, coach you from those numbers and
write your plan for the weeks ahead. Your whole training history stays in one file on your own computer.

<p align="center">
  <img src="docs/img/map-play.gif" alt="The map tab replaying every session at once, each dot a session moving along its route" />
</p>

## Who it is for

Stride works with whatever you record. Each session is scored on the best data it has, so you don't need a power meter,
a chest strap or any particular watch.

| What you record                                           | What Stride scores the session on  |
| --------------------------------------------------------- | ---------------------------------- |
| A power meter, on a bike or a rower                       | power                              |
| A watch on a run or a swim, or a rowing machine's monitor | pace, adjusted for hills on runs   |
| A heart rate strap or watch                               | heart rate                         |
| Nothing, for lifting, yoga or a class                     | how hard you rate it, from 1 to 10 |

## What you see

### The desktop app

The desktop app reads the same file as the command line and shows the same numbers.

- **Form board:** fitness, fatigue and form over time, with where your plan takes them and how close past forecasts
  came.
- **Power and pace:** your best efforts at each duration against the 90 days before, and each session's trace with its
  intervals found for you.
- **Plan:** the week and the days ahead, each day with its weather forecast.
- **Weeks:** your easy, moderate and hard time by heart rate zone against the 80/20 line, and how many sessions each
  week were easy.
- **Lifts, career and map:** each lift's heaviest set over time, your whole history month by month, and your routes, a
  heat map, and a replay of every session at once.
- **Settings:** each setting the app and the command line use, where its value comes from, and a place to change the
  ones you set.

The app syncs and analyzes by itself when you open it and your data is over an hour old, and `U` updates it any time.
Press `TAB` to move between views. Your agent can also switch the app's view and save a picture of it, and
[docs/viz.md](docs/viz.md) explains how.

<table>
  <tr>
    <td colspan="2"><img src="docs/img/form-board.png" alt="The form board" /></td>
  </tr>
  <tr>
    <td><img src="docs/img/power-curve.png" alt="The power view" /></td>
    <td><img src="docs/img/session-trace.png" alt="The session trace: power with its detected blocks shaded and heart rate on its own axis" /></td>
  </tr>
  <tr>
    <td><img src="docs/img/plan.png" alt="The plan tab: the week and the days ahead, each day with its forecast" /></td>
    <td><img src="docs/img/lifts.png" alt="The lifts tab" /></td>
  </tr>
  <tr>
    <td><img src="docs/img/zones.png" alt="The weeks tab, zones mode" /></td>
    <td><img src="docs/img/ramp.png" alt="The weeks tab, load mode" /></td>
  </tr>
  <tr>
    <td colspan="2"><img src="docs/img/career.png" alt="The career view" /></td>
  </tr>
  <tr>
    <td colspan="2"><img src="docs/img/settings.png" alt="The settings view: each setting with where its value comes from, and Strava shown only as connected" /></td>
  </tr>
</table>

### Coaching with an AI agent

In Claude Code, run `/plugin marketplace add eschizoid/stride` and install `stride`. In Codex, run
`codex plugin marketplace add eschizoid/stride`, then `codex plugin add stride@stride`. In Google's Antigravity, run
`agy plugin install https://github.com/eschizoid/stride`, then `agy plugin list` to see `stride` installed and enabled.
Any other agent can read [`skills/stride/SKILL.md`](skills/stride/SKILL.md) as its instructions, and the reference files
it links when a task needs them. Then talk to your agent about your training, and a coaching session goes like this:

1. `stride sync` brings your data up to date and analyzes it as it lands.
2. `stride plan` gives the agent your form, zones, recent sessions, open sessions, how closely you followed the plan,
   and the weather for the days ahead.
3. `stride review` shows the week, with each session against its target, and `stride complete` and `stride skip` match
   the plan against what you did.
4. `stride plan add` plans the coming days, with targets on power (`3x12:00@230W`), heart rate (`1x60:00@HR125-147`),
   zone (`1x90:00@Z2`), pace (`5x4:00@4:10/km`) or effort rating (`1x45:00@RPE6`). The agent moves an outdoor ride
   indoors or to a calmer day when the forecast shows a thunderstorm, strong gusts or heavy rain, and makes a session
   shorter or easier in heat.
5. `stride project` and `stride events` show where the plan takes your fitness on a race date.

Everything also works without an agent, because the tables show the same numbers.

The app window can hold the coach too, in a panel beside the views: its button is there when the window finds a coaching
agent, and nothing starts until you open it (`stride config set coach_panel on` or `off` decides it yourself). The panel
runs Claude Code, Codex or Google's Antigravity CLI (`agy`), whichever `stride config set coach_agent claude`, `codex`
or `agy` names, or the first of them it finds; [docs/install.md](docs/install.md#an-agent-for-the-coach-panel) gives
each one's installer, and [docs/viz.md](docs/viz.md#the-coach-panel) the panel.

### In a terminal

```terminaloutput
$ stride summary
── stride report (as of 2026-08-17) ──────────────────

  last 7 days: 5 sessions over 4.6 h, 62% of it easy; fitness 36.2, +0.4 in 7 days; form -6.2 after today's training, balanced

  fitness (CTL): 36.2   fatigue (ATL): 42.4   form (TSB): -6.2
  fitness by sport: cycling 24.0, running 12.2
  fatigue by sport: cycling 29.1, running 13.3
  → form -6.2 after today's training, up 6.1 from a week ago — balanced, 3 days in this band
  fitness ramp: +0.4 in the last 7 days · +2.1 a week averaged in the last 28 days

  last 28 days:
    21 sessions · 19.1h · 324.9 km
    training load: 1232 (75% measured by power or pace — rest estimated from HR/RPE; see doctor)
    confidence: 75% high · 25% medium · 0% low, of the load
    time in HR zones: Z1 211m  Z2 243m  Z3 70m  Z4 263m  Z5 0m
    polarization: 54% easy (Z1-2) / 15% moderate (Z3) / 31% hard (Z4-5)

  FTP (60d): ~239W — derived from your best 20-min power 252W
             set outdoors · 20-min bests in the window: 2 indoor, 7 outdoor
```

## Install

On macOS or Linux, in a terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/eschizoid/stride/main/install.sh | sh
stride setup
```

On Windows, in PowerShell:

```powershell
irm https://raw.githubusercontent.com/eschizoid/stride/main/install.ps1 | iex
stride setup
```

The installer also offers to install the desktop app (macOS, Windows, and Linux on x86_64), and running it again updates
both. Then `stride setup` connects your Strava account, offers to set your town for the weather forecast, and runs the
first sync. Connecting to Strava's API needs an active Strava subscription; without one, load Strava's account export
with the commands in [docs/install.md](docs/install.md#without-a-strava-subscription), which also covers where the files
go and installing from the release page.

### After setup

Open the Stride app, or run `stride summary` for where you stand and `stride doctor` for whether your data is sound. To
be coached in the app, open the coach panel with its `coach` button, there once Claude Code, Codex or Antigravity is
installed (`stride config set coach_panel on` shows it whatever is installed): the panel runs your agent with the
coaching skill of the app's own release, so it needs no plugin install. An agent in your own terminal needs the plugin,
which [Coaching with an AI agent](#coaching-with-an-ai-agent) installs.

## Why you can trust the numbers

### They come from code, and the AI only adds judgment

Stride works out every number itself from your raw activity data, with arithmetic that gives the same answer every time.
There is no AI model inside Stride and no model API key. The coaching instructions tell your agent to read the numbers
and never to do training math of its own, so every number you see came from Stride, and you can trace it back to the
sessions behind it.

Thresholds such as FTP and threshold pace are worked out from your own 20-minute bests, so you never type them in; until
one is measured, a recent best effort you tell setup, such as a 5 km time, stands in. A best counts only when your heart
rate shows it was a hard effort, so a sport you only ever do easily gets no made up threshold, and its sessions are
scored on heart rate instead. `stride doctor` and `stride summary` say why a threshold is missing and what would set
one, and show what your easy training is building meanwhile. Each session records which method scored it, and
`stride doctor` shows the mix.

<details>
<summary>How each sport is scored</summary>

Each sport below is followed by what its load is scored by.

- **Ride, VirtualRide, GravelRide, MountainBikeRide**: power (normalized power against the ride FTP), else heart rate. A
  ride's speed never scores it, because wind, hills and drafting move speed without moving effort.
- **Rowing, VirtualRow on an erg**: power against the rowing FTP, else the pace per 500 m read as the watts it stands
  for (Concept2's formula, on your erg's own scale once five rows record both), against the same FTP, else heart rate.
- **Rowing on the water**: power against its own on-water FTP, kept apart from the erg's, else heart rate. Speed on the
  water depends on wind and current, so it never scores a row.
- **Run, TrailRun, VirtualRun**: grade adjusted pace against the sport's threshold pace, else heart rate. A treadmill
  run is scored against that threshold but never sets it.
- **Swim, OpenWaterSwim**: pace against the swim threshold, else heart rate. A pool swim reads its rests from Strava's
  laps.
- **WeightTraining, Workout, Crossfit, HIIT, Yoga, Pilates**: your effort rating, else heart rate scaled by your own
  ratings of that sport once five rated sessions with heart rate exist, else plain heart rate.
- **Walk, Hike and anything else**: heart rate.

Every sport then falls back the same way: your effort rating, then Strava's relative effort, then your own median load
for that sport (marked as filled from your usual effort), and only then unscored. A sport falls to the next measure when
its threshold is unknown, e.g., when no 20-minute best in the last 60 days was hard by heart rate. The scaled heart
rate, the relative effort and the median fill are approximations, so they carry low confidence, and they never set a
threshold or a best.

</details>

Fitness, fatigue and form run through today, so rest days count. `stride project` shows where a plan takes them on a
future date, next to how close its past forecasts came. When a number can't be computed, Stride shows a dash rather than
a made up value.

### Your data stays on your computer

Everything Stride knows lives in one SQLite file, `~/.stride/db.sqlite`, so you can open it with `sqlite3` and back it
up by copying it. Stride has no server and no account. It asks Strava for read access only, so it never writes to your
Strava account, and it sends your training data nowhere. Besides your Strava activities, it downloads street map tiles
for the map and the weather forecast for the town you set. Finding your town sends the name you type, and the forecast
request sends only that town's location.

### It works with the agent you already use

Every command answers in plain text for you, or in versioned JSON for an agent when you add `--json`. When a value is
missing, the JSON says so with a `_known` flag instead of reporting a zero. The coaching instructions ship with the repo
as a plugin for Claude Code, for Codex and for Antigravity, and any agent that can run a shell command can read the same
instructions.

## How it fits together

Stride is one command and one desktop app around one SQLite file. The command brings your data in and scores it, the app
draws it, and your AI coach reads the same numbers and writes its plan back. The data sits in four tiers, so you always
know what a re-sync can rebuild and what only you can recreate.

```mermaid
flowchart TD
    strava["Strava API<br>read only"]
    export["Strava account export"]
    logs["strength logs"]
    meteo["Open Meteo forecast"]
    tiles["OpenFreeMap street tiles"]

    engine["Stride CLI<br>setup, sync, import, analyze"]

    subgraph db["one SQLite file on your computer"]
        direction LR
        mirror["mirror tier<br>activities, streams, routes, laps<br>weather, map tiles<br>fetched again when deleted"]
        computed["computed tier<br>activity metrics, segments, daily load<br>rebuilt by analyze"]
        judgment["judgment tier<br>planned sessions, ratings, config<br>exists only here"]
        bus["window bus<br>directives, focus, capabilities"]
    end

    window(["desktop app"])
    term["terminal helper<br>for the coach panel, on loopback"]
    coach(["AI coach<br>Claude Code, Codex or any agent"])
    you(["you"])

    strava --> engine
    export -->|"import"| engine
    logs -->|"strength import"| engine
    meteo --> engine
    engine --> mirror
    mirror -->|"analyze"| computed
    db -->|"JSON or tables"| coach
    db -->|"shared SQL views"| window
    tiles --> window
    coach -->|"plan add, complete, skip, rate"| judgment
    coach -->|"viz directives"| bus
    bus <--> window
    window -->|"coach panel, behind a flag"| term
    term --> coach
    you --> window
    you --> coach

    classDef tier fill:#f6f8fa,stroke:#57606a,color:#24292f
    classDef actor fill:#ddf4ff,stroke:#0969da,color:#0a3069
    class mirror,computed,judgment,bus tier
    class window,coach,you actor
```

## Commands

`stride --help` is the one screen manual, and [docs/commands.md](docs/commands.md) has every command in detail. The ones
you use most:

| Command                | What it does                                                     |
| ---------------------- | ---------------------------------------------------------------- |
| `stride sync`          | brings your Strava activities up to date and analyzes them       |
| `stride summary`       | fitness, fatigue, form, load and your easy/hard split            |
| `stride plan`          | everything a coach needs to plan the next days, weather included |
| `stride review`        | the week's sessions against their targets                        |
| `stride rate latest 7` | rates your last session's effort, for strength and classes       |
| `stride weather`       | the forecast for the town you set                                |

With `--json`, every query command answers `{"schema_version":4,"data":{…}}` on success, and on failure
`{"schema_version":4,"error":{"code":"…","message":"…"}}` with exit status 1. `stride --json` lists every command with
its arguments and error codes, and `schemas/v4/` describes every payload.

## Build from source

You need `just` and the pinned Roc release, whose tag is the `roc-release` default in
`.github/actions/setup-roc/action.yml`, downloadable from
[`roc-lang/roc`'s releases](https://github.com/roc-lang/roc/releases). `just install` builds the command and copies it
into `~/.local/bin`. On macOS, `just viz-app` builds the desktop app, which also needs the Zig release that
`term/build.zig.zon` pins.

```bash
git clone https://github.com/eschizoid/stride.git && cd stride
just install
```

`just test` runs the unit tests, a fresh build and the offline end to end tests. [AGENTS.md](AGENTS.md) lists the other
checks CI runs and is the guide for contributors. The design decisions are in [`docs/adr/`](docs/adr/), starting with
[ADR 0000](docs/adr/0000-architecture.md), which also lists what the project will never do. Open work lives in
[GitHub issues](https://github.com/eschizoid/stride/issues).
