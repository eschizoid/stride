# Installing stride

The quickest way to install Stride is the one line installer for your system, which the [README](../README.md#install)
shows. This page covers what the installers do, how to install from the release page instead, and what `stride setup`
does on the first run.

## The one line installers

On macOS or Linux, run the installer in a terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/eschizoid/stride/main/install.sh | sh
stride setup
```

On Windows, run it in PowerShell opened normally, not as administrator. You don't need administrator rights
([On Windows](#on-windows)).

```powershell
irm https://raw.githubusercontent.com/eschizoid/stride/main/install.ps1 | iex
stride setup
```

Each installer picks the build for your system and processor, checks it against the release's `SHA256SUMS.txt`, installs
the command, and offers to install the desktop app too. Releases ship the command for macOS on arm64 and x86_64, Linux
on x86_64 and arm64, and Windows on x86_64. The desktop app ships for every one of those except Linux on arm64. On an
Intel or AMD computer the command needs a processor with AVX2, which Intel has made since 2013 and AMD since 2015,
though some low-cost Celeron and Pentium models since then lack it; without it the command stops as it starts.

On macOS and Linux, the command goes to `~/.local/bin`. A fresh macOS install leaves that folder off your `PATH`, and
when it is missing the installer says so and prints the full path to run instead, for example
`~/.local/bin/stride setup`. The app goes to `~/Applications/Stride.app` on macOS, and to `~/.local/share/stride-app` on
Linux, where the installer adds it to the application menu.

On Windows, the command goes to `%LOCALAPPDATA%\Programs\stride\bin`, and the installer adds that folder to your user
`PATH`. The PowerShell window you ran it in can use the command at once, and other terminals can use it after you reopen
them. The app goes to `%LOCALAPPDATA%\Programs\stride\stride-app`, with a shortcut in the Start menu and on the Desktop.

You can set these variables before running an installer:

- `STRIDE_VERSION` installs a given release instead of the newest one.
- `STRIDE_INSTALL_DIR` puts the command in another folder.
- `STRIDE_INSTALL_APP` set to `1` or `0` answers the question about the desktop app in advance. In PowerShell, run
  `$env:STRIDE_INSTALL_APP = '1'` before the installer line.

## Updating

To update, run the same installer line again. It replaces the command and the app with the newer release in place, and
it keeps `~/.stride`, which holds your database and images, along with the menu entry or shortcuts. Every app package
carries its own copy of the command from the same build, and the app runs that copy, so the app and its numbers always
come from one release.

## On Windows

Open PowerShell or Windows Terminal normally, not as administrator. Stride installs into your own profile, so it needs
no administrator rights, and it works from any folder. A terminal opened as administrator starts in
`C:\Windows\System32` and runs everything it starts as administrator. The installer warns when it runs that way and
installs for your account as usual, but a Stride program started from such a terminal is one a later update from an
ordinary terminal cannot close.

Before an update replaces anything, the installer closes the Stride window and any `stride` command running from the
folders it replaces, and names each one. If it cannot replace a file, for example because another program holds it open,
it puts every file back as it was and names the file. If it runs inside Stride's coach panel, it leaves the window open
and tells you to reopen it.

To update through a coding agent, open a terminal normally, start the agent in your home folder, for example after
`cd ~`, and ask it to run the installer line. An agent started in `C:\Windows\System32` cannot write there, and its
commands may fail. Codex asks before a command uses the network: approve that one installer command when it asks, rather
than giving it full access. Other agents ask in their own way; approve the installer command alone.

## Installing from the release page

None of the downloads is code signed. macOS Gatekeeper and Windows SmartScreen warn only about files a browser
downloaded, which carry the quarantine attribute on macOS and the Mark of the Web on Windows. Neither `curl` nor
PowerShell adds those marks, so an app installed by the one line installers opens with no warning, and CI checks that
the installed files carry neither mark. If you download from the
[release page](https://github.com/eschizoid/stride/releases/latest) in a browser instead, follow the steps for your
system.

On macOS, unzip `stride-app-macos-arm64.zip` (or the `x86_64` one), move `Stride.app` to Applications, and open it. When
macOS refuses to open it, open System Settings, go to Privacy & Security, and click Open Anyway. On macOS 14 and
earlier, Control-click the app and choose Open instead. A command you downloaded on its own, such as
`stride-cli-macos-arm64`, needs `xattr -d com.apple.quarantine` run on the file before it will start. The app runs the
copy of the command inside it and changes nothing outside itself, so to use the command in a terminal, run the one line
installer, which installs the same release's command into `~/.local/bin`, or link the app's copy yourself:

```bash
ln -s /Applications/Stride.app/Contents/MacOS/stride ~/.local/bin/stride
```

On Windows, unzip `stride-app-windows-x86_64.zip` anywhere and double-click `install.cmd` inside it once. It puts Stride
in the Start menu, and on the Desktop when you have one, and it adds the package's `bin` folder to your `PATH`. Running
it again, for example after unpacking a newer package over the same folder, rewrites the shortcuts and leaves one `PATH`
entry; close Stride before unpacking over its folder, since Windows does not overwrite a running program. When
SmartScreen says "Windows protected your PC", click More info and then Run anyway. When Windows asks whether to run a
file whose publisher could not be verified, click Run.

On Linux, unpack `stride-app-linux-x86_64.tar.gz` and run `stride-app/install.sh` once. It adds Stride to the
application menu and links `~/.local/bin/stride` to the app's own copy of the command, unless another copy of the
command is already there.

[docs/viz.md](viz.md#installing-the-released-app) describes what each package holds and how its install step works.

## The first run

`stride setup` walks you through the first run, and if it stops partway, running it again picks up where it stopped. It
takes these steps in order:

1. It creates the database in `~/.stride`. On Windows that is `%USERPROFILE%\.stride`, the folder the app opens too,
   even in a Git Bash or MSYS2 shell that sets its own `HOME`; the command reads `HOME` there only when `USERPROFILE` is
   unset. `stride doctor` names the database it uses and the variable that placed it. If an earlier version kept your
   database under a different folder that `HOME` named, stride finds it, creates nothing, and prints the one PowerShell
   command that moves it; nothing is moved for you.
2. It tells you what to enter when you create your own [Strava API app](https://www.strava.com/settings/api), with
   `localhost` as the callback domain, and then asks for the app's client ID and secret.
3. It opens Strava's authorize page and receives the code on a local port when you click Authorize. If that fails, you
   can paste the address the browser landed on.
4. It detects your timezone and asks you to confirm it, so that "today" means your local day. Then it asks whether the
   screens should read in metric or imperial units, and for your town, for the weather forecast beside your plan; Enter
   skips either, and `stride config set units` or `stride weather place <town>` sets it later.
5. It lists your activities and proposes heart rate zones from them. It takes your maximum heart rate as the second
   highest of your sessions' maximums, so that one spike from a heart rate strap is set aside, and it names the value it
   set aside. You can accept the zones, or type a threshold or maximum heart rate of your own. When you have no heart
   rate data, it asks you for one of those numbers.
6. For each of running, cycling, rowing on an erg and swimming that your activities hold, it asks for one recent best
   effort, such as a 5 km run and its time, which sets that sport's threshold until a hard effort or a test measures
   one. Enter skips a sport, and setup does not ask about it again.
7. It runs the first sync until everything is fetched and analyzed, and then shows `stride doctor`.

An agent can run setup for you as well. `stride setup --json` never prompts or waits. Each call answers with the next
step and what it needs, takes one `key=value` per call, and runs the first sync one read window per call, naming when
the next call can continue.

## An agent for the coach panel

The app window's coach panel runs an AI agent you install yourself, beside the views. Once one is installed where the
window can find it, the panel's button is there; the agent starts only when you open the panel, and runs on your own
account. `stride config set coach_panel on` shows the button whatever is installed, and `off` hides it for good.
`stride config set coach_agent` names which one: `claude`, `codex`, `agy` or `shell`; unset, the panel runs the first of
Claude Code, Codex and Antigravity it finds on the PATH. Each one installs with its own command:

- Claude Code: `npm install -g @anthropic-ai/claude-code`
- Codex: `npm install -g @openai/codex`
- Antigravity's CLI, `agy` ([getting started](https://antigravity.google/docs/cli/getting-started)):
  `curl -fsSL https://antigravity.google/cli/install.sh | bash` on macOS and linux, which puts `agy` in `~/.local/bin`,
  and `irm https://antigravity.google/cli/install.ps1 | iex` in PowerShell on Windows, which puts it under
  `%LOCALAPPDATA%\agy\bin`

The agent signs in with its own login, as it does in a terminal, and the panel never reads its credentials. Each start
after the first reopens the agent's last conversation and sends it nothing, so it waits for you to type, after an update
too: the agent learns that the coaching instructions changed from stride's next answer, and reads them again then.
`stride config set coach_resume off` starts a new conversation every time instead. [docs/viz.md](viz.md#the-coach-panel)
describes the panel.

## Without a Strava subscription

Holding Strava API credentials needs an active Strava subscription, as
[Strava's announcement](https://communityhub.strava.com/insider-journal-9/an-update-to-our-developer-program-13428)
explains. Without one, load the account export that Strava emails you, which you can request in Strava under Settings,
My Account, Download or Delete Your Account. `stride setup` cannot help here, since its first step is the API app, so
run these instead:

```bash
stride init                                  # creates the empty database
stride import ~/Downloads/export_12345.zip   # the export's path
stride config set timezone America/Chicago   # your timezone
stride setup max_hr=185                      # your maximum heart rate, or threshold_hr=<bpm>
stride analyze
```

`stride setup max_hr=185` keeps the zones and still lists the Strava steps as not done; leave them. The export has only
one summary per activity, so nothing that needs the second by second data, such as normalized power, power and pace
curves, or interval detection, exists for those activities.

## The first sync

The first sync pulls your whole history while staying inside Strava's read limits. It lists every activity first and
analyzes them, so load and form are ready within the first few minutes. Then it fetches each activity's second by second
data and its route.

The sync paces itself to the limits Strava reports for your API app, less a small margin. Strava's documented limits are
100 reads every 15 minutes and 1,000 a day, unless Strava raised them for your app. When the reads for a 15 minute
window are used up, the sync waits for the next window, which opens at :00, :15, :30 and :45 past the hour, and it shows
when the next batch starts. When the day's reads are used up, it waits in the same way for the daily allowance to return
at midnight UTC, and it shows the local time and the hours left.

The sync waits only while your activities still need second by second data, descriptions or routes. A routine sync that
needs nothing else ends at once when the window or the day is used up, and it names the time the reads return. Ctrl-C
stops a sync, and the next `stride sync` picks up where it stopped. If the reads are still used up when a wait ends, for
example because another app on your token is using them, the sync stops and says when they return. After the first pull,
a sync takes seconds.

## The coaching skill in your agent

The coaching skill ships as a plugin, one copy for every agent. The desktop app carries the plugin of its own release
and hands it to the coach in its panel, so the panel needs no install below; an install is for the agent you run in your
own terminal, and it updates on the agent's own schedule, not with the app:

- Claude Code: `/plugin marketplace add eschizoid/stride`, then install `stride`.
- Codex: `codex plugin marketplace add eschizoid/stride`, then `codex plugin add stride@stride`.
- Google's Antigravity: `agy plugin install https://github.com/eschizoid/stride`, then `agy plugin list` to see `stride`
  installed and enabled. Antigravity reads the plugin's manifest from `.antigravity-plugin/plugin.json` and the skill
  from `skills/stride/SKILL.md` ([Build plugins](https://antigravity.google/docs/build-plugins/)).

Any other agent can read `skills/stride/SKILL.md` as its instructions.
