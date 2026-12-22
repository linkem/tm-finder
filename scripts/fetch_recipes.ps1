param(
    [string]$HarPath = "har1.json",
    [string]$ApiKey = "",
    [string]$Filters = "",
    [string]$IndexName = "",
    [int]$PageSize = 84,
    [int]$DelayMs = 250,
    [string]$OutputPath = "recipes.json",
    [switch]$ByCategory
)

$ErrorActionPreference = "Stop"

function Get-AlgoliaConfigFromHar {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Nie znaleziono pliku HAR: $Path"
    }
    $har = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    $entry = $har.log.entries[0]
    $uri = [System.Uri]$entry.request.url
    $baseUrl = "{0}://{1}{2}" -f $uri.Scheme, $uri.Host, $uri.AbsolutePath

    $queryParams = @{}
    foreach ($pair in $uri.Query.TrimStart("?").Split("&")) {
        if (-not $pair) { continue }
        $kv = $pair.Split("=", 2)
        $key = [System.Uri]::UnescapeDataString($kv[0])
        $val = if ($kv.Count -gt 1) { [System.Uri]::UnescapeDataString($kv[1]) } else { "" }
        $queryParams[$key] = $val
    }

    $postBody = $entry.request.postData.text | ConvertFrom-Json
    $mainReq = $postBody.requests[0]

    return [PSCustomObject]@{
        BaseUrl       = $baseUrl
        AppId         = $queryParams["x-algolia-application-id"]
        ApiKey        = $queryParams["x-algolia-api-key"]
        Agent         = $queryParams["x-algolia-agent"]
        IndexName     = $mainReq.indexName
        Filters       = $mainReq.filters
        AnalyticsTags = $mainReq.analyticsTags
        RuleContexts  = $mainReq.ruleContexts
        QueryLangs    = $mainReq.queryLanguages
    }
}

function Show-KeyValidity {
    param([string]$Key)
    try {
        $raw = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Key))
        if ($raw -match "validUntil=(\d+)") {
            $ts = [int64]$Matches[1]
            $expLocal = [DateTimeOffset]::FromUnixTimeSeconds($ts).LocalDateTime
            $remaining = $expLocal - (Get-Date)
            Write-Host "Klucz API ważny do: $expLocal (pozostało: $([math]::Round($remaining.TotalMinutes, 1)) min)" -ForegroundColor Cyan
            if ($remaining.TotalSeconds -le 0) {
                Write-Warning "Klucz API wygasł! Wyeksportuj nowy plik HAR z cookidoo.pl lub przekaż świeży klucz przez -ApiKey."
            }
        }
    } catch {
        Write-Warning "Nie udało się zdekodować validUntil z klucza API."
    }
}

function Invoke-AlgoliaQuery {
    param(
        [PSCustomObject]$Config,
        [string]$ActiveApiKey,
        [array]$Requests
    )

    $url = "{0}?x-algolia-agent={1}&x-algolia-api-key={2}&x-algolia-application-id={3}" -f `
        $Config.BaseUrl,
        [System.Uri]::EscapeDataString($Config.Agent),
        [System.Uri]::EscapeDataString($ActiveApiKey),
        [System.Uri]::EscapeDataString($Config.AppId)

    $bodyJson = (@{
        requests = $Requests
        strategy = "none"
    } | ConvertTo-Json -Depth 10 -Compress)

    $headers = @{
        "Accept"  = "application/json"
        "Origin"  = "https://cookidoo.pl"
        "Referer" = "https://cookidoo.pl/"
    }

    return Invoke-RestMethod -Uri $url -Method Post -Headers $headers -ContentType "text/plain" -Body $bodyJson
}

function Fetch-AllPages {
    param(
        [PSCustomObject]$Config,
        [string]$ActiveApiKey,
        [string]$ActiveIndex,
        [string]$ActiveFilters,
        [int]$Size,
        [int]$Delay,
        [hashtable]$Seen
    )

    $offset = 0
    $added = 0
    $nbHits = $null

    while ($true) {
        $req = @{
            type                  = "default"
            indexName             = $ActiveIndex
            query                 = ""
            filters               = $ActiveFilters
            distinct              = $true
            facetingAfterDistinct = $true
            enableRules           = $true
            ignorePlurals         = $true
            queryLanguages        = $Config.QueryLangs
            analyticsTags         = $Config.AnalyticsTags
            ruleContexts          = $Config.RuleContexts
            offset                = $offset
            length                = $Size
            clickAnalytics        = $false
        }

        $resp = Invoke-AlgoliaQuery -Config $Config -ActiveApiKey $ActiveApiKey -Requests @($req)
        $result = $resp.results[0]

        if ($null -eq $nbHits) {
            $nbHits = [int]$result.nbHits
            Write-Host "  Filtr: $ActiveFilters -> nbHits=$nbHits (max offset limit ~1000 w Algolii)" -ForegroundColor Gray
        }

        $hits = $result.hits
        if (-not $hits -or $hits.Count -eq 0) {
            break
        }

        foreach ($hit in $hits) {
            $id = if ($hit.id) { [string]$hit.id } else { [string]$hit.objectID }
            if ($id -and -not $Seen.ContainsKey($id)) {
                $Seen[$id] = $hit
                $added++
            }
        }

        Write-Host "  offset=$offset, pobrano=$($hits.Count), unikalnych łącznie=$($Seen.Count)"
        $offset += $hits.Count

        if ($offset -ge $nbHits) {
            break
        }
        if ($Delay -gt 0) {
            Start-Sleep -Milliseconds $Delay
        }
    }

    if ($null -ne $nbHits -and $offset -lt $nbHits) {
        Write-Warning "  Osiągnięto limit paginacji przy offset=$offset z nbHits=$nbHits. Użyj -ByCategory lub zawęź -Filters."
    }
    return $added
}

# --- Main ---
$config = Get-AlgoliaConfigFromHar -Path $HarPath
$activeKey = if ($ApiKey) { $ApiKey } else { $config.ApiKey }
$activeIndex = if ($IndexName) { $IndexName } else { $config.IndexName }
$activeFilters = if ($Filters) { $Filters } else { $config.Filters }

Write-Host "App ID: $($config.AppId) | Index: $activeIndex"
Show-KeyValidity -Key $activeKey

$seen = @{}

if ($ByCategory) {
    # Pobierz listę kategorii (facet categories.id) dla bazowego filtra bez kategorii
    $baseFilterNoCat = '(countries:pl) AND (language:pl) AND (tmversion:"TM6")'
    Write-Host "Pobieranie listy kategorii dla filtra: $baseFilterNoCat" -ForegroundColor Yellow

    $facetReq = @{
        type                  = "facet"
        indexName             = $activeIndex
        maxFacetHits          = 100
        query                 = ""
        facet                 = "categories.id"
        filters               = $baseFilterNoCat
        distinct              = $true
        facetingAfterDistinct = $true
        enableRules           = $true
        hitsPerPage           = 0
    }

    $facetResp = Invoke-AlgoliaQuery -Config $config -ActiveApiKey $activeKey -Requests @($facetReq)
    $facets = $facetResp.results[0].facetHits

    if (-not $facets -or $facets.Count -eq 0) {
        Write-Warning "Brak facetHits — wykonuję pojedyncze przejście dla aktywnego filtra."
        [void](Fetch-AllPages -Config $config -ActiveApiKey $activeKey -ActiveIndex $activeIndex -ActiveFilters $activeFilters -Size $PageSize -Delay $DelayMs -Seen $seen)
    } else {
        Write-Host "Znaleziono $($facets.Count) kategorii." -ForegroundColor Green
        foreach ($f in $facets) {
            $catFilter = "$baseFilterNoCat AND (categories.id:$($f.value))"
            Write-Host "Kategoria: $($f.value) (szac. $($f.count))" -ForegroundColor Cyan
            [void](Fetch-AllPages -Config $config -ActiveApiKey $activeKey -ActiveIndex $activeIndex -ActiveFilters $catFilter -Size $PageSize -Delay $DelayMs -Seen $seen)
        }
    }
} else {
    [void](Fetch-AllPages -Config $config -ActiveApiKey $activeKey -ActiveIndex $activeIndex -ActiveFilters $activeFilters -Size $PageSize -Delay $DelayMs -Seen $seen)
}

$allItems = @($seen.Values)
$allItems | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $OutputPath -Encoding UTF8
Write-Host "Gotowe! Zapisano $($allItems.Count) unikalnych przepisów do: $OutputPath" -ForegroundColor Green
