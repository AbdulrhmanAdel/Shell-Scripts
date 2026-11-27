function Invoke-ConfirmTap([string]$Serial, [string]$LocalXml) {

    $null = Invoke-Adb $Serial shell rm -f /sdcard/__apkcopy_ui.xml
    $d = Start-Process -FilePath $script:Adb -ArgumentList "-s $Serial shell uiautomator dump /sdcard/__apkcopy_ui.xml" `
        -NoNewWindow -PassThru -RedirectStandardOutput "$LocalXml.log" -RedirectStandardError "$LocalXml.err"
    if (-not $d.WaitForExit(6000)) { try { $d.Kill() } catch {} ; return $false }
    Remove-Item $LocalXml -Force -ErrorAction SilentlyContinue
    $null = Invoke-Adb $Serial pull /sdcard/__apkcopy_ui.xml $LocalXml
    if (-not (Test-Path $LocalXml)) { return $false }

    Copy-Item $LocalXml (Join-Path ([IO.Path]::GetTempPath()) 'Copy-AndroidApps-last-ui.xml') -Force -ErrorAction SilentlyContinue
    try { [xml]$ui = Get-Content $LocalXml -Raw -Encoding UTF8 } catch { return $false }
    $cands = @($ui.SelectNodes('//node') | Where-Object {
        $_.enabled -eq 'true' -and $_.package -match $script:TapPackageRegex -and
        (($_.text -match $script:TapTextRegex) -or ($_.'content-desc' -match $script:TapTextRegex))
    })

    $node = ($cands | Where-Object { $_.clickable -eq 'true' -or $_.class -match 'Button' } | Select-Object -First 1)
    if (-not $node) { $node = $cands | Select-Object -First 1 }
    if (-not $node) { return $false }
    if ($node.bounds -notmatch '\[(\d+),(\d+)\]\[(\d+),(\d+)\]') { return $false }
    $x = [int](([int]$Matches[1] + [int]$Matches[3]) / 2)
    $y = [int](([int]$Matches[2] + [int]$Matches[4]) / 2)
    $null = Invoke-Adb $Serial shell input tap $x $y
    Write-Host "(tapped '$($node.text)') " -NoNewline -ForegroundColor DarkGray
    return $true
}

function Install-Apk([string]$Serial, [string[]]$Files, [string]$WorkDir) {

    $verb = if ($Files.Count -eq 1) { 'install' } else { 'install-multiple' }
    $argLine = "-s $Serial $verb -r " + (($Files | ForEach-Object { '"' + $_ + '"' }) -join ' ')
    $outF = Join-Path $WorkDir '__out.txt'; $errF = Join-Path $WorkDir '__err.txt'
    $p = Start-Process -FilePath $script:Adb -ArgumentList $argLine -NoNewWindow -PassThru `
        -RedirectStandardOutput $outF -RedirectStandardError $errF
    if (-not $NoAutoTap) {
        $xml = Join-Path $WorkDir '__ui.xml'
        Start-Sleep -Milliseconds 800
        while (-not $p.HasExited) {
            if (Invoke-ConfirmTap $Serial $xml) { Start-Sleep -Milliseconds 1500 } else { Start-Sleep -Milliseconds 600 }
        }
    }
    $p.WaitForExit()
    return @((Get-Content $outF -ErrorAction SilentlyContinue) + (Get-Content $errF -ErrorAction SilentlyContinue)) |
        ForEach-Object { "$_".TrimEnd("`r") }
}

function Install-Batch([string]$Serial, [string[]]$Packages, [scriptblock]$GetFiles, [hashtable]$Action = @{}) {
    $work = Join-Path ([IO.Path]::GetTempPath()) ("apkcopy_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work | Out-Null
    $ok = @(); $failed = @()

    $ppOrig = $null
    if (-not $KeepPlayProtectScan) {
        $ppOrig = (Invoke-Adb $Serial shell settings get global verifier_verify_adb_installs | Select-Object -First 1)
        $null = Invoke-Adb $Serial shell settings put global verifier_verify_adb_installs 0
        $now = (Invoke-Adb $Serial shell settings get global verifier_verify_adb_installs | Select-Object -First 1)
        if ($now -eq '0') {
            Write-Host "Play Protect scan of USB installs paused on target (was '$ppOrig'); will be restored at the end." -ForegroundColor DarkGray
        } else {
            Write-Host 'Could not pause Play Protect scan on target; you may still get Play Protect prompts.' -ForegroundColor Yellow
            $ppOrig = $null
        }
    }

    try {
        $n = 0
        foreach ($pkg in $Packages) {
            $n++
            $tag = if ($Action[$pkg]) { " [$($Action[$pkg])]" } else { '' }
            Write-Host ("[{0}/{1}] {2}{3} ... " -f $n, $Packages.Count, $pkg, $tag) -NoNewline
            $dir = Join-Path $work $pkg
            New-Item -ItemType Directory -Path $dir | Out-Null
            try {
                $files = @(& $GetFiles $pkg $dir)
                if ($files.Count -eq 0) { throw 'no APK files' }
                while ($true) {
                    $res = Install-Apk $Serial $files $dir
                    if (($res -join "`n") -notmatch 'INSTALL_FAILED_USER_RESTRICTED') { break }
                    Write-Host 'BLOCKED by target phone' -ForegroundColor Yellow
                    Write-Host '  The target phone refused the USB install. Fix it on the TARGET phone:' -ForegroundColor Yellow
                    Write-Host '   - Xiaomi/Redmi/POCO: Developer options -> "Install via USB" ON (needs Mi account + SIM/data)' -ForegroundColor Yellow
                    Write-Host '   - Oppo/Realme/OnePlus(ColorOS): Developer options -> "Disable permission monitoring" ON' -ForegroundColor Yellow
                    Write-Host '   - Vivo: Developer options -> "Install via USB" ON' -ForegroundColor Yellow
                    Write-Host '   - Any brand: keep the screen unlocked and tap "Install"/"Allow" if a prompt pops up' -ForegroundColor Yellow
                    $ans = if ($Yes) { 's' } else { Read-Host '  Enter = retry, s = skip this app, q = stop' }
                    if ($ans -match '^\s*q') { throw [System.OperationCanceledException]::new('stopped by user') }
                    if ($ans -match '^\s*s') { break }
                    Write-Host ("[{0}/{1}] {2} ... " -f $n, $Packages.Count, $pkg) -NoNewline
                }
                if (($res -join "`n") -match '(?m)^Success') {
                    Write-Host 'OK' -ForegroundColor Green; $ok += $pkg
                } else {
                    $msg = ($res | Where-Object { $_ -match 'Failure|Error|error' } | Select-Object -First 1)
                    throw ($(if ($msg) { $msg } else { $res -join ' ' }))
                }
            } catch [System.OperationCanceledException] {
                Write-Host 'Stopped.' -ForegroundColor Yellow
                break
            } catch {
                Write-Host "FAILED - $($_.Exception.Message)" -ForegroundColor Red
                $failed += [pscustomobject]@{ Package = $pkg; Reason = $_.Exception.Message }
            } finally {
                Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    } finally {
        Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
        if ($null -ne $ppOrig) {
            if ($ppOrig -eq 'null' -or $ppOrig -eq '') {
                $null = Invoke-Adb $Serial shell settings delete global verifier_verify_adb_installs
            } else {
                $null = Invoke-Adb $Serial shell settings put global verifier_verify_adb_installs $ppOrig
            }
            Write-Host 'Play Protect USB-install scan setting restored on target.' -ForegroundColor DarkGray
        }
    }

    Write-Host "`nDone. Installed: $($ok.Count)  Failed: $($failed.Count)" -ForegroundColor Cyan
    if ($failed.Count) {
        $failed | Format-Table -AutoSize -Wrap
        $log = Join-Path $Root ("Copy-AndroidApps-failed-{0:yyyyMMdd-HHmmss}.txt" -f (Get-Date))
        $failed | Format-Table -AutoSize -Wrap | Out-String -Width 300 | Set-Content $log
        Write-Host "Failure list saved to $log" -ForegroundColor DarkGray
        Write-Host 'Common causes: app needs a newer Android than the target, CPU type mismatch, or "Install via USB" is off (Xiaomi/Oppo/Vivo developer options).' -ForegroundColor DarkGray
        Write-Host 'UPDATE_INCOMPATIBLE = the app on the target came from a different source (other signature); update it from its store, or uninstall it first (loses its data).' -ForegroundColor DarkGray
    }
}
