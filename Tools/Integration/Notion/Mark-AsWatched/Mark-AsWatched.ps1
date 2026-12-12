[CmdletBinding()]
param (
    [Parameter(ValueFromRemainingArguments)]
    [string[]]
    $Files
)

. "$PSScriptRoot/../Shared.ps1";
if (!$token) {
    Timeout.ps1 10;
    return;
}

$dataSources = [ordered]@{
    Series = @{ Id = "14dd7e27-7324-806a-ab9a-000bb8c85c97"; Property = "Season" }
    Anime  = @{ Id = "14dd7e27-7324-8065-aecf-000b9fc92594"; Property = "Season | Episode" }
};
$failed = $false;

function Find-Entry {
    param ($Title)

    $normalized = Get-NormalizedTitle -Title $Title;
    foreach ($type in $dataSources.Keys) {
        foreach ($page in $dataSources[$type].Pages) {
            $names = @(($page.properties.Name.title.plain_text -join ""), ($page.properties.AKA.rich_text.plain_text -join ""));
            if ($names | Where-Object { (Get-NormalizedTitle -Title $_) -eq $normalized }) {
                return @{ Type = $type; Page = $page };
            }
        }
    }
}

function Get-ProgressValue {
    param ($Type, $Progress)

    if ($Type -eq "Series") {
        return @{ select = @{ name = $Progress } };
    }
    return @{ rich_text = @(@{ text = @{ content = $Progress } }) };
}

function Get-ProgressKey {
    param ($Progress)

    if ($Progress -match "^\d+$") {
        return [int]$Progress;
    }
    if ($Progress -match "^S(\d+)(?:E(\d+))?$") {
        return [int]$Matches[1] * 10000 + [int]$Matches[2];
    }
}

function Save-Change {
    param ($Change)

    $property = $dataSources[$Change.Type].Property;
    $properties = @{ $property = Get-ProgressValue -Type $Change.Type -Progress $Change.Progress };
    try {
        if ($Change.Page) {
            $null = Invoke-Notion -Uri "pages/$($Change.Page.id)" -Method "Patch" -Body @{ properties = $properties };
        }
        else {
            $properties.Name = @{ title = @(@{ text = @{ content = $Change.Name } }) };
            if ($Change.Type -eq "Series" -and $Change.Genres) {
                $properties.Genre = @{ multi_select = @($Change.Genres | Where-Object { $_ } | ForEach-Object { @{ name = $_ } }) };
            }
            $null = Invoke-Notion -Uri "pages" -Body @{
                parent     = @{ type = "data_source_id"; data_source_id = $dataSources[$Change.Type].Id }
                properties = $properties
            };
        }
        Write-Host "Marked '$($Change.Name)' as watched at $($Change.Progress)." -ForegroundColor Green;
    }
    catch {
        Write-Host "Could not update '$($Change.Name)': $_" -ForegroundColor Red;
        $script:failed = $true;
    }
}

$videos = @($Files | Where-Object { Is-Video.ps1 $_ });
if ($videos.Count -eq 0) {
    Write-Host "No video files selected." -ForegroundColor Yellow;
    Timeout.ps1 10;
    return;
}

$shows = @($videos | ForEach-Object { Get-ShowDetails.ps1 -Path $_ });
$movies = @($shows | Where-Object { $_.Type -eq "Movie" } | ForEach-Object { $_.Info.FullName });
$episodes = @($shows | Where-Object { $_.Type -eq "Series" } | Group-Object { Get-NormalizedTitle -Title $_.Title } | ForEach-Object {
        $_.Group | Sort-Object { $_.Season }, { $_.Episode } | Select-Object -Last 1;
    });

if ($episodes.Count -gt 0) {
    Write-Host "Loading series and anime from Notion..." -ForegroundColor Cyan;
    try {
        foreach ($source in $dataSources.Values) {
            $source.Pages = @(Get-NotionPages -DataSourceId $source.Id);
        }
    }
    catch {
        Write-Host "Could not load from Notion: $_" -ForegroundColor Red;
        Timeout.ps1 30;
        return;
    }
}

$options = @();
$selected = @();
foreach ($episode in $episodes) {
    $progress = "S{0:D2}" -f $episode.Season;
    if ($null -ne $episode.Episode) {
        $progress += "E{0:D2}" -f $episode.Episode;
    }

    $name = $episode.Title;
    Write-Host "`n$name $progress" -ForegroundColor Cyan;
    $show = $null;
    $entry = Find-Entry -Title $name;
    if (!$entry) {
        $show = Imdb-GetShow.ps1 -Name $episode.Title -Year $episode.Year -Type $episode.Type;
        if ($show.Type -eq "Series") {
            $name = $show.Title;
            $entry = Find-Entry -Title $name;
        }
    }

    if (!$entry) {
        $genres = $show.Type -eq "Series" ? (Get-ImdbInfo -Id $show.Id).Genres : @();
        $guess = $genres -contains "Animation" ? "Anime" : "Series";
        foreach ($type in $dataSources.Keys) {
            $option = @{ Key = "Add '$name' as $type at $progress"; Value = @{ Name = $name; Type = $type; Progress = $progress; Genres = $genres } };
            $options += $option;
            if ($type -eq $guess) { $selected += $option }
        }
        continue;
    }

    $type = $entry.Type;
    $value = $entry.Page.properties.($dataSources[$type].Property);
    $current = "$($type -eq "Series" ? $value.select.name : ($value.rich_text.plain_text -join ''))".Trim();
    if ($current -match "^\d+$" -and $null -ne $episode.Episode) {
        $progress = "$($episode.Episode)";
    }
    if ($current -eq $progress) {
        Write-Host "'$name' is already at $progress." -ForegroundColor Yellow;
        continue;
    }

    $change = @{ Name = $name; Type = $type; Progress = $progress; Page = $entry.Page };
    $currentKey = Get-ProgressKey -Progress $current;
    if (!$current -or ($null -ne $currentKey -and (Get-ProgressKey -Progress $progress) -gt $currentKey)) {
        Save-Change -Change $change;
        continue;
    }
    $option = @{ Key = "Update '$name' ($type) from '$current' to '$progress'"; Value = $change };
    $options += $option;
    $selected += $option;
}

if ($options.Count -gt 0) {
    @(Multi-Options-Selector.ps1 -Title "Mark As Watched" -Options $options -SelectedOptions $selected) | Group-Object { $_.Name } | ForEach-Object {
        Save-Change -Change $_.Group[0];
    };
}

if ($movies.Count -gt 0) {
    & "$PSScriptRoot/../Add-Movie/Add-Movie.ps1" $movies -Force;
}

if ($failed) {
    Timeout.ps1 10;
}
