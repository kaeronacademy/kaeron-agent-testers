<#
Runs the Android AI testers on this PC, with no GitHub and no token.
Each persona gets a fresh, dedicated emulator (its own AVD, wiped each run, never your own
emulators) and one Claude Code agent using your normal Claude login. Personas run one after
another. The template's own script (scripts/android/run_agent.sh) does the testing; this file
only does what GitHub Actions did around it.

  powershell -ExecutionPolicy Bypass -File local\run-local.ps1
  powershell -ExecutionPolicy Bypass -File local\run-local.ps1 -Personas ravi,grace -Model haiku
  powershell -ExecutionPolicy Bypass -File local\run-local.ps1 -Apk C:\path\app.apk -Headless -Dashboard

Results: runs\local-<time>\<persona>\results\..., plus runs\local-<time>\SUMMARY.md.
They stay on this PC (runs\ is git-ignored), so nothing is encrypted.
Differences from GitHub: Android only (iOS needs a Mac); every persona runs on the one
installed system image (Android 15) with its own device profile, font size, theme, language
and location; analytics hosts are not blocked (KAERON mobile has no analytics SDK).
#>
param(
  [string[]]$Personas = @('ravi', 'malik'),
  [string]$Apk = 'D:\KAERON\kaeron-mobile\build\app\outputs\flutter-apk\app-release.apk',
  [string]$Model = 'sonnet',
  [string]$Brief = 'AGENT_BRIEF.md',
  [string]$SystemImage = 'system-images;android-35;google_apis;x86_64',
  [int]$Port = 5580,
  [switch]$Headless,
  [switch]$Dashboard
)
$ErrorActionPreference = 'Continue'   # Windows PowerShell 5.1 turns native stderr into errors; failures are checked explicitly
$repo = Split-Path $PSScriptRoot -Parent
Set-Location $repo
$Personas = @($Personas | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

function Fail($msg) { Write-Host "ERROR: $msg" -ForegroundColor Red; exit 1 }

# --- tools -------------------------------------------------------------------------------
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
$adb = Join-Path $sdk 'platform-tools\adb.exe'
$emulator = Join-Path $sdk 'emulator\emulator.exe'
$avdmanager = Join-Path $sdk 'cmdline-tools\latest\bin\avdmanager.bat'
$aapt2 = Get-ChildItem (Join-Path $sdk 'build-tools') -Directory | Sort-Object { [version]($_.Name -replace '[^0-9.]', '') } |
  ForEach-Object { Join-Path $_.FullName 'aapt2.exe' } | Where-Object { Test-Path $_ } | Select-Object -Last 1
$bash = @("$env:ProgramFiles\Git\bin\bash.exe", "${env:ProgramFiles(x86)}\Git\bin\bash.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
foreach ($t in @($adb, $emulator, $avdmanager, $aapt2, $bash)) { if (-not $t -or -not (Test-Path $t)) { Fail "missing tool: $t" } }
$imageDir = Join-Path $sdk (($SystemImage -replace ';', '\'))
if (-not (Test-Path $imageDir)) { Fail "system image not installed: $SystemImage" }

$claude = (Get-Command claude -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if (-not $claude -or $claude -notlike '*.exe') { Fail "Claude Code (claude.exe) not found: $claude" }
$python = Get-Command python -CommandType Application -ErrorAction SilentlyContinue |
  Where-Object { $_.Source -notlike '*WindowsApps*' } | Select-Object -First 1 -ExpandProperty Source
if (-not $python) { Fail 'no Python found (the Microsoft Store placeholder does not count)' }
& $python -c 'import PIL' 2>$null; if ($LASTEXITCODE -ne 0) { Fail "Pillow missing: $python -m pip install pillow" }

if (-not (Test-Path $Apk)) { Fail "APK not found: $Apk" }
$appId = (& $aapt2 dump packagename $Apk).Trim()
if ($appId -notmatch '^[A-Za-z0-9._-]+$') { Fail "could not read the package name from $Apk" }

$all = Get-Content personas.json -Raw -Encoding UTF8 | ConvertFrom-Json
$serial = "emulator-$Port"
& $adb start-server *> $null
if ((& $adb devices) -match "^$serial\s") { Fail "$serial is already running: close it or pass another -Port" }

# results/ and app.apk are written in the repo root by run_agent.sh: keep them out of git
$exclude = '.git\info\exclude'
foreach ($line in '/results/', '/app.apk') {
  if (-not (Select-String -Path $exclude -Pattern ([regex]::Escape($line)) -Quiet)) { Add-Content $exclude $line }
}

$runId = 'local-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
$out = Join-Path $repo "runs\$runId"
New-Item -ItemType Directory -Force $out | Out-Null
Write-Host "Run $runId : $($Personas -join ', ') on $appId ($Apk), model $Model"
Write-Host "Each agent uses your Claude login (subscription usage), roughly 10-30 minutes per persona."

# --- environment shared by every persona -------------------------------------------------
$env:PATH = "$repo\local\bin;$sdk\platform-tools;$sdk\emulator;" + $env:PATH
$env:ANDROID_HOME = $sdk; $env:ANDROID_SDK_ROOT = $sdk
$env:ANDROID_SERIAL = $serial               # every adb call goes to our emulator only
$env:REAL_CLAUDE = $claude; $env:REAL_PYTHON = $python
$env:PYTHONUTF8 = '1'
$env:APP_ID = $appId; $env:BRIEF = $Brief; $env:MODEL = $Model
$env:BLOCK_HOSTS = ''; $env:RECORD_VIDEO = 'false'; $env:REPLAY_PATH = 'false'; $env:MAP = 'none'
$env:REPLAY_TRACES = ''; $env:REPAIR = ''; $env:LLM_BASE_URL = ''; $env:LLM_API_KEY = ''
$env:APP_SOURCE = 'local'; $env:APP_REF = ''; $env:APP_COMMIT = ''
Remove-Item Env:CLAUDECODE, Env:CLAUDE_CODE_ENTRYPOINT, Env:ANTHROPIC_API_KEY -ErrorAction SilentlyContinue

function Stop-Emulator($proc) {
  & $adb emu kill *> $null
  if ($proc -and -not $proc.WaitForExit(30000)) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
}

$done = @()
foreach ($id in $Personas) {
  $p = $all | Where-Object { $_.id -eq $id }
  if (-not $p) { Write-Host "Skip $id : not in personas.json" -ForegroundColor Yellow; continue }
  if ($p.platform -ne 'android') { Write-Host "Skip $id : $($p.platform) persona (Android only here)" -ForegroundColor Yellow; continue }
  $d = $p.device
  $devProfile = if ($d.profile) { $d.profile } else { 'pixel_6' }
  $avd = 'kaeron-tester-' + ($devProfile -replace '[^A-Za-z0-9_]', '_')
  Write-Host "`n=== $id : $($d.name), $($p.locale) -> AVD $avd" -ForegroundColor Cyan

  # A dedicated AVD per device profile, made once
  if (-not (Test-Path (Join-Path $HOME ".android\avd\$avd.avd"))) {
    'no' | & $avdmanager -s create avd -n $avd -k $SystemImage -d $devProfile 2>&1 | Out-Null
    $ini = Join-Path $HOME ".android\avd\$avd.avd\config.ini"
    if (-not (Test-Path $ini)) { Write-Host "Could not create $avd, skipping $id" -ForegroundColor Yellow; continue }
    (Get-Content $ini | Where-Object { $_ -notmatch '^(hw\.ramSize|hw\.keyboard)=' }) + 'hw.ramSize=4096' + 'hw.keyboard=yes' | Set-Content $ini -Encoding ASCII
  }

  # A clean phone each time, like a fresh CI runner
  $emuArgs = @('-avd', $avd, '-port', "$Port", '-wipe-data', '-no-snapshot', '-noaudio', '-no-boot-anim')
  $emuArgs += $(if ($Headless) { @('-no-window', '-gpu', 'swiftshader_indirect') } else { @('-gpu', 'auto') })
  $proc = Start-Process $emulator -ArgumentList $emuArgs -PassThru -WindowStyle Minimized
  try {
    & $adb wait-for-device
    $booted = $false
    for ($i = 0; $i -lt 100; $i++) {
      if ((& $adb shell getprop sys.boot_completed 2>$null) -match '1') { $booted = $true; break }
      Start-Sleep 3
    }
    if (-not $booted) { Write-Host "Emulator did not boot, skipping $id" -ForegroundColor Yellow; continue }
    foreach ($s in 'window_animation_scale', 'transition_animation_scale', 'animator_duration_scale') { & $adb shell settings put global $s 0 }

    Copy-Item $Apk (Join-Path $repo 'app.apk') -Force
    if (Test-Path results) { Remove-Item results -Recurse -Force }
    $env:PERSONA = $id
    $env:DEVICE = $d.name
    $env:FONT_SCALE = if ($d.font_scale) { "$($d.font_scale)" } else { '1.0' }
    $env:THEME = if ($d.theme) { $d.theme } else { 'light' }
    $env:INCREASE_CONTRAST = if ($d.increase_contrast) { 'true' } else { 'false' }
    $env:COLOR_FILTER = if ($d.color_filter) { $d.color_filter } else { '' }
    $env:NETWORK = if ($d.network) { $d.network } else { '' }
    $env:LOCALE = if ($p.locale) { $p.locale } else { 'en-US' }
    $geo = if ($p.geo) { $p.geo } else { @(48.8566, 2.3522) }
    $env:GEO = "$($geo[0]),$($geo[1])"
    $env:RUN_LOG = Join-Path $out "$id.log"

    & $bash local/run-persona.sh
  } finally {
    Stop-Emulator $proc
  }
  if (Test-Path results) {
    New-Item -ItemType Directory -Force (Join-Path $out $id) | Out-Null
    Move-Item results (Join-Path $out "$id\results")
  }
  # Counts as done only when the agent actually ran and wrote its report
  $agentOut = Join-Path $out "$id\results\agent-output.json"
  $report = Join-Path $out "$id\results\$id\report.md"
  if ((Test-Path $agentOut) -and ((Get-Item $agentOut).Length -gt 0)) {
    $done += $id
    if (-not (Test-Path $report)) { Write-Host "$id : the agent ran but wrote no report.md (see $id.log)" -ForegroundColor Yellow }
  } else {
    Write-Host "$id FAILED: the agent did not run (see $out\$id.log)" -ForegroundColor Red
  }
}
Remove-Item (Join-Path $repo 'app.apk') -ErrorAction SilentlyContinue

if (-not $done) { Fail "no persona produced results (logs in $out)" }
$ErrorActionPreference = 'Continue'
& $python scripts\summarize.py $out | Set-Content (Join-Path $out 'SUMMARY.md') -Encoding UTF8
Write-Host "`nDone: $($done -join ', '). Summary: $out\SUMMARY.md" -ForegroundColor Green
if ($Dashboard) { & $python scripts\dashboard.py $out }
else { Write-Host "Screen map of the run in your browser: python scripts\dashboard.py $out" }
