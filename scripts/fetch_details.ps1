param(
    [string]$InputPath = "wyniki.json",
    [string]$OutputPath = "detale.jsonl",
    [int]$DelayMs = 500,
    [int]$Limit = 0,
    [int]$MaxRetries = 3,
    [string]$Cookie = "",
    [string]$TestHtmlPath = "",
    [switch]$WriteFinalJson
)

$ErrorActionPreference = "Stop"

function Clean-Text {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return "" }
    $cleaned = [regex]::Replace($Text, '<[^>]+>', '')
    $cleaned = [System.Net.WebUtility]::HtmlDecode($cleaned)
    $cleaned = [regex]::Replace($cleaned, '\s+', ' ').Trim()
    return $cleaned
}

function Parse-RecipeHtml {
    param(
        [string]$Html,
        [string]$Id,
        [string]$Url
    )

    $recipeLd = $null
    $ratingLd = $null

    $ldMatches = [regex]::Matches($Html, '(?s)<script[^>]*type=["'']application/ld\+json["''][^>]*>(.*?)</script>')
    foreach ($m in $ldMatches) {
        $rawJson = $m.Groups[1].Value.Trim()
        if (-not $rawJson) { continue }
        try {
            $obj = $rawJson | ConvertFrom-Json
            if ($obj.'@type' -eq 'Recipe') {
                $recipeLd = $obj
            } elseif ($obj.'@type' -eq 'AggregateRating') {
                $ratingLd = $obj
            }
        } catch {
            # pomiń uszkodzony blok JSON-LD
        }
    }

    # Poziom trudności
    $difficulty = $null
    $diffMatch = [regex]::Match($Html, '(?s)<rdp-difficulty>.*?<p>(.*?)</p>.*?</rdp-difficulty>')
    if ($diffMatch.Success) {
        $difficulty = Clean-Text $diffMatch.Groups[1].Value
    }

    # Obsługiwane wersje Thermomix (TM5, TM6, TM7, ...)
    $tmVersions = @()
    $badgesMatch = [regex]::Match($Html, '(?s)<rdp-badges[^>]*id="tm-versions-modal"[^>]*>(.*?)</rdp-badges>')
    if ($badgesMatch.Success) {
        $btnMatches = [regex]::Matches($badgesMatch.Groups[1].Value, '(?s)<button[^>]*>(.*?)</button>')
        foreach ($bm in $btnMatches) {
            $v = Clean-Text $bm.Groups[1].Value
            if ($v) { $tmVersions += $v }
        }
    }

    # Wskazówki
    $hints = @()
    $hintsMatch = [regex]::Match($Html, '(?s)<h4[^>]*>\s*Wskazówki\s*</h4>\s*<ul[^>]*>(.*?)</ul>')
    if ($hintsMatch.Success) {
        $liMatches = [regex]::Matches($hintsMatch.Groups[1].Value, '(?s)<li[^>]*>(.*?)</li>')
        foreach ($lm in $liMatches) {
            $h = Clean-Text $lm.Groups[1].Value
            if ($h) { $hints += $h }
        }
    }

    # Kroki przygotowania
    $instructions = @()
    if ($recipeLd -and $recipeLd.recipeInstructions) {
        foreach ($step in $recipeLd.recipeInstructions) {
            if ($step -is [string]) {
                $instructions += Clean-Text $step
            } elseif ($step.text) {
                $instructions += Clean-Text $step.text
            }
        }
    }

    # Składniki
    $ingredients = @()
    if ($recipeLd -and $recipeLd.recipeIngredient) {
        foreach ($ing in $recipeLd.recipeIngredient) {
            $ingredients += Clean-Text ([string]$ing)
        }
    }

    $keywords = @()
    if ($recipeLd -and $recipeLd.keywords) {
        $keywords = @($recipeLd.keywords -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    }

    $canonicalUrl = $Url
    $ogMatch = [regex]::Match($Html, '<meta[^>]*property=["'']og:url["''][^>]*content=["'']([^"'']+)["'']')
    if ($ogMatch.Success) {
        $canonicalUrl = $ogMatch.Groups[1].Value
    }

    return [ordered]@{
        id           = $Id
        url          = $canonicalUrl
        title        = if ($recipeLd) { $recipeLd.name } else { $null }
        rating       = if ($ratingLd) { $ratingLd.ratingValue } else { $null }
        reviewCount  = if ($ratingLd) { $ratingLd.reviewCount } else { $null }
        difficulty   = $difficulty
        tmVersions   = $tmVersions
        prepTime     = if ($recipeLd) { $recipeLd.prepTime } else { $null }
        cookTime     = if ($recipeLd) { $recipeLd.cookTime } else { $null }
        totalTime    = if ($recipeLd) { $recipeLd.totalTime } else { $null }
        recipeYield  = if ($recipeLd) { $recipeLd.recipeYield } else { $null }
        categories   = if ($recipeLd) { @($recipeLd.recipeCategory) } else { @() }
        keywords     = $keywords
        image        = if ($recipeLd) { $recipeLd.image } else { $null }
        nutrition    = if ($recipeLd) { $recipeLd.nutrition } else { $null }
        ingredients  = $ingredients
        instructions = $instructions
        hints        = $hints
        hasJsonLd    = ($null -ne $recipeLd)
        fetchedAt    = (Get-Date).ToUniversalTime().ToString("o")
    }
}

# --- Tryb testowy na lokalnym pliku HTML ---
if ($TestHtmlPath) {
    if (-not (Test-Path -LiteralPath $TestHtmlPath)) {
        throw "Nie znaleziono pliku HTML: $TestHtmlPath"
    }
    $html = Get-Content -LiteralPath $TestHtmlPath -Raw -Encoding UTF8
    $idMatch = [regex]::Match($html, '/recipes/recipe/[^/"'']+/(r\d+)')
    $testId = if ($idMatch.Success) { $idMatch.Groups[1].Value } else { "test" }
    $parsed = Parse-RecipeHtml -Html $html -Id $testId -Url "https://cookidoo.pl/recipes/recipe/pl-PL/$testId"
    $parsed | ConvertTo-Json -Depth 10
    exit 0
}

# --- Tryb właściwy: iteracja po InputPath ---
if (-not (Test-Path -LiteralPath $InputPath)) {
    throw "Nie znaleziono pliku wejściowego: $InputPath"
}

$items = Get-Content -LiteralPath $InputPath -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not $items -or $items.Count -eq 0) {
    throw "Plik wejściowy jest pusty: $InputPath"
}

# Wznawianie: wczytaj już pobrane ID z istniejącego pliku JSONL
$doneIds = @{}
if (Test-Path -LiteralPath $OutputPath) {
    Get-Content -LiteralPath $OutputPath -Encoding UTF8 | ForEach-Object {
        if (-not $_.Trim()) { return }
        try {
            $rec = $_ | ConvertFrom-Json
            if ($rec.id) { $doneIds[[string]$rec.id] = $true }
        } catch {}
    }
    Write-Host "Wznowienie: znaleziono $($doneIds.Count) już pobranych przepisów w $OutputPath" -ForegroundColor Cyan
}

$headers = @{
    "User-Agent"      = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    "Accept"          = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
    "Accept-Language" = "pl-PL,pl;q=0.9,en-US;q=0.8,en;q=0.7"
}
if ($Cookie) {
    $headers["Cookie"] = $Cookie
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$writer = New-Object System.IO.StreamWriter($OutputPath, $true, $utf8NoBom)

$processed = 0
$skipped = 0
$failed = 0
$total = $items.Count

try {
    foreach ($item in $items) {
        $id = if ($item.id) { [string]$item.id } else { [string]$item.objectID }
        if (-not $id) { continue }

        if ($doneIds.ContainsKey($id)) {
            $skipped++
            continue
        }

        if ($Limit -gt 0 -and $processed -ge $Limit) {
            break
        }

        $url = "https://cookidoo.pl/recipes/recipe/pl-PL/$id"
        $html = $null
        $lastErr = $null

        for ($attempt = 1; $attempt -le $MaxRetries; $attempt++) {
            try {
                $resp = Invoke-WebRequest -Uri $url -Headers $headers -UseBasicParsing -TimeoutSec 30
                $html = $resp.Content
                break
            } catch {
                $lastErr = $_.Exception.Message
                $statusCode = $null
                if ($_.Exception.Response) {
                    $statusCode = [int]$_.Exception.Response.StatusCode
                }
                if ($statusCode -eq 404) {
                    Write-Warning "[$id] 404 - pomijam ($url)"
                    break
                }
                $waitMs = [math]::Max(1000, $DelayMs * [math]::Pow(2, $attempt))
                Write-Warning "[$id] Próba $attempt/$MaxRetries nieudana (HTTP $statusCode): $lastErr. Czekam $([int]$waitMs) ms..."
                Start-Sleep -Milliseconds ([int]$waitMs)
            }
        }

        if (-not $html) {
            $failed++
            continue
        }

        $details = Parse-RecipeHtml -Html $html -Id $id -Url $url
        $line = ($details | ConvertTo-Json -Depth 10 -Compress)
        $writer.WriteLine($line)
        $writer.Flush()

        $doneIds[$id] = $true
        $processed++

        if ($processed -eq 1 -or ($processed % 10 -eq 0)) {
            $statusFlag = if ($details.hasJsonLd) { "OK" } else { "BRAK JSON-LD" }
            Write-Host "[$($doneIds.Count)/$total] $id - $($details.title) [$statusFlag, składników: $($details.ingredients.Count), kroków: $($details.instructions.Count)]"
        }

        if ($DelayMs -gt 0) {
            Start-Sleep -Milliseconds $DelayMs
        }
    }
} finally {
    $writer.Close()
}

Write-Host "Zakończono. Pobrano teraz: $processed, pominięto (już były): $skipped, błędów: $failed. Plik: $OutputPath" -ForegroundColor Green

if ($WriteFinalJson -and (Test-Path -LiteralPath $OutputPath)) {
    $finalPath = [System.IO.Path]::ChangeExtension($OutputPath, ".json")
    $all = Get-Content -LiteralPath $OutputPath -Encoding UTF8 | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json }
    $all | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $finalPath -Encoding UTF8
    Write-Host "Zapisano również jako tablicę JSON: $finalPath ($($all.Count) rekordów)" -ForegroundColor Green
}
