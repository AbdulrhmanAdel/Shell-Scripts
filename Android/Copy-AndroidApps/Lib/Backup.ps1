function Backup-Apps {
    $phone = Select-Phone "`nPick the phone to back up apps from" $Source
    $dest = Select-Folder 'Folder to save the APKs into'
    if (-not $dest) { return }

    $packages = @(Get-Packages $phone.Serial -ThirdPartyOnly)
    if (-not $packages) { Write-Host 'No user-installed apps found.'; return }
    $brand = @($packages | Where-Object { Get-BrandRule $_ })
    $options = @($brand) + @($packages | Where-Object { $brand -notcontains $_ })
    $chosen = if ($Yes) { $brand } else { @(& "$Inputs/Multi-Options-Selector.ps1" -Options $options -SelectedOptions $brand -Title 'Apps to back up (manufacturer apps are pre-checked)') }
    if (-not $chosen) { Write-Host 'Nothing selected.'; return }

    $failed = 0
    foreach ($pkg in $chosen) {
        Write-Host "$pkg ... " -NoNewline
        $paths = @(Get-ApkPaths $phone.Serial $pkg)
        $dir = Join-Path $dest $pkg
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
        $null = New-Item -ItemType Directory -Path $dir
        foreach ($p in $paths) { $null = Invoke-Adb $phone.Serial pull $p $dir }
        $got = @(Get-ChildItem -LiteralPath $dir -Filter *.apk).Count
        if ($paths.Count -and $got -eq $paths.Count) { Write-Host "OK ($got apk)" -ForegroundColor Green }
        else { Write-Host 'FAILED' -ForegroundColor Red; $failed++ }
    }
    Write-Host "`nDone. Saved to $dest. Failed: $failed" -ForegroundColor Cyan
}
