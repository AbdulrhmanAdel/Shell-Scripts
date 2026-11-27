[CmdletBinding()]
param(
    [string]$AdbPath,
    [ValidateSet('Copy', 'Backup', 'Restore')][string]$Mode,
    [switch]$NoAutoTap,
    [switch]$KeepPlayProtectScan,
    [string]$Source,
    [string]$Target,
    [switch]$Yes
)

$TapTextRegex   = '^\s*(install|install anyway|continue installation|continue|allow|ok|تثبيت|متابعة|السماح|سماح|موافق)\s*$'
$TapPackageRegex = 'installer|security|permission|safecenter|com\.miui|com\.oplus|com\.coloros|com\.heytap|com\.vivo|com\.bbk|com\.huawei|com\.hihonor|com\.samsung'

$ErrorActionPreference = 'Stop'

$BrandPrefixes = @(
    'com.samsung.', 'com.sec.', 'com.sem.', 'com.knox', 'com.osp.', 'com.skms.',
    'com.miui.', 'com.xiaomi.', 'com.mi.', 'com.mipay.',
    'com.huawei.', 'com.hihonor.', 'com.honor.',
    'com.oppo.', 'com.coloros.', 'com.heytap.', 'com.oplus.', 'com.nearme.',
    'com.oneplus.', 'com.realme.', 'com.vivo.', 'com.bbk.', 'com.iqoo.',
    'com.motorola.', 'com.lenovo.', 'com.lge.', 'com.sonymobile.', 'com.sony.',
    'com.asus.', 'com.nothing.', 'com.transsion.', 'com.tecno.', 'com.infinix.',
    'com.itel.', 'com.zte.', 'com.nubia.', 'com.nokia.', 'com.hmdglobal.'
)

$BrandExceptions = @(
    'com.huawei.smarthome',
    'com.xiaomi.wearable'
)

$ExcludeExact = @(
    'com.facebook.appmanager', 'com.facebook.services', 'com.facebook.system'
)

$Root = $PSScriptRoot
$Platform = if ($IsWindows -or $env:OS -eq 'Windows_NT') { 'Windows' } else { 'Linux' }
$Inputs = Join-Path $PSScriptRoot "../../Platforms/$Platform/Commands/Inputs"
. "$PSScriptRoot/Lib/Common.ps1"
. "$PSScriptRoot/Lib/Install.ps1"
. "$PSScriptRoot/Lib/Copy.ps1"
. "$PSScriptRoot/Lib/Backup.ps1"
. "$PSScriptRoot/Lib/Restore.ps1"

$script:Adb = Find-Adb
if (-not $script:Adb) {
    Write-Host 'adb (Android Platform Tools) was not found.' -ForegroundColor Yellow
    $ans = Read-Host "Download it from Google now into $env:LOCALAPPDATA\platform-tools ? [Y/n]"
    if ($ans -match '^(n|no)$') { throw 'adb is required. Install Platform Tools or pass -AdbPath.' }
    $zip = Join-Path ([IO.Path]::GetTempPath()) ("platform-tools_" + [guid]::NewGuid().ToString('N') + '.zip')
    try {
        Write-Host 'Downloading platform-tools from dl.google.com ...'
        Invoke-WebRequest -Uri 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip' -OutFile $zip -UseBasicParsing

        Expand-Archive -Path $zip -DestinationPath $env:LOCALAPPDATA -Force
    } finally {
        Remove-Item $zip -Force -ErrorAction SilentlyContinue
    }
    $script:Adb = Find-Adb
    if (-not $script:Adb) { throw 'adb still not found after download. Pass -AdbPath.' }
}
Write-Host "Using adb: $script:Adb" -ForegroundColor DarkGray
& $script:Adb start-server *> $null

$lines = Invoke-Adb $null devices | Select-Object -Skip 1 | Where-Object { $_ -match '\S' }
$unauth = $lines | Where-Object { $_ -match '\s(unauthorized|offline)$' }
foreach ($u in $unauth) {
    Write-Host "Device not ready: $u  -> unlock the phone and accept the 'Allow USB debugging' prompt." -ForegroundColor Yellow
}
$serials = @($lines | Where-Object { $_ -match '\sdevice$' } | ForEach-Object { ($_ -split '\s+')[0] })
if ($serials.Count -lt 1) { throw 'Need at least 1 authorized phone connected. Check cables, USB debugging, and the authorization prompt.' }

$devices = @()
for ($i = 0; $i -lt $serials.Count; $i++) {
    $devices += [pscustomobject]@{ N = $i + 1; Serial = $serials[$i]; Label = Get-DeviceLabel $serials[$i] }
}
Write-Host "`nConnected phones:" -ForegroundColor Cyan
$devices | ForEach-Object { Write-Host ("  [{0}] {1}  ({2})" -f $_.N, $_.Label, $_.Serial) }

if (-not $Mode -and $Source -and $Target) { $Mode = 'Copy' }
if (-not $Mode) {
    $choice = & "$Inputs/Single-Options-Selector.ps1" -Title 'What do you want to do?' -Options @(
        @{ Key = 'Copy apps from one phone to another'; Value = 'Copy' },
        @{ Key = 'Back up apps to a folder on this computer'; Value = 'Backup' },
        @{ Key = 'Install backed up apps from a folder on this computer'; Value = 'Restore' }
    )
    if (-not $choice) { return }
    $Mode = $choice
}

switch ($Mode) {
    'Backup' { Backup-Apps }
    'Restore' { Restore-Apps }
    default { Copy-Apps }
}
