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
[![License](https://img.shields.io/github/license/eschizoid/stride)](LICENSE)

Stride is a training engine that keeps your whole Strava history in one file on your own computer and works out the numbers a coach needs, such as fitness, fatigue, form, training load, heart rate zones, and power and pace curves. It covers every sport you log, strength training included. An AI agent you already use, such as Claude Code or Codex, reads those numbers, decides what they mean for your training, and writes your plan back into the same file.

## Why it is different

### Your data stays on your computer

Everything Stride knows lives in one SQLite file, `~/.stride/db.sqlite`, so you can open it with `sqlite3` and back it up by copying it. Stride has no server and no account. It asks Strava for read access only, so it never writes to your Strava account, and it sends your training data nowhere. The only other thing it downloads is street map tiles from OpenFreeMap, for the map in the desktop app. Strava is the one place it reads activities from today, and you can also load the account export Strava emails you without connecting to Strava at all.

### The numbers come from code, and the AI only adds judgment

Stride works out every number itself from your raw activity data, with arithmetic that gives the same answer every time. There is no AI model inside Stride and no model API key. The coaching instructions tell your agent to read the numbers and never to do training math of its own. Every number you see came from the engine, and you can trace it back to the sessions behind it.

Each session's training load comes from the best data that session has. For example, a ride with a power meter is scored on power, and a session with only a heart rate strap is scored on heart rate. A strength or yoga session is scored from how hard you rated it, as hours times your rating times 10. Each session records which method scored it, and `stride doctor` shows the mix. Thresholds such as FTP and threshold pace are worked out from your own best efforts, so you never type them in.

Fitness, fatigue and form run through today, so rest days count. `stride project` shows where a plan takes your fitness, fatigue and form on a future date. It also reports how close its past forecasts came to what happened, next to the error you would get by assuming nothing changes. When a number can't be computed, Stride shows a dash rather than a made up value.

### It works with the AI agent you already use

Every command answers in plain text for you, or in versioned JSON for an agent when you add `--json`. When a value is missing, the JSON says so with a `_known` flag instead of reporting a zero. The coaching instructions ship with the repo as a plugin for Claude Code and for Codex, and any other agent that can run a shell command can read the same instructions.

### Every sport counts, strength included

Rides, runs, swims, rows, walks and hikes are each scored on the measures that fit the sport, with thresholds of their own. For strength, you rate each session from 1 to 10 with `stride rate`, and `stride strength` shows each lift's heaviest set over time. The sets come from `stride strength import` or from what you write in the session's description on Strava.

| Sport | Load scored by |
| --- | --- |
| Ride, VirtualRide, GravelRide, MountainBikeRide | power (normalized power against the ride FTP), else pace, else heart rate |
| Rowing | power against its own rowing FTP, else pace per 500 m |
| Run, TrailRun, VirtualRun, Walk, Hike | grade adjusted pace against the sport's threshold pace, else heart rate |
| Swim, OpenWaterSwim | pace against the swim threshold, else heart rate |
| WeightTraining, Workout, Crossfit, HIIT, Yoga, Pilates | your effort rating, else heart rate |
| Anything else | heart rate, else Strava's relative effort, else zero, marked as unscored |

### It is free and open source

Stride is open source under the MIT license. Releases ship the command for macOS, Linux and Windows, and the desktop app for macOS, Windows, and Linux on x86_64.

## What you see

### The desktop app

The desktop app reads the same database as the command line and shows every number the same way. It has a form board, power and pace curves, a session trace with detected intervals, a day tab with your plan, a lifts tab, a weeks tab, a career view and a map of your routes. Press `TAB` to move between them. Your agent can also switch the app's view and save a picture of it, and [docs/viz.md](docs/viz.md) explains how.

<table>
  <tr>
    <td colspan="2"><img src="docs/img/form-board.png" alt="The form board" /></td>
  </tr>
  <tr>
    <td><img src="docs/img/power-curve.png" alt="The power view" /></td>
    <td><img src="docs/img/session-trace.png" alt="The session trace" /></td>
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
</table>

### In a terminal

```terminaloutput
$ stride summary
── stride report (as of 2026-08-17) ──────────────────

  fitness (CTL): 36.2   fatigue (ATL): 42.4   form (TSB): -6.2
  → form -6.2, up 6.1 from a week ago — modeled fatigue building, 3 days in this band
  fitness ramp: +0.4 in the last 7 days · +2.1 a week averaged in the last 28 days

  last 28 days:
    21 sessions · 19.1h · 324.9 km
    training load: 1232 (75% measured by power or pace — rest estimated from HR/RPE; see doctor)
    time in HR zones: Z1 211m  Z2 243m  Z3 70m  Z4 263m  Z5 0m
    polarization: 54% easy (Z1-2) / 15% moderate (Z3) / 31% hard (Z4-5)

  FTP (60d): ~239W — derived from your best 20-min power 252W
```

### Coaching with an AI agent

In Claude Code, run `/plugin marketplace add eschizoid/stride` and install `stride`. In Codex, use `codex plugin add`. Any other agent can read [`skills/stride/SKILL.md`](skills/stride/SKILL.md) as its instructions. Then talk to your agent about your training, and a coaching session goes like this:

1. `stride sync` brings your data up to date and analyzes it as it lands.
2. `stride plan` gives the agent your form, zones, recent sessions, open sessions and how closely you followed the plan.
3. `stride complete`, `stride skip` and `stride relabel` match last week's plan against what you did.
4. `stride review` shows the whole week, with each session against its target and planned load against actual load.
5. `stride week add` plans the coming days, with targets on power (`3x12:00@230W`), heart rate (`1x60:00@HR125-147`), zone (`1x90:00@Z2`), pace (`5x4:00@4:10/km`) or effort rating (`1x45:00@RPE6`).
6. `stride project` and `stride events` show where the plan takes your fitness on a race date.

Everything also works without an agent, because the tables show the same numbers.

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

The installer also offers to install the desktop app, and running it again updates both. Then `stride setup` connects your Strava account and runs the first sync. Connecting to Strava's API needs an active Strava subscription, and without one you can load Strava's account export instead. [docs/install.md](docs/install.md) covers where the files go, installing from the release page, the first sync, and the Strava export.

## Commands

`stride --help` is the one screen manual, and [docs/commands.md](docs/commands.md) has every command in detail. With `--json`, every query command answers `{"schema_version":3,"data":{…}}` on success, and on failure `{"schema_version":3,"error":{"code":"…","message":"…"}}` with exit status 1. `stride --json` lists every command with its arguments and error codes, and `schemas/v3/` describes every payload.

| Group | Commands |
| --- | --- |
| Setup | `setup [key=value]`, `init`, `auth`, `config`, `config get <key>`, `config set <key> <value>`, `config unset <key>` |
| Data | `sync [--all]`, `import <zip\|dir>`, `analyze`, `rate <activity_id\|latest> <1-10>`, `strength import <file\|->` |
| Reading | `summary`, `stats`, `doctor`, `activities [n] [sport]`, `activity <id>`, `top <metric> [n] [sport]`, `load [days]`, `zones`, `compare [week\|month]`, `review [week\|YYYY-MM-DD]`, `season`, `strength`, `power-curve [days] [sport]`, `pace-curve [days] [sport]`, `tte <watts> [sport]`, `tte pace <pace> <sport>`, `reps [date]`, `progress [date] [asc\|desc]`, `viz` |
| Coaching | `plan`, `week`, `week all`, `week add <date> <type> <detail> <rationale> [target]`, `complete <id> [activity_id]`, `complete latest`, `skip <id> <reason> [activity_id\|none]`, `relabel <id> <type> <detail> [rationale]`, `test <activity_id> <kind>`, `test remove <activity_id>`, `event add <date> <name>`, `event remove <id>`, `events`, `project <date> [plan]` |

## Build from source

You need `just` and the pinned Roc release, whose tag is the `roc-release` default in `.github/actions/setup-roc/action.yml`, downloadable from [`roc-lang/roc`'s releases](https://github.com/roc-lang/roc/releases). `just install` builds the command and links it into `~/.local/bin`, and `just viz-app` builds the desktop app.

```bash
git clone https://github.com/eschizoid/stride.git && cd stride
just install
```

`just test` runs the unit tests, a fresh build and the offline end to end tests. [AGENTS.md](AGENTS.md) lists the other checks CI runs and is the guide for contributors. The design decisions are in [`docs/adr/`](docs/adr/), starting with [ADR 0000](docs/adr/0000-architecture.md), which also lists what the project will never do. Open work lives in [GitHub issues](https://github.com/eschizoid/stride/issues).
