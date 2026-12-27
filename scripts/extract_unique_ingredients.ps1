param(
    [string]$InputPath = (Join-Path $PSScriptRoot "recipes_normalized.json"),
    [string]$OutputPath = (Join-Path $PSScriptRoot "ingredients_unique_norm_2.txt")
)

$ErrorActionPreference = "Stop"
$recipes = Get-Content -LiteralPath $InputPath -Raw -Encoding UTF8 | ConvertFrom-Json
$uniqueIngredients = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase
)

foreach ($recipe in $recipes) {
    foreach ($ingredient in @($recipe.ingredientsNorm)) {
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
