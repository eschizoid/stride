<p align="center">
  <img src="img/stride.png" alt="stride — CLI for your Strava data" width="640" />
</p>

# stride

[![CI](https://github.com/eschizoid/stride/actions/workflows/build.yml/badge.svg)](https://github.com/eschizoid/stride/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/eschizoid/stride)](https://github.com/eschizoid/stride/releases)
[![Platforms](https://img.shields.io/badge/platforms-macOS%20%7C%20Linux%20%7C%20Windows-informational)](https://github.com/eschizoid/stride/actions/workflows/build.yml)
[![Built with Roc](https://img.shields.io/badge/built%20with-Roc-7c4dff)](https://www.roc-lang.org)
[![Claude Code](https://img.shields.io/badge/Claude%20Code-skill-D97757?logo=claude&logoColor=white)](#coaching-with-an-ai-agent)
[![Codex](https://img.shields.io/badge/Codex-skill%20%2B%20plugin-000000?logo=openai&logoColor=white)](#coaching-with-an-ai-agent)
[![License](https://img.shields.io/github/license/eschizoid/stride)](LICENSE)

stride is a training engine for your own Strava history, for every sport: riding, running, swimming, rowing, walking and strength. It pulls your activities into a SQLite file on your machine and computes the numbers a coach needs: training load, fitness and fatigue, time in zone, polarization, derived thresholds, power and pace curves, and how each planned session went against its target. Every number is deterministic and traceable to its inputs. An AI agent (Claude Code, Codex, or any agent that can run a command and read JSON) reads those numbers, adds the judgment, and writes your plan back. It never does the math.

## Install

On macOS or Linux, in a terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/eschizoid/stride/main/install.sh | sh
stride setup
```

On Windows, in PowerShell (no administrator rights needed):

```powershell
irm https://raw.githubusercontent.com/eschizoid/stride/main/install.ps1 | iex
stride setup
```

Each installer picks the build for your OS and CPU (macOS arm64 and x86_64, Linux x86_64 and arm64, Windows x86_64), checks it against the release's `SHA256SUMS.txt`, installs the command and offers to install the desktop app too. On macOS and Linux the command goes to `~/.local/bin`; if that directory is not on your `PATH` (a fresh macOS install leaves it off), the installer says so and prints the full path to run instead, for example `~/.local/bin/stride setup`. The app goes to `~/Applications/Stride.app` on macOS and to `~/.local/share/stride-app` on Linux x86_64, where it is added to the application menu. On Windows the command goes to `%LOCALAPPDATA%\Programs\stride\bin`, which the installer adds to your user `PATH`: the window you ran it in can use it at once, and other terminals once reopened. The app goes to `%LOCALAPPDATA%\Programs\stride\stride-app`, with a shortcut in the Start menu and on the Desktop. `STRIDE_VERSION` pins a release, `STRIDE_INSTALL_DIR` picks another directory for the command, and `STRIDE_INSTALL_APP` set to `1` or `0` answers the app question in advance (in PowerShell, `$env:STRIDE_INSTALL_APP = '1'` before the line).

To update, run the same line again. It replaces the command and the app with the newer release in place and keeps `~/.stride` (your database, fonts and images) and the menu entry or shortcuts. Every app package carries its own copy of the command from the same build, and the window runs that copy, so the window and its numbers always come from one release.

No download is code-signed. macOS Gatekeeper and Windows SmartScreen warn only about files a browser downloaded, which carry the quarantine attribute on macOS and the Mark of the Web on Windows; `curl` and PowerShell add neither, so the app installed by the one-line installers opens with no warning, and CI checks that the installed files carry neither mark. If you download from the [release page](https://github.com/eschizoid/stride/releases/latest) in a browser instead:

- **macOS**: unzip `stride-app-macos-arm64.zip` (or `-x86_64`), move `Stride.app` to Applications and open it. When macOS refuses, open System Settings, Privacy & Security, and click Open Anyway (on macOS 14 and earlier, Control-click the app and choose Open). A downloaded command (`stride-cli-macos-arm64`) needs `xattr -d com.apple.quarantine` on the file before it runs. The app runs the copy of the command inside it and changes nothing outside itself, so for the command in a terminal, run the one-line installer (it installs the same release's command into `~/.local/bin`) or link it yourself: `ln -s /Applications/Stride.app/Contents/MacOS/stride ~/.local/bin/stride`.
- **Windows**: unzip `stride-app-windows-x86_64.zip` anywhere and double-click `install.cmd` in it once. It puts Stride in the Start menu, and on the Desktop when you have one, and its `bin` folder on your `PATH`. When SmartScreen says "Windows protected your PC", click More info, then Run anyway; when Windows asks whether to run a file whose publisher could not be verified, click Run.
- **Linux**: unpack `stride-app-linux-x86_64.tar.gz` and run `stride-app/install.sh` once. It adds Stride to the application menu and links `~/.local/bin/stride` to the app's own copy of the command, unless another one is already there.

[docs/viz.md](docs/viz.md#installing-the-released-app) has the details.

`stride setup` walks the first run and resumes wherever it stopped:

1. It creates the database in `~/.stride`.
2. It tells you exactly what to enter when you create your own [Strava API app](https://www.strava.com/settings/api) (callback domain `localhost`), then asks for its client ID and secret.
3. It opens Strava's authorize page and receives the code on a local port when you click Authorize. If that fails, paste the address the browser landed on.
4. It detects your timezone and asks you to confirm it, so "today" is your local day.
5. It lists your activities and proposes heart-rate zones from them: your maximum heart rate is the second-highest of your sessions' maxima, so a strap spike in one session is set aside, and setup names the value it set aside. You accept them, or type a threshold or max HR of your own; with no heart-rate data it asks for one.
6. It runs the first sync to its end, everything analyzed, then shows `stride doctor`.

Holding Strava API credentials needs an active Strava subscription ([Strava's announcement](https://communityhub.strava.com/insider-journal-9/an-update-to-our-developer-program-13428)). Without one, `stride import <export.zip>` loads the account export Strava emails you (Settings → My Account → Download or Delete Your Account). The export is summary-level only, so nothing that needs a stream (normalized power, power and pace curves, interval detection) exists for those activities.

The first sync pulls your whole history but stays inside Strava's read limits: it lists every activity first and analyzes them, so load and form are there from the first minutes, then fetches each activity's streams and route. It paces to the limits Strava reports for your API app (100 reads every 15 minutes and 1,000 a day unless Strava raised them), less a small margin. When the 15-minute read window is spent it waits for the next one (the window resets at :00, :15, :30 and :45 past the hour) and shows when the next batch starts; when the day's reads are spent it waits the same way for the daily allowance to return at midnight UTC, showing the local time and the hours left. It waits only while your activities still owe streams, descriptions or routes; a routine sync owing nothing else ends at once when the window or the day is spent, and names the time it opens. Ctrl-C stops it, and the next `stride sync` resumes where it stopped. If the allowance is still spent when the wait ends, as when another app on your token is using it, the run stops and says so with the time it returns. After the first pull, a sync takes seconds.

## Coaching with an AI agent

Any agent that can run a shell command can coach with it: every command answers `--json`, and `stride --json` describes every command, its arguments and its error codes. The repo ships the coaching instructions as a skill at [`skills/stride/`](skills/stride/SKILL.md), packaged as plugins for two agents: in Claude Code, run `/plugin marketplace add eschizoid/stride` and install `stride`; in Codex, use `codex plugin add`. Any other agent can read the same SKILL.md as its instructions. Then talk to it about your training. A coaching session runs:

1. `stride sync` to bring the data up to date; it analyzes as the data lands.
2. `stride plan` for the planning bundle: form, zones, recent sessions, open sessions and adherence.
3. `stride complete`, `stride skip` and `stride relabel` to reconcile last week's plan against what you did.
4. `stride review` for the whole week in one payload: each session against its target, planned versus actual load, intensity and every sport.
5. `stride week add` to plan the coming days, with targets on power (`3x12:00@230W`), heart rate (`1x60:00@HR125-147`), zone (`1x90:00@Z2`), pace (`5x4:00@4:10/km`, `10x100m@1:40/100m`, `6x500m@1:55/500m`) or effort rating (`1x45:00@RPE6`).
6. `stride project` and `stride events` to see where the plan takes your fitness on a date.

The coach reads stride's numbers and adds the judgment; stride never prescribes. Without an agent everything still works: the human tables carry the same numbers. A new athlete can also let the agent run setup: `stride setup --json` never prompts or waits, answers with the next step and what it needs, takes one `key=value` per call, and runs the first sync one read window per call, each answer naming when the next call can continue.

## What it computes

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

- **Load from the best data each session has.** Measured power, then pace (grade-adjusted for runs, IF³ for swims), then heart rate, then your own effort rating, then Strava's relative effort. Strength, HIIT and yoga score from your rating before heart rate. Each session records which method scored it, and `doctor` shows the mix.
- **Thresholds are derived, never typed in.** FTP is a sport family's best 20 minutes × 0.95 over the 60 days up to each activity, and each pace sport gets its own threshold pace the same way. Marking a session with `stride test` (`ftp20`, `ramp`, `cp3-12`, `tt30`, `css`, `5k`, `3k`) anchors the threshold to that effort.
- **Fitness, fatigue and form** (CTL, ATL, TSB) through today, so rest days count.
- **Curves and fits.** Power and pace curves with critical power and critical speed, shown only when the fit is usable.
- **Honest gaps.** A session with no usable data shows `-`, never an invented number, and every JSON field that can be missing says so with a `_known` flag.

| Sport | Load scored by |
| --- | --- |
| Ride, VirtualRide, GravelRide, MountainBikeRide | power (normalized power against the ride FTP), else pace, else heart rate |
| Rowing | power against its own rowing FTP, else pace per 500 m |
| Run, TrailRun, VirtualRun, Walk, Hike | grade-adjusted pace against the sport's threshold pace (IF²), else heart rate |
| Swim, OpenWaterSwim | pace against the swim threshold (IF³, since drag rises with speed cubed), else heart rate |
| WeightTraining, Workout, Crossfit, HIIT, Yoga, Pilates | your effort rating (`stride rate`, hours × RPE × 10), else heart rate |
| Anything else | heart rate, else Strava's relative effort, else an honest zero |

Everything lives in `~/.stride/db.sqlite`. Query it with `sqlite3`, back it up with `cp`. It holds your Strava tokens too, so stride keeps `~/.stride` owner-only.

## The desktop app

`Stride.app` reads the same database in a window: the form board, power and pace curves, a session trace with detected intervals, one day-by-day tab (the week's plan with each session's result, a day table, and a year heat map), a lifts tab with each lift's heaviest weight over time, a weeks tab (the easy, moderate and hard split, and weekly load), and a career view. `TAB` cycles the views. Releases ship it for macOS, Linux and Windows, the one-line installers offer it on all three (Linux x86_64 only), and `just viz-app` builds it from source. A coach can steer the window through the database and capture what it shows; [docs/viz.md](docs/viz.md) has the details.

<table>
  <tr>
    <td colspan="2"><img src="docs/img/form-board.png" alt="The form board" /></td>
  </tr>
  <tr>
    <td><img src="docs/img/power-curve.png" alt="The power view" /></td>
    <td><img src="docs/img/session-trace.png" alt="The session trace" /></td>
  </tr>
  <tr>
    <td><img src="docs/img/plan.png" alt="The plan tab: the week and the days ahead" /></td>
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

## Commands

`stride --help` is the one-screen manual, and [docs/commands.md](docs/commands.md) has every command in detail. Every query command prints a table in a terminal and a versioned JSON envelope with `--json`: `{"schema_version":3,"data":{…}}` on success, `{"schema_version":3,"error":{"code":"…","message":"…"}}` with exit status 1 on failure. `stride --json` lists every command with its arguments and error codes, and `schemas/v3/` describes every payload.

| Group | Commands |
| --- | --- |
| Setup | `setup [key=value]`, `init`, `auth`, `config`, `config get <key>`, `config set <key> <value>`, `config unset <key>` |
| Data | `sync [--all]`, `import <zip\|dir>`, `analyze`, `rate <activity_id\|latest> <1-10>`, `strength import <file\|->` |
| Reading | `summary`, `stats`, `doctor`, `activities [n] [sport]`, `activity <id>`, `top <metric> [n] [sport]`, `load [days]`, `zones`, `compare [week\|month]`, `review [week\|YYYY-MM-DD]`, `season`, `strength`, `power-curve [days] [sport]`, `pace-curve [days] [sport]`, `tte <watts> [sport]`, `tte pace <pace> <sport>`, `reps [date]`, `progress [date] [asc\|desc]`, `viz` |
| Coaching | `plan`, `week`, `week all`, `week add <date> <type> <detail> <rationale> [target]`, `complete <id> [activity_id]`, `complete latest`, `skip <id> <reason> [activity_id\|none]`, `relabel <id> <type> <detail> [rationale]`, `test <activity_id> <kind>`, `test remove <activity_id>`, `event add <date> <name>`, `event remove <id>`, `events`, `project <date> [plan]` |

## Build from source

You need `just` and the pinned Roc nightly: the tag is the `nightly-tag` default in `.github/actions/setup-roc/action.yml`, downloadable from [`roc-lang/nightlies`](https://github.com/roc-lang/nightlies). `just install` symlinks the binary into `~/.local/bin`.

```bash
git clone https://github.com/eschizoid/stride.git && cd stride
just install
```

`just test` runs the pure expects, a fresh build and the offline end-to-end suite. CI runs more checks; [AGENTS.md](AGENTS.md) lists them and is the maintained guide for contributors. The decisions behind the design are in [`docs/adr/`](docs/adr/), starting with [ADR 0000](docs/adr/0000-architecture.md), which also lists what stride will never do. Open work lives in [GitHub issues](https://github.com/eschizoid/stride/issues).
