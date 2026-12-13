param([string]$Viz, [string]$Stride)
$ErrorActionPreference = 'Stop'
function Fail([string]$Why) { Write-Output "::error::$Why"; exit 1 }
$Viz = (Resolve-Path -LiteralPath $Viz).Path
$Stride = (Resolve-Path -LiteralPath $Stride).Path
$work = Join-Path ([IO.Path]::GetTempPath()) ('viz-keys-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $work | Out-Null

$zip = Join-Path $work 'sqlite.zip'
Invoke-WebRequest -UseBasicParsing -Uri 'https://www.sqlite.org/2024/sqlite-tools-win-x64-3470200.zip' -OutFile $zip
Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $work 'sqlite')
$sqlite = (Get-ChildItem -LiteralPath (Join-Path $work 'sqlite') -Recurse -Filter 'sqlite3.exe' | Select-Object -First 1).FullName

# software OpenGL beside a copy of the window, so it can draw on a runner
$mesa7z = Join-Path $work 'mesa.7z'
Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/pal1000/mesa-dist-win/releases/download/26.3.0/mesa3d-26.3.0-release-msvc.7z' -OutFile $mesa7z
& 'C:\Program Files\7-Zip\7z.exe' x $mesa7z ('-o' + (Join-Path $work 'mesa')) -y | Out-Null
$appdir = Join-Path $work 'app'
New-Item -ItemType Directory -Force -Path $appdir | Out-Null
Copy-Item -LiteralPath $Viz -Destination (Join-Path $appdir 'stride-viz.exe')
Get-ChildItem -LiteralPath (Join-Path $work 'mesa\x64') -Filter '*.dll' | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $appdir }
Write-Output "mesa dlls: $((Get-ChildItem -LiteralPath $appdir -Filter '*.dll' | ForEach-Object Name) -join ', ')"
$VizShown = Join-Path $appdir 'stride-viz.exe'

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
  public static uint Key(ushort vk, bool up) {
    INPUT i = new INPUT(); i.type = 1;
    i.u.ki.wVk = vk; i.u.ki.wScan = (ushort)MapVirtualKey(vk, 0);
    uint f = up ? 2u : 0u;
    if (vk == 0x25 || vk == 0x26 || vk == 0x27 || vk == 0x28) f |= 1u;
    i.u.ki.dwFlags = f;
    return SendInput(1, new INPUT[] { i }, Marshal.SizeOf(typeof(INPUT)));
  }
  public static bool Front(IntPtr h) {
    keybd_event(0x12, 0, 0, UIntPtr.Zero); keybd_event(0x12, 0, 2, UIntPtr.Zero);
    ShowWindow(h, 9);
    SetForegroundWindow(h);
    return GetForegroundWindow() == h;
  }
}
'@

$results = New-Object System.Collections.Generic.List[string]
function Note([string]$s) { Write-Output $s; $results.Add($s) }

function Invoke-Case([string]$Name, [bool]$Shown, [string]$HostKeys, [object[]]$Real) {
  Write-Output "=== $Name"
  $home_ = Join-Path $work "$Name-home"
  New-Item -ItemType Directory -Force -Path $home_ | Out-Null
  $bin = Join-Path $work "$Name-bin"
  New-Item -ItemType Directory -Force -Path $bin | Out-Null
  Copy-Item -LiteralPath $Stride -Destination (Join-Path $bin 'stride.exe')
  $saved = @{ USERPROFILE = $env:USERPROFILE; HOME = $env:HOME; PATH = $env:PATH }
  $dir = Join-Path $home_ '.stride'
  $db = Join-Path $dir 'db.sqlite'
  try {
    $env:USERPROFILE = $home_
    Remove-Item Env:HOME -ErrorAction SilentlyContinue
    $env:PATH = "$bin;$env:PATH"
    & (Join-Path $bin 'stride.exe') init --json | Out-Null
    & $sqlite $db "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance, trainer) VALUES (9201, 'a ride', 'Ride', date('now', 'localtime', '-6 day') || 'T07:00:00Z', 2400, 20000, 0), (9202, 'a ride', 'Ride', date('now', 'localtime', '-4 day') || 'T07:00:00Z', 2400, 20000, 0); INSERT INTO activity_metrics (activity_id, tss, metrics_rev, best_300s_w, best_20min_w) VALUES (9201, 40, 1, 260, 230), (9202, 40, 1, 265, 232);"
    & $sqlite $db "CREATE TABLE IF NOT EXISTS viz_directives (id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT NOT NULL DEFAULT (datetime('now')), view INTEGER, range INTEGER, cursor_day TEXT, trace_day TEXT, ghost_day TEXT, trace_id INTEGER, ghost_id INTEGER, capture TEXT, consumed INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'pending', error TEXT, result TEXT, applied_at TEXT); INSERT INTO viz_directives (view) VALUES (1);"
    $log = Join-Path $work "$Name-window.log"
    $exe = if ($Shown) { $VizShown } else { $Viz }
    $args_ = @()
    if (-not $Shown) { $args_ += @('--host-headless', '--host-headless-frames=1000000') }
    if ($HostKeys -ne '') { $args_ += "--host-keys=$HostKeys" }
    $args_ += @(('"' + $dir + '"'), ('"' + $home_ + '"'))
    $win = Start-Process -FilePath $exe -ArgumentList $args_ -WorkingDirectory $home_ -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru
  } finally {
    foreach ($k in $saved.Keys) { if ($null -eq $saved[$k]) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue } else { Set-Item "Env:$k" $saved[$k] } }
  }
  $deadline = (Get-Date).AddSeconds(60)
  $focus = ''
  while ((Get-Date) -lt $deadline -and -not $win.HasExited) {
    $focus = (& $sqlite -cmd '.timeout 3000' $db "SELECT view FROM viz_focus" 2>$null)
    if ("$focus" -eq '1') { break }
    Start-Sleep -Milliseconds 500
  }
  Write-Output "focus view before keys: '$focus' exited=$($win.HasExited)"
  if ($Real) {
    Start-Sleep -Seconds 2
    $win.Refresh()
    $h = $win.MainWindowHandle
    Write-Output "window handle $h front=$([KeySend]::Front($h))"
    foreach ($k in $Real) {
      $vks = @($k.vk)
      foreach ($v in $vks) { [KeySend]::Key([uint16]$v, $false) | Out-Null }
      Start-Sleep -Milliseconds 400
      [array]::Reverse($vks)
      foreach ($v in $vks) { [KeySend]::Key([uint16]$v, $true) | Out-Null }
      Start-Sleep -Milliseconds ($k.wait)
      if ($win.HasExited) { Note "${Name}: after real key $($k.name) the window EXITED with $($win.ExitCode)"; break }
      $row = (& $sqlite -cmd '.timeout 3000' $db "SELECT view || '|' || range || '|' || COALESCE(sport,'') || '|' || COALESCE(curve_family,'') || '|' || COALESCE(pane,'') FROM viz_focus" 2>$null)
      $caps = if (Test-Path (Join-Path $home_ 'captures')) { (Get-ChildItem -LiteralPath (Join-Path $home_ 'captures') | ForEach-Object { "$($_.Name)=$($_.Length)" }) -join ',' } else { 'none' }
      Note "${Name}: key $($k.name) -> focus '$row' captures '$caps' front=$([KeySend]::GetForegroundWindow() -eq $h)"
    }
  } else {
    $deadline = (Get-Date).AddSeconds(45)
    while ((Get-Date) -lt $deadline -and -not $win.HasExited) { Start-Sleep -Milliseconds 500 }
  }
  $caps = if (Test-Path (Join-Path $home_ 'captures')) { (Get-ChildItem -LiteralPath (Join-Path $home_ 'captures') | ForEach-Object { "$($_.Name)=$($_.Length)" }) -join ',' } else { 'none' }
  if ($win.HasExited) { Note "${Name}: EXITED code=$($win.ExitCode) captures '$caps'" } else { Note "${Name}: alive captures '$caps'"; Stop-Process -Id $win.Id -Force }
  Write-Output '--- stdout'; Get-Content -LiteralPath $log -ErrorAction SilentlyContinue | Select-Object -Last 30
  Write-Output '--- stderr'; Get-Content -LiteralPath "$log.err" -ErrorAction SilentlyContinue | Select-Object -Last 30
  Write-Output '--- focus'; & $sqlite -cmd '.timeout 3000' $db "SELECT * FROM viz_focus" 2>&1
  foreach ($t in @(& $sqlite $db "SELECT name FROM sqlite_master WHERE name LIKE 'viz_%error%'")) { Write-Output "--- $t"; & $sqlite $db "SELECT * FROM $t" }
  Write-Output '--- home'; Get-ChildItem -LiteralPath $home_ -Force | ForEach-Object Name
}

# raylib's codes: S 83, V 86
Invoke-Case 'headless-S' $false '300:83~' $null
Invoke-Case 'headless-V' $false '300:86~,900:86~' $null
Invoke-Case 'shown-hostkeys-S' $true '120:83~' $null
Invoke-Case 'shown-hostkeys-V' $true '120:86~,400:86~' $null
$keys = @(
  @{ name = 'TAB'; vk = @(0x09); wait = 1500 },
  @{ name = '1'; vk = @(0x31); wait = 1500 },
  @{ name = '2'; vk = @(0x32); wait = 1500 },
  @{ name = '3'; vk = @(0x33); wait = 1500 },
  @{ name = '['; vk = @(0xDB); wait = 1500 },
  @{ name = ']'; vk = @(0xDD); wait = 1500 },
  @{ name = 'Left'; vk = @(0x25); wait = 1500 },
  @{ name = 'Right'; vk = @(0x27); wait = 1500 },
  @{ name = 'Up'; vk = @(0x26); wait = 1500 },
  @{ name = 'Down'; vk = @(0x28); wait = 1500 },
  @{ name = 'R'; vk = @(0x52); wait = 3000 },
  @{ name = 'G'; vk = @(0x47); wait = 1500 },
  @{ name = 'X'; vk = @(0x58); wait = 1500 },
  @{ name = 'B'; vk = @(0x42); wait = 1500 },
  @{ name = 'H'; vk = @(0x48); wait = 1500 },
  @{ name = 'Ctrl+='; vk = @(0x11, 0xBB); wait = 1500 },
  @{ name = 'Ctrl+-'; vk = @(0x11, 0xBD); wait = 1500 },
  @{ name = 'S'; vk = @(0x53); wait = 4000 },
  @{ name = 'V'; vk = @(0x56); wait = 4000 },
  @{ name = 'V2'; vk = @(0x56); wait = 6000 },
  @{ name = 'Ctrl+`'; vk = @(0x11, 0xC0); wait = 2000 },
  @{ name = 'ESC'; vk = @(0x1B); wait = 3000 }
)
Invoke-Case 'shown-real' $true '' $keys
Write-Output '=== summary'
$results | ForEach-Object { Write-Output $_ }
exit 0
