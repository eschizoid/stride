$ErrorActionPreference = 'Stop'
$work = Join-Path $env:RUNNER_TEMP 'probe'
New-Item -ItemType Directory -Force -Path $work | Out-Null
$mesa7z = Join-Path $work 'mesa.7z'
Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/pal1000/mesa-dist-win/releases/download/26.3.0/mesa3d-26.3.0-release-msvc.7z' -OutFile $mesa7z
& 'C:\Program Files\7-Zip\7z.exe' x $mesa7z ('-o' + (Join-Path $work 'mesa')) -y | Out-Null
foreach ($n in 'webm_half', 'webm_full', 'webm_big', 'gif_full') {
  $d = Join-Path $work $n
  New-Item -ItemType Directory -Force -Path $d | Out-Null
  Copy-Item "$n.exe" $d
  Get-ChildItem -LiteralPath (Join-Path $work 'mesa\x64') -Filter '*.dll' | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $d }
  $p = Start-Process -FilePath (Join-Path $d "$n.exe") -WorkingDirectory $d -RedirectStandardOutput "$d\out.log" -RedirectStandardError "$d\err.log" -PassThru
  if (-not $p.WaitForExit(120000)) { Stop-Process -Id $p.Id -Force; $code = 'timeout' } else { $code = $p.ExitCode }
  $caps = if (Test-Path "$d\captures") { (Get-ChildItem "$d\captures" | ForEach-Object { "$($_.Name)=$($_.Length)" }) -join ',' } else { 'none' }
  Write-Output "PROBE $n exit=$code captures=$caps"
  Get-Content "$d\err.log" -ErrorAction SilentlyContinue | Select-Object -Last 15
}
exit 0
