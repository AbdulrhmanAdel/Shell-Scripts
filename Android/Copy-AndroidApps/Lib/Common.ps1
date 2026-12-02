function Find-Adb {
    if ($AdbPath) {
        if (Test-Path $AdbPath) { return (Resolve-Path $AdbPath).Path }
        throw "adb not found at '$AdbPath'."
    }
    $cmd = Get-Command adb -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidates = @(
        "$env:LOCALAPPDATA\platform-tools\adb.exe",
        "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe",
        "$env:LOCALAPPDATA\Microsoft\WinGet\Links\adb.exe",
        'C:\platform-tools\adb.exe',
        "$env:USERPROFILE\platform-tools\adb.exe"
    )
    $found = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($found) { return $found }
    $pkgDir = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Directory -Filter 'Google.PlatformTools*' -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($pkgDir) {
        $exe = Get-ChildItem $pkgDir.FullName -Recurse -Filter adb.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($exe) { return $exe.FullName }
    }
    return $null
}

function Invoke-Adb {

    $Serial = $args[0]
    $all = @()
    if ($Serial) { $all += @('-s', $Serial) }
    if ($args.Count -gt 1) { $all += @($args[1..($args.Count - 1)] | ForEach-Object { $_ }) }
    $out = & $script:Adb @all 2>&1
    return ($out | ForEach-Object { "$_".TrimEnd("`r") })
}

function Get-DeviceLabel([string]$Serial) {
    $brand = (Invoke-Adb $Serial shell getprop ro.product.manufacturer | Select-Object -First 1)
    $model = (Invoke-Adb $Serial shell getprop ro.product.model | Select-Object -First 1)
    $ver   = (Invoke-Adb $Serial shell getprop ro.build.version.release | Select-Object -First 1)
    return "$brand $model (Android $ver)"
}

function Get-Manufacturer([string]$Serial) {
    Invoke-Adb $Serial shell getprop ro.product.manufacturer | Select-Object -First 1
}

function Get-Packages([string]$Serial, [switch]$ThirdPartyOnly) {
    $a = @('shell', 'pm', 'list', 'packages')
    if ($ThirdPartyOnly) { $a += '-3' }
    Invoke-Adb $Serial @a |
        Where-Object { $_ -like 'package:*' } |
        ForEach-Object { $_.Substring(8).Trim() } |
        Sort-Object -Unique
}

function Get-PackageVersions([string]$Serial, [switch]$ThirdPartyOnly) {

    $a = @('shell', 'pm', 'list', 'packages', '--show-versioncode')
    if ($ThirdPartyOnly) { $a += '-3' }
    $h = @{}
    foreach ($line in (Invoke-Adb $Serial @a)) {
        if ($line -match '^package:(\S+)(?:\s+versionCode:(\d+))?') {
            $h[$Matches[1]] = if ($Matches[2]) { [int64]$Matches[2] } else { [int64]-1 }
        }
    }
    return $h
}

function Get-BrandRule([string]$Pkg, [switch]$SameBrand) {

    if ($script:BrandExceptions -contains $Pkg) { return $null }
    if ($script:ExcludeExact -contains $Pkg) { return "exact name '$Pkg'" }
    if ($SameBrand) { return $null }
    $pre = $script:BrandPrefixes | Where-Object { $Pkg.StartsWith($_) } | Select-Object -First 1
    if ($pre) { return "prefix '$pre'" }
    return $null
}

function Read-Choice([string]$Prompt, [int]$Max, [int]$Exclude = -1) {
    while ($true) {
        $r = Read-Host $Prompt
        $n = 0
        if ([int]::TryParse($r, [ref]$n) -and $n -ge 1 -and $n -le $Max -and $n -ne $Exclude) { return $n }
        Write-Host "  Invalid choice." -ForegroundColor Yellow
    }
}

function Resolve-Device([string]$v) {
    $d = $devices | Where-Object { "$($_.N)" -eq $v -or $_.Serial -eq $v } | Select-Object -First 1
    if (-not $d) { throw "No connected phone matches '$v'." }
    return $d.N
}

function Get-ApkPaths([string]$Serial, [string]$Pkg) {
    Invoke-Adb $Serial shell pm path $Pkg |
        Where-Object { $_ -like 'package:*' } |
        ForEach-Object { $_.Substring(8).Trim() }
}

function Select-Phone([string]$Title, [string]$Preset) {
    if ($Preset) { return $devices[(Resolve-Device $Preset) - 1] }
    if ($devices.Count -eq 1) { return $devices[0] }
    return $devices[(Read-Choice $Title $devices.Count) - 1]
}

function Select-Folder([string]$Title) {
    & "$Inputs/Folder-Picker.ps1" -Title $Title
}
