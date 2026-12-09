-- ── Metadata ─────────────────────────────────────────────────────────────────
-- FuckNovelpia (fucknovelpia.com) — English translations of Korean/Chinese/Japanese
-- web novels. Server-rendered PHP, no JSON API.
--   Catalog  : /search.php?sort=<sort>  (24 cards, <li class="book card-book">)
--              pager: "Page X of Y" in .pager__status; the server clamps pages past
--              1000 to page 1000, so X (not Y) decides hasNext.
--   Search   : the same page with &q=<query>.
--   Filters  : sort / quality / country / status / genres_include[] / genres_exclude[]
--              / genre_mode / tags_include[] / tags_exclude[] / tag_mode /
--              chapters_min / chapters_max / year_from / year_to / letter / author /
--              uploader / translator_group / read_only / has_images  (all read from
--              the advanced-search form and verified against live responses).
--   Book     : /novel/<slug> — one <script type="application/ld+json"> Book block
--              (name, description, author, genre, numberOfPages, datePublished,
--              creativeWorkStatus, aggregateRating, alternateName, translationOfWork)
--              plus DOM facts: .novel-hero__cover img (+ its onerror fallback — the
--              CDN holds exactly one of cover.webp/cover.jpg per book), .flag-pill
--              (KR/CN/JP), time.novel-upd-bar__dt, .low-tag.
--   Chapters : /chapter.php?hash=<hash>&ch=NNNN — the whole list ships in
--              #chapter-list, oldest first (3,480 chapters verified on one page);
--              .ch-img-pill marks illustration chapters and appends 🖼 to the title.
--   Text     : #reader (<p> paragraphs). Inline <img> illustrations are dropped:
--              novel text mode has no image channel.
--   Cloudflare: catalog/book/search answer 200; chapter.php answers a JS challenge,
--              so the engine's built-in CF bypass is required (no cf_options).
--
-- BookMeta.extras keys with a visible effect in MiruTime:
--   altTitle -> subtitle under the title; tags -> chips next to the genres
--   (country flag + "Low quality"); language -> origin-language tag (EPUB naming).
-- Other keys are stored but no screen renders them.

id       = "fucknovelpia"
name     = "FuckNovelpia"
version  = "1.0.0"
baseUrl  = "https://fucknovelpia.com"
language = "en"
icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/fucknovelpia.png"

-- getCatalogFiltered reads filters._query, so search+filter is one call.
search_filters = true

-- ── Helpers ──────────────────────────────────────────────────────────────────

-- Shared libs load lazily: a top-level require_lib would drop the plugin from
-- old builds, so the failure is a visible message on the first call instead.
local _libs
local function LIB(id)
    if not _libs then _libs = {} end
    if _libs[id] then return _libs[id] end
    local ok, lib = pcall(require_lib, id)
    if not ok or type(lib) ~= "table" then
        if type(show_error) == "function" then
            show_error("Requires NoveLA update", "This plugin needs the shared library '" .. id .. "'")
        end
        error("Requires NoveLA update (require_lib: " .. id .. ")", 0)
    end
    _libs[id] = lib
    return lib
end

local function fetchPage(url)
    return LIB("fetch").page(url)
end

local function absUrl(href)
    if type(href) ~= "string" or href == "" then return "" end
    return LIB("urls").absUrl(baseUrl, href)
end

-- One filter value. The tester passes select values as a one-element list while
-- the app passes a plain string, so both shapes are accepted.
local function scalar(filters, key)
    if type(filters) ~= "table" then return nil end
    local v = filters[key]
    if type(v) == "table" then v = v[1] end
    if type(v) ~= "string" or v == "" then return nil end
    return v
end

-- Array filter value (genres_included / tags_included / ...).
local function list(filters, key)
    if type(filters) ~= "table" then return {} end
    local v = filters[key]
    if type(v) ~= "table" then return {} end
    return v
end

-- ── Catalog / search / filtered search ───────────────────────────────────────

-- "Page 1000 of 1,345" -> requested_page_matches, total_pages.
local function pageInfo(body)
    local el = html_select_first(body, ".pager__status")
    if not el then return nil end
    local x, y = string_clean(el.text):match("Page%s+([%d,]+)%s+of%s+([%d,]+)")
    if not x then return nil end
    return tonumber((x:gsub(",", ""))), tonumber((y:gsub(",", "")))
end

local function fetchItems(url, page)
    local body = fetchPage(url)
    if not body then return { items = {}, hasNext = false } end

    local items = {}
    for _, card in ipairs(html_select(body, "li.card-book")) do
        local a = html_select_first(card.html, "a[href]")
        local titleEl = html_select_first(card.html, "h3.book__title")
        if a and titleEl then
            items[#items + 1] = {
                title = string_clean(titleEl.text),
                url   = absUrl(a.href),
                cover = absUrl(html_attr(card.html, "img", "src")),
            }
        end
    end

    -- The server clamps page>1000 to page 1000 and keeps offering "next", so a
    -- plain rel=next check would loop forever: require the pager to echo the
    -- page we asked for.
    local seen, total = pageInfo(body)
    local hasNext = #items > 0 and seen ~= nil and seen == page and total > seen
    return { items = items, hasNext = hasNext }
end

local function buildUrl(index, filters)
    local page = (index or 0) + 1
    local parts = {
        "sort=" .. url_encode(scalar(filters, "sort") or "popular"),
        "page=" .. page,
    }
    local function add(key, value)
        if value == nil or value == "" then return end
        parts[#parts + 1] = url_encode(key) .. "=" .. url_encode(value)
    end

    add("q", scalar(filters, "_query"))
    for _, key in ipairs({
        "quality", "country", "status", "genre_mode", "tag_mode",
        "chapters_min", "chapters_max", "year_from", "year_to", "letter",
        "author", "uploader", "translator_group", "read_only",
    }) do
        add(key, scalar(filters, key))
    end
    for _, v in ipairs(list(filters, "genres_included")) do add("genres_include[]", v) end
    for _, v in ipairs(list(filters, "genres_excluded")) do add("genres_exclude[]", v) end
    for _, v in ipairs(list(filters, "tags_included")) do add("tags_include[]", v) end
    for _, v in ipairs(list(filters, "tags_excluded")) do add("tags_exclude[]", v) end
    if scalar(filters, "has_images") == "true" then add("has_images", "1") end

    return baseUrl .. "/search.php?" .. table.concat(parts, "&"), page
end

function getCatalogList(index)
    local url, page = buildUrl(index, nil)
    return fetchItems(url, page)
end

function getCatalogSearch(index, query)
    return getCatalogFiltered(index, { _query = { query or "" } })
end

function getCatalogFiltered(index, filters)
    local url, page = buildUrl(index, filters)
    return fetchItems(url, page)
end

-- ── Book details ─────────────────────────────────────────────────────────────

-- The page carries exactly one Book JSON-LD block; scan defensively in case an
-- ad or widget adds another ld+json block.
local function ldBook(body)
    if not body then return nil end
    local pos = 1
    while true do
        local marker = body:find("application/ld+json", pos, true)
        if not marker then return nil end
        local start = body:find(">", marker, true)
        local stop = start and body:find("</script>", start, true)
        if not stop then return nil end
        local ok, parsed = pcall(json_parse, body:sub(start + 1, stop - 1))
        if ok and type(parsed) == "table" and parsed["@type"] == "Book" then
            return parsed
        end
        pos = stop
    end
end

local function bookPage(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil, nil end
    return ldBook(body), body
end

function getBookTitle(bookUrl)
    local j, body = bookPage(bookUrl)
    if type(j) == "table" and type(j.name) == "string" and j.name ~= "" then
        return string_trim(j.name)
    end
    local el = body and html_select_first(body, "h1.novel-title")
    return el and string_clean(el.text) or nil
end

-- Cover: the hero <img> always lists cover.webp in src, and its onerror carries
-- the file that actually exists: for jpg-only books it is /covers/<hash>/cover.jpg,
-- for webp books it is a site-asset placeholder (ignored here). Both cases were
-- checked against the CDN (webp 404 / jpg 404 are mutually exclusive per book),
-- so the declared fallback is used instead of guessing extensions.
local function heroCover(body)
    local src = html_attr(body, ".novel-hero__cover img", "src")
    if not src or src == "" then return "" end
    local onerror = html_attr(body, ".novel-hero__cover img", "onerror")
    local fallback = onerror and onerror:match("(https?://[^'\"]+/cover%.[a-z]+)")
    return absUrl(fallback or src)
end

function getBookCoverImageUrl(bookUrl)
    local _, body = bookPage(bookUrl)
    if not body then return nil end
    local cover = heroCover(body)
    return cover ~= "" and cover or nil
end

function getBookDescription(bookUrl)
    local j, body = bookPage(bookUrl)
    if type(j) == "table" and type(j.description) == "string" and j.description ~= "" then
        return string_trim(j.description)
    end
    local el = body and html_select_first(body, "p[data-desc-box]")
    return el and string_trim(el.text) or nil
end

function getBookAuthor(bookUrl)
    local j = bookPage(bookUrl)
    local author = type(j) == "table" and j.author
    if type(author) == "table" and type(author.name) == "string" and author.name ~= "" then
        return string_trim(author.name)
    end
    return nil
end

function getBookGenres(bookUrl)
    local j = bookPage(bookUrl)
    local genres = type(j) == "table" and j.genre
    if type(genres) ~= "table" then return {} end

    local out = {}
    for _, g in ipairs(genres) do
        if type(g) == "string" and g ~= "" then out[#out + 1] = string_trim(g) end
    end
    return out
end

function getBookStatus(bookUrl)
    local j, body = bookPage(bookUrl)
    if type(j) == "table" and type(j.creativeWorkStatus) == "string" and j.creativeWorkStatus ~= "" then
        return string_trim(j.creativeWorkStatus)
    end
    local el = body and html_select_first(body, ".status-badge")
    return el and string_clean(el.text) or nil
end

function getBookRating(bookUrl)
    local j = bookPage(bookUrl)
    local rating = type(j) == "table" and j.aggregateRating
    local value = type(rating) == "table" and rating.ratingValue
    if type(value) ~= "string" and type(value) ~= "number" then return nil end
    -- The site rates out of 5; the engine rescales only when the scale is given.
    return tostring(value) .. "/5"
end

function getBookLastUpdate(bookUrl)
    local _, body = bookPage(bookUrl)
    local dt = body and html_attr(body, "time.novel-upd-bar__dt", "datetime")
    if not dt or dt == "" then return nil end
    return LIB("meta").normalizeDate(dt)
end

-- Origin country comes from the flag pill (KR / CN / JP); the same code gives
-- the origin language for the EPUB tag.
local COUNTRY = {
    KR = { flag = "🇰🇷", name = "Korea",  lang = "Korean"  },
    CN = { flag = "🇨🇳", name = "China",  lang = "Chinese" },
    JP = { flag = "🇯🇵", name = "Japan",  lang = "Japanese" },
}

function getBookExtras(bookUrl)
    local j, body = bookPage(bookUrl)
    if not body then return {} end

    local extras = {}

    local alt = type(j) == "table" and j.alternateName
    if type(alt) == "table" then
        for _, name in ipairs(alt) do
            if type(name) == "string" and name ~= "" then
                extras["altTitle"] = string_trim(name)
                break
            end
        end
    end

    local codeEl = html_select_first(body, ".novel-meta-line .flag-pill span")
    local country = codeEl and COUNTRY[string_clean(codeEl.text):upper()]
    local chips = {}
    if country then
        chips[#chips + 1] = country.flag .. " " .. country.name
        extras["language"] = country.lang
    end
    if html_select_first(body, ".low-tag") then chips[#chips + 1] = "Low quality" end
    if #chips > 0 then extras["tags"] = table.concat(chips, ", ") end

    return extras
end

-- ── Chapters ─────────────────────────────────────────────────────────────────

function getChapterList(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then
        log_error("fucknovelpia: getChapterList failed for " .. tostring(bookUrl))
        return {}
    end

    local chapters = {}
    for _, a in ipairs(html_select(body, "#chapter-list li a[href]")) do
        local url = absUrl(a.href)
        if url ~= "" then
            local label = html_select_first(a.html, "span.ch-list__lbl")
            local title = label and string_clean(label.text) or string_clean(a.text)
            -- The IMG pill marks chapters that carry illustrations.
            if html_select_first(a.html, ".ch-img-pill") then title = title .. " 🖼" end
            chapters[#chapters + 1] = { title = title, url = url }
        end
    end
    return chapters
end

-- Direct http_get on purpose: a cached page would hide chapter updates.
function getChapterListHash(bookUrl)
    local r = http_get(bookUrl)
    if not r.success then return nil end
    local anchors = html_select(r.body, "#chapter-list li a[href]")
    local last = anchors[#anchors]
    return last and absUrl(last.href) or nil
end

function getChapterText(html, url)
    if not html or html == "" then return "" end
    local el = html_select_first(html, "#reader")
    if not el then return "" end
    -- The first <h1> is "Chapter N: <title>"; standardTransforms drops it as a
    -- duplicate of the chapter title the reader already shows.
    local text = html_text(html_remove(el.html, "script", "style"))
    return LIB("content").standardTransforms(text, { lang = "en", domain = "fucknovelpia.com" })
end

-- ── Filters ──────────────────────────────────────────────────────────────────

local GENRE_OPTIONS = {
    { value = "4",  label = "Fantasy" },
    { value = "7",  label = "Romance" },
    { value = "2",  label = "Action" },
    { value = "3",  label = "Adventure" },
    { value = "12", label = "Harem" },
    { value = "1",  label = "Academy" },
    { value = "15", label = "Slice of Life" },
    { value = "9",  label = "Martial Arts" },
    { value = "8",  label = "School" },
    { value = "6",  label = "Mystery" },
    { value = "14", label = "Sci-Fi" },
    { value = "13", label = "Historical" },
    { value = "5",  label = "Horror" },
    { value = "10", label = "Smut" },
    { value = "11", label = "Adult" },
    { value = "16", label = "Sports" },
}

local TAG_OPTIONS = {
    { value = "academy setting", label = "Academy setting" },
    { value = "adventurer guild", label = "Adventurer guild" },
    { value = "age gap", label = "Age gap" },
    { value = "ai", label = "AI" },
    { value = "alchemy", label = "Alchemy" },
    { value = "aliens", label = "Aliens" },
    { value = "alternate history", label = "Alternate history" },
    { value = "androids", label = "Androids" },
    { value = "angels", label = "Angels" },
    { value = "anti-hero", label = "Anti-hero" },
    { value = "apocalypse system", label = "Apocalypse system" },
    { value = "army building", label = "Army building" },
    { value = "arranged marriage", label = "Arranged marriage" },
    { value = "artifact user", label = "Artifact user" },
    { value = "assassin", label = "Assassin" },
    { value = "awakening", label = "Awakening" },
    { value = "bad girl", label = "Bad girl" },
    { value = "battle heavy", label = "Battle heavy" },
    { value = "beast taming", label = "Beast taming" },
    { value = "beastfolk", label = "Beastfolk" },
    { value = "berserker", label = "Berserker" },
    { value = "betrayal", label = "Betrayal" },
    { value = "bisexual protagonist", label = "Bisexual protagonist" },
    { value = "blackmail", label = "Blackmail" },
    { value = "blood magic", label = "Blood magic" },
    { value = "body horror", label = "Body horror" },
    { value = "brainwashing", label = "Brainwashing" },
    { value = "breakup", label = "Breakup" },
    { value = "broken protagonist", label = "Broken protagonist" },
    { value = "bureaucracy", label = "Bureaucracy" },
    { value = "cat girl", label = "Cat girl" },
    { value = "cheat ability", label = "Cheat ability" },
    { value = "childhood friends", label = "Childhood friends" },
    { value = "chosen one", label = "Chosen one" },
    { value = "church", label = "Church" },
    { value = "city building", label = "City building" },
    { value = "class system", label = "Class system" },
    { value = "cold protagonist", label = "Cold protagonist" },
    { value = "comedy", label = "Comedy" },
    { value = "conspiracy", label = "Conspiracy" },
    { value = "contract marriage", label = "Contract marriage" },
    { value = "cooking", label = "Cooking" },
    { value = "corporate war", label = "Corporate war" },
    { value = "corruption", label = "Corruption" },
    { value = "courtroom", label = "Courtroom" },
    { value = "crafting", label = "Crafting" },
    { value = "crime", label = "Crime" },
    { value = "criminal organization", label = "Criminal organization" },
    { value = "cult", label = "Cult" },
    { value = "cultivation", label = "Cultivation" },
    { value = "cursed power", label = "Cursed power" },
    { value = "cyberpunk", label = "Cyberpunk" },
    { value = "daily life", label = "Daily life" },
    { value = "dark fantasy", label = "Dark fantasy" },
    { value = "dark magic", label = "Dark magic" },
    { value = "demon lord", label = "Demon lord" },
    { value = "demon powers", label = "Demon powers" },
    { value = "demon protagonist", label = "Demon protagonist" },
    { value = "demons", label = "Demons" },
    { value = "depression", label = "Depression" },
    { value = "detective", label = "Detective" },
    { value = "detective setting", label = "Detective setting" },
    { value = "diplomacy", label = "Diplomacy" },
    { value = "divine powers", label = "Divine powers" },
    { value = "domestic life", label = "Domestic life" },
    { value = "dragon protagonist", label = "Dragon protagonist" },
    { value = "dragonkin", label = "Dragonkin" },
    { value = "dungeon", label = "Dungeon" },
    { value = "dungeon world", label = "Dungeon world" },
    { value = "dwarves", label = "Dwarves" },
    { value = "dystopia", label = "Dystopia" },
    { value = "economy", label = "Economy" },
    { value = "elemental magic", label = "Elemental magic" },
    { value = "elves", label = "Elves" },
    { value = "empire building", label = "Empire building" },
    { value = "enemies to lovers", label = "Enemies to lovers" },
    { value = "erotic", label = "Erotic" },
    { value = "experiments", label = "Experiments" },
    { value = "explicit sex", label = "Explicit sex" },
    { value = "fake dating", label = "Fake dating" },
    { value = "family drama", label = "Family drama" },
    { value = "farming", label = "Farming" },
    { value = "female protagonist", label = "Female protagonist" },
    { value = "forbidden love", label = "Forbidden love" },
    { value = "forbidden magic", label = "Forbidden magic" },
    { value = "forensics", label = "Forensics" },
    { value = "found family", label = "Found family" },
    { value = "fox girl", label = "Fox girl" },
    { value = "friends to lovers", label = "Friends to lovers" },
    { value = "futanari", label = "Futanari" },
    { value = "game world", label = "Game world" },
    { value = "game-like world", label = "Game-like world" },
    { value = "gangs", label = "Gangs" },
    { value = "gaslighting", label = "Gaslighting" },
    { value = "gender bender", label = "Gender bender" },
    { value = "genetic engineering", label = "Genetic engineering" },
    { value = "genius protagonist", label = "Genius protagonist" },
    { value = "girl", label = "Girl" },
    { value = "goblins", label = "Goblins" },
    { value = "gods", label = "Gods" },
    { value = "gore", label = "Gore" },
    { value = "grief", label = "Grief" },
    { value = "hacking", label = "Hacking" },
    { value = "harem", label = "Harem" },
    { value = "healer", label = "Healer" },
    { value = "healing story", label = "Healing story" },
    { value = "heist", label = "Heist" },
    { value = "hero", label = "Hero" },
    { value = "historical setting", label = "Historical setting" },
    { value = "holy magic", label = "Holy magic" },
    { value = "horror elements", label = "Horror elements" },
    { value = "hypnosis", label = "Hypnosis" },
    { value = "imperial court", label = "Imperial court" },
    { value = "investigation", label = "Investigation" },
    { value = "isekai", label = "Isekai" },
    { value = "kemonomimi", label = "Kemonomimi" },
    { value = "kidnapping", label = "Kidnapping" },
    { value = "kind protagonist", label = "Kind protagonist" },
    { value = "kingdom building", label = "Kingdom building" },
    { value = "kingdom setting", label = "Kingdom setting" },
    { value = "leadership", label = "Leadership" },
    { value = "leveling", label = "Leveling" },
    { value = "litrpg", label = "Litrpg" },
    { value = "love triangle", label = "Love triangle" },
    { value = "madness", label = "Madness" },
    { value = "mafia", label = "Mafia" },
    { value = "mage protagonist", label = "Mage protagonist" },
    { value = "magic", label = "Magic" },
    { value = "male protagonist", label = "Male protagonist" },
    { value = "management", label = "Management" },
    { value = "manipulation", label = "Manipulation" },
    { value = "marriage", label = "Marriage" },
    { value = "martial arts", label = "Martial arts" },
    { value = "mastermind protagonist", label = "Mastermind protagonist" },
    { value = "mecha", label = "Mecha" },
    { value = "medieval fantasy", label = "Medieval fantasy" },
    { value = "mental breakdown", label = "Mental breakdown" },
    { value = "mercenaries", label = "Mercenaries" },
    { value = "merchant life", label = "Merchant life" },
    { value = "military", label = "Military" },
    { value = "military setting", label = "Military setting" },
    { value = "mind break", label = "Mind break" },
    { value = "modern world", label = "Modern world" },
    { value = "monster girls", label = "Monster girls" },
    { value = "monster protagonist", label = "Monster protagonist" },
    { value = "moral dilemmas", label = "Moral dilemmas" },
    { value = "morally gray protagonist", label = "Morally gray protagonist" },
    { value = "multiple protagonists", label = "Multiple protagonists" },
    { value = "mystery", label = "Mystery" },
    { value = "naive protagonist", label = "Naive protagonist" },
    { value = "necromancy", label = "Necromancy" },
    { value = "negotiation", label = "Negotiation" },
    { value = "nobles", label = "Nobles" },
    { value = "non-consensual", label = "Non-consensual" },
    { value = "non-human protagonist", label = "Non-human protagonist" },
    { value = "ntr", label = "Ntr" },
    { value = "obsession", label = "Obsession" },
    { value = "obsessive love", label = "Obsessive love" },
    { value = "orcs", label = "Orcs" },
    { value = "orphan protagonist", label = "Orphan protagonist" },
    { value = "overpowered protagonist", label = "Overpowered protagonist" },
    { value = "parallel world", label = "Parallel world" },
    { value = "parody", label = "Parody" },
    { value = "police", label = "Police" },
    { value = "political intrigue", label = "Political intrigue" },
    { value = "political marriage", label = "Political marriage" },
    { value = "politics", label = "Politics" },
    { value = "polyamory", label = "Polyamory" },
    { value = "possessive love", label = "Possessive love" },
    { value = "post-apocalyptic", label = "Post-apocalyptic" },
    { value = "prince protagonist", label = "Prince protagonist" },
    { value = "princess protagonist", label = "Princess protagonist" },
    { value = "progression fantasy", label = "Progression fantasy" },
    { value = "prostitution", label = "Prostitution" },
    { value = "prostitution arc", label = "Prostitution arc" },
    { value = "psychological", label = "Psychological" },
    { value = "rape", label = "Rape" },
    { value = "rebels", label = "Rebels" },
    { value = "reconciliation", label = "Reconciliation" },
    { value = "redemption", label = "Redemption" },
    { value = "regression", label = "Regression" },
    { value = "reincarnated villainess", label = "Reincarnated villainess" },
    { value = "reincarnation", label = "Reincarnation" },
    { value = "revenge", label = "Revenge" },
    { value = "revenge driven", label = "Revenge driven" },
    { value = "reverse harem", label = "Reverse harem" },
    { value = "romance", label = "Romance" },
    { value = "royalty", label = "Royalty" },
    { value = "ruthless protagonist", label = "Ruthless protagonist" },
    { value = "saintess protagonist", label = "Saintess protagonist" },
    { value = "satire", label = "Satire" },
    { value = "scheming", label = "Scheming" },
    { value = "school setting", label = "School setting" },
    { value = "sci-fi", label = "Sci-fi" },
    { value = "sci-fi setting", label = "Sci-fi setting" },
    { value = "second chance", label = "Second chance" },
    { value = "secret organization", label = "Secret organization" },
    { value = "serial killer", label = "Serial killer" },
    { value = "sex slavery", label = "Sex slavery" },
    { value = "sex work", label = "Sex work" },
    { value = "shop owner", label = "Shop owner" },
    { value = "simulation", label = "Simulation" },
    { value = "skill system", label = "Skill system" },
    { value = "slave heroine", label = "Slave heroine" },
    { value = "slice of life", label = "Slice of life" },
    { value = "slime", label = "Slime" },
    { value = "slow burn", label = "Slow burn" },
    { value = "smut", label = "Smut" },
    { value = "soulmate", label = "Soulmate" },
    { value = "space opera", label = "Space opera" },
    { value = "space travel", label = "Space travel" },
    { value = "spider", label = "Spider" },
    { value = "spies", label = "Spies" },
    { value = "spirits", label = "Spirits" },
    { value = "stats window", label = "Stats window" },
    { value = "steampunk", label = "Steampunk" },
    { value = "strategy", label = "Strategy" },
    { value = "summoner", label = "Summoner" },
    { value = "summoning", label = "Summoning" },
    { value = "super soldiers", label = "Super soldiers" },
    { value = "superhero setting", label = "Superhero setting" },
    { value = "survival combat", label = "Survival combat" },
    { value = "suspense", label = "Suspense" },
    { value = "swordsmanship", label = "Swordsmanship" },
    { value = "system", label = "System" },
    { value = "tactics", label = "Tactics" },
    { value = "talent growth", label = "Talent growth" },
    { value = "thriller", label = "Thriller" },
    { value = "time loop", label = "Time loop" },
    { value = "time travel", label = "Time travel" },
    { value = "torture", label = "Torture" },
    { value = "tower", label = "Tower" },
    { value = "toxic relationship", label = "Toxic relationship" },
    { value = "trade", label = "Trade" },
    { value = "tragedy", label = "Tragedy" },
    { value = "tragic protagonist", label = "Tragic protagonist" },
    { value = "training arc", label = "Training arc" },
    { value = "transmigration", label = "Transmigration" },
    { value = "trauma", label = "Trauma" },
    { value = "ts", label = "Ts" },
    { value = "undead", label = "Undead" },
    { value = "undead protagonist", label = "Undead protagonist" },
    { value = "underworld", label = "Underworld" },
    { value = "underworld setting", label = "Underworld setting" },
    { value = "urban fantasy", label = "Urban fantasy" },
    { value = "vampire", label = "Vampire" },
    { value = "villain protagonist", label = "Villain protagonist" },
    { value = "violence", label = "Violence" },
    { value = "virtual reality", label = "Virtual reality" },
    { value = "virtual world", label = "Virtual world" },
    { value = "war arc", label = "War arc" },
    { value = "war strategy", label = "War strategy" },
    { value = "warrior protagonist", label = "Warrior protagonist" },
    { value = "weak to strong", label = "Weak to strong" },
    { value = "werewolf", label = "Werewolf" },
    { value = "wholesome", label = "Wholesome" },
    { value = "wolf girl", label = "Wolf girl" },
    { value = "wuxia", label = "Wuxia" },
    { value = "xianxia", label = "Xianxia" },
    { value = "yaoi", label = "Yaoi" },
    { value = "yuri", label = "Yuri" },
}

function getFilterList()
    return {
        {
            type         = "select",
            key          = "sort",
            label        = "Sort By",
            defaultValue = "popular",
            options = {
                { value = "popular",      label = "Popular (30d)" },
                { value = "popular7",     label = "Trending (7d)" },
                { value = "popular90",    label = "Popular (90d)" },
                { value = "popular365",   label = "Popular (1y)" },
                { value = "popular_all",  label = "Popular (all time)" },
                { value = "newest",       label = "Newest added" },
                { value = "updated",      label = "Recently updated" },
                { value = "rating",       label = "Highest rated" },
                { value = "oldest",       label = "Oldest first" },
                { value = "title",        label = "Title A-Z" },
                { value = "chapters_desc", label = "Most chapters" },
                { value = "chapters_asc", label = "Fewest chapters" },
                { value = "year_desc",    label = "Year (newest)" },
                { value = "year_asc",     label = "Year (oldest)" },
            },
        },
        {
            type         = "select",
            key          = "quality",
            label        = "Translation Quality",
            defaultValue = "all",
            options = {
                { value = "all",      label = "All" },
                { value = "standard", label = "Hide low quality" },
                { value = "low",      label = "Only low quality" },
            },
        },
        {
            type         = "select",
            key          = "country",
            label        = "Country",
            defaultValue = "",
            options = {
                { value = "",      label = "Any" },
                { value = "korea", label = "Korea" },
                { value = "china", label = "China" },
                { value = "japan", label = "Japan" },
            },
        },
        {
            type         = "select",
            key          = "status",
            label        = "Status",
            defaultValue = "",
            options = {
                { value = "",          label = "Any" },
                { value = "ongoing",   label = "Ongoing" },
                { value = "completed", label = "Completed" },
                { value = "hiatus",    label = "Hiatus" },
                { value = "dropped",   label = "Dropped" },
            },
        },
        {
            type    = "tristate",
            key     = "genres",
            label   = "Genres",
            options = GENRE_OPTIONS,
        },
        {
            type         = "select",
            key          = "genre_mode",
            label        = "Genre Match",
            defaultValue = "and",
            options = {
                { value = "and", label = "All selected" },
                { value = "or",  label = "Any selected" },
            },
        },
        {
            type        = "tag_input",
            key         = "tags",
            label       = "Tags",
            allowCustom = true,
            options     = TAG_OPTIONS,
        },
        {
            type         = "select",
            key          = "tag_mode",
            label        = "Tag Match",
            defaultValue = "and",
            options = {
                { value = "and", label = "All selected" },
                { value = "or",  label = "Any selected" },
            },
        },
        {
            type         = "text",
            key          = "chapters_min",
            label        = "Min Chapters",
            defaultValue = "",
        },
        {
            type         = "text",
            key          = "chapters_max",
            label        = "Max Chapters",
            defaultValue = "",
        },
        {
            type         = "text",
            key          = "year_from",
            label        = "Year From",
            defaultValue = "",
        },
        {
            type         = "text",
            key          = "year_to",
            label        = "Year To",
            defaultValue = "",
        },
        {
            type         = "select",
            key          = "letter",
            label        = "Title starts with",
            defaultValue = "",
            options = {
                { value = "", label = "Any" },
                { value = "A", label = "A" }, { value = "B", label = "B" },
                { value = "C", label = "C" }, { value = "D", label = "D" },
                { value = "E", label = "E" }, { value = "F", label = "F" },
                { value = "G", label = "G" }, { value = "H", label = "H" },
                { value = "I", label = "I" }, { value = "J", label = "J" },
                { value = "K", label = "K" }, { value = "L", label = "L" },
                { value = "M", label = "M" }, { value = "N", label = "N" },
                { value = "O", label = "O" }, { value = "P", label = "P" },
                { value = "Q", label = "Q" }, { value = "R", label = "R" },
                { value = "S", label = "S" }, { value = "T", label = "T" },
                { value = "U", label = "U" }, { value = "V", label = "V" },
                { value = "W", label = "W" }, { value = "X", label = "X" },
                { value = "Y", label = "Y" }, { value = "Z", label = "Z" },
            },
        },
        {
            type         = "text",
            key          = "author",
            label        = "Author",
            defaultValue = "",
        },
        {
            type         = "text",
            key          = "uploader",
            label        = "Uploader",
            defaultValue = "",
        },
        {
            type         = "text",
            key          = "translator_group",
            label        = "Translator Group",
            defaultValue = "",
        },
        {
            type         = "select",
            key          = "read_only",
            label        = "Read Mode",
            defaultValue = "any",
            options = {
                { value = "any", label = "Any" },
                { value = "no",  label = "Downloadable EPUB" },
                { value = "yes", label = "Read only" },
            },
        },
        {
            type         = "switch",
            key          = "has_images",
            label        = "Image chapters only",
            defaultValue = false,
        },
    }
end
