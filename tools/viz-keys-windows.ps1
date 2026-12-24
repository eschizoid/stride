# Drives the packaged window on Windows with real key presses, the way an
# athlete's keyboard reaches it, and reads what each key did from the bus
# and from the files the window writes:
#
# - the package is copied whole, with Mesa's software OpenGL beside its
#   window, which loads it first, since a runner has no GPU driver;
# - the window is started the way the Start-menu shortcut starts it, by
#   cmd.exe calling stride-app.bat, from C:\Windows\System32 as the working
#   directory, in a fake home holding a ride's power, with a directive
#   waiting that opens the power tab, and still (STRIDE_VIZ_STILL), so one
#   state draws one picture, which two screenshots show alike;
# - started so, the window opens no console window of its own, whose close
#   would end it, and its log goes to .stride\viz.log;
# - every key goes to the window by SendInput, a press held for a few frames
#   and a release, as a keyboard sends it, with the window in front;
# - each key's outcome is read back: 1, 2 and 3 the power curve's window in
#   the focus row; S a screenshot under the home's captures folder; Control
#   with minus and then with equals the focus row's text size from 150 to
#   125 and back; R the window still on the power tab; U a sync the focus row
#   reports; V a recording started with the window still running, and V
#   again the recording's file written, not empty; TAB the next view in the
#   focus row; ESC the window gone and its focus row with it;
# - before ESC, a directive opens the form board, TAB then the plan and the
#   weeks tab, and directives the weeks tab's load mode and the plan again,
#   and each time `stride viz --json`, the coach's reading of the bus, names
#   the view on screen, by id and name, with the focus live and the
#   directive applied;
# - then the window alone, started in a folder nobody may write: S and V
#   twice leave it running and write nothing there.
#
# It prints a table of key, expected and actual, and fails on the first
# row that differs, with the code a window that ended early ended with
# (0xC0000005, -1073741819, is an access violation).
#
#   viz-keys-windows.ps1 <stride-app folder>
#
# Nothing reaches the network but the downloads of sqlite3 and of Mesa.
param([string]$Package)
$ErrorActionPreference = 'Stop'
function Fail([string]$Why) { Write-Output "::error::$Why"; exit 1 }
foreach ($f in 'stride-viz.exe', 'stride-app.bat', 'bin\stride.exe') { if (-not (Test-Path -LiteralPath (Join-Path $Package $f))) { Fail "viz-keys-windows: $Package holds no $f" } }

$work = Join-Path ([IO.Path]::GetTempPath()) ('viz-keys-windows-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $work | Out-Null

# sqlite3, at one release, for the rows the window is started on and the
# bus it answers through
$zip = Join-Path $work 'sqlite.zip'
Invoke-WebRequest -UseBasicParsing -Uri 'https://www.sqlite.org/2024/sqlite-tools-win-x64-3470200.zip' -OutFile $zip
Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $work 'sqlite')
$sqlite = (Get-ChildItem -LiteralPath (Join-Path $work 'sqlite') -Recurse -Filter 'sqlite3.exe' | Select-Object -First 1).FullName
if (-not $sqlite) { Fail 'viz-keys-windows: the sqlite tools hold no sqlite3.exe' }

# the package, and Mesa's software OpenGL, at one release, beside its window
$app = Join-Path $work 'stride-app'
Copy-Item -LiteralPath (Resolve-Path -LiteralPath $Package).Path -Destination $app -Recurse
$mesa = Join-Path $work 'mesa.7z'
Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/pal1000/mesa-dist-win/releases/download/26.3.0/mesa3d-26.3.0-release-msvc.7z' -OutFile $mesa
& 'C:\Program Files\7-Zip\7z.exe' x $mesa ('-o' + (Join-Path $work 'mesa')) -y | Out-Null
if ($LASTEXITCODE -ne 0) { Fail 'viz-keys-windows: Mesa did not unpack' }
if (-not (Test-Path -LiteralPath (Join-Path $work 'mesa\x64\opengl32.dll'))) { Fail 'viz-keys-windows: Mesa holds no x64\opengl32.dll' }
Get-ChildItem -LiteralPath (Join-Path $work 'mesa\x64') -Filter '*.dll' | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $app }
$vizExe = Join-Path $app 'stride-viz.exe'
$strideExe = Join-Path $app 'bin\stride.exe'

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
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, System.Text.StringBuilder s, int n);
  // the console windows on screen: conhost's, and Windows Terminal's when
  // it hosts consoles
  public static int Consoles() {
    int n = 0;
    EnumWindows((h, l) => {
      if (IsWindowVisible(h)) {
        System.Text.StringBuilder c = new System.Text.StringBuilder(256);
        GetClassName(h, c, 256);
        string k = c.ToString();
        if (k == "ConsoleWindowClass" || k == "CASCADIA_HOSTING_WINDOW_CLASS") n++;
      }
      return true;
    }, IntPtr.Zero);
    return n;
  }
}
'@

$rows = New-Object System.Collections.Generic.List[string]
$script:win = $null
$script:db = ''
function Q([string]$Sql) { (& $sqlite -cmd '.timeout 5000' $script:db $Sql 2>$null) -join "`n" }
function Show-Table { Write-Output ''; Write-Output ('{0,-10} {1,-50} {2}' -f 'key', 'expected', 'actual'); $rows | ForEach-Object { Write-Output $_ } }
function Ended { if ($script:win.HasExited) { "the window ended with $($script:win.ExitCode)" } else { '' } }
function Row([string]$Key, [string]$Want, [string]$Got) {
  $rows.Add(('{0,-10} {1,-50} {2}' -f $Key, $Want, $Got))
  if ($Got -ne $Want) {
    Show-Table
    if (-not $script:win.HasExited) { Stop-Process -Id $script:win.Id -Force }
    Fail "viz-keys-windows: $Key did '$Got', not '$Want'"
  }
}
# waits, at most $Secs seconds and while the window runs, for $Test to hold
function Until([scriptblock]$Test, [int]$Secs) {
  $deadline = (Get-Date).AddSeconds($Secs)
  while ((Get-Date) -lt $deadline -and -not $script:win.HasExited) { if (& $Test) { return $true }; Start-Sleep -Milliseconds 300 }
  [bool](& $Test)
}
function Press([int[]]$Vks) {
  foreach ($v in $Vks) { [KeySend]::Key([uint16]$v, $false) | Out-Null }
  Start-Sleep -Milliseconds 400
  [array]::Reverse($Vks)
  foreach ($v in $Vks) { [KeySend]::Key([uint16]$v, $true) | Out-Null }
}
function Focus([string]$Col) { Q "SELECT $Col FROM viz_focus" }

# a fresh home under $Name with two rides' power and a directive waiting
# that opens the power tab; leaves the database in $script:db
function New-Home([string]$Name) {
  $h = Join-Path $work $Name
  New-Item -ItemType Directory -Force -Path $h | Out-Null
  $saved = @{ USERPROFILE = $env:USERPROFILE; HOME = $env:HOME }
  try {
    $env:USERPROFILE = $h
    Remove-Item Env:HOME -ErrorAction SilentlyContinue
    & $strideExe init --json | Out-Null
  } finally {
    foreach ($k in $saved.Keys) { if ($null -eq $saved[$k]) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue } else { Set-Item "Env:$k" $saved[$k] } }
  }
  $script:db = Join-Path $h '.stride\db.sqlite'
  & $sqlite $script:db "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance, trainer) VALUES (9201, 'a ride', 'Ride', date('now', 'localtime', '-6 day') || 'T07:00:00Z', 2400, 20000, 0), (9202, 'a ride', 'Ride', date('now', 'localtime', '-4 day') || 'T07:00:00Z', 2400, 20000, 0); INSERT INTO activity_metrics (activity_id, tss, metrics_rev, best_300s_w, best_20min_w) VALUES (9201, 40, 1, 260, 230), (9202, 40, 1, 265, 232);"
  # the window creates the bus tables on its first poll; a coach writing
  # before that creates them the same way
  & $sqlite $script:db "CREATE TABLE IF NOT EXISTS viz_directives (id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT NOT NULL DEFAULT (datetime('now')), view INTEGER, range INTEGER, cursor_day TEXT, trace_day TEXT, ghost_day TEXT, trace_id INTEGER, ghost_id INTEGER, capture TEXT, consumed INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'pending', error TEXT, result TEXT, applied_at TEXT); INSERT INTO viz_directives (view) VALUES (1);"
  $h
}

# runs $Start with the home's environment, then waits for the window on the
# power tab and brings it to the front
function Open-Window([string]$HomeDir, [scriptblock]$Start) {
  $saved = @{ USERPROFILE = $env:USERPROFILE; HOME = $env:HOME; STRIDE_VIZ_STILL = $env:STRIDE_VIZ_STILL; PATH = $env:PATH }
  try {
    $env:USERPROFILE = $HomeDir
    Remove-Item Env:HOME -ErrorAction SilentlyContinue
    $env:STRIDE_VIZ_STILL = '1'
    $env:PATH = "$(Join-Path $app 'bin');$env:PATH"
    & $Start
  } finally {
    foreach ($k in $saved.Keys) { if ($null -eq $saved[$k]) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue } else { Set-Item "Env:$k" $saved[$k] } }
  }
  $deadline = (Get-Date).AddSeconds(60)
  while (-not $script:win -and (Get-Date) -lt $deadline) {
    $script:win = Get-Process -Name 'stride-viz' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $vizExe } | Select-Object -First 1
    if (-not $script:win) { Start-Sleep -Milliseconds 300 }
  }
  if (-not $script:win) { Fail 'viz-keys-windows: the launcher started no window' }
  # holding the handle keeps the exit code readable once the window ends
  $null = $script:win.Handle
  $ok = Until { (Focus 'view') -eq '1' } 90
  Row 'launch' 'the power tab in the focus row' $(if ($ok) { 'the power tab in the focus row' } else { "view '$(Focus 'view')' $(Ended)" })
  $script:win.Refresh()
  if (-not [KeySend]::Front($script:win.MainWindowHandle)) { Fail 'viz-keys-windows: the window could not be brought to the front' }
  Start-Sleep -Seconds 2
}

# ── the package's launcher, from System32 ──────────────────────────────
$home_ = New-Home 'home'
$system32 = Join-Path $env:SystemRoot 'System32'
$consoles = [KeySend]::Consoles()
Open-Window $home_ { Start-Process -FilePath (Join-Path $system32 'cmd.exe') -ArgumentList @('/d', '/c', 'call', ('"' + (Join-Path $app 'stride-app.bat') + '"')) -WorkingDirectory $system32 -WindowStyle Hidden | Out-Null }
# the launcher's own cmd runs hidden here, so a console window more than
# before is the window's own, one whose close would end it
$more = [KeySend]::Consoles() - $consoles
Row 'console' 'no console window of its own' $(if ($more -le 0) { 'no console window of its own' } else { "$more console window(s) more than before it started" })
$vizLog = Join-Path $home_ '.stride\viz.log'
Row 'log' 'its log in .stride\viz.log' $(if ((Test-Path -LiteralPath $vizLog) -and (Select-String -LiteralPath $vizLog -SimpleMatch 'INFO:' -Quiet)) { 'its log in .stride\viz.log' } else { 'no log in .stride\viz.log' })

foreach ($k in @(@{ name = '1'; vk = 0x31; days = '30' }, @{ name = '2'; vk = 0x32; days = '60' }, @{ name = '3'; vk = 0x33; days = '90' })) {
  Press @($k.vk)
  Until { (Focus 'range') -eq $k.days } 10 | Out-Null
  Row $k.name "the power curve's window $($k.days) days" "the power curve's window $(Focus 'range') days$(Ended)"
}

$caps = Join-Path $home_ 'captures'
$png = Join-Path $caps 'power.png'
$kept = if ($env:RUNNER_TEMP) { Join-Path $env:RUNNER_TEMP 'viz-keys-shots' } else { Join-Path $work 'shots' }
New-Item -ItemType Directory -Force -Path $kept | Out-Null
Add-Type -AssemblyName System.Drawing
function Stamp { if (Test-Path -LiteralPath $png) { (Get-Item -LiteralPath $png).LastWriteTimeUtc.Ticks } else { 0 } }
# a screenshot by S, kept under the runner's temp folder by $Name once the
# new file is there, and its path; '' when none came. The note S leaves
# where the recording badge sits is gone before the next one
function Shot([string]$Name) {
  $before = Stamp
  Press @(0x53)
  if (-not (Until { (Stamp) -ne $before -and (Get-Item -LiteralPath $png).Length -gt 0 } 20)) { return '' }
  Start-Sleep -Seconds 1
  $to = Join-Path $kept "$Name.png"
  Copy-Item -LiteralPath $png -Destination $to
  Start-Sleep -Seconds 7
  $to
}
# the share of two pictures' pixels that differ, sampled on a 4-pixel grid:
# software OpenGL does not draw one frame twice to the same bytes, and a
# change of scale moves most of the picture
function Moved([string]$A, [string]$B) {
  $x = [System.Drawing.Bitmap]::new($A); $y = [System.Drawing.Bitmap]::new($B)
  try {
    if ($x.Width -ne $y.Width -or $x.Height -ne $y.Height) { return 1.0 }
    $n = 0; $d = 0
    for ($j = 0; $j -lt $x.Height; $j += 4) { for ($i = 0; $i -lt $x.Width; $i += 4) { $n++; if ($x.GetPixel($i, $j).ToArgb() -ne $y.GetPixel($i, $j).ToArgb()) { $d++ } } }
    $d / [Math]::Max($n, 1)
  } finally { $x.Dispose(); $y.Dispose() }
}
function Picture([string]$A, [string]$B) {
  if ($A -eq '' -or $B -eq '') { return "no screenshot $(Ended)" }
  $m = Moved $A $B
  $word = if ($m -lt 0.01) { 'the same picture' } elseif ($m -gt 0.05) { 'another picture' } else { 'a picture between' }
  '{0} ({1:P1} of it moved)' -f $word, $m
}
function Word([string]$Got) { ($Got -split ' \(')[0] }
$plain = Shot 'plain'
Row 'S' 'captures\power.png under the home, not empty' $(if ($plain -ne '') { 'captures\power.png under the home, not empty' } else { "no captures\power.png under the home $(Ended)" })
# a still window draws one state as one picture. The focus row names the
# curve's window as soon as a key asks for it, and the curve is read after,
# so the first picture can still show the one before with its "loading...":
# pictures are taken in pairs until a pair agrees, three pairs at most
foreach ($pair in 1..3) {
  if ($pair -gt 1) { $plain = Shot 'plain' }
  $again = Shot 'again'
  $got = Picture $plain $again
  if ((Word $got) -eq 'the same picture') { break }
  Write-Output "pair ${pair}: $got"
}
Row 'S again' 'the same picture' (Word $got)
Write-Output "S again: $got"
# The text size is read from the focus row, not from a picture: a window
# smaller than the size asked for draws at the largest size it fits, so two
# sizes can draw alike.
$size0 = Focus "COALESCE(text_size, '')"
Press @(0x11, 0xBD)
$ok = Until { (Focus "COALESCE(text_size, '')") -eq '125' } 10
Row 'Ctrl+-' 'text_size 150 then 125 in the focus row' $(if ($size0 -eq '150' -and $ok) { 'text_size 150 then 125 in the focus row' } else { "text_size $size0 then $(Focus "COALESCE(text_size, '')") $(Ended)" })
Press @(0x11, 0xBB)
$ok = Until { (Focus "COALESCE(text_size, '')") -eq '150' } 10
Row 'Ctrl+=' 'text_size 150 again in the focus row' $(if ($ok) { 'text_size 150 again in the focus row' } else { "text_size $(Focus "COALESCE(text_size, '')") $(Ended)" })

Press @(0x52)
Start-Sleep -Seconds 4
Row 'R' 'the window running on the power tab' $(if (-not $script:win.HasExited -and (Focus 'view') -eq '1') { 'the window running on the power tab' } else { "view '$(Focus 'view')' $(Ended)" })

Press @(0x55)
$synced = Until { (Focus "COALESCE(sync_state, '')") -notin @('', 'idle') } 20
Row 'U' 'a sync in the focus row' $(if ($synced) { 'a sync in the focus row' } else { "sync_state '$(Focus 'sync_state')' $(Ended)" })
Until { (Focus "COALESCE(sync_state, '')") -ne 'running' } 60 | Out-Null

$webm = Join-Path $caps 'power.webm'
Press @(0x56)
Start-Sleep -Seconds 6
Row 'V' 'the window running, recording' $(if (-not $script:win.HasExited) { 'the window running, recording' } else { Ended })
Press @(0x56)
$written = Until { (Test-Path -LiteralPath $webm) -and (Get-Item -LiteralPath $webm).Length -gt 0 } 30
Start-Sleep -Seconds 3
Row 'V again' 'captures\power.webm written, the window running' $(if ($written -and -not $script:win.HasExited) { 'captures\power.webm written, the window running' } else { "$(if (Test-Path -LiteralPath $webm) { "power.webm of $((Get-Item -LiteralPath $webm).Length) bytes" } else { 'no power.webm' }) $(Ended)" })

Press @(0x09)
Until { (Focus 'view') -eq '9' } 10 | Out-Null
Row 'TAB' 'the next view, 9, in the focus row' "the next view, $(Focus 'view'), in the focus row$(Ended)"

# what a coach reads of the window: the focus `stride viz --json` reports,
# run as the coach runs it, against the database the window holds open,
# as 'view <id> (<name>), live', and with a directive id the status the
# history gives that directive
function Coach([string]$Directive) {
  $saved = @{ USERPROFILE = $env:USERPROFILE; HOME = $env:HOME }
  try {
    $env:USERPROFILE = $home_
    Remove-Item Env:HOME -ErrorAction SilentlyContinue
    $out = (& $strideExe viz --json 2>$null) -join "`n"
  } finally {
    foreach ($k in $saved.Keys) { if ($null -eq $saved[$k]) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue } else { Set-Item "Env:$k" $saved[$k] } }
  }
  try { $j = $out | ConvertFrom-Json } catch { return "no envelope from stride viz --json: $out" }
  if ($j.error) { return "stride viz --json refused: $($j.error.code) $($j.error.message)" }
  $f = $j.data.focus
  # a live that is not a JSON boolean reads as not live
  $said = "view $($f.view) ($($f.view_name)), $(if ($f.live -is [bool] -and $f.live) { 'live' } elseif ($f.present) { 'not live' } else { 'no focus row' })"
  if ($Directive -ne '') { $said += ', ' + (@($j.data.history | Where-Object { "$($_.id)" -eq $Directive } | ForEach-Object { $_.status }) + @('not in the history'))[0] }
  $said
}
# the view a key or a directive put on screen, as the coach reads it
function Seen([string]$Key, [string]$View, [string]$Name, [string]$Directive) {
  $want = "view $View ($Name), live$(if ($Directive -ne '') { ', applied' })"
  Until { (Focus 'view') -eq $View } 30 | Out-Null
  $script:said = ''
  Until { $script:said = Coach $Directive; $script:said -eq $want } 15 | Out-Null
  Row $Key $want "$($script:said)$(Ended)"
}
# a directive as the coach writes one, and its id
function Steer([string]$View) { Q "INSERT INTO viz_directives (view) VALUES ($View); SELECT last_insert_rowid();" }

# from the form board, TAB opens the day tab on its week mode, the plan,
# and then the weeks tab on its zones mode; directives open the weeks tab's
# load mode and then the plan again
$id = Steer '0'
Seen 'bus 0' '0' 'form-board' $id
Press @(0x09)
Seen 'TAB' '4' 'plan' ''
Press @(0x09)
Seen 'TAB' '6' 'zones' ''
$id = Steer '7'
Seen 'bus 7' '7' 'ramp' $id
$id = Steer '4'
Seen 'bus 4' '4' 'plan' $id

Press @(0x1B)
$gone = Until { $script:win.HasExited } 30
Row 'ESC' 'the window gone and its focus row with it' $(if ($gone -and (Q 'SELECT count(*) FROM viz_focus') -eq '0') { 'the window gone and its focus row with it' } elseif ($gone) { 'the window gone, its focus row left' } else { 'the window still running' })

# ── the window alone, in a folder nobody may write ─────────────────────
$script:win = $null
$home2 = New-Home 'home-locked'
$locked = Join-Path $work 'locked'
New-Item -ItemType Directory -Force -Path $locked | Out-Null
& icacls $locked /deny '*S-1-1-0:(OI)(CI)(W)' | Out-Null
$probe = Join-Path $locked 'probe.txt'
try { [IO.File]::WriteAllText($probe, 'x'); Fail "viz-keys-windows: $locked took a write, so it cannot stand for an unwritable folder" } catch [UnauthorizedAccessException] {}
$dir2 = Join-Path $home2 '.stride'
Open-Window $home2 { Start-Process -FilePath $vizExe -ArgumentList @(('"' + $dir2 + '"'), ('"' + $home2 + '"')) -WorkingDirectory $locked -NoNewWindow | Out-Null }
Press @(0x53)
Start-Sleep -Seconds 4
Row 'S locked' 'the window running, nothing written' $(if (-not $script:win.HasExited -and -not (Test-Path -LiteralPath (Join-Path $locked 'captures\power.png'))) { 'the window running, nothing written' } else { "$(Ended)" })
Press @(0x56)
Start-Sleep -Seconds 6
Press @(0x56)
Start-Sleep -Seconds 6
Row 'V locked' 'the window running, nothing written' $(if (-not $script:win.HasExited -and -not (Test-Path -LiteralPath (Join-Path $locked 'captures\power.webm'))) { 'the window running, nothing written' } else { "$(Ended)" })
Press @(0x1B)
$gone = Until { $script:win.HasExited } 30
Row 'ESC locked' 'the window gone' $(if ($gone) { 'the window gone' } else { 'the window still running' })

Show-Table
Write-Output 'viz-keys-windows: every key did what it names'
exit 0
