#Requires -Version 5.1
<#
  opencode-unlimited warp lane — native Windows installer

  Installs a no-admin, no-TUN lane:
    opencode -> 127.0.0.1 HTTP proxy -> warp-minimal.exe (Cloudflare WARP MASQUE)

  Runtime lives in %LOCALAPPDATA%\opencode-unlimited-warp by default.
  warp-minimal.exe is downloaded from the pinned upstream release and
  verified against checksums.txt before it is used.

  Usage:
    powershell -ExecutionPolicy Bypass -File install-windows.ps1
    powershell -ExecutionPolicy Bypass -File install-windows.ps1 -NoOpencode -NoPlugin
    powershell -ExecutionPolicy Bypass -File install-windows.ps1 -Uninstall
#>
[CmdletBinding()]
param(
  [string]$Dest    = $(if ($env:OUC_WARP_DEST)    { $env:OUC_WARP_DEST }    else { Join-Path $env:LOCALAPPDATA 'opencode-unlimited-warp' }),
  [string]$Proxy   = $(if ($env:OUC_WARP_PROXY)   { $env:OUC_WARP_PROXY }   else { 'http://127.0.0.1:8789' }),
  [string]$Version = $(if ($env:OUC_WARP_VERSION) { $env:OUC_WARP_VERSION } else { 'v0.4.0' }),
  [string]$Repo    = 'Deury08/warp-minimal',
  [string]$Backend = 'minimal',
  [switch]$NoOpencode,
  [switch]$NoPlugin,
  [switch]$NoEnv,
  [switch]$Autostart,
  [switch]$Uninstall
)

$Backend = $Backend.ToLowerInvariant()
if ($Backend -notin @('minimal','usque')) { throw "unsupported backend: $Backend (minimal|usque)" }
if ($Backend -eq 'usque') {
  if ($Repo -eq 'Deury08/warp-minimal') { $Repo = 'Diniboy1123/usque' }
  if ($Version -eq 'v0.4.0') { $Version = 'v4.2.1' }
}
$BinName = if ($Backend -eq 'usque') { 'usque.exe' } else { 'warp-minimal.exe' }
$RunName = [IO.Path]::GetFileNameWithoutExtension($BinName)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

$Port = if ($Proxy -match ':(\d+)') { [int]$Matches[1] } else { 8789 }
$Proxy = "http://127.0.0.1:$Port"

function Write-Section([string]$Text) { Write-Host "`n  [$Text]" -ForegroundColor Cyan }
function Write-Ok([string]$Text)      { Write-Host "    [ok] $Text" -ForegroundColor Green }
function Write-Warn2([string]$Text)   { Write-Host "    [!]  $Text" -ForegroundColor Yellow }
function Write-Bad([string]$Text)     { Write-Host "    [x]  $Text" -ForegroundColor Red }

function Get-WarpArch {
  $a = $env:PROCESSOR_ARCHITECTURE
  if ($env:PROCESSOR_ARCHITEW6432) { $a = $env:PROCESSOR_ARCHITEW6432 }
  switch ($a) {
    'AMD64' { return 'amd64' }
    'ARM64' { return 'arm64' }
    default { throw "unsupported architecture: $a (amd64/arm64 only)" }
  }
}

function Get-Sha256([string]$Path) {
  (Get-FileHash -Path $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Stop-Lane {
  $bin = Join-Path $Dest 'bin\warp-minimal.exe'
  $pidFile = Join-Path $Dest 'run\warp-minimal.pid'
  if (Test-Path $pidFile) {
    $p = Get-Content $pidFile -ErrorAction SilentlyContinue
    if ($p) { Stop-Process -Id $p -Force -ErrorAction SilentlyContinue }
  }
  Get-Process -Name 'warp-minimal' -ErrorAction SilentlyContinue |
    Where-Object { $_.Path -eq $bin } |
    ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
  Remove-Item $pidFile, (Join-Path $Dest 'run\guard.pid') -ErrorAction SilentlyContinue
}

function Test-Health {
  try {
    $r = Invoke-WebRequest -UseBasicParsing -Uri "$Proxy/health" -TimeoutSec 2
    $j = $r.Content | ConvertFrom-Json
    return ([int]$j.healthy -gt 0)
  } catch { return $false }
}

function Install-Plugin {
  if ($NoPlugin) { Write-Warn2 'plugin skipped (-NoPlugin)'; return }
  $cfgRoot = Join-Path $env:USERPROFILE '.config\opencode'
  $plugins = Join-Path $cfgRoot 'plugins'
  New-Item -ItemType Directory -Force -Path $plugins | Out-Null

  $ver = ''
  if (-not $NoOpencode) {
    try { $ver = (& opencode --version 2>$null | Select-Object -First 1) } catch { $ver = '' }
  }
  $major = 1
  if ($ver -match '(\d+)') { $major = [int]$Matches[1] }

  $srcV1 = Join-Path $PSScriptRoot 'plugin\opencode-unlimited-lane\index.ts'
  $srcV2 = Join-Path $PSScriptRoot 'plugin\opencode-warp-retry'

  if ($major -ge 2 -and (Test-Path $srcV2)) {
    $dst = Join-Path $plugins 'opencode-warp-retry'
    Remove-Item $dst -Recurse -Force -ErrorAction SilentlyContinue
    Copy-Item $srcV2 $dst -Recurse -Force
    Write-Ok "v2 retry plugin -> $dst"
  } elseif (Test-Path $srcV1) {
    Copy-Item $srcV1 (Join-Path $plugins 'opencode-unlimited-lane.ts') -Force
    Write-Ok "v1 lane plugin -> $plugins\opencode-unlimited-lane.ts"
  } else {
    Write-Warn2 'plugin sources not found next to installer'
    return
  }

  foreach ($name in @('opencode.json', 'opencode.jsonc')) {
    $cfg = Join-Path $cfgRoot $name
    if (-not (Test-Path $cfg)) { continue }
    if ($name -like '*.jsonc') { Write-Warn2 "config $name has comments — edit compaction.auto manually"; break }
    try {
      $obj = Get-Content $cfg -Raw | ConvertFrom-Json
      $hasCompaction = $null -ne $obj.compaction
      if ($major -ge 2) {
        if (-not $hasCompaction) { $obj | Add-Member -NotePropertyName compaction -NotePropertyValue ([pscustomobject]@{ auto = $true }) }
        elseif ($null -eq $obj.compaction.auto) { $obj.compaction | Add-Member -NotePropertyName auto -NotePropertyValue $true }
      } else {
        if (-not $hasCompaction) { $obj | Add-Member -NotePropertyName compaction -NotePropertyValue ([pscustomobject]@{ auto = $true }) }
        elseif ($null -eq $obj.compaction.auto) { $obj.compaction | Add-Member -NotePropertyName auto -NotePropertyValue $true }
        if ($obj.PSObject.Properties.Name -contains 'plugin') { $obj.PSObject.Properties.Remove('plugin') }
      }
      [IO.File]::WriteAllText($cfg, ($obj | ConvertTo-Json -Depth 50), (New-Object Text.UTF8Encoding($false)))
      Write-Ok "config updated: $cfg"
    } catch {
      Write-Warn2 "config patch failed ($name): $($_.Exception.Message)"
    }
    break
  }
}

function Set-UserEnv {
  if ($NoEnv) { Write-Warn2 'proxy env skipped (-NoEnv)'; return }
  $noProxy = 'localhost,127.0.0.1,::1,api.github.com,github.com,raw.githubusercontent.com,codeload.github.com,registry.npmjs.org,registry.npmjs.com,npmjs.org,pypi.org,files.pythonhosted.org,proxy.golang.org,sum.golang.org'
  foreach ($k in @('HTTP_PROXY','HTTPS_PROXY','ALL_PROXY','http_proxy','https_proxy','all_proxy')) {
    [Environment]::SetEnvironmentVariable($k, $Proxy, 'User')
    Set-Item -Path "Env:$k" -Value $Proxy
  }
  foreach ($k in @('NO_PROXY','no_proxy')) {
    [Environment]::SetEnvironmentVariable($k, $noProxy, 'User')
    Set-Item -Path "Env:$k" -Value $noProxy
  }
  Write-Ok "user env: proxy -> $Proxy (NO_PROXY keeps GitHub/npm direct)"
}

function New-Launchers {
  $binDir = Join-Path $Dest 'bin'
  $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  $cmds = @{
    'oc-start.cmd'   = "@`"$ps`" -NoProfile -ExecutionPolicy Bypass -File `"$Dest\scripts\start.ps1`""
    'oc-stop.cmd'    = "@`"$ps`" -NoProfile -ExecutionPolicy Bypass -File `"$Dest\scripts\stop.ps1`""
    'oc-status.cmd'  = "@`"$ps`" -NoProfile -ExecutionPolicy Bypass -File `"$Dest\scripts\status.ps1`""
    'oc-doctor.cmd'  = "@`"$ps`" -NoProfile -ExecutionPolicy Bypass -File `"$Dest\scripts\doctor.ps1`""
    'oc.cmd'         = "@`"$ps`" -NoProfile -ExecutionPolicy Bypass -File `"$Dest\scripts\start.ps1`" -Quiet`r`n@opencode %*"
  }
  foreach ($k in $cmds.Keys) {
    Set-Content -Path (Join-Path $binDir $k) -Value $cmds[$k] -Encoding ASCII
  }

  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  if ($userPath -notlike "*$binDir*") {
    $newPath = if ($userPath) { "$userPath;$binDir" } else { $binDir }
    [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
    Write-Ok "PATH += $binDir"
  } else {
    Write-Ok "PATH already has $binDir"
  }
}

# ------------------------------------------------------------------ uninstall
if ($Uninstall) {
  Write-Section 'Uninstall'
  Stop-Lane
  schtasks /Delete /TN 'opencode-unlimited-warp' /F 2>$null | Out-Null
  $plugins = Join-Path $env:USERPROFILE '.config\opencode\plugins'
  Remove-Item (Join-Path $plugins 'opencode-unlimited-lane.ts') -Force -ErrorAction SilentlyContinue
  Remove-Item (Join-Path $plugins 'opencode-warp-retry') -Recurse -Force -ErrorAction SilentlyContinue
  $binDir = Join-Path $Dest 'bin'
  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  if ($userPath) {
    $clean = ($userPath -split ';' | Where-Object { $_ -and $_ -ne $binDir }) -join ';'
    [Environment]::SetEnvironmentVariable('Path', $clean, 'User')
  }
  if (-not $NoEnv) {
    foreach ($k in @('HTTP_PROXY','HTTPS_PROXY','ALL_PROXY','http_proxy','https_proxy','all_proxy','NO_PROXY','no_proxy')) {
      [Environment]::SetEnvironmentVariable($k, $null, 'User')
    }
  }
  Remove-Item $Dest -Recurse -Force -ErrorAction SilentlyContinue
  Write-Ok "removed $Dest"
  return
}

# ------------------------------------------------------------------ install
Write-Host "`n  OPENCODE UNLIMITED  ·  WARP LANE  (Windows)" -ForegroundColor Cyan
Write-Host "  no-admin · no-TUN · userspace MASQUE`n" -ForegroundColor DarkGray

Write-Section 'Environment'
$arch = Get-WarpArch
Write-Ok "windows/$arch"
Write-Ok "powershell $($PSVersionTable.PSVersion)"
if (-not (Get-Command tar -ErrorAction SilentlyContinue) -and -not (Get-Command Expand-Archive -ErrorAction SilentlyContinue)) {
  throw 'tar/Expand-Archive missing — Windows 10 1803+ required'
}

$oc = $null
if (-not $NoOpencode) {
  $cmd = Get-Command opencode -ErrorAction SilentlyContinue
  if ($cmd) { $oc = $cmd.Source; Write-Ok "opencode: $oc" }
  else { Write-Warn2 'opencode not on PATH — install it first: npm i -g opencode-ai' }
}

Write-Section 'Runtime files'
foreach ($d in @('bin','scripts','etc','logs','run','plugin')) {
  New-Item -ItemType Directory -Force -Path (Join-Path $Dest $d) | Out-Null
}

$assetVer = if ($Backend -eq "usque") { $Version -replace "^v","" } else { $Version }
$asset = "{0}_{1}_windows_{2}.zip" -f ($BinName -replace "\.exe$",""), $assetVer, $arch
$base  = "https://github.com/$Repo/releases/download/$Version"
$tmp   = Join-Path $env:TEMP ("ouc-wm-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

try {
  Write-Host "    ... downloading $asset"
  Invoke-WebRequest -UseBasicParsing -Uri "$base/checksums.txt" -OutFile (Join-Path $tmp 'checksums.txt')
  Invoke-WebRequest -UseBasicParsing -Uri "$base/$asset"          -OutFile (Join-Path $tmp 'pkg.zip')

  $want = (Get-Content (Join-Path $tmp 'checksums.txt') |
    Where-Object { $_ -match [regex]::Escape($asset) } |
    ForEach-Object { ($_ -split '\s+')[0] } |
    Select-Object -First 1)
  if (-not $want) { throw "checksum entry for $asset not found" }
  $got = Get-Sha256 (Join-Path $tmp 'pkg.zip')
  if ($want.ToLowerInvariant() -ne $got) { throw "checksum mismatch for $asset" }
  Write-Ok 'checksum verified'

  Expand-Archive -Path (Join-Path $tmp 'pkg.zip') -DestinationPath (Join-Path $tmp 'x') -Force
  $exe = Get-ChildItem (Join-Path $tmp 'x') -Recurse -Filter $BinName | Select-Object -First 1
  if (-not $exe) { throw 'warp-minimal.exe not found in archive' }
  Copy-Item $exe.FullName (Join-Path $Dest "bin\$BinName") -Force
  Write-Ok "$BinName -> $Dest\bin"
} finally {
  Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

$cfg = [ordered]@{
  listen    = "127.0.0.1:$Port"
  pool_size = 2
  stack     = 'ipv6'
  log_path  = (Join-Path $Dest "logs\$RunName.log")
}
[IO.File]::WriteAllText((Join-Path $Dest 'config.json'), ($cfg | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))
Write-Ok "config.json (listen 127.0.0.1:$Port)"
$Backend | Set-Content -Path (Join-Path $Dest "backend") -Encoding ASCII

# runtime helper scripts (self-contained; no repo needed after install)
$scripts = Join-Path $Dest 'scripts'
Set-Content -Path (Join-Path $scripts 'start.ps1') -Encoding UTF8 -Value @"
param([switch]`$Quiet)
`$ErrorActionPreference = 'SilentlyContinue'
`$Dest  = '$Dest'
`$Proxy = '$Proxy'
`$bin   = Join-Path `$Dest 'bin\warp-minimal.exe'
`$cfg   = Join-Path `$Dest 'config.json'
if (-not (Test-Path `$bin)) { Write-Host 'warp-minimal.exe missing'; exit 1 }
try { `$h = Invoke-WebRequest -UseBasicParsing -Uri "`$Proxy/health" -TimeoutSec 2; if ((`$h.Content | ConvertFrom-Json).healthy -gt 0) { if (-not `$Quiet) { Write-Host 'lane already up' }; exit 0 } } catch {}
Get-Process -Name 'warp-minimal' | Where-Object { `$_.Path -eq `$bin } | Stop-Process -Force
`$p = Start-Process -FilePath `$bin -ArgumentList @('-config', `$cfg) -WindowStyle Hidden -PassThru ``
      -RedirectStandardOutput (Join-Path `$Dest 'logs\stdout.log') ``
      -RedirectStandardError  (Join-Path `$Dest 'logs\stderr.log')
Set-Content -Path (Join-Path `$Dest 'run\warp-minimal.pid') -Value `$p.Id
for (`$i = 0; `$i -lt 30; `$i++) {
  Start-Sleep -Milliseconds 700
  try { `$h = Invoke-WebRequest -UseBasicParsing -Uri "`$Proxy/health" -TimeoutSec 2
        if ((`$h.Content | ConvertFrom-Json).healthy -gt 0) { if (-not `$Quiet) { Write-Host 'lane up' }; exit 0 } } catch {}
}
Write-Host 'lane start timed out — see logs'
exit 1
"@

Set-Content -Path (Join-Path $scripts 'stop.ps1') -Encoding UTF8 -Value @"
`$ErrorActionPreference = 'SilentlyContinue'
`$Dest = '$Dest'
`$bin  = Join-Path `$Dest 'bin\warp-minimal.exe'
Get-Process -Name 'warp-minimal' | Where-Object { `$_.Path -eq `$bin } | Stop-Process -Force
Remove-Item (Join-Path `$Dest 'run\warp-minimal.pid') -Force
Write-Host 'lane stopped'
"@

Set-Content -Path (Join-Path $scripts 'status.ps1') -Encoding UTF8 -Value @"
`$ErrorActionPreference = 'SilentlyContinue'
try { (Invoke-WebRequest -UseBasicParsing -Uri '$Proxy/health' -TimeoutSec 3).Content } catch { Write-Host 'lane down' }
"@

Set-Content -Path (Join-Path $scripts 'doctor.ps1') -Encoding UTF8 -Value @"
`$ErrorActionPreference = 'SilentlyContinue'
`$Dest  = '$Dest'
`$Proxy = '$Proxy'
Write-Host "dest:  `$Dest"
Write-Host "proxy: `$Proxy"
`$bin = Join-Path `$Dest 'bin\warp-minimal.exe'
if (Test-Path `$bin) { Write-Host "binary: `$bin"; & `$bin -version } else { Write-Host 'binary: MISSING' }
try { `$h = Invoke-WebRequest -UseBasicParsing -Uri "`$Proxy/health" -TimeoutSec 3; Write-Host "health: `$(`$h.Content)" } catch { Write-Host 'health: DOWN' }
try { `$t = Invoke-WebRequest -UseBasicParsing -Uri 'https://www.cloudflare.com/cdn-cgi/trace' -Proxy `$Proxy -TimeoutSec 15
      (`$t.Content -split "``n" | Where-Object { `$_ -match '^(ip|warp)=' }) -join ' ' } catch { Write-Host 'trace: FAIL' }
"@

Write-Section 'Tunnel'
Stop-Lane
& (Join-Path $scripts 'start.ps1') -Quiet | Out-Null
if (Test-Health) {
  try {
    $t = Invoke-WebRequest -UseBasicParsing -Uri 'https://www.cloudflare.com/cdn-cgi/trace' -Proxy $Proxy -TimeoutSec 20
    $warp = ($t.Content -split "`n" | Where-Object { $_ -match '^warp=' })
    $ip   = ($t.Content -split "`n" | Where-Object { $_ -match '^ip=' })
    if ($warp -match 'on') { Write-Ok "egress via WARP: $ip" } else { Write-Warn2 "egress: $ip $warp" }
  } catch { Write-Warn2 'trace check failed (tunnel may still be warming up)' }
} else {
  Write-Warn2 "lane did not become healthy — run: $Dest\scripts\doctor.ps1"
}

Write-Section 'opencode'
Install-Plugin
Set-UserEnv
New-Launchers

if ($Autostart) {
  $tr = "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Dest\scripts\start.ps1`" -Quiet"
  schtasks /Create /SC ONLOGON /TN 'opencode-unlimited-warp' /TR $tr /F | Out-Null
  Write-Ok 'logon task created'
}

Set-Content -Path (Join-Path $Dest 'INSTALLED') -Value (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')

Write-Host "`n  READY  ·  warp lane installed" -ForegroundColor Green
Write-Host "    lane   : $Proxy (WARP egress)" -ForegroundColor DarkGray
Write-Host "    tools  : oc · oc-start · oc-stop · oc-status · oc-doctor" -ForegroundColor DarkGray
Write-Host "    run    : oc          (lane + opencode)" -ForegroundColor DarkGray
Write-Host "    uninst : powershell -ExecutionPolicy Bypass -File install-windows.ps1 -Uninstall`n" -ForegroundColor DarkGray
