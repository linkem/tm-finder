param(
    [string[]]$DetailsPaths = @("detale.jsonl", "detale_pelne.jsonl"),
    [string]$BaseListPath = "wyniki.json",
    [string]$OutputJson = "recipes_normalized.json",
    [string]$OutputJs = "recipes_data.js"
)

$ErrorActionPreference = "Stop"

function Remove-Diacritics {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return "" }
    $s = $Text.ToLowerInvariant()
    # Jawne mapowanie polskich znaków (ł/Ł nie dekomponuje się w FormD)
    $s = $s.Replace("ą","a").Replace("ć","c").Replace("ę","e").Replace("ł","l").Replace("ń","n").Replace("ó","o").Replace("ś","s").Replace("ź","z").Replace("ż","z")
    $norm = $s.Normalize([System.Text.NormalizationForm]::FormD)
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $norm.ToCharArray()) {
        $cat = [System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch)
        if ($cat -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$sb.Append($ch)
        }
    }
    return $sb.ToString().Normalize([System.Text.NormalizationForm]::FormC)
}

function Convert-IsoDurationToMinutes {
    param([string]$Iso)
    if ([string]::IsNullOrWhiteSpace($Iso)) { return $null }
    $m = [regex]::Match($Iso, '^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$')
    if (-not $m.Success) { return $null }
    $days = if ($m.Groups[1].Value) { [int]$m.Groups[1].Value } else { 0 }
    $hours = if ($m.Groups[2].Value) { [int]$m.Groups[2].Value } else { 0 }
    $mins = if ($m.Groups[3].Value) { [int]$m.Groups[3].Value } else { 0 }
    $secs = if ($m.Groups[4].Value) { [int]$m.Groups[4].Value } else { 0 }
    return [int][math]::Round($days * 1440 + $hours * 60 + $mins + ($secs / 60.0))
}

function Convert-NutritionNumber {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    $m = [regex]::Match($Value.Replace(",", "."), '(\d+(?:\.\d+)?)')
    if (-not $m.Success) { return $null }
    return [double]::Parse($m.Groups[1].Value, [System.Globalization.CultureInfo]::InvariantCulture)
}

$unitPattern = '^(?:[\d¼½¾⅓⅔⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞]+(?:[.,/–-][\d¼½¾⅓⅔⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞]+)?\s*(?:[\d¼½¾⅓⅔⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞]+\s*)?(?:[-–]\s*[\d¼½¾⅓⅔⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞]+(?:\s*[\d¼½¾⅓⅔⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞]+)?(?:[.,/][\d¼½¾⅓⅔⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞]+)?)?\s*)?(?:płaskiej|płaskie|płaskich|czubatej|czubate|czubatych)?\s*(?:kg|dag|dkg|g|mg|l|ml|szkl\.?|szklank[aię]|szklanek|łyżk[aię]|łyżek|łyżeczk[aię]|łyżeczek|lyzk[aię]|lyzek|lyzeczk[aię]|lyzeczek|szczypt[ayę]?|szt\.?|sztuk[ai]?|ząbk[aóiów]*|ząbek|zabk[aóiów]*|zabek|pęczk[aóiów]*|pęczek|peczek|garść|garści|opak\.?|opakowani[ae]|puszk[aię]|puszek|plastr[aówy]*|plasterk[aói]*|plasterek|kropl[aei]|liść|liści[ae]?|lisc[ie]?|kawałk[aóiów]*|kawałek|gałązk[aię]|gałązek|łodyg[aię]?|łodyżk[aię]?|kromk[aię]|kromek|torebk[aię]|torebek|kostk[aię]|kostek|zestaw|porcj[aei]|do smaku|trochę|odrobinę)\b\.?\s*'

# Słownik form kanonicznych dla najczęstszych składników (na podstawie 3769 przepisów)
$canonicalMap = @{
    "wody"                          = "woda"
    "wody mineralnej"               = "woda mineralna"
    "soli"                          = "sól"
    "sol"                           = "sól"
    "czosnku"                       = "czosnek"
    "cukru"                         = "cukier"
    "cukru pudru"                   = "cukier puder"
    "cukru waniliowego"             = "cukier waniliowy"
    "cukru trzcinowego"             = "cukier trzcinowy"
    "brazowego cukru"               = "cukier brązowy"
    "brązowego cukru"               = "cukier brązowy"
    "oliwy z oliwek"                = "oliwa z oliwek"
    "masła"                         = "masło"
    "cebuli"                        = "cebula"
    "cebule"                        = "cebula"
    "cebulę"                        = "cebula"
    "cebuli szalotki"               = "szalotka"
    "cebule szalotki"               = "szalotka"
    "cebula szalotka"               = "szalotka"
    "cebuli dymki"                  = "cebula dymka"
    "cebule dymki"                  = "cebula dymka"
    "czerwonej cebuli"              = "cebula czerwona"
    "mąki pszennej"                 = "mąka pszenna"
    "mąki pszennej chlebowej"       = "mąka pszenna chlebowa"
    "mąki"                          = "mąka"
    "mleka"                         = "mleko"
    "mleczka kokosowego"            = "mleczko kokosowe"
    "soku z cytryny"                = "sok z cytryny"
    "soku z limonki"                = "sok z limonki"
    "jajka"                         = "jajko"
    "jajek"                         = "jajko"
    "jaja"                          = "jajko"
    "jaj"                           = "jajko"
    "żółtka"                        = "żółtko"
    "żółtek"                        = "żółtko"
    "białka"                        = "białko"
    "białek"                        = "białko"
    "śmietany"                      = "śmietana"
    "kwaśnej śmietany"              = "śmietana kwaśna"
    "oleju"                         = "olej"
    "oleju rzepakowego"             = "olej rzepakowy"
    "oleju sezamowego"              = "olej sezamowy"
    "marchewki"                     = "marchewka"
    "pieprzu czarnego"              = "pieprz czarny"
    "pieprzu"                       = "pieprz"
    "natki pietruszki"              = "natka pietruszki"
    "ziemniaków"                    = "ziemniak"
    "ziemniaki"                     = "ziemniak"
    "miodu"                         = "miód"
    "koncentratu bulionu warzywnego" = "koncentrat bulionu warzywnego"
    "koncentratu bulionu drobiowego" = "koncentrat bulionu drobiowego"
    "sera parmezan"                 = "parmezan"
    "sera mascarpone"               = "mascarpone"
    "sera mozzarella"               = "mozzarella"
    "sera feta"                     = "feta"
    "sera żółtego"                  = "ser żółty"
    "serka kremowego"               = "serek kremowy"
    "drożdży świeżych"              = "drożdże świeże"
    "korzenia imbiru"               = "imbir"
    "korzenia selera"               = "seler korzeniowy"
    "korzenia pietruszki"           = "pietruszka korzeń"
    "selera naciowego"              = "seler naciowy"
    "czerwonej papryki"             = "papryka czerwona"
    "papryki słodkiej"              = "papryka słodka"
    "czerwona papryczka chili"      = "papryczka chili"
    "sosu sojowego"                 = "sos sojowy"
    "proszku do pieczenia"          = "proszek do pieczenia"
    "kolendry"                      = "kolendra"
    "cukinii"                       = "cukinia"
    "migdałów"                      = "migdały"
    "bazylii"                       = "bazylia"
    "koncentratu pomidorowego"      = "koncentrat pomidorowy"
    "przecieru pomidorowego"        = "przecier pomidorowy"
    "gorzkiej czekolady"            = "czekolada gorzka"
    "białej czekolady"              = "czekolada biała"
    "pomidorów"                     = "pomidor"
    "pomidory"                      = "pomidor"
    "pomidora"                      = "pomidor"
    "krojonych pomidorów"           = "pomidory krojone"
    "suszonych pomidorów"           = "pomidory suszone"
    "tymianku"                      = "tymianek"
    "skrobi ziemniaczanej"          = "skrobia ziemniaczana"
    "skrobi kukurydzianej"          = "skrobia kukurydziana"
    "białego wina"                  = "wino białe"
    "jogurtu naturalnego"           = "jogurt naturalny"
    "jogurtu greckiego"             = "jogurt grecki"
    "szpinaku baby"                 = "szpinak baby"
    "mięty"                         = "mięta"
    "pieczarek"                     = "pieczarki"
    "makaronu"                      = "makaron"
    "koperku"                       = "koperek"
    "cynamonu"                      = "cynamon"
    "płatków owsianych"             = "płatki owsiane"
    "kakao naturalnego"             = "kakao naturalne"
    "jabłek"                        = "jabłko"
    "jabłka"                        = "jabłko"
    "orzechów włoskich"             = "orzechy włoskie"
    "orzechów laskowych"            = "orzechy laskowe"
    "orzechów pistacjowych"         = "pistacje"
    "pora"                          = "por"
    "laurowe"                       = "liść laurowy"
    "laurowy"                       = "liść laurowy"
    "bułki tartej"                  = "bułka tarta"
    "gałki muszkatołowej"           = "gałka muszkatołowa"
    "ekstraktu z wanilii"           = "ekstrakt z wanilii"
    "filetów z piersi kurczaka"     = "pierś z kurczaka"
    "majonezu"                      = "majonez"
    "ziarna ziela angielskiego"     = "ziele angielskie"
    "musztardy"                     = "musztarda"
    "truskawek"                     = "truskawki"
    "ziaren sezamu"                 = "sezam"
    "octu"                          = "ocet"
    "białego octu winnego"          = "ocet winny biały"
    "octu balsamicznego"            = "ocet balsamiczny"
    "octu jabłkowego"               = "ocet jabłkowy"
    "octu ryżowego"                 = "ocet ryżowy"
    "różyczek brokułu"              = "brokuł"
    "szczypiorku"                   = "szczypiorek"
    "zielonego groszku"             = "groszek zielony"
    "twarogu"                       = "twaróg"
    "rozmarynu"                     = "rozmaryn"
    "kminu rzymskiego"              = "kmin rzymski"
    "wiórków kokosowych"            = "wiórki kokosowe"
    "malin"                         = "maliny"
    "rodzynek"                      = "rodzynki"
    "majeranku"                     = "majeranek"
    "czarnych oliwek"               = "oliwki czarne"
    "białej ciecierzycy"            = "ciecierzyca"
    "skórki otartej z cytryny"      = "skórka z cytryny"
    "skórki z cytryny"              = "skórka z cytryny"
    "syropu klonowego"              = "syrop klonowy"
    "syropu z agawy"                = "syrop z agawy"
    "ryżu białego"                  = "ryż biały"
    "czerwonych buraków"            = "burak"
    "krewetek"                      = "krewetki"
    "mięsa wołowego"                = "wołowina"
    "banana"                        = "banan"
    "bananów"                       = "banan"
    "banany"                        = "banan"
    "cytryny"                       = "cytryna"
    "cytryn"                        = "cytryna"
    "pomarańczy"                    = "pomarańcza"
    "imbiru"                        = "imbir"
    "marchewek"                     = "marchewka"
    "ziemniaka"                     = "ziemniak"
    "pomidorków koktajlowych"       = "pomidorki koktajlowe"
    "pomidorka koktajlowego"        = "pomidorki koktajlowe"
    "jogurtu typu greckiego"        = "jogurt grecki"
    "jogurtu typu islandzkiego"     = "jogurt islandzki"
    "czerwonej papryczki chili"     = "papryczka chili"
    "papryki wędzonej"              = "papryka wędzona"
    "papryki ostrej"                = "papryka ostra"
    "zielonej papryki"              = "papryka zielona"
    "pieprzu cayenne"               = "pieprz cayenne"
    "pieprzu białego"               = "pieprz biały"
    "pieprzu syczuańskiego"         = "pieprz syczuański"
    "koncentratu bulionu mięsnego"  = "koncentrat bulionu mięsnego"
    "koncentratu bulionu wegańskiego" = "koncentrat bulionu wegańskiego"
    "orzechów nerkowca"             = "orzechy nerkowca"
    "orzechów pekan"                = "orzechy pekan"
    "orzechów"                      = "orzechy"
    "czekolady deserowej"           = "czekolada deserowa"
    "czekolady"                     = "czekolada"
    "czerwonego wina"               = "wino czerwone"
    "czerwonego octu winnego"       = "ocet winny czerwony"
    "czerwonej soczewicy"           = "soczewica czerwona"
    "zielonej soczewicy"            = "soczewica zielona"
    "czerwonej fasoli kidney"       = "fasola czerwona kidney"
    "zielonej fasolki szparagowej"  = "fasolka szparagowa zielona"
    "zielonych szparagów"           = "szparagi zielone"
    "zielonych oliwek"              = "oliwki zielone"
    "czarnej herbaty"               = "herbata czarna"
    "trawy cytrynowej"              = "trawa cytrynowa"
    "sera cheddar"                  = "cheddar"
    "sera ricotta"                  = "ricotta"
    "sera gruyère"                  = "gruyère"
    "sera gouda"                    = "gouda"
    "sera koziego"                  = "ser kozi"
    "mąki pszennej pełnoziarnistej" = "mąka pszenna pełnoziarnista"
    "mąki orkiszowej"               = "mąka orkiszowa"
    "mąki kukurydzianej"            = "mąka kukurydziana"
    "mąki tortowej"                 = "mąka tortowa"
    "mąki żytniej"                  = "mąka żytnia"
    "szynki gotowanej"              = "szynka gotowana"
    "szynki serrano"                = "szynka serrano"
    "szynki długodojrzewającej"     = "szynka długodojrzewająca"
    "schabu wieprzowego"            = "schab wieprzowy"
    "boczku parzonego"              = "boczek parzony"
    "łososia wędzonego na zimno"    = "łosoś wędzony"
    "cebuli suszonej"               = "cebula suszona"
    "czosnku niedźwiedziego"        = "czosnek niedźwiedzi"
    "śmietanki kokosowej"           = "śmietanka kokosowa"
    "śmietany uht"                  = "śmietana UHT"
}

function Normalize-Ingredient {
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw)) { return "" }
    $s = $Raw.Trim().ToLowerInvariant()
    # Usuń nawiasy z uwagami
    $s = [regex]::Replace($s, '\([^)]*\)', ' ')
    # Usuń wiodące liczby i ułamki (także unicode ½ ¼ ¾ itp. oraz zakresy typu "¼ - ½")
    $s = [regex]::Replace($s, '^\s*(?:ok\.?\s*)?[\d¼½¾⅓⅔⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞]+(?:[.,/][\d¼½¾⅓⅔⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞]+)?(?:\s*[-–]\s*[\d¼½¾⅓⅔⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞]+(?:[.,/][\d¼½¾⅓⅔⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞]+)?)?\s*', '')
    # Usuń jednostki (nawet 3x jeśli wystąpią po sobie np. "½ łyżeczki ...")
    for ($i = 0; $i -lt 3; $i++) {
        $next = [regex]::Replace($s, $unitPattern, '', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($next -eq $s) { break }
        $s = $next
    }
    # Utnij opisy po przecinku (np. "filetów ze śledzi, solonych, à la Matjas" -> "filetów ze śledzi")
    if ($s.Contains(",")) {
        $head = $s.Split(",")[0].Trim()
        if ($head.Length -ge 3) { $s = $head }
    }
    # Usuń końcówki typu "do smaku" / "do podania"
    $s = [regex]::Replace($s, '\s+do\s+(?:smaku|podania|dekoracji|smażenia|posypania|natłuszczenia|panierowania|gotowania).*$', '')
    # Usuń opisy typu "bez skóry" / "bez kości" nawet bez przecinka
    $s = [regex]::Replace($s, '\s+bez\s+(?:skóry|kości|ości|pestek|skórki).*$', '')
    $s = [regex]::Replace($s, '\s+', ' ').Trim(" .,:;-")

    # Reguły wzorcowe dla częstych rodzin (łapią wszystkie odmiany)
    if ($s -match '^(?:mięs[ao]\s+z\s+)?(?:udek|udka|udko|udkiem)\s+(?:z\s+)?kurczak') { return "udko z kurczaka" }
    if ($s -match '^(?:podudzi|podudzia|podudzie|pałek|pałki)\s+(?:z\s+)?kurczak') { return "podudzie z kurczaka" }
    if ($s -match '^(?:filet(?:a|y|ów|u)?\s+z\s+)?piers[i]?\s+(?:z\s+)?kurczak') { return "pierś z kurczaka" }
    if ($s -match '^(?:filet(?:a|y|ów|u)?\s+z\s+)?piers[i]?\s+(?:z\s+)?indyk') { return "pierś z indyka" }
    if ($s -match '^(?:filet(?:a|y|ów|u)?\s+z\s+)?piers[i]?\s+(?:z\s+)?kaczk') { return "pierś z kaczki" }
    if ($s -match '^(?:skrzydełek|skrzydełka|skrzydełko)\s+(?:z\s+)?kurczak') { return "skrzydełka z kurczaka" }
    if ($s -match '^(?:nóg|nogi|noga|mięs[ao]\s+z\s+nogi)\s+(?:z\s+)?kurczak') { return "noga z kurczaka" }
    if ($s -match '^mięs[ao]\s+z\s+kurczak') { return "mięso z kurczaka" }
    if ($s -match '^mięs[ao]\s+z\s+indyk') { return "mięso z indyka" }
    if ($s -match '^mięs[ao]\s+mielon') { return "mięso mielone" }
    if ($s -match '^(?:mięs[ao]\s+wieprzow|wieprzowin)') { return "wieprzowina" }
    if ($s -match '^wołowin') { return "wołowina" }
    if ($s -match '^cielęcin') { return "cielęcina" }
    if ($s -match '^jagnięcin') { return "jagnięcina" }
    if ($s -match '^polędwic(?:a|y)\s+wieprzow') { return "polędwica wieprzowa" }
    if ($s -match '^polędwiczk[ia]|^polędwiczek') {
        if ($s -match 'wieprzow') { return "polędwiczki wieprzowe" }
        if ($s -match 'drobiow') { return "polędwiczki drobiowe" }
    }
    if ($s -match '^(?:steki\s+z\s+)?polędwic(?:a|y)\s+wołow') { return "polędwica wołowa" }
    if ($s -match '^polędwic(?:a|y)\s+z\s+dorsz') { return "polędwica z dorsza" }
    if ($s -match '^karkówk[ai]\s+wieprzow') { return "karkówka wieprzowa" }
    if ($s -match '^żeberek\s+wieprzow|^żeberka\s+wieprzow') { return "żeberka wieprzowe" }
    if ($s -match '^(?:mięs[ao]\s+z\s+)?łopatki\s+wieprzow') { return "łopatka wieprzowa" }
    if ($s -match '^(?:mięs[ao]\s+z\s+)?łopatki\s+jagnięc') { return "łopatka jagnięca" }
    if ($s -match '^(?:chudego\s+)?boczku\s+wędzon|^wędzonego\s+boczku') { return "boczek wędzony" }
    if ($s -match '^(?:surowego\s+|chudego\s+)?boczku$') { return "boczek" }
    if ($s -match '^szynk[ai]$') { return "szynka" }
    if ($s -match '^szynk[ai]\s+parmeńsk') { return "szynka parmeńska" }
    if ($s -match '^szynk[ai]\s+szwarcwaldzk') { return "szynka szwarcwaldzka" }
    if ($s -match '^szynk[ai]\s+drobiow') { return "szynka drobiowa" }
    if ($s -match '^kiełbas[ay]\s+chorizo') { return "chorizo" }
    if ($s -match '^kiełbas[ay]\s+wieprzow') { return "kiełbasa wieprzowa" }
    if ($s -match '^kiełbas[ay]$') { return "kiełbasa" }
    if ($s -match '^biał(?:ej|ych)\s+kiełbas') { return "biała kiełbasa" }
    if ($s -match '^boczniak(?:ów|i)?$') { return "boczniaki" }

    if ($canonicalMap.ContainsKey($s)) {
        return $canonicalMap[$s]
    }
    return $s
}

function Ensure-StringArray {
    param($Value)
    if ($null -eq $Value) { return @() }
    if ($Value -is [string]) {
        if ([string]::IsNullOrWhiteSpace($Value)) { return @() }
        return @($Value.Trim())
    }
    $out = @()
    foreach ($el in $Value) {
        if ($null -ne $el) {
            $t = [string]$el
            if (-not [string]::IsNullOrWhiteSpace($t)) { $out += $t.Trim() }
        }
    }
    return $out
}

# 1. Wczytaj bazową listę (wyniki.json) jako słownik metadanych
$baseMap = @{}
if (Test-Path -LiteralPath $BaseListPath) {
    $baseItems = Get-Content -LiteralPath $BaseListPath -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($b in $baseItems) {
        $bid = if ($b.id) { [string]$b.id } else { [string]$b.objectID }
        if ($bid) { $baseMap[$bid] = $b }
    }
    Write-Host "Wczytano bazę ${BaseListPath}: $($baseMap.Count) wpisów" -ForegroundColor Cyan
}

# 2. Wczytaj wszystkie wskazane pliki JSONL z detalami
$byId = @{}
foreach ($path in $DetailsPaths) {
    if (-not (Test-Path -LiteralPath $path)) {
        Write-Host "Pominięto nieistniejący plik: $path" -ForegroundColor DarkGray
        continue
    }
    $count = 0
    Get-Content -LiteralPath $path -Encoding UTF8 | ForEach-Object {
        $line = $_.Trim()
        if (-not $line) { return }
        try {
            $obj = $line | ConvertFrom-Json
            if (-not $obj.id) { return }
            $id = [string]$obj.id
            if (-not $byId.ContainsKey($id)) {
                $byId[$id] = $obj
            } else {
                # Nadpisz tylko jeśli nowy wpis ma więcej informacji (np. instrukcje lub tagi)
                $old = $byId[$id]
                $oldScore = (Ensure-StringArray $old.instructions).Count * 10 + (Ensure-StringArray $old.keywords).Count + (Ensure-StringArray $old.ingredients).Count
                $newScore = (Ensure-StringArray $obj.instructions).Count * 10 + (Ensure-StringArray $obj.keywords).Count + (Ensure-StringArray $obj.ingredients).Count
                if ($newScore -ge $oldScore) {
                    $byId[$id] = $obj
                }
            }
            $count++
        } catch {
            # pomiń uszkodzoną linię
        }
    }
    Write-Host "Wczytano $path : $count linii (unikalnych łącznie: $($byId.Count))" -ForegroundColor Cyan
}

if ($byId.Count -eq 0) {
    throw "Brak rekordów do znormalizowania."
}

# 3. Normalizacja
$normalized = New-Object System.Collections.Generic.List[object]

foreach ($id in ($byId.Keys | Sort-Object)) {
    $d = $byId[$id]
    $b = if ($baseMap.ContainsKey($id)) { $baseMap[$id] } else { $null }

    $title = if ($d.title) { [string]$d.title } elseif ($b -and $b.title) { [string]$b.title } else { $id }
    $rating = if ($null -ne $d.rating) { [double]$d.rating } elseif ($b -and $null -ne $b.rating) { [double]$b.rating } else { $null }
    $reviewCount = if ($null -ne $d.reviewCount) { [int]$d.reviewCount } elseif ($b -and $null -ne $b.numberOfRatings) { [int]$b.numberOfRatings } else { 0 }
    $publishedAt = if ($b -and $b.publishedAt) { [string]$b.publishedAt } else { $null }

    $prepMin = Convert-IsoDurationToMinutes $d.prepTime
    $cookMin = Convert-IsoDurationToMinutes $d.cookTime
    $totalMin = Convert-IsoDurationToMinutes $d.totalTime
    if ($null -eq $totalMin -and $b -and $b.totalTime) {
        $totalMin = [int][math]::Round(([double]$b.totalTime) / 60.0)
    }

    $kcal = $null; $carbs = $null; $fat = $null; $protein = $null
    if ($d.nutrition) {
        $kcal = Convert-NutritionNumber $d.nutrition.calories
        $carbs = Convert-NutritionNumber $d.nutrition.carbohydrateContent
        $fat = Convert-NutritionNumber $d.nutrition.fatContent
        $protein = Convert-NutritionNumber $d.nutrition.proteinContent
    }

    $categories = @(Ensure-StringArray $d.categories)
    $keywords = @(Ensure-StringArray $d.keywords)
    $tmVersions = @(Ensure-StringArray $d.tmVersions)
    $ingredients = @(Ensure-StringArray $d.ingredients)
    $instructions = @(Ensure-StringArray $d.instructions)
    $hints = @(Ensure-StringArray $d.hints)

    $ingredientsNorm = @()
    $ingredientsSeen = @{}
    foreach ($ing in $ingredients) {
        $ni = Normalize-Ingredient $ing
        if ($ni -and -not $ingredientsSeen.ContainsKey($ni)) {
            $ingredientsSeen[$ni] = $true
            $ingredientsNorm += $ni
        }
    }

    $searchParts = @($title) + $categories + $keywords + $ingredientsNorm
    $searchText = Remove-Diacritics ($searchParts -join " | ")
    $ingredientsSearch = Remove-Diacritics ($ingredientsNorm -join " | ")

    $rec = [ordered]@{
        id                = $id
        url               = if ($d.url) { [string]$d.url } else { "https://cookidoo.pl/recipes/recipe/pl-PL/$id" }
        title             = $title
        titleFold         = Remove-Diacritics $title
        rating            = $rating
        reviewCount       = $reviewCount
        difficulty        = if ($d.difficulty) { [string]$d.difficulty } else { $null }
        tmVersions        = $tmVersions
        prepMin           = $prepMin
        cookMin           = $cookMin
        totalMin          = $totalMin
        recipeYield       = if ($d.recipeYield) { [string]$d.recipeYield } else { $null }
        publishedAt       = $publishedAt
        categories        = $categories
        keywords          = $keywords
        image             = if ($d.image) { [string]$d.image } else { $null }
        kcal              = $kcal
        carbs             = $carbs
        fat               = $fat
        protein           = $protein
        ingredients       = $ingredients
        ingredientsNorm   = $ingredientsNorm
        ingredientsSearch = $ingredientsSearch
        instructions      = $instructions
        hints             = $hints
        searchText        = $searchText
    }
    $normalized.Add($rec)
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$jsonText = $normalized | ConvertTo-Json -Depth 10 -Compress
[System.IO.File]::WriteAllText((Join-Path (Get-Location) $OutputJson), $jsonText, $utf8NoBom)

$jsText = "window.RECIPES_DATA = " + $jsonText + ";"
[System.IO.File]::WriteAllText((Join-Path (Get-Location) $OutputJs), $jsText, $utf8NoBom)

$withInstr = ($normalized | Where-Object { $_.instructions.Count -gt 0 }).Count
$withTags = ($normalized | Where-Object { $_.keywords.Count -gt 0 }).Count
Write-Host "Gotowe! Znormalizowano $($normalized.Count) przepisów." -ForegroundColor Green
Write-Host "  - z tagami: $withTags"
Write-Host "  - z krokami przygotowania: $withInstr"
Write-Host "  - zapisano: $OutputJson ($([math]::Round((Get-Item $OutputJson).Length / 1KB, 1)) KB)"
Write-Host "  - zapisano: $OutputJs ($([math]::Round((Get-Item $OutputJs).Length / 1KB, 1)) KB)"
