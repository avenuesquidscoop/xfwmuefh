$ErrorActionPreference = 'Continue'
$dir = 'C:\cdptest'
$base = 'http://85.239.146.62:8099/files'
New-Item -ItemType Directory -Force -Path $dir | Out-Null

Write-Output "=== downloading tools ==="
foreach ($f in 'cdp_clean.exe','cdpcheck.exe') {
  $p = Join-Path $dir $f
  if (-not (Test-Path $p)) {
    try { Invoke-WebRequest "$base/$f" -OutFile $p -UseBasicParsing -TimeoutSec 60; Write-Output "   $f ok" }
    catch { Write-Output "   $f FAILED: $($_.Exception.Message)" }
  } else { Write-Output "   $f already present" }
}

$svcLog = Join-Path $env:APPDATA 'Service\service.log'
$userData = Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'
$profileCookies = Join-Path $userData 'Default\Network\Cookies'
$clone = $userData + 'CDP'
$chromeExe = 'C:\Program Files\Google\Chrome\Application\chrome.exe'

function Kill-All {
  foreach ($n in 'cdp_clean.exe','chrome.exe','msedge.exe') { & taskkill /F /T /IM $n 2>&1 | Out-Null }
  Start-Sleep -Seconds 3
}
function Wait-Port([int]$timeoutSec = 90) {
  $deadline = (Get-Date).AddSeconds($timeoutSec)
  while ((Get-Date) -lt $deadline) {
    try { if ((Invoke-WebRequest 'http://127.0.0.1:9222/json/version' -UseBasicParsing -TimeoutSec 2).StatusCode -eq 200) { return $true } } catch { }
    Start-Sleep -Seconds 2
  }
  return $false
}
function Dump-Cookies([string]$tag) {
  Write-Output "--- cookies ($tag)"
  & "$dir\cdpcheck.exe" -port 9222 -dump 2>&1 | ForEach-Object { Write-Output ("   " + $_) }
}
function Info([string]$f) {
  if (Test-Path -LiteralPath $f) { $i = Get-Item -LiteralPath $f; "$($i.Length) bytes, $($i.LastWriteTime)" } else { 'absent' }
}

Write-Output ""
Write-Output "=== 0. BEFORE ==="
Write-Output ("   profile Cookies : " + (Info $profileCookies))
Write-Output ("   clone exists    : " + (Test-Path $clone))
if (Test-Path $svcLog) { Move-Item $svcLog -Destination "$svcLog.prev-$(Get-Date -Format 'HHmmss')" -Force }

Write-Output ""
Write-Output "=== 1. start Chrome (user session) + CDP ==="
Kill-All
Start-Process -FilePath $chromeExe -ArgumentList '--no-first-run --no-default-browser-check about:blank' -WindowStyle Hidden | Out-Null
Start-Sleep -Seconds 8
Write-Output ("   chrome processes: " + @(Get-Process chrome -ErrorAction SilentlyContinue).Count)
Start-Process -FilePath "$dir\cdp_clean.exe" -WindowStyle Hidden | Out-Null
$ok = Wait-Port 90
Write-Output ("   CDP port 9222    : " + $ok)
if ($ok) {
  Get-CimInstance Win32_Process | Where-Object { $_.Name -eq 'chrome.exe' -and $_.CommandLine -match 'user-data-dir' } |
    Select-Object -First 1 | ForEach-Object {
      $m = [regex]::Match($_.CommandLine, '--user-data-dir=("[^"]+"|\S+)')
      Write-Output ("   chrome " + $m.Value)
    }
  Dump-Cookies 'after start'
}

Write-Output ""
Write-Output "=== 2. graceful close via CDP, restart CDP, check cookies again ==="
& "$dir\cdpcheck.exe" -port 9222 -close -dump 2>&1 | Out-Null
Start-Sleep -Seconds 6
Kill-All
Start-Process -FilePath $chromeExe -ArgumentList '--no-first-run --no-default-browser-check about:blank' -WindowStyle Hidden | Out-Null
Start-Sleep -Seconds 8
Start-Process -FilePath "$dir\cdp_clean.exe" -WindowStyle Hidden | Out-Null
$ok2 = Wait-Port 90
Write-Output ("   CDP port 9222    : " + $ok2)
if ($ok2) { Dump-Cookies 'after restart' }

Write-Output ""
Write-Output "=== 3. AFTER ==="
Write-Output ("   profile Cookies : " + (Info $profileCookies))
Write-Output ("   clone Cookies   : " + (Info (Join-Path $clone 'Default\Network\Cookies')))
Write-Output ("   clone exists    : " + (Test-Path $clone))
if (Test-Path $svcLog) {
  Write-Output "=== service.log (profile/browser lines) ==="
  Get-Content $svcLog -Encoding UTF8 | Where-Object { $_ -match 'chrome|профил|data-dir|сессии' } | Select-Object -Last 12 | ForEach-Object { Write-Output ("   " + $_) }
}
