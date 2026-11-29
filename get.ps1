#Requires -Version 5.1
<#
  opencode-unlimited warp lane — one-line Windows bootstrap

    irm https://raw.githubusercontent.com/sagarxmodder/opencode-unlimited-termux/main/get.ps1 | iex

  Downloads the repo archive, then runs install-windows.ps1 from it so the
  installer can find its plugin sources. Everything runs in user scope; no
  admin, no TUN, no system-wide changes.

  Pass installer flags through $env:OUC_ARGS, for example:
    $env:OUC_ARGS = '-NoPlugin -NoOpencode'; irm ... | iex
#>
$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

$Repo   = if ($env:OUC_REPO)   { $env:OUC_REPO }   else { 'sagarxmodder/opencode-unlimited-termux' }
$Branch = if ($env:OUC_BRANCH) { $env:OUC_BRANCH } else { 'main' }

function Say([string]$Text) { Write-Host "  $Text" }
function Die([string]$Text) { Write-Host "  x $Text" -ForegroundColor Red; exit 1 }

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("ouc-lane-" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

try {
  $zip = Join-Path $tmp 'repo.zip'
  $url = "https://codeload.github.com/$Repo/zip/refs/heads/$Branch"
  Say "fetching $Repo@$Branch"
  try {
    Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
  } catch {
    Die "download failed ($($_.Exception.Message)) - check network/proxy, or: git clone https://github.com/$Repo"
  }

  $src = Join-Path $tmp 'src'
  try {
    Expand-Archive -Path $zip -DestinationPath $src -Force
  } catch {
    Die "extract failed ($($_.Exception.Message))"
  }

  $installer = Get-ChildItem $src -Recurse -Filter 'install-windows.ps1' -File |
               Select-Object -First 1
  if (-not $installer) { Die 'installer not found in archive' }

  $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$($installer.FullName)`"")
  if ($env:OUC_ARGS) { $argList += ($env:OUC_ARGS -split '\s+' | Where-Object { $_ }) }

  Say "running $($installer.Name)"
  $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -NoNewWindow -Wait -PassThru
  exit $p.ExitCode
}
finally {
  Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
