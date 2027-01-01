-- ── Metadata ──

id       = "mgkomik"
name     = "MGKOMIK"
version  = "1.0.0"
baseUrl  = "https://one.mgkomik.to/"
language = "id"
icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/mgkomik.png"
content_type = "manga"
search_filters = true

-- New app builds show rating and topRightBadge together in one row and expose
-- this capability flag. Older builds let topRightBadge hide the rating, so
-- there we keep the rating (which has priority) and omit the type badge.
local DUAL_BADGE = rawget(_G, "card_badge_with_rating") == true

-- ── Helpers ──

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

-- App's image loader treats AVIF as undecodable; route only .avif URLs through
-- WordPress Photon (i0.wp.com) which re-encodes them to webp/jpeg. Other URLs
-- keep their original form.
local function imageUrl(href)
    if type(href) ~= "string" or href == "" then return nil end
    local url = absUrl(href)
    local path = url:match("^([^?#]+)") or url
    if path:lower():sub(-5) == ".avif" then
        local tail = url:sub(#path + 1)
        return "https://i0.wp.com/" .. path:gsub("^https?://", "") .. tail
    end
    return url
end

-- Book page embeds window.MGK_MANGA = {...}; — chapters as [slug, num, path].
local function mangaData(body)
    if type(body) ~= "string" then return nil end
    local raw = string.match(body, "window%.MGK_MANGA%s*=%s*(%b{})")
    if not raw then return nil end
    local data = json_parse(raw)
    if type(data) ~= "table" then
        log_error("mgkomik: MGK_MANGA json parse failed")
        return nil
    end
    return data
end

-- Card: article.card > a.card-cover (img, .card-flag img, .card-rating)
--       + .card-body > .card-title a
local function parseCards(html)
    local items = {}
    for _, card in ipairs(html_select(html, "article.card")) do
        local body = card.html or ""
        local titleEl = html_select_first(body, ".card-title a")
            or html_select_first(body, ".card-title")
        local title = titleEl and string_clean(titleEl.text) or ""
        local href = (titleEl and titleEl.href) or ""
        if href == "" then
            local coverLink = html_select_first(body, ".card-cover")
            href = (coverLink and coverLink.href) or ""
        end
        local url = absUrl(href)
        if title ~= "" and url ~= "" then
            local item = { title = title, url = url }

            local imgEl = html_select_first(body, ".card-cover img")
            if imgEl and (imgEl.src or "") ~= "" then
                item.cover = imageUrl(imgEl.src)
            end

            local rEl = html_select_first(body, ".card-rating")
            if rEl then
                local n = string_clean(rEl.text):match("%d+[%.,]?%d*")
                local value = n and tonumber((n:gsub(",", ".")))
                if value and value > 0 and value <= 5 then
                    item.rating = n .. "/5"
                end
            end

            -- The app draws the rating (yellow star); the type is a separate
            -- badge beside it when the app build supports that.
            local flagEl = html_select_first(body, ".card-flag img")
            if flagEl and (DUAL_BADGE or not item.rating) then
                local kind = string_clean(flagEl:attr("alt") or "")
                if kind ~= "" then item.topRightBadge = kind end
            end

            local statusEl = html_select_first(body, ".badge")
            if statusEl then
                local s = string_clean(statusEl.text or "")
                if s ~= "" then item.bottomLeftBadge = s end
            end

            for _, metaEl in ipairs(html_select(body, ".card-meta span")) do
                local ch = string_clean(metaEl.text or "")
                if ch:match("^%d+ ch$") then
                    item.bottomRightBadge = ch
                    break
                end
            end

            table.insert(items, item)
        end
    end
    return items
end

-- ── Catalog ──

function getCatalogList(index)
    local url = baseUrl .. "search/?page=" .. LIB("catalog").nextIndex(index)
    local r = http_get(url)
    if not r.success then
        log_error("mgkomik: catalog GET failed (" .. tostring(r.code) .. ") " .. url)
        return { items = {}, hasNext = false }
    end

    local items = parseCards(r.body)
    local hasNext = #items > 0
        and html_select_first(r.body, "nav.pager a[rel='next']") ~= nil
    return { items = items, hasNext = hasNext }
end

function getCatalogSearch(index, query)
    local url = baseUrl .. "search/?q=" .. LIB("catalog").urlEncode(query or "")
        .. "&page=" .. LIB("catalog").nextIndex(index)
    local r = http_get(url)
    if not r.success then
        log_error("mgkomik: search GET failed (" .. tostring(r.code) .. ") " .. url)
        return { items = {}, hasNext = false }
    end

    local items = parseCards(r.body)
    local hasNext = #items > 0
        and html_select_first(r.body, "nav.pager a[rel='next']") ~= nil
    return { items = items, hasNext = hasNext }
end

-- ── Filters ──

-- Site genre picker from window.MGK_BROWSE.genres (93 entries, JSON order).
local GENRE_OPTIONS = {
    { value = "4-koma", label = "4-Koma" },
    { value = "action", label = "Action" },
    { value = "adaptation", label = "Adaptation" },
    { value = "adult", label = "Adult" },
    { value = "adventure", label = "Adventure" },
    { value = "animals", label = "Animals" },
    { value = "apocalypse", label = "Apocalypse" },
    { value = "childhood-friends", label = "Childhood Friends" },
    { value = "comedy", label = "Comedy" },
    { value = "comic", label = "Comic" },
    { value = "cooking", label = "Cooking" },
    { value = "crime", label = "Crime" },
    { value = "demon", label = "Demon" },
    { value = "demons", label = "Demons" },
    { value = "drama", label = "Drama" },
    { value = "dungeons", label = "Dungeons" },
    { value = "ecchi", label = "Ecchi" },
    { value = "emperors-daughter", label = "Emperor's Daughter" },
    { value = "fan-colored", label = "Fan Colored" },
    { value = "fantasy", label = "Fantasy" },
    { value = "fight", label = "Fight" },
    { value = "fighting", label = "Fighting" },
    { value = "full-color", label = "Full Color" },
    { value = "game", label = "Game" },
    { value = "gender-bender", label = "Gender Bender" },
    { value = "gore", label = "Gore" },
    { value = "harem", label = "Harem" },
    { value = "historical", label = "Historical" },
    { value = "horror", label = "Horror" },
    { value = "isekai", label = "Isekai" },
    { value = "josei", label = "Josei" },
    { value = "joseiw", label = "Josei(W)" },
    { value = "kids", label = "Kids" },
    { value = "long-strip", label = "Long Strip" },
    { value = "magic", label = "Magic" },
    { value = "manga", label = "Manga" },
    { value = "mangatoon", label = "Mangatoon" },
    { value = "manhua", label = "Manhua" },
    { value = "manhwa", label = "Manhwa" },
    { value = "martial-arts", label = "Martial Arts" },
    { value = "mature", label = "Mature" },
    { value = "mecha", label = "Mecha" },
    { value = "medical", label = "Medical" },
    { value = "military", label = "Military" },
    { value = "modern", label = "Modern" },
    { value = "monsters", label = "Monsters" },
    { value = "murim", label = "Murim" },
    { value = "music", label = "Music" },
    { value = "mystery", label = "Mystery" },
    { value = "office-workers", label = "Office Workers" },
    { value = "one-shot", label = "One-Shot" },
    { value = "overpowered", label = "Overpowered" },
    { value = "police", label = "Police" },
    { value = "psychological", label = "Psychological" },
    { value = "regression", label = "Regression" },
    { value = "reincarnation", label = "Reincarnation" },
    { value = "revenge", label = "Revenge" },
    { value = "reverse-harem", label = "Reverse Harem" },
    { value = "rofan", label = "Rofan" },
    { value = "romance", label = "Romance" },
    { value = "royal-family", label = "Royal family" },
    { value = "school", label = "School" },
    { value = "school-life", label = "School Life" },
    { value = "sci-fi", label = "Sci-fi" },
    { value = "seinen", label = "Seinen" },
    { value = "shoujo", label = "Shoujo" },
    { value = "shouai", label = "Shoujo AI" },
    { value = "shoujo-ai", label = "Shoujo Ai" },
    { value = "shoujog", label = "Shoujo(G)" },
    { value = "shounen", label = "Shounen" },
    { value = "shounenb", label = "Shounen(B)" },
    { value = "slice-of-life", label = "Slice of Life" },
    { value = "smut", label = "Smut" },
    { value = "sports", label = "Sports" },
    { value = "super-power", label = "Super Power" },
    { value = "superhero", label = "Superhero" },
    { value = "supernatural", label = "Supernatural" },
    { value = "survival", label = "Survival" },
    { value = "system", label = "System" },
    { value = "thriller", label = "Thriller" },
    { value = "time-travel", label = "Time Travel" },
    { value = "tower", label = "Tower" },
    { value = "tragedy", label = "Tragedy" },
    { value = "transmigration", label = "Transmigration" },
    { value = "vampire", label = "Vampire" },
    { value = "villainess", label = "Villainess" },
    { value = "violence", label = "Violence" },
    { value = "war", label = "War" },
    { value = "web-comic", label = "Web Comic" },
    { value = "webtoon", label = "Webtoon" },
    { value = "webtoons", label = "Webtoons" },
    { value = "wuxia", label = "Wuxia" },
    { value = "yuri", label = "Yuri" },
}

function getFilterList()
    return {
        {
            type         = "select",
            key          = "order",
            label        = "Urutkan",
            defaultValue = "latest",
            options = {
                { value = "latest",   label = "Update Terbaru" },
                { value = "trending", label = "Trending" },
                { value = "views",    label = "Paling Dilihat" },
                { value = "rating",   label = "Rating" },
                { value = "chapters", label = "Chapter Terbanyak" },
                { value = "new",      label = "Baru Ditambahkan" },
                { value = "alphabet", label = "A-Z" },
                { value = "za",       label = "Z-A" },
            }
        },
        {
            type         = "select",
            key          = "status",
            label        = "Status",
            defaultValue = "",
            options = {
                { value = "",          label = "Semua" },
                { value = "ongoing",   label = "Ongoing" },
                { value = "completed", label = "Completed" },
                { value = "hiatus",    label = "Hiatus" },
            }
        },
        {
            type  = "checkbox",
            key   = "types",
            label = "Tipe",
            options = {
                { value = "manga",  label = "Manga" },
                { value = "manhwa", label = "Manhwa" },
                { value = "manhua", label = "Manhua" },
            }
        },
        {
            type         = "select",
            key          = "op",
            label        = "Mode Genre",
            defaultValue = "or",
            options = {
                { value = "or",  label = "ATAU (salah satu)" },
                { value = "and", label = "DAN (semua)" },
            }
        },
        {
            type  = "tristate",
            key   = "genres",
            label = "Genre",
            options = GENRE_OPTIONS,
        },
    }
end

local function listValues(filters, key)
    local out = {}
    local vals = filters[key]
    if type(vals) == "string" then
        if vals ~= "" then out[1] = vals end
    elseif type(vals) == "table" then
        for _, v in ipairs(vals) do
            local s = tostring(v)
            if s ~= "" then out[#out + 1] = s end
        end
    end
    return out
end

-- Scalar filter value: the app may pass a bare string or a one-element list.
local function scalar(v)
    if type(v) == "table" then
        for _, x in ipairs(v) do
            if x ~= nil and tostring(x) ~= "" then return tostring(x) end
        end
        return ""
    end
    if v == nil then return "" end
    return tostring(v)
end

function getCatalogFiltered(index, filters)
    filters = filters or {}

    local q = scalar(filters._query)

    local catalog = LIB("catalog")
    local params = {}
    if q ~= "" then
        params[#params + 1] = "q=" .. catalog.urlEncode(q)
    end
    params[#params + 1] = "page=" .. catalog.nextIndex(index)

    for _, key in ipairs({ "order", "status", "op" }) do
        local v = scalar(filters[key])
        if v ~= "" then
            params[#params + 1] = key .. "=" .. catalog.urlEncode(v)
        end
    end
    for _, v in ipairs(listValues(filters, "types_included")) do
        params[#params + 1] = "types[]=" .. catalog.urlEncode(v)
    end
    for _, v in ipairs(listValues(filters, "genres_included")) do
        params[#params + 1] = "genres[]=" .. catalog.urlEncode(v)
    end
    for _, v in ipairs(listValues(filters, "genres_excluded")) do
        params[#params + 1] = "exclude[]=" .. catalog.urlEncode(v)
    end

    local url = baseUrl .. "search/?" .. table.concat(params, "&")
    local r = http_get(url)
    if not r.success then
        log_error("mgkomik: filtered catalog GET failed (" .. tostring(r.code) .. ") " .. url)
        return { items = {}, hasNext = false }
    end

    local items = parseCards(r.body)
    local hasNext = #items > 0
        and html_select_first(r.body, "nav.pager a[rel='next']") ~= nil
    return { items = items, hasNext = hasNext }
end

-- ── Book details ──

function getBookTitle(bookUrl)
    local html = LIB("fetch").page(bookUrl)
    if not html then return nil end
    local el = html_select_first(html, "h1.d-title")
    local title = el and string_clean(el.text) or ""
    if title == "" then
        local data = mangaData(html)
        if data and type(data.title) == "string" then
            title = string_clean(data.title)
        end
    end
    if title == "" then return nil end
    return title
end

function getBookCoverImageUrl(bookUrl)
    local html = LIB("fetch").page(bookUrl)
    if not html then return nil end
    local el = html_select_first(html, "#dCover")
    local src = (el and el.src) or ""
    if src == "" then
        local data = mangaData(html)
        if data and type(data.cover) == "string" then src = data.cover end
    end
    src = imageUrl(src) or ""
    if src == "" then return nil end
    return src
end

function getBookDescription(bookUrl)
    local html = LIB("fetch").page(bookUrl)
    if not html then return nil end
    local el = html_select_first(html, "#info .syn-body")
        or html_select_first(html, ".syn-body")
    if not el then return nil end
    local text = string_clean(html_text(el.html or ""))
    if text == "" then return nil end
    return text
end

function getBookAuthor(bookUrl)
    local html = LIB("fetch").page(bookUrl)
    if not html then return nil end
    local by = html_select_first(html, ".d-by")
    if not by then return nil end
    local b = html_select_first(by.html or "", "b")
    local name = b and string_clean(b.text) or ""
    if name == "" then return nil end
    return name
end

function getBookGenres(bookUrl)
    local html = LIB("fetch").page(bookUrl)
    if not html then return {} end
    local anchors = {}
    for _, a in ipairs(html_select(html, ".info-genres a.chip")) do
        local href = a:attr("href") or ""
        -- the type chip links to /search/?types[]=... — not a genre
        if not href:find("types", 1, true) then
            anchors[#anchors + 1] = a
        end
    end
    return LIB("meta").collectGenres(anchors, { clean = true })
end

function getBookStatus(bookUrl)
    local html = LIB("fetch").page(bookUrl)
    if not html then return nil end
    for _, el in ipairs(html_select(html, ".d-badges .pill")) do
        local cls = el:attr("class") or ""
        if cls:find("st-txt-", 1, true) then
            local s = string_clean(el.text)
            if s ~= "" then return s end
        end
    end
    return nil
end

function getBookRating(bookUrl)
    local html = LIB("fetch").page(bookUrl)
    if not html then return nil end
    local el = html_select_first(html, "#heroRate")
    if not el then return nil end
    local v = string_clean(el.text)
    if v == "" then return nil end
    local n = LIB("meta").rating(v)
    if not n or n <= 0 then return nil end
    return (tostring(n):gsub("%.0$", "")) .. "/5"
end

-- ── Chapters ──

function getChapterList(bookUrl)
    -- Drop the cached page: after the hash changed, chapters must be fresh.
    LIB("fetch").clear(bookUrl)
    local html = LIB("fetch").page(bookUrl)
    if not html then return {} end
    local data = mangaData(html)
    if not data or type(data.chapters) ~= "table" then
        log_error("mgkomik: no chapters in MGK_MANGA json: " .. tostring(bookUrl))
        return {}
    end

    local entries, seen = {}, {}
    for i, entry in ipairs(data.chapters) do
        local path = type(entry) == "table" and entry[3] or nil
        if type(path) == "string" and path ~= "" then
            local url = absUrl(path)
            if not seen[url] then
                seen[url] = true
                local num = type(entry) == "table" and tonumber(entry[2]) or i
                local label = tostring(num or i):gsub("%.0$", "")
                entries[#entries + 1] = {
                    num   = num or i,
                    title = "Chapter " .. label,
                    url   = url,
                }
            end
        end
    end
    table.sort(entries, function(a, b) return a.num < b.num end)

    local chapters = {}
    for _, e in ipairs(entries) do
        chapters[#chapters + 1] = { title = e.title, url = e.url }
    end
    return chapters
end

function getChapterListHash(bookUrl)
    -- Direct http_get, not LIB("fetch"): the cache would hide new chapters
    local r = http_get(bookUrl)
    if not r.success then return "" end
    local data = mangaData(r.body)
    if not data or type(data.chapters) ~= "table" then return "" end

    local path = ""
    if type(data.latest) == "table" and type(data.latest.url) == "string" then
        path = data.latest.url
    end
    if path == "" and #data.chapters > 0 then
        local last = data.chapters[#data.chapters]
        if type(last) == "table" and type(last[3]) == "string" then
            path = last[3]
        end
    end
    return tostring(#data.chapters) .. ":" .. path
end

-- ── Pages ──

function getPageList(html, url)
    local body = html
    if not body or body == "" then
        local r = http_get(url)
        if not r.success then
            log_error("mgkomik: chapter GET failed (" .. tostring(r.code) .. ") " .. tostring(url))
            return {}
        end
        body = r.body
    end

    local pages, seen = {}, {}
    for _, img in ipairs(html_select(body, "figure.rd-page img")) do
        local src = imageUrl(img.src or "") or ""
        if src ~= "" and not seen[src] then
            seen[src] = true
            pages[#pages + 1] = src
        end
    end

    if #pages == 0 then
        log_error("mgkomik: no page images found for " .. tostring(url))
    end
    return pages
end

function getChapterText(html, url)
    local imgs = {}
    for _, src in ipairs(getPageList(html, url)) do
        imgs[#imgs + 1] = '<img src="' .. (src:gsub("&", "&amp;")) .. '">'
    end
    return table.concat(imgs, "\n")
end
