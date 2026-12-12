[CmdletBinding()]
param (
    [Parameter(ValueFromRemainingArguments)]
    [string[]]
    $Files,
    [switch]$Force
)

$dataSourceId = "218d7e27-7324-81f4-aa48-000b5428f581";
. "$PSScriptRoot/../Shared.ps1";
if (!$token) {
    return;
}

function Get-NotionMovies {
    return @(Get-NotionPages -DataSourceId $dataSourceId | ForEach-Object {
            $title = ($_.properties.Name.title.plain_text -join "");
            @{
                Title      = $title
                Normalized = Get-NormalizedTitle -Title $title
                Year       = ($_.properties.Year.rich_text.plain_text -join "")
                Url        = $_.url
            };
        });
}

$videos = @($Files | Where-Object { Is-Video.ps1 $_ });
if ($videos.Count -eq 0) {
    Write-Host "No video files selected." -ForegroundColor Yellow;
    return;
}

Write-Host "Loading movies from Notion..." -ForegroundColor Cyan;
$movies = Get-NotionMovies;
Write-Host "Found $($movies.Count) movies in Notion." -ForegroundColor Cyan;
$handled = @{};
$failed = $false;

foreach ($file in $videos) {
    $details = Get-ShowDetails.ps1 -Path $file;
    Write-Host "`nFile: $([System.IO.Path]::GetFileName($file))" -ForegroundColor Cyan;
    Write-Host "Parsed: $($details.Title) ($($details.Year))";
    Write-Host "Searching IMDb...";
    $show = Imdb-GetShow.ps1 -Name $details.Title -Year $details.Year -Type $details.Type;
    if (!$show) {
        Write-Host "Could not find '$($details.Title)' on IMDb." -ForegroundColor Red;
        $failed = $true;
        continue;
    }
    if ($show.Type -ne "Movie") {
        Write-Host "'$($show.Title)' is not a movie, skipped." -ForegroundColor Yellow;
        $failed = $true;
        continue;
    }
    if ($handled[$show.Id]) { continue }
    $handled[$show.Id] = $true;

    Write-Host "IMDb: $($show.Title) ($($show.Year)) $($show.Id)" -ForegroundColor Green;
    Write-Host "Checking if it is already in Notion...";
    $normalized = Get-NormalizedTitle -Title $show.Title;
    $existing = @($movies | Where-Object {
            $_.Normalized -eq $normalized -and (!$_.Year -or !$show.Year -or $_.Year -eq "$($show.Year)")
        });
    if ($existing.Count -gt 0) {
        Write-Host "'$($show.Title)' ($($show.Year)) is already in Notion: $($existing[0].Url)" -ForegroundColor Yellow;
        continue;
    }

    Write-Host "Getting the IMDb rate and genres...";
    $info = Get-ImdbInfo -Id $show.Id;
    $rate = $info.Rate;
    $selectedGenres = $info.Genres;
    $summary = "Name: $($show.Title)`nYear: $($show.Year)`nRate: $rate`nGenre: $($selectedGenres -join ', ')";
    if (!$Force -and !(Prompt.ps1 -Title "Add to Notion" -Message "$summary`n`nAdd this movie to Notion?" -DefaultValue $false)) {
        Write-Host "'$($show.Title)' was not added." -ForegroundColor Yellow;
        continue;
    }

    $properties = @{
        Name  = @{ title = @(@{ text = @{ content = $show.Title } }) }
        Year  = @{ rich_text = @(@{ text = @{ content = "$($show.Year)" } }) }
        Genre = @{ multi_select = @($selectedGenres | Where-Object { $_ } | ForEach-Object { @{ name = $_ } }) }
    };
    if ($rate) {
        $properties.Rate = @{ number = $rate };
    }

    Write-Host "Adding to Notion...";
    $page = Invoke-Notion -Uri "pages" -Body @{
        parent     = @{ type = "data_source_id"; data_source_id = $dataSourceId }
        properties = $properties
    };
    $movies += @{ Title = $show.Title; Normalized = $normalized; Year = "$($show.Year)"; Url = $page.url };
    Write-Host "Added '$($show.Title)' ($($show.Year)) with rate $rate to Notion." -ForegroundColor Green;
}

if (!$Force -or $failed) {
    Timeout.ps1 10;
}