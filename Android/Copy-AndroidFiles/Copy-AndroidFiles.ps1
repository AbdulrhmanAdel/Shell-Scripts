[CmdletBinding()]
param(
    [string]$AdbPath,
    [string]$Source,
    [string]$Target,
    [string[]]$Folders,
    [switch]$KeepExisting,
    [switch]$Yes
)

$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSVersion -lt [version]'7.4') {
    throw "PowerShell 7.4+ is required (this is $($PSVersionTable.PSVersion)). Older versions corrupt binary pipes."
}

$Platform = if ($IsWindows) { 'Windows' } else { 'Linux' }
$Inputs = Join-Path $PSScriptRoot "../../Platforms/$Platform/Commands/Inputs"
. "$PSScriptRoot/Lib/Common.ps1"
. "$PSScriptRoot/../../Shared/Modules/Menu.ps1"
. "$PSScriptRoot/Lib/Files.ps1"

$script:Adb = Find-Adb
if (-not $script:Adb) { throw 'adb not found. Run Copy-AndroidApps.ps1 once (it downloads it) or pass -AdbPath.' }
& $script:Adb start-server *> $null

$lines = Invoke-Adb $null devices | Select-Object -Skip 1 | Where-Object { $_ -match '\S' }
$lines | Where-Object { $_ -match '\s(unauthorized|offline)$' } | ForEach-Object {
    Write-Host "Device not ready: $_  -> unlock it and accept 'Allow USB debugging'." -ForegroundColor Yellow
}
$serials = @($lines | Where-Object { $_ -match '\sdevice$' } | ForEach-Object { ($_ -split '\s+')[0] })
if ($serials.Count -lt 1) { throw 'Need at least 1 authorized phone connected.' }

$devices = @()
for ($i = 0; $i -lt $serials.Count; $i++) {
    $devices += [pscustomobject]@{ N = $i + 1; Serial = $serials[$i]; Label = Get-DeviceLabel $serials[$i] }
}
Write-Host "`nConnected phones:" -ForegroundColor Cyan
$devices | ForEach-Object { Write-Host ("  [{0}] {1}  ({2})" -f $_.N, $_.Label, $_.Serial) }

$labels = @($devices | ForEach-Object { "$($_.Label)  ($($_.Serial))" })

Copy-Folders
