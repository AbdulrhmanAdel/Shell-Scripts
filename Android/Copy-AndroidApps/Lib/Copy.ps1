function Copy-Apps {
    if ($devices.Count -lt 2) {
        throw "Need 2 authorized phones connected, found $($devices.Count). Check cables, USB debugging, and the authorization prompt."
    }
    $srcN = if ($Source) { Resolve-Device $Source } else { Read-Choice "`nPick SOURCE phone (copy FROM)" $devices.Count }
    $dstN = if ($Target) { Resolve-Device $Target } else { Read-Choice 'Pick TARGET phone (install TO)' $devices.Count $srcN }
    if ($srcN -eq $dstN) { throw 'Source and target must be different phones.' }
    $src = $devices[$srcN - 1]
    $dst = $devices[$dstN - 1]
    Write-Host "`nSource: $($src.Label)`nTarget: $($dst.Label)" -ForegroundColor Cyan

    $sameBrand = (Get-Manufacturer $src.Serial) -eq (Get-Manufacturer $dst.Serial)

    $srcVer  = Get-PackageVersions $src.Serial -ThirdPartyOnly
    $dstVer  = Get-PackageVersions $dst.Serial
    $srcApps = @($srcVer.Keys | Sort-Object)

    $skippedBrand = @(); $upToDate = @(); $apps = @(); $action = @{}
    foreach ($p in $srcApps) {
        $rule = Get-BrandRule $p -SameBrand:$sameBrand
        if ($rule) { $skippedBrand += [pscustomobject]@{ Package = $p; 'Detected by' = $rule }; continue }
        if (-not $dstVer.ContainsKey($p)) {
            $action[$p] = 'new'
        } elseif ($srcVer[$p] -ge 0 -and $dstVer[$p] -ge 0 -and $srcVer[$p] -gt $dstVer[$p]) {
            $action[$p] = "update v$($dstVer[$p]) -> v$($srcVer[$p])"
        } else {
            $upToDate += $p; continue
        }
        $apps += $p
    }

    Write-Host ("`nUser apps on source: {0} | brand apps skipped: {1} | already up to date on target: {2}" -f `
        $srcApps.Count, $skippedBrand.Count, $upToDate.Count) -ForegroundColor DarkGray

    if ($skippedBrand.Count) {
        Write-Host "`nSkipped brand apps (package name matched the brand list at the top of this script):" -ForegroundColor Cyan
        $skippedBrand | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
    }

    if ($apps.Count -eq 0) { Write-Host 'Nothing to copy or update.' -ForegroundColor Green; return }

    $newCount = @($apps | Where-Object { $action[$_] -eq 'new' }).Count
    Write-Host "`nApps to install: $newCount new, $($apps.Count - $newCount) update" -ForegroundColor Cyan
    for ($i = 0; $i -lt $apps.Count; $i++) { Write-Host ("  [{0,3}] {1}  ({2})" -f ($i + 1), $apps[$i], $action[$apps[$i]]) }

    $skip = if ($Yes) { '' } else { Read-Host "`nNumbers to SKIP (e.g. 2,5,9-12), Enter = copy all, q = quit" }
    if ($skip -match '^\s*q') { return }
    if ($skip -match '\d') {
        $drop = @()
        foreach ($part in ($skip -split '[,\s]+' | Where-Object { $_ })) {
            if ($part -match '^(\d+)-(\d+)$') { $drop += [int]$Matches[1]..[int]$Matches[2] }
            elseif ($part -match '^\d+$') { $drop += [int]$part }
        }
        $apps = @(for ($i = 0; $i -lt $apps.Count; $i++) { if ($drop -notcontains ($i + 1)) { $apps[$i] } })
    }
    Write-Host "`nCopying $($apps.Count) app(s)..." -ForegroundColor Cyan

    $pull = {
        param($pkg, $dir)
        $paths = @(Get-ApkPaths $src.Serial $pkg)
        if ($paths.Count -eq 0) { throw 'could not get APK path' }
        foreach ($p in $paths) {
            $local = Join-Path $dir ([IO.Path]::GetFileName($p))
            $r = Invoke-Adb $src.Serial pull $p $local
            if (-not (Test-Path $local)) { throw "pull failed: $($r -join ' ')" }
        }
        Get-ChildItem $dir -Filter *.apk | Select-Object -ExpandProperty FullName
    }.GetNewClosure()

    Install-Batch $dst.Serial $apps $pull $action
}
