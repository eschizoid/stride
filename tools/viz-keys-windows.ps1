# Drives the real window on Windows with real key presses, the way an
# athlete's keyboard reaches it, and reads what each key did from the bus
# and from the files the window writes:
#
# - the window draws through Mesa's software OpenGL, which a runner without a
#   GPU needs, copied beside a copy of the window, which loads it first;
# - it starts in a fake home on the power tab, with a ride's power on
#   record, as the package's launcher starts it (the home as the working
#   directory, the athlete's directory and the home as its arguments), and
#   still (STRIDE_VIZ_STILL), so two screenshots of one picture are the same
#   bytes;
# - every key goes to the window by SendInput, a press held for a few frames
#   and a release, as a keyboard sends it, with the window in front;
# - each key's outcome is read back: 1, 2 and 3 the power curve's window in
#   the focus row; S a screenshot under captures/; Control with minus and
#   then with equals a smaller picture and then the same picture again; R a
#   window still running; U a sync the focus row reports; V a recording
#   started with the window still running, and V again the recording's file
#   written, not empty; TAB the next view in the focus row; ESC the window
#   gone and its focus row with it.
#
# It prints a table of key, expected and actual, and fails on the first
# row that differs. Windows reports an access violation as the exit code
# 0xC0000005 (-1073741819); a window that ends before ESC fails with the
# code it ended with.
#
#   viz-keys-windows.ps1 <stride-viz.exe> <stride.exe>
#
# Nothing reaches the network but the downloads of sqlite3 and of Mesa.
param([string]$Viz, [string]$Stride)
$ErrorActionPreference = 'Stop'
function Fail([string]$Why) { Write-Output "::error::$Why"; exit 1 }
foreach ($f in $Viz, $Stride) { if (-not (Test-Path -LiteralPath $f)) { Fail "viz-keys-windows: no $f" } }
$Viz = (Resolve-Path -LiteralPath $Viz).Path
$Stride = (Resolve-Path -LiteralPath $Stride).Path

$work = Join-Path ([IO.Path]::GetTempPath()) ('viz-keys-windows-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $work | Out-Null

# sqlite3, at one release, for the rows the window is started on and the
# bus it answers through
$zip = Join-Path $work 'sqlite.zip'
Invoke-WebRequest -UseBasicParsing -Uri 'https://www.sqlite.org/2024/sqlite-tools-win-x64-3470200.zip' -OutFile $zip
Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $work 'sqlite')
$sqlite = (Get-ChildItem -LiteralPath (Join-Path $work 'sqlite') -Recurse -Filter 'sqlite3.exe' | Select-Object -First 1).FullName
if (-not $sqlite) { Fail 'viz-keys-windows: the sqlite tools hold no sqlite3.exe' }

# Mesa's software OpenGL, at one release, beside a copy of the window
$mesa = Join-Path $work 'mesa.7z'
Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/pal1000/mesa-dist-win/releases/download/26.3.0/mesa3d-26.3.0-release-msvc.7z' -OutFile $mesa
& 'C:\Program Files\7-Zip\7z.exe' x $mesa ('-o' + (Join-Path $work 'mesa')) -y | Out-Null
if ($LASTEXITCODE -ne 0) { Fail 'viz-keys-windows: Mesa did not unpack' }
$app = Join-Path $work 'app'
New-Item -ItemType Directory -Force -Path $app | Out-Null
Copy-Item -LiteralPath $Viz -Destination (Join-Path $app 'stride-viz.exe')
foreach ($dll in 'opengl32.dll', 'libgallium_wgl.dll') {
  $src = Join-Path $work "mesa\x64\$dll"
  if (-not (Test-Path -LiteralPath $src)) { Fail "viz-keys-windows: Mesa holds no x64\$dll" }
  Copy-Item -LiteralPath $src -Destination $app
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class KeySend {
  [StructLayout(LayoutKind.Sequential)] public struct KEYBDINPUT { public ushort wVk; public ushort wScan; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
  [StructLayout(LayoutKind.Sequential)] public struct MOUSEINPUT { public int dx; public int dy; public uint mouseData; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
  [StructLayout(LayoutKind.Explicit)] public struct INPUTUNION { [FieldOffset(0)] public MOUSEINPUT mi; [FieldOffset(0)] public KEYBDINPUT ki; }
  [StructLayout(LayoutKind.Sequential)] public struct INPUT { public uint type; public INPUTUNION u; }
  [DllImport("user32.dll", SetLastError = true)] public static extern uint SendInput(uint n, INPUT[] inputs, int size);
  [DllImport("user32.dll")] public static extern uint MapVirtualKey(uint code, uint map);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  // one key edge as a keyboard sends it: the virtual key with its scan code
  public static uint Key(ushort vk, bool up) {
    INPUT i = new INPUT(); i.type = 1;
    i.u.ki.wVk = vk; i.u.ki.wScan = (ushort)MapVirtualKey(vk, 0);
    i.u.ki.dwFlags = up ? 2u : 0u;
    return SendInput(1, new INPUT[] { i }, Marshal.SizeOf(typeof(INPUT)));
  }
  // Windows hands the foreground only to a process that has had input, so
  // an Alt tap comes first
  public static bool Front(IntPtr h) {
    keybd_event(0x12, 0, 0, UIntPtr.Zero); keybd_event(0x12, 0, 2, UIntPtr.Zero);
    ShowWindow(h, 9);
    SetForegroundWindow(h);
    return GetForegroundWindow() == h;
  }
}
'@

$home_ = Join-Path $work 'home'
$bin = Join-Path $work 'bin'
New-Item -ItemType Directory -Force -Path $home_, $bin | Out-Null
Copy-Item -LiteralPath $Stride -Destination (Join-Path $bin 'stride.exe')
$dir = Join-Path $home_ '.stride'
$db = Join-Path $dir 'db.sqlite'
$caps = Join-Path $home_ 'captures'
function Q([string]$Sql) { (& $sqlite -cmd '.timeout 5000' $db $Sql 2>$null) -join "`n" }

$saved = @{ USERPROFILE = $env:USERPROFILE; HOME = $env:HOME; PATH = $env:PATH; STRIDE_VIZ_STILL = $env:STRIDE_VIZ_STILL }
try {
  $env:USERPROFILE = $home_
  Remove-Item Env:HOME -ErrorAction SilentlyContinue
  $env:PATH = "$bin;$env:PATH"
  $env:STRIDE_VIZ_STILL = '1'
  & (Join-Path $bin 'stride.exe') init --json | Out-Null
  & $sqlite $db "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance, trainer) VALUES (9201, 'a ride', 'Ride', date('now', 'localtime', '-6 day') || 'T07:00:00Z', 2400, 20000, 0), (9202, 'a ride', 'Ride', date('now', 'localtime', '-4 day') || 'T07:00:00Z', 2400, 20000, 0); INSERT INTO activity_metrics (activity_id, tss, metrics_rev, best_300s_w, best_20min_w) VALUES (9201, 40, 1, 260, 230), (9202, 40, 1, 265, 232);"
  # the window creates the bus tables on its first poll; a coach writing
  # before that creates them the same way
  & $sqlite $db "CREATE TABLE IF NOT EXISTS viz_directives (id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT NOT NULL DEFAULT (datetime('now')), view INTEGER, range INTEGER, cursor_day TEXT, trace_day TEXT, ghost_day TEXT, trace_id INTEGER, ghost_id INTEGER, capture TEXT, consumed INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'pending', error TEXT, result TEXT, applied_at TEXT); INSERT INTO viz_directives (view) VALUES (1);"
  $log = Join-Path $work 'window.log'
  $win = Start-Process -FilePath (Join-Path $app 'stride-viz.exe') -ArgumentList @(('"' + $dir + '"'), ('"' + $home_ + '"')) -WorkingDirectory $home_ -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru
} finally {
  foreach ($k in $saved.Keys) { if ($null -eq $saved[$k]) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue } else { Set-Item "Env:$k" $saved[$k] } }
}

$rows = New-Object System.Collections.Generic.List[string]
function Show-Table { Write-Output ''; Write-Output ('{0,-8} {1,-52} {2}' -f 'key', 'expected', 'actual'); $rows | ForEach-Object { Write-Output $_ } }
function Ended { if ($win.HasExited) { "the window ended with $($win.ExitCode)" } else { '' } }
function Row([string]$Key, [string]$Want, [string]$Got) {
  $rows.Add(('{0,-8} {1,-52} {2}' -f $Key, $Want, $Got))
  if ($Got -ne $Want) {
    Show-Table
    Get-Content -LiteralPath $log, "$log.err" -ErrorAction SilentlyContinue | Select-Object -Last 20 | Write-Output
    if (-not $win.HasExited) { Stop-Process -Id $win.Id -Force }
    Fail "viz-keys-windows: $Key did '$Got', not '$Want'"
  }
}
# waits, at most $Secs seconds and while the window runs, for $Test to hold
function Until([scriptblock]$Test, [int]$Secs) {
  $deadline = (Get-Date).AddSeconds($Secs)
  while ((Get-Date) -lt $deadline -and -not $win.HasExited) { if (& $Test) { return $true }; Start-Sleep -Milliseconds 300 }
  & $Test
}
function Press([int[]]$Vks) {
  foreach ($v in $Vks) { [KeySend]::Key([uint16]$v, $false) | Out-Null }
  Start-Sleep -Milliseconds 400
  [array]::Reverse($Vks)
  foreach ($v in $Vks) { [KeySend]::Key([uint16]$v, $true) | Out-Null }
}
$png = Join-Path $caps 'power.png'
function Stamp { if (Test-Path -LiteralPath $png) { (Get-Item -LiteralPath $png).LastWriteTimeUtc.Ticks } else { 0 } }
# a screenshot by S, and its bytes' hash once the new file is there; the
# note S leaves where the recording badge sits is gone before the next one
function Shot {
  $before = Stamp
  Press @(0x53)
  if (-not (Until { (Stamp) -ne $before -and (Get-Item -LiteralPath $png).Length -gt 0 } 20)) { return '' }
  Start-Sleep -Seconds 8
  (Get-FileHash -LiteralPath $png -Algorithm SHA256).Hash
}
function Focus([string]$Col) { Q "SELECT $Col FROM viz_focus" }

if (-not (Until { (Focus 'view') -eq '1' } 90)) { Row 'launch' 'the power tab in the focus row' "view '$(Focus 'view')' $(Ended)" }
$win.Refresh()
if (-not [KeySend]::Front($win.MainWindowHandle)) { Fail 'viz-keys-windows: the window could not be brought to the front' }
Start-Sleep -Seconds 2

foreach ($k in @(@{ name = '1'; vk = 0x31; days = '30' }, @{ name = '2'; vk = 0x32; days = '60' }, @{ name = '3'; vk = 0x33; days = '90' })) {
  Press @($k.vk)
  Until { (Focus 'range') -eq $k.days } 10 | Out-Null
  Row $k.name "the power curve's window $($k.days) days" "the power curve's window $(Focus 'range') days$(Ended)"
}

$plain = Shot
Row 'S' 'captures/power.png written, not empty' $(if ($plain -ne '') { 'captures/power.png written, not empty' } else { "no new captures/power.png $(Ended)" })
Press @(0x11, 0xBD)
Start-Sleep -Seconds 2
$smaller = Shot
Row 'Ctrl+-' 'a picture other than the one before' $(if ($smaller -ne '' -and $smaller -ne $plain) { 'a picture other than the one before' } elseif ($smaller -eq '') { "no screenshot $(Ended)" } else { 'the same picture' })
Press @(0x11, 0xBB)
Start-Sleep -Seconds 2
$back = Shot
Row 'Ctrl+=' 'the picture before Ctrl+-' $(if ($back -eq $plain) { 'the picture before Ctrl+-' } elseif ($back -eq '') { "no screenshot $(Ended)" } else { 'another picture' })

Press @(0x52)
Start-Sleep -Seconds 4
Row 'R' 'the window running on the power tab' $(if (-not $win.HasExited -and (Focus 'view') -eq '1') { 'the window running on the power tab' } else { "view '$(Focus 'view')' $(Ended)" })

Press @(0x55)
$synced = Until { (Focus "COALESCE(sync_state, '')") -notin @('', 'idle') } 20
Row 'U' 'a sync in the focus row' $(if ($synced) { 'a sync in the focus row' } else { "sync_state '$(Focus 'sync_state')' $(Ended)" })
Until { (Focus "COALESCE(sync_state, '')") -ne 'running' } 60 | Out-Null

$gif = Join-Path $caps 'power.gif'
Press @(0x56)
Start-Sleep -Seconds 6
Row 'V' 'the window running, recording' $(if (-not $win.HasExited) { 'the window running, recording' } else { Ended })
Press @(0x56)
$written = Until { (Test-Path -LiteralPath $gif) -and (Get-Item -LiteralPath $gif).Length -gt 0 -and -not (Get-Process -Id $win.Id -ErrorAction SilentlyContinue | Where-Object { $false }) } 30
Start-Sleep -Seconds 3
Row 'V again' 'captures/power.gif written, the window running' $(if ($written -and -not $win.HasExited) { 'captures/power.gif written, the window running' } else { "$(if (Test-Path -LiteralPath $gif) { "power.gif $((Get-Item -LiteralPath $gif).Length) bytes" } else { 'no power.gif' }) $(Ended)" })

Press @(0x09)
Until { (Focus 'view') -eq '9' } 10 | Out-Null
Row 'TAB' 'the next view, 9, in the focus row' "the next view, $(Focus 'view'), in the focus row$(Ended)"

Press @(0x1B)
$gone = Until { $win.HasExited } 30
Row 'ESC' 'the window gone and its focus row with it' $(if ($gone -and (Q 'SELECT count(*) FROM viz_focus') -eq '0') { 'the window gone and its focus row with it' } elseif ($gone) { 'the window gone, its focus row left' } else { 'the window still running' })

Show-Table
Write-Output 'viz-keys-windows: every key did what it names'
exit 0
