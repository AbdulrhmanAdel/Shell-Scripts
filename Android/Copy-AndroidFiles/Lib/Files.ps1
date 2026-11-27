$ExcludePatterns = @('.thumbnails', '.trash', '.Trash', '.Trash-*', '.trashed-*', 'LOST.DIR')

$NeverCopy = @('Android')

function ConvertTo-ShQuoted([string]$s) { "'" + ($s -replace "'", "'\''") + "'" }

function Format-Size([double]$kb) {
    if ($kb -ge 1GB / 1KB) { return '{0:N1} GB' -f ($kb / 1MB) }
    if ($kb -ge 1MB / 1KB) { return '{0:N0} MB' -f ($kb / 1KB) }
    return '{0:N0} KB' -f $kb
}

function Get-StorageKB([string]$Serial) {

    $line = Invoke-Adb $Serial shell df -k /sdcard | Select-Object -Last 1
    $f = $line -split '\s+'
    return @{ Used = [int64]$f[2]; Free = [int64]$f[3] }
}

function Get-LocalKB([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return [int64]0 }
    $sum = (Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    return [int64]($sum / 1KB)
}

function Get-DestUsedKB([string]$Name) {
    if ($toPC) { return Get-LocalKB (Join-Path $destDir $Name) }
    return (Get-StorageKB $dst.Serial).Used
}

function Copy-Folders {
    $keep = [bool]$KeepExisting
    if (-not $KeepExisting -and -not $Yes) {
        $m = Show-Menu -Title 'If a file already exists on the target:' -Items @('Overwrite all', 'No overwrite (keep existing)')
        if ($null -eq $m) { $keep = (Read-Host 'Overwrite existing files? [Y/n]') -match '^(n|no)$' }
        elseif ($m.Quit) { return } else { $keep = $m.Index -eq 1 }
    }
    $toPC = $false
    if ($Source) { $srcN = Resolve-Device $Source }
    elseif ($devices.Count -eq 1) { $srcN = 1 }
    else {
        $m = Show-Menu -Title 'Pick SOURCE phone (copy FROM):' -Items $labels
        if ($null -eq $m) { $srcN = Read-Choice "`nPick SOURCE phone (copy FROM)" $devices.Count }
        elseif ($m.Quit) { return } else { $srcN = $m.Index + 1 }
    }
    if ($Target) { $dstN = Resolve-Device $Target }
    elseif ($devices.Count -lt 2) { $toPC = $true }
    else {
        $m = Show-Menu -Title 'Pick TARGET (copy TO):' -Items ($labels + 'This computer (pick a folder)') -Disabled ($srcN - 1)
        if ($null -eq $m) {
            Write-Host "  [$($devices.Count + 1)] This computer (pick a folder)"
            $n = Read-Choice 'Pick TARGET (copy TO)' ($devices.Count + 1) $srcN
            if ($n -gt $devices.Count) { $toPC = $true } else { $dstN = $n }
        }
        elseif ($m.Quit) { return }
        elseif ($m.Index -ge $devices.Count) { $toPC = $true }
        else { $dstN = $m.Index + 1 }
    }
    $src = $devices[$srcN - 1]
    if ($toPC) {
        $destDir = Select-Folder 'Folder to copy into'
        if (-not $destDir) { return }
        $localTar = (Get-Command tar -ErrorAction Stop).Source
        $dst = [pscustomobject]@{ Label = "This computer ($destDir)"; Serial = $null }
    } else {
        if ($srcN -eq $dstN) { throw 'Source and target must be different phones.' }
        $dst = $devices[$dstN - 1]
    }
    Write-Host "`nSource: $($src.Label)`nTarget: $($dst.Label)" -ForegroundColor Cyan

    Write-Host "`nMeasuring folders on source (can take a minute)..." -ForegroundColor DarkGray
    $raw = Invoke-Adb $src.Serial shell 'cd /sdcard && for d in */; do d=${d%/}; [ -d "$d" ] && echo "$(du -sk "$d" 2>/dev/null | cut -f1)|$d"; done'
    $all = @($raw | Where-Object { $_ -match '^\d+\|' } | ForEach-Object {
        $kb, $name = $_ -split '\|', 2
        [pscustomobject]@{ Name = $name; KB = [int64]$kb }
    } | Where-Object { $NeverCopy -notcontains $_.Name -and -not $_.Name.StartsWith('.') } | Sort-Object KB -Descending)

    if ($Folders) {
        $missing = $Folders | Where-Object { $all.Name -notcontains $_ }
        if ($missing) { throw "Folder(s) not found on source: $($missing -join ', ')" }
        $sel = @($all | Where-Object { $Folders -contains $_.Name })
    } elseif ($Yes) {
        $sel = $all
    } else {
        Write-Host "  (never copied: $($NeverCopy -join ', '), hidden folders; skipped inside: $($ExcludePatterns -join ' '))" -ForegroundColor DarkGray
        $items = @($all | ForEach-Object { '{0,-30} {1,10}' -f $_.Name, (Format-Size $_.KB) })
        $sizes = @($all | ForEach-Object { $_.KB })
        $footer = { param($s) $t = 0; $c = 0; for ($i = 0; $i -lt $s.Count; $i++) { if ($s[$i]) { $t += $sizes[$i]; $c++ } }; "  Selected: $c folder(s), $(Format-Size $t)" }
        $m = Show-Menu -Title 'Folders to copy (internal storage):' -Items $items -Multi -SelectAll -Checked ([bool[]]::new($all.Count)) -Footer $footer
        if ($null -ne $m) {
            if ($m.Quit) { return }
            $sel = @($m.Indices | ForEach-Object { $all[$_] })
        } else {

        Write-Host "`nFolders on source (internal storage):" -ForegroundColor Cyan
        for ($i = 0; $i -lt $all.Count; $i++) { Write-Host ("  [{0,2}] {1,-28} {2,10}" -f ($i + 1), $all[$i].Name, (Format-Size $all[$i].KB)) }
        $pick = Read-Host "`nNumbers to COPY (e.g. 1,3,5-7), Enter = all, q = quit"
        if ($pick -match '^\s*q') { return }
        if ($pick -match '\d') {
            $want = @()
            foreach ($part in ($pick -split '[,\s]+' | Where-Object { $_ })) {
                if ($part -match '^(\d+)-(\d+)$') { $want += [int]$Matches[1]..[int]$Matches[2] }
                elseif ($part -match '^\d+$') { $want += [int]$part }
            }
            $sel = @(for ($i = 0; $i -lt $all.Count; $i++) { if ($want -contains ($i + 1)) { $all[$i] } })
        } else { $sel = $all }
        }
    }
    if ($sel.Count -eq 0) { Write-Host 'Nothing selected (check folders with Space before pressing Enter).'; return }

    $needKB = ($sel | Measure-Object KB -Sum).Sum
    $free = if ($toPC) { [int64]([IO.DriveInfo]::new($destDir).AvailableFreeSpace / 1KB) } else { (Get-StorageKB $dst.Serial).Free }
    Write-Host ("`nSelected: {0} folder(s), {1}. Free on target: {2}." -f $sel.Count, (Format-Size $needKB), (Format-Size $free)) -ForegroundColor Cyan
    if ($needKB -gt ($free - 1GB / 1KB)) {
        throw 'Not enough free space on the target (keeping 1 GB spare). Pick fewer folders.'
    }
    Write-Host ($(if ($keep) { 'Mode: keep existing files on target (no overwrite).' } else { 'Mode: OVERWRITE files that already exist at the same path on target.' })) -ForegroundColor DarkGray
    if (-not $Yes) {
        $go = Read-Host 'Start copying? [Y/n]'
        if ($go -match '^(n|no)$') { return }
    }

    $exclude = ($ExcludePatterns | ForEach-Object { '--exclude=' + (ConvertTo-ShQuoted $_) }) -join ' '
    $xflags  = if ($keep) { '-xkf' } else { '-xf' }
    $errFile = '/data/local/tmp/__copyfiles_err.txt'
    $results = @()

    foreach ($f in $sel) {
        $q = ConvertTo-ShQuoted $f.Name
        Write-Host ("`n== {0} ({1}) ==" -f $f.Name, (Format-Size $f.KB)) -ForegroundColor Cyan
        $srcCmd = "cd /sdcard && tar -cf - $exclude $q 2>$errFile"
        $dstCmd = "rm -f $errFile; tar $xflags - -C /sdcard 2>$errFile"
        $before = Get-DestUsedKB $f.Name
        $sw = [Diagnostics.Stopwatch]::StartNew()

        $job = if ($toPC) {
            Start-ThreadJob -ScriptBlock {
                param($adb, $s, $sc, $tar, $fl, $dir)
                & $adb -s $s exec-out $sc | & $tar $fl - -C $dir
            } -ArgumentList $script:Adb, $src.Serial, $srcCmd, $localTar, $xflags, $destDir
        } else {
            Start-ThreadJob -ScriptBlock {
                param($adb, $s, $t, $sc, $dc)
                & $adb -s $s exec-out $sc | & $adb -s $t exec-in $dc
            } -ArgumentList $script:Adb, $src.Serial, $dst.Serial, $srcCmd, $dstCmd
        }

        while ($job.State -eq 'Running' -or $job.State -eq 'NotStarted') {
            Start-Sleep -Seconds 3
            $done = [math]::Max(0, (Get-DestUsedKB $f.Name) - $before)
            $pct  = if ($f.KB -gt 0) { [math]::Min(100, [int](100 * $done / $f.KB)) } else { 100 }
            $mbs  = if ($sw.Elapsed.TotalSeconds -gt 0) { ($done / 1KB) / $sw.Elapsed.TotalSeconds } else { 0 }
            Write-Progress -Activity "Copying $($f.Name)" -Status ("{0} / {1}  ({2:N1} MB/s)" -f (Format-Size $done), (Format-Size $f.KB), $mbs) -PercentComplete $pct
        }
        Write-Progress -Activity "Copying $($f.Name)" -Completed
        $jobOut = Receive-Job $job -ErrorAction SilentlyContinue 2>&1
        Remove-Job $job -Force
        $sw.Stop()

        $srcErr = @(Invoke-Adb $src.Serial shell "cat $errFile 2>/dev/null; rm -f $errFile" | Where-Object { $_ })
        $dstErr = if ($toPC) { @() } else { @(Invoke-Adb $dst.Serial shell "cat $errFile 2>/dev/null; rm -f $errFile" | Where-Object { $_ }) }
        $allMsg = @($srcErr + $dstErr + @($jobOut | Where-Object { "$_" -match '\S' } | ForEach-Object { "$_" }))

        $kept = @($allMsg | Where-Object { $_ -match 'File exists' }).Count
        $errs = @($allMsg | Where-Object { $_ -notmatch 'File exists' -and $_ -notmatch '^tar: had errors' })
        $added = [math]::Max(0, (Get-DestUsedKB $f.Name) - $before)

        $status = if ($errs.Count) { 'done with warnings' } else { 'OK' }
        Write-Host ("{0}: {1} added in {2:hh\:mm\:ss}{3}" -f $status, (Format-Size $added), $sw.Elapsed, $(if ($kept) { ", $kept existing file(s) kept" } else { '' })) `
            -ForegroundColor ($(if ($errs.Count) { 'Yellow' } else { 'Green' }))
        if ($errs.Count) { $errs | Select-Object -First 5 | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow } }
        $results += [pscustomobject]@{ Folder = $f.Name; Size = Format-Size $f.KB; Added = Format-Size $added; Kept = $kept; Time = $sw.Elapsed.ToString('hh\:mm\:ss'); Warnings = $errs.Count }
    }

    if (-not $toPC) {
        Write-Host "`nRescanning media on target so Gallery / music apps see the new files..." -ForegroundColor DarkGray
        $scan = Invoke-Adb $dst.Serial shell content call --uri content://media --method scan_volume --arg external_primary
        if (($scan -join ' ') -match 'Error|Exception') {
            foreach ($f in $sel) {
                $null = Invoke-Adb $dst.Serial shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d ("file:///sdcard/" + [uri]::EscapeDataString($f.Name))
            }
        }
    }

    Write-Host "`nDone." -ForegroundColor Cyan
    $results | Format-Table -AutoSize
}
