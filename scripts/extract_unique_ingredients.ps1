param(
    [string]$InputPath = (Join-Path $PSScriptRoot "detale.jsonl"),
    [string]$OutputPath = (Join-Path $PSScriptRoot "ingredients_unique.txt")
)

$ErrorActionPreference = "Stop"
$uniqueIngredients = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase
)
$lineNumber = 0

foreach ($line in Get-Content -LiteralPath $InputPath -Encoding UTF8) {
    $lineNumber++
    if ([string]::IsNullOrWhiteSpace($line)) {
        continue
    }

    try {
        $recipe = ConvertFrom-Json -InputObject $line -ErrorAction Stop
    } catch {
        throw "Nieprawidłowy JSON w linii ${lineNumber}: $($_.Exception.Message)"
    }

    foreach ($ingredient in @($recipe.ingredients)) {
        if ($null -eq $ingredient) {
            continue
        }

        $value = ([string]$ingredient).Trim()
        if ($value) {
            $null = $uniqueIngredients.Add($value)
        }
    }
}

$uniqueIngredients |
    Sort-Object |
    Set-Content -LiteralPath $OutputPath -Encoding UTF8

Write-Host "Zapisano $($uniqueIngredients.Count) unikatowych składników do: $OutputPath"
