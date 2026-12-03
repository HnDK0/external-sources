id       = "asurascans"
name     = "Asura Scans"
-- Version: 1.7.3
version  = "1.7.3"
baseUrl  = "https://asurascans.com"
language = "en"
icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/asurascans.webp"
content_type = "manga"
-- Browse page accepts search text + filters in one query (params verified in
-- _astro/BrowseFilters.*.js): q, genres, status, type, sort, order, page.
-- Declaring this routes combined search+filters here.
search_filters = true

-- Manga/manhwa source: chapters are image pages. getPageList returns the
-- ORDERED ORIGINAL CDN URLs (raw, un-rewritten) — the app renders them
-- natively (SSIV tiled decode, custom page-image LRU cache) and applies the
-- image-quality tiers itself at load time (HIGH = raw URL; BALANCED/SAVER/
-- LOW = weserv.nl re-encode). getChapterText stays as the legacy fallback
-- for app builds without page-list support; it reuses the Astro props JSON
-- so the rows get the real aspect ratio (yrel = height / width).
--
-- Verified against NoveLA feat/image-chapters (2026-08-09):
-- getPageList/getChapterText are called with doc.outerHtml() (jsoup
-- round-trip) + doc.location(); the escaped props attribute (&quot;…&quot;)
-- survives the round-trip, so the primary path works in-app as-is.

-- Old builds ship no require_lib: keep the plugin loadable (a top-level error
-- would drop it from the source list) and fail with a visible message on the
-- first call instead. Shared libs load lazily and are cached per session.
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

-- Cloudflare-protected: requests without browser-like headers get a JS
-- challenge shell (200, no cards) instead of the real page. Verified live:
-- http_get with these headers returns the real page, without them it returns
-- a card-less shell.
local CHROME_HEADERS = {
    ["User-Agent"] = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0 Safari/537.36",
    ["Accept"] = "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8",
    ["Accept-Language"] = "en-US,en;q=0.9",
}

-- Uncached GET for the catalog, search and chapter list: the shared lib caches
-- for the whole process, and a chapter list served from that cache never sees
-- chapters published after the first read.
local CHROME_CONFIG = { headers = CHROME_HEADERS }

local function fetchDirect(url)
    local r = http_get(url, CHROME_CONFIG)
    if not r.success then return nil end
    return r.body
end

-- Book detail page: shared session cache (the engine calls the 4+ getBook*
-- functions in parallel). The header set is part of the lib's cache key, so a
-- CF-protected page never shares a cached body with a headerless request.
local function fetch(url)
    return LIB("fetch").page(url, CHROME_CONFIG)
end

local function cleanChapterTitle(text)
    local t = string_clean(text)
    -- Strip relative-time suffixes: "Chapter 206 16 hours ago" -> "Chapter 206"
    t = regex_replace(t, "\\s+\\d+\\s+(hour|day|week|month|year)s?\\s+ago\\s*$", "")
    t = regex_replace(t, "\\s+last\\s+(week|month|year)\\s*$", "")
    -- Strip absolute-date suffixes: "Chapter 201 S2-END Mar 7, 2026" -> "Chapter 201 S2-END"
    t = regex_replace(t, "\\s+(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\\s+\\d+,\\s*\\d{4}\\s*$", "")
    t = regex_replace(t, "\\s+(yesterday|today)\\s*$", "")
    return string_trim(t)
end

-- Дата публикации главы из текста строки списка: "16 hours ago",
-- "Mar 7, 2026", "yesterday" → unix epoch; nil если даты нет.
local MONTHS = { Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6,
                 Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12 }

local function parseChapterDate(text)
    local now = os.time()
    local t = string_clean(text)
    -- No alternation in Lua patterns: check each unit separately.
    local n, unit
    for _, u in ipairs({ "hour", "day", "week", "month", "year" }) do
        n = string.match(t, "(%d+)%s+" .. u .. "s?%s+ago")
        if n then unit = u break end
    end
    if n then
        local mult = { hour = 3600, day = 86400, week = 7 * 86400,
                       month = 30 * 86400, year = 365 * 86400 }
        return now - tonumber(n) * (mult[unit] or 86400)
    end
    if string.match(t, "today") then return now end
    if string.match(t, "yesterday") then return now - 86400 end
    if string.match(t, "last%s+week") then return now - 7 * 86400 end
    if string.match(t, "last%s+month") then return now - 30 * 86400 end
    if string.match(t, "last%s+year") then return now - 365 * 86400 end
    local mon, day, year = string.match(t, "(%a+)%s+(%d+),%s*(%d+)")
    if mon and MONTHS[mon] then
        local ok, ts = pcall(os.time, { year = tonumber(year), month = MONTHS[mon],
                                        day = tonumber(day), hour = 0, min = 0, sec = 0 })
        if ok then return ts end
    end
    return nil
end

local function parseCards(body)
    local items = {}
    local seen = {}
    for _, card in ipairs(html_select(body, "div.series-card")) do
        local a = html_select_first(card.html, "a[href*='/comics/']")
        if a then
            local url = absUrl(a.href)
            if url ~= "" and not seen[url] then
                seen[url] = true
                local img = html_select_first(card.html, "img")
                local cover = ""
                if img then
                    local src = img.src
                    if src == "" then src = img:attr("data-src") end
                    cover = absUrl(src)
                end
                -- Clean title lives in the h3 below the cover link (verified live)
                local h3 = html_select_first(card.html, "h3")
                local title = h3 and string_clean(h3.text) or ""
                -- Fallback: link text with chapter/rating suffix stripped
                -- (home-page carousels have no h3)
                if title == "" then
                    title = string_clean(a.text)
                    title = regex_replace(title, "\\s*Chapter\\s*\\d+.*$", "")
                    title = regex_replace(title, "\\s*\\d+\\.\\d+\\s*$", "")
                    title = string_trim(title)
                end
                -- Card rating chip: the only div.absolute in a card holds the
                -- star + "9.2" span (scale 10, same as the JSON-LD bestRating).
                -- App rating parser ("x/10" → normalized 5-scale) rejects bare
                -- numbers > 5, so always emit the explicit scale.
                local rating = ""
                local rspan = html_select_first(card.html, "div.absolute span")
                if rspan then
                    local r = string_trim(rspan.text)
                    if tonumber(r) then rating = r .. "/10" end
                end
                if title ~= "" then
                    local item = { title = title, url = url, cover = cover }
                    if rating ~= "" then item.rating = rating end
                    table.insert(items, item)
                end
            end
        end
    end
    return items
end

-- Каталог и поиск живут на одной странице /browse/comics (проверено: и
-- ?page=N, и ?q= возвращают карточки). Параметры фильтров — из
-- BrowseFilters.*.js: genres=slug1,slug2; status=all|ongoing|completed|hiatus|
-- dropped|axed; type=all|manhwa|manhua|manga; sort=update|popular|rating|name|
-- newest; order=desc|asc. Всё, что равно дефолту, сайт в URL не пишет.
function getCatalogList(index)
    local page = LIB("catalog").nextIndex(index)
    local url = baseUrl .. "/browse/comics"
    if page > 1 then url = url .. "?page=" .. tostring(page) end
    local body = fetchDirect(url)
    if not body then return { items = {}, hasNext = false } end
    local items = parseCards(body)
    -- Past the last page the site renders an empty grid — stop paginating
    -- instead of letting the app scroll into endless empty pages.
    return { items = items, hasNext = LIB("catalog").hasNextPage(items) }
end

function getCatalogSearch(index, query)
    local page = LIB("catalog").nextIndex(index)
    local url = baseUrl .. "/browse/comics?q=" .. LIB("catalog").urlEncode(query)
    if page > 1 then url = url .. "&page=" .. tostring(page) end
    local body = fetchDirect(url)
    if not body then return { items = {}, hasNext = false } end
    local items = parseCards(body)
    return { items = items, hasNext = LIB("catalog").hasNextPage(items) }
end

-- Filter vocabulary — verified live on /browse/comics (BrowseFilters props)
-- and in the client JS. Creator filters (author/artist) intentionally omitted.
local FILTER_GENRES = {
    { value = "action", label = "Action" },
    { value = "adventure", label = "Adventure" },
    { value = "comedy", label = "Comedy" },
    { value = "crazy-mc", label = "Crazy MC" },
    { value = "dark-fantasy", label = "Dark Fantasy" },
    { value = "demon", label = "Demon" },
    { value = "drama", label = "Drama" },
    { value = "dungeons", label = "Dungeons" },
    { value = "fantasy", label = "Fantasy" },
    { value = "game", label = "Game" },
    { value = "genius-mc", label = "Genius MC" },
    { value = "isekai", label = "Isekai" },
    { value = "magic", label = "Magic" },
    { value = "martial-arts", label = "Martial Arts" },
    { value = "murim", label = "Murim" },
    { value = "mystery", label = "Mystery" },
    { value = "necromancer", label = "Necromancer" },
    { value = "overpowered", label = "Overpowered" },
    { value = "psychological", label = "Psychological" },
    { value = "regression", label = "Regression" },
    { value = "reincarnation", label = "Reincarnation" },
    { value = "revenge", label = "Revenge" },
    { value = "romance", label = "Romance" },
    { value = "school-life", label = "School Life" },
    { value = "sci-fi", label = "Sci-Fi" },
    { value = "shoujo", label = "Shoujo" },
    { value = "shounen", label = "Shounen" },
    { value = "slice-of-life", label = "Slice of Life" },
    { value = "supernatural", label = "Supernatural" },
    { value = "system", label = "System" },
    { value = "tower", label = "Tower" },
    { value = "tragedy", label = "Tragedy" },
    { value = "transmigration", label = "Transmigration" },
    { value = "villain", label = "Villain" },
    { value = "violence", label = "Violence" },
    { value = "wuxia", label = "Wuxia" },
}

local FILTER_STATUS = {
    { value = "all", label = "All" },
    { value = "ongoing", label = "Ongoing" },
    { value = "completed", label = "Completed" },
    { value = "hiatus", label = "Hiatus" },
    { value = "dropped", label = "Dropped" },
    { value = "axed", label = "Axed" },
}

local FILTER_TYPE = {
    { value = "all", label = "All" },
    { value = "manhwa", label = "Manhwa" },
    { value = "manhua", label = "Manhua" },
    { value = "manga", label = "Manga" },
}

local FILTER_SORT = {
    { value = "update", label = "Latest Update" },
    { value = "popular", label = "Popular" },
    { value = "rating", label = "Rating" },
    { value = "name", label = "A-Z" },
    { value = "newest", label = "Newest" },
}

local FILTER_ORDER = {
    { value = "desc", label = "Descending" },
    { value = "asc", label = "Ascending" },
}

function getFilterList()
    return {
        { type = "select", key = "sort", label = "Sort By", defaultValue = "update", options = FILTER_SORT },
        { type = "select", key = "order", label = "Sort Direction", defaultValue = "desc", options = FILTER_ORDER },
        { type = "select", key = "status", label = "Status", defaultValue = "all", options = FILTER_STATUS },
        { type = "select", key = "type", label = "Type", defaultValue = "all", options = FILTER_TYPE },
        { type = "checkbox", key = "genre", label = "Genres", options = FILTER_GENRES },
    }
end

function getCatalogFiltered(index, filters)
    filters = filters or {}
    local page = LIB("catalog").nextIndex(index)
    -- _query arrives as an array ({"word"}) in Lua, not a string.
    local q = filters._query
    if type(q) == "table" then q = q[1] end

    local params = {}
    local function add(k, v)
        if v ~= nil and v ~= "" then params[#params + 1] = k .. "=" .. tostring(v) end
    end

    add("q", q and LIB("catalog").urlEncode(q) or nil)
    local genres = filters["genre_included"] or {}
    if #genres > 0 then
        local slugs = {}
        for _, g in ipairs(genres) do slugs[#slugs + 1] = tostring(g) end
        add("genres", table.concat(slugs, ","))
    end
    local status = filters["status"]
    if status and status ~= "all" then add("status", status) end
    local ctype = filters["type"]
    if ctype and ctype ~= "all" then add("type", ctype) end
    local sort = filters["sort"]
    if sort and sort ~= "update" then add("sort", sort) end
    local order = filters["order"]
    if order and order ~= "desc" then add("order", order) end
    if page > 1 then add("page", page) end

    local url = baseUrl .. "/browse/comics"
    if #params > 0 then url = url .. "?" .. table.concat(params, "&") end
    local body = fetchDirect(url)
    if not body then return { items = {}, hasNext = false } end
    local items = parseCards(body)
    return { items = items, hasNext = LIB("catalog").hasNextPage(items) }
end

function getBookTitle(bookUrl)
    local body = fetch(bookUrl)
    if not body then return nil end
    local h1 = html_select_first(body, "h1")
    return h1 and string_clean(h1.text) or nil
end

function getBookCoverImageUrl(bookUrl)
    local body = fetch(bookUrl)
    if not body then return nil end
    local src = html_attr(body, "img[src*='asura-images/covers/']", "src")
    if src == "" then src = html_attr(body, "meta[property='og:image']", "content") end
    return src ~= "" and absUrl(src) or nil
end

function getBookDescription(bookUrl)
    local body = fetch(bookUrl)
    if not body then return nil end
    local el = html_select_first(body,
        ".summary__content, .summary, .description, .synopsis, .about, .series-description")
    if el then
        local text = string_trim(html_text(el.html))
        if text ~= "" then return text end
    end
    local meta = html_attr(body, "meta[name='description']", "content")
    if meta ~= "" then return string_trim(meta) end
    return nil
end

function getBookGenres(bookUrl)
    local body = fetch(bookUrl)
    if not body then return {} end
    local genres = {}
    for _, a in ipairs(html_select(body, "a[href*='genres=']")) do
        local t = string_clean(a.text)
        if t ~= "" then table.insert(genres, t) end
    end
    return genres
end

-- Rating из JSON-LD ComicSeries: aggregateRating.ratingValue — оценка по
-- шкале bestRating ("9.6"/"10"). Формат "9.6/10" — рейтинговый парсер
-- приложения нормализует её в 5-балльную ("4.8"); голое "9.6" он бы отклонил.
function getBookRating(bookUrl)
    local body = fetch(bookUrl)
    if not body then return nil end
    for _, script in ipairs(html_select(body, "script[type='application/ld+json']")) do
        local raw = script.html
        if raw and string.find(raw, "ComicSeries", 1, true) then
            local ok, data = pcall(json_parse, raw)
            if ok and data and data.aggregateRating then
                local v = data.aggregateRating.ratingValue
                if v ~= nil then
                    local s = tostring(v)
                    local best = data.aggregateRating.bestRating
                    if best ~= nil then s = s .. "/" .. tostring(best) end
                    return s
                end
            end
        end
    end
    return nil
end

-- ── Status / Last update ──

-- Статус (ongoing / completed / …) — текст span.capitalize в блоке "Status"
-- на странице книги (div.flex.gap-3.pt-4). Значения не маппятся, отдаём как есть.
function getBookStatus(bookUrl)
    local body = fetch(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "div.flex.gap-3.pt-4 span.capitalize")
    if el then
        local t = string_clean(el.text)
        if t ~= "" then return t end
    end
    return nil
end

-- Дата обновления страницы из JSON-LD ComicSeries (поле dateModified, ISO-строка).
-- meta[property='article:modified_time'] на сайте отсутствует (проверено на
-- реальной странице), поэтому берём dateModified из JSON-LD. ВНИМАНИЕ: это
-- время модификации СТРАНИЦЫ, а не время выхода последней главы.
function getBookLastUpdate(bookUrl)
    local body = fetch(bookUrl)
    if not body then return nil end
    for _, script in ipairs(html_select(body, "script[type='application/ld+json']")) do
        local raw = script.html
        if raw and string.find(raw, "dateModified", 1, true) then
            local ok, data = pcall(json_parse, raw)
            if ok and data and data.dateModified then
                return LIB("meta").normalizeDate(tostring(data.dateModified))
            end
        end
    end
    return nil
end

function getChapterList(bookUrl)
    local body = fetchDirect(bookUrl)
    if not body then return {} end
    local chapters = {}
    local seen = {}
    for _, a in ipairs(html_select(body, "a[href*='/chapter/']")) do
        local url = absUrl(a.href)
        if url ~= "" and not seen[url] then
            seen[url] = true
            local uploaded = parseChapterDate(a.text)
            local title = cleanChapterTitle(a.text)
            -- The site labels the OLDEST row "First Chapter" (it is chapter 1);
            -- keep it but rename. Other nav texts never appear on comic pages
            -- (verified live: 206 unique chapter links, only "First Chapter"
            -- non-standard), so skip them defensively.
            local lower = string.lower(title)
            if title ~= "" and not (lower == "last chapter" or lower == "next chapter"
                or lower == "previous chapter") then
                if lower == "first chapter" then title = "Chapter 1" end
                local entry = { title = title, url = url }
                if uploaded then entry.uploaded = uploaded end
                table.insert(chapters, entry)
            end
        end
    end
    -- The list is newest-first with a "First Chapter" nav link at the TOP
    -- (before the rows), so DOM order + reversal is unreliable. Sort by the
    -- chapter number in the URL instead (app expects chronological).
    local function chapterNumber(u)
        local n = string.match(u, "/chapter/(%d+)")
        return tonumber(n) or 0
    end
    table.sort(chapters, function(a, b) return chapterNumber(a.url) < chapterNumber(b.url) end)
    return chapters
end

-- Страницы главы из Astro-island props JSON: (entity-escaped, переживает
-- jsoup-раундтрип приложения) "pages" = [1,[ [0,{url,width,height}], … ]].
-- Возвращает { url=, w=, h= } в порядке страниц; nil если не распарсилось.
-- Чисто Lua-сайд проверок минимум: engine-фильтр по "-" в pattern'ах
-- ломается, поэтому ни одна проверка здесь не использует string.find с "-".
local function parsePropsPages(body)
    if not body or body == "" then return nil end
    local pk = string.find(body, "&quot;pages&quot;", 1, true)
    if not pk then return nil end
    local props_start = nil
    local pos = 1
    while true do
        local s = string.find(body, "props=\"", pos, true)
        if not s or s > pk then break end
        props_start = s + 7
        pos = s + 1
    end
    if not props_start then return nil end
    local e = string.find(body, "\"", props_start, true)
    if not e then return nil end
    local raw = string.sub(body, props_start, e - 1)
    local decoded = raw:gsub("&quot;", '"'):gsub("&#x27;", "'")
        :gsub("&#39;", "'"):gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&amp;", "&")
    local ok, data = pcall(json_parse, decoded)
    if not ok or not data or not data.pages then return nil end
    local arr = data.pages[2] or data.pages[1]
    if type(arr) ~= "table" then return nil end
    local out = {}
    for _, tup in ipairs(arr) do
        local po = tup[2] or tup[1]
        if type(po) == "table" then
            local u = po.url
            if type(u) == "table" then u = u[2] or u[1] end
            if type(u) == "string" and u ~= "" then
                local wi, he = po.width, po.height
                if type(wi) == "table" then wi = wi[2] or wi[1] end
                if type(he) == "table" then he = he[2] or he[1] end
                out[#out + 1] = { url = u, w = wi, h = he }
            end
        end
    end
    if #out == 0 then return nil end
    return out
end

function getPageList(html, url)
    -- Engine passes the fetched chapter HTML. CLI ergonomics: a bare URL means
    -- the caller wants us to fetch (mirrors the app's getChapterPages(doc) flow).
    local body = html
    if not body or body == "" then
        local r = http_get(url, { headers = CHROME_HEADERS })
        if not r.success then return {} end
        body = r.body
    end

    local pages = {}
    local seen = {}

    -- Primary: Astro island props JSON — ORIGINAL CDN URLs in page order.
    -- The app renders these natively (SSIV tiled decode, aspect ratio from
    -- the decoded file) and filters quality at load time (HIGH = as-is,
    -- BALANCED/SAVER/LOW = weserv.nl re-encode), so raw URLs are what the
    -- app wants here — never pre-rewritten and never wsrv-chunked.
    local props = parsePropsPages(body)
    if props then
        for _, p in ipairs(props) do
            if not seen[p.url] then
                seen[p.url] = true
                table.insert(pages, p.url)
            end
        end
    end

    -- Fallback: reader <img> tags in DOM order (server-rendered by the
    -- ChapterReader component), covers excluded. Filtering lives in the
    -- selector (jsoup substring match) — Lua string.find misparses "-" in
    -- patterns on this engine, so no Lua-side checks here.
    if #pages == 0 then
        for _, img in ipairs(html_select(body,
            "img[src*='asura-images/chapters/'], #readerarea img:not([src*='asura-images/covers/'])")) do
            local src = img.src
            if src == "" then src = img:attr("data-src") end
            src = absUrl(src)
            if src ~= "" and not seen[src] then
                seen[src] = true
                table.insert(pages, src)
            end
        end
    end
    return pages
end

function getChapterText(html, url)
    -- Legacy fallback for app builds without page-list support. Prefers the
    -- Astro props JSON (ordered, yrel = height/width so rows keep the real
    -- aspect ratio — the legacy reader resizes rows via yrel, default 1.45);
    -- plain <img> tags otherwise. No wsrv chunking: the 1024px decode cap
    -- belongs to the old Coil-based reader, not to current builds.
    local body = html
    if not body or body == "" then
        local r = http_get(url, { headers = CHROME_HEADERS })
        if not r.success then return "" end
        body = r.body
    end
    local pages = {}
    local seen = {}
    local props = parsePropsPages(body)
    if props then
        for _, p in ipairs(props) do
            if not seen[p.url] then
                seen[p.url] = true
                -- yrel: ratio height/width, 2 знака. string.format на этом
                -- движке игнорирует спеки — округляем арифметически.
                local yrel = ""
                if type(p.w) == "number" and type(p.h) == "number" and p.w > 0 and p.h > 0 then
                    yrel = ' yrel="' .. tostring(math.floor(p.h / p.w * 100 + 0.5) / 100) .. '"'
                end
                -- & → &amp;: jsoup декодирует атрибуты в extractImgTag.
                table.insert(pages, '<img src="' .. p.url:gsub("&", "&amp;") .. '"' .. yrel .. '>')
            end
        end
    end
    if #pages == 0 then
        for _, img in ipairs(html_select(body,
            "img[src*='asura-images/chapters/'], img.w-full.block:not([src*='asura-images/covers/'])")) do
            local src = img.src
            if src == "" then src = img:attr("data-src") end
            src = absUrl(src)
            if src ~= "" and not seen[src] then
                seen[src] = true
                table.insert(pages, '<img src="' .. src .. '">')
            end
        end
    end
    -- Fallback: any image inside a reader container, excluding covers.
    if #pages == 0 then
        local container = html_select_first(body, "#readerarea, .reading-content, #chapter-content, .chapter-content")
        if container then
            for _, img in ipairs(html_select(container.html, "img:not([src*='asura-images/covers/'])")) do
                local src = img.src
                if src == "" then src = img:attr("data-src") end
                src = absUrl(src)
                if src ~= "" and not seen[src] then
                    seen[src] = true
                    table.insert(pages, '<img src="' .. src .. '">')
                end
            end
        end
    end
    -- No cache-warming here (v1.3.0 regression: the shared OkHttp client's
    -- Cloudflare interceptor treats CDN 403/503/429 challenge bodies passed
    -- through weserv as real challenges -> per-host lock + 35s WebView timeout
    -- + 120s cooldown). Pages load lazily; the app-side page cache serves
    -- repeat reads instantly.
    return table.concat(pages, "\n")
end