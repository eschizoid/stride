# Drives the real window headless on Windows against the real stride-term,
# in fake homes, with the coach panel kept open, and checks that it starts
# its coach there the way an athlete's would:
#
# - the window starts the helper by its Command("stride-term") grant, the
#   stride-term the PATH holds, and when the PATH holds none, the build
#   `just term` leaves under the launch directory, by the grant's own name
#   for it, term/zig-out/bin/stride-term, which Windows resolves to its .exe;
# - with no sh on the PATH, and again with Git for Windows' sh on it, which
#   answers `uname -s` with MINGW, the window takes the Windows path: the
#   agent runs under PowerShell, not under sh;
# - the agent is an npm install, which leaves a .cmd shim, and an argument
#   holding `&` (the checkout path the first prompt names) reaches it whole,
#   so cmd.exe never read it;
# - the window suspended outright for longer than the helper's idle time,
#   as a window the system stops drawing, keeps its helper;
# - the helper and everything it started are gone, with the session file,
#   once the window is.
#
#   viz-term-windows.ps1 <stride-viz.exe> <stride.exe> <stride-term.exe>
#
# The agent is a stand-in: a small npm package whose `codex` command writes
# the arguments it was started with, and whether sh started it, to a file in
# its working directory, the coach's folder, and then waits. Nothing reaches
# the network but the download of sqlite3 below, which writes the panel's
# kept open state the way the window keeps it, and npm's install of the
# stand-in from a local folder.
param([string]$Viz, [string]$Stride, [string]$Helper)
$ErrorActionPreference = 'Stop'
# suspends and resumes a process whole, every thread at once
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class StrideSuspend {
  [DllImport("kernel32.dll")] public static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
  [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
  [DllImport("ntdll.dll")] public static extern int NtSuspendProcess(IntPtr h);
  [DllImport("ntdll.dll")] public static extern int NtResumeProcess(IntPtr h);
}
'@
function Fail([string]$Why) { Write-Output "::error::$Why"; exit 1 }
foreach ($f in $Viz, $Stride, $Helper) { if (-not (Test-Path -LiteralPath $f)) { Fail "viz-term-windows: no $f" } }
$Viz = (Resolve-Path -LiteralPath $Viz).Path
$Stride = (Resolve-Path -LiteralPath $Stride).Path
$Helper = (Resolve-Path -LiteralPath $Helper).Path

$work = Join-Path ([IO.Path]::GetTempPath()) ('viz-term-windows-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $work | Out-Null

# sqlite3, at one release, for the one row the window reads at launch
$zip = Join-Path $work 'sqlite.zip'
Invoke-WebRequest -UseBasicParsing -Uri 'https://www.sqlite.org/2024/sqlite-tools-win-x64-3470200.zip' -OutFile $zip
Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $work 'sqlite')
$sqlite = (Get-ChildItem -LiteralPath (Join-Path $work 'sqlite') -Recurse -Filter 'sqlite3.exe' | Select-Object -First 1).FullName
if (-not $sqlite) { Fail 'viz-term-windows: the sqlite tools hold no sqlite3.exe' }

# the stand-in agent, installed by npm as `codex` with its .cmd shim
$pkg = Join-Path $work 'stand-in'
New-Item -ItemType Directory -Force -Path $pkg | Out-Null
[IO.File]::WriteAllText((Join-Path $pkg 'package.json'), '{"name":"stride-codex-stand-in","version":"1.0.0","bin":{"codex":"cli.js"}}')
[IO.File]::WriteAllText((Join-Path $pkg 'cli.js'), @'
#!/usr/bin/env node
const fs = require('fs');
fs.writeFileSync('stand-in.json', JSON.stringify({ argv: process.argv.slice(2), sh: process.env.SHLVL !== undefined }));
process.stdout.write('stand-in codex started\r\n');
setInterval(() => {}, 1000);
'@)
$npmdir = Join-Path $work 'npm'
& npm install --global --prefix $npmdir $pkg --no-audit --no-fund | Out-Null
if ($LASTEXITCODE -ne 0) { Fail 'viz-term-windows: npm could not install the stand-in' }
if (-not (Test-Path -LiteralPath (Join-Path $npmdir 'codex.cmd'))) { Fail "viz-term-windows: npm left no codex.cmd in $npmdir" }

$node = Split-Path -Parent (Get-Command -Name node -CommandType Application | Select-Object -First 1).Source
$gitsh = 'C:\Program Files\Git\usr\bin'
if (-not (Test-Path -LiteralPath (Join-Path $gitsh 'sh.exe'))) { Fail "viz-term-windows: no Git sh at $gitsh" }
$system = @("$env:SystemRoot\System32", "$env:SystemRoot", "$env:SystemRoot\System32\WindowsPowerShell\v1.0")

# one run: a fresh home and launch directory, the window started with
# $PathDirs as its whole PATH, and the stand-in's record read back
function Invoke-Run([string]$Name, [string[]]$PathDirs, [bool]$DevBuild) {
  $home_ = Join-Path $work "$Name-home"
  # the launch directory holds a checkout's plugin files, so the first
  # prompt names its skill's path, which holds `&`
  $launch = Join-Path $work "$Name-a&b"
  New-Item -ItemType Directory -Force -Path $home_, (Join-Path $launch 'skills\stride'), (Join-Path $launch '.claude-plugin') | Out-Null
  [IO.File]::WriteAllText((Join-Path $launch 'skills\stride\SKILL.md'), 'stand-in')
  [IO.File]::WriteAllText((Join-Path $launch '.claude-plugin\plugin.json'), '{}')
  if ($DevBuild) {
    New-Item -ItemType Directory -Force -Path (Join-Path $launch 'term\zig-out\bin') | Out-Null
    Copy-Item -LiteralPath $Helper -Destination (Join-Path $launch 'term\zig-out\bin\stride-term.exe')
  }
  $bin = Join-Path $work "$Name-bin"
  New-Item -ItemType Directory -Force -Path $bin | Out-Null
  Copy-Item -LiteralPath $Stride -Destination (Join-Path $bin 'stride.exe')
  if (-not $DevBuild) { Copy-Item -LiteralPath $Helper -Destination (Join-Path $bin 'stride-term.exe') }

  $saved = @{ USERPROFILE = $env:USERPROFILE; HOME = $env:HOME; PATH = $env:PATH; SHLVL = $env:SHLVL }
  try {
    $env:USERPROFILE = $home_
    Remove-Item Env:HOME -ErrorAction SilentlyContinue
    Remove-Item Env:SHLVL -ErrorAction SilentlyContinue
    $env:PATH = (@($bin) + $PathDirs + $system) -join ';'
    $dir = Join-Path $home_ '.stride'
    & (Join-Path $bin 'stride.exe') init --json | Out-Null
    & (Join-Path $bin 'stride.exe') config set coach_panel on --json | Out-Null
    & (Join-Path $bin 'stride.exe') config set coach_agent codex --json | Out-Null
    & $sqlite (Join-Path $dir 'db.sqlite') "CREATE TABLE IF NOT EXISTS viz_state (key TEXT PRIMARY KEY, value TEXT NOT NULL); INSERT OR REPLACE INTO viz_state (key, value) VALUES ('coach_open', '1'), ('coach_split', '0.625');"
    $log = Join-Path $work "$Name-window.log"
    $win = Start-Process -FilePath $Viz -ArgumentList @('--host-headless', '--host-headless-frames=1000000', ('"' + $dir + '"'), ('"' + $launch + '"')) -WorkingDirectory $launch -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru
  } finally {
    foreach ($k in $saved.Keys) { if ($null -eq $saved[$k]) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue } else { Set-Item "Env:$k" $saved[$k] } }
  }

  $record = Join-Path $dir 'coach\stand-in.json'
  $deadline = (Get-Date).AddSeconds(90)
  while (-not (Test-Path -LiteralPath $record) -and (Get-Date) -lt $deadline -and -not $win.HasExited) { Start-Sleep -Milliseconds 500 }
  if (-not (Test-Path -LiteralPath $record)) {
    Get-Content -LiteralPath $log, "$log.err" -ErrorAction SilentlyContinue | Select-Object -Last 40 | Write-Output
    Fail "${Name}: the stand-in agent never started (the window $(if ($win.HasExited) { 'exited' } else { 'still runs' }))"
  }
  $got = Get-Content -Raw -LiteralPath $record | ConvertFrom-Json
  # the launch directory as the window names it ends in the folder's own
  # name either way, whichever of Windows' or sh's spelling leads it
  $skill = "$Name-a&b/skills/stride/SKILL.md"
  if (-not ($got.argv | Where-Object { $_.Contains($skill) })) { Fail "${Name}: the agent's arguments do not name $skill whole: $($got.argv -join ' | ')" }
  if ($got.sh) { Fail "${Name}: the agent ran under sh, not PowerShell" }
  $session = Join-Path $dir 'term-session'
  if (-not (Test-Path -LiteralPath $session)) { Fail "${Name}: the helper left no session file" }
  $helperPid = [int]((Get-Content -Raw -LiteralPath $session).Trim().Split(' ')[3])
  $proc = Get-Process -Id $helperPid -ErrorAction SilentlyContinue
  if (-not $proc) { Fail "${Name}: the session file names pid $helperPid, which does not run" }
  $want = if ($DevBuild) { (Join-Path $launch 'term\zig-out\bin\stride-term.exe') } else { (Join-Path $bin 'stride-term.exe') }
  if ($proc.Path -ne $want) { Fail "${Name}: the helper runs from $($proc.Path), not $want" }
  # a parent's id outlives it, and Windows gives the id to a later process,
  # so a process is the helper's only when it started after the helper did
  $all = @(Get-CimInstance Win32_Process)
  $born = ($all | Where-Object { $_.ProcessId -eq $helperPid }).CreationDate
  $kids = @($all | Where-Object { $_.ParentProcessId -eq $helperPid -and $_.CreationDate -ge $born })
  $tree = $kids + @($kids | ForEach-Object { $k = $_; $all | Where-Object { $_.ParentProcessId -eq $k.ProcessId -and $_.CreationDate -ge $k.CreationDate } })
  if (-not ($tree | Where-Object { $_.Name -eq 'node.exe' })) { Fail "${Name}: no node.exe runs under the helper: $(($tree | ForEach-Object Name) -join ', ')" }
  if ($tree | Where-Object { $_.Name -eq 'cmd.exe' }) { Fail "${Name}: cmd.exe runs under the helper, so it read the agent's arguments" }

  # the window suspended for 8 s, past the helper's idle time: the same
  # helper still runs when it resumes
  $h = [StrideSuspend]::OpenProcess(0x0800, $false, $win.Id)
  if ($h -eq [IntPtr]::Zero) { Fail "${Name}: the window could not be opened to suspend it" }
  [void][StrideSuspend]::NtSuspendProcess($h)
  Start-Sleep -Seconds 8
  $alive = [bool](Get-Process -Id $helperPid -ErrorAction SilentlyContinue)
  [void][StrideSuspend]::NtResumeProcess($h)
  [void][StrideSuspend]::CloseHandle($h)
  if (-not $alive) { Fail "${Name}: the helper exited while its window was suspended for 8 s" }
  if ([int]((Get-Content -Raw -LiteralPath $session).Trim().Split(' ')[3]) -ne $helperPid) { Fail "${Name}: the session file names another helper after the window's pause" }

  Stop-Process -Id $win.Id -Force
  $deadline = (Get-Date).AddSeconds(30)
  while (((Get-Process -Id $helperPid -ErrorAction SilentlyContinue) -or (Test-Path -LiteralPath $session)) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
  if (Get-Process -Id $helperPid -ErrorAction SilentlyContinue) { Fail "${Name}: the helper still runs 30 s after the window ended" }
  if (Test-Path -LiteralPath $session) { Fail "${Name}: the helper left its session file" }
  Start-Sleep -Seconds 3
  $now = @(Get-CimInstance Win32_Process)
  $left = @($tree | Where-Object { $t = $_; $now | Where-Object { $_.ProcessId -eq $t.ProcessId -and $_.CreationDate -eq $t.CreationDate } })
  if ($left.Count -gt 0) { Fail "${Name}: processes the helper started outlived it: $(($left | ForEach-Object Name) -join ', ')" }
  Write-Output "viz-term-windows: ok - $Name"
}

Invoke-Run 'no-sh' @($npmdir, $node) $false
Invoke-Run 'git-sh' @($npmdir, $node, $gitsh) $false
Invoke-Run 'dev-build' @($npmdir, $node) $true
Write-Output 'viz-term-windows: every check passed'
exit 0
