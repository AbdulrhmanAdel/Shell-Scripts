$token = Get-ShellSecret.ps1 -Name "Notion:ApiKey";
if (!$token) {
    Write-Host "Missing secret Notion:ApiKey. Run: Set-ShellSecret.ps1 -Name 'Notion:ApiKey' -secret '<integration token>'" -ForegroundColor Red;
    return;
}

$headers = @{
    "Authorization"  = "Bearer $token"
    "Notion-Version" = "2025-09-03"
    "Content-Type"   = "application/json; charset=utf-8"
};

function Invoke-Notion {
    param ($Uri, $Method = "Post", $Body)

    $params = @{ Uri = "https://api.notion.com/v1/$Uri"; Method = $Method; Headers = $headers };
    if ($Body) {
        $params.Body = [System.Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Depth 10));
    }
    return Invoke-RestMethod @params;
}

function Get-NormalizedTitle {
    param ($Title)

    return ($Title.ToLower() -replace "&", "and" -replace "[^\p{L}\p{Nd}]", "");
}

function Get-NotionPages {
    param ($DataSourceId)

    $pages = @();
    $cursor = $null;
    do {
        $body = @{ page_size = 100 };
        if ($cursor) { $body.start_cursor = $cursor }
        $res = Invoke-Notion -Uri "data_sources/$DataSourceId/query" -Body $body;
        $pages += $res.results;
        $cursor = $res.has_more ? $res.next_cursor : $null;
    } while ($cursor);

    return $pages;
}

function Get-ImdbInfo {
    param ($Id)

    $res = Invoke-WebRequest "https://www.imdb.com/title/$Id";
    $info = @{ Rate = $null; Genres = @() };
    if ($res.Content -match '"ratingValue": ?(?<Rate>\d+\.\d+)') {
        $info.Rate = [double]$Matches["Rate"];
    }
    if ($res.Content -match '"genre": ?(?<Genres>\[[^\]]*\])') {
        $info.Genres = @($Matches["Genres"] | ConvertFrom-Json);
    }
    return $info;
}
