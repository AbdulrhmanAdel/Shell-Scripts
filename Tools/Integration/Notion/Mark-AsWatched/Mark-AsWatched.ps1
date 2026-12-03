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
        else {
            $show = $null;
        }
    }

    if ($entry) {
        $type = $entry.Type;
        $property = $dataSources[$type].Property;
        $value = $entry.Page.properties.$property;
        $current = "$($type -eq "Series" ? $value.select.name : ($value.rich_text.plain_text -join ''))".Trim();
        if ($current -match "^\d+$" -and $null -ne $episode.Episode) {
            $progress = "$($episode.Episode)";
        }
        if ($current -eq $progress) {
            Write-Host "'$name' is already at $progress." -ForegroundColor Yellow;
            continue;
        }
        $message = "Update '$name' ($type) from '$current' to '$progress'?";
    }
    else {
        $type = Single-Options-Selector.ps1 -Options @("Series", "Anime") -Title "'$name' is not in Notion, add it as";
        if (!$type) { continue }
        $property = $dataSources[$type].Property;
        $message = "Add '$name' ($type) at '$progress'?";
    }

    if (!(Prompt.ps1 -Title "Mark As Watched" -Message $message -DefaultValue $false)) {
        Write-Host "'$name' was not changed." -ForegroundColor Yellow;
        continue;
    }

    $properties = @{ $property = Get-ProgressValue -Type $type -Progress $progress };
    if ($entry) {
        $null = Invoke-Notion -Uri "pages/$($entry.Page.id)" -Method "Patch" -Body @{ properties = $properties };
    }
    else {
        $properties.Name = @{ title = @(@{ text = @{ content = $name } }) };
        if ($type -eq "Series" -and $show) {
            $genres = (Get-ImdbInfo -Id $show.Id).Genres;
            $properties.Genre = @{ multi_select = @($genres | Where-Object { $_ } | ForEach-Object { @{ name = $_ } }) };
        }
        $null = Invoke-Notion -Uri "pages" -Body @{
            parent     = @{ type = "data_source_id"; data_source_id = $dataSources[$type].Id }
            properties = $properties
        };
    }
    Write-Host "Marked '$name' as watched at $progress." -ForegroundColor Green;
}

if ($movies.Count -gt 0) {
    & "$PSScriptRoot/../Add-Movie/Add-Movie.ps1" $movies;
    return;
}

Timeout.ps1 10;
