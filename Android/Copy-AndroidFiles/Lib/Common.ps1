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
        'C:\platform-tools\adb.exe',
        "$env:USERPROFILE\platform-tools\adb.exe"
    )
    return ($candidates | Where-Object { Test-Path $_ } | Select-Object -First 1)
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
    return "$brand $model"
}

function Resolve-Device([string]$v) {
    $d = $devices | Where-Object { "$($_.N)" -eq $v -or $_.Serial -eq $v } | Select-Object -First 1
    if (-not $d) { throw "No connected phone matches '$v'." }
    return $d.N
}

function Select-Folder([string]$Title) {
    & "$Inputs/Folder-Picker.ps1" -Title $Title
}
