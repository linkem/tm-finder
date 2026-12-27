# Cookidoo Recipe Finder

A static, client-side recipe search application. It loads a generated recipe
dataset in the browser and provides ingredient-based search, filters, sorting,
and recipe details without requiring a backend or build step.

## How it works

```mermaid
flowchart LR
  subgraph Collection["Data collection (PowerShell)"]
    HAR["Cookidoo search HAR"] --> FetchRecipes["fetch_recipes.ps1"]
    FetchRecipes --> Base["wyniki.json"]
    Base --> FetchDetails["fetch_details.ps1"]
    FetchDetails --> Details["detale.jsonl"]
  end

  subgraph Preparation["Data preparation"]
    Base --> Normalize["normalize_data.ps1"]
    Details --> Normalize
    Config["normalize_data.config.json"] --> Normalize
    Normalize --> Normalized["recipes_normalized.json"]
    Normalize --> Bundle["recipes_data.js"]
  end

  subgraph Browser["Browser application"]
    HTML["index.html"] --> App["app.js"]
    Styles["style.css"] --> HTML
    Bundle --> App
    App --> UI["Search, filters, recipe cards, and details"]
  end
```

The data collection scripts create intermediate files. The normalizer removes
quantities, units, and preparation notes, canonicalizes ingredient names,
applies the configured ingredient groups, and writes the browser-ready
JavaScript bundle. The page loads that bundle directly as `window.RECIPES_DATA`,
then hydrates the records and builds the ingredient autocomplete and group
counts.

## Run the application

Open `index.html` in a modern browser. No local server, package installation,
or compilation is required; the HTML loads `recipes_data.js`, `app.js`, and
`style.css` locally.

The checked-in `recipes_data.js` is the dataset used by the app. If it is
missing, run the data preparation step below to generate it.

## Search and filters

- Search by recipe title, category, keyword, or normalized ingredient.
- Add ingredients to include or exclude. Included ingredients use AND matching
  by default; switch to OR to match any included ingredient.
- Ingredient autocomplete suggests concrete normalized ingredients with recipe
  counts, as well as configured ingredient groups with group counts.
- Enable related ingredients to match configured group membership. This uses
  precomputed associations in the dataset; it does not treat arbitrary
  ingredient-name substrings as matches.
- Filter by time, rating, calories, difficulty, Thermomix version, category,
  and keyword tags. Facet counts follow the filtered results, falling back to
  the full dataset when no recipes match.
- Sort by popularity (review count), rating, matching ingredients, time,
  calories, publication date, or title.
- Recipe cards load more results in pages. Select a card to see ingredients,
  hints, nutrition, recipe metadata, and a link to Cookidoo.

By default, the app requires a rating of at least 4 and includes TM6 recipes.
Use **Clear filters** to restore the default filter values.

## Refresh the dataset

The scripts below run from the `scripts` directory. Recipe collection requires
a HAR file containing a Cookidoo search request. The HAR may contain temporary
API credentials or cookies: keep it out of source control and do not share it.

```powershell
Set-Location .\scripts

# Fetch recipe search results into the base metadata list.
.\fetch_recipes.ps1 -HarPath .\har1.json -OutputPath .\wyniki.json

# Fetch recipe pages and append their details to JSON Lines.
.\fetch_details.ps1 -InputPath .\wyniki.json -OutputPath .\detale.jsonl

# Normalize ingredients and rebuild the browser bundle.
.\normalize_data.ps1 `
  -DetailsPaths .\detale.jsonl `
  -BaseListPath .\wyniki.json `
  -OutputJson .\recipes_normalized.json `
  -OutputJs ..\recipes_data.js
```

`fetch_details.ps1` can resume from an existing JSONL output, and accepts
options such as `-Limit`, `-DelayMs`, `-MaxRetries`, and `-Cookie`.
`normalize_data.ps1` reads `normalize_data.config.json` from beside the script.
Its input and output paths are relative to the current working directory.

The normalizer configuration contains:

- `unitPattern`: units and quantity text to remove from ingredient lines.
- `canonicalMap`: canonical ingredient names mapped to arrays of equivalent
  phrases, for example `"szalotka": ["cebul szalotek", "cebuli szalotki"]`.
- `ingredientTaxonomy`: group names and ingredient terms used to precompute
  each recipe's group associations.

The generated `recipes_normalized.json` and the raw collection files are
intermediate data and are ignored by Git. `recipes_data.js` is the runtime
bundle consumed by the application.

## Project files

| File | Purpose |
| --- | --- |
| `index.html` | Page structure and local script/style loading. |
| `app.js` | Client-side data hydration, autocomplete, filtering, sorting, and rendering. |
| `style.css` | Application layout and visual styles. |
| `recipes_data.js` | Generated recipe data and normalization metadata for the browser. |
| `scripts/fetch_recipes.ps1` | Retrieves recipe search results using settings extracted from a HAR file. |
| `scripts/fetch_details.ps1` | Fetches recipe pages and extracts their details into JSONL. |
| `scripts/normalize_data.ps1` | Normalizes recipe records and generates the browser bundle. |
| `scripts/normalize_data.config.json` | Ingredient units, canonical mappings, and taxonomy configuration. |
| `scripts/extract_unique_ingredients.ps1` | Optional utility to export unique raw ingredient lines from JSONL. |
