id       = "mangapark"
name     = "MangaPark"
version  = "1.0.0"
baseUrl  = "https://mangapark.cc"
language = "en"
icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/mangapark.png"
content_type = "manga"
search_filters = true

-- Manga source: chapters are image pages. getPageList returns the ORDERED
-- ORIGINAL CDN URLs (raw, un-rewritten) — the app renders them natively and
-- applies its own image-quality tiers. getChapterText stays as the legacy
-- <img> fallback.
--
-- Verified live 2026-12-03 with plain curl (no User-Agent/Referer needed):
-- mangapark.cc sits behind Cloudflare but serves the full HTML to a bare
-- curl request (30 cards on /search, real chapter pages), so no header
-- hardcode and no `referer` global: covers and page images on
-- *.imgeu2.lol answer 200 with and without Referer.
--
-- Chapter list: the book page inlines the first 200 chapters and points at
-- GET /manga/<slug>/chapters?lang=<code>&offset=<n> (X-Requested-With:
-- XMLHttpRequest) for the rest; the response is an HTML fragment whose
-- .chapter-batch-meta carries data-next-offset / data-has-more.

local _libs
local function LIB(id)
    if type(require_lib) ~= "function" then
        show_error("Requires NoveLA update", "This plugin needs the shared libraries")
        error("Requires NoveLA update (require_lib)", 0)
    end
    if not _libs then _libs = {} end
    if not _libs[id] then _libs[id] = require_lib(id) end
    return _libs[id]
end

local function absUrl(href)
    return LIB("urls").absUrl(baseUrl, href)
end

local function fetch(url)
    return LIB("fetch").page(url)
end

-- Uncached GET for the catalog and the chapter list: a cached book page would
-- hide chapters published after the first read in the same session. Failures
-- are silent — past the last catalog page the site answers 404, and that is
-- the normal end of pagination, not an error.
local function fetchDirect(url)
    local r = http_get(url)
    if not r.success then return nil end
    return r.body
end

local MONTHS = { Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6,
                 Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12 }

-- "Dec 02, 2026" -> unix epoch. The book page only ships this absolute format
-- (verified on 3 books + the AJAX fragment); anything else -> nil.
local function parseChapterDate(text)
    local mon, day, year = string.match(string_clean(text), "^(%a+)%s+(%d+),%s*(%d+)$")
    if not mon or not MONTHS[mon] then return nil end
    local ok, ts = pcall(os.time, { year = tonumber(year), month = MONTHS[mon],
                                    day = tonumber(day), hour = 0, min = 0, sec = 0 })
    if ok then return ts end
    return nil
end

-- ── Catalog ──────────────────────────────────────────────────────────────────

-- Search/browse grid: div.unit > div.inner > a.poster (cover) + div.info
-- (type chip, title anchor, chapter rows). No rating chip on the card.
local function parseCards(body)
    local items, seen = {}, {}
    for _, card in ipairs(html_select(body, "div.unit")) do
        local a = html_select_first(card.html, "div.info > a[href*='/manga/']")
        if a then
            local url = absUrl(a.href)
            if url ~= "" and not seen[url] then
                seen[url] = true
                local img = html_select_first(card.html, "a.poster img")
                local cover = ""
                if img then
                    cover = absUrl(img.src)
                    if cover == "" then cover = absUrl(img:attr("data-src")) end
                end
                local title = string_clean(a.text)
                if title == "" then title = string_clean(a:attr("title") or "") end
                if title ~= "" then
                    table.insert(items, { title = title, url = url, cover = cover })
                end
            end
        end
    end
    return items
end

function getCatalogList(index)
    local page = LIB("catalog").nextIndex(index)
    local body = fetchDirect(baseUrl .. "/search?sort=recently_updated&page=" .. page)
    if not body then return { items = {}, hasNext = false } end
    local items = parseCards(body)
    -- Past the last page the site answers 404 with an empty grid.
    return { items = items, hasNext = LIB("catalog").hasNextPage(items) }
end

function getCatalogSearch(index, query)
    local page = LIB("catalog").nextIndex(index)
    local url = baseUrl .. "/search?q=" .. LIB("catalog").urlEncode(query or "")
        .. "&sort=recently_updated&page=" .. page
    local body = fetchDirect(url)
    if not body then return { items = {}, hasNext = false } end
    local items = parseCards(body)
    return { items = items, hasNext = LIB("catalog").hasNextPage(items) }
end

-- ── Filters (GET form of /search) ─────────────────────────────────────────────

local GENRE_OPTIONS = {
    { value = "action", label = "Action" }, { value = "adaptation", label = "Adaptation" },
    { value = "adult", label = "Adult" }, { value = "adult-cast", label = "Adult Cast" },
    { value = "adventure", label = "Adventure" }, { value = "aliens", label = "Aliens" },
    { value = "animals", label = "Animals" }, { value = "anthology", label = "Anthology" },
    { value = "award-winning", label = "Award Winning" }, { value = "boys-love", label = "Boys' Love" },
    { value = "childcare", label = "Childcare" }, { value = "comedy", label = "Comedy" },
    { value = "cooking", label = "Cooking" }, { value = "crazy-mc", label = "Crazy MC" },
    { value = "crime", label = "Crime" }, { value = "crossdressing", label = "Crossdressing" },
    { value = "dark-fantasy", label = "Dark Fantasy" }, { value = "delinquents", label = "Delinquents" },
    { value = "demons", label = "Demons" }, { value = "doujinshi", label = "Doujinshi" },
    { value = "drama", label = "Drama" }, { value = "dungeons", label = "Dungeons" },
    { value = "eastern", label = "Eastern" }, { value = "ecchi", label = "Ecchi" },
    { value = "fan-colored", label = "Fan Colored" }, { value = "fantasy", label = "Fantasy" },
    { value = "full-color", label = "Full Color" }, { value = "game", label = "Game" },
    { value = "gender-bender", label = "Gender Bender" }, { value = "genius-mc", label = "Genius MC" },
    { value = "ghosts", label = "Ghosts" }, { value = "girls-love", label = "Girls' Love" },
    { value = "gore", label = "Gore" }, { value = "gyaru", label = "Gyaru" },
    { value = "harem", label = "Harem" }, { value = "high-stakes-game", label = "High Stakes Game" },
    { value = "historical", label = "Historical" }, { value = "horror", label = "Horror" },
    { value = "isekai", label = "Isekai" }, { value = "josei", label = "Josei" },
    { value = "long-strip", label = "Long Strip" }, { value = "love-polygon", label = "Love Polygon" },
    { value = "magic", label = "Magic" }, { value = "magical-girls", label = "Magical Girls" },
    { value = "martial-arts", label = "Martial Arts" }, { value = "mature", label = "Mature" },
    { value = "mecha", label = "Mecha" }, { value = "medical", label = "Medical" },
    { value = "military", label = "Military" }, { value = "monster-girls", label = "Monster Girls" },
    { value = "monsters", label = "Monsters" }, { value = "murim", label = "Murim" },
    { value = "music", label = "Music" }, { value = "mystery", label = "Mystery" },
    { value = "mythology", label = "Mythology" }, { value = "necromancer", label = "Necromancer" },
    { value = "ninja", label = "Ninja" }, { value = "organized-crime", label = "Organized Crime" },
    { value = "otaku-culture", label = "Otaku Culture" }, { value = "overpowered", label = "Overpowered" },
    { value = "parody", label = "Parody" }, { value = "philosophical", label = "Philosophical" },
    { value = "post-apocalyptic", label = "Post-Apocalyptic" }, { value = "psychological", label = "Psychological" },
    { value = "regression", label = "Regression" }, { value = "reincarnation", label = "Reincarnation" },
    { value = "revenge", label = "Revenge" }, { value = "reverse-harem", label = "Reverse Harem" },
    { value = "romance", label = "Romance" }, { value = "romantic-subtext", label = "Romantic Subtext" },
    { value = "school-life", label = "School Life" }, { value = "sci-fi", label = "Sci-Fi" },
    { value = "seinen", label = "Seinen" }, { value = "self-published", label = "Self-Published" },
    { value = "sexual-violence", label = "Sexual Violence" }, { value = "shota", label = "Shota" },
    { value = "shoujo", label = "Shoujo" }, { value = "shounen", label = "Shounen" },
    { value = "showbiz", label = "Showbiz" }, { value = "slice-of-life", label = "Slice of Life" },
    { value = "smut", label = "Smut" }, { value = "space", label = "Space" },
    { value = "sports", label = "Sports" }, { value = "streaming", label = "Streaming" },
    { value = "suggestive", label = "Suggestive" }, { value = "super-power", label = "Super Power" },
    { value = "superhero", label = "Superhero" }, { value = "supernatural", label = "Supernatural" },
    { value = "survival", label = "Survival" }, { value = "system", label = "System" },
    { value = "thriller", label = "Thriller" }, { value = "time-travel", label = "Time Travel" },
    { value = "tower", label = "Tower" }, { value = "tragedy", label = "Tragedy" },
    { value = "transmigration", label = "Transmigration" }, { value = "urban-fantasy", label = "Urban Fantasy" },
    { value = "user-created", label = "User Created" }, { value = "vampires", label = "Vampires" },
    { value = "vanilla", label = "Vanilla" }, { value = "video-games", label = "Video Games" },
    { value = "villainess", label = "Villainess" }, { value = "virtual-reality", label = "Virtual Reality" },
    { value = "web-comic", label = "Web Comic" }, { value = "workplace", label = "Workplace" },
    { value = "wuxia", label = "Wuxia" }, { value = "xianxia", label = "Xianxia" },
    { value = "xuanhuan", label = "Xuanhuan" }, { value = "zombies", label = "Zombies" },
}

function getFilterList()
    return {
        { type = "text", key = "q", label = "Search", defaultValue = "" },
        { type = "checkbox", key = "type", label = "Type", options = {
            { value = "manga", label = "Manga" },
            { value = "manhwa", label = "Manhwa" },
            { value = "manhua", label = "Manhua" },
            { value = "novel", label = "Novel" },
            { value = "other", label = "Webcomic" },
        } },
        { type = "checkbox", key = "genre", label = "Genres", options = GENRE_OPTIONS },
        { type = "switch", key = "genre_mode", label = "Must have all the selected genres",
          defaultValue = false },
        { type = "checkbox", key = "status", label = "Status", options = {
            { value = "1", label = "Releasing" },
            { value = "2", label = "Finished" },
            { value = "3", label = "On Hiatus" },
            { value = "4", label = "Discontinued" },
        } },
        { type = "text", key = "year_from", label = "Year from", defaultValue = "" },
        { type = "text", key = "year_to", label = "Year to", defaultValue = "" },
        { type = "text", key = "minchap", label = "Min chapters", defaultValue = "" },
        { type = "select", key = "sort", label = "Sort by", defaultValue = "recently_updated", options = {
            { value = "recently_updated", label = "Latest update" },
            { value = "recently_added", label = "Recently added" },
            { value = "title_az", label = "Title (A-Z)" },
            { value = "title_za", label = "Title (Z-A)" },
            { value = "year_desc", label = "Year (newest)" },
            { value = "year_asc", label = "Year (oldest)" },
            { value = "rating", label = "Highest rated" },
        } },
    }
end

function getCatalogFiltered(index, filters)
    if type(filters) ~= "table" then filters = {} end
    local catalog = LIB("catalog")
    local page = catalog.nextIndex(index)

    -- search_filters=true delivers the search text as {"query"}; the "q"
    -- text field of the sheet is a separate input.
    local q = filters._query
    if type(q) == "table" then q = q[1] end
    if q == nil or q == "" then q = filters.q end

    local parts = {}
    local function add(key, value)
        if value ~= nil and value ~= "" then
            table.insert(parts, key .. "=" .. catalog.urlEncode(tostring(value)))
        end
    end

    add("q", q)
    for _, v in ipairs(filters.type_included or {}) do add("type[]", v) end
    for _, v in ipairs(filters.genre_included or {}) do add("genre[]", v) end
    if filters.genre_mode == "true" then add("genre_mode", "all") end
    for _, v in ipairs(filters.status_included or {}) do add("status[]", v) end
    add("year_from", filters.year_from)
    add("year_to", filters.year_to)
    add("minchap", filters.minchap)
    add("sort", filters.sort or "recently_updated")
    add("page", page)

    local body = fetchDirect(baseUrl .. "/search?" .. table.concat(parts, "&"))
    if not body then return { items = {}, hasNext = false } end
    local items = parseCards(body)
    return { items = items, hasNext = catalog.hasNextPage(items) }
end

-- ── Book ─────────────────────────────────────────────────────────────────────

-- Header block is the first <aside class="content">; recommendation cards
-- further down also use div.poster/div.info, so every selector is scoped.
function getBookTitle(bookUrl)
    local body = fetch(bookUrl)
    if not body then return nil end
    local h1 = html_select_first(body, "aside.content > div.info > h1")
    return h1 and string_clean(h1.text) or nil
end

function getBookCoverImageUrl(bookUrl)
    local body = fetch(bookUrl)
    if not body then return nil end
    local src = html_attr(body, "aside.content > div.poster img", "src")
    if src == "" then src = html_attr(body, "meta[property='og:image']", "content") end
    return src ~= "" and absUrl(src) or nil
end

function getBookDescription(bookUrl)
    local body = fetch(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "aside.content div.description .text")
    if el then
        local text = string_trim(html_text(el.html))
        if text ~= "" then return text end
    end
    local meta = html_attr(body, "meta[name='description']", "content")
    if meta ~= "" then return string_trim(meta) end
    return nil
end

-- "More information" block (#info-rating). Breadcrumbs also link /genre/…,
-- so the genre links are read from the meta block only.
function getBookGenres(bookUrl)
    local body = fetch(bookUrl)
    if not body then return {} end
    local genres, seen = {}, {}
    for _, a in ipairs(html_select(body, "#info-rating .meta a[href*='/genre/']")) do
        local t = string_clean(a.text)
        if t ~= "" and not seen[t] then
            seen[t] = true
            table.insert(genres, t)
        end
    end
    return genres
end

function getBookAuthor(bookUrl)
    local body = fetch(bookUrl)
    if not body then return nil end
    local names = {}
    for _, a in ipairs(html_select(body, "#info-rating .meta a[href*='/author/']")) do
        local t = string_clean(a.text)
        if t ~= "" then table.insert(names, t) end
    end
    if #names == 0 then return nil end
    return table.concat(names, ", ")
end

-- <div class="info"><p>Ongoing</p><h1>…</h1> — the site's own wording.
function getBookStatus(bookUrl)
    local body = fetch(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "aside.content > div.info > p")
    if el then
        local t = string_clean(el.text)
        if t ~= "" then return t end
    end
    return nil
end

-- JSON-LD Book.dateModified (ISO 8601) == last chapter publish time
-- (verified: chapter 52 datePublished 2026-12-02T21:47:15+00:00).
function getBookLastUpdate(bookUrl)
    local body = fetch(bookUrl)
    if not body then return nil end
    for _, script in ipairs(html_select(body, "script[type='application/ld+json']")) do
        if string.find(script.html, "dateModified", 1, true) then
            local ok, data = pcall(json_parse, script.html)
            if ok and data and data.dateModified then
                return LIB("meta").normalizeDate(tostring(data.dateModified))
            end
        end
    end
    return nil
end

-- ── Chapter list ─────────────────────────────────────────────────────────────

-- One <li class="item" data-number="52"> row -> { title, url, uploaded, num }.
-- a[title] holds the clean label ("Chapter 230.1"); the visible span carries
-- the whole book title after a colon.
local function collectChapters(fragment, selector)
    local out = {}
    for _, li in ipairs(html_select(fragment, selector)) do
        local a = html_select_first(li.html, "a[href*='/read/']")
        if a then
            local url = absUrl(a.href)
            if url ~= "" then
                local title = string_clean(a:attr("title") or "")
                if title == "" then
                    local span = html_select_first(li.html, "a > span")
                    title = span and string_clean(span.text) or ""
                    local head = string.match(title, "^(.-):%s")
                    if head then title = head end
                end
                local spans = html_select(li.html, "a > span")
                local uploaded = nil
                if spans[2] then uploaded = parseChapterDate(spans[2].text) end
                local num = tonumber(li:attr("data-number"))
                if title ~= "" then
                    table.insert(out, { title = title, url = url, uploaded = uploaded, num = num or 0 })
                end
            end
        end
    end
    return out
end

function getChapterList(bookUrl)
    local body = fetchDirect(bookUrl)
    if not body then return {} end

    local list = collectChapters(body, "section.m-list li.item")
    local ul = html_select_first(body, "ul.chapter-list-item")
    local section = html_select_first(body, "section.m-list")

    -- Books with more than 200 chapters load the rest from
    -- /manga/<slug>/chapters?lang=EN&offset=<n> (fragment, same <li> rows).
    local lang = ul and ul:attr("data-code") or "EN"
    local offset = ul and tonumber(ul:attr("data-offset")) or 0
    local hasMore = ul and ul:attr("data-has-more") == "true"
    local ajax = section and section:attr("data-chapters-url") or ""
    local guard = 0
    while hasMore and ajax ~= "" and guard < 60 do
        guard = guard + 1
        local r = http_get(absUrl(ajax) .. "?lang=" .. lang .. "&offset=" .. tostring(offset), {
            headers = { ["X-Requested-With"] = "XMLHttpRequest", ["Referer"] = bookUrl },
        })
        if not r.success then
            log_error("mangapark: chapters request failed (HTTP " .. tostring(r.code) .. ") " .. bookUrl)
            break
        end
        for _, ch in ipairs(collectChapters(r.body, "li.item")) do
            table.insert(list, ch)
        end
        local meta = html_select_first(r.body, ".chapter-batch-meta")
        hasMore = meta and meta:attr("data-has-more") == "true"
        local nextOffset = meta and tonumber(meta:attr("data-next-offset"))
        if not nextOffset or nextOffset <= offset then break end
        offset = nextOffset
    end

    -- Site order is newest-first; the app wants oldest -> newest.
    table.sort(list, function(a, b)
        if a.num ~= b.num then return a.num < b.num end
        return a.url < b.url
    end)

    local chapters, seen = {}, {}
    for _, ch in ipairs(list) do
        if not seen[ch.url] then
            seen[ch.url] = true
            table.insert(chapters, { title = ch.title, url = ch.url, uploaded = ch.uploaded })
        end
    end
    return chapters
end

-- Direct http_get (never the session cache): newest chapter URL + total count.
function getChapterListHash(bookUrl)
    local r = http_get(bookUrl)
    if not r.success then return nil end
    local ul = html_select_first(r.body, "ul.chapter-list-item")
    local first = html_select_first(r.body, "section.m-list li.item a[href*='/read/']")
    local newest = first and first.href or ""
    local total = ul and ul:attr("data-total") or ""
    if newest == "" and total == "" then return nil end
    return newest .. "|" .. total
end

-- ── Chapter pages ─────────────────────────────────────────────────────────────

-- Chapter pages are server-rendered: one <figure><img src=…> per page inside
-- section.chapter-reader (25/25 for one-piece ch.1004, 29/29 for ch.52 of
-- "Game Akuyaku…", DOM order == page order). Images are sharded across
-- CDN subdomains (gk5v/h2d/t3b/…), so nothing is rewritten.
function getPageList(html, url)
    local body = html
    if not body or body == "" then
        local r = http_get(url)
        if not r.success then return {} end
        body = r.body
    end

    local pages, seen = {}, {}
    local function add(img)
        local src = img.src
        if src == "" then src = img:attr("data-src") end
        src = absUrl(src)
        if src ~= "" and not seen[src] then
            seen[src] = true
            table.insert(pages, src)
        end
    end

    for _, img in ipairs(html_select(body, "section.chapter-reader img")) do add(img) end
    if #pages == 0 then
        for _, img in ipairs(html_select(body, "img[src*='storage/chapters/']")) do add(img) end
    end
    if #pages == 0 then
        log_error("mangapark: no page images found for " .. tostring(url))
    end
    return pages
end

function getChapterText(html, url)
    local out = {}
    for _, src in ipairs(getPageList(html, url)) do
        -- & -> &amp;: jsoup decodes <img> attribute entities on parse.
        table.insert(out, '<img src="' .. src:gsub("&", "&amp;") .. '">')
    end
    return table.concat(out, "\n")
end
