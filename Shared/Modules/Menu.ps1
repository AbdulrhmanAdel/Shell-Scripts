function Show-Menu {

    param(
        [string]$Title,
        [string[]]$Items,
        [switch]$Multi,
        [switch]$SelectAll,
        [bool[]]$Checked,
        [int]$Disabled = -1,
        [scriptblock]$Footer
    )
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return $null }
    if ($SelectAll) { $Items = @('Select all') + $Items; if ($Checked) { $Checked = @($false) + $Checked } }
    $from = if ($SelectAll) { 1 } else { 0 }
    $n = $Items.Count
    $sel = [bool[]]::new($n)
    if ($Checked) { for ($i = 0; $i -lt $n; $i++) { $sel[$i] = $Checked[$i] } }
    $cur = if ($Disabled -eq 0 -and $n -gt 1) { 1 } else { 0 }
    $view = [math]::Min($n, [math]::Max(5, [Console]::WindowHeight - 8))
    $top = 0

    Write-Host "`n$Title" -ForegroundColor Cyan
    $help = if ($Multi) { 'Up/Down move · Space check · A all/none · Enter confirm · Esc quit' } else { 'Up/Down move · Enter select · Esc quit' }
    Write-Host "  $help" -ForegroundColor DarkGray
    for ($i = 0; $i -le $view; $i++) { Write-Host '' }
    $startRow = [Console]::CursorTop - ($view + 1)

    $oldVis = $true; try { $oldVis = [Console]::CursorVisible } catch {}
    [Console]::CursorVisible = $false
    try {
        while ($true) {
            $real = @($sel | Select-Object -Skip $from)
            if ($SelectAll) { $sel[0] = ($real -notcontains $false) }
            if ($cur -lt $top) { $top = $cur }
            if ($cur -ge $top + $view) { $top = $cur - $view + 1 }
            $w = [Console]::WindowWidth - 1
            for ($r = 0; $r -lt $view; $r++) {
                $idx = $top + $r
                [Console]::SetCursorPosition(0, $startRow + $r)
                $box = if ($Multi) { if ($sel[$idx]) { '[x] ' } else { '[ ] ' } } else { '' }
                $ptr = if ($idx -eq $cur) { '>' } else { ' ' }
                $more = if ($r -eq 0 -and $top -gt 0) { '^' } elseif ($r -eq $view - 1 -and $top + $view -lt $n) { 'v' } else { ' ' }
                $txt = "$more$ptr $box$($Items[$idx])"
                if ($txt.Length -gt $w) { $txt = $txt.Substring(0, $w) }
                $fg = if ($idx -eq $Disabled) { 'DarkGray' } elseif ($idx -eq $cur) { 'Black' } elseif ($Multi -and $sel[$idx]) { 'Green' } else { 'Gray' }
                $colors = @{ ForegroundColor = $fg }
                if ($idx -eq $cur -and $idx -ne $Disabled) { $colors.BackgroundColor = 'Cyan' }
                Write-Host $txt.PadRight($w) @colors -NoNewline
            }
            [Console]::SetCursorPosition(0, $startRow + $view)
            $foot = if ($Footer) { & $Footer $real } elseif ($Multi) { "$(@($real | Where-Object { $_ }).Count) selected" } else { '' }
            if ($foot.Length -gt $w) { $foot = $foot.Substring(0, $w) }
            Write-Host $foot.PadRight($w) -ForegroundColor Yellow -NoNewline

            $k = [Console]::ReadKey($true)
            switch ($k.Key) {
                'UpArrow'   { $cur = ($cur - 1 + $n) % $n; if ($cur -eq $Disabled) { $cur = ($cur - 1 + $n) % $n } }
                'DownArrow' { $cur = ($cur + 1) % $n;      if ($cur -eq $Disabled) { $cur = ($cur + 1) % $n } }
                'PageUp'    { $cur = [math]::Max(0, $cur - $view) }
                'PageDown'  { $cur = [math]::Min($n - 1, $cur + $view) }
                'Home'      { $cur = 0 }
                'End'       { $cur = $n - 1 }
                'Spacebar'  { if ($Multi) { if ($SelectAll -and $cur -eq 0) { $on = -not $sel[0]; for ($i = 0; $i -lt $n; $i++) { $sel[$i] = $on } } else { $sel[$cur] = -not $sel[$cur] } } }
                'A'         { if ($Multi) { $allOn = ($sel -notcontains $false); for ($i = 0; $i -lt $n; $i++) { $sel[$i] = -not $allOn } } }
                'Enter' {
                    if ($Multi) { return @{ Quit = $false; Indices = @(for ($i = $from; $i -lt $n; $i++) { if ($sel[$i]) { $i - $from } }) } }
                    if ($cur -ne $Disabled) { return @{ Quit = $false; Index = $cur } }
                }
                'Escape'    { return @{ Quit = $true } }
                'Q'         { return @{ Quit = $true } }
            }
        }
    } finally {
        [Console]::SetCursorPosition(0, $startRow + $view)
        Write-Host ''
        try { [Console]::CursorVisible = $oldVis } catch {}
    }
}

function Read-Choice([string]$Prompt, [int]$Max, [int]$Exclude = -1) {
    while ($true) {
        $r = Read-Host $Prompt
        $n = 0
        if ([int]::TryParse($r, [ref]$n) -and $n -ge 1 -and $n -le $Max -and $n -ne $Exclude) { return $n }
        Write-Host '  Invalid choice.' -ForegroundColor Yellow
    }
}
