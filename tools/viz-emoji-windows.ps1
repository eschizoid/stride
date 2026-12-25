# Runs the packaged window on Windows with the coach panel open on a
# stand-in agent, an npm `codex`, that prints a status line of emoji, two
# emoji and two CJK characters side by side, a hand and its tone, a flag,
# a family and ❤️, each with plain text after it, through ConPTY, as an
# agent's output reaches the helper there, and checks:
#
# - the cells the packaged helper serves for those lines, read over the
#   window's own protocol (term/src/protocol.zig), are the cells the other
#   systems give them (`$expected` below), so ConPTY neither drops, splits
#   nor moves them, and fails naming the row that differs;
# - the window's own captures of the panel, drawn through Mesa's software
#   OpenGL on a desktop large enough for the window's own size, at its
#   default text size (150%) and at 100%, are written to <out dir> for a
#   look; nothing reads their pixels.
#
#   viz-emoji-windows.ps1 <stride-app folder> <out dir>
#
# Nothing reaches the network but the downloads of sqlite3 and of Mesa and
# npm's install of the stand-in from a local folder.
param([string]$Package, [string]$Out)
$ErrorActionPreference = 'Stop'
function Fail([string]$Why) { Write-Output "::error::$Why"; exit 1 }
foreach ($f in 'stride-viz.exe', 'bin\stride.exe', 'bin\stride-term.exe', 'img\emoji.png') { if (-not (Test-Path -LiteralPath (Join-Path $Package $f))) { Fail "viz-emoji-windows: $Package holds no $f" } }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Out = (Resolve-Path -LiteralPath $Out).Path

# a desktop large enough for the window's own size, so its default text
# size is drawn at 150% and not capped by the screen; the one it had comes
# back at the end, for the steps after this one
Add-Type -AssemblyName System.Windows.Forms
$desk = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$resize = [bool](Get-Command Set-DisplayResolution -ErrorAction SilentlyContinue)
if ($resize) { Set-DisplayResolution -Width 1920 -Height 1080 -Force }
Write-Output "viz-emoji-windows: the desktop is $([System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Width)x$([System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Height)"

$work = Join-Path ([IO.Path]::GetTempPath()) ('viz-emoji-windows-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $work | Out-Null

$zip = Join-Path $work 'sqlite.zip'
Invoke-WebRequest -UseBasicParsing -Uri 'https://www.sqlite.org/2024/sqlite-tools-win-x64-3470200.zip' -OutFile $zip
Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $work 'sqlite')
$sqlite = (Get-ChildItem -LiteralPath (Join-Path $work 'sqlite') -Recurse -Filter 'sqlite3.exe' | Select-Object -First 1).FullName

$app = Join-Path $work 'stride-app'
Copy-Item -LiteralPath (Resolve-Path -LiteralPath $Package).Path -Destination $app -Recurse
$mesa = Join-Path $work 'mesa.7z'
Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/pal1000/mesa-dist-win/releases/download/26.3.0/mesa3d-26.3.0-release-msvc.7z' -OutFile $mesa
& 'C:\Program Files\7-Zip\7z.exe' x $mesa ('-o' + (Join-Path $work 'mesa')) -y | Out-Null
if ($LASTEXITCODE -ne 0) { Fail 'viz-emoji-windows: Mesa did not unpack' }
Get-ChildItem -LiteralPath (Join-Path $work 'mesa\x64') -Filter '*.dll' | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $app }

# the stand-in agent: an npm `codex` that prints the lines and waits
$pkg = Join-Path $work 'stand-in'
New-Item -ItemType Directory -Force -Path $pkg | Out-Null
[IO.File]::WriteAllText((Join-Path $pkg 'package.json'), '{"name":"stride-codex-emoji","version":"1.0.0","bin":{"codex":"cli.js"}}')
[IO.File]::WriteAllText((Join-Path $pkg 'cli.js'), @'
#!/usr/bin/env node
const lines = [
  'status \u{1F4C1} a \u{1F9E0} b \u{26A1} c \u{1F522} d \u{1F4CA} e \u{1F4B0} f|',
  'fire \u{1F525}\u{1F525}x cjk \u{4E2D}\u{6587}x|',
  'tone \u{1F44D}\u{1F3FD}x flag \u{1F1FA}\u{1F1F8}x|',
  'family \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}x heart \u{2764}\u{FE0F}x|',
  'plain text|',
];
process.stdout.write(lines.join('\r\n') + '\r\n');
setInterval(() => {}, 1000);
'@, (New-Object System.Text.UTF8Encoding $false))
$npmdir = Join-Path $work 'npm'
& npm install --global --prefix $npmdir $pkg --no-audit --no-fund | Out-Null
if ($LASTEXITCODE -ne 0) { Fail 'viz-emoji-windows: npm could not install the stand-in' }
$node = Split-Path -Parent (Get-Command -Name node -CommandType Application | Select-Object -First 1).Source
$system = @("$env:SystemRoot\System32", "$env:SystemRoot", "$env:SystemRoot\System32\WindowsPowerShell\v1.0")

# The live screen the helper the session file names serves: the window's
# hello, the helper's answer checked against the token, the token, one want
# for the live rows, and the grid it answers with.
function Read-Grid([string]$Session) {
  $f = (Get-Content -Raw -LiteralPath $Session).Trim().Split(' ')
  $proto = [uint16]$f[1]; $port = [int]$f[2]; $token = $f[4]
  # every frame and the answer expected are made before connecting: the
  # helper gives a connection two seconds for its hello and its token
  function Frame([byte]$Kind, [byte[]]$Payload) { [byte[]]([BitConverter]::GetBytes([uint32]($Payload.Length + 1)) + @($Kind) + $Payload) }
  $nonce = -join ((1..32) | ForEach-Object { '0123456789abcdef'[(Get-Random -Maximum 16)] })
  $mac = New-Object System.Security.Cryptography.HMACSHA256 (, [Text.Encoding]::ASCII.GetBytes($token))
  $want = -join ($mac.ComputeHash([Text.Encoding]::ASCII.GetBytes($nonce)) | ForEach-Object { $_.ToString('x2') })
  $hello = Frame 1 ([byte[]]([BitConverter]::GetBytes($proto) + [Text.Encoding]::ASCII.GetBytes($nonce)))
  $show = Frame 2 ([Text.Encoding]::ASCII.GetBytes($token))
  $live = Frame 3 ([byte[]]([BitConverter]::GetBytes([uint32]0) + [BitConverter]::GetBytes([uint32]::MaxValue)))
  $c = New-Object System.Net.Sockets.TcpClient('127.0.0.1', $port)
  $s = $c.GetStream()
  $s.ReadTimeout = 10000
  function ReadN([int]$N) {
    $b = New-Object byte[] $N; $got = 0
    while ($got -lt $N) { $r = $s.Read($b, $got, $N - $got); if ($r -le 0) { throw 'the helper closed the connection' }; $got += $r }
    , $b
  }
  function ReadFrame { $h = ReadN 5; $len = [BitConverter]::ToUInt32($h, 0) - 1; @{ kind = $h[4]; body = (ReadN $len) } }
  $s.Write($hello, 0, $hello.Length)
  $a = ReadFrame
  if ($a.kind -ne 64) { throw "the helper answered the hello with kind $($a.kind)" }
  if ([Text.Encoding]::ASCII.GetString($a.body, 2, 64) -ne $want) { throw 'the helper did not answer the challenge with the token' }
  $s.Write($show, 0, $show.Length)
  $s.Write($live, 0, $live.Length)
  $g = ReadFrame
  $c.Close()
  if ($g.kind -ne 66) { throw "the helper answered the want with kind $($g.kind)" }
  , $g.body
}

# where a grid's cells start, past its header (term/src/protocol.zig)
$headerLen = @([regex]::Matches([IO.File]::ReadAllText((Join-Path $PSScriptRoot '../term/src/protocol.zig')), '(?m)^pub const header_len = (\d+);\s*$') | ForEach-Object { [int]$_.Groups[1].Value })
if ($headerLen.Count -ne 1) { Fail 'viz-emoji-windows: term/src/protocol.zig defines no single header_len' }
$headerLen = $headerLen[0]

# a row's cells as `codepoint/flags`, up to its last cell that holds one
function Row-Cells([byte[]]$Grid, [int]$Y) {
  $cols = [BitConverter]::ToUInt16($Grid, 0)
  $cells = for ($x = 0; $x -lt $cols; $x++) {
    $o = $headerLen + ($Y * $cols + $x) * 13
    @{ cp = [BitConverter]::ToUInt32($Grid, $o); flags = $Grid[$o + 12] }
  }
  $last = -1
  for ($x = 0; $x -lt $cols; $x++) { if ($cells[$x].cp -ne 0) { $last = $x } }
  ($cells[0..[Math]::Max(0, $last)] | ForEach-Object { '{0:x}/{1}' -f $_.cp, $_.flags }) -join ' '
}

# The stand-in's lines as the helper holds them, `codepoint/flags` a cell
# (protocol.zig's Flag: 8 wide, 16 spacer, 128 U+FE0F): every wide
# character a pair of cells, each of a sequence's characters its own,
# ❤️ one cell flagged, and every letter after them in its column.
$expected = @(
  '73/0 74/0 61/0 74/0 75/0 73/0 20/0 1f4c1/8 0/16 20/0 61/0 20/0 1f9e0/8 0/16 20/0 62/0 20/0 26a1/8 0/16 20/0 63/0 20/0 1f522/8 0/16 20/0 64/0 20/0 1f4ca/8 0/16 20/0 65/0 20/0 1f4b0/8 0/16 20/0 66/0 7c/0',
  '66/0 69/0 72/0 65/0 20/0 1f525/8 0/16 1f525/8 0/16 78/0 20/0 63/0 6a/0 6b/0 20/0 4e2d/8 0/16 6587/8 0/16 78/0 7c/0',
  '74/0 6f/0 6e/0 65/0 20/0 1f44d/8 0/16 1f3fd/8 0/16 78/0 20/0 66/0 6c/0 61/0 67/0 20/0 1f1fa/8 0/16 1f1f8/8 0/16 78/0 7c/0',
  '66/0 61/0 6d/0 69/0 6c/0 79/0 20/0 1f468/8 0/16 1f469/8 0/16 1f467/8 0/16 78/0 20/0 68/0 65/0 61/0 72/0 74/0 20/0 2764/128 78/0 7c/0',
  '70/0 6c/0 61/0 69/0 6e/0 20/0 74/0 65/0 78/0 74/0 7c/0'
)

# one run: a fresh home with the panel kept open, the window started still
# and hidden with `$Keys` as its scripted keys, the grid dumped once the
# stand-in has printed, and the panel captured to <out dir>\<name>.png
function Invoke-Run([string]$Name, [string]$Keys) {
  $home_ = Join-Path $work "$Name-home"
  $dir = Join-Path $home_ '.stride'
  New-Item -ItemType Directory -Force -Path (Join-Path $dir 'img') | Out-Null
  Copy-Item -Path (Join-Path $app 'img\*') -Destination (Join-Path $dir 'img') -Recurse
  $saved = @{ USERPROFILE = $env:USERPROFILE; HOME = $env:HOME; PATH = $env:PATH; STRIDE_VIZ_STILL = $env:STRIDE_VIZ_STILL }
  try {
    $env:USERPROFILE = $home_
    Remove-Item Env:HOME -ErrorAction SilentlyContinue
    $env:PATH = (@((Join-Path $app 'bin'), $npmdir, $node) + $system) -join ';'
    $env:STRIDE_VIZ_STILL = '1'
    & (Join-Path $app 'bin\stride.exe') init --json | Out-Null
    & (Join-Path $app 'bin\stride.exe') config set coach_panel on --json | Out-Null
    & (Join-Path $app 'bin\stride.exe') config set coach_agent codex --json | Out-Null
    & $sqlite (Join-Path $dir 'db.sqlite') "CREATE TABLE IF NOT EXISTS viz_state (key TEXT PRIMARY KEY, value TEXT NOT NULL); INSERT OR REPLACE INTO viz_state (key, value) VALUES ('coach_open', '1'), ('coach_split', '0.5');"
    $args_ = @('--host-hidden')
    if ($Keys) { $args_ += "--host-keys=$Keys" }
    $args_ += @(('"' + $dir + '"'), ('"' + $home_ + '"'))
    $log = Join-Path $work "$Name-window.log"
    $win = Start-Process -FilePath (Join-Path $app 'stride-viz.exe') -ArgumentList $args_ -WorkingDirectory $home_ -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru
  } finally {
    foreach ($k in $saved.Keys) { if ($null -eq $saved[$k]) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue } else { Set-Item "Env:$k" $saved[$k] } }
  }
  $session = Join-Path $dir 'term-session'
  $deadline = (Get-Date).AddSeconds(90)
  while (-not (Test-Path -LiteralPath $session) -and (Get-Date) -lt $deadline -and -not $win.HasExited) { Start-Sleep -Milliseconds 500 }
  if (-not (Test-Path -LiteralPath $session)) {
    Get-Content -LiteralPath $log, "$log.err" -ErrorAction SilentlyContinue | Select-Object -Last 40 | Write-Output
    Fail "${Name}: no helper started"
  }
  Start-Sleep -Seconds 6
  $grid = Read-Grid $session
  $rows = [BitConverter]::ToUInt16($grid, 2)
  for ($y = 0; $y -lt [Math]::Min(8, $rows); $y++) { Write-Output "$Name row ${y}: $(Row-Cells $grid $y)" }
  for ($y = 0; $y -lt $expected.Count; $y++) {
    if ((Row-Cells $grid $y) -ne $expected[$y]) { Fail "${Name}: row $y holds $(Row-Cells $grid $y), not $($expected[$y])" }
  }
  $id = & $sqlite -cmd '.timeout 5000' (Join-Path $dir 'db.sqlite') "INSERT INTO viz_directives (view, capture) VALUES (13, 'png'); SELECT last_insert_rowid();"
  $answer = ''
  $deadline = (Get-Date).AddSeconds(60)
  while (-not $answer -and (Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 500
    $answer = & $sqlite -cmd '.timeout 5000' (Join-Path $dir 'db.sqlite') "SELECT status || '|' || COALESCE(result, '') FROM viz_directives WHERE id = $id AND status <> 'pending'"
  }
  $file = ($answer -split '\|', 2)[1]
  if (-not $file -or -not (Test-Path -LiteralPath $file)) { Fail "${Name}: the capture closed as '$answer'" }
  Copy-Item -LiteralPath $file -Destination (Join-Path $Out "$Name.png")
  Add-Type -AssemblyName System.Drawing
  $img = [System.Drawing.Image]::FromFile((Join-Path $Out "$Name.png"))
  Write-Output "${Name}: the capture is $($img.Width)x$($img.Height)"
  $img.Dispose()
  Copy-Item -LiteralPath $log -Destination (Join-Path $Out "$Name-window.log") -ErrorAction SilentlyContinue
  Stop-Process -Id $win.Id -Force
  Start-Sleep -Seconds 6
  Write-Output "viz-emoji-windows: captured $Name"
}

Invoke-Run 'text-150' ''
Invoke-Run 'text-100' '60:341+45,90:341+45'
if ($resize) { Set-DisplayResolution -Width $desk.Width -Height $desk.Height -Force }
exit 0
