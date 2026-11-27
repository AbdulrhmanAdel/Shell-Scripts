function Restore-Apps {
    $phone = Select-Phone "`nPick the phone to install apps on" $Target
    $backup = Select-Folder 'Folder holding the backed up APKs'
    if (-not $backup) { return }

    $apps = @(Get-ChildItem -LiteralPath $backup -Directory | Where-Object { Get-ChildItem -LiteralPath $_.FullName -Filter *.apk } | ForEach-Object Name)
    if (-not $apps) { Write-Host 'No backed up apps found in that folder.'; return }
    $chosen = if ($Yes) { $apps } else { @(& "$Inputs/Multi-Options-Selector.ps1" -Options $apps -SelectedOptions $apps -Title 'Apps to install') }
    if (-not $chosen) { Write-Host 'Nothing selected.'; return }

    $files = {
        param($pkg, $dir)
        Get-ChildItem -LiteralPath (Join-Path $backup $pkg) -Filter *.apk | Select-Object -ExpandProperty FullName
    }.GetNewClosure()

    Install-Batch $phone.Serial $chosen $files
}
