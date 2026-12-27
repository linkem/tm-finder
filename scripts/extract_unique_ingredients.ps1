param(
    [string]$InputPath = (Join-Path $PSScriptRoot "recipes_normalized.json"),
    [string]$OutputPath = (Join-Path $PSScriptRoot "ingredients_unique_norm_3.txt")
)

$ErrorActionPreference = "Stop"
$recipes = Get-Content -LiteralPath $InputPath -Raw -Encoding UTF8 | ConvertFrom-Json
$ingredientCounts = [System.Collections.Generic.Dictionary[string, int]]::new(
    [System.StringComparer]::OrdinalIgnoreCase
)

foreach ($recipe in $recipes) {
    foreach ($ingredient in @($recipe.ingredientsNorm)) {
        if ($null -eq $ingredient) {
            continue
        }

        $value = ([string]$ingredient).Trim()
        if ($value) {
            if ($ingredientCounts.ContainsKey($value)) {
                $ingredientCounts[$value]++
            }
            else {
                $ingredientCounts[$value] = 1
            }
        }
    }
}

$rows = @("ingredient`tcount")
$rows += $ingredientCounts.GetEnumerator() |
    Sort-Object `
        @{ Expression = "Value"; Descending = $true },
        @{ Expression = "Key"; Descending = $false } |
    ForEach-Object { "{0}`t{1}" -f $_.Key, $_.Value }

$rows | Set-Content -LiteralPath $OutputPath -Encoding UTF8

Write-Host "Zapisano $($ingredientCounts.Count) unikatowych składników z liczbą wystąpień do: $OutputPath"
