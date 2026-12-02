[CmdletBinding()]
param (
    $Options,
    [string]$Title,
    [switch]$Multi,
    [switch]
    [Alias("MustSelectOne")]
    $Required,
    $SelectedOptions,
    [int]$Columns = 0
)

$Options = @($Options);
$SelectedOptions ??= @();
$labels = @($Options | ForEach-Object { "$($_.Key ?? $_)" });
$widest = ($labels | Measure-Object -Property Length -Maximum).Maximum;
$width = [Math]::Min([Math]::Max(($widest * 9) + 140, 420), 1400);
$height = [Math]::Min([Math]::Max(($Options.Count * 30) + 170, 260), 950);
$arguments = @('--title', $Title, '--separate-output', '--geometry', "${width}x${height}", '--checklist', ($Title ? $Title : 'Select Options'));
for ($index = 0; $index -lt $Options.Count; $index++) {
    $option = $Options[$index];
    $arguments += @("$index", $labels[$index], ($SelectedOptions -contains $option ? 'on' : 'off'));
}

$selected = @(& kdialog @arguments 2>$null);
while ($Required -and !$selected) {
    Write-Host "You Must Select An Option" -ForegroundColor Red;
    $selected = @(& kdialog @arguments 2>$null);
}

return $selected | ForEach-Object {
    $option = $Options[[int]$_];
    $option.Key ? ($option.Value ?? $option) : $option;
};
