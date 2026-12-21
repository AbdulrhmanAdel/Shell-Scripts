[CmdletBinding()]
param(
    [string]$AdbPath,
    [string]$Source = '/mnt/Disk1TB/.phone',      # PC folder whose sub-folders are copied to /sdcard on the phone
    [string]$Target,                              # phone number or serial (asked if several are connected)
    [string[]]$Folders,                           # skip the menu: copy exactly these sub-folders
    [string]$Manifest,                            # sha256 list (default: <Source>/../phone-audit/manifest.sha256 if it exists)
    [switch]$KeepExisting,
    [switch]$Yes,
    [switch]$ListOnly,                            # just show the folders and sizes, touch nothing
    [switch]$NoVerify                             # skip the after-copy check (file count, bytes, manifest hashes)
)

$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSVersion -lt [version]'7.4') {
    throw "PowerShell 7.4+ is required (this is $($PSVersionTable.PSVersion)). Older versions corrupt binary pipes."
}
if (-not (Test-Path -LiteralPath $Source -PathType Container)) { throw "Source folder not found: $Source" }
$Source = (Resolve-Path -LiteralPath $Source).Path

. "$PSScriptRoot/Lib/Common.ps1"
. "$PSScriptRoot/../../Shared/Modules/Menu.ps1"
. "$PSScriptRoot/Lib/Files.ps1"      # ConvertTo-ShQuoted, Format-Size, Get-StorageKB, Get-LocalKB, $ExcludePatterns

# Folders ticked by default in the menu: the media ones. APKs / Downloads stay unticked on purpose.
$DefaultOn = @('DCIM', 'Pictures', 'Movies', 'Media', 'Watch', 'Music', 'Recordings', 'Namida')

# ---------- list the PC folders ----------
Write-Host "Measuring folders in $Source ..." -ForegroundColor DarkGray
$all = @(Get-ChildItem -LiteralPath $Source -Directory -Force |
    Where-Object { -not $_.Name.StartsWith('.') -and $NeverCopy -notcontains $_.Name } |
    ForEach-Object { [pscustomobject]@{ Name = $_.Name; KB = (Get-LocalKB $_.FullName) } } |
    Sort-Object KB -Descending)
if ($all.Count -eq 0) { throw "No sub-folders in $Source." }

if ($ListOnly) {
    $all | ForEach-Object { Write-Host ('  {0,-30} {1,10}' -f $_.Name, (Format-Size $_.KB)) }
    return
}

# ---------- pick the phone ----------
$script:Adb = Find-Adb
if (-not $script:Adb) { throw 'adb not found. Install platform-tools or pass -AdbPath.' }
& $script:Adb start-server *> $null
$lines = Invoke-Adb $null devices | Select-Object -Skip 1 | Where-Object { $_ -match '\S' }
$lines | Where-Object { $_ -match '\s(unauthorized|offline)$' } | ForEach-Object {
    Write-Host "Device not ready: $_  -> unlock it and accept 'Allow USB debugging'." -ForegroundColor Yellow
}
$serials = @($lines | Where-Object { $_ -match '\sdevice$' } | ForEach-Object { ($_ -split '\s+')[0] })
if ($serials.Count -lt 1) {
    throw "No authorized phone. On Samsung, turn OFF Auto Blocker > 'Block commands by USB cable', enable USB debugging and accept the prompt."
}
$devices = @()
for ($i = 0; $i -lt $serials.Count; $i++) {
    $devices += [pscustomobject]@{ N = $i + 1; Serial = $serials[$i]; Label = Get-DeviceLabel $serials[$i] }
}
Write-Host "`nConnected phones:" -ForegroundColor Cyan
$devices | ForEach-Object { Write-Host ("  [{0}] {1}  ({2})" -f $_.N, $_.Label, $_.Serial) }
if ($Target) { $dst = $devices[(Resolve-Device $Target) - 1] }
elseif ($devices.Count -eq 1) { $dst = $devices[0] }
else {
    $labels = @($devices | ForEach-Object { "$($_.Label)  ($($_.Serial))" })
    $m = Show-Menu -Title 'Pick TARGET phone (copy TO):' -Items $labels
    if ($null -eq $m) { $dst = $devices[(Read-Choice "`nPick TARGET phone" $devices.Count) - 1] }
    elseif ($m.Quit) { return } else { $dst = $devices[$m.Index] }
}
$serial = $dst.Serial
Write-Host "`nSource: $Source`nTarget: $($dst.Label) ($serial)" -ForegroundColor Cyan

# ---------- overwrite policy ----------
$keep = [bool]$KeepExisting
if (-not $KeepExisting -and -not $Yes) {
    $m = Show-Menu -Title 'If a file already exists on the phone:' -Items @('Overwrite all', 'No overwrite (keep existing)')
    if ($null -eq $m) { $keep = (Read-Host 'Overwrite existing files? [Y/n]') -match '^(n|no)$' }
    elseif ($m.Quit) { return } else { $keep = $m.Index -eq 1 }
}

# ---------- choose folders (checkbox menu, same as Copy-AndroidFiles) ----------
if ($Folders) {
    $missing = $Folders | Where-Object { $all.Name -notcontains $_ }
    if ($missing) { throw "Folder(s) not found in ${Source}: $($missing -join ', ')" }
    $sel = @($all | Where-Object { $Folders -contains $_.Name })
} elseif ($Yes) {
    $sel = @($all | Where-Object { $DefaultOn -contains $_.Name })
} else {
    $items = @($all | ForEach-Object { '{0,-30} {1,10}' -f $_.Name, (Format-Size $_.KB) })
    $sizes = @($all | ForEach-Object { $_.KB })
    $checked = [bool[]]@($all | ForEach-Object { $DefaultOn -contains $_.Name })
    $footer = { param($s) $t = 0; $c = 0; for ($i = 0; $i -lt $s.Count; $i++) { if ($s[$i]) { $t += $sizes[$i]; $c++ } }; "  Selected: $c folder(s), $(Format-Size $t)" }
    $m = Show-Menu -Title 'Folders to copy to the phone (internal storage):' -Items $items -Multi -SelectAll -Checked $checked -Footer $footer
    if ($null -ne $m) {
        if ($m.Quit) { return }
        $sel = @($m.Indices | ForEach-Object { $all[$_] })
    } else {
        Write-Host "`nFolders in ${Source}:" -ForegroundColor Cyan
        for ($i = 0; $i -lt $all.Count; $i++) {
            Write-Host ("  [{0,2}] {1,-28} {2,10} {3}" -f ($i + 1), $all[$i].Name, (Format-Size $all[$i].KB), $(if ($DefaultOn -contains $all[$i].Name) { '(default)' } else { '' }))
        }
        $pick = Read-Host "`nNumbers to COPY (e.g. 1,3,5-7), Enter = defaults, q = quit"
        if ($pick -match '^\s*q') { return }
        if ($pick -match '\d') {
            $want = @()
            foreach ($part in ($pick -split '[,\s]+' | Where-Object { $_ })) {
                if ($part -match '^(\d+)-(\d+)$') { $want += [int]$Matches[1]..[int]$Matches[2] }
                elseif ($part -match '^\d+$') { $want += [int]$part }
            }
            $sel = @(for ($i = 0; $i -lt $all.Count; $i++) { if ($want -contains ($i + 1)) { $all[$i] } })
        } else { $sel = @($all | Where-Object { $DefaultOn -contains $_.Name }) }
    }
}
if ($sel.Count -eq 0) { Write-Host 'Nothing selected (check folders with Space before pressing Enter).'; return }

$needKB = ($sel | Measure-Object KB -Sum).Sum
$free = (Get-StorageKB $serial).Free
Write-Host ("`nSelected: {0} folder(s), {1}. Free on phone: {2}." -f $sel.Count, (Format-Size $needKB), (Format-Size $free)) -ForegroundColor Cyan
if ($needKB -gt ($free - 1GB / 1KB)) { throw 'Not enough free space on the phone (keeping 1 GB spare). Pick fewer folders.' }
Write-Host ($(if ($keep) { 'Mode: keep existing files on the phone (no overwrite).' } else { 'Mode: OVERWRITE files that already exist at the same path on the phone.' })) -ForegroundColor DarkGray
if (-not $Yes) {
    $go = Read-Host 'Start copying? [Y/n]'
    if ($go -match '^(n|no)$') { return }
}

# ---------- manifest (hash list) for the after-copy check ----------
if (-not $Manifest) {
    $cand = Join-Path (Split-Path $Source -Parent) 'phone-audit/manifest.sha256'
    if (Test-Path -LiteralPath $cand) { $Manifest = $cand }
}
$manifestRows = @()
if (-not $NoVerify -and $Manifest -and (Test-Path -LiteralPath $Manifest)) {
    $leaf = Split-Path $Source -Leaf
    $manifestRows = @(Get-Content -LiteralPath $Manifest -Encoding utf8 | ForEach-Object {
        if ($_ -match '^([0-9a-fA-F]{64})\s+\*?(.+)$') { [pscustomobject]@{ Hash = $Matches[1].ToLower(); Path = $Matches[2] } }
    } | Where-Object { $_.Path.StartsWith("$leaf/") })
}

function Test-Excluded([string]$rel) {
    foreach ($seg in ($rel -split '/')) { foreach ($p in $ExcludePatterns) { if ($seg -like $p) { return $true } } }
    return $false
}

$localTar = (Get-Command tar -ErrorAction Stop).Source
$exclude = @($ExcludePatterns | ForEach-Object { "--exclude=$_" })
$xflags = if ($keep) { '-xkf' } else { '-xf' }
$errFile = '/data/local/tmp/__restorefiles_err.txt'
$results = @()

foreach ($f in $sel) {
    Write-Host ("`n== {0} ({1}) ==" -f $f.Name, (Format-Size $f.KB)) -ForegroundColor Cyan
    $dstCmd = "rm -f $errFile; tar $xflags - -C /sdcard 2>$errFile"
    $before = (Get-StorageKB $serial).Used
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $job = Start-ThreadJob -ScriptBlock {
        param($adb, $s, $dc, $tar, $ex, $dir, $name)
        & $tar -cf - @ex -C $dir $name | & $adb -s $s exec-in $dc
    } -ArgumentList $script:Adb, $serial, $dstCmd, $localTar, $exclude, $Source, $f.Name

    while ($job.State -eq 'Running' -or $job.State -eq 'NotStarted') {
        Start-Sleep -Seconds 3
        $done = [math]::Max(0, (Get-StorageKB $serial).Used - $before)
        $pct = if ($f.KB -gt 0) { [math]::Min(100, [int](100 * $done / $f.KB)) } else { 100 }
        $mbs = if ($sw.Elapsed.TotalSeconds -gt 0) { ($done / 1KB) / $sw.Elapsed.TotalSeconds } else { 0 }
        Write-Progress -Activity "Copying $($f.Name)" -Status ("{0} / {1}  ({2:N1} MB/s)" -f (Format-Size $done), (Format-Size $f.KB), $mbs) -PercentComplete $pct
    }
    Write-Progress -Activity "Copying $($f.Name)" -Completed
    $jobOut = Receive-Job $job -ErrorAction SilentlyContinue 2>&1
    Remove-Job $job -Force
    $sw.Stop()

    $dstErr = @(Invoke-Adb $serial shell "cat $errFile 2>/dev/null; rm -f $errFile" | Where-Object { $_ })
    $allMsg = @($dstErr + @($jobOut | Where-Object { "$_" -match '\S' } | ForEach-Object { "$_" }))
    $kept = @($allMsg | Where-Object { $_ -match 'File exists' }).Count
    $errs = @($allMsg | Where-Object { $_ -notmatch 'File exists' -and $_ -notmatch '^tar: had errors' })

    # ---- verify: same file count + same bytes, then sha256 of every file the manifest lists ----
    $verify = 'skipped'
    if (-not $NoVerify) {
        $q = ConvertTo-ShQuoted $f.Name
        $root = Join-Path $Source $f.Name
        $loc = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force | Where-Object {
            -not (Test-Excluded ([IO.Path]::GetRelativePath($root, $_.FullName) -replace '\\', '/')) })
        $locBytes = ($loc | Measure-Object Length -Sum).Sum
        $remote = @(Invoke-Adb $serial shell "cd /sdcard && find $q -type f -exec stat -c %s {} +" | Where-Object { $_ -match '^\d+$' })
        $remBytes = ($remote | ForEach-Object { [int64]$_ } | Measure-Object -Sum).Sum
        $problems = @()
        if ($keep) { if ($remote.Count -lt $loc.Count) { $problems += "phone has $($remote.Count) files, PC has $($loc.Count)" } }
        elseif ($remote.Count -ne $loc.Count -or $remBytes -ne $locBytes) {
            $problems += "count/size differ: PC $($loc.Count) files $locBytes B, phone $($remote.Count) files $remBytes B (phone may hold extra files)"
        }
        $rows = @($manifestRows | Where-Object { $_.Path.StartsWith("$leaf/$($f.Name)/") })
        $badHash = 0
        for ($i = 0; $i -lt $rows.Count; $i += 40) {
            $chunk = $rows[$i..([math]::Min($i + 39, $rows.Count - 1))]
            $args2 = ($chunk | ForEach-Object { ConvertTo-ShQuoted ($_.Path.Substring($leaf.Length + 1)) }) -join ' '
            $out = Invoke-Adb $serial shell "cd /sdcard && sha256sum -- $args2 2>&1"
            $got = @{}
            foreach ($l in $out) { if ($l -match '^([0-9a-f]{64})\s+\*?(.+)$') { $got[$Matches[2]] = $Matches[1] } }
            foreach ($r in $chunk) {
                $rel = $r.Path.Substring($leaf.Length + 1)
                if ($got[$rel] -ne $r.Hash) { $badHash++; if ($badHash -le 5) { $problems += "hash mismatch or missing: $rel" } }
            }
        }
        $verify = if ($problems.Count) { 'PROBLEMS' } else { "OK ($($loc.Count) files, $($rows.Count) hash-checked)" }
        if ($problems.Count) { $errs += $problems; if ($badHash -gt 5) { $errs += "... $badHash hash problems in total" } }
    }

    $status = if ($errs.Count) { 'done with warnings' } else { 'OK' }
    Write-Host ("{0}: {1} in {2:hh\:mm\:ss}{3}  verify: {4}" -f $status, (Format-Size $f.KB), $sw.Elapsed, $(if ($kept) { ", $kept existing file(s) kept" } else { '' }), $verify) `
        -ForegroundColor ($(if ($errs.Count) { 'Yellow' } else { 'Green' }))
    if ($errs.Count) { $errs | Select-Object -First 8 | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow } }
    $results += [pscustomobject]@{ Folder = $f.Name; Size = Format-Size $f.KB; Kept = $kept; Time = $sw.Elapsed.ToString('hh\:mm\:ss'); Verify = $verify; Warnings = $errs.Count }
}

Write-Host "`nRescanning media on the phone so Gallery / music apps see the new files..." -ForegroundColor DarkGray
$scan = Invoke-Adb $serial shell content call --uri content://media --method scan_volume --arg external_primary
if (($scan -join ' ') -match 'Error|Exception') {
    foreach ($f in $sel) {
        $null = Invoke-Adb $serial shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d ("file:///sdcard/" + [uri]::EscapeDataString($f.Name))
    }
}
Write-Host "`nDone." -ForegroundColor Cyan
$results | Format-Table -AutoSize
