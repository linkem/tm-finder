(() => {
  const PAGE_SIZE = 24;

  const state = {
    recipes: [],
    filtered: [],
    shown: PAGE_SIZE,
    query: "",
    includeIngredients: [],
    excludeIngredients: [],
    matchMode: "all",
    maxTime: null,
    minRating: 4,
    maxKcal: null,
    expandSynonyms: true,
    difficulty: new Set(),
    tmVersions: new Set(["TM6"]),
    categories: new Set(),
    tags: new Set(),
    tagFilterText: "",
    sort: "reviews",
    ingredientVocab: [],
    ingredientGroupCounts: new Map(),
    activeSuggestionIdx: -1
  };

  const els = {
    stats: document.getElementById("dataset-stats"),
    resetBtn: document.getElementById("reset-filters"),
    searchInput: document.getElementById("search-input"),
    sortSelect: document.getElementById("sort-select"),
    includeInput: document.getElementById("include-input"),
    includeSuggestions: document.getElementById("include-suggestions"),
    includeChips: document.getElementById("include-chips"),
    excludeInput: document.getElementById("exclude-input"),
    excludeSuggestions: document.getElementById("exclude-suggestions"),
    excludeChips: document.getElementById("exclude-chips"),
    maxTime: document.getElementById("max-time"),
    minRating: document.getElementById("min-rating"),
    maxKcal: document.getElementById("max-kcal"),
    matchMode: document.getElementById("match-mode"),
    expandSynonyms: document.getElementById("expand-synonyms"),
    difficultyFacets: document.getElementById("difficulty-facets"),
    tmFacets: document.getElementById("tm-facets"),
    categoryFacets: document.getElementById("category-facets"),
    tagSearch: document.getElementById("tag-search"),
    tagFacets: document.getElementById("tag-facets"),
    resultsCount: document.getElementById("results-count"),
    activeSummary: document.getElementById("active-summary"),
    grid: document.getElementById("cards-grid"),
    loadMore: document.getElementById("load-more"),
    modalBackdrop: document.getElementById("modal-backdrop"),
    modalClose: document.getElementById("modal-close"),
    modalBody: document.getElementById("modal-body")
  };

  const POLISH_MAP = {
    "ą": "a", "ć": "c", "ę": "e", "ł": "l", "ń": "n",
    "ó": "o", "ś": "s", "ź": "z", "ż": "z"
  };

  function fold(text) {
    if (!text) return "";
    return String(text)
      .toLowerCase()
      .replace(/[ąćęłńóśźż]/g, (ch) => POLISH_MAP[ch] || ch)
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "");
  }

  const ingredientCanonicalMap = new Map(
    Object.entries(window.RECIPES_INGREDIENT_MAP || {})
      .map(([from, to]) => [fold(from), fold(to)])
  );

  function normalizeIngredientTerm(term) {
    const normalized = fold(term).trim();
    return ingredientCanonicalMap.get(normalized) || normalized;
  }

  function escapeHtml(text) {
    return String(text ?? "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function formatMinutes(min) {
    if (min == null || Number.isNaN(min)) return "—";
    if (min < 60) return `${min} min`;
    const h = Math.floor(min / 60);
    const m = min % 60;
    return m === 0 ? `${h} godz.` : `${h} godz. ${m} min`;
  }

  function asArray(val) {
    if (Array.isArray(val)) return val;
    if (val == null || val === "") return [];
    return [val];
  }

  function hydrateRecipes(rawList) {
    return rawList.map((r) => {
      const categories = asArray(r.categories);
      const keywords = asArray(r.keywords);
      const tmVersions = asArray(r.tmVersions);
      const ingredients = asArray(r.ingredients);
      const ingredientsNorm = asArray(r.ingredientsNorm);
      const hints = asArray(r.hints);

      const textSearch = fold([r.title, ...categories, ...keywords].join(" | "));

      return {
        ...r,
        categories,
        keywords,
        tmVersions,
        ingredients,
        ingredientsNorm,
        hints,
        _titleFold: r.titleFold ? fold(r.titleFold) : fold(r.title),
        _textSearch: textSearch,
        _pubTs: r.publishedAt ? Date.parse(r.publishedAt) || 0 : 0
      };
    });
  }

  function buildIngredientVocab() {
    const map = new Map();
    for (const r of state.recipes) {
      const seenInRecipe = new Set();
      for (const ing of r.ingredientsNorm) {
        if (!ing || ing.length < 2) continue;
        const key = ing.trim().toLowerCase();
        if (seenInRecipe.has(key)) continue;
        seenInRecipe.add(key);
        map.set(key, (map.get(key) || 0) + 1);
      }
    }
    state.ingredientVocab = [...map.entries()]
      .map(([name, count]) => ({ name, fold: fold(name), count }))
      .sort((a, b) => b.count - a.count || a.fold.localeCompare(b.fold, "pl"));
  }

  function createIngredientAutocomplete(inputEl, suggestionsEl, getTargetArray) {
    let activeIdx = -1;

    function hide() {
      suggestionsEl.hidden = true;
      suggestionsEl.innerHTML = "";
      activeIdx = -1;
    }

    function addTerm(term) {
      addChips(getTargetArray(), term);
      inputEl.value = "";
      hide();
      state.shown = PAGE_SIZE;
      renderAll();
    }

    function updateActive() {
      const items = suggestionsEl.querySelectorAll(".suggestion-item");
      items.forEach((el, idx) => {
        el.classList.toggle("is-active", idx === activeIdx);
      });
    }

    function render() {
      const raw = inputEl.value;
      const currentPart = raw.includes(",") ? raw.split(",").pop() : raw;
      const q = normalizeIngredientTerm(currentPart.trim());

      if (!q) {
        hide();
        return;
      }

      const qStem = stemPl(q);
      const already = new Set(getTargetArray());

      const matches = [];
      const seenSuggestions = new Set();

      // 1. Podpowiadaj również nazwy grup z taksonomii (np. kurczak, mięso, nabiał, orzech)
      if (state.expandSynonyms) {
        for (const groupKey of Object.keys(INGREDIENT_TAXONOMY)) {
          if (already.has(groupKey)) continue;
          const exact = groupKey === q;
          const starts = groupKey.startsWith(q);
          const contains = !starts && (groupKey.includes(q) || (qStem.length >= 3 && groupKey.includes(qStem)));
          if (!starts && !contains) continue;
          seenSuggestions.add(groupKey);
          matches.push({
            item: {
              name: groupKey,
              fold: groupKey,
              count: state.ingredientGroupCounts.get(groupKey) || 0,
              isGroup: true
            },
            score: exact ? 4 : starts ? 1 : 0
          });
        }
      }

      // 2. Konkretne znormalizowane składniki z bazy
      for (const item of state.ingredientVocab) {
        const itemFold = normalizeIngredientTerm(item.fold);
        if (already.has(itemFold) || seenSuggestions.has(itemFold)) continue;
        const exact = itemFold === q;
        const starts = itemFold.startsWith(q);
        const contains = !starts && (itemFold.includes(q) || (qStem.length >= 3 && itemFold.includes(qStem)));
        if (!starts && !contains) continue;
        matches.push({
          item: { ...item, fold: itemFold },
          score: exact ? 5 : starts ? 3 : 1
        });
      }

      matches.sort((a, b) =>
        (b.item.isGroup ? 1 : 0) - (a.item.isGroup ? 1 : 0) ||
        b.score - a.score ||
        (b.item.count || 0) - (a.item.count || 0)
      );
      const top = matches.slice(0, 10);

      if (top.length === 0) {
        hide();
        return;
      }

      suggestionsEl.innerHTML = "";
      activeIdx = -1;

      top.forEach(({ item }, idx) => {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "suggestion-item";
        const rightLabel = item.isGroup ? `${item.count} • grupa` : String(item.count);
        btn.innerHTML = `<span>${escapeHtml(item.name)}</span><span class="suggestion-item__count">${rightLabel}</span>`;
        btn.addEventListener("mousedown", (e) => {
          e.preventDefault();
          const prefix = raw.includes(",") ? raw.split(",").slice(0, -1).join(",") + "," : "";
          addTerm(prefix + item.name);
        });
        btn.addEventListener("mouseenter", () => {
          activeIdx = idx;
          updateActive();
        });
        suggestionsEl.appendChild(btn);
      });

      suggestionsEl.hidden = false;
    }

    inputEl.addEventListener("input", render);
    inputEl.addEventListener("blur", () => setTimeout(hide, 150));
    inputEl.addEventListener("keydown", (e) => {
      const items = suggestionsEl.querySelectorAll(".suggestion-item");
      const isOpen = !suggestionsEl.hidden && items.length > 0;

      if (e.key === "ArrowDown" && isOpen) {
        e.preventDefault();
        activeIdx = (activeIdx + 1) % items.length;
        updateActive();
        return;
      }
      if (e.key === "ArrowUp" && isOpen) {
        e.preventDefault();
        activeIdx = activeIdx <= 0 ? items.length - 1 : activeIdx - 1;
        updateActive();
        return;
      }
      if (e.key === "Escape" && isOpen) {
        e.preventDefault();
        hide();
        return;
      }
      if (e.key === "Enter" || e.key === ",") {
        e.preventDefault();
        if (e.key === "Enter" && isOpen && activeIdx >= 0) {
          const chosen = items[activeIdx].querySelector("span")?.textContent || "";
          const raw = inputEl.value;
          const prefix = raw.includes(",") ? raw.split(",").slice(0, -1).join(",") + "," : "";
          addTerm(prefix + chosen);
          return;
        }
        if (inputEl.value.trim()) {
          addTerm(inputEl.value);
        }
      }
    });

    return { hide };
  }

  const includeAC = createIngredientAutocomplete(
    els.includeInput,
    els.includeSuggestions,
    () => state.includeIngredients
  );
  const excludeAC = createIngredientAutocomplete(
    els.excludeInput,
    els.excludeSuggestions,
    () => state.excludeIngredients
  );

  function setDataset(rawList, sourceLabel) {
    state.recipes = hydrateRecipes(rawList);
    buildIngredientVocab();
    buildIngredientGroupCounts();
    const withTags = state.recipes.filter((r) => r.keywords.length > 0).length;
    els.stats.textContent = `${state.recipes.length} przepisów • z tagami: ${withTags}${sourceLabel ? " (" + sourceLabel + ")" : ""}`;
    renderAll();
  }

  function stemPl(word) {
    if (!word || word.length < 4) return word;
    // Krótki stemmer dla polskich końcówek (składniki w dop./mn./lp.)
    return word.replace(/(owych|owego|owej|owym|owie|ami|ach|ów|ow|ek|ki|ka|ku|ke|ie|ia|ii|io|ą|ę|y|i|a|e|o|u)$/, "");
  }

  // Jednokierunkowa taksonomia składników: pojęcie ogólne -> bardziej szczegółowe
  const INGREDIENT_TAXONOMY = {
    "cebula": ["cebula", "szalotka", "dymka", "cebulka"],
    "jajko": ["jajko", "jajo", "zoltko", "bialko"],
    "jajo": ["jajko", "jajo", "zoltko", "bialko"],
    "cukier": ["cukier", "puder", "trzcinowy", "waniliowy", "zelujacy"],
    "drozdze": ["drozdz"],
    "maka": ["maka", "pszenna", "orkiszowa", "zytnia", "gryczana", "kukurydziana", "ryzowa", "migdalowa", "kokosowa"],
    "pomidor": ["pomidor", "passata", "przecier pomidorowy", "koncentrat pomidorowy"],
    "papryka": ["papryka", "chili", "chilli", "jalapeno", "pepperoni"],
    "olej": ["olej", "oliwa", "rzepakowy", "slonecznikowy", "sezamowy", "lniany"],
    "ser": ["ser", "parmezan", "mozzarella", "feta", "cheddar", "mascarpone", "ricotta", "twarog", "gouda", "camembert", "brie", "halloumi", "gorgonzola", "pecorino", "grana padano"],
    "nabial": ["mleko", "smietana", "smietanka", "jogurt", "kefir", "maslanka", "maslo", "twarog", "ser", "mascarpone", "ricotta", "feta", "parmezan", "mozzarella"],
    "orzech": ["orzech", "wloskie", "laskowe", "pistacj", "migdal", "nerkowc", "pekan", "arachid", "makadamia", "pinii"],
    "cytrus": ["cytryna", "limonka", "pomarancz", "grejpfrut", "mandarynk"],
    "ryba": ["ryba", "losos", "dorsz", "tunczyk", "sledz", "pstrag", "makrel", "mintaj", "sandacz", "halibut", "szprot", "sardynk"],
    "owoce morza": ["krewetk", "malz", "kalmar", "osmiornic", "przegrzebk"],
    "drob": ["kurczak", "indyk", "kaczk", "ges"],
    "kurczak": ["kurczak", "piers z kurczaka", "udko z kurczaka", "podudzie z kurczaka", "skrzydelka z kurczaka", "noga z kurczaka", "tuszka z kurczaka"],
    "wieprzowina": ["wieprzowina", "schab", "karkowka", "poledwica wieprzowa", "poledwiczki wieprzowe", "lopatka wieprzowa", "zeberka wieprzowe", "boczek", "kielbasa wieprzowa"],
    "wolowina": ["wolowina", "poledwica wolowa", "antrykot", "rostbef"],
    "boczek": ["boczek", "boczek wedzony", "boczek parzony"],
    "szynka": ["szynka", "szynka gotowana", "szynka parmenska", "szynka serrano", "szynka szwarcwaldzka", "szynka dlugodojrzewajaca", "szynka drobiowa"],
    "kielbasa": ["kielbasa", "kielbasa wieprzowa", "biala kielbasa", "chorizo"],
    "mieso": ["kurczak", "indyk", "kaczk", "wolowin", "wieprzowin", "cielecin", "jagniecin", "boczek", "szynk", "kielbas", "chorizo", "mieso", "schab", "poledwic", "karkowk", "lopatk", "zeberk"],
    "grzyb": ["grzyb", "pieczark", "borowik", "kurk", "podgrzybek", "boczniak", "shiitake", "prawdziwek"],
    "ziola": ["bazylia", "oregano", "tymianek", "rozmaryn", "pietruszk", "koperek", "kolendr", "mieta", "majeranek", "szalwi", "szczypiorek", "estragon", "lubczyk"],
    "ocet": ["ocet", "winny", "balsamiczny", "jablkowy", "ryzowy", "spirytusowy"],
    "czekolada": ["czekolad", "kakao"],
    "makaron": ["makaron", "spaghetti", "penne", "fusilli", "tagliatelle", "lasagne", "rigatoni", "farfalle", "soba", "udon", "ramen"],
    "ryz": ["ryz", "basmati", "jasminowy", "arborio"],
    "salata": ["salata", "rukola", "roszponka", "szpinak"],
    "straczki": ["fasol", "ciecierzyc", "soczewic", "groch", "bob"],
    "fasola": ["fasol", "ciecierzyc", "soczewic"],
    "owoce jagodowe": ["jagod", "borowk", "malin", "truskawk", "jezyn", "porzeczk"],
    "smietana": ["smietana", "smietanka", "kremowk", "mascarpone"]
  };

  function expandTerm(token) {
    const f = normalizeIngredientTerm(token);
    const related = state.expandSynonyms
      ? (INGREDIENT_TAXONOMY[f] || [])
          .map(normalizeIngredientTerm)
          .filter((candidate) => candidate !== f)
      : [];
    return { exact: f, related };
  }

  function matchesIngredientToken(ingredients, token) {
    if (!token) return true;
    const { exact, related } = expandTerm(token);
    return matchesIngredientCandidates(ingredients, exact, related);
  }

  function matchesIngredientCandidates(ingredients, exact, related) {
    for (const ingredient of ingredients) {
      const normalizedIngredient = normalizeIngredientTerm(ingredient);
      const words = normalizedIngredient.split(/\s+/).map(normalizeIngredientTerm);
      if (ingredientMatchesCandidates(normalizedIngredient, words, exact, related)) return true;
    }
    return false;
  }

  function ingredientMatchesCandidates(normalizedIngredient, words, exact, related) {
    if (normalizedIngredient === exact || words.includes(exact)) return true;
    return related.some((candidate) =>
      normalizedIngredient === candidate || words.some((word) => word.startsWith(candidate))
    );
  }

  function buildIngredientGroupCounts() {
    const groups = Object.entries(INGREDIENT_TAXONOMY).map(([key, children]) => {
      const exact = normalizeIngredientTerm(key);
      return {
        key,
        exact,
        related: children
          .map(normalizeIngredientTerm)
          .filter((candidate) => candidate !== exact)
      };
    });
    const counts = new Map(groups.map(({ key }) => [key, 0]));
    const ingredientMatches = new Map();

    for (const recipe of state.recipes) {
      const matchedGroups = new Set();
      const ingredients = recipe.ingredientsNorm.length ? recipe.ingredientsNorm : recipe.ingredients;
      for (const ingredient of ingredients) {
        const normalizedIngredient = normalizeIngredientTerm(ingredient);
        if (!ingredientMatches.has(normalizedIngredient)) {
          const words = normalizedIngredient.split(/\s+/).map(normalizeIngredientTerm);
          const matches = groups
            .filter(({ exact, related }) =>
              ingredientMatchesCandidates(normalizedIngredient, words, exact, related)
            )
            .map(({ key }) => key);
          ingredientMatches.set(normalizedIngredient, matches);
        }
        for (const key of ingredientMatches.get(normalizedIngredient)) {
          matchedGroups.add(key);
        }
      }
      for (const key of matchedGroups) {
        counts.set(key, counts.get(key) + 1);
      }
    }

    state.ingredientGroupCounts = counts;
  }

  function matchesTextToken(haystack, token) {
    return !token || haystack.includes(fold(token));
  }

  function matchesRecipeQueryToken(recipe, token) {
    return matchesTextToken(recipe._textSearch, token) ||
      matchesIngredientToken(
        recipe.ingredientsNorm.length ? recipe.ingredientsNorm : recipe.ingredients,
        token
      );
  }

  function parseChipInput(raw) {
    return raw
      .split(/[,;]+/)
      .map((s) => normalizeIngredientTerm(s))
      .filter(Boolean);
  }

  function addChips(targetArray, raw) {
    const terms = parseChipInput(raw);
    for (const t of terms) {
      if (!targetArray.includes(t)) targetArray.push(t);
    }
  }

  function renderChipBar(container, items, cls, onRemove) {
    container.innerHTML = "";
    items.forEach((term) => {
      const chip = document.createElement("span");
      chip.className = `chip ${cls}`;
      chip.innerHTML = `${escapeHtml(term)} <button type="button" aria-label="Usuń ${escapeHtml(term)}">&times;</button>`;
      chip.querySelector("button").addEventListener("click", () => {
        onRemove(term);
        state.shown = PAGE_SIZE;
        renderAll();
      });
      container.appendChild(chip);
    });
  }

  function computeFiltered() {
    const queryTokens = fold(state.query).split(/\s+/).filter(Boolean);
    const inc = state.includeIngredients;
    const exc = state.excludeIngredients;

    const results = [];

    for (const r of state.recipes) {
      if (state.maxTime != null && (r.totalMin == null || r.totalMin > state.maxTime)) continue;
      if (state.minRating != null && (r.rating == null || r.rating < state.minRating)) continue;
      if (state.maxKcal != null && (r.kcal == null || r.kcal > state.maxKcal)) continue;

      if (state.difficulty.size > 0 && !state.difficulty.has(r.difficulty || "")) continue;
      if (state.tmVersions.size > 0 && !r.tmVersions.some((v) => state.tmVersions.has(v))) continue;
      if (state.categories.size > 0 && !r.categories.some((c) => state.categories.has(c))) continue;
      if (state.tags.size > 0) {
        let allTagsOk = true;
        for (const t of state.tags) {
          if (!r.keywords.includes(t)) {
            allTagsOk = false;
            break;
          }
        }
        if (!allTagsOk) continue;
      }

      if (queryTokens.length > 0) {
        let ok = true;
        for (const tok of queryTokens) {
          if (!matchesRecipeQueryToken(r, tok)) {
            ok = false;
            break;
          }
        }
        if (!ok) continue;
      }

      if (exc.length > 0) {
        if (exc.some((term) => matchesIngredientToken(
          r.ingredientsNorm.length ? r.ingredientsNorm : r.ingredients,
          term
        ))) continue;
      }

      let matchedCount = 0;
      if (inc.length > 0) {
        for (const term of inc) {
          if (matchesIngredientToken(
            r.ingredientsNorm.length ? r.ingredientsNorm : r.ingredients,
            term
          )) matchedCount++;
        }
        if (state.matchMode === "all" && matchedCount < inc.length) continue;
        if (state.matchMode === "any" && matchedCount === 0) continue;
      }

      results.push({ recipe: r, matchedCount });
    }

    results.sort((a, b) => {
      const ra = a.recipe;
      const rb = b.recipe;
      switch (state.sort) {
        case "match":
          if (b.matchedCount !== a.matchedCount) return b.matchedCount - a.matchedCount;
          if (ra.ingredientsNorm.length !== rb.ingredientsNorm.length) {
            return ra.ingredientsNorm.length - rb.ingredientsNorm.length;
          }
          return (rb.rating || 0) - (ra.rating || 0);
        case "reviews":
          return (rb.reviewCount || 0) - (ra.reviewCount || 0);
        case "time":
          return (ra.totalMin ?? 99999) - (rb.totalMin ?? 99999);
        case "kcal":
          return (ra.kcal ?? 99999) - (rb.kcal ?? 99999);
        case "newest":
          return rb._pubTs - ra._pubTs;
        case "title":
          return ra._titleFold.localeCompare(rb._titleFold, "pl");
        case "rating":
        default:
          if ((rb.rating || 0) !== (ra.rating || 0)) return (rb.rating || 0) - (ra.rating || 0);
          return (rb.reviewCount || 0) - (ra.reviewCount || 0);
      }
    });

    state.filtered = results;
  }

  function countFacet(items, getter) {
    const map = new Map();
    for (const item of items) {
      const vals = getter(item.recipe);
      for (const v of vals) {
        if (!v) continue;
        map.set(v, (map.get(v) || 0) + 1);
      }
    }
    return [...map.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0], "pl"));
  }

  function renderChipFacets(container, entries, activeSet) {
    container.innerHTML = "";
    if (entries.length === 0) {
      container.innerHTML = `<span class="facet-item__count">Brak</span>`;
      return;
    }
    for (const [val, count] of entries) {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "chip" + (activeSet.has(val) ? " is-active" : "");
      btn.textContent = `${val} (${count})`;
      btn.addEventListener("click", () => {
        if (activeSet.has(val)) activeSet.delete(val);
        else activeSet.add(val);
        state.shown = PAGE_SIZE;
        renderAll();
      });
      container.appendChild(btn);
    }
  }

  function renderListFacets(container, entries, activeSet, filterText = "") {
    container.innerHTML = "";
    const ft = fold(filterText);
    const visible = ft ? entries.filter(([v]) => fold(v).includes(ft)) : entries;

    if (visible.length === 0) {
      container.innerHTML = `<span class="facet-item__count">Brak pasujących pozycji</span>`;
      return;
    }

    for (const [val, count] of visible.slice(0, 60)) {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "facet-item" + (activeSet.has(val) ? " is-active" : "");
      btn.innerHTML = `<span>${escapeHtml(val)}</span><span class="facet-item__count">${count}</span>`;
      btn.addEventListener("click", () => {
        if (activeSet.has(val)) activeSet.delete(val);
        else activeSet.add(val);
        state.shown = PAGE_SIZE;
        renderAll();
      });
      container.appendChild(btn);
    }
  }

  function renderFacets() {
    // Liczymy facety na podstawie aktualnie przefiltrowanej listy (lub pełnej dla wybranych)
    const source = state.filtered.length ? state.filtered : state.recipes.map((recipe) => ({ recipe }));
    renderChipFacets(
      els.difficultyFacets,
      countFacet(source, (r) => (r.difficulty ? [r.difficulty] : [])),
      state.difficulty
    );
    renderChipFacets(
      els.tmFacets,
      countFacet(source, (r) => r.tmVersions),
      state.tmVersions
    );
    renderListFacets(
      els.categoryFacets,
      countFacet(source, (r) => r.categories),
      state.categories
    );
    renderListFacets(
      els.tagFacets,
      countFacet(source, (r) => r.keywords),
      state.tags,
      state.tagFilterText
    );
  }

  function renderCards() {
    const total = state.filtered.length;
    els.resultsCount.textContent = `${total} ${total === 1 ? "wynik" : total >= 2 && total <= 4 ? "wyniki" : "wyników"}`;

    const activeParts = [];
    if (state.includeIngredients.length) activeParts.push(`w lodówce: ${state.includeIngredients.join(", ")}`);
    if (state.excludeIngredients.length) activeParts.push(`wykluczono: ${state.excludeIngredients.join(", ")}`);
    els.activeSummary.textContent = activeParts.join(" • ");

    els.grid.innerHTML = "";
    if (total === 0) {
      els.grid.innerHTML = `<div class="empty-state">Brak przepisów spełniających wybrane kryteria. Spróbuj zmniejszyć liczbę filtrów.</div>`;
      els.loadMore.hidden = true;
      return;
    }

    const slice = state.filtered.slice(0, state.shown);
    const frag = document.createDocumentFragment();

    for (const { recipe: r, matchedCount } of slice) {
      const card = document.createElement("article");
      card.className = "card";
      card.tabIndex = 0;

      const matchHtml = state.includeIngredients.length > 0
        ? `<span class="card__match">Pasuje ${matchedCount}/${state.includeIngredients.length} składników</span>`
        : "";

      const imgHtml = r.image
        ? `<img class="card__img" src="${escapeHtml(r.image)}" alt="${escapeHtml(r.title)}" loading="lazy">`
        : `<div class="card__img"></div>`;

      const badges = [];
      if (r.difficulty) badges.push(`<span class="badge">${escapeHtml(r.difficulty)}</span>`);
      for (const kw of r.keywords.slice(0, 2)) {
        badges.push(`<span class="badge">${escapeHtml(kw)}</span>`);
      }
      for (const tm of r.tmVersions.slice(0, 3)) {
        badges.push(`<span class="badge badge--tm">${escapeHtml(tm)}</span>`);
      }

      card.innerHTML = `
        ${imgHtml}
        <div class="card__body">
          <h2 class="card__title">${escapeHtml(r.title)}</h2>
          <div class="card__meta">
            <span>★ ${r.rating != null ? r.rating.toFixed(1) : "—"} (${r.reviewCount || 0})</span>
            <span>⏱ ${formatMinutes(r.totalMin)}</span>
            ${r.kcal != null ? `<span>${Math.round(r.kcal)} kcal</span>` : ""}
          </div>
          ${matchHtml}
          <div class="card__badges">${badges.join("")}</div>
        </div>
      `;

      card.addEventListener("click", () => openModal(r));
      card.addEventListener("keydown", (e) => {
        if (e.key === "Enter" || e.key === " ") {
          e.preventDefault();
          openModal(r);
        }
      });

      frag.appendChild(card);
    }

    els.grid.appendChild(frag);
    els.loadMore.hidden = total <= state.shown;
    if (!els.loadMore.hidden) {
      els.loadMore.textContent = `Pokaż więcej (${total - state.shown} pozostało)`;
    }
  }

  function openModal(r) {
    const inc = state.includeIngredients;
    const ingHtml = r.ingredients.length
      ? r.ingredients
          .map((ing) => {
            const isMatched = inc.length > 0 && inc.some((t) =>
              matchesIngredientToken([ing], t)
            );
            return `<li class="${isMatched ? "is-matched" : ""}">${escapeHtml(ing)}</li>`;
          })
          .join("")
      : `<li>Brak listy składników.</li>`;

    const hintsHtml = r.hints.length
      ? `<div class="modal__section"><h3>Wskazówki</h3><ul class="hint-list">${r.hints.map((h) => `<li>${escapeHtml(h)}</li>`).join("")}</ul></div>`
      : "";

    const tagsHtml = [...r.categories, ...r.keywords]
      .map((t) => `<span class="badge">${escapeHtml(t)}</span>`)
      .join(" ");

    const nutriHtml = [
      r.kcal != null ? `<span class="nutri-pill"><strong>${r.kcal}</strong> kcal</span>` : "",
      r.protein != null ? `<span class="nutri-pill">Białko: <strong>${r.protein} g</strong></span>` : "",
      r.carbs != null ? `<span class="nutri-pill">Węglowodany: <strong>${r.carbs} g</strong></span>` : "",
      r.fat != null ? `<span class="nutri-pill">Tłuszcz: <strong>${r.fat} g</strong></span>` : ""
    ].filter(Boolean).join("");

    els.modalBody.innerHTML = `
      <div class="modal__hero">
        ${r.image ? `<img class="modal__img" src="${escapeHtml(r.image)}" alt="${escapeHtml(r.title)}">` : `<div class="modal__img"></div>`}
        <div>
          <h2 id="modal-title" class="modal__title">${escapeHtml(r.title)}</h2>
          <div class="modal__stats">
            <span>★ ${r.rating != null ? r.rating.toFixed(1) : "—"} (${r.reviewCount || 0} opinii)</span>
            ${r.difficulty ? `<span>Poziom: <strong>${escapeHtml(r.difficulty)}</strong></span>` : ""}
            ${r.recipeYield ? `<span>Porcje: <strong>${escapeHtml(r.recipeYield)}</strong></span>` : ""}
            <span>Przygotowanie: <strong>${formatMinutes(r.prepMin)}</strong></span>
            <span>Całość: <strong>${formatMinutes(r.totalMin)}</strong></span>
          </div>
          ${nutriHtml ? `<div class="modal__nutrition">${nutriHtml}</div>` : ""}
          <div class="card__badges" style="margin-bottom: 12px;">
            ${r.tmVersions.map((tm) => `<span class="badge badge--tm">${escapeHtml(tm)}</span>`).join("")}
            ${tagsHtml}
          </div>
          <a class="btn btn--primary" href="${escapeHtml(r.url)}" target="_blank" rel="noopener noreferrer">Otwórz w Cookidoo</a>
        </div>
      </div>

      <div class="modal__section">
        <h3>Składniki (${r.ingredients.length})</h3>
        <ul class="ing-list">${ingHtml}</ul>
      </div>

      ${hintsHtml}
    `;

    els.modalBackdrop.hidden = false;
  }

  function closeModal() {
    els.modalBackdrop.hidden = true;
  }

  function renderAll() {
    computeFiltered();
    renderChipBar(els.includeChips, state.includeIngredients, "chip--include", (t) => {
      state.includeIngredients = state.includeIngredients.filter((x) => x !== t);
    });
    renderChipBar(els.excludeChips, state.excludeIngredients, "chip--exclude", (t) => {
      state.excludeIngredients = state.excludeIngredients.filter((x) => x !== t);
    });
    renderFacets();
    renderCards();
  }

  // --- Event listeners ---
  let searchTimer = null;
  els.searchInput.addEventListener("input", (e) => {
    clearTimeout(searchTimer);
    searchTimer = setTimeout(() => {
      state.query = e.target.value;
      state.shown = PAGE_SIZE;
      renderAll();
    }, 120);
  });

  els.sortSelect.addEventListener("change", (e) => {
    state.sort = e.target.value;
    renderAll();
  });

  // Autocomplete dla obu pól (include/exclude) obsługuje createIngredientAutocomplete

  els.matchMode.addEventListener("change", (e) => {
    state.matchMode = e.target.value;
    state.shown = PAGE_SIZE;
    renderAll();
  });

  els.maxTime.addEventListener("input", (e) => {
    state.maxTime = e.target.value === "" ? null : Number(e.target.value);
    state.shown = PAGE_SIZE;
    renderAll();
  });

  els.minRating.addEventListener("input", (e) => {
    state.minRating = e.target.value === "" ? null : Number(e.target.value);
    state.shown = PAGE_SIZE;
    renderAll();
  });

  els.maxKcal.addEventListener("input", (e) => {
    state.maxKcal = e.target.value === "" ? null : Number(e.target.value);
    state.shown = PAGE_SIZE;
    renderAll();
  });

  els.expandSynonyms.addEventListener("change", (e) => {
    state.expandSynonyms = e.target.checked;
    state.shown = PAGE_SIZE;
    renderAll();
  });

  els.tagSearch.addEventListener("input", (e) => {
    state.tagFilterText = e.target.value;
    renderFacets();
  });

  els.loadMore.addEventListener("click", () => {
    state.shown += PAGE_SIZE;
    renderCards();
  });

  els.resetBtn.addEventListener("click", () => {
    state.query = "";
    state.includeIngredients = [];
    state.excludeIngredients = [];
    state.matchMode = "all";
    state.maxTime = null;
    state.minRating = 4;
    state.maxKcal = null;
    state.expandSynonyms = true;
    state.difficulty.clear();
    state.tmVersions = new Set(["TM6"]);
    state.categories.clear();
    state.tags.clear();
    state.tagFilterText = "";
    state.sort = "reviews";
    state.shown = PAGE_SIZE;

    els.searchInput.value = "";
    els.includeInput.value = "";
    includeAC.hide();
    els.excludeInput.value = "";
    excludeAC.hide();
    els.matchMode.value = "all";
    els.maxTime.value = "";
    els.minRating.value = "4";
    els.maxKcal.value = "";
    els.expandSynonyms.checked = true;
    els.tagSearch.value = "";
    els.sortSelect.value = "reviews";
    renderAll();
  });

  els.modalClose.addEventListener("click", closeModal);
  els.modalBackdrop.addEventListener("click", (e) => {
    if (e.target === els.modalBackdrop) closeModal();
  });
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && !els.modalBackdrop.hidden) closeModal();
  });

  // --- Start ---
  if (Array.isArray(window.RECIPES_DATA)) {
    setDataset(window.RECIPES_DATA, "recipes_data.js");
  } else {
    els.stats.textContent = "Nie znaleziono recipes_data.js — uruchom normalize_data.ps1, aby wygenerować dane.";
    renderAll();
  }
})();
