# Proves install.ps1, the one-line installer for Windows. The installs run in
# fake profiles (LOCALAPPDATA, APPDATA and USERPROFILE point into a scratch
# folder); the user's PATH lives in the registry, which no fake profile
# covers, so it is saved first and restored when the check ends.
#
#   install-check.ps1 static                         any OS with PowerShell 7
#   install-check.ps1 release <older tag> [<shell>]  Windows, the GitHub releases
#   install-check.ps1 local <folder> [<shell>]       Windows, packages built from this checkout
#   install-check.ps1 upgrade <folder> -Older <tag> -Case <case> [-Shell <shell>]
#                                                    Windows, those packages over an older release
#
# <shell> is the PowerShell that runs install.ps1 and every new shell the
# checks open: powershell (Windows PowerShell, the default, which every
# Windows has) or pwsh.
#
# `static` checks that install.ps1 is ASCII and is one `& { ... }` statement
# whose block defines functions and ends by calling Install-Stride, and that
# it and install.sh ask the app question in the same words and name
# `stride setup` as the next step; then parses the file cut off after every
# byte and checks that each cut parses to no statement or fails to parse, so
# a cut-off download runs nothing. It then runs the installer's functions on
# local files: a download that fails its checksum or is not listed is
# refused, an installed tree is replaced in place and loses the files the new
# one lacks, and only the files the installer moved aside are cleared. On
# Windows, a tree stopped partway by a file held open without sharing
# deletion is put back whole.
#
# `release` runs install.ps1 cut off at every line, as `irm | iex` would run
# a cut-off download, and checks that no cut writes an install or changes the
# user's PATH, while the whole file in the same profile installs; installs
# the latest release with STRIDE_INSTALL_APP unset and no console, and checks
# that it ends by naming `stride setup`, that stride.exe lands in
# %LOCALAPPDATA%\Programs\stride\bin, that the user's PATH names that folder
# once, that a new shell reading its PATH from the registry runs it, and
# that no app arrives; checks that a folder named
# stride.exe stops the install untouched; then installs the older tag with
# the app into STRIDE_INSTALL_DIR, checks that an app failing its checksum
# leaves the older command and app in place, holds the command and the
# window open, installs the latest over them, and checks that both are
# replaced, that the install closed the two programs and named them, that
# nothing is left moved aside, that the athlete's directory is kept, and
# that no installed file carries the Mark of the Web.
#
# `local` takes a folder holding this checkout's stride-cli-windows-x86_64.exe
# and stride-app-windows-x86_64.zip, writes its SHA256SUMS.txt, installs the
# latest release with the app and then the folder over it through
# STRIDE_DOWNLOAD_BASE, twice, and checks that stride.exe and the app's own
# bin\stride.exe are the folder's command byte for byte, that the app's
# stride-term answers the window's protocol, that the app carries this
# checkout's stride plugin under the command's version, that the Start-menu
# shortcut is written and kept, that the user's PATH names each folder once,
# that a new shell runs the folder's command, that the athlete's directory
# survives each update, and that no installed file carries the Mark of the
# Web.
#
# `upgrade` takes the same folder, installs the older release <tag> with the
# app in a fake profile, then the folder's packages over it through
# STRIDE_DOWNLOAD_BASE, in one of four cases. Each case runs every one of
# its checks and fails at the end naming each that did not hold.
#
#   running    while the older release's window runs headless with its
#              coach panel open, so its stride-term runs too, and a stride
#              command waits on its input: the install closes the three,
#              names them, and leaves the new release whole with nothing
#              moved aside. Before that, an app file held open without
#              sharing deletion stops the install, which names the file and
#              leaves the command and every app file the older release's.
#              After it, an install run from inside a program in the app
#              folder finishes, leaves that program running and says so.
#   elevated   the older release installed, and a stride command started,
#              as administrator, then the folder's packages installed over
#              them without administrator rights: the install succeeds,
#              names the command it could not close and what to do, the
#              new command writes to the database the administrator made,
#              and the next install clears what that command held. The
#              install run as administrator says it need not be.
#   system32   both installs without administrator rights from a terminal
#              started in C:\Windows\System32, a folder that user cannot
#              write; a new terminal started there runs the new command.
#   app-again  the folder's app package unpacked over the installed app and
#              its install.cmd run twice without administrator rights, from
#              the app's folder and from System32: each run succeeds, keeps
#              the Start-menu shortcut on the app and its bin on the PATH
#              once.
#
# The runner is an administrator. A program "without administrator rights"
# runs on the token Windows gives a standard user's program, as
# `runas /trustlevel:0x20000` makes it: the administrators group deny-only
# and medium integrity, so it can neither write System32 nor close a
# program the administrator started. Its fake profile carries the access a
# real profile has: the user, SYSTEM and Administrators, nothing inherited.
#
# The latest release is the newest one with every asset this check
# downloads attached, and Resolve-Latest says when that is not GitHub's
# latest release.
#
# Run from the repository root. `release` and `local` read the releases
# from GitHub, and release runs from its API with GH_TOKEN when it is set,
# so both need the network; `upgrade` downloads the older release and the
# sqlite3 tools.
param(
  [Parameter(Mandatory = $true, Position = 0)][string]$Mode,
  [Parameter(Position = 1)][string]$Arg,
  [Parameter(Position = 2)][ValidateSet('powershell', 'pwsh')][string]$Shell = 'powershell',
  [string]$Older,
  [ValidateSet('running', 'elevated', 'system32', 'app-again')][string]$Case
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

if (-not (Test-Path -LiteralPath 'install.ps1')) { Write-Host 'install-check: run from the repository root'; exit 2 }
$here = (Get-Location).Path
$installer = Join-Path $here 'install.ps1'
# under the runner's own temporary folder when there is one: the system temp
# folder is often named by its 8.3 short form, which the paths a shell
# reports in their long form would not match
$tmpRoot = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$scratch = Join-Path $tmpRoot ('install-check-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null

function Fail([string]$Message) { throw "install-check: $Message" }

# ---- static -------------------------------------------------------------

# the statements a text holds at its top level, or $null when it does not parse
function Get-TopStatements([string]$Text) {
  $tokens = $null; $errors = $null
  $ast = [Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors)
  if ($errors.Count -gt 0) { return $null }
  , @($ast.EndBlock.Statements)
}

function Test-Static {
  $text = [IO.File]::ReadAllText($installer)
  if ($text -match '[^\x00-\x7F]') { Fail 'install.ps1 holds a non-ASCII character, which Windows PowerShell reads from a file without a byte-order mark as another code page' }
  $whole = Get-TopStatements $text
  if ($null -eq $whole) { Fail 'install.ps1 does not parse' }

  # the two one-line installers ask the app question in the same words, Enter
  # answering yes, and end by naming `stride setup`
  $sh = [IO.File]::ReadAllText((Join-Path $here 'install.sh'))
  foreach ($pair in @(@('install.ps1', $text), @('install.sh', $sh))) {
    if ($pair[1] -notmatch 'Also install the desktop app into \S+\? \[Y/n\]') { Fail "$($pair[0]) does not ask 'Also install the desktop app into ...? [Y/n]'" }
    if (-not $pair[1].Contains('next: run ')) { Fail "$($pair[0]) names no next step" }
  }
  if (-not $text.Contains("Write-Host 'next: run ``stride setup`` ")) { Fail 'install.ps1 does not end by naming stride setup' }
  Write-Host 'install-check: both one-line installers ask the app question alike and name stride setup next'

  # every cut short of the file's last statement-ending character parses
  # to no statement or fails to parse, and either way runs nothing
  $end = $text.TrimEnd().Length
  $n = 0
  for ($i = 1; $i -lt $end; $i++) {
    $st = Get-TopStatements $text.Substring(0, $i)
    if ($null -eq $st) { continue }
    if ($st.Count -gt 0) { Fail "install.ps1 cut after $i bytes runs '$($st[0].Extent.Text)'" }
    $n++
  }
  Write-Host "install-check: install.ps1 cut after each of its first $($end - 1) bytes runs nothing ($n of the cuts parse, to no statement)"

  # which holds because the whole file is one statement, `& { ... }`, run in
  # a scope of its own, whose block defines functions and ends by calling
  # Install-Stride
  $block = $null
  if ($whole.Count -eq 1 -and $whole[0] -is [Management.Automation.Language.PipelineAst] -and $whole[0].PipelineElements.Count -eq 1) {
    $c = $whole[0].PipelineElements[0]
    if ($c -is [Management.Automation.Language.CommandAst] -and $c.InvocationOperator -eq 'Ampersand' -and $c.CommandElements.Count -eq 1 -and
      $c.CommandElements[0] -is [Management.Automation.Language.ScriptBlockExpressionAst]) { $block = $c.CommandElements[0].ScriptBlock }
  }
  if ($null -eq $block) { Fail 'install.ps1 is not one `& { ... }` statement' }
  $body = @($block.EndBlock.Statements)
  $last = $body[$body.Count - 1]
  if ($last.Extent.Text -ne 'Install-Stride') { Fail "the block's last statement is '$($last.Extent.Text)', not the call Install-Stride" }
  foreach ($s in $body[0..($body.Count - 2)]) {
    if ($s -isnot [Management.Automation.Language.FunctionDefinitionAst]) { Fail "the block runs '$($s.Extent.Text)' before its last statement" }
  }

  # the installer's functions, defined here without the call that runs them
  foreach ($s in $body[0..($body.Count - 2)]) { . ([scriptblock]::Create($s.Extent.Text)) }

  $d = Join-Path $scratch 'static'
  $src = Join-Path $d 'release'
  New-Item -ItemType Directory -Force -Path $src | Out-Null
  [IO.File]::WriteAllText((Join-Path $src 'good'), "good`n")
  [IO.File]::WriteAllText((Join-Path $src 'bad'), "bad`n")
  $goodSum = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $src 'good')).Hash.ToLowerInvariant()
  [IO.File]::WriteAllText((Join-Path $src 'SHA256SUMS.txt'), "$goodSum  good`n$('0' * 64) *bad`n")
  $base = [Uri]::new((Join-Path $src '')).AbsoluteUri.TrimEnd('/')
  $sums = Read-StrideSums (Join-Path $src 'SHA256SUMS.txt')
  if ($sums['good'] -ne $goodSum -or $sums['bad'] -ne ('0' * 64)) { Fail 'Read-StrideSums does not read both forms of a SHA256SUMS.txt line' }
  $dl = Join-Path $d 'dl'
  New-Item -ItemType Directory -Force -Path $dl | Out-Null
  $got = Get-StrideVerified $base $sums 'good' $dl
  if ([IO.File]::ReadAllText($got) -ne "good`n") { Fail 'Get-StrideVerified did not fetch a listed asset whose checksum matches' }
  foreach ($case in @(@('bad', 'failed its checksum'), @('absent', 'is not listed'))) {
    $msg = ''
    try { Get-StrideVerified $base $sums $case[0] $dl | Out-Null } catch { $msg = $_.Exception.Message }
    if ($msg -notlike "*$($case[1])*") { Fail "Get-StrideVerified took the asset '$($case[0])' (said '$msg')" }
  }

  # a tree installed over an older one: replaced file by file, the folder
  # kept, a file the new tree lacks gone, the old copies the journal moved
  # aside removed once it completes, and the sweep clearing only what the
  # installer moved aside
  $old = Join-Path $d 'app'
  New-Item -ItemType Directory -Force -Path (Join-Path $old 'bin') | Out-Null
  [IO.File]::WriteAllText(([IO.Path]::Combine($old, 'bin', 'stride.exe')), 'old')
  [IO.File]::WriteAllText((Join-Path $old 'gone.txt'), 'old')
  $new = Join-Path $d 'new'
  New-Item -ItemType Directory -Force -Path (Join-Path $new 'bin') | Out-Null
  [IO.File]::WriteAllText(([IO.Path]::Combine($new, 'bin', 'stride.exe')), 'new')
  [IO.File]::WriteAllText((Join-Path $new 'launch.bat'), 'new')
  $folder = (Get-Item -LiteralPath $old).CreationTimeUtc
  $journal = New-Object Collections.ArrayList
  Install-StrideTree $new $old $journal
  $held = @(Complete-StrideJournal $journal)
  if ($held.Count -ne 0) { Fail "Complete-StrideJournal kept old copies of $($held -join ', ') that nothing holds" }
  if ([IO.File]::ReadAllText(([IO.Path]::Combine($old, 'bin', 'stride.exe'))) -ne 'new') { Fail 'Install-StrideTree did not replace bin\stride.exe' }
  if ([IO.File]::ReadAllText((Join-Path $old 'launch.bat')) -ne 'new') { Fail 'Install-StrideTree did not add launch.bat' }
  if (Test-Path -LiteralPath (Join-Path $old 'gone.txt')) { Fail 'Install-StrideTree kept a file the new tree lacks' }
  if ((Get-Item -LiteralPath $old).CreationTimeUtc -ne $folder) { Fail 'Install-StrideTree replaced the folder itself' }
  $left = @(Get-ChildItem -LiteralPath $old -Recurse -File -Force | Where-Object { $_.Name -notin 'stride.exe', 'launch.bat' })
  if ($left.Count -ne 0) { Fail "Install-StrideTree left $($left.Name -join ', ') behind" }
  $shared = Join-Path $d 'shared'
  New-Item -ItemType Directory -Force -Path (Join-Path $shared 'sub') | Out-Null
  [IO.File]::WriteAllText((Join-Path $shared 'theirs.old'), 'x')
  [IO.File]::WriteAllText((Join-Path $shared 'stride.exe.0.stride-old'), 'x')
  [IO.File]::WriteAllText(([IO.Path]::Combine($shared, 'sub', 'a.0.stride-old')), 'x')
  Clear-StrideOld $shared
  if (Test-Path -LiteralPath (Join-Path $shared 'stride.exe.0.stride-old')) { Fail 'Clear-StrideOld kept a file the installer moved aside' }
  if (-not (Test-Path -LiteralPath ([IO.Path]::Combine($shared, 'sub', 'a.0.stride-old')))) { Fail 'Clear-StrideOld without -Recurse went beneath the folder' }
  if (-not (Test-Path -LiteralPath (Join-Path $shared 'theirs.old'))) { Fail 'Clear-StrideOld removed a file the installer never moved aside' }
  Clear-StrideOld $shared -Recurse
  if (Test-Path -LiteralPath ([IO.Path]::Combine($shared, 'sub', 'a.0.stride-old'))) { Fail 'Clear-StrideOld -Recurse kept a file beneath the folder' }

  if ($onWindows) {
    # a file held open without sharing deletion, which Windows refuses to
    # rename, stops a tree partway with an error naming it, and undoing the
    # journal leaves every file as it was, with nothing moved aside
    $before = Join-Path $d 'before'
    New-Item -ItemType Directory -Force -Path (Join-Path $before 'sub') | Out-Null
    $after = Join-Path $d 'after'
    New-Item -ItemType Directory -Force -Path (Join-Path $after 'sub') | Out-Null
    foreach ($n in 'a.txt', 'sub\b.txt', 'z.txt', 'gone.txt') { [IO.File]::WriteAllText((Join-Path $before $n), "old $n") }
    foreach ($n in 'a.txt', 'sub\b.txt', 'z.txt', 'added.txt') { [IO.File]::WriteAllText((Join-Path $after $n), "new $n") }
    $snap = { @(Get-ChildItem -LiteralPath $before -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($before.Length) + '=' + [IO.File]::ReadAllText($_.FullName) }) -join ';' }
    $was = & $snap
    $journal = New-Object Collections.ArrayList
    $lock = [IO.File]::Open((Join-Path $before 'z.txt'), 'Open', 'Read', 'Read')
    $msg = ''
    try {
      try { Install-StrideTree $after $before $journal } catch { $msg = $_.Exception.Message }
      if ($msg -notlike '*could not replace*z.txt*') { Fail "Install-StrideTree over a held file said '$msg', not that it could not replace z.txt" }
      if ($journal.Count -eq 0) { Fail 'Install-StrideTree replaced nothing before the held file, so undoing it proves nothing' }
      $lost = @(Undo-StrideJournal $journal)
    } finally { $lock.Close() }
    if ($lost.Count -ne 0) { Fail "Undo-StrideJournal could not restore $($lost -join ', ')" }
    $now = & $snap
    if ($now -ne $was) { Fail "undoing the journal left '$now', not '$was'" }
  }
  Write-Host 'install-check: a download failing its checksum or unlisted is refused, a tree is replaced in place, and one stopped by a held file is put back whole'
}

# ---- Windows ------------------------------------------------------------

# the user's PATH exactly as the registry stores it, and its kind, or $null
function Get-UserPathRaw {
  $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment')
  try {
    if ($null -eq $k -or $null -eq $k.GetValue('Path')) { return $null }
    @{ Value = [string]$k.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames); Kind = $k.GetValueKind('Path') }
  } finally { if ($k) { $k.Close() } }
}

function Set-UserPathRaw($Saved) {
  $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
  try {
    if ($null -eq $Saved) { $k.DeleteValue('Path', $false) } else { $k.SetValue('Path', $Saved.Value, $Saved.Kind) }
  } finally { $k.Close() }
}

# the user's PATH entries, expanded, without trailing backslashes
function Get-UserPathEntries {
  $raw = Get-UserPathRaw
  if ($null -eq $raw) { return @() }
  @($raw.Value -split ';' | Where-Object { $_ -ne '' } | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\') })
}

# a new fake profile: its folder, and the environment an install reads
function New-Profile([string]$Name) {
  $p = Join-Path $scratch $Name
  New-Item -ItemType Directory -Path $p | Out-Null
  @{
    Dir = $p
    Env = @{
      USERPROFILE = $p
      LOCALAPPDATA = (Join-Path $p 'AppData\Local')
      APPDATA = (Join-Path $p 'AppData\Roaming')
    }
  }
}

# runs a program with the given arguments and environment, stdin closed,
# for at most ten minutes; returns its exit code and everything it printed
function Invoke-Child([string]$File, [string]$Arguments, [hashtable]$Vars) {
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $File
  $psi.Arguments = $Arguments
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  foreach ($v in @($psi.EnvironmentVariables.Keys)) { if ($v -like 'STRIDE_*') { $psi.EnvironmentVariables.Remove($v) } }
  foreach ($v in $Vars.Keys) { $psi.EnvironmentVariables[$v] = [string]$Vars[$v] }
  $p = [Diagnostics.Process]::Start($psi)
  $p.StandardInput.Close()
  $out = $p.StandardOutput.ReadToEndAsync()
  $err = $p.StandardError.ReadToEndAsync()
  if (-not $p.WaitForExit(600000)) { $p.Kill(); Fail "$File $Arguments ran past ten minutes" }
  $p.WaitForExit()
  @{ Code = $p.ExitCode; Out = ($out.Result + $err.Result) }
}

# runs a PowerShell script text in a new shell
function Invoke-Script([string]$Script, [hashtable]$Vars) {
  $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Script))
  Invoke-Child $shell "-NoProfile -NonInteractive -EncodedCommand $enc" $Vars
}

# runs an installer file ($Path) in a profile the way `irm ... | iex` runs a
# download: its whole text handed to Invoke-Expression
function Invoke-Installer([string]$Path, $Profile, [hashtable]$Vars) {
  $all = @{}
  foreach ($k in $Profile.Env.Keys) { $all[$k] = $Profile.Env[$k] }
  foreach ($k in $Vars.Keys) { $all[$k] = $Vars[$k] }
  $all['STRIDE_CHECK_FILE'] = $Path
  Invoke-Script 'Invoke-Expression ([IO.File]::ReadAllText($env:STRIDE_CHECK_FILE))' $all
}

function Install-Ok($Profile, [hashtable]$Vars) {
  $r = Invoke-Installer $installer $Profile $Vars
  Write-Host $r.Out
  if ($r.Code -ne 0) { Fail "install.ps1 failed (exit $($r.Code))" }
}

# every file in a profile an install wrote, by its path under the profile:
# what lies under Programs\stride, the athlete's directory, and any shortcut
function Get-Installed($Profile) {
  $d = $Profile.Dir
  @(Get-ChildItem -LiteralPath $d -Recurse -Force -File -ErrorAction SilentlyContinue |
      ForEach-Object { $_.FullName.Substring($d.Length + 1) } |
      Where-Object { $_ -like 'AppData\Local\Programs\stride*' -or $_ -like '.stride*' -or $_ -like '*Stride.lnk' })
}

# the first stride a new shell runs, reading its PATH from the registry as a
# new terminal does, and what it says to --version
function Get-FreshStride {
  $r = Invoke-Script '$env:Path = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User"); $c = @(Get-Command stride -CommandType Application -ErrorAction Stop)[0]; $c.Source; & $c.Source --version' @{}
  if ($r.Code -ne 0) { Fail "a new shell cannot run stride: $($r.Out)" }
  $lines = @($r.Out -split "`r?`n" | Where-Object { $_ -ne '' })
  @{ Path = $lines[0]; Version = $lines[1] }
}

# a profile's special folder, resolved as a process in that profile does
function Get-ProfileFolder($Profile, [string]$Name) {
  $r = Invoke-Script "[Environment]::GetFolderPath('$Name')" $Profile.Env
  $r.Out.Trim()
}

# every file under the paths given that carries the Mark of the Web, the
# Zone.Identifier stream a browser download carries; the stream is planted on
# a scratch file first, so a listing that cannot see it fails instead of
# reading as clean
function Get-Marked([string[]]$Paths) {
  $probe = Join-Path $scratch 'motw-probe'
  [IO.File]::WriteAllText($probe, 'x')
  Set-Content -LiteralPath $probe -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3"
  $find = { param($f) $null -ne (Get-Item -LiteralPath $f -Stream Zone.Identifier -ErrorAction SilentlyContinue) }
  if (-not (& $find $probe)) { Fail "the Mark of the Web probe cannot see the stream planted on $probe" }
  @(foreach ($p in $Paths) {
      Get-ChildItem -LiteralPath $p -Recurse -Force -File | Where-Object { & $find $_.FullName } | ForEach-Object { $_.FullName }
    })
}

function Assert-NoMark([string[]]$Paths) {
  $m = Get-Marked $Paths
  if ($m.Count -gt 0) { Fail "the installer left the Mark of the Web on: $($m -join ', ')" }
  Write-Host 'install-check: no installed file carries the Mark of the Web'
}

function Assert-PathOnce([string]$Dir) {
  $n = @(Get-UserPathEntries | Where-Object { $_ -eq $Dir.TrimEnd('\') }).Count
  if ($n -ne 1) { Fail "the user's PATH names $Dir $n times, not once" }
}

function Set-AthleteDir($Profile) {
  $s = Join-Path $Profile.Dir '.stride'
  New-Item -ItemType Directory -Force -Path (Join-Path $s 'fonts'), (Join-Path $s 'img') | Out-Null
  [IO.File]::WriteAllText((Join-Path $s 'db.sqlite'), 'athlete data')
  [IO.File]::WriteAllText((Join-Path $s 'fonts\Seeded.ttf'), 'font')
  [IO.File]::WriteAllText((Join-Path $s 'img\seeded.png'), 'image')
}

function Assert-AthleteDir($Profile) {
  $s = Join-Path $Profile.Dir '.stride'
  foreach ($kv in @(@('db.sqlite', 'athlete data'), @('fonts\Seeded.ttf', 'font'), @('img\seeded.png', 'image'))) {
    $f = Join-Path $s $kv[0]
    if (-not (Test-Path -LiteralPath $f) -or [IO.File]::ReadAllText($f) -ne $kv[1]) { Fail "an update changed the athlete's directory: $f" }
  }
}

function Get-Version([string]$Exe) { ((& $Exe --version) -join ' ').Trim() }

# the installed app's stride-term, the coach panel's helper, run with the
# protocol version the window speaks (src/viz/Term.roc) as its one argument,
# stops at its usage line with the usage exit code (term/src/protocol.zig),
# having opened no port and started no program; one from another release
# exits with the mismatch code, and one built for another system does not run
function Assert-Helper([string]$App) {
  $helper = Join-Path $App 'bin\stride-term.exe'
  if (-not (Test-Path -LiteralPath $helper)) { Fail "the installed app carries no stride-term at $helper" }
  $proto = @([regex]::Matches([IO.File]::ReadAllText((Resolve-Path 'src/viz/Term.roc')), '(?m)^\s*protocol = "(\d+)"\s*$') | ForEach-Object { $_.Groups[1].Value })
  $want = @([regex]::Matches([IO.File]::ReadAllText((Resolve-Path 'term/src/protocol.zig')), '(?m)^\s*usage = (\d+),\s*$') | ForEach-Object { $_.Groups[1].Value })
  if ($proto.Count -ne 1) { Fail 'src/viz/Term.roc defines no single protocol version' }
  if ($want.Count -ne 1) { Fail 'term/src/protocol.zig defines no single usage exit' }
  # the helper's usage line goes to stderr, which Windows PowerShell turns
  # into an error record that 'Stop' would throw
  $ErrorActionPreference = 'Continue'
  $out = & $helper $proto[0] 2>&1 | Out-String
  $rc = $LASTEXITCODE
  $ErrorActionPreference = 'Stop'
  if ($rc -ne [int]$want[0]) { Fail "the installed helper, given the window's protocol $($proto[0]), exited $rc, not $($want[0]) at its usage line: $out" }
}

# the installed app's stride plugin, the coach's instructions its launcher
# seeds into %USERPROFILE%\.stride\plugin: every file of this checkout's
# plugin (its three manifests and every file of skills\stride) byte for
# byte, no other file, and each manifest naming the version given, the
# command's
function Assert-Plugin([string]$App, [string]$Version) {
  $dir = Join-Path $App 'plugin'
  $manifests = @('.claude-plugin/plugin.json', '.codex-plugin/plugin.json', '.antigravity-plugin/plugin.json')
  $root = (Resolve-Path '.').Path
  $skill = @(Get-ChildItem -LiteralPath (Join-Path $root 'skills\stride') -Recurse -File | ForEach-Object { $_.FullName.Substring($root.Length + 1).Replace('\', '/') })
  $files = @($manifests) + $skill
  foreach ($f in $files) {
    $got = Join-Path $dir $f
    if (-not (Test-Path -LiteralPath $got) -or (Get-Sha $got) -ne (Get-Sha (Join-Path $root $f))) { Fail "the installed app does not carry $f as this checkout holds it, at $got" }
  }
  foreach ($g in @(Get-ChildItem -LiteralPath $dir -Recurse -File -Force)) {
    $rel = $g.FullName.Substring($dir.Length + 1).Replace('\', '/')
    if ($files -notcontains $rel) { Fail "the installed app's plugin holds $rel, which is no file of the plugin" }
  }
  foreach ($m in $manifests) {
    $v = @([regex]::Matches([IO.File]::ReadAllText((Join-Path $dir $m)), '(?m)^  "version": "([^"]*)",?\r?$') | ForEach-Object { $_.Groups[1].Value })
    if ($v.Count -ne 1 -or $v[0] -ne $Version) { Fail "the installed app's $m names version '$($v -join ',')', not $Version, its command's" }
  }
}

function Get-Sha([string]$Path) { (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLowerInvariant() }

$repoUrl = 'https://github.com/eschizoid/stride'

# the assets of a release this check downloads
$need = @('SHA256SUMS.txt', 'stride-cli-windows-x86_64.exe', 'stride-app-windows-x86_64.zip')

# the latest release's tag, as GitHub's redirect for releases/latest names it
function Get-LatestTag {
  $u = & curl.exe --retry 3 --retry-all-errors --retry-delay 2 --connect-timeout 20 -fsSIL -o NUL -w '%{url_effective}' "$repoUrl/releases/latest"
  if ($LASTEXITCODE -ne 0) { Fail 'could not read the latest release from GitHub' }
  ($u -replace '.*/tag/', '').Trim()
}

# whether a release has every asset in $need attached; each request is
# retried, since one dropped connection is not a missing asset
function Test-Assets([string]$Tag) {
  foreach ($f in $need) {
    & curl.exe --retry 3 --retry-all-errors --retry-delay 2 --connect-timeout 20 -fsIL -o NUL "$repoUrl/releases/download/$Tag/$f"
    if ($LASTEXITCODE -ne 0) { return $false }
  }
  $true
}

# a GitHub API response, read with GH_TOKEN when it is set
function Invoke-Api([string]$Url) {
  $auth = @()
  if ($env:GH_TOKEN) { $auth = @('-H', "Authorization: Bearer $env:GH_TOKEN") }
  $out = & curl.exe --retry 3 --retry-all-errors --retry-delay 2 --connect-timeout 20 -fsSL @auth $Url
  if ($LASTEXITCODE -ne 0) { Fail "could not read $Url from the GitHub API" }
  ($out -join "`n") | ConvertFrom-Json
}

# the release-please runs a query counts, as the API's total_count; a
# failed request or a response with no count stops the check
function Get-RunCount([string]$Url) {
  $n = (Invoke-Api $Url).total_count
  if (-not ($n -is [int] -or $n -is [long])) { Fail "the GitHub API gave no run count for $Url" }
  $n
}

# whether a release-please run for a commit is queued or running. The API
# ignores a head_sha it cannot use and counts every run, so anything but a
# full commit id stops the check rather than reading as an answer
function Test-ReleaseRunPending([string]$Sha) {
  if ($Sha -cnotmatch '^[0-9a-f]{40}$') { Fail "'$Sha' is not a commit id, so its release runs cannot be read" }
  $q = "https://api.github.com/repos/eschizoid/stride/actions/workflows/release-please.yml/runs?head_sha=$Sha&per_page=1"
  (Get-RunCount $q) -gt (Get-RunCount "$q&status=completed")
}

# the commit a tag names; a failed lookup stops the check
function Get-TagSha([string]$Tag) {
  $lines = @(& git ls-remote --tags $repoUrl "refs/tags/$Tag")
  if ($LASTEXITCODE -ne 0) { Fail "could not read the tag $Tag from $repoUrl" }
  if ($lines.Count -eq 0) { return '' }
  ($lines[-1] -split "`t")[0]
}

# a copy of an install's variables with the STRIDE_VERSION a resolution pins
function Add-Pin([hashtable]$Vars, $Res) {
  $v = $Vars.Clone()
  foreach ($k in $Res.Pin.Keys) { $v[$k] = $Res.Pin[$k] }
  $v
}

# The newest release with every asset in $need attached, as Tag, and as
# Pin the STRIDE_VERSION every install of the latest release passes, which
# Add-Pin adds: empty, so each takes install.ps1's default, unless the
# check must name Tag, which a warning then says why. A release is
# published as soon as its commit's release-please run starts it, and that
# run attaches the assets minutes later, so for those minutes GitHub's
# latest release has no files. A release lacking an asset is passed over
# only while its commit's release run is queued or running; once that run
# has finished, the missing asset fails the check, as does any lookup that
# cannot say which. install.ps1's default is taken only when GitHub's
# latest release is that newest one and cannot change during the check,
# which it can while a release run for this very commit is publishing a
# newer version.
function Resolve-Latest {
  $redirect = Get-LatestTag
  if (-not $redirect) { Fail "could not read GitHub's latest release" }
  if ([IO.File]::ReadAllText((Join-Path $here '.release-please-manifest.json')) -notmatch '"\."\s*:\s*"([^"]+)"') { Fail '.release-please-manifest.json names no version' }
  $version = [version]$Matches[1]
  $refs = @(& git ls-remote --tags --refs $repoUrl 'v*')
  if ($LASTEXITCODE -ne 0) { Fail "could not list the release tags of $repoUrl" }
  $tags = @($refs | ForEach-Object { ($_ -split 'refs/tags/')[1] } | Where-Object { $_ -match '^v\d+\.\d+\.\d+$' } |
      Sort-Object { [version]$_.TrimStart('v') } -Descending | Select-Object -First 5)
  $latest = $null
  foreach ($t in $tags) {
    if (Test-Assets $t) { $latest = $t; break }
    if (-not (Test-ReleaseRunPending (Get-TagSha $t))) { Fail "release $t lacks one of $($need -join ' '), and the release run for its commit has finished" }
  }
  if (-not $latest) { Fail "none of the five newest release tags carries $($need -join ' ')" }
  $why = $null
  if ($redirect -ne $latest) {
    $why = "GitHub's latest release, $redirect, is still having its assets attached"
  } elseif ($version -gt [version]$latest.TrimStart('v')) {
    $head = (& git -C $here rev-parse HEAD) -join ''
    if ($LASTEXITCODE -ne 0) { Fail "could not read this checkout's commit" }
    if (Test-ReleaseRunPending $head) {
      $why = "this checkout is v$version, which its release run is publishing, so GitHub's latest release can move to it, with no assets yet, during the check"
    }
  }
  $pin = @{}
  if ($why) {
    $pin = @{ STRIDE_VERSION = $latest }
    Write-Host "::warning::install-check: $why; every install of the latest release names $latest by STRIDE_VERSION, so this run does not check install.ps1's default"
  }
  @{ Tag = $latest; Pin = $pin }
}

# starts a copy of ping.exe at $Path, the name of an installed program, so
# that an update meets that file in use, as it meets a running stride.exe
function Start-Holder([string]$Path) {
  Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\PING.EXE') -Destination $Path -Force
  Start-Process -FilePath $Path -ArgumentList '-n', '600', '127.0.0.1' -WindowStyle Hidden -PassThru
}

function Test-Release([string]$Older) {
  $res = Resolve-Latest
  $latest = $res.Tag
  if ($latest -eq $Older) { Fail "the latest release is '$latest', which is no update over $Older" }
  $before = Get-UserPathRaw

  # a download cut off at any line installs nothing and leaves the PATH
  # alone; the whole file, run the same way in the same profile, does both
  $lines = [IO.File]::ReadAllLines($installer)
  $cut = Join-Path $scratch 'cut.ps1'
  $prof = New-Profile 'cut'
  for ($i = 1; $i -lt $lines.Count; $i++) {
    [IO.File]::WriteAllText($cut, (($lines[0..($i - 1)]) -join "`r`n") + "`r`n")
    Invoke-Installer $cut $prof (Add-Pin @{ STRIDE_INSTALL_APP = '0' } $res) | Out-Null
    $w = Get-Installed $prof
    if ($w.Count -gt 0) { Fail "install.ps1 cut after $i lines wrote $($w -join ', ')" }
    $now = Get-UserPathRaw
    if ("$($now.Value)" -ne "$($before.Value)") { Fail "install.ps1 cut after $i lines changed the user's PATH" }
  }
  $r = Invoke-Installer $installer $prof (Add-Pin @{ STRIDE_INSTALL_APP = '0' } $res)
  if ($r.Code -ne 0 -or (Get-Installed $prof).Count -eq 0) { Fail "the whole install.ps1, run as each cut was, installed nothing: $($r.Out)" }
  Set-UserPathRaw $before
  Write-Host "install-check: install.ps1 cut at each of its $($lines.Count) lines installs nothing, and whole it installs"

  # the latest release, STRIDE_INSTALL_APP unset and no console: the
  # command alone, in its per-user folder, on the user's PATH. GitHub's
  # latest release can move, while the check runs, to a release still
  # having its assets attached, so a failed install that took
  # install.ps1's default while the latest release moved is resolved again
  # and run once more
  foreach ($try in 1, 2) {
    $prof = New-Profile "fresh-$try"
    $r = Invoke-Installer $installer $prof (Add-Pin @{} $res)
    if ($r.Code -eq 0) { break }
    Set-UserPathRaw $before
    if ($try -eq 1 -and $res.Pin.Count -eq 0 -and (Get-LatestTag) -ne $latest) { $res = Resolve-Latest; $latest = $res.Tag; continue }
    Write-Host $r.Out
    Fail "install.ps1 failed (exit $($r.Code))"
  }
  Write-Host $r.Out
  # a child PowerShell whose output is redirected writes its progress
  # stream as serialized CLIXML records; the last line the athlete reads is
  # the last line that is not one
  $last = @($r.Out.Trim() -split "`r?`n" | Where-Object { $_.Trim() -ne '' -and $_ -notmatch '^(#< CLIXML|<Objs )' })[-1]
  if (-not $last.StartsWith('next: run `stride setup` ')) { Fail "install.ps1 did not end by naming stride setup; its last line was '$last'" }
  $bin = Join-Path $prof.Env.LOCALAPPDATA 'Programs\stride\bin'
  $exe = Join-Path $bin 'stride.exe'
  if (-not (Test-Path -LiteralPath $exe)) { Fail "no stride.exe at $exe" }
  $v = Get-Version $exe
  if ($v -ne "stride $($latest.TrimStart('v'))") { Fail "the installed command says '$v', not stride $($latest.TrimStart('v'))" }
  if (Test-Path -LiteralPath (Join-Path $prof.Env.LOCALAPPDATA 'Programs\stride\stride-app')) { Fail 'the app arrived without being asked for' }
  Assert-PathOnce $bin
  $fresh = Get-FreshStride
  if ($fresh.Path -ne $exe -or $fresh.Version -ne $v) { Fail "a new shell runs '$($fresh.Path)' saying '$($fresh.Version)', not $exe saying $v" }
  Assert-NoMark @($bin)
  Write-Host "install-check: the latest release installs $v into $bin, which a new shell runs by name"
  Set-UserPathRaw $before

  # a folder where stride.exe goes stops the install before it changes
  # anything
  $prof = New-Profile 'folder'
  $bin = Join-Path $prof.Env.LOCALAPPDATA 'Programs\stride\bin'
  New-Item -ItemType Directory -Force -Path (Join-Path $bin 'stride.exe') | Out-Null
  [IO.File]::WriteAllText((Join-Path $bin 'stride.exe\kept'), 'x')
  $r = Invoke-Installer $installer $prof (Add-Pin @{ STRIDE_INSTALL_APP = '1' } $res)
  if ($r.Code -eq 0) { Fail 'install.ps1 installed over the folder stride.exe' }
  if ($r.Out -notlike '*is a folder*') { Fail "install.ps1 did not say why it refused the folder stride.exe: $($r.Out)" }
  if (-not (Test-Path -LiteralPath (Join-Path $bin 'stride.exe\kept'))) { Fail 'install.ps1 changed the folder stride.exe it refused' }
  if (Test-Path -LiteralPath (Join-Path $prof.Env.LOCALAPPDATA 'Programs\stride\stride-app')) { Fail 'install.ps1 installed the app while refusing the folder stride.exe' }
  if ("$((Get-UserPathRaw).Value)" -ne "$($before.Value)") { Fail "install.ps1 changed the user's PATH while refusing the folder stride.exe" }
  Write-Host 'install-check: a folder at stride.exe stops the install, untouched'

  # the older release with the app into STRIDE_INSTALL_DIR, then the latest
  # over it while the command and the window are running
  $prof = New-Profile 'update'
  Set-AthleteDir $prof
  $tools = Join-Path $prof.Dir 'tools'
  $app = Join-Path $prof.Env.LOCALAPPDATA 'Programs\stride\stride-app'
  Install-Ok $prof @{ STRIDE_VERSION = $Older; STRIDE_INSTALL_APP = '1'; STRIDE_INSTALL_DIR = $tools }
  $exe = Join-Path $tools 'stride.exe'
  $v = Get-Version $exe
  if ($v -ne "stride $($Older.TrimStart('v'))") { Fail "$Older installed a command saying '$v'" }
  if (-not (Test-Path -LiteralPath (Join-Path $app 'stride-viz.exe'))) { Fail "$Older's app was not installed in $app" }
  [IO.File]::WriteAllText((Join-Path $app 'from-the-older-install'), 'x')

  # an app that fails its checksum stops the update before the command is
  # replaced, so the command and the app stay one release's
  $mirror = Join-Path $scratch 'mirror'
  New-Item -ItemType Directory -Path $mirror | Out-Null
  $cliName = 'stride-cli-windows-x86_64.exe'
  & curl.exe --retry 3 --retry-all-errors --retry-delay 2 --connect-timeout 20 -fsSL -o (Join-Path $mirror $cliName) "$repoUrl/releases/download/$latest/$cliName"
  if ($LASTEXITCODE -ne 0) { Fail "could not download $latest's windows command" }
  & curl.exe --retry 3 --retry-all-errors --retry-delay 2 --connect-timeout 20 -fsSL -o (Join-Path $mirror 'stride-app-windows-x86_64.zip') "$repoUrl/releases/download/$latest/stride-app-windows-x86_64.zip"
  if ($LASTEXITCODE -ne 0) { Fail "could not download $latest's windows app" }
  [IO.File]::WriteAllText((Join-Path $mirror 'SHA256SUMS.txt'), "$(Get-Sha (Join-Path $mirror $cliName))  $cliName`n$('0' * 64)  stride-app-windows-x86_64.zip`n")
  $r = Invoke-Installer $installer $prof @{ STRIDE_INSTALL_APP = '1'; STRIDE_INSTALL_DIR = $tools; STRIDE_DOWNLOAD_BASE = [Uri]::new((Join-Path $mirror '')).AbsoluteUri.TrimEnd('/') }
  if ($r.Code -eq 0) { Fail 'install.ps1 installed an app that failed its checksum' }
  if ($r.Out -notlike '*stride-app-windows-x86_64.zip failed its checksum*') { Fail "install.ps1 did not refuse the app for its checksum: $($r.Out)" }
  $v = Get-Version $exe
  if ($v -ne "stride $($Older.TrimStart('v'))") { Fail "an app that failed its checksum still left the command saying '$v', not stride $($Older.TrimStart('v'))" }
  if (-not (Test-Path -LiteralPath (Join-Path $app 'from-the-older-install'))) { Fail 'an app that failed its checksum still replaced the older app' }
  Write-Host 'install-check: an app failing its checksum leaves the older command and app in place'
  $holders = @((Start-Holder $exe), (Start-Holder (Join-Path $app 'stride-viz.exe')))
  try {
    $r = Invoke-Installer $installer $prof (Add-Pin @{ STRIDE_INSTALL_APP = '1'; STRIDE_INSTALL_DIR = $tools } $res)
    Write-Host $r.Out
    if ($r.Code -ne 0) { Fail "install.ps1 failed (exit $($r.Code))" }
    $v = Get-Version $exe
    if ($v -ne "stride $($latest.TrimStart('v'))") { Fail "the update left a command saying '$v', not stride $($latest.TrimStart('v'))" }
    if ((Get-Item -LiteralPath (Join-Path $app 'stride-viz.exe')).Length -eq (Get-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\PING.EXE')).Length) { Fail 'the update did not replace the running stride-viz.exe' }
    if (Test-Path -LiteralPath (Join-Path $app 'from-the-older-install')) { Fail "the update kept a file the new app lacks in $app" }
    foreach ($h in $holders) { if (-not $h.HasExited) { Fail "the update left running the program at $($h.Path), from the install it replaced" } }
    $closed = @($r.Out -split "`r?`n" | Where-Object { $_ -like "closed Stride's programs*" })
    if ($closed.Count -ne 1 -or $closed[0] -notlike '*stride.exe (pid*' -or $closed[0] -notlike '*stride-viz.exe (pid*') { Fail 'the update did not name the two programs it closed' }
    $held = @(Get-ChildItem -LiteralPath $tools, $app -Recurse -Force -File -Filter '*.stride-old')
    if ($held.Count -ne 0) { Fail "the update left $($held.Name -join ', ') moved aside although it closed the programs that held them" }
  } finally {
    foreach ($h in $holders) { if (-not $h.HasExited) { $h.Kill(); $h.WaitForExit() } }
  }
  Assert-AthleteDir $prof
  Assert-PathOnce $tools
  Assert-NoMark @($tools, $app)
  Write-Host "install-check: $latest installs over $Older in place, closing both programs that ran from the older install, and the athlete's directory is kept"
}

function Test-Local([string]$Folder) {
  $src = (Resolve-Path -LiteralPath $Folder).Path
  $cli = Join-Path $src 'stride-cli-windows-x86_64.exe'
  $zip = Join-Path $src 'stride-app-windows-x86_64.zip'
  foreach ($f in $cli, $zip) { if (-not (Test-Path -LiteralPath $f)) { Fail "$src holds no $(Split-Path -Leaf $f)" } }
  $lines = foreach ($f in $cli, $zip) { "$(Get-Sha $f)  $(Split-Path -Leaf $f)" }
  [IO.File]::WriteAllText((Join-Path $src 'SHA256SUMS.txt'), (($lines -join "`n") + "`n"))
  $want = Get-Sha $cli
  $wantV = Get-Version $cli
  $base = [Uri]::new((Join-Path $src '')).AbsoluteUri.TrimEnd('/')

  $res = Resolve-Latest
  $prof = New-Profile 'local'
  Set-AthleteDir $prof
  Install-Ok $prof (Add-Pin @{ STRIDE_INSTALL_APP = '1' } $res)
  $bin = Join-Path $prof.Env.LOCALAPPDATA 'Programs\stride\bin'
  $app = Join-Path $prof.Env.LOCALAPPDATA 'Programs\stride\stride-app'
  [IO.File]::WriteAllText((Join-Path $app 'from-the-older-install'), 'x')
  foreach ($round in 1, 2) {
    Install-Ok $prof @{ STRIDE_INSTALL_APP = '1'; STRIDE_DOWNLOAD_BASE = $base }
    if ((Get-Sha (Join-Path $bin 'stride.exe')) -ne $want) { Fail "round $round installed a stride.exe that is not $cli" }
    $own = Join-Path $app 'bin\stride.exe'
    if (-not (Test-Path -LiteralPath $own) -or (Get-Sha $own) -ne $want) { Fail "round $round installed an app whose bin\stride.exe is not $cli" }
    Assert-Helper $app
    Assert-Plugin $app ($wantV -replace '^stride ', '')
    if (Test-Path -LiteralPath (Join-Path $app 'from-the-older-install')) { Fail "round $round kept a file the new app lacks" }
    $programs = Get-ProfileFolder $prof 'Programs'
    if (-not (Test-Path -LiteralPath (Join-Path $programs 'Stride.lnk'))) { Fail "round $round left no Start-menu shortcut in $programs" }
    Assert-PathOnce $bin
    Assert-PathOnce (Join-Path $app 'bin')
    $fresh = Get-FreshStride
    if ($fresh.Path -ne (Join-Path $bin 'stride.exe') -or $fresh.Version -ne $wantV) { Fail "round ${round}: a new shell runs '$($fresh.Path)' saying '$($fresh.Version)', not $bin\stride.exe saying $wantV" }
    Assert-AthleteDir $prof
    Assert-NoMark @($bin, $app)
    [IO.File]::WriteAllText((Join-Path $app 'from-the-older-install'), 'x')
  }
  Write-Host "install-check: this checkout's packages install over the latest release, and over themselves, in place"
}

# ---- upgrade ------------------------------------------------------------

$failed = New-Object Collections.ArrayList

# records one check, so a case runs every check and reports each that
# failed rather than stopping at the first
function Assert-That([bool]$Ok, [string]$What) {
  if ($Ok) { Write-Host "install-check: ok - $What" } else { Write-Host "::error::install-check: FAILED - $What"; [void]$failed.Add($What) }
}

function Test-Admin {
  ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# every file under a folder by its path beneath it, with its hash; the
# files an install moved aside are left out
function Get-TreeHashes([string]$Dir) {
  $root = (Get-Item -LiteralPath $Dir).FullName.TrimEnd('\')
  $t = @{}
  foreach ($f in @(Get-ChildItem -LiteralPath $root -Recurse -File -Force)) {
    if ($f.Name -like '*.stride-old') { continue }
    $t[$f.FullName.Substring($root.Length + 1)] = Get-Sha $f.FullName
  }
  $t
}

# how a tree differs from the one wanted, one entry per path; none when equal
function Compare-Trees($Want, $Got) {
  @(foreach ($k in $Want.Keys) { if (-not $Got.ContainsKey($k)) { "missing $k" } elseif ($Got[$k] -ne $Want[$k]) { "differs $k" } }
    foreach ($k in $Got.Keys) { if (-not $Want.ContainsKey($k)) { "extra $k" } })
}

# a folder holding this checkout's command and app package, as a release:
# its SHA256SUMS.txt written, its file:// address, the command's hash and
# the app's files with their hashes
function Read-FolderRelease([string]$Folder) {
  $src = (Resolve-Path -LiteralPath $Folder).Path
  $cli = Join-Path $src 'stride-cli-windows-x86_64.exe'
  $zip = Join-Path $src 'stride-app-windows-x86_64.zip'
  foreach ($f in $cli, $zip) { if (-not (Test-Path -LiteralPath $f)) { Fail "$src holds no $(Split-Path -Leaf $f)" } }
  $lines = foreach ($f in $cli, $zip) { "$(Get-Sha $f)  $(Split-Path -Leaf $f)" }
  [IO.File]::WriteAllText((Join-Path $src 'SHA256SUMS.txt'), (($lines -join "`n") + "`n"))
  $unpacked = Join-Path $scratch 'unpacked'
  Expand-Archive -LiteralPath $zip -DestinationPath $unpacked
  @{ Zip = $zip; Sha = (Get-Sha $cli); Base = [Uri]::new((Join-Path $src '')).AbsoluteUri.TrimEnd('/'); Tree = (Get-TreeHashes (Join-Path $unpacked 'stride-app')) }
}

# the install a profile holds: its command and app folder
function Get-Install($Profile) {
  $root = Join-Path $Profile.Env.LOCALAPPDATA 'Programs\stride'
  @{ Bin = (Join-Path $root 'bin'); Exe = (Join-Path $root 'bin\stride.exe'); App = (Join-Path $root 'stride-app') }
}

# whether a profile's install is the folder's release, file for file
function Assert-Release($Inst, $Rel, [string]$What) {
  $diff = @(Compare-Trees $Rel.Tree (Get-TreeHashes $Inst.App))
  Assert-That ((Test-Path -LiteralPath $Inst.Exe) -and (Get-Sha $Inst.Exe) -eq $Rel.Sha -and $diff.Count -eq 0) "$What ($(if ($diff.Count) { $diff -join ', ' } else { 'app whole' }))"
}

# the files an install moved aside and left under a profile's install
function Get-Aside($Inst) {
  @(Get-ChildItem -LiteralPath $Inst.Bin, $Inst.App -Recurse -Force -File -Filter '*.stride-old' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
}

# gives a profile folder the access a real profile has: this user, SYSTEM
# and Administrators with full control, nothing inherited
function Set-ProfileAccess($Profile) {
  $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  & icacls.exe $Profile.Dir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' "*${me}:(OI)(CI)F" | Out-Null
  if ($LASTEXITCODE -ne 0) { Fail "icacls could not set the access of $($Profile.Dir)" }
}

# runs a command line on the token Windows gives a standard user's program
# (SAFER's normal-user level, at medium integrity), in a folder, stdin
# empty, stdout and stderr to a file; returns its exit code
$unelevatedSource = @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
namespace StrideCheck {
  public static class Unelevated {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct StartupInfo {
      public int cb; public string reserved; public string desktop; public string title;
      public int x, y, xSize, ySize, xChars, yChars, fill, flags;
      public short show, reserved2Size; public IntPtr reserved2, stdIn, stdOut, stdErr;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct ProcessInfo { public IntPtr process, thread; public int pid, tid; }
    [StructLayout(LayoutKind.Sequential)]
    struct Label { public IntPtr sid; public uint attributes; }
    [StructLayout(LayoutKind.Sequential)]
    struct SecurityAttributes { public int length; public IntPtr descriptor; public int inherit; }

    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool SaferCreateLevel(uint scope, uint level, uint flags, out IntPtr handle, IntPtr reserved);
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool SaferComputeTokenFromLevel(IntPtr level, IntPtr token, out IntPtr result, uint flags, IntPtr reserved);
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool SaferCloseLevel(IntPtr level);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool ConvertStringSidToSid(string text, out IntPtr sid);
    [DllImport("advapi32.dll")]
    static extern int GetLengthSid(IntPtr sid);
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool SetTokenInformation(IntPtr token, int kind, ref Label info, int length);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcessAsUser(IntPtr token, string app, StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env, string dir, ref StartupInfo si, out ProcessInfo pi);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateFile(string name, uint access, uint share, ref SecurityAttributes sa, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr handle, uint ms);
    [DllImport("kernel32.dll")] static extern bool GetExitCodeProcess(IntPtr handle, out uint code);
    [DllImport("kernel32.dll")] static extern bool TerminateProcess(IntPtr handle, uint code);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr mem);

    public static int Run(string commandLine, string dir, string log, uint timeoutMs) {
      IntPtr level, token, sid;
      if (!SaferCreateLevel(2, 0x20000, 1, out level, IntPtr.Zero)) throw new Win32Exception();
      try {
        if (!SaferComputeTokenFromLevel(level, IntPtr.Zero, out token, 0, IntPtr.Zero)) throw new Win32Exception();
      } finally { SaferCloseLevel(level); }
      if (!ConvertStringSidToSid("S-1-16-8192", out sid)) throw new Win32Exception();
      Label label = new Label(); label.sid = sid; label.attributes = 0x20;
      if (!SetTokenInformation(token, 25, ref label, Marshal.SizeOf(typeof(Label)) + GetLengthSid(sid))) throw new Win32Exception();
      SecurityAttributes sa = new SecurityAttributes(); sa.length = Marshal.SizeOf(typeof(SecurityAttributes)); sa.inherit = 1;
      IntPtr output = CreateFile(log, 0x40000000, 3, ref sa, 2, 0x80, IntPtr.Zero);
      if (output == new IntPtr(-1)) throw new Win32Exception();
      IntPtr input = CreateFile("NUL", 0x80000000, 3, ref sa, 3, 0x80, IntPtr.Zero);
      if (input == new IntPtr(-1)) throw new Win32Exception();
      StartupInfo si = new StartupInfo(); si.cb = Marshal.SizeOf(typeof(StartupInfo)); si.flags = 0x100;
      si.stdIn = input; si.stdOut = output; si.stdErr = output;
      ProcessInfo pi;
      bool ok = CreateProcessAsUser(token, null, new StringBuilder(commandLine), IntPtr.Zero, IntPtr.Zero, true, 0x08000400, IntPtr.Zero, dir, ref si, out pi);
      int err = Marshal.GetLastWin32Error();
      CloseHandle(output); CloseHandle(input); CloseHandle(token); LocalFree(sid);
      if (!ok) throw new Win32Exception(err);
      try {
        if (WaitForSingleObject(pi.process, timeoutMs) != 0) { TerminateProcess(pi.process, 1); throw new TimeoutException(commandLine + " ran past its time"); }
        uint code; GetExitCodeProcess(pi.process, out code); return (int)code;
      } finally { CloseHandle(pi.process); CloseHandle(pi.thread); }
    }
  }
}
'@

# runs a command line without administrator rights, in $Dir, with $Vars
# added to an environment holding no STRIDE_ variable of the check's own,
# for at most ten minutes; returns its exit code and everything it printed
function Invoke-Unelevated([string]$CommandLine, [string]$Dir, [hashtable]$Vars) {
  if (-not ('StrideCheck.Unelevated' -as [type])) { Add-Type -TypeDefinition $unelevatedSource }
  $log = Join-Path $scratch ('unelevated-' + [Guid]::NewGuid().ToString('N') + '.log')
  $names = @($Vars.Keys) + @(Get-ChildItem Env: | Where-Object { $_.Name -like 'STRIDE_*' } | ForEach-Object { $_.Name })
  $saved = @{}
  foreach ($k in $names) { $saved[$k] = [Environment]::GetEnvironmentVariable($k) }
  try {
    foreach ($k in $names) { [Environment]::SetEnvironmentVariable($k, $null) }
    foreach ($k in $Vars.Keys) { [Environment]::SetEnvironmentVariable($k, [string]$Vars[$k]) }
    $code = [StrideCheck.Unelevated]::Run($CommandLine, $Dir, $log, 600000)
  } finally {
    foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
  }
  @{ Code = $code; Out = [IO.File]::ReadAllText($log) }
}

# Runs install.ps1 as Invoke-Installer does, without administrator rights,
# in a shell started in $Dir, or with -Terminal in cmd started there first,
# as a command typed in a terminal opened there runs. The shell first says
# whether it runs as administrator, where it runs, and whether it can write
# there.
function Invoke-UnelevatedInstaller($Profile, [hashtable]$Vars, [string]$Dir, [switch]$Terminal) {
  $all = @{}
  foreach ($k in $Profile.Env.Keys) { $all[$k] = $Profile.Env[$k] }
  foreach ($k in $Vars.Keys) { $all[$k] = $Vars[$k] }
  $all['STRIDE_CHECK_FILE'] = $installer
  $script = @'
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$here = (Get-Location).Path
$probe = Join-Path $here ('install-check-' + [Guid]::NewGuid().ToString('N'))
$writable = $true
try { [IO.File]::WriteAllText($probe, 'x'); Remove-Item -LiteralPath $probe -Force } catch { $writable = $false }
Write-Host "install-check: administrator $admin, in $here, writable $writable"
Invoke-Expression ([IO.File]::ReadAllText($env:STRIDE_CHECK_FILE))
'@
  $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
  if ($Terminal) {
    $line = "`"$env:SystemRoot\System32\cmd.exe`" /d /c $shell -NoProfile -NonInteractive -EncodedCommand $enc"
  } else {
    $line = "`"$((Get-Command $shell -CommandType Application | Select-Object -First 1).Source)`" -NoProfile -NonInteractive -EncodedCommand $enc"
  }
  $r = Invoke-Unelevated $line $Dir $all
  Write-Host $r.Out
  if ($r.Out -notmatch 'install-check: administrator False, in ') { Fail "the installer meant to run without administrator rights did not: $($r.Out)" }
  $r
}

# starts a program with $Vars added to its environment, stdin a pipe kept
# open, so a program that reads its input waits
function Start-Waiting([string]$File, [string]$Arguments, [hashtable]$Vars) {
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $File
  $psi.Arguments = $Arguments
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  foreach ($v in @($psi.EnvironmentVariables.Keys)) { if ($v -like 'STRIDE_*') { $psi.EnvironmentVariables.Remove($v) } }
  foreach ($v in $Vars.Keys) { $psi.EnvironmentVariables[$v] = [string]$Vars[$v] }
  [Diagnostics.Process]::Start($psi)
}

# a stride command from a profile's install that waits on its input with the
# database open, as a running `stride` does; fails when it does not wait
function Start-StrideCommand($Inst, $Profile) {
  $p = Start-Waiting $Inst.Exe 'strength import -' $Profile.Env
  Start-Sleep -Seconds 3
  if ($p.HasExited) { Fail "the waiting stride command exited ($($p.ExitCode))" }
  $p
}

# sqlite3, at one release, for the one row the window reads at launch
function Get-Sqlite {
  $dir = Join-Path $scratch 'sqlite'
  $zip = Join-Path $scratch 'sqlite.zip'
  if (-not (Test-Path -LiteralPath $dir)) {
    & curl.exe --retry 3 --retry-all-errors --retry-delay 2 --connect-timeout 20 -fsSL -o $zip 'https://www.sqlite.org/2024/sqlite-tools-win-x64-3470200.zip'
    if ($LASTEXITCODE -ne 0) { Fail 'could not download the sqlite3 tools' }
    Expand-Archive -LiteralPath $zip -DestinationPath $dir
  }
  (Get-ChildItem -LiteralPath $dir -Recurse -Filter 'sqlite3.exe' | Select-Object -First 1).FullName
}

# a profile's running program whose path is $Path, or $null
function Get-RunningAt([string]$Path) {
  Get-CimInstance -ClassName Win32_Process | Where-Object { $_.ExecutablePath -and $_.ExecutablePath -eq $Path } | Select-Object -First 1
}

# a stand-in coach agent, installed by npm as `codex` into a folder of its
# own, which waits once started; returns that folder
function Get-StandIn {
  $npm = Join-Path $scratch 'npm'
  if (-not (Test-Path -LiteralPath (Join-Path $npm 'codex.cmd'))) {
    $pkg = Join-Path $scratch 'stand-in'
    New-Item -ItemType Directory -Force -Path $pkg | Out-Null
    [IO.File]::WriteAllText((Join-Path $pkg 'package.json'), '{"name":"stride-codex-stand-in","version":"1.0.0","bin":{"codex":"cli.js"}}')
    [IO.File]::WriteAllText((Join-Path $pkg 'cli.js'), "#!/usr/bin/env node`nsetInterval(() => {}, 1000);`n")
    & npm install --global --prefix $npm $pkg --no-audit --no-fund | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail 'npm could not install the stand-in agent' }
  }
  $npm
}

# Starts the installed window headless with its coach panel open on a
# stand-in agent, so it starts its stride-term from the app's bin as it
# does for an athlete; returns the window's process and the helper's id
function Start-Window($Inst, $Profile) {
  $env1 = @{}
  foreach ($k in $Profile.Env.Keys) { $env1[$k] = $Profile.Env[$k] }
  $r = Invoke-Child $Inst.Exe 'init --json' $env1
  if ($r.Code -ne 0) { Fail "stride init failed: $($r.Out)" }
  foreach ($a in 'config set coach_panel on --json', 'config set coach_agent codex --json') {
    $r = Invoke-Child $Inst.Exe $a $env1
    if ($r.Code -ne 0) { Fail "stride $a failed: $($r.Out)" }
  }
  $dot = Join-Path $Profile.Dir '.stride'
  & (Get-Sqlite) (Join-Path $dot 'db.sqlite') "CREATE TABLE IF NOT EXISTS viz_state (key TEXT PRIMARY KEY, value TEXT NOT NULL); INSERT OR REPLACE INTO viz_state (key, value) VALUES ('coach_open', '1'), ('coach_split', '0.625');"
  if ($LASTEXITCODE -ne 0) { Fail 'sqlite3 could not open the coach panel' }
  $log = Join-Path $scratch ('window-' + [Guid]::NewGuid().ToString('N') + '.log')
  $env1['PATH'] = (Join-Path $Inst.App 'bin') + ';' + (Get-StandIn) + ';' + $env:PATH
  $saved = @{}
  foreach ($k in $env1.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k) }
  try {
    foreach ($k in $env1.Keys) { [Environment]::SetEnvironmentVariable($k, $env1[$k]) }
    $win = Start-Process -FilePath (Join-Path $Inst.App 'stride-viz.exe') -ArgumentList @('--host-headless', '--host-headless-frames=100000000', ('"' + $dot + '"'), ('"' + $Profile.Dir + '"')) -WorkingDirectory $Profile.Dir -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru
  } finally {
    foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
  }
  $helper = Join-Path $Inst.App 'bin\stride-term.exe'
  $deadline = (Get-Date).AddSeconds(90)
  $h = $null
  while (-not $h -and (Get-Date) -lt $deadline -and -not $win.HasExited) { Start-Sleep -Milliseconds 500; $h = Get-RunningAt $helper }
  if (-not $h) {
    Get-Content -LiteralPath $log, "$log.err" -ErrorAction SilentlyContinue | Select-Object -Last 40 | Write-Host
    Fail "the window never started $helper (the window $(if ($win.HasExited) { 'exited' } else { 'still runs' }))"
  }
  @{ Window = $win; HelperId = [int]$h.ProcessId }
}

# the line an install's output names the programs it closed on, or ''
function Get-ClosedLine([string]$Out) {
  $l = @($Out -split "`r?`n" | Where-Object { $_ -like "closed Stride's programs*" })
  if ($l.Count) { $l[0] } else { '' }
}

function Test-UpgradeRunning($Rel) {
  $prof = New-Profile 'running'
  $inst = Get-Install $prof
  $vars = @{ STRIDE_INSTALL_APP = '1'; STRIDE_DOWNLOAD_BASE = $Rel.Base }
  Install-Ok $prof @{ STRIDE_VERSION = $Older; STRIDE_INSTALL_APP = '1' }
  $old = @{ Sha = (Get-Sha $inst.Exe); Tree = (Get-TreeHashes $inst.App) }

  # an app file another program holds open without sharing deletion,
  # which Windows refuses to rename, stops the install
  $held = [IO.File]::Open((Join-Path $inst.App 'stride.ico'), 'Open', 'Read', 'Read')
  try { $r = Invoke-Installer $installer $prof $vars } finally { $held.Close() }
  Write-Host $r.Out
  Assert-That ($r.Code -ne 0) 'an install that cannot replace a file another program holds open fails'
  Assert-That ($r.Out -like '*stride.ico*') 'and names that file'
  $diff = @(Compare-Trees $old.Tree (Get-TreeHashes $inst.App))
  Assert-That ((Get-Sha $inst.Exe) -eq $old.Sha) "and leaves the command $Older's"
  Assert-That ($diff.Count -eq 0) "and leaves every app file $Older's ($($diff -join ', '))"
  Assert-That ((Get-Aside $inst).Count -eq 0) "and leaves nothing moved aside ($((Get-Aside $inst) -join ', '))"
  if ((Get-Sha $inst.Exe) -ne $old.Sha -or $diff.Count -gt 0) { Install-Ok $prof @{ STRIDE_VERSION = $Older; STRIDE_INSTALL_APP = '1' } }

  # the window, its coach panel's helper and a stride command, all running
  $w = Start-Window $inst $prof
  $cmd = Start-StrideCommand $inst $prof
  $r = Invoke-Installer $installer $prof $vars
  Write-Host $r.Out
  Assert-That ($r.Code -eq 0) 'an install while the window, its stride-term and a stride command run succeeds'
  Assert-Release $inst $Rel 'and installs the new release'
  Assert-That ($w.Window.HasExited) 'and closes the window'
  Assert-That (-not (Get-Process -Id $w.HelperId -ErrorAction SilentlyContinue)) "and closes the window's stride-term"
  Assert-That ($cmd.HasExited) 'and closes the stride command'
  $closed = Get-ClosedLine $r.Out
  foreach ($n in 'stride-viz.exe', 'stride-term.exe', 'stride.exe') { Assert-That ($closed -like "*$n (pid*") "and names $n among the programs it closed: '$closed'" }
  Assert-That ((Get-Aside $inst).Count -eq 0) "and leaves nothing moved aside ($((Get-Aside $inst) -join ', '))"
  $r = Invoke-Child $inst.Exe 'config set units metric --json' $prof.Env
  Assert-That ($r.Code -eq 0) "and the new command writes to the athlete's database: $($r.Out)"
  foreach ($p in @($w.Window, $cmd)) { if (-not $p.HasExited) { $p.Kill() } }

  # an install run from inside a program in the app folder, as an agent in
  # the coach panel runs it, finishes and leaves that program running
  $inside = Join-Path $inst.App 'bin\stride-term.exe'
  Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\cmd.exe') -Destination $inside -Force
  $all = @{ STRIDE_CHECK_FILE = $installer }
  foreach ($k in $prof.Env.Keys) { $all[$k] = $prof.Env[$k] }
  foreach ($k in $vars.Keys) { $all[$k] = $vars[$k] }
  $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes('Invoke-Expression ([IO.File]::ReadAllText($env:STRIDE_CHECK_FILE))'))
  $r = Invoke-Child $inside "/d /c $shell -NoProfile -NonInteractive -EncodedCommand $enc" $all
  Write-Host $r.Out
  Assert-That ($r.Code -eq 0) 'an install run from inside a program in the app folder finishes, that program still running'
  Assert-That ($r.Out -like '*this install runs inside stride-term.exe (pid*') 'and says the program it runs inside keeps the old release until closed'
  Assert-Release $inst $Rel 'and installs the new release'
}

function Test-UpgradeElevated($Rel) {
  if (-not (Test-Admin)) { Fail 'the elevated case runs as an administrator, who makes the older install' }
  $prof = New-Profile 'elevated'
  Set-ProfileAccess $prof
  $inst = Get-Install $prof
  $vars = @{ STRIDE_INSTALL_APP = '1'; STRIDE_DOWNLOAD_BASE = $Rel.Base }
  $r = Invoke-Installer $installer $prof @{ STRIDE_VERSION = $Older; STRIDE_INSTALL_APP = '1' }
  Write-Host $r.Out
  if ($r.Code -ne 0) { Fail "$Older did not install as administrator" }
  Assert-That ($r.Out -like '*runs as administrator, which Stride does not need*') 'an install run as administrator says it need not be'
  Assert-That ((Test-Path -LiteralPath $inst.Exe) -and (Test-Path -LiteralPath $inst.App)) "and installs into this user's profile as usual"
  $r = Invoke-Child $inst.Exe 'init --json' $prof.Env
  if ($r.Code -ne 0) { Fail "stride init as administrator failed: $($r.Out)" }
  $cmd = Start-StrideCommand $inst $prof

  $r = Invoke-UnelevatedInstaller $prof $vars $prof.Dir
  Assert-That ($r.Code -eq 0) "an install without administrator rights over the administrator's install succeeds"
  Assert-That ($r.Out -notlike '*runs as administrator, which*') 'and does not say it runs as administrator'
  Assert-Release $inst $Rel 'and installs the new release'
  if ($cmd.HasExited) {
    Write-Host 'install-check: the install closed the stride command the administrator started'
  } else {
    Assert-That ($r.Out -like '*still running (stride.exe*administrator*') 'and names the stride command the administrator started, which it cannot close, and what to do'
  }
  $d = Invoke-Unelevated "`"$($inst.Exe)`" config set units metric --json" $prof.Dir $prof.Env
  Assert-That ($d.Code -eq 0) "the new command, without administrator rights, writes to the database the administrator made: $($d.Out)"
  if (-not $cmd.HasExited) { $cmd.Kill(); $cmd.WaitForExit() }
  $r = Invoke-UnelevatedInstaller $prof $vars $prof.Dir
  Assert-That ($r.Code -eq 0) 'once that command ends, the next install without administrator rights succeeds'
  Assert-That ((Get-Aside $inst).Count -eq 0) "and clears what it held ($((Get-Aside $inst) -join ', '))"
  Assert-Release $inst $Rel 'and leaves the new release'
}

function Test-UpgradeSystem32($Rel) {
  $prof = New-Profile 'system32'
  Set-ProfileAccess $prof
  $inst = Get-Install $prof
  $sys = Join-Path $env:SystemRoot 'System32'
  $r = Invoke-UnelevatedInstaller $prof @{ STRIDE_VERSION = $Older; STRIDE_INSTALL_APP = '1' } $sys -Terminal
  if ($r.Out -notlike "*, in $sys, writable False*") { Fail "the terminal did not run in $sys, unable to write it" }
  Assert-That ($r.Code -eq 0) "from a terminal started in $sys, without administrator rights, $Older installs"
  $r = Invoke-UnelevatedInstaller $prof @{ STRIDE_INSTALL_APP = '1'; STRIDE_DOWNLOAD_BASE = $Rel.Base } $sys -Terminal
  Assert-That ($r.Code -eq 0) 'and the new release installs over it from there'
  Assert-Release $inst $Rel 'as the new release'
  $path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
  $all = @{ Path = $path }
  foreach ($k in $prof.Env.Keys) { $all[$k] = $prof.Env[$k] }
  $v = Invoke-Unelevated "`"$sys\cmd.exe`" /d /c `"where stride & stride --version`"" $sys $all
  $lines = @($v.Out -split "`r?`n" | Where-Object { $_ -ne '' })
  Assert-That ($v.Code -eq 0 -and $lines[0] -eq $inst.Exe) "a new terminal started there runs $($inst.Exe): $($v.Out)"
}

function Test-UpgradeAppAgain($Rel) {
  $prof = New-Profile 'app-again'
  Set-ProfileAccess $prof
  $inst = Get-Install $prof
  $sys = Join-Path $env:SystemRoot 'System32'
  $r = Invoke-UnelevatedInstaller $prof @{ STRIDE_VERSION = $Older; STRIDE_INSTALL_APP = '1' } $prof.Dir
  if ($r.Code -ne 0) { Fail "$Older did not install" }
  # the newer package unpacked over the installed app, as Explorer's
  # extraction into the same folder leaves it
  Expand-Archive -LiteralPath $Rel.Zip -DestinationPath (Split-Path -Parent $inst.App) -Force
  $all = @{ STRIDE_APP_START = '0' }
  foreach ($k in $prof.Env.Keys) { $all[$k] = $prof.Env[$k] }
  $step = Join-Path $inst.App 'install.cmd'
  $programs = Get-ProfileFolder $prof 'Programs'
  foreach ($from in $inst.App, $sys) {
    $r = Invoke-Unelevated "`"$sys\cmd.exe`" /d /c call `"$step`"" $from $all
    Write-Host $r.Out
    Assert-That ($r.Code -eq 0) "install.cmd, run again over the installed app from $from, succeeds"
    $lnk = Join-Path $programs 'Stride.lnk'
    $args_ = ''
    if (Test-Path -LiteralPath $lnk) { $args_ = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk).Arguments }
    Assert-That ($args_ -like "*$($inst.App)\stride-app.bat*") "and keeps the Start-menu shortcut on the app: '$args_'"
    $n = @(Get-UserPathEntries | Where-Object { $_ -eq (Join-Path $inst.App 'bin') }).Count
    Assert-That ($n -eq 1) "and the user's PATH names the app's bin once, not $n times"
  }
  $own = Join-Path $inst.App 'bin\stride.exe'
  Assert-That ((Get-Sha $own) -eq $Rel.Sha) "the app's own command is the new release's"
}

function Test-Upgrade([string]$Folder) {
  if (-not $Older) { Fail 'upgrade needs -Older, the release to upgrade from' }
  if (-not $Case) { Fail 'upgrade needs -Case: running, elevated, system32 or app-again' }
  $rel = Read-FolderRelease $Folder
  switch ($Case) {
    'running' { Test-UpgradeRunning $rel }
    'elevated' { Test-UpgradeElevated $rel }
    'system32' { Test-UpgradeSystem32 $rel }
    'app-again' { Test-UpgradeAppAgain $rel }
  }
  if ($failed.Count -gt 0) { Fail "$($failed.Count) of the $Case case's checks failed: $($failed -join '; ')" }
  Write-Host "install-check: the $Case case holds"
}

$code = 0
$saved = $null
$onWindows = $PSVersionTable.PSEdition -ne 'Core' -or $IsWindows
try {
  switch ($Mode) {
    'static' { Test-Static }
    'release' {
      if (-not $onWindows) { Fail 'release runs on Windows' }
      if (-not $Arg) { Fail 'release needs an older release tag to update from' }
      $saved = @{ Path = Get-UserPathRaw }
      Test-Release $Arg
    }
    'local' {
      if (-not $onWindows) { Fail 'local runs on Windows' }
      if (-not $Arg) { Fail 'local needs the folder holding the command and app package' }
      $saved = @{ Path = Get-UserPathRaw }
      Test-Local $Arg
    }
    'upgrade' {
      if (-not $onWindows) { Fail 'upgrade runs on Windows' }
      if (-not $Arg) { Fail 'upgrade needs the folder holding the command and app package' }
      $saved = @{ Path = Get-UserPathRaw }
      Test-Upgrade $Arg
    }
    default { Write-Host 'usage: install-check.ps1 static | release <older tag> | local <folder> | upgrade <folder> -Older <tag> -Case <case>'; $code = 2 }
  }
} catch {
  Write-Host "::error::$($_.Exception.Message)"
  Write-Host $_.ScriptStackTrace
  $code = 1
} finally {
  if ($saved) { Set-UserPathRaw $saved.Path }
  Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($scratch, [StringComparison]::OrdinalIgnoreCase) } | Stop-Process -Force -ErrorAction SilentlyContinue
  # and the stand-in agent, a node.exe that runs a script from the scratch folder
  Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -and $_.CommandLine.Contains($scratch) } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
exit $code
